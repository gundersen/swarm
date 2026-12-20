import Foundation

/// Follows a Claude Code conversation: the registry gives each run's tmux pane and
/// session id, which names the transcript file.
struct ClaudeTranscripts: TranscriptSource {
    /// The newest registry entry for this session, and the transcript for its session id.
    /// The registry records the tmux session name from when Claude started, so the script matches
    /// a renamed session by its pane ids first and by name as the fallback. Pane ids count from %0
    /// on each tmux server and the registry doesn't say which server, so with a host's extra sockets
    /// an entry counts only when its Claude, the pid it's named after, runs inside this session.
    func locateScript(session: TmuxSession) -> String {
        let name = session.name.replacingOccurrences(of: "'", with: "")
        return """
        export \(homebrewPATH)
        best=""
        panes=$(tmux \(session.tmuxFlags)list-panes -s -t \(shellQuoted("=" + session.name)) -F '#{pane_id} #{pane_pid}' 2>/dev/null)
        ids=$(printf '%s\\n' "$panes" | awk '{ print $1 }')
        pids=$(printf '%s\\n' "$panes" | awk '{ print $2 }')
        # busybox ps takes no -a, -x or -p and lists every process; macOS ps needs -ax for that.
        procs() { ps -axo pid=,ppid= 2>/dev/null || ps -o pid,ppid 2>/dev/null; }
        PS=$(procs)
        inside() {
          x=$1; i=0
          while [ -n "$x" ] && [ "$x" != 0 ] && [ "$x" != 1 ] && [ $i -lt 16 ]; do
            for q in $pids; do [ "$x" = "$q" ] && return 0; done
            x=$(printf '%s\\n' "$PS" | awk -v p="$x" '$1 == p { print $2; exit }'); i=$((i+1))
          done
          return 1
        }
        for f in $(ls -t "$HOME"/.claude/sessions/*.json 2>/dev/null); do
          n=${f##*/}; n=${n%.json}
          case $n in ''|*[!0-9]*) ;; *) kill -0 "$n" 2>/dev/null || continue ;; esac
          for p in $ids; do
            if grep -qF ".$p\\"" "$f"; then
              case $n in ''|*[!0-9]*) ;; *) inside "$n" || continue ;; esac
              best=$f; break 2
            fi
          done
        done
        if [ -z "$best" ]; then
          for f in $(ls -t "$HOME"/.claude/sessions/*.json 2>/dev/null); do
            n=${f##*/}; n=${n%.json}
            case $n in ''|*[!0-9]*) ;; *) { kill -0 "$n" 2>/dev/null && inside "$n"; } || continue ;; esac
            if grep -qF '"tmux":"\(name):' "$f"; then best=$f; break; fi
          done
        fi
        [ -z "$best" ] && exit 0
        j=$(tr -d '\\n' < "$best")
        id=$(printf '%s' "$j" | sed -n 's/.*"sessionId":"\\([^"]*\\)".*/\\1/p')
        echo "$id"
        printf '%s' "$j" | sed -n 's/.*"tmux":"[^"]*\\.\\(%[0-9]*\\)".*/\\1/p'; echo
        ls "$HOME"/.claude/projects/*/"$id".jsonl 2>/dev/null | head -n 1
        """
    }

    /// Finds the new transcript `/clear` starts in the same project folder. Ends in
    /// `true` so a failed test doesn't fail the script.
    func newerScript(than path: String, since: Date) -> String? {
        let dir = (path as NSString).deletingLastPathComponent
        let since = Int(since.timeIntervalSince1970) - 2
        return """
        n=$(ls -t \(shellQuoted(dir))/*.jsonl 2>/dev/null | head -n 1)
        [ -n "$n" ] || exit 0
        b=$(stat -c %W "$n" 2>/dev/null); case $b in ''|*[!0-9]*|0) b=$(stat -c %Y "$n" 2>/dev/null) ;; esac
        case $b in ''|*[!0-9]*) b=$(stat -f %B "$n" 2>/dev/null) ;; esac
        case $b in ''|*[!0-9]*) b=0 ;; esac
        [ "$b" -ge \(since) ] && echo "$n"
        true
        """
    }

    func makeParser() -> any TranscriptParser { ClaudeTranscriptParser() }

    /// Messages are typed with Ctrl+J between lines, since Claude Code wraps a paste in
    /// `<pasted_content>` and treats it as outside material.
    var newlineKey: String? { "C-j" }

    /// Up pulls the whole queue into the input box without interrupting, then that much
    /// text is erased. With nothing queued, Up recalls the last prompt and the erase clears it.
    func recallQueue(length: Int) -> (keys: [String], erase: Int)? { (["Up"], length) }

    /// A long message is pasted, and Claude Code records the paste wrapped in `<pasted_content>`.
    func textForMatching(_ text: String) -> String { Self.pastedTag.replacing(in: text, with: " ") }

    /// A paste shows as a folded block instead of its tags.
    func segments(of text: String) -> [MessageSegment] { MessageSegment.parse(text, pasteTag: Self.pasteTag) }

    private static let pasteTag = "pasted_content"
    private static let pastedTag = NSRegularExpression.fixed("</?\(pasteTag)[^>]*>")

    /// A message sent while Claude asks a question is typed into the question's free-text row,
    /// so it arrives as the question's result.
    func message(inResult result: String, of call: ToolCall) -> String? {
        call.category == .question ? result : nil
    }

    /// AskUserQuestion's result reads `…answered: "question"="answer", "question"="answer". You can now…`.
    func answers(inResult result: String, to questions: [ToolCall.Question]) -> [ToolCall.Question] {
        var questions = questions
        let texts = questions.map(\.text)
        for i in questions.indices {
            guard let start = result.range(of: "\"\(texts[i])\"=\"") else { continue }
            let rest = result[start.upperBound...]
            let ends = texts.indices.filter { $0 != i }.compactMap { rest.range(of: "\", \"\(texts[$0])\"=\"")?.lowerBound }
                + [rest.range(of: "\". You can now")?.lowerBound, rest.range(of: "\"", options: .backwards)?.lowerBound].compactMap { $0 }
            guard let end = ends.min() else { continue }
            let answer = String(rest[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !answer.isEmpty { questions[i].answer = answer }
        }
        return questions
    }

    var apiKeyNote: APIKeyNote? {
        APIKeyNote(help: "This session bills your Anthropic API key, not your Claude plan. Restart Claude in it to use the plan.",
                   accessibilityLabel: "Billed to an API key, not your Claude plan",
                   detail: "This session uses ANTHROPIC_API_KEY, not your Claude plan. Restart Claude in it (claude -c picks the conversation back up) to use the plan.")
    }

    /// The status line's last report for this conversation, with the host's latest plan
    /// limits unless billed to an API key. Rejects ids that aren't plain letters, digits and dashes.
    func usage(conversation: String, on host: Host) async -> SessionUsage? {
        guard conversation.range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil else { return nil }
        let dir = "\"$HOME\"/.cache/swarm/usage/"
        let cmd = "cat \(dir)\(shellQuoted(conversation + ".json")) 2>/dev/null; echo; echo @@; cat \(dir)limits.json 2>/dev/null; echo; echo @@; \(Self.keyUsableScript)"
        let read = RemoteCommand(.line(cmd), timeout: 8, retry: .idempotent, parse: Self.usage(fromStatus:))
        return try? await ConnectionPool.shared.run(read, on: host)
    }

    /// The session's status report, the host's limits and whether a key is usable, split by `@@` lines.
    static func usage(fromStatus out: String) -> SessionUsage? {
        let parts = out.components(separatedBy: "\n@@\n")
        guard var own = parts.first.flatMap({ SessionUsage(claudeStatus: Data($0.utf8)) }) else { return nil }
        let keyUsable = parts.count > 2 ? parts[2].trimmingCharacters(in: .whitespacesAndNewlines) != "0" : true
        if own.onAPIKey, !keyUsable { own = own.onPlan() }
        let limits = parts.count > 1 ? SessionUsage(claudeStatus: Data(parts[1].utf8))?.limits ?? [] : []
        return limits.isEmpty || own.onAPIKey ? own : own.withLimits(limits)
    }

    /// Prints 1 when Claude Code on the host can bill an API key: no plan login, an approved
    /// key, or a key helper. A rejected or unanswered key is never used over the login.
    private static let keyUsableScript = #"perl -MJSON::PP -0777 -e 'my $c = eval { decode_json(<>) } || {}; my $s = eval { open my $f, "<", "$ENV{HOME}/.claude/settings.json" or die; local $/; decode_json(<$f>) } || {}; print((!$c->{oauthAccount} || @{$c->{customApiKeyResponses}{approved} // []} || $s->{apiKeyHelper}) ? 1 : 0)' "$HOME/.claude.json" 2>/dev/null"#

    /// Background tasks across the whole transcript, read by perl on the host: a run's
    /// start, its id and output file from the result, its task_status records, and the
    /// notification when it ends, or its absence from the list Claude writes after a
    /// compaction. Only lines that mention them are decoded.
    func backgroundTasks(in path: String, on host: Host) async -> [(id: String, update: BackgroundTask.Update)] {
        let script = #"""
        use JSON::PP; my (%start, %live, %listed, $listing, $listAt); $listing = "";
        sub clean { my $s = shift // ""; $s =~ s/[\t\r\n]+/ /g; substr($s, 0, 160) }
        sub emit { my ($id, $st) = @_[0, 2]; if (($st // "") =~ /^(running|pending|started)$/) { $live{$id} = 1 } else { delete $live{$id} } print join("\t", map { clean($_) } @_), "\n" }
        sub notes { my ($t, $ts) = @_; while ($t =~ m{<task-notification>(.*?)</task-notification>}sg) { my $n = $1; my ($id) = $n =~ m{<task-id>([^<]+)</task-id>}; my ($st) = $n =~ m{<status>([^<]+)</status>}; my ($o) = $n =~ m{<output-file>([^<]+)</output-file>}; emit($id, "", $st // "completed", "", $o, $ts) if $id } }
        open(my $h, "<", $ARGV[0]) or exit 0;
        while (my $l = <$h>) {
          # After a compaction Claude lists every task it holds; one running and not listed has ended.
          my $status = $l =~ /"attachment":\{"type":"task_status"/ && $l !~ /"isSidechain":true/;
          if ($listing eq "reading" && !$status) { for my $id (keys %live) { emit($id, "", "completed", "", "", $listAt) unless $listed{$id} } $listing = ""; %listed = () }
          if ($l =~ /"subtype":"compact_boundary"/) { my $d = eval { decode_json($l) }; if ($d && ($d->{subtype} // "") eq "compact_boundary" && !$d->{isSidechain}) { $listing = "awaiting"; $listAt = $d->{timestamp} // ""; next } }
          if ($listing eq "awaiting" && $l =~ /"type":"assistant"/) { my $d = eval { decode_json($l) }; $listing = "" if $d && ($d->{type} // "") eq "assistant" }
          if ($status && $listing ne "" && $l =~ /"taskId":"([^"]+)"/) { $listed{$1} = 1; $listing = "reading" }
          next unless $l =~ /run_in_background"\s*:\s*true|background with ID|task-notification|"task_status"|"name"\s*:\s*"Monitor"/;
          my $d = eval { decode_json($l) } or next; my $ts = $d->{timestamp} // "";
          if (($d->{type} // "") eq "attachment" && ref $d->{attachment} eq "HASH") {
            my $a = $d->{attachment};
            if (($a->{type} // "") eq "task_status") { emit($a->{taskId}, $a->{taskType}, $a->{status}, $a->{description}, $a->{outputFilePath}, $ts) }
            elsif (!ref $a->{prompt}) { notes($a->{prompt} // "", $ts) }
            next;
          }
          my $c = ref $d->{message} eq "HASH" ? $d->{message}{content} : undef;
          if (!ref $c) { notes($c // "", $ts); next }
          next unless ref $c eq "ARRAY";
          for my $b (@$c) {
            next unless ref $b eq "HASH"; my $t = $b->{type} // "";
            if ($t eq "tool_use" && ref $b->{input} eq "HASH" && ($b->{input}{run_in_background} || ($b->{name} // "") eq "Monitor")) {
              my $i = $b->{input}; $start{$b->{id}} = [$b->{name}, $i->{description} // $i->{command} // $i->{prompt} // "", $ts];
            } elsif ($t eq "tool_result" && $start{$b->{tool_use_id} // ""}) {
              my $txt = ref $b->{content} ? join(" ", map { ref $_ eq "HASH" ? ($_->{text} // "") : "" } @{$b->{content}}) : ($b->{content} // "");
              if ($txt =~ /(?:background with ID|agentId|task_id|taskId|ID)[:=]\s*([A-Za-z0-9_-]+)/) { my $id = $1; my ($o) = $txt =~ /written to:\s*(\S+?)\.?(?:\s|$)/; my $s = $start{$b->{tool_use_id}}; emit($id, $s->[0], "running", $s->[1], $o, $s->[2]) }
            } elsif ($t eq "text") { notes($b->{text} // "", $ts) }
          }
        }
        """#
        let cmd = "perl -e \(shellQuoted(script)) \(shellQuoted(path)) 2>/dev/null"
        let read = RemoteCommand(.line(cmd), retry: .idempotent) { out in
            out.split(separator: "\n").compactMap { line -> (id: String, update: BackgroundTask.Update)? in
                let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard f.count >= 6, !f[0].isEmpty else { return nil }
                return (f[0], BackgroundTask.Update(kind: BackgroundTask.kind(named: f[1]), title: f[3].isEmpty ? nil : f[3],
                                                    status: BackgroundTask.status(named: f[2]), outputFile: f[4].isEmpty ? nil : f[4],
                                                    at: HostScan.isoDate(f[5])))
            }
        }
        return (try? await ConnectionPool.shared.run(read, on: host)) ?? []
    }

    var modeKey: String? { "BTab" }
    func modelCommand(_ model: String) -> String? { "/model \(model)" }
    func effortCommand(_ level: String) -> String? { "/effort \(level)" }
    /// As /model lists them; each name is an alias `/model` takes.
    var models: [(name: String, title: String)] {
        [("default", "Default"), ("opus", "Opus"), ("fable", "Fable"), ("sonnet", "Sonnet"), ("haiku", "Haiku")]
    }
    var effortLevels: [String] { ["low", "medium", "high", "xhigh", "max"] }

    /// Who Claude Code is signed in as, from ~/.claude.json. Uses perl's bundled JSON
    /// module so hosts need no python or jq.
    func account(on host: Host) async -> AgentAccount? {
        let script = #"perl -MJSON::PP -0777 -e '$a = (decode_json(<>)->{oauthAccount}) // {}; print join("\n", map { $a->{$_} // "" } qw(emailAddress planDisplayName organizationName))' "$HOME/.claude.json" 2>/dev/null"#
        let read = RemoteCommand(.line(script), timeout: 8, retry: .idempotent) { out -> AgentAccount? in
            let f = out.components(separatedBy: "\n")
            func at(_ i: Int) -> String? {
                guard f.indices.contains(i) else { return nil }
                let v = f[i].trimmingCharacters(in: .whitespacesAndNewlines)
                return v.isEmpty ? nil : v
            }
            guard let email = at(0) else { return nil }
            return AgentAccount(email: email, plan: at(1).map { "Claude \($0)" }, organization: at(2))
        }
        return try? await ConnectionPool.shared.run(read, on: host)
    }

    /// Slash commands from ~/.claude/swarm/commands.tsv, user and project commands and
    /// skills, and installed plugins' ones as plugin:name. The script ends in `true` so
    /// a missing folder doesn't fail it.
    func commands(project: String, on host: Host) async -> [SlashCommand] {
        let script = #"""
        d() { sed -n 's/^description:[[:space:]]*//p' "$1" 2>/dev/null | head -n 1 | sed 's/^["'\'']//; s/["'\'']$//' | cut -c1-140; }
        # dir prefix: commands and skills in dir, names given the prefix.
        scan() {
          base=$1; pre=$2
          [ -d "$base/commands" ] && find "$base/commands" -name '*.md' 2>/dev/null | head -n 200 | while IFS= read -r f; do
            n=${f#"$base/commands/"}; n=${n%.md}; n=$(printf '%s' "$n" | tr '/' ':')
            printf '%s%s\t%s\n' "$pre" "$n" "$(d "$f")"
          done
          for f in "$base"/skills/*/SKILL.md; do
            [ -f "$f" ] || continue
            printf '%s%s\t%s\n' "$pre" "$(basename "$(dirname "$f")")" "$(d "$f")"
          done
        }
        [ -f "$HOME/.claude/swarm/commands.tsv" ] && grep -v '^#' "$HOME/.claude/swarm/commands.tsv"
        scan "$HOME/.claude" ""
        scan \#(shellQuoted(project))/.claude ""
        # Plugins: each install path is cache/<marketplace>/<plugin>/<version>.
        grep -o '"installPath": *"[^"]*"' "$HOME/.claude/plugins/installed_plugins.json" 2>/dev/null | cut -d'"' -f4 |
        while IFS= read -r p; do
          [ -d "$p" ] && scan "$p" "$(basename "$(dirname "$p")"):"
        done
        true
        """#
        let read = RemoteCommand(.script(script), timeout: 10, retry: .idempotent, parse: SlashCommand.parse)
        return Self.withBuiltIns((try? await ConnectionPool.shared.run(read, on: host)) ?? [])
    }

    /// Claude Code's own commands, then the host's: one of the host's with the same name
    /// replaces the built-in, so commands.tsv can still reword one.
    nonisolated static func withBuiltIns(_ found: [SlashCommand]) -> [SlashCommand] {
        let names = Set(found.map(\.name))
        return builtIns.filter { !names.contains($0.name) } + found
    }

    nonisolated static let builtIns: [SlashCommand] = [
        ("add-dir", "Add a working directory"),
        ("agents", "Manage subagents"),
        ("clear", "Start a new conversation"),
        ("compact", "Summarize the conversation to free up context"),
        ("config", "Open settings"),
        ("context", "Show what's using the context window"),
        ("cost", "Show the cost and duration so far"),
        ("doctor", "Check the Claude Code install"),
        ("effort", "Set the reasoning effort"),
        ("exit", "Quit Claude Code"),
        ("export", "Export the conversation"),
        ("help", "List commands"),
        ("hooks", "Manage hooks"),
        ("init", "Write a CLAUDE.md for this project"),
        ("login", "Sign in to your Anthropic account"),
        ("logout", "Sign out of your Anthropic account"),
        ("mcp", "Manage MCP servers"),
        ("memory", "Edit memory files"),
        ("model", "Pick the model"),
        ("permissions", "Manage tool permissions"),
        ("plugin", "Manage plugins"),
        ("pr-comments", "Read a pull request's comments"),
        ("release-notes", "What's new in Claude Code"),
        ("rename", "Rename this conversation"),
        ("resume", "Resume an earlier conversation"),
        ("review", "Review a pull request"),
        ("rewind", "Go back to an earlier point"),
        ("security-review", "Review pending changes for security"),
        ("status", "Show version, model and account"),
        ("todos", "Show the todo list"),
        ("usage", "Show plan usage"),
    ].map { SlashCommand(name: $0.0, detail: $0.1) }
}
