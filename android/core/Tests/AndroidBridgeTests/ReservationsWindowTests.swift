import Foundation
import Observation
@testable import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// The reservations window: narrowed, sorted and deleted after a question.
final class ReservationsWindowTests: WindowTestCase {
    /// The reservations' menu narrows and sorts the list; a row's delete is asked first and goes by the question it
    /// was shown with; a waiting row a device refused is offered to be sent again, and its delete is asked in its own
    /// words. Writes only to the demo's recorder and the demo's queue.
    @MainActor
    func testTheReservationsAreNarrowedSortedAndDeletedAfterAQuestion() async throws {
        let app = await demo()
        _ = await until(app.guide().read) { $0.shows == .programmes }
        let list = await app.reservations()
        await list.load()
        let listed = await until(list.read) { !$0.sections.isEmpty && $0.line.isEmpty }
        XCTAssertEqual(listed.kinds.map(\.label), ["すべて", "通常の予約", "おまかせ"])
        XCTAssertEqual(listed.sorts.map(\.label), ["日時", "ジャンル", "局"])
        XCTAssertEqual(listed.kind, "all")
        XCTAssertEqual(listed.sort, "time")
        XCTAssertFalse(listed.filtering)
        XCTAssertNil(listed.asked)
        XCTAssertEqual(listed.staleKey, "", "the list of a recorder that answers was said to be old")
        let nothingOld = await list.stale()
        XCTAssertEqual(nothingOld, "")

        await list.chooseKind("automatic")
        let automatic = await until(list.read) { $0.kind == "automatic" }
        XCTAssertTrue(automatic.filtering)
        XCTAssertTrue(automatic.subtitle.hasPrefix("おまかせ · "), automatic.subtitle)
        XCTAssertTrue(automatic.sections.flatMap(\.rows).allSatisfy(\.byTheRecorder))
        await list.chooseKind("all")
        await list.chooseSort("channel")
        let byStation = await until(list.read) { $0.sort == "channel" && $0.kind == "all" }
        XCTAssertTrue(byStation.filtering)
        XCTAssertFalse(byStation.sections.contains { $0.title.contains("(") }, "the headings are stations, not days")
        await list.chooseSort("time")

        // Two programmes still to come that nothing is set to record: one reserved, to delete from the list, and
        // one put in the queue as a device had refused it. Of tomorrow's, which has them at any hour: late in a
        // broadcast day today has none left.
        await app.guide().chooseDay(1)
        _ = await until(app.guide().read) { $0.day == 1 && $0.shows == .programmes }
        let free = app.model.programs.filter {
            app.model.reservation(for: $0) == nil && app.model.pending(for: $0) == nil
        }
        let (reserving, queued) = (try XCTUnwrap(free.first), try XCTUnwrap(free.dropFirst().first))
        _ = await app.model.reserve(reserving, on: .recorder, quality: "DR", repeating: "none")
        let reservation = try XCTUnwrap(app.model.reservation(for: reserving))

        await list.delete(reservation.listKey.rawValue)
        let asking = await until(list.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, SheetWords.deleteReservationQuestion)
        XCTAssertEqual(asking.asked?.action, SheetWords.confirmDeleteLabel)
        XCTAssertEqual(asking.asked?.destructive, true)
        XCTAssertEqual(asking.asked?.closing, SheetWords.cancelLabel)
        XCTAssertTrue(asking.asked?.message.contains(reserving.title) == true)
        await list.act("another question")
        let still = await list.read()
        XCTAssertEqual(still.asked?.key, asking.asked?.key, "a press for another question answered this one")
        XCTAssertNotNil(app.model.reservation(for: reserving))
        await list.closeAsked(asking.asked?.key ?? "")
        let left = await until(list.read) { $0.asked == nil }
        XCTAssertTrue(left.sections.flatMap(\.rows).contains { $0.id == reservation.listKey.rawValue }, "キャンセル deleted it")

        await list.delete(reservation.listKey.rawValue)
        let again = await until(list.read) { $0.asked != nil }
        await list.act(again.asked?.key ?? "")
        let gone = await until(list.read) { shown in
            !shown.sections.flatMap(\.rows).contains { $0.id == reservation.listKey.rawValue } && shown.line.isEmpty
        }
        XCTAssertNil(gone.asked, "a delete that went through said something: \(gone.asked?.message ?? "")")

        let store = try GuideStore(path: Storage.guidePath(demo: true, in: folder))
        let request = try XCTUnwrap(ReservationRequest(program: queued, quality: "DR", repeating: "none"))
        let refused = PendingReservation(request: request, serviceName: queued.serviceName, problem: "断られた理由")
        try await store.queue(refused)
        await app.model.loadPending()
        let waiting = await until(list.read) { !$0.waiting.isEmpty }
        let row = try XCTUnwrap(waiting.waiting.first)
        XCTAssertEqual(waiting.waitingHeading, ReservationsState.waitingHeading(1))
        XCTAssertEqual(waiting.waitingHeading, "送信待ち 1 件")
        XCTAssertTrue(row.offersSendingAgain)
        XCTAssertFalse(row.held)
        XCTAssertEqual(row.problem, "断られた理由。")
        let kept = try XCTUnwrap(app.model.pending.first { $0.id == row.id })
        XCTAssertEqual(row.details, ReservationsState.waitingDetails(kept, device: app.model.deviceSaid(for: kept),
                                                                     disk: app.model.diskShown(kept)))

        await list.deleteWaiting(row.id)
        let askingOfIt = await until(list.read) { $0.asked != nil }
        XCTAssertEqual(askingOfIt.asked?.title, SheetWords.deletePendingQuestion)
        XCTAssertTrue(askingOfIt.asked?.message.hasSuffix("この端末から削除し、レコーダーには送りません。") == true,
                      askingOfIt.asked?.message ?? "")
        await list.closeAsked(askingOfIt.asked?.key ?? "")
        _ = await until(list.read) { $0.asked == nil }

        // Sent again, the demo's recorder makes it: the row goes, the guide marks it, and nothing is left to say.
        await list.sendAgain(row.id)
        let sent = await until(list.read) { $0.waiting.isEmpty && $0.line.isEmpty }
        XCTAssertNil(sent.asked, "a row made said something: \(sent.asked?.message ?? "")")
        XCTAssertNotNil(app.model.reservation(for: queued))
    }
}
