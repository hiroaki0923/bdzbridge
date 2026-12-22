import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// One waiting row sent because the reader asked for that reservation, by the recorder's driver: what its round is
/// read as, case by case, as `TVDriverTests` holds it for the television's; what a row sent again is said to be, on
/// either device; and what the recorder is asked, and the host told of the queue, on each road that sends.
@MainActor
final class OneRowTests: XCTestCase {
    private static let keptUnsent = "レコーダーに送れなかったため、予約をこの端末に保存しました。"
        + "次にレコーダーにつながったときに送ります。予約タブで削除できます。"
    private static let waitsForTheRegistration = "この端末がレコーダーに登録されていないため、予約をこの端末に保存しました。"
        + "登録が済むと、次にレコーダーにつながったときに送ります。予約タブで削除できます。"

    /// What a round for one row is read as, with no recorder: each way a round can go, and the sentence the result
    /// says for it, to the letter. The first way that fits is the answer, whatever else the round came to. A row
    /// held after silence at its create is handed back with the reason the round wrote on it.
    ///
    /// A row the round has in none of its lists, with nothing stopped, is made only where the recorder's list holds
    /// a reservation that answers for it: not one that falls short of the repeat asked, nor one the recorder made
    /// for itself. Otherwise, or with no list read, nothing is known to have been made -- or, its programme's end
    /// having passed by then, that is what is said.
    func testWhatARecordersRoundForOneRowCameToIsReadAsWhatTheReservationCameTo() {
        let driver = RecorderDriver()
        let tomorrow = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 86_400).rounded(.down))
        let row = pending("サンプル劇場", eventID: 0x3121, start: tomorrow)
        let other = pending("サンプル紀行", eventID: 0x3122, start: tomorrow + 7200)
        let refusal = "この局は録画できません"
        let silence = "予約の登録中にレコーダーの応答がなくなりました。届いている場合もあるため、"
            + "自動では送り直しません。予約一覧で確かめ、届いていなければ「もう一度送る」を選んでください。"
        let passedOver = "レコーダーがほかの操作中かスタンバイ中で受け付けなかったため、予約をこの端末に保存しました。"
            + "次にレコーダーにつながったときに送ります。予約タブで削除できます。"
        let tooMany = "レコーダーの予約が多いため、この予約が届いているか一覧で確かめられませんでした。送っていません。"
            + "レコーダー本体の予約一覧で確かめ、届いていなければ、この送信待ちの予約を削除してから番組表で予約し直してください。"
        let unread = "レコーダーの予約一覧を読めなかったため、この予約が届いているか確かめられませんでした。"
            + "送っていません。少し待ってから、もう一度送ってください。"
        let over = "この番組は放送が終わっているため、予約していません。"
        let unconfirmed = "予約できたか確かめられませんでした。予約タブで確かめてください。"
        var refused = row, silent = row, daily = row
        refused.problem = refusal
        silent.problem = silence
        daily.request.repeatCode = "d"
        let listed = [Self.reservation(for: row)], without = [Self.reservation(for: other)]
        let itsOwn = [Self.reservation(for: row, creator: "1100")]
        func round(sent: [PendingReservation] = [], expired: [PendingReservation] = [],
                   refused: [PendingReservation] = [], deferred: [PendingReservation] = [],
                   held: [PendingReservation] = [], alreadyThere: [PendingReservation] = [],
                   stopped: SendingStop? = nil) -> PendingQueue.Outcome {
            PendingQueue.Outcome(slot: .recorder, sent: sent, expired: expired, refused: refused,
                                 deferred: deferred, held: held, alreadyThere: alreadyThere, stopped: stopped)
        }
        let cases: [(name: String, row: PendingReservation, round: PendingQueue.Outcome, list: [Reservation]?,
                     comes: Reserved)] = [
            ("made", row, round(sent: [row]), listed, .made(saying: nil)),
            ("found there", row, round(alreadyThere: [row]), listed,
             .made(saying: "レコーダーにはこの番組の予約がすでにありました。")),
            ("refused now", row, round(refused: [refused]), nil, .waiting(refused, saying: refusal)),
            ("held with a reason", row, round(held: [refused]), nil, .waiting(refused, saying: refusal)),
            ("its programme over", row, round(expired: [row]), nil, .notDone(over)),
            ("passed over", row, round(deferred: [row]), nil, .waiting(row, saying: passedOver)),
            ("passed over, and the round stopped", row, round(deferred: [row], stopped: .needsPairing), nil,
             .waiting(row, saying: passedOver)),
            ("held, and the round stopped", row, round(held: [refused], stopped: .silent(afterSending: true)), nil,
             .waiting(refused, saying: refusal)),
            ("silence at the create", row, round(stopped: .silent(afterSending: true)), nil,
             .waiting(silent, saying: silence)),
            ("silence before the create", row, round(stopped: .silent(afterSending: false)), nil,
             .waiting(row, saying: Self.keptUnsent)),
            ("silence before the create of a row held after silence", silent,
             round(stopped: .silent(afterSending: false)), nil, .waiting(silent, saying: driver.whyNotConnected)),
            ("the client retired", row, round(stopped: .letGo), nil, .waiting(row, saying: Self.keptUnsent)),
            ("the registration wanted", row, round(stopped: .needsPairing), nil,
             .waiting(row, saying: Self.waitsForTheRegistration)),
            ("a list too long to say", silent, round(stopped: .notKnownThere(listRead: true)), nil,
             .waiting(silent, saying: tooMany)),
            ("a list not read", silent, round(stopped: .notKnownThere(listRead: false)), nil,
             .waiting(silent, saying: unread)),
            ("stopped, and listed all the same", row, round(stopped: .silent(afterSending: false)), listed,
             .waiting(row, saying: Self.keptUnsent)),
            ("gone from the queue, and listed", row, round(), listed, .made(saying: nil)),
            ("gone, and listed once where a repeat was asked", daily, round(), listed, .notDone(unconfirmed)),
            ("gone, and the recorder's own listed", row, round(), itsOwn, .notDone(unconfirmed)),
            ("gone, and not listed", row, round(), without, .notDone(unconfirmed)),
            ("gone, and no list read", row, round(), nil, .notDone(unconfirmed)),
            ("gone, another row made", row, round(sent: [other]), without, .notDone(unconfirmed)),
        ]
        for (name, row, round, list, comes) in cases {
            XCTAssertEqual(driver.reserved(row, by: round, listing: list), comes, name)
        }
        XCTAssertEqual(driver.reserved(row, by: round(), listing: without, now: row.request.end),
                       .notDone(unconfirmed), "gone, and not listed, at its end")
        XCTAssertEqual(driver.reserved(row, by: round(), listing: without, now: row.request.end + 1), .notDone(over),
                       "gone, and over by then")
        driver.facts.needsPairing = true
        XCTAssertEqual(driver.reserved(row, by: round(stopped: .silent(afterSending: false)), listing: nil),
                       .waiting(row, saying: Self.waitsForTheRegistration), "not sent, the registration wanted")
    }

    /// A row whose round never ran, or came back empty with the row in the queue still, as one whose read of the
    /// queue failed does: it was not sent, and waits, whatever the list holds. With a reason on it as the queue has
    /// it, why it was not sent is that the app is not connected. Gone from the queue, it is answered by the list.
    func testARecordersRowThatWaitsAfterAnEmptyRoundWasNotSent() async throws {
        let driver = RecorderDriver()
        let store = try temporaryStore()
        let tomorrow = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 86_400).rounded(.down))
        let row = pending("サンプル劇場", eventID: 0x3121, start: tomorrow)
        var held = row
        held.problem = RecorderDriver.heldAfterSilence
        let listed = [Self.reservation(for: row)], empty = PendingQueue.Outcome(slot: .recorder)

        expectEqual(await driver.came(row, (nil, nil), from: store), .waiting(row, saying: Self.keptUnsent))
        expectEqual(await driver.came(row, (empty, listed), from: store), .made(saying: nil), "gone from the queue")
        try await store.queue(row)
        expectEqual(await driver.came(row, (empty, listed), from: store), .waiting(row, saying: Self.keptUnsent))
        try await store.setPendingProblem(row.id, held.problem)
        expectEqual(await driver.came(row, (empty, listed), from: store),
                    .waiting(held, saying: driver.whyNotConnected))
    }

    /// The device's list is read after a round that made the row, found it there or saw nothing of it; not after one
    /// that left it waiting or dropped it, nor after one that stopped, whatever stopped it, nor from a device that
    /// can no longer be asked.
    func testTheListIsReadOnlyAfterARoundThatLeavesNothingOfTheRowWaiting() async throws {
        let (_, _, driver, link) = try await connected()
        let row = pending("サンプル劇場", eventID: 0x3121), other = pending("サンプル紀行", eventID: 0x3122)
        func reads(_ round: PendingQueue.Outcome) -> Bool { driver.readsTheList(after: round, for: row.id, on: link) }
        let empty = PendingQueue.Outcome(slot: .recorder)
        let read = [empty, .init(slot: .recorder, sent: [row]), .init(slot: .recorder, alreadyThere: [row]),
                    .init(slot: .recorder, refused: [other])]
        for round in read { XCTAssertTrue(reads(round), "\(round)") }
        for round in [.init(slot: .recorder, expired: [row]), .init(slot: .recorder, refused: [row]),
                      .init(slot: .recorder, deferred: [row]), .init(slot: .recorder, held: [row])]
            as [PendingQueue.Outcome] {
            XCTAssertFalse(reads(round), "\(round)")
        }
        for stop in [.silent(afterSending: true), .silent(afterSending: false), .needsPairing, .saysNothing, .letGo,
                     .cannotRecord(reason: TVDriver.diskNotFound), .notKnownThere(listRead: true)] as [SendingStop] {
            XCTAssertFalse(reads(.init(slot: .recorder, stopped: stop)), "\(stop)")
        }
        driver.facts.needsPairing = true
        for round in read { XCTAssertFalse(reads(round), "not to be asked: \(round)") }
    }

    /// A row kept with a sentence a reservation just asked for is kept with is said, sent again, to be left on the
    /// phone, in that sentence's own; any other answer is as it came.
    func testARowSentAgainIsSaidToBeLeftInEachSentencesOwn() {
        let row = pending("サンプル劇場")
        for (kept, still) in [(RecorderDriver.keptUnsent, RecorderDriver.stillKeptUnsent),
                              (RecorderDriver.waitsPassedOver, RecorderDriver.stillPassedOver),
                              (RecorderDriver.waitsForTheRegistration, RecorderDriver.stillWaitsForTheRegistration)] {
            XCTAssertEqual(RecorderDriver.sentAgain(.waiting(row, saying: kept)), .waiting(row, saying: still))
        }
        for (kept, still) in [(TVDriver.waitsNotConnected, TVDriver.stillWaitsNotConnected),
                              (TVDriver.waitsForTheRegistration, TVDriver.stillWaitsForTheRegistration),
                              (TVDriver.waitsForTheDisk, TVDriver.stillWaitsForTheDisk),
                              (TVDriver.waitsUnanswered, TVDriver.stillWaitsUnanswered)] {
            XCTAssertEqual(TVDriver.sentAgain(.waiting(row, saying: kept)), .waiting(row, saying: still))
        }
        for came in [nil, .made(saying: nil), .wouldStop(row), .waiting(row, saying: "この局は録画できません"),
                     .notDone(RecorderDriver.keptUnsent)] as [Reserved?] {
            XCTAssertEqual(RecorderDriver.sentAgain(came), came)
            XCTAssertEqual(TVDriver.sentAgain(came), came)
        }
    }

    /// What the recorder is asked, and when the host is told that the queue may have changed, on each road that
    /// sends: a sending of what waits, told as the queue is looked at and after the round, its list read by whoever
    /// asked; a row sent again, told besides as its reason is taken off, with the list read after its round; and a
    /// reservation, told as its row is kept, as it is sent and after its round, with the list read after it. One
    /// known to be kept for the next connect is told once. A television's reservation kept tells the host nothing.
    func testWhatIsAskedAndToldOnEachRoadThatSends() async throws {
        let list = "ask XSRS", told = "queue written"
        let program = Self.programme()
        let sent: [(road: Road, events: [String])] = [
            (.whatWaits, [told, list, list, told]),
            (.aRowSentAgain, [told, told, list, list, told, list]),
            (.aReservation, [told, told, list, list, told, list]),
        ]
        for (road, events) in sent {
            let (world, store, driver, link) = try await connected()
            defer { withExtendedLifetime(link) {} }
            let row = try XCTUnwrap(Self.row(for: program))
            if road != .aReservation { try await store.queue(row) }
            world.events = []

            switch road {
            case .whatWaits: _ = await driver.sendWhatWaits()
            case .aRowSentAgain: _ = await driver.resend(row)
            case .aReservation:
                _ = await driver.reserve(program, quality: "DR", repeating: "none", disk: RecorderDisk.internalID)
            }

            XCTAssertEqual(world.events.map { $0.replacingOccurrences(of: " at \(Stub.host)", with: "") }, events,
                           "\(road)")
            expectEqual(try await store.pendingReservations(), [], "\(road)")
        }

        let world = LinkWorld()
        let store = try temporaryStore()
        world.cache = store
        let recorders = RecorderDriver()
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: recorders,
                              environment: world.environment)
        link.owner = world
        let kept = await recorders.reserve(program, quality: "DR", repeating: "none", disk: RecorderDisk.internalID)
        expectEqual(try await store.pendingReservations().map { .waiting($0, saying: Self.keptUnsent) }, [kept.reserved])
        XCTAssertEqual(world.events, [told])

        world.events = []
        let televisions = TVDriver(credentials: MemoryTVCredentials(), nickname: "RecBridge", inFront: { true })
        let toTheTelevision = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: televisions,
                                         environment: world.environment)
        toTheTelevision.owner = world
        for came in [await televisions.reserve(program, repeating: "none"),
                     await televisions.reserveToWatch(program)] {
            guard case .waiting = came.reserved else { return XCTFail("not kept: \(came.reserved)") }
        }
        expectEqual(try await store.pendingReservations().map(\.kind.rawValue).sorted(), ["recording", "recording",
                                                                                          "viewing"])
        XCTAssertEqual(world.events, [])
    }

    // MARK: - the scene

    /// The roads that send a waiting row.
    private enum Road {
        case whatWaits, aRowSentAgain, aReservation
    }

    /// A recorder that holds nothing, connected to a moment ago, and the world and the cache its driver sends from.
    /// The link is handed back with the driver, which holds it weakly.
    private func connected() async throws -> (LinkWorld, GuideStore, RecorderDriver, DeviceLink) {
        let world = LinkWorld()
        let store = try temporaryStore()
        world.cache = store
        let recorder = try ScriptedRecorder(at: Stub.host, udn: DeviceLinkTests.udn, world: world)
        await recorder.keep(RecorderReservations([], guide: Data()))
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")
        return (world, store, driver, link)
    }

    /// A reservation of `row` as the recorder lists it, made by an app unless said.
    private static func reservation(for row: PendingReservation, creator: String = "2200") -> Reservation {
        Reservation(id: "1", title: row.request.title, start: row.request.start, durationSec: row.request.durationSec,
                    repeatCode: row.request.repeatCode, broadcastingType: row.request.broadcastingType,
                    serviceID: row.request.serviceID, eventID: row.request.eventID,
                    qualityCode: row.request.qualityCode, recording: false, conflict: false,
                    destination: row.request.destination, creator: creator)
    }

    /// A programme of the guide two hours from now, at a whole second.
    private static func programme() -> GuideProgramRow {
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 7200).rounded(.down))
        return GuideProgramRow(broadcasting: "td", serviceID: 0x400, serviceName: "サンプルテレビ", eventID: 0x3121,
                               start: start, end: start + 1800, title: "サンプル劇場", summary: "", extended: "",
                               genres: [], copyControl: 0, parental: 0, isReference: false,
                               referenceServiceID: nil, referenceEventID: nil)
    }

    private static func row(for program: GuideProgramRow) -> PendingReservation? {
        ReservationRequest(program: program, quality: "DR", repeating: "none").map {
            PendingReservation(request: $0, serviceName: program.serviceName, queuedAt: program.start - 7200)
        }
    }
}
