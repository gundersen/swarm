import Foundation

/// A step's summary in other tenses. Agents name steps as commands ("Run the tests", "Read
/// main.swift"); the row of what runs now says "Running the tests", a finished step "Ran the
/// tests". Only verbs known here change, since a summary can start with any word: a command
/// line, a noun, a tool's name.
enum StepWords {
    /// "Running the tests" from "Run the tests", or nil when the first word isn't a known verb.
    static func ongoing(_ summary: String) -> String? {
        change(summary) { verb in
            if let form = irregularOngoing[verb] { return form }
            if doubles.contains(verb) { return verb + String(verb.last!) + "ing" }
            if verb.hasSuffix("ie") { return verb.dropLast(2) + "ying" }
            if verb.hasSuffix("e"), !verb.hasSuffix("ee"), !verb.hasSuffix("ye"), !verb.hasSuffix("oe") { return verb.dropLast() + "ing" }
            return verb + "ing"
        }
    }

    /// "Ran the tests" from "Run the tests", or nil when the first word isn't a known verb.
    static func done(_ summary: String) -> String? {
        change(summary) { verb in
            if let form = irregularDone[verb] { return form }
            if doubles.contains(verb) { return verb + String(verb.last!) + "ed" }
            if verb.hasSuffix("e") { return verb + "d" }
            if verb.hasSuffix("y"), let before = verb.dropLast().last, !"aeiou".contains(before) { return verb.dropLast() + "ied" }
            return verb + "ed"
        }
    }

    /// The summary with its first word changed, keeping its capital, and each later clause's
    /// verb with it ("Make a worktree and check the lists" → "Made a worktree and checked the
    /// lists"); nil when the first word isn't a known verb.
    private static func change(_ summary: String, _ form: (String) -> String) -> String? {
        let trimmed = summary.trimmingCharacters(in: .whitespaces)
        let end = trimmed.firstIndex(where: { $0 == " " }) ?? trimmed.endIndex
        let word = trimmed[..<end]
        guard let first = word.first, first.isUppercase else { return nil }
        let verb = word.lowercased()
        guard verbs.contains(verb) else { return nil }
        let changed = form(verb)
        let rest = String(trimmed[end...]).replacing(#/(,\s+(?:and\s+|then\s+)?|\s+and\s+|\s+then\s+)([a-z][a-z-]*)\b/#) { m in
            let word = String(m.output.2)
            return m.output.1 + (verbs.contains(word) ? form(word) : word)
        }
        return changed.prefix(1).uppercased() + changed.dropFirst() + rest
    }

    private static let irregularOngoing: [String: String] = ["see": "seeing", "be": "being"]
    private static let irregularDone: [String: String] = [
        "run": "ran", "rerun": "reran", "re-run": "re-ran", "dry-run": "dry-ran", "read": "read", "reread": "reread", "write": "wrote", "rewrite": "rewrote",
        "find": "found", "make": "made", "build": "built", "rebuild": "rebuilt", "get": "got", "set": "set",
        "reset": "reset", "put": "put", "cut": "cut", "take": "took", "send": "sent", "resend": "resent",
        "see": "saw", "do": "did", "redo": "redid", "keep": "kept", "begin": "began", "give": "gave",
        "draw": "drew", "shut": "shut", "split": "split", "hold": "held", "lead": "led", "spin": "spun",
        "think": "thought", "tell": "told", "say": "said", "bring": "brought", "catch": "caught", "dig": "dug", "sweep": "swept",
    ]
    /// One-syllable verbs ending consonant-vowel-consonant, whose last letter doubles.
    private static let doubles: Set<String> = [
        "run", "rerun", "re-run", "dry-run", "stop", "get", "set", "reset", "put", "cut", "tag", "plan", "zip", "unzip", "grab",
        "shut", "drop", "skip", "swap", "trim", "ship", "chat", "scan", "log", "map", "pin", "wrap", "step",
        "plug", "tap", "spin", "dig", "rig", "jot",
    ]
    /// Verbs agents start step summaries with. Made from an array, which may repeat a word.
    private static let verbs = Set([
        "run", "rerun", "read", "reread", "edit", "write", "rewrite", "search", "find", "open", "use", "list",
        "check", "recheck", "show", "build", "rebuild", "install", "uninstall", "test", "retest", "start",
        "restart", "stop", "kill", "create", "make", "delete", "remove", "copy", "move", "fetch", "push",
        "pull", "commit", "wait", "watch", "count", "compare", "inspect", "look", "get", "print", "verify",
        "confirm", "update", "clean", "format", "lint", "compile", "deploy", "download", "upload", "sync",
        "rename", "reload", "launch", "add", "apply", "probe", "measure", "tail", "grep", "diff", "query",
        "call", "send", "resend", "retry", "view", "scan", "parse", "extract", "generate", "render", "capture",
        "take", "save", "load", "close", "set", "reset", "merge", "rebase", "squash", "tag", "ping", "patch",
        "revert", "archive", "zip", "unzip", "convert", "resize", "trace", "profile", "benchmark", "time",
        "poll", "monitor", "explore", "review", "investigate", "analyze", "analyse", "locate", "grab",
        "collect", "gather", "summarize", "draft", "plan", "research", "debug", "fix", "try", "validate",
        "mount", "unmount", "boot", "quit", "answer", "ask", "dump", "decode", "encode", "hash", "sign",
        "compress", "see", "peek", "do", "redo", "keep", "begin", "give", "draw", "shut", "drop", "skip",
        "swap", "trim", "ship", "map", "pin", "wrap", "step", "split", "hold", "spin", "think", "tell",
        "bring", "catch", "dig", "connect", "disconnect", "attach", "detach", "enable", "disable", "match",
        "replace", "insert", "append", "prepend", "sort", "filter", "group", "split", "join", "resolve",
        "simulate", "evaluate", "train", "serve", "kick", "trigger", "schedule", "cancel", "approve",
        "fill", "type", "press", "click", "tap", "scroll", "navigate", "visit", "browse", "close",
        "examine", "audit", "scrape", "split", "seed", "migrate", "backup", "restore", "reboot", "flush",
        "clear", "inspect", "tidy", "refactor", "document", "note", "record", "mark", "lock", "unlock",
        "regenerate", "recompile", "reinstall", "bump", "pin", "ship", "merge", "rebase", "squash", "tune", "sweep", "profile", "sync", "refetch", "resync", "re-sync", "re-run", "dry-run",
    ])
}
