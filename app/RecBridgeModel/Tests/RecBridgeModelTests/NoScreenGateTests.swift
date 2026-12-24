import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// What the model alone decides of the recorder's two runs with no screen, and of what the screens do beside
/// them: the hour the overnight run is asked for (`BackgroundWork.nextNightlyRun`), the words the Shortcuts action
/// answers with (`BackgroundWork.saying`), and what the screens' own entries -- a sending, a delete, a reservation
/// made by hand, the demo begun, a cache made over -- do to what the runs told once, in the queue's turn.
///
/// What a run asks of the recorder and in which order, what it hands over and what it holds back -- silence part
/// way, its time up, nobody at the address, another recorder, a cache made over or whose owner cannot be read --
/// and what it tells once, are the package's (`RecorderDriver.refreshWithNoScreen`, `sendWithNoScreen`, `says`),
/// held in RecorderKit by `RecorderNightTests`, `RecorderToldOnceTests` and `NoScreenReachTests`. The entries the
/// system calls, which read what the screens saved, open the cache, send the packet and post, and one way through
/// each run with what the model does with what it hands back, are `NoScreenEntryTests`'.
@MainActor
final class NoScreenGateTests: XCTestCase {
    // MARK: - the overnight run

    /// The hour of the night is the package's (`GuideRefresh.nextNightlyRun`, held in RecorderKit): two o'clock in
    /// the morning in Japan's time. This alone holds that the model's name for it, which the app's schedule and the
    /// Android night ask, gives that hour: from a second before it, at it and after it.
    func testTheNextNightIsThePackagesNextNight() throws {
        for time in ["2026-10-10T01:59:59+09:00", "2026-10-10T02:00:00+09:00", "2026-10-10T02:00:01+09:00"] {
            let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: time))
            XCTAssertEqual(BackgroundWork.nextNightlyRun(after: instant), GuideRefresh.nextNightlyRun(after: instant),
                           time)
        }
    }

    // MARK: - the Shortcuts action

    /// Each end of the recorder's sending in the action's own words, letter for letter, alone and with a television
    /// saved: the demo, no recorder set and nothing to say are the model's (`ActionWords`), typed here and pinned
    /// nowhere else; a round said is the package's sentence as a body, the device named only with a television
    /// saved; nobody reached and another recorder answering are the package's sentences.
    func testTheActionSaysEachEndInItsOwnWords() {
        let sent = BackgroundWork.Sending.sent(PendingQueue.Outcome(slot: .recorder,
                                                                    sent: [due("朝の番組", programme: 4321)]))
        let nothingToSay = BackgroundWork.Sending.sent(PendingQueue.Outcome(slot: .recorder))
        let nothing = "送信待ちの予約はありません。"
        let notReached = RecorderDriver.notReachedWithNoScreen
        let words: [(BackgroundWork.Sending, alone: String, withATelevision: String)] = [
            (.demo, "サンプルデータの表示中は送りません。", "サンプルデータの表示中は送りません。"),
            (.noRecorder, "レコーダーが設定されていません。", "レコーダーが設定されていません。"),
            (.nothingWaiting, nothing, nothing),
            (.unreachable, notReached, notReached),
            (.anotherRecorder, Said.anotherAnsweredWithNoScreen, Said.anotherAnsweredWithNoScreen),
            (sent, Said.sent("朝の番組") + "。", Said.sent("朝の番組", naming: "レコーダー") + "。"),
            (nothingToSay, nothing, nothing),
        ]
        for (sending, alone, withATelevision) in words {
            XCTAssertEqual(BackgroundWork.saying(sending), alone, "\(sending)")
            XCTAssertEqual(BackgroundWork.saying(sending, televisionSaved: true), withATelevision, "\(sending)")
        }
    }

    // MARK: - told once

    /// Half past noon in Japan on 18 May 2033, when the reservations of these tests start unless said, and the
    /// overnight run asked for next, an hour after it: a reservation here is never over at the hour the test is
    /// run, and is due before the next run or not by what the test says.
    private static let dueAt = Date(timeIntervalSince1970: 2_000_000_000)
    private static let nextRun = dueAt + 3600

    /// A reservation waiting for the recorder, half an hour on the demo's first channel, starting at `start`.
    private func due(_ title: String, programme: Int, at start: Date = dueAt) -> PendingReservation {
        let request = ReservationRequest(title: title, start: start, durationSec: 1800, repeatCode: "1",
                                         broadcastingType: 2, serviceID: 1024, qualityCode: 100, eventID: programme)
        return PendingReservation(request: request, serviceName: "サンプルテレビ")
    }

    /// The notice of reservations that have not reached the recorder in time, of the one that starts at
    /// `dueAt`, as far as what stands in its way.
    private static func notYet(_ title: String) -> String {
        "レコーダーにまだ届いていない予約があります（「\(title)」12:33 から）。"
    }

    private static let notAnswering = RecorderDriver.notAnsweringWithNoScreen

    /// A sending of the screens' own, or a delete, takes the recorder's late notice away once none of the
    /// reservations it told of waits to go, and they are told of no more: what the runs with no screen kept of
    /// them is written again without them, the stop told left as it was. While one of them still waits, nothing
    /// is written.
    ///
    /// Two told of: a connect's sending makes the first, the recorder being too busy for the second, which
    /// still waits. That one deleted by the reader: none is told of any more. And one told of that the reader
    /// sends again, which goes: the same. So with one told of whose programme the reader reserves by hand
    /// from the guide: that reservation takes the waiting row's place, goes, and none is told of any more.
    func testTheScreensOwnSendingOrADeleteForgetsTheRecordersLateNoticeOnceNoneOfItsReservationsWaits()
        async throws {
        let (bench, recorder, model) = try await connectedHome()
        let store = try GuideStore(path: bench.guidePath)
        let evening = due("夕方の番組", programme: 4331), night = due("夜の番組", programme: 4333, at: Self.dueAt + 1800)
        func keep(_ told: ToldOnce) throws {
            bench.defaults.set(try JSONEncoder().encode(told), forKey: DefaultsKey.recorderTold)
        }
        func kept() throws -> ToldOnce? {
            try bench.defaults.data(forKey: DefaultsKey.recorderTold).map {
                try JSONDecoder().decode(ToldOnce.self, from: $0)
            }
        }

        try await store.queue(evening)
        try await store.queue(night)
        let warned = ToldOnce(stop: .another, rows: [evening.id, night.id])
        try keep(warned)
        await recorder.beBusy(with: Ask.create, after: 1)
        await model.connect()
        try await untilIdle(model)
        XCTAssertEqual(model.pending.map(\.id), [night.id], "the second reservation was meant to wait still")
        try await afterTheQueuesTurn()
        XCTAssertEqual(try kept(), warned, "the reservations warned of forgotten while one still waits")

        await model.deleteWaiting(try XCTUnwrap(model.pending.first))
        XCTAssertEqual(model.pending, [])
        try await afterTheQueuesTurn(until: { try kept() == ToldOnce(stop: .another) })
        XCTAssertEqual(try kept(), ToldOnce(stop: .another), "the reservations warned of still told of once deleted")

        let morning = due("朝の番組", programme: 4336)
        try await store.queue(morning)
        try keep(ToldOnce(rows: [morning.id]))
        await model.loadPending()
        await model.resend(try XCTUnwrap(model.pending.first))
        XCTAssertEqual(model.pending, [])
        try await afterTheQueuesTurn(until: { try kept() == ToldOnce() })
        XCTAssertEqual(try kept(), ToldOnce(), "the reservation warned of still told of once sent again")

        try keep(warned)
        try await store.queue(due("昼の番組", programme: 4337))
        await model.connect()
        try await untilIdle(model)
        try await afterTheQueuesTurn(until: { try kept() == ToldOnce(stop: .another) })
        XCTAssertEqual(try kept(), ToldOnce(stop: .another), "the reservations warned of still told of once sent")

        // One waiting that the attach's sending passed over, the recorder too busy, and was told of since.
        let program = try await programmesNotReserved(model, 1)[0]
        let request = try XCTUnwrap(ReservationRequest(program: program, quality: "DR", repeating: "none"))
        let byHand = PendingReservation(request: request, serviceName: program.serviceName)
        try await store.queue(byHand)
        try keep(ToldOnce(rows: [byHand.id]))
        await model.loadPending()
        let reserved = await model.reserve(program, on: .recorder, quality: "DR", repeating: "none")
        XCTAssertEqual(reserved, .made(saying: nil))
        XCTAssertEqual(model.pending, [], "the reservation made by hand still waits")
        try await afterTheQueuesTurn(until: { try kept() == ToldOnce() })
        XCTAssertEqual(try kept(), ToldOnce(), "the reservation warned of still told of once reserved by hand")
    }

    /// The recorder's warning, the same way: a forgetting of it asked for real -- a reservation made by hand, the
    /// recorder given up on, so that it is kept to go by itself and takes no turn of the queue's -- that waits
    /// for the queue's turn while the demo begins is made all the same, of the real queue, as it was asked. Told
    /// of: another recorder answering, and a reservation no longer in the queue, which is told of no more once
    /// the queue's turn has come round. The test holds the queue's turn while the reservation is made and the
    /// demo begun, and lets it go once the demo's cache has taken the real one's place.
    func testTheRecordersForgettingAskedBeforeTheDemoBeganIsMadeOfTheRealQueue() async throws {
        try await theRecordersForgettingAcrossTheDemo(toldOfTheRowKept: false)
    }

    /// The same with the reservation just kept told of: it still waits in the real queue, and nothing changes,
    /// though the demo's queue, the one in play by the turn, has none of it.
    func testTheRecordersForgettingAskedBeforeTheDemoBeganReadsTheRealQueue() async throws {
        try await theRecordersForgettingAcrossTheDemo(toldOfTheRowKept: true)
    }

    /// The two rows above.
    private func theRecordersForgettingAcrossTheDemo(toldOfTheRowKept: Bool) async throws {
        let (bench, recorder, model) = try await connectedHome()
        let kept = KeptIn(bench.defaults, DefaultsKey.recorderTold)
        let programme = try await theDemosProgramme(model, in: try XCTUnwrap(model.store))
        await recorder.goQuiet(for: 1000)
        await model.connect()
        try await untilGivenUp(model)
        let real = try XCTUnwrap(model.store)
        let turn = Held()
        addTeardownBlock { await turn.letGo() }
        let holding = Task { await PendingQueue.betweenFlushes { await turn.wait() } }
        try await within(10, "the queue's turn was never had") { await turn.untilCome() }

        let reserved = try await within(10, "the reservation never came back while the queue's turn was held") {
            await model.reserve(programme, on: .recorder, quality: "DR", repeating: "none")
        }
        guard case .waiting(let row, _) = reserved else {
            return XCTFail("set up wrong: the reservation was meant to be kept to go by itself: \(reserved)")
        }
        let told = ToldOnce(stop: .another, rows: [toldOfTheRowKept ? row.id : "サンプルの行"])
        kept.value = told
        let entering = Task { await model.enterDemo() }
        try await until("the demo's cache never took the real one's place") { model.store !== real }
        await turn.letGo()
        _ = try await within(10, "the queue's turn held was never over") { await holding.value }
        try await within(10, "the demo was never entered") { await entering.value }

        if toldOfTheRowKept {
            try await afterTheQueuesTurn()
            XCTAssertEqual(kept.value, told, "forgotten while the reservation told of still waits in the real queue")
        } else {
            try await afterTheQueuesTurn(until: { kept.value == ToldOnce(stop: .another) })
            XCTAssertEqual(kept.value, ToldOnce(stop: .another),
                           "a reservation no longer in the queue still told of once the demo began")
        }
    }

    /// The Shortcuts action telling as the app, opened at the same arrival, sends what waits itself: what is
    /// told once is decided, posted and kept inside the queue's turn, and the screens' sending waits for that.
    /// The action, the recorder not answering it, tells of a reservation that has not reached the recorder,
    /// and is held there by the test. The screens' sending -- a pull-down -- is begun meanwhile, its line up,
    /// and its round does not begin while the action is telling. Let go, the action keeps the reservation as
    /// told of; the screens then send it and take it off what is kept. So nothing kept names the reservation,
    /// and the action told of it once, before it was sent; the withdrawal that follows the forgetting is not
    /// seen on the bench, whose notifications are off.
    func testTheScreensSendingWaitsForTheActionsTellingAndTakesItsNoticeAway() async throws {
        let (bench, recorder, model) = try await connectedHome()
        try await afterTheQueuesTurn()
        let store = try GuideStore(path: bench.guidePath)
        let evening = due("夕方の番組", programme: 4331)
        try await store.queue(evening)
        await model.loadPending()
        let kept = KeptIn(bench.defaults, DefaultsKey.recorderTold)
        let held = Held()
        addTeardownBlock { await held.letGo() }
        let notices = Notices()
        let action = Task {
            await BackgroundWork.sendWaiting(client: aClient(of: SilentRecorder()), store: store, macs: .none,
                                             told: { kept.value ?? ToldOnce() }, nextRun: Self.nextRun,
                                             now: Self.dueAt, tell: { _, news in
                notices.note(news.notYet)
                await held.wait()
                if let news = news.kept { kept.value = news }
            })
        }
        try await within(10, "the action never came to tell what it tells once") { await held.untilCome() }
        let count = await recorder.heard.count
        let ended = Flag()
        let sending = Task {
            await model.refreshReservations()
            ended.yes = true
        }
        // Up while the sending waits for its round; over already where nothing held it back.
        try await until("the screens' sending never put its line up") {
            model.busy == RecorderDriver.sendingLine || ended.yes
        }

        var turns = 0
        while turns < 20_000, await recorder.heard(since: count).allSatisfy({ $0 == Ask.description }) {
            turns += 1
            await Task.yield()
        }
        expectEqual(await recorder.heard(since: count).filter { $0 != Ask.description }, [],
                    "the screens' round began while the action was telling")
        await held.letGo()
        let acted = try await within(10, "the action never ended") { await action.value }
        try await within(10, "the screens' sending never ended") { await sending.value }
        try await afterTheQueuesTurn(until: { kept.value == ToldOnce() })

        XCTAssertEqual(acted.sending, .unreachable)
        XCTAssertEqual(model.pending, [], "the screens' sending did not send the reservation")
        XCTAssertEqual(kept.value, ToldOnce(), "the reservation the screens sent is still told of")
        XCTAssertEqual(notices.all, [Self.notYet("夕方の番組") + Self.notAnswering],
                       "the action did not tell of the reservation once, before it was sent")
    }

    /// A pull-down while the Shortcuts action is telling, with nothing to send: what follows the screens'
    /// sending -- what the runs told once of reservations that no longer wait, forgotten -- is made in the
    /// queue's turn, and so not while the action is telling, never from what was kept before it and written
    /// over what it kept. Kept before: another recorder told of, and a reservation told of that has gone since.
    /// What waits is held with a reason, so that the action has nothing to send and the pull-down nothing to
    /// send either. The action is held as it tells; the pull-down is made meanwhile, and what was kept is not
    /// written while the action is telling. Let go, the action keeps that nothing is told of, the stop with it,
    /// which a forgetting made from what was kept before would have kept.
    func testThePullDownForgetsWhatWasToldOnceOnlyAfterARunHasToldIt() async throws {
        let (bench, _, model) = try await connectedHome()
        try await afterTheQueuesTurn()
        let store = try GuideStore(path: bench.guidePath)
        let gone = due("朝の番組", programme: 4336)
        var held = due("夕方の番組", programme: 4331)
        held.problem = "前に断られた理由"
        try await store.queue(held)
        await model.loadPending()
        let kept = KeptIn(bench.defaults, DefaultsKey.recorderTold)
        let before = ToldOnce(stop: .another, rows: [gone.id])
        kept.value = before
        let telling = Held()
        addTeardownBlock { await telling.letGo() }
        let action = Task {
            await BackgroundWork.sendWaiting(client: aClient(of: SilentRecorder()), store: store, macs: .none,
                                             told: { kept.value ?? ToldOnce() }, nextRun: Self.nextRun,
                                             now: Self.dueAt, tell: { _, news in
                await telling.wait()
                if let news = news.kept { kept.value = news }
            })
        }
        try await within(10, "the action never came to tell what it tells once") { await telling.untilCome() }

        try await within(10, "the pull-down never came back") { await model.refreshReservations() }
        for _ in 0..<100_000 where kept.value == before { await Task.yield() }
        XCTAssertEqual(kept.value, before,
                       "what follows the screens' sending was made while the action was telling")
        await telling.letGo()
        let acted = try await within(10, "the action never ended") { await action.value }
        try await afterTheQueuesTurn()

        XCTAssertEqual(acted.sending, .nothingWaiting)
        XCTAssertEqual(kept.value, ToldOnce(), "what the action kept was not what is kept")
    }

    /// The cache made over to another recorder while a night is telling what it tells once of the recorder
    /// before: what the make-over forgets of what was told is forgotten in the queue's turn as well, after the
    /// telling, so that nothing the night kept of the recorder before stays. The night, nobody answering it,
    /// tells of a reservation that has not reached the recorder, and is held as it keeps that; the screens
    /// take up another recorder at the address meanwhile. Once the night has ended and the queue's turn has come
    /// round, nothing is kept.
    func testACacheMadeOverWhileANightIsTellingKeepsNothingOfTheRecorderBefore() async throws {
        let (bench, recorder, model) = try await connectedHome()
        let store = try GuideStore(path: bench.guidePath)
        try await store.queue(due("夕方の番組", programme: 4331))
        let kept = KeptIn(bench.defaults, DefaultsKey.recorderTold)
        let held = Held()
        addTeardownBlock { await held.letGo() }
        var tell = telling(Tellings())
        tell.kept = { _, _, told in
            await held.wait()
            kept.value = told
        }
        let night = Task { [tell] in
            await BackgroundWork.refresh(client: aClient(of: SilentRecorder()), store: store, macs: .none,
                                         givesTheGuide: true, telling: tell, told: { kept.value ?? ToldOnce() },
                                         nextRun: Self.nextRun)
        }
        try await within(10, "the night never came to keep what it told once") { await held.untilCome() }

        await recorder.become(2)
        try await within(10, "the connect to the second recorder never came back") { await model.connect() }
        try await untilIdle(model)
        expectEqual(try await store.owner(), NamedRecorder.udn(2), "the cache was meant to be made over")
        await held.letGo()
        _ = try await within(10, "the night never ended") { await night.value }
        try await afterTheQueuesTurn(until: { kept.value == nil })

        XCTAssertNil(kept.value, "what the night told of the recorder before is kept over the cache made over")
    }
}
