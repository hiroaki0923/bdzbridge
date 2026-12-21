import Foundation
import Observation
import RecBridgeModel
import RecorderKit
import XCTest
@testable import AndroidBridge

/// The windows over the app's model, against the demo's invented recorder: what the Android screens are handed. Each
/// test makes a model of its own on a folder it throws away, as the model's own tests do; nothing reaches the LAN,
/// since nothing here is given an address but the demo's.
final class AndroidBridgeTests: XCTestCase {
    private var folder: URL!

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
    private func demo() async -> RecBridgeApp {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)",
                                    scanProbeTimeout: 60)
        await app.start()
        await app.devices().enterDemo()
        return app
    }

    /// Waits for what a window shows to come to `done`, reading it as the screen does.
    @MainActor
    private func until<Shown>(_ read: () async -> Shown, tries: Int = 200, _ done: (Shown) -> Bool,
                              file: StaticString = #filePath, line: UInt = #line) async -> Shown {
        for _ in 0..<tries {
            let shown = await read()
            if done(shown) { return shown }
            try? await Task.sleep(for: .milliseconds(25))
        }
        let shown = await read()
        XCTAssertTrue(done(shown), "never came to it", file: file, line: line)
        return shown
    }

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
        XCTAssertEqual(guide.noRecorder.search.label, "レコーダーを探す")
        XCTAssertEqual(guide.noRecorder.reconnect.label, "再接続")
    }

    @MainActor
    func testTheDemosGuideIsWordedAsTheIOSListWordsIt() async throws {
        let guide = await demo().guide()
        let shown = await until(guide.read) { $0.shows == .programmes }
        XCTAssertTrue(shown.demo)
        XCTAssertEqual(shown.broadcasting, "td")
        XCTAssertEqual(shown.heading, "地デジ")
        XCTAssertEqual(shown.station, -1, "every station")
        XCTAssertFalse(shown.stations.isEmpty)
        XCTAssertTrue(shown.broadcastings.contains { $0.code == "bs" && $0.label == Codes.broadcastingLabel["bs"] })
        XCTAssertEqual(shown.days.count, GuideStore.broadcastDays().count)
        XCTAssertEqual(shown.day, 0)
        XCTAssertTrue(shown.programmes.allSatisfy { $0.time.count == 5 && $0.length.hasSuffix("分") })
        XCTAssertGreaterThan(Set(shown.programmes.map(\.station)).count, 1, "every station's programmes")
        let now = Int64(Date().timeIntervalSince1970)
        XCTAssertGreaterThan(shown.programmes.filter { $0.starts <= now && now < $0.ends }.count, 0, "some on air now")

        let first = try XCTUnwrap(shown.programmes.first)
        let opening = await guide.open(first.id)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        let opened = await sheet.read()
        XCTAssertEqual(opened.title, first.title)
        XCTAssertEqual(opened.station, first.station)
        XCTAssertTrue(opened.starts.hasSuffix(first.time), "the sheet says the day and the time: \(opened.starts)")
        let nothing = await guide.open("none")
        XCTAssertNil(nothing)
    }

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
    func testTheSearchFindsProgrammesReservationsAndRecordings() async throws {
        let app = await demo()
        let today = await until(app.guide().read) { $0.shows == .programmes }
        let search = await app.search()
        let blank = await search.read()
        XCTAssertEqual(blank.shows, .scopeExplained, "the scopes are on the screen from the start")
        XCTAssertEqual(blank.said.title, "番組表を検索")
        XCTAssertEqual(blank.scopes.map(\.label), ["番組表", "予約", "録画"])
        // The code a chip hands back is its scope's raw value, which the screen marks the chosen one by.
        XCTAssertEqual(blank.scopes.map(\.code), [SearchScope.guide, .reservations, .recordings].map(\.rawValue))
        XCTAssertEqual(blank.scope, .guide)
        XCTAssertEqual(blank.prompt, "番組名・出演者・番組内容")

        // A programme still to come, looked for by its own title.
        let coming = try XCTUnwrap(today.programmes.last)
        await search.shown(true)
        await search.type(coming.title)
        let found = await until(search.read) { $0.shows == .results }
        XCTAssertTrue(found.countLine.hasPrefix("番組表 "), found.countLine)
        XCTAssertTrue(found.programmes.contains { $0.row.title == coming.title })
        XCTAssertTrue(found.programmes.allSatisfy { $0.day.contains("(") }, "each says its day")
        XCTAssertTrue(found.reservations.isEmpty && found.recordings.isEmpty, "only the scope's rows")
        let hit = try XCTUnwrap(found.programmes.first)
        let opening = await search.openProgramme(hit.row.id)
        let sheet = try XCTUnwrap(opening)
        let opened = await sheet.read()
        XCTAssertEqual(opened.title, hit.row.title)
        XCTAssertEqual(opened.starts, hit.row.dated, "the row says what the sheet says, so nothing swaps")
        XCTAssertTrue(hit.row.dated.contains("("), "a day, not the time alone")
        await sheet.closed()

        // The recordings: read as the scope is turned to, and narrowed by the words in the box.
        await search.type("")
        await search.chooseScope("recordings")
        let explained = await until(search.read) { $0.scope == .recordings }
        XCTAssertEqual(explained.shows, .scopeExplained)
        XCTAssertEqual(explained.said.title, "録画を検索")
        let titles = await until(await app.recordings().read) { !$0.rows.isEmpty }
        let recording = try XCTUnwrap(titles.rows.first)
        await search.type(recording.title)
        let recorded = await until(search.read) { $0.shows == .results && !$0.recordings.isEmpty }
        XCTAssertTrue(recorded.recordings.contains { $0.id == recording.id })
        XCTAssertEqual(recorded.countLine, "録画 \(recorded.recordings.count) 件", "the rows are the ones counted")
        XCTAssertLessThan(recorded.recordings.count, titles.rows.count, "the words narrowed nothing")
        let openingTitle = await search.openRecording(recording.id)
        let titleSheet = try XCTUnwrap(openingTitle)
        await titleSheet.closed()

        // The reservations the same way.
        await search.type("")
        await search.chooseScope("reservations")
        let listed = await until(await app.reservations().read) { !$0.sections.isEmpty }
        let reservation = try XCTUnwrap(listed.sections.first?.rows.first)
        await search.type(reservation.title)
        let reserved = await until(search.read) { $0.shows == .results && !$0.reservations.isEmpty }
        let foundReservation = try XCTUnwrap(reserved.reservations.first { $0.id == reservation.id })
        XCTAssertEqual(reserved.countLine, "予約 \(reserved.reservations.count) 件", "the rows are the ones counted")
        XCTAssertLessThan(reserved.reservations.count, listed.sections.flatMap(\.rows).count, "the words narrowed nothing")
        XCTAssertTrue(foundReservation.time.contains("(") && foundReservation.time.hasSuffix(reservation.time),
                      "found away from the days' headings, it says its day: \(foundReservation.time)")
        let openingReservation = await search.openReservation(reservation.id)
        let reservationSheet = try XCTUnwrap(openingReservation)
        await reservationSheet.closed()

        // Words nothing has.
        await search.type("どこにもない言葉")
        let nothing = await until(search.read) { $0.shows == .nothingFound }
        XCTAssertTrue(nothing.said.detail.contains("どこにもない言葉"))
        XCTAssertEqual(nothing.countLine, "")

        // With the screen gone the guide is searched no more: the words wait for it to come back.
        await search.chooseScope("guide")
        _ = await until(search.read) { $0.shows == .nothingFound || $0.shows == .waiting }
        await search.shown(false)
        await search.type(coming.title)
        try await Task.sleep(for: .milliseconds(600))
        let away = await search.read()
        XCTAssertEqual(away.shows, .waiting)
        await search.shown(true)
        _ = await until(search.read) { $0.shows == .results }
        await search.shown(false)
    }

    /// The reservations' menu narrows and sorts the list; a row's delete is asked first and goes by the question it
    /// was shown with; a waiting row a device refused is offered to be sent again, and its delete is asked in its own
    /// words. Writes only to the demo's recorder and the demo's queue.
    @MainActor
    func testTheReservationsAreNarrowedSortedAndDeletedAfterAQuestion() async throws {
        let app = await demo()
        _ = await until(app.guide().read) { $0.shows == .programmes }
        let list = await app.reservations()
        await list.load()
        let listed = await until(list.read) { !$0.sections.isEmpty && $0.line.isEmpty }
        XCTAssertEqual(listed.kinds.map(\.label), ["すべて", "通常の予約", "おまかせ"])
        XCTAssertEqual(listed.sorts.map(\.label), ["日時", "ジャンル", "局"])
        XCTAssertEqual(listed.kind, "all")
        XCTAssertEqual(listed.sort, "time")
        XCTAssertFalse(listed.filtering)
        XCTAssertNil(listed.asked)
        XCTAssertEqual(listed.staleKey, "", "the list of a recorder that answers was said to be old")
        let nothingOld = await list.stale()
        XCTAssertEqual(nothingOld, "")

        await list.chooseKind("automatic")
        let automatic = await until(list.read) { $0.kind == "automatic" }
        XCTAssertTrue(automatic.filtering)
        XCTAssertTrue(automatic.subtitle.hasPrefix("おまかせ · "), automatic.subtitle)
        XCTAssertTrue(automatic.sections.flatMap(\.rows).allSatisfy(\.byTheRecorder))
        await list.chooseKind("all")
        await list.chooseSort("channel")
        let byStation = await until(list.read) { $0.sort == "channel" && $0.kind == "all" }
        XCTAssertTrue(byStation.filtering)
        XCTAssertFalse(byStation.sections.contains { $0.title.contains("(") }, "the headings are stations, not days")
        await list.chooseSort("time")

        // Two programmes still to come that nothing is set to record: one reserved, to delete from the list, and
        // one put in the queue as a device had refused it. Of tomorrow's, which has them at any hour: late in a
        // broadcast day today has none left.
        await app.guide().chooseDay(1)
        _ = await until(app.guide().read) { $0.day == 1 && $0.shows == .programmes }
        let free = app.model.programs.filter {
            app.model.reservation(for: $0) == nil && app.model.pending(for: $0) == nil
        }
        let (reserving, queued) = (try XCTUnwrap(free.first), try XCTUnwrap(free.dropFirst().first))
        _ = await app.model.reserve(reserving, on: .recorder, quality: "DR", repeating: "none")
        let reservation = try XCTUnwrap(app.model.reservation(for: reserving))

        await list.delete(reservation.listKey)
        let asking = await until(list.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, "この予約を削除しますか？")
        XCTAssertEqual(asking.asked?.action, "削除する")
        XCTAssertEqual(asking.asked?.destructive, true)
        XCTAssertEqual(asking.asked?.closing, "キャンセル")
        XCTAssertTrue(asking.asked?.message.contains(reserving.title) == true)
        await list.act("another question")
        let still = await list.read()
        XCTAssertEqual(still.asked?.key, asking.asked?.key, "a press for another question answered this one")
        XCTAssertNotNil(app.model.reservation(for: reserving))
        await list.closeAsked(asking.asked?.key ?? "")
        let left = await until(list.read) { $0.asked == nil }
        XCTAssertTrue(left.sections.flatMap(\.rows).contains { $0.id == reservation.listKey }, "キャンセル deleted it")

        await list.delete(reservation.listKey)
        let again = await until(list.read) { $0.asked != nil }
        await list.act(again.asked?.key ?? "")
        let gone = await until(list.read) { shown in
            !shown.sections.flatMap(\.rows).contains { $0.id == reservation.listKey } && shown.line.isEmpty
        }
        XCTAssertNil(gone.asked, "a delete that went through said something: \(gone.asked?.message ?? "")")

        let store = try GuideStore(path: Storage.guidePath(demo: true, in: folder))
        let request = try XCTUnwrap(ReservationRequest(program: queued, quality: "DR", repeating: "none"))
        let refused = PendingReservation(request: request, serviceName: queued.serviceName, problem: "断られた理由")
        try await store.queue(refused)
        await app.model.loadPending()
        let waiting = await until(list.read) { !$0.waiting.isEmpty }
        let row = try XCTUnwrap(waiting.waiting.first)
        XCTAssertEqual(waiting.waitingHeading, ReservationsState.waitingHeading(1))
        XCTAssertEqual(waiting.waitingHeading, "送信待ち 1 件")
        XCTAssertTrue(row.offersSendingAgain)
        XCTAssertFalse(row.held)
        XCTAssertEqual(row.problem, "断られた理由。")
        let kept = try XCTUnwrap(app.model.pending.first { $0.id == row.id })
        XCTAssertEqual(row.details, ReservationsState.waitingDetails(kept, device: app.model.deviceSaid(for: kept),
                                                                     disk: app.model.diskShown(kept)))

        await list.deleteWaiting(row.id)
        let askingOfIt = await until(list.read) { $0.asked != nil }
        XCTAssertEqual(askingOfIt.asked?.title, "送信待ちの予約を削除しますか？")
        XCTAssertTrue(askingOfIt.asked?.message.hasSuffix("この端末から削除し、レコーダーには送りません。") == true,
                      askingOfIt.asked?.message ?? "")
        await list.closeAsked(askingOfIt.asked?.key ?? "")
        _ = await until(list.read) { $0.asked == nil }

        // Sent again, the demo's recorder makes it: the row goes, the guide marks it, and nothing is left to say.
        await list.sendAgain(row.id)
        let sent = await until(list.read) { $0.waiting.isEmpty && $0.line.isEmpty }
        XCTAssertNil(sent.asked, "a row made said something: \(sent.asked?.message ?? "")")
        XCTAssertNotNil(app.model.reservation(for: queued))
    }

    /// The recordings' three views, kept as picked; what a row offers under a swipe; a delete asked first and gone
    /// with its question's own key; and 保護解除 from a protected row. Writes only to the demo's recorder.
    @MainActor
    func testTheRecordingsViewsAndARowsSwipe() async throws {
        let app = await demo()
        let recordings = await app.recordings()
        await recordings.load()
        let listed = await until(recordings.read) { !$0.rows.isEmpty && $0.subtitle == "\($0.rows.count) 件" }
        XCTAssertEqual(listed.modes.map(\.label), ["一覧", "まとめ", "重複"])
        XCTAssertEqual(listed.modes.map(\.code), [RecordingsMode.list, .groups, .dups].map(\.rawValue))
        XCTAssertEqual(listed.mode, .list)
        XCTAssertTrue(listed.groups.isEmpty, "the programmes were worked out with the list on")
        XCTAssertNil(listed.asked)
        XCTAssertTrue(listed.rows.contains { $0.swipe == .delete && !$0.protected })
        let protected = try XCTUnwrap(listed.rows.first { $0.protected && !$0.recording }, "the demo has no protected recording")
        XCTAssertEqual(protected.swipe, .unprotect)
        XCTAssertTrue(listed.rows.filter(\.recording).allSatisfy { $0.swipe == nil },
                      "a recording being recorded offers a swipe")
        // The button's word is the model's for what the row offers, and nothing where it offers nothing.
        XCTAssertTrue(listed.rows.allSatisfy {
            $0.swipeLabel == ($0.swipe == .delete ? AppModel.TitleSwipe.delete.label
                              : $0.swipe == .unprotect ? AppModel.TitleSwipe.unprotect.label : "")
        })
        XCTAssertEqual(protected.swipeLabel, AppModel.TitleSwipe.unprotect.label)
        let partway = try XCTUnwrap(listed.rows.first { $0.resume >= 0 }, "the demo has no recording watched partway")
        XCTAssertTrue((1...99).contains(partway.resume), "\(partway.resume)")
        XCTAssertTrue(listed.rows.filter { $0.watched != partway.watched }.allSatisfy { $0.resume == -1 })

        await recordings.chooseMode("groups")
        let grouped = await until(recordings.read) { $0.mode == .groups }
        XCTAssertTrue(grouped.rows.isEmpty)
        XCTAssertFalse(grouped.groups.isEmpty)
        XCTAssertEqual(grouped.subtitle, "\(grouped.groups.count) 番組")
        XCTAssertTrue(grouped.groups.allSatisfy { $0.count.hasSuffix(" 件") && $0.size.hasSuffix(" GB") && $0.span.contains(" 〜 ") })
        // Kept where the next start of the app reads it.
        let again = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let kept = await again.recordings().read()
        XCTAssertEqual(kept.mode, .groups)
        XCTAssertEqual(WrittenDefaults.android(files: folder.path).string(forKey: DefaultsKey.recordingsMode), "groups")
        // A view the model does not have is no choice at all: the one on stays, and so does what was kept.
        await recordings.chooseMode("everything")
        let still = await recordings.read()
        XCTAssertEqual(still.mode, .groups)
        XCTAssertEqual(WrittenDefaults.android(files: folder.path).string(forKey: DefaultsKey.recordingsMode), "groups")
        await recordings.chooseMode("list")
        _ = await until(recordings.read) { $0.mode == .list && !$0.rows.isEmpty }

        let going = try XCTUnwrap(listed.rows.first { $0.swipe == .delete && !$0.held })
        await recordings.delete(going.id)
        let asking = await until(recordings.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, "この録画を削除しますか？")
        XCTAssertTrue(asking.asked?.message.hasPrefix(going.title) == true)
        XCTAssertEqual(asking.asked?.action, "削除する")
        XCTAssertFalse(asking.actionHeld)
        await recordings.act("another question")
        await recordings.closeAsked(asking.asked?.key ?? "")
        let left = await until(recordings.read) { $0.asked == nil }
        XCTAssertTrue(left.rows.contains { $0.id == going.id }, "キャンセル deleted it")
        await recordings.delete(going.id)
        let asked = await until(recordings.read) { $0.asked != nil }
        await recordings.act(asked.asked?.key ?? "")
        let gone = await until(recordings.read) { shown in
            !shown.rows.contains { $0.id == going.id } && shown.subtitle == "\(shown.rows.count) 件"
        }
        XCTAssertNil(gone.asked, "a delete that went through said something: \(gone.asked?.message ?? "")")

        // 保護解除 on a row that offers the delete does nothing; on the protected one it takes the protection off.
        await recordings.unprotect(try XCTUnwrap(gone.rows.first { $0.swipe == .delete }).id)
        await recordings.unprotect(protected.id)
        let unprotected = await until(recordings.read) { shown in shown.rows.contains { $0.id == protected.id && !$0.protected } }
        XCTAssertEqual(unprotected.rows.first { $0.id == protected.id }?.swipe, .delete)
    }

    /// A programme's page: the selection, a run over what is ticked with the job's bar following it, a row's own
    /// delete, and the bulk delete asked first. Writes only to the demo's recorder.
    @MainActor
    func testAProgrammesPageSelectsAndRunsOverItsRecordings() async throws {
        let app = await demo()
        let recordings = await app.recordings()
        await recordings.load()
        _ = await until(recordings.read) { !$0.rows.isEmpty && $0.subtitle == "\($0.rows.count) 件" }
        let programme = try XCTUnwrap(app.model.titleGroups.max { $0.count < $1.count })
        XCTAssertGreaterThan(programme.count, 2, "the demo has no programme with three recordings")
        let opening = await recordings.openGroup(programme.id)
        let page = try XCTUnwrap(opening)
        let nothing = await recordings.openGroup("none")
        XCTAssertNil(nothing)
        let job = app.job()
        let idle = await job.read()
        XCTAssertFalse(idle.hasJob)

        let first = await page.read()
        XCTAssertEqual(first.name, programme.name)
        XCTAssertEqual(first.rows.count, programme.count)
        XCTAssertFalse(first.selecting)
        XCTAssertEqual(first.selectLabel, "選択")
        XCTAssertFalse(first.offersActions)
        XCTAssertFalse(first.done)

        // Picking: a row ticked, then every row a delete would take.
        await page.toggle(first.rows[0].row.id)
        let notPicking = await page.read()
        XCTAssertFalse(notPicking.rows[0].selected, "a row was ticked with the selection off")
        await page.toggleSelecting()
        await page.toggle(first.rows[0].row.id)
        let ticked = await until(page.read) { $0.rows[0].selected }
        XCTAssertEqual(ticked.selectLabel, "完了")
        XCTAssertEqual(ticked.count, "1 件")
        XCTAssertTrue(ticked.offersActions)
        XCTAssertTrue(ticked.deleteLabel.hasPrefix("選択した 1 件を削除（"), ticked.deleteLabel)
        XCTAssertTrue(ticked.rows.allSatisfy { $0.row.swipe == nil }, "a row offers its swipe while picking")
        await page.selectWhatCanBeDeleted()
        let all = await until(page.read) { $0.rows.filter(\.selected).count > 1 }
        XCTAssertEqual(Set(all.rows.filter(\.selected).map(\.row.id)), Set(all.rows.filter(\.wouldBeDeleted).map(\.row.id)))
        await page.selectNothing()
        _ = await until(page.read) { !$0.offersActions }

        // 保護する over one row: the run begins, the selection ends, and the bar says what it came to.
        let unprotected = try XCTUnwrap(first.rows.first { !$0.row.protected && !$0.row.recording })
        await page.toggle(unprotected.row.id)
        _ = await until(page.read) { $0.offersActions && !$0.actionsHeld }
        await page.protect(true)
        let ended = await until(job.read) { $0.hasJob && $0.finished }
        XCTAssertFalse(ended.line.isEmpty)
        XCTAssertEqual(ended.note, "")
        let after = await until(page.read) { shown in shown.rows.contains { $0.row.id == unprotected.row.id && $0.row.protected } }
        XCTAssertFalse(after.selecting, "the run began and the selection stayed")
        await job.clear()
        _ = await until(job.read) { !$0.hasJob }

        // A row's own delete from its swipe, asked first.
        let going = try XCTUnwrap(after.rows.first { $0.row.swipe == .delete })
        _ = await until(page.read) { shown in shown.rows.contains { $0.row.id == going.row.id && !$0.row.held } }
        await page.delete(going.row.id)
        let one = await until(page.read) { $0.asked != nil }
        XCTAssertEqual(one.asked?.title, "この録画を削除しますか？")
        await page.act(one.asked?.key ?? "")
        let fewer = await until(page.read) { shown in
            !shown.rows.contains { $0.row.id == going.row.id } && !shown.requestOut
        }
        XCTAssertNil(fewer.asked, "a delete that went through said something: \(fewer.asked?.message ?? "")")

        // The bulk delete of one ticked row: asked with how many, and the run takes it.
        let last = try XCTUnwrap(fewer.rows.first { $0.wouldBeDeleted })
        await page.toggleSelecting()
        await page.toggle(last.row.id)
        _ = await until(page.read) { $0.offersActions && !$0.actionsHeld }
        await page.deleteChosen()
        let bulk = await until(page.read) { $0.asked != nil }
        XCTAssertEqual(bulk.asked?.title, "選択した 1 件を削除しますか？")
        XCTAssertEqual(bulk.asked?.action, "1 件を削除する")
        XCTAssertEqual(bulk.asked?.destructive, true)
        await page.act(bulk.asked?.key ?? "")
        _ = await until(job.read) { $0.hasJob && $0.finished }
        let least = await until(page.read) { shown in !shown.rows.contains { $0.row.id == last.row.id } }
        XCTAssertFalse(least.selecting)
        await job.clear()
        await page.closed()
    }

    /// The duplicates: the scan offered, the set it finds with the copy to go ticked, a tick taken off and put back,
    /// and the delete of what is ticked asked first. Writes only to the demo's recorder.
    @MainActor
    func testTheDuplicatesAreScannedTickedAndDeleted() async throws {
        let app = await demo()
        let recordings = await app.recordings()
        await recordings.load()
        _ = await until(recordings.read) { !$0.rows.isEmpty && $0.subtitle == "\($0.rows.count) 件" }
        let duplicates = await app.duplicates()
        let before = await until(duplicates.read) { !$0.scanHeld }
        XCTAssertFalse(before.hasSets)
        XCTAssertEqual(before.prompt.title, "重複した録画を探す")
        XCTAssertEqual(before.scanLabel, "検出を開始")
        XCTAssertNil(before.asked)

        await duplicates.scan()
        let found = await until(duplicates.read, tries: 800) { $0.hasSets && !$0.scanAgainHeld }
        let set = try XCTUnwrap(found.sets.first)
        XCTAssertTrue(set.details.hasPrefix("\(set.copies.count) 本 · "), set.details)
        XCTAssertTrue(set.copies.contains { $0.keeping && $0.mark == "残す" }, "no copy of the set is kept")
        let going = try XCTUnwrap(set.copies.first { !$0.keeping }, "the scan ticked no copy")
        XCTAssertEqual(going.mark, "削除")
        XCTAssertTrue(going.deletable && !going.tickHeld)
        XCTAssertTrue(going.tickLabel.hasSuffix("の録画を削除する対象に選ぶ"))
        XCTAssertTrue(found.deleteLabel.hasPrefix("選択した "), found.deleteLabel)
        await app.job().clear()

        await duplicates.toggle(going.id)
        let unticked = await until(duplicates.read) { shown in shown.sets.first?.copies.first { $0.id == going.id }?.keeping == true }
        XCTAssertEqual(unticked.sets.first?.copies.first { $0.id == going.id }?.mark, "残す")
        await duplicates.toggle(going.id)
        _ = await until(duplicates.read) { shown in shown.sets.first?.copies.first { $0.id == going.id }?.keeping == false }

        let opening = await duplicates.open(going.id)
        let sheet = try XCTUnwrap(opening)
        await sheet.closed()

        await duplicates.delete()
        let asking = await until(duplicates.read) { $0.asked != nil }
        XCTAssertTrue(asking.asked?.title.hasPrefix("重複した ") == true, asking.asked?.title ?? "")
        XCTAssertTrue(asking.asked?.action.hasSuffix(" 件を削除する") == true, asking.asked?.action ?? "")
        XCTAssertEqual(asking.asked?.closing, "キャンセル")
        XCTAssertEqual(asking.asked?.destructive, true, "the delete was not drawn as one")
        XCTAssertFalse(asking.actionHeld, "the delete was held with the recorder at rest")
        await duplicates.act("another question")
        let still = await duplicates.read()
        XCTAssertNotNil(still.asked)
        await duplicates.act(asking.asked?.key ?? "")
        _ = await until(app.job().read, tries: 800) { $0.hasJob && $0.finished }
        let after = await until(recordings.read) { shown in !shown.rows.contains { $0.id.hasSuffix(going.id) } }
        XCTAssertFalse(after.rows.isEmpty)
        let closed = await duplicates.read()
        XCTAssertNil(closed.asked)
    }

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
        XCTAssertEqual(listed.title, "おまかせ・まる録")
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
        XCTAssertEqual(blank.genres.first?.label, "指定しない")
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
        XCTAssertEqual(narrowed.subGenres.first?.label, "すべて")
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

    /// The address field as the iOS tutorial's: what is typed is said back, a keystroke typed over a value the model
    /// has replaced is dropped, and a window that has closed starts clean, with the field following the model.
    @MainActor
    func testTheTutorialsAddressFieldIsSaidAsTheIOSFieldSaysIt() async throws {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let devices = await app.devices()
        let first = await devices.read()
        XCTAssertTrue(first.welcomes)
        XCTAssertEqual(first.closeLabel, "あとで設定")
        XCTAssertFalse(first.typing)
        XCTAssertTrue(first.connectHeld, "an empty address could be connected to")

        await devices.showAddress()
        await devices.typeHost("レコーダー", seen: first.hostSet)
        let wrong = await devices.read()
        XCTAssertTrue(wrong.typing)
        XCTAssertEqual(wrong.typedHost, "レコーダー")
        XCTAssertTrue(wrong.addressWarning)
        XCTAssertTrue(wrong.connectHeld)

        await devices.typeHost("192.0.2.10:64220", seen: first.hostSet)
        let port = await devices.read()
        XCTAssertFalse(port.connectHeld)
        XCTAssertFalse(port.addressWarning)
        XCTAssertTrue(port.addressNote.contains(":64220"))

        await devices.typeHost("１９２．０．２．１０", seen: first.hostSet)
        let wide = await devices.read()
        XCTAssertFalse(wide.connectHeld, "full-width digits are taken")

        // The window closes: the next opening starts clean, and a keystroke typed before it is dropped.
        await devices.closed()
        let clean = await devices.read()
        XCTAssertEqual(clean.typedHost, "")
        XCTAssertFalse(clean.typing)
        XCTAssertNotEqual(clean.hostSet, first.hostSet, "the screen was not told to take the model's text")
        await devices.typeHost("192.0.2.20", seen: first.hostSet)
        let dropped = await devices.read()
        XCTAssertEqual(dropped.typedHost, "", "a keystroke typed over a replaced value was kept")
    }

    /// The chooser in the demo: the search finds the demo's recorder, the televisions wait while it is chosen, the
    /// screen is done once it has answered, and closing it starts the next opening clean.
    @MainActor
    func testARecorderChosenOnTheTutorialClosesItByItself() async throws {
        let app = await demo()
        let devices = await app.devices()
        await devices.search()
        let found = await until(devices.read, tries: 800) { !$0.recorders.isEmpty && !$0.searching }
        XCTAssertEqual(found.recorders.first?.host, DemoRecorder.host)
        XCTAssertFalse(found.done)
        XCTAssertFalse(found.choosing)
        XCTAssertEqual(found.permissionNotice, "")

        await devices.choose(DemoRecorder.host)
        let chosen = await until(devices.read) { $0.done }
        XCTAssertTrue(chosen.done)
        await devices.closed()
        let after = await devices.read()
        XCTAssertFalse(after.done)
        XCTAssertFalse(after.choosing)
        XCTAssertEqual(after.closeLabel, "閉じる")
    }
}

// MARK: - the sheets

extension AndroidBridgeTests {
    /// A programme that begins more than an hour from now and is not reserved: one the sheet offers to reserve.
    @MainActor
    private func aProgrammeToReserve(_ guide: GuideWindow) async throws -> GuideRow {
        // Of tomorrow's, which has programmes ahead at any hour: late in a broadcast day today has none left. More
        // than an hour ahead, since tomorrow's first begin at four, in moments just before then.
        await guide.chooseDay(1)
        let shown = await until(guide.read) { $0.day == 1 && $0.shows == .programmes }
        let later = seconds(Date().addingTimeInterval(3600))
        return try XCTUnwrap(shown.programmes.first { $0.mark.isEmpty && $0.starts > later })
    }

    /// The words the sheets say alike, as Kotlin keeps them, are the model's (`SheetWords`).
    @MainActor
    func testTheSheetsWordsAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.sheetWords()
        XCTAssertEqual([words.station, words.starts, words.length, words.genre, words.quality, words.repeating,
                        words.disk, words.summaryHeading, words.detailsHeading, words.recordingLine,
                        words.deleteReservationLabel],
                       [SheetWords.station, SheetWords.starts, SheetWords.length, SheetWords.genre, SheetWords.quality,
                        SheetWords.repeating, SheetWords.disk, SheetWords.summaryHeading, SheetWords.detailsHeading,
                        SheetWords.recordingLine, SheetWords.deleteReservationLabel])
        XCTAssertEqual([words.okLabel, words.cancelLabel], [SheetWords.okLabel, SheetWords.cancelLabel])
    }

    /// The guide's and the stations' screen's words that never change, as Kotlin keeps them, are the model's
    /// (`GuideWords`, `ChannelsState`).
    @MainActor
    func testTheGuidesWordsAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.guideWords()
        XCTAssertEqual([words.nowLabel, words.previousDayLabel, words.nextDayLabel, words.allStationsLabel,
                        words.showAllStationsLabel, words.onAirLabel, words.detailsPrefix, words.channelsLabel],
                       [GuideWords.nowLabel, GuideWords.previousDayLabel, GuideWords.nextDayLabel,
                        GuideWords.allStationsLabel, GuideWords.showAllStationsLabel, GuideWords.onAirLabel,
                        GuideWords.detailsPrefix, GuideWords.channelsLabel])
        XCTAssertEqual(words.channelsTitle, ChannelsState.title)
    }

    /// The lists' words that never change, as Kotlin keeps them, are the model's (`ListWords`, `ReservationsState`,
    /// `RecordingsState`).
    @MainActor
    func testTheListsWordsAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.listWords()
        XCTAssertEqual([words.deleteLabel, words.sortHeading, words.recordingMark],
                       [ListWords.deleteLabel, ListWords.sortHeading, ListWords.recordingMark])
        XCTAssertEqual([words.reservationsTitle, words.conditionsLabel, words.menuLabel, words.kindHeading,
                        words.conflictMark, words.recorderMadeMark, words.viewingMark, words.sendAgainLabel],
                       [ReservationsState.title, ReservationsState.conditionsLabel, ReservationsState.menuLabel,
                        ReservationsState.kindHeading, ReservationsState.conflictMark,
                        ReservationsState.recorderMadeMark, ReservationsState.viewingMark,
                        ReservationsState.sendAgainLabel])
        XCTAssertEqual([words.viewMenuLabel, words.destinationHeading, words.genreHeading, words.viewingHeading],
                       [RecordingsState.viewMenuLabel, RecordingsState.destinationHeading,
                        RecordingsState.genreHeading, RecordingsState.viewingHeading])
    }

    /// The words of the job bar, a programme's page and the duplicates that never change, as Kotlin keeps them, are the
    /// model's (`BulkJob`, `GroupSheetState`, `DuplicatesState`).
    @MainActor
    func testTheRecordingsWordsAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.recordingsWords()
        XCTAssertEqual([words.stopLabel, words.closeLabel, words.scanAgainLabel],
                       [BulkJob.stopLabel, BulkJob.closeLabel, DuplicatesState.scanAgainLabel])
        XCTAssertEqual([words.beginSelectingLabel, words.selectWhatCanBeDeletedLabel, words.selectNothingLabel,
                        words.protectLabel, words.unprotectLabel, words.protectAllLabel, words.unprotectAllLabel,
                        words.protectAllMenuLabel],
                       [GroupSheetState.beginSelectingLabel, GroupSheetState.selectWhatCanBeDeletedLabel,
                        GroupSheetState.selectNothingLabel, GroupSheetState.protectLabel,
                        GroupSheetState.unprotectLabel, GroupSheetState.protectAllLabel,
                        GroupSheetState.unprotectAllLabel, GroupSheetState.protectAllMenuLabel])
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
        XCTAssertEqual(refused.asked?.title, "エラー")
        XCTAssertEqual(refused.asked?.message, "USBHDD2 はいま使えません。別の録画先を選んでください。")
        XCTAssertEqual(refused.asked?.action, "")
        XCTAssertEqual(refused.asked?.closing, "OK")
        XCTAssertEqual(refused.disk, "HDD", "the form did not go back to the internal disk")

        await form.failureClosed()
        let closed = await until(form.read) { $0.asked == nil }
        XCTAssertFalse(closed.done)
        XCTAssertEqual(closed.keywords.map(\.text), ["ためしの言葉"], "closing the report changed the form")
    }

    /// The words of the keyword conditions' page and of its form that never change, as Kotlin keeps them, are the
    /// model's, field by field in the same order as the model names them (`RecorderRulesState`,
    /// `RecorderRuleSheetState`), so that a swapped pair fails -- but for a field's placeholder and its heading,
    /// which are one word.
    @MainActor
    func testTheConditionsWordsAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.conditionsWords()
        XCTAssertEqual([words.title, words.addLabel], [RecorderRulesState.title, RecorderRulesState.addLabel])
        XCTAssertEqual([words.title, words.addLabel], ["おまかせ・まる録", "条件を追加"])
        XCTAssertEqual([words.registerLabel, words.keywordHeading, words.keywordPlaceholder, words.addKeywordLabel,
                        words.excludedHeading, words.excludedPlaceholder, words.addExclusionLabel, words.logicLabel,
                        words.narrowingHeading, words.subGenreLabel, words.scopeLabel, words.timeLabel,
                        words.removeRowLabel],
                       [RecorderRuleSheetState.registerLabel, RecorderRuleSheetState.keywordHeading,
                        RecorderRuleSheetState.keywordPlaceholder, RecorderRuleSheetState.addKeywordLabel,
                        RecorderRuleSheetState.excludedHeading, RecorderRuleSheetState.excludedPlaceholder,
                        RecorderRuleSheetState.addExclusionLabel, RecorderRuleSheetState.logicLabel,
                        RecorderRuleSheetState.narrowingHeading, RecorderRuleSheetState.subGenreLabel,
                        RecorderRuleSheetState.scopeLabel, RecorderRuleSheetState.timeLabel,
                        RecorderRuleSheetState.removeRowLabel])
        XCTAssertEqual([words.registerLabel, words.keywordHeading, words.keywordPlaceholder, words.addKeywordLabel,
                        words.excludedHeading, words.excludedPlaceholder, words.addExclusionLabel, words.logicLabel,
                        words.narrowingHeading, words.subGenreLabel, words.scopeLabel, words.timeLabel,
                        words.removeRowLabel],
                       ["レコーダーに登録", "キーワード", "キーワード", "キーワードを追加", "除外ワード", "除外ワード",
                        "除外ワードを追加", "検索方法", "絞り込み", "サブジャンル", "放送", "時間帯", "この行を削除"])
    }

    /// What the recordings' read says of its menu is the model's: the button's name by whether there is a disk to tell
    /// apart, and the first choice of each filter.
    @MainActor
    func testTheRecordingsReadSaysTheMenusInTheModelsWords() async throws {
        let app = await demo()
        let recordings = await app.recordings()
        await recordings.load()
        let shown = await until(recordings.read) { !$0.rows.isEmpty }
        XCTAssertEqual(shown.filterMenuLabel,
                       RecordingsState.filterMenuLabel(hasDestinations: !shown.destinations.isEmpty))
        XCTAssertEqual(shown.genres.first?.label, RecordingsState.allGenresLabel(count: app.model.titlesOnTheShownDisk.count))
        XCTAssertEqual(shown.states.first?.label, ListWords.allLabel)
        if let first = shown.destinations.first { XCTAssertEqual(first.label, ListWords.allLabel) }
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

    /// The tabs' names, as Kotlin keeps them, are the model's (`TabWords`).
    @MainActor
    func testTheTabsNamesAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.tabWords()
        XCTAssertEqual([words.guide, words.search, words.reservations, words.recordings, words.settings],
                       [TabWords.guide, TabWords.search, TabWords.reservations, TabWords.recordings,
                        TabWords.settings])
    }

    /// The settings' words, as Kotlin keeps them, are the model's (`RecorderSettingsState`, `SettingsWords`, 番組表を更新's
    /// on `AppModel`, `Disclaimer.title`).
    @MainActor
    func testTheSettingsWordsAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.settingsWords()
        XCTAssertEqual([words.foundTelevisionsHeading, words.inUseLabel, words.registerFoundLabel,
                        words.connectFoundLabel, words.causesHeading],
                       [SettingsWords.foundTelevisionsHeading, SettingsWords.inUseLabel,
                        SettingsWords.registerFoundLabel, SettingsWords.connectFoundLabel,
                        SettingsWords.causesHeading])
        XCTAssertEqual([words.recorderHeading, words.factsHeading, words.linkHeading, words.reservingHeading,
                        words.recorderFooter, words.standingLabel, words.hostLabel,
                        words.hostPlaceholder, words.macLabel, words.macPlaceholder, words.wirelessMacLabel,
                        words.connectLabel, words.reconnectLabel],
                       [RecorderSettingsState.heading, RecorderSettingsState.factsHeading,
                        RecorderSettingsState.linkHeading, RecorderSettingsState.reservingHeading,
                        RecorderSettingsState.footer,
                        RecorderSettingsState.standingLabel, RecorderSettingsState.hostLabel, RecorderSettingsState.hostPlaceholder,
                        RecorderSettingsState.macLabel, RecorderSettingsState.macPlaceholder,
                        RecorderSettingsState.wirelessMacLabel,
                        RecorderSettingsState.connectLabel, RecorderSettingsState.reconnectLabel])
        XCTAssertEqual([words.title, words.devicesHeading, words.defaultQualityLabel, words.defaultQualityFooter,
                        words.searchLabel, words.foundRecordersHeading, words.guideHeading, words.channelsLabel,
                        words.guideSourceLabel, words.refreshGuideLabel, words.enterDemoLabel,
                        words.leaveDemoLabel, words.appHeading, words.disclaimerLabel, words.versionLabel],
                       [SettingsWords.title, SettingsWords.devicesHeading, SettingsWords.defaultQualityLabel,
                        SettingsWords.defaultQualityFooter, SettingsWords.searchLabel,
                        SettingsWords.foundRecordersHeading, SettingsWords.guideHeading, SettingsWords.channelsLabel,
                        SettingsWords.guideSourceLabel, AppModel.refreshGuideLabel,
                        SettingsWords.enterDemoLabel, SettingsWords.leaveDemoLabel, SettingsWords.appHeading,
                        Disclaimer.title, SettingsWords.versionLabel])
    }

    /// When the overnight run last fetched the guide is said after when the guide was fetched, once the run has
    /// written a time, read from what it wrote as the screen is made.
    @MainActor
    func testTheSettingsSayWhenTheOvernightRunLastFetchedTheGuide() async throws {
        let app = await demo()
        let settings = await app.settings()
        let before = await until(settings.read) { $0.guide.contains { $0.label == "最終更新" } }
        XCTAssertEqual(before.guide.map(\.label), ["地上デジタル", "BS", "CS", "最終更新"])

        WrittenDefaults.android(files: folder.path).set(RecorderTime.format(Date(timeIntervalSince1970: 1_700_000_000)),
                                                        forKey: DefaultsKey.lastBackgroundRefresh)
        let after = await app.settings().read()
        XCTAssertEqual(after.guide.map(\.label), ["地上デジタル", "BS", "CS", "最終更新", "最終自動更新"])
        XCTAssertEqual(after.guide.last?.value, "11/15(水) 07:13")
    }

    /// What the settings say by what the model holds is the model's too: the recorder's facts, its wireless MAC under
    /// the MAC field, the modes offered, the guide's counts and its last refresh, the footers in the demo and out of it,
    /// and how far a search has got, which the tutorial says in the same words.
    @MainActor
    func testTheSettingsSayWhatTheModelHoldsInItsWords() async throws {
        let app = await demo()
        let settings = await app.settings()
        let shown = await until(settings.read) { !$0.facts.isEmpty && !$0.guide.isEmpty }
        let info = try XCTUnwrap(app.model.info)
        XCTAssertEqual(Array(shown.facts.map(\.label).prefix(2)),
                       [RecorderSettingsState.productLabel, RecorderSettingsState.nameLabel])
        let guideRow = shown.facts.first { $0.label == RecorderSettingsState.guideLabel }
        XCTAssertEqual(guideRow?.value, RecorderSettingsState.guideShown(info.epgCapable))
        XCTAssertEqual(shown.facts.map(\.label), RecorderSettingsState(model: app.model).facts.map(\.label))
        XCTAssertEqual(shown.wirelessMac, RecorderSettingsState.noWirelessMac, "the demo's recorder has none")
        XCTAssertEqual(shown.qualities.map(\.label), RecorderDriver.recordsIn.map(SheetWords.qualityLabel))
        XCTAssertEqual(shown.guide.first { $0.label == Codes.broadcastingLabel["td"] }?.value,
                       SettingsWords.countsLine(app.model.counts["td"]))
        XCTAssertTrue(shown.guide.contains { $0.label == SettingsWords.lastRefreshLabel && !$0.value.isEmpty })
        // The demo's types, the 4K one it has no guide of left out, then when the guide was fetched.
        XCTAssertEqual(shown.guide.map(\.label), ["地上デジタル", "BS", "CS", "最終更新"])
        XCTAssertEqual(shown.searchFooter, SettingsWords.searchFooter(inDemo: true))
        XCTAssertEqual(shown.demoFooter, SettingsWords.demoFooter(inDemo: true))
        XCTAssertEqual(shown.guideSourceFooter, "", "a footer of a choice was said with no choice to make")
        XCTAssertEqual(shown.guideSourceAlone, "")
        XCTAssertEqual(shown.helperProblem, "")
        XCTAssertEqual(shown.searchingLine, "")

        // What the helper's last fetch said is a line of its own, as a body says it, and no part of the footer.
        app.model.helperProblem = TVHelperError.transport("").explanation
        let said = await until(settings.read) { !$0.helperProblem.isEmpty }
        XCTAssertEqual(said.helperProblem, "テレビのヘルパーが応答しません。")
        XCTAssertEqual(said.guideSourceFooter, "")
        app.model.helperProblem = nil
        _ = await until(settings.read) { $0.helperProblem.isEmpty }

        let devices = await app.devices()
        app.model.scanning = (done: 3, total: 1024)
        let searching = await until(settings.read) { $0.toSearch == 1024 }
        XCTAssertTrue(searching.searchHeld)
        XCTAssertEqual(searching.searchingLine, SettingsWords.searchingLine((done: 3, total: 1024)))
        let tutorial = await until(devices.read) { $0.toSearch == 1024 }
        XCTAssertEqual(tutorial.searchingLine, SettingsWords.searchingLine((done: 3, total: 1024)))
        XCTAssertEqual(tutorial.tutorial.typeAddressLabel, Tutorial.typeAddressLabel)
        XCTAssertEqual(tutorial.tutorial.introduction,
                       "ソニーのブルーレイディスクレコーダー（BDZ シリーズ）用のアプリです。"
                       + "レコーダーの番組表をこの端末で見て、録画予約や録画した番組の整理ができます。"
                       + "USB ハードディスクに録画できるソニーのテレビにも、録画予約を送れます。"
                       + "テレビにアプリ「RecBridge ヘルパー」を入れると、レコーダーがなくても、テレビの番組表から録画予約ができます。"
                       + "まず、お使いのレコーダーとテレビを追加しましょう。")
        XCTAssertEqual(tutorial.tutorial.step2Title, "この端末をレコーダーやテレビと同じ Wi-Fi につなぐ")
        app.model.scanning = nil

        await settings.leaveDemo()
        let after = await until(settings.read) { !$0.demo }
        XCTAssertEqual(after.searchFooter, SettingsWords.searchFooter(inDemo: false))
        XCTAssertEqual(after.demoFooter, SettingsWords.demoFooter(inDemo: false))
    }

    @MainActor
    func testAProgrammeIsReservedFromItsSheetAndTheGuideMarksIt() async throws {
        let app = await demo()
        let guide = app.guide()
        let row = try await aProgrammeToReserve(guide)
        let opening = await guide.open(row.id)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        let opened = await until(sheet.read) { $0.offer == .recorder && !$0.reserveHeld && !$0.conflictsLine.isEmpty }
        XCTAssertEqual(opened.title, row.title)
        XCTAssertNil(opened.recorders)
        XCTAssertTrue(opened.qualities.contains { $0.code == opened.quality }, "the mode starts at one offered")
        XCTAssertTrue(opened.repeats.contains { $0.code == "none" })
        // In the model's words: its own, the modes and repeats offered, and what the recorder said of the clashes.
        XCTAssertEqual([opened.destinationLabel, opened.reserveHeading, opened.reserveLabel, opened.changeLabel,
                        opened.sendAgainLabel, opened.deleteWaitingLabel],
                       [ProgramSheetState.destination, ProgramSheetState.reserveHeading, ProgramSheetState.reserveLabel,
                        ProgramSheetState.changeLabel, ProgramSheetState.sendAgainLabel,
                        ProgramSheetState.deleteWaitingLabel])
        XCTAssertEqual(opened.qualities.map(\.label), RecorderDriver.recordsIn.map(SheetWords.qualityLabel))
        XCTAssertEqual(opened.repeats.map(\.label), sheet.sheet.repeatOptions.map(SheetWords.repeatLabel))
        XCTAssertEqual(opened.qualityAlone, "", "the recorder's mode is a choice")
        XCTAssertEqual(opened.conflictsLine, sheet.sheet.conflicts.map(ProgramSheetState.conflictsLine))
        XCTAssertEqual(opened.waking, "", "a line at the top with the recorder awake")

        await sheet.reserve()
        let asked = await until(sheet.read) { $0.asked != nil }
        XCTAssertEqual(asked.asked?.title, "この番組を録画予約しますか？")
        XCTAssertEqual(asked.asked?.action, "予約する")
        XCTAssertTrue(asked.asked?.message.contains(row.station) == true)
        await sheet.act(asked.asked?.key ?? "")
        let made = await until(sheet.read) { $0.done || $0.asked != nil }
        XCTAssertTrue(made.done || made.asked?.title.contains("エラー") != true, "made: \(made.asked?.message ?? "")")

        let marked = await until(guide.read) { shown in shown.programmes.contains { $0.id == row.id && $0.mark == "予約" } }
        XCTAssertNotNil(marked.programmes.first { $0.id == row.id })
        let reopening = await guide.open(row.id)
        let again = try XCTUnwrap(reopening)
        defer { Task { await again.closed() } }
        let reserved = await until(again.read) { $0.recorders != nil }
        XCTAssertEqual(reserved.recorders?.offersChanging, true)
        XCTAssertNotEqual(reserved.offer, .recorder, "a programme the recorder holds is not offered again")
        let held = try XCTUnwrap(again.sheet.reservation)
        XCTAssertEqual(reserved.recorders?.quality, ProgramSheetState.qualityName(held))
        XCTAssertEqual(reserved.recorders?.repeating, SheetWords.repeatShown(held))

        // 予約を変更する opens the reservation's own sheet over this one.
        let changing = await again.change("recorder")
        let editing = try XCTUnwrap(changing)
        defer { Task { await editing.closed() } }
        let opened2 = await until(editing.read) { !$0.quality.isEmpty }
        XCTAssertEqual(opened2.title, row.title)
        XCTAssertFalse(opened2.onTelevision)
        let none = await again.change("tv")
        XCTAssertNil(none, "the television holds nothing of it")
    }

    /// A reservation of the demo's whose sheet offers the change, opened: one neither recording nor over, which the
    /// list still shows for a while after it ends. The demo's reservations are at times of the day, so which those are
    /// depends on the hour.
    @MainActor
    private func aReservationToChange(_ list: ReservationsWindow) async throws -> (ReservationRow, ReservationSheetWindow) {
        await list.load()
        let listed = await until(list.read) { !$0.sections.isEmpty }
        for row in listed.sections.flatMap(\.rows) where !row.recording && !row.byTheRecorder {
            let opening = await list.open(row.id)
            let sheet = try XCTUnwrap(opening)
            if await !sheet.read().settled { return (row, sheet) }
            await sheet.closed()
        }
        XCTFail("the demo has no reservation to change")
        throw StillWaiting()
    }

    @MainActor
    func testAReservationIsChangedAndDeletedFromItsSheet() async throws {
        let app = await demo()
        let list = await app.reservations()
        let (row, sheet) = try await aReservationToChange(list)
        defer { Task { await sheet.closed() } }
        let opened = await until(sheet.read) { !$0.quality.isEmpty && !$0.buttonsHeld }
        XCTAssertEqual(opened.title, row.title)
        XCTAssertFalse(opened.changed, "nothing changed yet")
        let other = try XCTUnwrap(opened.qualities.first { $0.code != opened.quality })
        // In the model's words: its own labels, the modes and repeats offered, and the mode and the repeat as values.
        XCTAssertEqual([opened.followsLabel, opened.madeByLabel, opened.sizeLabel],
                       [ReservationSheetState.followsLabel, ReservationSheetState.madeByLabel,
                        ReservationSheetState.sizeLabel])
        XCTAssertEqual(opened.qualities.map(\.label), RecorderDriver.recordsIn.map(SheetWords.qualityLabel))
        XCTAssertEqual(opened.repeats.map(\.label), sheet.sheet.repeatOptions.map(SheetWords.repeatLabel))
        XCTAssertEqual(opened.qualityValue, sheet.sheet.qualityShown)
        XCTAssertEqual(opened.repeatValue, SheetWords.repeatShown(sheet.sheet.reservation))

        await sheet.chooseQuality(other.code)
        let changed = await until(sheet.read) { $0.changed }
        XCTAssertEqual(changed.changeLabel, "変更をレコーダーに送る")
        await sheet.sendTheChange()
        _ = await until(sheet.read) { $0.done || $0.asked != nil }
        let relisted = await until(list.read) { shown in
            shown.sections.flatMap(\.rows).contains { $0.title == row.title && $0.details.contains(other.code) }
        }
        let moved = try XCTUnwrap(relisted.sections.flatMap(\.rows).first { $0.title == row.title })

        let reopening = await list.open(moved.id)
        let deleting = try XCTUnwrap(reopening)
        defer { Task { await deleting.closed() } }
        _ = await until(deleting.read) { !$0.buttonsHeld }
        await deleting.delete()
        let question = await until(deleting.read) { $0.asked != nil }
        XCTAssertEqual(question.asked?.title, "この予約を削除しますか？")
        XCTAssertEqual(question.asked?.action, "削除する")
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [SheetWords.confirmDeleteLabel, SheetWords.cancelLabel])
        await deleting.confirmDelete("not the question shown")
        let stillAsked = await deleting.read()
        XCTAssertNotNil(stillAsked.asked, "a press for another question does nothing")
        await deleting.confirmDelete(question.asked?.key ?? "")
        _ = await until(deleting.read) { $0.done }
        let gone = await until(list.read) { shown in !shown.sections.flatMap(\.rows).contains { $0.title == row.title } }
        XCTAssertFalse(gone.sections.flatMap(\.rows).contains { $0.id == moved.id })
    }
}

extension AndroidBridgeTests {
    /// A second press while the first one's request is out does nothing: what Compose shows comes a turn after the
    /// model, and the model's own hold is what the window goes by.
    @MainActor
    func testASecondPressWhileARequestIsOutSendsNothing() async throws {
        let app = await demo()
        let list = await app.reservations()
        let (_, sheet) = try await aReservationToChange(list)
        defer { Task { await sheet.closed() } }
        let opened = await until(sheet.read) { !$0.quality.isEmpty && !$0.buttonsHeld }
        let other = try XCTUnwrap(opened.qualities.first { $0.code != opened.quality })
        await sheet.chooseQuality(other.code)
        _ = await until(sheet.read) { $0.changed }
        await sheet.sendTheChange()
        let sending = await sheet.read()
        XCTAssertFalse(sending.requestLine.isEmpty, "the change is out")
        await sheet.delete()
        let after = await sheet.read()
        XCTAssertNil(after.asked, "no question to delete while the change is out")
        _ = await until(sheet.read) { $0.done || $0.asked != nil }
    }
}

// MARK: - the recordings

extension AndroidBridgeTests {
    @MainActor
    func testTheRecordingsAreNarrowedAndSortedByTheMenu() async throws {
        let app = await demo()
        let recordings = await app.recordings()
        await recordings.load()
        let all = await until(recordings.read) { !$0.rows.isEmpty && $0.subtitle == "\($0.rows.count) 件" }
        XCTAssertFalse(all.filtering)
        XCTAssertEqual(all.genre, "")
        XCTAssertTrue(all.genres.first?.label.hasPrefix("すべて") ?? false)
        XCTAssertEqual(Set(all.sorts.map(\.code)), Set(AppModel.TitleSort.allCases.map(\.rawValue)))
        let genre = try XCTUnwrap(all.genres.dropFirst().first)

        await recordings.chooseGenre(genre.code)
        let narrowed = await until(recordings.read) { $0.genre == genre.code }
        XCTAssertTrue(narrowed.filtering)
        XCTAssertLessThan(narrowed.rows.count, all.rows.count, "a genre narrowed nothing")
        XCTAssertTrue(narrowed.subtitle.contains("\(narrowed.rows.count) 件"))

        await recordings.chooseGenre("")
        await recordings.chooseState("unwatched")
        let unwatched = await until(recordings.read) { $0.state == "unwatched" }
        XCTAssertFalse(unwatched.rows.isEmpty, "the demo has recordings not yet watched")
        XCTAssertTrue(unwatched.rows.allSatisfy(\.unwatched))
        await recordings.chooseState("")

        // Oldest first puts the first of the newest-first list last.
        await recordings.chooseSort(AppModel.TitleSort.oldest.rawValue)
        let oldest = await until(recordings.read) { $0.sort == AppModel.TitleSort.oldest.rawValue }
        XCTAssertTrue(oldest.filtering, "a sort other than newest first was not said")
        XCTAssertEqual(oldest.rows.last?.id, all.rows.first?.id)
        await recordings.chooseSort(AppModel.TitleSort.newest.rawValue)
        _ = await until(recordings.read) { !$0.filtering }
    }

    /// A recording's sheet protects it, says why it then cannot be deleted, and, unprotected, deletes it after asking
    /// and closes. Writes only to the demo's invented recorder.
    @MainActor
    func testARecordingIsProtectedAndDeletedFromItsSheet() async throws {
        let app = await demo()
        let recordings = await app.recordings()
        await recordings.load()
        let listed = await until(recordings.read) { !$0.rows.isEmpty }
        let row = try XCTUnwrap(listed.rows.first { !$0.recording && !$0.protected })
        let opening = await recordings.open(row.id)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        let opened = await until(sheet.read) { !$0.deleteHeld }
        XCTAssertEqual(opened.title, row.title)
        XCTAssertTrue(opened.offersPlayback)
        XCTAssertEqual(opened.protectLabel, "保護（自動削除の対象外にする）")
        // In the model's words: its own, and the mode as a value.
        XCTAssertEqual([opened.recordedLabel, opened.sizeLabel, opened.viewingLabel, opened.playbackHeading,
                        opened.pauseLabel, opened.stopLabel, opened.powerLabel, opened.deleteLabel],
                       [TitleSheetState.recordedLabel, TitleSheetState.sizeLabel, TitleSheetState.viewingLabel,
                        TitleSheetState.playbackHeading, TitleSheetState.pauseLabel, TitleSheetState.stopLabel,
                        TitleSheetState.powerLabel, TitleSheetState.deleteLabel])
        XCTAssertEqual(opened.quality, sheet.sheet.qualityLabel ?? "")

        await sheet.setProtected(true)
        let protected = await until(sheet.read) { $0.protected && !$0.requestOut }
        XCTAssertEqual(protected.whyNotDeleted, RecorderDriver.protectedCannotBeDeleted.asABody)
        XCTAssertTrue(protected.deleteHeld)
        await sheet.delete()
        let refused = await sheet.read()
        XCTAssertNil(refused.asked, "a protected recording was asked to be deleted")

        await sheet.setProtected(false)
        let unprotected = await until(sheet.read) { !$0.protected && !$0.requestOut && !$0.deleteHeld }
        XCTAssertEqual(unprotected.whyNotDeleted, "")
        await sheet.delete()
        let question = await until(sheet.read) { $0.asked != nil }
        XCTAssertEqual(question.asked?.title, "この録画を削除しますか？")
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [SheetWords.confirmDeleteLabel, SheetWords.cancelLabel])
        await sheet.act(question.asked?.key ?? "")
        _ = await until(sheet.read) { $0.done }
        let after = await until(recordings.read) { shown in !shown.rows.contains { $0.id == row.id } }
        XCTAssertEqual(after.rows.count, listed.rows.count - 1)
    }
}

/// Playing a television's recording on the television, from its sheet, as on iOS.
extension AndroidBridgeTests {
    /// The demo with its television added, which is on and lists the keys of its remote, its pause, play and stop
    /// among them, and the recordings on its disk read into the one list.
    @MainActor
    private func withTheDemosTelevision() async throws -> (RecBridgeApp, RecordingsWindow) {
        let app = await demo()
        await addTheDemosTelevision(app)
        let recordings = await app.recordings()
        await recordings.load()
        _ = await until({ app.model.tvRemoteKeys.count }, tries: 800) { $0 > 0 }
        await recordings.loadTV()
        _ = await until({ app.model.allTitles.filter { $0.device == .tv }.count }, tries: 800) { $0 > 0 }
        return (app, recordings)
    }

    /// The demo's television found at its address and registered by its number, as its sheet registers it.
    @MainActor
    private func addTheDemosTelevision(_ app: RecBridgeApp) async {
        _ = await app.model.findTV(at: DemoTV.host)
        _ = await app.model.registerTV(at: DemoTV.host, pin: nil)
        let registered = await app.model.registerTV(at: DemoTV.host, pin: DemoTV.pin)
        XCTAssertEqual(registered, .registered)
    }

    /// One of the television's recordings, not yet watched and not being recorded.
    @MainActor
    private func aTelevisionsRecording(_ app: RecBridgeApp) throws -> RecordedTitle {
        try XCTUnwrap(app.model.allTitles.first { $0.device == .tv && $0.watchState == .unwatched && !$0.recording },
                      "the demo's television listed no recording to play")
    }

    /// The window of `title`'s sheet, the television's power read again every `poll` rather than every five seconds
    /// (`TitleSheetState.init(title:model:poll:)`).
    @MainActor
    private func titleSheet(_ title: RecordedTitle, _ app: RecBridgeApp,
                            poll: Duration = .milliseconds(100)) -> TitleSheetWindow {
        TitleSheetWindow(TitleSheetState(title: title, model: app.model, poll: poll), model: app.model)
    }

    /// The television's power key pressed by other means than the sheet, as its own remote would: its power turned
    /// over.
    @MainActor
    private func turnTheTelevisionOver(_ app: RecBridgeApp) async throws {
        let key = try XCTUnwrap(app.model.tvRemoteKeys.first { $0.name == TVDriver.powerKey })
        let pressed = await app.model.press(key)
        XCTAssertEqual(pressed, .pressed)
    }

    /// A television's recording, opened from the list, offers playing on the television in the model's words: 再生
    /// whatever it was watched to, 一時停止 / 再開 and 停止 where the television lists their keys, no recorder's power,
    /// and the note that says where it plays. With the television on, 再生 asks nothing and plays it, which the sheet
    /// then says, and 一時停止 / 再開 is sent. A recorder's recording offers the recorder's as before.
    @MainActor
    func testATelevisionsRecordingIsPlayedOnTheTelevisionFromItsSheet() async throws {
        let (app, recordings) = try await withTheDemosTelevision()
        let row = try aTelevisionsRecording(app)
        let opening = await recordings.open(row.listKey)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        let opened = await until(sheet.read) { $0.offersPlayback && !$0.playbackHeld && !$0.pauseAndStopHeld }
        XCTAssertEqual(opened.playbackHeading, TitleSheetState.playbackHeading)
        XCTAssertEqual(opened.playLabel, "再生")
        XCTAssertTrue(opened.offersPause && opened.offersStop, "the television's own pause and stop were not offered")
        XCTAssertEqual([opened.pauseLabel, opened.stopLabel], [TitleSheetState.pauseLabel, TitleSheetState.stopLabel])
        XCTAssertEqual(opened.playbackNote, TitleSheetState.televisionPlaybackNote.asABody)
        XCTAssertFalse(opened.offersPower, "a television's recording offered the recorder's power")
        XCTAssertFalse(opened.playHeld)

        await sheet.play("play")
        XCTAssertTrue(sheet.sheet.requestOut, "再生 sent nothing")
        let played = await until(sheet.read, tries: 400) { !$0.requestOut }
        XCTAssertNil(played.asked, "something was asked or said of a play: \(played.asked?.title ?? "")")
        XCTAssertEqual(played.viewing, "視聴済み", "the recording was not played")
        await sheet.play("pause")
        XCTAssertTrue(sheet.sheet.requestOut, "一時停止 / 再開 sent nothing")
        let paused = await until(sheet.read, tries: 400) { !$0.requestOut }
        XCTAssertNil(paused.asked, paused.asked?.message ?? "")

        let recorders = titleSheet(try XCTUnwrap(app.model.titles.first { !$0.recording }), app)
        defer { Task { await recorders.closed() } }
        let recorder = await recorders.read()
        XCTAssertTrue(recorder.offersPlayback && recorder.offersPause && recorder.offersStop,
                      "a recorder's recording did not offer the recorder's playback")
        XCTAssertFalse(recorder.pauseAndStopHeld, "a recorder's recording's pause and stop were held")
    }

    /// With the television in standby, 一時停止 / 再開 and 停止 are held, a press of either sending nothing, and 再生 is
    /// not: it asks whether to switch the television on, in the model's words, with 電源を入れる and キャンセル, the
    /// playback held under it. キャンセル puts the question away and sends nothing, the television left in standby and
    /// the recording not played; 電源を入れる switches it on and plays the recording, which the sheet then says, its
    /// pause and stop no longer held. A press meant for the question once it has gone does nothing.
    @MainActor
    func testATelevisionInStandbyIsAskedBeforeItIsSwitchedOnToPlay() async throws {
        let (app, _) = try await withTheDemosTelevision()
        let row = try aTelevisionsRecording(app)
        try await turnTheTelevisionOver(app)
        let sheet = titleSheet(row, app)
        defer { Task { await sheet.closed() } }
        let standby = await until(sheet.read, tries: 400) { $0.pauseAndStopHeld && !$0.playbackHeld }
        XCTAssertTrue(standby.offersPlayback && standby.offersPause && standby.offersStop)
        XCTAssertFalse(standby.playHeld, "再生 was held on a television in standby")
        await sheet.play("pause")
        await sheet.play("stop")
        XCTAssertFalse(sheet.sheet.requestOut, "a key was sent to a television in standby")

        await sheet.play("play")
        let question = await until(sheet.read, tries: 400) { $0.asked != nil && !$0.requestOut }
        XCTAssertEqual(question.asked?.title, TitleSheetState.switchOnQuestion)
        XCTAssertEqual(question.asked?.message, "")
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [TitleSheetState.switchOnLabel, SheetWords.cancelLabel])
        XCTAssertEqual(question.asked?.destructive, false)
        XCTAssertFalse(question.actionHeld, "電源を入れる was held")
        XCTAssertTrue(question.playHeld && question.pauseAndStopHeld, "the playback was not held under the question")

        await sheet.closeAsked(question.asked?.key ?? "")
        let declined = await sheet.read()
        XCTAssertNil(declined.asked, "キャンセル left the question up")
        XCTAssertFalse(sheet.sheet.requestOut, "キャンセル sent something")
        let stillInStandby = await app.model.power(of: .tv)
        XCTAssertEqual(stillInStandby, .standby, "キャンセル switched the television on")
        XCTAssertNotEqual(declined.viewing, "視聴済み", "キャンセル played the recording")
        await sheet.act(question.asked?.key ?? "")
        XCTAssertFalse(sheet.sheet.requestOut, "a yes to a question put away was taken")

        await sheet.play("play")
        let again = await until(sheet.read, tries: 400) { $0.asked != nil && !$0.requestOut }
        await sheet.act(again.asked?.key ?? "")
        XCTAssertTrue(sheet.sheet.requestOut, "電源を入れる sent nothing")
        let answered = await sheet.read()
        XCTAssertNil(answered.asked, "the question stayed up after 電源を入れる")
        let played = await until(sheet.read, tries: 1200) { !$0.requestOut }
        XCTAssertNil(played.asked, "something was said of the play: \(played.asked?.message ?? "")")
        XCTAssertEqual(played.viewing, "視聴済み", "the recording was not played")
        XCTAssertFalse(played.pauseAndStopHeld, "the pause and the stop stayed held on a television switched on")
        let switchedOn = await app.model.power(of: .tv)
        XCTAssertEqual(switchedOn, .on)
    }

    /// While the sheet is open the television's power is read again every poll, as the remote reads it: switched off
    /// and on with its own remote, the pause and the stop are held and let go as it goes. Once the sheet has closed it
    /// is read no more.
    @MainActor
    func testTheTelevisionsPowerIsFollowedUntilTheSheetCloses() async throws {
        let (app, _) = try await withTheDemosTelevision()
        let sheet = titleSheet(try aTelevisionsRecording(app), app)
        _ = await until(sheet.read, tries: 400) { $0.offersPause && !$0.pauseAndStopHeld }
        try await turnTheTelevisionOver(app)
        _ = await until(sheet.read, tries: 400) { $0.pauseAndStopHeld }
        try await turnTheTelevisionOver(app)
        _ = await until(sheet.read, tries: 400) { !$0.pauseAndStopHeld }

        await sheet.closed()
        try await turnTheTelevisionOver(app)
        try await Task.sleep(for: .milliseconds(600))
        let closed = await sheet.read()
        XCTAssertFalse(closed.pauseAndStopHeld, "the television's power was read once the sheet had closed")
    }
}

/// Watching a programme on the air on the television, from its sheet (テレビで見る), as on iOS.
extension AndroidBridgeTests {
    /// The demo with its television added, which is on and lists the keys of its remote, its power key among them.
    @MainActor
    private func demoWithItsTelevision() async -> RecBridgeApp {
        let app = await demo()
        await addTheDemosTelevision(app)
        _ = await until({ app.model.tvRemoteKeys.count }, tries: 800) { $0 > 0 }
        return app
    }

    /// One of the demo guide's programmes that no device holds or has waiting, moved by the real clock as the model's
    /// own tests move one: begun `begun` seconds ago, or to begin in as many where it is negative, and lasting
    /// `lasting` seconds. Its station is one the demo's television receives.
    @MainActor
    private func aProgramme(_ app: RecBridgeApp, begun: TimeInterval,
                            lasting: TimeInterval = 1800) async throws -> GuideProgramRow {
        let guide = app.guide()
        _ = await until(guide.read) { $0.shows == .programmes }
        let model = app.model
        let free = model.programs.first { model.reservation(for: $0) == nil && model.pending(for: $0) == nil }
        var program = try XCTUnwrap(free, "the demo's guide has no programme to move")
        program.start = Date().addingTimeInterval(-begun)
        program.end = program.start.addingTimeInterval(lasting)
        return program
    }

    @MainActor
    private func programmeSheet(_ program: GuideProgramRow, _ app: RecBridgeApp) -> ProgrammeSheetWindow {
        ProgrammeSheetWindow(ProgramSheetState(program: program, model: app.model), model: app.model)
    }

    /// A programme on the air offers no テレビで見る with no television, and a press meant for it sends nothing. Once
    /// the television is added the open sheet offers it, in the model's words, and asks nothing as it does. It is not
    /// offered for a programme ahead, nor for one that is over, and a press meant for it sends nothing there either.
    /// The programme on the air is one moved by the real clock, as the others are: the demo's guide has none with long
    /// to go in the minutes before its programmes change.
    @MainActor
    func testWatchingIsOfferedForAProgrammeOnTheAirWithATelevisionAdded() async throws {
        let app = await demo()
        let sheet = programmeSheet(try await aProgramme(app, begun: 600), app)
        defer { Task { await sheet.closed() } }
        let alone = await until(sheet.read) { $0.offer == .recorder }
        XCTAssertFalse(alone.offersWatching, "offered with no television")
        await sheet.watch()
        XCTAssertNil(sheet.sheet.requestLine, "a press with no television sent something")
        XCTAssertNil(sheet.sheet.ask, "a press with no television asked or said something")

        await addTheDemosTelevision(app)
        let offered = await until(sheet.read, tries: 400) { $0.offersWatching && !$0.watchHeld }
        XCTAssertEqual(offered.watchLabel, ProgramSheetState.watchLabel)
        XCTAssertNil(offered.asked, "something was asked or said as the television was added")

        for (begun, which) in [(-3600.0, "ahead"), (3600.0, "over")] {
            let other = programmeSheet(try await aProgramme(app, begun: begun), app)
            let shown = await other.read()
            XCTAssertFalse(shown.offersWatching, "offered for a programme \(which)")
            await other.watch()
            XCTAssertNil(other.sheet.requestLine, "a press for a programme \(which) sent something")
            XCTAssertNil(other.sheet.ask, "a press for a programme \(which) asked or said something")
            await other.closed()
        }
    }

    /// With the television on, テレビで見る switches it to the programme's station under the television's line, the
    /// sheet held while that is out, and asks and says nothing: the sheet stays open, the button free again. A press
    /// while a request of the sheet's own to the recorder is out, which holds the whole sheet, sends nothing.
    @MainActor
    func testWatchingSwitchesTheTelevisionAndAsksNothingWhileItIsOn() async throws {
        let app = await demoWithItsTelevision()
        let sheet = programmeSheet(try await aProgramme(app, begun: 600), app)
        defer { Task { await sheet.closed() } }
        _ = await until(sheet.read, tries: 400) { $0.offersWatching && !$0.watchHeld }

        await sheet.watch()
        XCTAssertEqual(sheet.sheet.requestLine, TVDriver.tuningLine, "テレビで見る sent nothing")
        XCTAssertTrue(sheet.sheet.holdsTheSheet, "the sheet was not held while the request was out")
        let switched = await until(sheet.read, tries: 400) { $0.requestLine.isEmpty }
        XCTAssertNil(switched.asked, "something was asked or said: \(switched.asked?.title ?? "")")
        XCTAssertFalse(switched.done, "the sheet closed")
        XCTAssertFalse(switched.held)
        XCTAssertTrue(switched.offersWatching)
        let power = await app.model.power(of: .tv)
        XCTAssertEqual(power, .on)

        await sheet.reserve()
        let reserving = await until(sheet.read) { $0.asked != nil }
        await sheet.act(reserving.asked?.key ?? "")
        let line = try XCTUnwrap(sheet.sheet.requestLine, "予約する sent nothing")
        await sheet.watch()
        XCTAssertEqual(sheet.sheet.requestLine, line, "a press while the recorder's request was out was taken")
        _ = await until(sheet.read, tries: 400) { $0.done || $0.asked != nil }
    }

    /// With the television in standby, テレビで見る asks whether to switch it on, in the model's words, with 電源を入れる
    /// and キャンセル as the iOS alert puts them, and nothing is held under the question but a second press, which sends
    /// nothing. キャンセル sends nothing and leaves the television in standby, and a yes to the question once it has
    /// gone does nothing. 電源を入れる switches the television on and to the station, under the line of switching on,
    /// a press while that is out sending nothing, and says nothing.
    @MainActor
    func testATelevisionInStandbyIsAskedBeforeItIsSwitchedOnToWatch() async throws {
        let app = await demoWithItsTelevision()
        try await turnTheTelevisionOver(app)
        let sheet = programmeSheet(try await aProgramme(app, begun: 600), app)
        defer { Task { await sheet.closed() } }
        _ = await until(sheet.read, tries: 400) { $0.offersWatching && !$0.watchHeld }

        await sheet.watch()
        let question = await until(sheet.read, tries: 400) { $0.asked != nil && $0.requestLine.isEmpty }
        XCTAssertEqual(question.asked?.title, ProgramSheetState.switchOnQuestion)
        XCTAssertEqual(question.asked?.message, "")
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [ProgramSheetState.switchOnLabel, SheetWords.cancelLabel])
        XCTAssertEqual(question.asked?.action, "電源を入れる")
        XCTAssertEqual(question.asked?.destructive, false)
        XCTAssertFalse(question.held, "the sheet was held under the question")
        await sheet.watch()
        XCTAssertNil(sheet.sheet.requestLine, "a second press under the question sent something")

        await sheet.closeAsked(question.asked?.key ?? "")
        let declined = await sheet.read()
        XCTAssertNil(declined.asked, "キャンセル left the question up")
        XCTAssertNil(sheet.sheet.requestLine, "キャンセル sent something")
        let stillInStandby = await app.model.power(of: .tv)
        XCTAssertEqual(stillInStandby, .standby, "キャンセル switched the television on")
        await sheet.act(question.asked?.key ?? "")
        XCTAssertNil(sheet.sheet.requestLine, "a yes to a question put away was taken")

        await sheet.watch()
        let again = await until(sheet.read, tries: 400) { $0.asked != nil && $0.requestLine.isEmpty }
        await sheet.act(again.asked?.key ?? "")
        XCTAssertEqual(sheet.sheet.requestLine, TVDriver.switchingOnLine, "電源を入れる sent nothing")
        await sheet.watch()
        XCTAssertEqual(sheet.sheet.requestLine, TVDriver.switchingOnLine, "a press while the yes was out was taken")
        let answered = await sheet.read()
        XCTAssertNil(answered.asked, "the question stayed up after 電源を入れる")
        let switched = await until(sheet.read, tries: 1200) { $0.requestLine.isEmpty }
        XCTAssertNil(switched.asked, "something was said of the switch: \(switched.asked?.message ?? "")")
        let switchedOn = await app.model.power(of: .tv)
        XCTAssertEqual(switchedOn, .on)
    }

    /// What is offered of a programme goes by the clock, which the sheet's state follows while its window is open
    /// (`ProgramSheetState.followTheClock`): the window makes the screen again as the programme begins and as it
    /// ends, with nothing else changed, and tells Kotlin. テレビで見る comes as it begins, and goes with 録画予約 as it
    /// ends, a press meant for it then sending nothing. A window closed before its programme's moments follows them
    /// no more: its state is told of no moment passing.
    @MainActor
    func testTheSheetIsMadeAgainAsItsProgrammeBeginsAndEnds() async throws {
        let app = await demoWithItsTelevision()
        let sheet = programmeSheet(try await aProgramme(app, begun: -3, lasting: 4), app)
        defer { Task { await sheet.closed() } }
        let listener = Counting()
        sheet.observe(listener)
        // Settled before the programme begins: the television free and the recorder's clashes read, so that what
        // makes the screen again from here is the programme's own moments.
        let ahead = await until(sheet.read) { _ in listener.count > 0 }
        _ = await until(sheet.read) { !$0.watchHeld && !$0.checking && !$0.conflictsLine.isEmpty }
        XCTAssertFalse(ahead.offersWatching, "offered before it began")
        let begun = await until(sheet.read, tries: 400) { $0.offersWatching }
        XCTAssertEqual(begun.offer, .recorder, "録画予約 went as the programme began")
        let over = await until(sheet.read, tries: 400) { !$0.offersWatching }
        XCTAssertNil(over.offer, "録画予約 was still offered once the programme was over")
        await sheet.watch()
        XCTAssertNil(sheet.sheet.requestLine, "a press for a programme over sent something")

        // `past` reads nothing Observation follows but the moments counted, so a change to it is a moment counted.
        let closing = programmeSheet(try await aProgramme(app, begun: -0.3, lasting: 0.3), app)
        let told = Counting()
        withObservationTracking({ _ = closing.sheet.past }, onChange: { told.changed() })
        await closing.closed()
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertTrue(closing.sheet.past)
        XCTAssertEqual(told.count, 0, "the programme's moments were followed once its sheet had closed")
    }
}

/// Reserving a programme not yet begun to watch on the television (視聴予約), from its sheet, as on iOS: offered, made,
/// held, waiting and deleted, and shown in the guide, the reservations' list and the reservation's own sheet.
extension AndroidBridgeTests {
    /// A programme of tomorrow's guide, which is ahead whatever the hour, that begins more than an hour from now and
    /// that no device holds or has waiting: one of the guide's own, so that the guide marks it and the reservations'
    /// list shows it. More than an hour ahead, since tomorrow's first begin at four, in moments just before then.
    @MainActor
    private func aProgrammeAhead(_ app: RecBridgeApp) async throws -> GuideProgramRow {
        let guide = app.guide()
        await guide.chooseDay(1)
        _ = await until(guide.read) { $0.day == 1 && $0.shows == .programmes }
        let model = app.model
        let later = Date().addingTimeInterval(3600)
        let free = model.programs.first {
            later < $0.start && model.reservation(for: $0) == nil && model.pending(for: $0) == nil
        }
        return try XCTUnwrap(free, "tomorrow's guide has no programme that nothing holds")
    }

    /// The rows of the reservations' list, all of them.
    @MainActor
    private func rows(_ list: ReservationsWindow) async -> [ReservationRow] {
        await list.read().sections.flatMap(\.rows)
    }

    /// 視聴予約する is not offered with no television, and a press meant for it asks nothing. Once the television is
    /// added the open sheet offers it, in the model's words, and not テレビで見る beside it. Neither is offered for a
    /// programme on the air, where テレビで見る takes its place, nor for one that is over, a press meant for it there
    /// asking nothing either.
    @MainActor
    func testAViewingReservationIsOfferedForAProgrammeAheadWithATelevisionAdded() async throws {
        let app = await demo()
        let program = try await aProgrammeAhead(app)
        let sheet = programmeSheet(program, app)
        defer { Task { await sheet.closed() } }
        let alone = await until(sheet.read) { $0.offer == .recorder }
        XCTAssertFalse(alone.offersAViewingReservation, "offered with no television")
        XCTAssertFalse(alone.hasViewing)
        XCTAssertNil(alone.viewingWaiting)
        await sheet.reserveToWatch()
        XCTAssertNil(sheet.sheet.ask, "a press with no television asked something")

        await addTheDemosTelevision(app)
        let offered = await until(sheet.read, tries: 400) { $0.offersAViewingReservation && !$0.watchHeld }
        XCTAssertFalse(offered.offersWatching, "テレビで見る was offered beside it")
        XCTAssertFalse(offered.hasViewing)
        XCTAssertNil(offered.viewingWaiting)
        XCTAssertNil(offered.asked, "something was asked or said as the television was added")
        XCTAssertEqual([offered.reserveToWatchLabel, offered.viewingReservedLine, offered.deleteViewingLabel,
                        offered.viewingWaitingLine],
                       [ProgramSheetState.reserveToWatchLabel, ProgramSheetState.viewingReservedLine,
                        ProgramSheetState.deleteViewingLabel, ProgramSheetState.viewingWaitingLine])

        for (begun, which) in [(600.0, "on the air"), (3600.0, "over")] {
            let other = programmeSheet(try await aProgramme(app, begun: begun), app)
            let shown = await other.read()
            XCTAssertFalse(shown.offersAViewingReservation, "offered for a programme \(which)")
            await other.reserveToWatch()
            XCTAssertNil(other.sheet.ask, "a press for a programme \(which) asked something")
            XCTAssertNil(other.sheet.requestLine, "a press for a programme \(which) sent something")
            await other.closed()
        }
    }

    /// 視聴予約する asks first, in the model's words: the start and the station over what the television will do, with
    /// 予約する and キャンセル. A second press under the question asks nothing more, and キャンセル sends nothing, a yes
    /// to the question once it has gone being taken for nothing. 予約する sends it under the television's line, the
    /// sheet held, and the made reservation closes the sheet with nothing said. The guide marks the programme
    /// 視聴予約, and the reservations' list marks its row so, as iOS does, beside the time and not among how it
    /// records, its delete asking in its own words. Opened again, the sheet says it is held, with its delete in place
    /// of 視聴予約する, and 録画予約 still offered. The delete asks in its own words; キャンセル keeps it, and 削除する
    /// takes it off under the television's line, the sheet closing, the guide's mark gone and 視聴予約する offered
    /// again.
    @MainActor
    func testAProgrammeAheadIsReservedToWatchAndDeletedFromItsSheet() async throws {
        let app = await demoWithItsTelevision()
        let program = try await aProgrammeAhead(app)
        let guide = app.guide()
        let opening = await guide.open(program.id)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        _ = await until(sheet.read, tries: 400) { $0.offersAViewingReservation && !$0.watchHeld }

        await sheet.reserveToWatch()
        let question = await until(sheet.read) { $0.asked != nil }
        XCTAssertEqual(question.asked?.title, ProgramSheetState.reserveToWatchQuestion)
        XCTAssertEqual(question.asked?.message,
                       "\(Format.dateTime.string(from: program.start)) \(program.serviceName)\n"
                       + ProgramSheetState.reserveToWatchMessage)
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [ProgramSheetState.reserveToWatchAction, SheetWords.cancelLabel])
        XCTAssertEqual(question.asked?.action, "予約する")
        XCTAssertEqual(question.asked?.destructive, false)
        XCTAssertFalse(question.held, "the sheet was held under the question")
        await sheet.reserveToWatch()
        let stillAsked = await sheet.read()
        XCTAssertEqual(stillAsked.asked?.key, question.asked?.key, "a second press under the question asked again")

        await sheet.closeAsked(question.asked?.key ?? "")
        let declined = await sheet.read()
        XCTAssertNil(declined.asked, "キャンセル left the question up")
        XCTAssertNil(sheet.sheet.requestLine, "キャンセル sent something")
        XCTAssertTrue(declined.offersAViewingReservation)
        await sheet.act(question.asked?.key ?? "")
        XCTAssertNil(sheet.sheet.requestLine, "a yes to a question put away was taken")
        XCTAssertNil(app.model.viewing(for: program))
        XCTAssertNil(app.model.viewingWaiting(for: program))

        await sheet.reserveToWatch()
        let again = await until(sheet.read) { $0.asked != nil }
        await sheet.act(again.asked?.key ?? "")
        XCTAssertEqual(sheet.sheet.requestLine, TVDriver.reservingToWatchLine, "予約する sent nothing")
        XCTAssertTrue(sheet.sheet.holdsTheSheet, "the sheet was not held while the request was out")
        await sheet.reserveToWatch()
        XCTAssertNil(sheet.sheet.ask, "a press while the request was out asked again")
        let made = await until(sheet.read, tries: 400) { $0.done || $0.asked != nil }
        XCTAssertTrue(made.done, "the viewing reservation was not made: "
                      + "\(made.asked?.title ?? "") \(made.asked?.message ?? "")")
        XCTAssertNil(made.asked, "something was said of it: \(made.asked?.message ?? "")")
        let viewing = try XCTUnwrap(app.model.viewing(for: program), "the television holds no viewing reservation")

        _ = await until(guide.read, tries: 400) { shown in
            shown.programmes.contains { $0.id == program.id && $0.mark == GuideMark.viewing }
        }
        let list = await app.reservations()
        await list.load()
        let listed = await until({ await self.rows(list) }, tries: 400) { $0.contains { $0.id == viewing.listKey } }
        let row = try XCTUnwrap(listed.first { $0.id == viewing.listKey })
        XCTAssertTrue(row.viewing, "the list's row was not marked as a viewing reservation")
        XCTAssertFalse(row.details.contains(ReservationsState.viewingMark),
                       "marked among how it records: \(row.details)")
        XCTAssertFalse(row.recording || row.conflict || row.byTheRecorder)
        XCTAssertFalse(listed.contains { $0.viewing && $0.id != viewing.listKey }, "a recording was marked as viewing")
        await list.delete(viewing.listKey)
        let swiped = await until(list.read) { $0.asked != nil }
        XCTAssertEqual(swiped.asked?.title, SheetWords.deleteViewingQuestion, "the list's delete asked in other words")
        await list.closeAsked(swiped.asked?.key ?? "")

        let reopening = await guide.open(program.id)
        let held = try XCTUnwrap(reopening)
        defer { Task { await held.closed() } }
        let shown = await until(held.read, tries: 400) { $0.hasViewing && !$0.viewingDeleteHeld }
        XCTAssertFalse(shown.offersAViewingReservation, "offered beside the one held")
        XCTAssertNil(shown.viewingWaiting)
        XCTAssertFalse(shown.offersWatching)
        XCTAssertNil(shown.televisions, "the viewing reservation was taken for the television's recording")
        XCTAssertEqual(shown.offer, .recorder, "録画予約 went with the viewing reservation")

        await held.deleteViewing()
        let asking = await until(held.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, SheetWords.deleteViewingQuestion)
        XCTAssertEqual([asking.asked?.action, asking.asked?.closing],
                       [SheetWords.confirmDeleteLabel, SheetWords.cancelLabel])
        XCTAssertEqual(asking.asked?.destructive, true)
        let starts = Format.dateTime.string(from: viewing.start)
        XCTAssertTrue(asking.asked?.message.hasPrefix("\(starts) \(viewing.title)\n") == true,
                      asking.asked?.message ?? "")
        await held.closeAsked(asking.asked?.key ?? "")
        _ = await until(held.read) { $0.asked == nil }
        XCTAssertNil(held.sheet.requestLine, "キャンセル sent something")
        XCTAssertNotNil(app.model.viewing(for: program), "キャンセル deleted it")

        await held.deleteViewing()
        let deleting = await until(held.read) { $0.asked != nil }
        await held.act(deleting.asked?.key ?? "")
        XCTAssertEqual(held.sheet.requestLine, TVDriver.deletingLine, "削除する sent nothing")
        let deleted = await until(held.read, tries: 400) { $0.done || $0.asked != nil }
        XCTAssertTrue(deleted.done, "the viewing reservation was not deleted: \(deleted.asked?.message ?? "")")
        XCTAssertNil(app.model.viewing(for: program))
        _ = await until(guide.read, tries: 400) { shown in
            shown.programmes.contains { $0.id == program.id && $0.mark.isEmpty }
        }
        let third = await guide.open(program.id)
        let offeredAgain = try XCTUnwrap(third)
        defer { Task { await offeredAgain.closed() } }
        _ = await until(offeredAgain.read, tries: 400) { $0.offersAViewingReservation && !$0.hasViewing }
    }

    /// Neither 視聴予約する nor 視聴予約を削除 is taken under another question of the sheet's, which stays up, nor while a
    /// request of the sheet's own to the recorder is out, which holds the whole sheet.
    @MainActor
    func testTheViewingReservationsButtonsAreHeldUnderAQuestionAndARequestToTheRecorder() async throws {
        let app = await demoWithItsTelevision()
        let first = try await aProgrammeAhead(app)
        let offering = programmeSheet(first, app)
        defer { Task { await offering.closed() } }
        _ = await until(offering.read, tries: 400) { $0.offersAViewingReservation && !$0.watchHeld }
        await offering.reserve()
        let reserving = await until(offering.read) { $0.asked != nil }
        await offering.reserveToWatch()
        let under = await offering.read()
        XCTAssertEqual(under.asked?.key, reserving.asked?.key, "視聴予約する asked over another question")
        await offering.act(reserving.asked?.key ?? "")
        let line = try XCTUnwrap(offering.sheet.requestLine, "予約する sent nothing")
        await offering.reserveToWatch()
        XCTAssertNil(offering.sheet.ask, "視聴予約する was taken while the recorder's request was out")
        XCTAssertEqual(offering.sheet.requestLine, line)
        _ = await until(offering.read, tries: 400) { $0.done || $0.asked != nil }

        let second = try await aProgrammeAhead(app)
        XCTAssertNotEqual(second.id, first.id)
        let made = await app.model.reserveToWatch(second)
        XCTAssertEqual(made, .made(saying: nil))
        let holding = programmeSheet(second, app)
        defer { Task { await holding.closed() } }
        _ = await until(holding.read, tries: 400) { $0.hasViewing && !$0.viewingDeleteHeld }
        await holding.reserve()
        let asked = await until(holding.read) { $0.asked != nil }
        await holding.deleteViewing()
        let kept = await holding.read()
        XCTAssertEqual(kept.asked?.key, asked.asked?.key, "視聴予約を削除 asked over another question")
        await holding.act(asked.asked?.key ?? "")
        let out = try XCTUnwrap(holding.sheet.requestLine, "予約する sent nothing")
        await holding.deleteViewing()
        XCTAssertNil(holding.sheet.ask, "視聴予約を削除 was taken while the recorder's request was out")
        XCTAssertEqual(holding.sheet.requestLine, out)
        _ = await until(holding.read, tries: 400) { $0.done || $0.asked != nil }
        XCTAssertNotNil(app.model.viewing(for: second), "the viewing reservation went")
    }

    /// A viewing reservation's own sheet, opened from the reservations' list, says what it is by the model's name for
    /// it, and shows nothing of how it records -- no mode, no repeat, no disk, no one who made it, no size -- and
    /// offers no change: a repeat picked sends nothing. Its delete is under its own label and asks in its own words,
    /// and takes it off the list. A recording's sheet says what it always has.
    @MainActor
    func testAViewingReservationIsDeletedFromItsOwnSheetWhichOffersNoChange() async throws {
        let app = await demoWithItsTelevision()
        let program = try await aProgrammeAhead(app)
        let made = await app.model.reserveToWatch(program)
        XCTAssertEqual(made, .made(saying: nil))
        let viewing = try XCTUnwrap(app.model.viewing(for: program))
        let list = await app.reservations()
        await list.load()
        _ = await until({ await self.rows(list) }, tries: 400) { $0.contains { $0.id == viewing.listKey } }

        let opening = await list.open(viewing.listKey)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        let opened = await until(sheet.read, tries: 400) { $0.isViewing && !$0.buttonsHeld }
        XCTAssertEqual(opened.sheetTitle, SheetWords.viewingName)
        XCTAssertEqual(opened.deleteLabel, SheetWords.deleteViewingLabel)
        XCTAssertEqual(opened.title, viewing.title)
        XCTAssertTrue(opened.onTelevision)
        XCTAssertEqual([opened.qualityValue, opened.repeatValue, opened.diskAlone, opened.follows, opened.madeBy,
                        opened.size], ["", "", "", "", "", ""], "something of how it records was shown")
        XCTAssertTrue(opened.qualities.isEmpty && opened.repeats.isEmpty && opened.disks.isEmpty,
                      "a choice of how it records was offered")
        XCTAssertFalse(opened.recording || opened.conflict)
        XCTAssertFalse(opened.changed)
        await sheet.chooseRepeat("weekly")
        let picked = await sheet.read()
        XCTAssertFalse(picked.changed, "a change was offered")
        await sheet.sendTheChange()
        XCTAssertNil(sheet.sheet.requestLine, "a change was sent")

        await sheet.delete()
        let question = await until(sheet.read) { $0.asked != nil }
        XCTAssertEqual(question.asked?.title, SheetWords.deleteViewingQuestion)
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [SheetWords.confirmDeleteLabel, SheetWords.cancelLabel])
        XCTAssertEqual(question.asked?.destructive, true)
        await sheet.confirmDelete(question.asked?.key ?? "")
        _ = await until(sheet.read, tries: 400) { $0.done }
        let gone = await until({ await self.rows(list) }, tries: 400) { !$0.contains { $0.id == viewing.listKey } }
        XCTAssertFalse(gone.contains { $0.viewing })
        XCTAssertNil(app.model.viewing(for: program))

        let recordings = try XCTUnwrap(gone.first { !$0.viewing }, "the demo lists no recording")
        let other = await list.open(recordings.id)
        let recording = try XCTUnwrap(other)
        defer { Task { await recording.closed() } }
        let said = await recording.read()
        XCTAssertFalse(said.isViewing)
        XCTAssertEqual([said.sheetTitle, said.deleteLabel],
                       [ReservationSheetState.sheetTitle, SheetWords.deleteReservationLabel])
    }

    /// A viewing reservation waiting on this device is said in the place of 視聴予約する, under its line and with a
    /// waiting row's buttons, and not in the television's waiting section, which a recording of the programme waiting
    /// beside it keeps: when it goes while there is no reason on it, and no もう一度送る, a press meant for that
    /// sending nothing; the reason, and もう一度送る, once the television has refused it. The guide marks it in its
    /// own words while it waits alone. Deleted after the question, it goes and the recording still waits; sent again,
    /// the television makes it, and the sheet closes.
    @MainActor
    func testAViewingReservationThatWaitsIsShownSentAgainAndDeletedFromItsSheet() async throws {
        let app = await demoWithItsTelevision()
        let program = try await aProgrammeAhead(app)
        let store = try GuideStore(path: Storage.guidePath(demo: true, in: folder))
        let request = try XCTUnwrap(ReservationRequest(program: program, quality: TVDriver.recordsIn,
                                                       repeating: "none"))
        let watching = PendingReservation(request: request, serviceName: program.serviceName, target: .tv,
                                          kind: .viewing)
        try await store.queue(watching)
        await app.model.loadPending()
        let guide = app.guide()
        _ = await until(guide.read, tries: 400) { shown in
            shown.programmes.contains { $0.id == program.id && $0.mark == GuideMark.viewingWaiting }
        }

        let sheet = programmeSheet(program, app)
        defer { Task { await sheet.closed() } }
        let unsent = await until(sheet.read, tries: 400) { $0.viewingWaiting?.deleteHeld == false }
        XCTAssertEqual(unsent.viewingWaiting?.heading, ProgramSheetState.viewingWaitingLine)
        XCTAssertEqual(unsent.viewingWaiting?.problem, "")
        XCTAssertEqual(unsent.viewingWaiting?.notYet, PendingQueue.notYetAt(.tv))
        XCTAssertEqual([unsent.viewingWaiting?.quality, unsent.viewingWaiting?.repeating, unsent.viewingWaiting?.disk],
                       ["", "", ""], "the waiting viewing reservation said how it records")
        XCTAssertFalse(unsent.offersAViewingReservation || unsent.hasViewing || unsent.offersWatching)
        XCTAssertNil(unsent.waitingForTheTelevision, "the viewing reservation was taken for a recording waiting")
        await sheet.sendAgain("viewing")
        XCTAssertNil(sheet.sheet.requestLine, "a row with no reason was sent again")

        try await store.setPendingProblem(watching.id, "断られた理由")
        let recording = PendingReservation(request: request, serviceName: program.serviceName,
                                           problem: "断られた理由", target: .tv)
        try await store.queue(recording)
        await app.model.loadPending()
        let refused = await until(sheet.read, tries: 400) {
            $0.viewingWaiting?.problem == "断られた理由。" && $0.waitingForTheTelevision != nil
        }
        XCTAssertEqual(refused.viewingWaiting?.sendAgainHeld, false)
        XCTAssertEqual(refused.waitingForTheTelevision?.heading, sheet.sheet.waitingHeading(.tv))

        await sheet.deleteWaiting("viewing")
        let question = await until(sheet.read) { $0.asked != nil }
        XCTAssertEqual(question.asked?.title, "送信待ちの予約を削除しますか？")
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [SheetWords.confirmDeleteLabel, SheetWords.cancelLabel])
        XCTAssertTrue(question.asked?.message.hasPrefix("\(Format.dateTime.string(from: program.start)) ") == true,
                      question.asked?.message ?? "")
        await sheet.act(question.asked?.key ?? "")
        _ = await until(sheet.read, tries: 400) { $0.done }
        XCTAssertNil(app.model.viewingWaiting(for: program), "the viewing reservation still waits")
        XCTAssertEqual(app.model.pending(for: program, on: .tv)?.id, recording.id, "the recording's row went with it")

        try await store.queue(PendingReservation(request: request, serviceName: program.serviceName,
                                                 problem: "断られた理由", target: .tv, kind: .viewing))
        await app.model.loadPending()
        let again = programmeSheet(program, app)
        defer { Task { await again.closed() } }
        _ = await until(again.read, tries: 400) { $0.viewingWaiting?.sendAgainHeld == false }
        await again.sendAgain("viewing")
        XCTAssertEqual(again.sheet.requestLine, TVDriver.sendingLine, "もう一度送る sent nothing")
        let sent = await until(again.read, tries: 400) { $0.done || $0.asked != nil }
        XCTAssertTrue(sent.done, "the viewing reservation was not made: \(sent.asked?.message ?? "")")
        XCTAssertNotNil(app.model.viewing(for: program))
        XCTAssertNil(app.model.viewingWaiting(for: program))
        XCTAssertEqual(app.model.pending(for: program, on: .tv)?.id, recording.id, "the recording's row was sent too")
    }
}

struct StillWaiting: Error {}

/// A drawer that writes what it was asked for as a PNG's signature and the text, so a test sees what reached it.
final class Drawing: TileDrawer, @unchecked Sendable {
    func draw(_ text: String, _ index: Int64, _ path: String) {
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        bytes += Array("\(index):\(text)".utf8)
        FileManager.default.createFile(atPath: path, contents: Data(bytes))
    }
}

final class Counting: ScreenListener, @unchecked Sendable {
    private let lock = NSLock()
    private var told = 0

    var count: Int { lock.withLock { told } }

    func changed() { lock.withLock { told += 1 } }
}

// MARK: - the settings

extension AndroidBridgeTests {
    /// The settings say the demo's recorder and the guide kept, take what is typed as the reader's and what the model
    /// sets as its own, keep the mode chosen, and end the demo, the fields following and the recorder's row saying
    /// that there is none.
    @MainActor
    func testTheSettingsSayTheRecorderAndFollowTheFields() async throws {
        let app = await demo()
        let settings = await app.settings()
        await settings.appeared()
        let shown = await until(settings.read) { !$0.facts.isEmpty && $0.canChoose && $0.typedHost == DemoRecorder.host }
        XCTAssertTrue(shown.demo)
        XCTAssertEqual(shown.facts.first?.label, "機種")
        XCTAssertFalse(shown.standing.isEmpty)
        XCTAssertEqual(shown.problem, "", "the demo's recorder was said to have a problem")
        XCTAssertFalse(shown.offersConnect)
        XCTAssertFalse(shown.offersReconnect)
        XCTAssertEqual(shown.version, "0.1 (1)")
        XCTAssertTrue(shown.guide.contains { $0.label == Codes.broadcastingLabel["td"] && $0.value.hasSuffix(" 番組") })
        XCTAssertGreaterThan(shown.hostSet, 0, "the address the field started at was not said to be the model's")

        // Typed, the address is offered the connect and said back, and is not taken for the model's own setting.
        await settings.typeHost("192.0.2.10:64220", seen: shown.hostSet)
        let typed = await until(settings.read) { $0.offersConnect }
        XCTAssertEqual(typed.typedHost, "192.0.2.10:64220")
        XCTAssertEqual(typed.hostSet, shown.hostSet, "what was typed was taken for the model's")
        XCTAssertTrue(typed.addressNote.contains("「:64220」"))
        XCTAssertFalse(typed.addressWarning)
        XCTAssertFalse(typed.connectHeld)
        // A keystroke typed over a value the model has replaced since is dropped.
        await settings.typeHost("192.0.2.1", seen: shown.hostSet - 1)
        let stale = await settings.read()
        XCTAssertEqual(stale.typedHost, "192.0.2.10:64220", "a keystroke over the model's older value was kept")

        // このアドレスに接続 held back, for an address no URL can be built on, does nothing: pressed all the same, it
        // would have ended the demo for that address.
        await settings.typeHost("192.0.2.10/guide", seen: shown.hostSet)
        let unusable = await until(settings.read) { $0.addressWarning }
        XCTAssertTrue(unusable.connectHeld)
        await settings.connect()
        let held = await settings.read()
        XCTAssertTrue(held.demo, "a press held back went through")
        XCTAssertEqual(held.hostSet, unusable.hostSet)
        await settings.typeHost("192.0.2.10:64220", seen: shown.hostSet)

        XCTAssertEqual(shown.quality, "LSR", "the mode before any was chosen")
        await settings.chooseQuality("DR")
        _ = await until(settings.read) { $0.quality == "DR" }
        let written = WrittenDefaults.android(files: folder.path)
        XCTAssertEqual(written.string(forKey: DefaultsKey.defaultQuality), "DR", "the mode was not kept")
        await settings.chooseQuality("not a mode")
        let kept = await settings.read()
        XCTAssertEqual(kept.quality, "DR")
        XCTAssertEqual(written.string(forKey: DefaultsKey.defaultQuality), "DR", "a mode not offered was kept")
        let again = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path,
                                      version: "0.1 (1)")
        let next = await again.settings().read()
        XCTAssertEqual(next.quality, "DR", "the mode kept was not where the next start began")

        let disclaimer = settings.disclaimer()
        XCTAssertEqual(disclaimer.title, Disclaimer.title)
        XCTAssertEqual(disclaimer.sections.map(\.label), Disclaimer.sections.map(\.heading))

        // Nothing was set up before the demo, so ending it leaves no address, which the field follows.
        await settings.leaveDemo()
        let after = await until(settings.read) { !$0.demo && $0.typedHost.isEmpty }
        XCTAssertGreaterThan(after.hostSet, typed.hostSet, "the model's moving the address was not said")
        XCTAssertTrue(after.facts.isEmpty)
        XCTAssertEqual(after.standing, "")
        XCTAssertEqual([after.recorderSummary.lead, after.recorderSummary.standing], ["", RecorderSettingsState.notSetUp])
        XCTAssertFalse(after.recorderSummary.troubled)
    }

    /// The demo's television, found by the search, registered from its sheet by the number the sheet says -- a wrong
    /// one turned down, the field emptied, and a keystroke typed over the number before it dropped -- and then in the
    /// settings: what its row says, beside the recorder's, before it is added and after; what its page says of it;
    /// and テレビを外す, which asks with what waits for it and takes it away.
    @MainActor
    func testTheDemosTelevisionIsRegisteredFromItsSheetAndTakenAwayFromTheSettings() async throws {
        let app = await demo()
        let devices = await app.devices()
        let settings = await app.settings()
        let before = await until(settings.read) { $0.canChoose && $0.recorderSummary.standing == "接続済み" }
        XCTAssertFalse(before.television.added)
        XCTAssertTrue(before.television.facts.isEmpty)
        XCTAssertEqual(before.television.standing, "")
        XCTAssertEqual(before.television.host, "")
        // Each row as the model has it: the demo's recorder by its model and how its link stands, and no television.
        XCTAssertEqual([before.recorderSummary.lead, before.recorderSummary.standing], ["Sony-BDZ · ", "接続済み"])
        XCTAssertFalse(before.recorderSummary.troubled)
        XCTAssertEqual([before.television.summary.lead, before.television.summary.standing], ["", "未設定"])
        XCTAssertFalse(before.television.summary.troubled)
        let noneRead = await settings.tvCapabilities()
        XCTAssertEqual([noneRead.about.count, noneRead.summary.count], [0, 0])
        XCTAssertEqual(noneRead.text, "", "a television none was added was read")

        await devices.search()
        let found = await until(devices.read, tries: 800) { !$0.televisions.isEmpty && !$0.searching }
        let television = try XCTUnwrap(found.televisions.first)
        XCTAssertEqual(television.host, DemoTV.host)
        XCTAssertEqual(television.name, DemoTV.model)
        XCTAssertTrue(television.registers)
        XCTAssertFalse(television.inUse)
        XCTAssertFalse(found.choosing)
        XCTAssertEqual(found.televisionsFooter, SettingsWords.foundTelevisionsFooter(registers: true))

        let sheet = await app.registerTV(host: television.host, connectAtOnce: true, again: false)
        await sheet.appeared()
        let asking = await until(sheet.read) { $0.askingForPIN && !$0.working }
        XCTAssertEqual(asking.title, "テレビを追加")
        XCTAssertEqual(asking.typedHost, DemoTV.host)
        XCTAssertTrue(asking.addressHeld)
        XCTAssertEqual(asking.pressLabel, "登録する")
        XCTAssertTrue(asking.pressHeld, "an empty number could be pressed")
        XCTAssertTrue(asking.pinNote.contains(DemoTV.pin), "the demo's number was not said")
        await sheet.typeHost("192.0.2.99")
        let held = await sheet.read()
        XCTAssertEqual(held.typedHost, DemoTV.host, "the address changed with the PIN asked for")

        await sheet.typePIN("0000", seen: asking.pinSet)
        _ = await until(sheet.read) { !$0.pressHeld }
        await sheet.press()
        let turnedDown = await until(sheet.read) { !$0.message.isEmpty && !$0.working }
        XCTAssertEqual(turnedDown.pin, "")
        XCTAssertGreaterThan(turnedDown.pinSet, asking.pinSet, "the model's emptying the field was not said")
        await sheet.typePIN("9", seen: asking.pinSet)
        let stale = await sheet.read()
        XCTAssertEqual(stale.pin, "", "a keystroke over the number turned down was kept")
        XCTAssertEqual(stale.pinSet, turnedDown.pinSet)

        await sheet.typePIN(DemoTV.pin, seen: turnedDown.pinSet)
        _ = await until(sheet.read) { $0.pin == DemoTV.pin }
        await sheet.press()
        _ = await until(sheet.read) { $0.done }
        await sheet.closed()

        let added = await until(settings.read) {
            $0.television.standing == "接続済み" && $0.television.summary.lead == DemoTV.model + " · "
        }
        XCTAssertTrue(added.television.added)
        XCTAssertTrue(added.television.facts.contains { $0.label == "機種" && $0.value == DemoTV.model })
        XCTAssertEqual(added.television.host, DemoTV.host)
        XCTAssertEqual(added.television.summary.standing, "接続済み")
        XCTAssertFalse(added.television.summary.troubled)
        XCTAssertFalse(added.recorderSummary.troubled)
        XCTAssertFalse(added.television.offersRegistering)
        XCTAssertFalse(added.television.offersReconnect)
        XCTAssertFalse(added.television.offersTheHelper, "the demo's television was offered a helper")
        XCTAssertEqual(added.televisions.first?.inUse, true)
        XCTAssertEqual(added.televisions.first?.registers, false, "a found television could be tapped with one added")
        XCTAssertEqual(added.televisionsFooter, SettingsWords.foundTelevisionsFooter(registers: false))
        let listed = await until(devices.read) { $0.televisions.first?.inUse == true }
        XCTAssertEqual(listed.televisionsFooter, SettingsWords.foundTelevisionsFooter(registers: false))
        // What the part says of the television, in its labels and by the model's rules: the disk as the recorder's
        // disks are said, and the helper's value though the demo's television has none to offer.
        let said = await until(settings.read) {
            $0.television.facts.contains { $0.label == TVSettingsState.storageLabel }
        }
        let part = TVSettingsState(model: app.model)
        XCTAssertEqual(said.television.facts.map(\.label), ["機種", "USB ハードディスク"])
        XCTAssertEqual(said.television.facts.map(\.value), [part.productName, part.storageLine].compactMap { $0 })
        XCTAssertEqual(said.television.standing, part.standing)
        XCTAssertEqual(said.television.helperShown, part.helperShown)
        XCTAssertEqual(said.television.noTelevisionFooter, TVSettingsState.noTelevisionFooter(inDemo: true))

        // 対応状況を調べる: what the television is and what it can do, as rows in the device's words, and the whole as
        // text to copy, as the model reads them of it -- here with the registration, so its reads were tried.
        let capabilities = await settings.tvCapabilities()
        let read = await app.model.tvCapabilities(at: DemoTV.host)
        XCTAssertEqual(capabilities.about.map(\.label), ["機種", "電源"])
        XCTAssertEqual(capabilities.about.map(\.value), read.about.map(\.value))
        XCTAssertEqual(capabilities.summary.map(\.label), read.summary.map(\.label))
        XCTAssertEqual(capabilities.summary.map(\.value), read.summary.map(\.value))
        XCTAssertEqual(capabilities.summary.map(\.note), read.summary.map { $0.note ?? "" })
        XCTAssertEqual(capabilities.summary.first.map { [$0.value, $0.note] }, ["読めます", "getScheduleList 1.1"])
        XCTAssertTrue(capabilities.text.hasPrefix("RecBridge 0.1 (1)\n機種: \(DemoTV.model)"), capabilities.text)
        XCTAssertTrue(capabilities.text.contains(read.summary.map(\.said).joined(separator: "\n")), capabilities.text)
        XCTAssertTrue(capabilities.text.contains("\n読み取りの試し（"), capabilities.text)

        // Something said in red on its page -- here why 外す left it in place -- draws its row's standing as a problem.
        app.model.whyTheTelevisionStays = "外せませんでした"
        let troubled = await until(settings.read) { $0.television.summary.troubled }
        XCTAssertEqual(troubled.television.footer, part.footer)
        XCTAssertEqual(troubled.television.summary.standing, "接続済み")
        XCTAssertFalse(troubled.recorderSummary.troubled, "the television's problem was drawn on the recorder's row")
        app.model.whyTheTelevisionStays = nil
        _ = await until(settings.read) { !$0.television.summary.troubled && $0.television.footer.isEmpty }

        await settings.removeTV()
        let asked = await until(settings.read) { $0.television.asksToRemove }
        XCTAssertTrue(asked.television.removalMessage.hasPrefix("この端末から、テレビのアドレスと登録を消します。"))
        await settings.removalClosed()
        let kept = await until(settings.read) { !$0.television.asksToRemove }
        XCTAssertTrue(kept.television.added, "closing the question took the television away")
        await settings.confirmRemovingTV()
        let still = await settings.read()
        XCTAssertTrue(still.television.added, "外す went through with no question up")
        await settings.removeTV()
        _ = await until(settings.read) { $0.television.asksToRemove }
        await settings.confirmRemovingTV()
        let removed = await until(settings.read) { !$0.television.added }
        XCTAssertFalse(removed.television.asksToRemove)
        XCTAssertTrue(removed.demo)
        XCTAssertEqual([removed.television.summary.lead, removed.television.summary.standing], ["", "未設定"])
        XCTAssertEqual(removed.television.host, "")
    }

    /// The television's part says what depends on what the model holds, with none added -- what it says of a television
    /// added is held above -- in the model's words (`TVSettingsState`).
    @MainActor
    func testTheTelevisionsPartSaysTheModelsWordsWithNoneAdded() async throws {
        let app = await demo()
        let settings = await app.settings()
        let none = await until(settings.read) { $0.canChoose }.television
        XCTAssertFalse(none.added)
        XCTAssertEqual(none.noTelevisionFooter, TVSettingsState.noTelevisionFooter(inDemo: true))
    }

    /// The television's words that never change, as Kotlin keeps them, are the model's: the part's
    /// (`TVSettingsState`), the sheets' (`TVRegisterState`, `HelperRegisterState`) and the capabilities page's
    /// (`TVCapabilitiesWords`).
    @MainActor
    func testTheTelevisionsWordsAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.televisionWords()
        XCTAssertEqual([words.heading, words.standingLabel, words.factsHeading, words.linkHeading,
                        words.capabilitiesLabel, words.registerLabel, words.reconnectLabel,
                        words.helperLabel, words.helperRegistrationLabel, words.forgetHelperLabel,
                        words.registerHelperLabel, words.removeLabel,
                        words.removalQuestion, words.confirmRemovingLabel, words.cancelRemovingLabel, words.addLabel],
                       [TVSettingsState.heading, TVSettingsState.standingLabel, TVSettingsState.factsHeading,
                        TVSettingsState.linkHeading, TVSettingsState.capabilitiesLabel, TVSettingsState.registerLabel,
                        TVSettingsState.reconnectLabel, TVSettingsState.helperLabel,
                        TVSettingsState.helperRegistrationLabel, TVSettingsState.forgetHelperLabel,
                        TVSettingsState.registerHelperLabel, TVSettingsState.removeLabel,
                        TVSettingsState.removalQuestion, TVSettingsState.confirmRemovingLabel, SheetWords.cancelLabel,
                        TVSettingsState.addLabel])
        // The address's label on the television's page is the sheet's field's, the same word.
        XCTAssertEqual([words.hostLabel, words.hostPlaceholder, words.hostNote, words.pinPlaceholder],
                       [TVRegisterState.hostLabel, TVRegisterState.hostPlaceholder, TVRegisterState.hostNote,
                        TVRegisterState.pinPlaceholder])
        XCTAssertEqual(words.hostLabel, TVSettingsState.hostLabel)
        XCTAssertEqual([words.helperSheetTitle, words.codePlaceholder, words.codeNote, words.instructionsNote,
                        words.instructionsLink, words.instructionsURL, words.helperPressLabel],
                       [HelperRegisterState.sheetTitle, HelperRegisterState.codePlaceholder,
                        HelperRegisterState.codeNote, HelperRegisterState.instructionsNote,
                        HelperRegisterState.instructionsLink, HelperRegisterState.instructionsURL,
                        HelperRegisterState.pressLabel])
        XCTAssertEqual([words.capabilitiesTitle, words.capabilitiesCheckLabel, words.capabilitiesFooter,
                        words.capabilitiesCopyLabel],
                       [TVCapabilitiesWords.title, TVCapabilitiesWords.checkLabel, TVCapabilitiesWords.footer,
                        TVCapabilitiesWords.copyLabel])
    }

    /// A found recorder's second line is the model's (`SettingsWords.foundRecorderDetails`).
    @MainActor
    func testAFoundRecordersDetailsAreTheModels() async throws {
        let app = await demo()
        let devices = await app.devices()
        await devices.search()
        let found = await until(devices.read, tries: 800) { !$0.recorders.isEmpty && !$0.searching }
        XCTAssertEqual(found.recorders.map(\.details), app.model.found.map(SettingsWords.foundRecorderDetails))
    }

    /// The television's registration and the helper's token are kept in files of the folder that never leaves the
    /// device, sealed: read back as written, never on file as they were written, gone once removed, and a file that
    /// does not open -- one written unsealed among them -- or that does not read as one is none. With no sealer, or a
    /// seal that fails, nothing is written.
    func testTheRegistrationIsKeptSealedInTheFolderThatStaysOnTheDevice() throws {
        let kept = folder.appendingPathComponent("kept")
        let registration = TVCredentials(clientID: "BDBridge:kept", cookie: "cookie-kept", cookieReceived: Date(),
                                         cookieMaxAge: 1_209_600)

        let unsealed = KeptSeal()
        KeptTVCredentials(folder: kept, seal: unsealed).save(registration)
        KeptTVHelperToken(folder: kept, seal: unsealed).save("token-kept")
        XCTAssertFalse(FileManager.default.fileExists(atPath: KeptTVCredentials(folder: kept).file.path),
                       "a registration was written with no sealer")
        XCTAssertFalse(FileManager.default.fileExists(atPath: KeptTVHelperToken(folder: kept).file.path),
                       "a token was written with no sealer")

        let seal = KeptSeal()
        seal.set(MarkedSealer())
        let credentials = KeptTVCredentials(folder: kept, seal: seal)
        XCTAssertNil(credentials.load())
        credentials.save(registration)
        XCTAssertEqual(KeptTVCredentials(folder: kept, seal: seal).load(), registration, "not read back as written")
        let onFile = try String(contentsOf: credentials.file, encoding: .utf8)
        XCTAssertFalse(onFile.contains("cookie-kept"), "the registration is on file as it was written")
        credentials.remove()
        XCTAssertNil(credentials.load())
        try JSONEncoder().encode(registration).write(to: credentials.file)
        XCTAssertNil(credentials.load(), "a registration written unsealed read as one")
        try Data(MarkedSealer().seal("not a registration")!.utf8).write(to: credentials.file)
        XCTAssertNil(credentials.load(), "a file that is no registration read as one")

        let token = KeptTVHelperToken(folder: kept, seal: seal)
        XCTAssertNil(token.load())
        token.save("token-kept")
        XCTAssertEqual(KeptTVHelperToken(folder: kept, seal: seal).load(), "token-kept")
        XCTAssertFalse(try String(contentsOf: token.file, encoding: .utf8).contains("token-kept"),
                       "the token is on file as it was written")
        token.remove()
        XCTAssertNil(token.load())
        try Data("token-kept".utf8).write(to: token.file)
        XCTAssertNil(token.load(), "a token written unsealed read as one")

        seal.set(FailingSealer())
        token.save("another")
        XCTAssertEqual(try String(contentsOf: token.file, encoding: .utf8), "token-kept",
                       "a seal that failed wrote over the token's file")
        let before = try Data(contentsOf: credentials.file)
        credentials.save(registration)
        XCTAssertEqual(try Data(contentsOf: credentials.file), before, "a seal that failed wrote over the registration")
    }

    /// A file read again as it was opens without asking the sealer again; one written over is opened anew, and so is
    /// everything once another sealer is handed over.
    func testAFileReadAgainAsItWasAsksTheSealerNothing() throws {
        let kept = folder.appendingPathComponent("kept")
        let counting = CountingSealer()
        let seal = KeptSeal()
        seal.set(counting)
        let token = KeptTVHelperToken(folder: kept, seal: seal)
        token.save("first")
        XCTAssertEqual(token.load(), "first")
        XCTAssertEqual(token.load(), "first")
        XCTAssertEqual(counting.opens, 0, "what was just sealed was opened again")

        try Data(MarkedSealer().seal("second")!.utf8).write(to: token.file)
        XCTAssertEqual(token.load(), "second", "a file written over read as it was before")
        XCTAssertEqual(token.load(), "second")
        XCTAssertEqual(counting.opens, 1)

        seal.set(counting)
        XCTAssertEqual(token.load(), "second")
        XCTAssertEqual(counting.opens, 2, "what was opened stayed through another sealer")
    }

    /// A station hidden, moved and put back, as the guide then shows them; kept in the cache, so that the list read
    /// again has them as they were left.
    @MainActor
    func testTheStationsAreHiddenMovedAndPutBack() async throws {
        let app = await demo()
        let guide = app.guide()
        _ = await until(guide.read) { $0.shows == .programmes }
        let channels = await app.channels()
        defer { Task { await channels.closed() } }
        let listed = await until(channels.read) { $0.loaded && $0.stations.count >= 3 }
        XCTAssertEqual(listed.broadcasting, "td")
        XCTAssertFalse(listed.customised)
        XCTAssertEqual(listed.footer, ChannelsState.footer)
        // The reset's words come with the screen, naming the device that gives the guide: the demo's recorder.
        XCTAssertEqual([listed.resetLabel, listed.resetQuestion, listed.confirmResetLabel],
                       ["レコーダーの順に戻して、すべて表示", "地上デジタルの局をすべて表示して、レコーダーの順に戻しますか？",
                        "レコーダーの順に戻す"])
        XCTAssertTrue(listed.types.contains { $0.code == "bs" })
        XCTAssertNil(listed.asked)
        let first = listed.stations[0], third = listed.stations[2]

        await channels.show(first.id, false)
        let hidden = await until(channels.read) { !$0.stations[0].shown }
        XCTAssertTrue(hidden.customised)
        _ = await until(guide.read) { shown in !shown.stations.contains { $0.name == first.name } }

        let movedDown = await channels.move(first.id, from: 0, to: 2)
        XCTAssertTrue(movedDown)
        let moved = await until(channels.read) { $0.stations[2].id == first.id }
        XCTAssertEqual(moved.stations[1].id, third.id)
        // A move for a list that has changed since -- the station is no longer where the drag began -- is refused.
        let stale = await channels.move(first.id, from: 0, to: 1)
        XCTAssertFalse(stale)
        // In the cache once the window's saves are done, each after the one before it: the list read again is
        // read from there.
        _ = await until({ (try? await app.model.channelsToArrange(broadcasting: "td"))?.map(\.id) ?? [] }, tries: 800) {
            $0 == moved.stations.map(\.id)
        }
        let again = await app.channels()
        defer { Task { await again.closed() } }
        let reread = await until(again.read) { $0.loaded && !$0.stations.isEmpty }
        XCTAssertEqual(reread.stations.map(\.id), moved.stations.map(\.id), "the order was not kept")
        let movedUp = await channels.move(first.id, from: 2, to: 0)
        XCTAssertTrue(movedUp)
        let up = await until(channels.read) { $0.stations[0].id == first.id }
        XCTAssertEqual(up.stations.map(\.id), listed.stations.map(\.id), "moved back up, the order is the first")

        await channels.reset()
        let back = await until(channels.read) { !$0.customised }
        XCTAssertEqual(back.stations.map(\.id), listed.stations.map(\.id))
        XCTAssertTrue(back.stations.allSatisfy(\.shown))

        await channels.choose("bs")
        let bs = await until(channels.read) { $0.broadcasting == "bs" && $0.stations.first?.id.hasPrefix("bs") == true }
        XCTAssertFalse(bs.stations.isEmpty)
        await channels.choose("none of them")
        let still = await channels.read()
        XCTAssertEqual(still.broadcasting, "bs")
    }
}

// MARK: - the grid

extension AndroidBridgeTests {
    /// The guide turned to the grid, as the iOS screen turns it: kept under the iOS key, so that another model on the
    /// same files opens on it; the type in the heading whatever the list is narrowed to; every station's programmes
    /// in columns of the stations that have any, in the reader's order, and none in the list's place.
    @MainActor
    func testTheGuideTurnsToTheGridAndIsKeptSo() async throws {
        let app = await demo()
        let guide = app.guide()
        let list = await until(guide.read) { $0.shows == .programmes }
        XCTAssertFalse(list.grid, "the list, until the reader turns it")
        XCTAssertEqual(list.modeLabel, AppModel.guideModeLabel(grid: false))
        XCTAssertTrue(list.layout.columns.isEmpty)
        let station = try XCTUnwrap(list.stations.last)
        await guide.chooseStation(station.serviceID)
        _ = await until(guide.read) { $0.heading == station.name }

        await guide.showAs(grid: true)
        let shown = await until(guide.read) { $0.grid && !$0.layout.columns.isEmpty }
        XCTAssertEqual(shown.shows, .programmes)
        XCTAssertEqual(shown.modeLabel, AppModel.guideModeLabel(grid: true))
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

// MARK: - the remote

extension AndroidBridgeTests {
    /// The remote's window on `app`'s model, its power read again a moment after the power's button rather than the
    /// three seconds the app gives a device, and a television's every `poll` rather than every five seconds
    /// (`RemoteState.init(model:settle:poll:)`).
    @MainActor
    private func remote(_ app: RecBridgeApp, poll: Duration = .seconds(5)) -> RemoteWindow {
        RemoteWindow(RemoteState(model: app.model, settle: .milliseconds(200), poll: poll))
    }

    /// A block's kind, as the window names it.
    private func kind(_ block: RemoteBlock) -> RemoteKeysKind {
        switch block {
        case .row: .row
        case .pad: .pad
        case .grid: .grid
        }
    }

    /// The round button is offered once there is a device to open the remote for, the demo's recorder among them, and
    /// is named as the model names the remote.
    @MainActor
    func testTheRemotesButtonIsOfferedOnceThereIsARecorder() async throws {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path,
                                    version: "0.1 (1)")
        await app.start()
        let offer = app.remoteOffer()
        let none = await offer.read()
        XCTAssertFalse(none.offered, "the remote was offered with no device to open it for")
        XCTAssertEqual(none.label, RemoteState.title)
        await app.devices().enterDemo()
        let offered = await until(offer.read) { $0.offered }
        XCTAssertEqual(offered.label, RemoteState.title)
    }

    /// The remote opened on the demo's recorder: the one device, so no choice; the three pages in the model's words;
    /// the page's buttons in the model's blocks, words and order, the pad's five as the window keeps them; the power's
    /// apart from the pages; the numbers' grid and the colour buttons with their colours; the question's words; and
    /// nothing said.
    @MainActor
    func testTheRemoteLaysOutTheRecordersButtonsAsTheModelHasThem() async throws {
        let app = await demo()
        let window = remote(app)
        defer { Task { await window.closed() } }
        let shown = await window.read()
        XCTAssertEqual(shown.devices.map(\.code), ["recorder"])
        XCTAssertEqual(shown.devices.map(\.label), [DeviceSlot.recorder.label])
        XCTAssertEqual(shown.device, "recorder")
        XCTAssertEqual(shown.pages.map(\.code), RemotePage.allCases.map(\.rawValue))
        XCTAssertEqual(shown.pages.map(\.label), RemotePage.allCases.map(\.label))
        XCTAssertEqual(shown.page, "basic")

        let basic = window.remote.blocks(on: .basic)
        XCTAssertEqual(shown.blocks.map(\.kind), basic.map(kind))
        let buttons = basic.flatMap(faces(of:))
        let keys = shown.blocks.flatMap(\.keys)
        XCTAssertEqual(keys.map(\.id), buttons.map(\.id))
        XCTAssertEqual(keys.map(\.label), buttons.map(\.label))
        XCTAssertEqual(keys.map(\.spoken), buttons.map(\.spoken))
        XCTAssertEqual(keys.map(\.glyph?.rawValue), buttons.map(\.glyph?.rawValue))
        let pad = try XCTUnwrap(shown.blocks.first { $0.kind == .pad })
        XCTAssertEqual(pad.keys.map(\.id), ["up", "left", "confirm", "right", "down"])

        let power = try XCTUnwrap(window.remote.powerFace)
        XCTAssertNotNil(shown.power)
        XCTAssertEqual(shown.power?.id, power.id)
        XCTAssertEqual(shown.power?.glyph, .power)
        XCTAssertEqual(shown.power?.spoken, power.spoken)
        XCTAssertFalse(keys.contains { $0.id == power.id }, "the power's button was on a page")

        XCTAssertNil(shown.asked)
        let quiet = await until(window.read) { $0.note.isEmpty && !$0.subdued }
        XCTAssertTrue(quiet.progress.isEmpty)
        XCTAssertTrue(quiet.failure.isEmpty)
        XCTAssertFalse(quiet.holdsKeys)

        await window.turnTo("numbers")
        let numbers = await until(window.read) { $0.page == "numbers" }
        let grid = try XCTUnwrap(numbers.blocks.first)
        XCTAssertEqual(grid.kind, .grid)
        XCTAssertEqual(grid.columns, 3)
        XCTAssertEqual(grid.keys.map(\.label), (1...12).map(String.init))
        let colours = try XCTUnwrap(numbers.blocks.first { $0.keys.contains { $0.tint != nil } })
        XCTAssertEqual(colours.keys.map(\.tint), [.blue, .red, .green, .yellow])
        await window.turnTo("nowhere")
        let still = await window.read()
        XCTAssertEqual(still.page, "numbers", "a page the model has not was turned to")
    }

    /// The power's button puts the demo's recorder in standby, which the line says once its power has been read again,
    /// the keys still enabled. A key then asks before the recorder is switched on: キャンセル sends nothing and the key
    /// asks again; 電源を入れる holds the keys, subdued, until the recorder is on, and the line goes. Closed after its
    /// yes, the question is not undone.
    @MainActor
    func testTheRecordersPowerAndTheQuestionBeforeItIsSwitchedOn() async throws {
        let app = await demo()
        let window = remote(app)
        defer { Task { await window.closed() } }
        _ = await until(window.read) { $0.note.isEmpty && !$0.subdued }

        await window.press("power")
        let standby = await until(window.read, tries: 400) { $0.note == RemoteState.recorderInStandby.asABody }
        XCTAssertFalse(standby.subdued, "the keys of a recorder in standby were not enabled")
        XCTAssertEqual(standby.longestStandbyNote, RemoteState.longestStandbyNote.asABody)
        XCTAssertTrue(standby.failure.isEmpty)
        XCTAssertFalse(standby.holdsKeys, "the keys were held for a recorder in standby")

        await window.press("home")
        let asking = await until(window.read, tries: 400) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, "レコーダーの電源を入れますか？")
        XCTAssertEqual(asking.asked?.message, "電源が入ってから、押したボタンを送ります。")
        XCTAssertEqual(asking.asked?.action, "電源を入れる")
        XCTAssertEqual(asking.asked?.destructive, false, "電源を入れる was drawn as a delete")
        XCTAssertEqual(asking.asked?.closing, "キャンセル")
        await window.askClosed()
        let declined = await window.read()
        XCTAssertNil(declined.asked)
        XCTAssertEqual(declined.note, RemoteState.recorderInStandby.asABody, "キャンセル switched the recorder on")
        XCTAssertFalse(declined.subdued)
        await window.press("home")
        _ = await until(window.read, tries: 400) { $0.asked != nil }

        await window.confirmSwitchOn()
        await window.askClosed()
        let switching = await window.read()
        XCTAssertNil(switching.asked)
        XCTAssertTrue(switching.holdsKeys, "a close after 電源を入れる undid it")
        XCTAssertTrue(switching.subdued, "the keys held were not subdued")
        let on = await until(window.read, tries: 2400) { !$0.holdsKeys }
        XCTAssertTrue(on.failure.isEmpty, on.failure)
        XCTAssertTrue(on.note.isEmpty, on.note)
        XCTAssertFalse(on.subdued)

        await window.press("home")
        try await Task.sleep(for: .milliseconds(500))
        let pressed = await window.read()
        XCTAssertNil(pressed.asked, "the recorder was not on after 電源を入れる")
        XCTAssertTrue(pressed.failure.isEmpty, pressed.failure)
    }

    /// With the demo's television added, the remote offers both, the recorder first; turned to the television its
    /// buttons are the television's -- the volume, and not the recorder's オプション -- and its power's button puts it
    /// in standby, which the line says, its other keys subdued, a press of one sending nothing; switched on behind
    /// the remote's back, it has them back by the next read. The choice is the one the next opening is turned to,
    /// and a remote closed reads the television's power no more.
    @MainActor
    func testTheRemoteTurnsToTheDemosTelevision() async throws {
        let app = await demo()
        _ = await app.model.findTV(at: DemoTV.host)
        let asked = await app.model.registerTV(at: DemoTV.host, pin: nil)
        XCTAssertEqual(asked, .pinNeeded)
        let registered = await app.model.registerTV(at: DemoTV.host, pin: DemoTV.pin)
        XCTAssertEqual(registered, .registered)

        let window = remote(app, poll: .milliseconds(100))
        defer { Task { await window.closed() } }
        let both = await until(window.read, tries: 800) { $0.devices.count == 2 }
        XCTAssertEqual(both.devices.map(\.code), ["recorder", "tv"])
        XCTAssertEqual(both.devices.map(\.label), [DeviceSlot.recorder.label, DeviceSlot.tv.label])
        XCTAssertEqual(both.device, "recorder")

        await window.choose("tv")
        let television = await until(window.read, tries: 800) { shown in
            shown.device == "tv" && shown.blocks.flatMap(\.keys).contains { $0.id == "volumeUp" }
        }
        let ids = television.blocks.flatMap(\.keys).map(\.id)
        XCTAssertTrue(ids.contains("volumeDown"))
        XCTAssertTrue(ids.contains("mute"))
        XCTAssertFalse(ids.contains("options"), "the television's remote had the recorder's オプション")
        XCTAssertEqual(ids, window.remote.blocks(on: .basic).flatMap(faces(of:)).map(\.id))
        XCTAssertNotNil(television.power)

        await window.press("power")
        let standby = await until(window.read, tries: 400) { $0.note == RemoteState.televisionInStandby.asABody }
        XCTAssertTrue(standby.subdued, "the keys of a television in standby were enabled")
        await window.press("volumeUp")
        try await Task.sleep(for: .milliseconds(300))
        let pressed = await window.read()
        XCTAssertTrue(pressed.failure.isEmpty && pressed.subdued, "a key of a television in standby came to something")

        // Its power key pressed by other means than this remote, as its own remote would.
        let powerKey = try XCTUnwrap(app.model.tvRemoteKeys.first { $0.name == TVDriver.powerKey })
        let switchedOn = await app.model.press(powerKey)
        XCTAssertEqual(switchedOn, .pressed)
        let back = await until(window.read, tries: 400) { !$0.subdued && $0.note.isEmpty }
        XCTAssertTrue(back.failure.isEmpty, back.failure)

        let next = remote(app)
        let opened = await next.read()
        XCTAssertEqual(opened.device, "tv", "the next opening was not turned to the device chosen")
        await next.closed()

        await window.closed()
        let switchedOff = await app.model.press(powerKey)
        XCTAssertEqual(switchedOff, .pressed)
        try await Task.sleep(for: .milliseconds(600))
        let closed = await window.read()
        XCTAssertFalse(closed.subdued, "the television's power was read once the remote had closed")
    }

    /// Each opening is a remote of its own: what is turned on one is not on the next. A remote closed tells its
    /// listener nothing more.
    @MainActor
    func testEachOpeningIsARemoteOfItsOwn() async throws {
        let app = await demo()
        let first = await app.remote()
        await first.turnTo("more")
        let second = await app.remote()
        let other = await second.read()
        XCTAssertEqual(other.page, "basic", "a page turned on one remote was on the next")

        let listener = Counting()
        first.observe(listener)
        _ = await until({ listener.count }) { $0 >= 1 }
        await first.closed()
        let told = listener.count
        await first.turnTo("numbers")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(listener.count, told, "a remote closed told its listener")
        await second.closed()
    }
}

// MARK: - what the model lets go of

/// A device's lists let go of by the model, the way the app lets them go, and what each window open over them shows
/// after it: the demo ended, which lets go of the recorder's lists (`AppModel.timesForgotten`) and, with the demo's
/// television added, of the television's too; テレビを外す, which lets go of the television's alone
/// (`tvTimesForgotten`). Nothing was set up before the demo, so no recorder follows it. Each window is read as Kotlin
/// reads it, once the model has moved.
extension AndroidBridgeTests {
    /// The demo recorder's reservation of みほんスポーツ中継「サンプルリーグ」 tomorrow and the demo television's of
    /// みほんBS特集　港の一年 two days ahead, which it holds from the start, by their keys in the list.
    private static let recordersRow = "0x00000000000a9436"
    private static let televisionsRow = "tv|recording.1"
    /// A recording on the demo recorder's internal disk that its list offers to delete.
    private static let aRecording = "みほんドキュメント　海の記憶"

    /// The demo ended by its button, once the model is free to change the recorder, as the button waits for it.
    @MainActor
    private func endTheDemo(_ app: RecBridgeApp) async {
        let devices = await app.devices()
        _ = await until(devices.read, tries: 800) { $0.canChoose }
        await devices.leaveDemo()
        _ = await until(devices.read) { !$0.demo }
    }

    /// テレビを外す in the settings, and 外す under its question.
    @MainActor
    private func takeTheTelevisionAway(_ app: RecBridgeApp) async {
        let settings = await app.settings()
        _ = await until(settings.read, tries: 800) { $0.television.added && !$0.television.removeHeld }
        await settings.removeTV()
        _ = await until(settings.read) { $0.television.asksToRemove }
        await settings.confirmRemovingTV()
        _ = await until(settings.read) { !$0.television.added }
    }

    /// The sheet of the programme called `title` that the guide marks `mark`, found by the guide's search on whichever
    /// day it is and opened from its results.
    @MainActor
    private func foundProgrammeSheet(_ title: String, marked mark: String,
                                     _ app: RecBridgeApp) async throws -> ProgrammeSheetWindow {
        let search = await app.search()
        await search.shown(true)
        await search.type(title)
        let found = await until(search.read, tries: 800) { shown in
            shown.programmes.contains { $0.row.title == title && $0.row.mark == mark }
        }
        let hit = try XCTUnwrap(found.programmes.first { $0.row.title == title && $0.row.mark == mark })
        let opening = await search.openProgramme(hit.row.id)
        await search.shown(false)
        return try XCTUnwrap(opening)
    }

    /// A programme of the guide two days ahead, whatever the hour, that nothing holds: one the recorder is offered.
    @MainActor
    private func aProgrammeTwoDaysAhead(_ app: RecBridgeApp) async throws -> GuideRow {
        let guide = app.guide()
        await guide.chooseDay(2)
        let shown = await until(guide.read) { $0.day == 2 && $0.shows == .programmes }
        return try XCTUnwrap(shown.programmes.first { $0.mark.isEmpty })
    }

    /// The reservations' list, the television's read as well, until it has the rows with `keys` and their deletes
    /// are free.
    @MainActor
    private func reservationsListing(_ keys: [String], _ app: RecBridgeApp) async -> ReservationsWindow {
        let list = await app.reservations()
        await list.load()
        await list.loadTV()
        _ = await until({ await self.rows(list) }, tries: 800) { rows in
            keys.allSatisfy { key in rows.contains { $0.id == key && !$0.deleteHeld } }
        }
        return list
    }

    /// The recordings' list, with `aRecording`'s delete asked on it.
    @MainActor
    private func recordingsAsking(_ app: RecBridgeApp) async throws -> RecordingsWindow {
        let recordings = await app.recordings()
        await recordings.load()
        let listed = await until(recordings.read, tries: 800) { shown in
            shown.rows.contains { $0.title == Self.aRecording && $0.swipe == .delete && !$0.held }
        }
        let row = try XCTUnwrap(listed.rows.first { $0.title == Self.aRecording })
        await recordings.delete(row.id)
        let asking = await until(recordings.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, "この録画を削除しますか？")
        return recordings
    }

    /// The sheets open over the recorder's rows close as its lists are let go of: a reservation's; a recording's, with
    /// the question before its delete up, under which a recording gone from the list does not close it by itself;
    /// and a programme's page.
    @MainActor
    func testTheSheetsOverTheRecordersRowsCloseAsItsListsAreLetGoOf() async throws {
        let app = await demo()
        let list = await reservationsListing([Self.recordersRow], app)
        let reservationOpening = await list.open(Self.recordersRow)
        let reservation = try XCTUnwrap(reservationOpening)
        defer { Task { await reservation.closed() } }
        let opened = await until(reservation.read, tries: 800) { !$0.buttonsHeld }
        XCTAssertFalse(opened.onTelevision)

        let recordings = await app.recordings()
        await recordings.load()
        let listed = await until(recordings.read, tries: 800) { shown in
            shown.rows.contains { $0.title == Self.aRecording }
        }
        let row = try XCTUnwrap(listed.rows.first { $0.title == Self.aRecording })
        let recordingOpening = await recordings.open(row.id)
        let recording = try XCTUnwrap(recordingOpening)
        defer { Task { await recording.closed() } }
        _ = await until(recording.read, tries: 800) { !$0.deleteHeld }
        await recording.delete()
        let asking = await until(recording.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, "この録画を削除しますか？")

        await recordings.chooseMode("groups")
        let grouped = await until(recordings.read) { !$0.groups.isEmpty }
        let group = try XCTUnwrap(grouped.groups.first)
        let pageOpening = await recordings.openGroup(group.id)
        let page = try XCTUnwrap(pageOpening)
        defer { Task { await page.closed() } }

        let reservationBefore = await reservation.read()
        let recordingBefore = await recording.read()
        let pageBefore = await page.read()
        XCTAssertEqual([reservationBefore.done, recordingBefore.done, pageBefore.done], [false, false, false])

        await endTheDemo(app)
        let reservationAfter = await until(reservation.read) { $0.done }
        XCTAssertTrue(reservationAfter.done, "the reservation's sheet stayed over a recorder let go of")
        let recordingAfter = await until(recording.read) { $0.done }
        XCTAssertTrue(recordingAfter.done, "the recording's sheet stayed under its question")
        let pageAfter = await until(page.read) { $0.done }
        XCTAssertTrue(pageAfter.done, "the programme's page stayed over a recorder let go of")
    }

    /// A row picked for deletion on each of the recorder's lists -- the reservations', the recordings' and the keyword
    /// conditions' -- is let go of with the recorder's lists, and its question goes.
    @MainActor
    func testARowPickedOnEachListIsLetGoOfWithTheRecordersLists() async throws {
        let app = await demo()
        let reservations = await reservationsListing([Self.recordersRow], app)
        await reservations.delete(Self.recordersRow)
        let reservation = await until(reservations.read) { $0.asked != nil }
        XCTAssertEqual(reservation.asked?.title, "この予約を削除しますか？")
        XCTAssertEqual(reservation.asked?.key, "confirm-0x00000000000a9436")

        let recordings = try await recordingsAsking(app)

        let conditions = await app.conditions()
        defer { Task { await conditions.closed() } }
        await conditions.load()
        let rules = await until(conditions.read, tries: 800) { !$0.rows.isEmpty && !$0.deleteHeld }
        let rule = try XCTUnwrap(rules.rows.first)
        await conditions.delete(rule.id)
        let condition = await until(conditions.read) { $0.asked != nil }
        XCTAssertEqual(condition.asked?.title, "この条件を削除しますか？")

        await endTheDemo(app)
        let reservationsAfter = await until(reservations.read) { $0.asked == nil }
        XCTAssertNil(reservationsAfter.asked, "the reservation picked stayed with the recorder let go of")
        let recordingsAfter = await until(recordings.read) { $0.asked == nil }
        XCTAssertNil(recordingsAfter.asked, "the recording picked stayed with the recorder let go of")
        let conditionsAfter = await until(conditions.read) { $0.asked == nil }
        XCTAssertNil(conditionsAfter.asked, "the condition picked stayed with the recorder let go of")
    }

    /// The programme's sheet lets go of the recorder's reservation picked for deletion as the recorder's lists are let
    /// go of, and stays open: the programme is the broadcast's.
    @MainActor
    func testTheProgrammesSheetLetsGoOfTheRecordersReservationPickedAndStaysOpen() async throws {
        let app = await demo()
        let sheet = try await foundProgrammeSheet("みほんスポーツ中継「サンプルリーグ」", marked: "予約", app)
        defer { Task { await sheet.closed() } }
        _ = await until(sheet.read, tries: 800) { $0.recorders?.deleteHeld == false && !$0.held }
        await sheet.delete("recorder")
        let asking = await until(sheet.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, "この予約を削除しますか？")

        await endTheDemo(app)
        let after = await until(sheet.read) { $0.asked == nil }
        XCTAssertNil(after.asked, "the reservation picked stayed with the recorder let go of")
        XCTAssertNil(after.recorders)
        XCTAssertFalse(after.done, "the programme's sheet closed with the recorder's lists")
    }

    /// The question before a reservation on the recorder goes with the recorder's lists where it names the USB disk,
    /// a disk of the recorder let go of. One naming the internal disk stays, and with no recorder after the demo is
    /// asked as keeping the reservation on this device.
    @MainActor
    func testAQuestionNamingTheUSBDiskGoesWithTheRecorderAndOneNamingTheInternalDiskStays() async throws {
        let app = await demo()
        let programme = try await aProgrammeTwoDaysAhead(app)
        let usbOpening = await app.guide().open(programme.id)
        let onUSB = try XCTUnwrap(usbOpening)
        defer { Task { await onUSB.closed() } }
        let internalOpening = await app.guide().open(programme.id)
        let onInternal = try XCTUnwrap(internalOpening)
        defer { Task { await onInternal.closed() } }
        for window in [onUSB, onInternal] {
            let offered = await until(window.read, tries: 800) { shown in
                shown.offer == .recorder && !shown.reserveHeld && !shown.checking && !shown.conflictsLine.isEmpty
            }
            XCTAssertEqual(offered.disks.map(\.code), ["HDD", "USBHDD"])
        }

        await onUSB.chooseDisk("USBHDD")
        _ = await until(onUSB.read, tries: 800) { $0.disk == "USBHDD" && !$0.reserveHeld && !$0.checking }
        await onUSB.reserve()
        let naming = await until(onUSB.read) { $0.asked != nil }
        XCTAssertEqual(naming.asked?.title, "この番組を録画予約しますか？")
        await onInternal.reserve()
        let internalAsking = await until(onInternal.read) { $0.asked != nil }
        XCTAssertEqual(internalAsking.asked?.title, "この番組を録画予約しますか？")

        await endTheDemo(app)
        let usbAfter = await until(onUSB.read) { $0.asked == nil }
        XCTAssertNil(usbAfter.asked, "the question naming the USB disk stayed")
        XCTAssertFalse(usbAfter.done)
        // The clashes answered go in the same step that would take the question, so that the question is read after
        // the sheet has let go of the recorder's lists, whichever of the two changes the sheet on the USB disk took.
        let internalAfter = await until(onInternal.read) { shown in
            shown.conflictsLine.isEmpty && shown.asked?.title == "この番組を送信待ちにしますか？"
        }
        XCTAssertNotNil(internalAfter.asked, "the question naming the internal disk went")
        XCTAssertEqual(internalAfter.asked?.title, "この番組を送信待ちにしますか？")
        XCTAssertFalse(internalAfter.done)
    }

    /// The recorder's answer of what a reservation would clash with goes with its lists, and a recorder attached
    /// after that is asked again by the sheet still open: here the demo's, as the demo is entered again.
    @MainActor
    func testTheProgrammesSheetAsksARecorderAttachedAgainWhatItWouldClashWith() async throws {
        let app = await demo()
        let programme = try await aProgrammeTwoDaysAhead(app)
        let opening = await app.guide().open(programme.id)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        let asked = await until(sheet.read, tries: 800) { !$0.checking && !$0.conflictsLine.isEmpty }
        XCTAssertEqual(asked.conflictsLine, "時間が重なる予約はありません")

        await endTheDemo(app)
        let letGo = await until(sheet.read) { $0.conflictsLine.isEmpty }
        XCTAssertEqual(letGo.conflictsLine, "")

        let devices = await app.devices()
        _ = await until(devices.read) { $0.canChoose }
        await devices.enterDemo()
        let again = await until(sheet.read, tries: 800) { !$0.checking && !$0.conflictsLine.isEmpty }
        XCTAssertEqual(again.conflictsLine, "時間が重なる予約はありません")
    }

    /// What is open over the television's rows is let go of with the television as it is taken away: a reservation's
    /// sheet closes, the list's row picked for deletion goes, and so does the television's reservation picked on the
    /// programme's sheet, which stays open.
    @MainActor
    func testWhatIsOpenOverTheTelevisionsRowsIsLetGoOfWithTheTelevision() async throws {
        let app = await demoWithItsTelevision()
        let list = await reservationsListing([Self.televisionsRow], app)
        let opening = await list.open(Self.televisionsRow)
        let reservation = try XCTUnwrap(opening)
        defer { Task { await reservation.closed() } }
        let opened = await until(reservation.read, tries: 800) { !$0.buttonsHeld }
        XCTAssertTrue(opened.onTelevision)
        XCTAssertFalse(opened.done)

        await list.delete(Self.televisionsRow)
        let picked = await until(list.read) { $0.asked != nil }
        XCTAssertEqual(picked.asked?.key, "confirm-tv|recording.1")

        let programme = try await foundProgrammeSheet("みほんBS特集　港の一年", marked: "予約", app)
        defer { Task { await programme.closed() } }
        _ = await until(programme.read, tries: 800) { $0.televisions?.deleteHeld == false && !$0.held }
        await programme.delete("tv")
        let asking = await until(programme.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, "この予約を削除しますか？")

        await takeTheTelevisionAway(app)
        let closed = await until(reservation.read) { $0.done }
        XCTAssertTrue(closed.done, "the reservation's sheet stayed over a television taken away")
        let listed = await until(list.read) { $0.asked == nil }
        XCTAssertNil(listed.asked, "the television's row picked stayed")
        let after = await until(programme.read) { $0.asked == nil }
        XCTAssertNil(after.asked, "the television's reservation picked stayed")
        XCTAssertNil(after.televisions)
        XCTAssertFalse(after.done, "the programme's sheet closed with the television")
    }

    /// What is open over the recorder's rows stays as the television is taken away: a reservation's sheet, the rows
    /// picked for deletion on the reservations' and the recordings' lists, and the recorder's reservation picked on
    /// the programme's sheet. Read once a sheet over the television's row has closed, which the same going closes.
    @MainActor
    func testWhatIsOpenOverTheRecordersRowsStaysAsTheTelevisionGoes() async throws {
        let app = await demoWithItsTelevision()
        let list = await reservationsListing([Self.recordersRow, Self.televisionsRow], app)
        let recordersOpening = await list.open(Self.recordersRow)
        let recorders = try XCTUnwrap(recordersOpening)
        defer { Task { await recorders.closed() } }
        _ = await until(recorders.read, tries: 800) { !$0.buttonsHeld }
        let televisionsOpening = await list.open(Self.televisionsRow)
        let televisions = try XCTUnwrap(televisionsOpening)
        defer { Task { await televisions.closed() } }
        _ = await until(televisions.read, tries: 800) { !$0.buttonsHeld }

        await list.delete(Self.recordersRow)
        _ = await until(list.read) { $0.asked != nil }
        let recordings = try await recordingsAsking(app)
        let programme = try await foundProgrammeSheet("みほんスポーツ中継「サンプルリーグ」", marked: "予約", app)
        defer { Task { await programme.closed() } }
        _ = await until(programme.read, tries: 800) { $0.recorders?.deleteHeld == false && !$0.held }
        await programme.delete("recorder")
        _ = await until(programme.read) { $0.asked != nil }

        await takeTheTelevisionAway(app)
        _ = await until(televisions.read) { $0.done }
        let recordersAfter = await recorders.read()
        XCTAssertFalse(recordersAfter.done, "the recorder's reservation's sheet closed with the television")
        let listed = await list.read()
        XCTAssertNotNil(listed.asked, "the recorder's row picked went with the television")
        XCTAssertEqual(listed.asked?.key, "confirm-0x00000000000a9436")
        let recordingsAfter = await recordings.read()
        XCTAssertNotNil(recordingsAfter.asked, "the recorder's recording picked went with the television")
        XCTAssertEqual(recordingsAfter.asked?.title, "この録画を削除しますか？")
        XCTAssertTrue(recordingsAfter.asked?.message.hasPrefix(Self.aRecording) == true,
                      recordingsAfter.asked?.message ?? "")
        let programmeAfter = await programme.read()
        XCTAssertNotNil(programmeAfter.asked, "the recorder's reservation picked went with the television")
        XCTAssertEqual(programmeAfter.asked?.title, "この予約を削除しますか？")
    }

    /// The settings' fields follow the address and the MAC the model sets itself, rather than what was typed: the
    /// demo's as it is entered, and none as it is left, each count moving once for each. A window made in the demo
    /// starts at them once its screen has appeared, as Kotlin tells it.
    @MainActor
    func testTheSettingsFieldsFollowTheAddressAndTheMACTheModelSets() async throws {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path,
                                    version: "0.1 (1)")
        await app.start()
        let settings = await app.settings()
        await settings.appeared()
        let none = await settings.read()
        XCTAssertEqual([none.typedHost, none.typedMac], ["", ""])
        XCTAssertEqual([none.hostSet, none.macSet], [0, 0])

        await settings.enterDemo()
        let entered = await until(settings.read, tries: 800) { shown in
            shown.typedHost == "192.0.2.63" && shown.typedMac == "f8:4e:17:00:00:00"
        }
        XCTAssertEqual([entered.hostSet, entered.macSet], [1, 1])

        let another = await app.settings()
        await another.appeared()
        let started = await another.read()
        XCTAssertEqual([started.typedHost, started.typedMac], ["192.0.2.63", "f8:4e:17:00:00:00"])
        XCTAssertEqual([started.hostSet, started.macSet], [1, 1])

        _ = await until(settings.read, tries: 800) { $0.canChoose }
        await settings.leaveDemo()
        let left = await until(settings.read, tries: 800) { shown in
            !shown.demo && shown.typedHost.isEmpty && shown.typedMac.isEmpty
        }
        XCTAssertEqual([left.hostSet, left.macSet], [2, 2])
        let anotherLeft = await until(another.read) { $0.typedHost.isEmpty && $0.typedMac.isEmpty }
        XCTAssertEqual([anotherLeft.hostSet, anotherLeft.macSet], [2, 2])
    }
}

/// A sealer for the tests: marks the text and turns it round, so that nothing is on file as it was given and only what
/// it sealed opens. Not a cipher: the Keystore's is Kotlin's (Kept.kt), tried on a device.
private struct MarkedSealer: KeptSealer {
    func seal(_ text: String) -> String? { "sealed:" + String(text.reversed()) }
    func open(_ sealed: String) -> String? {
        sealed.hasPrefix("sealed:") ? String(sealed.dropFirst("sealed:".count).reversed()) : nil
    }
}

/// The marking sealer, counting what it is asked to open.
private final class CountingSealer: KeptSealer, @unchecked Sendable {
    private(set) var opens = 0
    func seal(_ text: String) -> String? { MarkedSealer().seal(text) }
    func open(_ sealed: String) -> String? {
        opens += 1
        return MarkedSealer().open(sealed)
    }
}

/// A sealer whose every seal fails, as a Keystore that cannot be reached would.
private struct FailingSealer: KeptSealer {
    func seal(_ text: String) -> String? { nil }
    func open(_ sealed: String) -> String? { nil }
}
