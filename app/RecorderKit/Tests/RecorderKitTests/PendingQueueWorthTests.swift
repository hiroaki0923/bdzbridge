import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// Whether there is anything in the queue worth reaching the recorder for, which the Shortcuts action asks
/// before it wakes one.
final class PendingQueueWorthTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    func testOneStillToComeOrOnAirIsWorthSending() {
        XCTAssertTrue(PendingQueue.hasSomethingToSend([pending(start: now.addingTimeInterval(3600))], now: now))
        XCTAssertTrue(PendingQueue.hasSomethingToSend([pending(start: now.addingTimeInterval(-600))], now: now))
        // Ending this very second still counts, as it does for the flush.
        XCTAssertTrue(PendingQueue.hasSomethingToSend([pending(start: now.addingTimeInterval(-3600))], now: now))
    }

    func testNothingRefusedOnlyAndFinishedOnlyAreNot() {
        XCTAssertFalse(PendingQueue.hasSomethingToSend([], now: now))
        XCTAssertFalse(PendingQueue.hasSomethingToSend(
            [pending(start: now.addingTimeInterval(3600), problem: "断られました")], now: now))
        XCTAssertFalse(PendingQueue.hasSomethingToSend([pending(start: now.addingTimeInterval(-7200))], now: now))
        // Nor one that ended a second ago: a programme ends its length after it starts, and no later.
        XCTAssertFalse(PendingQueue.hasSomethingToSend([pending(start: now.addingTimeInterval(-3601))], now: now))
    }

    func testOneWorthSendingAmongOthersIsEnough() {
        XCTAssertTrue(PendingQueue.hasSomethingToSend(
            [pending(start: now.addingTimeInterval(-7200)),
             pending(start: now.addingTimeInterval(3600), problem: "断られました"),
             pending(start: now.addingTimeInterval(7200))], now: now))
    }

    /// What waits for another device is nothing the recorder would be sent, so it is not woken for it.
    func testWhatWaitsForAnotherDeviceIsNotWorthReachingTheRecorderFor() {
        let elsewhere = pending(start: now.addingTimeInterval(3600), target: DeviceSlot(rawValue: "tv"))
        XCTAssertFalse(PendingQueue.hasSomethingToSend([elsewhere], now: now))
        XCTAssertTrue(PendingQueue.hasSomethingToSend([elsewhere, pending(start: now.addingTimeInterval(3600))],
                                                      now: now))
    }

    /// Asked for a device by name, it is that device's rows that count and no other's, by the same rule: one
    /// that has not been refused and whose programme is not over.
    func testWhatWaitsForADeviceIsWorthReachingThatDeviceFor() {
        let televisions = pending(start: now.addingTimeInterval(3600), target: .tv)
        XCTAssertTrue(PendingQueue.hasSomethingToSend([televisions], for: .tv, now: now))
        XCTAssertFalse(PendingQueue.hasSomethingToSend([televisions], for: .recorder, now: now))
        XCTAssertFalse(PendingQueue.hasSomethingToSend([pending(start: now.addingTimeInterval(3600))], for: .tv,
                                                       now: now), "the recorder's is not the television's")
        XCTAssertFalse(PendingQueue.hasSomethingToSend(
            [pending(start: now.addingTimeInterval(3600), problem: "断られました", target: .tv),
             pending(start: now.addingTimeInterval(-7200), target: .tv)], for: .tv, now: now))
    }
}
