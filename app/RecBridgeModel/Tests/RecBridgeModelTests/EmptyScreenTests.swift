import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// What a screen says when it has nothing to list, and why (`AppModelEmptyScreens.swift`): no recorder to talk to,
/// a guide with nothing for the day by the reader's choice or the cache's, and the reservations' and recordings'
/// empty lists.
@MainActor
final class EmptyScreenTests: XCTestCase {
    /// With no recorder set up, every tab says so and offers the search; the guide, with nothing cached, shows that
    /// in place of its programmes.
    func testWithNoRecorderSetUpItIsSaidThatNoneHasBeenAdded() async throws {
        let bench = try aBench()
        let model = bench.modelWithNoRecorder()
        await model.start()
        XCTAssertEqual(model.noRecorderSays, .notAdded)
        XCTAssertEqual(AppModel.notAdded.title, "レコーダーが追加されていません")
        XCTAssertEqual(model.guideShows(grid: false), .noRecorder)
        XCTAssertTrue(model.reservationsHaveNoRecorder)
        XCTAssertTrue(model.recordingsHaveNoRecorder)
    }

    /// Each case of the screen with no recorder in its words (`says`): the search's and 再接続's are the model's
    /// (`Offer`), and the permission's case has the local network's sentence alone, what is said under it being the
    /// way to the switch, the platform's. With nothing set up, the search is not held.
    func testEachCaseOfTheScreenWithNoRecorderSaysItsWords() async throws {
        let bench = try aBench()
        let model = bench.modelWithNoRecorder()
        await model.start()
        XCTAssertEqual(model.says(model.noRecorderSays), AppModel.notAdded)
        XCTAssertEqual(model.says(.notAdded), .init("レコーダーが追加されていません", "同じ Wi-Fi 上のレコーダーを探して追加してください"))
        XCTAssertFalse(model.holds(.search), "the search was held with nothing set up")
        XCTAssertEqual(AppModel.Offer.search.label, "レコーダーを探す")

        XCTAssertEqual(model.says(.working("レコーダーを起動しています")),
                       .init("レコーダーを起動しています", "レコーダーが起きるまで数秒かかります"))
        XCTAssertEqual(model.says(.blocked), .init("ローカルネットワークへのアクセスが許可されていません"))
        XCTAssertNil(model.says(.blocked).detail)
        XCTAssertEqual(model.says(.notReached(why: nil, phones: false)),
                       .init("レコーダーに接続できません", "レコーダーの電源と、同じネットワークに接続されているかを確かめてください"))
        XCTAssertEqual(model.says(.notReached(why: "番組表を保存できませんでした", phones: true)),
                       .init("エラー", "番組表を保存できませんでした"))
        XCTAssertEqual(AppModel.Offer.reconnect.label, "再接続")
    }

    /// A recorder set up that does not answer: said as not reached, with the power and the network to check, and
    /// the guide in the cache shown all the same. The reservations tab shows its queue once something waits.
    func testARecorderThatDoesNotAnswerIsSaidNotReachedAndTheCacheIsShownAllTheSame() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let model = bench.model(recorder: SilentRecorder())
        await model.start()
        try await untilGivenUp(model)
        guard case .notReached(let why, let phones) = model.noRecorderSays else {
            return XCTFail("a recorder that does not answer was said as \(model.noRecorderSays)")
        }
        XCTAssertFalse(phones)
        XCTAssertEqual(AppModel.notReached(why: why, phones: phones).title, "レコーダーに接続できません")
        XCTAssertEqual(AppModel.notReached(why: nil, phones: false).detail,
                       "レコーダーの電源と、同じネットワークに接続されているかを確かめてください")
        XCTAssertEqual(model.guideShows(grid: false), .programmes, "the cached guide was not shown away from home")

        XCTAssertTrue(model.reservationsHaveNoRecorder)
        let program = try await aProgramme(model)
        expectTrue(await reserveOnTheRecorder(model, program, quality: "DR", repeating: "none"))
        XCTAssertFalse(model.reservationsHaveNoRecorder, "the queue was not shown away from home")
        XCTAssertFalse(model.reservationsAreEmpty)
    }

    /// Every channel of the type hidden is said ahead of anything about the recorder, which is not the reason, with
    /// the way to the channel settings; so is the list narrowed to a channel with nothing that day.
    func testWhatTheReaderChoseIsSaidAheadOfTheRecorder() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let model = bench.model(recorder: SilentRecorder())
        await model.start()
        try await untilGivenUp(model)
        let every = try await model.channelsToArrange(broadcasting: model.broadcasting).map(\.serviceID)
        try await model.setChannelPreferences(broadcasting: model.broadcasting, hidden: every)
        XCTAssertTrue(model.everyChannelHidden)
        XCTAssertEqual(model.guideShows(grid: false), .empty, "a choice of the reader's was said as the recorder's")
        XCTAssertEqual(model.guideEmpty(narrowed: false), .everyChannelHidden)
        let type = Codes.broadcastingInSentence(model.broadcasting)
        XCTAssertEqual(model.says(.everyChannelHidden), .init("\(type)の局をすべて非表示にしています",
                                                              "表示する局を選ぶと、番組表に出てきます"))
    }

    /// The guide of the demo with nothing for a type says what the demo's line-up covers, and a cache with nothing
    /// fetched says so, with the refresh to fetch it.
    func testAGuideWithNothingSaysWhetherItIsTheDemosOrNotYetFetched() async throws {
        let bench = try aBench()
        let model = bench.model(recorder: SilentRecorder())
        await model.start()
        try await untilGivenUp(model)
        XCTAssertEqual(model.guideEmpty(narrowed: false), model.whyNothingToShow.map { .cannotShow($0) } ?? .notFetched)
        XCTAssertEqual(model.says(.notFetched), .init("番組表をまだ取得していません", "右上の更新ボタンでレコーダーから取得できます"))
        XCTAssertEqual(model.says(.nothingThatDay).title, "この日の番組表はありません")
        XCTAssertEqual(model.says(.demo).detail, DemoLineUp.guideCoverage)
    }

    /// The button an empty guide offers, by why it is empty: the way to the stations shown with every one hidden, the
    /// way back to every station with the list narrowed to one with nothing that day, and none for the rest, which
    /// nothing on the screen puts right. Neither of the two is ever held.
    func testAnEmptyGuideOffersAButtonOnlyForWhatTheReaderChose() throws {
        let model = try aBench().modelWithNoRecorder()
        XCTAssertEqual(AppModel.GuideEmpty.everyChannelHidden.offer, .arrangeStations)
        XCTAssertEqual(AppModel.GuideEmpty.narrowedToNothing.offer, .everyStation)
        XCTAssertEqual(AppModel.Offer.arrangeStations.label, "チャンネルの表示と並び順")
        XCTAssertEqual(AppModel.Offer.everyStation.label, "すべての局を表示")
        XCTAssertFalse(model.holds(.arrangeStations))
        XCTAssertFalse(model.holds(.everyStation))
        let none: [AppModel.GuideEmpty] = [.demo, .notCapable, .tvShowsNoProgrammes, .cannotShow("見えない"),
                                           .typeNotAnswered, .notFetched, .nothingThatDay]
        for empty in none {
            XCTAssertNil(empty.offer, "\(empty) offered a button")
        }
    }

    /// The two buttons as the reader reaches them: every station of the type hidden offers the way to the stations,
    /// and the list narrowed to a station with nothing that day offers every station again, which the grid, showing
    /// every station, never is.
    func testTheReadersChoicesAreReachedWithTheirButtons() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let model = bench.model(recorder: SilentRecorder())
        await model.start()
        try await untilGivenUp(model)

        let station = try XCTUnwrap(model.channels.last).serviceID
        model.programs.removeAll { $0.serviceID == station }
        model.serviceFilter = station
        XCTAssertEqual(model.guideShows(grid: false), .empty)
        XCTAssertEqual(model.guideEmpty(narrowed: true).offer, .everyStation)
        XCTAssertEqual(model.guideShows(grid: true), .programmes, "the grid was narrowed to the station")

        let every = try await model.channelsToArrange(broadcasting: model.broadcasting).map(\.serviceID)
        try await model.setChannelPreferences(broadcasting: model.broadcasting, hidden: every)
        XCTAssertEqual(model.guideShows(grid: false), .empty)
        XCTAssertEqual(model.guideEmpty(narrowed: false).offer, .arrangeStations)
    }

    /// A guide empty for any other reason the demo or a recorder reaches offers nothing: the demo's days with nothing,
    /// a type the recorder had no guide of, and a day with nothing.
    func testAGuideEmptyForAnyOtherReasonOffersNothing() async throws {
        let demo = try aBench().modelWithNoRecorder()
        await demo.start()
        await demo.enterDemo()
        demo.day = demo.days[7]
        await demo.reloadFromCache()
        XCTAssertEqual(demo.guideShows(grid: false), .empty)
        XCTAssertEqual(demo.guideEmpty(narrowed: false), .demo)
        XCTAssertNil(demo.guideEmpty(narrowed: false).offer)

        let (_, _, model) = try await connectedHome()
        model.broadcasting = "cs"
        await model.reloadFromCache()
        XCTAssertEqual(model.guideEmpty(narrowed: false), .typeNotAnswered)
        XCTAssertNil(model.guideEmpty(narrowed: false).offer)
        model.broadcasting = "td"
        model.day = model.days[7]
        await model.reloadFromCache()
        XCTAssertEqual(model.guideEmpty(narrowed: false), .nothingThatDay)
        XCTAssertNil(model.guideEmpty(narrowed: false).offer)
    }

    /// An empty list of recordings says there is nothing; the loading line is the recorder's read with none read yet.
    func testAnEmptyListOfRecordingsSaysThereIsNothing() async throws {
        let bench = try aBench()
        let model = bench.model(recorders: [Bench.host: NamedRecorder(1)])
        await model.start()
        try await untilConnected(model)
        XCTAssertFalse(model.recordingsHaveNoRecorder)
        XCTAssertEqual(model.noRecordingsSays, .init("録画された番組はありません"))
        XCTAssertEqual(AppModel.loadingRecordings, .init("読み込み中", "レコーダーから録画一覧を取得しています"))
        XCTAssertEqual(AppModel.noReservations, .init("予約はありません", "番組表から番組を選んで予約できます"))
    }
}
