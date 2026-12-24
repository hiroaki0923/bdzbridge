import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The recorder's driver's single operations on a recording and on a keyword condition, on a link of its own in a
/// world that puts down what it was asked (`LinkWorld`). The doors of the eight writes: each sends nothing, puts up
/// no line and leaves the line an earlier failure left, and says why in its result, by the rule the reservations'
/// doors keep (`Reserved`). And the steps past them: what each asks of the recorder and in what order, what a
/// refusal and silence leave and say, what a check, a reconnect or another recorder beside one does to it, what it
/// hands its host to keep and whether the recordings are to be read again; a recording's details, playing and the
/// power; the reads of the recordings and of the conditions, and the list a write waits for; and where the free
/// space is read. The recordings and the condition are read through a client of their own from what a recorder
/// answers, as the app has them. What the model makes of what these hand back is held by its tests
/// (`RecorderOperationsTests`). The requests of a run are in `RecorderRunDriverTests`, the guide's refresh in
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

    /// The free space is a step after a single delete and after the list, and is only shown: a recorder that will
    /// not say how much room it has fails neither -- the delete is done and its row taken out, the list is read and
    /// handed over, the line they cleared stays clear -- and the room is unknown, the recorder kept. Silence on it
    /// fails neither either, and is said on the line they cleared, where it stays, the recorder lost as for any
    /// read's silence, and the room left as it was last read. What a refusal and silence there are taken for is
    /// the step's own, which a run's end asks too (`RecorderRunDriverTests`).
    func testTheFreeSpaceRefusedOrMetBySilenceFailsNeitherADeleteNorTheList() async throws {
        let space = "X_HDLnkGetRecordDestinationInfo"
        let title = try await Self.title()
        for asker in ["a delete", "the list"] {
            for answer in ["refused", "silent"] {
                let how = "\(answer), after \(asker)"
                var answers = try Self.everythingAnswered()
                answers[space] = [Self.space(free: 10), Stub.fault("402")]
                let (world, driver, recorder) = try await Self.playing(answers)
                let link = try XCTUnwrap(driver.link)
                XCTAssertEqual(link.facts.storage?.free, 10, "the connect was meant to read the free space")
                if answer == "silent" { await recorder.sayNothing(to: space) }
                let kept = TimesKept()

                if asker == "a delete" {
                    let deleted = await driver.delete(title) { kept.count += 1 }
                    XCTAssertEqual(deleted.altered, .done(saying: nil), "the free space failed the delete, \(how)")
                    XCTAssertFalse(deleted.readAgain, how)
                } else {
                    expectTrue(await driver.titles { _, _ in kept.count += 1 }, "the free space failed the list, \(how)")
                }
                XCTAssertEqual(kept.count, 1, "nothing was kept, \(how)")
                expectEqual(await recorder.actions.last, space, "the free space was not asked for, \(how)")
                if answer == "refused" {
                    XCTAssertNil(world.problem, "a refusal of the free space was said, \(how)")
                    XCTAssertNil(link.facts.storage, "room is shown that the recorder would not give, \(how)")
                    XCTAssertFalse(link.session.unreachable, "a refusal of the free space lost the recorder, \(how)")
                } else {
                    XCTAssertEqual(world.problem, driver.noAnswerLine, "silence on the free space was not said, \(how)")
                    XCTAssertEqual(link.facts.storage?.free, 10, "the room is not as it was last read, \(how)")
                    XCTAssertTrue(link.session.unreachable, "silence on the free space did not lose the recorder, \(how)")
                }
            }
        }
    }

    // MARK: - a single write past its door

    /// A single protect or delete the recorder turns down -- refused (402), a recording it says it does not hold
    /// (820), or busy with somebody else through every try of the client's -- is said in the recorder's words, on
    /// the line and in the result, and the recorder is kept. Nothing was changed: the list is not touched (`keep`),
    /// the recordings are not to be read again, and nothing is asked after it, the free space among it. The
    /// delete's question before it was answered, so the delete itself is what was turned down. Each is sent once,
    /// and tried again only by the client, for busy.
    func testASingleProtectOrDeleteTurnedDownIsSaidInTheRecordersWordsAndChangesNothing() async throws {
        let subjects = try await Self.subjects()
        let turnedDown: [(how: String, answer: HTTPResponse, tries: Int, said: (String) -> String)] = [
            ("402", Stub.fault("402"), 1, { RecorderError.soap(action: $0, status: 500, code: "402", body: "").explanation }),
            ("820", Stub.fault("820"), 1, { RecorderError.soap(action: $0, status: 500, code: "820", body: "").explanation }),
            ("busy", HTTPResponse(statusCode: 503), 3, { RecorderError.busy(action: $0).explanation }),
        ]
        for refusal in turnedDown {
            for write in [SingleWrite.protect, .delete] {
                let how = "\(write.name), \(refusal.how)"
                var answers = try Self.everythingAnswered()
                answers[write.action] = [refusal.answer]
                let (world, driver, recorder) = try await Self.playing(answers)
                let kept = TimesKept()

                let came = await write.ask(driver, subjects, kept)

                let said = refusal.said(write.action)
                XCTAssertEqual(came.altered, .notDone(said), how)
                XCTAssertEqual(world.problem, said, how)
                XCTAssertFalse(came.readAgain, "the recordings are to be read again, \(how)")
                XCTAssertEqual(kept.count, 0, "the list was edited, \(how)")
                let asked = write.action == SingleWrite.delete.action ? ["X_GetTitleDetail"] : []
                expectEqual(await recorder.actions, asked + Array(repeating: write.action, count: refusal.tries),
                            "sent again, or something was asked after it, \(how)")
                XCTAssertTrue(driver.link?.session.connected == true, "the recorder was let go of, \(how)")
                XCTAssertFalse(driver.link?.session.unreachable ?? true, "the recorder was lost, \(how)")
            }
        }
    }

    /// Silence on a single protect or delete, on what changes the recording -- the delete's question having been
    /// answered -- says that it may have arrived, on the line and in the result, and loses the recorder. It was
    /// sent once, and is not sent again. The list is not touched (`keep`), but the recordings are to be read again
    /// once the recorder answers, rather than guessed at (`readAgain`). Nothing is asked after it, the free space
    /// among it.
    func testSilenceOnASingleProtectOrDeleteSaysItMayHaveArrivedAndHasTheRecordingsReadAgain() async throws {
        let subjects = try await Self.subjects()
        for write in [SingleWrite.protect, .delete] {
            let (world, driver, recorder) = try await Self.playing(try Self.everythingAnswered(),
                                                                   silentTo: [write.action])
            let kept = TimesKept()

            let came = await write.ask(driver, subjects, kept)

            XCTAssertEqual(came.altered, .notDone(RecorderDriver.mayHaveArrived), write.name)
            XCTAssertEqual(world.problem, RecorderDriver.mayHaveArrived, write.name)
            XCTAssertTrue(came.readAgain, "the recordings were not to be read again after silence on \(write.name)")
            XCTAssertEqual(kept.count, 0, write.name)
            XCTAssertTrue(driver.link?.session.unreachable == true, "silence on \(write.name) did not lose the recorder")
            let asked = write.action == SingleWrite.delete.action ? ["X_GetTitleDetail"] : []
            expectEqual(await recorder.actions, asked + [write.action], "\(write.name) was sent again, or more was asked")
        }
    }

    /// Each of the eight writes is turned away at its door in the moments when the link holds a client that has
    /// not heard which recorder answers it: a connect under way, its ask of who answers held, and after a reconnect
    /// the recorder answered busy with somebody else as it was asked who it is, which leaves the app connected
    /// from the attach before. So it is too while a connect waits for the local network permission. Each comes back
    /// at once, sends nothing and connects nothing, puts up no line, leaves the line an earlier failure left, and
    /// says in its result that the app is not connected -- in the permission's title while that is waited for --
    /// and the offer to turn the recorder on stays where it was. The protect and the delete hand back that the
    /// recordings need not be read again.
    ///
    /// A recording still being recorded is turned away for that before the connection is asked about: with the
    /// recorder known to be away, its delete says that it is being recorded.
    func testEachWriteIsTurnedAwayAtItsDoorOnAClientThatHasNotHeardWhichRecorderAnswers() async throws {
        let subjects = try await Self.subjects()
        let (world, driver, recorder) = try await Self.playing(try Self.everythingAnswered())
        let link = try XCTUnwrap(driver.link)

        /// Asks each write in turn, in the moment `state` names. A write that waited for the moment to pass would
        /// wait for ever, the test holding it, and so fails here.
        func turnedAway(_ state: String, saying why: String) async throws {
            link.facts.powerNeeded(true)
            world.problem = Self.left
            let begun = world.begun.count
            let kept = TimesKept()
            for write in SingleWrite.eight {
                let came = try await within(10, "\(write.name) waited, \(state)") {
                    await write.ask(driver, subjects, kept)
                }
                XCTAssertEqual(came.altered, .notDone(why), "\(write.name), \(state)")
                XCTAssertFalse(came.readAgain, "\(write.name), \(state)")
            }
            XCTAssertEqual(kept.count, 0, "something was kept, \(state)")
            XCTAssertEqual(Array(world.begun.dropFirst(begun)), [], "a line went up, \(state)")
            XCTAssertEqual(world.problem, Self.left, "something was said on the line, \(state)")
            XCTAssertTrue(link.facts.needsPower, "a write took the offer to turn the recorder on away, \(state)")
        }

        // During a connect, its ask of who answers held.
        await recorder.holdTheNext("description.xml")
        let connecting = Task { await link.connect() }
        try await recorder.whenHeld()
        try await turnedAway("during a connect", saying: RecorderDriver.notConnected)
        expectEqual(await recorder.actions, ["description.xml"], "a write was sent, or connected, during a connect")
        await recorder.letGo()
        await connecting.value
        XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")

        // After a reconnect answered busy, on the client that never heard.
        await recorder.beBusyWhenAskedWhoItIs()
        await link.connect()
        XCTAssertTrue(link.session.connected, "the attach before was meant to stand")
        XCTAssertFalse(link.clientIsAttached, "the reconnect's client was meant not to have heard who answers")
        await recorder.sayWhoItIs()
        await recorder.forget()
        try await turnedAway("after a reconnect answered busy", saying: RecorderDriver.notConnected)
        expectEqual(await recorder.actions, [], "a write was sent, or connected, after a reconnect answered busy")

        // A recording still being recorded, with the recorder known to be away.
        link.lost()
        world.problem = Self.left
        let deleted = await driver.delete(try await Self.title(recording: true)) {}
        XCTAssertEqual(deleted.altered, .notDone(RecorderDriver.stillRecording))
        XCTAssertEqual(world.problem, Self.left)
        expectEqual(await recorder.actions, [], "a recorder known to be away was asked")

        // While the connect waits for the local network permission.
        world.blocked = true
        await recorder.sayNothingOfWhoItIs()
        await link.connect()
        XCTAssertTrue(link.session.connectBlocked, "the connect was meant to wait for the permission")
        await recorder.forget()
        try await turnedAway("while the permission is waited for", saying: LocalNetwork.accessNotAllowed)
        expectEqual(await recorder.actions, [], "a write was sent, or connected, while the permission was waited for")
    }

    /// After a check that heard the recorder busy with somebody else as it was asked who it is, nothing of a
    /// single operation is written to it or read from it. Each of the eight writes, the recordings' list and the
    /// conditions' asks again who answers, however lately the recorder answered -- busy says nothing of which
    /// recorder it is -- hears busy again through the client's tries, and says what it heard on the line and in its
    /// result; nothing else is asked, and nothing is kept. A recording's details go on after such a check and are
    /// answered, asking nothing again and leaving the line as it was: they have no line, and act on nothing.
    func testAfterACheckThatHeardTheRecorderBusyNoSingleOperationIsSentOrReadAndEachAsksAgain() async throws {
        let subjects = try await Self.subjects()
        let (world, driver, recorder) = try await Self.playing(try Self.everythingAnswered())
        let link = try XCTUnwrap(driver.link)
        await recorder.beBusyWhenAskedWhoItIs()
        expectTrue(await link.ensureUp(evenIfRecent: true), "a recorder that answered busy was taken for gone")
        let busy = RecorderError.busy(action: "description.xml").explanation
        let asksWhoAnswers = Array(repeating: "description.xml", count: 3)
        let kept = TimesKept()

        for write in SingleWrite.eight {
            await recorder.forget()
            world.problem = Self.left
            let came = await write.ask(driver, subjects, kept)
            XCTAssertEqual(came.altered, .notDone(busy), write.name)
            XCTAssertEqual(world.problem, busy, "\(write.name) did not say what the check heard")
            expectEqual(await recorder.actions, asksWhoAnswers,
                        "\(write.name) was sent, or did not ask again who answers")
        }

        await recorder.forget()
        world.problem = Self.left
        expectFalse(await driver.titles { _, _ in kept.count += 1 }, "the recordings were read")
        XCTAssertEqual(world.problem, busy, "the recordings' read did not say what the check heard")
        expectEqual(await recorder.actions, asksWhoAnswers, "the recordings were read, or did not ask again")

        await recorder.forget()
        world.problem = Self.left
        let conditions = await driver.recorderRules()
        XCTAssertNil(conditions.list, "the conditions were read")
        XCTAssertEqual(conditions.why, busy)
        XCTAssertEqual(world.problem, busy, "the conditions' read did not say what the check heard")
        expectEqual(await recorder.actions, asksWhoAnswers, "the conditions were read, or did not ask again")
        // The condition's delete was handed what the list before it came to, nothing, and nothing else was kept.
        XCTAssertEqual(kept.count, 1, "something read after a check that heard busy was kept")
        XCTAssertEqual(kept.conditions.compactMap { $0 }, [], "a list was kept after a check that heard busy")
        XCTAssertTrue(link.session.connected, "a recorder that answered busy was let go of")

        await recorder.forget()
        world.problem = Self.left
        expectEqual(await driver.detail(of: subjects.title)?.summary, "あらすじ", "a recording's details were not answered")
        expectEqual(await recorder.actions, ["X_GetTitleDetail"], "the details asked again who answers")
        XCTAssertEqual(world.problem, Self.left, "the details wrote on the line")
    }

    /// Each of the eight writes, asked while the recorder is being made sure of, waits for that check rather than
    /// send a probe or a request of its own. When the check meets silence nothing more is asked and nothing is
    /// sent: what is said, on the line and in the result, is the check's -- that the recorder did not answer -- and
    /// not that something may have arrived; the recorder is lost, the line is down, nothing is kept, and the
    /// recordings need not be read again.
    func testAWriteAskedBesideACheckThatMeetsSilenceSendsNothingAndSaysTheChecks() async throws {
        let subjects = try await Self.subjects()
        let (world, driver, recorder) = try await Self.playing(try Self.everythingAnswered())
        let link = try XCTUnwrap(driver.link)
        for write in SingleWrite.eight {
            await recorder.forget()
            world.problem = Self.left
            await recorder.holdTheNext("description.xml")
            let check = Task { await link.ensureUp(evenIfRecent: true) }
            try await recorder.whenHeld()
            let kept = TimesKept()
            let asking = Task { await write.ask(driver, subjects, kept) }
            await eventually { world.line == write.line }
            XCTAssertEqual(world.line, write.line, "\(write.name) never put its line up")
            // Turns for what it asks under its line to have reached the check.
            await aThousandTurns()
            await recorder.sayNothingOfWhoItIs()
            await recorder.letGo()

            expectFalse(await check.value, "the check was meant to meet silence")
            let came = await asking.value
            XCTAssertEqual(came.altered, .notDone(driver.noAnswerLine), write.name)
            XCTAssertFalse(came.readAgain, write.name)
            XCTAssertEqual(world.problem, driver.noAnswerLine, write.name)
            expectEqual(await recorder.actions, ["description.xml"],
                        "\(write.name) was sent, or sent a probe of its own, beside the check")
            // A condition's delete is handed what the list before it came to: nothing.
            XCTAssertEqual(kept.count, write.action == SingleWrite.remove.action ? 1 : 0, write.name)
            XCTAssertEqual(kept.conditions.compactMap { $0 }, [], "a list was kept beside a silent check, \(write.name)")
            XCTAssertNil(world.line, write.name)
            XCTAssertTrue(link.session.unreachable, write.name)

            await recorder.sayWhoItIs()
            await link.connect()
            XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")
        }
    }

    /// Each of the eight writes whose check is out as the recorder is let go of -- another recorder taken up at
    /// another address meanwhile, before the check meets silence -- says that another recorder answered, rather
    /// than that the app is not connected: what the check met was the recorder let go of. Nothing is sent to
    /// either, nothing is said on the line, which is the newcomer's, and the newcomer is not lost.
    func testAWriteWhoseCheckEndsAcrossALetGoSaysAnotherRecorderAnswered() async throws {
        let subjects = try await Self.subjects()
        for write in SingleWrite.eight {
            let (world, driver, first) = try await Self.playing(try Self.everythingAnswered())
            let link = try XCTUnwrap(driver.link)
            addTeardownBlock { await first.letGo() }
            await first.holdTheNext("description.xml")
            let check = Task { await link.ensureUp(evenIfRecent: true) }
            try await first.whenHeld()
            let kept = TimesKept()
            let asking = Task { await write.ask(driver, subjects, kept) }
            await eventually { world.line == write.line }
            await aThousandTurns()
            let newcomer = try PlayingRecorder(try Self.everythingAnswered(), udn: Self.anotherUDN)
            world.devices[DeviceLinkTests.moved] = newcomer
            link.host = DeviceLinkTests.moved
            await link.connect()
            XCTAssertEqual(link.session.info?.udn, Self.anotherUDN, world.problem ?? "no reason given")
            await newcomer.forget()
            world.problem = Self.left
            await first.sayNothingOfWhoItIs()
            await first.letGo()
            _ = await check.value
            let came = await asking.value

            XCTAssertEqual(came.altered, .notDone(RecorderDriver.anotherAnswered), write.name)
            XCTAssertFalse(came.readAgain, write.name)
            expectEqual(await first.actions, ["description.xml"], "\(write.name) was sent to the recorder let go of")
            expectEqual(await newcomer.actions, [], "\(write.name) was sent to the newcomer")
            XCTAssertEqual(kept.count, 0, write.name)
            XCTAssertEqual(world.problem, Self.left, "\(write.name) wrote on the newcomer's line")
            XCTAssertTrue(link.session.connected && !link.session.unreachable, "the newcomer was lost, \(write.name)")
        }
    }

    // MARK: - a single write across a connect

    /// A write held at the recorder at its own request while another recorder describes itself at the address on
    /// a connect, and answered afterwards, is taken as an answer across a let-go: done, but nothing of it is kept
    /// (`keep`), the line, which is the newcomer's, is left alone, and nothing is read after it -- the conditions'
    /// list after a condition added or removed, the free space after a delete -- and the newcomer is asked nothing.
    /// A protect, a delete, a condition added and one removed, whose list before it was read and kept before the
    /// newcomer came.
    ///
    /// Silence on a protect or a delete there is still said, on the line and in the result, since it may have
    /// arrived, but loses nobody, and the recordings are not to be read again for it: the silence is not the
    /// recorder in play's.
    func testAWriteAnsweredAcrossALetGoIsDoneAndKeepsNothing() async throws {
        let subjects = try await Self.subjects()
        for write in SingleWrite.toTheLists {
            for silent in write.action == SingleWrite.protect.action || write.action == SingleWrite.delete.action
                ? [false, true] : [false] {
                let how = "\(write.name)\(silent ? ", silent" : "")"
                let (world, driver, first) = try await Self.playing(try Self.everythingAnswered())
                let link = try XCTUnwrap(driver.link)
                addTeardownBlock { await first.letGo() }
                await first.holdTheNext(write.action)
                let kept = TimesKept()
                let asking = Task { await write.ask(driver, subjects, kept) }
                try await first.whenHeld()
                let keptBefore = kept.count
                let newcomer = try PlayingRecorder(try Self.everythingAnswered(), udn: Self.anotherUDN)
                world.devices[Stub.host] = newcomer
                await link.connect()
                XCTAssertEqual(link.session.info?.udn, Self.anotherUDN, world.problem ?? "no reason given")
                await newcomer.forget()
                world.problem = Self.left
                let before = await first.actions
                if silent { await first.sayNothing(to: write.action) }
                await first.letGo()
                let came = await asking.value

                XCTAssertEqual(came.altered, silent ? .notDone(RecorderDriver.mayHaveArrived) : .done(saying: nil), how)
                XCTAssertFalse(came.readAgain, "the recordings are to be read again, \(how)")
                XCTAssertEqual(kept.count, keptBefore, "what was answered across the let-go was kept, \(how)")
                XCTAssertEqual(world.problem, silent ? RecorderDriver.mayHaveArrived : Self.left, how)
                expectEqual(await first.actions, before, "something was asked after it, \(how)")
                expectEqual(await newcomer.actions, [], "the newcomer was asked something, \(how)")
                XCTAssertTrue(link.session.connected && !link.session.unreachable, "the newcomer was lost, \(how)")
            }
        }
    }

    /// A write handed over while a read of the recordings is out, as another recorder describes itself at the
    /// address on a connect, is not sent once that read is back. A protect and a delete wait for the read out
    /// before they go (`afterTheListRead`), and go on the client the recorder was made sure of on; a condition
    /// added, and the list read before one is removed, wait behind the read in that client's queue. That client
    /// sends nothing more once its recorder has been let go of. Each says that another recorder answered, nothing
    /// is kept, nothing is said on the newcomer's line, and the newcomer is kept and asked nothing.
    func testAWriteQueuedBehindAReadAcrossALetGoIsNotSentAndSaysAnotherAnswered() async throws {
        let subjects = try await Self.subjects()
        for write in SingleWrite.toTheLists {
            let (world, driver, first) = try await Self.playing(try Self.everythingAnswered())
            let link = try XCTUnwrap(driver.link)
            addTeardownBlock { await first.letGo() }
            await first.holdTheNext("X_GetTitleList")
            let kept = TimesKept()
            let reading = Task { await driver.titles { _, _ in kept.count += 1 } }
            try await first.whenHeld()
            let asking = Task { await write.ask(driver, subjects, kept) }
            await eventually { world.line == write.line }
            XCTAssertEqual(world.line, write.line, "\(write.name) never put its line up")
            // Turns for it to have been handed to the client, or to wait for the read.
            await aThousandTurns()
            let newcomer = try PlayingRecorder(try Self.everythingAnswered(), udn: Self.anotherUDN)
            world.devices[Stub.host] = newcomer
            await link.connect()
            XCTAssertEqual(link.session.info?.udn, Self.anotherUDN, world.problem ?? "no reason given")
            await newcomer.forget()
            world.problem = Self.left
            await first.letGo()
            expectFalse(await reading.value, "the list read for the recorder let go of was handed over")
            let came = await asking.value

            XCTAssertEqual(came.altered, .notDone(RecorderDriver.anotherAnswered), write.name)
            XCTAssertFalse(came.readAgain, write.name)
            expectEqual(await first.actions, ["X_GetTitleList"], "\(write.name) was sent across the let-go")
            expectEqual(await newcomer.actions, [], "\(write.name) was sent to the newcomer")
            XCTAssertEqual(kept.count, 0, write.name)
            XCTAssertEqual(world.problem, Self.left, "\(write.name) wrote on the newcomer's line")
            XCTAssertTrue(link.session.connected && !link.session.unreachable, "the newcomer was lost, \(write.name)")
        }
    }

    /// A connect to the same recorder, made while a request is out, makes a client of its own and lets go of
    /// nothing: what was out ends as it would have. A read of the recordings hands its list over and clears the
    /// line. Silence on a delete is the recorder's, met after something was sent: it may have arrived, the
    /// recorder is lost, and the recordings are to be read again.
    func testSilenceOnAWriteAcrossAReconnectToTheSameRecorderLosesItAndHasTheRecordingsReadAgain() async throws {
        let (world, driver, recorder) = try await Self.playing(try Self.everythingAnswered())
        let link = try XCTUnwrap(driver.link)
        let began = link.generation
        let noted = Noted()

        await recorder.holdTheNext("X_GetTitleList")
        let reading = Task { await driver.titles { list, _ in noted.list = list.map(\.id) } }
        try await recorder.whenHeld()
        var last = link.client
        await link.connect()
        XCTAssertFalse(link.client === last, "the connect was meant to make a client of its own")
        XCTAssertEqual(link.generation, began, "a connect to the same recorder let go of it")
        world.problem = Self.left
        await recorder.letGo()
        expectTrue(await reading.value, "a read across a connect to the same recorder was not handed over")
        XCTAssertEqual(noted.list, ["0x1"])
        XCTAssertNil(world.problem, "a read across a connect to the same recorder left the line")

        await recorder.forget()
        await recorder.holdTheNext("X_DeleteTitle")
        let title = try await Self.title()
        let deleting = Task { await driver.delete(title) { noted.rowsTakenOut += 1 } }
        try await recorder.whenHeld()
        last = link.client
        await link.connect()
        XCTAssertFalse(link.client === last, "the connect was meant to make a client of its own")
        XCTAssertEqual(link.generation, began, "a connect to the same recorder let go of it")
        world.problem = Self.left
        await recorder.sayNothing(to: "X_DeleteTitle")
        await recorder.letGo()
        let deleted = await deleting.value

        XCTAssertEqual(deleted.altered, .notDone(RecorderDriver.mayHaveArrived))
        XCTAssertTrue(deleted.readAgain, "the recordings were not to be read again after the delete's silence")
        XCTAssertEqual(world.problem, RecorderDriver.mayHaveArrived)
        XCTAssertTrue(link.session.unreachable, "silence on a write after a connect to the same recorder lost nobody")
        XCTAssertEqual(noted.rowsTakenOut, 0)
        expectEqual(await recorder.actions.filter { $0 == "X_DeleteTitle" }.count, 1)
    }

    // MARK: - behind a read of the list

    /// A protect and a delete asked while a read of the recordings is out wait for that read to have handed its list
    /// over and ended, the free space after it among it, before they go: that list was read before either was
    /// answered, and kept after their changes it would undo them -- the recorder answers one request at a time, but
    /// which of two answers the app takes in first is not held by that. Nothing of either reaches the recorder while
    /// the list is held, nor while the free space after it is; once the read has ended the list has been kept, and
    /// each write goes after it, each sent once.
    func testASingleProtectAndDeleteWaitForTheListReadOutAndAreSentOnceItHasEnded() async throws {
        let space = "X_HDLnkGetRecordDestinationInfo"
        let (_, driver, recorder) = try await Self.playing(try Self.everythingAnswered())
        let (protecting, deleting) = (try await Self.title(id: "0x1"), try await Self.title(id: "0x2"))
        var kept: [String] = []
        await recorder.holdTheNext("X_GetTitleList")
        let reading = Task { await driver.titles { _, _ in kept.append("the list") } }
        try await recorder.whenHeld()
        let protect = Task { await driver.protect(protecting, true) { kept.append("the protect") } }
        let delete = Task { await driver.delete(deleting) { kept.append("the delete") } }
        // Turns for the writes to have been handed to the client, had they not waited.
        await aThousandTurns()
        expectEqual(await recorder.actions, ["X_GetTitleList"], "a write went while the list read before it was out")

        await recorder.holdTheNext(space)
        await recorder.letGo()
        try await recorder.whenHeld()
        await aThousandTurns()
        expectEqual(await recorder.actions, ["X_GetTitleList", space],
                    "a write went before the read before it had ended")
        XCTAssertEqual(kept, ["the list"])
        await recorder.letGo()
        expectTrue(await reading.value)
        let (protected, deleted) = (await protect.value, await delete.value)
        XCTAssertEqual(protected.altered, .done(saying: nil))
        XCTAssertEqual(deleted.altered, .done(saying: nil))
        XCTAssertEqual(kept.first, "the list", "a write was kept before the list read before it: \(kept)")
        XCTAssertEqual(Set(kept), ["the list", "the protect", "the delete"])
        XCTAssertEqual(kept.count, 3)
        let actions = await recorder.actions
        XCTAssertEqual(actions.filter { $0 == "X_UpdateTitle" }.count, 1)
        XCTAssertEqual(actions.filter { $0 == "X_DeleteTitle" }.count, 1)
    }

    // MARK: - a recording's details

    /// A recording's details are asked as its sheet opens, before anybody has asked for anything, and put no line
    /// up, whichever way they end; the line of what went wrong is left as it was. Answered, they are what the
    /// recorder said. Refused, there are none, and the recorder is kept. Met by silence, there are none, and the
    /// recorder is lost without a word. With the recorder known to be away, nothing is asked.
    func testARecordingsDetailsPutUpNoLineAndLeaveTheLineHoweverTheyEnd() async throws {
        let title = try await Self.title()
        let (world, driver, recorder) = try await Self.playing(["X_GetTitleDetail": [Self.detail, Stub.fault("402")]])
        let link = try XCTUnwrap(driver.link)
        let begun = world.begun.count

        await recorder.holdTheNext("X_GetTitleDetail")
        let reading = Task { await driver.detail(of: title) }
        try await recorder.whenHeld()
        XCTAssertNil(world.line, "the details put a line up")
        await recorder.letGo()
        expectEqual(await reading.value?.summary, "あらすじ")
        XCTAssertEqual(world.problem, Self.left, "details that came back cleared the line")

        expectNil(await driver.detail(of: title), "a refusal was taken for details")
        XCTAssertEqual(world.problem, Self.left, "a refusal of the details was said")
        XCTAssertTrue(link.session.connected && !link.session.unreachable, "a refusal of the details lost the recorder")

        await recorder.sayNothing(to: "X_GetTitleDetail")
        expectNil(await driver.detail(of: title))
        XCTAssertTrue(link.session.unreachable, "silence on the details did not lose the recorder")
        XCTAssertEqual(world.problem, Self.left, "silence on the details was said")

        await recorder.forget()
        expectNil(await driver.detail(of: title))
        expectEqual(await recorder.actions, [], "a recorder known to be away was asked for a recording's details")
        XCTAssertEqual(world.problem, Self.left, "the details said something, unasked")
        XCTAssertEqual(world.begun.count, begun, "the details put a line up")
    }

    /// A recording's details asked while the recorder is being made sure of wait for that check, as everything
    /// else does. When the check meets silence they are not asked, and what is said is the check's. When the
    /// recorder answers the check, if only to say that it is busy with somebody else, they are asked and answered:
    /// a request with no line that acts on nothing goes on after such a check.
    func testARecordingsDetailsWaitForACheckOutAndGoOnAfterOneThatHeardTheRecorderBusy() async throws {
        let title = try await Self.title()
        let (world, driver, recorder) = try await Self.playing(["X_GetTitleDetail": [Self.detail]])
        let link = try XCTUnwrap(driver.link)

        for ending in ["silent", "busy"] {
            await recorder.forget()
            await recorder.holdTheNext("description.xml")
            let check = Task { await link.ensureUp(evenIfRecent: true) }
            try await recorder.whenHeld()
            let noted = Noted()
            let reading = Task {
                noted.begun = true
                return await driver.detail(of: title)
            }
            await eventually { noted.begun }
            if ending == "silent" { await recorder.sayNothingOfWhoItIs() } else { await recorder.beBusyWhenAskedWhoItIs() }
            await recorder.letGo()
            let came = await reading.value
            let asked = await recorder.actions

            if ending == "silent" {
                expectFalse(await check.value)
                XCTAssertNil(came, "details were handed back although the check met silence")
                XCTAssertEqual(asked, ["description.xml"], "the details were asked, or sent a probe of their own")
                XCTAssertEqual(world.problem, driver.noAnswerLine)
                await recorder.sayWhoItIs()
                await link.connect()
                XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")
            } else {
                expectTrue(await check.value, "a recorder that answered busy was taken for gone")
                XCTAssertEqual(came?.summary, "あらすじ", "the details were not asked of a recorder that answered")
                XCTAssertEqual(asked.filter { $0 == "X_GetTitleDetail" }, ["X_GetTitleDetail"])
                XCTAssertEqual(Set(asked), ["description.xml", "X_GetTitleDetail"], "\(asked)")
            }
        }
    }

    /// A connect to the same recorder made while a recording's details are out makes a client of its own and lets
    /// go of nothing. Silence met by the details' client, which the link no longer holds, says nothing of the
    /// recorder in play: it is not lost, and nothing is said.
    func testSilenceOnARecordingsDetailsAcrossAReconnectToTheSameRecorderLosesNobody() async throws {
        let (world, driver, recorder) = try await Self.playing(["X_GetTitleDetail": [Self.detail]])
        let link = try XCTUnwrap(driver.link)
        await recorder.holdTheNext("X_GetTitleDetail")
        let title = try await Self.title()
        let reading = Task { await driver.detail(of: title) }
        try await recorder.whenHeld()
        let last = link.client
        await link.connect()
        XCTAssertFalse(link.client === last, "the connect was meant to make a client of its own")
        world.problem = Self.left
        await recorder.sayNothing(to: "X_GetTitleDetail")
        await recorder.letGo()

        expectNil(await reading.value)
        XCTAssertFalse(link.session.unreachable, "silence met by a client the link no longer holds lost the recorder")
        XCTAssertTrue(link.session.connected)
        XCTAssertEqual(world.problem, Self.left, "the silence of a client let go of was said")
        expectEqual(await recorder.actions.filter { $0 == "X_GetTitleDetail" }.count, 1)
    }

    // MARK: - playback and the power, one at a time

    /// A pause or a stop the recorder answers 880, being in network standby, says so in the recorder's words and
    /// offers to turn it on (`RecorderFacts.needsPower`), the recorder kept: nothing is turned on for it, the power
    /// being sent only for a play. The next playback takes the offer away at its door, before it is answered,
    /// whatever it comes to. Each operation puts up its own line: 停止 for a stop, the play's for a pause.
    func testAPauseOrAStopInStandbyOffersThePowerAndTheNextPlaybackTakesItAwayAtItsDoor() async throws {
        let standby = RecorderError.soap(action: "X_PlayControlTitle", status: 500, code: "880", body: "").explanation
        let refused = RecorderError.soap(action: "X_PlayControlTitle", status: 500, code: "402", body: "").explanation
        let title = try await Self.title()
        let (world, driver, recorder) = try await Self.playing([
            "X_PlayControlTitle": [Stub.fault("880"), Stub.fault("880"), Stub.fault("402")],
            "X_PowerControl": [Self.poweredOn],
        ])
        let link = try XCTUnwrap(driver.link)

        for operation in ["pause", "stop"] {
            await recorder.forget()
            world.problem = Self.left
            let begun = world.begun.count
            expectEqual(await driver.play(title, operation), .notDone(standby), operation)
            XCTAssertEqual(world.problem, standby, operation)
            XCTAssertTrue(link.facts.needsPower, "nothing offers to turn the recorder on, after \(operation)")
            expectEqual(await recorder.actions, ["X_PlayControlTitle"], "something was turned on for \(operation)")
            XCTAssertTrue(link.session.connected && !link.session.unreachable, operation)
            XCTAssertEqual(Array(world.begun.dropFirst(begun)),
                           [operation == "stop" ? RecorderDriver.stoppingLine : RecorderDriver.playingLine], operation)
        }

        await recorder.holdTheNext("X_PlayControlTitle")
        let stopping = Task { await driver.play(title, "stop") }
        try await recorder.whenHeld()
        XCTAssertFalse(link.facts.needsPower, "the offer stayed up with the next playback out")
        await recorder.letGo()
        expectEqual(await stopping.value, .notDone(refused))
        XCTAssertFalse(link.facts.needsPower, "the offer outlived the next thing asked of playback")
    }

    /// Turning the recorder on puts up its own line and sends the power once. Taken, it takes the offer to turn
    /// the recorder on away, and clears the line an earlier failure left. Turned down, it is said in the
    /// recorder's words, the recorder kept, and the offer stays. Met by silence, it says that the instruction may
    /// have arrived, in the sentence that sends the reader to the television, loses the recorder, and leaves the
    /// offer as well.
    func testThePowerTakenTurnedDownOrMetBySilence() async throws {
        let refused = RecorderError.soap(action: "X_PowerControl", status: 500, code: "402", body: "").explanation
        let (world, driver, recorder) = try await Self.playing(["X_PowerControl": [Self.poweredOn, Stub.fault("402")]])
        let link = try XCTUnwrap(driver.link)

        link.facts.powerNeeded(true)
        let begun = world.begun.count
        expectEqual(await driver.powerOn(), .done(saying: nil))
        XCTAssertFalse(link.facts.needsPower, "the offer stayed up once the recorder was turned on")
        XCTAssertNil(world.problem, "the power that went through left an earlier failure up")
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [RecorderDriver.turningOnLine])
        expectEqual(await recorder.actions, ["X_PowerControl"])
        let bodies = await recorder.bodies
        XCTAssertTrue(bodies[0].contains("<Operation>on</Operation>"), bodies[0])

        link.facts.powerNeeded(true)
        expectEqual(await driver.powerOn(), .notDone(refused))
        XCTAssertEqual(world.problem, refused)
        XCTAssertTrue(link.facts.needsPower, "the offer went with a power request the recorder turned down")
        XCTAssertTrue(link.session.connected && !link.session.unreachable)

        await recorder.sayNothing(to: "X_PowerControl")
        await recorder.forget()
        expectEqual(await driver.powerOn(), .notDone(RecorderDriver.instructionMayHaveArrived))
        XCTAssertEqual(world.problem, RecorderDriver.instructionMayHaveArrived)
        XCTAssertTrue(link.session.unreachable, "silence on the power did not lose the recorder")
        XCTAssertTrue(link.facts.needsPower, "the offer went with a power request that met silence")
        expectEqual(await recorder.actions, ["X_PowerControl"], "the power was sent again")
    }

    /// A play that has turned the recorder on and waits for it, while another recorder describes itself at the
    /// address on a connect: once the wait is over the play is not sent again, to the newcomer, which would play a
    /// recording of its own of that number, nor to the recorder let go of. It says that another recorder answered,
    /// the line is the newcomer's and is left alone, and no offer to turn anybody on is put up.
    func testAPlayWaitingForThePowerIsNotSentAgainOnceAnotherRecorderAnswers() async throws {
        let (world, driver, first) = try await Self.playing([
            "X_PlayControlTitle": [Stub.fault("880"), Stub.soap("X_PlayControlTitle")],
            "X_PowerControl": [Self.poweredOn],
            "X_GetPlayStatus": [Stub.soap("X_GetPlayStatus", result: Self.playStatus("PowerOn"))],
        ])
        let link = try XCTUnwrap(driver.link)
        addTeardownBlock { await first.letGo() }
        await first.holdTheNext("X_GetPlayStatus")
        let title = try await Self.title()
        let playing = Task { await driver.play(title, "play") }
        try await first.whenHeld()
        let newcomer = try PlayingRecorder(try Self.everythingAnswered(), udn: Self.anotherUDN)
        world.devices[Stub.host] = newcomer
        await link.connect()
        XCTAssertEqual(link.session.info?.udn, Self.anotherUDN, world.problem ?? "no reason given")
        await newcomer.forget()
        world.problem = Self.left
        await first.letGo()
        let came = await playing.value

        XCTAssertEqual(came, .notDone(RecorderDriver.anotherAnswered))
        expectEqual(await first.actions, ["X_PlayControlTitle", "X_PowerControl", "X_GetPlayStatus"],
                    "the play was sent again to the recorder let go of")
        expectEqual(await newcomer.actions, [], "the play was sent again, to the newcomer")
        XCTAssertEqual(world.problem, Self.left, "the play wrote on the newcomer's line")
        XCTAssertFalse(link.facts.needsPower)
        XCTAssertFalse(link.session.unreachable)
    }

    /// A play whose first request is answered 880 once another recorder has described itself at the address on a
    /// connect -- the request held across the arrival -- turns nobody on: the power is for the recorder the play
    /// began with, and the newcomer is sent nothing, neither the power nor the play after it. It says that another
    /// recorder answered, and puts up no offer to turn the newcomer on.
    func testAPlayAnsweredStandbyAcrossALetGoTurnsNobodyOn() async throws {
        let (world, driver, first) = try await Self.playing([
            "X_PlayControlTitle": [Stub.fault("880")],
            "X_PowerControl": [Self.poweredOn],
            "X_GetPlayStatus": [Stub.soap("X_GetPlayStatus", result: Self.playStatus("PowerOn"))],
        ])
        let link = try XCTUnwrap(driver.link)
        addTeardownBlock { await first.letGo() }
        await first.holdTheNext("X_PlayControlTitle")
        let title = try await Self.title()
        let playing = Task { await driver.play(title, "play") }
        try await first.whenHeld()
        let newcomer = try PlayingRecorder(try Self.everythingAnswered(), udn: Self.anotherUDN)
        world.devices[Stub.host] = newcomer
        await link.connect()
        XCTAssertEqual(link.session.info?.udn, Self.anotherUDN, world.problem ?? "no reason given")
        await newcomer.forget()
        world.problem = Self.left
        await first.letGo()
        let came = await playing.value

        XCTAssertEqual(came, .notDone(RecorderDriver.anotherAnswered))
        expectEqual(await first.actions, ["X_PlayControlTitle"], "the recorder let go of was turned on")
        expectEqual(await newcomer.actions, [], "the newcomer was turned on, or sent the play")
        XCTAssertEqual(world.problem, Self.left, "the play wrote on the newcomer's line")
        XCTAssertFalse(link.facts.needsPower, "an offer to turn the newcomer on was put up")
        XCTAssertFalse(link.session.unreachable, "the newcomer was given up on")
    }

    /// The same two moments of a play turning the recorder on -- its first request answered 880, and its wait for
    /// the power answered on -- with the newcomer heard on the client the play goes by, as a waking's attach hears
    /// one. That let-go keeps the client in hand, which is not retired and would send what it is given to whatever
    /// answers at the address now; what stops the play is the driver's own look at the let-go, before the power and
    /// before the play sent again. Nothing more is sent, the play says that another recorder answered, the line is
    /// left alone, and no offer to turn anybody on is put up.
    func testAPlayTurningTheRecorderOnSendsNothingMoreOnceAnotherIsHeardOnItsOwnClient() async throws {
        let newcomer = try XCTUnwrap(Discovery.parseDescription(try Vectors.descriptionXML(udn: Self.anotherUDN),
                                                                host: Stub.host, location: "", via: "test"))
        let cases = [("X_PlayControlTitle", ["X_PlayControlTitle"]),
                     ("X_GetPlayStatus", ["X_PlayControlTitle", "X_PowerControl", "X_GetPlayStatus"])]
        for (held, asked) in cases {
            let (world, driver, first) = try await Self.playing([
                "X_PlayControlTitle": [Stub.fault("880"), Stub.soap("X_PlayControlTitle")],
                "X_PowerControl": [Self.poweredOn],
                "X_GetPlayStatus": [Stub.soap("X_GetPlayStatus", result: Self.playStatus("PowerOn"))],
            ])
            let link = try XCTUnwrap(driver.link)
            addTeardownBlock { await first.letGo() }
            await first.holdTheNext(held)
            let title = try await Self.title()
            let playing = Task { await driver.play(title, "play") }
            try await first.whenHeld()
            let inHand = try XCTUnwrap(link.client as? RecorderClient)
            XCTAssertEqual(link.session.described(newcomer, heardBy: inHand), .another, held)
            XCTAssertTrue(link.client === inHand && driver.canBeAsked,
                          "\(held): set up wrong: the client in hand was meant to stay, and to be written to")
            world.problem = Self.left
            await first.letGo()
            let came = await playing.value

            XCTAssertEqual(came, .notDone(RecorderDriver.anotherAnswered), held)
            expectEqual(await first.actions, asked, "\(held): something more was sent on the client in hand")
            XCTAssertEqual(world.problem, Self.left, "\(held): the play wrote on the newcomer's line")
            XCTAssertFalse(link.facts.needsPower, "\(held): an offer to turn the newcomer on was put up")
        }
    }

    /// The same newcomer, heard on the client the play goes by while the recorder is being turned on and has not
    /// come on yet: while the power is out, and while the first look at the power state is out and then answered
    /// that the recorder is in network standby still. The wait for the power ends there, at the let-go, rather than
    /// asking whatever answers at the address now whether it has come on for as long as the wait is given (a second
    /// here, which it would use up asking): nothing more is sent, the play says that another recorder answered, the
    /// line is left alone, and no offer to turn anybody on is put up.
    func testAPlayWaitingForThePowerStopsWaitingOnceAnotherIsHeardOnItsOwnClient() async throws {
        let newcomer = try XCTUnwrap(Discovery.parseDescription(try Vectors.descriptionXML(udn: Self.anotherUDN),
                                                                host: Stub.host, location: "", via: "test"))
        let cases = [("X_PowerControl", ["X_PlayControlTitle", "X_PowerControl"]),
                     ("X_GetPlayStatus", ["X_PlayControlTitle", "X_PowerControl", "X_GetPlayStatus"])]
        for (held, asked) in cases {
            let (world, driver, first) = try await Self.playing([
                "X_PlayControlTitle": [Stub.fault("880"), Stub.soap("X_PlayControlTitle")],
                "X_PowerControl": [Self.poweredOn],
                "X_GetPlayStatus": [Stub.soap("X_GetPlayStatus", result: Self.playStatus("PowerInternalOn"))],
            ], limit: 1)
            let link = try XCTUnwrap(driver.link)
            addTeardownBlock { await first.letGo() }
            await first.holdTheNext(held)
            let title = try await Self.title()
            let playing = Task { await driver.play(title, "play") }
            try await first.whenHeld()
            let inHand = try XCTUnwrap(link.client as? RecorderClient)
            XCTAssertEqual(link.session.described(newcomer, heardBy: inHand), .another, held)
            XCTAssertTrue(link.client === inHand && driver.canBeAsked,
                          "\(held): set up wrong: the client in hand was meant to stay, and to be written to")
            world.problem = Self.left
            await first.letGo()
            let came = await playing.value

            XCTAssertEqual(came, .notDone(RecorderDriver.anotherAnswered), held)
            expectEqual(await first.actions, asked, "\(held): the wait for the power went on on the client in hand")
            XCTAssertEqual(world.problem, Self.left, "\(held): the play wrote on the newcomer's line")
            XCTAssertFalse(link.facts.needsPower, "\(held): an offer to turn the newcomer on was put up")
        }
    }

    /// A check by another operation that hears a fault in place of the recorder saying which it is, its ask in line
    /// behind the power that a play sends a recorder in network standby, with nobody let go of. Nothing may be sent
    /// then until a check hears the recorder say which it is (`DeviceLink.mayBeSent`), so the wait for the power ends
    /// at its next look, rather than asking the power state for as long as the wait is given (a second here, which
    /// it would use up asking): the power state is asked at most once after the power, the play is not sent again,
    /// and it is not done, saying what the check heard.
    func testAPlayWaitingForThePowerStopsWaitingOnceACheckHearsSomethingInTheRecordersPlace() async throws {
        let (world, driver, recorder) = try await Self.playing([
            "X_PlayControlTitle": [Stub.fault("880"), Stub.soap("X_PlayControlTitle")],
            "X_PowerControl": [Self.poweredOn],
            "X_GetPlayStatus": [Stub.soap("X_GetPlayStatus", result: Self.playStatus("PowerInternalOn"))],
        ], limit: 1)
        let link = try XCTUnwrap(driver.link)
        addTeardownBlock { await recorder.letGo() }
        let generation = link.generation
        await recorder.holdTheNext("X_PowerControl")
        let title = try await Self.title()
        let playing = Task {
            let came = await driver.play(title, "play")
            world.put("played")
            return came
        }
        try await recorder.whenHeld()
        let inHand = try XCTUnwrap(link.client as? RecorderClient)
        await recorder.faultWhenAskedWhoItIs()
        let check = Task { await link.check(evenIfRecent: true) }
        let inLine = await eventually { await inHand.requestsInLine == 2 }
        XCTAssertTrue(inLine, "set up wrong: the check's ask never waited behind the power")
        await recorder.holdTheNext("X_GetPlayStatus")
        await recorder.letGo()
        _ = await check.value
        let heard = try XCTUnwrap(link.heardInstead, "set up wrong: the check heard nothing in the recorder's place")
        XCTAssertEqual(link.generation, generation, "set up wrong: the recorder was let go of")
        // The play has come to its next look meanwhile, or has asked the power state once more and waits there.
        let either = await eventually { await recorder.isHolding || world.count("played") == 1 }
        XCTAssertTrue(either, "the play neither ended nor asked the power state")
        if await recorder.isHolding { await recorder.letGo() }
        let came = try await within(10, "the play never came back") { await playing.value }

        XCTAssertEqual(came, .notDone(heard.explanation))
        let asked = await recorder.actions
        XCTAssertLessThanOrEqual(asked.filter { $0 == "X_GetPlayStatus" }.count, 1,
                                 "the wait for the power went on asking whether the recorder had come on")
        XCTAssertEqual(asked.filter { $0 == "X_PlayControlTitle" }.count, 1, "the play was sent again")
    }

    // MARK: - the lists' reads, and the keyword conditions

    /// The recordings' list and the conditions', read by themselves, put up their own lines and clear the line an
    /// earlier failure left once they are in. Refused, each is said in the recorder's words, on the line and, for
    /// the conditions, in what the read hands back, with nothing handed over to keep, and the recorder kept. Met by
    /// silence, each is said as a read's silence, and loses the recorder.
    func testTheRecordingsAndTheConditionsReadRefusedOrSilentHandNothingOver() async throws {
        let recordings = "X_GetTitleList", conditions = "X_GetPrefRecSettingList"
        for answer in ["answered", "refused", "silent"] {
            var answers = try Self.everythingAnswered()
            if answer == "refused" {
                answers[recordings] = [Stub.fault("402")]
                answers[conditions] = [Stub.fault("402")]
            }
            let (world, driver, recorder) = try await Self.playing(
                answers, silentTo: answer == "silent" ? [recordings, conditions] : [])
            let link = try XCTUnwrap(driver.link)

            for list in [recordings, conditions] {
                let how = "\(list), \(answer)"
                await link.connect()
                XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")
                await recorder.forget()
                world.problem = Self.left
                let begun = world.begun.count
                var kept = 0
                let read: [RecorderRule]?, why: String?
                if list == recordings {
                    let went = await driver.titles { _, _ in kept += 1 }
                    (read, why) = (went ? [] : nil, nil)
                } else {
                    (read, why) = await driver.recorderRules()
                    kept = read == nil ? 0 : 1
                }
                let line = list == recordings ? RecorderDriver.titlesLine : RecorderDriver.conditionsLine
                XCTAssertEqual(Array(world.begun.dropFirst(begun)), [line], how)
                expectEqual(await recorder.actions.first, list, how)
                switch answer {
                case "answered":
                    XCTAssertNotNil(read, how)
                    XCTAssertEqual(kept, 1, how)
                    XCTAssertNil(world.problem, "the read that came back left an earlier failure up, \(how)")
                case "refused":
                    let refusal = RecorderError.soap(action: list, status: 500, code: "402", body: "").explanation
                    XCTAssertNil(read, how)
                    XCTAssertEqual(kept, 0, how)
                    XCTAssertEqual(world.problem, refusal, how)
                    if list == conditions { XCTAssertEqual(why, refusal, how) }
                    XCTAssertTrue(link.session.connected && !link.session.unreachable, how)
                default:
                    XCTAssertNil(read, how)
                    XCTAssertEqual(kept, 0, how)
                    XCTAssertEqual(world.problem, driver.noAnswerLine, how)
                    if list == conditions { XCTAssertEqual(why, driver.noAnswerLine, how) }
                    XCTAssertTrue(link.session.unreachable, "silence on \(list) did not lose the recorder")
                }
                XCTAssertNil(world.line, how)
                expectEqual(await recorder.actions.filter { $0 == list }.count, 1, "read more than once, \(how)")
            }
        }
    }

    /// The conditions' read turned away at its door, with no link, with a link that holds no recorder's client and
    /// with the recorder known to be away: nothing is asked, no line goes up, the line an earlier failure left
    /// stays, and the reason handed back is that the app is not connected. A read that met silence the line does
    /// not say -- a connect beside it met silence first, and the line was cleared since -- hands back the same
    /// reason in place of a sentence nobody sees.
    func testTheConditionsReadTurnedAwayOrMetBySilenceNotSaidSaysTheAppIsNotConnected() async throws {
        let alone = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let unlinked = await alone.recorderRules()
        XCTAssertNil(unlinked.list)
        XCTAssertEqual(unlinked.why, RecorderDriver.notConnected)

        let (linkedWorld, linkedDriver, _) = try Self.linked()
        let unasked = await linkedDriver.recorderRules()
        XCTAssertNil(unasked.list, "with no client")
        XCTAssertEqual(unasked.why, RecorderDriver.notConnected, "with no client")
        XCTAssertEqual(linkedWorld.events, [], "something was asked with no client")
        XCTAssertEqual(linkedWorld.begun, [], "a line went up with no client")
        XCTAssertEqual(linkedWorld.problem, Self.left)

        let (world, driver, recorder) = try await Self.playing(try Self.everythingAnswered())
        let link = try XCTUnwrap(driver.link)
        link.lost()
        let begun = world.begun.count
        let away = await driver.recorderRules()
        XCTAssertNil(away.list, "known to be away")
        XCTAssertEqual(away.why, RecorderDriver.notConnected, "known to be away")
        expectEqual(await recorder.actions, [], "a recorder known to be away was asked for its conditions")
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [], "a line went up for a recorder known to be away")
        XCTAssertEqual(world.problem, Self.left)

        await link.connect()
        XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")
        await recorder.holdTheNext("X_GetPrefRecSettingList")
        let reading = Task { await driver.recorderRules() }
        try await recorder.whenHeld()
        await recorder.sayNothingOfWhoItIs()
        await link.connect()
        XCTAssertTrue(link.session.unreachable, "the connect was meant to meet silence")
        XCTAssertNotNil(world.problem, "the connect's silence was meant to be said")
        world.problem = nil
        await recorder.sayNothing(to: "X_GetPrefRecSettingList")
        await recorder.letGo()
        let unsaid = await reading.value
        XCTAssertNil(unsaid.list)
        XCTAssertNil(world.problem, "the read's silence was said a second time")
        XCTAssertEqual(unsaid.why, RecorderDriver.notConnected)
    }

    /// A condition added is sent and the list read after it; a condition removed is read first, sent, and read
    /// again. Each is done, hands each list it read over to keep, and has one line from its start until the read
    /// after it is in: the reads have none of their own. The line an earlier failure left is still up while its
    /// first request is out, and is cleared once that has gone through.
    func testAConditionAddedOrRemovedIsReadAfterUnderItsOwnLineAlone() async throws {
        let subjects = try await Self.subjects()
        let list = "X_GetPrefRecSettingList"
        for write in [SingleWrite.add, .remove] {
            let readFirst = write.action == SingleWrite.remove.action
            let (world, driver, recorder) = try await Self.playing(try Self.everythingAnswered())
            let begun = world.begun.count
            let kept = TimesKept()
            await recorder.holdTheNext(readFirst ? list : write.action)
            let asking = Task { await write.ask(driver, subjects, kept) }
            try await recorder.whenHeld()
            XCTAssertEqual(world.line, write.line, write.name)
            XCTAssertEqual(world.problem, Self.left, "\(write.name) cleared the line on its way in")
            // The next read of the list is the one after the write.
            await recorder.holdTheNext(list)
            await recorder.letGo()
            try await recorder.whenHeld()
            XCTAssertEqual(world.line, write.line, "the read after \(write.name) put up a line of its own")
            await recorder.letGo()
            let came = await asking.value

            XCTAssertEqual(came.altered, .done(saying: nil), write.name)
            XCTAssertNil(world.problem, "\(write.name) went through and left an earlier failure up")
            XCTAssertNil(world.line, write.name)
            XCTAssertEqual(Array(world.begun.dropFirst(begun)), [write.line], write.name)
            expectEqual(await recorder.actions, (readFirst ? [list] : []) + [write.action, list], write.name)
            XCTAssertEqual(kept.count, readFirst ? 2 : 1, write.name)
            let listed = try await Self.rules().map(\.id)
            XCTAssertEqual(kept.conditions.map { $0?.map(\.id) }, Array(repeating: listed, count: kept.count),
                           "\(write.name) was not handed each list it read")
        }
    }

    /// A condition's delete goes only from the list just read: one the recorder no longer lists, and one whose
    /// number it lists with other contents than the screen showed, are not sent for. The list was read and is
    /// handed over, its read clearing the line, and the result says the condition is not in the list.
    func testAConditionNotInTheListAsShownIsNotSentFor() async throws {
        let rule = try await Self.rule()
        var gone = rule
        gone.id = rule.id + "0"
        var changed = rule
        changed.keywords += ["ほかの語"]
        for (how, asked) in [("no longer listed", gone), ("listed with other contents", changed)] {
            let (world, driver, recorder) = try await Self.playing(try Self.everythingAnswered())
            var kept = 0
            let came = await driver.removeRule(asked) { _ in kept += 1 }
            XCTAssertEqual(came, .notDone(RecorderDriver.conditionNotInList), how)
            expectEqual(await recorder.actions, ["X_GetPrefRecSettingList"], "a condition \(how) was sent for")
            XCTAssertEqual(kept, 1, how)
            XCTAssertNil(world.problem, "the read before the delete went through and left the line, \(how)")
        }
    }

    /// A condition's delete the recorder answers as holding no such condition (892) has the list read again, and
    /// silence on that read is the newer thing to say: the result and the line say that the recorder did not
    /// answer, not that the condition was not in the list, and the recorder is lost.
    func testSilenceOnTheReadAfterAConditionTheRecorderDoesNotHoldIsWhatIsSaid() async throws {
        let rule = try await Self.rule()
        var answers = try Self.everythingAnswered()
        answers["X_DeletePrefRecSetting"] = [Stub.fault("892")]
        let (world, driver, recorder) = try await Self.playing(answers)
        await recorder.sayNothing(to: "X_GetPrefRecSettingList", afterAnswering: 1)

        let came = await driver.removeRule(rule) { _ in }

        expectEqual(await recorder.actions,
                    ["X_GetPrefRecSettingList", "X_DeletePrefRecSetting", "X_GetPrefRecSettingList"])
        XCTAssertEqual(came, .notDone(driver.noAnswerLine))
        XCTAssertEqual(world.problem, driver.noAnswerLine, "the delete's answer was put over the newer silence")
        XCTAssertTrue(driver.link?.session.unreachable == true, "silence on the read after did not lose the recorder")
    }

    /// The list read after a condition added or removed is one of the conditions' reads: asked for while it is out,
    /// the conditions are read once, the read after handing over what it came to. It takes no read out as it
    /// begins, though: one asked while the write was out was asked before the write was answered, so it is waited
    /// for, and the list read again after it. Either way the write is handed the list read after it.
    func testTheListReadAfterAConditionsWriteIsOneOfItsReadsAndTakesNoEarlierOne() async throws {
        let subjects = try await Self.subjects()
        let list = "X_GetPrefRecSettingList"
        let before = try Vectors.load("xsrs.json").dictionary("recorder_rules").string("list_result")
        let none = Stub.soap(list, result: "<xsrs></xsrs>")
        for write in [SingleWrite.add, .remove] {
            let readFirst = write.action == SingleWrite.remove.action
            for readOutFirst in [false, true] {
                let how = "\(write.name), \(readOutFirst ? "a read asked while it was out" : "a read asked after it")"
                // The list the recorder answers at each read, the read after the write's alone answered with none.
                let reads = (readFirst ? 1 : 0) + (readOutFirst ? 1 : 0)
                var answers = try Self.everythingAnswered()
                answers[list] = Array(repeating: Stub.soap(list, result: before), count: reads) + [none]
                let (_, driver, recorder) = try await Self.playing(answers)
                addTeardownBlock { await recorder.letGo() }
                let kept = TimesKept()
                let noted = Noted()

                // Held at the write, but for an add with no read asked while it is out, held at the read after it.
                await recorder.holdTheNext(readOutFirst || readFirst ? write.action : list)
                let writing = Task { await write.ask(driver, subjects, kept) }
                try await recorder.whenHeld()
                if !readOutFirst, readFirst {
                    await recorder.holdTheNext(list)
                    await recorder.letGo()
                    try await recorder.whenHeld()
                }
                let reading = Task {
                    noted.begun = true
                    return await driver.recorderRules()
                }
                await eventually { noted.begun }
                // Turns for the read to have joined the one out, or to have been handed to the client.
                await aThousandTurns()
                await recorder.letGo()
                let came = await writing.value
                let read = await reading.value

                XCTAssertEqual(came.altered, .done(saying: nil), how)
                expectEqual(await recorder.actions.filter { $0 == list }.count, reads + 1,
                            readOutFirst ? "the list after the write was taken from a read asked before it, \(how)"
                                : "the conditions were read beside the list after the write, \(how)")
                XCTAssertEqual(kept.conditions.last ?? nil, [], "the write was not handed the list read after it, \(how)")
                if !readOutFirst { XCTAssertEqual(read.list, [], "the read asked after it was not handed its list, \(how)") }
            }
        }
    }
}
