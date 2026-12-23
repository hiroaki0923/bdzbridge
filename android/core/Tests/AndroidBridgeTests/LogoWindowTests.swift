import Foundation
import Observation
import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// The station logos the windows hand Kotlin: the demo's stations given the tiles Kotlin draws, a programme's page with its
/// stations' logos, and a recording with no channel name keeping its logo inside its details.
final class LogoWindowTests: WindowTestCase {
    /// The demo's stations get the tiles Kotlin draws, which come back as the guide's logos; with no drawer there are
    /// none.
    @MainActor
    func testTheDemosStationsGetTheTilesKotlinDraws() async throws {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path,
                                    version: "0.1 (1)")
        app.drawsTiles(Drawing())
        await app.start()
        await app.devices().enterDemo()
        let shown = await until(app.guide().read) { $0.shows == .programmes && !$0.stations.isEmpty }
        XCTAssertTrue(shown.stations.allSatisfy { $0.logo.starts(with: [0x89, 0x50, 0x4E, 0x47]) })
        let first = try XCTUnwrap(shown.stations.first)
        XCTAssertEqual(String(decoding: first.logo.dropFirst(8), as: UTF8.self).prefix(2), "0:")
        let kept = folder.appendingPathComponent("demo-tiles").path
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: kept), [], "the files are not kept")

        // The rows of the reservations and the recordings name their stations' logos, which come once each.
        let reservationsWindow = await app.reservations()
        await reservationsWindow.load()
        let reservations = await until(reservationsWindow.read) { !$0.sections.isEmpty }
        let reserved = reservations.sections.flatMap(\.rows)
        XCTAssertTrue(reserved.contains { !$0.logo.isEmpty })
        XCTAssertTrue(reserved.allSatisfy { row in
            row.logo.isEmpty || reservations.logos.contains { $0.key == row.logo }
        })
        XCTAssertEqual(Set(reservations.logos.map(\.key)).count, reservations.logos.count)
        let recordingsWindow = await app.recordings()
        await recordingsWindow.load()
        let recordings = await until(recordingsWindow.read) { !$0.rows.isEmpty }
        let recorded = try XCTUnwrap(recordings.rows.first { !$0.logo.isEmpty })
        XCTAssertTrue(recordings.logos.contains { $0.key == recorded.logo })
        XCTAssertTrue(recorded.details.utf16.count >= Int(recorded.logoAt), "the logo goes inside the details")

        let bare = await demo().guide()
        let without = await until(bare.read) { $0.shows == .programmes && !$0.stations.isEmpty }
        XCTAssertTrue(without.stations.allSatisfy { $0.logo.isEmpty })
    }

    /// A programme's page hands over its recordings' stations' logos, as the list does.
    @MainActor
    func testAProgrammesPageHasItsStationsLogos() async throws {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path,
                                    version: "0.1 (1)")
        app.drawsTiles(Drawing())
        await app.start()
        await app.devices().enterDemo()
        let recordings = await app.recordings()
        await recordings.load()
        _ = await until(recordings.read) { !$0.rows.isEmpty }
        let programme = try XCTUnwrap(app.model.titleGroups.first)
        let opening = await recordings.openGroup(programme.id)
        let page = try XCTUnwrap(opening)
        let shown = await page.read()
        XCTAssertFalse(shown.logos.isEmpty)
        XCTAssertTrue(shown.rows.allSatisfy { member in
            member.row.logo.isEmpty || shown.logos.contains { $0.key == member.row.logo }
        })
        XCTAssertTrue(shown.rows.contains { !$0.row.logo.isEmpty })
    }

    /// Where a recording's logo goes is never past its details, even for one with no channel's name and nothing after
    /// its time: the row is cut there on the screen.
    @MainActor
    func testARecordingWithNoChannelNameKeepsItsLogoInsideItsDetails() async throws {
        let app = await demo()
        let window = await app.recordings()
        await window.load()
        _ = await until(window.read) { !$0.rows.isEmpty }
        var title = try XCTUnwrap(app.model.allTitles.first)
        title.channelName = nil
        title.broadcastingType = 999
        title.qualityCode = 999
        title.durationSec = 0
        title.sizeMB = nil
        title.destination = ""
        let row = RecordingsWindow.row(title, app.model, shelf: LogoShelf())
        XCTAssertLessThanOrEqual(Int(row.logoAt), row.details.utf16.count)
        XCTAssertFalse(row.details.isEmpty)
    }
}

/// A drawer that writes what it was asked for as a PNG's signature and the text, so a test sees what reached it.
final class Drawing: TileDrawer, @unchecked Sendable {
    func draw(_ text: String, _ index: Int64, _ path: String) {
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        bytes += Array("\(index):\(text)".utf8)
        FileManager.default.createFile(atPath: path, contents: Data(bytes))
    }
}
