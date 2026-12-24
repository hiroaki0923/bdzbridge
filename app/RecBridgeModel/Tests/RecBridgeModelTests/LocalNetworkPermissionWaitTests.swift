import Foundation
import Observation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The links' wait for the permission to reach the local network: a recorder or a television kept off it waits until
/// a connect or a let-go, a television taken away during its connect is not waited for, and an address typed while
/// the system keeps the app off the network waits and goes on by itself once it is given.
@MainActor
final class LocalNetworkPermissionWaitTests: HostRuleBench {
    // MARK: - the links' wait for the permission

    /// A recorder silent at its address on a phone the system keeps off the local network: a connect waits for
    /// the permission in place of saying that the recorder did not answer (`connectBlocked`), and the model's wait
    /// is begun once. A delete pressed meanwhile is not sent, and the keyword conditions, none read yet, are not
    /// asked for: each says that the local network is not allowed, and the line, which the link took down as it
    /// began to wait, stays empty. The wait ends with a connect that went through, and with the recorder let go
    /// of: when the permission comes after either, nothing is connected to.
    ///
    /// The bench's wait, like the one at an address given for a television, lasts until the test ends it, as a
    /// real one ends when its task is: that a wait was ended is seen in what its end does not set going.
    func testARecorderKeptOffTheLocalNetworkWaitsForThePermissionUntilAConnectOrALetGo() async throws {
        let (bench, recorder, model) = try await connectedHome()
        let free = try await programmesNotReserved(model, 1)
        let program = try XCTUnwrap(free.first)
        expectTrue(await reserveOnTheRecorder(model, program, quality: "DR", repeating: "none"),
                   whyNotJustNow(model) ?? "the reservation was not made")
        let row = try XCTUnwrap(model.reservation(for: program), "the reservation made was meant to be listed")
        bench.linksAreKeptOff = true
        await recorder.goQuiet(for: 1_000)
        leaveALine(on: model)

        await model.connect()

        guard model.connectBlocked else { return XCTFail("a recorder silent behind the permission was not waited for") }
        try await until("the model's wait for the permission was never begun") {
            !bench.linksPermissionWaits.isEmpty
        }
        XCTAssertEqual(bench.linksPermissionWaits, [Bench.host])
        let heard = await recorder.heard.count

        expectEqual(await model.cancel(row), .notDone(LocalNetwork.accessNotAllowed))
        await model.loadRecorderRules()
        XCTAssertEqual(model.recorderRulesFailure, LocalNetwork.accessNotAllowed, "the conditions' screen's reason")

        expectEqual(await recorder.heard(since: heard), [], "the delete was sent while the permission was waited for")
        XCTAssertNil(model.problem(for: .recorder), "a line stands while the permission is waited for")
        XCTAssertEqual(bench.linksPermissionWaits, [Bench.host], "the permission was waited for again")

        // Ended by a connect that went through.
        await recorder.goQuiet(for: 0)
        await reconnect(model)
        XCTAssertFalse(model.connectBlocked)
        var made = bench.clientsMade
        bench.theLinksPermissionComes()
        await letTheEndOfAWaitRun()
        XCTAssertEqual(bench.clientsMade, made, "the permission coming after a connect set another going")

        // Ended by the recorder let go of.
        await recorder.goQuiet(for: 1_000)
        await model.connect()
        guard model.connectBlocked else { return XCTFail("the recorder was meant to be waited for again") }
        try await until("the model's wait was never begun again") { bench.linksPermissionWaits.count > 1 }
        XCTAssertEqual(bench.linksPermissionWaits, [Bench.host, Bench.host])
        model.forgetTheRecorder()
        made = bench.clientsMade
        bench.theLinksPermissionComes()
        await letTheEndOfAWaitRun()
        XCTAssertEqual(bench.clientsMade, made, "the permission coming after a let-go set a connect going")
    }

    /// The same of a television's link: silent at its address on a phone the system keeps off the local network,
    /// its connect waits for the permission, and its host's wait is begun once. The wait ends with a connect that
    /// went through, and with the television taken away: when the permission comes after either, the television
    /// is not connected to.
    func testATelevisionKeptOffTheLocalNetworkWaitsForThePermissionUntilAConnectOrALetGo() async throws {
        let home = try await atHomeWithATelevision()
        let (bench, television, model, link) = (home.bench, home.television, home.model, home.link)
        bench.linksAreKeptOff = true
        await television.goSilent()

        await link.connect()

        guard link.session.connectBlocked else {
            return XCTFail("a television silent behind the permission was not waited for")
        }
        try await until("the host's wait for the permission was never begun") {
            !bench.linksPermissionWaits.isEmpty
        }
        XCTAssertEqual(bench.linksPermissionWaits, [Bench.tvHost])

        // Ended by a connect that went through.
        await television.goSilent(false)
        await link.connect()
        XCTAssertTrue(link.session.connected, "the television did not come back")
        XCTAssertFalse(link.session.connectBlocked)
        var made = bench.televisionTransportsMade.count
        bench.theLinksPermissionComes()
        await letTheEndOfAWaitRun()
        XCTAssertEqual(bench.televisionTransportsMade.count, made,
                       "the permission coming after a connect set another going")

        // Ended by the television taken away.
        await television.goSilent()
        await link.connect()
        guard link.session.connectBlocked else { return XCTFail("the television was meant to be waited for again") }
        try await until("the host's wait was never begun again") { bench.linksPermissionWaits.count > 1 }
        XCTAssertEqual(bench.linksPermissionWaits, [Bench.tvHost, Bench.tvHost])
        model.removeTV()
        made = bench.televisionTransportsMade.count
        bench.theLinksPermissionComes()
        await letTheEndOfAWaitRun()
        XCTAssertEqual(bench.televisionTransportsMade.count, made,
                       "the permission coming after the television was taken away set a connect going")
    }

    /// A connect still out as the television is taken away, which meets the silence of a phone kept off the local
    /// network only after that: no wait for the permission is begun. The app ends a host's wait once, as it lets go
    /// of the host, so one begun later would have nothing left to end it.
    func testATelevisionTakenAwayDuringItsConnectIsNotWaitedForAtThePermission() async throws {
        let home = try await atHomeWithATelevision()
        let (bench, television, door, model, link) = (home.bench, home.television, home.door, home.model, home.link)
        bench.linksAreKeptOff = true
        await television.goSilent()
        await door.hold()
        let connecting = Task { await link.connect() }
        try await until("the connect never reached the television") { await door.isHolding }

        model.removeTV()
        await door.letGo()
        await connecting.value

        XCTAssertTrue(link.session.connectBlocked, "set up wrong: the connect did not run into the permission")
        await letTheEndOfAWaitRun()
        XCTAssertEqual(bench.linksPermissionWaits, [], "the permission was waited for at a television taken away")
    }

    /// A television kept off the local network, its connect waiting for the permission, says so where a
    /// recorder's would: a delete of one of its reservations pressed meanwhile is not sent, and says that the
    /// local network is not allowed, and the strip says the permission with the way to the switch, not that
    /// the television is not connected with 再接続; and Settings and the first screen, which have no strip,
    /// show the permission's notice. Once the connect goes through, none of them says anything of it. The row
    /// is one of the test's own, picked by its id.
    func testATelevisionKeptOffTheLocalNetworkSaysSoWhereARecorderWould() async throws {
        let schedule = DemoTV.Schedule(id: "recording.41", start: Date(timeIntervalSince1970: 1_893_456_000))
        let home = try await atHomeWithATelevision(holding: [schedule])
        let (bench, television, model, link) = (home.bench, home.television, home.model, home.link)
        let row = try XCTUnwrap(home.host.reservations.first { $0.id == schedule.id },
                                "the television's list was meant to hold the test's own row")
        bench.linksAreKeptOff = true
        await television.goSilent()

        await link.connect()

        guard link.session.connectBlocked else {
            return XCTFail("a television silent behind the permission was not waited for")
        }
        let calls = await television.calls
        expectEqual(await model.cancel(row), .notDone(LocalNetwork.accessNotAllowed))
        expectEqual(await television.calls, calls, "the delete was sent while the permission was waited for")
        // The recorder's lines come first, as ever: the recorder given up on meanwhile is what the strip says.
        await home.recorder.goQuiet(on: Ask.reservations)
        await model.loadReservations()
        XCTAssertTrue(model.gaveUp, "the recorder was meant to have gone quiet")
        XCTAssertTrue(link.session.connectBlocked, "the television's wait for the permission ended with the recorder")
        XCTAssertEqual(model.strip(), .recorderGaveUp, "the television's permission is said ahead of the recorder")
        await model.connect()
        XCTAssertTrue(model.connected, model.problem(for: .recorder) ?? "the recorder did not come back")
        XCTAssertNotEqual(model.strip(), .tvGaveUp, "the strip offers 再接続 for a television kept off")
        XCTAssertEqual(model.strip(), .blocked)
        XCTAssertTrue(model.lanBlocked, "Settings shows no notice for a television kept off")

        // Ended by a connect that went through, so that nothing is left waiting after the test.
        await television.goSilent(false)
        await link.connect()
        XCTAssertTrue(link.session.connected, "the television did not come back")
        XCTAssertNil(model.strip(), "the strip still says something once the television is connected")
        XCTAssertFalse(model.lanBlocked, "Settings still shows the notice once the television is connected")
        bench.theLinksPermissionComes()
    }

    /// A television that wants registering again, and is then kept off the local network, its connect waiting
    /// for the permission: the strip says the permission, with the way to the switch, ahead of the registration,
    /// as it does ahead of a television given up on; the registration still stands, the connect having reached
    /// no attach, and Settings shows the permission's notice.
    func testATelevisionKeptOffTheLocalNetworkWhileItWantsRegisteringSaysThePermissionFirst() async throws {
        let home = try await atHomeWithATelevision()
        let (bench, television, model, link) = (home.bench, home.television, home.model, home.link)
        let registered = try XCTUnwrap(home.credentials.load(), "the television was meant to be registered")
        home.credentials.save(TVCredentials(clientID: "BDBridge:test", cookie: "run out"))
        await home.host.loadReservations()
        XCTAssertEqual(model.tvDriver?.facts.needsPairing, true, "the television was meant to want registering again")
        bench.linksAreKeptOff = true
        await television.goSilent()

        await link.connect()

        guard link.session.connectBlocked else {
            return XCTFail("a television silent behind the permission was not waited for")
        }
        XCTAssertEqual(model.tvDriver?.facts.needsPairing, true, "the registration wanted was forgotten with no attach")
        XCTAssertEqual(model.strip(), .blocked, "the registration was said ahead of the permission")
        XCTAssertTrue(model.lanBlocked, "Settings shows no notice for a television kept off")

        // Ended by a connect that went through, so that nothing is left waiting after the test.
        home.credentials.save(registered)
        await television.goSilent(false)
        await link.connect()
        XCTAssertTrue(link.session.connected, "the television did not come back")
        bench.theLinksPermissionComes()
    }

    /// Lets what the end of a wait for the permission sets going -- a connect, from a wait nobody ended -- come as
    /// far as making its client: the wait's task resumes on the main actor after a turn elsewhere, and is given
    /// that many turns, as the tests of a run give one to get to its wait (`RecorderRunsTests`).
    private func letTheEndOfAWaitRun() async {
        for _ in 0..<10_000 { await Task.yield() }
    }

    // MARK: - an address typed while the system keeps the app off the local network

    /// An address typed for a television on a phone the system keeps off the local network -- behind its
    /// question, or after a no -- says nothing, as an address where nobody is does. So the permission is looked
    /// at there once, and when the look says the app is kept off, the sheet says so in place of the address not
    /// answering, and waits. Once the permission comes the address is asked again, by itself, and what answers
    /// is handed back: the sheet goes on to the registration with no second press, and the television hears
    /// what a registration sends after that question and nothing else.
    func testATypedAddressBehindTheQuestionWaitsForThePermissionAndGoesOnByItself() async throws {
        let bench = try aBench()
        bench.permissionLookSays = .blocked
        let television = DemoTV(power: "active")
        await television.goSilent()
        let model = bench.modelWithNoRecorder(television: television, credentials: MemoryTVCredentials(),
                                              saved: false)

        let asking = Task { await model.findTV(at: Bench.tvHost) }
        try await until("the sheet never said the app is kept off the local network") {
            model.tvAddressTurnedAway
        }
        XCTAssertTrue(bench.isWaitingForPermission, "said that nothing answered in place of waiting")
        XCTAssertEqual(bench.permissionLooks, [Bench.tvHost])
        XCTAssertEqual(bench.permissionWaits, [Bench.tvHost])
        expectEqual(await television.calls, ["getPowerStatus cookie=no pin=no"])

        await television.goSilent(false)
        bench.permissionComes()
        expectEqual(await asking.value, .on(model: DemoTV.model), "the address was not asked again")
        XCTAssertFalse(model.tvAddressTurnedAway, "the notice stayed up once the permission came")
        // What the sheet does next with a television that is on, as it always has.
        expectEqual(await model.registerTV(at: Bench.tvHost, pin: nil), .pinNeeded)
        expectEqual(await television.calls, [
            "getPowerStatus cookie=no pin=no",
            "getPowerStatus cookie=no pin=no", "getInterfaceInformation cookie=no pin=no",
            "getSystemSupportedFunction cookie=no pin=no", "actRegister cookie=no pin=no",
        ])
        XCTAssertEqual(bench.permissionLooks.count, 1, "the permission was looked at again")
        XCTAssertEqual(bench.permissionWaits.count, 1, "the permission was waited for again")
    }

    /// Closing the sheet while it waits for the permission -- キャンセル, or swiping it away -- ends the wait,
    /// as the sheet closes it: its step cancelled and `stopFindingTV`. The notice goes, and when the permission
    /// comes after that the address is not asked again and nothing is handed back that the sheet would go on
    /// from: no registration is asked for, and no number put on a panel, with no sheet to type it into. The
    /// bench's wait ends only when the permission comes, which stands for a real one the permission ended in
    /// the moment the sheet closed.
    func testClosingTheSheetDuringTheWaitEndsItWithNothingSentAfter() async throws {
        let bench = try aBench()
        bench.permissionLookSays = .blocked
        let television = DemoTV(power: "active")
        await television.goSilent()
        let model = bench.modelWithNoRecorder(television: television, credentials: MemoryTVCredentials(),
                                              saved: false)
        let asking = Task { await model.findTV(at: Bench.tvHost) }
        try await until("the sheet never said the app is kept off the local network") {
            model.tvAddressTurnedAway
        }
        let before = await television.calls

        asking.cancel()
        model.stopFindingTV()
        XCTAssertFalse(model.tvAddressTurnedAway, "the notice stayed up after the sheet had gone")
        await television.goSilent(false)
        bench.permissionComes()

        expectEqual(await asking.value, .nothing, "the wait went on after the sheet had gone")
        expectEqual(await television.calls, before, "the television was asked something after the sheet went")
        XCTAssertFalse(model.tvAddressTurnedAway)
    }

    /// A wait that ends with the permission still not given -- the Wi-Fi gone, or the wait given up on -- hands
    /// back that nothing answered, takes the notice down, and asks the address nothing more: there is nothing
    /// for the sheet to go on to, and a notice left up would promise that it goes on by itself.
    func testAWaitThatEndsWithoutThePermissionAsksNothingMoreAndTakesTheNoticeDown() async throws {
        for ending in [LocalNetwork.Access.unavailable, .blocked] {
            let bench = try aBench()
            bench.permissionLookSays = .blocked
            let television = DemoTV(power: "active")
            await television.goSilent()
            let model = bench.modelWithNoRecorder(television: television, credentials: MemoryTVCredentials(),
                                                  saved: false)
            let asking = Task { await model.findTV(at: Bench.tvHost) }
            try await until("the sheet never said the app is kept off the local network") {
                model.tvAddressTurnedAway
            }
            let before = await television.calls
            await television.goSilent(false)

            bench.permissionComes(ending)

            expectEqual(await asking.value, .nothing, "\(ending)")
            XCTAssertFalse(model.tvAddressTurnedAway, "\(ending): the notice stayed up with nothing waiting")
            expectEqual(await television.calls, before, "\(ending): the address was asked again")
        }
    }

    /// With the permission given an address typed for a television goes on as it always has: one that answers
    /// is handed back with nothing asked of the permission, and one where nothing answers is said so at once,
    /// after one look at the permission there that does not say the app is kept off -- allowed, or nothing to
    /// say in the time it is given -- and no wait.
    func testATypedAddressWithThePermissionGivenGoesOnAsBefore() async throws {
        let bench = try aBench()
        let television = DemoTV(power: "active")
        let model = bench.modelWithNoRecorder(television: television, credentials: MemoryTVCredentials(),
                                              saved: false)

        expectEqual(await model.findTV(at: Bench.tvHost), .on(model: DemoTV.model))
        XCTAssertEqual(bench.permissionLooks, [], "the permission was looked at with the television answering")

        await television.goSilent()
        for says in [LocalNetwork.Access.allowed, nil] {
            bench.permissionLookSays = says
            let saying = String(describing: says)
            let found = try await within(10, "a silent address was waited on with the look saying \(saying)") {
                await model.findTV(at: Bench.tvHost)
            }
            XCTAssertEqual(found, .nothing)
        }
        XCTAssertEqual(bench.permissionLooks, [Bench.tvHost, Bench.tvHost])
        XCTAssertEqual(bench.permissionWaits, [], "waited for with the look not saying the permission is in the way")
        XCTAssertFalse(model.tvAddressTurnedAway)
    }

    /// In the demo nothing is asked of the local network: an address typed there that says nothing is not
    /// looked at for the permission, nor waited on.
    func testATypedAddressInTheDemoAsksNothingOfThePermission() async throws {
        let bench = try aBench()
        bench.permissionLookSays = .blocked
        let television = DemoTV()
        await television.goSilent()
        let model = bench.modelWithNoRecorder(television: television, credentials: MemoryTVCredentials(),
                                              saved: false)
        await model.start()
        await model.enterDemo()
        try await untilIdle(model)

        let found = try await within(10, "a silent address was waited on in the demo") {
            await model.findTV(at: Bench.tvHost)
        }

        XCTAssertEqual(found, .nothing)
        XCTAssertEqual(bench.permissionLooks, [], "the permission was looked at in the demo")
        XCTAssertEqual(bench.permissionWaits, [])
        XCTAssertFalse(model.tvAddressTurnedAway)
    }
}
