import Foundation
import Observation
@testable import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// The recorder's keyword conditions: listed, deleted and added, the form saying why a registration was turned down,
/// and the genre choices grouping their digits.
final class ConditionsWindowTests: WindowTestCase {
    /// The recorder's own keyword conditions: the list read, a row's delete asked first and gone with its question's
    /// own key, and a new condition typed, narrowed and registered from the form, which closes. Writes only to the
    /// demo's recorder.
    @MainActor
    func testTheKeywordConditionsAreListedDeletedAndAdded() async throws {
        let app = await demo()
        let reservations = await app.reservations()
        let shown = await until(reservations.read) { !$0.conditionsHeld }
        XCTAssertFalse(shown.conditionsHeld)

        let conditions = await app.conditions()
        await conditions.load()
        // Once the recorder's work after the connect is done: while it works, adding and deleting are held.
        let listed = await until(conditions.read) { !$0.rows.isEmpty && !$0.addHeld && !$0.deleteHeld }
        XCTAssertEqual(listed.title, RecorderRulesState.title)
        XCTAssertNil(listed.listSays)
        XCTAssertFalse(listed.addHeld)
        XCTAssertTrue(listed.footer.hasPrefix("レコーダー本体が番組を自動で探して録画する条件です。"))
        let rule = try XCTUnwrap(listed.rows.first)
        XCTAssertFalse(rule.details.isEmpty)

        await conditions.delete(rule.id)
        let asking = await until(conditions.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, "この条件を削除しますか？")
        XCTAssertTrue(asking.asked?.message.contains(rule.name) == true)
        await conditions.act("another question")
        await conditions.closeAsked(asking.asked?.key ?? "")
        _ = await until(conditions.read) { $0.asked == nil && !$0.deleteHeld }
        await conditions.delete(rule.id)
        let again = await until(conditions.read) { $0.asked != nil }
        await conditions.act(again.asked?.key ?? "")
        let fewer = await until(conditions.read) { shown in
            !shown.rows.contains { $0.id == rule.id } && !shown.addHeld
        }
        XCTAssertNil(fewer.asked)

        let form = await conditions.newCondition()
        let blank = await form.read()
        XCTAssertEqual(blank.keywords.count, 1)
        XCTAssertFalse(blank.mayRemoveKeyword)
        XCTAssertTrue(blank.registerHeld, "a condition with no keyword nor genre could be sent")
        XCTAssertEqual(blank.keywordFooter, "キーワードかジャンルを指定してください。")
        XCTAssertEqual(blank.genres.first?.label, RecorderRuleSheetState.anyGenreLabel)
        XCTAssertTrue(blank.subGenres.isEmpty)
        // The demo's recorder has a USB disk: 録画先 is a choice, starting on the internal disk.
        XCTAssertGreaterThan(blank.disks.count, 1)
        XCTAssertEqual(blank.disk, blank.disks.first?.code)
        XCTAssertEqual(blank.diskAlone, "")

        let first = try XCTUnwrap(blank.keywords.first)
        await form.typeKeyword(first.id, "ためしの言葉")
        await form.addKeyword()
        let two = await until(form.read) { $0.keywords.count == 2 }
        XCTAssertFalse(two.registerHeld)
        XCTAssertTrue(two.mayRemoveKeyword)
        await form.typeKeyword(two.keywords[1].id, "もうひとつ")
        let combined = await until(form.read) { $0.asksHowToCombine }
        XCTAssertEqual(combined.logics.map(\.label), ["いずれかを含む", "すべてを含む"])
        await form.chooseLogic("AND")
        let genre = try XCTUnwrap(combined.genres.dropFirst().first)
        await form.chooseGenre(genre.code)
        let narrowed = await until(form.read) { $0.genre == genre.code }
        XCTAssertEqual(narrowed.subGenres.first?.label, RecorderRuleSheetState.allSubGenresLabel)
        await form.removeKeyword(two.keywords[1].id)
        _ = await until(form.read) { $0.keywords.count == 1 }

        await form.register()
        let made = await until(form.read) { $0.done }
        XCTAssertNil(made.asked)
        await form.closed()
        let more = await until(conditions.read) { $0.rows.count == fewer.rows.count + 1 }
        XCTAssertTrue(more.rows.contains { $0.details.contains("ためしの言葉") })
        await conditions.closed()
    }

    /// A condition turned down -- here for a disk the demo's recorder does not have -- is said in the form's one
    /// report, in the model's words, and closed from there; the form stays, gone back to the internal disk.
    @MainActor
    func testTheKeywordConditionFormSaysWhyARegistrationWasTurnedDown() async throws {
        let app = await demo()
        let reservations = await app.reservations()
        _ = await until(reservations.read) { !$0.conditionsHeld }
        let conditions = await app.conditions()
        await conditions.load()
        let form = await conditions.newCondition()
        defer { Task { await form.closed(); await conditions.closed() } }
        let blank = await form.read()
        XCTAssertNil(blank.asked)
        let first = try XCTUnwrap(blank.keywords.first)
        await form.typeKeyword(first.id, "ためしの言葉")
        await form.chooseDisk("USBHDD2")
        _ = await until(form.read) { !$0.registerHeld }
        await form.register()
        let refused = await until(form.read) { $0.asked != nil }
        XCTAssertFalse(refused.done)
        XCTAssertEqual(refused.asked?.key, "failed-USBHDD2 はいま使えません。別の録画先を選んでください。")
        XCTAssertEqual(refused.asked?.title, RecorderRuleSheetState.failureTitle)
        XCTAssertEqual(refused.asked?.message, "USBHDD2 はいま使えません。別の録画先を選んでください。")
        XCTAssertEqual(refused.asked?.action, "")
        XCTAssertEqual(refused.asked?.closing, "OK")
        XCTAssertEqual(refused.disk, "HDD", "the form did not go back to the internal disk")

        await form.failureClosed()
        let closed = await until(form.read) { $0.asked == nil }
        XCTAssertFalse(closed.done)
        XCTAssertEqual(closed.keywords.map(\.text), ["ためしの言葉"], "closing the report changed the form")
    }

    /// The genre menu counts as the iOS menu does, in the reader's grouping of digits: 1,000 and not 1000 where the
    /// locale puts a separator.
    @MainActor
    func testTheGenreChoicesGroupTheirDigits() {
        let choices = RecordingsWindow.genres(of: [0x3: 12, 0x7: 1_000, 0xF: 0, 0x5: 12_345], among: 13_357)
        let grouped = { (number: Int) in String(format: "%lld", locale: Locale.current, number) }
        XCTAssertEqual(choices.map(\.code), ["", "3", "5", "7"])
        XCTAssertEqual(choices.map(\.label), ["すべて \(grouped(13_357))", "ドラマ 12", "バラエティ \(grouped(12_345))",
                                              "アニメ／特撮 \(grouped(1_000))"])
        if let separator = Locale.current.groupingSeparator, !separator.isEmpty, grouped(1_000) != "1000" {
            XCTAssertEqual(choices.last?.label, "アニメ／特撮 1\(separator)000")
        }
    }
}
