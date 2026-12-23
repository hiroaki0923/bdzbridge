import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// How a delete and a change of one of the recorder's reservations end, asked of the driver itself
/// (`RecorderDriver.cancel`, `update`): what each hands back, the list with it, what the line of what went wrong
/// holds, whether the recorder is lost, and what it was asked. The app's tests ask both through the screens'
/// entries (`ReservationGateTests`), where the list handed back is seen only as the host keeps it; here, the ends
/// those do not tell apart, or do not reach. What waits for the USB slot before a change is held there
/// (`USBDiskChoiceTests`, `SlotWaitTests`). On a link of each test's own to a recorder that plays its answers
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
    /// The reservation asked about, another the recorder holds beside it, and the first as the change sends it.
    private static let target = (id: "0x9001", request: pending("サンプル劇場", eventID: 0x3121).request)
    private static let beside = (id: "0x9002", request: pending("サンプル紀行", eventID: 0x3122).request)
    private static var changed: (id: String, request: ReservationRequest) {
        var changed = target
        changed.request.qualityCode = Codes.quality["SR"]!
        return changed
    }
    /// A day before the programme, which is when a change is asked.
    private static let before = target.request.start.addingTimeInterval(-86_400)

    // MARK: - nothing sent

    /// Turned away at the door, each says why in its result with no list, asks nothing, puts no line up and leaves
    /// the line of what went wrong: the link gone; the recorder known to be away; and one that has taken this
    /// device off its list, which says where to let it in.
    func testWhatTheDoorTurnsAwayHandsBackNoList() async throws {
        for write in Write.allCases {
            let gone = RecorderDriver()
            expectEqual(await ask(write, gone, try row()), Came(result: .notDone(RecorderDriver.notConnected)))

            for refused in [false, true] {
                let what = "\(write), " + (refused ? "not registered" : "known to be away")
                let scene = try await connected()
                if refused { scene.driver.facts.needsPairing = true } else { scene.link.lost() }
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
    /// read after it fails, its sentence is the result's, and the list is the one read before the write.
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

    // MARK: - done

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
        let world = LinkWorld()
        let recorder = try PlayingRecorder([Self.list: lists, Write.delete.rawValue: [answer],
                                            Write.change.rawValue: [answer]], udn: DeviceLinkTests.udn)
        addTeardownBlock { await recorder.letGo() }
        world.devices[Stub.host] = transport ?? recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(link.canBeWrittenTo, world.problem ?? "no reason given")
        await recorder.forget()
        world.problem = Self.left
        return (world, link, driver, recorder)
    }

    private func ask(_ write: Write, _ driver: RecorderDriver, _ row: Reservation) async -> Came {
        switch write {
        case .delete:
            let came = await driver.cancel(row)
            return Came(result: came.deleted, list: came.list)
        case .change:
            let came = await driver.update(row, quality: "SR", repeating: "none", disk: nil, now: Self.before)
            return Came(result: came.altered, list: came.list)
        }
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

    private static func answer(_ rows: [(id: String, request: ReservationRequest)]) -> HTTPResponse {
        Stub.soap("X_GetRecordScheduleList", result: listing(rows), totalMatches: rows.count)
    }

    /// `rows` as a read of the list gives them.
    private static func rows(_ rows: [(id: String, request: ReservationRequest)]) throws -> [Reservation] {
        try XsrsParse.items(inResult: listing(rows)).compactMap(XsrsParse.reservation)
    }

    private static func listing(_ rows: [(id: String, request: ReservationRequest)]) -> String {
        let open = "<xsrs xmlns=\"\(Upnp.xsrsMetadataNamespace)\">", close = "</xsrs>"
        let items = rows.map {
            XsrsElements.update(id: $0.id, $0.request).replacingOccurrences(of: open, with: "")
                .replacingOccurrences(of: close, with: "")
        }
        return open + items.joined() + close
    }

    private static func fault(_ code: String, _ action: String) -> String {
        RecorderError.soap(action: action, status: 500, code: code, body: "").explanation
    }

    private static let notRegistered = RecorderError.notRegistered(as: nil).explanation
}

private extension DeviceLink {
    /// Connected to a recorder whose attach went through.
    var canBeWrittenTo: Bool { session.connected && clientIsAttached }
}
