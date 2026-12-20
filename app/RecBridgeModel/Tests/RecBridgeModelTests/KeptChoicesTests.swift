import Foundation
import XCTest
@testable import RecBridgeModel
@testable import RecorderKit

/// The choices the reader makes on the screens as the model keeps them between launches (`AppModel.guideMode`,
/// `gridScale`, `recordingsMode`, `defaultQuality`, `guideOpensAt`): read once, from what was saved before the model
/// was made, a value missing or unknown read as nothing chosen and left as it was, and each written as the text the
/// screens have always kept, where the next model made reads it.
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
    /// past its bounds is read held to them (`testTheScaleIsHeldToItsBoundsAsItIsRead`).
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
        XCTAssertEqual(model.gridScale, 8)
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

    /// A scale saved past its bounds is read held to them, and left as it was saved until a choice replaces it; a
    /// value that is not a number is read as nothing, which is held to the smallest, and one written as the text of a
    /// number, as a bare `1.5` on the command line arrives, as that number.
    func testTheScaleIsHeldToItsBoundsAsItIsRead() throws {
        let read = { (saved: Any) throws -> (Double, Any?) in
            let bench = try self.aBench()
            bench.defaults.set(saved, forKey: "gridPointsPerMinute")
            let model = bench.modelWithNoRecorder()
            return (model.gridScale, bench.defaults.object(forKey: "gridPointsPerMinute"))
        }
        let large = try read(100.0)
        XCTAssertEqual(large.0, 8)
        XCTAssertEqual(large.1 as? Double, 100, "what was saved was replaced as it was read")
        let small = try read(0.5)
        XCTAssertEqual(small.0, 1.5)
        XCTAssertEqual(small.1 as? Double, 0.5, "what was saved was replaced as it was read")
        XCTAssertEqual(try read(4.2).0, 4.2)
        let wide = try read("wide")
        XCTAssertEqual(wide.0, 1.5)
        XCTAssertEqual(wide.1 as? String, "wide")
        XCTAssertEqual(try read("1.5").0, 1.5)
        XCTAssertEqual(try read("5").0, 5)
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

    /// 既定の録画モード chosen in the settings is where the next programme's sheet and the next condition's form start,
    /// and a mode chosen after it is where the ones after those start.
    func testTheDefaultModeChosenIsWhereTheNextSheetAndFormStart() throws {
        let model = try aBench().modelWithNoRecorder()
        model.choose(defaultQuality: "DR")
        XCTAssertEqual(ProgramSheetState(program: aProgramme(), model: model).quality, "DR")
        XCTAssertEqual(RecorderRuleSheetState(model: model).draft.quality, "DR")
        model.choose(defaultQuality: "XSR")
        XCTAssertEqual(ProgramSheetState(program: aProgramme(), model: model).quality, "XSR")
        XCTAssertEqual(RecorderRuleSheetState(model: model).draft.quality, "XSR")
    }

    /// A mode saved before the model was made is where the programme's sheet and the condition's form start, and one
    /// the recorder does not record in starts both at LSR.
    func testWhatWasSavedIsWhereBothStartAndAnUnknownModeStartsThemAtLSR() throws {
        let saved = try aBench()
        saved.defaults.set("XSR", forKey: "defaultQuality")
        let model = saved.modelWithNoRecorder()
        XCTAssertEqual(ProgramSheetState(program: aProgramme(), model: model).quality, "XSR")
        XCTAssertEqual(RecorderRuleSheetState(model: model).draft.quality, "XSR")

        let unknown = try aBench()
        unknown.defaults.set("知らない画質", forKey: "defaultQuality")
        let other = unknown.modelWithNoRecorder()
        XCTAssertEqual(ProgramSheetState(program: aProgramme(), model: other).quality, "LSR")
        XCTAssertEqual(RecorderRuleSheetState(model: other).draft.quality, "LSR")
    }

    /// The default mode is read once, as the model is made, as the other choices are: a mode written to the settings
    /// behind the model's back afterwards is where neither the sheet nor the form starts.
    func testTheDefaultModeIsReadOnce() throws {
        let bench = try aBench()
        let model = bench.modelWithNoRecorder()
        bench.defaults.set("DR", forKey: "defaultQuality")
        XCTAssertEqual(model.defaultQuality, "LSR")
        XCTAssertEqual(ProgramSheetState(program: aProgramme(), model: model).quality, "LSR")
        XCTAssertEqual(RecorderRuleSheetState(model: model).draft.quality, "LSR")
    }

    /// The time the guide opens at is read once, as the model is made: a value written after that is not read.
    func testTheTimeTheGuideOpensAtIsReadOnce() throws {
        let bench = try aBench()
        bench.defaults.set("05:30", forKey: "guideOpenAt")
        let model = bench.modelWithNoRecorder()
        bench.defaults.set("22:00", forKey: "guideOpenAt")
        XCTAssertEqual(model.guideOpensAt, "05:30")
    }

    /// A programme two hours ahead, half an hour long: what a sheet is opened on.
    private func aProgramme() -> GuideProgramRow {
        let start = Date().addingTimeInterval(2 * 3600)
        return GuideProgramRow(broadcasting: "td", serviceID: 0x400, serviceName: "サンプル総合", eventID: 0x311f,
                               start: start, end: start.addingTimeInterval(1800), title: "サンプル番組", summary: "",
                               extended: "", genres: [], copyControl: 0, parental: 0, isReference: false,
                               referenceServiceID: nil, referenceEventID: nil)
    }
}
