import Foundation
import Observation
import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// The demo as the windows show it: a sheet's strip leaving out the demo's line, the strip's line and button, the demo's
/// reservations and recordings listed, and leaving the demo.
final class DemoWindowTests: WindowTestCase {
    /// A sheet's or a form's own strip leaves out the demo's line, which the screens' strip says (`strip(inSheet:)`).
    @MainActor
    func testASheetsStripLeavesOutTheDemosLine() async throws {
        let app = await demo()
        let screens = await until(app.strip().read) { $0.kind == .demo }
        XCTAssertEqual(screens.action, .leaveDemo)
        let sheets = await app.sheetStrip().read()
        XCTAssertNotEqual(sheets.kind, .demo)
    }

    /// The strip's line and its button are the model's (`AppModel.Strip.says`, `offer`, `AppModel.holds`): the demo's,
    /// with 終了 held while the recorder in play may not be changed. A press of a button the line does not offer does
    /// nothing, and 終了 leaves the demo, after which the screens say that no recorder has been added, with the
    /// search in the model's words.
    @MainActor
    func testTheStripsLineAndItsButtonAreTheModels() async throws {
        let app = await demo()
        let strip = app.strip()
        let shown = await until(strip.read) { $0.kind == .demo && $0.actionEnabled }
        XCTAssertEqual(shown.text, "サンプルデータを表示しています")
        XCTAssertEqual(shown.action, .leaveDemo)
        XCTAssertEqual(shown.actionLabel, AppModel.Offer.leaveDemo.label)

        await strip.press("reconnect")
        await strip.press("reconnectTV")
        let devices = await app.devices()
        let still = await devices.read()
        XCTAssertTrue(still.demo, "a button the line does not offer did something")

        await strip.press("leaveDemo")
        _ = await until(devices.read) { !$0.demo }
        let guide = await until(app.guide().read) { $0.shows == .noRecorder }
        XCTAssertEqual(guide.noRecorder.kind, .notAdded)
        XCTAssertEqual(guide.noRecorder.search.label, AppModel.Offer.search.label)
        XCTAssertEqual(guide.noRecorder.reconnect.label, AppModel.Offer.reconnect.label)
    }

    @MainActor
    func testTheDemosReservationsAndRecordingsAreListed() async throws {
        let app = await demo()
        let reservations = await app.reservations()
        await reservations.load()
        let listed = await until(reservations.read) { !$0.sections.isEmpty }
        XCTAssertNil(listed.noRecorder)
        XCTAssertFalse(listed.isEmpty)
        XCTAssertTrue(listed.subtitle.contains("件"))
        XCTAssertTrue(listed.sections.allSatisfy { $0.title.contains("(") && !$0.rows.isEmpty })
        XCTAssertTrue(listed.sections.flatMap(\.rows).allSatisfy { $0.time.count == 5 && !$0.title.isEmpty })

        let recordings = await app.recordings()
        await recordings.load()
        let titles = await until(recordings.read) { !$0.rows.isEmpty && $0.subtitle == "\($0.rows.count) 件" }
        XCTAssertNil(titles.noRecorder)
        XCTAssertEqual(titles.subtitle, "\(titles.rows.count) 件")
        XCTAssertTrue(titles.rows.allSatisfy { $0.details.contains("(") && !$0.watched.isEmpty })
    }

    @MainActor
    func testLeavingTheDemoGoesBackToNoRecorder() async throws {
        let app = await demo()
        let devices = await app.devices()
        let inDemo = await devices.read()
        XCTAssertTrue(inDemo.demo)
        XCTAssertFalse(inDemo.welcomes)
        // The demo is left only while the model is free to change the recorder, as the button waits on iOS.
        _ = await until(devices.read) { $0.canChoose }
        await devices.leaveDemo()
        let after = await until(devices.read) { !$0.demo }
        XCTAssertTrue(after.welcomes, "nothing was set up before the demo")
        let guide = await until(app.guide().read) { $0.shows == .noRecorder }
        XCTAssertEqual(guide.noRecorder.kind, .notAdded)
        XCTAssertEqual(guide.noRecorder.said.title, AppModel.notAdded.title)
        XCTAssertFalse(guide.noRecorder.phones)
        XCTAssertFalse(guide.noRecorder.search.held, "the search is held with nothing set up")
        XCTAssertFalse(guide.noRecorder.reconnect.held, "no job is running")
    }
}
