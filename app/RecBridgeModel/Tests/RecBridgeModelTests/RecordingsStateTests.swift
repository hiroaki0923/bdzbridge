import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The recordings' screen as the reader works it (`RecordingsState`): what a row's swipe offers, the delete's
/// question and what the one alert says, 保護解除 from a protected row, and what the screen says under its title in
/// each of its views. The delete and the protect themselves are the model's and its drivers', held elsewhere.
@MainActor
final class RecordingsStateTests: XCTestCase {
    /// A home whose recorder answers, with its recordings read.
    private func withRecordings() async throws -> (recorder: NamedRecorder, model: AppModel) {
        let (_, recorder, model) = try await connectedHome()
        await model.loadTitles()
        try await until("the recordings were never read") { !model.titles.isEmpty }
        return (recorder, model)
    }

    /// A recording that is neither being recorded nor protected: one whose row offers the delete.
    private func aDeletable(_ model: AppModel) throws -> RecordedTitle {
        try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected && model.whyNot(deleting: $0) == nil })
    }

    private func shown(_ state: RecordingsState) -> String {
        switch state.ask {
        case .confirm: "confirm"
        case .failed: "failed"
        case .told: "told"
        case nil: "nothing"
        }
    }

    /// The button under the question, pressed as the screen presses it: the action with the value the alert was
    /// put up with, and then the alert's closing, which is what lets go of the question.
    private func press(_ state: RecordingsState, acting: Bool, file: StaticString = #filePath,
                       line: UInt = #line) throws {
        let asked = try XCTUnwrap(state.ask, "nothing was asked", file: file, line: line)
        if acting { state.act(on: asked) }
        state.askClosed()
    }

    /// What a row offers under a swipe goes by the delete's own door: 削除 where it would be let through, 保護解除 on
    /// a protected one, and nothing on one still being recorded.
    func testARowsSwipeOffersWhatTheDeletesDoorWouldLetThrough() async throws {
        let (_, model) = try await withRecordings()
        XCTAssertEqual(model.swipe(for: try aDeletable(model)), .delete)
        let protected = try XCTUnwrap(model.titles.first { $0.protected && !$0.recording }, "the demo has no protected recording")
        XCTAssertEqual(model.swipe(for: protected), .unprotect)
        var recording = try aDeletable(model)
        recording.recording = true
        XCTAssertNil(model.swipe(for: recording), "a recording being recorded was offered a swipe")
    }

    /// A swipe's 削除 asks first, saying what is about to go; キャンセル leaves the recording, and 削除する deletes it
    /// and says nothing more.
    func testADeleteIsAskedFirstAndTheYesDeletes() async throws {
        let (_, model) = try await withRecordings()
        let title = try aDeletable(model)
        let state = RecordingsState(model: model)
        XCTAssertEqual(shown(state), "nothing")
        XCTAssertFalse(state.holds(title), "a row was held with nothing under way")

        state.delete(title)
        XCTAssertEqual(shown(state), "confirm")
        let value = try XCTUnwrap(state.asked)
        XCTAssertEqual(value.title, SheetWords.deleteRecordingQuestion)
        XCTAssertEqual(value.message, AppModel.deleteMessage(title))
        XCTAssertEqual(value.action, .init(label: SheetWords.confirmDeleteLabel, destructive: true, held: false))
        XCTAssertEqual(value.closing, SheetWords.cancelLabel)
        XCTAssertEqual(value.key, "confirm-\(title.listKey.rawValue)")

        try press(state, acting: false)
        XCTAssertEqual(shown(state), "nothing")
        XCTAssertTrue(model.titles.contains { $0.listKey == title.listKey }, "キャンセル deleted the recording")

        state.delete(title)
        try press(state, acting: true)
        XCTAssertEqual(shown(state), "nothing", "the question stayed up after its button")
        try await until("the recording was never deleted") { !model.titles.contains { $0.listKey == title.listKey } }
        XCTAssertEqual(shown(state), "nothing", "a delete that went through said something")
    }

    /// A delete the recorder turns down is said once the question has closed, under エラー with only OK, and wins
    /// over a question put up since.
    func testADeleteTurnedDownIsSaidOnceTheQuestionHasClosed() async throws {
        let (recorder, model) = try await withRecordings()
        let title = try aDeletable(model)
        let state = RecordingsState(model: model)
        await recorder.answer("X_DeleteTitle", with: .fault(402))
        state.delete(title)
        try press(state, acting: true)
        try await until("the refusal was never said") { self.shown(state) == "failed" }
        let report = try XCTUnwrap(state.asked)
        XCTAssertEqual(report.title, SheetWords.failureTitle)
        XCTAssertEqual(report.message, Said.fault(402, Ask.deleteRecording) + "。")
        XCTAssertNil(report.action, "a report was given a button that does something")
        XCTAssertEqual(report.closing, "OK")
        XCTAssertTrue(model.titles.contains { $0.listKey == title.listKey }, "the recording turned down went all the same")

        state.delete(title)
        XCTAssertEqual(shown(state), "failed")
        state.askClosed()
        XCTAssertEqual(shown(state), "nothing", "closing the report left the question behind it")
    }

    /// 削除する under the question is held while the recorder works -- a read of its recordings, held at the
    /// recorder -- as the question up says, and free again once the read is over.
    func testTheDeleteUnderTheQuestionIsHeldWhileTheRecorderWorks() async throws {
        let (recorder, model) = try await withRecordings()
        addTeardownBlock { await recorder.letGo() }
        let title = try aDeletable(model)
        let state = RecordingsState(model: model)
        state.delete(title)

        await recorder.hold(only: "X_GetTitleList")
        let reading = Task { await model.recorderHost.loadTitles(force: true) }
        try await until("the recorder was never busy") { model.isBusy(for: .recorder) }
        XCTAssertEqual(state.asked?.action, .init(label: SheetWords.confirmDeleteLabel, destructive: true, held: true))
        await recorder.letGo()
        await reading.value
        try await until("the recorder was still busy after its read") { !model.isBusy(for: .recorder) }
        XCTAssertEqual(state.asked?.action?.held, false, "削除する stayed held once the recorder was done")
    }

    /// 保護解除 from a protected row takes the protection off, after which the row offers the delete; one the
    /// recorder turns down is said in the alert.
    func testAProtectedRowIsUnprotectedFromItsSwipe() async throws {
        let (recorder, model) = try await withRecordings()
        let protected = try XCTUnwrap(model.titles.first { $0.protected && !$0.recording })
        let state = RecordingsState(model: model)

        await recorder.answer("X_UpdateTitle", with: .fault(402))
        state.unprotect(protected)
        try await until("the refusal was never said") { self.shown(state) == "failed" }
        state.askClosed()
        XCTAssertEqual(model.titles.first { $0.listKey == protected.listKey }?.protected, true)

        state.unprotect(protected)
        try await until("the protection never came off") {
            model.titles.first { $0.listKey == protected.listKey }?.protected == false
        }
        XCTAssertEqual(shown(state), "nothing", "a protection taken off said something")
        let now = try XCTUnwrap(model.titles.first { $0.listKey == protected.listKey })
        XCTAssertEqual(model.swipe(for: now), .delete)
    }

    /// The row picked is read back out of the list, so a question about a row that has gone comes down by itself;
    /// and the recorder's lists going lets go of the pick, for good, though the recorder chosen next lists a row
    /// under the same key. What the television's going does to a pick is held with the television's recordings
    /// (`TVTitlesTests`).
    func testThePickGoesWithItsRowAndWithTheRecordersLists() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let model = bench.model(recorders: [Bench.host: NamedRecorder(1), Bench.otherHost: NamedRecorder(2)])
        await model.start()
        try await until("the first connect never finished") { model.connected && !isConnecting(model) }
        await model.loadTitles()
        let title = try aDeletable(model)
        let state = RecordingsState(model: model)

        state.delete(title)
        XCTAssertEqual(state.asked?.title, SheetWords.deleteRecordingQuestion)
        expectEqual(await model.delete(title), .done(saying: nil))
        XCTAssertEqual(shown(state), "nothing", "a question stayed up about a row the list no longer holds")

        let other = try aDeletable(model)
        state.delete(other)
        XCTAssertEqual(state.asked?.key, "confirm-\(other.listKey.rawValue)")
        let recorderLetGo = model.timesForgotten
        await model.adopt(host: Bench.otherHost)
        XCTAssertEqual(model.timesForgotten, recorderLetGo + 1, "set up wrong: the recorder's lists stayed")
        XCTAssertEqual(shown(state), "nothing", "the recorder's lists went and its row stayed picked")
        XCTAssertTrue(model.connected, "the recorder chosen was not connected: \(model.problem(for: .recorder) ?? "")")
        await model.loadTitles()
        XCTAssertTrue(model.titles.contains { $0.listKey == other.listKey }, "set up wrong: no row under the same key")
        XCTAssertEqual(shown(state), "nothing", "a row of the next recorder under the same key was picked")
    }

    /// Under the title: how many recordings, programmes or sets of duplicates, by the view that is on, after the
    /// disk and the genre the list is narrowed to; and the menu's icon marks a list narrowed or sorted otherwise.
    func testTheSubtitleSaysWhatTheViewShows() async throws {
        let (_, model) = try await withRecordings()
        let state = RecordingsState(model: model)
        XCTAssertEqual(state.subtitle, "\(model.shownTitles.count) 件")
        model.recordingsMode = .groups
        XCTAssertEqual(state.subtitle, "\(model.titleGroups.count) 番組")
        model.recordingsMode = .dups
        XCTAssertEqual(state.subtitle, "\(model.duplicates.count) 組の重複")
        model.recordingsMode = .list
        XCTAssertFalse(state.filtering)
        XCTAssertTrue(state.heading.hasPrefix("残り ") || state.heading == "録画", state.heading)

        let genre = try XCTUnwrap(model.titleGenreCounts.keys.sorted().first)
        model.titleGenre = genre
        XCTAssertEqual(state.subtitle, "\(try XCTUnwrap(Codes.genreLabel[genre])) · \(model.shownTitles.count) 件")
        XCTAssertTrue(state.filtering)
        model.titleGenre = nil
        model.titleSort = .oldest
        XCTAssertTrue(state.filtering)
        model.titleSort = .newest
        XCTAssertFalse(state.filtering)

        XCTAssertEqual(RecordingsState.Mode(kept: "groups"), .groups)
        XCTAssertEqual(RecordingsState.Mode(kept: "dups"), .dups)
        XCTAssertEqual(RecordingsState.Mode(kept: nil), .list)
        XCTAssertEqual(RecordingsState.Mode(kept: "something else"), .list)
        XCTAssertEqual(RecordingsState.Mode.allCases.map(\.label), ["一覧", "まとめ", "重複"])
    }
}
