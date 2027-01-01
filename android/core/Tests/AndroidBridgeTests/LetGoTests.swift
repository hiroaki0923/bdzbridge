import Foundation
import Observation
@testable import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// A device's lists let go of by the model, the way the app lets them go, and what each window open over them shows
/// after it: the demo ended, which lets go of the recorder's lists (`AppModel.timesForgotten`) and, with the demo's
/// television added, of the television's too; テレビを外す, which lets go of the television's alone
/// (`tvTimesForgotten`). Nothing was set up before the demo, so no recorder follows it. Each window is read as Kotlin
/// reads it, once the model has moved.
final class LetGoTests: WindowTestCase {
    /// The demo recorder's reservation of みほんスポーツ中継「サンプルリーグ」 tomorrow and the demo television's of
    /// みほんBS特集　港の一年 two days ahead, which it holds from the start, by their keys in the list.
    private static let recordersRow = "recorder|0x00000000000a9436"

    private static let televisionsRow = "tv|recording.1"

    /// A recording on the demo recorder's internal disk that its list offers to delete.
    private static let aRecording = "みほんドキュメント　海の記憶"

    /// The demo ended by its button, once the model is free to change the recorder, as the button waits for it.
    @MainActor
    private func endTheDemo(_ app: RecBridgeApp) async {
        let devices = await app.devices()
        _ = await until(devices.read, within: 20) { $0.canChoose }
        await devices.leaveDemo()
        _ = await until(devices.read) { !$0.demo }
    }

    /// テレビを外す in the settings, and 外す under its question.
    @MainActor
    private func takeTheTelevisionAway(_ app: RecBridgeApp) async {
        let settings = await app.settings()
        _ = await until(settings.read, within: 20) { $0.television.added && !$0.television.removeHeld }
        await settings.removeTV()
        _ = await until(settings.read) { $0.television.asksToRemove }
        await settings.confirmRemovingTV()
        _ = await until(settings.read) { !$0.television.added }
    }

    /// The sheet of the programme called `title` that the guide marks `mark`, found by the guide's search on whichever
    /// day it is and opened from its results.
    @MainActor
    private func foundProgrammeSheet(_ title: String, marked mark: String,
                                     _ app: RecBridgeApp) async throws -> ProgrammeSheetWindow {
        let search = await app.search()
        await search.shown(true)
        await search.type(title)
        let found = await until(search.read, within: 20) { shown in
            shown.programmes.contains { $0.row.title == title && $0.row.mark == mark }
        }
        let hit = try XCTUnwrap(found.programmes.first { $0.row.title == title && $0.row.mark == mark })
        let opening = await search.openProgramme(hit.row.id)
        await search.shown(false)
        return try XCTUnwrap(opening)
    }

    /// A programme of the guide two days ahead, whatever the hour, that nothing holds: one the recorder is offered.
    @MainActor
    private func aProgrammeTwoDaysAhead(_ app: RecBridgeApp) async throws -> GuideRow {
        let guide = app.guide()
        await guide.chooseDay(2)
        let shown = await until(guide.read) { $0.day == 2 && $0.shows == .programmes }
        return try XCTUnwrap(shown.programmes.first { $0.mark.isEmpty })
    }

    /// The reservations' list, the television's read as well, until it has the rows with `keys` and their deletes
    /// are free.
    @MainActor
    private func reservationsListing(_ keys: [String], _ app: RecBridgeApp) async -> ReservationsWindow {
        let list = await app.reservations()
        await list.load()
        await list.loadTV()
        _ = await until({ await self.rows(list) }, within: 20) { rows in
            keys.allSatisfy { key in rows.contains { $0.id == key && !$0.deleteHeld } }
        }
        return list
    }

    /// The recordings' list, with `aRecording`'s delete asked on it.
    @MainActor
    private func recordingsAsking(_ app: RecBridgeApp) async throws -> RecordingsWindow {
        let recordings = await app.recordings()
        await recordings.load()
        let listed = await until(recordings.read, within: 20) { shown in
            shown.rows.contains { $0.title == Self.aRecording && $0.swipe == .delete && !$0.held }
        }
        let row = try XCTUnwrap(listed.rows.first { $0.title == Self.aRecording })
        await recordings.delete(row.id)
        let asking = await until(recordings.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, SheetWords.deleteRecordingQuestion)
        return recordings
    }

    /// The sheets open over the recorder's rows close as its lists are let go of: a reservation's; a recording's, with
    /// the question before its delete up, under which a recording gone from the list does not close it by itself;
    /// and a programme's page.
    @MainActor
    func testTheSheetsOverTheRecordersRowsCloseAsItsListsAreLetGoOf() async throws {
        let app = await demo()
        let list = await reservationsListing([Self.recordersRow], app)
        let reservationOpening = await list.open(Self.recordersRow)
        let reservation = try XCTUnwrap(reservationOpening)
        defer { Task { await reservation.closed() } }
        let opened = await until(reservation.read, within: 20) { !$0.buttonsHeld }
        XCTAssertFalse(opened.onTelevision)

        let recordings = await app.recordings()
        await recordings.load()
        let listed = await until(recordings.read, within: 20) { shown in
            shown.rows.contains { $0.title == Self.aRecording }
        }
        let row = try XCTUnwrap(listed.rows.first { $0.title == Self.aRecording })
        let recordingOpening = await recordings.open(row.id)
        let recording = try XCTUnwrap(recordingOpening)
        defer { Task { await recording.closed() } }
        _ = await until(recording.read, within: 20) { !$0.deleteHeld }
        await recording.delete()
        let asking = await until(recording.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, SheetWords.deleteRecordingQuestion)

        await recordings.chooseMode("groups")
        let grouped = await until(recordings.read) { !$0.groups.isEmpty }
        let group = try XCTUnwrap(grouped.groups.first)
        let pageOpening = await recordings.openGroup(group.id)
        let page = try XCTUnwrap(pageOpening)
        defer { Task { await page.closed() } }

        let reservationBefore = await reservation.read()
        let recordingBefore = await recording.read()
        let pageBefore = await page.read()
        XCTAssertEqual([reservationBefore.done, recordingBefore.done, pageBefore.done], [false, false, false])

        await endTheDemo(app)
        let reservationAfter = await until(reservation.read) { $0.done }
        XCTAssertTrue(reservationAfter.done, "the reservation's sheet stayed over a recorder let go of")
        let recordingAfter = await until(recording.read) { $0.done }
        XCTAssertTrue(recordingAfter.done, "the recording's sheet stayed under its question")
        let pageAfter = await until(page.read) { $0.done }
        XCTAssertTrue(pageAfter.done, "the programme's page stayed over a recorder let go of")
    }

    /// A row picked for deletion on each of the recorder's lists -- the reservations', the recordings' and the keyword
    /// conditions' -- is let go of with the recorder's lists, and its question goes.
    @MainActor
    func testARowPickedOnEachListIsLetGoOfWithTheRecordersLists() async throws {
        let app = await demo()
        let reservations = await reservationsListing([Self.recordersRow], app)
        await reservations.delete(Self.recordersRow)
        let reservation = await until(reservations.read) { $0.asked != nil }
        XCTAssertEqual(reservation.asked?.title, SheetWords.deleteReservationQuestion)
        XCTAssertEqual(reservation.asked?.key, "confirm-recorder|0x00000000000a9436")

        let recordings = try await recordingsAsking(app)

        let conditions = await app.conditions()
        defer { Task { await conditions.closed() } }
        await conditions.load()
        let rules = await until(conditions.read, within: 20) { !$0.rows.isEmpty && !$0.deleteHeld }
        let rule = try XCTUnwrap(rules.rows.first)
        await conditions.delete(rule.id)
        let condition = await until(conditions.read) { $0.asked != nil }
        XCTAssertEqual(condition.asked?.title, "この条件を削除しますか？")

        await endTheDemo(app)
        let reservationsAfter = await until(reservations.read) { $0.asked == nil }
        XCTAssertNil(reservationsAfter.asked, "the reservation picked stayed with the recorder let go of")
        let recordingsAfter = await until(recordings.read) { $0.asked == nil }
        XCTAssertNil(recordingsAfter.asked, "the recording picked stayed with the recorder let go of")
        let conditionsAfter = await until(conditions.read) { $0.asked == nil }
        XCTAssertNil(conditionsAfter.asked, "the condition picked stayed with the recorder let go of")
    }

    /// The programme's sheet lets go of the recorder's reservation picked for deletion as the recorder's lists are let
    /// go of, and stays open: the programme is the broadcast's.
    @MainActor
    func testTheProgrammesSheetLetsGoOfTheRecordersReservationPickedAndStaysOpen() async throws {
        let app = await demo()
        let sheet = try await foundProgrammeSheet("みほんスポーツ中継「サンプルリーグ」", marked: "予約", app)
        defer { Task { await sheet.closed() } }
        _ = await until(sheet.read, within: 20) { $0.recorders?.deleteHeld == false && !$0.held }
        await sheet.delete("recorder")
        let asking = await until(sheet.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, SheetWords.deleteReservationQuestion)

        await endTheDemo(app)
        let after = await until(sheet.read) { $0.asked == nil }
        XCTAssertNil(after.asked, "the reservation picked stayed with the recorder let go of")
        XCTAssertNil(after.recorders)
        XCTAssertFalse(after.done, "the programme's sheet closed with the recorder's lists")
    }

    /// The question before a reservation on the recorder goes with the recorder's lists where it names the USB disk,
    /// a disk of the recorder let go of. One naming the internal disk stays, and with no recorder after the demo is
    /// asked as keeping the reservation on this device.
    @MainActor
    func testAQuestionNamingTheUSBDiskGoesWithTheRecorderAndOneNamingTheInternalDiskStays() async throws {
        let app = await demo()
        let programme = try await aProgrammeTwoDaysAhead(app)
        let usbOpening = await app.guide().open(programme.id)
        let onUSB = try XCTUnwrap(usbOpening)
        defer { Task { await onUSB.closed() } }
        let internalOpening = await app.guide().open(programme.id)
        let onInternal = try XCTUnwrap(internalOpening)
        defer { Task { await onInternal.closed() } }
        for window in [onUSB, onInternal] {
            let offered = await until(window.read, within: 20) { shown in
                shown.offer == .recorder && !shown.reserveHeld && !shown.checking && !shown.conflictsLine.isEmpty
            }
            XCTAssertEqual(offered.disks.map(\.code), ["HDD", "USBHDD"])
        }

        await onUSB.chooseDisk("USBHDD")
        _ = await until(onUSB.read, within: 20) { $0.disk == "USBHDD" && !$0.reserveHeld && !$0.checking }
        await onUSB.reserve()
        let naming = await until(onUSB.read) { $0.asked != nil }
        XCTAssertEqual(naming.asked?.title, "この番組を録画予約しますか？")
        await onInternal.reserve()
        let internalAsking = await until(onInternal.read) { $0.asked != nil }
        XCTAssertEqual(internalAsking.asked?.title, "この番組を録画予約しますか？")

        await endTheDemo(app)
        let usbAfter = await until(onUSB.read) { $0.asked == nil }
        XCTAssertNil(usbAfter.asked, "the question naming the USB disk stayed")
        XCTAssertFalse(usbAfter.done)
        // The clashes answered go in the same step that would take the question, so that the question is read after
        // the sheet has let go of the recorder's lists, whichever of the two changes the sheet on the USB disk took.
        let internalAfter = await until(onInternal.read) { shown in
            shown.conflictsLine.isEmpty && shown.asked?.title == RecorderDriver.keepingTitle
        }
        XCTAssertNotNil(internalAfter.asked, "the question naming the internal disk went")
        XCTAssertEqual(internalAfter.asked?.title, RecorderDriver.keepingTitle)
        XCTAssertFalse(internalAfter.done)
    }

    /// The recorder's answer of what a reservation would clash with goes with its lists, and a recorder attached
    /// after that is asked again by the sheet still open: here the demo's, as the demo is entered again.
    @MainActor
    func testTheProgrammesSheetAsksARecorderAttachedAgainWhatItWouldClashWith() async throws {
        let app = await demo()
        let programme = try await aProgrammeTwoDaysAhead(app)
        let opening = await app.guide().open(programme.id)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        let asked = await until(sheet.read, within: 20) { !$0.checking && !$0.conflictsLine.isEmpty }
        XCTAssertEqual(asked.conflictsLine, RecorderDriver.noClashes)

        await endTheDemo(app)
        let letGo = await until(sheet.read) { $0.conflictsLine.isEmpty }
        XCTAssertEqual(letGo.conflictsLine, "")

        let devices = await app.devices()
        _ = await until(devices.read) { $0.canChoose }
        await devices.enterDemo()
        let again = await until(sheet.read, within: 20) { !$0.checking && !$0.conflictsLine.isEmpty }
        XCTAssertEqual(again.conflictsLine, RecorderDriver.noClashes)
    }

    /// What is open over the television's rows is let go of with the television as it is taken away: a reservation's
    /// sheet closes, the list's row picked for deletion goes, and so does the television's reservation picked on the
    /// programme's sheet, which stays open.
    @MainActor
    func testWhatIsOpenOverTheTelevisionsRowsIsLetGoOfWithTheTelevision() async throws {
        let app = await demoWithItsTelevision()
        let list = await reservationsListing([Self.televisionsRow], app)
        let opening = await list.open(Self.televisionsRow)
        let reservation = try XCTUnwrap(opening)
        defer { Task { await reservation.closed() } }
        let opened = await until(reservation.read, within: 20) { !$0.buttonsHeld }
        XCTAssertTrue(opened.onTelevision)
        XCTAssertFalse(opened.done)

        await list.delete(Self.televisionsRow)
        let picked = await until(list.read) { $0.asked != nil }
        XCTAssertEqual(picked.asked?.key, "confirm-tv|recording.1")

        let programme = try await foundProgrammeSheet("みほんBS特集　港の一年", marked: "予約", app)
        defer { Task { await programme.closed() } }
        _ = await until(programme.read, within: 20) { $0.televisions?.deleteHeld == false && !$0.held }
        await programme.delete("tv")
        let asking = await until(programme.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, SheetWords.deleteReservationQuestion)

        await takeTheTelevisionAway(app)
        let closed = await until(reservation.read) { $0.done }
        XCTAssertTrue(closed.done, "the reservation's sheet stayed over a television taken away")
        let listed = await until(list.read) { $0.asked == nil }
        XCTAssertNil(listed.asked, "the television's row picked stayed")
        let after = await until(programme.read) { $0.asked == nil }
        XCTAssertNil(after.asked, "the television's reservation picked stayed")
        XCTAssertNil(after.televisions)
        XCTAssertFalse(after.done, "the programme's sheet closed with the television")
    }

    /// What is open over the recorder's rows stays as the television is taken away: a reservation's sheet, the rows
    /// picked for deletion on the reservations' and the recordings' lists, and the recorder's reservation picked on
    /// the programme's sheet. Read once a sheet over the television's row has closed, which the same going closes.
    @MainActor
    func testWhatIsOpenOverTheRecordersRowsStaysAsTheTelevisionGoes() async throws {
        let app = await demoWithItsTelevision()
        let list = await reservationsListing([Self.recordersRow, Self.televisionsRow], app)
        let recordersOpening = await list.open(Self.recordersRow)
        let recorders = try XCTUnwrap(recordersOpening)
        defer { Task { await recorders.closed() } }
        _ = await until(recorders.read, within: 20) { !$0.buttonsHeld }
        let televisionsOpening = await list.open(Self.televisionsRow)
        let televisions = try XCTUnwrap(televisionsOpening)
        defer { Task { await televisions.closed() } }
        _ = await until(televisions.read, within: 20) { !$0.buttonsHeld }

        await list.delete(Self.recordersRow)
        _ = await until(list.read) { $0.asked != nil }
        let recordings = try await recordingsAsking(app)
        let programme = try await foundProgrammeSheet("みほんスポーツ中継「サンプルリーグ」", marked: "予約", app)
        defer { Task { await programme.closed() } }
        _ = await until(programme.read, within: 20) { $0.recorders?.deleteHeld == false && !$0.held }
        await programme.delete("recorder")
        _ = await until(programme.read) { $0.asked != nil }

        await takeTheTelevisionAway(app)
        _ = await until(televisions.read) { $0.done }
        let recordersAfter = await recorders.read()
        XCTAssertFalse(recordersAfter.done, "the recorder's reservation's sheet closed with the television")
        let listed = await list.read()
        XCTAssertNotNil(listed.asked, "the recorder's row picked went with the television")
        XCTAssertEqual(listed.asked?.key, "confirm-recorder|0x00000000000a9436")
        let recordingsAfter = await recordings.read()
        XCTAssertNotNil(recordingsAfter.asked, "the recorder's recording picked went with the television")
        XCTAssertEqual(recordingsAfter.asked?.title, SheetWords.deleteRecordingQuestion)
        XCTAssertTrue(recordingsAfter.asked?.message.hasPrefix(Self.aRecording) == true,
                      recordingsAfter.asked?.message ?? "")
        let programmeAfter = await programme.read()
        XCTAssertNotNil(programmeAfter.asked, "the recorder's reservation picked went with the television")
        XCTAssertEqual(programmeAfter.asked?.title, SheetWords.deleteReservationQuestion)
    }
}
