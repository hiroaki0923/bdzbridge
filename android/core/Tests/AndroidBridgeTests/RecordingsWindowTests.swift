import Foundation
import Observation
@testable import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// The recordings window: its views and a row's swipe, a programme's page selected and run over, the duplicates scanned,
/// ticked and deleted, and the list narrowed and sorted by the menu.
final class RecordingsWindowTests: WindowTestCase {
    /// A programme none of whose recordings says its size is handed over with an empty size, for the screen to leave
    /// out. The demo's television is made to hold one such recording, under a name the recorder has nothing of.
    @MainActor
    func testAProgrammeWithNoSizeKnownHandsNoSizeOver() async throws {
        let app = await demo()
        await addTheDemosTelevision(app)
        let television = try XCTUnwrap(app.model.theDemo?.television)
        await television.records([DemoTV.Recording(contentID: 901, title: "大きさのない番組", start: Date(),
                                                   writesNoSize: true)])
        await app.model.loadTVTitles()
        let recordings = await app.recordings()
        await recordings.load()
        await recordings.chooseMode("groups")
        let grouped = await until(recordings.read) { $0.groups.contains { $0.name == "大きさのない番組" } }
        XCTAssertEqual(grouped.groups.first { $0.name == "大きさのない番組" }?.size, "")
    }

    /// The recordings' three views, kept as picked; what a row offers under a swipe; a delete asked first and gone
    /// with its question's own key; and 保護解除 from a protected row. Writes only to the demo's recorder.
    @MainActor
    func testTheRecordingsViewsAndARowsSwipe() async throws {
        let app = await demo()
        let recordings = await app.recordings()
        await recordings.load()
        let listed = await until(recordings.read) { !$0.rows.isEmpty && $0.subtitle == "\($0.rows.count) 件" }
        XCTAssertEqual(listed.modes.map(\.label), RecordingsState.Mode.allCases.map(\.label))
        XCTAssertEqual(listed.modes.map(\.code), [RecordingsMode.list, .groups, .dups].map(\.rawValue))
        XCTAssertEqual(listed.mode, .list)
        XCTAssertTrue(listed.groups.isEmpty, "the programmes were worked out with the list on")
        XCTAssertNil(listed.asked)
        XCTAssertTrue(listed.rows.contains { $0.swipe == .delete && !$0.protected })
        let protected = try XCTUnwrap(listed.rows.first { $0.protected && !$0.recording }, "the demo has no protected recording")
        XCTAssertEqual(protected.swipe, .unprotect)
        XCTAssertTrue(listed.rows.filter(\.recording).allSatisfy { $0.swipe == nil },
                      "a recording being recorded offers a swipe")
        // The button's word is the model's for what the row offers, and nothing where it offers nothing.
        XCTAssertTrue(listed.rows.allSatisfy {
            $0.swipeLabel == ($0.swipe == .delete ? AppModel.TitleSwipe.delete.label
                              : $0.swipe == .unprotect ? AppModel.TitleSwipe.unprotect.label : "")
        })
        XCTAssertEqual(protected.swipeLabel, AppModel.TitleSwipe.unprotect.label)
        let partway = try XCTUnwrap(listed.rows.first { $0.resume >= 0 }, "the demo has no recording watched partway")
        XCTAssertTrue((1...99).contains(partway.resume), "\(partway.resume)")
        XCTAssertTrue(listed.rows.filter { $0.watched != partway.watched }.allSatisfy { $0.resume == -1 })

        await recordings.chooseMode("groups")
        let grouped = await until(recordings.read) { $0.mode == .groups }
        XCTAssertTrue(grouped.rows.isEmpty)
        XCTAssertFalse(grouped.groups.isEmpty)
        XCTAssertEqual(grouped.subtitle, "\(grouped.groups.count) 番組")
        XCTAssertTrue(grouped.groups.allSatisfy { $0.count.hasSuffix(" 件") && $0.size.hasSuffix(" GB") && $0.span.contains(" 〜 ") })
        // Kept where the next start of the app reads it.
        let again = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let kept = await again.recordings().read()
        XCTAssertEqual(kept.mode, .groups)
        XCTAssertEqual(WrittenDefaults.android(files: folder.path).string(forKey: DefaultsKey.recordingsMode), "groups")
        // A view the model does not have is no choice at all: the one on stays, and so does what was kept.
        await recordings.chooseMode("everything")
        let still = await recordings.read()
        XCTAssertEqual(still.mode, .groups)
        XCTAssertEqual(WrittenDefaults.android(files: folder.path).string(forKey: DefaultsKey.recordingsMode), "groups")
        await recordings.chooseMode("list")
        _ = await until(recordings.read) { $0.mode == .list && !$0.rows.isEmpty }

        let going = try XCTUnwrap(listed.rows.first { $0.swipe == .delete && !$0.held })
        await recordings.delete(going.id)
        let asking = await until(recordings.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, SheetWords.deleteRecordingQuestion)
        XCTAssertTrue(asking.asked?.message.hasPrefix(going.title) == true)
        XCTAssertEqual(asking.asked?.action, SheetWords.confirmDeleteLabel)
        XCTAssertFalse(asking.actionHeld)
        await recordings.act("another question")
        await recordings.closeAsked(asking.asked?.key ?? "")
        let left = await until(recordings.read) { $0.asked == nil }
        XCTAssertTrue(left.rows.contains { $0.id == going.id }, "キャンセル deleted it")
        await recordings.delete(going.id)
        let asked = await until(recordings.read) { $0.asked != nil }
        await recordings.act(asked.asked?.key ?? "")
        let gone = await until(recordings.read) { shown in
            !shown.rows.contains { $0.id == going.id } && shown.subtitle == "\(shown.rows.count) 件"
        }
        XCTAssertNil(gone.asked, "a delete that went through said something: \(gone.asked?.message ?? "")")

        // 保護解除 on a row that offers the delete does nothing; on the protected one it takes the protection off.
        await recordings.unprotect(try XCTUnwrap(gone.rows.first { $0.swipe == .delete }).id)
        await recordings.unprotect(protected.id)
        let unprotected = await until(recordings.read) { shown in shown.rows.contains { $0.id == protected.id && !$0.protected } }
        XCTAssertEqual(unprotected.rows.first { $0.id == protected.id }?.swipe, .delete)
    }

    /// A programme's page: the selection, a run over what is ticked with the job's bar following it, a row's own
    /// delete, and the bulk delete asked first. Writes only to the demo's recorder.
    @MainActor
    func testAProgrammesPageSelectsAndRunsOverItsRecordings() async throws {
        let app = await demo()
        let recordings = await app.recordings()
        await recordings.load()
        _ = await until(recordings.read) { !$0.rows.isEmpty && $0.subtitle == "\($0.rows.count) 件" }
        let programme = try XCTUnwrap(app.model.titleGroups.max { $0.count < $1.count })
        XCTAssertGreaterThan(programme.count, 2, "the demo has no programme with three recordings")
        let opening = await recordings.openGroup(programme.id)
        let page = try XCTUnwrap(opening)
        let nothing = await recordings.openGroup("none")
        XCTAssertNil(nothing)
        let job = app.job()
        let idle = await job.read()
        XCTAssertFalse(idle.hasJob)

        let first = await page.read()
        XCTAssertEqual(first.name, programme.name)
        XCTAssertEqual(first.rows.count, programme.count)
        XCTAssertFalse(first.selecting)
        XCTAssertEqual(first.selectLabel, GroupSheetState.beginSelectingLabel)
        XCTAssertFalse(first.offersActions)
        XCTAssertFalse(first.done)

        // Picking: a row ticked, then every row a delete would take.
        await page.toggle(first.rows[0].row.id)
        let notPicking = await page.read()
        XCTAssertFalse(notPicking.rows[0].selected, "a row was ticked with the selection off")
        await page.toggleSelecting()
        await page.toggle(first.rows[0].row.id)
        let ticked = await until(page.read) { $0.rows[0].selected }
        XCTAssertEqual(ticked.selectLabel, "完了")
        XCTAssertEqual(ticked.count, "1 件")
        XCTAssertTrue(ticked.offersActions)
        XCTAssertTrue(ticked.deleteLabel.hasPrefix("選択した 1 件を削除（"), ticked.deleteLabel)
        XCTAssertTrue(ticked.rows.allSatisfy { $0.row.swipe == nil }, "a row offers its swipe while picking")
        await page.selectWhatCanBeDeleted()
        let all = await until(page.read) { $0.rows.filter(\.selected).count > 1 }
        XCTAssertEqual(Set(all.rows.filter(\.selected).map(\.row.id)), Set(all.rows.filter(\.wouldBeDeleted).map(\.row.id)))
        await page.selectNothing()
        _ = await until(page.read) { !$0.offersActions }

        // 保護する over one row: the run begins, the selection ends, and the bar says what it came to.
        let unprotected = try XCTUnwrap(first.rows.first { !$0.row.protected && !$0.row.recording })
        await page.toggle(unprotected.row.id)
        _ = await until(page.read) { $0.offersActions && !$0.actionsHeld }
        await page.protect(true)
        let ended = await until(job.read) { $0.hasJob && $0.finished }
        XCTAssertFalse(ended.line.isEmpty)
        XCTAssertEqual(ended.note, "")
        let after = await until(page.read) { shown in shown.rows.contains { $0.row.id == unprotected.row.id && $0.row.protected } }
        XCTAssertFalse(after.selecting, "the run began and the selection stayed")
        await job.clear()
        _ = await until(job.read) { !$0.hasJob }

        // A row's own delete from its swipe, asked first.
        let going = try XCTUnwrap(after.rows.first { $0.row.swipe == .delete })
        _ = await until(page.read) { shown in shown.rows.contains { $0.row.id == going.row.id && !$0.row.held } }
        await page.delete(going.row.id)
        let one = await until(page.read) { $0.asked != nil }
        XCTAssertEqual(one.asked?.title, SheetWords.deleteRecordingQuestion)
        await page.act(one.asked?.key ?? "")
        let fewer = await until(page.read) { shown in
            !shown.rows.contains { $0.row.id == going.row.id } && !shown.requestOut
        }
        XCTAssertNil(fewer.asked, "a delete that went through said something: \(fewer.asked?.message ?? "")")

        // The bulk delete of one ticked row: asked with how many, and the run takes it.
        let last = try XCTUnwrap(fewer.rows.first { $0.wouldBeDeleted })
        await page.toggleSelecting()
        await page.toggle(last.row.id)
        _ = await until(page.read) { $0.offersActions && !$0.actionsHeld }
        await page.deleteChosen()
        let bulk = await until(page.read) { $0.asked != nil }
        XCTAssertEqual(bulk.asked?.title, "選択した 1 件を削除しますか？")
        XCTAssertEqual(bulk.asked?.action, "1 件を削除する")
        XCTAssertEqual(bulk.asked?.destructive, true)
        await page.act(bulk.asked?.key ?? "")
        _ = await until(job.read) { $0.hasJob && $0.finished }
        let least = await until(page.read) { shown in !shown.rows.contains { $0.row.id == last.row.id } }
        XCTAssertFalse(least.selecting)
        await job.clear()
        await page.closed()
    }

    /// The duplicates: the scan offered, the set it finds with the copy to go ticked, a tick taken off and put back,
    /// and the delete of what is ticked asked first. Writes only to the demo's recorder.
    @MainActor
    func testTheDuplicatesAreScannedTickedAndDeleted() async throws {
        let app = await demo()
        let recordings = await app.recordings()
        await recordings.load()
        _ = await until(recordings.read) { !$0.rows.isEmpty && $0.subtitle == "\($0.rows.count) 件" }
        let duplicates = await app.duplicates()
        let before = await until(duplicates.read) { !$0.scanHeld }
        XCTAssertFalse(before.hasSets)
        XCTAssertEqual(before.prompt.title, "重複した録画を探す")
        XCTAssertEqual(before.scanLabel, "検出を開始")
        XCTAssertNil(before.asked)

        await duplicates.scan()
        let found = await until(duplicates.read, within: 20) { $0.hasSets && !$0.scanAgainHeld }
        let set = try XCTUnwrap(found.sets.first)
        XCTAssertTrue(set.details.hasPrefix("\(set.copies.count) 本 · "), set.details)
        XCTAssertTrue(set.copies.contains { $0.keeping && $0.mark == "残す" }, "no copy of the set is kept")
        let going = try XCTUnwrap(set.copies.first { !$0.keeping }, "the scan ticked no copy")
        XCTAssertEqual(going.mark, "削除")
        XCTAssertTrue(going.deletable && !going.tickHeld)
        XCTAssertTrue(going.tickLabel.hasSuffix("の録画を削除する対象に選ぶ"))
        XCTAssertTrue(found.deleteLabel.hasPrefix("選択した "), found.deleteLabel)
        await app.job().clear()

        await duplicates.toggle(going.id)
        let unticked = await until(duplicates.read) { shown in shown.sets.first?.copies.first { $0.id == going.id }?.keeping == true }
        XCTAssertEqual(unticked.sets.first?.copies.first { $0.id == going.id }?.mark, "残す")
        await duplicates.toggle(going.id)
        _ = await until(duplicates.read) { shown in shown.sets.first?.copies.first { $0.id == going.id }?.keeping == false }

        let opening = await duplicates.open(going.id)
        let sheet = try XCTUnwrap(opening)
        await sheet.closed()

        await duplicates.delete()
        let asking = await until(duplicates.read) { $0.asked != nil }
        XCTAssertTrue(asking.asked?.title.hasPrefix("重複した ") == true, asking.asked?.title ?? "")
        XCTAssertTrue(asking.asked?.action.hasSuffix(" 件を削除する") == true, asking.asked?.action ?? "")
        XCTAssertEqual(asking.asked?.closing, SheetWords.cancelLabel)
        XCTAssertEqual(asking.asked?.destructive, true, "the delete was not drawn as one")
        XCTAssertFalse(asking.actionHeld, "the delete was held with the recorder at rest")
        await duplicates.act("another question")
        let still = await duplicates.read()
        XCTAssertNotNil(still.asked)
        await duplicates.act(asking.asked?.key ?? "")
        _ = await until(app.job().read, within: 20) { $0.hasJob && $0.finished }
        let after = await until(recordings.read) { shown in !shown.rows.contains { $0.id.hasSuffix(going.id) } }
        XCTAssertFalse(after.rows.isEmpty)
        let closed = await duplicates.read()
        XCTAssertNil(closed.asked)
    }

    @MainActor
    func testTheRecordingsAreNarrowedAndSortedByTheMenu() async throws {
        let app = await demo()
        let recordings = await app.recordings()
        await recordings.load()
        let all = await until(recordings.read) { !$0.rows.isEmpty && $0.subtitle == "\($0.rows.count) 件" }
        XCTAssertFalse(all.filtering)
        XCTAssertEqual(all.genre, "")
        XCTAssertTrue(all.genres.first?.label.hasPrefix(ListWords.allLabel) ?? false)
        XCTAssertEqual(Set(all.sorts.map(\.code)), Set(AppModel.TitleSort.allCases.map(\.rawValue)))
        let genre = try XCTUnwrap(all.genres.dropFirst().first)

        await recordings.chooseGenre(genre.code)
        let narrowed = await until(recordings.read) { $0.genre == genre.code }
        XCTAssertTrue(narrowed.filtering)
        XCTAssertLessThan(narrowed.rows.count, all.rows.count, "a genre narrowed nothing")
        XCTAssertTrue(narrowed.subtitle.contains("\(narrowed.rows.count) 件"))

        await recordings.chooseGenre("")
        await recordings.chooseState("unwatched")
        let unwatched = await until(recordings.read) { $0.state == "unwatched" }
        XCTAssertFalse(unwatched.rows.isEmpty, "the demo has recordings not yet watched")
        XCTAssertTrue(unwatched.rows.allSatisfy(\.unwatched))
        await recordings.chooseState("")

        // Oldest first puts the first of the newest-first list last.
        await recordings.chooseSort(AppModel.TitleSort.oldest.rawValue)
        let oldest = await until(recordings.read) { $0.sort == AppModel.TitleSort.oldest.rawValue }
        XCTAssertTrue(oldest.filtering, "a sort other than newest first was not said")
        XCTAssertEqual(oldest.rows.last?.id, all.rows.first?.id)
        await recordings.chooseSort(AppModel.TitleSort.newest.rawValue)
        _ = await until(recordings.read) { !$0.filtering }
    }
}
