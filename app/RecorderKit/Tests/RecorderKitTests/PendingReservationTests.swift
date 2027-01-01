import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The queue of reservations made while the recorder could not be reached.
final class PendingReservationTests: XCTestCase {
    func testTheSameProgrammeQueuedTwiceIsOneReservation() async throws {
        let store = try temporaryStore()
        try await store.queue(pending("最初"))
        try await store.queue(pending("あとから"))

        let back = try await store.pendingReservations()
        XCTAssertEqual(back.count, 1)
        XCTAssertEqual(back.first?.request.title, "あとから", "the later one replaces the earlier")
    }

    /// A reservation waits for one device, and which is part of what it is: the same programme for two
    /// devices is two reservations, each kept, found and removed by itself. Both say their device first, the
    /// recorder's as the television's: one queued by an earlier version, which left it off the recorder's, is brought
    /// to this name as the cache opens (`CacheOfAnEarlierVersionTests`).
    func testTheSameProgrammeWaitsForTwoDevicesAsTwoReservations() async throws {
        let store = try temporaryStore()
        let recorders = pending()
        let televisions = pending(target: DeviceSlot(rawValue: "tv"))
        try await store.queue(recorders)
        try await store.queue(televisions)

        XCTAssertEqual(recorders.id, "recorder|2/1064/12575")
        XCTAssertEqual(televisions.id, "tv|2/1064/12575")
        let back = try await store.pendingReservations()
        XCTAssertEqual(back.sorted { $0.id < $1.id }, [recorders, televisions].sorted { $0.id < $1.id },
                       "each comes back as it went in, down to when it was queued and the device it waits for")

        try await store.removePending(televisions.id)
        expectEqual(try await store.pendingReservations(), [recorders])
    }

    /// A viewing reservation of a programme waits beside the television's recording of it, each kept, found and
    /// removed by itself, and comes back as the kind it went in. The recording's id is the one it always had.
    func testAViewingReservationWaitsBesideTheRecordingOfTheSameProgramme() async throws {
        let store = try temporaryStore()
        let recording = pending(target: .tv)
        var viewing = pending(target: .tv)
        viewing.kind = .viewing
        try await store.queue(recording)
        try await store.queue(viewing)

        XCTAssertEqual(recording.id, "tv|2/1064/12575")
        XCTAssertEqual(viewing.id, "tv|viewing|2/1064/12575")
        let back = try await store.pendingReservations()
        XCTAssertEqual(back.sorted { $0.id < $1.id }, [recording, viewing].sorted { $0.id < $1.id })
        XCTAssertEqual(Set(back.map(\.kind)), [.recording, .viewing])

        try await store.removePending(viewing.id)
        expectEqual(try await store.pendingReservations(), [recording])
    }

    func testAReservationWithoutAProgrammeIdIsKeptByItsTime() async throws {
        let store = try temporaryStore()
        let nine = Date(timeIntervalSince1970: 1_790_000_000)
        try await store.queue(pending(eventID: nil, start: nine))
        try await store.queue(pending(eventID: nil, start: nine.addingTimeInterval(3600)))

        let back = try await store.pendingReservations()
        XCTAssertEqual(back.count, 2, "two times on one channel are two reservations")
        XCTAssertNil(back.first?.request.eventID, "and neither invented a programme id")
    }

    func testWhatTheRecorderRefusedIsRemembered() async throws {
        let store = try temporaryStore()
        let refused = pending()
        try await store.queue(refused)
        try await store.setPendingProblem(refused.id, "このチャンネルは受信できません")

        var back = try await store.pendingReservations()
        XCTAssertEqual(back.first?.problem, "このチャンネルは受信できません")

        try await store.setPendingProblem(refused.id, nil)
        back = try await store.pendingReservations()
        XCTAssertNil(back.first?.problem, "and can be cleared for a retry")
    }
}
