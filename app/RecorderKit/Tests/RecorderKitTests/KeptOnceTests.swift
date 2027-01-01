import XCTest
@testable import RecorderKit

/// What the runs with no screen told once, kept between runs in a store handed in (`KeptOnce`).
final class KeptOnceTests: XCTestCase {
    /// A store in memory, as a platform's settings would keep it.
    private final class Store: KeptData, @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [String: Data] = [:]
        func data(forKey key: String) -> Data? { lock.withLock { kept[key] } }
        func set(_ data: Data, forKey key: String) { lock.withLock { kept[key] = data } }
        func removeData(forKey key: String) { lock.withLock { kept[key] = nil } }
    }

    func testWhatIsKeptIsReadBackAndEachDeviceHasItsOwn() {
        let store = Store()
        let told = ToldOnce(stop: .another, rows: ["recorder|a", "recorder|b"],
                            registration: Date(timeIntervalSince1970: 1_800_000_000))
        KeptOnce.recorder(in: store).keep(told)
        XCTAssertEqual(KeptOnce.recorder(in: store).read(), told)
        XCTAssertNil(KeptOnce.television(in: store).read(), "the television's is kept apart")
        XCTAssertEqual(KeptOnce.recorder(in: store).reading(), told)
        XCTAssertNotNil(store.data(forKey: KeptOnce.recorderKey))
    }

    func testNothingKeptOrNothingReadableIsNothingTold() {
        let store = Store()
        let kept = KeptOnce.television(in: store)
        XCTAssertNil(kept.read())
        XCTAssertEqual(kept.reading(), ToldOnce())
        store.set(Data("not JSON".utf8), forKey: KeptOnce.televisionKey)
        XCTAssertNil(kept.read())
        XCTAssertEqual(kept.reading(), ToldOnce())
    }

    /// What a version whose recorder's rows had no slot in front kept is read under the ids those rows have now, so
    /// that a row it told of is not told of again after the update, and the warning about it is not taken away while
    /// it waits. Reading writes nothing, and the television's rows, which always had theirs, are read as they are.
    func testARowToldOfBeforeTheUpdateIsNotToldOfAgainAfterIt() throws {
        let store = Store()
        let row = pending(start: Date(timeIntervalSince1970: 1_790_000_000))
        let before = try JSONEncoder().encode(ToldOnce(rows: ["2/1064/12575", "2/1025/2027-01-15T19:00:00+09:00"]))
        store.set(before, forKey: KeptOnce.recorderKey)

        let told = KeptOnce.recorder(in: store).reading()
        XCTAssertEqual(told.rows, ["recorder|2/1064/12575", "recorder|2/1025/2027-01-15T19:00:00+09:00"])
        XCTAssertEqual(store.data(forKey: KeptOnce.recorderKey), before, "reading wrote")

        let now = row.request.start - 3600, nextRun = row.request.start + 3600
        let (notices, kept) = told.after(.sent(PendingQueue.Outcome(slot: .recorder)), waiting: [row],
                                         before: nextRun, now: now, naming: nil, words: .recorder)
        XCTAssertNil(notices.notYet, "the row was told of twice")
        XCTAssertFalse(notices.withdrawsNotYet)
        XCTAssertEqual(kept.rows, [row.id])
        XCTAssertNil(told.afterTheScreensSent(waiting: [row], now: now, words: .recorder),
                     "the warning was taken away from a row that still waits")

        let televisions = ToldOnce(rows: ["tv|2/1064/12575", "tv|viewing|2/1064/12575"])
        KeptOnce.television(in: store).keep(televisions)
        XCTAssertEqual(KeptOnce.television(in: store).read(), televisions)
    }

    func testForgettingTakesItAway() {
        let store = Store()
        let kept = KeptOnce.recorder(in: store)
        kept.keep(ToldOnce(stop: .disk))
        kept.forget()
        XCTAssertNil(kept.read())
        XCTAssertNil(store.data(forKey: KeptOnce.recorderKey))
    }
}
