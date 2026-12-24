import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The model the screens share, made the way the app makes it at launch with a recorder saved, but with
/// surroundings of its own (see `Bench`): a recorder that is either the demo's, which answers with the XML a
/// BDZ-FBT4100 sends and remembers what is done to it, or one that says nothing. Nothing here reaches the
/// network the tests run on, and nothing waits for a real timeout.
///
/// What is tested is what went wrong once and was only ever seen on a phone: a launch that waited on itself,
/// a line on screen that never cleared, a reservation made away from home, and an app that kept knocking on a
/// recorder it had given up on.
@MainActor
final class AppModelTests: XCTestCase {
    /// Launching with a recorder saved once connected inside the task every screen waits on, and connecting
    /// reads the reservations, which waited on that task: with a recorder that answered, the app waited on
    /// itself for good. Away from home, where the recorder says nothing, a search waited out the half minute of
    /// the connect before it could answer from the cache.
    func testStartAndSearchDoNotWaitForARecorderThatSaysNothing() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = SilentRecorder(holding: true)
        let model = bench.model(recorder: recorder)

        try await within(20, "start() waited for the connect") { await model.start() }
        try await until("the first connect never asked the recorder") { await recorder.asked > 0 }
        let results = try await within(10, "search() waited for the connect") { await model.search("サンプル") }
        XCTAssertFalse(results.hits.isEmpty, "the search found nothing in the cached guide")
        XCTAssertTrue(isConnecting(model), "the connect was over before the recorder had said anything")

        await recorder.letGo()
        try await untilTheConnectEnds(model)
        XCTAssertTrue(model.gaveUp)
    }

    /// The same launch with a recorder that answers, which is where the waiting on itself happened: the
    /// connect has to get as far as the reservations, and everything that waits on start() still return.
    func testStartReturnsAndTheFirstConnectFinishesWithARecorderThatAnswers() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let model = bench.model(recorder: DemoRecorder())

        try await within(20, "start() did not return") { await model.start() }
        try await until("the first connect never finished") { model.connected && !isConnecting(model) }
        XCTAssertFalse(model.reservations.isEmpty, "the connect did not read the reservations")
        expectFalse(try await within(10, "search() did not return") { await model.search("サンプル") }.hits.isEmpty)
        try await within(10, "loadReservations() did not return") { await model.loadReservations() }
        XCTAssertNil(model.busy)
    }

    /// What the overnight run and the Shortcuts action go by: they have no model, and read from the defaults
    /// where the recorder is and the MAC to wake it with. A connect is what writes those down -- the address
    /// it was answered at, the MAC the recorder reported, and the address it reported it at, which is what a
    /// recorder the router has moved is recognised by. Left unwritten, nothing fails on any screen: the guide
    /// only grows stale, night after night.
    func testAConnectWritesDownWhereTheRecorderIsAndHowToWakeIt() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let model = bench.model(recorder: DemoRecorder())
        // An address the model was given and that is not saved, as one from a launch argument is.
        bench.defaults.removeObject(forKey: DefaultsKey.recorderHost)

        await model.start()
        try await untilConnected(model)

        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderHost), Bench.host)
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMac), DemoRecorder.mac)
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMacHost), Bench.host)
        XCTAssertEqual(model.mac, DemoRecorder.mac)
    }

    /// The recorder's network settings as one answers them, with `wireless` beside its wired MAC, the one its UDN
    /// ends with (`NamedRecorder.udn(1)`).
    static func networkSettings(wireless: String) -> NamedRecorder.Answer {
        .result("<network><macAddress>F8-4E-17-00-00-01</macAddress><wirelessMacAddress>\(wireless)"
                + "</wirelessMacAddress><ipAddress>\(Bench.host)</ipAddress><useDhcp>1</useDhcp></network>")
    }

    /// A connect writes down both the MACs the recorder reports, as it reports them, for the next launch and the
    /// runs with no screen to wake it at, and the session wakes it at both.
    func testAConnectWritesDownBothTheMACsTheRecorderReports() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        await recorder.answer("X_GetPrivateIp", with: Self.networkSettings(wireless: "F8-4E-17-00-00-0A"))
        let model = bench.model(recorders: [Bench.host: recorder])

        await model.start()
        try await untilConnected(model)

        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMac), WhichRecorderTests.firstsMAC)
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), "f8:4e:17:00:00:0a")
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMacHost), Bench.host)
        XCTAssertEqual(model.session.macsToWake, [WhichRecorderTests.firstsMAC, "f8:4e:17:00:00:0a"])
    }

    /// The same recorder answering its network settings with no wireless MAC -- none, the all-zero one, or a
    /// refusal -- leaves the one kept where it is, in the session and for the runs with no screen: a recorder can
    /// answer none for a while, and the one kept is its own, another recorder's having gone as it answered. Another
    /// wireless MAC reported takes its place.
    func testAReconnectWithNoWirelessMACKeepsTheOneKept() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        let wireless = "f8:4e:17:00:00:0a"
        await recorder.answer("X_GetPrivateIp", with: Self.networkSettings(wireless: wireless))
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await untilConnected(model)
        XCTAssertEqual(model.session.wirelessMac, wireless, "set up wrong")

        let nones: [(String, NamedRecorder.Answer)] = [
            ("none", Self.networkSettings(wireless: "")),
            ("all-zero", Self.networkSettings(wireless: "00:00:00:00:00:00")),
            ("a refusal", .status(500)),
        ]
        for (none, answer) in nones {
            await recorder.answer("X_GetPrivateIp", with: answer)
            let asked = await recorder.asked("X_GetPrivateIp")
            await reconnect(model)
            expectEqual(await recorder.asked("X_GetPrivateIp"), asked + 1, "not asked: \(none)")
            XCTAssertEqual(model.session.wirelessMac, wireless, "an answer of \(none) took the MAC kept")
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), wireless,
                           "an answer of \(none) took the MAC the runs with no screen read")
        }

        await recorder.answer("X_GetPrivateIp", with: Self.networkSettings(wireless: "F8:4E:17:00:00:0B"))
        await reconnect(model)
        XCTAssertEqual(model.session.wirelessMac, "f8:4e:17:00:00:0b", "another wireless MAC was not kept")
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), "f8:4e:17:00:00:0b")
        XCTAssertEqual(model.session.macsToWake, [WhichRecorderTests.firstsMAC, "f8:4e:17:00:00:0b"])
    }

    /// The MACs saved are taken as they are where no address is saved: a model made so has no recorder, and would wake
    /// one at each of them.
    func testTheMACsSavedAreTakenWithNoAddressSaved() throws {
        let bench = try aBench()
        bench.keep(mac: WhichRecorderTests.firstsMAC)
        bench.defaults.set("f8:4e:17:00:00:0a", forKey: DefaultsKey.recorderWirelessMac)
        bench.defaults.set("f8:4e:17:00:00:0c", forKey: DefaultsKey.recorderTypedMac)

        let model = bench.modelWithNoRecorder()

        XCTAssertEqual(model.host, "")
        XCTAssertEqual(model.session.macsToWake,
                       ["f8:4e:17:00:00:0c", WhichRecorderTests.firstsMAC, "f8:4e:17:00:00:0a"])
    }

    /// A recorder on Wi-Fi that reports its wired MAC and no wireless one wakes only at the wireless MAC its
    /// reader types: a BDZ-EW520 did, and every connect put its wired MAC back in the field. The MAC typed is kept
    /// apart: the reconnect that reports the wired one again replaces neither it nor what the field shows, it is
    /// written down for the runs with no screen, and the session wakes at it first, beside the wired one, at this
    /// launch and the next.
    func testAMACTypedIsKeptThroughTheConnectsThatReportTheWiredOne() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        await recorder.answer("X_GetPrivateIp", with: Self.networkSettings(wireless: ""))
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await untilConnected(model)
        let settings = RecorderSettingsState(model: model)
        settings.appeared()
        settings.macMoved()
        XCTAssertEqual(settings.typedMac, WhichRecorderTests.firstsMAC, "set up wrong")
        XCTAssertEqual(model.session.macsToWake, [WhichRecorderTests.firstsMAC], "set up wrong")

        let wireless = "f8:4e:17:00:00:0a"
        settings.typedMac = "F8-4E-17-00-00-0A"
        let asked = await recorder.asked("X_GetPrivateIp")
        await reconnect(model)
        expectEqual(await recorder.asked("X_GetPrivateIp"), asked + 1, "the reconnect did not read the MACs")
        settings.macMoved()

        XCTAssertEqual(WakeOnLan.normalise(settings.typedMac), wireless, "the field went back to the wired MAC")
        XCTAssertEqual(settings.macShown, wireless)
        XCTAssertEqual(model.session.macsToWake, [wireless, WhichRecorderTests.firstsMAC])
        XCTAssertEqual(model.mac, WhichRecorderTests.firstsMAC)
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderTypedMac), wireless,
                       "the runs with no screen would not wake at the MAC typed")
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMac), WhichRecorderTests.firstsMAC)
        XCTAssertEqual(bench.model(recorders: [:]).session.macsToWake, [wireless, WhichRecorderTests.firstsMAC],
                       "the next launch did not wake at the MAC typed")
    }

    /// Work overlaps -- a tab loading its list while another is still loading, 再接続 in the middle of both --
    /// and the recorder answers first come, first served. When each piece of work saved the line it found and
    /// put it back when it finished, the first to finish put back a line from before the second began, and the
    /// second then put back the first's, which stayed on screen for good: 予約一覧を取得中 under a spinner, and
    /// every button that waits for the app to be idle greyed out until the app was quit.
    func testBusyClearsOnceOverlappingWorkHasFinished() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        // Held, for the moments in which pieces of work overlap.
        let recorder = NamedRecorder(1)
        addTeardownBlock { await recorder.letGo() }
        let model = bench.model(recorder: recorder)
        await model.start()
        try await until("the first connect never finished") { model.connected && !isConnecting(model) }

        // The reservations tab loading when the recordings tab is opened for the first time, in that order: the
        // recordings begin while the reservations are still on their way, and the reservations, asked for
        // first, are answered first.
        await recorder.hold(only: "X_GetRecordScheduleList")
        let reservationsTab = Task { await model.loadReservations() }
        try await until("the reservations never began loading") { model.busy == RecorderDriver.readingLine }
        let recordingsTab = Task { await model.recorderHost.loadTitles(force: true) }
        try await until("the recordings never began loading") { model.busy == RecorderDriver.titlesLine }
        await recorder.letGo()
        await reservationsTab.value
        await recordingsTab.value
        XCTAssertNil(model.busy, "the line of the work that finished first stayed on screen")

        // Anything else at once, 再接続 among it, in whatever order it comes, nothing answered before all is asked.
        await recorder.hold()
        async let reconnect: Void = model.connect()
        async let reservations: Void = model.loadReservations()
        async let recordings: Void = model.recorderHost.loadTitles(force: true)
        async let rules: Void = model.loadRecorderRules()
        async let reservationsAgain: Void = model.loadReservations()
        try await afterTheQueuesTurn()
        await recorder.letGo()
        _ = await (reconnect, reservations, recordings, rules, reservationsAgain)

        XCTAssertNil(model.busy, "a line stayed on screen after everything had finished")
        XCTAssertFalse(model.working)
        XCTAssertTrue(model.canChangeRecorder)
        XCTAssertTrue(model.titlesLoaded)
        XCTAssertTrue(model.recorderRulesLoaded)
    }

    /// Away from home the recorder is not there to write to, and the programme is still worth keeping: the
    /// reservation goes to the queue, at once rather than after a timeout spent finding out again, and on disk,
    /// where the next connect and the overnight run send it from.
    func testAReservationMadeWhileOfflineIsQueued() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = SilentRecorder()
        let model = bench.model(recorder: recorder)
        await model.start()
        try await untilGivenUp(model)
        XCTAssertTrue(model.offline)
        let askedBefore = await recorder.asked

        let program = try await aProgramme(model)
        let kept = await reserveOnTheRecorder(model, program, quality: "DR", repeating: "none")

        XCTAssertTrue(kept, "the reservation was not kept: \(model.problem(for: .recorder) ?? "no reason given")")
        XCTAssertNotNil(model.pending(for: program), "the guide would not show the reservation as waiting")
        XCTAssertEqual(keptJustNow(model)?.request.eventID, program.eventID)
        let askedAfter = await recorder.asked
        XCTAssertEqual(askedAfter, askedBefore, "the recorder was asked although the app knew it was not there")
        let onDisk = try await GuideStore(path: bench.guidePath).pendingReservations()
        XCTAssertEqual(onDisk.map(\.request.eventID), [program.eventID])
    }

    /// Once the recorder has been given every chance on this network and said nothing, asking again costs
    /// another half minute of waking something that is not there, and the answer will be the same. So nothing
    /// asks by itself -- not coming back to the app, not the network watcher, not the screens loading their
    /// lists -- until the network changes or the reader asks. A new network does ask.
    func testAfterGivingUpTheAppAsksAgainOnlyOnAnotherNetwork() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = SilentRecorder()
        let model = bench.model(recorder: recorder)
        await model.start()
        try await untilGivenUp(model)
        let asked = await recorder.asked
        XCTAssertGreaterThan(asked, 0)

        model.wentToBackground()
        await model.returnedToForeground()
        await lookAtTheNetwork(model)
        model.networkReported()
        let reported = bench.networkReads
        // The first look after the report, which reads the same decision as every look after it
        // (`LinkRules.onNetworkChange`), and turns enough for what it set going to have asked; that a list asked for
        // meanwhile asks nothing is SessionRuleTests'.
        try await until("the network was never looked at after the report") { bench.networkReads > reported }
        try await afterTheQueuesTurn()
        expectEqual(await recorder.asked, asked, "the app asked again on the network it had given up on")
        XCTAssertTrue(model.gaveUp)

        bench.network = "away"
        model.wentToBackground()
        await model.returnedToForeground()
        let askedOnAnotherNetwork = await recorder.asked
        XCTAssertGreaterThan(askedOnAnotherNetwork, asked, "another network did not bring another try")
        XCTAssertTrue(model.gaveUp)
    }

    /// The phone leaves the Wi-Fi with the app open, the recorder falls silent and the app gives up, as it
    /// should. Then the Wi-Fi comes back -- and iOS says so before the phone has its address on it: the report
    /// of a new path arrives first, with IPv6 or with nothing yet, and the address a moment later, with no
    /// report of its own. Looked at only when the report came, the network had not changed, and the app stayed
    /// on 接続できません at home beside a recorder that was answering, until the reader pressed 再接続.
    func testComingBackToTheWiFiReconnectsWhenTheAddressArrivesAfterTheReport() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = RecorderAtHome()
        let model = bench.model(recorder: recorder)
        await model.start()
        try await until("the first connect never finished") { model.connected && !isConnecting(model) }

        bench.network = ""
        await recorder.setReachable(false)
        model.networkReported()
        try await untilGivenUp(model, "the app never noticed the Wi-Fi had gone")

        await recorder.setReachable(true)
        model.networkReported()
        let reported = bench.networkReads
        // The address arrives after the report, between its first look and its second, a second later.
        try await until("the network was never looked at after the report") { bench.networkReads > reported }
        bench.network = "home"
        try await until("the app stayed given up at home", within: 15) { model.connected && !model.gaveUp }
    }

    /// The Wi-Fi goes and comes back while the app is in the middle of something, and the something is what
    /// meets the silence. By the time it gives up the phone is on the home Wi-Fi again, the one the app last
    /// connected on, so comparing where it is with where it last tried says nothing has changed -- but the
    /// silence was met on the way, not at home. The reports of the Wi-Fi going and coming, both of which
    /// arrived while the app was busy, are what say so.
    func testAWiFiThatWentAndCameBackDuringARequestIsTriedAgain() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = RecorderAtHome()
        let model = bench.model(recorder: recorder)
        await model.start()
        try await until("the first connect never finished") { model.connected && !isConnecting(model) }

        bench.network = ""
        await recorder.setReachable(false, holding: true)
        let asked = await recorder.asked
        let loading = Task { await model.recorderHost.loadTitles(force: true) }
        try await until("the recordings were never asked for") { await recorder.asked > asked }
        model.networkReported()
        bench.network = "home"
        await recorder.setReachable(true)
        model.networkReported()
        await recorder.letGo()
        await loading.value
        XCTAssertTrue(model.gaveUp, "the request that met silence did not give up")

        try await until("the app stayed given up at home", within: 15) { model.connected && !model.gaveUp }
    }

    /// The screens' link calls this device to the recorder by the name the app gives it (`Surroundings.clientName`),
    /// on every request of a connect and of what is read after it, for the recorder's lists of the devices it lets
    /// in to show it by.
    func testTheScreensCallThisDeviceToTheRecorderByTheNameTheAppGives() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        bench.clientName = "RecBridge (iPad)"
        let recorder = NamedRecorder(1)
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await untilConnected(model)
        await model.recorderHost.loadTitles(force: true)

        let names = await recorder.namesHeard
        XCTAssertFalse(names.isEmpty)
        XCTAssertEqual(Set(names), [Soap.clientInfo(name: "RecBridge (iPad)")])
    }

    /// The recorder's lists are to be read once a recorder is connected and answering, and not before: not with none
    /// connected, and not while a connect that follows silence has the recorder described and still marked silent,
    /// its firmware held at the recorder.
    func testTheRecordersListsAreToBeReadOnceItIsConnectedAndAnswering() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        addTeardownBlock { await recorder.letGo() }
        await recorder.goQuiet(for: 1)
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await untilGivenUp(model)
        XCTAssertEqual([model.connected, model.offline, model.recordersListsToRead], [false, true, false])

        await recorder.hold(only: "X_GetFirmwareVersion")
        let connecting = Task { await model.connect() }
        try await until("the recorder was never described") { model.connected }
        XCTAssertEqual([model.connected, model.offline, model.recordersListsToRead], [true, true, false])

        await recorder.letGo()
        await connecting.value
        XCTAssertEqual([model.connected, model.offline, model.recordersListsToRead], [true, false, true])
    }
}
