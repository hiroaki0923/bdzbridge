import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// What the recorder's driver turns away at the doors of a recording's and a keyword condition's writes, on a
/// link of its own in a world that puts down what it was asked (`LinkWorld`). The steps of a single write past the
/// doors are held by the app's tests, which ask them through the screens' entries; here, what needs no screen: that
/// each door sends nothing, puts up no line and leaves the line an earlier failure left, and says why in its result,
/// by the rule the reservations' doors keep (`Reserved`); playing; and where the free space is read. The
/// recordings and the condition are read through a client of their own from what a recorder answers, as the app
/// has them. The requests of a run are in `RecorderRunDriverTests`, the guide's refresh in
/// `RecorderGuideDriverTests`, the remote in `RecorderRemoteTests`.
@MainActor
final class RecorderRecordingsTests: RecorderDriverBench {
    /// Which recordings can be deleted, in the letters the screens show: one still being recorded is not, by its
    /// own flag and protected or not, and then one protected is not; any other is.
    func testWhichRecordingsCanBeDeleted() async throws {
        let recording = "録画中のため削除できません。番組が終わるまでお待ちください。"
        let protected = "保護されているため削除できません。先に保護を解除してください。"
        XCTAssertEqual(RecorderDriver.protectedCannotBeDeleted, protected)
        let titles = try await Self.titles()

        XCTAssertNil(RecorderDriver.whyNot(deleting: titles.idle, usb: nil))
        XCTAssertEqual(RecorderDriver.whyNot(deleting: titles.protected, usb: nil), protected)
        XCTAssertEqual(RecorderDriver.whyNot(deleting: titles.recording, usb: nil), recording)
        XCTAssertEqual(RecorderDriver.whyNot(deleting: titles.protectedAndRecording, usb: nil), recording)
    }

    /// With no link, with a link that holds no recorder's client, and with the recorder known to be away, each
    /// write is turned away at its door: nothing is asked, no line goes up, the line an earlier failure left
    /// stays, and the result says that the app is not connected. The protect and the delete hand back that the
    /// recordings need not be read again, nothing having been sent; and a play turned away leaves the offer to
    /// turn the recorder on where it was.
    func testEachWriteTurnedAwayAtItsDoorSendsNothingAndSaysWhy() async throws {
        let titles = try await Self.titles()
        let rule = try await Self.rule()
        let request = RecorderRuleRequest(keywords: ["サンプル"], qualityCode: 220)

        let alone = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let unlinked = await Self.writes(through: alone, titles.idle, rule, request)
        XCTAssertEqual(unlinked.altered, Array(repeating: .notDone(RecorderDriver.notConnected), count: 6))
        XCTAssertEqual(unlinked.readAgain, [false, false])

        let (world, driver, link) = try Self.linked()
        let unasked = await Self.writes(through: driver, titles.idle, rule, request)
        XCTAssertEqual(unasked.altered, Array(repeating: .notDone(RecorderDriver.notConnected), count: 6),
                       "with no client")
        XCTAssertEqual(unasked.readAgain, [false, false], "with no client")
        XCTAssertEqual(world.events, [], "something was asked, sent or told with no client")
        XCTAssertEqual(world.begun, [], "a line went up with no client")
        XCTAssertEqual(world.problem, Self.left, "something was said on the line with no client")

        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        link.lost()
        link.facts.powerNeeded(true)
        world.events = []
        world.problem = Self.left
        let begun = world.begun.count
        let away = await Self.writes(through: driver, titles.idle, rule, request)
        XCTAssertEqual(away.altered, Array(repeating: .notDone(RecorderDriver.notConnected), count: 6),
                       "known to be away")
        XCTAssertEqual(away.readAgain, [false, false], "known to be away")
        XCTAssertEqual(world.events, [], "something was asked, sent or told of a recorder known to be away")
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [], "a line went up for a recorder known to be away")
        XCTAssertEqual(world.problem, Self.left, "something was said on the line for a recorder known to be away")
        XCTAssertTrue(link.facts.needsPower, "a play turned away at its door took the offer to turn it on away")
    }

    /// A recording still being recorded, and one protected, asked to be deleted of a recorder that is there and
    /// connected: nothing is asked, no line goes up, the list is not touched (`keep`), the line an earlier
    /// failure left stays, and the result says why. The recordings are not to be read again for either.
    func testADeleteOfARecordingThatCannotBeDeletedSendsNothing() async throws {
        let titles = try await Self.titles()
        let (world, driver, link) = try Self.linked()
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        world.events = []
        world.problem = Self.left
        let begun = world.begun.count
        var kept = 0

        let recording = RecorderDriver.stillRecording
        for (name, title, why) in [("being recorded", titles.recording, recording),
                                   ("protected", titles.protected, RecorderDriver.protectedCannotBeDeleted)] {
            let came = await driver.delete(title) { kept += 1 }
            XCTAssertEqual(came.altered, .notDone(why), name)
            XCTAssertFalse(came.readAgain, name)
        }
        XCTAssertEqual(kept, 0, "the list was edited for a delete turned away")
        XCTAssertEqual(world.events, [], "something was asked, sent or told for a delete turned away")
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [], "a line went up for a delete turned away")
        XCTAssertEqual(world.problem, Self.left)
        XCTAssertTrue(link.session.connected)
    }

    /// A keyword condition's delete goes only from the list read just before it: a read refused, or met by
    /// silence, ends it there with nothing sent, the result saying what the read left -- the recorder's words,
    /// or the read's silence, which loses the recorder.
    func testAConditionsDeleteSendsNothingWhenTheListBeforeItCannotBeRead() async throws {
        let rule = try await Self.rule()
        let refusal = RecorderError.soap(action: "X_GetPrefRecSettingList", status: 500, code: "402", body: "")

        let (refusedWorld, refusing, refusedRecorder) = try await Self.playing([
            "X_GetPrefRecSettingList": [Stub.fault("402")],
            "X_DeletePrefRecSetting": [Stub.soap("X_DeletePrefRecSetting")],
        ])
        let refused = await refusing.removeRule(rule) { _ in }
        expectEqual(await refusedRecorder.actions, ["X_GetPrefRecSettingList"],
                    "a condition was deleted with no list read before it")
        XCTAssertEqual(refused, .notDone(refusal.explanation))
        XCTAssertEqual(refusedWorld.problem, refusal.explanation)

        let (silentWorld, silent, silentRecorder) = try await Self.playing(
            ["X_DeletePrefRecSetting": [Stub.soap("X_DeletePrefRecSetting")]], silentTo: ["X_GetPrefRecSettingList"])
        let unanswered = await silent.removeRule(rule) { _ in }
        expectEqual(await silentRecorder.actions, ["X_GetPrefRecSettingList"],
                    "a condition was deleted after silence on the list before it")
        XCTAssertEqual(unanswered, .notDone(silent.noAnswerLine))
        XCTAssertEqual(silentWorld.problem, silent.noAnswerLine)
        XCTAssertTrue(silent.link?.session.unreachable == true, "silence on the list did not lose the recorder")
    }

    /// A keyword condition's delete the recorder refuses has the list read again only when the refusal says the
    /// recorder holds no condition under that number -- 892, as a BDZ-FBT4100 answers the delete of one it no
    /// longer has -- and the result then says the condition was not in the list, the read clearing the line.
    /// Any other refusal, 402 among them, is said in the recorder's words, on the line and in the result, with
    /// nothing read after it.
    func testAConditionsDeleteReadsTheListAgainOnlyWhenTheRecorderHoldsNoSuchCondition() async throws {
        let rule = try await Self.rule()
        let list = try Vectors.load("xsrs.json").dictionary("recorder_rules").string("list_result")
        let listed = Stub.soap("X_GetPrefRecSettingList", result: list)
        let refusal = RecorderError.soap(action: "X_DeletePrefRecSetting", status: 500, code: "402", body: "")

        let (refusedWorld, refusing, refusedRecorder) = try await Self.playing([
            "X_GetPrefRecSettingList": [listed],
            "X_DeletePrefRecSetting": [Stub.fault("402")],
        ])
        var readsAfterTheRefusal = 0
        let refused = await refusing.removeRule(rule) { _ in readsAfterTheRefusal += 1 }
        expectEqual(await refusedRecorder.actions, ["X_GetPrefRecSettingList", "X_DeletePrefRecSetting"],
                    "the list was not read before the delete alone")
        XCTAssertEqual(refused, .notDone(refusal.explanation))
        XCTAssertEqual(refusedWorld.problem, refusal.explanation)
        XCTAssertEqual(readsAfterTheRefusal, 1, "a list was handed over but the one read before the delete")

        let (notHeldWorld, notHolding, notHoldingRecorder) = try await Self.playing([
            "X_GetPrefRecSettingList": [listed],
            "X_DeletePrefRecSetting": [Stub.fault("892")],
        ])
        var reads = 0
        let notHeld = await notHolding.removeRule(rule) { _ in reads += 1 }
        expectEqual(await notHoldingRecorder.actions,
                    ["X_GetPrefRecSettingList", "X_DeletePrefRecSetting", "X_GetPrefRecSettingList"],
                    "the list was not read again after the recorder said it held no such condition")
        XCTAssertEqual(notHeld, .notDone(RecorderDriver.conditionNotInList))
        XCTAssertNil(notHeldWorld.problem, "the read after it left a line")
        XCTAssertEqual(reads, 2, "the list read after it was not handed over")
    }

    // MARK: - playing, and turning the recorder on for it

    /// One tap on 再生 in standby: the 880 turns the recorder on, the status is asked until it says it is on,
    /// and the play goes again. It used to stop at the 880 and take a second button and a second go. The line is
    /// told the seconds waited once for each look at the status, and the play is done.
    func testPlayingInStandbyTurnsTheRecorderOnWaitsForItAndPlays() async throws {
        let (world, driver, recorder) = try await Self.playing([
            "X_PlayControlTitle": [Stub.fault("880"), Stub.soap("X_PlayControlTitle")],
            "X_PowerControl": [Self.poweredOn],
            "X_GetPlayStatus": [Stub.soap("X_GetPlayStatus", result: Self.playStatus("PowerInternalOn")),
                                Stub.soap("X_GetPlayStatus", result: Self.playStatus("PowerOn"))],
        ])
        let title = try await Self.titles().idle

        let began = Date()
        expectEqual(await driver.play(title, "play"), .done(saying: nil))
        let took = Int(Date().timeIntervalSince(began))

        expectEqual(await recorder.actions, ["X_PlayControlTitle", "X_PowerControl", "X_GetPlayStatus",
                                             "X_GetPlayStatus", "X_PlayControlTitle"])
        let bodies = await recorder.bodies
        XCTAssertTrue(bodies[1].contains("<Operation>on</Operation>"), bodies[1])
        XCTAssertTrue(bodies[4].contains("<TitleID>0x1</TitleID>"), bodies[4])
        XCTAssertTrue(bodies[4].contains("<Operation>play</Operation>"), bodies[4])
        // The seconds are the clock's, which a machine that stands still moves on: held is the line once for
        // each look at the status, with seconds counted up from nothing and never past what the play took.
        let around = RecorderDriver.poweringOnLine(0).components(separatedBy: "0")
        let saying = around[0], seconds = around[1]
        let said = world.updated.map { line in
            line.hasPrefix(saying) && line.hasSuffix(seconds)
                ? Int(line.dropFirst(saying.count).dropLast(seconds.count)) : nil
        }
        XCTAssertEqual(said.count, 2, "the line is told once for each look at the status")
        XCTAssertFalse(said.contains(nil), "not the line of the recorder turning on: \(world.updated)")
        let waited = said.compactMap { $0 }
        XCTAssertEqual(waited, waited.sorted(), "the seconds said went backwards")
        XCTAssertTrue(waited.allSatisfy { (0...took).contains($0) },
                      "the seconds said, \(waited), are not those waited: the play took \(took)")
    }

    /// A recording of the television's is not the recorder's to play, pause or stop: its uri sent as a number would
    /// reach whatever the recorder holds under it, or what is on the screen. Turned away at the door, with nothing
    /// sent and no line, the result saying why.
    func testATelevisionsRecordingIsNotPlayedByTheRecorder() async throws {
        let (world, driver, recorder) = try await Self.playing([
            "X_PlayControlTitle": [Stub.soap("X_PlayControlTitle")],
        ])
        var title = try await Self.titles().idle
        title.device = .tv
        world.problem = "前の操作の失敗"

        for operation in ["play", "pause", "stop"] {
            expectEqual(await driver.play(title, operation), .notDone(RecorderDriver.notTheRecordersRecording),
                        operation)
        }

        expectEqual(await recorder.actions, [])
        XCTAssertEqual(world.problem, "前の操作の失敗")
    }

    /// A recorder that is on plays at once, and nothing about power is sent or asked: that is the usual case.
    func testPlayingOnARecorderThatIsOnSendsOnlyThePlay() async throws {
        let (world, driver, recorder) = try await Self.playing([
            "X_PlayControlTitle": [Stub.soap("X_PlayControlTitle")],
        ])
        let title = try await Self.titles().idle

        expectEqual(await driver.play(title, "play"), .done(saying: nil))

        expectEqual(await recorder.actions, ["X_PlayControlTitle"])
        XCTAssertEqual(world.updated, [])
    }

    /// Only standby is worth turning the recorder on for. Anything else it answers -- here a recording it no
    /// longer has -- is the answer, in the recorder's words.
    func testPlayingSomethingTheRecorderRefusesDoesNotTurnItOn() async throws {
        let (world, driver, recorder) = try await Self.playing(["X_PlayControlTitle": [Stub.fault("820")]])
        let title = try await Self.titles().idle

        let came = await driver.play(title, "play")

        guard case .notDone(let why) = came else { return XCTFail("a refusal was taken for a play: \(came)") }
        XCTAssertTrue(why.contains("820"), why)
        XCTAssertEqual(world.problem, why)
        expectEqual(await recorder.actions, ["X_PlayControlTitle"])
    }

    /// The wait is bounded. A recorder that never says it is on is sent the play once more all the same, and
    /// its 880 is the answer, the session keeping it for the sheet to offer to turn the recorder on by hand.
    func testARecorderThatStaysInStandbyIsGivenUpOnAfterTheLimit() async throws {
        let (_, driver, recorder) = try await Self.playing([
            "X_PlayControlTitle": [Stub.fault("880")],
            "X_PowerControl": [Self.poweredOn],
            "X_GetPlayStatus": [Stub.soap("X_GetPlayStatus", result: Self.playStatus("PowerInternalOn"))],
        ], limit: 0.05, interval: .milliseconds(5))
        let title = try await Self.titles().idle

        let came = await driver.play(title, "play")

        guard case .notDone(let why) = came else { return XCTFail("a recorder still in standby played: \(came)") }
        XCTAssertTrue(why.contains("880"), why)
        XCTAssertTrue(driver.facts.needsPower == true, "nothing offers to turn the recorder on")
        let actions = await recorder.actions
        XCTAssertEqual(actions.first, "X_PlayControlTitle")
        XCTAssertEqual(actions.last, "X_PlayControlTitle")
        XCTAssertEqual(actions.filter { $0 == "X_PowerControl" }.count, 1, "turned on once, not on every look")
        XCTAssertTrue(actions.contains("X_GetPlayStatus"))
    }

    /// Silence on a play is silence on something sent: it may have arrived. Asked of the recorder in play and
    /// answered by silence once another has described itself at the address, it is still said, on the line and
    /// in the result, and loses nobody: the recorder now in play has not been asked anything.
    func testSilenceOnAPlayAcrossALetGoIsStillSaidAndLosesNobody() async throws {
        let (world, driver, first) = try await Self.playing([:], silentTo: ["X_PlayControlTitle"])
        let link = try XCTUnwrap(driver.link)
        let title = try await Self.title()
        await first.holdTheNext("X_PlayControlTitle")
        let playing = Task { await driver.play(title, "play") }
        addTeardownBlock { await first.letGo() }
        try await first.whenHeld()
        world.devices[Stub.host] = try PlayingRecorder([:], udn: Self.anotherUDN)
        await link.connect()
        XCTAssertTrue(link.session.connected && link.clientIsAttached, world.problem ?? "no reason given")
        world.problem = Self.left
        await first.letGo()
        let came = await playing.value

        XCTAssertNotEqual(world.problem, Self.left, "silence on a play across a let-go was not said")
        XCTAssertEqual(world.problem, RecorderDriver.instructionMayHaveArrived)
        XCTAssertEqual(came, .notDone(RecorderDriver.instructionMayHaveArrived))
        XCTAssertTrue(link.session.connected, "silence met across a let-go lost the newcomer")
    }

    /// What silence on a play wrote on the line stays there through what is met on the way back: a connect whose
    /// attach meets silence too, and a waking that comes to nothing. It is all the reader has to go by.
    func testWhatSilenceOnAPlaySaidIsNotWrittenOverByAConnectOrAWaking() async throws {
        let world = LinkWorld()
        let recorder = try PlayingRecorder([:], silentTo: ["X_PlayControlTitle"], udn: DeviceLinkTests.udn)
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: "F8-4E-17-00-00-00"), driver: driver,
                              environment: world.environment)
        link.owner = world
        Self.links.append(link)
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        world.problem = Self.left

        let came = await driver.play(try await Self.title(), "play")
        XCTAssertNotEqual(came, .notDone(driver.noAnswerLine), "silence on a play was said as a read's")
        XCTAssertTrue(link.session.unreachable, "silence on a play did not lose the recorder")
        let said = try XCTUnwrap(world.problem)
        XCTAssertNotEqual(said, driver.noAnswerLine, "silence on a play was said as a read's")

        await recorder.sayNothingOfWhoItIs()
        world.events = []
        await link.connect()
        XCTAssertTrue(world.events.contains { $0.hasPrefix("packet") }, "the recorder was meant to be woken")
        XCTAssertFalse(link.session.connected, "the recorder was meant to stay silent")
        XCTAssertEqual(world.problem, said, "what met the connect or the waking wrote over the play's silence")
        XCTAssertEqual(said, RecorderDriver.instructionMayHaveArrived)
    }

    // MARK: - the free space as the screens show it

    /// The free space as the screens show it (`RecorderDriver.storage`): what the recorder said is free and what
    /// its disk holds, in bytes. A disk of no size counts as a recorder that has not said, since the screens would
    /// show it as a full disk, and so does a recorder that refuses. Silence alone gets out, for whoever asked to
    /// lose the recorder by.
    func testTheFreeSpaceOfADiskOfNoSizeOrARecorderThatWillNotSayIsNoneAndOnlySilenceGetsOut() async throws {
        func space(total: Int, free: Int) -> HTTPResponse {
            let info = "<RecordDestinationInfo totalCapacity=\"\(total)\" availableCapacity=\"\(free)\"/>"
            return Stub.soap("X_HDLnkGetRecordDestinationInfo",
                             extra: "<RecordDestinationInfo>\(Soap.escape(info))</RecordDestinationInfo>")
        }
        func client(answering response: HTTPResponse) -> RecorderClient {
            RecorderClient(host: Stub.host, transport: StubTransport(always: response))
        }

        let said = try await RecorderDriver.storage(
            of: client(answering: space(total: 4_294_967_296_000, free: 790_273_982_464)))
        XCTAssertEqual(said?.free, 790_273_982_464)
        XCTAssertEqual(said?.total, 4_294_967_296_000)

        let ofNoSize = try await RecorderDriver.storage(of: client(answering: space(total: 0, free: 0)))
        XCTAssertNil(ofNoSize, "a disk of no size was taken for one that has said how full it is")
        let refused = try await RecorderDriver.storage(of: client(answering: Stub.fault("402")))
        XCTAssertNil(refused, "a refusal was read as a size")

        let silent = RecorderClient(host: Stub.host, transport: StubTransport(handler: { _, _ in
            throw TransportError.transport("The request timed out.")
        }))
        do {
            let space = try await RecorderDriver.storage(of: silent)
            XCTFail("silence was read as an answer: \(String(describing: space))")
        } catch {
            XCTAssertEqual((error as? any DeviceError)?.failure, .silent, "\(error)")
        }
    }
}
