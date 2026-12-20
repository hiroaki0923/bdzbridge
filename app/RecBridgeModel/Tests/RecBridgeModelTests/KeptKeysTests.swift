import Foundation
import RecorderKit
import XCTest
@testable import RecBridgeModel

/// What the screens keep between launches as it is kept on the reader's phone, byte for byte: the names it is kept
/// under, the text kept for each choice, and what is read back of a value missing or unknown where the model reads
/// it. A key renamed or a value spelt otherwise forgets what the reader chose.
@MainActor
final class KeptKeysTests: XCTestCase {
    /// The names the guide's form, the grid's scale, the recordings' view, the default mode and the time the guide
    /// opens at are kept under.
    func testTheChoicesAreKeptUnderTheNamesTheyHaveAlwaysHad() {
        XCTAssertEqual(DefaultsKey.guideMode, "guideMode")
        XCTAssertEqual(DefaultsKey.gridPointsPerMinute, "gridPointsPerMinute")
        XCTAssertEqual(DefaultsKey.recordingsMode, "recordingsMode")
        XCTAssertEqual(DefaultsKey.defaultQuality, "defaultQuality")
        XCTAssertEqual(DefaultsKey.guideOpenAt, "guideOpenAt")
    }

    /// The recordings' three views as they are kept, and the list for a value missing, unknown, or spelt with another
    /// case.
    func testTheRecordingsViewsAreKeptAsTheyWere() {
        XCTAssertEqual(RecordingsState.Mode.allCases.map(\.rawValue), ["list", "groups", "dups"])
        XCTAssertEqual(RecordingsState.Mode(kept: "list"), .list)
        XCTAssertEqual(RecordingsState.Mode(kept: "groups"), .groups)
        XCTAssertEqual(RecordingsState.Mode(kept: "dups"), .dups)
        XCTAssertEqual(RecordingsState.Mode(kept: nil), .list)
        XCTAssertEqual(RecordingsState.Mode(kept: "Groups"), .list)
        XCTAssertEqual(RecordingsState.Mode(kept: ""), .list)
    }

    /// The modes the recorder records in, in the order the pickers list them, and the one a new reservation starts
    /// at: the one kept while it is among them, and LSR for one missing, unknown or spelt with another case.
    func testTheDefaultModeIsReadAsTheSheetsReadIt() throws {
        XCTAssertEqual(RecorderDriver.recordsIn, ["DR", "XR", "XSR", "SR", "LSR", "LR", "ER", "EER"])
        XCTAssertEqual(DefaultQuality.fallback, "LSR")
        let defaults = try aBench().defaults
        XCTAssertEqual(DefaultQuality.current(in: defaults), "LSR")
        defaults.set("XSR", forKey: "defaultQuality")
        XCTAssertEqual(DefaultQuality.current(in: defaults), "XSR")
        defaults.set("知らない画質", forKey: "defaultQuality")
        XCTAssertEqual(DefaultQuality.current(in: defaults), "LSR")
        defaults.set("xsr", forKey: "defaultQuality")
        XCTAssertEqual(DefaultQuality.current(in: defaults), "LSR")
    }
}
