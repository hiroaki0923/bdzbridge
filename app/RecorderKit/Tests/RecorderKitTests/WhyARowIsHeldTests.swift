import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// Why a waiting row is held, kept beside the sentence that says so (`PendingReservation.Hold`): for another
/// recorder, after silence at its create, or for what it would stop from recording. Everything decided by why a
/// row is held reads the hold, never the sentence: a cache a released build left has its rows' holds found from
/// the words those builds wrote, once, as the column is added; a row of the first two holds shows today's
/// wording from the time the cache opens; a sentence with no hold is a refusal, whatever its letters; and the
/// hold is written and taken off with its sentence at every write.
@MainActor
final class WhyARowIsHeldTests: XCTestCase {
    // MARK: - the words the released builds wrote

    /// What 0.4 to 0.6 wrote on a recorder's row held for another recorder, and on one whose create met silence,
    /// letter for letter; no earlier build wrote either on a row, and no build has written them in other words.
    /// Typed out here, since this is their own test.
    private static let releasedForAnotherRecorder = "別のレコーダーに切り替わったため、送らずに残しています。"
        + "「もう一度送る」を選ぶと、いまのレコーダーに送ります。"
    private static let releasedAfterSilence = "予約の登録中にレコーダーの応答がなくなりました。届いている場合もあるため、"
        + "自動では送り直しません。予約一覧で確かめ、届いていなければ「もう一度送る」を選んでください。"
    /// What they wrote on a television's row held for what it would stop from recording: the recordings named
    /// after the words every such reason begins with, and the sentence that says how to make it all the same.
    private static let releasedWouldStop = "この予約を入れると、次の予約は録画されません: "
        + "「サンプル寄席」（サンプル放送 10/23 22:00）、視聴予約「サンプル番組」（サンプルテレビ 10/23 21:00）。"
        + "「もう一度送る」を選ぶと、それでも予約します。"

    /// The queue's table as 0.4 to 0.6 left it: the table up to 0.3.1 with the device and the disk added, as
    /// they added them, and the statement they queue with.
    private static let queueTableBeforeHolds = [
        """
        CREATE TABLE pending_reservations (
          id TEXT PRIMARY KEY, title TEXT NOT NULL, start INTEGER NOT NULL, duration_sec INTEGER NOT NULL,
          repeat_code TEXT NOT NULL, bt INTEGER NOT NULL, service_id INTEGER NOT NULL, service_name TEXT NOT NULL,
          quality_code INTEGER NOT NULL, event_id INTEGER, queued_at INTEGER NOT NULL, problem TEXT)
        """,
        "ALTER TABLE pending_reservations ADD COLUMN target TEXT NOT NULL DEFAULT 'recorder'",
        "ALTER TABLE pending_reservations ADD COLUMN destination TEXT NOT NULL DEFAULT 'HDD'",
    ]
    private static let queuedBeforeHolds = """
    INSERT OR REPLACE INTO pending_reservations
      (id, title, start, duration_sec, repeat_code, bt, service_id, service_name, quality_code, event_id,
       queued_at, problem, target, destination)
    VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)
    """

    /// A cache as one of those builds left it, with what it queued: all else as it is made today. The
    /// connection is handed back for the test to look at the table with.
    private func cacheFromBeforeHolds(at path: String,
                                      queued rows: [(id: String, problem: String?, target: DeviceSlot)]) throws
        -> Sqlite {
        _ = try GuideStore(path: path)
        let db = try Sqlite(path: path)
        try db.execute("DROP TABLE pending_reservations")
        for statement in Self.queueTableBeforeHolds { try db.execute(statement) }
        let nine = 1_790_000_000
        for (index, row) in rows.enumerated() {
            let programme = 12_570 + index
            try db.run(Self.queuedBeforeHolds, [.text(row.id), "サンプル番組", .integer(nine + index * 3600), 1800, "1", 2,
                                                1064, "サンプルテレビ", 240, .integer(programme),
                                                .integer(nine - 86_400), SqlValue(row.problem),
                                                .text(row.target.rawValue), "HDD"])
        }
        return db
    }

    /// What the table holds of each row, by id: its sentence and its hold, as stored, an empty text for none.
    private func stored(_ db: Sqlite) throws -> [String: [String]] {
        let rows = try db.query("SELECT id, problem, hold FROM pending_reservations") {
            ($0.string("id"), [$0.string("problem"), $0.string("hold")])
        }
        return Dictionary(uniqueKeysWithValues: rows)
    }

    /// A cache as a released build left it, its queue holding a row for each of the three holds in the words that
    /// build wrote, a refusal of each device's, and a row with no reason. Opened by this build, every row is there as
    /// it was, the recorder's now with their device in front of their ids, and each of the three is held for what its
    /// words said, the others for nothing: the refusals are refusals, the row with no reason not held. Opened again,
    /// nothing changes. A row is known by its device as well as its words, as a released build wrote them: the words
    /// a television's row was held with for what it would stop, on a recorder's, are a refusal there.
    func testACacheAReleasedBuildLeftKnowsWhyEachOfItsRowsIsHeld() async throws {
        let path = temporaryPath()
        let rows: [(id: String, problem: String?, target: DeviceSlot)] = [
            ("2/1064/12570", Self.releasedForAnotherRecorder, .recorder),
            ("2/1064/12571", Self.releasedAfterSilence, .recorder),
            ("tv|2/1064/12572", Self.releasedWouldStop, .tv),
            ("2/1064/12573", "この局は録画できません", .recorder),
            ("tv|2/1064/12574", "テレビのチャンネル一覧にこの局が見つかりませんでした。", .tv),
            ("2/1064/12575", nil, .recorder),
            ("2/1064/12576", Self.releasedWouldStop, .recorder),
        ]
        let held: [String: PendingReservation.Hold?] = [
            "recorder|2/1064/12570": .forAnotherRecorder, "recorder|2/1064/12571": .afterSilence,
            "tv|2/1064/12572": .forWhatItWouldStop, "recorder|2/1064/12573": nil, "tv|2/1064/12574": nil,
            "recorder|2/1064/12575": nil, "recorder|2/1064/12576": nil,
        ]
        let db = try cacheFromBeforeHolds(at: path, queued: rows)
        let ids = rows.map { $0.target == .recorder ? "recorder|" + $0.id : $0.id }

        for opening in ["opened", "opened again"] {
            let waiting = try await GuideStore(path: path).pendingReservations()

            XCTAssertEqual(waiting.map(\.id), ids, "a row was lost or moved: \(opening)")
            XCTAssertEqual(waiting.map(\.problem), rows.map(\.problem), "a sentence changed: \(opening)")
            XCTAssertEqual(waiting.map(\.target), rows.map(\.target), opening)
            XCTAssertEqual(Dictionary(uniqueKeysWithValues: waiting.map { ($0.id, $0.hold) }), held, opening)
        }
        // As the table keeps them: the hold of a row with none is no text.
        XCTAssertEqual(try stored(db)["recorder|2/1064/12570"]?.last, "another_recorder")
        XCTAssertEqual(try stored(db)["recorder|2/1064/12573"]?.last, "")
    }

    // MARK: - a row of the first two holds in other words

    /// What a row of the first two holds that the phone keeps in other words than today's -- as a later
    /// rewording would leave one -- comes to. Before the cache is opened again: held for another recorder, it is
    /// counted on the strip and in no round taken out of the queue as found on the recorder; held after silence,
    /// it is counted by the run with no screen, and sending it again is the reader's consent, so that on a list
    /// that cannot be known to be whole it is not sent and keeps its reason and its hold. Once the cache has
    /// been opened, both say today's words, and the hold is as it was. A television's reason, which names what
    /// it would stop, stays as it was written, and so does a refusal.
    func testAHeldRowInOtherWordsIsHeldAsItsHoldSaysAndShowsTodaysWordsOnceTheCacheOpens() async throws {
        let path = temporaryPath()
        let store = try GuideStore(path: path)
        let now = Date(timeIntervalSince1970: 1_789_990_000)
        let another = pending("朝の番組", eventID: 0x3101, start: now + 3600, problem: "前の言い方の、別のレコーダー",
                              hold: .forAnotherRecorder)
        let silence = pending("昼の番組", eventID: 0x3102, start: now + 7200, problem: "前の言い方の、応答なし",
                              hold: .afterSilence)
        let clash = pending("夜の番組", eventID: 0x3103, start: now + 10_800, problem: Self.releasedWouldStop,
                            hold: .forWhatItWouldStop, target: .tv)
        let refused = pending("深夜の番組", eventID: 0x3104, start: now + 14_400, problem: "この局は録画できません")
        for row in [another, silence, clash, refused] { try await store.queue(row) }
        let rows = try await store.pendingReservations()
        XCTAssertEqual(rows, [another, silence, clash, refused])
        // A row that goes, so that a round opens and looks at the recorder's list.
        let free = pending("早朝の番組", eventID: 0x3100, start: now + 600)
        try await store.queue(free)

        let inTodaysWords = pending("朝の番組", eventID: 0x3101, problem: RecorderDriver.heldForAnotherRecorder,
                                    hold: .forAnotherRecorder)
        XCTAssertNotNil(RecorderDriver.heldBack(in: rows), "a row held for another recorder was not counted")
        XCTAssertEqual(RecorderDriver.heldBack(in: rows), RecorderDriver.heldBack(in: [inTodaysWords]))
        let told = RecorderDriver.tells(.init(slot: .recorder, sent: [free], held: [silence]), naming: nil)
        XCTAssertNotEqual(told, RecorderDriver.tells(.init(slot: .recorder, sent: [free]), naming: nil),
                          "a row held after silence was not counted with no screen")

        // The recorder holds the reservation of the row held for another recorder already.
        let list = Stub.soap("X_GetRecordScheduleList", result: Self.list(of: [another]), totalMatches: 1)
        let transport = StubTransport { request, _ in
            request.headers["SOAPACTION"]?.contains("#X_GetRecordScheduleList") == true ? list : Self.created
        }
        let round = await PendingQueue.flush(client: RecorderClient(host: Stub.host, transport: transport),
                                             store: store, now: now)
        XCTAssertEqual(round.sent, [free])
        XCTAssertEqual(round.alreadyThere, [], "a row held for another recorder was taken for this one's")
        XCTAssertEqual(round.held.map(\.id), [another.id, silence.id, refused.id])
        expectEqual(try await store.pendingReservations().map(\.id), [another.id, silence.id, clash.id, refused.id])

        // Sent again from the screens, which take the clock as it is.
        let (world, recorder, driver, link) = try await connected(listing: 200)
        defer { withExtendedLifetime(link) {} }
        let toSend = pending("昼の番組", eventID: 0x3102, start: Self.tomorrow(), problem: silence.problem,
                             hold: .afterSilence)
        try await world.cache?.queue(toSend)
        let came = await driver.resend(toSend).came
        XCTAssertEqual(came, .waiting(toSend, saying: RecorderDriver.notKnownThere),
                       "the row held after silence was not sent with the reader's consent")
        expectEqual(await recorder.made.count, 0, "a row sent with the reader's consent went on a list of 200")
        expectEqual(try await world.cache?.pendingReservations(), [toSend])

        _ = try GuideStore(path: path)
        let opened = try await store.pendingReservations()
        XCTAssertEqual(opened.map(\.problem), [RecorderDriver.heldForAnotherRecorder, RecorderDriver.heldAfterSilence,
                                               Self.releasedWouldStop, "この局は録画できません"])
        XCTAssertEqual(opened.map(\.hold), [.forAnotherRecorder, .afterSilence, .forWhatItWouldStop, nil])
        // The consent the queue matches by its letters is matched by today's words.
        let none = Stub.soap("X_GetRecordScheduleList", result: Self.list(of: []), totalMatches: 0)
        let whole = StubTransport { request, _ in
            request.headers["SOAPACTION"]?.contains("#X_GetRecordScheduleList") == true ? none : Self.created
        }
        let consented = await PendingQueue.flush(
            client: RecorderClient(host: Stub.host, transport: whole), store: store,
            consenting: [silence.id: RecorderDriver.heldAfterSilence], only: silence.id, now: now)
        XCTAssertEqual(consented.sent.map(\.id), [silence.id], "the consent to today's words was not taken")
    }

    // MARK: - a sentence with no hold

    /// A row whose sentence has no hold is held as a refusal is, whatever its letters: a refusal's, and rows
    /// with the very letters of the three holds and none of them -- as an earlier build put over this one would
    /// write them, or a device's refusal that happened to read so. None is counted as held for another
    /// recorder, nor after silence; a television's is not one that asks before it is made, and its round's
    /// answer is that it waits with its reason; a recorder's found on the recorder leaves the queue as there;
    /// and sending one again takes its reason off and sends it, with no consent, on a list of 200 too. Opened
    /// again, the cache gives none of them a hold: the words of a released build are looked for once, as the
    /// column is added.
    func testASentenceWithNoHoldIsARefusalWhateverItsLetters() async throws {
        let path = temporaryPath()
        let store = try GuideStore(path: path)
        let now = Date(timeIntervalSince1970: 1_789_990_000)
        let refusal = pending("朝の番組", eventID: 0x3101, start: now + 3600, problem: "この局は録画できません")
        let another = pending("昼の番組", eventID: 0x3102, start: now + 7200,
                              problem: RecorderDriver.heldForAnotherRecorder)
        let silence = pending("夜の番組", eventID: 0x3103, start: now + 10_800, problem: RecorderDriver.heldAfterSilence)
        let clash = pending("深夜の番組", eventID: 0x3104, start: now + 14_400, problem: Self.releasedWouldStop,
                            target: .tv)
        let rows = [refusal, another, silence, clash]
        for row in rows { try await store.queue(row) }
        // A row that goes, so that a round opens and looks at the recorder's list.
        let free = pending("早朝の番組", eventID: 0x3100, start: now + 600)
        _ = try GuideStore(path: path)
        let opened = try await store.pendingReservations()
        XCTAssertEqual(opened, rows)
        XCTAssertEqual(opened.map(\.hold), [nil, nil, nil, nil])

        XCTAssertNil(RecorderDriver.heldBack(in: opened), "a refusal was counted as held for another recorder")
        XCTAssertEqual(RecorderDriver.tells(.init(slot: .recorder, sent: [free], held: opened), naming: nil),
                       RecorderDriver.tells(.init(slot: .recorder, sent: [free]), naming: nil),
                       "a refusal was counted as held after silence")
        XCTAssertNil(clash.question, "a refusal asks before it is made")
        let television = TVDriver(credentials: MemoryTVCredentials(), nickname: "RecBridge", inFront: { true })
        let comes = television.reserved(clash, by: .init(slot: .tv, refused: [clash]), listing: nil)
        XCTAssertEqual(comes, .waiting(clash, saying: Self.releasedWouldStop))

        let list = Stub.soap("X_GetRecordScheduleList", result: Self.list(of: [refusal, another, silence]),
                             totalMatches: 3)
        let transport = StubTransport { request, _ in
            request.headers["SOAPACTION"]?.contains("#X_GetRecordScheduleList") == true ? list : Self.created
        }
        try await store.queue(free)
        let round = await PendingQueue.flush(client: RecorderClient(host: Stub.host, transport: transport),
                                             store: store, now: now)
        XCTAssertEqual(round.sent, [free])
        XCTAssertEqual(round.alreadyThere.map(\.id), [refusal.id, another.id, silence.id],
                       "a refusal found on the recorder was not taken out as there")

        let (world, recorder, driver, link) = try await connected(listing: 200)
        defer { withExtendedLifetime(link) {} }
        let toSend = pending("夜の番組", eventID: 0x3103, start: Self.tomorrow(), problem: RecorderDriver.heldAfterSilence)
        try await world.cache?.queue(toSend)
        _ = await driver.resend(toSend)
        expectEqual(await recorder.made.map(\.request.title), ["夜の番組"],
                    "a refusal sent again was not sent, or taken as consented to")
        expectEqual(try await world.cache?.pendingReservations(), [])
    }

    // MARK: - the hold goes with its sentence

    /// At every write of a sentence the hold is written with it, nil for none, and it goes when the sentence
    /// goes: a sentence is never left with another reason's hold. As the table keeps it, so that a build that
    /// reads the column as it is finds the same.
    func testTheHoldGoesWithItsSentenceAtEveryWrite() async throws {
        let path = temporaryPath()
        let store = try GuideStore(path: path)
        let db = try Sqlite(path: path)
        let row = pending("朝の番組", eventID: 0x3101)
        let id = row.id
        func kept(_ name: String) async throws -> [String] {
            let read = try await store.pendingReservations().first { $0.id == id }
            XCTAssertEqual(read.map { [$0.problem ?? "", $0.hold?.rawValue ?? ""] }, try stored(db)[id], name)
            return try XCTUnwrap(stored(db)[id], name)
        }
        let silence = RecorderDriver.heldAfterSilence, another = RecorderDriver.heldForAnotherRecorder

        try await store.queue(PendingReservation(request: row.request, serviceName: row.serviceName,
                                                 queuedAt: row.queuedAt, problem: nil, hold: .afterSilence))
        expectEqual(try await kept("queued with no sentence"), ["", ""])
        try await store.setPendingProblemIfNone(id, silence, holding: .afterSilence)
        expectEqual(try await kept("written while it had none"), [silence, "after_silence"])
        try await store.setPendingProblemIfNone(id, "この局は録画できません")
        expectEqual(try await kept("not written over a sentence"), [silence, "after_silence"])
        try await store.setPendingProblem(id, "この局は録画できません", ifItIs: silence)
        expectEqual(try await kept("a refusal written over it"), ["この局は録画できません", ""])
        try await store.setPendingProblem(id, silence, holding: .afterSilence, ifItIs: "別の理由")
        expectEqual(try await kept("not written over another sentence"), ["この局は録画できません", ""])
        try await store.setPendingProblem(id, another, holding: .forAnotherRecorder)
        expectEqual(try await kept("written"), [another, "another_recorder"])
        try await store.setPendingProblem(id, "この局は録画できません")
        expectEqual(try await kept("a refusal written"), ["この局は録画できません", ""])
        try await store.setPendingProblem(id, silence, holding: .afterSilence, ifItIs: "この局は録画できません")
        expectEqual(try await kept("written over the sentence it had"), [silence, "after_silence"])
        try await store.clearPendingProblem(id, ifItIs: "別の理由")
        expectEqual(try await kept("not taken off for another sentence"), [silence, "after_silence"])
        try await store.clearPendingProblem(id, ifItIs: silence)
        expectEqual(try await kept("taken off"), ["", ""])
        try await store.setPendingProblem(id, silence, holding: .afterSilence)
        try await store.setPendingProblem(id, nil, holding: .afterSilence)
        expectEqual(try await kept("taken off by writing none"), ["", ""])

        // Held for another recorder by its arrival: every row of the recorder's, whatever it was held for, and
        // none of the television's.
        let television = pending("夜の番組", eventID: 0x3103, problem: Self.releasedWouldStop,
                                 hold: .forWhatItWouldStop, target: .tv)
        try await store.queue(television)
        try await store.setPendingProblem(id, silence, holding: .afterSilence)
        let udn = DeviceLinkTests.udn
        let first = try await RecorderClient(host: Stub.host, transport: StubTransport { _, _ in
            HTTPResponse(statusCode: 200, body: Data(try Vectors.descriptionXML(udn: udn).utf8))
        }).describe()
        let second = try await RecorderClient(host: Stub.host, transport: StubTransport { _, _ in
            HTTPResponse(statusCode: 200, body: Data(try Vectors.descriptionXML(udn: "uuid:another").utf8))
        }).describe()
        try await store.claim(for: first)
        expectEqual(try await store.claim(for: second, holdingTheQueueWith: another), .another)
        expectEqual(try await kept("held for another recorder"), [another, "another_recorder"])
        expectEqual(try stored(db)[television.id], [Self.releasedWouldStop, "would_stop"])

        // A row of the first two holds whose sentence an earlier build took off, leaving the hold, is held for
        // nothing, and the cache opened again does not give it the words back.
        try db.run("UPDATE pending_reservations SET problem = NULL WHERE id = ?", [.text(id)])
        _ = try GuideStore(path: path)
        let left = try await store.pendingReservations().first { $0.id == id }
        XCTAssertNil(left?.problem)
        XCTAssertNil(left?.hold)

        let unheld = PendingReservation(request: row.request, serviceName: row.serviceName, problem: nil,
                                        hold: .forWhatItWouldStop)
        XCTAssertNil(unheld.hold, "a row with no sentence was held")
    }

    // MARK: - helpers

    private nonisolated static let created = Stub.soap("X_CreateRecordSchedule",
                                                       extra: "<RecordScheduleID>0x1</RecordScheduleID>")

    /// The recorder's list holding a reservation of each of `rows`, as its read answers it.
    private nonisolated static func list(of rows: [PendingReservation]) -> String {
        let open = "<xsrs xmlns=\"\(Upnp.xsrsMetadataNamespace)\">"
        let items = rows.enumerated().map { index, row in
            XsrsElements.update(id: "0x\(String(0x9000 + index, radix: 16))", row.request)
                .replacingOccurrences(of: open, with: "").replacingOccurrences(of: "</xsrs>", with: "")
        }
        return open + items.joined() + "</xsrs>"
    }

    /// A recorder at the bench's address listing `count` reservations of its own, none of them the test's, on
    /// a link of the test's own connected to it a moment ago, with a cache of its own and nothing in it. The
    /// link is handed back with the driver, which holds it weakly.
    private func connected(listing count: Int) async throws
        -> (LinkWorld, RecorderReservations, RecorderDriver, DeviceLink) {
        let world = LinkWorld()
        world.cache = try temporaryStore()
        let recorder = try ScriptedRecorder(at: Stub.host, udn: DeviceLinkTests.udn, world: world)
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 3 * 86_400).rounded(.down))
        let theirs = (0..<count).map { index in
            (creator: "2200", request: ReservationRequest(title: "ほかの予約", start: start + Double(index) * 3600,
                                                          durationSec: 1800, repeatCode: "1", broadcastingType: 2,
                                                          serviceID: 0x400, qualityCode: 100,
                                                          eventID: 0x9000 + index))
        }
        let reservations = RecorderReservations(theirs, guide: Data())
        await recorder.keep(reservations)
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")
        return (world, reservations, driver, link)
    }

    /// A day from now by the real clock, at a whole second, as the cache keeps a start: the screens' sending
    /// takes the clock as it is.
    private static func tomorrow() -> Date {
        Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 86_400).rounded(.down))
    }
}
