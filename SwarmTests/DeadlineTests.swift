import Foundation
import Testing
@testable import Swarm

/// Work with a time limit gives up on work that never ends.
struct DeadlineTests {
    @Test func returnsWorkThatFinishes() async throws {
        #expect(try await Deadline.run(within: .seconds(5)) { 42 } == 42)
    }

    @Test func givesUpOnWorkThatNeverEnds() async {
        await #expect(throws: Deadline.Missed.self) {
            try await Deadline.run(within: .milliseconds(100)) { () async throws -> Int in
                await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in }
                return 0
            }
        }
    }
}
