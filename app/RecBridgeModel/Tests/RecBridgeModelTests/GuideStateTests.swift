import Foundation
import RecorderKit
import XCTest
@testable import RecBridgeModel

/// The guide's bar as the reader works it (`GuideState`), over the demo's guide in a cache: the days with their ends,
/// a day chosen by its place, by itself or by a step, the types offered in their names and a 4K type left chosen
/// where the cache has none of it, a station chosen and what it narrows, and the button that turns the list and the
/// grid. The labels, the sentences and the places are literals.
@MainActor
final class GuideStateTests: XCTestCase {
    private func home() async throws -> (model: AppModel, guide: GuideState) {
        let (_, _, model) = try await connectedHome()
        return (model, GuideState(model: model))
    }

    // MARK: - the days

    /// The first of the eight days has none before it and the last none after it, and a place past either end, by
    /// itself or by a step, chooses nothing and reads nothing.
    func testTheDaysEndsHaveNoDayPastThem() async throws {
        let (model, guide) = try await home()
        XCTAssertEqual(model.days.count, 8)
        XCTAssertEqual(guide.dayIndex, 0)
        XCTAssertFalse(guide.canGoBack)
        XCTAssertTrue(guide.canGoForward)
        XCTAssertNil(guide.choose(dayAt: -1))
        XCTAssertNil(guide.step(-1))
        XCTAssertEqual(guide.dayIndex, 0)

        await guide.choose(dayAt: 7)?.value
        XCTAssertEqual(guide.dayIndex, 7)
        XCTAssertEqual(model.day, model.days[7])
        XCTAssertTrue(guide.canGoBack)
        XCTAssertFalse(guide.canGoForward)
        XCTAssertNil(guide.choose(dayAt: 8))
        XCTAssertNil(guide.step(1))
        XCTAssertEqual(guide.dayIndex, 7)
    }

    /// A step sets the day at once, and the read it hands back brings that day's programmes: the demo numbers each
    /// day's from a hundred more than the day before's.
    func testAStepSetsTheDayAndItsReadBringsItsProgrammes() async throws {
        let (model, guide) = try await home()
        XCTAssertEqual(Set(model.programs.map { $0.eventID / 100 }), [10])
        let read = try XCTUnwrap(guide.step(1))
        XCTAssertEqual(guide.dayIndex, 1, "the day waited for its read")
        XCTAssertTrue(guide.canGoBack)
        await read.value
        XCTAssertEqual(Set(model.programs.map { $0.eventID / 100 }), [11])

        await guide.choose(day: model.days[2]).value
        XCTAssertEqual(guide.dayIndex, 2)
        XCTAssertEqual(Set(model.programs.map { $0.eventID / 100 }), [12])
    }

    // MARK: - the types

    /// The types offered, in their names: the 4K one the demo has no guide of left out.
    func testTheTypesAreOfferedInTheirNames() async throws {
        let (_, guide) = try await home()
        XCTAssertEqual(guide.broadcastings.map(\.code), ["td", "bs", "cs"])
        XCTAssertEqual(guide.broadcastings.map(\.label), ["地上デジタル", "BS", "CS"])
    }

    /// A type's name, as the bar and the settings say it, and a code with none said as it is.
    func testATypesNameIsItsLabelOrItsCode() {
        XCTAssertEqual(GuideWords.broadcastingLabel("td"), "地上デジタル")
        XCTAssertEqual(GuideWords.broadcastingLabel("bs4k"), "BS4K")
        XCTAssertEqual(GuideWords.broadcastingLabel("cs4k"), "CS4K")
        XCTAssertEqual(GuideWords.broadcastingLabel("radio"), "radio")
    }

    /// Another type is chosen at once, which lets go of the station the list was narrowed to, and the read it hands
    /// back brings that type's stations.
    func testAnotherTypeLetsGoOfTheStation() async throws {
        let (model, guide) = try await home()
        guide.choose(station: 1032)
        XCTAssertEqual(guide.station, 1032)
        let read = guide.choose(broadcasting: "bs")
        XCTAssertEqual(model.broadcasting, "bs")
        XCTAssertEqual(guide.station, -1, "a station of the type before stayed chosen")
        await read.value
        XCTAssertEqual(model.channels.map(\.serviceID), [2048, 2056, 2064])
    }

    /// BS4K left chosen on a cache with none of it, as a recorder without 4K tuners has: nothing offers the way
    /// back, so the guide goes back to terrestrial as it is next read. A type on offer stays chosen.
    func testA4KTypeLeftChosenOnACacheWithNoneOfItGoesBackToTerrestrial() async throws {
        let (_, _, model) = try await connectedHome()
        model.broadcasting = "bs"
        await model.reloadFromCache()
        XCTAssertEqual(model.broadcasting, "bs")

        model.broadcasting = "bs4k"
        await model.reloadFromCache()
        XCTAssertEqual(model.broadcasting, "td")
    }

    // MARK: - the station

    /// Every station is -1; a station chosen narrows the list and not the grid, and stays chosen for the list; a
    /// number below nought is every station again.
    func testAStationNarrowsTheListAndNotTheGrid() async throws {
        let (model, guide) = try await home()
        XCTAssertEqual(GuideState.allStations, -1)
        XCTAssertEqual(guide.station, -1)
        XCTAssertFalse(guide.narrowed)

        guide.choose(station: 1032)
        XCTAssertEqual(model.serviceFilter, 1032)
        XCTAssertTrue(guide.narrowed)
        guide.show(.grid)
        XCTAssertFalse(guide.narrowed, "the grid shows every station")
        XCTAssertEqual(guide.station, 1032)
        guide.show(.list)
        XCTAssertTrue(guide.narrowed)

        guide.choose(station: -7)
        XCTAssertNil(model.serviceFilter)
        XCTAssertEqual(guide.station, -1)
        XCTAssertFalse(guide.narrowed)
    }

    // MARK: - the list and the grid

    /// The switch says what a press does from the form on screen, and the form shown is the model's to keep.
    func testTheSwitchSaysWhatAPressDoes() async throws {
        let (model, guide) = try await home()
        XCTAssertFalse(guide.grid)
        XCTAssertEqual(guide.switchLabel, "表形式で表示")
        guide.show(.grid)
        XCTAssertTrue(guide.grid)
        XCTAssertEqual(model.guideMode, .grid)
        XCTAssertEqual(guide.switchLabel, "リスト表示にする")
        guide.show(.grid)
        XCTAssertEqual(guide.switchLabel, "リスト表示にする", "the same form again")
        guide.show(.list)
        XCTAssertEqual(guide.switchLabel, "表形式で表示")
    }
}
