import Foundation
import Observation
import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// What a window tells its listener: a change of what it shows, and the network's changes reaching the model for as long
/// as it watches.
final class ListenerTests: WindowTestCase {
    /// What Android's watcher reports reaches what the model handed over, for as long as the model holds its token.
    func testTheNetworksChangesReachTheModelForAsLongAsItWatches() {
        let reports = NetworkReports()
        let told = NSLock()
        nonisolated(unsafe) var count = 0
        var token: AnyObject? = reports.watch { told.withLock { count += 1 } }
        reports.report()
        reports.report()
        XCTAssertEqual(told.withLock { count }, 2)
        token = nil
        reports.report()
        XCTAssertEqual(told.withLock { count }, 2, "nothing is told once the model has let go")
        XCTAssertNil(token)
    }

    @MainActor
    func testAWindowTellsItsListenerOfAChange() async throws {
        let guide = await demo().guide()
        _ = await until(guide.read) { $0.shows == .programmes }
        let listener = Counting()
        guide.observe(listener)
        _ = await until({ listener.count }) { $0 >= 1 }
        let told = listener.count
        await guide.chooseDay(2)
        _ = await until({ listener.count }) { $0 > told }
        let shown = await guide.read()
        XCTAssertEqual(shown.day, 2, "what it told of is what is read")
    }
}
