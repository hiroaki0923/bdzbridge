import Foundation
import Observation
import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// What the windows' tests start from: a folder thrown away after each test, the demo's model made on it, and a wait for
/// what a window shows, read as the screen does. Each test makes a model of its own; nothing reaches the LAN, since
/// nothing here is given an address but the demo's.
class WindowTestCase: XCTestCase {
    var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("bridge-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The app's model in the demo, its search giving each address a minute, where the app gives 1.2 seconds: a
    /// machine that stands still for a second or two would otherwise have a demo's device found by nobody.
    @MainActor
    func demo() async -> RecBridgeApp {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)",
                                    scanProbeTimeout: 60)
        await app.start()
        await app.devices().enterDemo()
        return app
    }

    /// Waits for what a window shows to come to `done`, reading it as the screen does, every 25 milliseconds and for
    /// `seconds` at most by the clock: ten unless a test says otherwise, which a machine that stands still for seconds
    /// does not use up.
    @MainActor
    func until<Shown>(_ read: () async -> Shown, within seconds: Double = 10, _ done: (Shown) -> Bool,
                      file: StaticString = #filePath, line: UInt = #line) async -> Shown {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline {
            let shown = await read()
            if done(shown) { return shown }
            try? await Task.sleep(for: .milliseconds(25))
        }
        let shown = await read()
        XCTAssertTrue(done(shown), "never came to it", file: file, line: line)
        return shown
    }

    /// A programme that begins more than an hour from now and is not reserved: one the sheet offers to reserve.
    @MainActor
    func aProgrammeToReserve(_ guide: GuideWindow) async throws -> GuideRow {
        // Of tomorrow's, which has programmes ahead at any hour: late in a broadcast day today has none left. More
        // than an hour ahead, since tomorrow's first begin at four, in moments just before then.
        await guide.chooseDay(1)
        let shown = await until(guide.read) { $0.day == 1 && $0.shows == .programmes }
        let later = seconds(Date().addingTimeInterval(3600))
        return try XCTUnwrap(shown.programmes.first { $0.mark.isEmpty && $0.starts > later })
    }

    /// The demo's television found at its address and registered by its number, as its sheet registers it.
    @MainActor
    func addTheDemosTelevision(_ app: RecBridgeApp) async {
        _ = await app.model.findTV(at: DemoTV.host)
        _ = await app.model.registerTV(at: DemoTV.host, pin: nil)
        let registered = await app.model.registerTV(at: DemoTV.host, pin: DemoTV.pin)
        XCTAssertEqual(registered, .registered)
    }

    /// The demo with its television added, which is on and lists the keys of its remote, its power key among them.
    @MainActor
    func demoWithItsTelevision() async -> RecBridgeApp {
        let app = await demo()
        await addTheDemosTelevision(app)
        _ = await until({ app.model.tvRemoteKeys.count }, within: 20) { $0 > 0 }
        return app
    }

    /// The rows of the reservations' list, all of them.
    @MainActor
    func rows(_ list: ReservationsWindow) async -> [ReservationRow] {
        await list.read().sections.flatMap(\.rows)
    }
}

final class Counting: ScreenListener, @unchecked Sendable {
    private let lock = NSLock()
    private var told = 0

    var count: Int { lock.withLock { told } }

    func changed() { lock.withLock { told += 1 } }
}
