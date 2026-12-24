import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The reservations that wait on the phone for the recorder to answer, where what is tried is the model's part:
/// what the screens show as a pull-down, a connect, a waking's attach and a row sent again send them -- the
/// strip's report, the programme marked as reserved, the rows shown as waiting with their reasons, the line while
/// one is out -- what a reservation with nowhere to be kept says, what a delete of one the recorder lists says
/// and leaves on screen, and how the strip counts the ones held for another recorder. The deletes of a waiting row
/// in a home with a television saved are `WaitingRowDeleteTests`'.
///
/// The steps themselves -- what a sending, a row sent again and a delete of a waiting row ask of the recorder and
/// in what order, and what a refusal, silence, a check and another recorder's arrival beside one leave on the
/// phone and say -- are held in the package (`RecorderWhatWaitsTests`, `PendingQueueTests`, `OneRowTests`,
/// `WhyARowIsHeldTests`), and the sentences a sending comes to, each way a row can go and in their order, in
/// `QueueSentenceTests` and `StripReportTests`.
///
/// Each test pins what the app does, and where that is not what anybody would choose, says so. A test asks only
/// what a screen asks and reads only what a screen reads. What is said of a sending is compared with the bench's
/// own words (`Said`): a rewording is one edit, there. With a television saved the sentences name the device
/// (`QueueWithATelevisionTests`); here there is none, and they are the ones a home with a recorder alone has always
/// read.
@MainActor
final class QueueTests: XCTestCase {
    // MARK: - sending what waits

    /// What a pull-down and a row sent again leave on screen, the recorder connected. A pull-down with nothing
    /// waiting says nothing on the strip; one that sends a row says so there, the programme is marked as
    /// reserved, and the row is no longer shown as waiting; one with nothing but a row turned down before shows
    /// that row with its reason, and leaves the strip's last line where it was.
    ///
    /// A row sent again has the sending's line up while it is out, and the recorder in play cannot be changed
    /// meanwhile. One the recorder turns down again shows the recorder's reason on its row and is said on the
    /// strip after what was there, and nothing is said on the failure line. Leaving the app takes the strip's
    /// line away: it was for that visit. What is sent and read, and what is kept on the phone, are the driver's,
    /// held in the package (`RecorderWhatWaitsTests`).
    func testWhatAPullDownAndARowSentAgainLeaveOnScreen() async throws {
        let (bench, recorder, model) = try await connectedHome()
        let store = try GuideStore(path: bench.guidePath)
        let programmes = try await programmesNotReserved(model, 2)
        let (taken, refused) = (programmes[0], programmes[1])

        // Nothing waiting.
        await model.refreshReservations()
        XCTAssertNil(model.flushReport, "the strip says something of a queue with nothing in it")

        // One waiting.
        try await store.queue(waiting(for: taken))
        await model.refreshReservations()
        XCTAssertEqual(model.flushReport, Said.sent(taken.title))
        XCTAssertNotNil(model.reservation(for: taken), "the programme is not marked as reserved")
        XCTAssertTrue(model.pending.isEmpty, "what was sent is still shown as waiting")

        // One the recorder turned down before: nothing new to say.
        let reason = "前に断られた理由"
        try await store.queue(waiting(for: refused, problem: reason))
        await model.refreshReservations()
        XCTAssertEqual(model.flushReport, Said.sent(taken.title), "a sending with nothing to say changed the strip")
        let row = try XCTUnwrap(model.pending(for: refused), "the reservation turned down before is not shown")
        XCTAssertEqual(row.problem, reason)

        // The reader asks for it again, and the recorder turns it down again: 831, a channel it cannot receive.
        leaveALine(on: model)
        let count = await recorder.heard.count
        await recorder.answer(Kind.create, with: .fault(831))
        await recorder.hold(only: Kind.create)
        let asking = Task { await model.resend(row) }
        try await until("what waits never got to the recorder") {
            await recorder.heard(since: count).contains(Kind.create)
        }
        XCTAssertEqual(model.busy, RecorderDriver.sendingLine)
        XCTAssertFalse(model.canChangeRecorder, "another recorder could be chosen with what waits being sent")
        await recorder.letGo()
        _ = await asking.value

        XCTAssertEqual(reasons(model.pending), [row.id: Said.fault(831, Kind.create)],
                       "the row on screen does not say why")
        XCTAssertEqual(model.flushReport, Said.sent(taken.title) + "。" + Said.refused(refused.title))
        XCTAssertEqual(model.problem(for: .recorder), lineLeft, "the queue's refusal went on the failure line")
        XCTAssertNil(model.busy)

        model.wentToBackground()
        XCTAssertNil(model.flushReport, "the strip's line outlived the visit it was for")
    }

    /// The order of a connect. What waits is sent inside the attach, which reads nothing after it; then the
    /// reservations are read, once, before a guide that is behind is fetched -- the guide marks what is already
    /// set to record from that list, the reservation just made among them. Nothing of the guide is asked for
    /// before that read.
    ///
    /// The strip's sentence is to name the device.
    func testAConnectSendsWhatWaitsThenReadsTheReservationsThenTheGuide() async throws {
        let bench = try aBench()
        // No guide in the cache, so every type of it is behind; and so the reservation is of the test's making.
        let morning = waiting("朝の番組", startingIn: 120, programme: 4321)
        try await GuideStore(path: bench.guidePath).queue(morning)
        let recorder = NamedRecorder(1)
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await untilConnected(model)

        // Of everything a connect asks, what this is about: the reservation, the list, and the guide's files.
        let heard = await recorder.heard.filter { $0 == Kind.create || $0 == Kind.list || $0.hasPrefix(Kind.guide) }
        XCTAssertEqual(Array(heard.prefix(3)), [Kind.list, Kind.create, Kind.list],
                       "what waits is sent, and the reservations are read once, before the guide")
        let afterwards = heard.dropFirst(3)
        XCTAssertFalse(afterwards.isEmpty, "the guide was meant to be behind, and so to be fetched")
        XCTAssertTrue(afterwards.allSatisfy { $0.hasPrefix(Kind.guide) },
                      "something was sent or read once the guide was being fetched: \(heard)")
        XCTAssertEqual(model.flushReport, Said.sent(morning.request.title))
        XCTAssertTrue(model.pending.isEmpty, "what was sent is still shown as waiting")
        XCTAssertTrue(model.reservations.contains { $0.eventID == morning.request.eventID },
                      "the reservation made is not in the list on screen")
    }

    /// The check before an operation that wakes the recorder -- silent to its probe, with a MAC kept -- has
    /// what waits sent by the waking's attach, outside any connect, and nothing reads the list after that
    /// attach but the sending itself: so it does, after a round that made something. The row made is on screen
    /// as a reservation, the strip says it was sent, and its programme is no longer offered the recorder.
    func testASendingInTheAttachOfACheckThatWokeTheRecorderReadsTheListAfter() async throws {
        let (bench, recorder, model) = try await connectedHome(wakeable: true)
        let store = try GuideStore(path: bench.guidePath)
        let program = try await programmesNotReserved(model, 1)[0]
        try await store.queue(try waiting(for: program))
        await model.loadPending()
        XCTAssertEqual(model.destinations(for: program), [], "a programme waiting was offered the recorder again")
        let count = await recorder.heard.count
        await recorder.goQuiet(on: Kind.description)

        expectTrue(await makeSure(model), "the recorder was not woken")

        let heard = await recorder.heard(since: count)
        XCTAssertEqual(heard.filter { $0 == Kind.create }.count, 1, "what waits was not sent once: \(heard)")
        XCTAssertNil(model.pending(for: program), "what waited was not sent")
        XCTAssertNotNil(model.reservation(for: program), "the reservation made is not on screen")
        XCTAssertEqual(model.destinations(for: program), [], "a programme the recorder holds was offered it again")
        XCTAssertEqual(model.flushReport, Said.sent(program.title))
    }

    /// A row sent again, its create held while another recorder answers a connect beside it, and then met by
    /// silence: what the screens are left with. It may have been made on the recorder let go of, and the answer
    /// and the failure line say so; the newcomer is not given up on; and the row is shown held for the recorder
    /// before, as the newcomer's arrival wrote. What a row sent again across such an arrival comes to, row by row
    /// and answer by answer, is the driver's, held in the package (`RecorderWhatWaitsTests`).
    func testARowSentAgainAcrossAnotherRecordersArrivalIsAnsweredForTheRecorderLetGoOf() async throws {
        let (bench, recorder, model) = try await connectedHome()
        addTeardownBlock { await recorder.letGo() }
        let row = try waiting(for: try await programmesNotReserved(model, 1)[0], problem: "この局は録画できません")
        try await GuideStore(path: bench.guidePath).queue(row)
        await model.loadPending()
        let before = await recorder.asked
        await recorder.hold(only: Kind.create)
        let asking = Task { await model.sendAgain(row) }
        try await until("the row never got to the recorder") {
            await recorder.asked(Kind.create, since: before) == 1
        }

        await recorder.become(2)
        await model.connect()
        // And the newcomer's guide, which its connect started and did not wait for.
        try await until("the newcomer's guide was never fetched") { !isConnecting(model) }
        XCTAssertEqual(model.info?.udn, NamedRecorder.udn(2), model.problem(for: .recorder) ?? "no reason given")
        leaveALine(on: model)
        await recorder.goQuiet(on: Kind.create)
        await recorder.letGo()
        let came = try await within(10, "the row sent again never came back") { await asking.value }
        try await untilIdle(model)

        XCTAssertEqual(came, .notDone(Said.mayHaveArrived))
        XCTAssertEqual(model.problem(for: .recorder), Said.mayHaveArrived)
        XCTAssertFalse(model.gaveUp, "the newcomer was given up on")
        XCTAssertEqual(reasons(model.pending), [row.id: Said.heldForAnotherRecorder],
                       "the row is not shown held for the recorder before")
    }

    // MARK: - one that cannot be kept

    /// A reservation with nowhere to be kept -- a folder stands where the cache's database would be, so that it
    /// cannot be opened -- has been made nowhere: the answer is no, with the reason the driver gives, nothing on
    /// screen says it is waiting, and no connect was set going. What is said where the cache is there and cannot
    /// be written, and that a reservation written is kept whatever reading it back would come to, are the
    /// driver's, held in the package (`RecorderReservingTests`).
    func testAReservationThatCannotBeKeptOnThePhoneIsNotSaidToBeWaiting() async throws {
        let bench = try aBench()
        try FileManager.default.createDirectory(atPath: bench.guidePath, withIntermediateDirectories: true)
        let model = bench.model(recorder: SilentRecorder())
        let start = Date().addingTimeInterval(2 * 3600)
        let program = GuideProgramRow(broadcasting: "td", serviceID: 0x400, serviceName: "サンプル総合", eventID: 0x311f,
                                      start: start, end: start.addingTimeInterval(1800), title: "サンプル番組",
                                      summary: "", extended: "", genres: [], copyControl: 0, parental: 0,
                                      isReference: false, referenceServiceID: nil, referenceEventID: nil)

        expectFalse(await reserveOnTheRecorder(model, program, quality: "DR", repeating: "none"),
                    "a reservation with nowhere to be saved is said to have been kept")
        XCTAssertEqual(whyNotJustNow(model), PendingQueue.noCache)
        XCTAssertNil(keptJustNow(model))
        XCTAssertTrue(model.pending.isEmpty)
        XCTAssertEqual(bench.clientsMade, 0, "a connect was set going with no cache to connect over")
    }

    // MARK: - deleting a waiting row

    /// A waiting row deleted while the recorder lists a reservation that answers for it -- a create the recorder
    /// took whose answer was lost, made here beside the app -- is said to have been made, in the sentence for a
    /// row a sending made before its delete; the list read for it is the one on screen, and the row is no longer
    /// shown as waiting. Which rows a listed reservation answers for, and what the delete asks, are the driver's,
    /// held in the package (`RecorderWhatWaitsTests`).
    func testADeleteOfAWaitingRowTheRecorderListsSaysItWasMade() async throws {
        let (bench, recorder, model) = try await connectedHome()
        let program = try await programmesNotReserved(model, 1)[0]
        let lost = try waiting(for: program, problem: Said.heldAfterSilence, holding: .afterSilence)
        try await GuideStore(path: bench.guidePath).queue(lost)
        try await aClient(of: recorder).create(lost.request)
        await model.loadPending()

        expectEqual(await model.deleteWaiting(lost), Said.madeBeforeItsDelete(lost.request.title),
                    "a reservation the recorder holds was said to be deleted")
        XCTAssertNotNil(model.reservation(for: program), "the list read for the delete is not on screen")
        XCTAssertNil(model.pending(for: program), "the row made is still shown as waiting")
    }

    // MARK: - what the strip says

    /// How many reservations the strip says are held for another recorder: at the first connect, the rows an
    /// earlier launch left held for that (`PendingReservation.Hold.forAnotherRecorder`), and not a row with any
    /// other reason; once another recorder has answered, every row, which its arrival holds, the count put in the
    /// place of the one before. How the rows are held and counted, and how the count goes before what a sending
    /// said, are the package's (`RecorderDriverTests`, `StripReportTests`).
    func testWhatIsHeldForAnotherRecorderIsCountedByWhatTheRowsAreHeldFor() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let store = try GuideStore(path: bench.guidePath)
        let recorder = NamedRecorder(1)
        let model = bench.model(recorders: [Bench.host: recorder])
        // Held until the reservations are in the queue, so that the first connect finds them waiting.
        await recorder.hold()
        await model.start()
        let written: [(String, PendingReservation.Hold?)] = [(Said.heldForAnotherRecorder, .forAnotherRecorder),
                                                             (Said.heldForAnotherRecorder, .forAnotherRecorder),
                                                             ("受信できないチャンネルです", nil)]
        for (skipping, (reason, hold)) in written.enumerated() {
            try await store.queue(waiting(for: try await aProgramme(model, skipping: skipping), problem: reason,
                                          holding: hold))
        }
        await recorder.letGo()
        try await untilConnected(model)

        XCTAssertEqual(model.pending.count, written.count)
        XCTAssertEqual(model.flushReport, Said.heldBack(2),
                       "what an earlier launch left held is not counted, or what was turned down is counted too")

        await recorder.become(2)
        await model.connect()
        try await untilIdle(model)
        XCTAssertEqual(model.info?.udn, NamedRecorder.udn(2), model.problem(for: .recorder) ?? "no reason given")
        XCTAssertEqual(model.flushReport, Said.heldBack(3), "the rows the newcomer's arrival held are not counted")
    }

    // MARK: - what the tests put in the queue

    /// A reservation of `program` as the app queues one, held with `problem` when one is given, for the hold
    /// `hold` names, or turned down before where none is named.
    private func waiting(for program: GuideProgramRow, problem: String? = nil,
                         holding hold: PendingReservation.Hold? = nil) throws -> PendingReservation {
        let request = try XCTUnwrap(ReservationRequest(program: program, quality: "DR", repeating: "none"))
        return PendingReservation(request: request, serviceName: program.serviceName, problem: problem, hold: hold)
    }

    /// One of the test's own making, for where there is no guide to take a programme from: half an hour on the
    /// demo's first channel, in DR and not repeated, starting so many minutes from now.
    private func waiting(_ title: String, startingIn minutes: Double, programme: Int) -> PendingReservation {
        let request = ReservationRequest(title: title, start: Date().addingTimeInterval(minutes * 60),
                                         durationSec: 1800, repeatCode: "1", broadcastingType: 2, serviceID: 1024,
                                         qualityCode: 100, eventID: programme)
        return PendingReservation(request: request, serviceName: "サンプルテレビ")
    }

    /// What is written on each of the rows waiting, by the row: its reason, and nothing where it has none. Which
    /// rows there are and what each says, in one comparison and whatever order they come in.
    private func reasons(_ rows: [PendingReservation]) -> [String: String] {
        Dictionary(rows.map { ($0.id, $0.problem ?? "") }, uniquingKeysWith: { first, _ in first })
    }
}

// MARK: - what the tests ask for

/// What the recorder is asked, as its fake on the bench names a kind of request. Named once: a name misspelt in
/// a test that looks for nothing having been asked would pass.
private enum Kind {
    /// The reservations' list, read when asked for, by a connect, and after something waiting was made.
    static let list = "X_GetRecordScheduleList"
    static let create = "X_CreateRecordSchedule"
    /// What a connect asks first, and the check before an operation.
    static let description = "description.xml"
    /// What the name of each of the guide's files begins with.
    static let guide = "EPG_"
}
