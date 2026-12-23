import Foundation
import Observation
import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// The guide window: what its list follows of the reader's choices, the days at either end, the station chosen, the
/// empty guide's button, a refresh pressed while one is held or one that failed, and the grid: the guide turned to it
/// and kept so, its blocks, the pinned time, the scale and a reservation marked in it.
final class GuideWindowTests: WindowTestCase {
    @MainActor
    func testTheGuideFollowsWhatTheReaderChooses() async throws {
        let guide = await demo().guide()
        let today = await until(guide.read) { $0.shows == .programmes }
        let station = try XCTUnwrap(today.stations.last)

        await guide.chooseStation(station.serviceID)
        let narrowed = await until(guide.read) { $0.station == station.serviceID }
        XCTAssertEqual(narrowed.heading, station.name)
        XCTAssertTrue(narrowed.programmes.allSatisfy { $0.station == station.name })

        await guide.chooseDay(1)
        let tomorrow = await until(guide.read) { $0.day == 1 }
        XCTAssertNotEqual(tomorrow.programmes.first?.id, narrowed.programmes.first?.id)

        await guide.chooseStation(-1)
        await guide.chooseBroadcasting("bs")
        let bs = await until(guide.read) { $0.broadcasting == "bs" && $0.shows == .programmes }
        XCTAssertEqual(bs.heading, "BS")

        await guide.goToNow()
        let back = await until(guide.read) { $0.day == 0 && $0.nowRequests > tomorrow.nowRequests }
        XCTAssertEqual(back.broadcasting, "bs", "going to now keeps the type")
    }

    /// The day's ends, as the arrows beside the day meet them: the first day has none before it and the last none
    /// after it, and a day asked for past either end changes nothing.
    @MainActor
    func testTheFirstDayHasNoneBeforeItAndTheLastNoneAfterIt() async throws {
        let guide = await demo().guide()
        let first = await until(guide.read) { $0.shows == .programmes }
        XCTAssertEqual(first.day, 0)
        XCTAssertFalse(first.canGoBack)
        XCTAssertTrue(first.canGoForward)
        await guide.chooseDay(-1)
        let before = await guide.read()
        XCTAssertEqual(before.day, 0, "a day before the first was chosen")
        XCTAssertEqual(before.programmes.map(\.id), first.programmes.map(\.id))

        let last = Int64(first.days.count - 1)
        await guide.chooseDay(last)
        let end = await until(guide.read) { $0.day == last }
        XCTAssertTrue(end.canGoBack)
        XCTAssertFalse(end.canGoForward)
        await guide.chooseDay(last + 1)
        let after = await guide.read()
        XCTAssertEqual(after.day, last, "a day after the last was chosen")
        XCTAssertEqual(after.programmes.map(\.id), end.programmes.map(\.id))
    }

    /// A station chosen narrows the list to it and leaves the grid showing every station, the choice kept for the
    /// list.
    @MainActor
    func testAStationChosenNarrowsTheListAndNotTheGrid() async throws {
        let guide = await demo().guide()
        let every = await until(guide.read) { $0.shows == .programmes }
        XCTAssertEqual(every.station, -1)
        let station = try XCTUnwrap(every.stations.last)
        await guide.chooseStation(station.serviceID)
        let list = await until(guide.read) { $0.station == station.serviceID }
        XCTAssertEqual(list.heading, station.name)
        XCTAssertFalse(list.programmes.isEmpty)
        XCTAssertTrue(list.programmes.allSatisfy { $0.serviceID == station.serviceID })
        XCTAssertLessThan(list.programmes.count, every.programmes.count)

        await guide.showAs(grid: true)
        let grid = await until(guide.read) { $0.grid && !$0.layout.columns.isEmpty }
        XCTAssertEqual(grid.station, station.serviceID, "the choice was not kept for the list")
        XCTAssertEqual(grid.heading, "地デジ")
        XCTAssertTrue(grid.layout.columns.contains { $0.serviceID != station.serviceID })
    }

    /// What an empty guide offers, in the codes Kotlin goes by: nothing on a day of the demo's with nothing, the way
    /// back to every station with the list narrowed to one with nothing that day, and the way to the stations shown
    /// with every station of the type hidden.
    @MainActor
    func testAnEmptyGuideOffersTheModelsButton() async throws {
        let app = await demo()
        let guide = app.guide()
        let shown = await until(guide.read) { $0.shows == .programmes }
        XCTAssertNil(shown.offers)

        await guide.chooseDay(7)
        let nothing = await until(guide.read) { $0.day == 7 && $0.shows == .empty }
        XCTAssertNil(nothing.offers, "a day of the demo's with nothing offered a button")
        await guide.chooseDay(0)
        _ = await until(guide.read) { $0.day == 0 && $0.shows == .programmes }

        let station = try XCTUnwrap(shown.stations.last).serviceID
        app.model.programs.removeAll { $0.serviceID == Int(station) }
        await guide.chooseStation(station)
        let narrowed = await until(guide.read) { $0.station == station && $0.shows == .empty }
        XCTAssertEqual(narrowed.offers, .everyStation)
        await guide.chooseStation(-1)

        let every = try await app.model.channelsToArrange(broadcasting: "td").map(\.serviceID)
        try await app.model.setChannelPreferences(broadcasting: "td", hidden: every)
        let hidden = await until(guide.read) { $0.station == -1 && $0.shows == .empty }
        XCTAssertEqual(hidden.offers, .arrange)
    }

    /// 番組表を更新 pressed while it is held starts nothing, on the guide's tab as in the settings: what Compose shows
    /// comes a turn after the model, and the model's own hold is what the window goes by. With nothing saved, it is
    /// held for want of a recorder.
    @MainActor
    func testARefreshPressedWhileItIsHeldStartsNothing() async throws {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path,
                                    version: "0.1 (1)")
        await app.start()
        let guide = app.guide()
        let shown = await guide.read()
        XCTAssertFalse(shown.canRefresh, "set up wrong: 番組表を更新 was live with no recorder")
        await guide.refreshByHand()
        let fromTheGuide = await guide.read()
        XCTAssertNil(fromTheGuide.asked, "a press while it was held said: \(fromTheGuide.asked?.message ?? "")")

        let settings = await app.settings()
        let held = await settings.read().refreshHeld
        XCTAssertTrue(held, "set up wrong: 番組表を更新 was live with no recorder")
        await settings.refreshGuide()
        let fromTheSettings = await settings.read()
        XCTAssertNil(fromTheSettings.asked, "a press while it was held said: \(fromTheSettings.asked?.message ?? "")")
    }

    /// What a refresh that failed had to say is the report of the screen it was pressed on, in the model's words, until
    /// it is closed: the guide's tab's and the settings' each their own. The television gives the guide here, with no
    /// television to ask its helper through; the helper's transport is the invented recorder, so that nothing could
    /// reach the network either way.
    @MainActor
    func testARefreshThatFailedIsTheReportOfTheScreenItWasPressedOn() async throws {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path,
                                    version: "0.1 (1)")
        app.model.tvHelper = TVHelperGuide(client: TVHelperClient(host: "192.0.2.30", transport: DemoRecorder(),
                                                                  tokens: MemoryTVHelperToken("token")))
        await app.start()
        let guide = app.guide()
        let settings = await app.settings()
        // The fetch of what is behind that the start makes, which has no television to ask through either.
        _ = await until(settings.read) { !$0.helperProblem.isEmpty && !$0.refreshHeld }
        let live = await guide.read()
        XCTAssertTrue(live.canRefresh, "set up wrong: 番組表を更新 was held")
        XCTAssertNil(live.asked, "the start's fetch put up a report")

        await guide.refreshByHand()
        let failed = await guide.read()
        XCTAssertNotNil(failed.asked, "a refresh that failed put up no report")
        XCTAssertEqual(failed.asked?.title, "番組表を取得できませんでした")
        XCTAssertEqual(failed.asked?.message, "テレビに接続していません。テレビの電源とネットワーク接続を確かめてください。")
        XCTAssertEqual(failed.asked?.action, "")
        XCTAssertEqual(failed.asked?.closing, "OK")
        let besideIt = await settings.read()
        XCTAssertNil(besideIt.asked, "the guide's tab's report was put up in the settings")
        await guide.refreshFailureClosed()
        let closed = await guide.read()
        XCTAssertNil(closed.asked, "the report stayed up once closed")

        await settings.refreshGuide()
        let inTheSettings = await settings.read()
        XCTAssertNotNil(inTheSettings.asked, "a refresh that failed put up no report")
        XCTAssertEqual(inTheSettings.asked?.title, "番組表を取得できませんでした")
        XCTAssertEqual(inTheSettings.asked?.message,
                       "テレビに接続していません。テレビの電源とネットワーク接続を確かめてください。")
        XCTAssertEqual(inTheSettings.asked?.closing, "OK")
        await settings.refreshFailureClosed()
        let closedThere = await settings.read()
        XCTAssertNil(closedThere.asked, "the report stayed up once closed")
    }

    /// The guide turned to the grid, as the iOS screen turns it: kept under the iOS key, so that another model on the
    /// same files opens on it; the type in the heading whatever the list is narrowed to; every station's programmes
    /// in columns of the stations that have any, in the reader's order, and none in the list's place.
    @MainActor
    func testTheGuideTurnsToTheGridAndIsKeptSo() async throws {
        let app = await demo()
        let guide = app.guide()
        let list = await until(guide.read) { $0.shows == .programmes }
        XCTAssertFalse(list.grid, "the list, until the reader turns it")
        XCTAssertEqual(list.modeLabel, GuideWords.modeLabel(grid: false))
        XCTAssertTrue(list.layout.columns.isEmpty)
        let station = try XCTUnwrap(list.stations.last)
        await guide.chooseStation(station.serviceID)
        _ = await until(guide.read) { $0.heading == station.name }

        await guide.showAs(grid: true)
        let shown = await until(guide.read) { $0.grid && !$0.layout.columns.isEmpty }
        XCTAssertEqual(shown.shows, .programmes)
        XCTAssertEqual(shown.modeLabel, GuideWords.modeLabel(grid: true))
        XCTAssertEqual(shown.heading, app.model.guideHeading(grid: true))
        XCTAssertEqual(shown.heading, "地デジ", "the grid shows every station")
        XCTAssertTrue(shown.programmes.isEmpty, "the list's rows are not made for the grid")
        let day = GuideGridDay(channels: app.model.channels, programs: app.model.programs, day: app.model.day)
        XCTAssertGreaterThan(day.columns.count, 1)
        XCTAssertEqual(shown.layout.columns.map(\.serviceID), day.columns.map { Int64($0.channel.serviceID) })
        XCTAssertEqual(shown.layout.columns.map(\.name), day.columns.map(\.channel.name))
        XCTAssertEqual(shown.layout.columns.flatMap { $0.blocks.map(\.row.id) },
                       day.columns.flatMap { $0.programs.map(\.id) })
        XCTAssertEqual(WrittenDefaults.android(files: folder.path).string(forKey: DefaultsKey.guideMode), "grid")

        let again = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path,
                                      version: "0.1 (1)")
        let kept = await again.guide().read()
        XCTAssertTrue(kept.grid, "kept for the next start")
        await guide.showAs(grid: false)
        let back = await until(guide.read) { !$0.grid }
        XCTAssertEqual(back.heading, station.name, "the list is still narrowed")
        XCTAssertFalse(back.programmes.isEmpty)
        XCTAssertEqual(WrittenDefaults.android(files: folder.path).string(forKey: DefaultsKey.guideMode), "list")
        let later = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path,
                                      version: "0.1 (1)")
        let listed = await later.guide().read()
        XCTAssertFalse(listed.grid, "the list kept for the next start in place of the grid")
    }

    /// Every block where the model's day puts it, in minutes, with the model's accent, mark, words and clock; the
    /// day's own numbers as the model has them; and on another day, no line at now and the top to open at.
    @MainActor
    func testTheGridsBlocksAreWhereTheModelPutsThem() async throws {
        let app = await demo()
        let guide = app.guide()
        await guide.showAs(grid: true)
        let shown = await until(guide.read) { $0.grid && !$0.layout.columns.isEmpty }
        let model = app.model
        let day = GuideGridDay(channels: model.channels, programs: model.programs, day: model.day)
        let layout = shown.layout
        XCTAssertEqual(layout.key, day.key)
        XCTAssertEqual(layout.minutes, GuideGridDay.minutes)
        XCTAssertEqual(layout.leadIn, GuideGridDay.leadIn)
        XCTAssertEqual(layout.hours, (0..<24).map { "\(GuideGridDay.hourLabel($0))" })
        // The clock the screen was made at, which turns over each minute: within a minute of now.
        let minute = try XCTUnwrap(day.nowMinute(at: Date()))
        XCTAssertEqual(layout.now, minute, accuracy: 1.1, "the minute it is")
        let at = day.dayStart.addingTimeInterval(layout.now * 60)
        XCTAssertEqual(layout.opening, day.openingMinute(pinned: "", now: at))

        let programs = Dictionary(uniqueKeysWithValues: model.programs.map { ($0.id, $0) })
        var onAir = 0
        for block in layout.columns.flatMap(\.blocks) {
            let program = try XCTUnwrap(programs[block.row.id])
            XCTAssertEqual(block.top, day.top(of: program))
            XCTAssertEqual(block.length, day.shown(of: program))
            let accent = try XCTUnwrap(GuideGenre.accent(level1: program.genre?.level1),
                                       "the demo's programmes all have a genre")
            let rgb = [accent.red, accent.green, accent.blue].map { Int64(($0 * 255).rounded()) }
            XCTAssertEqual(block.accent, rgb[0] << 16 | rgb[1] << 8 | rgb[2])
            let mark = GuideMark(reservation: model.reservation(for: program), pending: model.pending(for: program))
            XCTAssertEqual(block.row.mark, mark?.word ?? "")
            XCTAssertEqual(block.held, model.reservation(for: program) != nil)
            XCTAssertEqual(block.waiting, model.pending(for: program) != nil)
            XCTAssertEqual(block.onAir, program.isOnAir(at: at))
            XCTAssertEqual(block.ended, program.hasEnded(at: at))
            XCTAssertEqual(block.elapsed, program.elapsed(at: at), accuracy: 1e-6)
            XCTAssertEqual(block.spoken, program.spoken(mark: mark, at: at))
            if block.onAir { onAir += 1 }
        }
        XCTAssertGreaterThan(onAir, 0, "some on air now")

        await guide.chooseDay(1)
        let tomorrow = await until(guide.read) { $0.day == 1 && !$0.layout.columns.isEmpty }
        XCTAssertEqual(tomorrow.layout.now, -1, "no line at now on another day")
        XCTAssertEqual(tomorrow.layout.opening, 0, "another day opens at its top")
        XCTAssertNotEqual(tomorrow.layout.key, layout.key)
        XCTAssertFalse(tomorrow.layout.columns.flatMap(\.blocks).contains { $0.onAir })
    }

    /// A time pinned in the settings before the app starts, as the iOS screenshots pin it, is where the grid opens,
    /// today and on another day alike: half past five is ninety minutes into a day that starts at four.
    @MainActor
    func testThePinnedTimeIsWhereTheGridOpens() async throws {
        // The one object for the settings' file in the process, which the app made on the folder reads too.
        WrittenDefaults.android(files: folder.path).set("05:30", forKey: DefaultsKey.guideOpenAt)
        let app = await demo()
        let guide = app.guide()
        await guide.showAs(grid: true)
        let today = await until(guide.read) { $0.grid && !$0.layout.columns.isEmpty }
        XCTAssertEqual(today.layout.opening, 90)
        await guide.chooseDay(1)
        let tomorrow = await until(guide.read) { $0.day == 1 && !$0.layout.columns.isEmpty }
        XCTAssertEqual(tomorrow.layout.opening, 90)
    }

    /// The scale starts at the model's standard and is kept under the iOS key: a pinch's held to its bounds, a zoom
    /// button's a step of the model's, and neither past the bounds, where the button no longer does anything.
    @MainActor
    func testTheScaleIsKeptHeldToItsBoundsAndSteppedAsTheModelSteps() async throws {
        let app = await demo()
        let guide = app.guide()
        let first = await until(guide.read) { $0.shows == .programmes }
        XCTAssertEqual(first.layout.scale, 3)
        XCTAssertEqual(first.layout.smallest, GuideGridScale.smallest)
        XCTAssertEqual(first.layout.largest, GuideGridScale.largest)
        XCTAssertEqual(first.layout.growLabel, GuideGridScale.growLabel)
        XCTAssertEqual(first.layout.shrinkLabel, GuideGridScale.shrinkLabel)
        XCTAssertTrue(first.layout.canGrow && first.layout.canShrink)

        await guide.zoom(growing: true)
        let grown = await until(guide.read) { $0.layout.scale != 3 }
        XCTAssertEqual(grown.layout.scale, 4.2, accuracy: 1e-9)
        await guide.zoom(growing: false)
        let back = await until(guide.read) { abs($0.layout.scale - 3) < 1e-9 }
        XCTAssertTrue(back.layout.canGrow)

        await guide.keepScale(100)
        let largest = await until(guide.read) { $0.layout.scale == 8 }
        XCTAssertFalse(largest.layout.canGrow)
        XCTAssertTrue(largest.layout.canShrink)
        await guide.zoom(growing: true)
        let still = await guide.read()
        XCTAssertEqual(still.layout.scale, 8, "not past the bound")

        await guide.keepScale(4.2)
        _ = await until(guide.read) { $0.layout.scale == 4.2 }
        XCTAssertEqual(WrittenDefaults.android(files: folder.path).double(forKey: DefaultsKey.gridPointsPerMinute), 4.2)
        let again = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path,
                                      version: "0.1 (1)")
        let kept = await again.guide().read()
        XCTAssertEqual(kept.layout.scale, 4.2, "kept for the next start")

        await guide.keepScale(0)
        let smallest = await until(guide.read) { $0.layout.scale == 1.5 }
        XCTAssertFalse(smallest.layout.canShrink)
        XCTAssertTrue(smallest.layout.canGrow)
    }

    /// A reservation made from a block's sheet marks the block with the model's mark and tints it, and the sentence
    /// a screen reader reads says it.
    @MainActor
    func testAReservationMarksItsBlockInTheGrid() async throws {
        let app = await demo()
        let guide = app.guide()
        let row = try await aProgrammeToReserve(guide)
        await guide.showAs(grid: true)
        let shown = await until(guide.read) { $0.grid && $0.day == 1 && !$0.layout.columns.isEmpty }
        let before = try XCTUnwrap(shown.layout.columns.flatMap(\.blocks).first { $0.row.id == row.id })
        XCTAssertFalse(before.held)
        XCTAssertEqual(before.row.mark, "")

        let opening = await guide.open(row.id)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        _ = await until(sheet.read) { $0.offer == .recorder && !$0.reserveHeld }
        await sheet.reserve()
        let asked = await until(sheet.read) { $0.asked != nil }
        await sheet.act(asked.asked?.key ?? "")
        let marked = await until(guide.read) { shown in
            shown.layout.columns.flatMap(\.blocks).contains { $0.row.id == row.id && $0.held }
        }
        let block = try XCTUnwrap(marked.layout.columns.flatMap(\.blocks).first { $0.row.id == row.id })
        XCTAssertEqual(block.row.mark, "予約")
        XCTAssertFalse(block.row.markIsRed)
        XCTAssertTrue(block.spoken.hasSuffix("、予約"), block.spoken)
    }
}
