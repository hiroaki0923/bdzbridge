import Foundation
import XCTest
import RecorderKit

/// The checks of a reservation made by its times where another is there already (`SlotCheck`), rehearsed on the
/// demo's recorder before they are run on a real one. Nothing goes on the LAN, and the pauses are not waited out.
///
/// The demo's recorder takes every create and names no clash: what a real one answers a second one is what the checks
/// are for. What is held here is that they delete what they made and nothing else, whatever they are answered.
@MainActor
final class SlotCheckRehearsalTests: XCTestCase {
    private static let host = "192.0.2.63"
    private static let service = 1024

    /// The demo's recorder behind a line that answers the nth create or the nth change, counted from nought,
    /// otherwise: refused with a code and not carried out, or carried out and its answer lost; or, for a change, taken
    /// by making a reservation of what it asks beside the one it names.
    private actor Line: HTTPTransport {
        enum Fault: Sendable { case refused, answerLost, makesAnother }

        private let recorder = DemoRecorder()
        private let faults: [Int: Fault], changes: [Int: Fault]
        private var creates = 0, updates = 0
        private(set) var deletes = 0

        init(_ faults: [Int: Fault], changes: [Int: Fault]) {
            self.faults = faults
            self.changes = changes
        }

        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            let action = request.headers.first { $0.key.lowercased() == "soapaction" }?.value ?? ""
            if action.contains("X_DeleteRecordSchedule") { deletes += 1 }
            let fault: Fault?
            if action.contains("X_CreateRecordSchedule") {
                fault = faults[creates]
                creates += 1
            } else if action.contains("X_UpdateRecordSchedule") {
                fault = changes[updates]
                updates += 1
            } else {
                return try await recorder.send(request)
            }
            switch fault {
            case nil: return try await recorder.send(request)
            case .answerLost?:
                _ = try await recorder.send(request)
                throw TransportError.transport("The request timed out.")
            case .makesAnother?:
                var create = request
                create.headers = request.headers.mapValues { Self.asACreate($0) }
                create.body = request.body.map { Data(Self.asACreate(String(decoding: $0, as: UTF8.self)).utf8) }
                return try await recorder.send(create)
            case .refused?:
                let body = "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\"><s:Body><s:Fault><detail>"
                    + "<UPnPError xmlns=\"urn:schemas-upnp-org:control-1-0\"><errorCode>899</errorCode></UPnPError>"
                    + "</detail></s:Fault></s:Body></s:Envelope>"
                return HTTPResponse(statusCode: 500, body: Data(body.utf8))
            }
        }

        private static func asACreate(_ text: String) -> String {
            text.replacingOccurrences(of: "X_UpdateRecordSchedule", with: "X_CreateRecordSchedule")
        }
    }

    /// One check on a recorder of its own: what it said, what it threw, how many deletes it sent, and that the
    /// recorder's reservations are as they were.
    private func rehearse(_ faults: [Int: Line.Fault] = [:], changes: [Int: Line.Fault] = [:],
                          _ steps: @MainActor (SlotCheck) async throws -> Void) async throws
        -> (said: [String], failure: String?, deletes: Int) {
        try await rehearse(on: Line(faults, changes: changes), steps)
    }

    /// The same, of a check that has the driver change what it made, on a link of its own to the same recorder.
    private func rehearse(_ faults: [Int: Line.Fault],
                          byTheDriver steps: @MainActor (SlotCheck, RecorderDriver) async throws -> Void) async throws
        -> (said: [String], failure: String?, deletes: Int) {
        let line = Line(faults, changes: [:])
        let (world, driver, link) = DriverCheck.link(to: Self.host, cache: try temporaryStore())
        world.devices[Self.host] = line
        await link.connect()
        XCTAssertTrue(link.session.connected)
        return try await rehearse(on: line) { try await steps($0, driver) }
    }

    private func rehearse(on line: Line, _ steps: @MainActor (SlotCheck) async throws -> Void) async throws
        -> (said: [String], failure: String?, deletes: Int) {
        let client = RecorderClient(host: Self.host, transport: line)
        let before = try await client.reservations()
        var said: [String] = []
        // Thirty days ahead: past everything the demo's recorder has reserved.
        let hour = (Date().timeIntervalSince1970 / 3600).rounded(.down) * 3600
        let start = Date(timeIntervalSince1970: hour + 30 * 86_400)
        let check = SlotCheck(client, before: before, serviceID: Self.service, start: start, pause: {},
                              say: { said.append($0) })
        var failure: String?
        do { try await steps(check) } catch { failure = "\(error)" }
        let after = try await client.reservations()
        XCTAssertEqual(after, before, "the recorder's reservations are not as they were")
        XCTAssertEqual(said.last, "reservations before \(before.count), after \(before.count)")
        for text in said + [failure ?? ""] {
            XCTAssertFalse(text.contains(Self.host), "the address was said")
            for row in before { XCTAssertFalse(text.contains(row.title), "a title was said") }
        }
        return (said, failure, await line.deletes)
    }

    func testTheSameTimesTwiceLeavesNothing() async throws {
        let (said, failure, deletes) = try await rehearse { try await $0.theSameTimesTwice() }
        XCTAssertNil(failure)
        XCTAssertEqual(deletes, 3)
        for line in ["the first, 300 s: of the check's own listed 1 (by its times 300 s)", "the same again: accepted",
                     "deleted: 3; of the check's own listed now: 0"] {
            XCTAssertTrue(said.contains(line), "not said: \(line) in \(said)")
        }
        XCTAssertTrue(said.contains { $0.hasPrefix("the same start and 180 s: of the check's own listed 3 (")
            && $0.contains("by its times 180 s") }, "\(said)")
    }

    func testByItsTimesAndByItsProgrammeLeavesNothing() async throws {
        let (said, failure, deletes) = try await rehearse {
            try await $0.byItsTimesAndByItsProgramme(0x3a21, durationSec: 1800)
        }
        XCTAssertNil(failure)
        XCTAssertEqual(deletes, 4)
        XCTAssertEqual(said.filter { $0 == "deleted: 2; of the check's own listed now: 0" }.count, 2, "\(said)")
        for name in ["round 1, then by its times", "round 2, then by its programme"] {
            XCTAssertTrue(said.contains { $0.hasPrefix("\(name): of the check's own listed 2 (")
                && $0.contains("by its programme 1800 s") && $0.contains("by its times 1800 s") }, "\(said)")
        }
    }

    /// A second create refused is said by its code and fails nothing. A first one refused ends the check. A second
    /// that met silence and was carried out all the same ends it, and its row is deleted with the first's.
    func testWhatACreateIsAnsweredLeavesNothingEither() async throws {
        let second = try await rehearse([1: .refused]) { try await $0.theSameTimesTwice() }
        XCTAssertNil(second.failure)
        XCTAssertEqual(second.deletes, 2)
        XCTAssertTrue(second.said.contains("the same again: X_CreateRecordSchedule refused, HTTP 500, code 899"),
                      "\(second.said)")
        XCTAssertTrue(second.said.contains("the same again: of the check's own listed 1 (by its times 300 s)"),
                      "\(second.said)")

        let first = try await rehearse([0: .refused]) { try await $0.theSameTimesTwice() }
        XCTAssertEqual(first.failure, "the first, 300 s: not made, so nothing more was tried")
        XCTAssertEqual(first.deletes, 0)

        let silent = try await rehearse([1: .answerLost]) { try await $0.theSameTimesTwice() }
        XCTAssertEqual(silent.failure, "the same again: no answer")
        XCTAssertEqual(silent.deletes, 2)
    }

    /// The demo's recorder takes a change of the times and leaves them as they were, as a real one was seen to. The
    /// check reads each as before, and deletes the one reservation at its own start.
    func testAChangeOfTheTimesLeavesNothing() async throws {
        let (said, failure, deletes) = try await rehearse { try await $0.aChangeOfTheTimes() }
        XCTAssertNil(failure)
        XCTAssertEqual(deletes, 1)
        XCTAssertEqual(Array(said.dropFirst(4).dropLast()), [
            "the length alone, to 180 s: accepted",
            "the length alone, to 180 s: of the check's own listed 1; one under its id: yes; the length: as before;"
                + " the start as before: yes; a programme id: no; reads of the list: 6",
            "the start alone, to a minute later: accepted",
            "the start alone, to a minute later: of the check's own listed 1; one under its id: yes; the start: as"
                + " before; the length as before: yes; a programme id: no; reads of the list: 6",
            "deleted: 1; of the check's own listed now: 0",
        ])
    }

    /// The two changed together by the driver's own step, on a link to the same recorder: a new reservation made and
    /// the old one deleted, read back so, and the new one deleted. A new one refused fails the check with the old one
    /// alone to delete; one whose answer was lost with both, and neither is left.
    func testAChangeOfTheTimesByTheDriverLeavesNothing() async throws {
        let name = "the driver's change, to a minute later and 180 s"
        let failed = "\(name): the recorder does not list one reservation of the new times and none of the old, or the"
            + " driver did not call it done"
        let cases: [([Int: Line.Fault], came: String, listed: String, failure: String?, deletes: Int)] = [
            ([:], "done", "listed 1; of the new times: 1; of the old: 0; reads of the list: 1", nil, 2),
            ([1: .refused], "not done", "listed 1; of the new times: 0; of the old: 1; reads of the list: 6", failed,
             1),
            ([1: .answerLost], "not done", "listed 2; of the new times: 1; of the old: 1; reads of the list: 6", failed,
             2),
        ]
        for (faults, came, listed, failure, deletes) in cases {
            let ended = try await rehearse(faults, byTheDriver: { try await $0.aChangeOfTheTimes(by: $1) })
            XCTAssertEqual(ended.failure, failure, came)
            XCTAssertEqual(ended.deletes, deletes, came)
            XCTAssertTrue(ended.said.contains("\(name): \(came)"), "\(ended.said)")
            XCTAssertTrue(ended.said.contains("\(name): of the check's own \(listed)"), "\(ended.said)")
        }
    }

    /// Changes that are refused are said by their code and fail nothing. One that met silence ends the check, its
    /// reservation deleted at the start it was moved to. And one taken by making a second reservation beside the first
    /// is said by the count, and both are deleted.
    func testWhatAChangeOfTheTimesIsAnsweredLeavesNothingEither() async throws {
        let refused = try await rehearse(changes: [0: .refused, 1: .refused]) { try await $0.aChangeOfTheTimes() }
        XCTAssertNil(refused.failure)
        XCTAssertEqual(refused.deletes, 1)
        for line in [
            "the length alone, to 180 s: X_UpdateRecordSchedule refused, HTTP 500, code 899",
            "the length alone, to 180 s: of the check's own listed 1; one under its id: yes; the length: as before; the"
                + " start as before: yes; a programme id: no; reads of the list: 1",
            "the start alone, to a minute later: X_UpdateRecordSchedule refused, HTTP 500, code 899",
            "the start alone, to a minute later: of the check's own listed 1; one under its id: yes; the start: as"
                + " before; the length as before: yes; a programme id: no; reads of the list: 1",
            "deleted: 1; of the check's own listed now: 0",
        ] {
            XCTAssertTrue(refused.said.contains(line), "not said: \(line) in \(refused.said)")
        }

        let silent = try await rehearse(changes: [1: .answerLost]) { try await $0.aChangeOfTheTimes() }
        XCTAssertEqual(silent.failure, "the start alone, to a minute later: no answer")
        XCTAssertEqual(silent.deletes, 1)

        let another = try await rehearse(changes: [1: .makesAnother]) { try await $0.aChangeOfTheTimes() }
        XCTAssertNil(another.failure)
        XCTAssertEqual(another.deletes, 2)
        XCTAssertTrue(another.said.contains("the start alone, to a minute later: of the check's own listed 2; one under"
                                            + " its id: yes; the start: as before; the length as before: yes; a"
                                            + " programme id: no; reads of the list: 6"), "\(another.said)")
    }
}
