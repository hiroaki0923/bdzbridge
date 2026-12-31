import Foundation
import XCTest
@testable import RecBridgeModel
@testable import RecorderKit

/// What each section of a programme's sheet says, 録画予約 with the row of what it would clash with, and what a
/// reservation's sheet says of how it records, as the model says them for every screen that shows them
/// (`ProgramSheetState.HeldRow`, `WaitingRow`, `ClashRow`, `NewReservation`, `ReservationSheetState.HowItRecords`).
/// When each hold holds is `SheetHoldsTests`'; here is which of the sheet's own a section takes. How the parts are
/// laid out is each platform's, and is not here.
@MainActor
final class SheetRowsTests: XCTestCase {
    /// A model asked nothing: with a television saved where `television` says so.
    private func aModel(television: Bool = false) throws -> AppModel {
        let bench = try aBench()
        return television
            ? bench.model(recorder: SilentRecorder(), television: NoTelevision(), credentials: MemoryTVCredentials())
            : bench.model(recorder: SilentRecorder())
    }

    /// A programme two hours ahead, half an hour long.
    private func aProgramme() -> GuideProgramRow {
        let start = Date().addingTimeInterval(2 * 3600)
        return GuideProgramRow(broadcasting: "td", serviceID: 0x400, serviceName: "サンプル総合", eventID: 0x311f,
                               start: start, end: start.addingTimeInterval(1800), title: "サンプル番組", summary: "",
                               extended: "", genres: [], copyControl: 0, parental: 0, isReference: false,
                               referenceServiceID: nil, referenceEventID: nil)
    }

    /// The recorder's reservation of `program`: in DR, once, to the internal disk, put in from an app, with nothing
    /// marked.
    private func aReservation(of program: GuideProgramRow) -> Reservation {
        Reservation(id: "0x0001", title: program.title, start: program.start, durationSec: program.durationSec,
                    repeatCode: "1", broadcastingType: 2, serviceID: program.serviceID, eventID: program.eventID,
                    qualityCode: 100, recording: false, conflict: false, destination: RecorderDisk.internalID,
                    creator: "2200")
    }

    /// A line of the television's own under way, as its host puts one up: the television works, and the recorder
    /// does not.
    private func theTelevisionWorks(_ model: AppModel) -> Activities.Token {
        let token = model.activities.begin("テレビに接続中…")
        model.televisionLines.insert(token)
        return token
    }

    private func theTelevisionRests(_ model: AppModel, _ token: Activities.Token) {
        model.televisionLines.remove(token)
        model.activities.end(token)
    }

    // MARK: - a reservation held

    /// The recorder's section: under レコーダー with a television saved, and as it was before there was one without;
    /// its mode by name, its repeat, its disk only off the internal disk, both its buttons held by the recorder's
    /// work and not by the television's, and no line of its own, the recorder's being the sheet's foot's.
    func testTheRecordersSectionSaysItsReservation() throws {
        let program = aProgramme()
        let alone = try aModel()
        var reservation = aReservation(of: program)
        let sheet = ProgramSheetState(program: program, model: alone)
        XCTAssertEqual(sheet.heldRow(reservation), ProgramSheetState.HeldRow(
            heading: "この番組は予約済みです", quality: "DR", repeating: SheetWords.repeatShown(reservation), disk: nil,
            recording: false, offersChanging: sheet.offersChanging(reservation),
            changingHeld: sheet.holdsTheRecordersButtons, deletingHeld: sheet.holdsTheRecordersButtons,
            problem: nil))
        XCTAssertTrue(sheet.heldRow(reservation).offersChanging, "a reservation ahead was not offered its change")
        reservation.destination = RecorderDisk.usbID
        XCTAssertEqual(sheet.heldRow(reservation).disk, "USBHDD", "a reservation on the USB disk did not name it")
        alone.recorderHost.problem = "レコーダーが応答しません"
        XCTAssertNil(sheet.heldRow(reservation).problem, "the recorder's line was said under its section")

        let model = try aModel(television: true)
        let theirs = ProgramSheetState(program: program, model: model)
        XCTAssertEqual(theirs.heldRow(reservation).heading, "レコーダー")

        let working = model.activities.begin("レコーダーに接続中…")
        var row = theirs.heldRow(reservation)
        XCTAssertTrue(row.changingHeld && row.deletingHeld, "the recorder's work did not hold its buttons")
        XCTAssertEqual(row.changingHeld, theirs.holdsTheRecordersButtons)
        XCTAssertEqual(row.deletingHeld, theirs.holdsTheRecordersButtons)
        model.activities.end(working)

        let televisions = theTelevisionWorks(model)
        row = theirs.heldRow(reservation)
        XCTAssertFalse(row.changingHeld || row.deletingHeld, "the television's work held the recorder's buttons")
        theTelevisionRests(model, televisions)

        model.tvHost?.problem = "テレビが応答しません"
        XCTAssertNil(theirs.heldRow(reservation).problem, "the television's line was said under the recorder's")
    }

    /// The television's section: under テレビ, with no mode and no disk even where its row carries the USB disk's id,
    /// its change held by the television's rule and its delete by the television's work, neither by the recorder's,
    /// and the television's line under its buttons.
    func testTheTelevisionsSectionSaysNoModeOrDiskAndHoldsByTheTelevisionsRules() throws {
        let program = aProgramme()
        let model = try aModel(television: true)
        var reservation = aReservation(of: program)
        reservation.device = .tv
        reservation.destination = RecorderDisk.usbID
        let sheet = ProgramSheetState(program: program, model: model)
        XCTAssertEqual(sheet.heldRow(reservation), ProgramSheetState.HeldRow(
            heading: "テレビ", quality: nil, repeating: SheetWords.repeatShown(reservation), disk: nil,
            recording: false, offersChanging: sheet.offersChanging(reservation),
            changingHeld: sheet.holdsChangingTheTelevisions, deletingHeld: sheet.holdsDeletingTheTelevisions,
            problem: nil))

        let televisions = theTelevisionWorks(model)
        var row = sheet.heldRow(reservation)
        XCTAssertTrue(row.deletingHeld, "the television's work did not hold its delete")
        XCTAssertFalse(row.changingHeld, "the television's work held the way to its sheet")
        XCTAssertEqual(row.deletingHeld, sheet.holdsDeletingTheTelevisions)
        XCTAssertEqual(row.changingHeld, sheet.holdsChangingTheTelevisions)
        theTelevisionRests(model, televisions)

        let working = model.activities.begin("レコーダーに接続中…")
        row = sheet.heldRow(reservation)
        XCTAssertFalse(row.changingHeld || row.deletingHeld, "the recorder's work held the television's buttons")
        model.activities.end(working)

        model.tvHost?.problem = "テレビが応答しません"
        XCTAssertEqual(sheet.heldRow(reservation).problem, "テレビが応答しません。")
        model.recorderHost.problem = "レコーダーが応答しません"
        XCTAssertEqual(sheet.heldRow(reservation).problem, "テレビが応答しません。",
                       "the recorder's line was said under the television's")
    }

    // MARK: - a reservation waiting

    /// A row that waits says what was asked for -- the mode and the repeat as they were offered, the disk only off
    /// the internal disk -- and, until the device refuses it, when it goes, under its device's heading with a
    /// television saved and as it was before there was one without. Refused, it says what the device said, as a
    /// body, and is offered もう一度送る; never before.
    func testAWaitingRowSaysWhatWasAskedAndOffersSendingAgainOnlyOnceRefused() throws {
        let program = aProgramme()
        let request = try XCTUnwrap(ReservationRequest(program: program, quality: "DR", repeating: "none"))
        let waiting = PendingReservation(request: request, serviceName: program.serviceName)
        let alone = try aModel()
        let sheet = ProgramSheetState(program: program, model: alone)
        XCTAssertEqual(sheet.waitingRow(waiting), ProgramSheetState.WaitingRow(
            heading: "この番組は送信待ちです", quality: ProgramSheetState.qualityShown(waiting), repeating: "しない",
            disk: nil, refusal: nil, notYet: PendingQueue.notYetAt(.recorder), offersSendingAgain: false,
            sendingAgainHeld: sheet.holdsSendingAgain(waiting), deletingHeld: sheet.holdsDeletingWaiting(waiting)))
        XCTAssertEqual(sheet.waitingRow(waiting).repeating, ProgramSheetState.repeatShown(waiting))

        var refused = waiting
        refused.problem = "断られました"
        let row = sheet.waitingRow(refused)
        XCTAssertEqual(row.refusal, "断られました。")
        XCTAssertTrue(row.offersSendingAgain, "a refused row was not offered もう一度送る")
        // A reason kept empty is a refusal all the same, as the queue keeps it.
        refused.problem = ""
        XCTAssertEqual(sheet.waitingRow(refused).refusal, "")
        XCTAssertTrue(sheet.waitingRow(refused).offersSendingAgain, "a row refused with no reason was not offered it")

        let toTheDisk = PendingReservation(request: try XCTUnwrap(ReservationRequest(
            program: program, quality: "DR", repeating: "none", destination: RecorderDisk.usbID)),
            serviceName: program.serviceName)
        XCTAssertEqual(sheet.waitingRow(toTheDisk).disk, "USBHDD", "a row to the USB disk did not name it")

        let model = try aModel(television: true)
        let theirs = ProgramSheetState(program: program, model: model)
        XCTAssertEqual(theirs.waitingRow(waiting).heading, "レコーダー・送信待ち")
        var forTheTelevision = waiting
        forTheTelevision.target = .tv
        let televisions = theirs.waitingRow(forTheTelevision)
        XCTAssertEqual(televisions.heading, "テレビ・送信待ち")
        XCTAssertEqual(televisions.notYet, PendingQueue.notYetAt(.tv))
        XCTAssertNil(televisions.disk)
    }

    /// A viewing reservation that waits is said by its line, in テレビで見る's place, and says nothing of a mode, a
    /// repeat or a disk: it records nothing.
    func testAViewingReservationThatWaitsSaysItsLineAndNothingOfHowItRecords() throws {
        let program = aProgramme()
        let request = try XCTUnwrap(ReservationRequest(program: program, quality: TVDriver.recordsIn,
                                                       repeating: "none"))
        let viewing = PendingReservation(request: request, serviceName: program.serviceName, target: .tv,
                                         kind: .viewing)
        let model = try aModel(television: true)
        let sheet = ProgramSheetState(program: program, model: model)
        XCTAssertEqual(sheet.waitingRow(viewing), ProgramSheetState.WaitingRow(
            heading: ProgramSheetState.viewingWaitingLine, quality: nil, repeating: nil, disk: nil, refusal: nil,
            notYet: PendingQueue.notYetAt(.tv), offersSendingAgain: false,
            sendingAgainHeld: sheet.holdsSendingAgain(viewing), deletingHeld: sheet.holdsDeletingWaiting(viewing)))
        XCTAssertEqual(sheet.waitingRow(viewing).heading, ProgramSheetState.viewingWaitingLine)
    }

    // MARK: - what 録画予約 would clash with

    /// The row says nothing of an answer while none has come, the answer's line once one has -- none, or how many --
    /// and each clash by its start and its title, two of the same start and title as two.
    func testTheClashRowSaysTheAnswerAndEachClashByItsStartAndTitle() throws {
        let asking = ProgramSheetState.ClashRow(checking: true, answer: nil)
        XCTAssertTrue(asking.checking)
        XCTAssertNil(asking.line)
        XCTAssertFalse(asking.clashes)
        XCTAssertEqual(asking.others, [])

        let none = ProgramSheetState.ClashRow(checking: false, answer: [])
        XCTAssertFalse(none.checking)
        XCTAssertEqual(none.line, RecorderDriver.noClashes)
        XCTAssertEqual(none.line, "時間が重なる予約はありません")
        XCTAssertFalse(none.clashes)
        XCTAssertEqual(none.others, [])

        // 21:00 on a Monday, Japanese time.
        var clash = aReservation(of: aProgramme())
        clash.start = try XCTUnwrap(RecorderTime.parse("2026-11-23T21:00:00+09:00"))
        clash.title = "重なる番組"
        let two = ProgramSheetState.ClashRow(checking: false, answer: [clash, clash])
        XCTAssertEqual(two.line, "時間が重なる予約が 2 件あります")
        XCTAssertTrue(two.clashes)
        XCTAssertEqual(two.others, ["11/23(月) 21:00 重なる番組", "11/23(月) 21:00 重なる番組"])

        // Asked again, the answer before is kept under the question that is out.
        let again = ProgramSheetState.ClashRow(checking: true, answer: [clash])
        XCTAssertTrue(again.checking)
        XCTAssertEqual(again.line, "時間が重なる予約が 1 件あります")
    }

    /// The row stands under the recorder's 録画予約 alone: not for a programme that is over, and not once the
    /// television is the device a new reservation goes to, which is asked nothing of what it would clash with.
    func testTheClashRowStandsOnlyUnderTheRecordersOffer() throws {
        let program = aProgramme()
        let alone = try aModel()
        XCTAssertNotNil(ProgramSheetState(program: program, model: alone).clashRow,
                        "not under the recorder's 録画予約")
        var over = program
        over.start = Date().addingTimeInterval(-2 * 3600)
        over.end = Date().addingTimeInterval(-3600)
        XCTAssertNil(ProgramSheetState(program: over, model: alone).clashRow, "under a programme that is over")

        let model = try aModel(television: true)
        let sheet = ProgramSheetState(program: program, model: model)
        XCTAssertEqual(sheet.device, .recorder)
        XCTAssertNotNil(sheet.clashRow, "not under the recorder's 録画予約 with a television saved")
        sheet.choose(.tv)
        XCTAssertEqual(sheet.device, .tv, "the television was not the device chosen")
        XCTAssertNil(sheet.clashRow, "under the television's 録画予約")
    }

    // MARK: - 録画予約

    /// 録画予約 goes to the recorder while it is the device a new reservation goes to, and to the television once that
    /// is chosen; 録画予約する asks before the one it is offered for, and asks nothing while that one's button is held,
    /// by that device's hold and not by the other's.
    func testReservingGoesToTheDeviceOfferedAndNothingWhileItIsHeld() throws {
        let program = aProgramme()
        let model = try aModel(television: true)
        let recorders = ProgramSheetState(program: program, model: model)
        XCTAssertEqual(recorders.newReservation?.device, .recorder)
        let working = model.activities.begin("レコーダーに接続中…")
        XCTAssertEqual(recorders.newReservation?.held, true, "the recorder's work did not hold its 録画予約する")
        XCTAssertEqual(recorders.newReservation?.held, recorders.holdsReservingOnTheRecorder)
        recorders.reserve()
        XCTAssertNil(recorders.ask, "録画予約する held back asked all the same")
        model.activities.end(working)
        let televisionsWork = theTelevisionWorks(model)
        XCTAssertEqual(recorders.newReservation?.held, false, "the television's work held the recorder's 録画予約する")
        theTelevisionRests(model, televisionsWork)
        recorders.reserve()
        guard case .reserve(.recorder, _)? = recorders.ask else {
            return XCTFail("録画予約する did not ask before the recorder's reservation")
        }

        let televisions = ProgramSheetState(program: program, model: model)
        televisions.choose(.tv)
        XCTAssertEqual(televisions.newReservation?.device, .tv)
        let busy = theTelevisionWorks(model)
        XCTAssertEqual(televisions.newReservation?.held, true, "the television's work did not hold its 録画予約する")
        XCTAssertEqual(televisions.newReservation?.held, televisions.holdsReservingOnTheTelevision)
        televisions.reserve()
        XCTAssertNil(televisions.ask, "録画予約する held back asked all the same")
        theTelevisionRests(model, busy)
        let recordersWork = model.activities.begin("レコーダーに接続中…")
        XCTAssertEqual(televisions.newReservation?.held, false, "the recorder's work held the television's 録画予約する")
        televisions.reserve()
        model.activities.end(recordersWork)
        guard case .reserve(.tv, nil)? = televisions.ask else {
            return XCTFail("録画予約する did not ask before the television's reservation")
        }
    }

    /// A programme that is over is offered no 録画予約, in a home with a television as with the recorder alone, and
    /// 録画予約する pressed all the same asks nothing and sends nothing.
    func testNothingIsOfferedForAProgrammeOver() throws {
        var over = aProgramme()
        over.start = Date().addingTimeInterval(-2 * 3600)
        over.end = Date().addingTimeInterval(-3600)
        for model in [try aModel(), try aModel(television: true)] {
            let sheet = ProgramSheetState(program: over, model: model)
            XCTAssertNil(sheet.newReservation, "録画予約 was offered for a programme that is over")
            sheet.reserve()
            XCTAssertNil(sheet.ask, "録画予約する asked for a programme that is over")
            XCTAssertNil(sheet.requestLine, "録画予約する sent something for a programme that is over")
        }
    }

    // MARK: - how a reservation records

    /// The recorder's reservation still to come: its modes and its repeats offered, the mode said as its value
    /// too, its disk, whether it follows its programme, who made it, and its size only where it has one.
    func testARecordersReservationStillToComeOffersItsModesRepeatsAndDisk() throws {
        let model = try aModel()
        var reservation = aReservation(of: aProgramme())
        let sheet = ReservationSheetState(reservation: reservation, model: model)
        let how = try XCTUnwrap(sheet.howItRecords, "nothing of how the recorder's reservation records was said")
        XCTAssertFalse(how.settled, "a reservation still to come was said as settled")
        XCTAssertEqual(how.qualities, RecorderDriver.recordsIn)
        XCTAssertEqual(how.quality, sheet.qualityShown)
        XCTAssertEqual(how.repeats, sheet.repeatOptions)
        XCTAssertEqual(how.repeating, SheetWords.repeatShown(reservation))
        XCTAssertEqual(how.disk, sheet.diskRow)
        XCTAssertNotNil(reservation.followsItsProgramme)
        XCTAssertEqual(how.follows, reservation.followsItsProgramme)
        XCTAssertEqual(how.madeBy, "アプリから")
        XCTAssertNil(how.size, "a size was said where the recorder gave none")

        reservation.sizeMB = 2048
        reservation.eventID = nil
        let sized = try XCTUnwrap(ReservationSheetState(reservation: reservation, model: model).howItRecords)
        XCTAssertEqual(sized.size, Format.gigabytes(megabytes: 2048, on: .recorder))
        XCTAssertNil(sized.follows, "one held to its time was said to follow its programme")
        XCTAssertTrue(how.repeats.contains("title"))
        XCTAssertEqual(sized.repeats, RecorderDriver.repeats(changing: reservation))
        XCTAssertFalse(sized.repeats.contains("title"), "a repeat by a programme's name was offered with no programme")
    }

    /// The recorder's reservation being recorded: its mode and its repeat said as values, nothing offered.
    func testARecordersReservationBeingRecordedSaysItsValues() throws {
        let model = try aModel()
        var reservation = aReservation(of: aProgramme())
        reservation.recording = true
        let sheet = ReservationSheetState(reservation: reservation, model: model)
        let how = try XCTUnwrap(sheet.howItRecords)
        XCTAssertTrue(how.settled, "a reservation being recorded was offered its change")
        XCTAssertEqual(how.settled, sheet.settled)
        XCTAssertEqual(how.qualities, [], "modes were offered for a reservation being recorded")
        XCTAssertEqual(how.repeats, [], "repeats were offered for a reservation being recorded")
        XCTAssertEqual(how.quality, sheet.qualityShown)
        XCTAssertEqual(how.repeating, SheetWords.repeatShown(reservation))
        XCTAssertEqual(how.madeBy, "アプリから")
    }

    /// A television's reservation: its mode as a value, only where its row carries one, and its repeat a picker while
    /// it can be sent one and a value once it cannot; no disk even where its row carries the USB disk's id, and
    /// nothing of what only the recorder's says.
    func testATelevisionsReservationSaysItsModeOnlyWhereItHasOneAndNothingOfTheRecorders() throws {
        let model = try aModel(television: true)
        var reservation = aReservation(of: aProgramme())
        reservation.device = .tv
        reservation.destination = RecorderDisk.usbID
        reservation.sizeMB = 2048
        let sheet = ReservationSheetState(reservation: reservation, model: model)
        let how = try XCTUnwrap(sheet.howItRecords, "nothing of how the television's reservation records was said")
        XCTAssertEqual(how.qualities, [], "modes were offered for the television's reservation")
        XCTAssertEqual(how.quality, sheet.qualityLabel)
        XCTAssertEqual(how.settled, sheet.televisionsRepeats.isEmpty)
        XCTAssertFalse(how.settled, "one with its programme ahead was said as settled")
        XCTAssertEqual(how.repeats, sheet.televisionsRepeats)
        XCTAssertNil(how.follows)
        XCTAssertNil(how.madeBy)
        XCTAssertNil(how.size)
        XCTAssertEqual(how.disk.choices, [])
        XCTAssertNil(how.disk.alone)

        // Made by its times it is offered what a reservation by time is, and is no more settled than another.
        var byItsTimes = reservation
        byItsTimes.eventID = nil
        let timed = try XCTUnwrap(ReservationSheetState(reservation: byItsTimes, model: model).howItRecords)
        XCTAssertFalse(timed.settled, "one made by its times with its start ahead was said as settled")
        XCTAssertEqual(timed.repeats, TVDriver.repeats(byTimeAt: byItsTimes.start))
        XCTAssertEqual(timed.qualities, [])

        // Begun, whichever it was made by, it can be sent no repeat: settled.
        var begun = reservation, begunByItsTimes = byItsTimes
        begun.start = Date().addingTimeInterval(-600)
        begunByItsTimes.start = begun.start
        for settled in [begunByItsTimes, begun] {
            let theirs = ReservationSheetState(reservation: settled, model: model)
            let said = try XCTUnwrap(theirs.howItRecords)
            XCTAssertTrue(said.settled, "one that can be sent no repeat was offered a picker")
            XCTAssertEqual(said.settled, theirs.televisionsRepeats.isEmpty)
            XCTAssertEqual(said.repeats, [])
            XCTAssertEqual(said.repeating, SheetWords.repeatShown(settled))
            XCTAssertEqual(said.quality, theirs.qualityLabel)
            XCTAssertNil(said.follows)
            XCTAssertNil(said.madeBy)
            XCTAssertNil(said.size)
        }

        var noMode = reservation
        noMode.qualityCode = 0
        XCTAssertNil(ReservationSheetState(reservation: noMode, model: model).howItRecords?.quality,
                     "a mode was said of a row that carries none")
    }

    /// A viewing reservation records nothing, and its sheet says nothing of how it records.
    func testAViewingReservationSaysNothingOfHowItRecords() throws {
        let model = try aModel(television: true)
        var reservation = aReservation(of: aProgramme())
        reservation.device = .tv
        reservation.kind = .viewing
        XCTAssertNil(ReservationSheetState(reservation: reservation, model: model).howItRecords)
    }
}
