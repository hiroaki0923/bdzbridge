import Foundation
import Observation
@testable import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// The sheets over the windows: a programme reserved from its sheet and a reservation changed and deleted, a recording
/// protected and deleted, and as on iOS a television's recording played on the television from its sheet, a programme
/// on the air watched on the television (テレビで見る), and a programme not yet begun reserved to watch (視聴予約): offered,
/// made, held, waiting and deleted, and shown in the guide, the reservations' list and the reservation's own sheet.
final class SheetWindowTests: WindowTestCase {
    @MainActor
    func testAProgrammeIsReservedFromItsSheetAndTheGuideMarksIt() async throws {
        let app = await demo()
        let guide = app.guide()
        let row = try await aProgrammeToReserve(guide)
        let opening = await guide.open(row.id)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        let opened = await until(sheet.read) { $0.offer == .recorder && !$0.reserveHeld && !$0.conflictsLine.isEmpty }
        XCTAssertEqual(opened.title, row.title)
        XCTAssertNil(opened.recorders)
        XCTAssertTrue(opened.qualities.contains { $0.code == opened.quality }, "the mode starts at one offered")
        XCTAssertTrue(opened.repeats.contains { $0.code == "none" })
        // In the model's words: its own, the modes and repeats offered, and what the recorder said of the clashes.
        XCTAssertEqual([opened.destinationLabel, opened.reserveHeading, opened.reserveLabel, opened.changeLabel,
                        opened.sendAgainLabel, opened.deleteWaitingLabel],
                       [ProgramSheetState.destination, ProgramSheetState.reserveHeading, ProgramSheetState.reserveLabel,
                        ProgramSheetState.changeLabel, ProgramSheetState.sendAgainLabel,
                        ProgramSheetState.deleteWaitingLabel])
        XCTAssertEqual(opened.qualities.map(\.label), RecorderDriver.recordsIn.map(SheetWords.qualityLabel))
        XCTAssertEqual(opened.repeats.map(\.label), sheet.sheet.repeatOptions.map(SheetWords.repeatLabel))
        XCTAssertEqual(opened.qualityAlone, "", "the recorder's mode is a choice")
        XCTAssertEqual(opened.conflictsLine, sheet.sheet.conflicts.map(ProgramSheetState.conflictsLine))
        XCTAssertEqual(opened.waking, "", "a line at the top with the recorder awake")

        await sheet.reserve()
        let asked = await until(sheet.read) { $0.asked != nil }
        XCTAssertEqual(asked.asked?.title, "この番組を録画予約しますか？")
        XCTAssertEqual(asked.asked?.action, "予約する")
        XCTAssertTrue(asked.asked?.message.contains(row.station) == true)
        await sheet.act(asked.asked?.key ?? "")
        let made = await until(sheet.read) { $0.done || $0.asked != nil }
        XCTAssertTrue(made.done || made.asked?.title.contains(SheetWords.failureTitle) != true,
                      "made: \(made.asked?.message ?? "")")

        let marked = await until(guide.read) { shown in shown.programmes.contains { $0.id == row.id && $0.mark == "予約" } }
        XCTAssertNotNil(marked.programmes.first { $0.id == row.id })
        let reopening = await guide.open(row.id)
        let again = try XCTUnwrap(reopening)
        defer { Task { await again.closed() } }
        let reserved = await until(again.read) { $0.recorders != nil }
        XCTAssertEqual(reserved.recorders?.offersChanging, true)
        XCTAssertNotEqual(reserved.offer, .recorder, "a programme the recorder holds is not offered again")
        let held = try XCTUnwrap(again.sheet.reservation)
        XCTAssertEqual(reserved.recorders?.quality, ProgramSheetState.qualityName(held))
        XCTAssertEqual(reserved.recorders?.repeating, SheetWords.repeatShown(held))

        // 予約を変更する opens the reservation's own sheet over this one.
        let changing = await again.change("recorder")
        let editing = try XCTUnwrap(changing)
        defer { Task { await editing.closed() } }
        let opened2 = await until(editing.read) { !$0.quality.isEmpty }
        XCTAssertEqual(opened2.title, row.title)
        XCTAssertFalse(opened2.onTelevision)
        let none = await again.change("tv")
        XCTAssertNil(none, "the television holds nothing of it")
    }

    /// A reservation of the demo's whose sheet offers the change, opened: one neither recording nor over, which the
    /// list still shows for a while after it ends. The demo's reservations are at times of the day, so which those are
    /// depends on the hour.
    @MainActor
    private func aReservationToChange(_ list: ReservationsWindow) async throws -> (ReservationRow, ReservationSheetWindow) {
        await list.load()
        let listed = await until(list.read) { !$0.sections.isEmpty }
        for row in listed.sections.flatMap(\.rows) where !row.recording && !row.byTheRecorder {
            let opening = await list.open(row.id)
            let sheet = try XCTUnwrap(opening)
            if await !sheet.read().settled { return (row, sheet) }
            await sheet.closed()
        }
        XCTFail("the demo has no reservation to change")
        throw StillWaiting()
    }

    @MainActor
    func testAReservationIsChangedAndDeletedFromItsSheet() async throws {
        let app = await demo()
        let list = await app.reservations()
        let (row, sheet) = try await aReservationToChange(list)
        defer { Task { await sheet.closed() } }
        let opened = await until(sheet.read) { !$0.quality.isEmpty && !$0.buttonsHeld }
        XCTAssertEqual(opened.title, row.title)
        XCTAssertFalse(opened.changed, "nothing changed yet")
        let other = try XCTUnwrap(opened.qualities.first { $0.code != opened.quality })
        // In the model's words: its own labels, the modes and repeats offered, and the mode and the repeat as values.
        XCTAssertEqual([opened.followsLabel, opened.madeByLabel, opened.sizeLabel],
                       [ReservationSheetState.followsLabel, ReservationSheetState.madeByLabel,
                        ReservationSheetState.sizeLabel])
        XCTAssertEqual(opened.qualities.map(\.label), RecorderDriver.recordsIn.map(SheetWords.qualityLabel))
        XCTAssertEqual(opened.repeats.map(\.label), sheet.sheet.repeatOptions.map(SheetWords.repeatLabel))
        XCTAssertEqual(opened.qualityValue, sheet.sheet.qualityShown)
        XCTAssertEqual(opened.repeatValue, SheetWords.repeatShown(sheet.sheet.reservation))

        await sheet.chooseQuality(other.code)
        let changed = await until(sheet.read) { $0.changed }
        XCTAssertEqual(changed.changeLabel, "変更をレコーダーに送る")
        await sheet.sendTheChange()
        _ = await until(sheet.read) { $0.done || $0.asked != nil }
        let relisted = await until(list.read) { shown in
            shown.sections.flatMap(\.rows).contains { $0.title == row.title && $0.details.contains(other.code) }
        }
        let moved = try XCTUnwrap(relisted.sections.flatMap(\.rows).first { $0.title == row.title })

        let reopening = await list.open(moved.id)
        let deleting = try XCTUnwrap(reopening)
        defer { Task { await deleting.closed() } }
        _ = await until(deleting.read) { !$0.buttonsHeld }
        await deleting.delete()
        let question = await until(deleting.read) { $0.asked != nil }
        XCTAssertEqual(question.asked?.title, SheetWords.deleteReservationQuestion)
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [SheetWords.confirmDeleteLabel, SheetWords.cancelLabel])
        await deleting.confirmDelete("not the question shown")
        let stillAsked = await deleting.read()
        XCTAssertNotNil(stillAsked.asked, "a press for another question does nothing")
        await deleting.confirmDelete(question.asked?.key ?? "")
        _ = await until(deleting.read) { $0.done }
        let gone = await until(list.read) { shown in !shown.sections.flatMap(\.rows).contains { $0.title == row.title } }
        XCTAssertFalse(gone.sections.flatMap(\.rows).contains { $0.id == moved.id })
    }

    /// A second press while the first one's request is out does nothing: what Compose shows comes a turn after the
    /// model, and the model's own hold is what the window goes by.
    @MainActor
    func testASecondPressWhileARequestIsOutSendsNothing() async throws {
        let app = await demo()
        let list = await app.reservations()
        let (_, sheet) = try await aReservationToChange(list)
        defer { Task { await sheet.closed() } }
        let opened = await until(sheet.read) { !$0.quality.isEmpty && !$0.buttonsHeld }
        let other = try XCTUnwrap(opened.qualities.first { $0.code != opened.quality })
        await sheet.chooseQuality(other.code)
        _ = await until(sheet.read) { $0.changed }
        await sheet.sendTheChange()
        let sending = await sheet.read()
        XCTAssertFalse(sending.requestLine.isEmpty, "the change is out")
        await sheet.delete()
        let after = await sheet.read()
        XCTAssertNil(after.asked, "no question to delete while the change is out")
        _ = await until(sheet.read) { $0.done || $0.asked != nil }
    }

    /// A recording's sheet protects it, says why it then cannot be deleted, and, unprotected, deletes it after asking
    /// and closes. Writes only to the demo's invented recorder.
    @MainActor
    func testARecordingIsProtectedAndDeletedFromItsSheet() async throws {
        let app = await demo()
        let recordings = await app.recordings()
        await recordings.load()
        let listed = await until(recordings.read) { !$0.rows.isEmpty }
        let row = try XCTUnwrap(listed.rows.first { !$0.recording && !$0.protected })
        let opening = await recordings.open(row.id)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        let opened = await until(sheet.read) { !$0.deleteHeld }
        XCTAssertEqual(opened.title, row.title)
        XCTAssertTrue(opened.offersPlayback)
        XCTAssertEqual(opened.protectLabel, "保護（自動削除の対象外にする）")
        // In the model's words: its own, and the mode as a value.
        XCTAssertEqual([opened.recordedLabel, opened.sizeLabel, opened.viewingLabel, opened.playbackHeading,
                        opened.pauseLabel, opened.stopLabel, opened.powerLabel, opened.deleteLabel],
                       [TitleSheetState.recordedLabel, TitleSheetState.sizeLabel, TitleSheetState.viewingLabel,
                        TitleSheetState.playbackHeading, TitleSheetState.pauseLabel, TitleSheetState.stopLabel,
                        TitleSheetState.powerLabel, TitleSheetState.deleteLabel])
        XCTAssertEqual(opened.quality, sheet.sheet.qualityLabel ?? "")

        await sheet.setProtected(true)
        let protected = await until(sheet.read) { $0.protected && !$0.requestOut }
        XCTAssertEqual(protected.whyNotDeleted, RecorderDriver.protectedCannotBeDeleted.asABody)
        XCTAssertTrue(protected.deleteHeld)
        await sheet.delete()
        let refused = await sheet.read()
        XCTAssertNil(refused.asked, "a protected recording was asked to be deleted")

        await sheet.setProtected(false)
        let unprotected = await until(sheet.read) { !$0.protected && !$0.requestOut && !$0.deleteHeld }
        XCTAssertEqual(unprotected.whyNotDeleted, "")
        await sheet.delete()
        let question = await until(sheet.read) { $0.asked != nil }
        XCTAssertEqual(question.asked?.title, SheetWords.deleteRecordingQuestion)
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [SheetWords.confirmDeleteLabel, SheetWords.cancelLabel])
        await sheet.act(question.asked?.key ?? "")
        _ = await until(sheet.read) { $0.done }
        let after = await until(recordings.read) { shown in !shown.rows.contains { $0.id == row.id } }
        XCTAssertEqual(after.rows.count, listed.rows.count - 1)
    }

    /// The demo with its television added, which is on and lists the keys of its remote, its pause, play and stop
    /// among them, and the recordings on its disk read into the one list.
    @MainActor
    private func withTheDemosTelevision() async throws -> (RecBridgeApp, RecordingsWindow) {
        let app = await demo()
        await addTheDemosTelevision(app)
        let recordings = await app.recordings()
        await recordings.load()
        _ = await until({ app.model.tvRemoteKeys.count }, within: 20) { $0 > 0 }
        await recordings.loadTV()
        _ = await until({ app.model.allTitles.filter { $0.device == .tv }.count }, within: 20) { $0 > 0 }
        return (app, recordings)
    }

    /// One of the television's recordings, not yet watched and not being recorded.
    @MainActor
    private func aTelevisionsRecording(_ app: RecBridgeApp) throws -> RecordedTitle {
        try XCTUnwrap(app.model.allTitles.first { $0.device == .tv && $0.watchState == .unwatched && !$0.recording },
                      "the demo's television listed no recording to play")
    }

    /// The window of `title`'s sheet, the television's power read again every `poll` rather than every five seconds
    /// (`TitleSheetState.init(title:model:poll:)`).
    @MainActor
    private func titleSheet(_ title: RecordedTitle, _ app: RecBridgeApp,
                            poll: Duration = .milliseconds(100)) -> TitleSheetWindow {
        TitleSheetWindow(TitleSheetState(title: title, model: app.model, poll: poll), model: app.model)
    }

    /// The television's power key pressed by other means than the sheet, as its own remote would: its power turned
    /// over.
    @MainActor
    private func turnTheTelevisionOver(_ app: RecBridgeApp) async throws {
        let key = try XCTUnwrap(app.model.tvRemoteKeys.first { $0.name == TVDriver.powerKey })
        let pressed = await app.model.press(key)
        XCTAssertEqual(pressed, .pressed)
    }

    /// A television's recording, opened from the list, offers playing on the television in the model's words: 再生
    /// whatever it was watched to, 一時停止 / 再開 and 停止 where the television lists their keys, no recorder's power,
    /// and the note that says where it plays. With the television on, 再生 asks nothing and plays it, which the sheet
    /// then says, and 一時停止 / 再開 is sent. A recorder's recording offers the recorder's as before.
    @MainActor
    func testATelevisionsRecordingIsPlayedOnTheTelevisionFromItsSheet() async throws {
        let (app, recordings) = try await withTheDemosTelevision()
        let row = try aTelevisionsRecording(app)
        let opening = await recordings.open(row.listKey.rawValue)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        let opened = await until(sheet.read) { $0.offersPlayback && !$0.playbackHeld && !$0.pauseAndStopHeld }
        XCTAssertEqual(opened.playbackHeading, TitleSheetState.playbackHeading)
        XCTAssertEqual(opened.playLabel, "再生")
        XCTAssertTrue(opened.offersPause && opened.offersStop, "the television's own pause and stop were not offered")
        XCTAssertEqual([opened.pauseLabel, opened.stopLabel], [TitleSheetState.pauseLabel, TitleSheetState.stopLabel])
        XCTAssertEqual(opened.playbackNote, TitleSheetState.televisionPlaybackNote.asABody)
        XCTAssertFalse(opened.offersPower, "a television's recording offered the recorder's power")
        XCTAssertFalse(opened.playHeld)

        await sheet.play("play")
        XCTAssertTrue(sheet.sheet.requestOut, "再生 sent nothing")
        let played = await until(sheet.read) { !$0.requestOut }
        XCTAssertNil(played.asked, "something was asked or said of a play: \(played.asked?.title ?? "")")
        XCTAssertEqual(played.viewing, "視聴済み", "the recording was not played")
        await sheet.play("pause")
        XCTAssertTrue(sheet.sheet.requestOut, "一時停止 / 再開 sent nothing")
        let paused = await until(sheet.read) { !$0.requestOut }
        XCTAssertNil(paused.asked, paused.asked?.message ?? "")

        let recorders = titleSheet(try XCTUnwrap(app.model.titles.first { !$0.recording }), app)
        defer { Task { await recorders.closed() } }
        let recorder = await recorders.read()
        XCTAssertTrue(recorder.offersPlayback && recorder.offersPause && recorder.offersStop,
                      "a recorder's recording did not offer the recorder's playback")
        XCTAssertFalse(recorder.pauseAndStopHeld, "a recorder's recording's pause and stop were held")
    }

    /// With the television in standby, 一時停止 / 再開 and 停止 are held, a press of either sending nothing, and 再生 is
    /// not: it asks whether to switch the television on, in the model's words, with 電源を入れる and キャンセル, the
    /// playback held under it. キャンセル puts the question away and sends nothing, the television left in standby and
    /// the recording not played; 電源を入れる switches it on and plays the recording, which the sheet then says, its
    /// pause and stop no longer held. A press meant for the question once it has gone does nothing.
    @MainActor
    func testATelevisionInStandbyIsAskedBeforeItIsSwitchedOnToPlay() async throws {
        let (app, _) = try await withTheDemosTelevision()
        let row = try aTelevisionsRecording(app)
        try await turnTheTelevisionOver(app)
        let sheet = titleSheet(row, app)
        defer { Task { await sheet.closed() } }
        let standby = await until(sheet.read) { $0.pauseAndStopHeld && !$0.playbackHeld }
        XCTAssertTrue(standby.offersPlayback && standby.offersPause && standby.offersStop)
        XCTAssertFalse(standby.playHeld, "再生 was held on a television in standby")
        await sheet.play("pause")
        await sheet.play("stop")
        XCTAssertFalse(sheet.sheet.requestOut, "a key was sent to a television in standby")

        await sheet.play("play")
        let question = await until(sheet.read) { $0.asked != nil && !$0.requestOut }
        XCTAssertEqual(question.asked?.title, TitleSheetState.switchOnQuestion)
        XCTAssertEqual(question.asked?.message, "")
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [TitleSheetState.switchOnLabel, SheetWords.cancelLabel])
        XCTAssertEqual(question.asked?.destructive, false)
        XCTAssertFalse(question.actionHeld, "電源を入れる was held")
        XCTAssertTrue(question.playHeld && question.pauseAndStopHeld, "the playback was not held under the question")

        await sheet.closeAsked(question.asked?.key ?? "")
        let declined = await sheet.read()
        XCTAssertNil(declined.asked, "キャンセル left the question up")
        XCTAssertFalse(sheet.sheet.requestOut, "キャンセル sent something")
        let stillInStandby = await app.model.power(of: .tv)
        XCTAssertEqual(stillInStandby, .standby, "キャンセル switched the television on")
        XCTAssertNotEqual(declined.viewing, "視聴済み", "キャンセル played the recording")
        await sheet.act(question.asked?.key ?? "")
        XCTAssertFalse(sheet.sheet.requestOut, "a yes to a question put away was taken")

        await sheet.play("play")
        let again = await until(sheet.read) { $0.asked != nil && !$0.requestOut }
        await sheet.act(again.asked?.key ?? "")
        XCTAssertTrue(sheet.sheet.requestOut, "電源を入れる sent nothing")
        let answered = await sheet.read()
        XCTAssertNil(answered.asked, "the question stayed up after 電源を入れる")
        let played = await until(sheet.read, within: 30) { !$0.requestOut }
        XCTAssertNil(played.asked, "something was said of the play: \(played.asked?.message ?? "")")
        XCTAssertEqual(played.viewing, "視聴済み", "the recording was not played")
        XCTAssertFalse(played.pauseAndStopHeld, "the pause and the stop stayed held on a television switched on")
        let switchedOn = await app.model.power(of: .tv)
        XCTAssertEqual(switchedOn, .on)
    }

    /// While the sheet is open the television's power is read again every poll, as the remote reads it: switched off
    /// and on with its own remote, the pause and the stop are held and let go as it goes. Once the sheet has closed it
    /// is read no more.
    @MainActor
    func testTheTelevisionsPowerIsFollowedUntilTheSheetCloses() async throws {
        let (app, _) = try await withTheDemosTelevision()
        let sheet = titleSheet(try aTelevisionsRecording(app), app)
        _ = await until(sheet.read) { $0.offersPause && !$0.pauseAndStopHeld }
        try await turnTheTelevisionOver(app)
        _ = await until(sheet.read) { $0.pauseAndStopHeld }
        try await turnTheTelevisionOver(app)
        _ = await until(sheet.read) { !$0.pauseAndStopHeld }

        await sheet.closed()
        try await turnTheTelevisionOver(app)
        try await polls(6, every: .milliseconds(100))
        let closed = await sheet.read()
        XCTAssertFalse(closed.pauseAndStopHeld, "the television's power was read once the sheet had closed")
    }

    /// One of the demo guide's programmes that no device holds or has waiting, moved by the real clock as the model's
    /// own tests move one: begun `begun` seconds ago, or to begin in as many where it is negative, and lasting
    /// `lasting` seconds. Its station is one the demo's television receives.
    @MainActor
    private func aProgramme(_ app: RecBridgeApp, begun: TimeInterval,
                            lasting: TimeInterval = 1800) async throws -> GuideProgramRow {
        let guide = app.guide()
        _ = await until(guide.read) { $0.shows == .programmes }
        let model = app.model
        let free = model.programs.first { model.reservation(for: $0) == nil && model.pending(for: $0) == nil }
        var program = try XCTUnwrap(free, "the demo's guide has no programme to move")
        program.start = Date().addingTimeInterval(-begun)
        program.end = program.start.addingTimeInterval(lasting)
        return program
    }

    @MainActor
    private func programmeSheet(_ program: GuideProgramRow, _ app: RecBridgeApp) -> ProgrammeSheetWindow {
        ProgrammeSheetWindow(ProgramSheetState(program: program, model: app.model), model: app.model, clock: app.clock)
    }

    /// A programme on the air offers no テレビで見る with no television, and a press meant for it sends nothing. Once
    /// the television is added the open sheet offers it, in the model's words, and asks nothing as it does. It is not
    /// offered for a programme ahead, nor for one that is over, and a press meant for it sends nothing there either.
    /// The programme on the air is one moved by the real clock, as the others are: the demo's guide has none with long
    /// to go in the minutes before its programmes change.
    @MainActor
    func testWatchingIsOfferedForAProgrammeOnTheAirWithATelevisionAdded() async throws {
        let app = await demo()
        let sheet = programmeSheet(try await aProgramme(app, begun: 600), app)
        defer { Task { await sheet.closed() } }
        let alone = await until(sheet.read) { $0.offer == .recorder }
        XCTAssertFalse(alone.offersWatching, "offered with no television")
        await sheet.watch()
        XCTAssertNil(sheet.sheet.requestLine, "a press with no television sent something")
        XCTAssertNil(sheet.sheet.ask, "a press with no television asked or said something")

        await addTheDemosTelevision(app)
        let offered = await until(sheet.read) { $0.offersWatching && !$0.watchHeld }
        XCTAssertEqual(offered.watchLabel, ProgramSheetState.watchLabel)
        XCTAssertNil(offered.asked, "something was asked or said as the television was added")

        for (begun, which) in [(-3600.0, "ahead"), (3600.0, "over")] {
            let other = programmeSheet(try await aProgramme(app, begun: begun), app)
            let shown = await other.read()
            XCTAssertFalse(shown.offersWatching, "offered for a programme \(which)")
            await other.watch()
            XCTAssertNil(other.sheet.requestLine, "a press for a programme \(which) sent something")
            XCTAssertNil(other.sheet.ask, "a press for a programme \(which) asked or said something")
            await other.closed()
        }
    }

    /// With the television on, テレビで見る switches it to the programme's station under the television's line, the
    /// sheet held while that is out, and asks and says nothing: the sheet stays open, the button free again. A press
    /// while a request of the sheet's own to the recorder is out, which holds the whole sheet, sends nothing.
    @MainActor
    func testWatchingSwitchesTheTelevisionAndAsksNothingWhileItIsOn() async throws {
        let app = await demoWithItsTelevision()
        let sheet = programmeSheet(try await aProgramme(app, begun: 600), app)
        defer { Task { await sheet.closed() } }
        _ = await until(sheet.read) { $0.offersWatching && !$0.watchHeld }

        await sheet.watch()
        XCTAssertEqual(sheet.sheet.requestLine, TVDriver.tuningLine, "テレビで見る sent nothing")
        XCTAssertTrue(sheet.sheet.holdsTheSheet, "the sheet was not held while the request was out")
        let switched = await until(sheet.read) { $0.requestLine.isEmpty }
        XCTAssertNil(switched.asked, "something was asked or said: \(switched.asked?.title ?? "")")
        XCTAssertFalse(switched.done, "the sheet closed")
        XCTAssertFalse(switched.held)
        XCTAssertTrue(switched.offersWatching)
        let power = await app.model.power(of: .tv)
        XCTAssertEqual(power, .on)

        await sheet.reserve()
        let reserving = await until(sheet.read) { $0.asked != nil }
        await sheet.act(reserving.asked?.key ?? "")
        let line = try XCTUnwrap(sheet.sheet.requestLine, "予約する sent nothing")
        await sheet.watch()
        XCTAssertEqual(sheet.sheet.requestLine, line, "a press while the recorder's request was out was taken")
        _ = await until(sheet.read) { $0.done || $0.asked != nil }
    }

    /// With the television in standby, テレビで見る asks whether to switch it on, in the model's words, with 電源を入れる
    /// and キャンセル as the iOS alert puts them, and nothing is held under the question but a second press, which sends
    /// nothing. キャンセル sends nothing and leaves the television in standby, and a yes to the question once it has
    /// gone does nothing. 電源を入れる switches the television on and to the station, under the line of switching on,
    /// a press while that is out sending nothing, and says nothing.
    @MainActor
    func testATelevisionInStandbyIsAskedBeforeItIsSwitchedOnToWatch() async throws {
        let app = await demoWithItsTelevision()
        try await turnTheTelevisionOver(app)
        let sheet = programmeSheet(try await aProgramme(app, begun: 600), app)
        defer { Task { await sheet.closed() } }
        _ = await until(sheet.read) { $0.offersWatching && !$0.watchHeld }

        await sheet.watch()
        let question = await until(sheet.read) { $0.asked != nil && $0.requestLine.isEmpty }
        XCTAssertEqual(question.asked?.title, ProgramSheetState.switchOnQuestion)
        XCTAssertEqual(question.asked?.message, "")
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [ProgramSheetState.switchOnLabel, SheetWords.cancelLabel])
        XCTAssertEqual(question.asked?.destructive, false)
        XCTAssertFalse(question.held, "the sheet was held under the question")
        await sheet.watch()
        XCTAssertNil(sheet.sheet.requestLine, "a second press under the question sent something")

        await sheet.closeAsked(question.asked?.key ?? "")
        let declined = await sheet.read()
        XCTAssertNil(declined.asked, "キャンセル left the question up")
        XCTAssertNil(sheet.sheet.requestLine, "キャンセル sent something")
        let stillInStandby = await app.model.power(of: .tv)
        XCTAssertEqual(stillInStandby, .standby, "キャンセル switched the television on")
        await sheet.act(question.asked?.key ?? "")
        XCTAssertNil(sheet.sheet.requestLine, "a yes to a question put away was taken")

        await sheet.watch()
        let again = await until(sheet.read) { $0.asked != nil && $0.requestLine.isEmpty }
        await sheet.act(again.asked?.key ?? "")
        XCTAssertEqual(sheet.sheet.requestLine, TVDriver.switchingOnLine, "電源を入れる sent nothing")
        await sheet.watch()
        XCTAssertEqual(sheet.sheet.requestLine, TVDriver.switchingOnLine, "a press while the yes was out was taken")
        let answered = await sheet.read()
        XCTAssertNil(answered.asked, "the question stayed up after 電源を入れる")
        let switched = await until(sheet.read, within: 30) { $0.requestLine.isEmpty }
        XCTAssertNil(switched.asked, "something was said of the switch: \(switched.asked?.message ?? "")")
        let switchedOn = await app.model.power(of: .tv)
        XCTAssertEqual(switchedOn, .on)
    }

    /// What is offered of a programme goes by the clock, which the sheet's state follows while its window is open
    /// (`ProgramSheetState.followTheClock`): the window makes the screen again as the programme begins and as it
    /// ends, with nothing else changed, and tells Kotlin. テレビで見る comes as it begins, and goes with 録画予約 as it
    /// ends, a press meant for it then sending nothing. A window closed before its programme's moments follows them
    /// no more: its state is told of no moment passing.
    @MainActor
    func testTheSheetIsMadeAgainAsItsProgrammeBeginsAndEnds() async throws {
        let app = await demoWithItsTelevision()
        let sheet = programmeSheet(try await aProgramme(app, begun: -6, lasting: 4), app)
        defer { Task { await sheet.closed() } }
        let listener = Counting()
        sheet.observe(listener)
        // Settled before the programme begins: the television free and the recorder's clashes read, so that what
        // makes the screen again from here is the programme's own moments.
        let ahead = await until(sheet.read) { _ in listener.count > 0 }
        _ = await until(sheet.read) { !$0.watchHeld && !$0.checking && !$0.conflictsLine.isEmpty }
        XCTAssertFalse(ahead.offersWatching, "offered before it began")
        let begun = await until(sheet.read) { $0.offersWatching }
        XCTAssertEqual(begun.offer, .recorder, "録画予約 went as the programme began")
        let over = await until(sheet.read) { !$0.offersWatching }
        XCTAssertNil(over.offer, "録画予約 was still offered once the programme was over")
        await sheet.watch()
        XCTAssertNil(sheet.sheet.requestLine, "a press for a programme over sent something")

        // `past` reads nothing Observation follows but the moments counted, so a change to it is a moment counted.
        // Another sheet of the programme, left open, is told of both moments, by when the closed one would have been.
        let program = try await aProgramme(app, begun: -2, lasting: 0.3)
        let closing = programmeSheet(program, app), open = programmeSheet(program, app)
        defer { Task { await open.closed() } }
        let told = Counting(), begins = Counting(), ends = Counting()
        withObservationTracking({ _ = closing.sheet.past }, onChange: { told.changed() })
        withObservationTracking({ _ = open.sheet.past }, onChange: { begins.changed() })
        await closing.closed()
        XCTAssertLessThan(Date(), program.start, "set up wrong: the programme began before its sheet was closed")
        _ = await until({ begins.count }) { $0 > 0 }
        withObservationTracking({ _ = open.sheet.past }, onChange: { ends.changed() })
        _ = await until({ ends.count }) { $0 > 0 }
        await aThousandTurns()
        XCTAssertTrue(closing.sheet.past)
        XCTAssertEqual(told.count, 0, "the programme's moments were followed once its sheet had closed")
    }

    /// A programme of tomorrow's guide, which is ahead whatever the hour, that begins more than an hour from now and
    /// that no device holds or has waiting: one of the guide's own, so that the guide marks it and the reservations'
    /// list shows it. More than an hour ahead, since tomorrow's first begin at four, in moments just before then.
    @MainActor
    private func aProgrammeAhead(_ app: RecBridgeApp) async throws -> GuideProgramRow {
        let guide = app.guide()
        await guide.chooseDay(1)
        _ = await until(guide.read) { $0.day == 1 && $0.shows == .programmes }
        let model = app.model
        let later = Date().addingTimeInterval(3600)
        let free = model.programs.first {
            later < $0.start && model.reservation(for: $0) == nil && model.pending(for: $0) == nil
        }
        return try XCTUnwrap(free, "tomorrow's guide has no programme that nothing holds")
    }

    /// 視聴予約する is not offered with no television, and a press meant for it asks nothing. Once the television is
    /// added the open sheet offers it, in the model's words, and not テレビで見る beside it. Neither is offered for a
    /// programme on the air, where テレビで見る takes its place, nor for one that is over, a press meant for it there
    /// asking nothing either.
    @MainActor
    func testAViewingReservationIsOfferedForAProgrammeAheadWithATelevisionAdded() async throws {
        let app = await demo()
        let program = try await aProgrammeAhead(app)
        let sheet = programmeSheet(program, app)
        defer { Task { await sheet.closed() } }
        let alone = await until(sheet.read) { $0.offer == .recorder }
        XCTAssertFalse(alone.offersAViewingReservation, "offered with no television")
        XCTAssertFalse(alone.hasViewing)
        XCTAssertNil(alone.viewingWaiting)
        await sheet.reserveToWatch()
        XCTAssertNil(sheet.sheet.ask, "a press with no television asked something")

        await addTheDemosTelevision(app)
        let offered = await until(sheet.read) { $0.offersAViewingReservation && !$0.watchHeld }
        XCTAssertFalse(offered.offersWatching, "テレビで見る was offered beside it")
        XCTAssertFalse(offered.hasViewing)
        XCTAssertNil(offered.viewingWaiting)
        XCTAssertNil(offered.asked, "something was asked or said as the television was added")
        XCTAssertEqual([offered.reserveToWatchLabel, offered.viewingReservedLine, offered.deleteViewingLabel,
                        offered.viewingWaitingLine],
                       [ProgramSheetState.reserveToWatchLabel, ProgramSheetState.viewingReservedLine,
                        ProgramSheetState.deleteViewingLabel, ProgramSheetState.viewingWaitingLine])

        for (begun, which) in [(600.0, "on the air"), (3600.0, "over")] {
            let other = programmeSheet(try await aProgramme(app, begun: begun), app)
            let shown = await other.read()
            XCTAssertFalse(shown.offersAViewingReservation, "offered for a programme \(which)")
            await other.reserveToWatch()
            XCTAssertNil(other.sheet.ask, "a press for a programme \(which) asked something")
            XCTAssertNil(other.sheet.requestLine, "a press for a programme \(which) sent something")
            await other.closed()
        }
    }

    /// 視聴予約する asks first, in the model's words: the start and the station over what the television will do, with
    /// 予約する and キャンセル. A second press under the question asks nothing more, and キャンセル sends nothing, a yes
    /// to the question once it has gone being taken for nothing. 予約する sends it under the television's line, the
    /// sheet held, and the made reservation closes the sheet with nothing said. The guide marks the programme
    /// 視聴予約, and the reservations' list marks its row so, as iOS does, beside the time and not among how it
    /// records, its delete asking in its own words. Opened again, the sheet says it is held, with its delete in place
    /// of 視聴予約する, and 録画予約 still offered. The delete asks in its own words; キャンセル keeps it, and 削除する
    /// takes it off under the television's line, the sheet closing, the guide's mark gone and 視聴予約する offered
    /// again.
    @MainActor
    func testAProgrammeAheadIsReservedToWatchAndDeletedFromItsSheet() async throws {
        let app = await demoWithItsTelevision()
        let program = try await aProgrammeAhead(app)
        let guide = app.guide()
        let opening = await guide.open(program.id)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        _ = await until(sheet.read) { $0.offersAViewingReservation && !$0.watchHeld }

        await sheet.reserveToWatch()
        let question = await until(sheet.read) { $0.asked != nil }
        XCTAssertEqual(question.asked?.title, ProgramSheetState.reserveToWatchQuestion)
        XCTAssertEqual(question.asked?.message,
                       "\(Format.dateTime.string(from: program.start)) \(program.serviceName)\n"
                       + ProgramSheetState.reserveToWatchMessage)
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [ProgramSheetState.reserveToWatchAction, SheetWords.cancelLabel])
        XCTAssertEqual(question.asked?.destructive, false)
        XCTAssertFalse(question.held, "the sheet was held under the question")
        await sheet.reserveToWatch()
        let stillAsked = await sheet.read()
        XCTAssertEqual(stillAsked.asked?.key, question.asked?.key, "a second press under the question asked again")

        await sheet.closeAsked(question.asked?.key ?? "")
        let declined = await sheet.read()
        XCTAssertNil(declined.asked, "キャンセル left the question up")
        XCTAssertNil(sheet.sheet.requestLine, "キャンセル sent something")
        XCTAssertTrue(declined.offersAViewingReservation)
        await sheet.act(question.asked?.key ?? "")
        XCTAssertNil(sheet.sheet.requestLine, "a yes to a question put away was taken")
        XCTAssertNil(app.model.viewing(for: program))
        XCTAssertNil(app.model.viewingWaiting(for: program))

        await sheet.reserveToWatch()
        let again = await until(sheet.read) { $0.asked != nil }
        await sheet.act(again.asked?.key ?? "")
        XCTAssertEqual(sheet.sheet.requestLine, TVDriver.reservingToWatchLine, "予約する sent nothing")
        XCTAssertTrue(sheet.sheet.holdsTheSheet, "the sheet was not held while the request was out")
        await sheet.reserveToWatch()
        XCTAssertNil(sheet.sheet.ask, "a press while the request was out asked again")
        let made = await until(sheet.read) { $0.done || $0.asked != nil }
        XCTAssertTrue(made.done, "the viewing reservation was not made: "
                      + "\(made.asked?.title ?? "") \(made.asked?.message ?? "")")
        XCTAssertNil(made.asked, "something was said of it: \(made.asked?.message ?? "")")
        let viewing = try XCTUnwrap(app.model.viewing(for: program), "the television holds no viewing reservation")

        _ = await until(guide.read) { shown in
            shown.programmes.contains { $0.id == program.id && $0.mark == GuideMark.viewing }
        }
        let list = await app.reservations()
        await list.load()
        let listed = await until({ await self.rows(list) }) { $0.contains { $0.id == viewing.listKey.rawValue } }
        let row = try XCTUnwrap(listed.first { $0.id == viewing.listKey.rawValue })
        XCTAssertTrue(row.viewing, "the list's row was not marked as a viewing reservation")
        XCTAssertFalse(row.details.contains(ReservationsState.viewingMark),
                       "marked among how it records: \(row.details)")
        XCTAssertFalse(row.recording || row.conflict || row.byTheRecorder)
        XCTAssertFalse(listed.contains { $0.viewing && $0.id != viewing.listKey.rawValue }, "a recording was marked as viewing")
        await list.delete(viewing.listKey.rawValue)
        let swiped = await until(list.read) { $0.asked != nil }
        XCTAssertEqual(swiped.asked?.title, SheetWords.deleteViewingQuestion, "the list's delete asked in other words")
        await list.closeAsked(swiped.asked?.key ?? "")

        let reopening = await guide.open(program.id)
        let held = try XCTUnwrap(reopening)
        defer { Task { await held.closed() } }
        let shown = await until(held.read) { $0.hasViewing && !$0.viewingDeleteHeld }
        XCTAssertFalse(shown.offersAViewingReservation, "offered beside the one held")
        XCTAssertNil(shown.viewingWaiting)
        XCTAssertFalse(shown.offersWatching)
        XCTAssertNil(shown.televisions, "the viewing reservation was taken for the television's recording")
        XCTAssertEqual(shown.offer, .recorder, "録画予約 went with the viewing reservation")

        await held.deleteViewing()
        let asking = await until(held.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, SheetWords.deleteViewingQuestion)
        XCTAssertEqual([asking.asked?.action, asking.asked?.closing],
                       [SheetWords.confirmDeleteLabel, SheetWords.cancelLabel])
        XCTAssertEqual(asking.asked?.destructive, true)
        let starts = Format.dateTime.string(from: viewing.start)
        XCTAssertTrue(asking.asked?.message.hasPrefix("\(starts) \(viewing.title)\n") == true,
                      asking.asked?.message ?? "")
        await held.closeAsked(asking.asked?.key ?? "")
        _ = await until(held.read) { $0.asked == nil }
        XCTAssertNil(held.sheet.requestLine, "キャンセル sent something")
        XCTAssertNotNil(app.model.viewing(for: program), "キャンセル deleted it")

        await held.deleteViewing()
        let deleting = await until(held.read) { $0.asked != nil }
        await held.act(deleting.asked?.key ?? "")
        XCTAssertEqual(held.sheet.requestLine, TVDriver.deletingLine, "削除する sent nothing")
        let deleted = await until(held.read) { $0.done || $0.asked != nil }
        XCTAssertTrue(deleted.done, "the viewing reservation was not deleted: \(deleted.asked?.message ?? "")")
        XCTAssertNil(app.model.viewing(for: program))
        _ = await until(guide.read) { shown in
            shown.programmes.contains { $0.id == program.id && $0.mark.isEmpty }
        }
        let third = await guide.open(program.id)
        let offeredAgain = try XCTUnwrap(third)
        defer { Task { await offeredAgain.closed() } }
        _ = await until(offeredAgain.read) { $0.offersAViewingReservation && !$0.hasViewing }
    }

    /// Neither 視聴予約する nor 視聴予約を削除 is taken under another question of the sheet's, which stays up, nor while a
    /// request of the sheet's own to the recorder is out, which holds the whole sheet.
    @MainActor
    func testTheViewingReservationsButtonsAreHeldUnderAQuestionAndARequestToTheRecorder() async throws {
        let app = await demoWithItsTelevision()
        let first = try await aProgrammeAhead(app)
        let offering = programmeSheet(first, app)
        defer { Task { await offering.closed() } }
        _ = await until(offering.read) { $0.offersAViewingReservation && !$0.watchHeld }
        await offering.reserve()
        let reserving = await until(offering.read) { $0.asked != nil }
        await offering.reserveToWatch()
        let under = await offering.read()
        XCTAssertEqual(under.asked?.key, reserving.asked?.key, "視聴予約する asked over another question")
        await offering.act(reserving.asked?.key ?? "")
        let line = try XCTUnwrap(offering.sheet.requestLine, "予約する sent nothing")
        await offering.reserveToWatch()
        XCTAssertNil(offering.sheet.ask, "視聴予約する was taken while the recorder's request was out")
        XCTAssertEqual(offering.sheet.requestLine, line)
        _ = await until(offering.read) { $0.done || $0.asked != nil }

        let second = try await aProgrammeAhead(app)
        XCTAssertNotEqual(second.id, first.id)
        let made = await app.model.reserveToWatch(second)
        XCTAssertEqual(made, .made(saying: nil))
        let holding = programmeSheet(second, app)
        defer { Task { await holding.closed() } }
        _ = await until(holding.read) { $0.hasViewing && !$0.viewingDeleteHeld }
        await holding.reserve()
        let asked = await until(holding.read) { $0.asked != nil }
        await holding.deleteViewing()
        let kept = await holding.read()
        XCTAssertEqual(kept.asked?.key, asked.asked?.key, "視聴予約を削除 asked over another question")
        await holding.act(asked.asked?.key ?? "")
        let out = try XCTUnwrap(holding.sheet.requestLine, "予約する sent nothing")
        await holding.deleteViewing()
        XCTAssertNil(holding.sheet.ask, "視聴予約を削除 was taken while the recorder's request was out")
        XCTAssertEqual(holding.sheet.requestLine, out)
        _ = await until(holding.read) { $0.done || $0.asked != nil }
        XCTAssertNotNil(app.model.viewing(for: second), "the viewing reservation went")
    }

    /// A viewing reservation's own sheet, opened from the reservations' list, says what it is by the model's name for
    /// it, and shows nothing of how it records -- no mode, no repeat, no disk, no one who made it, no size -- and
    /// offers no change: a repeat picked sends nothing. Its delete is under its own label and asks in its own words,
    /// and takes it off the list. A recording's sheet says what it always has.
    @MainActor
    func testAViewingReservationIsDeletedFromItsOwnSheetWhichOffersNoChange() async throws {
        let app = await demoWithItsTelevision()
        let program = try await aProgrammeAhead(app)
        let made = await app.model.reserveToWatch(program)
        XCTAssertEqual(made, .made(saying: nil))
        let viewing = try XCTUnwrap(app.model.viewing(for: program))
        let list = await app.reservations()
        await list.load()
        _ = await until({ await self.rows(list) }) { $0.contains { $0.id == viewing.listKey.rawValue } }

        let opening = await list.open(viewing.listKey.rawValue)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        let opened = await until(sheet.read) { $0.isViewing && !$0.buttonsHeld }
        XCTAssertEqual(opened.sheetTitle, SheetWords.viewingName)
        XCTAssertEqual(opened.deleteLabel, SheetWords.deleteViewingLabel)
        XCTAssertEqual(opened.title, viewing.title)
        XCTAssertTrue(opened.onTelevision)
        XCTAssertEqual([opened.qualityValue, opened.repeatValue, opened.diskAlone, opened.follows, opened.madeBy,
                        opened.size], ["", "", "", "", "", ""], "something of how it records was shown")
        XCTAssertTrue(opened.qualities.isEmpty && opened.repeats.isEmpty && opened.disks.isEmpty,
                      "a choice of how it records was offered")
        XCTAssertFalse(opened.recording || opened.conflict)
        XCTAssertFalse(opened.changed)
        await sheet.chooseRepeat("weekly")
        let picked = await sheet.read()
        XCTAssertFalse(picked.changed, "a change was offered")
        await sheet.sendTheChange()
        XCTAssertNil(sheet.sheet.requestLine, "a change was sent")

        await sheet.delete()
        let question = await until(sheet.read) { $0.asked != nil }
        XCTAssertEqual(question.asked?.title, SheetWords.deleteViewingQuestion)
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [SheetWords.confirmDeleteLabel, SheetWords.cancelLabel])
        XCTAssertEqual(question.asked?.destructive, true)
        await sheet.confirmDelete(question.asked?.key ?? "")
        _ = await until(sheet.read) { $0.done }
        let gone = await until({ await self.rows(list) }) { !$0.contains { $0.id == viewing.listKey.rawValue } }
        XCTAssertFalse(gone.contains { $0.viewing })
        XCTAssertNil(app.model.viewing(for: program))

        let recordings = try XCTUnwrap(gone.first { !$0.viewing }, "the demo lists no recording")
        let other = await list.open(recordings.id)
        let recording = try XCTUnwrap(other)
        defer { Task { await recording.closed() } }
        let said = await recording.read()
        XCTAssertFalse(said.isViewing)
        XCTAssertEqual([said.sheetTitle, said.deleteLabel],
                       [ReservationSheetState.sheetTitle, SheetWords.deleteReservationLabel])
    }

    /// A viewing reservation waiting on this device is said in the place of 視聴予約する, under its line and with a
    /// waiting row's buttons, and not in the television's waiting section, which a recording of the programme waiting
    /// beside it keeps: when it goes while there is no reason on it, and no もう一度送る, a press meant for that
    /// sending nothing; the reason, and もう一度送る, once the television has refused it. The guide marks it in its
    /// own words while it waits alone. Deleted after the question, it goes and the recording still waits; sent again,
    /// the television makes it, and the sheet closes.
    @MainActor
    func testAViewingReservationThatWaitsIsShownSentAgainAndDeletedFromItsSheet() async throws {
        let app = await demoWithItsTelevision()
        let program = try await aProgrammeAhead(app)
        let store = try GuideStore(path: Storage.guidePath(demo: true, in: folder))
        let request = try XCTUnwrap(ReservationRequest(program: program, quality: TVDriver.recordsIn,
                                                       repeating: "none"))
        let watching = PendingReservation(request: request, serviceName: program.serviceName, target: .tv,
                                          kind: .viewing)
        try await store.queue(watching)
        await app.model.loadPending()
        let guide = app.guide()
        _ = await until(guide.read) { shown in
            shown.programmes.contains { $0.id == program.id && $0.mark == GuideMark.viewingWaiting }
        }

        let sheet = programmeSheet(program, app)
        defer { Task { await sheet.closed() } }
        let unsent = await until(sheet.read) { $0.viewingWaiting?.deleteHeld == false }
        XCTAssertEqual(unsent.viewingWaiting?.heading, ProgramSheetState.viewingWaitingLine)
        XCTAssertEqual(unsent.viewingWaiting?.problem, "")
        XCTAssertEqual(unsent.viewingWaiting?.notYet, PendingQueue.notYetAt(.tv))
        XCTAssertEqual([unsent.viewingWaiting?.quality, unsent.viewingWaiting?.repeating, unsent.viewingWaiting?.disk],
                       ["", "", ""], "the waiting viewing reservation said how it records")
        XCTAssertFalse(unsent.offersAViewingReservation || unsent.hasViewing || unsent.offersWatching)
        XCTAssertNil(unsent.waitingForTheTelevision, "the viewing reservation was taken for a recording waiting")
        await sheet.sendAgain("viewing")
        XCTAssertNil(sheet.sheet.requestLine, "a row with no reason was sent again")

        try await store.setPendingProblem(watching.id, "断られた理由")
        let recording = PendingReservation(request: request, serviceName: program.serviceName,
                                           problem: "断られた理由", target: .tv)
        try await store.queue(recording)
        await app.model.loadPending()
        let refused = await until(sheet.read) {
            $0.viewingWaiting?.problem == "断られた理由。" && $0.waitingForTheTelevision != nil
        }
        XCTAssertEqual(refused.viewingWaiting?.sendAgainHeld, false)
        XCTAssertEqual(refused.waitingForTheTelevision?.heading, sheet.sheet.waitingHeading(.tv))

        await sheet.deleteWaiting("viewing")
        let question = await until(sheet.read) { $0.asked != nil }
        XCTAssertEqual(question.asked?.title, SheetWords.deletePendingQuestion)
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [SheetWords.confirmDeleteLabel, SheetWords.cancelLabel])
        XCTAssertTrue(question.asked?.message.hasPrefix("\(Format.dateTime.string(from: program.start)) ") == true,
                      question.asked?.message ?? "")
        await sheet.act(question.asked?.key ?? "")
        _ = await until(sheet.read) { $0.done }
        XCTAssertNil(app.model.viewingWaiting(for: program), "the viewing reservation still waits")
        XCTAssertEqual(app.model.pending(for: program, on: .tv)?.id, recording.id, "the recording's row went with it")

        try await store.queue(PendingReservation(request: request, serviceName: program.serviceName,
                                                 problem: "断られた理由", target: .tv, kind: .viewing))
        await app.model.loadPending()
        let again = programmeSheet(program, app)
        defer { Task { await again.closed() } }
        _ = await until(again.read) { $0.viewingWaiting?.sendAgainHeld == false }
        await again.sendAgain("viewing")
        XCTAssertEqual(again.sheet.requestLine, TVDriver.sendingLine, "もう一度送る sent nothing")
        let sent = await until(again.read) { $0.done || $0.asked != nil }
        XCTAssertTrue(sent.done, "the viewing reservation was not made: \(sent.asked?.message ?? "")")
        XCTAssertNotNil(app.model.viewing(for: program))
        XCTAssertNil(app.model.viewingWaiting(for: program))
        XCTAssertEqual(app.model.pending(for: program, on: .tv)?.id, recording.id, "the recording's row was sent too")
    }
}
