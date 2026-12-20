import Foundation
import Testing
@testable import Swarm

/// A session that ends and starts again under its name: the old one's marks go, and a mark
/// another device set on the new one stays, on this device and in the line shared.
@MainActor
struct RebornMarksTests {
    private static func session(created: Double) -> TmuxSession {
        TmuxSession(host: "mini", socket: nil, name: "swarm", windows: 1, attached: false,
                    activity: Date(timeIntervalSince1970: created), created: Date(timeIntervalSince1970: created),
                    command: "zsh", path: "~", tail: ["$ "])
    }

    private static func marks() -> SessionMarks {
        let name = "swarm.tests.reborn.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return SessionMarks(defaults: defaults)
    }

    @Test func keepsATagSetOnTheNewSession() {
        let marks = Self.marks()
        let old = Self.session(created: 1000)
        _ = marks.noteScan([old], host: "mini")
        marks.setTag(.navy, for: old.id, at: 1100)

        // Asleep while the session ended and started again; another device tagged the new one.
        var theirs = Marks()
        theirs.tag = Stamped(.seafoam, at: 2100)
        marks.adopt([old.id: theirs])
        var shared: [String] = []
        marks.share = { _, line in shared.append(line) }
        let reborn = marks.noteScan([Self.session(created: 2000)], host: "mini")

        #expect(reborn == [old.id])
        #expect(marks.tags[old.id] == .seafoam)
        #expect(!shared.contains { $0.hasPrefix("tag~") })
    }

    @Test func clearsTheOldTagDatedAtTheNewSessionsStart() {
        let marks = Self.marks()
        let old = Self.session(created: 1000)
        _ = marks.noteScan([old], host: "mini")
        marks.setTag(.navy, for: old.id, at: 1100)

        var shared: [String] = []
        marks.share = { _, line in shared.append(line) }
        _ = marks.noteScan([Self.session(created: 2000)], host: "mini")

        #expect(marks.tags[old.id] == nil)
        // Dated at the start, a tag set on the new session in another device's log still wins.
        #expect(shared.contains(StateLog.tagLine(old.id, tag: nil, at: 1995)))
    }

    @Test func keepsItsPlaceInAnOrderSetSinceItStarted() {
        let marks = Self.marks()
        let old = Self.session(created: 1000)
        _ = marks.noteScan([old], host: "mini")
        marks.order = [old.id, "mini//a", "mini//b"]

        // Another device put the new session second after it started.
        marks.adoptOrder(StateLog.Order(ids: ["mini//a", old.id, "mini//b"], placed: [old.id], at: 2100))
        _ = marks.noteScan([Self.session(created: 2000)], host: "mini")

        #expect(marks.order == ["mini//a", old.id, "mini//b"])
        #expect(marks.placed.contains(old.id))
    }

    @Test func leavesTheOldPlaceWhenTheOrderIsOlder() {
        let marks = Self.marks()
        let old = Self.session(created: 1000)
        _ = marks.noteScan([old], host: "mini")
        marks.adoptOrder(StateLog.Order(ids: ["mini//a", old.id], placed: [old.id], at: 1100))
        _ = marks.noteScan([Self.session(created: 2000)], host: "mini")

        #expect(marks.order == ["mini//a"])
        #expect(!marks.placed.contains(old.id))
    }

    @Test func detectsUnambiguousSessionRenamesByCreationTime() {
        func make(_ name: String, created: Double, socket: String? = nil) -> TmuxSession {
            TmuxSession(host: "mini", socket: socket, name: name, windows: 1, attached: false,
                        activity: Date(timeIntervalSince1970: created), created: Date(timeIntervalSince1970: created),
                        command: "zsh", path: "~", tail: ["$ "])
        }
        let old = make("old", created: 1000)
        let renamed = make("new", created: 1000)
        let steady = make("keep", created: 2000)
        let detected = SessionStore.detectedRenames(from: [old, steady], to: [renamed, steady])
        #expect(detected.count == 1)
        #expect(detected.first?.old == old.id)
        #expect(detected.first?.new == renamed.id)

        // Different tmux sockets never pair even with the same creation time.
        #expect(SessionStore.detectedRenames(from: [make("a", created: 1000, socket: "s1")],
                                             to: [make("b", created: 1000, socket: "s2")]).isEmpty)

        // Two sessions created in the same second stay unpaired.
        #expect(SessionStore.detectedRenames(from: [make("a", created: 1000), make("b", created: 1000)],
                                             to: [make("c", created: 1000), make("d", created: 1000)]).isEmpty)
    }

    @Test func newSessionTerminalReconnectsWithAttachOnly() {
        let host = Host(name: "mini", address: "mini", user: "me")
        let registry = TerminalRegistry()
        let (terminal, _) = registry.newSession(name: "api", directory: "~/api", run: "agy", host: host, fontSize: 13)
        #expect(terminal.command.contains("new-session"))
        #expect(!terminal.reconnectCommand.contains("new-session"))
        #expect(terminal.reconnectCommand.contains("attach -t '=api'"))
    }

    @Test func migrateReplacesMarksOfClosedEarlierSessionWithSameName() {
        let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
        let marks = SessionMarks(defaults: defaults)
        let closed = TmuxSession(host: "mini", name: "swarm", windows: 1, attached: false,
                                 activity: Date(timeIntervalSince1970: 1000), created: Date(timeIntervalSince1970: 1000),
                                 command: "zsh", path: "~", tail: ["old"])
        let renamed = TmuxSession(host: "mini", name: "swarm-new", windows: 1, attached: false,
                                  activity: Date(timeIntervalSince1970: 2050), created: Date(timeIntervalSince1970: 2000),
                                  command: "agy", path: "~", tail: ["new"])
        _ = marks.noteScan([closed], host: "mini")
        marks.setUnread(999, for: closed.id, at: 1010)
        // Closed session disappears, leaving its born time and marks behind; a new session starts.
        _ = marks.noteScan([renamed], host: "mini")
        marks.setTag(.blue, for: renamed.id, at: 2020)

        marks.migrate(renamed.id, to: closed.id, host: "mini")

        #expect(marks[closed.id].born == 2000)
        #expect(marks[closed.id].unread.value == nil)
        #expect(marks[closed.id].tag.value == .blue)
    }
}
