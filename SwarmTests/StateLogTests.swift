import Foundation
import Testing
@testable import Swarm

/// The state log: its lines, read back and folded, then merged into this device's marks.
@MainActor
struct StateLogTests {
    private static func log(_ lines: [String], inode: String = "42", end: Int = 1000, from: Int = 0) -> String {
        (["@L~|~\(inode)~|~\(end)~|~\(from)"] + lines.map { "@S~|~" + $0 }).joined(separator: "\n")
    }

    private static func defaults() -> UserDefaults {
        let name = "swarm.tests.statelog.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func parsesEveryKindOfLine() throws {
        let shared = StateLog.parse(Self.log([
            "seen~|~/web~|~100~|~abc",
            "hide~|~/web~|~1~|~50",
            "tag~|~/web~|~blue~|~60",
            "icon~|~/api~|~globe~|~65",
            "group~|~/api~|~Research~|~70",
            "from~|~/api~|~/web~|~75",
            "order~|~mini//web\tmini//api~|~mini//web~|~80",
            "open~|~mini//web~|~90",
            "nonsense",
        ]), host: "mini")
        #expect(shared.lines == 9)
        #expect(shared.read == StateLog.Read(cursor: StateLog.Cursor(inode: "42", end: 1000), from: 0))
        let web = try #require(shared.sessions["mini//web"])
        #expect(web.seen == 100)
        #expect(web.seenScreen == "abc")
        #expect(web.hidden == Stamped(true, at: 50))
        #expect(web.tag == Stamped(.blue, at: 60))
        let api = try #require(shared.sessions["mini//api"])
        #expect(api.icon == Stamped("globe", at: 65))
        #expect(api.group == Stamped("Research", at: 70))
        #expect(shared.from["mini//api"] == Stamped("mini//web", at: 75))
        #expect(shared.order == StateLog.Order(ids: ["mini//web", "mini//api"], placed: ["mini//web"], at: 80))
        #expect(shared.open == Stamped("mini//web", at: 90))
    }

    @Test func laterLinesWinAndTiesGoToTheLaterLine() {
        let shared = StateLog.parse(Self.log([
            "tag~|~/web~|~blue~|~60",
            "tag~|~/web~|~red~|~50",
            "group~|~/web~|~A~|~70",
            "group~|~/web~|~B~|~70",
            "seen~|~/web~|~100~|~first",
            "seen~|~/web~|~100~|~",
        ]), host: "mini")
        let web = shared.sessions["mini//web"]
        #expect(web?.tag.value == .blue)
        #expect(web?.group.value == "B")
        // A later read mark without a screen keeps the screen it had.
        #expect(web?.seenScreen == "first")
    }

    @Test func emptyValuesClearAMark() {
        let shared = StateLog.parse(Self.log(["icon~|~/web~|~~|~10", "group~|~/web~|~~|~11", "tag~|~/web~|~~|~12"]), host: "mini")
        let web = shared.sessions["mini//web"]
        #expect(web?.icon == Stamped(nil, at: 10))
        #expect(web?.group == Stamped(nil, at: 11))
        #expect(web?.tag == Stamped(nil, at: 12))
    }

    @Test func linesRoundTrip() {
        var marks = Marks()
        marks.seen = 100
        marks.seenScreen = "abc"
        marks.hidden = Stamped(true, at: 5)
        marks.tag = Stamped(.green, at: 6)
        marks.icon = Stamped("star", at: 7)
        marks.group = Stamped("Work Stuff", at: 8)
        marks.unread = Stamped(90.5, at: 9)
        marks.born = 1
        let lines = StateLog.lines("mini/sock/web", marks)
        let back = StateLog.parse(Self.log(lines), host: "mini").sessions["mini/sock/web"]
        var synced = marks
        synced.born = nil
        #expect(back == synced)
    }

    @Test func foldTakesLaterChunks() {
        var older = StateLog.parse(Self.log(["tag~|~/web~|~blue~|~60", "seen~|~/web~|~100~|~a"], end: 100), host: "mini")
        let newer = StateLog.parse(Self.log(["tag~|~/web~|~red~|~70", "seen~|~/web~|~90~|~b", "open~|~mini//web~|~5"],
                                            end: 200, from: 100), host: "mini")
        older.fold(newer)
        #expect(older.sessions["mini//web"]?.tag.value == .red)
        #expect(older.sessions["mini//web"]?.seen == 100)
        #expect(older.sessions["mini//web"]?.seenScreen == "a")
        #expect(older.open == Stamped("mini//web", at: 5))
        #expect(older.lines == 5)
        #expect(older.read?.cursor.end == 200)
    }

    @Test func absorbStartsOverOnAWholeReadAndFoldsIncrements() {
        var folded: StateLog.SharedState?
        let whole = StateLog.parse(Self.log(["tag~|~/web~|~blue~|~60"], end: 100), host: "mini")
        #expect(StateLog.absorb(whole, into: &folded)?.lines == 1)

        // Nothing new: only the cursor moves, and there's nothing to merge.
        let quiet = StateLog.parse(Self.log([], end: 100, from: 100), host: "mini")
        #expect(StateLog.absorb(quiet, into: &folded) == nil)
        #expect(folded?.read?.from == 100)

        let more = StateLog.parse(Self.log(["tag~|~/web~|~red~|~70"], end: 150, from: 100), host: "mini")
        let merged = StateLog.absorb(more, into: &folded)
        #expect(merged?.lines == 2)
        #expect(merged?.sessions["mini//web"]?.tag.value == .red)
        #expect(folded?.read?.cursor.end == 150)

        // Read whole again (the file was folded): it replaces what was read.
        let again = StateLog.parse(Self.log(["icon~|~/web~|~x~|~1"], inode: "43", end: 20), host: "mini")
        #expect(StateLog.absorb(again, into: &folded)?.lines == 1)
        #expect(folded?.sessions["mini//web"]?.tag.isSet == false)
    }

    @Test func absorbWithoutALog() {
        var folded: StateLog.SharedState?
        let none = StateLog.parse("", host: "mini")
        // The first time, merged once so marks from before syncing get offered.
        #expect(StateLog.absorb(none, into: &folded) != nil)
        folded = StateLog.parse(Self.log(["tag~|~/web~|~blue~|~60"]), host: "mini")
        #expect(StateLog.absorb(none, into: &folded) == nil)
        #expect(folded == nil)
    }

    /// The end of a log never read from the start is used, but counts no lines toward folding.
    @Test func absorbAPartWithoutTheStart() {
        var folded: StateLog.SharedState?
        let part = StateLog.parse(Self.log(["tag~|~/web~|~blue~|~60"], end: 200, from: 100), host: "mini")
        let used = StateLog.absorb(part, into: &folded)
        #expect(used?.lines == 0)
        #expect(used?.sessions["mini//web"]?.tag.value == .blue)
        #expect(folded == nil)
    }

    @Test func mergeAdoptsOnlyNewerMarks() {
        let marks = SessionMarks(defaults: Self.defaults())
        let log = StateLog(hosts: HostStore(), marks: marks)
        marks.setTag(.green, for: "elsewhere//web")
        let local = marks["elsewhere//web"].tag.at
        log.merge(StateLog.parse(Self.log([
            "tag~|~/web~|~blue~|~\(Int(local) - 100)",
            "group~|~/web~|~Work~|~10",
            "hide~|~/api~|~1~|~20",
        ]), host: "elsewhere"), host: "elsewhere")
        #expect(marks.tags["elsewhere//web"] == .green)
        #expect(marks.groups["elsewhere//web"] == "Work")
        #expect(marks.hidden == ["elsewhere//api"])
    }

    /// A start noted in the app reads back as the origin, as `swarm new`'s does.
    @Test func aStartLineReadsBackAsItsOrigin() {
        let line = StateLog.fromLine("mini//child", origin: "mini//origin", at: 500)
        let shared = StateLog.parse("@L~|~1~|~10~|~0\n@S~|~" + line, host: "mini")
        #expect(shared.from["mini//child"] == Stamped("mini//origin", at: 500))
    }

    @Test func shareOrderBroadcastsWithMonotonicTimestamps() {
        let marks = SessionMarks(defaults: Self.defaults())
        var sent: [String] = []
        marks.shareAll = { sent.append($0) }
        marks.order = ["mini//a", "mini//b"]
        marks.shareOrder()
        let firstAt = marks.orderAt
        marks.order = ["mini//b", "mini//a"]
        marks.shareOrder()
        #expect(sent.count == 2)
        #expect(marks.orderAt >= firstAt + 1)
    }
}
