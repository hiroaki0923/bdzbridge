import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// A television of the 2014 sets' kind (`DemoTV(older:)`), which answers error 14 to a method in a version it does
/// not have, as a 2015 set was seen to, and 12 to a method it has in none: it is connected to all the same, its disk
/// is not known, and what it cannot do is said in words. One that answers 12 for both is read the same.
@MainActor
final class OlderTelevisionTests: XCTestCase {
    private func attached(older: Bool) async -> (LinkWorld, DeviceLink, DemoTV) {
        let world = LinkWorld()
        let television = DemoTV(older: older)
        await television.knows("BDBridge:test", cookie: "kept")
        world.devices[Stub.host] = television
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                            cookieReceived: Date(), cookieMaxAge: 1_209_600))
        let link = DeviceLink(host: Stub.host, session: SessionState(),
                              driver: TVDriver(credentials: credentials, nickname: "RecBridge", inFront: { false }),
                              environment: world.environment)
        link.owner = world
        await link.connect()
        return (world, link, television)
    }

    func testAnOlderTelevisionIsConnectedToWithItsDiskNotKnown() async throws {
        let (world, link, _) = await attached(older: true)
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        XCTAssertNil(world.problem)
        let driver = try XCTUnwrap(link.driver as? TVDriver)
        XCTAssertNil(driver.facts.storage, "a television that does not say its disk has none known")
        XCTAssertEqual(driver.facts.model, DemoTV.model)
    }

    func testAnOlderTelevisionsReservationsAreReadAndWhatItCannotDoIsSaidInWords() async throws {
        let (world, link, television) = await attached(older: true)
        let driver = try XCTUnwrap(link.driver as? TVDriver)
        let read = await driver.reservations()
        XCTAssertEqual(read, [], "an older television's reservations are read in 1.0")
        XCTAssertNil(world.problem)
        let client = try XCTUnwrap(link.client as? ScalarClient)
        await television.put([DemoTV.Schedule(id: "recording.1", start: Date(timeIntervalSince1970: 1_900_000_000))])
        let listed = try await client.schedules()
        let row = try XCTUnwrap(listed.first)
        do {
            try await client.changeSchedule(row, repeatType: "d")
            XCTFail("an older television changed a repeat")
        } catch let error as ScalarError {
            XCTAssertEqual(error.explanation, "このテレビは、RecBridge が使う方式での予約の変更に対応していません")
        }
        XCTAssertTrue(link.session.connected, "a method the television does not have is no reason to lose it")
    }

    /// A reservation an older television listed says no programme, as one made by its times does, and is all the
    /// same offered no change: a change goes in a version such a television was not seen to have. The door turns one
    /// away with nothing sent, the read before it included.
    func testAnOlderTelevisionsReservationIsOfferedNoChangeAndSentNone() async throws {
        let (_, link, television) = await attached(older: true)
        let driver = try XCTUnwrap(link.driver as? TVDriver)
        await television.put([DemoTV.Schedule(id: "recording.1", start: Date(timeIntervalSince1970: 1_900_000_000))])
        let read = await driver.reservations()
        let listed = try XCTUnwrap(read?.first)
        XCTAssertTrue(listed.isByItsTimes, "a row listed in 1.0 said a programme")
        XCTAssertEqual(TVDriver.whyNot(changing: listed), TVDriver.changeNotOfAnOlderList)
        XCTAssertEqual(TVDriver.repeats(changing: listed), [], "a sheet goes by these: it would offer a change")

        let before = await television.calls.count
        let came = await driver.update(listed, repeating: "none", start: listed.start.addingTimeInterval(60),
                                       durationSec: listed.durationSec / 2)
        XCTAssertEqual(came.altered, .notDone(TVDriver.changeNotOfAnOlderList))
        XCTAssertNil(came.list)
        let calls = await television.calls.count
        XCTAssertEqual(calls, before, "a change of a row listed in 1.0 sent the television something")
    }

    func testANewerTelevisionStillSaysItsDisk() async throws {
        let (_, link, _) = await attached(older: false)
        let driver = try XCTUnwrap(link.driver as? TVDriver)
        XCTAssertEqual(driver.facts.storage?.mounted, true)
    }

    func testTheStorageOfAnOlderTelevisionIsNoneAndNothingElseIsAsked() async throws {
        let television = DemoTV(older: true)
        await television.knows("BDBridge:test", cookie: "kept")
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                            cookieReceived: Date(), cookieMaxAge: 1_209_600))
        let client = ScalarClient(host: Stub.host, transport: television, credentials: credentials)
        let storage = try await client.storage()
        XCTAssertNil(storage)
        let calls = await television.calls
        XCTAssertEqual(calls.count, 1, "the storage was asked once, and nothing in its place")
    }

    /// Nine in the evening in Japan on Sunday 1 November 2026.
    private nonisolated static let start = Date(timeIntervalSince1970: 1_793_534_400)

    /// A reservation by its times on a station of the television, as `addSchedule` 1.0 is sent one.
    private func byTime(on station: DemoTV.Station) throws -> TVReservationBody {
        let type = try XCTUnwrap(TVScheduleRow.schemes[station.scheme].flatMap { Codes.broadcasting[$0] })
        let request = ReservationRequest(title: "時刻の予約", start: Date(timeIntervalSince1970: 1_900_000_000),
                                         durationSec: 600, repeatCode: "1", broadcastingType: type,
                                         serviceID: station.serviceID, qualityCode: 100, eventID: 1)
        return try XCTUnwrap(TVReservationBody(request, on: TVStation(broadcastingType: type,
                                                                      serviceID: station.serviceID, uri: station.uri)))
    }

    private func registered(_ television: DemoTV) async -> ScalarClient {
        await television.knows("BDBridge:test", cookie: "kept")
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                            cookieReceived: Date(), cookieMaxAge: 1_209_600))
        return ScalarClient(host: Stub.host, transport: television, credentials: credentials)
    }

    /// The version each `getContentList` was sent in, in order.
    private func listVersions(_ television: DemoTV) async -> [String] { listVersions(in: await television.bodies) }

    private func listVersions(in bodies: [String]) -> [String] {
        bodies.compactMap { body in
            guard let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
                  object["method"] as? String == "getContentList" else { return nil }
            return object["version"] as? String
        }
    }

    func testTheRecordingsOfAnOlderTelevisionAreReadIn1Point2AndThenStraightAway() async throws {
        let television = DemoTV(recordings: [
            DemoTV.Recording(contentID: 1, start: Self.start, durationSec: 1800, sizeMB: 624, protected: true,
                             played: true),
            DemoTV.Recording(contentID: 2, start: Self.start, durationSec: 3600, sizeMB: 3000),
        ], older: true)
        let client = await registered(television)
        let titles = try await client.recordings()
        XCTAssertEqual(titles.count, 2)
        XCTAssertEqual(titles.map(\.durationSec), [1800, 3600], "the length at the top of the row")
        XCTAssertEqual(titles.map(\.protected), [true, false], "the flags as booleans")
        XCTAssertEqual(titles.map(\.isNew), [false, true])
        XCTAssertEqual(titles.map(\.sizeMB), [624, nil], "the size from its bytes, none past 2 GiB")
        XCTAssertEqual(titles.map(\.channelName), ["サンプルテレビ", "サンプルテレビ"])
        XCTAssertEqual(titles.map(\.recording), [false, false])
        var versions = await listVersions(television)
        XCTAssertEqual(versions, ["1.5", "1.2"], "1.5 answered error 14, and 1.2 was asked by source")
        _ = try await client.recordings()
        versions = await listVersions(television)
        XCTAssertEqual(versions, ["1.5", "1.2", "1.2"], "the next read goes straight to the version that answered")
    }

    /// A version turned down is remembered at once, and not only once an older one has answered: with the read in
    /// 1.2 met with silence, the next read asks in 1.2 and not in 1.5 again.
    func testAVersionOfTheRecordingsTurnedDownIsNotAskedForAgainAfterSilenceInTheNext() async throws {
        let television = DemoTV(recordings: [DemoTV.Recording(contentID: 1, start: Self.start)], older: true)
        await television.knows("BDBridge:test", cookie: "kept")
        let line = StubTransport { request, before in
            if before == 1 { throw TransportError.transport("The request timed out.") }
            return try await television.send(request)
        }
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept"))
        let client = ScalarClient(host: Stub.host, transport: line, credentials: credentials)
        do {
            _ = try await client.recordings()
            XCTFail("a read met with silence was answered")
        } catch let error as ScalarError {
            XCTAssertEqual(error.failure, .silent)
        }
        let titles = try await client.recordings()
        XCTAssertEqual(titles.count, 1)
        let versions = listVersions(in: await line.bodies)
        XCTAssertEqual(versions, ["1.5", "1.2", "1.2"])
    }

    /// The recordings are asked for in each version down to the oldest, and a television that has none of them is
    /// said to have none: the error it gave the oldest is thrown.
    func testTheRecordingsAreAskedForDownToTheOldestVersionAndThenTheErrorIsThrown() async throws {
        let answer = HTTPResponse(statusCode: 200, body: Data(#"{"error":[14,"Unsupported Version"],"id":1}"#.utf8))
        let line = StubTransport(always: answer)
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept"))
        let client = ScalarClient(host: Stub.host, transport: line, credentials: credentials)
        do {
            _ = try await client.recordings()
            XCTFail("a television with no version of the list was read")
        } catch let error as ScalarError {
            XCTAssertEqual(error, .rpc(method: "getContentList", version: "1.0", code: 14, message: "Unsupported Version"))
        }
        let versions = listVersions(in: await line.bodies)
        XCTAssertEqual(versions, ["1.5", "1.2", "1.0"])
    }

    /// A version that has answered is kept to: an error 12 or 14 to it later is thrown, and nothing is asked in an
    /// older one, in which a television that follows programmes would be taken for one that reserves by times alone.
    func testAVersionThatHasAnsweredIsNotLeftForAnOlderOne() async throws {
        let television = DemoTV()
        await television.knows("BDBridge:test", cookie: "kept")
        let line = StubTransport { request, before in
            if before == 1 {
                return HTTPResponse(statusCode: 200, body: Data(#"{"error":[14,"Unsupported Version"],"id":1}"#.utf8))
            }
            return try await television.send(request)
        }
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept"))
        let client = ScalarClient(host: Stub.host, transport: line, credentials: credentials)
        let first = try await client.schedulesAndHow()
        XCTAssertFalse(first.byTimes)
        do {
            _ = try await client.schedules()
            XCTFail("an error to a version that had answered was not thrown")
        } catch let error as ScalarError {
            XCTAssertEqual(error, .rpc(method: "getScheduleList", version: "1.1", code: 14, message: "Unsupported Version"))
        }
        let last = try await client.schedulesAndHow()
        XCTAssertFalse(last.byTimes, "a television that lists in 1.1 was asked in 1.0")
        let asked = await line.bodies.count
        XCTAssertEqual(asked, 3)
    }

    func testANewerTelevisionsRecordingsAreStillReadIn1Point5() async throws {
        let television = DemoTV(recordings: [DemoTV.Recording(contentID: 1, start: Self.start)])
        let titles = try await registered(television).recordings()
        XCTAssertEqual(titles.count, 1)
        let versions = await listVersions(television)
        XCTAssertEqual(versions, ["1.5"])
    }

    func testAnOlderTelevisionsRecordingsAreListedByItsDriverWithNothingSaidOfTheDisk() async throws {
        let world = LinkWorld()
        let television = DemoTV(recordings: [DemoTV.Recording(contentID: 1, start: Self.start)], older: true)
        await television.knows("BDBridge:test", cookie: "kept")
        world.devices[Stub.host] = television
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                            cookieReceived: Date(), cookieMaxAge: 1_209_600))
        let driver = TVDriver(credentials: credentials, nickname: "RecBridge", inFront: { true })
        let link = DeviceLink(host: Stub.host, session: SessionState(), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        var kept: [TVTitles] = []
        let read = await driver.titles { kept.append($0) }
        XCTAssertTrue(read, world.problem ?? "no reason given")
        XCTAssertEqual(kept.last?.rows.count, 1)
        XCTAssertEqual(kept.last?.account, .addsUp, "no disk known, nothing to set the list against")
        XCTAssertNil(world.problem)
    }

    func testBytesAreMegabytesAsVersionOnePointFiveWritesThem() {
        XCTAssertEqual(RecordedTitle.megabytes(654_213_120), 624, "a recording measured in both")
        XCTAssertEqual(RecordedTitle.megabytes(0), 0)
        XCTAssertNil(RecordedTitle.megabytes(-1), "past what a 32-bit number holds")
        XCTAssertNil(RecordedTitle.megabytes(nil))
    }

    func testAnOlderRowIsReadWithItsBooleansAndItsBytes() throws {
        let row: [String: ScalarValue] = [
            "uri": .string("tv:recStorage?id=1"), "title": .string("サンプル番組"),
            "channelName": .string("サンプルテレビ"), "startDateTime": .string("2026-11-01T21:00:00+0900"),
            "durationSec": .int(1500), "fileSizeByte": .int(1_048_576 * 10), "index": .int(0),
            "isProtected": .bool(true), "isAlreadyPlayed": .bool(false),
        ]
        let title = try XCTUnwrap(RecordedTitle(televisionRow: row, of: .tv))
        XCTAssertEqual(title.durationSec, 1500)
        XCTAssertEqual(title.sizeMB, 10)
        XCTAssertTrue(title.protected)
        XCTAssertTrue(title.isNew)
        XCTAssertFalse(title.recording)
        XCTAssertNil(title.summary)
        XCTAssertNil(title.genreCode)
    }

    func testAnOlderTelevisionsReservationsAreReadDeletedAndMadeByTheirTimesInOnePointZero() async throws {
        let station = DemoTV.Station(serviceID: 0x428)
        let television = DemoTV(stations: [station], older: true)
        let client = await registered(television)
        try await client.addSchedule(byTime: try byTime(on: station))
        let rows = try await client.schedules()
        XCTAssertEqual(rows.count, 1)
        XCTAssertNil(rows.first?.eventId, "a reservation by its times follows no programme")
        XCTAssertEqual(rows.first?.title, "時刻の予約", "a reservation by its times keeps the title sent")
        _ = try await client.schedules()
        try await client.deleteSchedule(try XCTUnwrap(rows.first))
        let after = try await client.schedules()
        XCTAssertEqual(after, [])
        let calls = await television.calls.map { String($0.prefix { $0 != " " }) }
        XCTAssertEqual(calls, ["addSchedule", "getScheduleList", "getScheduleList", "getScheduleList", "deleteSchedule",
                               "deleteSchedule", "getScheduleList"],
                       "1.1 is asked once and 1.0 straight after that, for each method")
    }

    func testANewerTelevisionTakesAReservationByItsTimesTooAndDeletesItInOnePointOne() async throws {
        let station = DemoTV.Station(serviceID: 0x428)
        let television = DemoTV(stations: [station])
        let client = await registered(television)
        try await client.addSchedule(byTime: try byTime(on: station), quality: "DR")
        let rows = try await client.schedules()
        XCTAssertEqual(rows.count, 1)
        try await client.deleteSchedule(try XCTUnwrap(rows.first))
        let after = try await client.schedules()
        XCTAssertEqual(after, [])
        let bodies = await television.bodies
        XCTAssertTrue(bodies.contains { $0.contains(#""method":"deleteSchedule""#) && $0.contains(#""version":"1.1""#) })
    }

    func testARoundSendsAnOlderTelevisionItsReservationByItsTimesAndFindsItThereAfterwards() async throws {
        let station = DemoTV.Station(serviceID: 0x428)
        let television = DemoTV(stations: [station], older: true)
        let client = await registered(television)
        let body = try byTime(on: station)
        let type = try XCTUnwrap(TVScheduleRow.schemes[station.scheme].flatMap { Codes.broadcasting[$0] })
        let request = ReservationRequest(title: "時刻の予約", start: Date(timeIntervalSince1970: 1_900_000_000),
                                         durationSec: body.durationSec, repeatCode: "1", broadcastingType: type,
                                         serviceID: station.serviceID, qualityCode: 100, eventID: 1)
        let row = PendingReservation(request: request, serviceName: "サンプル総合", queuedAt: Date(), target: .tv)

        guard case .open(let round, let there) = await client.openRound(for: [row]) else {
            return XCTFail("the round did not open")
        }
        XCTAssertEqual(there, [])
        let (sent, _) = await client.send(row, consented: false, in: round)
        guard case .made = sent else { return XCTFail("not made: \(sent)") }
        let bodies = await television.bodies
        XCTAssertTrue(bodies.contains { $0.contains(#""method":"addSchedule""#) && $0.contains(#""version":"1.0""#)
                                        && !$0.contains("eventId") }, "the create was not one by its times, in 1.0")

        guard case .open(_, let thereNow) = await client.openRound(for: [row]) else {
            return XCTFail("the second round did not open")
        }
        XCTAssertEqual(thereNow, [row.id], "the reservation made by its times is not found as there")
    }

    func testErrorTwelveIsSomethingTheTelevisionCannotDo() {
        let error = ScalarError.rpc(method: "addSchedule", version: "1.1", code: 12, message: "addSchedule")
        XCTAssertEqual(error.explanation, "このテレビは、RecBridge が使う方式での予約に対応していません")
        XCTAssertEqual(error.failure, .deviceCannot(reason: error.explanation))
    }

    /// Error 14, Unsupported Version, is what a 2015 set answered to `getContentList` 1.5: a version the television
    /// lacks, as 12 is, and said in the same words. Another code is not.
    func testErrorFourteenIsAVersionTheTelevisionLacksAsTwelveIs() {
        let error = ScalarError.rpc(method: "getContentList", version: "1.5", code: 14, message: "Unsupported Version")
        XCTAssertTrue(error.versionNotThere)
        XCTAssertEqual(error.explanation, "このテレビは、RecBridge が使う方式での録画一覧の読み取りに対応していません")
        XCTAssertEqual(error.failure, .deviceCannot(reason: error.explanation))
        XCTAssertTrue(ScalarError.rpc(method: "getContentList", version: "1.5", code: 12, message: "").versionNotThere)
        for code in [7, 15, 40005, 41020] {
            XCTAssertFalse(ScalarError.rpc(method: "getContentList", version: "1.5", code: code, message: "").versionNotThere,
                           "\(code)")
        }
        XCTAssertFalse(ScalarError.http(status: 404, method: "getContentList").versionNotThere)
    }

    /// An older television that answers error 12 to a version it lacks, rather than 14, is read in the older versions
    /// all the same: its recordings in 1.2, its reservations read and deleted in 1.0, and its disk not known.
    func testAnOlderTelevisionThatAnswersTwelveForAVersionIsReadTheSame() async throws {
        let station = DemoTV.Station(serviceID: 0x428)
        let television = DemoTV(stations: [station],
                                recordings: [DemoTV.Recording(contentID: 1, start: Self.start)], older: true)
        await television.knows("BDBridge:test", cookie: "kept")
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                            cookieReceived: Date(), cookieMaxAge: 1_209_600))
        let client = ScalarClient(host: Stub.host, transport: TwelveForFourteen(television: television),
                                  credentials: credentials)
        let titles = try await client.recordings()
        XCTAssertEqual(titles.count, 1)
        let versions = await listVersions(television)
        XCTAssertEqual(versions, ["1.5", "1.2"])
        try await client.addSchedule(byTime: try byTime(on: station))
        let rows = try await client.schedules()
        XCTAssertEqual(rows.count, 1)
        try await client.deleteSchedule(try XCTUnwrap(rows.first))
        let after = try await client.schedules()
        XCTAssertEqual(after, [])
        let storage = try await client.storage()
        XCTAssertNil(storage)
        let bodies = await television.bodies
        XCTAssertTrue(bodies.contains { $0.contains(#""method":"deleteSchedule""#) && $0.contains(#""version":"1.0""#) })
    }

    /// A television that has the disk's read in another version only answers 14 to 1.1: its disk is not known, as
    /// one with no such read at all.
    func testATelevisionWithTheDisksReadInAnotherVersionHasItsDiskNotKnown() async throws {
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                            cookieReceived: Date(), cookieMaxAge: 1_209_600))
        let answer = HTTPResponse(statusCode: 200, body: Data(#"{"error":[14,"getStorageList"],"id":1}"#.utf8))
        let client = ScalarClient(host: Stub.host, transport: StubTransport(always: answer), credentials: credentials)
        let storage = try await client.storage()
        XCTAssertNil(storage)
    }

    /// The older demo television with every error 14 it answers made 12.
    private struct TwelveForFourteen: HTTPTransport {
        let television: DemoTV

        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            var response = try await television.send(request)
            response.body = Data(String(decoding: response.body, as: UTF8.self)
                .replacingOccurrences(of: #""error":[14,"#, with: #""error":[12,"#).utf8)
            return response
        }
    }

    /// The two lists are called as every other sentence of the television's calls them, and a method with no
    /// words of its own is named in brackets, with a space on either side.
    func testWhatAnOlderTelevisionCannotReadIsNamed() {
        let said = { (method: String) in
            ScalarError.rpc(method: method, version: "1.0", code: 12, message: method).explanation
        }
        XCTAssertEqual(said("getScheduleList"), "このテレビは、RecBridge が使う方式での予約一覧の読み取りに対応していません")
        XCTAssertEqual(said("getContentList"), "このテレビは、RecBridge が使う方式での録画一覧の読み取りに対応していません")
        XCTAssertEqual(said("getContentCount"), said("getContentList"))
        XCTAssertEqual(said("getSystemSupportedFunction"),
                       "このテレビは、RecBridge が使う方式での操作 (getSystemSupportedFunction) に対応していません")
    }
}
