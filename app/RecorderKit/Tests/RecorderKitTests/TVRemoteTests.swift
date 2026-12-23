import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The keys of the television's remote: read at each attach and kept, a television that will not list them
/// attached all the same with none; and pressed through the driver, the power known first, by a read or by what the
/// television said within the window, a television in standby pressed its power key alone, and a name it does not
/// list sent nothing; and the power read quietly.
@MainActor
final class TVRemoteTests: TVDriverBench {
    /// The invented television's key of that name, as its list gives it.
    private static func remoteKey(_ name: String) throws -> TVRemoteKey {
        try XCTUnwrap(DemoTV.remoteKeys.first { $0.name == name }, "the invented television lists no \(name)")
    }

    /// Each attach reads the keys, with no cookie, and keeps them in the television's order; one whose read the
    /// television turns down goes through all the same, with a remote of no keys, and the next attach reads them
    /// again.
    func testTheRemotesKeysAreReadAtEachAttachAndATelevisionThatWillNotListThemIsAttachedAllTheSame() async {
        let bench = await attached()
        XCTAssertEqual(bench.driver.facts.remoteKeys, DemoTV.remoteKeys)
        expectTrue(await bench.television.calls.contains("getRemoteControllerInfo cookie=no pin=no"))

        await bench.gate.answer(Self.keys, with: HTTPResponse(statusCode: 500))
        let attaches = bench.link.session.timesAttached
        await bench.link.connect()
        XCTAssertEqual(bench.link.session.timesAttached, attaches + 1, "a remote that could not be read failed the attach")
        XCTAssertTrue(bench.driver.canBeAsked)
        XCTAssertEqual(bench.driver.facts.remoteKeys, [], "the keys of the attach before were kept")
        XCTAssertNil(bench.world.problem)

        await bench.gate.stopAnswering(Self.keys)
        await bench.link.connect()
        XCTAssertEqual(bench.driver.facts.remoteKeys, DemoTV.remoteKeys)
    }

    /// A key goes to a television that says it is active, by the code its list gave, with the cookie; the keys
    /// after it, within the window, go with no read first, and a key taken is no word of the power. With no window
    /// each key is read for first. No line goes up for a key, and a key taken clears what an earlier failure left.
    func testAKeyGoesToATelevisionThatSaysItIsActiveAndKeysInARowAreNotEachReadFirst() async throws {
        let bench = await attached()
        await bench.television.turn("active")
        bench.world.problem = Self.left
        let before = await bench.television.calls.count
        let begun = bench.world.begun.count

        expectEqual(await bench.driver.press(try Self.remoteKey("VolumeUp")), .pressed)
        expectEqual(await bench.driver.press(try Self.remoteKey("VolumeDown")), .pressed)

        expectEqual(await calls(of: bench, since: before), [
            "getPowerStatus cookie=no pin=no", "X_SendIRCC VolumeUp cookie=yes pin=no",
            "X_SendIRCC VolumeDown cookie=yes pin=no",
        ])
        XCTAssertEqual(Array(bench.world.begun.dropFirst(begun)), [], "a line went up for a key")
        XCTAssertNil(bench.world.problem)

        let every = await attached(knownFor: 0)
        await every.television.turn("active")
        let first = await every.television.calls.count
        expectEqual(await every.driver.press(try Self.remoteKey("Up")), .pressed)
        expectEqual(await every.driver.press(try Self.remoteKey("Down")), .pressed)
        expectEqual(await calls(of: every, since: first), [
            "getPowerStatus cookie=no pin=no", "X_SendIRCC Up cookie=yes pin=no",
            "getPowerStatus cookie=no pin=no", "X_SendIRCC Down cookie=yes pin=no",
        ], "with no window, a key went with no read of the power before it")
    }

    /// While the television says it is in standby, a key other than its power key is not sent, and the result
    /// says so; the power key goes with no read, switches it on, and after it the power is read again before the
    /// next key.
    func testATelevisionInStandbyIsPressedItsPowerKeyAlone() async throws {
        let bench = await attached()
        expectEqual(await bench.television.power, "standby")
        let before = await bench.television.calls.count

        expectEqual(await bench.driver.press(try Self.remoteKey("Home")), .inStandby)
        expectEqual(await bench.driver.press(try Self.remoteKey("Tv")), .inStandby)
        expectEqual(await calls(of: bench, since: before), ["getPowerStatus cookie=no pin=no",
                                                             "getPowerStatus cookie=no pin=no"],
                    "a key other than the power key was sent to a television in standby")
        expectEqual(await bench.television.power, "standby")

        expectEqual(await bench.driver.press(try Self.remoteKey(TVDriver.powerKey)), .pressed)
        expectEqual(await bench.television.power, "active")
        expectEqual(await bench.driver.press(try Self.remoteKey("Home")), .pressed)
        expectEqual(await calls(of: bench, since: before + 2), [
            "X_SendIRCC TvPower cookie=yes pin=no", "getPowerStatus cookie=no pin=no",
            "X_SendIRCC Home cookie=yes pin=no",
        ], "the power key waited for a read, or the power was taken as known after it")

        // Known active, and then the power key: what was known goes with it.
        expectEqual(await bench.driver.press(try Self.remoteKey(TVDriver.powerKey)), .pressed)
        expectEqual(await bench.television.power, "standby")
        expectEqual(await bench.driver.press(try Self.remoteKey("Home")), .inStandby)
    }

    /// The power key pressed wanting the television on, or in standby, by what the screen showed: the power is read
    /// first, within the window too, and a television that is as wanted already is sent nothing, the key switching it
    /// by turns. Wanted on and active, it says it is on, and the next key goes by the window that read opened; wanted
    /// on and in standby, the key goes and switches it on. Wanted in standby and active, the key goes and switches it
    /// off; wanted in standby and in standby, nothing goes.
    func testThePowerKeyWantingThePowerSendsNothingToATelevisionThatIsAsWanted() async throws {
        let power = try Self.remoteKey(TVDriver.powerKey), home = try Self.remoteKey("Home")
        let on = await attached()
        await on.television.turn("active")
        var before = await on.television.calls.count
        expectEqual(await on.driver.press(home), .pressed)
        expectEqual(await on.driver.press(power, wanting: .on), .switchedOn)
        expectEqual(await on.driver.press(home), .pressed)
        expectEqual(await calls(of: on, since: before), [
            "getPowerStatus cookie=no pin=no", "X_SendIRCC Home cookie=yes pin=no", "getPowerStatus cookie=no pin=no",
            "X_SendIRCC Home cookie=yes pin=no",
        ], "the power key went to a television on already, or was not read for within the window")
        expectEqual(await on.television.power, "active")

        let off = await attached()
        before = await off.television.calls.count
        expectEqual(await off.driver.press(power, wanting: .on), .pressed)
        expectEqual(await calls(of: off, since: before),
                    ["getPowerStatus cookie=no pin=no", "X_SendIRCC TvPower cookie=yes pin=no"])
        expectEqual(await off.television.power, "active")

        let toStandby = await attached()
        await toStandby.television.turn("active")
        before = await toStandby.television.calls.count
        expectEqual(await toStandby.driver.press(home), .pressed)
        expectEqual(await toStandby.driver.press(power, wanting: .standby), .pressed)
        expectEqual(await calls(of: toStandby, since: before), [
            "getPowerStatus cookie=no pin=no", "X_SendIRCC Home cookie=yes pin=no", "getPowerStatus cookie=no pin=no",
            "X_SendIRCC TvPower cookie=yes pin=no",
        ], "the power key was not read for within the window")
        expectEqual(await toStandby.television.power, "standby")

        let asleep = await attached()
        before = await asleep.television.calls.count
        expectEqual(await asleep.driver.press(power, wanting: .standby), .inStandby)
        expectEqual(await calls(of: asleep, since: before), ["getPowerStatus cookie=no pin=no"],
                    "the power key went to a television in standby already")
        expectEqual(await asleep.television.power, "standby", "a television in standby already was switched on")
    }

    /// A name the television's list does not hold is sent nothing, and the result says so; a listed name is sent
    /// by the code the list gave, whatever code the key handed in carries.
    func testAKeyTheTelevisionDoesNotListIsNotSent() async throws {
        let bench = await attached()
        await bench.television.turn("active")
        let before = await bench.gate.asked.count

        expectEqual(await bench.driver.press(TVRemoteKey(name: "Netflix", code: "AAAAAgAAABoAAAB8Aw==")), .notListed)
        expectEqual(Array(await bench.gate.asked.dropFirst(before)), [], "a key the television does not list was sent")

        let listed = try Self.remoteKey("Mute")
        expectEqual(await bench.driver.press(TVRemoteKey(name: "Mute", code: "another")), .pressed)
        let bodies = await bench.television.bodies
        let sent = try XmlNode.parse(Data(try XCTUnwrap(bodies.last).utf8))
        XCTAssertEqual(sent.firstDescendantText("IRCCCode"), listed.code)
    }

    /// Turned away at the door -- no link, a television that wants its registration -- nothing is sent, and the
    /// result says why. A check that heard a fault in place of the television sends nothing after it. Silence on
    /// the read of the power is a read's; silence on a key may be a key that arrived, said as an instruction's is,
    /// where to look being the television's screen, and loses the television; a key refused for the cookie puts
    /// down that the registration is wanted.
    func testWhatAKeyTurnedAwayOrUnansweredComesTo() async throws {
        let alone = TVDriver(credentials: MemoryTVCredentials(), nickname: "RecBridge", inFront: { true })
        expectEqual(await alone.press(try Self.remoteKey("Home")), .notDone(TVDriver.notConnected))

        let refused = await attached(with: MemoryTVCredentials(Self.stale))
        XCTAssertTrue(refused.driver.facts.needsPairing)
        refused.world.problem = Self.left
        var before = await refused.gate.asked.count
        expectEqual(await refused.driver.press(try Self.remoteKey("Home")),
                    .notDone(ScalarError.notRegistered.explanation))
        expectEqual(Array(await refused.gate.asked.dropFirst(before)), [])
        XCTAssertEqual(refused.world.problem, Self.left)

        let faulted = await attached()
        await faulted.television.turn("active")
        await faulted.gate.answer(Self.asksWhich, with: HTTPResponse(statusCode: 500))
        _ = await faulted.link.ensureUp(evenIfRecent: true)
        let fault = ScalarError.http(status: 500, method: Self.asksWhich).explanation
        before = await faulted.gate.asked.count
        expectEqual(await faulted.driver.press(try Self.remoteKey("Home")), .notDone(fault))
        expectEqual(Array(await faulted.gate.asked.dropFirst(before)), [Self.asksWhich],
                    "something was sent after a check that heard a fault")

        let unread = await attached()
        await unread.gate.silence("getPowerStatus")
        expectEqual(await unread.driver.press(try Self.remoteKey("Home")), .notDone(unread.driver.noAnswerLine))
        expectFalse(await unread.gate.asked.contains("X_SendIRCC"))

        let unanswered = await attached()
        await unanswered.television.turn("active")
        await unanswered.gate.silence("X_SendIRCC")
        expectEqual(await unanswered.driver.press(try Self.remoteKey("Home")),
                    .notDone(TVDriver.instructionMayHaveArrived))
        XCTAssertEqual(unanswered.world.problem, TVDriver.instructionMayHaveArrived)
        XCTAssertEqual(TVDriver.instructionMayHaveArrived, "指示の途中でテレビの応答がなくなりました。"
                       + "届いている場合もあるため、送り直していません。テレビの画面で確かめてください。")
        XCTAssertTrue(unanswered.link.session.unreachable, "silence on a key did not lose the television")
        expectEqual(await unanswered.gate.asked.filter { $0 == "X_SendIRCC" }.count, 1, "a key was sent again")

        let forbidden = await attached()
        await forbidden.television.turn("active")
        await forbidden.gate.answer("X_SendIRCC", with: HTTPResponse(statusCode: 403))
        let wanted = ScalarError.http(status: 403, method: "X_SendIRCC").explanation
        expectEqual(await forbidden.driver.press(try Self.remoteKey("Home")), .notDone(wanted))
        XCTAssertEqual(forbidden.world.problem, wanted)
        XCTAssertTrue(forbidden.driver.facts.needsPairing, "a key refused for the cookie did not ask for the registration")
    }

    /// What a key comes to on the paths left. The read of the power refused is said as a read's refusal is, on the
    /// line and in the result, with no key sent and the television kept. The television let go of while that read
    /// is out has no key sent, its client being retired with it, and the result says that the app is not
    /// connected, the read having cleared the line. A check before it that met silence gives the television up
    /// and says so, nothing else being sent.
    func testWhatAKeyComesToWithItsReadRefusedItsTelevisionLetGoOfOrItsCheckUnanswered() async throws {
        let home = try Self.remoteKey("Home")
        let refusing = await attached()
        await refusing.gate.answer("getPowerStatus", with: HTTPResponse(statusCode: 500))
        let fault = ScalarError.http(status: 500, method: "getPowerStatus").explanation
        expectEqual(await refusing.driver.press(home), .notDone(fault))
        XCTAssertEqual(refusing.world.problem, fault)
        XCTAssertTrue(refusing.link.session.connected)
        expectFalse(await refusing.gate.asked.contains("X_SendIRCC"))

        let letGo = await attached()
        await letGo.television.turn("active")
        letGo.world.problem = Self.left
        let link = letGo.link
        await letGo.gate.before("getPowerStatus") { await link.forgetTheDevice() }
        expectEqual(await letGo.driver.press(home), .notDone(TVDriver.notConnected))
        XCTAssertNil(letGo.world.problem)
        expectFalse(await letGo.gate.asked.contains("X_SendIRCC"))

        let unchecked = await attached()
        await unchecked.television.turn("active")
        await unchecked.gate.answer(Self.asksWhich, with: HTTPResponse(statusCode: 500))
        _ = await unchecked.link.ensureUp(evenIfRecent: true)
        await unchecked.gate.stopAnswering(Self.asksWhich)
        await unchecked.gate.silence(Self.asksWhich)
        let before = await unchecked.gate.asked.count
        expectEqual(await unchecked.driver.press(home), .notDone(unchecked.driver.noAnswerLine))
        XCTAssertEqual(unchecked.world.problem, unchecked.driver.noAnswerLine)
        XCTAssertFalse(unchecked.link.session.connected)
        expectEqual(Array(await unchecked.gate.asked.dropFirst(before)), [Self.asksWhich])
    }

    /// A television that takes a key at neither place it may (`ScalarClient.keyPaths`) is sent the key at both, and
    /// the result says that it cannot take a key so, in a sentence of its own: on the line too, with no
    /// registration asked for and the television not lost.
    func testATelevisionThatTakesAKeyAtNeitherPlaceIsSaidToBeUnableTo() async throws {
        let bench = await attached()
        await bench.television.turn("active")
        await bench.television.takesNoKeys()
        let before = await bench.gate.asked.count

        let cannot = "このテレビは、RecBridge が使う方式でのリモコンの操作に対応していません"
        expectEqual(await bench.driver.press(try Self.remoteKey("Home")), .notDone(cannot))
        expectEqual(Array(await bench.gate.asked.dropFirst(before)), ["getPowerStatus", "X_SendIRCC", "X_SendIRCC"])
        XCTAssertEqual(bench.world.problem, cannot)
        XCTAssertFalse(bench.driver.facts.needsPairing, "a key at no place asked for the registration")
        XCTAssertFalse(bench.link.session.unreachable, "a key at no place lost the television")
    }

    /// The case of a 2014 set's report, end to end: an older set, which lists its keys and takes them at
    /// `/sony/IRCC`, answering 404 at `/sony/ircc`. Attached, its keys are read; switched on, a key pressed is taken
    /// by two requests -- the 404, then the same at the other place -- after the read of the power, and the next key
    /// by one, there alone.
    func testAnOlderSetTakesAKeyAtTheOtherPlaceAndTheNextGoesStraightThere() async throws {
        let television = DemoTV(older: true)
        let (link, driver, world) = makeLink(television, await registered(with: television))
        let line = StubTransport { request, _ in try await television.send(request) }
        world.devices[Stub.host] = line
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        XCTAssertEqual(driver.facts.remoteKeys, DemoTV.remoteKeys, "the older set's keys were not read at its attach")
        await television.turn("active")
        let before = await line.requests.count
        let pressedBefore = await television.calls.count

        expectEqual(await driver.press(try Self.remoteKey("Home")), .pressed)
        expectEqual(await driver.press(try Self.remoteKey("VolumeUp")), .pressed)

        expectEqual(await line.requests.dropFirst(before).map(\.url.path),
                    ["/sony/system", "/sony/ircc", "/sony/IRCC", "/sony/IRCC"])
        expectEqual(Array(await television.calls.dropFirst(pressedBefore)), [
            "getPowerStatus cookie=no pin=no", "X_SendIRCC Home cookie=yes pin=no", "X_SendIRCC VolumeUp cookie=yes pin=no",
        ], "the 404 pressed a key, or a key was pressed twice")
        XCTAssertNil(world.problem)
    }

    // MARK: the power, read quietly

    /// The power read for a screen, by what `getPowerStatus` says, with no cookie: on for `active`, standby for
    /// anything else it says; nil for a refusal and for silence. One request each, the television not made sure of
    /// first, no line put up, the line an earlier failure left kept as it was, and the television lost for nothing.
    func testThePowerIsReadQuietly() async throws {
        let bench = await attached()
        bench.world.problem = Self.left
        let before = await bench.television.calls.count
        let begun = bench.world.begun.count

        expectEqual(await bench.driver.power(), .standby)
        await bench.television.turn("active")
        expectEqual(await bench.driver.power(), .on)
        expectEqual(await calls(of: bench, since: before),
                    ["getPowerStatus cookie=no pin=no", "getPowerStatus cookie=no pin=no"],
                    "the television was made sure of first, or the read carried the cookie")

        let asked = await bench.gate.asked.count
        await bench.gate.answer("getPowerStatus", with: HTTPResponse(statusCode: 500))
        expectEqual(await bench.driver.power(), nil, "a refusal was taken for an answer")
        await bench.gate.silence("getPowerStatus")
        expectEqual(await bench.driver.power(), nil, "silence was taken for an answer")
        expectEqual(Array(await bench.gate.asked.dropFirst(asked)), ["getPowerStatus", "getPowerStatus"])

        XCTAssertEqual(Array(bench.world.begun.dropFirst(begun)), [], "a line went up for a quiet read")
        XCTAssertEqual(bench.world.problem, Self.left, "a quiet read wrote the line, or cleared it")
        XCTAssertFalse(bench.link.session.unreachable, "silence on a quiet read lost the television")
        XCTAssertTrue(bench.link.session.connected)
    }

    /// The quiet read needs no registration: a television that has turned the cookie down since its attach is read
    /// all the same. Nothing is read where nothing may be sent -- no link, a television known to be away, a check
    /// that heard something else in its place -- and an answer is not kept that came once the television it was
    /// asked of had been let go of.
    func testThePowerIsReadWithNoRegistrationAndNotWhereNothingMayBeSent() async throws {
        let refusing = await attached()
        await refusing.television.turn("active")
        await refusing.gate.answer("X_SendIRCC", with: HTTPResponse(statusCode: 403))
        _ = await refusing.driver.press(try Self.remoteKey("Home"))
        XCTAssertTrue(refusing.driver.facts.needsPairing, "the cookie was meant to have been turned down")
        expectEqual(await refusing.driver.power(), .on, "a television that wants the registration was not read")

        let alone = TVDriver(credentials: MemoryTVCredentials(), nickname: "RecBridge", inFront: { true })
        expectEqual(await alone.power(), nil)

        let faulted = await attached()
        await faulted.gate.answer(Self.asksWhich, with: HTTPResponse(statusCode: 500))
        _ = await faulted.link.ensureUp(evenIfRecent: true)
        XCTAssertTrue(faulted.link.checksAgain, "the check was meant to hear a fault in place of the television")
        faulted.world.problem = Self.left
        var before = await faulted.gate.asked.count
        expectEqual(await faulted.driver.power(), nil, "read after a check that heard something else")
        faulted.link.lost()
        expectEqual(await faulted.driver.power(), nil, "read of a television known to be away")
        expectEqual(Array(await faulted.gate.asked.dropFirst(before)), [], "something was sent where nothing may be")
        XCTAssertEqual(faulted.world.problem, Self.left)

        let letGo = await attached()
        let link = letGo.link
        await letGo.gate.before("getPowerStatus") { await link.forgetTheDevice() }
        before = await letGo.gate.asked.count
        expectEqual(await letGo.driver.power(), nil, "an answer across a let-go was kept")
        expectEqual(Array(await letGo.gate.asked.dropFirst(before)), ["getPowerStatus"])
    }

    /// What the quiet read says is what a key pressed after it goes by: active, the key goes with no read of its own
    /// first; in standby, the window ends, and the next key is read for, and not sent.
    func testTheQuietReadStartsAndEndsTheWindowAKeyGoesBy() async throws {
        let bench = await attached()
        await bench.television.turn("active")
        let before = await bench.television.calls.count

        expectEqual(await bench.driver.power(), .on)
        expectEqual(await bench.driver.press(try Self.remoteKey("Home")), .pressed)
        await bench.television.turn("standby")
        expectEqual(await bench.driver.power(), .standby)
        expectEqual(await bench.driver.press(try Self.remoteKey("Home")), .inStandby)

        expectEqual(await calls(of: bench, since: before), [
            "getPowerStatus cookie=no pin=no", "X_SendIRCC Home cookie=yes pin=no",
            "getPowerStatus cookie=no pin=no", "getPowerStatus cookie=no pin=no",
        ], "a key went by something else than what the quiet read said")
    }
}
