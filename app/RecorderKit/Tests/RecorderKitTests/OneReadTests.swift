import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// One read of a list at a time, for the four lists the drivers read: the recorder's reservations, its recordings
/// and its keyword conditions, and the television's two. Whoever asks while a read is out is handed what it came
/// to; what the four do differently is which reads out they join, and what becomes of one they do not. Asked of the
/// drivers on links of each test's own, in a world with a recorder at one address and the same one at another
/// (`PlayingRecorder`), or with a television (`DemoTV`).
///
/// The other sides of it are held where the lists' own tests are: what the screens are left with when another
/// recorder connects while a read is out, by the model's (`RecorderOperationsTests`, `RecorderReservationTests`); the
/// read after a keyword condition's write, by `RecorderRecordingsTests`; a read asked for afresh by
/// `RecorderUSBTitlesTests`; and a television's second asker by `TVDriverTests` and `TVDriverRecordingsTests`.
@MainActor
final class OneReadTests: XCTestCase {
    /// The recorder's lists, by the action each is asked with.
    private enum List: String {
        case reservations = "X_GetRecordScheduleList"
        case recordings = "X_GetTitleList"
        case conditions = "X_GetPrefRecSettingList"
    }

    /// An empty list of any of the three, which a read of it goes through with.
    private static let empty = "<xsrs></xsrs>"

    // MARK: - the recorder

    /// The recorder connected to again at another address, on a client of the connect's own, while a read of its
    /// reservations is out on the last client: a read asked now goes at once, beside the one out, and takes its
    /// place. The one out coming back takes away nothing of the one after it: whoever asks then is handed that
    /// one's answer. Once it has come back too, a read is a request of its own.
    func testAReadOfTheReservationsOnANewClientGoesBesideTheOneOutAndTakesItsPlace() async throws {
        let scene = try await connected(to: .reservations, first: Stub.fault("402"))
        await scene.first.holdTheNext(List.reservations.rawValue)
        let out = Task { await scene.driver.reservations() }
        try await scene.first.whenHeld()
        try await connectElsewhere(scene)

        await scene.second.holdTheNext(List.reservations.rawValue)
        let beside = Task { await scene.driver.reservations() }
        // It reaches the recorder with the first still held.
        try await scene.second.whenHeld()
        await scene.first.letGo()
        expectNil(await out.value, "the read out was refused")

        let after = await asked { await scene.driver.reservations() }
        await scene.second.letGo()
        expectEqual(await beside.value, [])
        expectEqual(await after.value, [], "what was asked then was not handed the read that was out")
        XCTAssertEqual(scene.first.heard.count(List.reservations.rawValue), 1)
        XCTAssertEqual(scene.second.heard.count(List.reservations.rawValue), 1, "the read out was not joined")

        expectEqual(await scene.driver.reservations(), [])
        XCTAssertEqual(scene.second.heard.count(List.reservations.rawValue), 2, "a read that had ended was joined")
    }

    /// A recorder that has gone to sleep while the app has it connected, with a reservation waiting for it, met by a
    /// read of its reservations, a delete and a change: the check before the read wakes it, and the waking's attach
    /// sends what waits and reads the list after it. That read goes beside the one out, which waits for the check:
    /// handed what the one out comes to, neither would ever come back. Each asker goes on to its end once the
    /// recorder is awake, with the reservation that waited sent, once.
    func testTheListReadInsideAWakingDoesNotWaitForTheReadWhoseCheckBeganIt() async throws {
        let held = try ReservationRequest(title: "サンプル紀行", start: Date().addingTimeInterval(48 * 3600),
                                          durationSec: 1800, repeatCode: XCTUnwrap(Codes.repeatCodes["none"]),
                                          broadcastingType: 2, serviceID: 0x400,
                                          qualityCode: XCTUnwrap(Codes.quality["DR"]), eventID: 0x2e01)
        for asker in ["a read", "a delete", "a change"] {
            let world = LinkWorld()
            let store = try temporaryStore()
            world.cache = store
            let recorder = try ScriptedRecorder(at: Stub.host, udn: DeviceLinkTests.udn, world: world)
            let reservations = RecorderReservations([("2200", held)], guide: Data())
            await recorder.keep(reservations)
            world.devices[Stub.host] = recorder
            let driver = RecorderDriver(wakingLimit: 10, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
            let link = DeviceLink(host: Stub.host, session: SessionState(mac: DeviceLinkTests.mac), driver: driver,
                                  environment: world.environment)
            link.owner = world
            kept.append((world, link))
            await link.connect()
            XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")
            let listed = await driver.reservations()
            let row = try XCTUnwrap(listed?.first, asker)
            try await store.queue(pending("サンプル劇場", start: Date().addingTimeInterval(24 * 3600)))
            var sent: (round: PendingQueue.Outcome?, list: [Reservation]?)?
            world.onSendWhatWaits = {
                XCTAssertTrue(link.session.waking, "what waits was sent outside a waking: \(asker)")
                sent = await driver.sendWhatWaits()
            }
            // The recorder answered a moment ago, so a check is made only because the last heard it busy.
            link.heardInstead = RecorderError.busy(action: "X_GetRecordScheduleList")
            await recorder.answerNext(.silence)

            let list = try await within(10, "\(asker) never came back") { () -> [Reservation]? in
                switch asker {
                case "a read": return await driver.reservations()
                case "a delete":
                    let cancelled = await driver.cancel(row)
                    XCTAssertEqual(cancelled.deleted, .done(saying: nil))
                    return cancelled.list
                default:
                    let changed = await driver.update(row, quality: "SR", repeating: "none", disk: nil)
                    XCTAssertEqual(changed.altered, .done(saying: nil))
                    return changed.list
                }
            }

            XCTAssertFalse(link.session.waking, asker)
            XCTAssertEqual(sent?.round?.sent.count, 1, asker)
            XCTAssertEqual(sent?.list?.count, 2, "the list was not read after what was sent: \(asker)")
            XCTAssertEqual(list?.count, asker == "a delete" ? 1 : 2, asker)
            expectEqual(await reservations.made.count, 1, asker)
            expectEqual(try await store.pendingReservations(), [], asker)
        }
    }

    /// The same for the recordings and for the keyword conditions, but that a read asked on the new client waits
    /// for the one out on the last, whatever that comes to, and then reads: two clients do not ask the recorder for
    /// them at once. Of two who wait so, one reads and the other is handed what that came to.
    func testAReadOfTheRecordingsOrTheConditionsOnANewClientWaitsForTheOneOut() async throws {
        for list in [List.recordings, .conditions] {
            let scene = try await connected(to: list, first: Stub.fault("402"))
            await scene.first.holdTheNext(list.rawValue)
            let out = Task { await read(list, through: scene.driver) }
            try await scene.first.whenHeld()
            try await connectElsewhere(scene)

            let waiting = await asked { await self.read(list, through: scene.driver) }
            let another = await asked { await self.read(list, through: scene.driver) }
            // Turns enough for a read sent beside the one out to have reached the recorder.
            await aThousandTurns()
            XCTAssertEqual(scene.second.heard.count(list.rawValue), 0, "\(list) was asked for beside the read out")

            await scene.first.letGo()
            expectFalse(await out.value, "\(list): the read out was refused")
            expectTrue(await waiting.value, "\(list) was handed what the read out on the last client came to")
            expectTrue(await another.value, "\(list)")
            XCTAssertEqual(scene.first.heard.count(list.rawValue), 1, "\(list)")
            XCTAssertEqual(scene.second.heard.count(list.rawValue), 1, "\(list) was not read once for the two")
        }
    }

    /// Another recorder describing itself while a read of the recordings or of the conditions is out, on the client
    /// the link holds, as a waking's attach can hear one: a read asked for it does not take the answer of the one
    /// out, asked for the recorder let go of. As for the reservations (`RecorderDriverAcrossAConnectTests`).
    func testAReadOfTheRecordingsOrTheConditionsForAnotherRecorderIsItsOwn() async throws {
        for list in [List.recordings, .conditions] {
            let scene = try await connected(to: list)
            await scene.first.holdTheNext(list.rawValue)
            let out = Task { await read(list, through: scene.driver) }
            try await scene.first.whenHeld()
            let newcomer = try XCTUnwrap(Discovery.parseDescription(
                try Vectors.descriptionXML(udn: LinkPartsTests.another), host: Stub.host, location: "", via: "test"))
            XCTAssertEqual(scene.link.session.described(newcomer, heardBy: scene.link.client), .another)

            let after = await asked { await self.read(list, through: scene.driver) }
            await scene.first.letGo()

            expectFalse(await out.value, "\(list): what was read for the recorder let go of was handed over")
            expectTrue(await after.value, "\(list) was not read for the newcomer")
            XCTAssertEqual(scene.first.heard.count(list.rawValue), 2, "\(list)")
        }
    }

    /// The recordings or the keyword conditions asked for a second time while a read of them is out for the same
    /// recorder on the same client -- the tab, a pull-down and the search come together -- are read once: the second
    /// asker is handed what the read out came to, and no second request is sent.
    func testASecondReadOfTheRecordingsOrTheConditionsOnTheSameClientJoinsTheOneOut() async throws {
        for list in [List.recordings, .conditions] {
            let scene = try await connected(to: list)
            await scene.first.holdTheNext(list.rawValue)
            let out = Task { await read(list, through: scene.driver) }
            try await scene.first.whenHeld()

            let second = await asked { await self.read(list, through: scene.driver) }
            await scene.first.letGo()

            expectTrue(await out.value, "\(list)")
            expectTrue(await second.value, "\(list): the second asker was not handed what the read out came to")
            XCTAssertEqual(scene.first.heard.count(list.rawValue), 1, "\(list) was read twice")
        }
    }

    // MARK: - the television

    /// A television connected to again, on a client of the connect's own, while a read of its reservations or of its
    /// recordings is out on the last: whoever asks now is handed what that read comes to, and nothing is sent.
    func testATelevisionsReadOutIsJoinedWhateverClientItWentOutOn() async throws {
        for method in ["getScheduleList", "getContentList"] {
            let (link, driver, gate, _) = await television()
            let held = Latch()
            await gate.before(method) { await held.wait() }
            let out = Task { await self.read(method, through: driver) }
            await held.whenWaiting()
            let last = link.client
            await link.connect()
            XCTAssertFalse(link.client === last, "the connect was meant to make a client of its own")
            XCTAssertTrue(driver.canBeAsked)

            let after = await asked { await self.read(method, through: driver) }
            await held.open()

            expectTrue(await out.value, method)
            expectTrue(await after.value, method)
            expectEqual(await gate.asked.filter { $0 == method }.count, 1, "\(method) was asked for again")
        }
    }

    // MARK: - a write behind the read of the recordings

    /// What a write to a recording waits for (`afterTheListRead`), on either device: nothing with no read out, and
    /// the read that is out, though it comes to nothing.
    func testWhatWaitsForTheReadOfTheRecordingsGoesOnceItHasEnded() async throws {
        let scene = try await connected(to: .recordings, first: Stub.fault("402"))
        await scene.driver.afterTheListRead()
        await scene.first.holdTheNext(List.recordings.rawValue)
        let out = Task { await read(.recordings, through: scene.driver) }
        try await scene.first.whenHeld()
        try await expectItWaits(for: scene.driver) { await scene.first.letGo() }
        expectFalse(await out.value)

        let (_, driver, gate, world) = await television()
        await driver.afterTheListRead()
        let held = Latch()
        await gate.before("getContentList") { await held.wait() }
        await gate.silence("getContentList")
        let reading = Task { await self.read("getContentList", through: driver) }
        await held.whenWaiting()
        try await expectItWaits(for: driver) { await held.open() }
        expectFalse(await reading.value)
        XCTAssertNotNil(world.problem, "the read was meant to meet silence")
    }

    private func expectItWaits(for driver: any RunDriver, _ letGo: () async -> Void,
                               line: UInt = #line) async throws {
        var ended = false
        let waiting = await asked {
            await driver.afterTheListRead()
            ended = true
        }
        await aThousandTurns()
        XCTAssertFalse(ended, "the read out was not waited for", line: line)
        await letGo()
        try await within(10, "what waited for the read never went on", line: line) { await waiting.value }
    }

    // MARK: - one read, by itself

    /// Whom a read that waited is asked of is asked once the wait is over, and not as it began to wait: the recorder
    /// let go of meanwhile, the read is the newcomer's, and whoever asks for the newcomer then joins it.
    func testAReadThatWaitedIsOfWhomItIsAskedByThen() async {
        let reads = OneRead<String>()
        let client = RecorderClient(host: Stub.host, transport: StubTransport(always: Stub.fault("402")))
        let first = Latch(), second = Latch()
        var generation = 1
        let out = await asked {
            await reads.read(joining: .theSameOrAfter({ AskedOf(under: 0, on: client) })) {
                await first.wait()
                return "the last recorder's"
            }
        }
        let waited = await asked {
            await reads.read(joining: .theSameOrAfter({ AskedOf(under: generation, on: client) })) {
                await second.wait()
                return "the newcomer's"
            }
        }
        await first.whenWaiting()
        generation = 2
        await first.open()
        await second.whenWaiting()
        let joined = await asked {
            await reads.read(joining: .theSameOrAfter({ AskedOf(under: 2, on: client) })) { "a read of its own" }
        }
        await second.open()

        expectEqual(await out.value, "the last recorder's")
        expectEqual(await waited.value, "the newcomer's")
        expectEqual(await joined.value, "the newcomer's")
    }

    // MARK: - the scene

    private typealias Scene = (link: DeviceLink, driver: RecorderDriver, first: PlayingRecorder,
                               second: PlayingRecorder)

    /// A recorder connected to a moment ago that answers each read of `list` with `first`, an empty one unless a test
    /// gives another; and the same recorder at another address, which answers with an empty one.
    private func connected(to list: List, first: HTTPResponse? = nil) async throws -> Scene {
        let empty = Stub.soap(list.rawValue, result: Self.empty, totalMatches: 0)
        let world = LinkWorld()
        let recorders = try [first ?? empty, empty].map {
            try PlayingRecorder([list.rawValue: [$0]], udn: DeviceLinkTests.udn)
        }
        addTeardownBlock { for recorder in recorders { await recorder.letGo() } }
        world.devices[Stub.host] = recorders[0]
        world.devices[DeviceLinkTests.moved] = recorders[1]
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        kept.append((world, link))
        await link.connect()
        XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")
        return (link, driver, recorders[0], recorders[1])
    }

    /// The links of the test, which their drivers hold weakly, and the worlds, which the links do.
    private var kept: [(LinkWorld, DeviceLink)] = []

    /// Connects to the same recorder at its other address: a client of the connect's own, and nobody let go of.
    private func connectElsewhere(_ scene: Scene) async throws {
        let began = scene.link.generation
        scene.link.host = DeviceLinkTests.moved
        await scene.link.connect()
        XCTAssertTrue(scene.driver.canBeAsked, scene.link.owner?.problem ?? "no reason given")
        XCTAssertEqual(scene.link.generation, began, "the same recorder at another address let go of it")
    }

    /// A television in standby connected to a moment ago, which holds nothing.
    private func television() async -> (link: DeviceLink, driver: TVDriver, gate: TVGate, world: LinkWorld) {
        let television = DemoTV()
        await television.knows("BDBridge:test", cookie: "kept")
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                            cookieReceived: Date().addingTimeInterval(-86_400),
                                                            cookieMaxAge: 1_209_600))
        let gate = TVGate(television)
        let world = LinkWorld()
        world.devices[Stub.host] = gate
        let driver = TVDriver(credentials: credentials, nickname: "RecBridge", inFront: { true })
        let link = DeviceLink(host: Stub.host, session: SessionState(device: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        kept.append((world, link))
        await link.connect()
        XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")
        return (link, driver, gate, world)
    }

    /// Asks for the list, and says whether it was read.
    private func read(_ list: List, through driver: RecorderDriver) async -> Bool {
        switch list {
        case .reservations: await driver.reservations() != nil
        case .recordings: await driver.titles { _, _ in }
        case .conditions: await driver.recorderRules().list != nil
        }
    }

    private func read(_ method: String, through driver: TVDriver) async -> Bool {
        method == "getScheduleList" ? await driver.reservations() != nil : await driver.titles { _ in }
    }

    /// `ask` begun in a task of its own, handed back once it has got as far as it goes without waiting: whatever it
    /// looks at on the main actor before its first wait, it has looked at.
    private func asked<T: Sendable>(_ ask: @escaping @MainActor () async -> T) async -> Task<T, Never> {
        var begun = false
        let task = Task { @MainActor in
            begun = true
            return await ask()
        }
        await eventually { begun }
        return task
    }
}
