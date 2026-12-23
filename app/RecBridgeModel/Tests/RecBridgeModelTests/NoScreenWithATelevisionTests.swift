import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The phone's queue in a home with a television saved, as a run with no screen and a registration meet it: the
/// action and the television's run racing the screens' sending, a registration while a run is out, and what is told
/// once and what a registration or taking the television away takes of it.
@MainActor
final class NoScreenWithATelevisionTests: QueueWithATelevisionBench {
    // MARK: - with no screen

    /// The Shortcuts action's answer in a home with a television: the recorder's sentence, as it reads with a
    /// television saved, then the television's, joined with a full stop; a device with nothing to say is left
    /// out, and 「送信待ちの予約はありません。」 is said once where neither has anything. With no sending of the
    /// television's -- no television saved, or the demo -- the answer is the one a home with a recorder alone
    /// has always had, letter for letter. In a home with a television and no recorder the recorder's sentence
    /// for that is not said, and the television's is the answer.
    ///
    /// One real sending of each device, made against the fakes, stands for a round that went; so does one of
    /// the television's that found nothing left to send, and one stopped for its disk or for want of a
    /// registration. A round of the recorder's with nothing in it is left out beside the television's; one
    /// that its silence cut short before anything went is said, and so is one whose silence met a reservation's
    /// create, in the sentence written on the reservation it holds, with its own full stop left out before the
    /// television's sentence as any other's is.
    func testTheActionAnswersForTheRecorderAndThenTheTelevision() async throws {
        let recorder = NamedRecorder(1)
        let home = try await launch(with: recorder)
        let (model, television, store) = (home.model, home.television, home.store)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await store.queue(waiting("朝の番組", startingIn: 120, programme: 4321))
        try await store.queue(forTheTelevision(waiting("サンプル劇場", startingIn: 120, programme: 4401)))
        func client(with credentials: any TVCredentialStore) -> ScalarClient {
            ScalarClient(host: Bench.tvHost, transport: television, credentials: credentials)
        }
        func sendToTheTelevision(with credentials: any TVCredentialStore) async -> NoScreenSending {
            await TVDriver.sendWithNoScreen(client(with: credentials), store: store, knownAs: nil)
        }
        let recorders = await BackgroundWork.sendWaiting(client: aClient(of: recorder), store: store, macs: .none)
        func recordersRound() async -> BackgroundWork.Sending {
            .sent(await PendingQueue.flush(client: aClient(of: recorder), store: store))
        }
        let nothingForTheRecorder = await recordersRound()
        try await store.queue(waiting("昼の番組", startingIn: 150, programme: 4322))
        await recorder.goQuiet(on: Self.list)
        let recorderCutShort = await recordersRound()
        await recorder.goQuiet(on: Self.create)
        let recorderHeld = await recordersRound()
        let televisions = await sendToTheTelevision(with: model.surroundings.tvCredentials)
        let nothingLeft = NoScreenSending.sent(
            await PendingQueue.flush(client: client(with: model.surroundings.tvCredentials), store: store))
        try await store.queue(forTheTelevision(waiting("サンプル紀行", startingIn: 180, programme: 4402)))
        let unregistered = await sendToTheTelevision(with: MemoryTVCredentials())
        await television.unmount()
        let diskAway = await sendToTheTelevision(with: model.surroundings.tvCredentials)

        let made = (recorder: Said.sent("朝の番組", naming: "レコーダー"), tv: Said.sent("サンプル劇場", naming: "テレビ"))
        let nothing = "送信待ちの予約はありません。"
        let notAnswering = "テレビが応答しないため送っていません。次にテレビにつながったときに送ります。"
        for sending in [recorders, .nothingWaiting, .unreachable, .anotherRecorder, .noRecorder, .demo] {
            XCTAssertEqual(BackgroundWork.saying(sending, beside: nil, televisionSaved: false),
                           BackgroundWork.saying(sending, televisionSaved: false), "\(sending)")
        }
        XCTAssertEqual(BackgroundWork.saying(recorders, beside: nil, televisionSaved: false),
                       Said.sent("朝の番組") + "。")
        let cases: [(String, BackgroundWork.Sending, NoScreenSending, String)] = [
            ("nothing anywhere", .nothingWaiting, .nothingWaiting, nothing),
            ("nothing left for the television", .nothingWaiting, nothingLeft, nothing),
            ("both made", recorders, televisions, made.recorder + "。" + made.tv + "。"),
            ("nothing in the recorder's round", nothingForTheRecorder, televisions, made.tv + "。"),
            ("the recorder's round cut short", recorderCutShort, televisions,
             "途中でレコーダーの応答がなくなりました。送信待ちの予約はそのまま残しています。" + made.tv + "。"),
            ("the recorder's round silent at a create", recorderHeld, televisions,
             Said.heldAfterSilence + made.tv + "。"),
            ("the recorder away", .unreachable, .nothingWaiting, "レコーダーに接続できませんでした。送信待ちの予約はそのまま残しています。"),
            ("the television away", .nothingWaiting, .unreachable, notAnswering),
            ("another of each", .anotherRecorder, .anotherAnswered,
             "これまでとは別のレコーダーが応答したため、送信待ちの予約はそのまま残しています。アプリを開いて確かめてください。"
                + "追加したテレビとは別の機器が応答しました。設定の「テレビ」で「テレビを外す」を選んでから、"
                + "もう一度追加してください。"),
            ("the television's disk away", .nothingWaiting, diskAway,
             "録画用の USB HDD が見つからないため、テレビへの録画予約は送っていません。"),
            ("no registration kept", .nothingWaiting, unregistered,
             "テレビへの登録が必要です。設定の「テレビ」から登録してください。"),
            ("a television alone, made", .noRecorder, televisions, made.tv + "。"),
            ("a television alone, away", .noRecorder, .unreachable, notAnswering),
            ("a television alone, nothing waiting", .noRecorder, .nothingWaiting, nothing),
        ]
        for (name, recorders, television, said) in cases {
            XCTAssertEqual(BackgroundWork.saying(recorders, beside: television, televisionSaved: true), said, name)
        }
        XCTAssertEqual(BackgroundWork.saying(.demo, beside: nil, televisionSaved: true), "サンプルデータの表示中は送りません。")
    }

    /// The screens and a run with no screen sending at once -- the app open as the action runs on arriving
    /// home -- make a television's reservation once. The screens' pull-down is held at the television's create;
    /// the action, with a client and a connection to the cache of its own, reads the MAC and then waits its turn
    /// (`PendingQueue.flush`), reading the queue afresh once it has it. Made by each, it would be on the
    /// television twice.
    func testTheScreensAndARunWithNoScreenAtOnceMakeATelevisionsReservationOnce() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television, door) = (home.model, home.television, home.door)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let host = try XCTUnwrap(model.tvHost)
        // Queued once the television is connected: its first connect would have sent it by itself.
        try await home.store.queue(forTheTelevision(waiting("サンプル劇場", startingIn: 120, programme: 4401)))
        let theirs = try GuideStore(path: try model.guidePath())
        let client = ScalarClient(host: Bench.tvHost, transport: door, credentials: model.surroundings.tvCredentials)
        let readsTheMAC = "getSystemSupportedFunction cookie=no pin=no"
        await door.hold(only: Self.tvCreate)

        let screens = Task { await host.refreshReservations() }
        try await until("the screens' sending never reached the create") { await door.isHolding }
        try await untilInLineForTheTurn(1, "set up wrong: another than the screens' sending was in line")
        let macReads = await television.calls.filter { $0 == readsTheMAC }.count
        let action = Task {
            await televisionsRun(client: client, store: theirs)
        }
        try await until("the action never read the MAC") {
            await television.calls.filter { $0 == readsTheMAC }.count > macReads
        }
        try await untilInLineForTheTurn(2, "the action did not wait for the queue's turn behind the screens' sending")
        await door.letGo()
        await screens.value
        let run = await action.value

        expectEqual(await television.calls.filter { $0.hasPrefix(Self.tvCreate) }.count, 1, "made by each")
        expectEqual(await television.schedules.map(\.eventId), [4401])
        expectEqual(try await home.store.pendingReservations(), [])
        guard case .sent(let round) = run.sending else { return XCTFail("the action ran no round: \(run.sending)") }
        XCTAssertTrue(round.sent.isEmpty && round.alreadyThere.isEmpty && round.stopped == nil,
                      "the action's round found something to send")
        XCTAssertNil(TVDriver.says(run.sending, naming: "テレビ"))
    }

    /// What a run with no screen tells is read from the queue as the run left it, against the next run it is
    /// handed. A reservation the television makes is said as made, naming the television, and one it turns
    /// down as turned down, and neither is told as not having reached it. With the television silent, a
    /// reservation due before the next run is told in a notice of its own, ending with the television not
    /// answering; the same run again, from what the last one handed back, tells nothing. One due an hour after
    /// the next run is not told.
    func testWhatARunWithNoScreenTellsIsReadFromTheQueueItLeft() async throws {
        let bench = try aBench()
        let store = try GuideStore(path: bench.guidePath)
        let television = DemoTV()
        await television.receives([DemoTV.Station()])
        let client = ScalarClient(host: Bench.tvHost, transport: television,
                                  credentials: await registered(with: television))
        let nextRun = Date().addingTimeInterval(6 * 3600)
        func run(from told: ToldOnce) async -> (sending: NoScreenSending, notices: NoScreenNotices, told: ToldOnce) {
            await televisionsRun(client: client, store: store, told: { told }, nextRun: nextRun)
        }
        try await store.queue(forTheTelevision(waiting("サンプル劇場", startingIn: 120, programme: 4401)))
        try await store.queue(notListed("サンプル特番", programme: 4405))

        let went = await run(from: ToldOnce())

        XCTAssertEqual(went.notices, NoScreenNotices(queue: Said.sent("サンプル劇場", naming: "テレビ") + "。"
                                                + Said.refused("サンプル特番", naming: "テレビ")))

        await television.goSilent()
        let late = forTheTelevision(waiting("サンプル紀行", startingIn: 120, programme: 4402))
        try await store.queue(late)
        try await store.queue(forTheTelevision(waiting("サンプル天気", startingIn: 7 * 60, programme: 4403)))

        let silent = await run(from: went.told)

        XCTAssertEqual(silent.notices, NoScreenNotices(notYet: "テレビにまだ届いていない予約があります（「サンプル紀行」"
                                                  + "\(startInJapan(late)) から）。"
                                                  + "テレビが応答しないため送っていません。次にテレビにつながったときに送ります"))
        let again = await run(from: silent.told)
        XCTAssertEqual(again.notices, NoScreenNotices(), "told a second time")
    }

    /// A registration, or a television taken away, is a change: what the runs with no screen told of the
    /// television before is forgotten with it, so that the next run tells what it finds afresh. That goes
    /// for the reservations told of as not yet at the television as well: the warning about them can end by
    /// asking for the registration, and is taken away with what was told.
    func testARegistrationAgainOrTheTelevisionTakenAwayForgetsWhatWasToldOfIt() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let model = home.model
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let told = try JSONEncoder().encode(ToldOnce(stop: .disk))
        model.defaults.set(told, forKey: DefaultsKey.tvTold)

        expectEqual(await model.registerTV(at: Bench.tvHost, pin: nil), .registered)
        XCTAssertNil(model.defaults.data(forKey: DefaultsKey.tvTold), "kept over a registration again")

        let warned = ToldOnce(stop: .registration, rows: ["サンプルの行"])
        model.defaults.set(try JSONEncoder().encode(warned), forKey: DefaultsKey.tvTold)
        expectEqual(await model.registerTV(at: Bench.tvHost, pin: nil), .registered)
        XCTAssertNil(model.defaults.data(forKey: DefaultsKey.tvTold), "the rows warned of kept over a registration")

        model.defaults.set(told, forKey: DefaultsKey.tvTold)
        model.removeTV()
        XCTAssertNil(model.defaults.data(forKey: DefaultsKey.tvTold), "kept after the television was taken away")
    }

    /// Another device answering, told last, and the television then taken away: the notice that said so stays,
    /// asking for the television to be added again, and the stop alone is kept for the registration that adds
    /// it, which forgets it. As the package answers (`ToldOnce.kept`), here through the app's own registration
    /// and テレビを外す, each passing its own kind of forgetting.
    func testAnotherDeviceToldBeforeTheTelevisionIsTakenAwayIsForgottenByTheRegistrationAfter() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let model = home.model
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        kept.value = ToldOnce(stop: .another, rows: ["サンプルの行"], registration: Date(timeIntervalSince1970: 1_793_000_000))

        model.removeTV()
        XCTAssertEqual(kept.value, ToldOnce(stop: .another), "what is kept after the television was taken away")

        // Its registration went with it: the television, its screen on to show the PIN, asks for it, and a
        // registration not made forgets nothing.
        await home.television.turn("active")
        expectEqual(await model.registerTV(at: Bench.tvHost, pin: nil), .pinNeeded)
        XCTAssertEqual(kept.value, ToldOnce(stop: .another), "forgotten by a registration not made")
        expectEqual(await model.registerTV(at: Bench.tvHost, pin: DemoTV.pin), .registered)
        XCTAssertNil(kept.value, "kept over the registration that added the television again")
    }

    /// A registration made while a run with no screen is out for the television, the run then hearing nothing
    /// of it: what is told once is decided from what is kept as the queue's turn has it, so the run keeps
    /// nothing of the registration before. Kept before: that the television wanted a registration. The run is
    /// held at its first request, the MAC; the television is registered again meanwhile; the run then hears
    /// nothing. Nothing is kept of the stop: the next run that finds the television wanting a registration
    /// says so. The registration's forgetting in the queue's turn, asked before its connect, has had its turn
    /// before the run is let go: the run then reads what is kept after it.
    func testARegistrationWhileARunIsOutIsNotUndoneByWhatTheRunKeeps() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let model = home.model
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await home.store.queue(forTheTelevision(Self.dueRow))
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        kept.value = ToldOnce(stop: .registration)
        let away = SilentRecorder(holding: true)
        addTeardownBlock { await away.letGo() }
        let client = ScalarClient(host: Bench.tvHost, transport: away, credentials: model.surroundings.tvCredentials)
        let theirs = try GuideStore(path: try model.guidePath())
        let run = Task {
            await televisionsRun(client: client, store: theirs, told: { kept.value ?? ToldOnce() },
                                 nextRun: Self.nextRun, tell: { _, told in kept.value = told })
        }
        try await until("the run never asked the television") { await away.asked == 1 }

        let registered = try await within(10, "the registration never came back while the run was held") {
            await model.registerTV(at: Bench.tvHost, pin: nil)
        }
        XCTAssertEqual(registered, .registered)
        try await afterTheQueuesTurn()
        await away.letGo()
        let ran = try await within(10, "the run never ended") { await run.value }
        try await afterTheQueuesTurn()

        XCTAssertEqual(ran.sending, .unreachable)
        XCTAssertNil(kept.value?.stop, "the registration before kept by a run that heard nothing")
    }

    /// A registration made between a run's round, which found the television wanting one, and its telling of
    /// that: the two are in one turn of the queue's, so the registration's forgetting in the turn comes wholly
    /// after the telling and takes it away -- not before it, leaving 「…登録…」 told and kept after the reader
    /// has registered. The run, with no registration of its own, is held as it tells; the television is
    /// registered again meanwhile, and its connect, whose sending of what waits takes the queue's turn, does
    /// not come back while the run is telling. Once both are done and the queue's turn has come round, nothing
    /// is kept.
    func testARegistrationBetweenARoundAndItsTellingTakesTheTellingAway() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let model = home.model
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await home.store.queue(forTheTelevision(Self.dueRow))
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        kept.value = ToldOnce(stop: .disk)
        let held = Held()
        addTeardownBlock { await held.letGo() }
        let client = ScalarClient(host: Bench.tvHost, transport: home.television, credentials: MemoryTVCredentials())
        let theirs = try GuideStore(path: try model.guidePath())
        let run = Task {
            await televisionsRun(client: client, store: theirs, told: { kept.value ?? ToldOnce() },
                                 nextRun: Self.nextRun, tell: { _, told in
                await held.wait()
                kept.value = told
            })
        }
        try await within(10, "the run never came to tell what it tells once") { await held.untilCome() }

        let returned = Flag()
        let registering = Task {
            let registered = await model.registerTV(at: Bench.tvHost, pin: nil)
            returned.yes = true
            return registered
        }
        try await until("the registration never forgot what was told") { kept.value == nil }
        for _ in 0..<100_000 where !returned.yes { await Task.yield() }
        XCTAssertFalse(returned.yes, "the registration's connect sent what waits while the run was telling")
        await held.letGo()
        let ran = try await within(10, "the run never ended") { await run.value }
        let registered = try await within(10, "the registration never came back") { await registering.value }
        try await afterTheQueuesTurn(until: { kept.value == nil })

        XCTAssertEqual(ran.told.stop, .registration, "the run was meant to find the television wanting a registration")
        XCTAssertEqual(registered, .registered)
        XCTAssertNil(kept.value, "what a run told of the registration before is kept after the registration")
    }

    /// The same with a run that opened no round: its television does not answer, and what it tells of that --
    /// the reservation not yet there, the television not answering -- is told in a turn of the queue's of its
    /// own, which the registration's connect, whose sending of what waits takes the queue's turn, waits for as
    /// it waits for a round's. Once both are done and the queue's turn has come round, nothing is kept.
    func testARegistrationWhileARunWithNoRoundTellsTakesTheTellingAway() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let model = home.model
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await home.store.queue(forTheTelevision(Self.dueRow))
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        kept.value = ToldOnce(stop: .disk)
        let held = Held()
        addTeardownBlock { await held.letGo() }
        let client = ScalarClient(host: Bench.tvHost, transport: SilentRecorder(), credentials: MemoryTVCredentials())
        let theirs = try GuideStore(path: try model.guidePath())
        let run = Task {
            await televisionsRun(client: client, store: theirs, told: { kept.value ?? ToldOnce() },
                                 nextRun: Self.nextRun, tell: { _, told in
                await held.wait()
                kept.value = told
            })
        }
        try await within(10, "the run never came to tell what it tells once") { await held.untilCome() }

        let returned = Flag()
        let registering = Task {
            let registered = await model.registerTV(at: Bench.tvHost, pin: nil)
            returned.yes = true
            return registered
        }
        try await until("the registration never forgot what was told") { kept.value == nil }
        for _ in 0..<100_000 where !returned.yes { await Task.yield() }
        XCTAssertFalse(returned.yes, "the registration's connect sent what waits while the run was telling")
        await held.letGo()
        let ran = try await within(10, "the run never ended") { await run.value }
        let registered = try await within(10, "the registration never came back") { await registering.value }
        try await afterTheQueuesTurn(until: { kept.value == nil })

        XCTAssertEqual(ran.sending, .unreachable, "the run was meant to find the television not answering")
        XCTAssertEqual(registered, .registered)
        XCTAssertNil(kept.value, "what a run told of the registration before is kept after the registration")
    }

    /// A registration made while a run with no screen waits for the queue's turn behind a sending of the
    /// screens': the run's round goes after the registration, with what it registered, so that what the run
    /// finds is of the television as it is registered now, and the registration's forgetting in the turn,
    /// which comes after the run's telling, leaves what the run kept. The screens' sending is held at the
    /// disk's read, in the turn; the run, begun meanwhile, reads the MAC and is waited for until it has asked
    /// for the queue's turn behind it. The television is registered again, whose connect does not come back
    /// while the screens' sending is held, and its disk is taken away. Let go, the run finds the disk away and
    /// the reservation not yet there, and keeps that. Once the registration is back and the queue's turn has
    /// come round, what the run kept stands.
    func testARunWaitingForTheTurnAsTheTelevisionIsRegisteredAgainKeepsWhatItFinds() async throws {
        try await aRunWaitingForTheTurnKeepsWhatItFinds(acrossRegistrations: 1)
    }

    /// The same with the television registered twice while the run waits, its round going with the second
    /// registration's cookie: the first registration's forgetting in the turn, which comes after the run's
    /// telling as well, leaves what the run kept too.
    func testARunWaitingForTheTurnAsTheTelevisionIsRegisteredTwiceKeepsWhatItFinds() async throws {
        try await aRunWaitingForTheTurnKeepsWhatItFinds(acrossRegistrations: 2)
    }

    /// The two rows above, with `count` registrations. Something is set as kept after the registrations'
    /// forgettings at once, for the run to read in its turn: a run that reads anything else had its turn after
    /// a forgetting in the turn, and the row was not set up as it means to be.
    private func aRunWaitingForTheTurnKeepsWhatItFinds(acrossRegistrations count: Int) async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television, door) = (home.model, home.television, home.door)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await afterTheQueuesTurn()
        let host = try XCTUnwrap(model.tvHost)
        let row = forTheTelevision(Self.dueRow)
        try await home.store.queue(row)
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        let client = ScalarClient(host: Bench.tvHost, transport: door, credentials: model.surroundings.tvCredentials)
        let theirs = try GuideStore(path: try model.guidePath())
        let readsTheMAC = "getSystemSupportedFunction cookie=no pin=no"
        await door.hold(only: Self.tvDiskRead)

        let screens = Task { await host.refreshReservations() }
        try await until("the screens' sending never reached the disk") { await door.isHolding }
        try await untilInLineForTheTurn(1, "set up wrong: another than the screens' sending was in line")
        let macReads = await television.calls.filter { $0 == readsTheMAC }.count
        let read = Read()
        let run = Task {
            await televisionsRun(client: client, store: theirs, told: {
                let told = kept.value
                read.note(told)
                return told ?? ToldOnce()
            }, nextRun: Self.nextRun, tell: { _, told in kept.value = told })
        }
        try await until("the run never read the MAC") {
            await television.calls.filter { $0 == readsTheMAC }.count > macReads
        }
        try await untilInLineForTheTurn(2, "the run never asked for the queue's turn behind the screens' sending")

        var registering: [Task<TVRegistered, Never>] = []
        let returned = Returned()
        for _ in 0..<count {
            kept.value = ToldOnce(stop: .registration)
            registering.append(Task {
                let registered = await model.registerTV(at: Bench.tvHost, pin: nil)
                returned.yes = true
                return registered
            })
            try await until("the registration never forgot what was told") { kept.value == nil }
        }
        let marker = ToldOnce(stop: .another)
        kept.value = marker
        for _ in 0..<100_000 where !returned.yes { await Task.yield() }
        XCTAssertFalse(returned.yes, "a registration's connect sent what waits while the screens' sending was held")
        await television.unmount()
        await door.letGo()
        try await within(10, "the screens' sending never ended") { await screens.value }
        let ran = try await within(10, "the run never ended") { await run.value }
        for registration in registering {
            let registered = try await within(10, "a registration never came back") { await registration.value }
            XCTAssertEqual(registered, .registered)
        }
        try await afterTheQueuesTurn()

        XCTAssertEqual(read.value, marker,
                       "set up wrong: a registration's forgetting in the turn came before the run's telling")
        XCTAssertEqual(ran.told.stop, .disk, "the run was meant to find the disk away")
        XCTAssertEqual(ran.told.rows, [row.id], "the run was meant to find the reservation not yet there")
        XCTAssertEqual(kept.value, ran.told, "what the run found of the television as registered now is not kept")
    }

    /// A run waiting for the queue's turn as the television is registered again, whose round begins under the
    /// registration's own cookie, which the registration's connect then renews before the registration's
    /// forgetting in the turn has come: what the run kept under the registration's cookie stands, though the
    /// cookie in the store by then is the renewal's. The registration's cookie comes with no Max-Age here, so
    /// that it is due for a renewal at once. The screens' sending is held at the disk's read, in the turn; the
    /// run, begun meanwhile on a way to the television of its own that holds its disk's read, reads the MAC
    /// and is waited for until it has asked for the queue's turn behind it. The television is registered again,
    /// and its connect is held at the disk's read, before its renewal; its disk is taken away. The screens'
    /// sending is let go alone, so that the run's round begins, and is held at its disk's read; then the
    /// connect, which renews the cookie. Let go, the run finds the disk away and the reservation not yet there,
    /// and keeps that. Once the registration is back and the queue's turn has come round, what the run kept
    /// stands.
    func testARunWhoseRoundBeganUnderARegistrationRenewedSinceKeepsWhatItFinds() async throws {
        let home = try await launch(with: NamedRecorder(1), shaped: true)
        let (model, television, door) = (home.model, home.television, home.door)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await afterTheQueuesTurn()
        let host = try XCTUnwrap(model.tvHost)
        let store = try XCTUnwrap(model.surroundings.tvCredentials as? ShapedTVCredentials)
        store.dropsMaxAge = true
        let row = forTheTelevision(Self.dueRow)
        try await home.store.queue(row)
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        let own = HeldTelevision(television, holding: false)
        await own.hold(only: Self.tvDiskRead)
        addTeardownBlock { await own.letGo() }
        let client = ScalarClient(host: Bench.tvHost, transport: own, credentials: store)
        let theirs = try GuideStore(path: try model.guidePath())
        let readsTheMAC = "getSystemSupportedFunction cookie=no pin=no"
        await door.hold(only: Self.tvDiskRead)

        let screens = Task { await host.refreshReservations() }
        try await until("the screens' sending never reached the disk") { await door.isHolding }
        try await untilInLineForTheTurn(1, "set up wrong: another than the screens' sending was in line")
        let macReads = await television.calls.filter { $0 == readsTheMAC }.count
        let read = Read()
        let run = Task {
            await televisionsRun(client: client, store: theirs, told: {
                let told = kept.value
                read.note(told)
                return told ?? ToldOnce()
            }, nextRun: Self.nextRun, tell: { _, told in kept.value = told })
        }
        try await until("the run never read the MAC") {
            await television.calls.filter { $0 == readsTheMAC }.count > macReads
        }
        try await untilInLineForTheTurn(2, "the run never asked for the queue's turn behind the screens' sending")

        let before = store.load()?.cookieReceived
        kept.value = ToldOnce(stop: .registration)
        let returned = Returned()
        let registering = Task {
            let registered = await model.registerTV(at: Bench.tvHost, pin: nil)
            returned.yes = true
            return registered
        }
        try await until("the registration never forgot what was told") { kept.value == nil }
        let registration = store.load()?.cookieReceived
        XCTAssertNotEqual(registration, before, "set up wrong: the registration kept no cookie of its own")
        let marker = ToldOnce(stop: .another)
        kept.value = marker
        await television.unmount()
        await door.letGoFirst()
        try await within(10, "the screens' sending never ended") { await screens.value }
        try await until("the run's round never reached the disk") { await own.isHolding }
        await door.letGo()
        try await until("the registration's connect never renewed the cookie") {
            store.load()?.cookieReceived != registration
        }
        XCTAssertFalse(returned.yes, "set up wrong: the registration came back before the run's telling")
        await own.letGo()
        let ran = try await within(10, "the run never ended") { await run.value }
        let registered = try await within(10, "the registration never came back") { await registering.value }
        try await afterTheQueuesTurn()

        XCTAssertEqual(read.value, marker,
                       "set up wrong: the registration's forgetting in the turn came before the run's telling")
        XCTAssertEqual(registered, .registered)
        XCTAssertEqual(ran.told.stop, .disk, "the run was meant to find the disk away")
        XCTAssertEqual(ran.told.registration, registration, "the run's round was meant to begin under the registration")
        XCTAssertEqual(kept.value, ran.told, "what the run found under the registration's cookie is not kept")
    }

    /// A run that learns nothing of the television -- it does not answer -- as it waits for the queue's turn
    /// behind a sending of the screens', the television being registered again meanwhile, and what a run whose
    /// round began before the registration told -- that the television wanted one -- kept after the
    /// registration's forgetting at once. The run carries that on under the registration it was told under,
    /// and the registration's forgetting in the turn, which comes after the run's telling, forgets it: it is not
    /// left kept under the registration's own cookie, its notice standing and the next want of a registration
    /// read as told already. The screens' sending is held at the disk's read, in the turn, and so is the
    /// registration's connect; the run, begun meanwhile, asks the television, and is waited for until it has
    /// asked for the queue's turn behind the screens' sending. Once the registration is back and the queue's
    /// turn has come round, nothing is kept.
    func testARunThatLearntNothingAcrossARegistrationLeavesWhatWasToldBeforeToItsForgetting() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, door) = (home.model, home.door)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await afterTheQueuesTurn()
        let host = try XCTUnwrap(model.tvHost)
        try await home.store.queue(forTheTelevision(Self.dueRow))
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        let before = try XCTUnwrap(model.surroundings.tvCredentials.load()?.cookieReceived)
        let silent = SilentRecorder()
        let client = ScalarClient(host: Bench.tvHost, transport: silent, credentials: model.surroundings.tvCredentials)
        let theirs = try GuideStore(path: try model.guidePath())
        await door.hold(only: Self.tvDiskRead)

        let screens = Task { await host.refreshReservations() }
        try await until("the screens' sending never reached the disk") { await door.isHolding }
        try await untilInLineForTheTurn(1, "set up wrong: another than the screens' sending was in line")
        let read = Read()
        let run = Task {
            await televisionsRun(client: client, store: theirs, told: {
                let told = kept.value
                read.note(told)
                return told ?? ToldOnce()
            }, nextRun: Self.nextRun, tell: { _, told in kept.value = told })
        }
        try await until("the run never asked the television") { await silent.asked == 1 }
        try await untilInLineForTheTurn(2, "the run never asked for the queue's turn behind the screens' sending")

        kept.value = ToldOnce(stop: .disk)
        let registering = Task { await model.registerTV(at: Bench.tvHost, pin: nil) }
        try await until("the registration never forgot what was told") { kept.value == nil }
        let toldBefore = ToldOnce(stop: .registration, registration: before)
        kept.value = toldBefore
        await door.letGo()
        try await within(10, "the screens' sending never ended") { await screens.value }
        let ran = try await within(10, "the run never ended") { await run.value }
        let registered = try await within(10, "the registration never came back") { await registering.value }
        try await afterTheQueuesTurn(until: { kept.value == nil })

        XCTAssertEqual(read.value, toldBefore,
                       "set up wrong: the run's turn came before what was told before the registration was kept")
        XCTAssertEqual(ran.sending, .unreachable, "the run was meant to find the television not answering")
        XCTAssertEqual(registered, .registered)
        XCTAssertNil(kept.value, "what was told under the registration before is kept after the registration")
    }

    /// A run that learns nothing of the television -- it reads the MAC, and its round's first request meets
    /// silence -- as it waits for the queue's turn behind a sending of the screens', the television being
    /// registered again meanwhile, with nothing told kept after the registration's forgetting at once: its round
    /// begins under the registration, and what it keeps -- the reservation not yet there, found late -- is kept
    /// under that registration, and stays after the registration's forgetting in the turn, which comes after the
    /// run's telling. The notice of it is true of the television as registered now, and is not taken away.
    /// The screens' sending is held at the disk's read, in the turn; the run, begun meanwhile on a way to the
    /// television of its own, reads the MAC, its television then going silent, and is waited for until it has
    /// asked for the queue's turn behind the screens' sending. The television is registered again, whose
    /// connect does not come back while the screens' sending is held, and its disk is taken away, so that the
    /// connect sends nothing. Nothing told is set as kept after the forgetting at once, for the run to read in
    /// its turn: a run that reads anything else had its turn after a forgetting in the turn, and the row was
    /// not set up as it means to be. Once the registration is back and the queue's turn has come round, what
    /// the run kept stands.
    func testARunThatLearntNothingWithNothingToldSinceARegistrationKeepsWhatItFinds() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television, door) = (home.model, home.television, home.door)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await afterTheQueuesTurn()
        let host = try XCTUnwrap(model.tvHost)
        let row = forTheTelevision(Self.dueRow)
        try await home.store.queue(row)
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        let credentials = model.surroundings.tvCredentials
        let before = credentials.load()?.cookieReceived
        let own = DemoTV()
        let client = ScalarClient(host: Bench.tvHost, transport: own, credentials: credentials)
        let theirs = try GuideStore(path: try model.guidePath())
        let readsTheMAC = "getSystemSupportedFunction cookie=no pin=no"
        await door.hold(only: Self.tvDiskRead)

        let screens = Task { await host.refreshReservations() }
        try await until("the screens' sending never reached the disk") { await door.isHolding }
        try await untilInLineForTheTurn(1, "set up wrong: another than the screens' sending was in line")
        let read = Read()
        let run = Task {
            await televisionsRun(client: client, store: theirs, told: {
                let told = kept.value
                read.note(told)
                return told ?? ToldOnce()
            }, nextRun: Self.nextRun, tell: { _, told in kept.value = told })
        }
        try await until("the run never read the MAC") { await own.calls.contains(readsTheMAC) }
        await own.goSilent()
        try await untilInLineForTheTurn(2, "the run never asked for the queue's turn behind the screens' sending")

        kept.value = ToldOnce(stop: .disk)
        let returned = Returned()
        let registering = Task {
            let registered = await model.registerTV(at: Bench.tvHost, pin: nil)
            returned.yes = true
            return registered
        }
        try await until("the registration never forgot what was told") { kept.value == nil }
        let registration = credentials.load()?.cookieReceived
        XCTAssertNotEqual(registration, before, "set up wrong: the registration kept no cookie of its own")
        let nothing = ToldOnce()
        kept.value = nothing
        for _ in 0..<100_000 where !returned.yes { await Task.yield() }
        XCTAssertFalse(returned.yes, "the registration's connect sent what waits while the screens' sending was held")
        await television.unmount()
        await door.letGo()
        try await within(10, "the screens' sending never ended") { await screens.value }
        let ran = try await within(10, "the run never ended") { await run.value }
        let registered = try await within(10, "the registration never came back") { await registering.value }
        try await afterTheQueuesTurn()

        XCTAssertEqual(read.value, nothing,
                       "set up wrong: the registration's forgetting in the turn came before the run's telling")
        XCTAssertEqual(registered, .registered)
        guard case .sent(let round) = ran.sending, round.stopped == .silent(afterSending: false) else {
            return XCTFail("the run's round was meant to meet silence at its first request: \(ran.sending)")
        }
        XCTAssertEqual(ran.told.rows, [row.id], "the run was meant to find the reservation not yet there")
        XCTAssertEqual(kept.value, ran.told, "what the run found under the registration is not kept")
        XCTAssertEqual(kept.value?.registration, registration, "what the run found is not kept under the registration")
    }

    /// A run with no round -- another television answering at the address -- that found that before the
    /// television was registered again, and waits for the queue's turn behind a sending of the screens' as it
    /// is: what it found was of the registration before, and the registration's forgetting in the turn, which
    /// comes after the run's telling, forgets it, and takes its notices away, as it does what a round begun
    /// before the registration found. The screens' sending is held at the disk's read, in the turn; the run,
    /// begun meanwhile on a way of its own to another television, reads the MAC and is waited for until it has
    /// asked for the queue's turn behind it. The television is registered again, whose connect does not come
    /// back while the screens' sending is held. Something is set as kept after the registration's forgetting at
    /// once, for the run to read in its turn. Once the registration is back and the queue's turn has come
    /// round, nothing the run found is kept.
    func testARunWithNoRoundWaitingForTheTurnAsTheTelevisionIsRegisteredAgainKeepsNothing() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, door) = (home.model, home.door)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await afterTheQueuesTurn()
        let host = try XCTUnwrap(model.tvHost)
        try await home.store.queue(forTheTelevision(Self.dueRow))
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        let another = DemoTV(mac: "f8:4e:17:00:00:0b")
        let client = ScalarClient(host: Bench.tvHost, transport: another, credentials: model.surroundings.tvCredentials)
        let theirs = try GuideStore(path: try model.guidePath())
        let readsTheMAC = "getSystemSupportedFunction cookie=no pin=no"
        await door.hold(only: Self.tvDiskRead)

        let screens = Task { await host.refreshReservations() }
        try await until("the screens' sending never reached the disk") { await door.isHolding }
        try await untilInLineForTheTurn(1, "set up wrong: another than the screens' sending was in line")
        let read = Read()
        let run = Task {
            await televisionsRun(client: client, store: theirs, mac: DemoTV.mac, told: {
                let told = kept.value
                read.note(told)
                return told ?? ToldOnce()
            }, nextRun: Self.nextRun, tell: { _, told in kept.value = told })
        }
        try await until("the run never read the MAC") { await another.calls.contains(readsTheMAC) }
        try await untilInLineForTheTurn(2, "the run never asked for the queue's turn behind the screens' sending")

        kept.value = ToldOnce(stop: .registration)
        let returned = Returned()
        let registering = Task {
            let registered = await model.registerTV(at: Bench.tvHost, pin: nil)
            returned.yes = true
            return registered
        }
        try await until("the registration never forgot what was told") { kept.value == nil }
        let marker = ToldOnce(stop: .disk)
        kept.value = marker
        for _ in 0..<100_000 where !returned.yes { await Task.yield() }
        XCTAssertFalse(returned.yes, "the registration's connect sent what waits while the screens' sending was held")
        await door.letGo()
        try await within(10, "the screens' sending never ended") { await screens.value }
        let ran = try await within(10, "the run never ended") { await run.value }
        let registered = try await within(10, "the registration never came back") { await registering.value }
        try await afterTheQueuesTurn(until: { kept.value == nil })

        XCTAssertEqual(read.value, marker,
                       "set up wrong: the registration's forgetting in the turn came before the run's telling")
        XCTAssertEqual(ran.sending, .anotherAnswered, "the run was meant to find another television")
        XCTAssertEqual(registered, .registered)
        XCTAssertNil(kept.value, "what a run with no round found before the registration is kept after it")
    }

    /// A registration made while a run with no screen has its round out, the round then stopping for want of
    /// a registration: what it heard was of the cookie before, and what the run tells once asks for no
    /// registration -- not 「…登録…」 posted, to be taken away a moment later by the registration's forgetting
    /// in the turn. What it hands back for the Shortcuts action to say is the round as it came, which says
    /// that the cookie it was sent was turned down. The run's cookie is one the television never gave, and its
    /// round is held at the disk's read; the television is registered again meanwhile, and its connect, whose
    /// sending of what waits takes the queue's turn, does not come back while the round is out. Let go, the
    /// round is refused. The run tells of the reservation not yet there as when nothing known stands in its
    /// way, and nothing it hands over to tell asks for the registration. Once both are done and the queue's
    /// turn has come round, nothing is kept.
    func testARegistrationWhileARunsRoundIsOutHasTheRunAskForNoRegistration() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television) = (home.model, home.television)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await afterTheQueuesTurn()
        try await home.store.queue(forTheTelevision(Self.dueRow))
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        kept.value = ToldOnce(stop: .disk)
        let door = HeldTelevision(television, holding: false)
        await door.hold(only: Self.tvDiskRead)
        addTeardownBlock { await door.letGo() }
        let client = ScalarClient(host: Bench.tvHost, transport: door,
                                  credentials: NeverGiven(model.surroundings.tvCredentials))
        let theirs = try GuideStore(path: try model.guidePath())
        let handed = Notices()
        let run = Task {
            await televisionsRun(client: client, store: theirs, told: { kept.value ?? ToldOnce() },
                                 nextRun: Self.nextRun, tell: { notices, told in
                handed.note(notices.queue)
                handed.note(notices.notYet)
                kept.value = told
            })
        }
        try await until("the run's round never reached the disk") { await door.isHolding }

        let returned = Flag()
        let registering = Task {
            let registered = await model.registerTV(at: Bench.tvHost, pin: nil)
            returned.yes = true
            return registered
        }
        try await until("the registration never forgot what was told") { kept.value == nil }
        for _ in 0..<100_000 where !returned.yes { await Task.yield() }
        XCTAssertFalse(returned.yes, "the registration's connect sent what waits while the run's round was out")
        await door.letGo()
        let ran = try await within(10, "the run never ended") { await run.value }
        let registered = try await within(10, "the registration never came back") { await registering.value }
        try await afterTheQueuesTurn(until: { kept.value == nil })

        XCTAssertEqual(registered, .registered)
        XCTAssertEqual(ran.told.rows.count, 1, "the run was meant to find the reservation not yet there")
        XCTAssertTrue(handed.all.contains {
            $0?.hasPrefix("テレビにまだ届いていない予約があります") == true && $0?.hasSuffix(TVDriver.opensToSend) == true
        }, "the run's notice of the reservation not yet there does not end as when nothing stands in its way: "
            + "\(handed.all)")
        XCTAssertFalse(handed.all.contains { $0?.contains(TVDriver.says(.registration)) == true },
                       "the run asked for the registration just made: \(handed.all)")
        guard case .sent(let round) = ran.sending else {
            return XCTFail("the run was meant to open a round: \(ran.sending)")
        }
        XCTAssertEqual(round.stopped, .needsPairing, "the sending handed back is not the round as it came")
        let answer = BackgroundWork.saying(.nothingWaiting, beside: ran.sending, televisionSaved: true)
        XCTAssertTrue(answer.contains(TVDriver.says(.registration)),
                      "the action's answer does not say why the reservation still waits: \(answer)")
        XCTAssertNil(kept.value, "what a run told of the registration before is kept after the registration")
    }

    /// A run with no screen whose round is refused for its cookie after the cookie in the store was renewed
    /// under it -- by the screens, as its first request that needs one went -- heard nothing of the television
    /// as it is registered now: what was told before, that the television's disk was away, is kept as it was,
    /// and not told again by the next run that finds the disk away. The run's cookie is one the television
    /// never gave, and its round is held at the disk's read while a renewal is saved where the app keeps the
    /// registration. Let go, the round is refused; nothing the run hands over asks for a registration.
    func testARoundRefusedForTheCookieBeforeARenewalKeepsTheStopToldBefore() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television) = (home.model, home.television)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await afterTheQueuesTurn()
        let row = forTheTelevision(Self.dueRow)
        try await home.store.queue(row)
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        kept.value = ToldOnce(stop: .disk)
        let door = HeldTelevision(television, holding: false)
        await door.hold(only: Self.tvDiskRead)
        addTeardownBlock { await door.letGo() }
        let saved = model.surroundings.tvCredentials
        let client = ScalarClient(host: Bench.tvHost, transport: door, credentials: NeverGiven(saved))
        let theirs = try GuideStore(path: try model.guidePath())
        let handed = Notices()
        let run = Task {
            await televisionsRun(client: client, store: theirs, told: { kept.value ?? ToldOnce() },
                                 nextRun: Self.nextRun, tell: { notices, told in
                handed.note(notices.queue)
                handed.note(notices.notYet)
                kept.value = told
            })
        }
        try await until("the run's round never reached the disk") { await door.isHolding }
        var renewed = try XCTUnwrap(saved.load())
        renewed.cookie = "renewed"
        renewed.cookieReceived = Self.dueAt
        saved.save(renewed)
        await door.letGo()
        let ran = try await within(10, "the run never ended") { await run.value }

        guard case .sent(let round) = ran.sending else {
            return XCTFail("the run was meant to open a round: \(ran.sending)")
        }
        XCTAssertEqual(round.stopped, .needsPairing, "the run's round was meant to be refused for its cookie")
        XCTAssertFalse(handed.all.contains { $0?.contains(TVDriver.says(.registration)) == true },
                       "the run asked for a registration: \(handed.all)")
        XCTAssertEqual(kept.value?.stop, .disk, "the stop told before is not kept")
        XCTAssertEqual(kept.value, ToldOnce(stop: .disk, rows: [row.id]),
                       "what was told before is not kept under the registration it was told under")
    }

    /// A registration the phone could not keep -- the store the app keeps it in keeps nothing, as a Keychain that
    /// cannot write keeps nothing and says nothing -- is not answered as made: the registration sheet says so,
    /// and nothing of the registration before changes. Every request still sends the cookie kept before, so
    /// what the runs with no screen told of the television under it still holds, and is not forgotten; the
    /// television stays on the link it was on, connected.
    func testARegistrationThePhoneCouldNotKeepIsSaidSoAndChangesNothing() async throws {
        let home = try await launch(with: NamedRecorder(1), shaped: true)
        let model = home.model
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let store = try XCTUnwrap(model.surroundings.tvCredentials as? ShapedTVCredentials)
        let before = store.load()
        let link = try XCTUnwrap(model.tv)
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        let told = ToldOnce(stop: .registration, rows: ["サンプルの行"])
        kept.value = told
        store.keepsNothing = true

        let registered = try await within(10, "the registration never came back") {
            await model.registerTV(at: Bench.tvHost, pin: nil)
        }
        try await afterTheQueuesTurn()

        XCTAssertNotEqual(registered, .registered, "a registration the phone did not keep was answered as made")
        XCTAssertEqual(registered, .failed(ScalarClient.registrationNotKept))
        XCTAssertEqual(kept.value, told, "what was told under the registration still kept is forgotten")
        XCTAssertEqual(store.load(), before, "what was kept before changed")
        XCTAssertTrue(model.tv === link, "the television's link was made afresh")
        XCTAssertEqual(model.tv?.session.connected, true, "the television is no longer connected")
    }

    /// The hour and minute a reservation starts in Japan, as a notice writes it: no leading zero.
    private func startInJapan(_ row: PendingReservation) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Tokyo")
        formatter.dateFormat = "H:mm"
        return formatter.string(from: row.request.start)
    }

    /// What the television's calls the read of its disk, the first of a round's.
    private static let tvDiskRead = "getStorageList"

    /// The credentials kept in `kept`, with a cookie no television gave in place of theirs: for a run with no
    /// screen whose round is refused for its cookie while the app's own registration is made beside it. Nothing
    /// is kept through it.
    private struct NeverGiven: TVCredentialStore {
        let kept: any TVCredentialStore

        init(_ kept: any TVCredentialStore) {
            self.kept = kept
        }

        func load() -> TVCredentials? {
            kept.load().map { credentials in
                var credentials = credentials
                credentials.cookie = "never-given"
                return credentials
            }
        }

        func save(_ credentials: TVCredentials) {}
        func remove() {}
    }
}
