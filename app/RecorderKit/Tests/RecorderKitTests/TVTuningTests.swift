import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// A station switched to on the television from a programme of the guide that is on the air (`TVDriver.tune`): the
/// station found in the television's own list of the programme's kind of broadcast by its service id, and its uri
/// sent as that list gives it; what is sent nothing, and why; and a television in standby, which is sent nothing
/// until the reader has said yes. The steps are the ones a play goes through as well (`TVShowing.swift`), held
/// here for the tune's own `find`. Against the invented television, which takes a station's uri as a real one
/// was seen to take it (`DemoTVTests`).
@MainActor
final class TVTuningTests: XCTestCase {
    private static let left = "前の操作の失敗"
    private nonisolated static let read = "getContentList"

    /// Two terrestrial stations, and a BS one with the second's service id: a station is found within the kind of
    /// broadcast of the programme, and by its service id within that.
    private nonisolated static let stations = [
        DemoTV.Station(serviceID: 1024, name: "サンプルテレビ"),
        DemoTV.Station(serviceID: 1032, name: "テレビみほん"),
        DemoTV.Station(scheme: "isdbbs", serviceID: 1032, name: "サンプルBS"),
    ]

    private struct Bench {
        let link: DeviceLink, driver: TVDriver, world: LinkWorld, television: DemoTV, gate: TVGate
    }

    /// Connected to a television that receives `stations`, in standby unless it is turned on, with a gate between
    /// them. Where `looksPassAtOnce`, the link's pauses between two looks are over at once and put down.
    private func attached(_ stations: [DemoTV.Station] = TVTuningTests.stations,
                          looksPassAtOnce: Bool = false) async -> Bench {
        let television = DemoTV(stations: stations)
        await television.knows("BDBridge:test", cookie: "kept")
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                            cookieReceived: Date().addingTimeInterval(-86_400),
                                                            cookieMaxAge: 1_209_600))
        let gate = TVGate(television)
        let world = LinkWorld()
        world.looksPassAtOnce = looksPassAtOnce
        world.devices[Stub.host] = gate
        let driver = TVDriver(credentials: credentials, nickname: "RecBridge", inFront: { true })
        let link = DeviceLink(host: Stub.host, session: SessionState(device: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(driver.canBeAsked)
        return Bench(link: link, driver: driver, world: world, television: television, gate: gate)
    }

    /// A programme of the guide on the station `serviceID` of `broadcasting`, begun `begun` seconds ago by the
    /// real clock and lasting half an hour: on the air now unless said.
    private func programme(on serviceID: Int = 1032, _ broadcasting: String = "td",
                           begun: TimeInterval = 600) -> GuideProgramRow {
        let start = Date().addingTimeInterval(-begun)
        return GuideProgramRow(broadcasting: broadcasting, serviceID: serviceID, serviceName: "テレビみほん",
                               eventID: 1, start: start, end: start.addingTimeInterval(1800), title: "サンプル番組",
                               summary: "", extended: "", genres: [], copyControl: 0, parental: 0,
                               isReference: false, referenceServiceID: nil, referenceEventID: nil)
    }

    /// The requests a tune is made of, in the order they went since `before`: the power, the list of stations, the
    /// power key, the request and anything read after it. The check before an operation is left out.
    private func asked(on bench: Bench, since before: Int) async -> [String] {
        await bench.gate.asked.dropFirst(before).filter {
            ["getPowerStatus", Self.read, "X_SendIRCC", "setPlayContent", "getPlayingContentInfo"].contains($0)
        }
    }

    /// The first parameter's `field` of each request of `method` the television took, in order.
    private func sent(_ field: String, of method: String, to television: DemoTV) async -> [String] {
        let calls = await television.calls, bodies = await television.bodies
        return zip(calls, bodies).compactMap { call, body in
            guard call.hasPrefix(method + " "),
                  let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
                  let params = object["params"] as? [[String: Any]] else { return nil }
            return params.first?[field] as? String
        }
    }

    private static func answered(_ body: String) -> HTTPResponse {
        HTTPResponse(statusCode: 200, body: Data(body.utf8))
    }

    private static let saysStandby = answered(#"{"result":[{"status":"standby"}],"id":1}"#)
    private static let refusedForPower = answered(#"{"error":[40005,"display off"],"id":1}"#)

    // MARK: - the station

    /// On a television that is on, under a line of its own: the power read, the list of the programme's kind of
    /// broadcast read, and the uri of the station with the programme's service id sent as that list gives it,
    /// once, with nothing read after it. The line of what went wrong is cleared. A BS programme is found among the
    /// BS stations, though a terrestrial one has its service id. Within `powerKnownFor` of the television saying it
    /// was on, the power is not read again.
    func testTheStationIsFoundInItsKindByItsServiceAndItsURISentAsListed() async {
        let bench = await attached()
        await bench.television.turn("active")
        bench.world.problem = Self.left
        var before = await bench.gate.asked.count

        let came = await bench.driver.tune(to: programme())

        XCTAssertEqual(came, .pressed)
        XCTAssertEqual(bench.world.begun.last, TVDriver.tuningLine)
        XCTAssertNil(bench.world.problem)
        expectEqual(await asked(on: bench, since: before), ["getPowerStatus", Self.read, "setPlayContent"])
        expectEqual(await bench.gate.asked.last, "setPlayContent", "something was asked after the request")
        expectEqual(await sent("source", of: Self.read, to: bench.television), ["tv:isdbt"])
        expectEqual(await sent("uri", of: "setPlayContent", to: bench.television), [Self.stations[1].uri])
        expectTrue(await bench.television.calls.contains("setPlayContent cookie=yes pin=no"))

        before = await bench.gate.asked.count
        let bs = await bench.driver.tune(to: programme(on: 1032, "bs"))
        XCTAssertEqual(bs, .pressed)
        expectEqual(await asked(on: bench, since: before), [Self.read, "setPlayContent"])
        expectEqual(await sent("uri", of: "setPlayContent", to: bench.television).last, Self.stations[2].uri)
    }

    /// A station the television does not list in the programme's kind of broadcast is sent nothing, and the result
    /// says so in the tune's own sentence: a service id it has under another kind alone, one it does not have, and a
    /// kind the tables do not know, which no list is asked for.
    func testAStationTheTelevisionDoesNotListIsSentNothingAndSaidSo() async {
        let bench = await attached()
        await bench.television.turn("active")

        let elsewhere = await bench.driver.tune(to: programme(on: 1032, "cs"))
        let none = await bench.driver.tune(to: programme(on: 4000))
        let before = await bench.gate.asked.count
        let unknown = await bench.driver.tune(to: programme(on: 1032, "xx"))

        XCTAssertEqual(elsewhere, .notDone(TVDriver.stationNotListed))
        XCTAssertEqual(none, .notDone(TVDriver.stationNotListed))
        XCTAssertEqual(unknown, .notDone(TVDriver.stationNotListed))
        expectEqual(await asked(on: bench, since: before), [])
        expectFalse(await bench.gate.asked.contains("setPlayContent"), "sent all the same")
        XCTAssertEqual(TVDriver.stationNotListed, "テレビのチャンネル一覧にこの局が見つからないため、切り替えていません。")
    }

    /// The whole list of the kind is read, and a page that fails fails the read: nothing is sent, though the
    /// station was on a page read before it, and the failure is said as a read's, on the line and in the result.
    /// One on the first page is no different: the television's own error there is not taken for a kind it has no
    /// stations of.
    func testAListThatFailsOnAnyPageSendsNothing() async {
        let many = [Self.stations[1]] + (1...50).map { DemoTV.Station(serviceID: 2000 + $0, name: "サンプル\($0)") }
        let bench = await attached(many)
        await bench.television.turn("active")
        let pages = Counted()
        let refused = Self.answered(#"{"error":[3,"Illegal Argument"],"id":1}"#)
        await bench.gate.before(Self.read) {
            if await pages.next() == 2 { await bench.gate.answer(Self.read, with: refused) }
        }

        let second = await bench.driver.tune(to: programme())

        let said = ScalarError.rpc(method: Self.read, version: "1.0", code: 3, message: "Illegal Argument").explanation
        XCTAssertEqual(second, .notDone(said))
        XCTAssertEqual(bench.world.problem, said)
        expectEqual(await bench.gate.asked.filter { $0 == Self.read }.count, 2)
        expectFalse(await bench.gate.asked.contains("setPlayContent"), "sent all the same")

        let first = await bench.driver.tune(to: programme())
        XCTAssertEqual(first, .notDone(said))
        expectFalse(await bench.gate.asked.contains("setPlayContent"), "sent all the same")
    }

    // MARK: - at the door

    /// Turned away at the door, with nothing sent and the line left, the result saying why: a programme that is not
    /// on the air -- not begun, or over -- by the rule the guide marks one on the air by; a television that wants
    /// the registration; and the link gone. The yes the same.
    func testATuneTurnedAwayAtTheDoorSendsNothing() async {
        let bench = await attached()
        await bench.television.turn("active")
        bench.world.problem = Self.left
        let before = await bench.gate.asked.count
        let ahead = programme(begun: -3600), over = programme(begun: 3600)
        XCTAssertNil(TVDriver.whyNot(tuningTo: programme()))
        XCTAssertEqual(TVDriver.whyNot(tuningTo: ahead), TVDriver.notOnAir)
        XCTAssertEqual(TVDriver.whyNot(tuningTo: over), TVDriver.notOnAir)
        XCTAssertNil(TVDriver.whyNot(tuningTo: ahead, now: ahead.start))
        XCTAssertEqual(TVDriver.whyNot(tuningTo: over, now: over.end), TVDriver.notOnAir)

        let notBegun = await bench.driver.tune(to: ahead)
        let ended = await bench.driver.switchOnAndTune(to: over)
        XCTAssertEqual(notBegun, .notDone(TVDriver.notOnAir))
        XCTAssertEqual(ended, .notDone(TVDriver.notOnAir))
        XCTAssertEqual(TVDriver.notOnAir, "この番組は放送中ではないため、切り替えていません。")

        bench.driver.facts.needsPairing = true
        let unregistered = await bench.driver.tune(to: programme())
        let yes = await bench.driver.switchOnAndTune(to: programme())
        bench.driver.facts.needsPairing = false
        XCTAssertEqual(unregistered, .notDone(ScalarError.notRegistered.explanation))
        XCTAssertEqual(yes, .notDone(ScalarError.notRegistered.explanation))
        XCTAssertEqual(bench.world.problem, Self.left)
        expectEqual(await bench.gate.asked.count, before)

        bench.link.forgetTheDevice()
        let gone = await bench.driver.tune(to: programme())
        XCTAssertEqual(gone, .notDone(TVDriver.notConnected))
    }

    // MARK: - in standby

    /// A television that says it is in standby is sent nothing more, not even the list, and the result says so,
    /// for the sheet to ask whether to switch it on. So too where the request itself is answered 40005, the
    /// television gone to standby since it said it was on.
    func testATelevisionInStandbyIsSentNothingForTheSheetToAsk() async {
        let bench = await attached()
        var before = await bench.gate.asked.count

        let came = await bench.driver.tune(to: programme())

        XCTAssertEqual(came, .inStandby)
        expectEqual(await asked(on: bench, since: before), ["getPowerStatus"])
        expectEqual(await bench.television.power, "standby")

        await bench.television.turn("active")
        await bench.gate.answer("setPlayContent", with: Self.refusedForPower)
        before = await bench.gate.asked.count
        let refused = await bench.driver.tune(to: programme())
        XCTAssertEqual(refused, .inStandby)
        expectEqual(await asked(on: bench, since: before), ["getPowerStatus", Self.read, "setPlayContent"])
    }

    /// The reader's yes, under the line of switching on: the power read, the list read and the station found in
    /// it, the power key, the power read after each pause until the television says it is on, a pause for it to
    /// settle, and the request, once, with the station's uri.
    func testTheYesSwitchesTheTelevisionOnWaitsAndSwitchesOnce() async {
        let bench = await attached(looksPassAtOnce: true)
        // The power key turns the invented television on at once; here it says standby for one read more, as one
        // coming on might.
        let reads = Counted()
        await bench.gate.answer("getPowerStatus", with: Self.saysStandby)
        await bench.gate.before("getPowerStatus") {
            if await reads.next() == 3 { await bench.gate.stopAnswering("getPowerStatus") }
        }
        let before = await bench.gate.asked.count

        let came = await bench.driver.switchOnAndTune(to: programme())

        XCTAssertEqual(came, .pressed)
        XCTAssertEqual(bench.world.begun.last, TVDriver.switchingOnLine)
        expectEqual(await asked(on: bench, since: before), [
            "getPowerStatus", Self.read, "X_SendIRCC", "getPowerStatus", "getPowerStatus", "setPlayContent",
        ])
        expectTrue(await bench.television.calls.contains("X_SendIRCC \(TVDriver.powerKey) cookie=yes pin=no"))
        XCTAssertEqual(bench.world.pausesBetweenLooks,
                       [TVDriver.powerLookEvery, TVDriver.powerLookEvery, TVDriver.settleAfterPowerOn])
        expectEqual(await sent("uri", of: "setPlayContent", to: bench.television), [Self.stations[1].uri])
    }

    /// A station the television does not list is found out before the power key: the yes sends the television
    /// nothing that would light it for a station it cannot be switched to.
    func testTheYesSendsNoPowerKeyForAStationNotListed() async {
        let bench = await attached(looksPassAtOnce: true)
        let before = await bench.gate.asked.count

        let came = await bench.driver.switchOnAndTune(to: programme(on: 4000))

        XCTAssertEqual(came, .notDone(TVDriver.stationNotListed))
        expectEqual(await asked(on: bench, since: before), ["getPowerStatus", Self.read])
        expectEqual(await bench.television.power, "standby")
    }

    /// A television that lists no power key cannot be switched on from here: in standby a tune says so in place of
    /// the question, and the yes, should it come, sends nothing.
    func testATelevisionWithNoPowerKeyIsToldSo() async {
        let bench = await attached(looksPassAtOnce: true)
        bench.driver.facts.remoteKeys = DemoTV.remoteKeys.filter { $0.name != TVDriver.powerKey }

        let came = await bench.driver.tune(to: programme())
        XCTAssertEqual(came, .notDone(TVDriver.cannotSwitchOn))

        let before = await bench.gate.asked.count
        let yes = await bench.driver.switchOnAndTune(to: programme())
        XCTAssertEqual(yes, .notDone(TVDriver.cannotSwitchOn))
        expectEqual(await bench.gate.asked.count, before)
    }

    // MARK: - only to the television saved, and silence

    /// Nothing that carries the cookie goes to anything but the television saved: a check that heard something
    /// else has the tune sent nothing, and what it heard said; another television at the address, by its MAC, is
    /// not asked at all.
    func testATuneIsNotSentToAnythingButTheTelevisionSaved() async {
        let bench = await attached()
        await bench.television.turn("active")
        await bench.gate.answer("getSystemSupportedFunction", with: HTTPResponse(statusCode: 503))
        _ = await bench.link.ensureUp(evenIfRecent: true)
        XCTAssertNotNil(bench.link.heardInstead)
        var before = await bench.gate.asked.count

        let came = await bench.driver.tune(to: programme())

        let heard = ScalarError.http(status: 503, method: "getSystemSupportedFunction").explanation
        XCTAssertEqual(came, .notDone(heard))
        expectEqual(await asked(on: bench, since: before), [])

        await bench.gate.stopAnswering("getSystemSupportedFunction")
        await bench.television.becomeAnother(mac: "f8:4e:17:00:00:0b")
        _ = await bench.link.ensureUp(evenIfRecent: true)
        before = await bench.gate.asked.count
        let another = await bench.driver.switchOnAndTune(to: programme())
        XCTAssertNotEqual(another, .pressed)
        expectEqual(await asked(on: bench, since: before), [])
        expectFalse(await bench.television.calls.contains("setPlayContent cookie=yes pin=no"))
    }

    /// Silence on the request may be one that arrived: it is said so, on the line and in the result, where to look
    /// being the television's screen; the television is lost, and nothing is sent again. Silence on the list,
    /// before anything was sent, is said as a read's, and nothing is sent.
    func testSilenceOnTheRequestIsSaidAndNotSentAgain() async {
        let bench = await attached()
        await bench.television.turn("active")
        await bench.gate.silence("setPlayContent")

        let came = await bench.driver.tune(to: programme())

        XCTAssertEqual(came, .notDone(TVDriver.instructionMayHaveArrived))
        XCTAssertEqual(bench.world.problem, TVDriver.instructionMayHaveArrived)
        XCTAssertTrue(bench.link.session.unreachable)
        expectEqual(await bench.gate.asked.filter { $0 == "setPlayContent" }.count, 1)

        let listing = await attached()
        await listing.television.turn("active")
        await listing.gate.silence(Self.read)
        let unread = await listing.driver.tune(to: programme())
        XCTAssertNotEqual(unread, .notDone(TVDriver.instructionMayHaveArrived))
        XCTAssertNotEqual(unread, .pressed)
        expectFalse(await listing.gate.asked.contains("setPlayContent"), "sent all the same")
    }
}
