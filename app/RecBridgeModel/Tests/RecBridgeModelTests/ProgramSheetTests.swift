import Foundation
import Observation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// A programme's sheet as the reader works it (`ProgramSheetState`): what it offers, what it asks before it sends,
/// what each answer does, and what goes from it when the model lets a device's lists go under it. The requests
/// themselves -- a reservation, a delete, a row sent again -- are the model's and its drivers', held elsewhere;
/// here is what the sheet makes of them.
@MainActor
final class ProgramSheetTests: XCTestCase {
    /// A model connected to a recorder that answers, with the demo's guide cached.
    private func connected() async throws -> (bench: Bench, model: AppModel) {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let model = bench.model(recorders: [Bench.host: NamedRecorder(1)])
        await model.start()
        try await untilConnected(model)
        return (bench, model)
    }

    /// A model whose recorder said nothing, given up on: what it is asked to make goes to the queue.
    private func offline() async throws -> AppModel {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let model = bench.model(recorder: SilentRecorder())
        await model.start()
        try await untilGivenUp(model)
        return model
    }

    /// A home with both devices connected: a recorder that answers, and a television the app is registered with:
    /// the demo's, switched on and receiving every station of the guide, which makes a reservation at once.
    private func atHome() async throws -> AppModel {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let television = DemoLineUp.television()
        let credentials = await registered(with: television)
        let model = bench.model(recorder: NamedRecorder(1), television: HeldTelevision(television, holding: false),
                                credentials: credentials)
        await model.start()
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        return model
    }

    /// The sheet's one question or answer, by its case's name, for a test to say which is up.
    private func shown(_ sheet: ProgramSheetState) -> String {
        switch sheet.ask {
        case nil: "nothing"
        case .reserve(let device, let disk)?: "reserve on \(device.label)" + (disk.map { ", \($0)" } ?? "")
        case .cancel?: "cancel"
        case .cancelPending?: "cancel pending"
        case .failed?: "failed"
        case .kept(_, let stays)?: stays ? "kept, staying" : "kept"
        case .said?: "said"
        case .wouldStop?: "would stop"
        case .switchOnToWatch?: "switch on to watch"
        case .reserveToWatch?: "reserve to watch"
        }
    }

    /// What the reader does with what is up: the button that does something, or the one that closes, and then it
    /// goes from the screen, as the screen takes it down after either.
    private func press(_ sheet: ProgramSheetState, acting: Bool) throws {
        let asked = try XCTUnwrap(sheet.ask, "nothing was up to press")
        if acting { sheet.act(on: asked) } else { sheet.close(asked) }
        sheet.askClosed()
    }

    /// The sheet starts at the mode chosen in the settings, and the next one at a mode chosen after it. That one saved
    /// that the recorder does not record in starts it at LSR is held where the choice is read
    /// (`KeptChoicesTests.testWhatWasSavedIsWhereBothStartAndAnUnknownModeStartsThemAtLSR`).
    func testItStartsAtTheSettingsMode() async throws {
        let (_, model) = try await connected()
        let program = try await aProgramme(model)
        model.choose(defaultQuality: "DR")
        XCTAssertEqual(ProgramSheetState(program: program, model: model).quality, "DR")
        model.choose(defaultQuality: "XSR")
        XCTAssertEqual(ProgramSheetState(program: program, model: model).quality, "XSR")
    }

    /// With the recorder alone, 録画予約 is the recorder's and says nothing of where it goes. 録画予約する asks
    /// first, in the question's words, and the yes makes the reservation, under the reserving line while it is
    /// out, and closes the sheet; a no leaves the sheet as it was.
    func testTheRecorderIsAskedBeforeAReservationAndTheYesMakesIt() async throws {
        let (_, model) = try await connected()
        let programs = try await programmesNotReserved(model, 1)
        let program = try XCTUnwrap(programs.first)
        let sheet = ProgramSheetState(program: program, model: model)
        XCTAssertEqual(sheet.device, .recorder)
        XCTAssertTrue(sheet.offersAReservation(on: .recorder))
        XCTAssertNil(sheet.destinationChoices, "a home with one device was offered a choice of where")
        XCTAssertFalse(sheet.showsTheDestinationAlone)
        let offer = try XCTUnwrap(sheet.newReservation, "録画予約 was not offered")
        XCTAssertEqual(offer.device, .recorder)
        XCTAssertNil(offer.destinations, "a home with one device was offered a choice of where")
        XCTAssertNil(offer.destinationAlone, "a home with one device was told where it goes")
        XCTAssertEqual(offer.qualities, RecorderDriver.recordsIn)
        XCTAssertNil(offer.qualityAlone)
        XCTAssertEqual(offer.repeats, sheet.repeatOptions)
        XCTAssertEqual(offer.disk, model.newDiskRow(chosen: sheet.chosenDisk))
        XCTAssertNotNil(offer.clashes, "the recorder's 録画予約 had no row of what it would clash with")
        XCTAssertEqual(offer.held, sheet.holdsReservingOnTheRecorder)

        sheet.reserveOnTheRecorder()
        XCTAssertEqual(shown(sheet), "reserve on \(DeviceSlot.recorder.label)", "no disk is named with none to pick")
        let value = try XCTUnwrap(sheet.asked)
        XCTAssertEqual(value.title, "この番組を録画予約しますか？")
        let when = "\(Format.dateTime.string(from: program.start)) \(program.serviceName)\n"
        XCTAssertTrue(value.message.hasPrefix(when), value.message)
        XCTAssertTrue(value.message.hasSuffix(RecorderDriver.confirming(away: false)), value.message)
        let how = "\(SheetWords.qualityLabel(sheet.quality)) · \(SheetWords.repeatLabel(sheet.repeating))\n"
        XCTAssertTrue(value.message.contains("\n" + how), "the mode and the repeat were not said: \(value.message)")
        XCTAssertEqual(value.action, .init(label: "予約する", destructive: false, held: false))
        XCTAssertEqual(value.closing, SheetWords.cancelLabel)

        try press(sheet, acting: false)
        XCTAssertEqual(shown(sheet), "nothing")
        XCTAssertFalse(sheet.done)
        XCTAssertNil(model.reservation(for: program), "the no made a reservation")

        sheet.reserveOnTheRecorder()
        XCTAssertEqual(sheet.asked?.key, value.key, "the same question asked again was told apart from the first")
        try press(sheet, acting: true)
        XCTAssertEqual(sheet.requestLine, RecorderDriver.reservingLine, "the reservation was not held under its line")
        XCTAssertTrue(sheet.holdsTheSheet)
        try await until("the reservation never came back") { !sheet.holdsTheSheet }
        XCTAssertTrue(sheet.done, "a reservation made did not close the sheet: \(shown(sheet))")
        XCTAssertNotNil(model.reservation(for: program))
    }

    /// Away from home the question says the reservation will wait, and it does: said as kept, and the sheet
    /// closes once that is read. Opened again, the sheet shows the row under its heading and offers no second
    /// reservation, which would only replace it in the queue.
    func testAReservationMadeAwayIsKeptAndTheRowIsShown() async throws {
        let model = try await offline()
        let program = try await aProgramme(model)
        let sheet = ProgramSheetState(program: program, model: model)
        sheet.reserveOnTheRecorder()
        XCTAssertEqual(sheet.asked?.title, "この番組を送信待ちにしますか？")
        XCTAssertEqual(sheet.asked?.action, .init(label: "予約する", destructive: false, held: false))
        let question = try XCTUnwrap(sheet.asked)
        try press(sheet, acting: true)
        try await until("the reservation never came back") { !sheet.holdsTheSheet }
        XCTAssertEqual(shown(sheet), "kept")
        let kept = try XCTUnwrap(sheet.asked)
        XCTAssertNotEqual(kept.key, question.key, "what came of the question was told by the question's key")
        XCTAssertEqual(kept.title, "送信待ちにしました")
        XCTAssertTrue(kept.message.hasPrefix("\(Format.dateTime.string(from: program.start)) \(program.serviceName)\n"),
                      kept.message)
        XCTAssertTrue(kept.message.contains("\n" + RecorderDriver.keptUnsent), "why it waits was not said under it")
        XCTAssertNil(kept.action, "what says the reservation waits was given a button that does something")
        XCTAssertEqual(kept.closing, "OK")
        try press(sheet, acting: false)
        XCTAssertTrue(sheet.done)

        let again = ProgramSheetState(program: program, model: model)
        XCTAssertNotNil(again.waiting(on: .recorder), "nothing waited for the recorder")
        XCTAssertEqual(again.waitingHeading(.recorder), "この番組は送信待ちです")
        XCTAssertNil(again.device, "a programme that waits was offered another reservation")
        XCTAssertFalse(again.offersAReservation(on: .recorder))
    }

    /// もう一度送る on the sheet says what the row came to: one the recorder holds already under the recorder's name,
    /// with OK alone, and the sheet closes once that is read; one still not sent, away from home, under 送信待ちのまま
    /// です with OK alone, and the sheet stays open on the row.
    func testARowSentAgainFromTheSheetSaysWhatItCameTo() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await untilConnected(model)
        let program = try await programmesNotReserved(model, 1)[0]
        let request = try XCTUnwrap(ReservationRequest(program: program, quality: "DR", repeating: "none"))
        try await XCTUnwrap(model.store).queue(PendingReservation(request: request, serviceName: program.serviceName,
                                                                  problem: "断られた理由"))
        await model.loadPending()
        try await aClient(of: recorder).create(request)
        let sheet = ProgramSheetState(program: program, model: model)
        sheet.sendAgain(try XCTUnwrap(sheet.waiting(on: .recorder), "nothing waited for the recorder"))
        try await until("the row sent again never came back") { !sheet.holdsTheSheet }
        XCTAssertEqual(shown(sheet), "said")
        let said = try XCTUnwrap(sheet.asked)
        XCTAssertEqual(said.title, "レコーダーの予約")
        XCTAssertEqual(said.message, Said.foundThere.asABody)
        XCTAssertNil(said.action, "what a sending came to was given a button that does something")
        XCTAssertEqual(said.closing, "OK")
        try press(sheet, acting: false)
        XCTAssertTrue(sheet.done, "what a sending came to was read and the sheet stayed")

        let away = try await offline()
        let waits = try await aProgramme(away)
        expectTrue(await reserveOnTheRecorder(away, waits, quality: "DR", repeating: "none"))
        let waiting = ProgramSheetState(program: waits, model: away)
        waiting.sendAgain(try XCTUnwrap(waiting.waiting(on: .recorder), "nothing waited for the recorder"))
        try await until("the row sent again never came back") { !waiting.holdsTheSheet }
        XCTAssertEqual(shown(waiting), "kept, staying")
        let kept = try XCTUnwrap(waiting.asked)
        XCTAssertEqual(kept.title, "送信待ちのままです")
        XCTAssertNil(kept.action, "what says the row still waits was given a button that does something")
        XCTAssertEqual(kept.closing, "OK")
        try press(waiting, acting: false)
        XCTAssertFalse(waiting.done, "the sheet closed over a row that still waits")
    }

    /// A waiting row deleted from the sheet: the question first, then the delete, which puts up no line and holds
    /// the sheet until it is over, and closes it with nothing left waiting.
    func testDeletingAWaitingRowHoldsTheSheetUntilItIsGone() async throws {
        let model = try await offline()
        let program = try await aProgramme(model)
        expectTrue(await reserveOnTheRecorder(model, program, quality: "DR", repeating: "none"))
        let sheet = ProgramSheetState(program: program, model: model)
        let waiting = try XCTUnwrap(sheet.waiting(on: .recorder))
        sheet.deleteWaiting(waiting)
        XCTAssertEqual(shown(sheet), "cancel pending")
        let question = try XCTUnwrap(sheet.asked)
        XCTAssertEqual(question.title, SheetWords.deletePendingQuestion)
        XCTAssertTrue(question.message.hasPrefix("\(Format.dateTime.string(from: program.start)) \(program.title)\n"),
                      question.message)
        XCTAssertEqual(question.action, .init(label: SheetWords.confirmDeleteLabel, destructive: true, held: false))
        XCTAssertEqual(question.closing, SheetWords.cancelLabel)
        try press(sheet, acting: true)
        XCTAssertNil(sheet.requestLine, "the delete of a waiting row put up a line")
        XCTAssertTrue(sheet.holdsTheSheet, "the sheet was not held while the delete was out")
        try await until("the delete never came back") { !sheet.holdsTheSheet }
        XCTAssertTrue(sheet.done)
        XCTAssertNil(model.pending(for: program))
    }

    /// The recorder's reservation deleted from the sheet: asked, held under the deleting line, and the sheet
    /// closes. Picked for deletion and then let go of with the recorder's lists, the question goes; the next
    /// recorder attached is asked afresh what a reservation would clash with, and only after a let-go. The
    /// recorder answers at a second address as well, where it is held as it is chosen there: its lists are let
    /// go of as it is chosen, and it is attached once what it was asked is let go.
    func testTheRecordersReservationIsDeletedAndALetGoTakesThePickGoes() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        addTeardownBlock { await recorder.letGo() }
        let model = bench.model(recorders: [Bench.host: recorder, Bench.otherHost: recorder])
        await model.start()
        try await until("the first connect never finished") { model.connected && !isConnecting(model) }
        let programs = try await programmesNotReserved(model, 1)
        let program = try XCTUnwrap(programs.first)
        expectEqual(await model.reserve(program, on: .recorder, quality: "DR", repeating: "none"), .made(saying: nil))
        let sheet = ProgramSheetState(program: program, model: model)
        let reservation = try XCTUnwrap(sheet.reservation)
        XCTAssertEqual(sheet.recordersHeading, "この番組は予約済みです")
        XCTAssertTrue(sheet.offersChanging(reservation))

        let (key, attached) = (sheet.checkKey, model.timesAttached)
        await reconnect(model)
        XCTAssertEqual(model.timesAttached, attached + 1, "set up wrong: connecting again attached nothing")
        sheet.movedUnderTheSheet()
        XCTAssertEqual(sheet.checkKey, key, "an attach with nothing let go of had the recorder asked again")
        sheet.delete(reservation)
        XCTAssertEqual(shown(sheet), "cancel")

        await recorder.hold()
        let letGo = model.timesForgotten
        let choosing = Task { await model.adopt(host: Bench.otherHost) }
        try await until("the recorder's lists were never let go of") { model.timesForgotten == letGo + 1 }
        sheet.movedUnderTheSheet()
        XCTAssertEqual(shown(sheet), "nothing", "a reservation of a recorder let go of stayed picked")
        await recorder.letGo()
        await choosing.value
        XCTAssertTrue(model.connected, "the recorder chosen was not connected: \(model.problem(for: .recorder) ?? "")")
        sheet.movedUnderTheSheet()
        XCTAssertNotEqual(sheet.checkKey, key, "the next recorder was not asked what the reservation clashes with")

        sheet.delete(reservation)
        let question = try XCTUnwrap(sheet.asked)
        XCTAssertEqual(question.title, SheetWords.deleteReservationQuestion)
        XCTAssertEqual(question.message, "\(Format.dateTime.string(from: reservation.start)) \(reservation.title)\n"
                       + "レコーダーから削除されます。")
        XCTAssertEqual(question.action, .init(label: SheetWords.confirmDeleteLabel, destructive: true, held: false))
        XCTAssertEqual(question.closing, SheetWords.cancelLabel)
        try press(sheet, acting: true)
        XCTAssertEqual(sheet.requestLine, RecorderDriver.deletingLine)
        try await until("the delete never came back") { !sheet.holdsTheSheet }
        XCTAssertTrue(sheet.done, shown(sheet))
        XCTAssertNil(model.reservation(for: program))
    }

    /// What the recorder says a reservation would clash with is asked only where 録画予約 is the recorder's. Of a
    /// programme no device holds: one the recorder holds offers no 録画予約, and is asked nothing (`aProgramme` can
    /// hand back one the demo has reserved, as it does from nine at night).
    func testTheClashesAreAskedOnlyOfTheRecorder() async throws {
        let (_, model) = try await connected()
        let programs = try await programmesNotReserved(model, 1)
        let sheet = ProgramSheetState(program: try XCTUnwrap(programs.first), model: model)
        await sheet.check()
        XCTAssertEqual(sheet.conflicts, [])
        XCTAssertFalse(sheet.checking)

        let home = try await atHome()
        let frees = try await programmesNotReserved(home, 1)
        let free = try XCTUnwrap(frees.first)
        let televisions = ProgramSheetState(program: free, model: home)
        televisions.choose(.tv)
        await televisions.check()
        XCTAssertNil(televisions.conflicts, "the recorder was asked about a reservation for the television")
    }

    /// With a television beside the recorder, both free: a choice of where, the recorder first. The television
    /// picked, its section starts from no repeat, its question says what the television's driver says, and the
    /// yes makes it there. A television's reservation picked for deletion goes with the television's lists.
    func testWithATelevisionTheReaderPicksWhereItGoes() async throws {
        let model = try await atHome()
        let programs = try await programmesNotReserved(model, 1)
        let program = try XCTUnwrap(programs.first)
        let sheet = ProgramSheetState(program: program, model: model)
        XCTAssertEqual(sheet.destinationChoices, [.recorder, .tv])
        XCTAssertEqual(sheet.device, .recorder)
        XCTAssertEqual(sheet.recordersHeading, DeviceSlot.recorder.label)
        XCTAssertEqual(sheet.newReservation?.destinations, [.recorder, .tv])
        XCTAssertNil(sheet.newReservation?.destinationAlone, "where it goes was said as a value beside the choice")

        sheet.repeating = "daily"
        sheet.choose(.tv)
        XCTAssertEqual(sheet.device, .tv)
        XCTAssertTrue(sheet.offersAReservation(on: .tv))
        XCTAssertEqual(sheet.repeating, "daily")
        sheet.movedUnderTheSheet()
        XCTAssertEqual(sheet.repeating, "none", "a repeat picked under the recorder was carried to the television")
        let offer = try XCTUnwrap(sheet.newReservation, "録画予約 was not offered for the television")
        XCTAssertEqual(offer.device, .tv)
        XCTAssertNil(offer.disk, "the recorder's disks were offered for the television")
        XCTAssertEqual(offer.qualities, [], "a mode was offered for the television, which records in one")
        XCTAssertEqual(offer.qualityAlone, ProgramSheetState.televisionsQuality)
        XCTAssertEqual(offer.repeats, sheet.televisionRepeatOptions)
        XCTAssertNil(offer.clashes, "the television's 録画予約 had a row of what it would clash with")
        XCTAssertEqual(offer.held, sheet.holdsReservingOnTheTelevision)

        sheet.reserveOnTheTelevision()
        XCTAssertEqual(shown(sheet), "reserve on \(DeviceSlot.tv.label)")
        let value = try XCTUnwrap(sheet.asked)
        XCTAssertTrue(value.message.hasSuffix(TVDriver.confirming), value.message)
        try press(sheet, acting: true)
        XCTAssertEqual(sheet.requestLine, TVDriver.reservingLine)
        try await until("the television's reservation never came back") { !sheet.holdsTheSheet }
        XCTAssertTrue(sheet.done, shown(sheet))
        let made = try XCTUnwrap(model.reservations(for: program).first { $0.device == .tv })

        let after = ProgramSheetState(program: program, model: model)
        XCTAssertEqual(after.televisions?.id, made.id)
        XCTAssertEqual(after.destinationChoices, nil, "the television that holds it was offered again")
        XCTAssertTrue(after.showsTheDestinationAlone, "where it goes was not said with one device free")
        XCTAssertNil(after.newReservation?.destinations, "the television that holds it was offered again")
        XCTAssertEqual(after.newReservation?.destinationAlone, DeviceSlot.recorder.label,
                       "the one device free was not said as where it goes")
        after.delete(made)
        XCTAssertEqual(shown(after), "cancel")
        await model.adopt(host: Bench.otherHost)
        XCTAssertEqual(model.host, Bench.otherHost, "set up wrong: the other recorder was not chosen")
        after.movedUnderTheSheet()
        XCTAssertEqual(shown(after), "cancel", "the recorder's let-go took the television's reservation's question")
        try await until("the television was still at work") { !model.isBusy(for: .tv) }
        let televisionLetGo = model.tvTimesForgotten
        expectEqual(await model.registerTV(at: Bench.tvHost, pin: nil), .registered)
        XCTAssertEqual(model.tvTimesForgotten, televisionLetGo + 1, "set up wrong: the television's lists stayed")
        after.movedUnderTheSheet()
        XCTAssertEqual(shown(after), "nothing", "a reservation of a television let go of stayed picked")
    }

    /// A reservation the television would make only by stopping another recording asks whether to make it all the
    /// same, naming the recording it would stop and no button the question does not have, with それでも予約 and
    /// キャンセル; the yes makes it and closes the sheet.
    func testAReservationThatWouldStopAnotherIsAskedAboutAndTheYesMakesIt() async throws {
        let (television, _, model) = try await atHomeWithTheTelevision()
        let program = try await programmesNotReserved(model, 1)[0]
        await television.put([
            DemoTV.Schedule(id: "recording.21", serviceID: 1032, station: "サンプル放送", title: "サンプル寄席",
                            start: program.start),
            DemoTV.Schedule(id: "recording.22", serviceID: 1040, station: "サンプル放送2", title: "サンプル音楽館",
                            start: program.start),
        ])
        let sheet = ProgramSheetState(program: program, model: model)
        sheet.reserveOnTheTelevision()
        try press(sheet, acting: true)
        try await until("the television's answer never came back") { !sheet.holdsTheSheet }

        XCTAssertEqual(shown(sheet), "would stop")
        let value = try XCTUnwrap(sheet.asked)
        XCTAssertEqual(value.title, "それでも予約しますか？")
        XCTAssertTrue(value.message.hasPrefix("\(TVDriver.wouldStop): 「サンプル寄席」"), value.message)
        XCTAssertFalse(value.message.contains(ProgramSheetState.sendAgainLabel),
                       "the question named a button it does not have")
        XCTAssertEqual(value.action, .init(label: "それでも予約", destructive: false, held: false))
        XCTAssertEqual(value.closing, SheetWords.cancelLabel)

        try press(sheet, acting: true)
        try await until("the yes never came back") { !sheet.holdsTheSheet }
        XCTAssertTrue(sheet.done, shown(sheet))
        XCTAssertNotNil(model.reservations(for: program).first { $0.device == .tv }, "the yes made nothing")
    }

    // MARK: - what the sheet says

    /// The words the sheet has always said, byte for byte: those it says as the other sheets do (`SheetWords`), and
    /// its own.
    func testTheSheetSaysTheWordsItHasAlwaysSaid() {
        XCTAssertEqual([SheetWords.station, SheetWords.starts, SheetWords.length, SheetWords.genre, SheetWords.quality,
                        SheetWords.repeating, SheetWords.disk, SheetWords.summaryHeading, SheetWords.detailsHeading,
                        SheetWords.recordingLine, SheetWords.deleteReservationLabel],
                       ["放送", "開始", "長さ", "ジャンル", "録画モード", "毎回録画", "録画先", "番組内容", "詳細", "録画中です",
                        "予約を削除"])
        XCTAssertEqual([ProgramSheetState.sheetTitle, ProgramSheetState.destination, ProgramSheetState.reserveHeading,
                        ProgramSheetState.reserveLabel, ProgramSheetState.changeLabel, ProgramSheetState.sendAgainLabel,
                        ProgramSheetState.deleteWaitingLabel],
                       ["番組", "予約先", "録画予約", "録画予約する", "予約を変更する", "もう一度送る", "送信待ちの予約を削除"])
    }

    /// The modes and the repeats offered are said in the tables' words, and by their names where the tables have
    /// none; the television's one mode in its words.
    func testTheModesAndTheRepeatsOfferedAreSaidInTheTablesWords() {
        XCTAssertEqual(RecorderDriver.recordsIn.map(SheetWords.qualityLabel),
                       ["DR(高画質)", "XR", "XSR", "SR(標準)", "LSR", "LR", "ER", "EER(長時間)"])
        XCTAssertEqual(SheetWords.qualityLabel("知らない画質"), "知らない画質")
        XCTAssertEqual(["none", "title", "daily", "mon"].map(SheetWords.repeatLabel), ["しない", "番組名", "毎日", "毎週(月)"])
        XCTAssertEqual(SheetWords.repeatLabel("知らない繰り返し"), "知らない繰り返し")
        XCTAssertEqual(ProgramSheetState.televisionsQuality, "DR(高画質)")
    }

    /// The recorder's reservation says its mode by the mode's name, and - where its code is none the tables know; its
    /// repeat in the tables' words, and しない where its code is none they know. A row that waits says both in the
    /// words they were offered in, with the same two fallbacks.
    func testTheRowsSayTheModeAndTheRepeatAsTheyAlwaysHave() async throws {
        let (_, model) = try await connected()
        var held = try XCTUnwrap(model.reservations.first, "the demo has no reservation")
        held.qualityCode = try XCTUnwrap(Codes.quality["DR"])
        held.repeatCode = try XCTUnwrap(Codes.repeatCodes["daily"])
        XCTAssertEqual(ProgramSheetState.qualityName(held), "DR")
        XCTAssertEqual(SheetWords.repeatShown(held), "毎日")
        held.qualityCode = -1
        held.repeatCode = "知らない"
        XCTAssertEqual(ProgramSheetState.qualityName(held), "-")
        XCTAssertEqual(SheetWords.repeatShown(held), "しない")

        let request = ReservationRequest(title: "朝の番組", start: Date(), durationSec: 1800,
                                         repeatCode: try XCTUnwrap(Codes.repeatCodes["mon"]), broadcastingType: 0,
                                         serviceID: 1, qualityCode: try XCTUnwrap(Codes.quality["SR"]))
        var waiting = PendingReservation(request: request, serviceName: "サンプルテレビ")
        XCTAssertEqual(ProgramSheetState.qualityShown(waiting), "SR(標準)")
        XCTAssertEqual(ProgramSheetState.repeatShown(waiting), "毎週(月)")
        waiting.request.qualityCode = -1
        waiting.request.repeatCode = "知らない"
        XCTAssertEqual(ProgramSheetState.qualityShown(waiting), "-")
        XCTAssertEqual(ProgramSheetState.repeatShown(waiting), "しない")
    }

    /// What a sheet says at its top: the line of what is under way while the recorder is being woken, and nothing
    /// while the recorder is awake, whether or not something is under way with it. The line while the USB slot is
    /// waited for is held in `USBDiskChoiceTests`.
    func testTheWakingLineIsSaidWhileTheRecorderIsWokenAndAtNoOtherTime() async throws {
        let (_, recorder, model) = try await connectedHome(guide: false, wakeable: true)
        addTeardownBlock { await recorder.letGo() }
        XCTAssertNil(model.wakingLine, "a line said with the recorder awake")

        await recorder.hold(only: "X_GetTitleList")
        let reading = Task { await model.recorderHost.loadTitles(force: true) }
        try await until("the recorder was never busy") { model.busy != nil }
        XCTAssertFalse(model.waking)
        XCTAssertNil(model.wakingLine, "a line said for work with the recorder awake")
        await recorder.letGo()
        await reading.value

        await recorder.goQuiet(for: 2)
        let connecting = Task { await model.connect() }
        try await until("the recorder was never woken") { model.waking }
        let busy = try XCTUnwrap(model.busy, "nothing under way while the recorder was woken")
        XCTAssertEqual(model.wakingLine, busy)
        await connecting.value
        try await untilConnected(model, "the recorder woken never came back")
    }

    // MARK: - テレビで見る

    /// A home with both devices connected and the demo's television, which receives every station of the guide:
    /// on unless `standby`, behind a door that holds what a test says. The pauses of a wait for the television to
    /// come on are over at once.
    private func atHomeWithTheTelevision(standby: Bool = false, viewingRefusedBy way: String? = nil) async throws
        -> (television: DemoTV, door: HeldTelevision, model: AppModel) {
        let bench = try aBench()
        if let way { bench.defaults.set(way, forKey: DefaultsKey.tvViewingRefused) }
        bench.letTheLooksGo()
        try await bench.cacheAGuide()
        let television = DemoLineUp.television()
        let door = HeldTelevision(television, holding: false)
        let credentials = await registered(with: television)
        let model = bench.model(recorder: NamedRecorder(1), television: door, credentials: credentials)
        await model.start()
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await until("the television was still busy after its connect") { !model.isBusy(for: .tv) }
        if standby { await television.turn("standby") }
        return (television, door, model)
    }

    /// A programme of the cached guide, moved to the air by the real clock: begun `begun` seconds ago, or to begin in
    /// as many where it is negative, and lasting `lasting` seconds, half an hour unless a test says otherwise. Its
    /// station is one the demo's television receives.
    private func onTheAir(_ model: AppModel, begun: TimeInterval = 600,
                          lasting: TimeInterval = 1800) async throws -> GuideProgramRow {
        var program = try await aProgramme(model)
        program.start = Date().addingTimeInterval(-begun)
        program.end = program.start.addingTimeInterval(lasting)
        return program
    }

    /// What the television was sent that a press of テレビで見る sends: the power read, the stations read, a key and
    /// the request.
    private func sentToSwitch(_ television: DemoTV) async -> [String] {
        await television.calls.map { String($0.prefix { $0 != " " }) }
            .filter { ["getPowerStatus", "getContentList", "X_SendIRCC", "setPlayContent"].contains($0) }
    }

    /// テレビで見る is offered for a programme on the air, with a television saved, by the rule the television's driver
    /// switches by (`TVDriver.whyNot(tuningTo:)`): not before it begins, not once it is over, and not in a home with
    /// no television. A television saved and not connected, part way through its attach, is offered it all the
    /// same: the press says why at the door. Opening the sheet, and asking what it offers, sends the television
    /// nothing: its power is not read until the button is pressed.
    func testWatchingIsOfferedForAProgrammeOnTheAirWithATelevision() async throws {
        let (television, _, model) = try await atHomeWithTheTelevision()
        let program = try await onTheAir(model)
        let before = await sentToSwitch(television)

        let sheet = ProgramSheetState(program: program, model: model)
        await sheet.opened()
        XCTAssertTrue(sheet.offersWatching)
        XCTAssertEqual(sheet.watchingPlace, .watch)
        XCTAssertFalse(sheet.holdsWatching)
        let ahead = try await onTheAir(model, begun: -3600), over = try await onTheAir(model, begun: 3600)
        XCTAssertFalse(ProgramSheetState(program: ahead, model: model).offersWatching, "offered before it began")
        XCTAssertFalse(ProgramSheetState(program: over, model: model).offersWatching, "offered once it was over")
        XCTAssertNil(ProgramSheetState(program: over, model: model).watchingPlace, "something stood there once over")
        expectEqual(await sentToSwitch(television), before, "the television was sent something as the sheet opened")

        let (_, alone) = try await connected()
        let onTheRecorders = try await onTheAir(alone)
        XCTAssertFalse(ProgramSheetState(program: onTheRecorders, model: alone).offersWatching,
                       "offered with no television")
        XCTAssertNil(ProgramSheetState(program: onTheRecorders, model: alone).watchingPlace,
                     "something stood there with no television")

        let bench = try aBench()
        try await bench.cacheAGuide()
        let attaching = DemoLineUp.television()
        let door = HeldTelevision(attaching)
        addTeardownBlock { await door.letGo() }
        let credentials = await registered(with: attaching)
        let unconnected = bench.model(recorder: NamedRecorder(1), television: door, credentials: credentials)
        await unconnected.start()
        try await until("the television's attach was never under way") { await door.isHolding }
        XCTAssertFalse(unconnected.tvDriver?.canBeAsked ?? true)
        let whileAttaching = try await onTheAir(unconnected)
        XCTAssertTrue(ProgramSheetState(program: whileAttaching, model: unconnected).offersWatching,
                      "not offered with the television not connected")
    }

    /// The press goes to the television under its line, and the sheet is held while it is out, the button among
    /// it, as for the sheet's other requests. The television is switched to the programme's station, as its own
    /// list gives it, once; taken, nothing is said and the sheet stays open.
    func testWatchingSwitchesTheTelevisionUnderItsLineAndHoldsTheButton() async throws {
        let (television, door, model) = try await atHomeWithTheTelevision()
        let program = try await onTheAir(model)
        let sheet = ProgramSheetState(program: program, model: model)
        await door.hold(only: "setPlayContent")

        sheet.watchOnTheTelevision()

        XCTAssertEqual(sheet.requestLine, TVDriver.tuningLine)
        XCTAssertTrue(sheet.holdsTheSheet)
        try await until("the request never reached the television") { await door.isHolding }
        XCTAssertTrue(sheet.holdsWatching, "the button was not held while the television worked")
        await door.letGo()
        try await until("the television's answer never came back") { !sheet.holdsTheSheet }
        XCTAssertEqual(shown(sheet), "nothing")
        XCTAssertFalse(sheet.done, "the sheet closed")
        XCTAssertFalse(sheet.holdsWatching)
        let played = zip(await television.calls, await television.bodies).filter { $0.0.hasPrefix("setPlayContent") }
        XCTAssertEqual(played.count, 1)
        let body = try XCTUnwrap(played.first?.1)
        XCTAssertTrue(body.contains("trip=65534.65533.\(program.serviceID)&srvName=\(program.serviceName)"), body)
    }

    /// A television in standby is sent nothing but the power's read, and the sheet asks whether to switch it on, in
    /// its own question with the remote's yes and the sheets' キャンセル. The no sends nothing; the yes, under the
    /// line of switching on, switches it on and then to the station, once, and says nothing.
    func testATelevisionInStandbyIsAskedAboutAndOnlyTheYesSwitchesItOn() async throws {
        let (television, _, model) = try await atHomeWithTheTelevision(standby: true)
        let sheet = ProgramSheetState(program: try await onTheAir(model), model: model)
        let before = await sentToSwitch(television).count

        sheet.watchOnTheTelevision()
        try await until("the television in standby was not asked about") { sheet.ask != nil }

        XCTAssertEqual(shown(sheet), "switch on to watch")
        let value = try XCTUnwrap(sheet.asked)
        XCTAssertEqual(value.title, ProgramSheetState.switchOnQuestion)
        XCTAssertEqual(value.message, "")
        XCTAssertEqual(value.action, .init(label: ProgramSheetState.switchOnLabel, destructive: false, held: false))
        XCTAssertEqual(value.closing, SheetWords.cancelLabel)
        expectEqual(Array(await sentToSwitch(television).dropFirst(before)), ["getPowerStatus"])

        try press(sheet, acting: false)
        XCTAssertFalse(sheet.holdsTheSheet)
        expectEqual(Array(await sentToSwitch(television).dropFirst(before)), ["getPowerStatus"])
        expectEqual(await television.power, "standby")

        sheet.watchOnTheTelevision()
        try await until("the television in standby was not asked about again") { sheet.ask != nil }
        try press(sheet, acting: true)
        XCTAssertEqual(sheet.requestLine, TVDriver.switchingOnLine)
        try await until("the yes never came back") { !sheet.holdsTheSheet }
        XCTAssertEqual(shown(sheet), "nothing")
        XCTAssertFalse(sheet.done)
        expectEqual(await television.power, "active")
        let sent = await sentToSwitch(television)
        XCTAssertEqual(sent.filter { $0 == "X_SendIRCC" }.count, 1)
        XCTAssertEqual(sent.filter { $0 == "setPlayContent" }.count, 1)
    }

    /// What the television's driver says of a press that was not taken is the sheet's one answer, in the driver's
    /// sentence: a station the television does not list. The question whether to switch it on goes with the
    /// television's lists, as the other questions about the television do.
    func testWhatWasNotTakenIsSaidInTheDriversSentence() async throws {
        let (television, _, model) = try await atHomeWithTheTelevision()
        var program = try await onTheAir(model)
        program.serviceID = 0xFFFF
        let sheet = ProgramSheetState(program: program, model: model)

        sheet.watchOnTheTelevision()
        try await until("the television's answer never came back") { !sheet.holdsTheSheet }

        XCTAssertEqual(shown(sheet), "failed")
        let report = try XCTUnwrap(sheet.asked)
        XCTAssertEqual(report.title, SheetWords.failureTitle)
        XCTAssertEqual(report.message, TVDriver.stationNotListed.asABody)
        XCTAssertNil(report.action, "a report was given a button that does something")
        XCTAssertEqual(report.closing, "OK")
        expectFalse(await television.calls.contains { $0.hasPrefix("setPlayContent") }, "sent all the same")
        try press(sheet, acting: false)

        await television.turn("standby")
        let asking = ProgramSheetState(program: try await onTheAir(model), model: model)
        asking.watchOnTheTelevision()
        try await until("the television in standby was not asked about") { asking.ask != nil }
        await model.adopt(host: Bench.otherHost)
        XCTAssertEqual(model.host, Bench.otherHost, "set up wrong: the other recorder was not chosen")
        asking.movedUnderTheSheet()
        XCTAssertEqual(shown(asking), "switch on to watch", "the recorder's let-go took the television's question")
        try await until("the television was still at work") { !model.isBusy(for: .tv) }
        let settings = TVSettingsState(model: model)
        await settings.remove()
        await settings.confirmRemoving()
        XCTAssertNil(model.tv, "set up wrong: the television was not taken away")
        asking.movedUnderTheSheet()
        XCTAssertEqual(shown(asking), "nothing", "the question stayed with the television's lists let go of")
    }

    // MARK: - what moves under the sheet

    /// Told with nothing moved under it, the sheet keeps all it holds: a television's reservation picked for
    /// deletion, a repeat and a disk picked, and what the recorder is to be asked.
    func testTheSheetToldWithNothingMovedKeepsWhatItHolds() async throws {
        let model = try await atHome()
        let programs = try await programmesNotReserved(model, 1)
        let program = try XCTUnwrap(programs.first)
        expectEqual(await model.reserve(program, on: .tv, quality: "DR", repeating: "none"), .made(saying: nil))
        let sheet = ProgramSheetState(program: program, model: model)
        let made = try XCTUnwrap(sheet.televisions)
        sheet.delete(made)
        sheet.repeating = "daily"
        sheet.chosenDisk = "HDD"
        let key = sheet.checkKey

        sheet.movedUnderTheSheet()
        sheet.movedUnderTheSheet()
        XCTAssertEqual([shown(sheet), sheet.repeating, sheet.chosenDisk], ["cancel", "daily", "HDD"])
        XCTAssertEqual(sheet.checkKey, key, "the recorder was to be asked again with nothing moved")
    }

    /// What an answer moves is answered at the next telling, which that move brings, and not before: the USB disk
    /// let go of under the question that names it, the recorder holding the programme by then, has 録画予約 go to
    /// the television as the question goes, and the television's 録画予約 start from no repeat as the sheet is
    /// told again.
    func testWhatAnAnswerMovesIsAnsweredAtTheNextTelling() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        bench.slotReadAgainAfter = .milliseconds(50)
        bench.slotSettling = SlotSettling(every: .milliseconds(5), for: .milliseconds(25),
                                          connectFor: SlotSettling.aConnect)
        let recorder = NamedRecorder(1)
        await recorder.answer("X_GetMediaInfo", with: .result(USBSlot.answer()), times: 1)
        let television = DemoLineUp.television()
        let credentials = await registered(with: television)
        let model = bench.model(recorder: recorder, television: HeldTelevision(television, holding: false),
                                credentials: credentials)
        await model.start()
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        XCTAssertEqual(model.usbDisk, USBSlot.disk())
        let programs = try await programmesNotReserved(model, 1)
        let program = try XCTUnwrap(programs.first)
        let sheet = ProgramSheetState(program: program, model: model)
        sheet.repeating = "daily"
        sheet.chosenDisk = "USBHDD"
        sheet.reserve()
        XCTAssertEqual(shown(sheet), "reserve on レコーダー, USBHDD")
        expectEqual(await model.reserve(program, on: .recorder, quality: "DR", repeating: "none"), .made(saying: nil))
        XCTAssertEqual(sheet.device, .recorder, "録画予約 left the recorder with its question up")

        await reconnect(model)
        try await until("the disk was not let go") { model.usbDisk == nil }
        sheet.movedUnderTheSheet()
        XCTAssertEqual([shown(sheet), sheet.repeating], ["nothing", "daily"])
        XCTAssertEqual(sheet.device, .tv)
        sheet.movedUnderTheSheet()
        XCTAssertEqual(sheet.repeating, "none", "a repeat picked under the recorder was carried to the television")
    }

    /// The demo left lets go of the invented recorder's lists and of its USB disk in the same turn: the question
    /// that names the disk goes, and the disk picked with it. The recorder after it, attached, is asked again what
    /// the reservation would clash with.
    func testLeavingTheDemoMovesTheRecordersListsAndItsDiskAtOnce() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        addTeardownBlock { await recorder.letGo() }
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await untilConnected(model)
        await model.enterDemo()
        try await until("the demo's USB disk was never known") { model.usbDisk != nil }
        let programs = try await programmesNotReserved(model, 1)
        let sheet = ProgramSheetState(program: try XCTUnwrap(programs.first), model: model)
        sheet.chosenDisk = try XCTUnwrap(model.usbDisk).destination
        sheet.reserve()
        XCTAssertEqual(shown(sheet), "reserve on レコーダー, USBHDD")
        let key = sheet.checkKey

        await recorder.hold()
        let letGo = model.timesForgotten
        let leaving = Task { await model.leaveDemo() }
        try await until("the demo's recorder was never let go of") { model.timesForgotten == letGo + 1 }
        XCTAssertNil(model.usbDisk, "set up wrong: the demo's USB disk stayed")
        sheet.movedUnderTheSheet()
        XCTAssertEqual([shown(sheet), sheet.chosenDisk ?? "none"], ["nothing", "none"])
        await recorder.letGo()
        await leaving.value
        XCTAssertTrue(model.connected, "the recorder from before the demo was not connected")
        sheet.movedUnderTheSheet()
        XCTAssertNotEqual(sheet.checkKey, key, "the recorder after the demo was not asked what it clashes with")
    }

    // MARK: - 視聴予約

    /// What the television was sent that has to do with its reservations: the list read and a create or a delete.
    private func sentToReserve(_ television: DemoTV) async -> [String] {
        await television.calls.map { String($0.prefix { $0 != " " }) }
            .filter { ["getScheduleList", "addSchedule", "deleteSchedule", "getConflictScheduleList"].contains($0) }
    }

    /// 視聴予約する is offered for a programme not yet begun, with a television saved, in the place テレビで見る takes
    /// while a programme is on the air: one or the other, never both, and neither for a programme that is over or in
    /// a home with no television. Opening the sheet, and asking what it offers, sends the television nothing.
    func testAViewingReservationIsOfferedForAProgrammeAheadWhereWatchingIsNot() async throws {
        let (television, _, model) = try await atHomeWithTheTelevision()
        let before = await sentToReserve(television)
        let ahead = try await onTheAir(model, begun: -3600), onAir = try await onTheAir(model)
        let over = try await onTheAir(model, begun: 3600)

        let sheet = ProgramSheetState(program: ahead, model: model)
        await sheet.opened()
        XCTAssertTrue(sheet.offersAViewingReservation)
        XCTAssertFalse(sheet.offersWatching)
        XCTAssertNil(sheet.viewing)
        XCTAssertNil(sheet.viewingWaiting)
        XCTAssertEqual(sheet.watchingPlace, .reserveToWatch)
        XCTAssertFalse(sheet.holdsWatching)
        let watching = ProgramSheetState(program: onAir, model: model)
        XCTAssertTrue(watching.offersWatching)
        XCTAssertFalse(watching.offersAViewingReservation, "offered beside テレビで見る")
        let ended = ProgramSheetState(program: over, model: model)
        XCTAssertFalse(ended.offersWatching || ended.offersAViewingReservation, "offered once it was over")
        expectEqual(await sentToReserve(television), before, "the television was sent something as the sheet opened")

        let (_, alone) = try await connected()
        let onTheRecorders = try await onTheAir(alone, begun: -3600)
        XCTAssertFalse(ProgramSheetState(program: onTheRecorders, model: alone).offersAViewingReservation,
                       "offered with no television")
    }

    /// 視聴予約する asks first, with what the television will do then; the no sends nothing. The yes goes under the
    /// television's line for it, the sheet held, by the queue's road: the television is sent no question of what it
    /// would stop from recording, and makes a reminder. Made, the sheet closes. Opened again it says the programme is
    /// reserved to watch, with the delete and not the offer, and 録画予約 is still the television's to take as well:
    /// a viewing reservation takes no device out of 予約先. The delete asks in its own words, and takes the reminder off.
    func testTheYesReservesItToWatchAndTheSheetThenSaysSoWithTheDelete() async throws {
        let (television, door, model) = try await atHomeWithTheTelevision()
        let program = try await onTheAir(model, begun: -3600)
        let sheet = ProgramSheetState(program: program, model: model)
        let before = await sentToReserve(television)

        sheet.reserveToWatch()

        XCTAssertEqual(shown(sheet), "reserve to watch")
        let when = "\(Format.dateTime.string(from: program.start)) \(program.serviceName)\n"
        let value = try XCTUnwrap(sheet.asked)
        XCTAssertEqual(value.title, ProgramSheetState.reserveToWatchQuestion)
        XCTAssertEqual(value.message, when + "開始時刻になると、テレビがこの番組に切り替わります。"
                       + "テレビの電源が切れているときは、開始の約 1 分前に電源が入ります。")
        XCTAssertEqual(value.action,
                       .init(label: ProgramSheetState.reserveToWatchAction, destructive: false, held: false))
        XCTAssertEqual(value.closing, SheetWords.cancelLabel)
        try press(sheet, acting: false)
        expectEqual(await sentToReserve(television), before, "the no sent something")

        await door.hold(only: "addSchedule")
        sheet.reserveToWatch()
        try press(sheet, acting: true)
        XCTAssertEqual(sheet.requestLine, TVDriver.reservingToWatchLine)
        XCTAssertTrue(sheet.holdsTheSheet)
        try await until("the create never reached the television") { await door.isHolding }
        XCTAssertTrue(sheet.holdsWatching)
        await door.letGo()
        try await until("the viewing reservation never came back") { sheet.done }
        let sent = Array(await sentToReserve(television).dropFirst(before.count))
        XCTAssertFalse(sent.contains("getConflictScheduleList"), "a viewing reservation asked what it would stop")
        XCTAssertEqual(sent.filter { $0 == "addSchedule" }.count, 1)
        expectEqual(await television.schedules.filter { $0.eventId == program.eventID }.map(\.type), ["reminder"])

        let again = ProgramSheetState(program: program, model: model)
        let held = try XCTUnwrap(again.viewing)
        XCTAssertEqual(held.kind, .viewing)
        XCTAssertFalse(again.offersAViewingReservation)
        XCTAssertEqual(again.watchingPlace, .viewingHeld(held))
        XCTAssertNil(again.televisions, "the viewing reservation was taken for the television's recording")
        XCTAssertTrue(model.destinations(for: program).contains(.tv), "a viewing reservation took the television away")

        again.delete(held)
        XCTAssertEqual(again.asked?.title, SheetWords.deleteViewingQuestion)
        try press(again, acting: true)
        XCTAssertEqual(again.requestLine, TVDriver.deletingLine)
        try await until("the delete never came back") { again.done }
        expectEqual(await television.schedules.filter { $0.eventId == program.eventID }, [])
    }

    /// A viewing reservation that waits on this phone is said as waiting, in the place of 視聴予約する, and with a
    /// waiting row's paths: its delete, and もう一度送る once the television has refused it. The guide marks it in
    /// words of its own, and a recording waiting for the same programme is the mark that wins.
    func testAViewingReservationThatWaitsIsSaidAsWaiting() async throws {
        let (_, _, model) = try await atHomeWithTheTelevision()
        let program = try await onTheAir(model, begun: -3600)
        let store = try XCTUnwrap(model.store)
        let request = try XCTUnwrap(ReservationRequest(program: program, quality: TVDriver.recordsIn,
                                                       repeating: "none"))
        try await store.queue(PendingReservation(request: request, serviceName: program.serviceName,
                                                 problem: "断られました", target: .tv, kind: .viewing))
        await model.loadPending()
        let row = try XCTUnwrap(model.pending.first { $0.kind == .viewing }, "the viewing reservation did not wait")

        let sheet = ProgramSheetState(program: program, model: model)
        XCTAssertEqual(sheet.viewingWaiting, row)
        XCTAssertFalse(sheet.offersAViewingReservation)
        XCTAssertEqual(sheet.watchingPlace, .viewingWaiting(row))
        XCTAssertNil(sheet.waiting(on: .tv), "the viewing reservation was taken for the television's recording")
        XCTAssertEqual(ProgramSheetState.viewingWaitingLine, "視聴予約は送信待ちです")
        XCTAssertEqual(GuideMark(reservation: model.reservation(for: program), pending: model.pending(for: program)),
                       GuideMark(reservation: nil, pending: row))
        XCTAssertEqual(GuideMark(reservation: nil, pending: row)?.word, "視聴・送信待ち")

        // Deleted beside a recording of the programme that waits for the television too: the sheet closes for the
        // row that went, and the recording still waits.
        let recording = PendingReservation(request: request, serviceName: program.serviceName, problem: "断られました",
                                           target: .tv)
        try await store.queue(recording)
        await model.loadPending()
        sheet.deleteWaiting(row)
        XCTAssertEqual(shown(sheet), "cancel pending")
        try press(sheet, acting: true)
        try await until("the waiting row was never deleted") { sheet.done }
        XCTAssertNil(model.viewingWaiting(for: program))
        XCTAssertEqual(model.pending(for: program, on: .tv)?.id, recording.id)
    }

    /// A viewing reservation the television holds and one waiting on this phone for the same programme -- one the
    /// television refused, which no sending takes up on its own -- stand in one place, and it is the one held's.
    func testTheViewingReservationHeldStandsInThePlaceBeforeOneThatWaits() async throws {
        let (_, _, model) = try await atHomeWithTheTelevision()
        let program = try await onTheAir(model, begun: -3600)
        let sheet = ProgramSheetState(program: program, model: model)
        sheet.reserveToWatch()
        try press(sheet, acting: true)
        try await until("the viewing reservation never came back") { sheet.done }
        let held = try XCTUnwrap(model.viewing(for: program), "the television did not hold it")

        let request = try XCTUnwrap(ReservationRequest(program: program, quality: TVDriver.recordsIn,
                                                       repeating: "none"))
        try await XCTUnwrap(model.store).queue(PendingReservation(
            request: request, serviceName: program.serviceName, problem: "断られました", target: .tv, kind: .viewing))
        await model.loadPending()
        let row = try XCTUnwrap(model.viewingWaiting(for: program), "the viewing reservation did not wait")

        let both = ProgramSheetState(program: program, model: model)
        XCTAssertEqual(both.viewing, held)
        XCTAssertEqual(both.viewingWaiting, row)
        XCTAssertEqual(both.watchingPlace, .viewingHeld(held), "the one waiting stood before the one held")
    }

    /// A programme's sheet asks for a viewing reservation of it, and the television turns the create down as an
    /// operation it does not have (15).
    private func refuseAViewing(of program: GuideProgramRow, _ television: DemoTV,
                                _ model: AppModel) async throws -> ProgramSheetState {
        await television.atTheNextCreate(.answered(code: 15))
        let sheet = ProgramSheetState(program: program, model: model)
        sheet.reserveToWatch()
        try press(sheet, acting: true)
        try await until("the refusal never came back") { !sheet.holdsTheSheet && sheet.ask != nil }
        return sheet
    }

    private func offersAViewing(of program: GuideProgramRow, _ model: AppModel) -> Bool {
        ProgramSheetState(program: program, model: model).offersAViewingReservation
    }

    /// A television with no viewing reservations is offered 視聴予約する until it has turned one down, which only the
    /// create can tell. The press says why, as it is kept on the row, and the way that was refused is kept of the
    /// television: a sheet of another programme ahead has nothing in that place, while the first programme's still
    /// says its reservation as waiting, with its reason and its delete.
    func testATelevisionThatTurnedAViewingReservationDownIsOfferedNoOther() async throws {
        let (television, _, model) = try await atHomeWithTheTelevision()
        let programs = try await programmesNotReserved(model, 2)
        XCTAssertTrue(offersAViewing(of: programs[0], model) && offersAViewing(of: programs[1], model))
        let another = ProgramSheetState(program: programs[1], model: model)

        let sheet = try await refuseAViewing(of: programs[0], television, model)

        let row = try XCTUnwrap(model.viewingWaiting(for: programs[0]), "the reservation turned down was not kept")
        XCTAssertEqual(row.problem, TVDriver.viewingNotTaken)
        XCTAssertEqual(shown(sheet), "kept")
        XCTAssertTrue(try XCTUnwrap(sheet.asked).message.contains(TVDriver.viewingNotTaken))
        XCTAssertEqual(model.defaults.string(forKey: DefaultsKey.tvViewingRefused), TVDriver.viewingAskedBy)
        XCTAssertFalse(another.offersAViewingReservation, "offered to a television known to have none")
        XCTAssertNil(another.watchingPlace)
        XCTAssertEqual(ProgramSheetState(program: programs[0], model: model).watchingPlace, .viewingWaiting(row))
    }

    /// What was kept is read as the model is made, so a television that turned one down before this launch is
    /// offered none from the start. Kept of a way the app no longer asks by, it counts for nothing.
    func testWhatWasRefusedBeforeThisLaunchCountsOnlyWhileTheAppAsksThatWay() async throws {
        for (way, offered) in [(TVDriver.viewingAskedBy, false), ("an older way", true)] {
            let (_, _, model) = try await atHomeWithTheTelevision(viewingRefusedBy: way)
            let program = try await programmesNotReserved(model, 1)[0]
            XCTAssertEqual(offersAViewing(of: program, model), offered, way)
        }
    }

    /// The row held sent again, which the television then takes, forgets what was kept: it has viewing reservations.
    func testAHeldViewingReservationTheTelevisionThenTakesIsOfferedAgain() async throws {
        let (television, _, model) = try await atHomeWithTheTelevision()
        let programs = try await programmesNotReserved(model, 2)
        _ = try await refuseAViewing(of: programs[0], television, model)
        XCTAssertFalse(offersAViewing(of: programs[1], model), "set up wrong: the refusal was not kept")

        await model.resend(try XCTUnwrap(model.viewingWaiting(for: programs[0])))

        XCTAssertNotNil(model.viewing(for: programs[0]), "set up wrong: the television did not take it")
        XCTAssertNil(model.defaults.string(forKey: DefaultsKey.tvViewingRefused))
        XCTAssertTrue(offersAViewing(of: programs[1], model))
    }

    /// The television registered again is offered it again, and one taken away takes what was kept with it. What a
    /// round still out on a television let go of hears is not kept of the one in play, nor of none.
    func testRegisteringTheTelevisionAndTakingItAwayForgetWhatWasRefused() async throws {
        let (television, _, model) = try await atHomeWithTheTelevision()
        let programs = try await programmesNotReserved(model, 3)
        let before = try XCTUnwrap(model.tvHost)
        _ = try await refuseAViewing(of: programs[0], television, model)
        XCTAssertFalse(offersAViewing(of: programs[1], model), "set up wrong: the refusal was not kept")

        expectEqual(await model.registerTV(at: Bench.tvHost, pin: nil), .registered)
        XCTAssertNil(model.defaults.string(forKey: DefaultsKey.tvViewingRefused), "kept through a registration")
        XCTAssertTrue(offersAViewing(of: programs[1], model), "not offered after a registration")
        before.keepTheWayViewingWasRefused(TVDriver.viewingAskedBy)
        XCTAssertNil(model.defaults.string(forKey: DefaultsKey.tvViewingRefused), "a host let go of wrote")
        XCTAssertTrue(offersAViewing(of: programs[1], model), "a host let go of told the model")

        try await untilTheTelevisionIsConnected(model)
        _ = try await refuseAViewing(of: programs[1], television, model)
        XCTAssertFalse(offersAViewing(of: programs[2], model), "set up wrong: the second refusal was not kept")
        try await until("the television was still at work") { !model.isBusy(for: .tv) }
        expectTrue(await model.takeTheTelevisionAway(counted: 2), "set up wrong: the television stayed")
        XCTAssertNil(model.defaults.string(forKey: DefaultsKey.tvViewingRefused), "kept of a television taken away")
        XCTAssertNil(model.savedViewingRefused)
    }

    /// What the real television turned down is not held against the demo's, which is offered 視聴予約する, and what the
    /// demo's turns down is the demo's alone: the real one's is as it was through the demo, and read again after it.
    func testWhatTheRealTelevisionTurnedDownIsNotHeldAgainstTheDemos() async throws {
        let (_, _, model) = try await atHomeWithTheTelevision(viewingRefusedBy: TVDriver.viewingAskedBy)
        let kept = { model.defaults.string(forKey: DefaultsKey.tvViewingRefused) }
        await model.enterDemo()
        try await untilIdle(model)
        XCTAssertNil(model.savedViewingRefused, "the real television's was read in the demo")
        expectEqual(await model.registerTV(at: DemoTV.host, pin: nil), .pinNeeded)
        expectEqual(await model.registerTV(at: DemoTV.host, pin: DemoTV.pin), .registered)
        try await untilTheTelevisionIsConnected(model)
        XCTAssertEqual(kept(), TVDriver.viewingAskedBy, "the demo's registration forgot the real television's")
        let programs = try await programmesNotReserved(model, 2)
        XCTAssertTrue(offersAViewing(of: programs[0], model))
        let demos = try XCTUnwrap(model.theDemo?.television)
        _ = try await refuseAViewing(of: programs[0], demos, model)
        XCTAssertFalse(offersAViewing(of: programs[1], model), "the demo's refusal was not kept in the demo")
        model.removeTV()
        XCTAssertNil(model.savedViewingRefused)
        XCTAssertEqual(kept(), TVDriver.viewingAskedBy, "the demo's television took the real one's with it")

        await model.leaveDemo()
        try await untilTheTelevisionIsConnected(model)
        XCTAssertEqual(kept(), TVDriver.viewingAskedBy)
        let program = try await programmesNotReserved(model, 1)[0]
        XCTAssertFalse(offersAViewing(of: program, model), "what was kept was not read again after the demo")
    }

    /// The words of the viewing reservation on the programme's sheet, byte for byte.
    func testAViewingReservationSaysItsWords() {
        XCTAssertEqual([ProgramSheetState.reserveToWatchLabel, ProgramSheetState.reserveToWatchQuestion,
                        ProgramSheetState.reserveToWatchAction, ProgramSheetState.viewingReservedLine,
                        ProgramSheetState.deleteViewingLabel, SheetWords.deleteViewingQuestion],
                       ["視聴予約する", "視聴予約しますか？", "予約する", "視聴予約済みです", "視聴予約を削除",
                        "この視聴予約を削除しますか？"])
    }

    /// The words テレビで見る says, byte for byte: the button, and the question before a television in standby is
    /// switched on with its yes, the remote's word for that.
    func testWatchingSaysItsWords() {
        XCTAssertEqual([ProgramSheetState.watchLabel, ProgramSheetState.switchOnQuestion,
                        ProgramSheetState.switchOnLabel],
                       ["テレビで見る", "テレビの電源を入れて切り替えますか？", "電源を入れる"])
        XCTAssertEqual(ProgramSheetState.switchOnLabel, RemoteState.confirmLabel)
    }

    // MARK: - the programme's start and end

    /// While the sheet follows the clock (`followTheClock`), what it offers by the clock is offered afresh at the
    /// programme's start and at its end, and a screen that read it is told, as Observation tells a view: before the
    /// programme begins, 視聴予約する and not テレビで見る; as it begins, テレビで見る in its place; once it is over,
    /// neither, nor 録画予約. The following ends by itself after the end.
    func testWhatIsOfferedByTheClockIsOfferedAfreshAsTheProgrammeBeginsAndEnds() async throws {
        let (_, _, model) = try await atHomeWithTheTelevision()
        let sheet = ProgramSheetState(program: try await onTheAir(model, begun: -3, lasting: 3), model: model)
        await sheet.opened()
        XCTAssertTrue(sheet.offersAViewingReservation, "視聴予約する was not offered before the programme began")
        XCTAssertFalse(sheet.offersWatching, "テレビで見る was offered before the programme began")
        XCTAssertFalse(sheet.past)

        let begins = watching { _ = sheet.offersWatching }
        let following = Following(sheet)
        defer { following.task.cancel() }
        try await until("a screen that read テレビで見る was not told as the programme began") { begins.yes }
        XCTAssertTrue(sheet.offersWatching, "テレビで見る was not offered once the programme had begun")
        XCTAssertFalse(sheet.offersAViewingReservation, "視聴予約する was offered once the programme had begun")
        XCTAssertNil(sheet.viewing)
        XCTAssertFalse(sheet.past)

        let ends = watching { _ = sheet.past }
        try await until("a screen that read whether the programme is over was not told as it ended") { ends.yes }
        XCTAssertTrue(sheet.past)
        XCTAssertFalse(sheet.offersWatching, "テレビで見る was offered once the programme was over")
        XCTAssertFalse(sheet.offersAViewingReservation, "視聴予約する was offered once the programme was over")
        XCTAssertFalse(sheet.offersAReservation(on: .recorder) || sheet.offersAReservation(on: .tv),
                       "録画予約 was offered once the programme was over")
        try await until("the following did not end by itself after the programme's end") { following.ended }
    }

    /// A programme that begins after the sheet's state was made and before the clock is followed -- while the sheet
    /// opened -- is counted as the following begins: a screen drawn before the start is told.
    func testAStartPassedWhileTheSheetOpenedIsCountedAsTheFollowingBegins() async throws {
        let (_, _, model) = try await atHomeWithTheTelevision()
        let program = try await onTheAir(model, begun: -2)
        let sheet = ProgramSheetState(program: program, model: model)
        let begins = watching { _ = sheet.offersWatching }
        try await until("the programme did not begin") { program.start <= Date() }
        XCTAssertFalse(begins.yes, "a screen was told of the start with nothing following the clock")

        let following = Following(sheet)
        defer { following.task.cancel() }
        try await until("a screen drawn before the start was not told as the following began") { begins.yes }
        XCTAssertTrue(sheet.offersWatching)
    }

    /// The following of the clock ends as soon as the task it is awaited in is cancelled, as the sheet goes, long
    /// before a moment of its programme, which is an hour ahead: nothing is counted.
    func testFollowingTheClockEndsAsItsTaskIsCancelled() async throws {
        let (_, model) = try await connected()
        let sheet = ProgramSheetState(program: try await onTheAir(model, begun: -3600), model: model)
        let told = watching { _ = sheet.past }
        let following = Following(sheet)
        try await afterTheQueuesTurn()
        XCTAssertFalse(following.ended, "the following ended before the programme began")

        following.task.cancel()
        try await until("the following went on once its task was cancelled") { following.ended }
        XCTAssertFalse(told.yes, "a moment of a programme an hour ahead was counted")
    }

    /// The following of the clock a sheet does (`followTheClock`), in a task of its own, and whether it has ended.
    @MainActor
    private final class Following {
        private(set) var ended = false
        private(set) var task: Task<Void, Never>!

        init(_ sheet: ProgramSheetState) {
            task = Task { [weak self] in
                await sheet.followTheClock()
                self?.ended = true
            }
        }
    }

    /// Whether what `read` read has been told of a change since: set by Observation, from whichever thread makes
    /// the change, and read by the test.
    private final class Told: @unchecked Sendable {
        private let lock = NSLock()
        private var told = false
        var yes: Bool { lock.withLock { told } }
        func tell() { lock.withLock { told = true } }
    }

    /// Reads what `read` reads as a view does, and hands back what says whether that was told of a change since.
    private func watching(_ read: () -> Void) -> Told {
        let told = Told()
        withObservationTracking(read, onChange: { told.tell() })
        return told
    }
}
