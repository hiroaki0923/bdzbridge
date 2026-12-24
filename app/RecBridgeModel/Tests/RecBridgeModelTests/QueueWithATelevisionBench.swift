import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// What the tests of the phone's queue in a home with a television saved start from: the home, the app's launch
/// with what waits, the rows of each device, and a run with no screen for the television.
@MainActor
class QueueWithATelevisionBench: XCTestCase {
    // MARK: - what the tests set up

    /// A moment of the tests' own, half past noon in Japan on 18 May 2033, a reservation waiting for the
    /// television that starts then, and the overnight run asked for an hour after it: nothing here is told the
    /// time, and at any hour it is run the reservation is not over and starts before the next run.
    static let dueAt = Date(timeIntervalSince1970: 2_000_000_000)

    static let nextRun = dueAt + 3600

    static var dueRow: PendingReservation {
        let request = ReservationRequest(title: "夕方の番組", start: dueAt, durationSec: 1800, repeatCode: "1",
                                         broadcastingType: 2, serviceID: 1024, qualityCode: 100, eventID: 4331)
        return PendingReservation(request: request, serviceName: "サンプルテレビ")
    }

    /// Whether something begun in a task of its own has come back, for a test to look at meanwhile.
    @MainActor
    final class Returned {
        var yes = false
    }

    /// What a run with no screen read of what was told once as its turn came, for a test to look at after.
    final class Read: @unchecked Sendable {
        private let lock = NSLock()
        private var read: ToldOnce?

        var value: ToldOnce? { lock.withLock { read } }

        func note(_ told: ToldOnce?) {
            lock.withLock { read = told }
        }
    }

    /// A home with a recorder and a television the app is registered with, and what a test reaches of it
    /// beside the model: the phone's queue, through a connection of its own, and what stands between the app
    /// and the television, for a test that holds one of its answers.
    struct Home {
        let model: AppModel
        let store: GuideStore
        let television: DemoTV
        let door: HeldTelevision
    }

    /// Opens the app in such a home and waits for nothing. `rows` are in the phone's queue from before, so
    /// that the first connect to each device finds them. The guide is cached, so a connect has none to
    /// fetch. The television receives the station the waiting reservations are on, and holds every request
    /// for `method` when one is named.
    ///
    /// `busyTimeout` is how long the app's writes to its cache wait for another connection's, in
    /// milliseconds, for a test that holds the cache's lock on purpose: the app's own five seconds unless
    /// said. `shaped`: the registration is kept through a store whose saves a test can shape
    /// (`ShapedTVCredentials`), the model's `surroundings.tvCredentials`.
    func launch(with recorder: any HTTPTransport, waiting rows: [PendingReservation] = [],
                        busyTimeout: Int32? = nil, holding method: String? = nil,
                        shaped: Bool = false) async throws -> Home {
        let bench = try aBench()
        if let busyTimeout { bench.storeBusyTimeoutMilliseconds = busyTimeout }
        try await bench.cacheAGuide()
        let store = try GuideStore(path: bench.guidePath)
        for row in rows { try await store.queue(row) }
        let television = DemoTV()
        await television.receives([DemoTV.Station()])
        let door = HeldTelevision(television, holding: false)
        // Whatever a test held is let go as it ends, however it ends. Sendings go one at a time in the whole
        // process: one left held by a test that failed would keep every later test's from its turn.
        addTeardownBlock { await door.letGo() }
        if let method { await door.hold(only: method) }
        let registration = await registered(with: television)
        let model = bench.model(recorder: recorder, television: door,
                                credentials: shaped ? ShapedTVCredentials(registration) : registration)
        await model.start()
        return Home(model: model, store: store, television: television, door: door)
    }

    /// What the recorder's fake on the bench calls the request that makes a reservation.
    static let create = "X_CreateRecordSchedule"

    /// What it calls the one that reads its list, and what the television's calls the one that makes a
    /// reservation.
    static let list = "X_GetRecordScheduleList"

    static let tvCreate = "addSchedule"

    /// A reservation of the test's own making: half an hour on the demo's first channel, in DR and not
    /// repeated, starting so many minutes from now.
    func waiting(_ title: String, startingIn minutes: Double, programme: Int) -> PendingReservation {
        let request = ReservationRequest(title: title, start: Date().addingTimeInterval(minutes * 60),
                                         durationSec: 1800, repeatCode: "1", broadcastingType: 2, serviceID: 1024,
                                         qualityCode: 100, eventID: programme)
        return PendingReservation(request: request, serviceName: "サンプルテレビ")
    }

    /// The same reservation waiting for the television: the channel is the station the invented television
    /// is told it receives (`launch`), under the same name.
    func forTheTelevision(_ row: PendingReservation) -> PendingReservation {
        var row = row
        row.target = .tv
        return row
    }

    /// A reservation waiting for the television on a station its list does not have, three hours ahead:
    /// every sending turns it down, with the reason for that.
    func notListed(_ title: String, programme: Int) -> PendingReservation {
        var row = forTheTelevision(waiting(title, startingIn: 180, programme: programme))
        row.request.serviceID = 1032
        return row
    }

    /// The same reservation as its device turned it down before: with a reason on it, which is what offers
    /// 「もう一度送る」 on its row, held for the hold `hold` names where one is.
    func turnedDown(_ row: PendingReservation, for reason: String,
                    holding hold: PendingReservation.Hold? = nil) -> PendingReservation {
        var row = row
        (row.problem, row.hold) = (reason, hold)
        return row
    }

    /// The station a programme of the cached guide is on, as the invented television lists one it receives.
    func station(of program: GuideProgramRow) -> DemoTV.Station {
        DemoTV.Station(scheme: program.broadcasting == "bs" ? "isdbbs" : "isdbt", serviceID: program.serviceID,
                       name: program.serviceName)
    }

    /// What waits, a row to a line: the programme, the device it waits for, the mode by its code -- 100 is
    /// DR -- and the reason on it.
    func waits(_ rows: [PendingReservation]) -> [String] {
        rows.map { row in
            "\(row.request.eventID ?? 0) for \(row.target.rawValue) in \(row.request.qualityCode), "
                + (row.problem ?? "no reason")
        }
    }
}

/// A run with no screen for the television, as the driver makes it with its client and cache handed in
/// (`TVDriver.sendWithNoScreen`), against what `told` reads and with the next run six hours on, unless a test says
/// otherwise. The television is saved throughout, and the run's task is never cancelled, so that it always hands
/// over what it tells and what to keep: those are what comes back, and a run that kept either back fails the test.
func televisionsRun(
    client: ScalarClient, store: GuideStore, mac: String? = nil,
    told reading: @escaping @Sendable () -> ToldOnce = { ToldOnce() },
    nextRun: Date = Date().addingTimeInterval(6 * 3600),
    tell: @escaping @Sendable (NoScreenNotices, ToldOnce) async -> Void = { _, _ in }
) async -> (sending: NoScreenSending, notices: NoScreenNotices, told: ToldOnce) {
    let (sending, handed) = await TVDriver.sendWithNoScreen(
        client, store: store, knownAs: mac, told: reading, nextRun: nextRun,
        stillSaved: { true }) { notices, told in
        guard let told else { return XCTFail("a run that still had its time had nothing to keep") }
        await tell(notices, told)
    }
    guard let handed, let told = handed.kept else {
        XCTFail("the run handed nothing over: \(sending)")
        return (sending, NoScreenNotices(), ToldOnce())
    }
    return (sending, handed.notices, told)
}
