import Foundation
import Testing
@testable import Swarm

/// The Live Activity's rows: the newest message on top, the rest most pressing first.
@MainActor
struct LiveActivityOrderTests {
    private func row(_ name: String, _ kind: SwarmActivity.Row.Kind) -> SwarmActivity.Row {
        .init(kind: kind, name: name, detail: "\(name) says")
    }

    @Test func theNewestMessageGoesOnTop() {
        let t = Date(timeIntervalSince1970: 1_000)
        let rows = LiveStatus.newestFirst([(row("asks", .waiting), t), (row("done", .fresh), t.addingTimeInterval(5)),
                                           (row("busy", .working), t.addingTimeInterval(60))])
        #expect(rows.map(\.name) == ["busy", "asks", "done"])
    }

    @Test func noRowsNoOrder() {
        #expect(LiveStatus.newestFirst([]).isEmpty)
    }
}
