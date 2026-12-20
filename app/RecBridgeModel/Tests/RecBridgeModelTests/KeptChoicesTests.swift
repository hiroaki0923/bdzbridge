import Foundation
import RecorderKit
import XCTest
@testable import RecBridgeModel

/// The choices the screens keep between launches as the model holds them (`AppModel.guideMode`, `gridScale`,
/// `recordingsMode`, `defaultQuality`, `guideOpensAt`): read from what was saved before the model was made, a value
/// missing or unknown read as nothing chosen and left as it was, and each written as the text the screens have
/// always kept, where the next model made reads it.
@MainActor
final class KeptChoicesTests: XCTestCase {
    /// Nothing saved: the list, the standard scale, every recording, LSR and now; and nothing written as the model is
    /// made.
    func testAModelWithNothingSavedStartsAtTheDefaultsAndWritesNothing() throws {
        let bench = try aBench()
        let model = bench.modelWithNoRecorder()
        XCTAssertEqual(model.guideMode, .list)
        XCTAssertEqual(model.gridScale, 3)
        XCTAssertEqual(model.recordingsMode, .list)
        XCTAssertEqual(model.defaultQuality, "LSR")
        XCTAssertEqual(model.guideOpensAt, "")
        for key in ["guideMode", "gridPointsPerMinute", "recordingsMode", "defaultQuality", "guideOpenAt"] {
            XCTAssertNil(bench.defaults.object(forKey: key), "\(key) was written as the model was made")
        }
    }

    /// What was saved before the model was made is where it starts.
    func testAModelStartsAtWhatWasSaved() throws {
        let bench = try aBench()
        bench.defaults.set("grid", forKey: "guideMode")
        bench.defaults.set(4.2, forKey: "gridPointsPerMinute")
        bench.defaults.set("groups", forKey: "recordingsMode")
        bench.defaults.set("XSR", forKey: "defaultQuality")
        bench.defaults.set("05:30", forKey: "guideOpenAt")
        let model = bench.modelWithNoRecorder()
        XCTAssertEqual(model.guideMode, .grid)
        XCTAssertEqual(model.gridScale, 4.2)
        XCTAssertEqual(model.recordingsMode, .groups)
        XCTAssertEqual(model.defaultQuality, "XSR")
        XCTAssertEqual(model.guideOpensAt, "05:30")
    }

    /// A value no screen writes is read as nothing chosen, and left as it was until a choice replaces it. A scale
    /// past its bounds is read as it was saved, as the screens read it.
    func testUnknownValuesAreReadAsNothingChosenAndLeftAsTheyWere() throws {
        let bench = try aBench()
        bench.defaults.set("table", forKey: "guideMode")
        bench.defaults.set("everything", forKey: "recordingsMode")
        bench.defaults.set("知らない画質", forKey: "defaultQuality")
        bench.defaults.set(100.0, forKey: "gridPointsPerMinute")
        let model = bench.modelWithNoRecorder()
        XCTAssertEqual(model.guideMode, .list)
        XCTAssertEqual(model.recordingsMode, .list)
        XCTAssertEqual(model.defaultQuality, "LSR")
        XCTAssertEqual(model.gridScale, 100)
        XCTAssertEqual(bench.defaults.string(forKey: "guideMode"), "table")
        XCTAssertEqual(bench.defaults.string(forKey: "recordingsMode"), "everything")
        XCTAssertEqual(bench.defaults.string(forKey: "defaultQuality"), "知らない画質")
        XCTAssertEqual(bench.defaults.object(forKey: "gridPointsPerMinute") as? Double, 100)
    }

    /// Each choice written as the text the screens have always kept, and the scale as a number, which the next model
    /// made reads.
    func testEachChoiceIsWrittenAsTheScreensWroteIt() throws {
        let bench = try aBench()
        let model = bench.modelWithNoRecorder()
        model.guideMode = .grid
        XCTAssertEqual(bench.defaults.string(forKey: "guideMode"), "grid")
        model.guideMode = .list
        XCTAssertEqual(bench.defaults.string(forKey: "guideMode"), "list")
        model.recordingsMode = .dups
        XCTAssertEqual(bench.defaults.string(forKey: "recordingsMode"), "dups")
        model.recordingsMode = .groups
        XCTAssertEqual(bench.defaults.string(forKey: "recordingsMode"), "groups")
        model.recordingsMode = .list
        XCTAssertEqual(bench.defaults.string(forKey: "recordingsMode"), "list")
        model.keep(gridScale: 4.2)
        XCTAssertEqual(model.gridScale, 4.2)
        XCTAssertEqual(bench.defaults.object(forKey: "gridPointsPerMinute") as? Double, 4.2)
        model.choose(defaultQuality: "DR")
        XCTAssertEqual(model.defaultQuality, "DR")
        XCTAssertEqual(bench.defaults.string(forKey: "defaultQuality"), "DR")

        model.guideMode = .grid
        model.recordingsMode = .groups
        let next = bench.modelWithNoRecorder()
        XCTAssertEqual(next.guideMode, .grid)
        XCTAssertEqual(next.gridScale, 4.2)
        XCTAssertEqual(next.recordingsMode, .groups)
        XCTAssertEqual(next.defaultQuality, "DR")
    }

    /// The scale is held to its bounds as it is kept, and a zoom button's press is a step of it that goes no further
    /// than they do.
    func testTheScaleIsHeldToItsBoundsAndSteppedByTheZoomButtons() throws {
        let bench = try aBench()
        let model = bench.modelWithNoRecorder()
        model.keep(gridScale: 100)
        XCTAssertEqual(model.gridScale, 8)
        XCTAssertEqual(bench.defaults.object(forKey: "gridPointsPerMinute") as? Double, 8)
        model.zoomGrid(growing: true)
        XCTAssertEqual(model.gridScale, 8, "past the largest")
        model.keep(gridScale: 0)
        XCTAssertEqual(model.gridScale, 1.5)
        XCTAssertEqual(bench.defaults.object(forKey: "gridPointsPerMinute") as? Double, 1.5)
        model.zoomGrid(growing: false)
        XCTAssertEqual(model.gridScale, 1.5, "past the smallest")

        model.keep(gridScale: 3)
        model.zoomGrid(growing: true)
        XCTAssertEqual(model.gridScale, 4.2, accuracy: 1e-9)
        XCTAssertEqual(bench.defaults.double(forKey: "gridPointsPerMinute"), 4.2, accuracy: 1e-9)
        model.zoomGrid(growing: false)
        XCTAssertEqual(model.gridScale, 3, accuracy: 1e-9)
        XCTAssertEqual(bench.defaults.double(forKey: "gridPointsPerMinute"), 3, accuracy: 1e-9)
    }

    /// Only a mode the recorder records in is kept as the default: anything else changes nothing and writes nothing.
    func testOnlyAModeTheRecorderRecordsInIsKeptAsTheDefault() throws {
        let bench = try aBench()
        let model = bench.modelWithNoRecorder()
        model.choose(defaultQuality: "not a mode")
        XCTAssertEqual(model.defaultQuality, "LSR")
        XCTAssertNil(bench.defaults.object(forKey: "defaultQuality"))
        model.choose(defaultQuality: "ER")
        model.choose(defaultQuality: "er")
        XCTAssertEqual(model.defaultQuality, "ER")
        XCTAssertEqual(bench.defaults.string(forKey: "defaultQuality"), "ER")
    }

    /// The time the guide opens at is read once, as the model is made: a value written after that is not read.
    func testTheTimeTheGuideOpensAtIsReadOnce() throws {
        let bench = try aBench()
        bench.defaults.set("05:30", forKey: "guideOpenAt")
        let model = bench.modelWithNoRecorder()
        bench.defaults.set("22:00", forKey: "guideOpenAt")
        XCTAssertEqual(model.guideOpensAt, "05:30")
    }
}
