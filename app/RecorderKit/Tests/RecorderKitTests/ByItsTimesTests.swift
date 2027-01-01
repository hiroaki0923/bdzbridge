import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// A station reserved by time, with no programme of the guide behind it: what is asked for, each driver's door,
/// and the question before one is made over others on its station, asked of the drivers themselves on a link of each
/// test's own to a recorder that plays its answers (`PlayingRecorder`) or an invented television (`DemoTV`).
@MainActor
final class ByItsTimesTests: XCTestCase {
    private static let list = "X_GetRecordScheduleList", create = "X_CreateRecordSchedule"
    private static let left = "left by the request before"
    /// Nine in the evening in Japan on Sunday 23 October 2033, far ahead of the clock the doors read.
    private static let start = Date(timeIntervalSince1970: 2_013_681_600)
    private static let tail = TVDriver.sendAgainToMakeIt
    private static let once = ReservationTerms.reserving(quality: "DR", repeating: "none",
                                                         disk: RecorderDisk.internalID)

    private static func times(at start: Date = ByItsTimesTests.start, for durationSec: Int = 1800)
        -> ReservationTimes {
        ReservationTimes(broadcasting: "td", serviceID: 1024, stationName: "サンプルテレビ", start: start,
                         durationSec: durationSec)
    }

    /// The question on `device` where the rows of `starts` overlap, each said as those of this station are.
    private static func over(_ starts: [String], on device: String) -> String {
        let names = starts.map { "「サンプルテレビ 10/23 21:00」（サンプルテレビ 10/23 \($0)）" }
        return "\(device)には、同じ局で時間の重なる録画予約がすでにあります: \(names.joined(separator: "、"))。"
    }

    // MARK: - what is asked for

    /// The start is the first second of its minute, and the title the station's name and that start, in Japan.
    func testTheTimesAreOfAWholeMinuteAndNamedByTheStationAndTheStart() {
        let times = Self.times(at: Self.start + 59.9)
        XCTAssertEqual(times.start, Self.start)
        XCTAssertEqual(times.title, "サンプルテレビ 10/23 21:00")
    }

    /// Neither device is sent a start that is not ahead, nor two equal times. The start is said first.
    func testAStartThatIsNotAheadOrNoLengthIsTurnedAway() {
        let passed = "開始時刻を過ぎているため、予約していません。"
        let noLength = "開始と終了が同じ時刻のため、予約できません。"
        let cases: [(durationSec: Int, now: Date, why: String?)] = [
            (1800, Self.start - 1, nil), (1800, Self.start, passed), (1800, Self.start + 1, passed),
            (0, Self.start - 1, noLength), (0, Self.start, passed),
        ]
        for (durationSec, now, why) in cases {
            XCTAssertEqual(Self.times(for: durationSec).whyNot(now: now), why, "\(durationSec) at \(now)")
        }
    }

    /// The request has no programme id, and none is built for the repeat by the programme's name nor for a name
    /// the tables do not know. What is offered for the start is what a programme starting then is offered, less
    /// that one repeat, on either device.
    func testTheRequestFollowsNoProgrammeAndHasNoRepeatByAName() throws {
        let request = try XCTUnwrap(ReservationRequest(at: Self.times(), quality: "LSR", repeating: "sun",
                                                       destination: "HDD"))
        XCTAssertEqual(request, ReservationRequest(title: "サンプルテレビ 10/23 21:00", start: Self.start,
                                                   durationSec: 1800, repeatCode: "w7", broadcastingType: 2,
                                                   serviceID: 1024, qualityCode: Codes.quality["LSR"] ?? 0,
                                                   destination: "HDD"))
        XCTAssertNil(request.eventID)
        XCTAssertNil(ReservationRequest(at: Self.times(), quality: "LSR", repeating: "title"))
        XCTAssertNil(ReservationRequest(at: Self.times(), quality: "no such mode", repeating: "none"))
        XCTAssertNil(ReservationRequest(at: Self.times(), quality: "LSR", repeating: "no such repeat"))

        for (offered, whole) in [
            (RecorderDriver.repeats(byTimeAt: Self.start), RecorderDriver.repeats(startingAt: Self.start)),
            (TVDriver.repeats(byTimeAt: Self.start), TVDriver.repeats(startingAt: Self.start)),
        ] {
            XCTAssertTrue(whole.contains("title"))
            XCTAssertEqual(offered, whole.filter { $0 != "title" })
        }
    }

    // MARK: - what overlaps it

    /// A reservation by time from nine to half past overlaps, on the recorder, every recording on its station that
    /// shares a part of that time, whoever made it and whether or not it follows a programme; not one on another
    /// station or of another kind of broadcast, nor one that only touches it. In the list's order. A request that
    /// follows a programme is asked about none.
    func testARecordersRowsThatOverlapItAreTheRecordingsOnItsStation() throws {
        let request = try XCTUnwrap(ReservationRequest(at: Self.times(), quality: "DR", repeating: "none"))
        func row(_ id: String, _ from: TimeInterval = 0, for durationSec: Int = 1800,
                 _ change: (inout Reservation) -> Void = { _ in }) -> Reservation {
            var row = Reservation(id: id, title: "別の題名", start: Self.start + from, durationSec: durationSec,
                                  repeatCode: "d", broadcastingType: 2, serviceID: 1024, eventID: nil,
                                  qualityCode: 240, recording: false, conflict: false, destination: "HDD", sizeMB: nil,
                                  creator: "2200", genreCode: nil)
            change(&row)
            return row
        }
        let apart = [row("another station") { $0.serviceID = 1032 }, row("another kind") { $0.broadcastingType = 3 },
                     row("ends as it starts", -1800), row("starts as it ends", 1800),
                     row("the day before", -86_400)]
        XCTAssertEqual(apart.overlapping(request).map(\.id), [])
        let over = [row("its last second", 1799), row("its first second", -1799), row("around it", -60, for: 7200),
                    row("inside it", 60, for: 60), row("a programme") { $0.eventID = 7 },
                    row("the recorder's own") { $0.creator = "1100" }, row("the same")]
        XCTAssertEqual((apart + over).overlapping(request).map(\.id), over.map(\.id))
        var following = request
        following.eventID = 7
        XCTAssertEqual(over.overlapping(following), [])
    }

    /// The same on a television, whose viewing reservations record nothing and are none of them, and whose older
    /// list, which says no programme, reads alike.
    func testATelevisionsRowsThatOverlapItAreItsRecordingsAlone() throws {
        let request = try XCTUnwrap(ReservationRequest(at: Self.times(), quality: "DR", repeating: "none"))
        func row(_ id: String, _ change: (inout TVScheduleRow) -> Void = { _ in }) -> TVScheduleRow {
            var row = Self.held(1).row
            row.id = id
            change(&row)
            return row
        }
        let other = DemoTV.Schedule(id: "recording.4", serviceID: 1032, station: "サンプル放送", start: Self.start).row
        let apart = [other, row("reminder.1") { $0.type = "reminder" },
                     Self.held(2, from: -1800).row, Self.held(3, from: 1800).row]
        XCTAssertEqual(apart.overlapping(request).map(\.id), [])
        var older = row("older")
        older.listedByTimes = true
        let over = [Self.held(5, from: 1740).row, Self.held(6, programme: 50101).row, older]
        XCTAssertEqual((apart + over).overlapping(request).map(\.id), over.map(\.id))
        var following = request
        following.eventID = 7
        XCTAssertEqual(over.overlapping(following), [])
    }

    /// The question of a television's round: what overlaps the row, what the row would stop, or both as one reason
    /// with how to make it all the same said once. It names the rows, so that another set of them is another
    /// question. What a screen asks is that reason without its last sentence, and a row held for anything else asks
    /// nothing.
    func testBothQuestionsAreOneReasonAndAScreenLeavesOutItsLastSentence() throws {
        let losing = DemoTV.Schedule(id: "recording.9", title: "サンプル紀行", start: Self.start).row
        let one = Self.held(5).row, later = Self.held(6, from: 600, programme: 50101).row
        let stops = TVDriver.wouldStop(naming: [losing])
        XCTAssertTrue(stops.hasSuffix(Self.tail))
        XCTAssertNil(TVDriver.question(overlapping: [], naming: [], on: .tv))
        let cases: [(over: [TVScheduleRow], named: [TVScheduleRow], reason: String, hold: PendingReservation.Hold)] = [
            ([one, later], [], Self.over(["21:00", "21:10"], on: "テレビ") + Self.tail, .forWhatItOverlaps),
            ([later], [], Self.over(["21:10"], on: "テレビ") + Self.tail, .forWhatItOverlaps),
            ([], [losing], stops, .forWhatItWouldStop),
            ([one], [losing], Self.over(["21:00"], on: "テレビ") + stops, .forWhatItOverlaps),
        ]
        for (over, named, reason, hold) in cases {
            let asked = try XCTUnwrap(TVDriver.question(overlapping: over, naming: named, on: .tv))
            XCTAssertEqual(asked.reason, reason)
            XCTAssertEqual(asked.hold, hold)
            XCTAssertEqual(pending(problem: reason, hold: hold).question, String(reason.dropLast(Self.tail.count)))
        }
        XCTAssertNil(pending(problem: Self.over(["21:00"], on: "レコーダー"), hold: .afterSilence).question)
        XCTAssertNil(pending(problem: Self.over(["21:00"], on: "レコーダー")).question)
    }

    // MARK: - what is said of one

    /// What can be said of a row made by its times names no programme, and what is said of one that follows one is
    /// as it was.
    func testWhatIsSaidOfOneNamesNoProgramme() throws {
        let byTime = try XCTUnwrap(ReservationRequest(at: Self.times(), quality: "DR", repeating: "none"))
        var following = byTime
        following.eventID = 7
        let says: [(byTime: String?, following: String?, before: String?, now: String)] = [
            (byTime.saysItIsOver, following.saysItIsOver, TVDriver.programmeIsOver,
             "終了時刻を過ぎているため、予約していません。"),
            (byTime.saysFoundThere, following.saysFoundThere, TVDriver.foundThere,
             "テレビには、同じ局・同じ時刻の予約がすでにありました。"),
            (byTime.saysSaidThereNotListed, following.saysSaidThereNotListed, TVDriver.saidThereNotListed,
             "テレビは予約済みと答えましたが、録画予約の一覧に見つかりませんでした。"),
            (byTime.saysRepeatNotTaken, following.saysRepeatNotTaken, TVDriver.repeatNotTaken,
             "時刻を指定した予約には、選んだ毎回録画の設定でテレビに予約できません。"),
            (byTime.saysRefused(with: 7), following.saysRefused(with: 7), TVDriver.refusals[7],
             "テレビがこの予約を受け付けませんでした (7)。契約していない局は予約できないことがあります。"),
            (byTime.saysNotKnownThere, following.saysNotKnownThere, RecorderDriver.notKnownThere,
             "レコーダーの予約が多いため、この予約が届いているか一覧で確かめられませんでした。送っていません。"
                + "レコーダー本体の予約一覧で確かめ、届いていなければ、この送信待ちの予約を削除してから、"
                + "時刻を指定して予約し直してください。"),
        ]
        for says in says {
            XCTAssertEqual(says.byTime, says.now)
            XCTAssertEqual(says.following, says.before)
            XCTAssertTrue(says.before?.contains("番組") == true)
        }
        XCTAssertNil(byTime.saysRefused(with: 8))

        let row = PendingReservation(request: byTime, serviceName: "サンプルテレビ",
                                     queuedAt: Date(timeIntervalSince1970: 1_789_000_000))
        let recorder = RecorderDriver()
        let television = TVDriver(credentials: MemoryTVCredentials(), nickname: "RecBridge", inFront: { true })
        XCTAssertEqual(recorder.saysLapsed(row), byTime.saysItIsOver)
        XCTAssertEqual(television.saysLapsed(row), byTime.saysItIsOver)
        XCTAssertEqual(television.saysFoundThere(row), byTime.saysFoundThere)
        XCTAssertEqual(recorder.stopped(row, by: .notKnownThere(listRead: true)),
                       .waiting(row, saying: byTime.saysNotKnownThere))
    }

    /// The recorder's row by time is offered no repeat by a programme's name in its sheet, and its own repeat last
    /// where that is not one offered, so that a picker shows it. One that follows a programme is offered what it was.
    func testTheRecordersRowIsOfferedTheRepeatsOfItsKind() {
        func row(_ repeatCode: String, following programme: Int?) -> Reservation {
            Reservation(id: "0x1", title: "題名", start: Self.start, durationSec: 1800, repeatCode: repeatCode,
                        broadcastingType: 2, serviceID: 1024, eventID: programme, qualityCode: 240, recording: false,
                        conflict: false, destination: "HDD", sizeMB: nil, creator: nil, genreCode: nil)
        }
        let offered = ["none", "daily", "sun", "mon-fri", "mon-sat"]
        XCTAssertEqual(RecorderDriver.repeats(changing: row("1", following: nil)), offered)
        XCTAssertEqual(RecorderDriver.repeats(changing: row("w1", following: nil)), offered + ["mon"])
        XCTAssertEqual(RecorderDriver.repeats(changing: row("no such code", following: nil)), offered)
        for code in ["1", "w1"] {
            XCTAssertEqual(RecorderDriver.repeats(changing: row(code, following: 7)),
                           RecorderDriver.repeats(startingAt: Self.start))
        }
    }

    // MARK: - on the recorder

    private typealias Scene = (world: LinkWorld, link: DeviceLink, driver: RecorderDriver, recorder: PlayingRecorder,
                               store: GuideStore)

    /// A link connected to a recorder that answers its list with each of `lists` in turn, by how many of the
    /// reservation's own times each holds, and takes every create.
    private func connected(lists: [Int]) async throws -> Scene {
        let world = LinkWorld(), store = try temporaryStore()
        world.cache = store
        let made = Stub.soap(Self.create, extra: "<RecordScheduleID>0x9001</RecordScheduleID>")
        let recorder = try PlayingRecorder([Self.list: try lists.map(Self.listing), Self.create: [made]],
                                           udn: DeviceLinkTests.udn)
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        await recorder.forget()
        world.problem = Self.left
        return (world, link, driver, recorder, store)
    }

    private static func listing(_ count: Int) throws -> HTTPResponse {
        let request = try XCTUnwrap(ReservationRequest(at: times(), quality: "DR", repeating: "none"))
        let open = "<xsrs xmlns=\"\(Upnp.xsrsMetadataNamespace)\">", close = "</xsrs>"
        let items = (0..<count).map {
            XsrsElements.update(id: "0x\(9001 + $0)", request).replacingOccurrences(of: open, with: "")
                .replacingOccurrences(of: close, with: "")
        }
        return Stub.soap(list, result: open + items.joined() + close, totalMatches: count)
    }

    /// Reserved with none over it there, it is made by the three requests of any reservation, with no programme
    /// named, and the list read after it is handed back.
    func testTheRecorderMakesOneByItsTimes() async throws {
        let scene = try await connected(lists: [0, 1])
        let came = await scene.driver.reserve(at: Self.times(), Self.once)
        XCTAssertEqual(came.reserved, .made(saying: nil))
        XCTAssertEqual(came.list?.map(\.title), ["サンプルテレビ 10/23 21:00"])
        expectEqual(await scene.recorder.actions, [Self.list, Self.create, Self.list])
        let body = await scene.recorder.bodies[1]
        XCTAssertFalse(body.contains("EventID") || body.contains("eventID"), body)
        expectEqual(try await scene.store.pendingReservations(), [])
    }

    /// The recorder's door: a start not ahead, no length, a repeat not offered, and one of the same station and
    /// start that waits already, whatever its length. Nothing is asked, nothing written, and the row that waits is
    /// as it was. The last is turned away by the queue, once the recorder has been made sure of.
    func testTheRecordersDoorTurnsAwayWithNothingAskedOrKept() async throws {
        let scene = try await connected(lists: [0])
        let waits = PendingReservation(request: try XCTUnwrap(ReservationRequest(at: Self.times(for: 600),
                                                                                 quality: "DR", repeating: "none")),
                                       serviceName: "サンプルテレビ",
                                       queuedAt: Date(timeIntervalSince1970: 1_789_000_000), problem: "届きません")
        try await scene.store.queue(waits)
        let doors: [(ReservationTimes, String, String)] = [
            (Self.times(at: Date() - 120), "none", ReservationTimes.startHasPassed),
            (Self.times(for: 0), "none", ReservationTimes.noLength),
            (Self.times(at: Self.start + 60), "title", RecorderDriver.notInTheTables),
            (Self.times(at: Self.start + 60), "mon", RecorderDriver.notInTheTables),
            (Self.times(), "none", ReservationTimes.waitsAlready),
        ]
        for (times, repeating, why) in doors {
            let came = await scene.driver.reserve(at: times, quality: "DR", repeating: repeating,
                                                  disk: RecorderDisk.internalID)
            XCTAssertEqual(came.reserved, .notDone(why))
            XCTAssertNil(came.list)
        }
        expectEqual(await scene.recorder.actions, [])
        expectEqual(try await scene.store.pendingReservations(), [waits])
        XCTAssertEqual(scene.world.problem, Self.left)
    }

    /// Over one on its station the recorder is sent no create: the row waits for the reader with which one it is. Sent
    /// again, that is the consent to the sentence, and it is made. One more made meanwhile asks again, naming both;
    /// and a sentence the queue no longer has consents to nothing.
    func testOverOneOnItsStationTheRecorderIsAskedForOnlyWithTheReadersYes() async throws {
        let scene = try await connected(lists: [1, 2, 2, 3])
        guard case .asks(let first) = await scene.driver.reserve(at: Self.times(), Self.once).reserved else {
            return XCTFail("made over another with nothing asked")
        }
        XCTAssertEqual(first.question, Self.over(["21:00"], on: "レコーダー"))
        XCTAssertEqual(first.hold, .forWhatItOverlaps)
        expectEqual(await scene.recorder.actions, [Self.list])
        expectEqual(try await scene.store.pendingReservations(), [first])

        guard case .asks(let second)? = await scene.driver.resend(first, neverWaited: true).came else {
            return XCTFail("the consent to one was taken for two")
        }
        XCTAssertEqual(second.question, Self.over(["21:00", "21:00"], on: "レコーダー"))
        let stale = await scene.driver.resend(first, neverWaited: true)
        XCTAssertEqual(stale.came, .asks(second), "a sentence the queue no longer has was a consent")
        XCTAssertNil(stale.round)
        expectEqual(await scene.recorder.actions, [Self.list, Self.list])

        expectEqual(await scene.driver.resend(second, neverWaited: true).came, .made(saying: nil))
        expectEqual(await scene.recorder.actions, [Self.list, Self.list, Self.list, Self.create, Self.list])
        expectEqual(try await scene.store.pendingReservations(), [])
    }

    /// What the round itself made is over a later row of it too, though the recorder's list is read once: after a row
    /// by time from nine and one that follows a programme from ten, one by time from a quarter past nine and one from
    /// a quarter past ten are held, each naming the one made. One that only touches the first is made.
    func testARowMadeEarlierInTheRoundIsOverALaterOneOnTheRecorder() async throws {
        let scene = try await connected(lists: [0])
        func row(_ minutes: Double, programme: Int? = nil) throws -> PendingReservation {
            var request = try XCTUnwrap(ReservationRequest(at: Self.times(at: Self.start + minutes * 60),
                                                           quality: "DR", repeating: "none"))
            request.eventID = programme
            return PendingReservation(request: request, serviceName: "サンプルテレビ",
                                      queuedAt: Date(timeIntervalSince1970: 1_789_000_000 + minutes))
        }
        for waits in try [row(0), row(15), row(30), row(60, programme: 7), row(75)] {
            try await scene.store.queue(waits)
        }

        let sent = await scene.driver.sendWhatWaits()

        let round = try XCTUnwrap(sent.round)
        XCTAssertEqual(round.sent.map { $0.request.start.timeIntervalSince(Self.start) / 60 }, [0, 30, 60])
        XCTAssertEqual(round.refused.map(\.hold), [.forWhatItOverlaps, .forWhatItOverlaps])
        expectEqual(await scene.recorder.actions.filter { $0 == Self.list }.count, 1)
        let lead = "レコーダーには、同じ局で時間の重なる録画予約がすでにあります: "
        expectEqual(try await scene.store.pendingReservations().map(\.question), [
            lead + "「サンプルテレビ 10/23 21:00」（サンプルテレビ 10/23 21:00）。",
            lead + "「サンプルテレビ 10/23 22:00」（サンプルテレビ 10/23 22:00）。",
        ])
    }

    /// Silence at its create holds the row for the reader as any other's does. Sent again, one over it now listed
    /// is never taken for its own: the question is asked in place of the finding, and nothing is made unasked. So
    /// after silence at a create the reader consented to: the row is held for the silence, its question gone.
    func testAfterSilenceTheRecordersRowMeetsTheQuestionAndIsNeverTakenAsThere() async throws {
        let scene = try await connected(lists: [0, 1])
        await scene.recorder.sayNothing(to: Self.create)
        guard case .waiting(let silent, _) = await scene.driver.reserve(at: Self.times(), Self.once).reserved else {
            return XCTFail("silence at the create did not leave the row waiting")
        }
        XCTAssertEqual(silent.hold, .afterSilence)
        await scene.link.connect()
        XCTAssertTrue(scene.link.session.connected)

        guard case .asks(let asked)? = await scene.driver.resend(silent, neverWaited: false).came else {
            return XCTFail("the row was taken as there, or sent with nothing asked")
        }
        XCTAssertEqual(asked.question, Self.over(["21:00"], on: "レコーダー"))
        expectEqual(await scene.recorder.actions.filter { $0 == Self.create }.count, 1)

        guard case .waiting(let again, _)? = await scene.driver.resend(asked, neverWaited: false).came else {
            return XCTFail("silence at the create consented to was not said")
        }
        XCTAssertEqual(again.hold, .afterSilence)
        XCTAssertEqual(again.problem, RecorderDriver.heldAfterSilence)
        expectEqual(await scene.recorder.actions.filter { $0 == Self.create }.count, 2)
        expectEqual(try await scene.store.pendingReservations(), [again])
    }

    // MARK: - on the television

    private typealias Room = (world: LinkWorld, link: DeviceLink, driver: TVDriver, television: DemoTV,
                              store: GuideStore)

    /// A link connected to an invented television that receives two terrestrial stations and holds `schedules`.
    private func watching(holding schedules: [DemoTV.Schedule] = [], older: Bool = false) async throws -> Room {
        let television = DemoTV(older: older)
        await television.receives([DemoTV.Station(), DemoTV.Station(serviceID: 1032, name: "サンプル放送")])
        await television.put(schedules)
        await television.knows("BDBridge:test", cookie: "kept")
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                            cookieReceived: Date().addingTimeInterval(-86_400),
                                                            cookieMaxAge: 1_209_600))
        let world = LinkWorld(), store = try temporaryStore()
        world.devices[Stub.host] = television
        world.cache = store
        let driver = TVDriver(credentials: credentials, nickname: "RecBridge", inFront: { true })
        let link = DeviceLink(host: Stub.host, session: SessionState(device: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")
        world.problem = Self.left
        return (world, link, driver, television, store)
    }

    private static func held(_ id: Int, from seconds: TimeInterval = 0, for durationSec: Int = 1800,
                             programme: Int? = nil) -> DemoTV.Schedule {
        DemoTV.Schedule(id: "recording.\(id)", title: "サンプルテレビ 10/23 21:00", start: start + seconds,
                        durationSec: durationSec, eventId: programme)
    }

    /// The creates the television was sent, as it read them.
    private func creates(_ television: DemoTV) async -> [[String: Any]] {
        await television.bodies.compactMap { body in
            let object = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any]
            return object?["method"] as? String == "addSchedule" ? object : nil
        }
    }

    /// A television that lists in 1.1 is sent one made by its times in 1.0, with no `eventId`; its row is found
    /// again in the list, which gives it no programme, and it is made.
    func testATelevisionIsSentOneByItsTimesInOnePointZero() async throws {
        let room = try await watching()
        let came = await room.driver.reserve(at: Self.times(), Self.once)
        XCTAssertEqual(came.reserved, .made(saying: nil))
        XCTAssertEqual(came.list?.map(\.eventID), [nil])
        let sent = await creates(room.television)
        XCTAssertEqual(sent.map { $0["version"] as? String }, ["1.0"])
        let body = try XCTUnwrap((sent.first?["params"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(body.keys), ["type", "uri", "title", "startDateTime", "durationSec", "repeatType"])
        XCTAssertEqual(body["title"] as? String, "サンプルテレビ 10/23 21:00")
        expectEqual(await room.television.schedules.map(\.title), ["サンプルテレビ 10/23 21:00"])
        expectEqual(try await room.store.pendingReservations(), [])
    }

    /// The television's door, by the recorder's rules: nothing is asked and nothing written.
    func testTheTelevisionsDoorTurnsAwayWithNothingAskedOrKept() async throws {
        let room = try await watching()
        let request = try XCTUnwrap(ReservationRequest(at: Self.times(for: 600), quality: "DR", repeating: "none"))
        let waits = PendingReservation(request: request, serviceName: "サンプルテレビ",
                                       queuedAt: Date(timeIntervalSince1970: 1_789_000_000), problem: "届きません",
                                       target: .tv)
        try await room.store.queue(waits)
        let asked = await room.television.calls.count
        let doors: [(ReservationTimes, String, String)] = [
            (Self.times(at: Date() - 120), "none", ReservationTimes.startHasPassed),
            (Self.times(for: 0), "none", ReservationTimes.noLength),
            (Self.times(at: Self.start + 60), "title", ReservationTimes.repeatNotTaken),
            (Self.times(at: Self.start + 60), "mon", ReservationTimes.repeatNotTaken),
            (Self.times(), "none", ReservationTimes.waitsAlready),
        ]
        for (times, repeating, why) in doors {
            let came = await room.driver.reserve(at: times, repeating: repeating)
            XCTAssertEqual(came.reserved, .notDone(why))
            XCTAssertNil(came.list)
        }
        expectEqual(await room.television.calls.count, asked)
        expectEqual(try await room.store.pendingReservations(), [waits])
        XCTAssertEqual(room.world.problem, Self.left)
    }

    /// Over one on its station the television is sent no create without the reader's yes. One more made meanwhile, one
    /// that follows a programme, asks again, naming both as the list has them, the later start first. Made, its
    /// row is the new one among those of its times: the list has all of them, and what is said is said of the one that
    /// was not there before.
    func testOverOneOnItsStationTheTelevisionIsAskedForOnlyWithTheReadersYes() async throws {
        let others = [Self.held(3, from: 1800),
                      DemoTV.Schedule(id: "recording.4", serviceID: 1032, station: "サンプル放送",
                                      start: Self.start + 86_400)]
        let room = try await watching(holding: others + [Self.held(5, for: 600)])
        guard case .asks(let first) = await room.driver.reserve(at: Self.times(), Self.once).reserved else {
            return XCTFail("made over another with nothing asked")
        }
        let one = Self.over(["21:00"], on: "テレビ"), two = Self.over(["21:10", "21:00"], on: "テレビ")
        XCTAssertEqual(first.question?.hasPrefix(one), true, first.question ?? "no question")
        XCTAssertEqual(first.hold, .forWhatItOverlaps)
        expectEqual(await creates(room.television).count, 0)

        await room.television.put(await room.television.schedules + [Self.held(6, from: 600, programme: 50101)])
        guard case .asks(let second)? = await room.driver.resend(first, neverWaited: true).came else {
            return XCTFail("the consent to one was taken for two")
        }
        XCTAssertEqual(second.question?.hasPrefix(two), true, second.question ?? "no question")
        expectEqual(await creates(room.television).count, 0)

        guard case .made? = await room.driver.resend(second, neverWaited: true).came else {
            return XCTFail("the reader's yes made nothing")
        }
        expectEqual(await creates(room.television).count, 1)
        expectEqual(await room.television.schedules.filter { $0.eventId == nil && $0.start == Self.start }.count, 2)
        expectEqual(try await room.store.pendingReservations(), [])
    }

    /// The one the television made is told among those of its times by its id alone, and only one of its own length.
    func testTheRowMadeIsTheOneTheListDidNotHave() throws {
        let request = try XCTUnwrap(ReservationRequest(at: Self.times(), quality: "DR", repeating: "none"))
        let before = [Self.held(5), Self.held(6, programme: 50101)].map(\.row)
        let after = before + [Self.held(7, for: 600), Self.held(8, programme: 50102), Self.held(9)].map(\.row)
        XCTAssertNil(before.made(by: request, since: before))
        XCTAssertEqual(after.made(by: request, since: before)?.id, "recording.9")
        XCTAssertEqual(before.standing(at: request)?.id, "recording.5")
    }

    /// A row that waits and whose times the television has already is not taken off as there: a round nobody asked
    /// for leaves it, held with the question, which is the same on a television that names programmes and on an
    /// older one.
    func testAWaitingRowIsNeverTakenAsThereOnATelevision() async throws {
        for older in [false, true] {
            let room = try await watching(holding: [Self.held(5)], older: older)
            let request = try XCTUnwrap(ReservationRequest(at: Self.times(), quality: "DR", repeating: "none"))
            try await room.store.queue(PendingReservation(request: request, serviceName: "サンプルテレビ",
                                                          queuedAt: Date(timeIntervalSince1970: 1_789_000_000),
                                                          target: .tv))

            let round = await room.driver.sendWhatWaits()

            XCTAssertEqual(round?.alreadyThere.map(\.id), [], "older: \(older)")
            XCTAssertEqual(round?.refused.map(\.hold), [.forWhatItOverlaps], "older: \(older)")
            expectEqual(try await room.store.pendingReservations().map(\.question),
                        [Self.over(["21:00"], on: "テレビ")], "older: \(older)")
            expectEqual(await creates(room.television).count, 0, "older: \(older)")
        }
    }

    // MARK: - the television's stations

    /// The stations of a kind are the television's own, in its order; none of a kind is an empty list, and one that
    /// cannot be asked says nothing at all. The line of what went wrong is left as it was either way.
    func testTheStationsAreTheTelevisionsOwnByKind() async throws {
        XCTAssertEqual(TVDriver.broadcastingTypes, ["td", "bs", "cs", "bs4k", "cs4k"])
        let room = try await watching()
        expectEqual(await room.driver.stations(of: "td"),
                    [TVListedStation(serviceID: 1024, name: "サンプルテレビ"),
                     TVListedStation(serviceID: 1032, name: "サンプル放送")])
        expectEqual(await room.driver.stations(of: "bs"), [])
        expectEqual(await room.driver.stations(of: "no such kind"), nil)
        XCTAssertEqual(room.world.problem, Self.left)

        room.driver.facts.needsPairing = true
        let asked = await room.television.calls.count
        expectEqual(await room.driver.stations(of: "td"), nil)
        expectEqual(await room.television.calls.count, asked)
        XCTAssertEqual(room.world.problem, Self.left)
    }
}
