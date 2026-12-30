import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The demo's surroundings and the app's. What is kept of the real recorder stays through the demo, and comes back
/// from the demo of an earlier version, which wrote its own over it; nothing in the demo asks about notifications or
/// touches the LAN, what was still out at the real television as it began among it; and what is the app's -- the
/// settings' notifications, the watcher of the network -- goes on through it.
@MainActor
final class DemoSurroundingsTests: XCTestCase {
    private static let realMac = "f8:4e:17:00:00:01"

    // MARK: - its pace

    /// The app's surroundings have the package's own pace, which only a test takes away, and the demo's recorder
    /// takes as long over an answer as the surroundings say, in the demo entered as in the one launched in.
    func testTheDemosRecorderAnswersAtThePaceOfTheSurroundings() async throws {
        let bench = try aBench()
        let folder = bench.folder
        let apps = Surroundings(defaults: bench.defaults, folder: { folder }, transport: { _ in SilentRecorder() },
                                networkSignature: { "" }, reachesTheLAN: false, asksAboutNotifications: false)
        XCTAssertEqual(apps.demoAnswerDelay, DemoRecorder.answerDelay)

        bench.demoAnswerDelay = .milliseconds(30)
        let entered = bench.modelWithNoRecorder()
        await entered.start()
        await entered.enterDemo()
        for (model, how) in [(entered, "entered"), (bench.modelWithNoRecorder(), "launched in")] {
            let recorder = try XCTUnwrap(model.theDemo?.recorder, "the demo was not \(how)")
            let began = ContinuousClock.now
            _ = try await RecorderClient(host: DemoRecorder.host, transport: recorder).describe()
            XCTAssertGreaterThanOrEqual(ContinuousClock.now - began, .milliseconds(30), "the demo \(how) had no pace")
        }
    }

    // MARK: - the recorder's address

    /// Nothing is written where the real recorder's address is kept, nor set aside from there, by entering the demo or
    /// launching in it, connecting in it, or leaving it: with a recorder saved the address stays as it was, and with
    /// none there is none after it either. What else the phone keeps of the real devices is as it was too.
    func testNothingIsWrittenWhereTheRealRecordersAddressIsKept() async throws {
        for saved in [Bench.host, nil] {
            for way in ["entered", "launched in"] {
                let what = "\(way) \(saved ?? "with none saved")"
                let bench = try aBench()
                try await bench.cacheAGuide()
                if saved != nil { bench.keep(mac: Self.realMac) }
                if way == "launched in" { bench.defaults.set(true, forKey: DefaultsKey.demoData) }
                let model = saved.map { bench.model(recorders: [$0: NamedRecorder(1)]) } ?? bench.modelWithNoRecorder()
                XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderHost), saved, "set up wrong: \(what)")
                var before = kept(bench)
                await model.start()
                if way == "entered" {
                    if saved != nil { try await untilConnected(model) }
                    before = kept(bench)
                    await model.enterDemo()
                }
                try await untilConnected(model, "the demo did not start: \(what)")
                XCTAssertTrue(model.demo, what)
                XCTAssertEqual(model.host, DemoRecorder.host, what)
                await model.connect()
                try await untilIdle(model)
                XCTAssertEqual(kept(bench), before, "the demo wrote what is kept of the real devices: \(what)")

                await model.leaveDemo()
                XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderHost), saved, what)
                XCTAssertEqual(model.host, saved ?? "", what)
                if saved == nil {
                    XCTAssertEqual(kept(bench), before, what)
                } else {
                    try await untilConnected(model, "the real recorder did not come back: \(what)")
                    XCTAssertEqual(model.info?.udn, NamedRecorder.udn(1), what)
                    XCTAssertEqual(model.mac, Self.realMac, what)
                }
            }
        }
    }

    /// A phone updated in the middle of the demo of a version that wrote the demo's address over the real recorder's
    /// and set the real one aside. Launched, it is still in the demo; left, or the real recorder chosen from inside
    /// it, the real recorder is connected to, its address is where the runs with no screen read it, and nothing is set
    /// aside any more.
    func testADemoOfAnEarlierVersionGivesTheRealRecordersAddressBack() async throws {
        for way in ["left", "chosen from inside"] {
            let bench = try aBench()
            try await bench.cacheAGuide()
            bench.inTheDemoOfAnEarlierVersion(realHost: Bench.host, realMac: Self.realMac)
            let model = bench.model(recorders: [Bench.host: NamedRecorder(1)], saved: DemoRecorder.host)
            XCTAssertFalse(model.welcomes, way)
            await model.start()
            try await untilConnected(model, "the demo did not start: \(way)")
            XCTAssertTrue(model.demo, way)
            XCTAssertEqual(model.host, DemoRecorder.host, way)

            if way == "left" { await model.leaveDemo() } else { await model.adopt(host: Bench.host) }
            try await untilConnected(model, "the real recorder did not come back: \(way)")

            XCTAssertFalse(model.demo, way)
            XCTAssertEqual(model.info?.udn, NamedRecorder.udn(1), way)
            XCTAssertEqual(model.host, Bench.host, way)
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderHost), Bench.host,
                           "the runs with no screen would ask the demo's address: \(way)")
            expectNothingSetAside(bench, way)
        }
    }

    /// The same phone with no recorder set up before the demo: the demo left, there is none again -- not the demo's
    /// address, which would be asked through the real way out -- and the app is back at the tutorial, at the next
    /// launch as well.
    func testADemoOfAnEarlierVersionWithNoRecorderBeforeItGoesBackToTheTutorial() async throws {
        let bench = try aBench()
        bench.inTheDemoOfAnEarlierVersion(realHost: "", realMac: nil)
        let model = bench.model(recorders: [:], saved: DemoRecorder.host)
        await model.start()
        try await untilConnected(model, "the demo did not start")

        await model.leaveDemo()

        XCTAssertEqual(model.host, "")
        XCTAssertTrue(model.welcomes, "the tutorial did not come up again")
        XCTAssertNil(SavedRecorder(in: bench.defaults).host, "a recorder was left saved")
        XCTAssertEqual(bench.clientsMade, 0, "somebody was asked through the real way out")
        expectNothingSetAside(bench)
    }

    /// The wired MAC that goes with it, where an earlier version wrote the demo's over it: with none set aside, or
    /// something that is no MAC, the demo's goes with where it was read. Where nothing was set aside -- the demo of
    /// this version, however it was begun -- the MAC saved is the real recorder's, and stays.
    func testTheMACSavedGoesOnlyWhereAnEarlierVersionSetNoneAside() async throws {
        for setAside in ["", "half a MAC", nil] {
            let what = setAside.map { "'\($0)' set aside" } ?? "nothing set aside"
            let bench = try aBench()
            try await bench.cacheAGuide()
            if let setAside {
                bench.inTheDemoOfAnEarlierVersion(realHost: Bench.host, realMac: setAside)
                bench.keep(mac: DemoRecorder.mac, readAt: DemoRecorder.host)
            } else {
                DemoData.turnOn(in: bench.defaults)
                bench.keep(mac: Self.realMac)
            }
            let model = bench.model(recorders: [Bench.host: NamedRecorder(1)],
                                    saved: setAside == nil ? Bench.host : DemoRecorder.host)
            await model.start()
            try await untilConnected(model, "the demo did not start: \(what)")

            await model.leaveDemo()

            XCTAssertEqual(model.host, Bench.host, what)
            let kept = setAside == nil ? Self.realMac : nil
            XCTAssertEqual(model.mac, kept, what)
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMac), kept, what)
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMacHost), kept == nil ? nil : Bench.host,
                           what)
            expectNothingSetAside(bench, what)
        }
    }

    /// What the real recorder said it is, and that it gives no guide, come back with it as the demo ends, before it has
    /// answered again: here it never does, and what the demo's recorder said of itself is not taken for its own.
    func testWhatTheRealRecorderSaidOfItselfComesBackWithItBeforeItAnswers() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        bench.defaults.set("BDZ-FBT0000", forKey: DefaultsKey.recorderProduct)
        bench.defaults.set(false, forKey: DefaultsKey.recorderGivesAGuide)
        let model = bench.model(recorder: SilentRecorder())
        await model.start()
        try await untilGivenUp(model)
        XCTAssertTrue(model.remoteOpensTheRecordings, "set up wrong: this recorder is offered 録画リスト")

        await model.enterDemo()
        try await untilConnected(model, "the demo did not start")
        XCTAssertFalse(model.remoteOpensTheRecordings, "the real recorder's name was read in the demo")
        XCTAssertTrue(model.recorderGivesAGuide)

        await model.leaveDemo()
        XCTAssertFalse(model.connected)
        XCTAssertTrue(model.remoteOpensTheRecordings, "what the real recorder is did not come back with it")
        XCTAssertFalse(model.recorderGivesAGuide, "the demo's recorder was taken for the real one")
    }

    // MARK: - notifications

    /// A reservation kept to go to the recorder by itself is heard of again in a notification, so the system's dialog
    /// comes after it; not in the demo, where nothing at all is asked about notifications, the quiet permission a
    /// connect takes among it. After the demo it is asked again.
    func testNothingIsAskedAboutNotificationsForTheDemosRecorder() async throws {
        let (bench, model) = try await atHomeAskingAboutNotifications()
        let before = bench.notifications.all
        await model.enterDemo()
        try await untilIdle(model)

        try await reserveUnanswered(model, on: .recorder)
        XCTAssertEqual(bench.notifications.all, before, "the system was asked about notifications in the demo")

        await model.leaveDemo()
        try await untilConnected(model, "the real recorder did not come back")
        try await reserveUnanswered(model, on: .recorder)
        XCTAssertEqual(bench.notifications.dialogs, 1, "the dialog did not come for a real reservation")
    }

    /// The same for the demo's television and a real one, whose reservations the television's host follows.
    func testNothingIsAskedAboutNotificationsForTheDemosTelevision() async throws {
        let (bench, model) = try await atHomeAskingAboutNotifications()
        let before = bench.notifications.all
        await model.enterDemo()
        try await untilIdle(model)
        expectEqual(await model.registerTV(at: DemoTV.host, pin: nil), .pinNeeded)
        expectEqual(await model.registerTV(at: DemoTV.host, pin: DemoTV.pin), .registered)
        try await untilTheTelevisionIsConnected(model)

        try await reserveUnanswered(model, on: .tv)
        XCTAssertEqual(bench.notifications.all, before, "the system was asked about notifications in the demo")

        await model.leaveDemo()
        try await untilConnected(model, "the real recorder did not come back")
        try await untilTheTelevisionIsConnected(model)
        try await reserveUnanswered(model, on: .tv)
        XCTAssertEqual(bench.notifications.dialogs, 1, "the dialog did not come for a real reservation")
    }

    /// Where the reader stands on notifications, and 通知を許可する, are the settings' own and the phone's: they go by the
    /// app in the demo as well.
    func testTheSettingsReadAndAskAboutNotificationsInTheDemoToo() async throws {
        let bench = try aBench()
        bench.asksAboutNotifications = true
        let model = bench.modelWithNoRecorder()
        await model.start()
        await model.enterDemo()
        try await untilIdle(model)
        XCTAssertNil(model.notifications)

        await model.readNotifications()
        XCTAssertEqual(model.notifications, .denied, "the settings did not say where the reader stands")
        await model.askForNotifications()
        XCTAssertEqual(bench.notifications.all, ["askIfNeeded"], "the settings' button asked nothing in the demo")
    }

    // MARK: - the LAN

    /// Silence in the demo -- its television's -- is a device's that does not answer, and nothing more: the local
    /// network permission is not looked at for it, though the system would say the app is kept off, and the surroundings
    /// in play put nothing on the LAN and look at no interface, though the app's do.
    func testSilenceInTheDemoTouchesNothingOnTheLAN() async throws {
        let bench = try aBench()
        bench.reachesTheLAN = true
        bench.linksAreKeptOff = true
        bench.joinWiFi()
        let model = bench.modelWithNoRecorder()
        await model.start()
        await model.enterDemo()
        try await untilIdle(model)
        expectEqual(await model.registerTV(at: DemoTV.host, pin: nil), .pinNeeded)
        expectEqual(await model.registerTV(at: DemoTV.host, pin: DemoTV.pin), .registered)
        await model.theDemo?.television.goSilent()
        await model.tv?.connect()

        XCTAssertEqual(model.tv?.session.gaveUp, true, "set up wrong: the demo's television was meant to be silent")
        XCTAssertFalse(model.lanBlocked, "the permission was said to be in the way in the demo")
        XCTAssertEqual(bench.linksPermissionLooks, [], "the permission was looked at in the demo")
        XCTAssertFalse(model.surroundings.reachesTheLAN)
        XCTAssertEqual(model.surroundings.lanInterfaces().count, 0)
        XCTAssertEqual(bench.interfacesRead, 0, "the Wi-Fi's interfaces were read in the demo")
    }

    // MARK: - what is still out as the demo begins

    /// A connect to the real television still out as the demo begins, its link let go of: what it does once its ask
    /// comes back is nothing on the LAN. The local network permission is not looked at, no way to a television is
    /// taken, and the television hears nothing more.
    func testAConnectToTheRealTelevisionOutAsTheDemoBeginsTouchesNothingOnTheLAN() async throws {
        let (television, door, model, bench) = try await atHomeWithATelevisionBehindADoor()
        let link = try XCTUnwrap(model.tv)
        await door.hold()
        let connecting = Task { await link.connect() }
        try await until("the television was never asked") { await door.isHolding }

        await model.enterDemo()
        try await untilIdle(model)
        let looks = bench.linksPermissionLooks, ways = bench.televisionTransportsMade
        // The network moved meanwhile, which has a connect that met silence try once more, with a client of its own.
        bench.network = "elsewhere"
        await television.goSilent()
        await door.letGo()
        try await within(10, "the connect never came back") { await connecting.value }

        XCTAssertEqual(bench.linksPermissionLooks, looks, "the permission was looked at in the demo")
        XCTAssertEqual(bench.televisionTransportsMade, ways, "a way to the LAN was taken in the demo")
        XCTAssertNil(model.tv)
    }

    /// A registration with the real television still out as the demo begins goes through after it: it is said not to have
    /// been done, and the television is kept nowhere -- not as the demo's, which has none, nor anew as the real one,
    /// whose address, MAC and what was told of it are as they were.
    func testARegistrationThatGoesThroughOnceTheDemoHasBegunIsKeptNowhere() async throws {
        let (_, door, model, bench) = try await atHomeWithATelevisionBehindADoor()
        await door.hold(only: "actRegister")
        let registering = Task { await model.registerTV(at: Bench.tvHost, pin: nil) }
        try await until("the registration was never out") { await door.isHolding }
        KeptIn(bench.defaults, DefaultsKey.tvTold).value = ToldOnce(stop: .disk)
        await model.enterDemo()
        try await untilIdle(model)
        let before = kept(bench)

        await door.letGo()
        let came = try await within(10, "the registration never came back") { await registering.value }

        XCTAssertEqual(came, .failed(TVDriver.notConnected), "set up wrong, or a registration of the other side's was kept")
        XCTAssertNil(model.tv, "the real television is in play in the demo")
        XCTAssertNil(model.theDemo.flatMap { SavedTelevision(in: $0.memory) }, "it was kept as the demo's")
        try await afterTheQueuesTurn()
        XCTAssertEqual(kept(bench), before, "what is kept of the real television changed")
    }

    // MARK: - the watcher of the network

    /// The watcher is the app's and begun once, after the first connect, which in an app launched in the demo is the
    /// demo's: it is begun there too, and kept as the demo ends. A television that was silent as the demo ended, and
    /// was given up on, is connected to again by its report of another network.
    func testAnAppLaunchedInTheDemoHasTheNetworksWatcherAfterIt() async throws {
        let bench = try aBench()
        bench.reachesTheLAN = true
        bench.defaults.set(true, forKey: DefaultsKey.demoData)
        let television = DemoTV()
        await television.goSilent()
        let model = bench.modelWithNoRecorder(television: television, credentials: await registered(with: television))
        await model.start()
        try await untilConnected(model, "the demo did not start")
        try await until("the network's watcher was never begun") { bench.watchersBegun > 0 }

        await model.leaveDemo()
        try await until("the television was not given up on") { model.tv?.session.gaveUp == true }
        await television.goSilent(false)
        bench.network = "elsewhere"
        XCTAssertTrue(bench.reportTheNetwork(), "the demo's end let go of the network's watcher")

        try await untilTheTelevisionIsConnected(model, "the watcher's report did not reach the television")
        XCTAssertEqual(bench.watchersBegun, 1)
    }

    // MARK: - what the tests set up

    /// A home with a recorder and a television that answer, connected, in an app that asks about notifications.
    private func atHomeAskingAboutNotifications() async throws -> (bench: Bench, model: AppModel) {
        let bench = try aBench()
        bench.asksAboutNotifications = true
        try await bench.cacheAGuide()
        let television = DemoLineUp.television()
        let model = bench.model(recorder: DemoRecorder(), television: television,
                                credentials: await registered(with: television))
        await model.start()
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await until("the quiet permission was not taken at a connect") {
            bench.notifications.all.contains("allowQuietly")
        }
        return (bench, model)
    }

    /// A home with a recorder and a television that answer, connected, the television behind a door that holds what
    /// a test says.
    private func atHomeWithATelevisionBehindADoor() async throws
        -> (television: DemoTV, door: HeldTelevision, model: AppModel, bench: Bench) {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let television = DemoLineUp.television()
        let door = HeldTelevision(television, holding: false)
        let model = bench.model(recorder: DemoRecorder(), television: door,
                                credentials: await registered(with: television))
        await model.start()
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        return (television, door, model, bench)
    }

    /// Reserves a programme on `device`, given up on just before, so that the reservation is kept to go by itself.
    private func reserveUnanswered(_ model: AppModel, on device: DeviceSlot, file: StaticString = #filePath,
                                   line: UInt = #line) async throws {
        let programme = try await programmesNotReserved(model, 1)[0]
        (device == .tv ? try XCTUnwrap(model.tv) : model.recorder).lost()
        let reserved = await model.reserve(programme, on: device, quality: "DR", repeating: "none")
        guard case .waiting(let row, _) = reserved, row.problem == nil else {
            return XCTFail("set up wrong: the reservation was meant to be kept to go by itself: \(reserved)",
                           file: file, line: line)
        }
    }

    /// What the phone keeps of the devices, by its names in the defaults, what the demo sets aside among it.
    private func kept(_ bench: Bench) -> [String: String] {
        let keys = [DefaultsKey.recorderHost, DefaultsKey.recorderMac, DefaultsKey.recorderMacHost,
                    DefaultsKey.recorderWirelessMac, DefaultsKey.recorderTypedMac, DefaultsKey.recorderGivesAGuide,
                    DefaultsKey.recorderProduct, DefaultsKey.recorderTold, DefaultsKey.tvHost, DefaultsKey.tvMac,
                    DefaultsKey.tvViewingRefused, DefaultsKey.tvStations, DefaultsKey.tvTold, DefaultsKey.remoteDevice,
                    DefaultsKey.hostBeforeDemo, DefaultsKey.macBeforeDemo]
        return keys.reduce(into: [:]) { kept, key in kept[key] = bench.defaults.object(forKey: key).map { "\($0)" } }
    }

    /// What an earlier version set aside as the demo began is gone, and so is the demo's flag.
    private func expectNothingSetAside(_ bench: Bench, _ way: String = "", file: StaticString = #filePath,
                                       line: UInt = #line) {
        for key in [DefaultsKey.hostBeforeDemo, DefaultsKey.macBeforeDemo] {
            XCTAssertNil(bench.defaults.object(forKey: key), "\(key) stayed \(way)", file: file, line: line)
        }
        XCTAssertFalse(DemoData.on(in: bench.defaults), way, file: file, line: line)
    }
}
