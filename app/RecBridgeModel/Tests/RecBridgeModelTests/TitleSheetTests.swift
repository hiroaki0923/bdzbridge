import Foundation
import RecorderKit
import XCTest
@testable import RecBridgeModel

/// A recording's sheet as the reader works it (`TitleSheetState`): what it says of the recording and its playback,
/// the protect and the delete held while their own request is out, the delete's question, and the sheet closing for
/// a recording gone. The operations themselves are the model's and its drivers', held elsewhere; here is what the
/// sheet makes of them.
@MainActor
final class TitleSheetTests: XCTestCase {
    /// A model connected to the demo's recorder, with its recordings read.
    private func withRecordings() async throws -> AppModel {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let model = bench.model(recorder: DemoRecorder())
        await model.start()
        try await untilConnected(model)
        await model.loadTitles()
        try await until("the recordings were never read") { !model.titles.isEmpty }
        return model
    }

    /// A recording that is neither being recorded nor protected: one the sheet lets be deleted.
    private func aDeletable(_ model: AppModel) throws -> RecordedTitle {
        try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected && model.whyNot(deleting: $0) == nil })
    }

    func testTheSheetSaysTheRecordingAndWhereItPlays() async throws {
        let model = try await withRecordings()
        let title = try aDeletable(model)
        let sheet = TitleSheetState(title: title, model: model)
        await sheet.opened()
        XCTAssertEqual(sheet.current.id, title.id)
        XCTAssertTrue(sheet.offersPlayback, "a recorder's recording was not offered playback")
        XCTAssertEqual(sheet.protectLabel, "保護（自動削除の対象外にする）")
        XCTAssertNil(sheet.whyNotPlayed)
        XCTAssertEqual(sheet.playbackNote, "レコーダーに接続されたテレビで再生されます。")
        XCTAssertTrue(sheet.offersPause && sheet.offersStop,
                      "a recorder's recording was not offered its pause and stop")
        XCTAssertFalse(sheet.holdsPauseAndStop)
        XCTAssertFalse(sheet.holdsPlayback)
        XCTAssertFalse(sheet.holdsPlaying)
        XCTAssertFalse(sheet.holdsProtect)
        XCTAssertFalse(sheet.holdsDelete)
        XCTAssertFalse(sheet.done)
        XCTAssertFalse(sheet.isAsking)

        // Watched partway -- the demo's one stopped at 1,240 seconds -- 最初から再生 on the button, and how far in the
        // 視聴状態; one not yet watched, 再生 and 未視聴.
        let partway = try XCTUnwrap(model.titles.first { $0.resumeSec == 1_240 }, "the demo has no recording watched partway")
        let partwaySheet = TitleSheetState(title: partway, model: model)
        XCTAssertEqual(partwaySheet.playLabel, "最初から再生")
        XCTAssertEqual(partwaySheet.viewing, "途中（20分）")
        let unwatched = try XCTUnwrap(model.titles.first { $0.watchState == .unwatched && !$0.recording })
        let unwatchedSheet = TitleSheetState(title: unwatched, model: model)
        XCTAssertEqual(unwatchedSheet.playLabel, "再生")
        XCTAssertEqual(unwatchedSheet.viewing, "未視聴")

        // A television's row is played on the television itself, from where it was stopped: 再生 whatever it was
        // watched to, and said so under the buttons. The recorder's power is not offered for it. It is protected
        // under the plain word.
        var television = partway
        television.device = .tv
        let tvSheet = TitleSheetState(title: television, model: model)
        XCTAssertTrue(tvSheet.offersPlayback, "a television's recording was not offered playback")
        XCTAssertEqual(tvSheet.playLabel, "再生")
        XCTAssertEqual(tvSheet.playbackNote, "テレビで再生されます。途中まで見た録画は、続きから再生されます。")
        XCTAssertEqual(TitleSheetState.televisionPlaybackNote, tvSheet.playbackNote)
        XCTAssertEqual(TitleSheetState.recorderPlaybackNote, "レコーダーに接続されたテレビで再生されます。")
        XCTAssertFalse(tvSheet.offersPower)
        XCTAssertEqual(tvSheet.protectLabel, "保護")
    }

    /// この録画を削除 asks first, in the question's words; a no leaves the sheet as it was, and the yes deletes the
    /// recording with the sheet held until it is answered, then closes it.
    func testADeleteIsAskedFirstAndTheYesClosesTheSheet() async throws {
        let model = try await withRecordings()
        let title = try aDeletable(model)
        let sheet = TitleSheetState(title: title, model: model)

        sheet.delete()
        XCTAssertTrue(sheet.isAsking)
        XCTAssertTrue(sheet.asksBeforeDeleting)
        XCTAssertEqual(sheet.askTitle, "この録画を削除しますか？")
        XCTAssertEqual(sheet.askMessage, "\(title.title)\n" + [title].deletedForGood.asABody)
        XCTAssertEqual(sheet.ask, .delete)
        let question = try XCTUnwrap(sheet.asked)
        XCTAssertEqual(question.title, "この録画を削除しますか？")
        XCTAssertEqual(question.message, "\(title.title)\n" + [title].deletedForGood.asABody)
        XCTAssertEqual(question.action, .init(label: "削除する", destructive: true, held: false))
        XCTAssertEqual(question.closing, "キャンセル")
        sheet.askClosed()
        XCTAssertFalse(sheet.isAsking, "キャンセル left the question up")
        XCTAssertFalse(sheet.done)

        sheet.delete()
        sheet.confirmDelete()
        sheet.askClosed()
        XCTAssertTrue(sheet.requestOut, "the delete was not held while it was out")
        XCTAssertTrue(sheet.holdsDelete && sheet.holdsProtect && sheet.holdsPlayback, "the buttons were not held")
        XCTAssertFalse(sheet.done, "the sheet closed before its delete was answered")
        try await until("the delete never came back") { !sheet.requestOut }
        XCTAssertTrue(sheet.done, "the delete went through and the sheet stayed: \(sheet.failure ?? "no report")")
        XCTAssertNil(model.row(like: title), "the recording deleted is still listed")
    }

    /// The yes deletes in the order iOS takes it, the question closed before the button pressed is run: closing it
    /// clears nothing the delete needs.
    func testTheYesDeletesWhenTheQuestionHasClosedFirst() async throws {
        let model = try await withRecordings()
        let title = try aDeletable(model)
        let sheet = TitleSheetState(title: title, model: model)
        sheet.delete()
        let asked = try XCTUnwrap(sheet.ask)
        sheet.askClosed()
        sheet.act(on: asked)
        XCTAssertTrue(sheet.requestOut, "the delete was not sent")
        try await until("the delete never came back") { !sheet.requestOut }
        XCTAssertTrue(sheet.done, "the delete went through and the sheet stayed: \(sheet.failure ?? "no report")")
        XCTAssertNil(model.row(like: title), "the recording deleted is still listed")
    }

    /// 保護 holds the sheet until it is answered; protected, the recording cannot be deleted, which is said under the
    /// delete in its driver's words.
    func testProtectingHoldsTheSheetAndThenTheDeleteSaysWhy() async throws {
        let model = try await withRecordings()
        let title = try aDeletable(model)
        let sheet = TitleSheetState(title: title, model: model)

        sheet.setProtected(true)
        XCTAssertTrue(sheet.requestOut)
        XCTAssertTrue(sheet.holdsProtect)
        try await until("the protect never came back") { !sheet.requestOut }
        XCTAssertNil(sheet.failure)
        XCTAssertTrue(sheet.current.protected, "the live copy was not the protected one")
        XCTAssertEqual(sheet.whyNotDeleted, RecorderDriver.protectedCannotBeDeleted)
        XCTAssertTrue(sheet.holdsDelete)
        XCTAssertFalse(sheet.done)
    }

    /// A recording deleted from under the sheet -- by the list's swipe, or a run -- closes it, as its own delete
    /// does; not while a question of its own is up.
    func testARecordingGoneFromTheListClosesTheSheetOnceNothingOfItsOwnIsUp() async throws {
        let model = try await withRecordings()
        let title = try aDeletable(model)
        let sheet = TitleSheetState(title: title, model: model)
        sheet.delete()
        if case .notDone(let why) = await model.delete(title) { XCTFail("the delete did not go through: \(why)") }
        XCTAssertNil(model.row(like: title))
        XCTAssertFalse(sheet.done, "the sheet closed under its own question")
        sheet.askClosed()
        XCTAssertTrue(sheet.done, "a recording gone from the list left its sheet open")
    }

    // MARK: - what the sheet says

    /// The words the sheet has always said, byte for byte: those only it says. What it says as the other sheets do is
    /// held in `ProgramSheetTests` and `ReservationSheetTests`.
    func testTheSheetSaysTheWordsItHasAlwaysSaid() {
        XCTAssertEqual([TitleSheetState.sheetTitle, TitleSheetState.recordedLabel, TitleSheetState.sizeLabel,
                        TitleSheetState.viewingLabel, TitleSheetState.playbackHeading, TitleSheetState.pauseLabel,
                        TitleSheetState.stopLabel, TitleSheetState.powerLabel, TitleSheetState.deleteLabel],
                       ["録画", "録画", "サイズ", "視聴状態", "テレビで再生", "一時停止 / 再開", "停止",
                        "レコーダーの電源を入れる", "この録画を削除"])
    }

    /// A recording's mode is said in the words a picker offers it in, and its row is left out where its code is none
    /// the tables know. Of a recording the list does not have, so that the sheet's live copy is the one given.
    func testTheModeIsSaidInThePickersWordsOrLeftOut() async throws {
        let model = try await withRecordings()
        var title = try XCTUnwrap(model.titles.first)
        title.id = "not listed"
        title.qualityCode = try XCTUnwrap(Codes.quality["SR"])
        XCTAssertEqual(TitleSheetState(title: title, model: model).qualityLabel, "SR(標準)")
        title.qualityCode = -1
        XCTAssertNil(TitleSheetState(title: title, model: model).qualityLabel, "a mode said for an unknown code")
    }
}
