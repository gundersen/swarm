import Foundation
import Testing
@testable import Swarm

/// Telling that a file on the host changed, from its modification time and size.
struct FileStampTests {
    private let t = Date(timeIntervalSince1970: 1_000)

    @Test func aLaterTimeIsAChange() {
        #expect(FileStamp(modified: t.addingTimeInterval(1), size: 10).differs(from: FileStamp(modified: t, size: 10)))
    }

    @Test func theSameSecondAtAnotherSizeIsAChange() {
        #expect(FileStamp(modified: t, size: 12).differs(from: FileStamp(modified: t, size: 10)))
    }

    @Test func theSameTimeAndSizeIsNot() {
        #expect(!FileStamp(modified: t, size: 10).differs(from: FileStamp(modified: t, size: 10)))
        #expect(!FileStamp(modified: t, size: nil).differs(from: FileStamp(modified: t, size: 10)))
    }
}
