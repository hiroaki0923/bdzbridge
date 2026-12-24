import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// A reservation's sheet as the reader works it (`ReservationSheetState`): the change offered once a picker holds
/// something the device does not, what a change sent comes to, and the delete with its question. The change and
/// the delete themselves are the model's and its drivers', held elsewhere; here is what the sheet makes of them.
@MainActor
final class ReservationSheetTests: XCTestCase {
    /// A model connected to a recorder that answers, holding one reservation made just now in DR.
    private func withAReservation() async throws -> (recorder: NamedRecorder, model: AppModel, row: Reservation) {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await untilConnected(model)
        let programmes = try await programmesNotReserved(model, 1)
        let program = try XCTUnwrap(programmes.first)
        expectEqual(await model.reserve(program, on: .recorder, quality: "DR", repeating: "none"), .made(saying: nil))
        let row = try XCTUnwrap(model.reservations(for: program).first { $0.device == .recorder })
        return (recorder, model, row)
    }

    /// The pickers start from what the recorder holds, and the change is offered only while one holds something
    /// else, under a button that names the device and the driver's footer.
    func testTheChangeIsOfferedOnlyWhileAPickerHoldsSomethingElse() async throws {
        let (_, model, row) = try await withAReservation()
        let sheet = ReservationSheetState(reservation: row, model: model)
        await sheet.opened()
        XCTAssertEqual(sheet.quality, "DR")
        XCTAssertEqual(sheet.repeating, row.repeatName ?? "none")
        XCTAssertFalse(sheet.settled)
        XCTAssertFalse(sheet.changed, "the change was offered with nothing changed")
        XCTAssertTrue(sheet.diskChoices.isEmpty, "a home with no USB disk was offered a disk")
        XCTAssertNil(sheet.diskShown)

        sheet.quality = try XCTUnwrap(RecorderDriver.recordsIn.first { $0 != "DR" })
        XCTAssertTrue(sheet.changed)
        XCTAssertEqual(sheet.changeLabel, "変更を\(DeviceSlot.recorder.label)に送る")
        XCTAssertEqual(sheet.changeFooter,
                       RecorderDriver.changeFooter(followsItsProgramme: row.eventID != nil, offersADisk: false))
        sheet.quality = "DR"
        XCTAssertFalse(sheet.changed, "putting the mode back left the change offered")
    }

    /// A change made with nothing to add closes the sheet at once, under the changing line while it is out. One the
    /// recorder turns down says why, and closing that report closes the sheet: the list was read again on the way.
    func testAChangeMadeClosesTheSheetAndOneTurnedDownClosesItOnItsReport() async throws {
        let (recorder, model, row) = try await withAReservation()
        let other = try XCTUnwrap(RecorderDriver.recordsIn.first { $0 != "DR" })
        let sheet = ReservationSheetState(reservation: row, model: model)
        await sheet.opened()
        sheet.quality = other
        sheet.sendTheChange()
        XCTAssertEqual(sheet.requestLine, RecorderDriver.changingLine, "the change was not held under its line")
        try await until("the change never came back") { sheet.requestLine == nil }
        XCTAssertTrue(sheet.done, "a change made did not close the sheet: \(sheet.failure ?? "no report")")
        XCTAssertNil(sheet.asked)

        let changed = try XCTUnwrap(model.reservations.first { $0.id == row.id })
        let again = ReservationSheetState(reservation: changed, model: model)
        await again.opened()
        again.quality = "DR"
        await recorder.answer(ReservationWrite.change.rawValue, with: .fault(402))
        again.sendTheChange()
        try await until("the change never came back") { again.requestLine == nil }
        XCTAssertEqual(again.ask, .failed(try XCTUnwrap(again.failure)))
        let report = try XCTUnwrap(again.asked)
        XCTAssertEqual(report.title, SheetWords.failureTitle)
        XCTAssertEqual(report.message, Said.fault(402, "X_UpdateRecordSchedule") + "。")
        XCTAssertNil(report.action, "a report was given a button that does something")
        XCTAssertEqual(report.closing, "OK")
        XCTAssertFalse(again.done, "the sheet closed before its report was read")
        again.askClosed()
        XCTAssertTrue(again.done, "closing the report of a change turned down left the sheet open")
    }

    /// 予約を削除 asks first, in the question's words; a no leaves the sheet as it was, and the yes deletes the
    /// reservation under the deleting line and closes the sheet.
    func testADeleteIsAskedFirstAndTheYesClosesTheSheet() async throws {
        let (_, model, row) = try await withAReservation()
        let sheet = ReservationSheetState(reservation: row, model: model)
        await sheet.opened()
        sheet.delete()
        XCTAssertEqual(sheet.ask, .delete)
        let question = try XCTUnwrap(sheet.asked)
        XCTAssertEqual(question.title, SheetWords.deleteReservationQuestion)
        XCTAssertTrue(question.message.hasPrefix("\(Format.dateTime.string(from: row.start)) \(row.title)\n"),
                      question.message)
        XCTAssertEqual(question.action, .init(label: SheetWords.confirmDeleteLabel, destructive: true, held: false))
        XCTAssertEqual(question.closing, SheetWords.cancelLabel)
        sheet.askClosed()
        XCTAssertNil(sheet.asked)
        XCTAssertFalse(sheet.done, "a no closed the sheet")

        sheet.delete()
        sheet.confirmDelete()
        sheet.askClosed()
        XCTAssertEqual(sheet.requestLine, RecorderDriver.deletingLine)
        try await until("the delete never came back") { sheet.requestLine == nil }
        XCTAssertTrue(sheet.done, sheet.failure ?? "no report")
        XCTAssertFalse(model.reservations.contains { $0.id == row.id })
    }

    /// What went wrong wins over the question before a delete, in the value as in the title. The screens send no
    /// change with the question up; the order is the sheet's own.
    func testWhatWentWrongWinsOverTheQuestionBeforeADelete() async throws {
        let (recorder, model, row) = try await withAReservation()
        let sheet = ReservationSheetState(reservation: row, model: model)
        await sheet.opened()
        sheet.quality = try XCTUnwrap(RecorderDriver.recordsIn.first { $0 != "DR" })
        await recorder.answer(ReservationWrite.change.rawValue, with: .fault(402))
        sheet.delete()
        sheet.sendTheChange()
        try await until("the change never came back") { sheet.requestLine == nil }
        XCTAssertTrue(sheet.confirming, "set up wrong: the question went")
        XCTAssertEqual(sheet.ask, .failed(try XCTUnwrap(sheet.failure)))
        let report = try XCTUnwrap(sheet.asked)
        XCTAssertEqual(report.title, SheetWords.failureTitle)
        XCTAssertNil(report.action, "the report was given the question's button")
        XCTAssertEqual(report.closing, "OK")
    }

    /// The yes deletes in the order iOS takes it, the question closed before the button pressed is run: closing it
    /// clears nothing the delete needs.
    func testTheYesDeletesWhenTheQuestionHasClosedFirst() async throws {
        let (_, model, row) = try await withAReservation()
        let sheet = ReservationSheetState(reservation: row, model: model)
        await sheet.opened()
        sheet.delete()
        let asked = try XCTUnwrap(sheet.ask)
        sheet.askClosed()
        sheet.act(on: asked)
        XCTAssertEqual(sheet.requestLine, RecorderDriver.deletingLine, "the delete was not sent")
        try await until("the delete never came back") { sheet.requestLine == nil }
        XCTAssertTrue(sheet.done, sheet.failure ?? "no report")
        XCTAssertFalse(model.reservations.contains { $0.id == row.id })
    }

    /// The sheet closes with the lists of the device that holds its row, and the other device's going leaves it
    /// open: another recorder chosen closes the sheet over the recorder's row and leaves the television's, which
    /// closes as テレビを外す takes the television away.
    func testTheSheetClosesWithTheListsOfTheDeviceThatHoldsItsRow() async throws {
        let (_, _, model) = try await atHomeWithBothDevices()
        let recorders = try XCTUnwrap(model.reservations.first, "the recorder held no reservation")
        let televisions = try XCTUnwrap(model.tvHost?.reservations.first, "the television held no reservation")
        let onTheRecorder = ReservationSheetState(reservation: recorders, model: model)
        let onTheTelevision = ReservationSheetState(reservation: televisions, model: model)
        XCTAssertEqual([onTheRecorder.onTelevision, onTheTelevision.onTelevision], [false, true])
        XCTAssertEqual([onTheRecorder.done, onTheTelevision.done], [false, false])

        await model.adopt(host: Bench.otherHost)
        XCTAssertEqual(model.host, Bench.otherHost, "set up wrong: the other recorder was not chosen")
        XCTAssertTrue(onTheRecorder.done, "the sheet stayed over the row of a recorder let go of")
        XCTAssertFalse(onTheTelevision.done, "the recorder's going closed a sheet over the television's row")

        try await until("the television was still at work") { !model.isBusy(for: .tv) }
        let settings = TVSettingsState(model: model)
        await settings.remove()
        await settings.confirmRemoving()
        XCTAssertNil(model.tv, "set up wrong: the television was not taken away")
        XCTAssertTrue(onTheTelevision.done, "the sheet stayed over the row of a television taken away")
    }

    // MARK: - what the sheet says

    /// The words the sheet has always said, byte for byte: its own, and the buttons of its question and of its report,
    /// which the other sheets say too (`SheetWords`).
    func testTheSheetSaysTheWordsItHasAlwaysSaid() {
        XCTAssertEqual([ReservationSheetState.sheetTitle, ReservationSheetState.followsLabel,
                        ReservationSheetState.madeByLabel, ReservationSheetState.sizeLabel],
                       ["予約", "番組追従", "登録元", "録画サイズ"])
        XCTAssertEqual([SheetWords.confirmDeleteLabel, SheetWords.cancelLabel, SheetWords.okLabel],
                       ["削除する", "キャンセル", "OK"])
    }

    /// The reservation's mode is said in the words a picker offers it in: on a row no longer changed, with - where
    /// its code is none the tables know; and as the label a television's row has only when it carries one, nothing
    /// where it does not. The rule does not ask whose row it is, and a recorder's row is what is read here.
    func testTheModeIsSaidInThePickersWordsOrByItsFallback() async throws {
        let (_, model, row) = try await withAReservation()
        let known = ReservationSheetState(reservation: row, model: model)
        XCTAssertEqual(known.qualityShown, "DR(高画質)")
        XCTAssertEqual(known.qualityLabel, "DR(高画質)")

        var unknown = row
        unknown.qualityCode = -1
        let sheet = ReservationSheetState(reservation: unknown, model: model)
        XCTAssertEqual(sheet.qualityShown, "-")
        XCTAssertNil(sheet.qualityLabel, "a mode said for a row that carries none")
    }
}
