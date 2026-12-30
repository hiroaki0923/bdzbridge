import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// A change of the start and the length of one of the recorder's reservations made by its times
/// (`RecorderDriver.update`): the new one made and then the old one deleted, what each of the two comes to, and what
/// is left of the old. What a change that leaves the times alone does is `RecorderReservationWritesTests`'. On a link
/// of each test's own to a recorder that plays its answers (`PlayingRecorder`).
@MainActor
final class RecorderTimesTests: XCTestCase {
    private static let list = "X_GetRecordScheduleList", create = "X_CreateRecordSchedule"
    private static let delete = "X_DeleteRecordSchedule", update = "X_UpdateRecordSchedule"
    /// A line an earlier operation left on the screen.
    private static let left = "left by the request before"
    private typealias Row = (id: String, request: ReservationRequest)

    /// Nine in the evening in Japan on Sunday 23 October 2033, and a day before it, when a change is asked.
    private static let start = Date(timeIntervalSince1970: 2_013_681_600)
    private static let before = start.addingTimeInterval(-86_400)
    /// The next evening at half past, and a length of its own.
    private static let later = start.addingTimeInterval(86_400 + 1800)
    private static let longer = 5400

    private static func byTime(_ title: String, at start: Date, for durationSec: Int = 1800, serviceID: Int = 1024,
                               quality: Int = 240, repeatCode: String = "1", eventID: Int? = nil,
                               destination: String = "HDD") -> ReservationRequest {
        ReservationRequest(title: title, start: start, durationSec: durationSec, repeatCode: repeatCode,
                           broadcastingType: 2, serviceID: serviceID, qualityCode: quality, eventID: eventID,
                           destination: destination)
    }

    /// The reservation asked about, the one its change makes, and another beside it.
    private static let old: Row = ("0x9001", byTime("サンプルテレビ 10/23 21:00", at: start))
    private static let new: Row = ("0x9005", byTime("サンプルテレビ 10/24 21:30", at: later, for: longer, quality: 100,
                                                    repeatCode: "d"))
    private static let beside: Row = ("0x9002", byTime("サンプル紀行", at: start, serviceID: 1032, eventID: 0x3122))

    private struct Came: Equatable {
        var result: Altered?
        /// The ids of the list handed back.
        var list: [String]?
        var problem: String?
        var asked: [String]
    }

    // MARK: - both answered

    /// The list read, the new reservation made as it was asked for, the old one deleted by its id, and the list read
    /// again: done, with nothing said, all under the change's line. No update is sent.
    func testTheNewOneIsMadeAndThenTheOldOneDeleted() async throws {
        let scene = try await connected(lists: [[Self.old, Self.beside], [Self.new, Self.beside]])
        let begun = scene.world.begun.count
        let came = try await change(scene)
        XCTAssertEqual(came, Came(result: .done(saying: nil), list: ["0x9005", "0x9002"], problem: nil,
                                  asked: [Self.list, Self.create, Self.delete, Self.list]))
        XCTAssertEqual(scene.world.begun.count, begun + 1)
        XCTAssertNil(scene.world.line)
        let bodies = await scene.recorder.bodies
        XCTAssertTrue(bodies[1].contains(Soap.escape(XsrsElements.create(Self.new.request))), bodies[1])
        XCTAssertTrue(bodies[2].contains("<RecordScheduleID>0x9001</RecordScheduleID>"), bodies[2])
    }

    /// A list that goes on having the old row a moment after its delete does not bring it back, and names it in
    /// nothing; and one that cannot be read leaves the change done, with the old row out of the list read before.
    func testTheOldRowIsNeverHandedBackOrNamed() async throws {
        var overlapping = Self.new
        overlapping.request = Self.byTime("サンプルテレビ 10/23 21:10", at: Self.start + 600)
        var scene = try await connected(lists: [[Self.old, Self.beside], [Self.old, overlapping, Self.beside]])
        var came = try await change(scene, to: "none", quality: "LSR", start: Self.start + 600, durationSec: nil)
        XCTAssertEqual(came.result, .done(saying: nil))
        XCTAssertEqual(came.list, ["0x9005", "0x9002"])

        scene = try await connected(lists: [[Self.old, Self.beside]], failingAfter: true)
        came = try await change(scene)
        XCTAssertEqual(came.result, .done(saying: nil))
        XCTAssertEqual(came.list, ["0x9002"])
        XCTAssertNotNil(came.problem)
    }

    /// The other recordings that overlap the new one on its station are said by name, with the station as the guide
    /// has it and without it where it has none; not one that touches it or is on another station.
    func testWhatTheNewOneOverlapsIsSaid() async throws {
        let others: [Row] = [("0x9010", Self.byTime("サンプル寄席", at: Self.later + 600, eventID: 7)),
                             ("0x9011", Self.byTime("サンプル劇場", at: Self.later - 600)),
                             ("0x9012", Self.byTime("サンプル映画", at: Self.later - 1800)),
                             ("0x9013", Self.byTime("サンプル紀行", at: Self.later, serviceID: 1032))]
        for named in [true, false] {
            let scene = try await connected(lists: [[Self.old] + others, [Self.new] + others])
            if named {
                let store = try temporaryStore()
                try await store.replace([GuideService(serviceID: 1024, name: "サンプルテレビ", programs: [])],
                                        broadcasting: "td")
                scene.world.cache = store
            }
            let came = try await change(scene)
            let station = named ? "サンプルテレビ " : ""
            XCTAssertEqual(came.result, .done(saying: "レコーダーには、同じ局で時間の重なる録画予約があります: "
                + "「サンプル寄席」（\(station)10/24 21:40）、「サンプル劇場」（\(station)10/24 21:20）"))
        }
    }

    // MARK: - one of the two not answered as taken

    /// The new one turned down, said as a new reservation's refusal is: by the disk it named, and as the error says it
    /// for the internal one. Nothing is deleted.
    func testTheNewOneTurnedDownLeavesTheOld() async throws {
        for code in ["402", "804", "820"] {
            let scene = try await connected(lists: [[Self.old, Self.beside]], create: Stub.fault(code))
            let said = RecorderDisk.turnedDown(Self.fault(code, Self.create), sentTo: "HDD", usb: nil)
            expectEqual(try await change(scene), Came(result: .notDone(said), list: ["0x9001", "0x9002"],
                                                      problem: said, asked: [Self.list, Self.create]), code)
        }
    }

    /// Silence at the new one: it may have been made, so nothing is deleted or sent again, and the result says that
    /// the old one stands after what the line says.
    func testSilenceAtTheNewOneLeavesTheOld() async throws {
        let scene = try await connected(lists: [[Self.old, Self.beside]], silentTo: Self.create)
        expectEqual(try await change(scene), Came(
            result: .notDone(RecorderDriver.mayHaveArrived + RecorderDriver.oldOneKept), list: ["0x9001", "0x9002"],
            problem: RecorderDriver.mayHaveArrived, asked: [Self.list, Self.create]))
        XCTAssertTrue(scene.link.session.unreachable)
    }

    /// The old one's delete not gone through, what became of the old one is what the list read after it says. Turned
    /// down, or answered that there is no such reservation, with both in that list: said as not deleted. Sent once.
    func testTheOldOneStillListedAfterItsDeleteIsSaid() async throws {
        let both = [[Self.old, Self.beside], [Self.new, Self.old, Self.beside]]
        for code in ["402", "804", "820"] {
            let scene = try await connected(lists: both, delete: Stub.fault(code))
            let came = try await change(scene)
            XCTAssertEqual(came.result, .notDone(RecorderDriver.oldOneNotDeleted), code)
            XCTAssertEqual(came.list, ["0x9005", "0x9001", "0x9002"], code)
            XCTAssertNil(came.problem, code)
            XCTAssertEqual(came.asked.filter { $0 != Self.list }, [Self.create, Self.delete], code)
            XCTAssertEqual(came.asked.last, Self.list, code)
        }
    }

    /// Answered that there is no such reservation, and the list read for that without the old one: it went meanwhile,
    /// and the change is done as one whose delete was taken, with what the new one overlaps said and no read more.
    func testTheOldOneGoneByItselfIsAChangeDone() async throws {
        let other: Row = ("0x9010", Self.byTime("サンプル寄席", at: Self.later + 600, eventID: 7))
        for code in ["804", "820"] {
            let scene = try await connected(lists: [[Self.old, other], [Self.new, other]], delete: Stub.fault(code))
            expectEqual(try await change(scene), Came(
                result: .done(saying: "レコーダーには、同じ局で時間の重なる録画予約があります: 「サンプル寄席」（10/24 21:40）"),
                list: ["0x9005", "0x9010"], problem: nil, asked: [Self.list, Self.create, Self.delete, Self.list]),
                        code)
        }
    }

    /// With no list to be had after the delete, nothing says what became of the old one, and the result says so: after
    /// silence, which may be a delete that arrived, the recorder lost; and after a refusal whose read again fails. The
    /// list read before is handed back.
    func testTheOldOneNotMadeSureOfIsSaid() async throws {
        var scene = try await connected(lists: [[Self.old, Self.beside]], silentTo: Self.delete)
        expectEqual(try await change(scene), Came(
            result: .notDone(RecorderDriver.oldOneNotMadeSureOf), list: ["0x9001", "0x9002"],
            problem: RecorderDriver.mayHaveArrived, asked: [Self.list, Self.create, Self.delete]))
        XCTAssertTrue(scene.link.session.unreachable)

        scene = try await connected(lists: [[Self.old, Self.beside]], failingAfter: true, delete: Stub.fault("402"))
        let came = try await change(scene)
        XCTAssertEqual(came.result, .notDone(RecorderDriver.oldOneNotMadeSureOf))
        XCTAssertEqual(came.list, ["0x9001", "0x9002"])
        XCTAssertEqual(came.asked, [Self.list, Self.create, Self.delete, Self.list])
    }

    /// The recorder let go of while the new one was out: the delete is not sent, since the id is another recorder's
    /// by then, and the result says that the old one is left, with no list. Let go of during the read, nothing is
    /// sent at all.
    func testTheRecorderLetGoOfOnTheWay() async throws {
        for (held, result, sent) in [
            (Self.create, Altered.notDone(RecorderDriver.oldOneNotDeleted), [Self.list, Self.create]),
            (Self.list, .notDone(Self.left), [Self.list]),
        ] {
            let scene = try await connected(lists: [[Self.old, Self.beside]])
            await scene.recorder.holdTheNext(held)
            let asking = Task { try? await self.change(scene) }
            try await scene.recorder.whenHeld()
            scene.link.forgetTheDevice()
            scene.world.problem = Self.left
            await scene.recorder.letGo()
            let came = try await within(10, "the change never came back") { await asking.value }
            XCTAssertEqual(came, Came(result: result, list: nil, problem: Self.left, asked: sent), held)
        }
    }

    // MARK: - what is not sent

    /// Turned away at the door with nothing read: a start not ahead, and no length. After the read with nothing
    /// written: the row gone, its id on another start, and a repeat or a mode the new start is not offered.
    func testWhatIsTurnedAway() async throws {
        for (start, durationSec, why) in [
            (Self.before, nil, ChangedTimes.startHasPassed), (Self.later, 0, ReservationTimes.noLength),
        ] as [(Date?, Int?, String)] {
            let scene = try await connected(lists: [[Self.old]])
            expectEqual(try await change(scene, start: start, durationSec: durationSec),
                        Came(result: .notDone(why), list: nil, problem: Self.left, asked: []))
        }
        var moved = Self.old
        moved.request.start += 3600
        for (rows, why) in [([Self.beside], RecorderDriver.notInList),
                            ([moved, Self.beside], RecorderDriver.renumbered)] {
            let scene = try await connected(lists: [rows])
            expectEqual(try await change(scene),
                        Came(result: .notDone(why), list: rows.map(\.id), problem: nil, asked: [Self.list]))
        }
        for (repeating, quality) in [("sun", "DR"), ("title", "DR"), ("none", "no such mode")] {
            let scene = try await connected(lists: [[Self.old]])
            expectEqual(try await change(scene, to: repeating, quality: quality),
                        Came(result: .notDone(RecorderDriver.notInTheTables), list: ["0x9001"], problem: nil,
                             asked: [Self.list]))
        }
    }

    /// Times that are the reservation's own, and any named for one that follows its programme, go as an update that
    /// is the same to the byte as one that names none.
    func testAChangeThatLeavesTheTimesIsAnUpdate() async throws {
        let followed: Row = ("0x9001", Self.byTime("サンプル劇場", at: Self.start, eventID: 0x3121))
        for (row, start, durationSec) in [(Self.old, Self.start + 30, 1800), (followed, Self.later, Self.longer)] {
            var bodies: [[String]] = []
            for names in [false, true] {
                let scene = try await connected(lists: [[row]])
                let came = try await change(scene, row, to: "daily", quality: "LSR", start: names ? start : nil,
                                            durationSec: names ? durationSec : nil)
                XCTAssertEqual(came.asked, [Self.list, Self.update, Self.list])
                bodies.append(await scene.recorder.bodies)
            }
            XCTAssertEqual(bodies[0], bodies[1])
        }
    }

    // MARK: - the request

    /// The new one is on the old one's station and disk, unless another is named, with the title's ending moved where
    /// it is the old start as the app writes one, and the title kept whole otherwise.
    func testTheRequestOfTheNewOne() throws {
        let row = try XCTUnwrap(Self.rows([("0x9001", Self.byTime("サンプルテレビ 10/23 21:00", at: Self.start,
                                                                   destination: "USBHDD"))]).first)
        let times = try XCTUnwrap(row.times(changedTo: Self.later, durationSec: nil))
        func made(_ destination: String?) -> ReservationRequest? {
            ReservationRequest(remaking: row, at: times, quality: "DR", repeating: "mon", destination: destination)
        }
        XCTAssertEqual(made(nil), Self.byTime("サンプルテレビ 10/24 21:30", at: Self.later, quality: 100,
                                              repeatCode: "w1", destination: "USBHDD"))
        XCTAssertEqual(made("HDD")?.destination, "HDD")
        for (title, moved) in [
            ("サンプルテレビ 10/23 21:00", "サンプルテレビ 10/24 21:30"), ("サンプル劇場", "サンプル劇場"),
            ("サンプルテレビ 10/23 21:00 再", "サンプルテレビ 10/23 21:00 再"),
            ("サンプルテレビ 110/23 21:00", "サンプルテレビ 110/23 21:00"), ("", ""),
        ] {
            XCTAssertEqual(ReservationRequest.title(title, movedFrom: Self.start, to: Self.later), moved)
        }
    }

    /// Which times are a change: none of a start in the reservation's own minute, none of its own length, and none for
    /// a viewing reservation or one that follows a programme. A length alone keeps the start to the second.
    func testWhichTimesAreAChange() throws {
        var row = try XCTUnwrap(Self.rows([Self.old]).first)
        row.start += 5
        XCTAssertNil(row.times(changedTo: nil, durationSec: nil))
        XCTAssertNil(row.times(changedTo: Self.start + 59, durationSec: 1800))
        let longer = try XCTUnwrap(row.times(changedTo: Self.start, durationSec: 60))
        XCTAssertEqual([longer.start, longer.start + 60], [Self.start + 5, Self.start + 65])
        XCTAssertFalse(longer.movesTheStart)
        let moved = try XCTUnwrap(row.times(changedTo: Self.later + 59, durationSec: nil))
        XCTAssertEqual(moved, ChangedTimes(start: Self.later, durationSec: 1800, movesTheStart: true))
        XCTAssertNil(moved.whyNot(now: Self.before))
        XCTAssertEqual(moved.whyNot(now: Self.later), ChangedTimes.startHasPassed)
        row.kind = .viewing
        XCTAssertNil(row.times(changedTo: Self.later, durationSec: 60))
        row.kind = .recording
        row.eventID = 7
        XCTAssertNil(row.times(changedTo: Self.later, durationSec: 60))
    }

    // MARK: - the demo's recorder

    /// The invented recorder takes an update that names other times with no error and lists the reservation in the mode
    /// sent and at the times it had, as a real one did. A change through the driver makes the one of the new times.
    func testTheDemosRecorder() async throws {
        let recorder = DemoRecorder()
        let client = RecorderClient(host: Stub.host, transport: recorder)
        try await client.create(Self.old.request)
        let listed = try await client.reservations()
        let made = try XCTUnwrap(listed.first { $0.title == Self.old.request.title })
        try await client.updateReservation(id: made.id, Self.byTime(made.title, at: Self.later, for: Self.longer,
                                                                    quality: 100))
        let after = try await client.reservations()
        let row = try XCTUnwrap(after.first { $0.id == made.id })
        XCTAssertEqual(row.start, Self.start)
        XCTAssertEqual(row.durationSec, 1800)
        XCTAssertEqual(row.qualityCode, 100)

        let world = LinkWorld()
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver()
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        let came = await driver.update(row, quality: "DR", repeating: "none", disk: nil, start: Self.later,
                                       durationSec: Self.longer, now: Self.before)
        XCTAssertEqual(came.altered, .done(saying: nil))
        XCTAssertEqual(came.list?.count, after.count)
        XCTAssertNil(came.list?.first { $0.id == made.id })
        XCTAssertEqual(came.list?.filter { $0.start == Self.later && $0.durationSec == Self.longer }.map(\.title),
                       ["サンプルテレビ 10/24 21:30"])
    }

    // MARK: - the scene

    private typealias Scene = (world: LinkWorld, link: DeviceLink, driver: RecorderDriver, recorder: PlayingRecorder)

    /// A recorder connected to a moment ago that gives `lists` in turn, the last again once they run out -- or a
    /// refusal after them, `failingAfter` -- and takes every write but for the answers given.
    private func connected(lists: [[Row]], failingAfter: Bool = false,
                           create: HTTPResponse = Stub.soap("X_CreateRecordSchedule"),
                           delete: HTTPResponse = Stub.soap("X_DeleteRecordSchedule"),
                           silentTo silent: String? = nil) async throws -> Scene {
        let world = LinkWorld()
        let answers = lists.map { Stub.soap(Self.list, result: Self.listing($0), totalMatches: $0.count) }
        let recorder = try PlayingRecorder([Self.list: answers + (failingAfter ? [Stub.fault("402")] : []),
                                            Self.create: [create], Self.delete: [delete],
                                            Self.update: [Stub.soap(Self.update)]],
                                           silentTo: silent.map { [$0] } ?? [], udn: DeviceLinkTests.udn)
        addTeardownBlock { await recorder.letGo() }
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        await recorder.forget()
        world.problem = Self.left
        return (world, link, driver, recorder)
    }

    private func change(_ scene: Scene, _ row: Row = old, to repeating: String = "daily", quality: String = "DR",
                        start: Date? = later, durationSec: Int? = longer) async throws -> Came {
        let held = try XCTUnwrap(Self.rows([row]).first)
        let came = await scene.driver.update(held, quality: quality, repeating: repeating, disk: nil, start: start,
                                             durationSec: durationSec, now: Self.before)
        return Came(result: came.altered, list: came.list?.map(\.id), problem: scene.world.problem,
                    asked: await scene.recorder.actions)
    }

    private static func rows(_ rows: [Row]) throws -> [Reservation] {
        try XsrsParse.items(inResult: listing(rows)).compactMap(XsrsParse.reservation)
    }

    private static func listing(_ rows: [Row]) -> String {
        let open = "<xsrs xmlns=\"\(Upnp.xsrsMetadataNamespace)\">", close = "</xsrs>"
        return open + rows.map {
            XsrsElements.update(id: $0.id, $0.request).replacingOccurrences(of: open, with: "")
                .replacingOccurrences(of: close, with: "")
        }.joined() + close
    }

    private static func fault(_ code: String, _ action: String) -> RecorderError {
        RecorderError.soap(action: action, status: 500, code: code, body: "")
    }
}
