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

    /// The demo's recorder behind a line that answers the nth create, counted from nought, otherwise: refused with a
    /// code and not carried out, or carried out and its answer lost.
    private actor Line: HTTPTransport {
        enum Fault: Sendable { case refused, answerLost }

        private let recorder = DemoRecorder()
        private let faults: [Int: Fault]
        private var creates = 0
        private(set) var deletes = 0

        init(_ faults: [Int: Fault]) { self.faults = faults }

        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            let action = request.headers.first { $0.key.lowercased() == "soapaction" }?.value ?? ""
            if action.contains("X_DeleteRecordSchedule") { deletes += 1 }
            guard action.contains("X_CreateRecordSchedule") else { return try await recorder.send(request) }
            creates += 1
            switch faults[creates - 1] {
            case nil: return try await recorder.send(request)
            case .answerLost?:
                _ = try await recorder.send(request)
                throw TransportError.transport("The request timed out.")
            case .refused?:
                let body = "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\"><s:Body><s:Fault><detail>"
                    + "<UPnPError xmlns=\"urn:schemas-upnp-org:control-1-0\"><errorCode>899</errorCode></UPnPError>"
                    + "</detail></s:Fault></s:Body></s:Envelope>"
                return HTTPResponse(statusCode: 500, body: Data(body.utf8))
            }
        }
    }

    /// One check on a recorder of its own: what it said, what it threw, how many deletes it sent, and that the
    /// recorder's reservations are as they were.
    private func rehearse(_ faults: [Int: Line.Fault] = [:],
                          _ steps: @MainActor (SlotCheck) async throws -> Void) async throws
        -> (said: [String], failure: String?, deletes: Int) {
        let line = Line(faults)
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
}
