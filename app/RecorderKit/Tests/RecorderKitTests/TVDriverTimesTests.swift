import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// A change of the start and the length of a television's reservation made by its times (`TVDriver.update`): what the
/// door turns away, the one request it is, and what is said by the list read after it. What a change comes to with
/// something in its way is `TVDriverTests`', for a reservation that follows its programme, which goes the same way.
@MainActor
final class TVDriverTimesTests: TVDriverBench {
    private static let change = "addSchedule"
    private static let taken = HTTPResponse(statusCode: 200,
                                            body: Data(#"{"result":[{"annotation":0}],"id":2}"#.utf8))
    /// The day after the reservation's, at a quarter past, and a length of its own.
    private nonisolated static let later = weather.start.addingTimeInterval(86_400 + 900)
    private nonisolated static let longer = 2700

    /// Changes `held`, as the television lists it, and hands back what it came to with what was sent for it.
    private func change(_ held: DemoTV.Schedule = weather, on bench: Bench, to repeating: String = "none",
                        start: Date? = nil, durationSec: Int? = nil) async throws
        -> (altered: Altered?, list: [Reservation]?, sent: [String]) {
        bench.world.problem = Self.left
        let before = await bench.gate.asked.count
        let row = try XCTUnwrap(held.row.reservation())
        let (altered, list) = await bench.driver.update(row, .changing(
            quality: "DR", repeating: repeating, disk: nil, start: start, durationSec: durationSec))
        XCTAssertNil(bench.world.line, "a line was left up")
        return (altered, list, Array(await bench.gate.asked.dropFirst(before)))
    }

    /// The one change `bench`'s television was sent.
    private func sent(to bench: Bench, line: UInt = #line) async throws -> NSDictionary {
        let sent = await bench.television.bodies.compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }.filter { $0["method"] as? String == Self.change }
        XCTAssertEqual(sent.count, 1, line: line)
        XCTAssertEqual(sent.first?["version"] as? String, "1.2", line: line)
        return try XCTUnwrap((sent.first?["params"] as? [[String: Any]])?.first, line: line) as NSDictionary
    }

    /// The row as it is listed, with the values asked for and the others its own: the start alone, the length alone,
    /// all three, and the repeat alone. A start in the reservation's own minute and a length that is its own are no
    /// change of either.
    func testAChangeSendsTheRowAsListedWithTheTimesAndTheRepeatAsked() async throws {
        let own = Self.weather
        let cases: [(name: String, repeating: String, start: Date?, durationSec: Int?, changed: DemoTV.Schedule)] = [
            ("the start", "none", Self.later, nil, { var row = own; row.start = Self.later; return row }()),
            ("the start, its seconds dropped", "none", Self.later + 42, own.durationSec,
             { var row = own; row.start = Self.later; return row }()),
            ("the length", "none", nil, Self.longer, { var row = own; row.durationSec = Self.longer; return row }()),
            ("the length, with its own start named", "none", own.start + 20, Self.longer,
             { var row = own; row.durationSec = Self.longer; return row }()),
            ("all three, by the new start's weekday", "mon", Self.later, Self.longer,
             { var row = own; (row.start, row.durationSec, row.repeatType) = (Self.later, Self.longer, "w1")
               return row }()),
            ("the repeat", "daily", own.start, own.durationSec, { var row = own; row.repeatType = "d"; return row }()),
        ]
        for (name, repeating, start, durationSec, changed) in cases {
            let bench = await attached()
            let came = try await change(on: bench, to: repeating, start: start, durationSec: durationSec)

            XCTAssertEqual(came.altered, .done(saying: nil), name)
            XCTAssertEqual(came.sent, [Self.read, Self.change, Self.read], name)
            XCTAssertNil(bench.world.problem, name)
            XCTAssertEqual(came.list?.first { $0.id == own.id }?.tvRow, changed.row, name)
            expectEqual(await bench.television.schedules, [Self.drama, Self.reminder, changed], name)
            expectEqual(try await sent(to: bench), [
                "id": own.id, "type": "recording", "uri": own.row.uri, "title": own.title,
                "startDateTime": changed.startDateTime, "durationSec": changed.durationSec,
                "repeatType": changed.repeatType,
            ] as NSDictionary, name)
        }
    }

    /// Times named for a reservation that follows a programme are not read: what is sent is the same to the byte as
    /// with none, times that would be turned away among them.
    func testTimesNamedForAReservationThatFollowsAProgrammeAreNotRead() async throws {
        var bodies: [[String]] = []
        for (start, durationSec) in [(nil, nil), (Self.later, Self.longer),
                                     (Date(timeIntervalSince1970: 0), 0)] as [(Date?, Int?)] {
            let bench = await attached()
            let before = await bench.television.bodies.count
            let came = try await change(Self.drama, on: bench, to: "daily", start: start, durationSec: durationSec)
            XCTAssertEqual(came.altered, .done(saying: nil))
            bodies.append(Array(await bench.television.bodies.dropFirst(before)))
        }
        XCTAssertEqual(bodies[0].count, 3)
        XCTAssertEqual(bodies[1], bodies[0])
        XCTAssertEqual(bodies[2], bodies[0])
    }

    /// At the door, with nothing read: a start that is not ahead, and no length. After the read, with nothing sent: a
    /// repeat that is not offered at the start that will stand, and a repeat by a programme's name. A row that is as
    /// asked already is sent nothing either, and is a change done, whichever it was made by.
    func testWhatIsTurnedAway() async throws {
        let bench = await attached()
        for (start, durationSec, why) in [
            (Date(), nil, ChangedTimes.startHasPassed), (nil, 0, ReservationTimes.noLength),
            (Self.later, -60, ReservationTimes.noLength),
        ] as [(Date?, Int?, String)] {
            let came = try await change(on: bench, start: start, durationSec: durationSec)
            XCTAssertEqual(came.altered, .notDone(why))
            XCTAssertNil(came.list, why)
            XCTAssertEqual(came.sent, [], why)
            XCTAssertEqual(bench.world.problem, Self.left, "the door wrote over the line")
        }
        for (name, repeating, start) in [
            ("the old start's weekday", "sun", Self.later), ("the new start's weekday, not moved to", "mon", nil),
            ("by a programme's name", "title", Self.later),
        ] as [(String, String, Date?)] {
            let came = try await change(on: bench, to: repeating, start: start)
            XCTAssertEqual(came.altered, .notDone(ReservationTimes.repeatNotTaken), name)
            XCTAssertEqual(came.list?.count, 3, name)
            XCTAssertEqual(came.sent, [Self.read], name)
        }
        for (name, row, start) in [
            ("nothing new", Self.weather, nil), ("nothing new, its own start named", Self.weather, Self.weather.start),
            ("nothing new for one that follows a programme", Self.drama, nil),
        ] as [(String, DemoTV.Schedule, Date?)] {
            let came = try await change(row, on: bench, start: start)
            XCTAssertEqual(came.altered, .done(saying: nil), name)
            XCTAssertEqual(came.list?.count, 3, name)
            XCTAssertEqual(came.sent, [Self.read], name)
        }
        expectEqual(await bench.television.schedules, [Self.drama, Self.reminder, Self.weather])
    }

    /// What the list read after an answered change shows is what counts: another start, another length or another
    /// repeat than those sent is not shown as made, a row gone or on another station is not found, and a read that
    /// fails counts the change, with what was sent in the list read before.
    func testTheListReadAfterItHasToShowWhatWasSent() async throws {
        var made = Self.weather
        (made.start, made.durationSec, made.repeatType) = (Self.later, Self.longer, "d")
        func with(_ change: (inout DemoTV.Schedule) -> Void) -> DemoTV.Schedule {
            var row = made
            change(&row)
            return row
        }
        let cases: [(name: String, listed: DemoTV.Schedule?, altered: Altered)] = [
            ("as sent", made, .done(saying: nil)),
            ("under another title", with { $0.title = "サンプル紀行" }, .done(saying: nil)),
            ("the old start", with { $0.start = Self.weather.start }, .notDone(TVDriver.changeNotReflected)),
            ("the old length", with { $0.durationSec = Self.weather.durationSec },
             .notDone(TVDriver.changeNotReflected)),
            ("the old repeat", with { $0.repeatType = "1" }, .notDone(TVDriver.changeNotReflected)),
            ("gone", nil, .notDone(TVDriver.goneAfterAChange)),
            ("another station", with { $0.serviceID = 1040 }, .notDone(TVDriver.goneAfterAChange)),
            ("a programme's", with { $0.eventId = 50101 }, .notDone(TVDriver.goneAfterAChange)),
        ]
        for (name, listed, altered) in cases {
            let bench = await attached()
            let after = [Self.drama] + (listed.map { [$0] } ?? [])
            await bench.gate.answer(Self.change, with: Self.taken)
            await bench.gate.before(Self.change) { await bench.television.put(after) }
            let came = try await change(on: bench, to: "daily", start: Self.later, durationSec: Self.longer)
            XCTAssertEqual(came.altered, altered, name)
            XCTAssertEqual(came.list?.count, after.count, name)
            XCTAssertEqual(came.sent, [Self.read, Self.change, Self.read], name)
        }

        let bench = await attached()
        await bench.gate.before(Self.change) { await bench.gate.silence(Self.read) }
        let came = try await change(on: bench, to: "daily", start: Self.later, durationSec: Self.longer)
        XCTAssertEqual(came.altered, .done(saying: nil))
        XCTAssertEqual(came.list?.count, 3)
        XCTAssertEqual(came.list?.first { $0.id == made.id }?.tvRow, made.row)
    }

    /// Silence at the change may be one that arrived: nothing is sent after it, and the list read before is handed
    /// back as it was.
    func testSilenceAtTheChange() async throws {
        let bench = await attached()
        await bench.gate.silence(Self.change)
        let came = try await change(on: bench, start: Self.later)
        XCTAssertEqual(came.altered, .notDone(TVDriver.mayHaveArrived))
        XCTAssertEqual(came.sent, [Self.read, Self.change])
        XCTAssertEqual(came.list?.first { $0.id == Self.weather.id }?.start, Self.weather.start)
    }

    /// Other recordings that overlap it on its station once its times are changed are said by name, after what the
    /// change left marked, whose sentence says the reservation was changed and not its repeat. Not one that only
    /// touches it, one on another station, or a viewing reservation; and nothing after a change of the repeat alone.
    func testWhatItOverlapsOnItsStationIsSaidAfterwards() async throws {
        func row(_ number: Int, _ title: String, after seconds: TimeInterval, on serviceID: Int = 1032,
                 type: String = "recording") -> DemoTV.Schedule {
            DemoTV.Schedule(id: "\(type).\(number)", type: type, serviceID: serviceID, station: "サンプル放送",
                            title: title, start: Self.later + seconds)
        }
        let beside = [row(51, "サンプル寄席", after: 600), row(52, "サンプル紀行", after: 1800),
                      row(53, "サンプル劇場", after: 0, on: 1040), row(54, "サンプル映画", after: 60, type: "reminder")]
        let first = "「サンプル寄席」（サンプル放送 \(TVDriver.said(Self.later + 600))）"
        let second = "「サンプル紀行」（サンプル放送 \(TVDriver.said(Self.later + 1800))）"
        let overlaps = "テレビには、同じ局で時間の重なる録画予約があります: "

        var bench = await attached(holding: [Self.weather] + beside)
        var came = try await change(on: bench, start: Self.later)
        XCTAssertEqual(came.altered, .done(saying: overlaps + first))

        bench = await attached(holding: [Self.weather] + beside)
        came = try await change(on: bench, start: Self.later, durationSec: 3600)
        // In the order of the television's list, the newest first.
        XCTAssertEqual(came.altered, .done(saying: overlaps + second + "、" + first))

        // Marked by the change as well.
        bench = await attached(holding: [Self.weather] + beside)
        let gate = bench.gate, television = bench.television
        var moved = Self.weather, marked = beside
        moved.start = Self.later
        marked[0].overlapStatus = "fullyOverlapped"
        let after = [moved] + marked
        await gate.before(Self.change) { await gate.before(Self.read) { await television.put(after) } }
        came = try await change(on: bench, start: Self.later)
        XCTAssertEqual(came.altered, .done(saying: "「サンプル天気」の予約を変更したため、\(first)がほかの予約と重なり、"
            + "録画されないことがあります。" + overlaps + first))

        // Beside it already, and only the repeat changed.
        bench = await attached(holding: [moved] + beside)
        came = try await change(moved, on: bench, to: "daily")
        XCTAssertEqual(came.altered, .done(saying: nil))
    }
}
