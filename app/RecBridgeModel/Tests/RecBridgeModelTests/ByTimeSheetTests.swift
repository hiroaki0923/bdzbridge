import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The sheet that reserves a station by time as the reader works it (`ByTimeSheetState`): what it opens on, the
/// stations it offers for each device, the length across midnight, what it asks before it sends, and what each answer
/// does; the television's stations as they are kept; and where the way to it is offered. What a device takes and makes
/// of such a reservation is its driver's, held in RecorderKit (`ByItsTimesTests`).
@MainActor
final class ByTimeSheetTests: XCTestCase {
    /// Twenty past eight in the evening in Japan on Sunday 23 October 2033.
    private static let now = Date(timeIntervalSince1970: 2_013_679_200)
    private static let hour: TimeInterval = 3600

    private func open(_ model: AppModel) async -> ByTimeSheetState {
        let sheet = ByTimeSheetState(model: model, now: Self.now)
        await sheet.load()
        return sheet
    }

    /// Presses the button of what is up, and takes it down as a screen does.
    private func press(_ sheet: ByTimeSheetState, acting: Bool) throws {
        let asked = try XCTUnwrap(sheet.asked, "nothing was up to press")
        if acting { sheet.act(on: asked.subject) } else { sheet.close(asked.subject) }
        sheet.askClosed()
    }

    private func answered(_ sheet: ByTimeSheetState) async throws {
        try await until("the reservation never came back") { !sheet.holdsTheSheet }
    }

    /// A home with a television and no recorder, connected, the guide cached unless told otherwise.
    private func withTheTelevisionAlone(guide: Bool = true) async throws
        -> (bench: Bench, television: DemoTV, door: HeldTelevision, model: AppModel) {
        let bench = try aBench()
        if guide { try await bench.cacheAGuide() }
        let television = DemoLineUp.television()
        let door = HeldTelevision(television, holding: false)
        let model = bench.modelWithNoRecorder(television: door, credentials: await registered(with: television))
        await model.start()
        try await untilTheTelevisionIsConnected(model)
        try await until("the television was still busy") { !model.isBusy(for: .tv) }
        return (bench, television, door, model)
    }

    // MARK: - what it opens on

    /// It opens on the next full hour for an hour, once, in the settings' mode, on the recorder where there are two
    /// devices, on the guide's type and its first station.
    func testItOpensOnTheNextHourAndTheFirstStation() async throws {
        let (_, _, model) = try await atHomeWithBothDevices()
        model.choose(defaultQuality: "SR")
        let sheet = await open(model)
        XCTAssertEqual(sheet.start, Date(timeIntervalSince1970: 2_013_681_600))
        XCTAssertEqual(sheet.end, sheet.start + Self.hour)
        XCTAssertEqual(sheet.timesLine(now: Self.now), .init(says: "60分", warning: false))
        XCTAssertEqual(sheet.repeating, "none")
        XCTAssertEqual(sheet.quality, "SR")
        XCTAssertEqual(sheet.device, .recorder)
        XCTAssertEqual(sheet.destinationChoices, [.recorder, .tv])
        XCTAssertNil(sheet.destinationAlone)
        XCTAssertEqual(sheet.broadcasting, "td")
        XCTAssertEqual(sheet.stations.map(\.serviceID), model.channels.map(\.serviceID))
        XCTAssertEqual(sheet.station?.name, model.channels.first?.name)
        XCTAssertNil(sheet.subscriptionNote)
        XCTAssertEqual(sheet.qualities, RecorderDriver.recordsIn)
        XCTAssertEqual(sheet.disk, model.newDiskRow(chosen: nil))
        XCTAssertFalse(sheet.holdsReserving(now: Self.now))
        // On the hour itself the next one is meant, a start having to be ahead.
        XCTAssertEqual(ByTimeSheetState(model: model, now: sheet.start).start, sheet.start + Self.hour)
    }

    // MARK: - the times

    /// The end is a time of day: on the start's day where it is later, and otherwise on the next. Two equal times are
    /// no length, said under them, and 予約する is held.
    func testTheEndIsOnTheNextDayWhereItIsNotAfterTheStart() async throws {
        let (_, _, model) = try await atHomeWithBothDevices()
        let sheet = await open(model)
        // 23:30 to 00:15, picked with a date of another day, which is not read.
        sheet.choose(start: sheet.start + 2.5 * Self.hour, now: Self.now)
        sheet.choose(end: sheet.start + 45 * 60 - 5 * 24 * Self.hour + 31)
        XCTAssertEqual(sheet.end, sheet.start + 45 * 60)
        XCTAssertEqual(sheet.timesLine(now: Self.now), .init(says: "45分（終了は翌日）", warning: false))
        sheet.reserve(now: Self.now)
        XCTAssertEqual(sheet.asked?.message.contains("\n10/23(日) 23:30 〜 翌日 00:15（45分）\n"), true,
                       sheet.asked?.message ?? "nothing asked")
        sheet.askClosed()

        // One minute before the start's time of day is the longest there is.
        sheet.choose(end: sheet.start - 60)
        XCTAssertEqual(sheet.timesLine(now: Self.now).says, "1439分（終了は翌日）")

        sheet.choose(end: sheet.start + 24 * Self.hour)
        XCTAssertEqual(sheet.timesLine(now: Self.now),
                       .init(says: "開始と終了が同じ時刻のため、予約できません。", warning: true))
        XCTAssertTrue(sheet.holdsReserving(now: Self.now))
        sheet.reserve(now: Self.now)
        XCTAssertNil(sheet.asked, "no length was asked about")
    }

    /// A start is a whole minute ahead of now, whatever is picked. One that passes while the sheet is open holds
    /// 予約する, and a press that comes in before it is drawn so is told why.
    func testAStartIsNeverBeforeNow() async throws {
        let (_, _, model) = try await atHomeWithBothDevices()
        let sheet = await open(model)
        sheet.choose(start: Self.now - Self.hour, now: Self.now + 30)
        XCTAssertEqual(sheet.start, Self.now + 60)
        sheet.choose(start: Self.now + 600 + 59, now: Self.now)
        XCTAssertEqual(sheet.start, Self.now + 600)

        XCTAssertFalse(sheet.holdsReserving(now: Self.now + 599))
        XCTAssertTrue(sheet.holdsReserving(now: Self.now + 600))
        let passed = "開始時刻を過ぎています。これからの時刻を選んでください。"
        XCTAssertEqual(sheet.timesLine(now: Self.now + 600), .init(says: passed, warning: true))
        sheet.reserve(now: Self.now + 600)
        XCTAssertEqual(sheet.asked?.title, "エラー")
        XCTAssertEqual(sheet.asked?.message, passed)
        XCTAssertNil(sheet.asked?.action)
    }

    /// The repeats are the driver's for the start, never by the programme's name, and one picked goes back to none
    /// where the start moves to a day that is not offered it.
    func testARepeatOfAnotherWeekdayGoesBackToNone() async throws {
        let (_, _, model) = try await atHomeWithBothDevices()
        let sheet = await open(model)
        XCTAssertEqual(sheet.repeatOptions, RecorderDriver.repeats(byTimeAt: sheet.start))
        XCTAssertFalse(sheet.repeatOptions.contains("title"))
        sheet.repeating = "sun"
        sheet.choose(start: sheet.start + 600, now: Self.now)
        XCTAssertEqual(sheet.repeating, "sun")
        sheet.choose(start: sheet.start + 24 * Self.hour, now: Self.now)
        XCTAssertEqual(sheet.repeating, "none")
        sheet.repeating = "mon"
        sheet.choose(.tv)
        XCTAssertEqual(sheet.repeatOptions, TVDriver.repeats(byTimeAt: sheet.start))
        XCTAssertEqual(sheet.repeating, "mon")
        XCTAssertEqual(sheet.qualities, [])
        XCTAssertEqual(sheet.qualityAlone, SheetWords.qualityLabel("DR"))
        XCTAssertNil(sheet.disk)
    }

    // MARK: - the stations

    /// A television is offered its own stations and not the guide's, in its order, and the types it lists; neither
    /// device a station the reader hid. Every type but 地上デジタル says that a station not subscribed to is not
    /// recorded.
    func testEachDeviceIsOfferedItsOwnStationsButTheHidden() async throws {
        let (_, _, model) = try await atHomeWithBothDevices()
        let guides = try await model.channelsToArrange(broadcasting: "td").map(\.serviceID)
        let hidden = try XCTUnwrap(guides.first)
        try await model.setChannelPreferences(broadcasting: "td", order: guides.reversed(), hidden: [hidden])

        let sheet = await open(model)
        XCTAssertEqual(sheet.stations.map(\.serviceID), guides.reversed().filter { $0 != hidden })
        sheet.choose(.tv)
        XCTAssertEqual(sheet.stationsSay, "局の一覧を読み込んでいます")
        XCTAssertEqual(sheet.stations, [], "the recorder's stations were offered for the television")
        await sheet.load()
        let listed = try XCTUnwrap(model.savedTVStations["td"])
        XCTAssertTrue(listed.contains { $0.serviceID == hidden }, "set up wrong: the television lacks the hidden one")
        XCTAssertEqual(sheet.stations.map(\.serviceID), listed.map(\.serviceID).filter { $0 != hidden })
        XCTAssertNil(sheet.stationsSay)
        XCTAssertEqual(sheet.types, ["td", "bs", "cs", "bs4k", "cs4k"])

        let picked = try XCTUnwrap(sheet.stations.last)
        sheet.choose(station: picked.serviceID)
        XCTAssertEqual(sheet.station, picked)
        sheet.choose(broadcasting: "bs")
        XCTAssertEqual(sheet.subscriptionNote, "契約していない局は、予約できても、視聴できる録画にはなりません。")
        XCTAssertNil(sheet.station, "a station of another type stayed picked")
        XCTAssertTrue(sheet.holdsReserving(now: Self.now))

        try await model.setChannelPreferences(broadcasting: "td", hidden: guides)
        sheet.choose(.recorder)
        sheet.choose(broadcasting: "td")
        await sheet.load()
        XCTAssertEqual(sheet.stationsSay, "\(Codes.broadcastingInSentence("td"))の局をすべて非表示にしています。")
    }

    /// What the television listed is kept on the phone: shown at the next launch with the television away. With nothing
    /// kept and no answer, the sheet says so; a type it lists nothing of is said as that.
    func testTheTelevisionsStationsAreKeptForWhenItCannotBeAsked() async throws {
        let (bench, television, _, model) = try await withTheTelevisionAlone()
        let sheet = await open(model)
        XCTAssertEqual(sheet.destinationAlone, "テレビ")
        XCTAssertNil(sheet.destinationChoices)
        XCTAssertFalse(sheet.stations.isEmpty)
        XCTAssertNotNil(bench.defaults.string(forKey: DefaultsKey.tvStations))
        await television.receives([DemoTV.Station()])
        await sheet.load()
        XCTAssertEqual(sheet.stations, [.init(serviceID: 1024, name: "サンプルテレビ")], "the list was not read again")
        sheet.choose(broadcasting: "cs4k")
        await sheet.load()
        XCTAssertEqual(sheet.stationsSay, "テレビに\(Codes.broadcastingInSentence("cs4k"))の局がありません。")

        let away = bench.modelWithNoRecorder(television: NoTelevision(), credentials: MemoryTVCredentials())
        await away.start()
        let later = await open(away)
        XCTAssertEqual(later.stations, [.init(serviceID: 1024, name: "サンプルテレビ")])
        later.choose(broadcasting: "bs")
        await later.load()
        XCTAssertEqual(later.stations, [])
        XCTAssertEqual(later.stationsSay,
                       "テレビから局の一覧を読み取れませんでした。テレビの電源と接続を確かめて、もう一度開いてください。")
    }

    /// What is kept goes with the television: registered again, and taken away. What a read still out on one let go of
    /// brings is not kept.
    func testTheStationsKeptGoWithTheTelevision() async throws {
        let (bench, _, door, model) = try await withTheTelevisionAlone()
        await model.readTVStations(of: "td")
        XCTAssertFalse(model.savedTVStations.isEmpty)
        let before = try XCTUnwrap(model.tvHost)
        expectEqual(await model.registerTV(at: Bench.tvHost, pin: nil), .registered)
        XCTAssertEqual(model.savedTVStations, [:])
        XCTAssertNil(bench.defaults.string(forKey: DefaultsKey.tvStations), "kept through a registration")
        await before.readStations(of: "td")
        XCTAssertEqual(model.savedTVStations, [:], "a host let go of kept what it read")

        try await untilTheTelevisionIsConnected(model)
        try await until("the television was still busy") { !model.isBusy(for: .tv) }
        await model.readTVStations(of: "td")
        XCTAssertFalse(model.savedTVStations.isEmpty, "set up wrong: nothing was read after the registration")
        await door.hold(only: "getContentList")
        let reading = Task { await model.readTVStations(of: "bs") }
        try await until("the stations were never asked for") { await door.isHolding }
        model.removeTV()
        XCTAssertNil(bench.defaults.string(forKey: DefaultsKey.tvStations), "kept of a television taken away")
        await door.letGo()
        await reading.value
        XCTAssertEqual(model.savedTVStations, [:])
        XCTAssertNil(bench.defaults.string(forKey: DefaultsKey.tvStations))
    }

    /// The real television's stations are not read in the demo, and the demo's are kept in the demo alone.
    func testTheDemosStationsAreTheDemosAlone() async throws {
        let (bench, _, _, model) = try await withTheTelevisionAlone()
        await model.readTVStations(of: "td")
        let kept = bench.defaults.string(forKey: DefaultsKey.tvStations), stations = model.savedTVStations
        await model.enterDemo()
        try await untilIdle(model)
        XCTAssertEqual(model.savedTVStations, [:])
        expectEqual(await model.registerTV(at: DemoTV.host, pin: nil), .pinNeeded)
        expectEqual(await model.registerTV(at: DemoTV.host, pin: DemoTV.pin), .registered)
        try await untilTheTelevisionIsConnected(model)
        try await until("the television was still busy") { !model.isBusy(for: .tv) }
        await model.readTVStations(of: "bs")
        XCTAssertEqual(Array(model.savedTVStations.keys), ["bs"])
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.tvStations), kept)
        await model.leaveDemo()
        XCTAssertEqual(model.savedTVStations, stations)
    }

    // MARK: - 予約する

    /// 予約する asks with the station, the times, the mode and the repeat, sends nothing on a no, and on a yes
    /// reserves on the recorder and closes. The same again asks whether to make it beside the first: a no takes the
    /// row off the phone and leaves the form, and a yes makes a second.
    func testTheRecorderIsAskedAndASecondOnlyWithAnotherYes() async throws {
        let (_, _, model) = try await atHomeWithBothDevices()
        let sheet = await open(model)
        let station = try XCTUnwrap(sheet.station)
        func reserved() -> [Reservation] {
            model.reservations.filter {
                $0.eventID == nil && $0.serviceID == station.serviceID && $0.start == sheet.start
            }
        }
        sheet.reserve(now: Self.now)
        let question = try XCTUnwrap(sheet.asked)
        XCTAssertEqual(question.title, "この時刻で録画予約しますか？")
        XCTAssertTrue(question.message.hasPrefix("\(station.name)\n10/23(日) 21:00 〜 22:00（60分）\n"
            + "\(SheetWords.qualityLabel(sheet.quality)) · \(SheetWords.repeatLabel("none"))"), question.message)
        XCTAssertTrue(question.message.hasSuffix(RecorderDriver.confirming(away: false)))
        XCTAssertEqual(question.action, .init(label: "予約する", destructive: false, held: false))
        try press(sheet, acting: false)
        XCTAssertNil(sheet.asked)
        XCTAssertFalse(sheet.done)
        XCTAssertEqual(reserved(), [])

        sheet.reserve(now: Self.now)
        try press(sheet, acting: true)
        XCTAssertEqual(sheet.requestLine,
                       RecorderDriver.line(RecorderDriver.reservingLine, withATelevisionSaved: true))
        XCTAssertTrue(sheet.holdsReserving(now: Self.now))
        try await answered(sheet)
        XCTAssertTrue(sheet.done, sheet.asked?.message ?? "nothing said")
        XCTAssertEqual(reserved().count, 1)

        let again = await open(model)
        for yes in [false, true] {
            again.reserve(now: Self.now)
            try press(again, acting: true)
            try await answered(again)
            let asked = try XCTUnwrap(again.asked)
            XCTAssertEqual(asked.title, "それでも予約しますか？")
            let row = "\(station.name) 10/23 21:00"
            XCTAssertEqual(asked.message, "レコーダーには、同じ局で時間の重なる録画予約がすでにあります: 「\(row)」（\(row)）。")
            XCTAssertEqual(asked.action?.label, "それでも予約")
            XCTAssertEqual(model.pending.count, 1)
            try press(again, acting: yes)
            if yes {
                try await answered(again)
                XCTAssertTrue(again.done, again.asked?.message ?? "nothing said")
            } else {
                try await until("the row declined stayed on the phone") { model.pending.isEmpty }
                XCTAssertFalse(again.done, "a no closed the form")
            }
            XCTAssertEqual(reserved().count, yes ? 2 : 1)
        }
        XCTAssertEqual(model.pending, [])
    }

    /// On the television: reserved with its own station, the recorder asked nothing, and the second asked about too.
    func testTheTelevisionIsReservedOnByItsOwnStation() async throws {
        let (recorder, _, model) = try await atHomeWithBothDevices()
        let heard = await recorder.heard(since: 0).count
        for second in [false, true] {
            let sheet = await open(model)
            sheet.choose(.tv)
            await sheet.load()
            sheet.reserve(now: Self.now)
            XCTAssertEqual(sheet.asked?.message.hasSuffix(TVDriver.confirming), true)
            try press(sheet, acting: true)
            XCTAssertEqual(sheet.requestLine, TVDriver.reservingLine)
            try await answered(sheet)
            if second {
                XCTAssertEqual(sheet.asked?.message.hasPrefix("テレビには、同じ局で時間の重なる録画予約がすでにあります: 「"),
                               true, sheet.asked?.message ?? "nothing asked")
                try press(sheet, acting: true)
                XCTAssertEqual(sheet.requestLine, TVDriver.sendingLine)
                try await answered(sheet)
                // The demo's television says of the second whatever it did to the first, if anything.
                if sheet.asked != nil {
                    XCTAssertEqual(sheet.asked?.title, "テレビの予約")
                    try press(sheet, acting: false)
                }
            }
            XCTAssertTrue(sheet.done, sheet.asked?.message ?? "nothing said")
        }
        XCTAssertEqual(model.tvHost?.reservations.filter { $0.eventID == nil && $0.start.timeIntervalSince1970
            == 2_013_681_600 }.count, 2)
        expectEqual(await recorder.heard(since: heard), [])
    }

    /// Away from the recorder the question says it will wait, it is said as kept, and the sheet closes. The same again
    /// waits already, which is an error that leaves the form up.
    func testAwayItIsKeptAndTheSameAgainIsTurnedAway() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let model = bench.model(recorder: SilentRecorder())
        await model.start()
        try await untilGivenUp(model)
        let sheet = await open(model)
        XCTAssertEqual(sheet.destinationAlone, "レコーダー")
        sheet.reserve(now: Self.now)
        XCTAssertEqual(sheet.asked?.title, "この予約を送信待ちにしますか？")
        try press(sheet, acting: true)
        try await answered(sheet)
        XCTAssertEqual(sheet.asked?.title, "送信待ちにしました")
        XCTAssertEqual(sheet.asked?.message, RecorderDriver.keptUnsent)
        XCTAssertFalse(sheet.done)
        try press(sheet, acting: false)
        XCTAssertTrue(sheet.done)
        XCTAssertEqual(model.pending.map(\.request.eventID), [nil])

        let again = await open(model)
        again.reserve(now: Self.now)
        try press(again, acting: true)
        try await answered(again)
        XCTAssertEqual(again.asked?.title, "エラー")
        XCTAssertEqual(again.asked?.message, ReservationTimes.waitsAlready)
        try press(again, acting: false)
        XCTAssertFalse(again.done)
        XCTAssertEqual(model.pending.count, 1)
    }

    /// The question about a device let go of goes with it, and so does a disk picked of the recorder.
    func testWhatIsOfADeviceGoesWithIt() async throws {
        let (_, _, model) = try await atHomeWithBothDevices()
        let sheet = await open(model)
        sheet.choose(.tv)
        await sheet.load()
        sheet.reserve(now: Self.now)
        XCTAssertNotNil(sheet.asked)
        sheet.chosenDisk = RecorderDisk.internalID
        await model.adopt(host: Bench.otherHost)
        XCTAssertNil(sheet.chosenDisk, "a disk of the recorder let go of stayed picked")
        XCTAssertNotNil(sheet.asked, "the recorder took the television's question")
        try await until("the television was still busy") { !model.isBusy(for: .tv) }
        expectEqual(await model.registerTV(at: Bench.tvHost, pin: nil), .registered)
        XCTAssertNil(sheet.asked, "a question about a television let go of stayed up")
    }

    // MARK: - where it is offered

    /// The way to the sheet is offered with either device saved, by its name, never held, and a press of it is the
    /// screen's. With the recorder alone and no station in the guide the sheet says what is missing; beside a
    /// television it is the television's.
    func testItIsOfferedWithADeviceAndSaysWhereTheGuideIsMissing() async throws {
        XCTAssertFalse(try aBench().modelWithNoRecorder().offersByTime)
        XCTAssertEqual(AppModel.Offer.reserveByTime.label, "時刻を指定して予約")
        XCTAssertEqual(ByTimeWords.title, "時刻を指定して予約")

        let model = try aBench().model(recorder: SilentRecorder())
        await model.start()
        XCTAssertTrue(model.offersByTime)
        XCTAssertFalse(model.holds(.reserveByTime))
        let sheet = await open(model)
        XCTAssertNil(sheet.device)
        XCTAssertEqual(sheet.needsTheGuide,
                       "レコーダーに時刻を指定して予約するには、番組表が必要です。番組表を取得してから、もう一度開いてください。")
        XCTAssertNil(sheet.stationsSay)
        XCTAssertTrue(sheet.holdsReserving(now: Self.now))

        let (_, _, _, television) = try await withTheTelevisionAlone(guide: false)
        XCTAssertTrue(television.offersByTime)
        let its = await open(television)
        XCTAssertNil(its.needsTheGuide)
        XCTAssertFalse(its.stations.isEmpty, "the television's stations wanted a guide")
    }

    /// An empty guide offers it where the cache has no programme of the type on screen, beside whatever that emptiness
    /// offers of its own: not on a day with nothing, not in the demo, and not where the sheet has no device to go to.
    func testAnEmptyGuideOffersItWhereTheTypeHasNoProgramme() async throws {
        XCTAssertNil(try aBench().modelWithNoRecorder().emptyGuideOffer)
        let bare = try aBench().model(recorder: SilentRecorder())
        await bare.start()
        XCTAssertTrue(bare.offersByTime)
        XCTAssertNil(bare.emptyGuideOffer, "offered for a sheet with no device to go to")
        let (_, _, model) = try await connectedHome()
        XCTAssertNil(model.emptyGuideOffer, "offered over a guide")
        model.broadcasting = "cs"
        await model.reloadFromCache()
        XCTAssertEqual(model.guideEmpty(narrowed: false), .typeNotAnswered)
        XCTAssertEqual(model.emptyGuideOffer, .reserveByTime)
        model.broadcasting = "td"
        model.day = model.days[7]
        await model.reloadFromCache()
        XCTAssertEqual(model.guideEmpty(narrowed: false), .nothingThatDay)
        XCTAssertNil(model.emptyGuideOffer)

        await model.enterDemo()
        try await untilIdle(model)
        model.broadcasting = "cs"
        await model.reloadFromCache()
        XCTAssertNil(model.emptyGuideOffer, "offered in the demo")
    }
}
