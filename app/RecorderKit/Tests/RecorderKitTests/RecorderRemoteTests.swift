import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The recorder's remote through the driver, as Sony's own app presses it: the keys, with the power known first and no
/// key to a recorder that is not on; the power read quietly; and the way to the recordings list through the home
/// screen (`RecorderDriver.openTheRecordings`).
@MainActor
final class RecorderRemoteTests: RecorderDriverBench {
    /// What `X_GetPlayStatus` says of a recorder that is on, and of one in network standby; and a key taken.
    private static let isOn = Stub.soap("X_GetPlayStatus", result: playStatus("PowerOn"))
    private static let inStandby = Stub.soap("X_GetPlayStatus", result: playStatus("PowerInternalOn"))
    private static let taken = Stub.soap("X_InputRemoteKey")
    private static let key = "X_InputRemoteKey", status = "X_GetPlayStatus", power = "X_PowerControl"
    /// The line while the recorder is switched on, and the line the wait for it says, with the seconds.
    private static let turningOn = RecorderDriver.turningOnLine

    /// The key sent in each request for a key that `recorder` was asked, by its name.
    private static func keysSent(to recorder: PlayingRecorder) async -> [String] {
        let sent = zip(await recorder.actions, await recorder.bodies).filter { $0.0 == key }
        return sent.compactMap { (try? XmlNode.parse(Data($0.1.utf8)))?.firstDescendantText("RemoteKey") }
    }

    /// A key goes once the recorder has said it is on, and the keys after it, within the window, go with no read
    /// first: one request a key. No line goes up for a key, and a key taken clears what an earlier failure left.
    /// With no window, each key is read for first; and a play the recorder took says it is on as well.
    func testAKeyGoesOnceTheRecorderSaysItIsOnAndKeysInARowAreNotEachReadFirst() async throws {
        let (world, driver, recorder) = try await Self.playing([Self.status: [Self.isOn], Self.key: [Self.taken]])
        let begun = world.begun.count

        expectEqual(await driver.press(.guide), .pressed)
        expectEqual(await driver.press(.down), .pressed)
        expectEqual(await driver.press(.confirm), .pressed)

        expectEqual(await recorder.actions, [Self.status, Self.key, Self.key, Self.key])
        expectEqual(await Self.keysSent(to: recorder), ["PROGRAM_LIST", "DOWN", "EXEC"])
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [], "a line went up for a key")
        XCTAssertNil(world.problem, "a key taken left the line an earlier failure left")

        let (_, every, readEachTime) = try await Self.playing([Self.status: [Self.isOn], Self.key: [Self.taken]],
                                                               knownFor: 0)
        expectEqual(await every.press(.guide), .pressed)
        expectEqual(await every.press(.down), .pressed)
        expectEqual(await readEachTime.actions, [Self.status, Self.key, Self.status, Self.key],
                    "with no window, a key went with no read of the power before it")

        let (_, played, playedTo) = try await Self.playing([
            "X_PlayControlTitle": [Stub.soap("X_PlayControlTitle")], Self.key: [Self.taken],
        ])
        expectEqual(await played.play(try await Self.titles().idle, "pause"), .done(saying: nil))
        expectEqual(await played.press(.stop), .pressed)
        expectEqual(await playedTo.actions, ["X_PlayControlTitle", Self.key], "a pause taken did not say it was on")
    }

    /// A recorder that says it is in standby is sent no key and is not switched on: the result says it is in
    /// standby, for the screen to ask. So too a key the recorder answers 880, after which it is not known to be
    /// on, and the next key is read for again.
    func testARecorderNotOnIsSentNoKeyAndNotSwitchedOn() async throws {
        let (world, driver, recorder) = try await Self.playing([
            Self.status: [Self.inStandby], Self.key: [Self.taken], Self.power: [Self.poweredOn],
        ])
        let begun = world.begun.count

        expectEqual(await driver.press(.home), .inStandby)

        expectEqual(await recorder.actions, [Self.status], "a key was sent, or the recorder switched on")
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [])

        let (_, refused, refusing) = try await Self.playing([
            Self.status: [Self.isOn], Self.key: [Stub.fault("880"), Self.taken],
        ])
        expectEqual(await refused.press(.home), .inStandby)
        expectEqual(await refused.press(.home), .pressed)
        expectEqual(await refusing.actions, [Self.status, Self.key, Self.status, Self.key],
                    "a recorder that answered 880 was taken to be on still")
    }

    /// The power key goes to a recorder that is on, which it switches off, and after it the recorder is not
    /// known to be on: the next key is read for. To one that is not on, by the read or by an 880 to the key, it
    /// switches the recorder on as a play does -- `X_PowerControl`, and the wait under the power's line -- sends no
    /// key, and says it was switched on; the offer to switch it on goes, and a key after it goes with no read.
    func testThePowerKeySwitchesARecorderThatIsOnOffAndOneThatIsNotOn() async throws {
        let (_, driver, recorder) = try await Self.playing([Self.status: [Self.isOn], Self.key: [Self.taken]])
        expectEqual(await driver.press(.home), .pressed)
        expectEqual(await driver.press(.power), .pressed)
        expectEqual(await driver.press(.home), .pressed)
        expectEqual(await recorder.actions, [Self.status, Self.key, Self.key, Self.status, Self.key],
                    "the recorder was taken to be on after its power key")
        expectEqual(await Self.keysSent(to: recorder), ["HOME", "POWER", "HOME"])

        let (world, off, offRecorder) = try await Self.playing([
            Self.status: [Self.inStandby, Self.inStandby, Self.isOn], Self.power: [Self.poweredOn],
            Self.key: [Self.taken],
        ])
        let link = try XCTUnwrap(off.link)
        link.facts.powerNeeded(true)
        let begun = world.begun.count
        expectEqual(await off.press(.power), .switchedOn)
        expectEqual(await offRecorder.actions, [Self.status, Self.power, Self.status, Self.status])
        let bodies = await offRecorder.bodies
        XCTAssertTrue(bodies[1].contains("<Operation>on</Operation>"), bodies[1])
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [Self.turningOn])
        XCTAssertEqual(world.updated, ["レコーダーの電源を入れています（0 秒）", "レコーダーの電源を入れています（0 秒）"])
        XCTAssertFalse(link.facts.needsPower, "the offer to switch the recorder on stayed")
        expectEqual(await off.press(.home), .pressed)
        expectEqual(await offRecorder.actions.dropFirst(4), [Self.key], "the recorder switched on was read again")

        let (_, refused, refusing) = try await Self.playing([
            Self.status: [Self.isOn], Self.key: [Stub.fault("880")], Self.power: [Self.poweredOn],
        ])
        expectEqual(await refused.press(.power), .switchedOn)
        expectEqual(await refusing.actions, [Self.status, Self.key, Self.power, Self.status])
    }

    /// Switched on and then pressed, as the screen asks once the reader has said yes: `X_PowerControl`, the wait
    /// under the power's line, and the key once the recorder says it is on. One that has not said so by the end
    /// of the wait is sent no key, and is in standby still; and the power key is not sent after the recorder has
    /// come on, which would switch it off again.
    func testSwitchedOnAndThenPressedTheKeyGoesOnlyOnceTheRecorderSaysItIsOn() async throws {
        let (world, driver, recorder) = try await Self.playing([
            Self.power: [Self.poweredOn], Self.status: [Self.inStandby, Self.isOn], Self.key: [Self.taken],
        ])
        let begun = world.begun.count
        expectEqual(await driver.switchOnAndPress(.home), .pressed)
        expectEqual(await recorder.actions, [Self.power, Self.status, Self.status, Self.key])
        expectEqual(await Self.keysSent(to: recorder), ["HOME"])
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [Self.turningOn])

        let (_, never, neverOn) = try await Self.playing([
            Self.power: [Self.poweredOn], Self.status: [Self.inStandby], Self.key: [Self.taken],
        ], limit: 0.05, interval: .milliseconds(5))
        expectEqual(await never.switchOnAndPress(.home), .inStandby)
        let actions = await neverOn.actions
        XCTAssertFalse(actions.contains(Self.key), "a key went to a recorder that never said it was on")
        XCTAssertEqual(actions.filter { $0 == Self.power }.count, 1)

        let (_, powered, poweredRecorder) = try await Self.playing([
            Self.power: [Self.poweredOn], Self.status: [Self.isOn], Self.key: [Self.taken],
        ])
        expectEqual(await powered.switchOnAndPress(.power), .switchedOn)
        expectEqual(await poweredRecorder.actions, [Self.power, Self.status], "the power key was sent after it came on")
    }

    /// The power key pressed wanting the recorder on, or in standby, by what the screen showed: the power is read
    /// first, within the window too, and a recorder that is as wanted already is sent nothing. Wanted on and on, it
    /// says it is on, and the next key goes by the window that read opened; wanted on and in standby, it is switched
    /// on as with nothing wanted. Wanted in standby and on, it is sent the power key; wanted in standby and in
    /// standby, nothing, and no line goes up; and wanted in standby, an 880 to the power key says it is in standby,
    /// and it is not switched on.
    func testThePowerKeyWantingThePowerSendsNothingToARecorderThatIsAsWanted() async throws {
        let (_, on, onRecorder) = try await Self.playing([
            Self.status: [Self.isOn], Self.key: [Self.taken], Self.power: [Self.poweredOn],
        ])
        expectEqual(await on.press(.home), .pressed)
        expectEqual(await on.press(.power, wanting: .on), .switchedOn)
        expectEqual(await on.press(.home), .pressed)
        expectEqual(await onRecorder.actions, [Self.status, Self.key, Self.status, Self.key],
                    "the power key went to a recorder on already, or was not read for within the window")
        expectEqual(await Self.keysSent(to: onRecorder), ["HOME", "HOME"])

        let (_, off, offRecorder) = try await Self.playing([
            Self.status: [Self.inStandby, Self.isOn], Self.power: [Self.poweredOn], Self.key: [Self.taken],
        ])
        expectEqual(await off.press(.power, wanting: .on), .switchedOn)
        expectEqual(await offRecorder.actions, [Self.status, Self.power, Self.status])
        expectEqual(await Self.keysSent(to: offRecorder), [], "the power key was sent to a recorder in standby")

        let (_, toStandby, toStandbyRecorder) = try await Self.playing([
            Self.status: [Self.isOn], Self.key: [Self.taken],
        ])
        expectEqual(await toStandby.press(.home), .pressed)
        expectEqual(await toStandby.press(.power, wanting: .standby), .pressed)
        expectEqual(await toStandbyRecorder.actions, [Self.status, Self.key, Self.status, Self.key],
                    "the power key was not read for within the window")
        expectEqual(await Self.keysSent(to: toStandbyRecorder), ["HOME", "POWER"])

        let (world, asleep, asleepRecorder) = try await Self.playing([
            Self.status: [Self.inStandby], Self.key: [Self.taken], Self.power: [Self.poweredOn],
        ])
        let begun = world.begun.count
        expectEqual(await asleep.press(.power, wanting: .standby), .inStandby)
        expectEqual(await asleepRecorder.actions, [Self.status],
                    "a recorder in standby already was sent the power key, or switched on")
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [], "a line went up for a recorder in standby already")

        let (_, refused, refusing) = try await Self.playing([
            Self.status: [Self.isOn], Self.key: [Stub.fault("880")], Self.power: [Self.poweredOn],
        ])
        expectEqual(await refused.press(.power, wanting: .standby), .inStandby)
        expectEqual(await refusing.actions, [Self.status, Self.key],
                    "a recorder that answered the power key as one in standby was switched on")
    }

    /// A recorder switched on by its power key that has not said it is on by the end of the wait is in standby
    /// still, and says so, whether the power was wanted on or nothing was wanted: it was not switched on. So too
    /// after a yes for the power key.
    func testARecorderItsPowerKeySwitchedOnThatHasNotComeOnIsInStandbyStill() async throws {
        for wanting in [DevicePower.on, nil] {
            let (_, never, neverOn) = try await Self.playing([
                Self.status: [Self.inStandby], Self.power: [Self.poweredOn], Self.key: [Self.taken],
            ], limit: 0.05, interval: .milliseconds(5))
            expectEqual(await never.press(.power, wanting: wanting), .inStandby,
                        "wanting \(String(describing: wanting))")
            let actions = await neverOn.actions
            XCTAssertEqual(actions.first, Self.status)
            XCTAssertEqual(actions.filter { $0 == Self.power }.count, 1)
            XCTAssertFalse(actions.contains(Self.key), "a key went to a recorder that never said it was on")
        }

        let (_, asked, askedRecorder) = try await Self.playing([
            Self.status: [Self.inStandby], Self.power: [Self.poweredOn], Self.key: [Self.taken],
        ], limit: 0.05, interval: .milliseconds(5))
        expectEqual(await asked.switchOnAndPress(.power), .inStandby)
        expectFalse(await askedRecorder.actions.contains(Self.key))
    }

    /// Another recorder heard on the client the switching on goes by while the recorder has not come on yet, as a
    /// waking's attach hears one: while the power is out, and while the first look at the power state is out and
    /// then answered that the recorder is in network standby still; switched on after a yes, and by the power key
    /// wanting it on. The wait for the power ends there, at the let-go, rather than asking whatever answers at the
    /// address now whether it has come on for as long as the wait is given (a second here, which it would use up
    /// asking) and then saying that the recorder is in standby still: nothing more is sent, no key goes, the
    /// press says that another recorder answered, and the line is left alone.
    func testSwitchingOnStopsWaitingForThePowerOnceAnotherIsHeardOnItsOwnClient() async throws {
        let newcomer = try XCTUnwrap(Discovery.parseDescription(try Vectors.descriptionXML(udn: Self.anotherUDN),
                                                                host: Stub.host, location: "", via: "test"))
        let afterAYes: @MainActor (RecorderDriver) async -> Pressed = { await $0.switchOnAndPress(.home) }
        let wantingOn: @MainActor (RecorderDriver) async -> Pressed = { await $0.press(.power, wanting: .on) }
        let cases = [("after a yes", afterAYes, Self.power, [Self.power]),
                     ("after a yes", afterAYes, Self.status, [Self.power, Self.status]),
                     ("wanting it on", wantingOn, Self.power, [Self.status, Self.power])]
        for (how, press, held, asked) in cases {
            let what = "\(how), held at \(held)"
            let (world, driver, first) = try await Self.playing([
                Self.power: [Self.poweredOn], Self.status: [Self.inStandby], Self.key: [Self.taken],
            ], limit: 1)
            let link = try XCTUnwrap(driver.link)
            addTeardownBlock { await first.letGo() }
            await first.holdTheNext(held)
            let pressing = Task { await press(driver) }
            try await first.whenHeld()
            let inHand = try XCTUnwrap(link.client as? RecorderClient)
            XCTAssertEqual(link.session.described(newcomer, heardBy: inHand), .another, what)
            XCTAssertTrue(link.client === inHand && driver.canBeAsked,
                          "\(what): set up wrong: the client in hand was meant to stay, and to be written to")
            world.problem = Self.left
            await first.letGo()
            let came = await pressing.value

            XCTAssertEqual(came, .notDone(RecorderDriver.anotherAnswered), what)
            expectEqual(await first.actions, asked, "\(what): the wait for the power went on on the client in hand")
            XCTAssertEqual(world.problem, Self.left, "\(what): the press wrote on the newcomer's line")
        }
    }

    /// Turned away at the door -- no link, a recorder known to be away -- nothing is sent, no line goes up, the
    /// line an earlier failure left stays, and the result says that the app is not connected. Silence on the read
    /// of the power is a read's, nothing having been sent; silence on the key may be a key that arrived, said in
    /// the playback's sentence; and a refusal is said in the recorder's words. Each loses the recorder, or not,
    /// as the link says it.
    func testWhatAKeyTurnedAwayOrUnansweredComesTo() async throws {
        let alone = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        expectEqual(await alone.press(.home), .notDone(RecorderDriver.notConnected))
        expectEqual(await alone.switchOnAndPress(.home), .notDone(RecorderDriver.notConnected))

        let (world, driver, link) = try Self.linked()
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        link.lost()
        world.events = []
        world.problem = Self.left
        let begun = world.begun.count
        expectEqual(await driver.press(.home), .notDone(RecorderDriver.notConnected))
        expectEqual(await driver.switchOnAndPress(.home), .notDone(RecorderDriver.notConnected))
        XCTAssertEqual(world.events, [], "something was asked, sent or told of a recorder known to be away")
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [])
        XCTAssertEqual(world.problem, Self.left)

        let (readWorld, unread, _) = try await Self.playing([Self.key: [Self.taken]], silentTo: [Self.status])
        expectEqual(await unread.press(.home), .notDone(unread.noAnswerLine))
        XCTAssertEqual(readWorld.problem, unread.noAnswerLine)
        XCTAssertTrue(unread.link?.session.unreachable == true, "silence on the read did not lose the recorder")

        let (keyWorld, unanswered, unansweredRecorder) = try await Self.playing([Self.status: [Self.isOn]],
                                                                                silentTo: [Self.key])
        expectEqual(await unanswered.press(.home), .notDone(RecorderDriver.instructionMayHaveArrived))
        XCTAssertEqual(keyWorld.problem, RecorderDriver.instructionMayHaveArrived)
        XCTAssertTrue(unanswered.link?.session.unreachable == true, "silence on a key did not lose the recorder")
        expectEqual(await unansweredRecorder.actions, [Self.status, Self.key], "a key met by silence was sent again")

        let refusal = RecorderError.soap(action: Self.key, status: 500, code: "803", body: "")
        let (refusedWorld, refused, _) = try await Self.playing([Self.status: [Self.isOn],
                                                                 Self.key: [Stub.fault("803")]])
        expectEqual(await refused.press(.home), .notDone(refusal.explanation))
        XCTAssertEqual(refusedWorld.problem, refusal.explanation)
        XCTAssertFalse(refused.link?.session.unreachable == true, "a refusal lost the recorder")
    }

    // MARK: the power, read quietly

    /// The power read for a screen, by what `X_GetPlayStatus` says: on for `PowerOn`, standby for anything else it
    /// says; nil for a refusal and for an answer that says nothing of the power. One request each, the recorder not
    /// made sure of first, no line put up, and the line an earlier failure left kept as it was.
    func testThePowerIsReadQuietly() async throws {
        let unsaid = Stub.soap(Self.status, result: "<status><playstatus>Stopped</playstatus></status>")
        let (world, driver, recorder) = try await Self.playing([
            Self.status: [Self.isOn, Self.inStandby, Stub.fault("501"), unsaid],
        ])
        let begun = world.begun.count

        expectEqual(await driver.power(), .on)
        expectEqual(await driver.power(), .standby)
        expectEqual(await driver.power(), nil, "a refusal was taken for an answer")
        expectEqual(await driver.power(), nil, "an answer with no power in it was taken for one")

        expectEqual(await recorder.actions, Array(repeating: Self.status, count: 4))
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [], "a line went up for a quiet read")
        XCTAssertEqual(world.problem, Self.left, "a quiet read wrote the line, or cleared it")
        XCTAssertFalse(driver.link?.session.unreachable == true, "a refusal lost the recorder")
    }

    /// Silence on the quiet read is nil and nothing more: the recorder is not lost, nothing is said, and a key
    /// pressed after it is read for as ever.
    func testSilenceOnTheQuietReadLosesNobodyAndSaysNothing() async throws {
        let (world, driver, recorder) = try await Self.playing([Self.key: [Self.taken]], silentTo: [Self.status])
        let begun = world.begun.count

        expectEqual(await driver.power(), nil)

        XCTAssertEqual(world.problem, Self.left, "silence on a quiet read was said")
        XCTAssertFalse(driver.link?.session.unreachable == true, "silence on a quiet read lost the recorder")
        XCTAssertTrue(driver.link?.session.connected == true)
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [])
        expectEqual(await recorder.actions, [Self.status], "the quiet read was sent again, or a check made first")
    }

    /// Nothing is read where nothing may be sent: with no link; a recorder known to be away; a reconnect's client
    /// that has not heard which recorder answers it; a check that heard something else in its place. Nil, and
    /// nothing sent or said. Nor is an answer kept that came once the recorder it was asked of had been let go of.
    func testThePowerIsNotReadWhereNothingMayBeSentNorKeptAcrossALetGo() async throws {
        let alone = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        expectEqual(await alone.power(), nil)

        let (world, driver, recorder) = try await Self.playing([Self.status: [Self.isOn]])
        let link = try XCTUnwrap(driver.link)
        await recorder.beBusyWhenAskedWhoItIs()
        _ = await link.ensureUp(evenIfRecent: true)
        XCTAssertTrue(link.checksAgain, "the check was meant to hear something else than the recorder")
        await recorder.forget()
        world.problem = Self.left
        expectEqual(await driver.power(), nil, "read after a check that heard something else")
        await link.connect()
        XCTAssertFalse(link.clientIsAttached, "the reconnect's client was meant not to have heard who answers")
        await recorder.forget()
        world.problem = Self.left
        expectEqual(await driver.power(), nil, "read on a client that has not heard which recorder answers")
        link.lost()
        expectEqual(await driver.power(), nil, "read of a recorder known to be away")
        expectEqual(await recorder.actions, [], "something was sent where nothing may be")
        XCTAssertEqual(world.problem, Self.left)

        let (_, letGo, heldRecorder) = try await Self.playing([Self.status: [Self.isOn], Self.key: [Self.taken]])
        let letGoLink = try XCTUnwrap(letGo.link)
        await heldRecorder.holdTheNext(Self.status)
        let read = Task { await letGo.power() }
        try await heldRecorder.whenHeld()
        letGoLink.forgetTheDevice()
        await heldRecorder.letGo()
        expectEqual(await read.value, nil, "an answer across a let-go was kept")
    }

    /// What the quiet read says is what a key pressed after it goes by: on, the key goes with no read of its own
    /// first; in standby, the window ends, and the next key is read for, and not sent.
    func testTheQuietReadStartsAndEndsTheWindowAKeyGoesBy() async throws {
        let (_, driver, recorder) = try await Self.playing([
            Self.status: [Self.isOn, Self.inStandby], Self.key: [Self.taken],
        ])

        expectEqual(await driver.power(), .on)
        expectEqual(await driver.press(.home), .pressed)
        expectEqual(await recorder.actions, [Self.status, Self.key], "a key after a read that said on read again")

        expectEqual(await driver.power(), .standby)
        expectEqual(await driver.press(.home), .inStandby)
        expectEqual(await recorder.actions, [Self.status, Self.key, Self.status, Self.status],
                    "a key after a read that said standby went by the window")
    }

    private static let watching = "X_GetWatchingChInfo"
    /// The line while the way is taken, and what is said when it is given up on.
    private static let opening = "録画リストを開いています…"
    private static let notOpened = "録画リストを開けませんでした。レコーダーの画面を確かめてください。"
    /// The pause before each read of what the recorder shows, and between two keys.
    private static let look = Duration.milliseconds(250), gap = Duration.milliseconds(200)

    /// What `X_GetWatchingChInfo` answers of a recorder showing `count` stations of the broadcast: 1 on a broadcast,
    /// 0 on anything else.
    private static func showing(_ count: Int) -> HTTPResponse {
        Stub.soap(watching, result: "", extra: "<NumberReturned>\(count)</NumberReturned>")
    }

    /// A recorder that is on and takes every key, saying what it shows read by read as `counts` says, the last
    /// again once they run out.
    private static func showing(_ counts: [Int], product: String? = nil) async throws
        -> (LinkWorld, RecorderDriver, PlayingRecorder) {
        try await playing([status: [isOn], watching: counts.map { showing($0) }, key: [taken]], product: product,
                          looksPassAtOnce: true)
    }

    /// From a broadcast: HOME, the reads until the count has gone to 0, a moment, DOWN, a moment, EXEC; under the
    /// way's line, and nothing said once it is open. A home that opens a moment after HOME is read for until it has.
    func testFromABroadcastTheWayIsHomeAndOnceTheHomeHasOpenedDownAndExec() async throws {
        let (world, driver, recorder) = try await Self.showing([1, 0])
        let begun = world.begun.count

        expectEqual(await driver.openTheRecordings(), .pressed)

        expectEqual(await recorder.actions, [Self.status, Self.watching, Self.key, Self.watching, Self.key, Self.key])
        expectEqual(await Self.keysSent(to: recorder), ["HOME", "DOWN", "EXEC"])
        XCTAssertEqual(world.pausesBetweenLooks, [Self.look, Self.gap, Self.gap])
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [Self.opening])
        XCTAssertNil(world.problem, "the way taken left the line an earlier failure left")

        let (_, slow, slowRecorder) = try await Self.showing([1, 1, 1, 0])
        expectEqual(await slow.openTheRecordings(), .pressed)
        expectEqual(await Self.keysSent(to: slowRecorder), ["HOME", "DOWN", "EXEC"])
        expectEqual(await slowRecorder.actions.filter { $0 == Self.watching }.count, 4)
        expectEqual(await slowRecorder.actions.dropFirst(2).prefix(4),
                    [Self.key, Self.watching, Self.watching, Self.watching], "DOWN went before the home had opened")
    }

    /// From a screen off the broadcast: HOME until the count says the broadcast is back, and the way from there. The
    /// home screen goes back to the broadcast at one HOME; the recordings list and a recording played go to the home
    /// screen at the first, which the reads wait five looks on, and to the broadcast at the second.
    func testFromAScreenOffTheBroadcastHomeBringsTheBroadcastBackFirst() async throws {
        let (_, fromHome, home) = try await Self.showing([0, 1, 0])
        expectEqual(await fromHome.openTheRecordings(), .pressed)
        expectEqual(await Self.keysSent(to: home), ["HOME", "HOME", "DOWN", "EXEC"])

        let (world, fromTheList, list) = try await Self.showing([0, 0, 0, 0, 0, 0, 1, 0])
        expectEqual(await fromTheList.openTheRecordings(), .pressed)
        expectEqual(await Self.keysSent(to: list), ["HOME", "HOME", "HOME", "DOWN", "EXEC"])
        expectEqual(await list.actions.filter { $0 == Self.watching }.count, 8)
        XCTAssertEqual(world.pausesBetweenLooks, Array(repeating: Self.look, count: 7) + [Self.gap, Self.gap])
    }

    /// A home that never opens -- the count never 0 after HOME -- is given up on, with no DOWN and no EXEC, once it
    /// has been read eight times; a broadcast that never comes back -- the count never 1 -- after two HOMEs, read
    /// five times after each; and a count that is neither 1 nor 0 at the start, with nothing sent. Each is said.
    func testAScreenThatNeverSaysWhatIsWantedIsGivenUpOnWithNothingMoreSent() async throws {
        let (world, neverOpens, opensNot) = try await Self.showing([1])
        expectEqual(await neverOpens.openTheRecordings(), .notDone(Self.notOpened))
        expectEqual(await Self.keysSent(to: opensNot), ["HOME"])
        expectEqual(await opensNot.actions.filter { $0 == Self.watching }.count, 1 + 8)
        XCTAssertNil(world.problem, "the line kept what went wrong before, though the recorder answered everything")

        let (_, neverBack, backNot) = try await Self.showing([0])
        expectEqual(await neverBack.openTheRecordings(), .notDone(Self.notOpened))
        expectEqual(await Self.keysSent(to: backNot), ["HOME", "HOME"])
        expectEqual(await backNot.actions.filter { $0 == Self.watching }.count, 1 + 5 + 5)

        for unclear in [Stub.soap(Self.watching, result: ""), Self.showing(2)] {
            let (_, driver, recorder) = try await Self.playing([
                Self.status: [Self.isOn], Self.watching: [unclear], Self.key: [Self.taken],
            ], looksPassAtOnce: true)
            expectEqual(await driver.openTheRecordings(), .notDone(Self.notOpened))
            expectEqual(await Self.keysSent(to: recorder), [], "a key went on a count that was not understood")
        }
    }

    /// A key met by silence part of the way ends it, as a key's silence does: said in the sentence of something sent,
    /// and nothing sent after it or again. So does a read met by silence once a key has gone; one before any key is
    /// a read's, and nothing is sent.
    func testSilencePartOfTheWayEndsItWithNothingSentAfterOrAgain() async throws {
        let (world, driver, recorder) = try await Self.showing([1, 0])
        await recorder.sayNothing(to: Self.key, afterAnswering: 1)
        expectEqual(await driver.openTheRecordings(), .notDone(RecorderDriver.instructionMayHaveArrived))
        expectEqual(await Self.keysSent(to: recorder), ["HOME", "DOWN"], "EXEC went after silence, or DOWN again")
        XCTAssertEqual(world.problem, RecorderDriver.instructionMayHaveArrived)
        XCTAssertTrue(driver.link?.session.unreachable == true)

        let (_, readNot, readSilent) = try await Self.showing([1, 0])
        await readSilent.sayNothing(to: Self.watching, afterAnswering: 1)
        expectEqual(await readNot.openTheRecordings(), .notDone(RecorderDriver.instructionMayHaveArrived))
        expectEqual(await Self.keysSent(to: readSilent), ["HOME"])
        expectEqual(await readSilent.actions.filter { $0 == Self.watching }.count, 2,
                    "a read met by silence went again")

        let (_, firstNot, firstSilent) = try await Self.showing([1])
        await firstSilent.sayNothing(to: Self.watching)
        let first = await firstNot.openTheRecordings()
        XCTAssertNotEqual(first, .pressed)
        XCTAssertNotEqual(first, .notDone(RecorderDriver.instructionMayHaveArrived),
                          "silence before a key said a key's")
        expectEqual(await Self.keysSent(to: firstSilent), [])
    }

    /// A recorder that is not on is sent no key and not switched on: in standby, for the screen to ask. So too one
    /// that answers the first HOME 880. Switched on once the reader has said yes, the way runs from its first read,
    /// under the power's line and then its own; one that does not come on is sent no key and read nothing.
    func testARecorderNotOnIsSentNoKeyAndSwitchedOnTheWayRunsFromItsFirstRead() async throws {
        let (_, driver, recorder) = try await Self.playing([
            Self.status: [Self.inStandby], Self.watching: [Self.showing(1)], Self.key: [Self.taken],
            Self.power: [Self.poweredOn],
        ], looksPassAtOnce: true)
        expectEqual(await driver.openTheRecordings(), .inStandby)
        expectEqual(await recorder.actions, [Self.status], "something more was asked of a recorder in standby")

        let (_, refused, refusing) = try await Self.playing([
            Self.status: [Self.isOn], Self.watching: [Self.showing(1)], Self.key: [Stub.fault("880")],
        ], looksPassAtOnce: true)
        expectEqual(await refused.openTheRecordings(), .inStandby)
        expectEqual(await Self.keysSent(to: refusing), ["HOME"])

        let (world, off, offRecorder) = try await Self.playing([
            Self.power: [Self.poweredOn], Self.status: [Self.inStandby, Self.isOn],
            Self.watching: [Self.showing(1), Self.showing(0)], Self.key: [Self.taken],
        ], looksPassAtOnce: true)
        let begun = world.begun.count
        expectEqual(await off.switchOnAndOpenTheRecordings(), .pressed)
        expectEqual(await offRecorder.actions, [Self.power, Self.status, Self.status, Self.watching, Self.key,
                                                Self.watching, Self.key, Self.key])
        expectEqual(await Self.keysSent(to: offRecorder), ["HOME", "DOWN", "EXEC"])
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [Self.turningOn, Self.opening])

        let (_, never, neverOn) = try await Self.playing([
            Self.power: [Self.poweredOn], Self.status: [Self.inStandby], Self.watching: [Self.showing(1)],
            Self.key: [Self.taken],
        ], limit: 0.05, interval: .milliseconds(5), looksPassAtOnce: true)
        expectEqual(await never.switchOnAndOpenTheRecordings(), .inStandby)
        let actions = await neverOn.actions
        XCTAssertFalse(actions.contains(Self.key) || actions.contains(Self.watching),
                       "a recorder that never said it was on was read or sent a key")
    }

    /// A recorder the driver has just switched on is left alone before the way reads or sends anything: for its
    /// first seconds on it takes a key and does nothing with it, and what it says it shows is not to be gone by.
    /// The switching on waits out the time, a second at a time, and only then is what the recorder shows read; the
    /// way after it does not wait again. So too a way begun a moment after the recording's sheet switched the
    /// recorder on, which waits for nothing itself: the way waits, before its first read.
    func testARecorderJustSwitchedOnIsLeftAloneBeforeTheWayBegins() async throws {
        let (world, driver, recorder) = try await Self.playing([
            Self.power: [Self.poweredOn], Self.status: [Self.inStandby, Self.isOn],
            Self.watching: [1, 0].map { Self.showing($0) }, Self.key: [Self.taken],
        ], settlesOnceOn: 8, looksPassAtOnce: true)
        expectEqual(await driver.switchOnAndOpenTheRecordings(), .pressed)
        expectEqual(await Self.keysSent(to: recorder), ["HOME", "DOWN", "EXEC"])
        Self.expectSettled(Array(world.pausesBetweenLooks.dropLast(3)), for: 8)
        XCTAssertEqual(Array(world.pausesBetweenLooks.suffix(3)), [Self.look, Self.gap, Self.gap])
        expectEqual(await recorder.actions.filter { $0 == Self.watching }.count, 2)

        let paused = world.pausesBetweenLooks.count
        expectEqual(await driver.openTheRecordings(), .notDone(Self.notOpened))
        XCTAssertFalse(world.pausesBetweenLooks.dropFirst(paused).contains { $0 > Self.look },
                       "the way after one that had left the recorder alone left it alone again")

        let (again, fromTheSheet, switched) = try await Self.playing([
            Self.power: [Self.poweredOn], Self.status: [Self.isOn],
            Self.watching: [1, 0].map { Self.showing($0) }, Self.key: [Self.taken],
        ], settlesOnceOn: 8, looksPassAtOnce: true)
        expectEqual(await fromTheSheet.powerOn(), .done(saying: nil))
        XCTAssertEqual(again.pausesBetweenLooks, [], "the sheet's switching on waited for the recorder")
        expectEqual(await fromTheSheet.openTheRecordings(), .pressed)
        Self.expectSettled(Array(again.pausesBetweenLooks.dropLast(3)), for: 8)
        let firstCount = await switched.actions.firstIndex(of: Self.watching)
        expectEqual(await switched.actions.prefix(try XCTUnwrap(firstCount)).filter { $0 == Self.key }.count, 0)
        expectEqual(await Self.keysSent(to: switched), ["HOME", "DOWN", "EXEC"])
    }

    /// A key waits as the way does. The one that follows the reader's yes goes once the recorder switched on has
    /// been left alone, the power's line counting on meanwhile, and the key after it goes at once. The power key
    /// that switches the recorder on answers only once that time is over, so that a key pressed next goes at once.
    /// A key pressed a moment after the recording's sheet switched the recorder on waits for what is left. And
    /// with no time to leave it alone for, a key follows the switching on at once, as it did.
    func testAKeyWaitsForARecorderJustSwitchedOnToSettle() async throws {
        let answers = [Self.power: [Self.poweredOn], Self.status: [Self.inStandby, Self.isOn],
                       Self.key: [Self.taken]]
        let (world, driver, recorder) = try await Self.playing(answers, settlesOnceOn: 8, looksPassAtOnce: true)
        expectEqual(await driver.switchOnAndPress(.home), .pressed)
        expectEqual(await Self.keysSent(to: recorder), ["HOME"])
        Self.expectSettled(world.pausesBetweenLooks, for: 8)
        let lastStatus = await recorder.actions.lastIndex(of: Self.status)
        let key = await recorder.actions.firstIndex(of: Self.key)
        XCTAssertLessThan(try XCTUnwrap(lastStatus), try XCTUnwrap(key))

        let paused = world.pausesBetweenLooks.count
        expectEqual(await driver.press(.guide), .pressed)
        XCTAssertEqual(world.pausesBetweenLooks.count, paused, "a key waited for a recorder that had settled")
        expectEqual(await Self.keysSent(to: recorder), ["HOME", "PROGRAM_LIST"])

        let (again, byItsKey, switched) = try await Self.playing(answers, settlesOnceOn: 8, looksPassAtOnce: true)
        expectEqual(await byItsKey.press(.power), .switchedOn)
        Self.expectSettled(again.pausesBetweenLooks, for: 8)
        expectEqual(await byItsKey.press(.home), .pressed)
        XCTAssertEqual(again.pausesBetweenLooks.count, 8, "a key waited for a recorder its power key had waited for")
        expectEqual(await Self.keysSent(to: switched), ["HOME"])

        let (sheets, fromTheSheet, told) = try await Self.playing([
            Self.power: [Self.poweredOn], Self.status: [Self.isOn], Self.key: [Self.taken],
        ], settlesOnceOn: 8, looksPassAtOnce: true)
        expectEqual(await fromTheSheet.powerOn(), .done(saying: nil))
        XCTAssertEqual(sheets.pausesBetweenLooks, [])
        expectEqual(await fromTheSheet.press(.home), .pressed)
        Self.expectSettled(sheets.pausesBetweenLooks, for: 8)
        expectEqual(await Self.keysSent(to: told), ["HOME"])

        let (atOnce, noWait, taken) = try await Self.playing(answers, looksPassAtOnce: true)
        expectEqual(await noWait.switchOnAndPress(.home), .pressed)
        XCTAssertEqual(atOnce.pausesBetweenLooks, [])
        expectEqual(await Self.keysSent(to: taken), ["HOME"])
        // The power's line was written once more for each second the recorder was left alone, and is the power's.
        XCTAssertEqual(world.updated.count, atOnce.updated.count + 8)
        XCTAssertEqual(Set(world.updated), [RecorderDriver.poweringOnLine(0)])
    }

    /// The pauses a recorder left alone for `seconds` was waited through: one a second, the last what was left of
    /// the time, which had begun a moment before.
    private static func expectSettled(_ pauses: [Duration], for seconds: Int, file: StaticString = #filePath,
                                      line: UInt = #line) {
        let whole: Duration = pauses.reduce(.zero, +)
        XCTAssertEqual(pauses.count, seconds, file: file, line: line)
        XCTAssertFalse(pauses.contains { $0 > .seconds(1) }, "\(pauses)", file: file, line: line)
        XCTAssertTrue(whole > .seconds(seconds - 1) && whole <= .seconds(seconds) + .milliseconds(seconds),
                      "left alone for \(whole)", file: file, line: line)
    }

    /// Turned away at the door as a key is, nothing sent and no line put up: with no link, the result says that the
    /// app is not connected; so too a recorder whose home the way fits once silence has lost it, which a screen may
    /// still offer the way for by what it said before -- as a key is, and not as a way given up on. And a recorder
    /// whose home the way does not fit -- by what it said it is -- is sent nothing either, the way given up on.
    func testTheWayIsTurnedAwayAtTheDoorAndForARecorderItDoesNotFit() async throws {
        let alone = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        expectEqual(await alone.openTheRecordings(), .notDone(RecorderDriver.notConnected))
        expectEqual(await alone.switchOnAndOpenTheRecordings(), .notDone(RecorderDriver.notConnected))

        let (lostWorld, lost, lostRecorder) = try await Self.showing([1, 0])
        let link = try XCTUnwrap(lost.link)
        link.lost()
        XCTAssertNil(link.session.info, "set up wrong: the recorder is described still")
        let asked = await lostRecorder.actions.count, lostBegun = lostWorld.begun.count
        expectEqual(await lost.openTheRecordings(), .notDone(RecorderDriver.notConnected))
        expectEqual(await lost.switchOnAndOpenTheRecordings(), .notDone(RecorderDriver.notConnected))
        expectEqual(await lost.press(.home), .notDone(RecorderDriver.notConnected), "set up wrong: a key said else")
        expectEqual(await lostRecorder.actions.count, asked, "something was sent to a recorder lost to silence")
        XCTAssertEqual(lostWorld.begun.count, lostBegun)

        let (world, older, olderRecorder) = try await Self.showing([1, 0], product: "BDZ-EW1200")
        let begun = world.begun.count
        expectEqual(await older.openTheRecordings(), .notDone(Self.notOpened))
        expectEqual(await older.switchOnAndOpenTheRecordings(), .notDone(Self.notOpened))
        expectEqual(await olderRecorder.actions, [], "something was sent to a recorder the way does not fit")
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [])
        XCTAssertEqual(world.problem, Self.left)
    }

    /// The way is taken where the recorder's home has the two rows of the 2016 models on, which are the BDZ-Z and
    /// BDZ-F ones, by what the recorder says it is; not for the earlier ones, another maker's, or a recorder that
    /// has said nothing.
    func testTheWayFitsTheRecordersWhoseHomeHasTwoRows() {
        for product in ["BDZ-FBT4100", "BDZ-ZW1900", "BDZ-ZT2000", "BDZ-FW1000", "bdz-fbt4200"] {
            XCTAssertTrue(RecorderDriver.opensTheRecordingsFromItsHome(product), product)
        }
        for product in ["BDZ-EW1200", "BDZ-ET2200", "BDZ-AT970T", "Sony-BDZ", "", "DMR-4X1000", "BDZ-"] {
            XCTAssertFalse(RecorderDriver.opensTheRecordingsFromItsHome(product), product)
        }
        XCTAssertFalse(RecorderDriver.opensTheRecordingsFromItsHome(nil))
    }

    /// The way runs on the demo's recorder, which moves as the real one was seen to, from wherever it starts -- a
    /// broadcast, the home screen, the recordings list, a recording played -- to the recordings list. The recording
    /// played is stopped on the way.
    func testTheWayRunsOnTheDemosRecorderFromWhereverItStarts() async throws {
        let starts: [(String, [RecorderRemoteKey], Bool)] = [
            ("a broadcast", [], false), ("the home screen", [.home], false),
            ("the recordings list", [.home, .down, .confirm], false), ("a recording played", [], true),
        ]
        for (start, keys, plays) in starts {
            let demo = DemoRecorder()
            let world = LinkWorld()
            world.looksPassAtOnce = true
            world.devices[Stub.host] = DemoAsTheVectors(demo, description: try Vectors.descriptionXML(
                udn: DeviceLinkTests.udn))
            let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
            let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                                  environment: world.environment)
            link.owner = world
            await link.connect()
            XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
            Self.links.append(link)
            let remote = RecorderClient(host: Stub.host, transport: demo)
            for key in keys { try await remote.sendKey(key) }
            if plays { try await remote.playControl(titleID: "0x0000000000008001", operation: "play") }

            expectEqual(await driver.openTheRecordings(), .pressed, start)
            expectEqual(await demo.screen, .recordings, start)
            expectEqual(try await remote.playStatus()["playstatus"], "Stopped", start)
        }
    }

    /// Its words, byte for byte.
    func testTheWaysWords() {
        XCTAssertEqual([RecorderDriver.openingTheRecordingsLine, RecorderDriver.recordingsNotOpened],
                       [Self.opening, Self.notOpened])
    }
}

/// The demo's recorder saying it is the vectors' one, a BDZ-FBT4100, whose home the way to the recordings fits; the
/// demo's own says only what make it is, which the way is not taken for.
private struct DemoAsTheVectors: HTTPTransport {
    let demo: DemoRecorder
    let description: String

    init(_ demo: DemoRecorder, description: String) {
        self.demo = demo
        self.description = description
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        guard request.url.lastPathComponent == "description.xml" else { return try await demo.send(request) }
        return HTTPResponse(statusCode: 200, body: Data(description.utf8))
    }
}
