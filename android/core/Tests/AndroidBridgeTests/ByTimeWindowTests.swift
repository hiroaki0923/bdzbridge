import Foundation
import Observation
@testable import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// A reservation by time over the windows: made from the sheet that reserves by time, its start and end changed from
/// its own sheet, the times as they cross to Kotlin's pickers and back, what a start that passes does to either sheet,
/// and where the way to the sheet is offered. What the times go by is the model's, held in its own tests
/// (`ByTimeSheetTests`, `ReservationSheetTimesTests`).
final class ByTimeWindowTests: WindowTestCase {
    /// Midnight in UTC of Monday 24 October 2033, as a date picker names the day, and half past midnight on it in
    /// Japan, which is still the 23rd in UTC and west of it.
    private static let the24th: Int64 = 2_013_724_800_000
    private static let halfPastMidnight = Date(timeIntervalSince1970: 2_013_694_200)
    private static let day: Int64 = 24 * 3600 * 1000

    /// The same app over a clock that stands until the test turns it, so that no minute turns by itself between a
    /// turn and what is read after it.
    @MainActor
    private func withAStandingClock(_ app: RecBridgeApp) -> RecBridgeApp {
        RecBridgeApp(model: app.model, guideState: app.guideState, clock: MinuteClock(runs: false),
                     version: app.version, tiles: app.tiles, network: app.network)
    }

    /// An app with nothing set up and not in the demo, not started: nothing of it asks anything of a device. On files
    /// of its own, so that a demo beside it knows nothing of an address given to it.
    @MainActor
    private func bare() -> RecBridgeApp {
        let files = folder.appendingPathComponent("bare")
        return RecBridgeApp.made(files: files.path, kept: files.appendingPathComponent("kept").path, version: "0.1 (1)")
    }

    /// A station of 地上デジタル that neither device holds a reservation on, so that nothing is asked of an overlap.
    @MainActor
    private func aFreeStation(_ app: RecBridgeApp, among stations: [Labelled]) throws -> Labelled {
        let taken = Set((app.model.reservations + (app.model.tvHost?.reservations ?? [])).map { "\($0.serviceID)" })
        return try XCTUnwrap(stations.first { !taken.contains($0.code) }, "every station has a reservation")
    }

    /// The sheet that reserves by time, its stations read, on a station nothing is held on, from half past midnight on
    /// the 24th for an hour.
    @MainActor
    private func aSheet(_ app: RecBridgeApp) async throws -> (ByTimeSheetWindow, Labelled) {
        let sheet = await app.reserveByTime()
        let opened = await until(sheet.read) { !$0.stations.isEmpty }
        let station = try aFreeStation(app, among: opened.stations)
        await sheet.chooseStation(station.code)
        await sheet.chooseStartDay(Self.the24th)
        await sheet.chooseStartTime(hour: 0, minute: 30)
        await sheet.chooseEnd(hour: 1, minute: 30)
        return (sheet, station)
    }

    /// The key in the list of a reservation made by its times on `device`, for an hour from half past midnight on the
    /// 24th, with the list read.
    @MainActor
    private func aReservationByTime(_ app: RecBridgeApp, on device: DeviceSlot) async throws
        -> (list: ReservationsWindow, key: String) {
        let list = await app.reservations()
        await list.load()
        if device == .tv { await list.loadTV() }
        _ = await until({ app.model.isBusy(for: device) }) { !$0 }
        let station = try aFreeStation(app, among: app.model.channels.map {
            Labelled(code: "\($0.serviceID)", label: $0.name)
        })
        let times = ReservationTimes(broadcasting: "td", serviceID: try XCTUnwrap(Int(station.code)),
                                     stationName: station.label, start: Self.halfPastMidnight, durationSec: 3600)
        let made = await app.model.reserve(at: times, on: device, quality: "DR", repeating: "none",
                                           disk: RecorderDisk.internalID)
        XCTAssertEqual(made, .made(saying: nil))
        let listed = await until(list.read) { shown in
            shown.sections.flatMap(\.rows).contains { $0.title == times.title && !$0.deleteHeld }
        }
        return (list, try XCTUnwrap(listed.sections.flatMap(\.rows).first { $0.title == times.title }).id)
    }

    // MARK: - the sheet that reserves by time

    /// In the demo it opens with its device, a type and, once read, a station, in the model's words; 予約する asks,
    /// キャンセル leaves the form as it was, and a yes makes the reservation, which the list then has, and closes the
    /// sheet. While the request is out nothing is chosen. A press for a question no longer up does nothing.
    @MainActor
    func testAStationIsReservedByTimeFromItsSheet() async throws {
        let app = await demo()
        let list = await app.reservations()
        await list.load()
        _ = await until(app.guide().read) { $0.shows == .programmes }
        let (sheet, station) = try await aSheet(app)
        defer { Task { await sheet.closed() } }
        let form = await until(sheet.read) { !$0.reserveHeld }
        XCTAssertEqual([form.title, form.destinationLabel, form.broadcastingLabel, form.stationLabel,
                        form.reserveLabel],
                       [ByTimeWords.title, ByTimeWords.destination, ByTimeWords.broadcasting, ByTimeWords.station,
                        ByTimeWords.reserveLabel])
        XCTAssertEqual([form.device, form.destinationAlone], ["recorder", DeviceSlot.recorder.label])
        XCTAssertTrue(form.destinations.isEmpty, "a choice of one device")
        XCTAssertEqual(form.broadcasting, "td")
        XCTAssertEqual(form.broadcastings.map(\.label), sheet.sheet.types.map { Codes.broadcastingLabel[$0] ?? $0 })
        XCTAssertEqual(form.stations.map(\.label), sheet.sheet.stations.map(\.name))
        XCTAssertEqual(form.station, station.code)
        XCTAssertEqual([form.stationsSay, form.subscriptionNote, form.needsTheGuide, form.waking, form.requestLine],
                       ["", "", "", "", ""])
        XCTAssertEqual(form.repeats.map(\.label), sheet.sheet.repeatOptions.map(SheetWords.repeatLabel))
        XCTAssertEqual(form.qualities.map(\.label), RecorderDriver.recordsIn.map(SheetWords.qualityLabel))
        XCTAssertEqual(form.qualityAlone, "")
        XCTAssertEqual(form.disks.map(\.code), sheet.sheet.disk?.choices.map(\.destination))
        XCTAssertFalse(form.held || form.done)

        await sheet.chooseQuality("SR")
        let everyDay = try XCTUnwrap(form.repeats.first { $0.code != "none" })
        await sheet.chooseRepeat(everyDay.code)
        await sheet.reserve()
        let question = await until(sheet.read) { $0.asked != nil }
        XCTAssertEqual(question.asked?.title, "この時刻で録画予約しますか？")
        XCTAssertEqual([question.asked?.action, question.asked?.closing],
                       [ByTimeWords.reserveLabel, SheetWords.cancelLabel])
        XCTAssertTrue(question.asked?.message.hasPrefix("\(station.label)\n10/24(月) 00:30 〜 01:30（60分）\n") == true,
                      question.asked?.message ?? "")
        await sheet.closeAsked("another question")
        let still = await sheet.read()
        XCTAssertEqual(still.asked?.key, question.asked?.key, "a press for another question answered this one")
        await sheet.closeAsked(question.asked?.key ?? "")
        let left = await sheet.read()
        XCTAssertNil(left.asked, "キャンセル left the question up")
        XCTAssertFalse(left.done, "キャンセル closed the form")
        XCTAssertEqual([left.station, left.quality, left.repeating, left.times.startTime, left.times.endTime],
                       [station.code, "SR", everyDay.code, "00:30", "01:30"])
        await sheet.act(question.asked?.key ?? "")
        XCTAssertFalse(sheet.sheet.holdsTheSheet, "a yes to a question put away was taken")

        await sheet.chooseRepeat("none")
        await sheet.reserve()
        let again = await until(sheet.read) { $0.asked != nil }
        await sheet.act(again.asked?.key ?? "")
        let out = await sheet.read()
        XCTAssertTrue(out.held && out.reserveHeld && !out.requestLine.isEmpty,
                      "the sheet was free with its request out")
        XCTAssertNil(out.asked)
        await sheet.chooseBroadcasting("bs")
        await sheet.chooseEnd(hour: 3, minute: 0)
        await sheet.chooseQuality("DR")
        await sheet.reserve()
        let same = await sheet.read()
        XCTAssertEqual([same.broadcasting, same.times.endTime, same.quality], ["td", "01:30", "SR"],
                       "something was chosen while the request was out")
        XCTAssertNil(same.asked, "a second press asked while the request was out")

        let made = await until(sheet.read) { $0.requestLine.isEmpty }
        XCTAssertTrue(made.done, "not made: \(made.asked?.message ?? "nothing said")")
        let rows = await rows(list).filter { $0.title.hasPrefix(station.label + " ") }
        XCTAssertEqual(rows.map(\.time), ["00:30"])
        XCTAssertEqual(rows.map(\.length), ["60分"])
    }

    /// The stations are read again as the type or the device moves, and no more once the sheet has closed. The
    /// television has its one mode, no disk, and stations of its own.
    @MainActor
    func testTheStationsAreReadAgainAsTheTypeOrTheDeviceMoves() async throws {
        let app = await demoWithItsTelevision()
        _ = await until(app.guide().read) { $0.shows == .programmes }
        let sheet = await app.reserveByTime()
        let first = await until(sheet.read) { !$0.station.isEmpty }
        XCTAssertEqual(first.destinations.map(\.code), ["recorder", "tv"])
        XCTAssertEqual([first.device, first.destinationAlone], ["recorder", ""])

        await sheet.chooseBroadcasting("bs")
        let reading = await sheet.read()
        XCTAssertTrue(reading.stations.isEmpty && reading.station.isEmpty, "地上デジタル's stations stood for BS")
        XCTAssertFalse(reading.stationsSay.isEmpty)
        XCTAssertTrue(reading.reserveHeld, "予約する was free with no station")
        XCTAssertFalse(reading.subscriptionNote.isEmpty)
        let bs = await until(sheet.read) { !$0.station.isEmpty }
        XCTAssertNotEqual(bs.stations.map(\.code), first.stations.map(\.code))
        XCTAssertEqual(bs.stationsSay, "")

        await sheet.chooseDevice("tv")
        let television = await until(sheet.read, within: 20) { $0.device == "tv" && !$0.station.isEmpty }
        XCTAssertEqual(television.qualityAlone, ProgramSheetState.televisionsQuality)
        XCTAssertTrue(television.qualities.isEmpty && television.disks.isEmpty)
        XCTAssertEqual([television.disk, television.diskAlone], ["", ""])

        await sheet.chooseDevice("recorder")
        _ = await until(sheet.read) { $0.device == "recorder" && !$0.station.isEmpty }
        await sheet.closed()
        await sheet.chooseBroadcasting("td")
        try await Task.sleep(for: .milliseconds(300))
        let closed = await sheet.read()
        XCTAssertTrue(closed.stations.isEmpty, "the stations were read once the sheet had closed")
    }

    /// A day, a start and an end picked are read back as they were picked, in Japan's time, with the process's own
    /// time zone west of UTC: half past midnight on the 24th in Japan is the 23rd there. The earliest day is the first
    /// minute ahead's in Japan, or the start's own once it has passed.
    @MainActor
    func testTheTimesCrossInJapansTimeWhereverTheDeviceIs() async throws {
        let own = NSTimeZone.default
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        defer { NSTimeZone.default = own }
        let app = withAStandingClock(await demo())
        let sheet = await app.reserveByTime()
        defer { Task { await sheet.closed() } }
        await sheet.chooseStartDay(Self.the24th)
        await sheet.chooseStartTime(hour: 0, minute: 30)
        await sheet.chooseEnd(hour: 23, minute: 45)
        XCTAssertEqual(sheet.sheet.start, Self.halfPastMidnight)
        let picked = await sheet.read().times
        XCTAssertEqual([picked.startsLabel, picked.endsLabel], [ByTimeWords.starts, ByTimeWords.ends])
        XCTAssertEqual([picked.startDay, picked.startTime, picked.endTime], ["10/24(月)", "00:30", "23:45"])
        XCTAssertEqual(picked.startDayMillis, Self.the24th)
        XCTAssertEqual([picked.startHour, picked.startMinute, picked.endHour, picked.endMinute], [0, 30, 23, 45])
        XCTAssertEqual(picked.line, "1395分")
        XCTAssertFalse(picked.lineIsAWarning)

        // The day moved keeps the time, the time moved keeps the day, and the end stays a time of day.
        await sheet.chooseStartDay(Self.the24th + Self.day)
        let nextDay = await sheet.read().times
        XCTAssertEqual([nextDay.startDay, nextDay.startTime, nextDay.endTime], ["10/25(火)", "00:30", "23:45"])
        XCTAssertEqual(nextDay.startDayMillis, Self.the24th + Self.day)
        await sheet.chooseStartTime(hour: 23, minute: 50)
        let late = await sheet.read().times
        XCTAssertEqual([late.startDay, late.startTime, late.endTime], ["10/25(火)", "23:50", "23:45"])
        XCTAssertEqual(late.line, "1435分（終了は翌日）")

        app.clock.turn(to: Self.halfPastMidnight - 32 * 60)
        let before = await sheet.read().times.earliestDayMillis
        XCTAssertEqual(before, Self.the24th - Self.day, "23:58 on the 23rd leaves a minute of that day to pick")
        app.clock.turn(to: Self.halfPastMidnight - 31 * 60)
        let at = await sheet.read().times.earliestDayMillis
        XCTAssertEqual(at, Self.the24th, "the first minute after 23:59 is the next day's")
        app.clock.turn(to: Self.halfPastMidnight + 5 * 24 * 3600)
        let passed = await sheet.read().times
        XCTAssertEqual(passed.earliestDayMillis, passed.startDayMillis, "the start's own day could not be shown")
    }

    /// An end at the start's time of day is no length: warned of, and 予約する held, a press of it asking nothing.
    @MainActor
    func testAnEndAtTheStartsTimeOfDayHoldsReserving() async throws {
        let app = await demo()
        let (sheet, _) = try await aSheet(app)
        defer { Task { await sheet.closed() } }
        _ = await until(sheet.read) { !$0.reserveHeld }
        await sheet.chooseEnd(hour: 0, minute: 30)
        let none = await sheet.read()
        XCTAssertEqual(none.times.line, "開始と終了が同じ時刻のため、予約できません。")
        XCTAssertTrue(none.times.lineIsAWarning && none.reserveHeld)
        await sheet.reserve()
        let pressed = await sheet.read()
        XCTAssertNil(pressed.asked, "no length was asked about")
    }

    /// A start that passes while the sheet is open turns the line into a warning and holds 予約する as the minute turns,
    /// Kotlin being told, with nobody touching the sheet.
    @MainActor
    func testAStartThatPassesHoldsReservingAsTheMinuteTurns() async throws {
        let app = withAStandingClock(await demo())
        let (sheet, _) = try await aSheet(app)
        defer { Task { await sheet.closed() } }
        let listener = Counting()
        sheet.observe(listener)
        let free = await until(sheet.read) { !$0.reserveHeld && listener.count > 0 }
        XCTAssertFalse(free.times.lineIsAWarning)
        let told = listener.count
        app.clock.turn(to: Self.halfPastMidnight)
        let passed = await until(sheet.read) { $0.reserveHeld }
        XCTAssertGreaterThan(listener.count, told, "Kotlin was not told")
        XCTAssertEqual(passed.times.line, "開始時刻を過ぎています。これからの時刻を選んでください。")
        XCTAssertTrue(passed.times.lineIsAWarning)
    }

    /// With the recorder the only device and no station in the guide, the sheet says that the guide is wanted, and
    /// offers nothing to reserve.
    @MainActor
    func testTheSheetSaysThatTheGuideIsWanted() async throws {
        let app = bare()
        app.model.host = "192.0.2.10"
        let sheet = await app.reserveByTime()
        defer { Task { await sheet.closed() } }
        let shown = await sheet.read()
        XCTAssertEqual(shown.needsTheGuide, ByTimeWords.needsTheGuide)
        XCTAssertEqual([shown.device, shown.destinationAlone, shown.station, shown.stationsSay], ["", "", "", ""])
        XCTAssertTrue(shown.reserveHeld)
        await sheet.reserve()
        let pressed = await sheet.read()
        XCTAssertNil(pressed.asked)
    }

    // MARK: - the reservation's own sheet

    /// A programme's reservation has no pickers, and a press meant for one changes nothing. One made by its times has
    /// them on either device: an end picked offers the change, which is sent, and the list then says the new length.
    @MainActor
    func testTheTimesOfAReservationMadeByThemAreChangedFromItsSheet() async throws {
        let app = await demoWithItsTelevision()
        _ = await until(app.guide().read) { $0.shows == .programmes }
        for device in [DeviceSlot.recorder, .tv] {
            let (list, key) = try await aReservationByTime(app, on: device)
            let programmes = try XCTUnwrap(app.model.reservations.first { $0.eventID != nil })
            let following = try await opened(list, programmes.listKey.rawValue)
            let without = await following.read()
            XCTAssertNil(without.times, "a programme's reservation had pickers")
            await following.chooseEnd(hour: 3, minute: 3)
            await following.chooseStartTime(hour: 3, minute: 0)
            await following.chooseStartDay(Self.the24th)
            XCTAssertNil(following.sheet.times)
            await following.closed()

            let sheet = try await opened(list, key)
            defer { Task { await sheet.closed() } }
            let own = await until(sheet.read) { !$0.repeating.isEmpty && !$0.buttonsHeld }
            let times = try XCTUnwrap(own.times)
            XCTAssertEqual([times.startDay, times.startTime, times.endTime, times.line],
                           ["10/24(月)", "00:30", "01:30", "60分"])
            XCTAssertEqual(times.startDayMillis, Self.the24th)
            XCTAssertFalse(own.changed, "a change was offered with nothing picked")

            await sheet.chooseStartDay(Self.the24th + Self.day)
            await sheet.chooseStartTime(hour: 0, minute: 45)
            await sheet.chooseEnd(hour: 2, minute: 30)
            let picked = await sheet.read()
            XCTAssertEqual([picked.times?.startDay, picked.times?.startTime, picked.times?.endTime, picked.times?.line],
                           ["10/25(火)", "00:45", "02:30", "105分"])
            XCTAssertTrue(picked.changed)
            await sheet.sendTheChange()
            await sheet.chooseEnd(hour: 5, minute: 0)
            let out = await sheet.read()
            XCTAssertFalse(out.requestLine.isEmpty, "the change was not sent")
            XCTAssertEqual(out.times?.endTime, "02:30", "an end was picked while the change was out")
            let changed = await until(sheet.read, within: 20) { $0.done || $0.asked != nil }
            XCTAssertTrue(changed.done, "not changed: \(changed.asked?.message ?? "")")
            let after = await rows(list)
            XCTAssertEqual(after.filter { $0.time == "00:45" && $0.length == "105分" }.count, device == .tv ? 2 : 1,
                           "the list did not say the new times")
            XCTAssertFalse(after.contains { $0.time == "00:30" && $0.length == "60分" }, "the list kept the old times")
        }
    }

    /// A start that passes while the reservation's sheet is open turns its line into a warning and takes the change
    /// away as the minute turns, from the list and from the search alike: both sheets go by the app's one clock.
    @MainActor
    func testAStartThatPassesTakesTheChangeAwayAsTheMinuteTurns() async throws {
        let app = withAStandingClock(await demo())
        _ = await until(app.guide().read) { $0.shows == .programmes }
        let (list, key) = try await aReservationByTime(app, on: .recorder)
        let search = await app.search()
        let found = await search.openReservation(key)
        for sheet in [try await opened(list, key), try XCTUnwrap(found)] {
            defer { Task { await sheet.closed() } }
            app.clock.turn(to: Date())
            _ = await until(sheet.read) { !$0.repeating.isEmpty }
            let listener = Counting()
            sheet.observe(listener)
            await sheet.chooseEnd(hour: 2, minute: 0)
            let offered = await until(sheet.read) { $0.changed && listener.count > 0 }
            XCTAssertEqual(offered.times?.line, "90分")
            let told = listener.count
            app.clock.turn(to: Self.halfPastMidnight)
            let passed = await until(sheet.read) { !$0.changed }
            XCTAssertGreaterThan(listener.count, told, "Kotlin was not told")
            XCTAssertEqual(passed.times?.line, "開始時刻を過ぎています。これからの時刻を選んでください。")
            XCTAssertEqual(passed.times?.lineIsAWarning, true)
        }
    }

    @MainActor
    private func opened(_ list: ReservationsWindow, _ key: String) async throws -> ReservationSheetWindow {
        let opening = await list.open(key)
        return try XCTUnwrap(opening, "the list has no such reservation")
    }

    // MARK: - the ways to the sheet

    /// The reservations' screen offers the sheet by its name with a device saved, and not with none.
    @MainActor
    func testTheReservationsOfferTheSheetWithADevice() async throws {
        let app = bare()
        let list = await app.reservations()
        let none = await list.read()
        XCTAssertEqual(none.byTimeLabel, "")
        app.model.host = "192.0.2.10"
        let saved = await list.read()
        XCTAssertEqual(saved.byTimeLabel, ByTimeWords.title)
    }

    /// The guide offers it where the cache has no programme of the type on screen and the sheet has a device to go
    /// to, beside an empty guide's own button and not in its place; not over programmes, and not in the demo.
    @MainActor
    func testAGuideWithNoProgrammeOffersTheSheet() async throws {
        let inTheDemo = await demo()
        let demos = inTheDemo.guide()
        _ = await until(demos.read) { $0.shows == .programmes }
        var counts = try XCTUnwrap(inTheDemo.model.counts["td"])
        await demos.chooseDay(7)
        let nothing = await until(demos.read) { $0.day == 7 && $0.shows == .empty }
        XCTAssertEqual(nothing.byTimeLabel, "", "offered in the demo")

        let app = bare()
        let guide = app.guide()
        app.model.host = "192.0.2.10"
        let noStation = await guide.read()
        XCTAssertEqual(noStation.byTimeLabel, "", "offered for a sheet with no device to go to")
        app.model.counts = ["td": counts]
        let held = await guide.read()
        XCTAssertEqual(held.byTimeLabel, "", "offered with programmes of the type in the cache")
        counts.programs = 0
        app.model.counts = ["td": counts]
        let empty = await guide.read()
        XCTAssertNotEqual(empty.shows, .programmes)
        XCTAssertEqual(empty.byTimeLabel, AppModel.Offer.reserveByTime.label)
        XCTAssertEqual(empty.offers, .arrange, "an empty guide's own button gave way to the reservation by time")
    }
}
