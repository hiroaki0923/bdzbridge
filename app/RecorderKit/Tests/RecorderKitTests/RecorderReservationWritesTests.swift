import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The recorder's reservations as the reader writes to them, asked of the driver itself: how a delete and a change
/// of one it holds end (`RecorderDriver.cancel`, `update`). What each hands back, the list with it, the line on
/// screen while it is out, what the line of what went wrong holds, whether the recorder is lost, and what the
/// recorder was asked: alone, where nothing may be written, beside a check, a connect or another recorder's
/// arrival. The app's tests ask each through the screens' entries once, for the host that keeps what comes back. A
/// reservation made, and the clash check, are `RecorderReservingTests`'. What waits for the USB slot before a change
/// is held in the app's tests (`USBDiskChoiceTests`, `SlotWaitTests`) and across a connect here
/// (`RecorderDriverAcrossAConnectTests`). On a link of each test's own to a recorder that plays its answers
/// (`PlayingRecorder`).
@MainActor
final class RecorderReservationWritesTests: XCTestCase {
    private enum Write: String, CaseIterable {
        case delete = "X_DeleteRecordSchedule"
        case change = "X_UpdateRecordSchedule"
    }

    /// What a delete or a change handed back.
    private struct Came: Equatable, Sendable {
        var result: Altered?
        var list: [Reservation]?
    }

    private static let list = "X_GetRecordScheduleList"
    /// A line an earlier operation left on the screen.
    private static let left = "left by the request before"
    /// The reservation asked about, another the recorder holds beside it, and the first as the change sends it: in
    /// another mode, and repeated daily.
    private static let target = (id: "0x9001", request: pending("サンプル劇場", eventID: 0x3121).request)
    private static let beside = (id: "0x9002", request: pending("サンプル紀行", eventID: 0x3122).request)
    private static var changed: (id: String, request: ReservationRequest) {
        var changed = target
        changed.request.qualityCode = Codes.quality["SR"]!
        changed.request.repeatCode = Codes.repeatCodes["daily"]!
        return changed
    }
    /// A day before the programme, which is when a change is asked.
    private static let before = target.request.start.addingTimeInterval(-86_400)

    // MARK: - nothing sent

    /// Turned away at the door, each says why in its result with no list, asks nothing, puts no line up and leaves
    /// the line of what went wrong: the link gone; the recorder known to be away; no recorder in hand, as after the
    /// address was taken away; and one that has taken this device off its list, which says where to let it in.
    func testWhatTheDoorTurnsAwayHandsBackNoList() async throws {
        for write in Write.allCases {
            let gone = RecorderDriver()
            expectEqual(await ask(write, gone, try row()), Came(result: .notDone(RecorderDriver.notConnected)))

            for how in ["known to be away", "no recorder in hand", "not registered"] {
                let what = "\(write), \(how)"
                let refused = how == "not registered"
                let scene = try await connected()
                switch how {
                case "known to be away": scene.link.lost()
                case "no recorder in hand": scene.link.forgetTheDevice()
                default: scene.driver.facts.needsPairing = true
                }
                let begun = scene.world.begun.count

                let came = await ask(write, scene.driver, try row())

                XCTAssertEqual(came, Came(result: .notDone(refused ? Self.notRegistered : RecorderDriver.notConnected)),
                               what)
                XCTAssertEqual(scene.world.problem, Self.left, what)
                XCTAssertEqual(scene.world.begun.count, begun, "a line went up: \(what)")
                expectEqual(await scene.recorder.actions, [], what)
            }
        }
    }

    /// Nothing is written on a client that has not heard which recorder answers it, nor while the connect is
    /// waiting for the local network permission: each write says in its result that the app is not connected, or
    /// that the permission is missing, with no list, nothing asked, no line put up and the line left as it was.
    /// During a connect, its ask of who answers held, with the app still connected from the attach before; and
    /// after a first connect the recorder answered busy as it was asked which it is, with which it is neither
    /// connected nor gone. In both the list is read all the same, the second asking nothing again of who answers.
    func testNothingIsWrittenOnAClientThatHasNotHeardWhichRecorderAnswers() async throws {
        let both = try Self.rows([Self.target, Self.beside])
        /// Asks each write, a moment of `state`, saying `why`. A write that waited for the moment to pass would
        /// wait for ever, the test holding it, and so fails here.
        func turnedAway(_ scene: Scene, _ state: String, saying why: String) async throws {
            let line = scene.world.problem
            let begun = scene.world.begun.count
            let row = try row()
            for write in Write.allCases {
                let came = try await within(10, "\(write) waited, \(state)") { await self.ask(write, scene.driver, row) }
                XCTAssertEqual(came, Came(result: .notDone(why)), "\(write), \(state)")
            }
            XCTAssertEqual(scene.world.problem, line, "something was said on the line, \(state)")
            XCTAssertEqual(scene.world.begun.count, begun, "a line went up, \(state)")
        }

        // During a connect.
        var scene = try await connected()
        await scene.recorder.holdTheNext("description.xml")
        let connecting = Task { await scene.link.connect() }
        try await scene.recorder.whenHeld()
        XCTAssertTrue(scene.link.session.connected, "the attach before was meant to stand")
        try await turnedAway(scene, "during a connect", saying: RecorderDriver.notConnected)
        expectEqual(await scene.recorder.actions, ["description.xml"], "a write was sent during a connect")
        let reading = Task { await scene.driver.reservations() }
        await scene.recorder.letGo()
        await connecting.value
        expectEqual(await reading.value, both, "the list was not read during a connect")
        let asked = await scene.recorder.actions
        XCTAssertFalse(asked.contains { Write(rawValue: $0) != nil }, "a write was sent: \(asked)")

        // After a first connect answered busy.
        scene = try linked()
        await scene.recorder.beBusyWhenAskedWhoItIs()
        await scene.link.connect()
        XCTAssertFalse(scene.link.session.connected, "the recorder was meant not to have said which it is")
        XCTAssertFalse(scene.link.offline, "a recorder that answered busy was taken for gone")
        await scene.recorder.forget()
        try await turnedAway(scene, "after a first connect answered busy", saying: RecorderDriver.notConnected)
        expectEqual(await scene.recorder.actions, [], "a write was sent after a first connect answered busy")
        expectEqual(await scene.driver.reservations(), both, "the list of a recorder that answered busy was not read")
        expectEqual(await scene.recorder.actions, [Self.list], "who answers was asked again, or a write was sent")

        // While the permission is waited for.
        scene = try await connected()
        scene.world.blocked = true
        await scene.recorder.sayNothingOfWhoItIs()
        await scene.link.connect()
        XCTAssertTrue(scene.link.session.connectBlocked, "the connect was meant to wait for the permission")
        await scene.recorder.forget()
        try await turnedAway(scene, "while the permission is waited for", saying: LocalNetwork.accessNotAllowed)
        expectEqual(await scene.recorder.actions, [], "a write was sent while the permission was waited for")
    }

    /// A read before the write that did not go through ends it there with no list, under what the read left on the
    /// line: a refusal, with the recorder kept; silence, which loses it. A check inside the read that ends waiting
    /// for the local network permission leaves no line, and the result says that the permission is missing.
    func testAReadThatDidNotGoThroughHandsBackNoList() async throws {
        for write in Write.allCases {
            let refused = try await connected(lists: [Stub.fault("402")])
            var came = await ask(write, refused.driver, try row())
            XCTAssertEqual(came, Came(result: .notDone(Self.fault("402", Self.list))), "\(write)")
            XCTAssertEqual(refused.world.problem, Self.fault("402", Self.list), "\(write)")
            XCTAssertTrue(refused.link.session.connected, "\(write)")
            expectEqual(await refused.recorder.actions, [Self.list], "\(write)")

            let silent = try await connected()
            await silent.recorder.sayNothing(to: Self.list)
            came = await ask(write, silent.driver, try row())
            XCTAssertEqual(came, Came(result: .notDone(silent.driver.noAnswerLine)), "\(write)")
            XCTAssertEqual(silent.world.problem, silent.driver.noAnswerLine, "\(write)")
            XCTAssertTrue(silent.link.session.gaveUp, "\(write)")
            expectEqual(await silent.recorder.actions, [Self.list], "\(write)")

            let blocked = try await connected()
            // As a check that heard the recorder busy leaves it, so that the read's check asks who answers.
            blocked.link.heardInstead = RecorderError.busy(action: "description.xml")
            blocked.world.blocked = true
            await blocked.recorder.sayNothingOfWhoItIs()
            came = await ask(write, blocked.driver, try row())
            XCTAssertEqual(came, Came(result: .notDone(LocalNetwork.accessNotAllowed)), "\(write)")
            XCTAssertNil(blocked.world.problem, "\(write)")
            expectEqual(await blocked.recorder.actions, ["description.xml"], "\(write)")
        }
    }

    /// A change in a mode the tables do not know, for which nothing can be built to send, reads the list first,
    /// under the change's line: gone through, the result says that the mode cannot be sent, with the list read, and
    /// the read has cleared the line; turned down, the result is the read's own sentence, which is on the line,
    /// with no list. Nothing is sent either way.
    func testAChangeInAModeNobodyKnowsReadsTheListAndSendsNothing() async throws {
        let refused = Self.fault("402", Self.list)
        let cases: [(lists: [HTTPResponse], came: Came, line: String?)] = [
            ([Self.answer([Self.target, Self.beside])],
             Came(result: .notDone(RecorderDriver.notInTheTables), list: try Self.rows([Self.target, Self.beside])),
             nil),
            ([Stub.fault("402")], Came(result: .notDone(refused)), refused),
        ]
        for (lists, expected, line) in cases {
            let scene = try await connected(lists: lists)
            let begun = scene.world.begun.count
            let changed = await scene.driver.update(try row(), quality: "知らない画質", repeating: "none", disk: nil,
                                                    now: Self.before)
            XCTAssertEqual(Came(result: changed.altered, list: changed.list), expected)
            XCTAssertEqual(scene.world.problem, line)
            XCTAssertEqual(Array(scene.world.begun.dropFirst(begun)), [RecorderDriver.changingLine])
            XCTAssertNil(scene.world.line)
            expectEqual(await scene.recorder.actions, [Self.list], "a change in a mode nobody knows was sent")
        }
    }

    /// The change's door asked again of the row the read before it finds, as long after the change was asked as
    /// the read took: one the recorder now says it is recording, though the row held said it was not, and one the
    /// recorder has moved to end before then. Neither is sent; the result says why, with the list just read, and
    /// the read has cleared the line.
    func testAChangeOfARowTheReadFindsRecordingOrOverIsNotSent() async throws {
        var over = Self.target
        over.request.start = Self.before.addingTimeInterval(-86_400)
        let cases: [(name: String, listed: [(id: String, request: ReservationRequest)], adding: [String: String],
                     why: String)] = [
            ("being recorded", [Self.target, Self.beside], [Self.target.id: Self.beingRecorded],
             RecorderDriver.changeRecording),
            ("over", [over, Self.beside], [:], RecorderDriver.changeEnded),
        ]
        for (name, listed, adding, why) in cases {
            let scene = try await connected(lists: [Self.answer(listed, adding: adding)])
            let came = await ask(.change, scene.driver, try row())
            XCTAssertEqual(came, Came(result: .notDone(why), list: try Self.rows(listed, adding: adding)), name)
            XCTAssertNil(scene.world.problem, name)
            XCTAssertNil(scene.world.line, name)
            expectEqual(await scene.recorder.actions, [Self.list], "a change of a reservation \(name) was sent")
        }
    }

    /// A reservation the list just read does not have, or whose id stands there on another programme, is not sent
    /// for: the result says which, with the list just read, and the read has cleared the line.
    func testARowGoneOrOnAnotherProgrammeHandsBackTheListJustRead() async throws {
        let another = (id: Self.target.id, request: Self.beside.request)
        for write in Write.allCases {
            for (listed, why) in [([Self.beside], RecorderDriver.notInList), ([another], RecorderDriver.renumbered)] {
                let scene = try await connected(lists: [Self.answer(listed)])
                let came = await ask(write, scene.driver, try row())
                XCTAssertEqual(came, Came(result: .notDone(why), list: try Self.rows(listed)), "\(write)")
                XCTAssertNil(scene.world.problem, "\(write): \(why)")
                expectEqual(await scene.recorder.actions, [Self.list], "\(write): \(why)")
            }
        }
    }

    /// The recorder let go of while the read before the write is out: nothing is sent, no list is handed back, and
    /// the line is left. With no recorder in hand since, the result repeats what the line holds, and says that
    /// another recorder answered where it holds nothing; with another in hand, it says that whatever the line holds.
    func testALetGoWhileTheReadIsOutHandsBackNoList() async throws {
        for write in Write.allCases {
            let cases: [(line: String?, inHand: Bool, why: String)] = [
                (Self.left, false, Self.left), (nil, false, RecorderDriver.anotherAnswered),
                (Self.left, true, RecorderDriver.anotherAnswered),
            ]
            for (line, inHand, why) in cases {
                let scene = try await connected()
                let came = try await ask(write, scene, whileHeld: Self.list) {
                    scene.link.forgetTheDevice()
                    if inHand { scene.link.client = scene.driver.makeClient(for: scene.link) }
                    scene.world.problem = line
                }
                XCTAssertEqual(came, Came(result: .notDone(why)), "\(write)")
                XCTAssertEqual(scene.world.problem, line, "\(write)")
                expectEqual(await scene.recorder.actions, [Self.list], "\(write)")
            }
        }
    }

    /// The list read, but nothing to be written to the recorder by then: nothing is sent, and the list is handed
    /// back. Where a check by another operation has heard the recorder busy, the result and the line say so, and
    /// no check is made again; where a connect has put a client of its own in the link, the result says that the
    /// app is not connected, and the line, which the read cleared, does not.
    func testWhatMayNotBeSentAfterTheReadHandsBackTheListRead() async throws {
        let busy = RecorderError.busy(action: "description.xml")
        for write in Write.allCases {
            for heard in [true, false] {
                let what = "\(write), " + (heard ? "the recorder heard busy" : "a connect under way")
                let scene = try await connected()
                let came = try await ask(write, scene, whileHeld: Self.list) {
                    if heard {
                        scene.link.heardInstead = busy
                    } else {
                        scene.link.client = scene.driver.makeClient(for: scene.link)
                    }
                }
                XCTAssertEqual(came, Came(result: .notDone(heard ? busy.explanation : RecorderDriver.notConnected),
                                          list: try Self.rows([Self.target, Self.beside])), what)
                XCTAssertEqual(scene.world.problem, heard ? busy.explanation : nil, what)
                XCTAssertTrue(scene.link.session.connected, what)
                expectEqual(await scene.recorder.actions, [Self.list], what)
            }
        }
    }

    // MARK: - sent, and not done

    /// A write the recorder turns down hands back the list read before it, the refusal in the result and on the
    /// line, the recorder kept and nothing read after it: with a code, and with the 403 of one that has taken this
    /// device off its list. The same once the recorder has been let go of while it was out. A delete's 403 is put
    /// down as the want of a registration; a change's, said by the disk it named, is not.
    func testAWriteTurnedDownHandsBackTheListReadBeforeIt() async throws {
        for write in Write.allCases {
            for (answer, why, unregistered) in [(Stub.fault("402"), Self.fault("402", write.rawValue), false),
                                                (HTTPResponse(statusCode: 403), Self.notRegistered, true)] {
                for letGo in [false, true] {
                    let what = "\(write), \(answer.statusCode)" + (letGo ? ", let go of" : "")
                    let scene = try await connected(write: answer)
                    let came = try await ask(write, scene, whileHeld: write.rawValue) {
                        if letGo { scene.link.forgetTheDevice() }
                    }
                    XCTAssertEqual(came, Came(result: .notDone(why), list: try Self.rows([Self.target, Self.beside])),
                                   what)
                    XCTAssertEqual(scene.world.problem, why, what)
                    XCTAssertEqual(scene.link.session.connected, !letGo, what)
                    XCTAssertFalse(scene.link.session.gaveUp, what)
                    XCTAssertEqual(scene.driver.facts.needsPairing, unregistered && write == .delete, what)
                    expectEqual(await scene.recorder.actions, [Self.list, write.rawValue], what)
                }
            }
        }
    }

    /// Silence on a write is said as one that may have arrived, with the list read before it and nothing after it.
    /// It loses the recorder, unless that one was let go of while the write was out.
    func testAWriteMetBySilenceHandsBackTheListReadBeforeIt() async throws {
        for write in Write.allCases {
            for letGo in [false, true] {
                let what = "\(write)" + (letGo ? ", let go of" : "")
                let scene = try await connected()
                await scene.recorder.sayNothing(to: write.rawValue)
                let came = try await ask(write, scene, whileHeld: write.rawValue) {
                    if letGo { scene.link.forgetTheDevice() }
                }
                XCTAssertEqual(came, Came(result: .notDone(RecorderDriver.mayHaveArrived),
                                          list: try Self.rows([Self.target, Self.beside])), what)
                XCTAssertEqual(scene.world.problem, RecorderDriver.mayHaveArrived, what)
                XCTAssertEqual(scene.link.session.gaveUp, !letGo, what)
                expectEqual(await scene.recorder.actions, [Self.list, write.rawValue], what)
            }
        }
    }

    /// An error that is no device's, met by the write, is said as Swift describes it, in the result and on the
    /// line, with the list read before it and the recorder kept.
    func testAWriteThatFailsByNoDevicesErrorSaysItAsItIs() async throws {
        struct Odd: Error {}
        let description = try Vectors.descriptionXML(udn: DeviceLinkTests.udn)
        let list = Self.list, both = Self.answer([Self.target, Self.beside])
        for write in Write.allCases {
            let scene = try await connected(through: StubTransport { request, _ in
                if request.url.lastPathComponent == "description.xml" {
                    return HTTPResponse(statusCode: 200, body: Data(description.utf8))
                }
                let action = request.headers["SOAPACTION"] ?? ""
                if action.contains(write.rawValue) { throw Odd() }
                return action.contains(list) ? both : HTTPResponse(statusCode: 500)
            })
            let came = await ask(write, scene.driver, try row())
            XCTAssertEqual(came, Came(result: .notDone("Odd()"), list: try Self.rows([Self.target, Self.beside])),
                           "\(write)")
            XCTAssertEqual(scene.world.problem, "Odd()", "\(write)")
            XCTAssertTrue(scene.link.session.connected, "\(write)")
        }
    }

    /// A write answered that the recorder holds no such reservation (804, or 820) has the list read again. That
    /// list is handed back, the result says that the reservation was renumbered, and the line is clear. When the
    /// read after it fails, its sentence is the result's, and the list is the one read before the write: turned
    /// down, with the recorder kept, or met by silence, which loses it.
    func testAWriteOfAReservationTheRecorderDoesNotHoldReadsTheListAgain() async throws {
        for write in Write.allCases {
            for code in ["804", "820"] {
                let what = "\(write), \(code)"
                let asked = [Self.list, write.rawValue, Self.list]
                let lists = [Self.answer([Self.target, Self.beside]), Self.answer([Self.beside])]
                let read = try await connected(lists: lists, write: Stub.fault(code))
                var came = await ask(write, read.driver, try row())
                XCTAssertEqual(came, Came(result: .notDone(RecorderDriver.renumbered),
                                          list: try Self.rows([Self.beside])), what)
                XCTAssertNil(read.world.problem, what)
                XCTAssertTrue(read.link.session.connected, what)
                expectEqual(await read.recorder.actions, asked, what)

                let turnedDown = try await connected(lists: [Self.answer([Self.target, Self.beside]), Stub.fault("402")],
                                                     write: Stub.fault(code))
                came = await ask(write, turnedDown.driver, try row())
                XCTAssertEqual(came, Came(result: .notDone(Self.fault("402", Self.list)),
                                          list: try Self.rows([Self.target, Self.beside])), what)
                XCTAssertEqual(turnedDown.world.problem, Self.fault("402", Self.list), what)
                XCTAssertTrue(turnedDown.link.session.connected, what)
                XCTAssertFalse(turnedDown.link.session.gaveUp, what)
                expectEqual(await turnedDown.recorder.actions, asked, what)

                let silent = try await connected(write: Stub.fault(code))
                await silent.recorder.sayNothing(to: Self.list, afterAnswering: 1)
                came = await ask(write, silent.driver, try row())
                XCTAssertEqual(came, Came(result: .notDone(silent.driver.noAnswerLine),
                                          list: try Self.rows([Self.target, Self.beside])), what)
                XCTAssertEqual(silent.world.problem, silent.driver.noAnswerLine, what)
                XCTAssertTrue(silent.link.session.gaveUp, what)
                expectEqual(await silent.recorder.actions, asked, what)
            }
        }
    }

    /// The same answer once the list cannot be read again: another operation has met silence while the write was
    /// out, or the recorder has been let go of. That the recorder does not hold the reservation says nothing on the
    /// line and takes nothing off it: what the line holds stays there and is the result's, with the list read before
    /// the write, and nothing more is asked.
    func testAWriteOfAReservationNotHeldLeavesTheLineWhenTheListCannotBeReadAgain() async throws {
        for write in Write.allCases {
            for letGo in [false, true] {
                let what = "\(write), " + (letGo ? "let go of" : "silence met by another operation")
                let line = letGo ? Self.left : RecorderDriver.heldAfterSilence
                let scene = try await connected(write: Stub.fault("804"))
                let came = try await ask(write, scene, whileHeld: write.rawValue) {
                    if letGo {
                        scene.link.forgetTheDevice()
                        scene.world.problem = line
                    } else {
                        _ = scene.link.say(.silentAfterSending(sentence: line))
                    }
                }
                XCTAssertEqual(came, Came(result: .notDone(line),
                                          list: try Self.rows([Self.target, Self.beside])), what)
                XCTAssertEqual(scene.world.problem, line, what)
                expectEqual(await scene.recorder.actions, [Self.list, write.rawValue], what)
            }
        }
    }

    /// Silence is said once: a read of the list asked while a write is out waits behind it in the client's queue,
    /// and when the write meets silence the read meets it too. The read leaves what the write said -- that it may
    /// have arrived, which is all the reader has to go by -- where it is, hands back no list, and sends nothing
    /// more; the write hands back the list read before it, and both lines are down.
    func testAReadBehindAWriteThatMetSilenceLeavesWhatTheWriteSaid() async throws {
        for write in Write.allCases {
            let scene = try await connected()
            let row = try row()
            await scene.recorder.holdTheNext(write.rawValue)
            let asking = Task { await self.ask(write, scene.driver, row) }
            try await scene.recorder.whenHeld()
            let reading = Task { await scene.driver.reservations() }
            let client = try XCTUnwrap(scene.link.client as? RecorderClient)
            expectTrue(await eventually { await client.requestsInLine == 2 },
                       "the read was never queued behind \(write)")
            await scene.recorder.sayNothing(to: write.rawValue)
            await scene.recorder.sayNothing(to: Self.list)
            await scene.recorder.letGo()

            let came = try await within(10, "\(write) never came back") { await asking.value }
            XCTAssertEqual(came, Came(result: .notDone(RecorderDriver.mayHaveArrived),
                                      list: try Self.rows([Self.target, Self.beside])), "\(write)")
            expectNil(await reading.value, "the read behind \(write) handed back a list")
            XCTAssertEqual(scene.world.problem, RecorderDriver.mayHaveArrived,
                           "the read's silence was said over what \(write) said")
            XCTAssertTrue(scene.link.session.gaveUp, "\(write)")
            XCTAssertNil(scene.world.line, "\(write)")
            expectEqual(await scene.recorder.actions, [Self.list, write.rawValue, Self.list], "\(write)")
        }
    }

    // MARK: - beside a check, a connect

    /// After a check that heard the recorder busy with somebody else as it was asked who it is, nothing is read for
    /// a delete or a change, and nothing sent: each asks again who answers, however lately the recorder answered --
    /// busy says nothing of which recorder it is -- hears busy again through the client's tries, and says what it
    /// heard on the line and in its result, with no list; a second delete the same. And a write asked while a check
    /// is out, which is silent to it, wakes the recorder and is then turned away by the waking's attach, hearing it
    /// busy as it asks which it is: the write's read was never made, and nothing goes after a read that did not go
    /// through. What the attach said is the result's, and stays on the line.
    func testNothingIsReadOrSentForAWriteAfterACheckThatHeardTheRecorderBusy() async throws {
        let busy = RecorderError.busy(action: "description.xml").explanation
        let scene = try await connected()
        await scene.recorder.beBusyWhenAskedWhoItIs()
        expectTrue(await scene.link.ensureUp(evenIfRecent: true), "a recorder that answered busy was taken for gone")
        for write in [Write.delete, .delete, .change] {
            await scene.recorder.forget()
            scene.world.problem = Self.left
            let came = await ask(write, scene.driver, try row())
            XCTAssertEqual(came, Came(result: .notDone(busy)), "\(write)")
            XCTAssertEqual(scene.world.problem, busy, "\(write) did not say what the check heard")
            XCTAssertNil(scene.world.line, "\(write)")
            expectEqual(await scene.recorder.actions, Array(repeating: "description.xml", count: 3),
                        "\(write) was read for or sent, or did not ask again who answers")
        }
        XCTAssertTrue(scene.link.session.connected, "a recorder that answered busy was let go of")

        for write in Write.allCases {
            let world = LinkWorld()
            let recorder = try ScriptedRecorder(at: Stub.host, udn: DeviceLinkTests.udn, world: world)
            let holding = RecorderReservations([("2200", Self.target.request)], guide: Data())
            await recorder.keep(holding)
            world.devices[Stub.host] = recorder
            let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
            let link = DeviceLink(host: Stub.host, session: SessionState(mac: DeviceLinkTests.mac), driver: driver,
                                  environment: world.environment)
            link.owner = world
            await link.connect()
            XCTAssertTrue(link.canBeWrittenTo, world.problem ?? "no reason given")
            let read = await driver.reservations()
            let listed = try XCTUnwrap(read?.first, "the recorder was meant to list one")
            // The probe, the waking's ask, and the attach's with the two tries a client makes after a 503.
            await recorder.hold()
            await recorder.answerNext(.silence, .itself, .busy, .busy, .busy)
            let check = Task { await link.ensureUp(evenIfRecent: true) }
            try await RecorderDriverBench.whenHeld(recorder)
            world.events = []
            let asking = Task { await self.ask(write, driver, listed) }
            await eventually { world.line == Self.line(of: write) }
            XCTAssertEqual(world.line, Self.line(of: write), "\(write) never put its line up")
            // Turns for its read to have reached the check.
            await aThousandTurns()
            await recorder.letGo()

            expectFalse(await check.value, "the check was meant to be turned away")
            let came = await asking.value
            XCTAssertEqual(came, Came(result: .notDone(busy)), "\(write)")
            XCTAssertEqual(world.problem, busy, "\(write) wrote over what the attach said")
            XCTAssertNil(world.line, "\(write)")
            XCTAssertEqual(world.events.filter { $0.hasPrefix("ask") && !$0.hasPrefix("ask description.xml") }, [],
                           "\(write) was read for or sent")
            expectEqual(await holding.deleted, [], "\(write)")
            expectEqual(await holding.changed, [], "\(write)")
        }
    }

    /// A delete or a change whose read before it is out when a connect finds the same recorder at another address
    /// -- the router has handed it another lease -- with a client of its own. Nothing was let go of: the write goes
    /// out once, on the client the link holds after the read, and nothing more goes to the address the recorder
    /// left.
    func testAWriteGoesOutOnTheClientOfAConnectMadeWhileItsReadWasOut() async throws {
        for write in Write.allCases {
            let after = write == .delete ? [Self.beside] : [Self.changed, Self.beside]
            let scene = try await connected()
            let found = try PlayingRecorder([Self.list: [Self.answer(after)],
                                             write.rawValue: [Stub.soap("X_WriteRecordSchedule")]],
                                            udn: DeviceLinkTests.udn)
            scene.world.devices[DeviceLinkTests.moved] = found
            let row = try row()
            await scene.recorder.holdTheNext(Self.list)
            let asking = Task { await self.ask(write, scene.driver, row) }
            try await scene.recorder.whenHeld()
            let generation = scene.link.generation
            let before = scene.link.client
            scene.link.host = DeviceLinkTests.moved
            await scene.link.connect()
            XCTAssertFalse(scene.link.client === before, "the connect was meant to make a client of its own")
            XCTAssertEqual(scene.link.generation, generation, "the connect was meant to find the same recorder")
            XCTAssertTrue(scene.link.canBeWrittenTo, scene.world.problem ?? "no reason given")
            await found.forget()
            await scene.recorder.letGo()

            let came = try await within(10, "\(write) never came back") { await asking.value }
            XCTAssertEqual(came, Came(result: .done(saying: nil), list: try Self.rows(after)), "\(write)")
            expectEqual(await scene.recorder.actions, [Self.list], "\(write) went where the recorder was")
            expectEqual(await found.actions, [write.rawValue, Self.list],
                        "\(write) did not go once on the client the connect made")
        }
    }

    // MARK: - done

    /// A delete and a change are under their own line from the read before them to the read after: one line up for
    /// the whole, with no read's own beside it, so that 予約一覧を取得中 does not come up in the middle of one, and
    /// the line is down once it is over.
    func testADeleteOrAChangeIsUnderItsOwnLineThroughBothReads() async throws {
        for write in Write.allCases {
            let after = write == .delete ? [Self.beside] : [Self.changed, Self.beside]
            let scene = try await connected(lists: [Self.answer([Self.target, Self.beside]), Self.answer(after)])
            let row = try row()
            let begun = scene.world.begun.count
            await scene.recorder.holdTheNext(Self.list)
            let asking = Task { await self.ask(write, scene.driver, row) }
            for (held, next) in [("the read before it", write.rawValue), ("the write", Self.list),
                                 ("the read after it", nil)] as [(String, String?)] {
                try await scene.recorder.whenHeld()
                XCTAssertEqual(scene.world.line, Self.line(of: write), "\(write), \(held)")
                if let next { await scene.recorder.holdTheNext(next) }
                await scene.recorder.letGo()
            }

            let came = try await within(10, "\(write) never came back") { await asking.value }
            XCTAssertEqual(came, Came(result: .done(saying: nil), list: try Self.rows(after)), "\(write)")
            XCTAssertEqual(Array(scene.world.begun.dropFirst(begun)), [Self.line(of: write)], "\(write)")
            XCTAssertNil(scene.world.line, "\(write)")
            expectEqual(await scene.recorder.actions, [Self.list, write.rawValue, Self.list], "\(write)")
        }
    }

    /// A change the recorder answers as made is looked for in the list read after it, which is handed back with
    /// what it says, as a television's is: listed still in the mode it had, or on another disk than the one sent,
    /// the change is said not to show there; listed in the mode sent with the repeat it had, it is done, the repeat
    /// not being compared; not listed at all, the reader is sent to look at the recorder itself. Nothing is sent but the change and the reads either
    /// side of it, and the read after it has cleared the line.
    func testAChangeIsLookedForInTheListReadAfterIt() async throws {
        var inTheModeSent = Self.target
        inTheModeSent.request.qualityCode = Self.changed.request.qualityCode
        var onAnotherDisk = inTheModeSent
        onAnotherDisk.request.destination = RecorderDisk.usbID
        let cases: [(name: String, after: [(id: String, request: ReservationRequest)], why: String?)] = [
            ("in the mode it had", [Self.target, Self.beside], RecorderDriver.changeNotReflected),
            ("in the mode sent, the repeat as it was", [inTheModeSent, Self.beside], nil),
            ("in the mode sent, on another disk", [onAnotherDisk, Self.beside], RecorderDriver.changeNotReflected),
            ("not listed", [Self.beside], RecorderDriver.goneAfterAChange),
        ]
        for (name, after, why) in cases {
            let scene = try await connected(lists: [Self.answer([Self.target, Self.beside]), Self.answer(after)])
            let came = await ask(.change, scene.driver, try row())
            XCTAssertEqual(came, Came(result: why.map { Altered.notDone($0) } ?? .done(saying: nil),
                                      list: try Self.rows(after)), name)
            XCTAssertNil(scene.world.problem, name)
            expectEqual(await scene.recorder.actions, [Self.list, Write.change.rawValue, Self.list], name)
        }
    }

    /// A reservation of the recorder's own, which it renumbers as it reads its guide again, held under a number
    /// the recorder no longer has: it is found in the list just read by its channel, its start, its maker and its
    /// programme, and each write goes out under the number the recorder has now. The change is built from the row
    /// just read, not from the one held, whose title tells them apart.
    func testARenumberedReservationIsWrittenUnderItsNewNumberFromTheRowJustRead() async throws {
        let stale = (id: "0xdead", request: { () -> ReservationRequest in
            var request = Self.target.request
            request.title = "読んだときの題名"
            return request
        }())
        let own = [Self.target.id: Self.itsOwn, stale.id: Self.itsOwn]
        let held = try XCTUnwrap(Self.rows([stale], adding: own).first)
        for write in Write.allCases {
            let after = write == .delete ? [Self.beside] : [Self.changed, Self.beside]
            let scene = try await connected(lists: [Self.answer([Self.target, Self.beside], adding: own),
                                                    Self.answer(after, adding: own)])
            let came = await ask(write, scene.driver, held)
            XCTAssertEqual(came, Came(result: .done(saying: nil), list: try Self.rows(after, adding: own)), "\(write)")

            let actions = await scene.recorder.actions, bodies = await scene.recorder.bodies
            XCTAssertEqual(actions, [Self.list, write.rawValue, Self.list], "\(write)")
            let sent = try XCTUnwrap(actions.firstIndex(of: write.rawValue).map { bodies[$0] }, "\(write)")
            XCTAssertTrue(sent.contains(Self.target.id), "\(write) did not go under the number read: \(sent)")
            XCTAssertFalse(sent.contains(stale.id), "\(write) went under the number held: \(sent)")
            if write == .change {
                XCTAssertTrue(sent.contains(Self.target.request.title), "the change was not built from the row read")
                XCTAssertFalse(sent.contains(stale.request.title), "the change was built from the row held")
            }
        }
    }

    /// A write that went through hands back the list read after it: a delete's without the row, which a recorder a
    /// moment behind itself still lists. When that read fails, its sentence is the line's, the write is done all
    /// the same, and the list is the one read before it, without the row deleted, or with the row as it was sent.
    func testAWriteThatWentThroughHandsBackTheListReadAfterIt() async throws {
        let both = Self.answer([Self.target, Self.beside])
        for write in Write.allCases {
            let after = write == .delete ? [Self.beside] : [Self.changed, Self.beside]
            for (answer, line) in [(write == .delete ? both : Self.answer(after), nil),
                                   (Stub.fault("402"), Self.fault("402", Self.list))] as [(HTTPResponse, String?)] {
                let what = "\(write), " + (line == nil ? "read after it" : "the read after it turned down")
                let scene = try await connected(lists: [both, answer])
                let came = await ask(write, scene.driver, try row())
                XCTAssertEqual(came, Came(result: .done(saying: nil), list: try Self.rows(after)), what)
                XCTAssertEqual(scene.world.problem, line, what)
                expectEqual(await scene.recorder.actions, [Self.list, write.rawValue, Self.list], what)
            }
        }
    }

    /// A write taken by a recorder let go of while it was out is done, and leaves the line, the newcomer's. Nothing
    /// is read after it with no recorder in hand, and the list is the one read before it, with the write in it.
    func testAWriteTakenAcrossALetGoLeavesTheLine() async throws {
        for write in Write.allCases {
            let scene = try await connected()
            let came = try await ask(write, scene, whileHeld: write.rawValue) {
                scene.link.forgetTheDevice()
                scene.world.problem = Self.left
            }
            let after = write == .delete ? [Self.beside] : [Self.changed, Self.beside]
            XCTAssertEqual(came, Came(result: .done(saying: nil), list: try Self.rows(after)), "\(write)")
            XCTAssertEqual(scene.world.problem, Self.left, "\(write)")
            expectEqual(await scene.recorder.actions, [Self.list, write.rawValue], "\(write)")
        }
    }

    /// Another recorder describing itself while the write is out, and a read of the newcomer's list out by the time
    /// the write is answered: the list read after the write is read for the recorder the write was asked of, so it
    /// neither takes the newcomer's read nor comes back, and the list handed back is the one read before the write,
    /// with the write in it.
    func testTheListReadAfterAWriteAcrossALetGoIsNotTheNewcomers() async throws {
        let newcomers = [(id: "0x9001", request: pending("サンプル寄席", eventID: 0x3123).request)]
        let newcomer = try XCTUnwrap(Discovery.parseDescription(try Vectors.descriptionXML(udn: LinkPartsTests.another),
                                                                host: Stub.host, location: "", via: "test"))
        for write in Write.allCases {
            let scene = try await connected(lists: [Self.answer([Self.target, Self.beside]), Self.answer(newcomers)])
            let row = try row()
            await scene.recorder.holdTheNext(write.rawValue)
            let asking = Task { await self.ask(write, scene.driver, row) }
            try await scene.recorder.whenHeld()
            // Heard on the client the link holds, as a waking's attach hears it.
            XCTAssertEqual(scene.link.session.described(newcomer, heardBy: scene.link.client), .another)
            var begun = false
            let reading = Task {
                begun = true
                return await scene.driver.reservations()
            }
            await eventually { begun }
            await scene.recorder.letGo()

            let came = try await within(10, "\(write) never came back") { await asking.value }
            let after = write == .delete ? [Self.beside] : [Self.changed, Self.beside]
            XCTAssertEqual(came, Came(result: .done(saying: nil), list: try Self.rows(after)), "\(write)")
            expectEqual(await reading.value, try Self.rows(newcomers), "\(write)")
            expectEqual(await scene.recorder.actions, [Self.list, write.rawValue, Self.list, Self.list], "\(write)")
        }
    }

    // MARK: - the scene

    private typealias Scene = (world: LinkWorld, link: DeviceLink, driver: RecorderDriver, recorder: PlayingRecorder)

    /// A recorder connected to a moment ago that gives `lists` in turn, the last again once they run out, and
    /// answers a delete and a change with `answer`, with nothing put down yet and a line left. Or whatever answers
    /// through `transport`, where a test gives one.
    private func connected(lists: [HTTPResponse] = [answer([target, beside])],
                           write answer: HTTPResponse = Stub.soap("X_WriteRecordSchedule"),
                           through transport: (any HTTPTransport)? = nil) async throws -> Scene {
        let scene = try linked(lists: lists, write: answer, through: transport)
        await scene.link.connect()
        XCTAssertTrue(scene.link.canBeWrittenTo, scene.world.problem ?? "no reason given")
        await scene.recorder.forget()
        scene.world.problem = Self.left
        return scene
    }

    /// The same recorder and link, with nothing asked yet.
    private func linked(lists: [HTTPResponse] = [answer([target, beside])],
                        write answer: HTTPResponse = Stub.soap("X_WriteRecordSchedule"),
                        through transport: (any HTTPTransport)? = nil) throws -> Scene {
        let world = LinkWorld()
        let recorder = try PlayingRecorder([Self.list: lists, Write.delete.rawValue: [answer],
                                            Write.change.rawValue: [answer]], udn: DeviceLinkTests.udn)
        addTeardownBlock { await recorder.letGo() }
        world.devices[Stub.host] = transport ?? recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        return (world, link, driver, recorder)
    }

    private func ask(_ write: Write, _ driver: RecorderDriver, _ row: Reservation) async -> Came {
        switch write {
        case .delete:
            let came = await driver.cancel(row)
            return Came(result: came.deleted, list: came.list)
        case .change:
            let came = await driver.update(row, quality: "SR", repeating: "daily", disk: nil, now: Self.before)
            return Came(result: came.altered, list: came.list)
        }
    }

    /// The line `write` is under.
    private static func line(of write: Write) -> String {
        write == .delete ? RecorderDriver.deletingLine : RecorderDriver.changingLine
    }

    /// Asks for `write` with the recorder's next answer to `action` held, and lets it go once `meanwhile` is over.
    private func ask(_ write: Write, _ scene: Scene, whileHeld action: String,
                     _ meanwhile: () -> Void) async throws -> Came {
        let row = try row()
        await scene.recorder.holdTheNext(action)
        let asking = Task { await self.ask(write, scene.driver, row) }
        try await scene.recorder.whenHeld()
        meanwhile()
        await scene.recorder.letGo()
        return try await within(10, "\(write) never came back") { await asking.value }
    }

    /// The reservation asked about, as an earlier read of the list gave it.
    private func row() throws -> Reservation { try XCTUnwrap(Self.rows([Self.target]).first) }

    /// `rows` as the recorder lists them, each with what `adding` gives under its id put in its item as well: who
    /// made it, or that it is being recorded.
    private static func answer(_ rows: [(id: String, request: ReservationRequest)],
                               adding: [String: String] = [:]) -> HTTPResponse {
        Stub.soap("X_GetRecordScheduleList", result: listing(rows, adding: adding), totalMatches: rows.count)
    }

    /// `rows` as a read of the list gives them.
    private static func rows(_ rows: [(id: String, request: ReservationRequest)],
                             adding: [String: String] = [:]) throws -> [Reservation] {
        try XsrsParse.items(inResult: listing(rows, adding: adding)).compactMap(XsrsParse.reservation)
    }

    private static func listing(_ rows: [(id: String, request: ReservationRequest)],
                                adding: [String: String] = [:]) -> String {
        let open = "<xsrs xmlns=\"\(Upnp.xsrsMetadataNamespace)\">", close = "</xsrs>"
        let items = rows.map {
            XsrsElements.update(id: $0.id, $0.request).replacingOccurrences(of: open, with: "")
                .replacingOccurrences(of: close, with: "")
                .replacingOccurrences(of: "</item>", with: (adding[$0.id] ?? "") + "</item>")
        }
        return open + items.joined() + close
    }

    /// Made by the recorder itself, which renumbers such reservations as it reads its guide again.
    private static let itsOwn = "<reservationCreatorID>1100</reservationCreatorID>"
    /// Being recorded now, by the recorder's own flag.
    private static let beingRecorded = "<recordingFlag>1</recordingFlag>"

    private static func fault(_ code: String, _ action: String) -> String {
        RecorderError.soap(action: action, status: 500, code: code, body: "").explanation
    }

    private static let notRegistered = RecorderError.notRegistered(as: nil).explanation
}

private extension DeviceLink {
    /// Connected to a recorder whose attach went through.
    var canBeWrittenTo: Bool { session.connected && clientIsAttached }
}
