import Foundation
import RecorderKit
import XCTest
@testable import RecBridgeModel

/// What holds back a button of a programme's sheet and of a reservation's sheet, as the sheets have it: each
/// device's work holds its own buttons and not the other's, a waking holds the recorder's reservation's buttons and
/// not 録画予約する, and a request of the programme's sheet's own that is out holds whatever would cross it and no
/// delete. Each rule is looked at in a state that holds it and in one that does not. 削除する under a recording's
/// question is held in `TVTitlesTests`, whose home has the recordings of both devices.
@MainActor
final class SheetHoldsTests: XCTestCase {
    /// A home with both devices connected, neither at work: a recorder that answers, and the demo's television,
    /// switched on and receiving every station of the guide, behind a door that holds what a test says.
    private func atHome() async throws -> (recorder: NamedRecorder, door: HeldTelevision, model: AppModel) {
        let bench = try aBench()
        bench.letTheLooksGo()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        let television = DemoLineUp.television()
        let door = HeldTelevision(television, holding: false)
        addTeardownBlock {
            await recorder.letGo()
            await door.letGo()
        }
        let credentials = await registered(with: television)
        let model = bench.model(recorder: recorder, television: door, credentials: credentials)
        await model.start()
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await until("a device was still busy after the connects") {
            !model.isBusy(for: .tv) && !model.isBusy(for: .recorder)
        }
        return (recorder, door, model)
    }

    /// What the reader does with what is up: the button that does something, or the one that closes, and then it
    /// goes from the screen, as the screen takes it down after either.
    private func press(_ sheet: ProgramSheetState, acting: Bool) throws {
        let asked = try XCTUnwrap(sheet.ask, "nothing was up to press")
        if acting { sheet.act(on: asked) } else { sheet.close(asked) }
        sheet.askClosed()
    }

    /// Looks at the sheets with `look` while the recorder works -- a read of its recordings, held at the recorder --
    /// and then lets the read go and waits for the work to be over.
    private func whileTheRecorderWorks(_ recorder: NamedRecorder, _ model: AppModel,
                                       _ look: () throws -> Void) async throws {
        await recorder.hold(only: "X_GetTitleList")
        let reading = Task { await model.loadTitles(force: true) }
        try await until("the recorder was never busy") { model.isBusy(for: .recorder) }
        XCTAssertFalse(model.waking, "set up wrong: the recorder was being woken")
        try look()
        await recorder.letGo()
        await reading.value
        try await until("the recorder was still busy after its read") { !model.isBusy(for: .recorder) }
    }

    /// The same while the television works: a read of its reservations, held at its door.
    private func whileTheTelevisionWorks(_ door: HeldTelevision, _ model: AppModel,
                                         _ look: () throws -> Void) async throws {
        let host = try XCTUnwrap(model.tvHost)
        await door.hold(only: "getScheduleList")
        let reading = Task { await host.loadReservations() }
        try await until("the television was never busy") { await door.isHolding && model.isBusy(for: .tv) }
        try look()
        await door.letGo()
        await reading.value
        try await until("the television was still busy after its read") { !model.isBusy(for: .tv) }
    }

    /// A programme of the cached guide that waits on this phone for both devices, a row for each, the recorder's and
    /// the television's. Each carries a refusal, so that no sending takes it meanwhile; the queue is read as the
    /// reservations tab reads it.
    private func waitingForBoth(_ model: AppModel) async throws
        -> (program: GuideProgramRow, recorders: PendingReservation, televisions: PendingReservation) {
        let programs = try await programmesNotReserved(model, 1)
        let program = try XCTUnwrap(programs.first)
        let store = try XCTUnwrap(model.store)
        for (device, quality) in [(DeviceSlot.recorder, "DR"), (.tv, TVDriver.recordsIn)] {
            let request = try XCTUnwrap(ReservationRequest(program: program, quality: quality, repeating: "none"))
            try await store.queue(PendingReservation(request: request, serviceName: program.serviceName,
                                                     problem: "断られました", target: device))
        }
        await model.loadPending()
        let recorders = try XCTUnwrap(model.pending(for: program, on: .recorder), "nothing waited for the recorder")
        let televisions = try XCTUnwrap(model.pending(for: program, on: .tv), "nothing waited for the television")
        return (program, recorders, televisions)
    }

    // MARK: - the programme's sheet

    /// The recorder's reservation's change and delete are held while the recorder works, and while it is woken.
    /// 録画予約する for the recorder is held by its work and not by a waking (`AppModel.working`): a reservation made
    /// then goes to the queue. In a home with no television, the television's delete and 録画予約する for it are held,
    /// there being nothing to send them to.
    func testTheRecordersButtonsAreHeldByItsWorkAndReservingIsNotHeldByAWaking() async throws {
        let (_, recorder, model) = try await connectedHome(wakeable: true)
        addTeardownBlock { await recorder.letGo() }
        let sheet = ProgramSheetState(program: try await aProgramme(model), model: model)
        XCTAssertFalse(sheet.holdsTheRecordersButtons, "held with the recorder at rest")
        XCTAssertFalse(sheet.holdsReservingOnTheRecorder, "held with the recorder at rest")
        XCTAssertTrue(sheet.holdsDeletingTheTelevisions, "not held with no television")
        XCTAssertTrue(sheet.holdsReservingOnTheTelevision, "not held with no television")

        try await whileTheRecorderWorks(recorder, model) {
            XCTAssertTrue(sheet.holdsTheRecordersButtons, "not held while the recorder worked")
            XCTAssertTrue(sheet.holdsReservingOnTheRecorder, "not held while the recorder worked")
        }
        XCTAssertFalse(sheet.holdsTheRecordersButtons, "still held once the recorder's work was over")
        XCTAssertFalse(sheet.holdsReservingOnTheRecorder, "still held once the recorder's work was over")

        await recorder.goQuiet(for: 2)
        let connecting = Task { await model.connect() }
        try await until("the recorder was never woken") { model.waking }
        XCTAssertTrue(model.isBusy(for: .recorder), "set up wrong: nothing under way while the recorder was woken")
        XCTAssertTrue(sheet.holdsTheRecordersButtons, "not held while the recorder was woken")
        XCTAssertFalse(sheet.holdsReservingOnTheRecorder, "録画予約する was held by a waking")
        await connecting.value
        try await untilConnected(model, "the recorder woken never came back")
    }

    /// The television's delete and 録画予約する for it are held while the television works, and the recorder's work
    /// holds neither; the way to change the television's reservation is held by neither device's work, since it only
    /// opens that reservation's sheet, whose own buttons are held there (`ReservationSheetState.holdsItsButtons`).
    /// The recorder's buttons are held by its work and not by the television's.
    func testTheTelevisionsButtonsAreHeldByItsWorkAndNotByTheRecorders() async throws {
        let (recorder, door, model) = try await atHome()
        let sheet = ProgramSheetState(program: try await aProgramme(model), model: model)
        XCTAssertFalse(sheet.holdsDeletingTheTelevisions, "held with both devices at rest")
        XCTAssertFalse(sheet.holdsReservingOnTheTelevision, "held with both devices at rest")
        XCTAssertFalse(sheet.holdsChangingTheTelevisions, "held with both devices at rest")

        try await whileTheTelevisionWorks(door, model) {
            XCTAssertTrue(sheet.holdsDeletingTheTelevisions, "not held while the television worked")
            XCTAssertTrue(sheet.holdsReservingOnTheTelevision, "not held while the television worked")
            XCTAssertFalse(sheet.holdsChangingTheTelevisions, "the way to its sheet was held by the television's work")
            XCTAssertFalse(sheet.holdsTheRecordersButtons, "the television's work held the recorder's")
            XCTAssertFalse(sheet.holdsReservingOnTheRecorder, "the television's work held the recorder's")
        }

        try await whileTheRecorderWorks(recorder, model) {
            XCTAssertFalse(sheet.holdsDeletingTheTelevisions, "the recorder's work held the television's")
            XCTAssertFalse(sheet.holdsReservingOnTheTelevision, "the recorder's work held the television's")
            XCTAssertFalse(sheet.holdsChangingTheTelevisions, "the recorder's work held the television's")
            XCTAssertTrue(sheet.holdsTheRecordersButtons, "not held while the recorder worked")
            XCTAssertTrue(sheet.holdsReservingOnTheRecorder, "not held while the recorder worked")
        }
    }

    /// A row that waits is neither sent again nor deleted while the device it waits for works, and the other
    /// device's work holds neither.
    func testAWaitingRowsButtonsAreHeldByTheWorkOfTheDeviceItWaitsFor() async throws {
        let (recorder, door, model) = try await atHome()
        let (program, recorders, televisions) = try await waitingForBoth(model)
        let sheet = ProgramSheetState(program: program, model: model)
        for row in [recorders, televisions] {
            XCTAssertFalse(sheet.holdsSendingAgain(row), "held with both devices at rest")
            XCTAssertFalse(sheet.holdsDeletingWaiting(row), "held with both devices at rest")
        }

        try await whileTheTelevisionWorks(door, model) {
            XCTAssertTrue(sheet.holdsSendingAgain(televisions), "not held while the television worked")
            XCTAssertTrue(sheet.holdsDeletingWaiting(televisions), "not held while the television worked")
            XCTAssertFalse(sheet.holdsSendingAgain(recorders), "the television's work held the recorder's row")
            XCTAssertFalse(sheet.holdsDeletingWaiting(recorders), "the television's work held the recorder's row")
        }

        try await whileTheRecorderWorks(recorder, model) {
            XCTAssertTrue(sheet.holdsSendingAgain(recorders), "not held while the recorder worked")
            XCTAssertTrue(sheet.holdsDeletingWaiting(recorders), "not held while the recorder worked")
            XCTAssertFalse(sheet.holdsSendingAgain(televisions), "the recorder's work held the television's row")
            XCTAssertFalse(sheet.holdsDeletingWaiting(televisions), "the recorder's work held the television's row")
        }
    }

    /// While a delete of a waiting row the sheet asked for is out, whatever would send a request of its own across
    /// it is held: the recorder's buttons, 録画予約する for either device, もう一度送る and the way to the television's
    /// reservation's sheet. A delete is not, neither the television's reservation's nor another waiting row's. Once
    /// the delete is over, nothing is held.
    func testTheSheetsOwnRequestHoldsWhatWouldCrossItButNoDelete() async throws {
        let (_, _, model) = try await atHome()
        let (program, recorders, televisions) = try await waitingForBoth(model)
        let sheet = ProgramSheetState(program: program, model: model)
        XCTAssertFalse(sheet.holdsTheSheet)

        sheet.deleteWaiting(recorders)
        try press(sheet, acting: true)
        XCTAssertTrue(sheet.holdsTheSheet, "set up wrong: the delete was not out")
        XCTAssertTrue(sheet.holdsTheRecordersButtons, "not held while the sheet's delete was out")
        XCTAssertTrue(sheet.holdsChangingTheTelevisions, "not held while the sheet's delete was out")
        XCTAssertTrue(sheet.holdsReservingOnTheRecorder, "not held while the sheet's delete was out")
        XCTAssertTrue(sheet.holdsReservingOnTheTelevision, "not held while the sheet's delete was out")
        XCTAssertTrue(sheet.holdsSendingAgain(televisions), "not held while the sheet's delete was out")
        XCTAssertFalse(sheet.holdsDeletingTheTelevisions, "a delete was held by the sheet's delete")
        XCTAssertFalse(sheet.holdsDeletingWaiting(televisions), "a delete was held by the sheet's delete")

        try await until("the delete never came back") { !sheet.holdsTheSheet }
        XCTAssertFalse(sheet.holdsTheRecordersButtons, "still held once the delete was over")
        XCTAssertFalse(sheet.holdsChangingTheTelevisions, "still held once the delete was over")
        XCTAssertFalse(sheet.holdsReservingOnTheRecorder, "still held once the delete was over")
        XCTAssertFalse(sheet.holdsReservingOnTheTelevision, "still held once the delete was over")
        XCTAssertFalse(sheet.holdsSendingAgain(televisions), "still held once the delete was over")
    }

    // MARK: - a reservation's sheet

    /// A reservation's change and delete are held while the device that holds it works, and not by the other
    /// device's work. The rule reads the reservation's device and nothing else of it.
    func testAReservationsSheetIsHeldByTheWorkOfTheDeviceThatHoldsItAlone() async throws {
        let (recorder, door, model) = try await atHome()
        let held = try XCTUnwrap(model.reservations.first, "the demo has no reservation")
        var onTheTelevision = held
        onTheTelevision.device = .tv
        let recorders = ReservationSheetState(reservation: held, model: model)
        let televisions = ReservationSheetState(reservation: onTheTelevision, model: model)
        XCTAssertFalse(recorders.holdsItsButtons, "held with both devices at rest")
        XCTAssertFalse(televisions.holdsItsButtons, "held with both devices at rest")

        try await whileTheTelevisionWorks(door, model) {
            XCTAssertTrue(televisions.holdsItsButtons, "not held while the television worked")
            XCTAssertFalse(recorders.holdsItsButtons, "the television's work held the recorder's reservation")
        }

        try await whileTheRecorderWorks(recorder, model) {
            XCTAssertTrue(recorders.holdsItsButtons, "not held while the recorder worked")
            XCTAssertFalse(televisions.holdsItsButtons, "the recorder's work held the television's reservation")
        }
    }
}
