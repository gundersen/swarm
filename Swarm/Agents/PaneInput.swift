import Foundation

/// Sends keys to an agent's tmux pane: messages, sign-in codes, menu choices, queue
/// recalls. Each call runs one command.
struct PaneInput {
    let host: Host
    let tmux: TmuxCommand
    let source: any TranscriptSource

    /// Types or pastes the text, then Enter. A command is typed literally, with a short pause
    /// so the agent's command menu can match it.
    func send(_ text: String, isCommand: Bool) async throws {
        let cmd: String
        if isCommand {
            cmd = TmuxCommand.script(tmux.sendLiteral(text), TmuxCommand.sleep(0.3), tmux.sendKeys(["Enter"]))
        } else if let typed = typing(text, newline: source.newlineKey) {
            cmd = TmuxCommand.script(typed, TmuxCommand.sleep(0.3), tmux.sendKeys(["Enter"]))
        } else {
            cmd = TmuxCommand.script(tmux.paste(text), TmuxCommand.sleep(0.15), tmux.sendKeys(["Enter"]))
        }
        try await run(cmd)
    }

    /// Types the message in 200-char pieces with a pause between, and the newline key (C-j for Claude)
    /// between lines, because Claude Code treats bursts and bracketed paste as pasted content. Nil (paste
    /// instead) for a long message, or text that starts with one of `!/#&` or holds a tab. A trailing @mention gets a space.
    private func typing(_ text: String, newline: String?) -> String? {
        var text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard let newline, let first = text.first, !"!/#&".contains(first), !text.contains("\t") else { return nil }
        if text.split(whereSeparator: \.isWhitespace).last?.hasPrefix("@") == true { text += " " }
        var steps: [String] = []
        for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if i > 0 { steps.append(tmux.sendKeys([newline])) }
            var rest = Substring(line)
            while !rest.isEmpty {
                let piece = rest.prefix(200)
                rest = rest.dropFirst(piece.count)
                steps.append(tmux.sendLiteral(String(piece)))
            }
        }
        // Each step takes 30ms; past 120 steps a message would outlast the command's timeout
        // and finish typing after the send was reported failed, so the message is pasted instead.
        guard steps.count <= 120 else { return nil }
        return steps.joined(separator: " && sleep 0.03 && ")
    }

    /// Enters a sign-in code into the agent's waiting field.
    func enterCode(_ code: String) async throws {
        let cmd = TmuxCommand.script(tmux.sendLiteral(code), TmuxCommand.sleep(0.2), tmux.sendKeys(["Enter"]))
        try await run(cmd)
    }

    /// The shell command that moves to a free-text answer with `keys`, clears what's typed there,
    /// types the text on one line and submits it with `submit`. Newlines become spaces so a
    /// multiline message doesn't submit early inside a single-line prompt field.
    func answerCommand(_ text: String, moving keys: [String], submit: [String] = ["Enter"]) -> String {
        let singleLine = text.replacingOccurrences(of: #"\r\n|\r|\n"#, with: " ", options: .regularExpression)
        var steps: [String] = []
        if !keys.isEmpty { steps += [tmux.sendKeys(keys, pause: 0.25), TmuxCommand.sleep(0.3)] }
        // Ctrl-E, then Ctrl-U clears the whole field. End would jump the menu to its last row.
        steps += [tmux.sendKeys(["C-e", "C-u"], pause: 0.1), TmuxCommand.sleep(0.15)]
        steps += [tmux.sendLiteral(singleLine), TmuxCommand.sleep(0.2), tmux.sendKeys(submit, pause: 0.25)]
        return TmuxCommand.script(steps.joined(separator: " && "))
    }

    /// Moves to a free-text answer with `keys`, clears what's typed there, types the text and
    /// submits it with `submit`.
    func answer(_ text: String, moving keys: [String], submit: [String] = ["Enter"]) async throws {
        try await run(answerCommand(text, moving: keys, submit: submit))
    }

    /// Presses keys in a row with a pause between each.
    func press(_ keys: [String], pause: Double) async throws {
        try await run(TmuxCommand.script(tmux.sendKeys(keys, pause: pause)))
    }

    func press(_ key: String) async throws {
        try await run(TmuxCommand.script(tmux.sendKeys([key])))
    }

    /// The shell script that recalls queued messages and erases `length` characters, waiting after
    /// the recall key so the agent puts the queue into its input box before backspace runs.
    func recallQueueCommand(length: Int) -> String? {
        guard let recall = source.recallQueue(length: length) else { return nil }
        return TmuxCommand.script(
            tmux.sendKeys(recall.keys, pause: 0.4),
            TmuxCommand.sleep(0.4),
            tmux.sendKey("BSpace", times: recall.erase),
            TmuxCommand.sleep(0.15)
        )
    }

    /// Takes queued messages back and erases `length` characters. False when the agent
    /// has no queue.
    func recallQueue(length: Int) async throws -> Bool {
        guard let cmd = recallQueueCommand(length: length) else { return false }
        try await run(cmd)
        return true
    }

    /// Presses only the keys that take queued messages back into the input box, for a caller
    /// that erases by what the box shows. False when the agent has no queue.
    func pressRecall() async throws -> Bool {
        guard let recall = source.recallQueue(length: 0) else { return false }
        try await run(TmuxCommand.script(tmux.sendKeys(recall.keys, pause: 0.2)))
        return true
    }

    /// Erases `count` characters before the cursor in the input box.
    func erase(_ count: Int) async throws {
        guard count > 0 else { return }
        try await run(TmuxCommand.script(tmux.sendKey("BSpace", times: count)))
    }

    /// Keys sent twice would type twice, so a run goes again only when it never reached the host.
    /// `typing` keeps a message well inside the standard timeout.
    private func run(_ keys: String) async throws {
        try await ConnectionPool.shared.run(RemoteCommand<Void>(.line(keys), timeout: RemoteTimeout.standard, retry: .unsent), on: host)
    }
}
