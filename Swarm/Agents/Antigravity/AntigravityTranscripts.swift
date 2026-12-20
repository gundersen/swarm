import Foundation

/// Follows an Antigravity conversation. Each folder's current conversation is in
/// cache/last_conversations.json, and each conversation writes its steps to
/// brain/<id>/.system_generated/logs/transcript_full.jsonl, one JSON object a line, never rewritten.
struct AntigravityTranscripts: TranscriptSource {
    static let home = "$HOME/.gemini/antigravity-cli"

    /// Shell printing the conversation id from the open presence lock file of `$pid`
    /// (`presence/<id>.lock`), reading `/proc` on Linux and `lsof` on macOS.
    static let presenceIDScript =
        #"if [ -d "/proc/$pid/fd" ]; then for fd in /proc/"$pid"/fd/*; do readlink "$fd" 2>/dev/null; done; else lsof -a -p "$pid" -Fn 2>/dev/null | sed -n 's/^n//p'; fi | sed -n 's|.*/presence/\([A-Za-z0-9-]*\)\.lock$|\1|p' | head -n 1"#

    /// Shell printing the conversation id last_conversations.json gives the folder in $cwd,
    /// matching with or without a trailing slash. Used only when `presence/` does not exist.
    static let idScript =
        #"lc="$HOME/.gemini/antigravity-cli/cache/last_conversations.json"; c=${cwd%/}; [ -n "$c" ] || c=/; { grep -F "\"$c\":" "$lc" 2>/dev/null; grep -F "\"$c/\":" "$lc" 2>/dev/null; } | head -n 1 | sed 's/.*:[[:space:]]*"\([^"]*\)".*/\1/'"#

    static func transcript(_ id: String) -> String {
        "\(home)/brain/\(id)/.system_generated/logs/transcript_full.jsonl"
    }

    /// The live `agy` process's conversation in this session, from its open `presence/<id>.lock`
    /// file so a new or cleared session never inherits a closed session's transcript from
    /// `last_conversations.json`.
    func locateScript(session: TmuxSession) -> String {
        """
        export \(homebrewPATH)
        ag="\(Self.home)"
        procs() { ps -axo "$1" 2>/dev/null || ps -o "$1" 2>/dev/null; }
        panes=$(tmux \(session.tmuxFlags)list-panes -s -t \(shellQuoted("=" + session.name)) -F '#{pane_pid}' 2>/dev/null | tr '\\n' ' ')
        PS=$(procs pid=,ppid=,comm=)
        pid=""
        for p in $(printf '%s\\n' "$PS" | awk '{ n = $3; sub(/.*\\//, "", n) } n == "agy" { print $1 }'); do
          q=$p
          while [ -n "$q" ] && [ "$q" -gt 1 ]; do
            case " $panes " in *" $q "*) pid=$p; break 2 ;; esac
            q=$(printf '%s\\n' "$PS" | awk -v p="$q" '$1 == p { print $2; exit }')
          done
        done
        id=""
        if [ -n "$pid" ]; then
          fds=$(if [ -d "/proc/$pid/fd" ]; then for fd in /proc/"$pid"/fd/*; do readlink "$fd" 2>/dev/null; done; else lsof -a -p "$pid" -Fn 2>/dev/null | sed -n 's/^n//p'; fi)
          id=$(printf '%s\\n' "$fds" | sed -n 's|.*/presence/\\([A-Za-z0-9-]*\\)\\.lock$|\\1|p' | head -n 1)
          if [ -z "$id" ] && [ -n "$fds" ] && [ -d "$ag/presence" ]; then
            echo "\(TranscriptLocation.emptySentinel)"
            exit 0
          fi
        fi
        # The conversation the process started with, which the scan found in its log: the
        # session's own, shown even while Agent View has another open in the terminal.
        if [ -n "$pid" ] && [ -f "$HOME/.cache/swarm/scan/agy-home-$pid" ]; then
          read -r h < "$HOME/.cache/swarm/scan/agy-home-$pid"
          case $h in ''|*[!A-Za-z0-9-]*) ;; *) [ -f "\(Self.transcript("$h"))" ] && id=$h ;; esac
        fi
        if [ -z "$id" ] && [ ! -d "$ag/presence" ]; then
          cwd=\(shellQuoted(session.path))
          id=$(\(Self.idScript))
        fi
        case $id in ''|*[!A-Za-z0-9-]*) exit 0 ;; esac
        f="\(Self.transcript("$id"))"
        if [ ! -f "$f" ]; then
          if [ -n "$pid" ]; then
            echo "$id"
            echo
            echo "\(TranscriptLocation.emptySentinel)"
          fi
          exit 0
        fi
        echo "$id"
        echo
        echo "$f"
        """
    }

    /// Agent View's list (alt+[), searched by title and opened, then the chat alone (alt+]),
    /// checking the screen between steps: Escape outside the list would cancel the turn, the
    /// search typed outside it would go to the input box, and Enter on a row that only
    /// mentions the title would open that conversation instead.
    func openConversationScript(titled title: String, in tmux: TmuxCommand) -> String? {
        let search = String(title.replacingOccurrences(of: "\n", with: " ").prefix(60))
            .trimmingCharacters(in: .whitespaces)
        guard !search.isEmpty else { return nil }
        let screen = "s=$(\(tmux.capturePane()))"
        return [
            "export \(homebrewPATH)",
            "q=\(shellQuoted(search))",
            // A row can be cut short to "Execute Kernels Inkling Br…".
            "r=\(shellQuoted(String(search.prefix(20))))",
            tmux.sendKeys(["M-["]), "sleep 0.5", screen,
            // The list, with the focus on it: its key hints offer the chat.
            #"case $s in *"◆ Agent View"*"alt+] chat"*) ;; *) exit 3 ;; esac"#,
            #"case $s in *"Search:"*) "# + tmux.sendKeys(["Escape"]) + "; sleep 0.4 ;; esac",
            tmux.sendKeys(["/"]), "sleep 0.4", tmux.sendLiteral(search), "sleep 0.7", screen,
            // The search also matches what was said, so the row under the cursor must be the one.
            #"if ! { case $s in *"Search: $q"*) true ;; *) false ;; esac && printf '%s\n' "$s" | grep '^›' | grep -qF -- "$r"; }; then "#
                + tmux.sendKeys(["Escape", "M-]", "M-]"], pause: 0.4) + "; exit 4; fi",
            tmux.sendKeys(["Enter"]), "sleep 0.8", tmux.sendKeys(["M-]"]),
        ].joined(separator: "\n")
    }

    func makeParser() -> any TranscriptParser { AntigravityTranscriptParser() }

    /// Typed with Ctrl+J between lines, which Antigravity takes as a new line rather than sending.
    var newlineKey: String? { "C-j" }
    /// Shift-Tab steps through default, accept-edits, auto and plan.
    var modeKey: String? { "BTab" }
    func modelCommand(_ model: String) -> String? { "/model \(model)" }
    func effortCommand(_ level: String) -> String? { "/effort \(level)" }

    /// The models /model takes by their short names, which pick each one's default effort.
    var models: [(name: String, title: String)] {
        [("gemini-4-neon", "Gemini 4 Neon"), ("gemini-4-carbon", "Gemini 4 Carbon"),
         ("gemini-4-hydrogen", "Gemini 4 Hydrogen"), ("gemini-pro-orchestrator-neon", "Orchestrator (Neon)"),
         ("gemini-pro-orchestrator", "Orchestrator (Carbon)"), ("claude-opus-5-5", "Claude Opus 5.5"),
         ("claude-sonnet-5-5", "Claude Sonnet 5.5")]
    }
    var effortLevels: [String] { ["low", "medium", "high", "xhigh"] }

    /// Up takes queued messages back into the input box to edit.
    func recallQueue(length: Int) -> (keys: [String], erase: Int)? { (["Up"], length) }

    /// A message sent while a question waits is typed into its Write-in row, and arrives as the answer.
    func message(inResult result: String, of call: ToolCall) -> String? {
        call.category == .question ? AntigravityTranscriptParser.answers(in: result).first : nil
    }

    /// ask_question's result: one `A1: answer` line per question.
    func answers(inResult result: String, to questions: [ToolCall.Question]) -> [ToolCall.Question] {
        let found = AntigravityTranscriptParser.answers(in: result)
        var questions = questions
        for i in questions.indices where i < found.count { questions[i].answer = found[i] }
        return questions
    }

    /// The plan's limits from `agy usage --json`, read at most once a minute per host since it asks
    /// Google's servers, with the model and effort of the conversation's last reply.
    func usage(conversation: String, on host: Host) async -> SessionUsage? {
        guard conversation.range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil else { return nil }
        let read = RemoteCommand(.script(Self.usageScript(conversation: conversation)), timeout: 20, retry: .idempotent, parse: Self.usage(from:))
        return try? await ConnectionPool.shared.run(read, on: host)
    }

    static func usageScript(conversation: String) -> String {
        """
        c="$HOME/.cache/swarm/agy-usage.json"
        m=$(stat -c %Y "$c" 2>/dev/null || stat -f %m "$c" 2>/dev/null || echo 0)
        if [ $(( $(date +%s) - m )) -gt 60 ]; then
          a=$(command -v agy || echo "$HOME/.local/bin/agy")
          (umask 077; mkdir -p "$HOME/.cache/swarm"; "$a" usage --json > "$c.$$" 2>/dev/null </dev/null && mv -f "$c.$$" "$c" || rm -f "$c.$$")
        fi
        cat "$c" 2>/dev/null; echo; echo @@
        tail -c 300000 "\(Self.transcript(conversation))" 2>/dev/null | grep '"type":"PLANNER_RESPONSE"' | tail -n 1
        """
    }

    /// `agy usage --json`, then the last reply's line, split by an `@@` line. Each model group has a
    /// 5-hour and a weekly window; the Gemini group is the usual one, the other is named.
    static func usage(from out: String) -> SessionUsage? {
        let parts = out.components(separatedBy: "\n@@\n")
        func json(_ s: String?) -> [String: Any]? {
            guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any]
        }
        var limits: [SessionUsage.Limit] = []
        let groups = ((json(parts.first)?["command"] as? [String: Any])?["data"] as? [String: Any])?["groups"] as? [[String: Any]] ?? []
        for (g, group) in groups.enumerated() {
            for bucket in group["buckets"] as? [[String: Any]] ?? [] {
                guard let remaining = (bucket["remaining_fraction"] as? NSNumber)?.doubleValue else { continue }
                let window = bucket["window"] as? String ?? ""
                let key = window == "5h" ? "five_hour" : window == "weekly" ? "seven_day" : window
                let reset = (bucket["reset_time"] as? String).flatMap(HostScan.isoDate)
                let percent = Int(((1 - remaining) * 100).rounded())
                if g == 0 {
                    limits.append(.init(key: key, percent: percent, resetsAt: reset))
                } else {
                    let name = (group["name"] as? String ?? "Other").replacingOccurrences(of: " models", with: "")
                    let label = (key == "five_hour" ? "5-hour" : key == "seven_day" ? "Weekly" : window) + " · " + name
                    limits.append(.init(key: key + "_" + String(g), percent: percent, resetsAt: reset, label: label))
                }
            }
        }
        let reply = json(parts.count > 1 ? parts[1] : nil)
        let model = (reply?["model"] as? String).map(AntigravityTranscriptParser.model(slug:))
        guard !limits.isEmpty || model != nil else { return nil }
        return SessionUsage(model: model?.name, effort: model?.effort, contextPercent: nil, limits: limits, onAPIKey: false)
    }

    /// Who Antigravity is signed in as: its log records each sign-in.
    func account(on host: Host) async -> AgentAccount? {
        let script = #"grep -h "authenticated successfully as" "$HOME"/.gemini/antigravity-cli/log/cli-*.log 2>/dev/null | tail -n 1 | sed 's/.* as //'"#
        let read = RemoteCommand(.line(script), timeout: 8, retry: .idempotent) { out -> AgentAccount? in
            let email = out.trimmingCharacters(in: .whitespacesAndNewlines)
            return email.contains("@") ? AgentAccount(email: email, plan: nil, organization: nil) : nil
        }
        return try? await ConnectionPool.shared.run(read, on: host)
    }

    /// Antigravity's own commands, then the skills in the project, `~/.agents`, and `~/.gemini/config`.
    func commands(project: String, on host: Host) async -> [SlashCommand] {
        let script = #"""
        d() { sed -n 's/^description:[[:space:]]*//p' "$1" 2>/dev/null | head -n 1 | sed 's/^["'\'']//; s/["'\'']$//' | cut -c1-140; }
        for f in \#(shellQuoted(project))/.agents/skills/*/SKILL.md "$HOME"/.agents/skills/*/SKILL.md "$HOME"/.gemini/config/skills/*/SKILL.md "$HOME"/.gemini/config/plugins/*/skills/*/SKILL.md "$HOME"/.gemini/antigravity-cli/skills/*/SKILL.md; do
          [ -f "$f" ] || continue
          printf '%s\t%s\n' "$(basename "$(dirname "$f")")" "$(d "$f")"
        done
        true
        """#
        let read = RemoteCommand(.script(script), timeout: 10, retry: .idempotent, parse: SlashCommand.parse)
        let raw = (try? await ConnectionPool.shared.run(read, on: host)) ?? []
        var seen: Set<String> = []
        let found = raw.filter { seen.insert($0.name).inserted }
        return Self.builtIns.filter { !seen.contains($0.name) } + found
    }

    /// Background tasks and subagents across the whole transcript, read by perl on the host so
    /// long-running subagents and tasks started before the tail window still carry their titles,
    /// start times, and log paths.
    func backgroundTasks(in path: String, on host: Host) async -> [(id: String, update: BackgroundTask.Update)] {
        let script = #"""
        use JSON::PP;
        my (@w, %sa);
        sub clean { my $s = shift // ""; $s =~ s/[\t\r\n]+/ /g; substr($s, 0, 160) }
        sub emit { print join("\t", map { clean($_) } @_), "\n" }
        sub fpath { my $u = shift // ""; $u =~ s/^file:\/\///; $u }
        open(my $h, "<", $ARGV[0]) or exit 0;
        while (my $l = <$h>) {
          next unless $l =~ /"type"\s*:\s*"(?:USER_INPUT|PLANNER_RESPONSE|GENERIC|SYSTEM_MESSAGE)"/;
          if ($l =~ /"type"\s*:\s*"USER_INPUT"/) { @w = (); next }
          if ($l =~ /"type"\s*:\s*"PLANNER_RESPONSE"/) {
            next unless $l =~ /"tool_calls"/;
            my $d = eval { decode_json($l) } or next;
            for my $tc (@{$d->{tool_calls} // []}) {
              my $n = $tc->{name} // ""; my $a = ref $tc->{args} eq "HASH" ? $tc->{args} : {};
              my $t = $n eq "invoke_subagent" ? ($a->{Role} // $a->{TypeName} // "Subagent")
                    : $n eq "run_command" ? ($a->{toolSummary} || (split /\n/, ($a->{CommandLine} // ""))[0] || "")
                    : $n eq "schedule" ? ((split /\n/, ($a->{Prompt} // ""))[0] || "Scheduled timer")
                    : "";
              push @w, [$n, $t, $a];
            }
            next;
          }
          if ($l =~ /"type"\s*:\s*"GENERIC"/) {
            next if $l =~ /"source"\s*:\s*"SYSTEM"/;
            next unless @w;
            my $c = shift @w;
            my ($n, $t, $a) = @$c;
            next unless $n eq "invoke_subagent" || $n eq "manage_subagents" || $n eq "send_message" || $n eq "run_command" || $n eq "schedule" || $n eq "manage_task";
            my $d = eval { decode_json($l) } or next;
            my $ts = $d->{created_at} // ""; my $body = $d->{content} // "";
            if ($n eq "invoke_subagent" && $body =~ /"conversationId"\s*:\s*"([0-9a-f-]{36})"/) {
              my $id = $1; my ($log) = $body =~ /"logAbsoluteUri"\s*:\s*"([^"]+)"/;
              $sa{$id} = $t; emit($id, "agent", "running", $t, fpath($log), $ts);
            } elsif ($n eq "send_message" && !defined($d->{error}) && ($a->{Recipient} // "") =~ /^([0-9a-f-]{36})$/) {
              emit($1, "agent", "running", $sa{$1} // "", "", $ts);
            } elsif ($n eq "manage_subagents") {
              my $act = $a->{Action} // "";
              if ($act eq "kill") { emit($_, "agent", "stopped", "", "", $ts) for @{$a->{ConversationIds} // []} }
              elsif ($act eq "kill_all") { emit($_, "agent", "stopped", "", "", $ts) for keys %sa }
              elsif ($act eq "list" && $body =~ /(\[.*\])/s) {
                my $arr = eval { decode_json($1) };
                if (ref $arr eq "ARRAY") {
                  for my $e (@$arr) {
                    my $id = $e->{conversationId} // next; my $r = $e->{role} // "";
                    $sa{$id} = $r if $r ne "";
                    my $st = lc($e->{state} // "");
                    my $m = ($st eq "running" || $st eq "working") ? "running" : ($st eq "failed" || $st eq "error") ? "failed" : ($st eq "stopped" || $st eq "killed") ? "stopped" : "completed";
                    emit($id, "agent", $m, $r, fpath($e->{transcript}), $e->{lastStepTime} // $ts);
                  }
                }
              }
            } elsif (($d->{status} // "") eq "RUNNING" && $body =~ /task id:\s*(\S+\/task-\d+)/i) {
              my $id = $1; my ($log) = $body =~ /Task logs are available at:\s*(\S+)/;
              emit($id, $n eq "schedule" ? "monitor" : "bash", "running", $t, fpath($log), $ts);
            } elsif ($n eq "manage_task") {
              my $act = $a->{Action} // "";
              if ($act eq "kill" && ($a->{TaskId} // "") ne "") { emit($a->{TaskId}, "", "stopped", "", "", $ts) }
              elsif ($body =~ /Task:\s*(\S+\/task-\d+)\s*\nStatus:\s*([A-Z]+)/) {
                my $m = lc($2); emit($1, "", $m, "", "", $ts) if $m ne "running";
              }
            }
            next;
          }
          if ($l =~ /"type"\s*:\s*"SYSTEM_MESSAGE"/) {
            next unless $l =~ /sender=/;
            my $d = eval { decode_json($l) } or next;
            my $ts = $d->{created_at} // ""; my $body = $d->{content} // "";
            if ($body =~ /sender=(\S+\/task-\d+)/) {
              my $id = $1;
              my $st = $body =~ /still running/ ? "running" : ($body =~ /was cance(?:l|ll)ed/ ? "stopped" : ($body =~ /exited with code (\d+)/ && $1 ne "0") ? "failed" : "completed");
              emit($id, "", $st, "", "", $ts);
            } elsif ($body =~ /sender=([0-9a-f-]{36})\b/) {
              emit($1, "agent", "completed", $sa{$1} // "", "", $ts);
            }
          }
        }
        """#
        let cmd = "perl -e \(shellQuoted(script)) \(shellQuoted(path)) 2>/dev/null"
        let read = RemoteCommand(.line(cmd), retry: .idempotent, parse: Self.parseBackgroundTasks)
        return (try? await ConnectionPool.shared.run(read, on: host)) ?? []
    }

    static func parseBackgroundTasks(_ out: String) -> [(id: String, update: BackgroundTask.Update)] {
        out.split(separator: "\n").compactMap { line -> (id: String, update: BackgroundTask.Update)? in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 6, !f[0].isEmpty else { return nil }
            return (f[0], BackgroundTask.Update(kind: BackgroundTask.kind(named: f[1]),
                                                title: f[3].isEmpty ? nil : f[3],
                                                status: BackgroundTask.status(named: f[2]),
                                                outputFile: f[4].isEmpty ? nil : f[4],
                                                at: HostScan.isoDate(f[5])))
        }
    }

    static let builtIns: [SlashCommand] = [
        ("add-dir", "Add a working directory"),
        ("agents", "Manage subagents"),
        ("artifact", "Open the Artifact Review panel"),
        ("boost", "Run deep multi-agent reasoning loops"),
        ("branch", "Branch this conversation into a new one"),
        ("browser", "Delegate web browsing and UI verification"),
        ("btw", "Ask a side question without breaking context"),
        ("changelog", "Show Antigravity release notes"),
        ("clear", "Start a new conversation"),
        ("codesearch", "Search code across the workspace"),
        ("compact", "Summarize the conversation to free up context"),
        ("config", "Open settings"),
        ("context", "Show what's using the context window"),
        ("copy", "Copy the last agent response"),
        ("credits", "Show your AI credit balance"),
        ("diff", "Show the changes made"),
        ("effort", "Set the reasoning effort"),
        ("exit", "Quit Antigravity"),
        ("feedback", "Open the feedback panel"),
        ("fork", "Copy this conversation into a new one"),
        ("goal", "Set a goal to work toward"),
        ("grill-me", "Interview through design decisions before starting"),
        ("help", "List commands"),
        ("hooks", "Show active hooks"),
        ("keybindings", "Open the keyboard shortcut editor"),
        ("learn", "Save session corrections as rules or skills"),
        ("logout", "Sign out of your Google account"),
        ("mcp", "Manage MCP servers"),
        ("model", "Pick the model"),
        ("new", "Start a new conversation"),
        ("open", "Open a file in your default editor"),
        ("permissions", "Manage tool permissions"),
        ("plan", "Research and plan before changing anything"),
        ("plugin", "Manage plugins"),
        ("quit", "Quit Antigravity"),
        ("quota", "Show plan usage"),
        ("remote-control", "Toggle remote control for this session"),
        ("rename", "Rename this conversation"),
        ("resume", "Resume an earlier conversation"),
        ("rewind", "Go back to an earlier point"),
        ("schedule", "Set a timer or recurring schedule"),
        ("settings", "Open settings"),
        ("skills", "List skills"),
        ("statusline", "Customize the status bar"),
        ("swarm", "Run a swarm of agents on a shared board"),
        ("tasks", "Show background tasks"),
        ("teamwork", "Launch a collaborative multi-agent team"),
        ("title", "Toggle or set terminal window title updates"),
        ("usage", "Show plan usage"),
        ("voice", "Talk or dictate a prompt by voice"),
    ].map { SlashCommand(name: $0.0, detail: $0.1) }
}

/// Parses Antigravity's transcript. Your message is a USER_INPUT step, wrapped in <USER_REQUEST>.
/// A PLANNER_RESPONSE step is a reply: its text, thinking, the model and the tool calls it makes.
/// Each call's result follows as its own step, in the order of the calls, without naming the call,
/// so the parser pairs them in turn. A command run in the background starts as a RUNNING result and
/// ends in a SYSTEM_MESSAGE from its task.
final class AntigravityTranscriptParser: TranscriptParser {
    /// The calls made and not yet answered, oldest first.
    private var waiting: [(id: String, call: ToolCall)] = []
    /// Background shell tasks, by task id, mapped back to the tool call that started them.
    private var backgroundCalls: [String: String] = [:]
    /// The subagents started, by conversation id, with the role each was given.
    private var subagents: [String: String] = [:]
    /// Last emitted status per subagent id, so repeated `manage_subagents list` polls don't emit duplicates.
    private var subagentStates: [String: BackgroundTask.Status] = [:]
    /// Timers running, by task id, with when each is due. One set to fire on any news is cancelled
    /// without a word when news comes first, so a timer past its time has ended either way.
    private var timers: [String: Date] = [:]

    func ingest(_ line: Data, into c: TranscriptBuilder) {
        guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        let lineDate = (d["created_at"] as? String).flatMap(HostScan.isoDate)
        c.lineDate(lineDate)
        if let lineDate {
            for (task, due) in timers where due < lineDate {
                timers[task] = nil
                c.backgroundTask(task, .init(status: .completed, at: due))
            }
        }
        let step = (d["step_index"] as? NSNumber)?.intValue ?? 0
        let id = "s\(step)"
        let content = d["content"] as? String ?? ""
        switch d["type"] as? String {
        case "USER_INPUT":
            if let change = Self.modelChange(in: content) { c.settings(model: change.name, effort: change.effort, permissions: nil) }
            let text = Self.request(in: content)
            guard !text.isEmpty else { return }
            waiting = []
            c.user(text, images: [], id: id)
        case "PLANNER_RESPONSE":
            if let slug = d["model"] as? String {
                let m = Self.model(slug: slug)
                c.settings(model: m.name, effort: m.effort, permissions: nil)
            }
            if let thought = (d["thinking"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !thought.isEmpty {
                c.thinking(Self.plainLinks(thought), id: "\(id)-thinking")
            }
            let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { c.assistant(Self.plainLinks(text), id: id) }
            for (i, raw) in (d["tool_calls"] as? [[String: Any]] ?? []).enumerated() {
                let name = raw["name"] as? String ?? "tool"
                let args = raw["args"] as? [String: Any] ?? [:]
                let callID = "\(id)-\(i)"
                if name == "update_steps", let plan = Self.plan(args) {
                    c.plan(plan)
                    waiting.append((callID, ToolCall(id: callID, name: name, category: .plan, summary: "", detail: "")))
                    continue
                }
                let call = Self.call(name: name, args: args, id: callID)
                waiting.append((callID, call))
                c.tool(call, id: callID)
            }
        case "GENERIC" where d["source"] as? String != "SYSTEM":
            guard !waiting.isEmpty else { return }
            let (callID, call) = waiting.removeFirst()
            guard call.category != .plan else { return }
            let error = d["error"] as? String
            let status = d["status"] as? String
            let at = (d["created_at"] as? String).flatMap(HostScan.isoDate)
            if call.name == "invoke_subagent", let agent = content.firstMatch(of: #/"conversationId":\s*"([0-9a-f-]{36})"/#) {
                let agentID = String(agent.output.1)
                subagents[agentID] = call.summary
                subagentStates[agentID] = .running
                c.backgroundTask(agentID, .init(kind: .agent, title: call.summary, status: .running,
                                                outputFile: Self.subagentLog(in: content), at: at))
                c.toolResult(of: callID, text: "Started", isError: false)
                return
            }
            if call.name == "send_message", error == nil,
               call.detail.wholeMatch(of: #/[0-9a-f-]{36}/#) != nil {
                // Continuing an existing subagent wakes it back up.
                if subagentStates[call.detail] != .running {
                    subagentStates[call.detail] = .running
                    c.backgroundTask(call.detail, .init(kind: .agent, title: subagents[call.detail], status: .running, at: at))
                }
            }
            if call.name == "manage_subagents" {
                if call.summary == "Stop subagents" {
                    for id in call.detail.split(separator: ",").map(String.init) where !id.isEmpty {
                        subagentStates[id] = .stopped
                        c.backgroundTask(id, .init(status: .stopped, at: at))
                    }
                } else if call.summary == "Stop all subagents" {
                    for id in subagents.keys {
                        subagentStates[id] = .stopped
                        c.backgroundTask(id, .init(status: .stopped, at: at))
                    }
                } else if call.summary == "List subagents" {
                    ingestSubagentList(content, at: at, into: c)
                }
            }
            if status == "RUNNING", let task = Self.backgroundTask(in: content) {
                backgroundCalls[task] = callID
                let kind: BackgroundTask.Kind = call.name == "schedule" ? .monitor : .shell
                c.backgroundTask(task, .init(kind: kind, title: call.summary, status: .running,
                                             outputFile: Self.taskLog(in: content), at: at))
                if kind == .monitor, let at, let wait = Self.timerLength(in: content) {
                    timers[task] = at.addingTimeInterval(wait + 5)
                }
                c.toolResult(of: callID, text: "Running in the background", isError: false)
                return
            }
            if call.name == "manage_task" {
                if !call.detail.isEmpty, call.summary == "Stop a background task" {
                    c.backgroundTask(call.detail, .init(status: .stopped, at: at))
                } else if let m = content.firstMatch(of: #/Task:\s*(\S+/task-\d+)\s*\nStatus:\s*([A-Z]+)/#),
                          let mapped = BackgroundTask.status(named: String(m.output.2)), mapped != .running {
                    c.backgroundTask(String(m.output.1), .init(status: mapped, at: at))
                }
            }
            let parsed = Self.parsedResult(content, status: status, error: error)
            c.toolResult(of: callID, text: parsed.text, isError: parsed.isError)
        case "SYSTEM_MESSAGE":
            let at = (d["created_at"] as? String).flatMap(HostScan.isoDate)
            // A background task's news: still-running notice, finished, canceled, or fired timer.
            if let m = content.firstMatch(of: #/sender=(\S+/task-\d+)/#) {
                let taskID = String(m.output.1)
                timers[taskID] = nil
                let stillRunning = content.contains("still running")
                let finished = content.contains("finished with result")
                let canceled = content.contains("was canceled") || content.contains("was cancelled")
                let failed = content.firstMatch(of: #/exited with code (\d+)/#).map { $0.output.1 != "0" } ?? false
                let newStatus: BackgroundTask.Status? = stillRunning ? .running : canceled ? .stopped : failed ? .failed : .completed
                c.backgroundTask(taskID, .init(status: newStatus, at: at))
                if (finished || canceled), let callID = backgroundCalls.removeValue(forKey: taskID), let msg = Self.message(in: content) {
                    var raw = msg
                    if let r = raw.range(of: "finished with result:") { raw = String(raw[r.upperBound...]) }
                    else if let r = raw.range(of: "was canceled with result:") { raw = String(raw[r.upperBound...]) }
                    if let logRange = raw.range(of: #"\nLog: file://\S+\s*$"#, options: .regularExpression) {
                        raw.removeSubrange(logRange)
                    }
                    let parsed = Self.parsedResult(raw, status: nil, error: nil)
                    c.toolResult(of: callID, text: parsed.text, isError: parsed.isError || failed)
                }
                return
            }
            // A subagent's message: always mark the subagent finished and show its report even if its start fell before the read window.
            guard let m = content.firstMatch(of: #/sender=([0-9a-f-]{36})\b/#) else { return }
            let sender = String(m.output.1)
            subagentStates[sender] = .completed
            c.backgroundTask(sender, .init(status: .completed, at: at))
            if let text = Self.message(in: content), !text.isEmpty { c.report(text, from: subagents[sender], id: id) }
        case "CHECKPOINT":
            let at = (d["created_at"] as? String).flatMap(HostScan.isoDate)
            ingestCheckpoint(content, at: at, into: c)
        default:
            break
        }
    }

    /// Parses the JSON array returned by `manage_subagents(Action: "list")` to discover subagents
    /// started before the transcript tail window and update their live state and transcript log path.
    private func ingestSubagentList(_ content: String, at: Date?, into c: TranscriptBuilder) {
        if content.localizedCaseInsensitiveContains("no active subagent") {
            for (id, state) in subagentStates where state == .running {
                subagentStates[id] = .completed
                c.backgroundTask(id, .init(status: .completed, at: at))
            }
            return
        }
        guard let start = content.firstIndex(of: "["), let end = content.lastIndex(of: "]"), start < end,
              let data = String(content[start...end]).data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        for entry in list {
            guard let id = entry["conversationId"] as? String, !id.isEmpty else { continue }
            let role = (entry["role"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            if let role { subagents[id] = role }
            let rawState = (entry["state"] as? String)?.lowercased() ?? ""
            let mapped: BackgroundTask.Status = switch rawState {
            case "running", "working": .running
            case "failed", "error": .failed
            case "stopped", "killed", "canceled", "cancelled": .stopped
            default: .completed
            }
            let logPath = (entry["transcript"] as? String).flatMap(Self.fileURLPath)
            let isNew = subagentStates[id] == nil
            if isNew || subagentStates[id] != mapped {
                subagentStates[id] = mapped
                let title = role ?? subagents[id]
                let stepAt = (entry["lastStepTime"] as? String).flatMap(HostScan.isoDate) ?? at
                c.backgroundTask(id, .init(kind: .agent, title: title, status: mapped, outputFile: logPath, at: stepAt))
            }
        }
    }

    /// Restores subagent roles/logs/running state and active background tasks from a compaction CHECKPOINT.
    private func ingestCheckpoint(_ content: String, at: Date?, into c: TranscriptBuilder) {
        for block in Self.jsonObjects(in: content) {
            if let result = block["result"] as? [String: Any],
               let id = result["conversationId"] as? String, !id.isEmpty {
                let spec = block["spec"] as? [String: Any]
                let role = (spec?["role"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (spec?["typeName"] as? String)?.capitalized
                if let role { subagents[id] = role }
                let running = block["running"] as? Bool ?? false
                let status: BackgroundTask.Status = running ? .running : .completed
                let logPath = (result["logAbsoluteUri"] as? String).flatMap(Self.fileURLPath)
                if subagentStates[id] == nil || (running && subagentStates[id] != .running) {
                    subagentStates[id] = status
                    c.backgroundTask(id, .init(kind: .agent, title: role ?? subagents[id], status: status, outputFile: logPath, at: at))
                }
            } else if let taskID = block["taskId"] as? String, !taskID.isEmpty {
                let title = (block["toolSummary"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (block["description"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let toolName = block["toolName"] as? String
                let kind: BackgroundTask.Kind = toolName == "schedule" ? .monitor : .shell
                let logPath = (block["logUri"] as? String).flatMap(Self.fileURLPath)
                let startAt = (block["startTime"] as? String).flatMap(HostScan.isoDate) ?? at
                c.backgroundTask(taskID, .init(kind: kind, title: title, status: .running, outputFile: logPath, at: startAt))
            }
        }
    }

    /// How long a timer waits, from its task's "Timer: 2m 30s"; nil for a recurring schedule.
    static func timerLength(in content: String) -> TimeInterval? {
        guard let m = content.firstMatch(of: #/Timer:\s*((?:\d+[hms]\s*)+)/#) else { return nil }
        var total: TimeInterval = 0
        for part in m.output.1.matches(of: #/(\d+)([hms])/#) {
            let n = TimeInterval(Int(part.output.1) ?? 0)
            total += part.output.2 == "h" ? n * 3600 : part.output.2 == "m" ? n * 60 : n
        }
        return total > 0 ? total : nil
    }

    private static func fileURLPath(_ uri: String) -> String? {
        guard uri.hasPrefix("file://") else { return uri.hasPrefix("/") ? uri : nil }
        return URL(string: uri)?.path ?? String(uri.dropFirst("file://".count))
    }

    /// Extracts top-level JSON objects embedded in a CHECKPOINT markdown block.
    private static func jsonObjects(in text: String) -> [[String: Any]] {
        var objects: [[String: Any]] = []
        var depth = 0
        var inString = false
        var escaped = false
        var start: String.Index?
        for idx in text.indices {
            let ch = text[idx]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
                continue
            }
            if ch == "\"" { inString = true; continue }
            if ch == "{" {
                if depth == 0 { start = idx }
                depth += 1
            } else if ch == "}", depth > 0 {
                depth -= 1
                if depth == 0, let s = start {
                    if let data = String(text[s...idx]).data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        objects.append(obj)
                    }
                    start = nil
                }
            }
        }
        return objects
    }

    /// Your words: what <USER_REQUEST> holds, or the whole message without Antigravity's metadata.
    static func request(in content: String) -> String {
        if let r = content.range(of: "<USER_REQUEST>"), let e = content.range(of: "</USER_REQUEST>", range: r.upperBound..<content.endIndex) {
            return String(content[r.upperBound..<e.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return content.replacingOccurrences(of: #"<([A-Z_]+)>[\s\S]*?</\1>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "The user changed setting `Model Selection` from … to Gemini 4 Neon (High)."
    static func modelChange(in content: String) -> (name: String, effort: String?)? {
        guard let m = content.firstMatch(of: #/`Model Selection` from .*? to (.+?)\. /#) else { return nil }
        return display(String(m.output.1))
    }

    /// "Gemini 4 Neon (High)" as the model and its effort.
    static func display(_ s: String) -> (name: String, effort: String?) {
        guard let m = s.firstMatch(of: #/^(.*\S)\s*\(([^)]+)\)$/#) else { return (s, nil) }
        let inner = String(m.output.2)
        let efforts = ["low", "medium", "high", "xhigh", "max"]
        return efforts.contains(inner.lowercased()) ? (String(m.output.1), inner.capitalized) : (s, nil)
    }

    /// A model's id ("gemini-4-neon-high") as its name and effort ("Gemini 4 Neon", "High").
    static func model(slug: String) -> (name: String, effort: String?) {
        var words = slug.split(separator: "-").map(String.init)
        var effort: String?
        if let last = words.last, ["low", "medium", "high", "xhigh", "max"].contains(last) {
            effort = last == "xhigh" ? "XHigh" : last.capitalized
            words.removeLast()
        }
        let joined = words.joined(separator: "-")
        let known = ["gemini-pro-orchestrator-neon": "Orchestrator (Neon)", "gemini-pro-orchestrator": "Orchestrator (Carbon)",
                     "gemini-pro-orchestrator-argon": "Orchestrator (Argon)"]
        if let name = known[joined] { return (name, effort) }
        // claude-opus-5-5 → Claude Opus 5.5; gemini-4-neon → Gemini 4 Neon.
        var name = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        name = name.replacingOccurrences(of: #"(\d) (\d)$"#, with: "$1.$2", options: .regularExpression)
        return (name, effort)
    }

    /// Links to files in the reply, `[calc.py](file:///…/calc.py#L1-L2)`, as the file's path, which the
    /// chat opens in Files.
    static func plainLinks(_ text: String) -> String {
        let regex = NSRegularExpression.fixed(#"\[([^\]]+)\]\(file://(/[^)#\n]+)(#[^)]*)?\)"#)
        let ns = text as NSString
        var out = ""
        var cursor = 0
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let raw = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            let decoded = raw.contains("%") ? (raw.removingPercentEncoding ?? raw) : raw
            out += "`\(decoded)`"
            cursor = m.range.location + m.range.length
        }
        return out + ns.substring(from: cursor)
    }

    /// A step's output without the "Created At / Completed At / Duration" lines it starts with.
    static func result(_ content: String) -> String {
        var lines = content.components(separatedBy: "\n")
        while let first = lines.first,
              first.trimmingCharacters(in: .whitespaces).isEmpty
              || first.hasPrefix("Created At:") || first.hasPrefix("Completed At:") || first.hasPrefix("Duration:") {
            lines.removeFirst()
        }
        return lines.joined(separator: "\n").replacingOccurrences(of: "\r", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Cleans a GENERIC step's output into the text and error flag shown in the step card:
    /// strips truncation preambles, sandbox retry hints, `Command exited with code N.` / `Command output:`
    /// wrappers and `manage_task` headers, and flags non-zero exit codes as errors.
    static func parsedResult(_ content: String, status: String?, error: String?) -> (text: String, isError: Bool) {
        var body = result(content)
        if status == "ERROR" {
            var message = error ?? body
            let prefix = "Encountered error in step execution: "
            if message.hasPrefix(prefix) { message = String(message.dropFirst(prefix.count)) }
            return (firstParagraph(message), true)
        }
        if body.hasPrefix("The tool's output was truncated"),
           let preview = body.range(of: #"Here is a preview[^\n]*:\n?"#, options: .regularExpression) {
            body = String(body[preview.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let m = body.firstMatch(of: #/^Command exited with code (\d+)\.\s*/#) {
            let code = Int(m.output.1) ?? 0
            var rest = String(body[m.range.upperBound...])
            if let sandbox = rest.range(of: #"^There were sandbox errors[^\n]*\n*"#, options: .regularExpression) {
                rest.removeSubrange(sandbox)
            }
            if rest.hasPrefix("Command output:\n") {
                rest = String(rest.dropFirst("Command output:\n".count))
            } else if rest == "Command output:" || rest.hasPrefix("No output from the command.") {
                rest = ""
            }
            let clean = rest.trimmingCharacters(in: .whitespacesAndNewlines)
            let failed = code != 0
            return (clean.isEmpty && failed ? "Exited with code \(code)" : clean, failed)
        }
        if body.hasPrefix("Task: "), let out = body.range(of: "\nLog output:\n") {
            var rest = String(body[out.upperBound...])
            if let progress = rest.range(of: #"\n+Last progress:[^\n]*$"#, options: .regularExpression) {
                rest.removeSubrange(progress)
            }
            let clean = rest.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { return (clean, false) }
        }
        return (body, false)
    }

    private static func firstParagraph(_ s: String) -> String {
        s.components(separatedBy: "\nDo not attempt").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? s
    }

    /// The text a <SYSTEM_MESSAGE> carries after its `content=`.
    static func message(in content: String) -> String? {
        guard let r = content.range(of: " content=") else { return nil }
        let rest = content[r.upperBound...]
        let end = rest.range(of: "</SYSTEM_MESSAGE>")?.lowerBound ?? rest.endIndex
        return String(rest[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "Tool is running as a background task with task id: <conversation>/task-6".
    static func backgroundTask(in content: String) -> String? {
        content.firstMatch(of: #/task id: (\S+/task-\d+)/#).map { String($0.output.1) }
    }

    private static func taskLog(in content: String) -> String? {
        content.firstMatch(of: #/file://(/\S+\.log)/#).map { String($0.output.1) }
    }

    private static func subagentLog(in content: String) -> String? {
        content.firstMatch(of: #/"logAbsoluteUri":\s*"file://(/[^"]+)"/#).map { String($0.output.1) }
    }

    /// ask_question's answers, `A1: …` one a line, in the questions' order.
    static func answers(in result: String) -> [String] {
        result.components(separatedBy: "\n").compactMap { line in
            line.firstMatch(of: #/^A\d+:\s*(.*)$/#).map { String($0.output.1).trimmingCharacters(in: .whitespaces) }
        }
    }

    /// update_steps' list, as the plan strip shows it.
    private static func plan(_ args: [String: Any]) -> [Todo]? {
        guard let steps = args["steps"] as? [[String: Any]] else { return nil }
        return steps.enumerated().compactMap { i, step in
            guard let title = step["title"] as? String else { return nil }
            let status: Todo.Status = switch step["status"] as? String {
            case "done", "completed": .completed
            case "in_progress": .inProgress
            default: .pending
            }
            return Todo(id: i, content: title, active: nil, status: status)
        }
    }

    private static func cut(_ s: String) -> String { String(s.prefix(12_000)) }

    static func call(name: String, args: [String: Any], id: String) -> ToolCall {
        func str(_ k: String) -> String? { args[k] as? String }
        let path = str("Path") ?? str("AbsolutePath") ?? str("TargetFile") ?? str("DirectoryPath") ?? str("SearchPath")
        let file = path.map { ($0 as NSString).lastPathComponent } ?? ""
        let summary = str("toolSummary")
        switch name {
        case "run_command":
            let cmd = str("CommandLine") ?? ""
            let first = cmd.split(separator: "\n").first.map(String.init) ?? cmd
            let label = summary.flatMap { $0.isEmpty ? nil : $0 } ?? first
            return ToolCall(id: id, name: name, category: .command, summary: label, detail: String(cmd.prefix(4000)))
        case "read_file", "view_file", "view_file_outline", "view_code_item":
            return ToolCall(id: id, name: name, category: .read, summary: "Read \(file)", detail: path ?? "")
        case "list_dir", "list_directory":
            return ToolCall(id: id, name: name, category: .read, summary: "List \(file.isEmpty ? "folder" : file)", detail: path ?? "")
        case "edit_file", "replace_file_content", "multi_replace_file_content":
            var edits: [ToolCall.Change] = []
            if let old = str("Target"), let new = str("Replacement") { edits.append(.init(old: cut(old), new: cut(new))) }
            for chunk in (args["ReplacementChunks"] as? [[String: Any]] ?? args["Edits"] as? [[String: Any]] ?? []).prefix(20) {
                if let old = chunk["Target"] as? String ?? chunk["TargetContent"] as? String,
                   let new = chunk["Replacement"] as? String ?? chunk["ReplacementContent"] as? String {
                    edits.append(.init(old: cut(old), new: cut(new)))
                }
            }
            return ToolCall(id: id, name: name, category: .edit, summary: "Edit \(file)", detail: path ?? "", edits: edits)
        case "write_file", "write_to_file":
            let content = str("Content") ?? str("CodeContent") ?? ""
            return ToolCall(id: id, name: name, category: .edit, summary: "Write \(file)", detail: path ?? "",
                            edits: [.init(old: "", new: cut(content))])
        case "grep_search", "search_code", "find_by_name", "find_files", "codebase_search", "glob":
            let query = str("Query") ?? str("Pattern") ?? str("query") ?? str("pattern") ?? ""
            return ToolCall(id: id, name: name, category: .search, summary: query.isEmpty ? (summary ?? "Search") : "Search \(query)",
                            detail: path ?? query)
        case "search_web":
            let query = str("query") ?? str("Query") ?? ""
            return ToolCall(id: id, name: name, category: .web, summary: "Search the web for \(query)", detail: str("domain") ?? "")
        case "read_url_content", "read_url", "fetch_url":
            let url = str("Url") ?? str("url") ?? str("URL") ?? ""
            return ToolCall(id: id, name: name, category: .web, summary: "Read \(url)", detail: url)
        case "ask_question":
            var call = ToolCall(id: id, name: name, category: .question, summary: "Ask you", detail: "")
            call.questions = (args["questions"] as? [[String: Any]] ?? []).compactMap { q in
                guard let text = q["question"] as? String else { return nil }
                return .init(header: "", text: text)
            }
            return call
        case "invoke_subagent":
            let role = str("Role") ?? str("TypeName").map { $0.capitalized } ?? "Subagent"
            var call = ToolCall(id: id, name: name, category: .agent, summary: role, detail: String((str("Prompt") ?? "").prefix(4000)))
            call.detailIsProse = true
            return call
        case "manage_task":
            let label = switch str("Action") {
            case "list": "List background tasks"
            case "kill": "Stop a background task"
            case "send_input": "Send input to a background task"
            default: "Check a background task"
            }
            return ToolCall(id: id, name: name, category: .other, summary: label, detail: str("TaskId") ?? "")
        case "manage_subagents":
            let label = switch str("Action") {
            case "list": "List subagents"
            case "kill": "Stop subagents"
            case "kill_all": "Stop all subagents"
            default: "Manage subagents"
            }
            let ids = (args["ConversationIds"] as? [String] ?? []).joined(separator: ",")
            return ToolCall(id: id, name: name, category: .other, summary: label, detail: ids)
        case "send_message":
            return ToolCall(id: id, name: name, category: .agent, summary: "Message subagent", detail: str("Recipient") ?? "")
        case "schedule":
            let prompt = (str("Prompt") ?? "").split(separator: "\n").first.map(String.init) ?? ""
            let label = prompt.isEmpty ? "Scheduled timer" : String(prompt.prefix(80))
            return ToolCall(id: id, name: name, category: .other, summary: label, detail: str("CronExpression") ?? "")
        default:
            let isAgent = name.contains("subagent") || name.contains("agent")
            let detail = (try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys, .prettyPrinted]))
                .map { String(decoding: $0, as: UTF8.self) } ?? ""
            var call = ToolCall(id: id, name: name, category: isAgent ? .agent : ToolCall.asksYou(name) ? .question : .other,
                                summary: summary ?? name.replacingOccurrences(of: "_", with: " ").capitalized,
                                detail: String(detail.prefix(4000)))
            call.resultIsProse = isAgent
            return call
        }
    }
}
