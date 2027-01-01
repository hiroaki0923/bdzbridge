import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The recorder answers UPnP error 402 to any deviation in a request, so these compare whole payload strings
/// rather than parsed shapes.
final class XsrsVectorTests: XCTestCase {
    private func request(from input: [String: Any]) throws -> ReservationRequest {
        let start = try XCTUnwrap(RecorderTime.parse(input.string("start")), "unparsable start in the vector")
        return ReservationRequest(
            title: input.string("title"),
            start: start,
            durationSec: try XCTUnwrap(input.int("duration_sec")),
            repeatCode: input.string("repeat_code"),
            broadcastingType: try XCTUnwrap(input.int("broadcasting_type")),
            serviceID: try XCTUnwrap(input.int("service_id")),
            qualityCode: try XCTUnwrap(input.int("quality_code")),
            eventID: input.int("event_id")
        )
    }

    func testSoapBodyMatchesTheVector() throws {
        let example = try Vectors.load("xsrs.json").dictionary("soap").dictionary("example")
        let arguments = example.list("args").compactMap { pair -> (String, String)? in
            guard let pair = pair as? [String], pair.count == 2 else { return nil }
            return (pair[0], pair[1])
        }
        XCTAssertEqual(Soap.body(service: example.string("service"), action: example.string("action"),
                                 arguments: arguments),
                       example.string("body"))
    }

    func testCreateElementsMatchTheVectors() throws {
        let cases = try Vectors.load("xsrs.json").dictionaries("create_elements")
        XCTAssertFalse(cases.isEmpty)
        for testCase in cases {
            let built = XsrsElements.create(try request(from: testCase.dictionary("input")))
            XCTAssertEqual(built, testCase.string("elements"), testCase.string("name"))
        }
    }

    func testUpdateElementsCarryTheID() throws {
        let vector = try Vectors.load("xsrs.json").dictionary("update_elements")
        let built = XsrsElements.update(id: vector.string("reservation_id"),
                                        try request(from: vector.dictionary("input")))
        XCTAssertEqual(built, vector.string("elements"))
    }

    /// The recorder takes a reservation to its USB disk in the very request the official app sends for the
    /// internal disk, with that one value changed: anything else that moved would be refused.
    func testAReservationToTheUSBDiskIsTheOfficialRequestWithOnlyItsDiskChanged() throws {
        let captured = try XCTUnwrap(Vectors.load("xsrs.json").dictionaries("create_elements")
            .first { $0.string("name").hasPrefix("captured") })
        let official = captured.string("elements")
        XCTAssertEqual(official.components(separatedBy: ">HDD<").count, 2, "the internal disk is named once")
        var request = try request(from: captured.dictionary("input"))
        request.destination = "USBHDD"

        XCTAssertEqual(XsrsElements.create(request),
                       official.replacingOccurrences(of: "<recordDestinationID>HDD</recordDestinationID>",
                                                     with: "<recordDestinationID>USBHDD</recordDestinationID>"))
    }

    /// A change sends back the disk the recorder named, now read from the recorder's own text. For the internal
    /// disk that has to come out as the official app sends it, or the recorder refuses the change.
    func testAChangeOfAReservationReadFromTheRecorderSendsTheInternalDiskAsCaptured() throws {
        let vector = try Vectors.load("xsrs.json").dictionary("parse_reservation")
        let held = try XCTUnwrap(XsrsParse.reservation(try XmlNode.parse(vector.string("item"))))
        let change = try XCTUnwrap(ReservationRequest(changing: held, quality: try XCTUnwrap(held.qualityName),
                                                      repeating: try XCTUnwrap(held.repeatName)))

        let elements = XsrsElements.update(id: held.id, change)
        XCTAssertEqual(elements.components(separatedBy: "<recordDestinationID>").count, 2, elements)
        XCTAssertTrue(elements.contains("<recordDestinationID>HDD</recordDestinationID>"), elements)
    }

    /// The same item as the recorder lists one on the USB disk: the disk is read from it, not taken for the internal
    /// one when the parser fails to see it, so the change sends it back.
    func testAChangeOfAReservationReadOnTheUSBDiskSendsThatDisk() throws {
        let vector = try Vectors.load("xsrs.json").dictionary("parse_reservation")
        let item = vector.string("item")
        let onUSB = item.replacingOccurrences(of: "<recordDestinationID>HDD</recordDestinationID>",
                                              with: "<recordDestinationID>USBHDD</recordDestinationID>")
        XCTAssertNotEqual(onUSB, item, "the captured item names its disk")
        let held = try XCTUnwrap(XsrsParse.reservation(try XmlNode.parse(onUSB)))
        let change = try XCTUnwrap(ReservationRequest(changing: held, quality: try XCTUnwrap(held.qualityName),
                                                      repeating: try XCTUnwrap(held.repeatName)))

        let elements = XsrsElements.update(id: held.id, change)
        XCTAssertTrue(elements.contains("<recordDestinationID>USBHDD</recordDestinationID>"),
                      "the disk the recorder listed was not read: \(elements)")
    }

    /// On a change the disk is text the recorder wrote, sent back, so it is escaped as the title is.
    func testADisksValueIsEscaped() {
        let request = ReservationRequest(title: "サンプル番組", start: Date(timeIntervalSince1970: 1_790_000_000),
                                         durationSec: 1800, repeatCode: "1", broadcastingType: 2,
                                         serviceID: 0x400, qualityCode: 240, destination: "A&B<C>")
        let elements = XsrsElements.create(request)
        XCTAssertTrue(elements.contains("<recordDestinationID>A&amp;B&lt;C&gt;</recordDestinationID>"), elements)
    }

    func testTitleUpdateElementsCarryOnlyTheChanges() throws {
        let cases = try Vectors.load("xsrs.json").dictionaries("title_update_elements")
        XCTAssertFalse(cases.isEmpty)
        for testCase in cases {
            let input = testCase.dictionary("input")
            let built = XsrsElements.titleUpdate(id: input.string("title_id"),
                                                 title: input["title"] as? String,
                                                 protected: input["protected"] as? Bool,
                                                 isNew: input["is_new"] as? Bool)
            XCTAssertEqual(built, testCase.string("elements"))
        }
    }

    func testReservationParsingMatchesTheVector() throws {
        let vector = try Vectors.load("xsrs.json").dictionary("parse_reservation")
        let item = try XmlNode.parse(vector.string("item"))
        let reservation = try XCTUnwrap(XsrsParse.reservation(item))
        let expected = vector.dictionary("expected")

        XCTAssertEqual(reservation.id, expected.string("id"))
        XCTAssertEqual(reservation.title, expected.string("title"))
        XCTAssertEqual(RecorderTime.format(reservation.start), expected.string("start"))
        XCTAssertEqual(reservation.durationSec, expected.int("duration_sec"))
        XCTAssertEqual(reservation.repeatCode, expected.string("repeat_code"))
        XCTAssertEqual(reservation.broadcastingType, expected.int("broadcasting_type"))
        XCTAssertEqual(reservation.serviceID, expected.int("service_id"))
        XCTAssertEqual(reservation.eventID, expected.int("event_id"))
        XCTAssertEqual(reservation.qualityCode, expected.int("quality_code"))
        XCTAssertEqual(reservation.recording, expected.bool("recording"))
        XCTAssertEqual(reservation.conflict, expected.bool("conflict"))
        XCTAssertEqual(reservation.destination, expected.string("destination"))
        XCTAssertEqual(reservation.sizeMB, expected.int("size_mb"))
        XCTAssertEqual(reservation.creator, expected["creator"] as? String)
        XCTAssertEqual(reservation.genreCode, expected.int("genre_code"))
    }

    /// A reservation read from the recorder is the recorder's: no row of a television's comes with it, and what
    /// tells it apart in a list of both devices is its id with the recorder in front.
    func testAReservationReadFromTheRecorderIsTheRecorders() throws {
        let vector = try Vectors.load("xsrs.json").dictionary("parse_reservation")
        let reservation = try XCTUnwrap(XsrsParse.reservation(try XmlNode.parse(vector.string("item"))))

        XCTAssertEqual(reservation.device, .recorder)
        XCTAssertNil(reservation.tvRow)
        XCTAssertFalse(reservation.id.isEmpty)
        XCTAssertEqual(reservation.listKey.rawValue, "recorder|" + reservation.id)
    }

    func testTitleParsingMatchesTheVectors() throws {
        let cases = try Vectors.load("xsrs.json").dictionaries("parse_title")
        XCTAssertFalse(cases.isEmpty)
        for testCase in cases {
            let item = try XmlNode.parse(testCase.string("item"))
            let title = try XCTUnwrap(XsrsParse.title(item))
            let expected = testCase.dictionary("expected")

            XCTAssertEqual(title.id, expected.string("id"))
            XCTAssertEqual(title.title, expected.string("title"))
            XCTAssertEqual(RecorderTime.format(title.start), expected.string("start"))
            XCTAssertEqual(title.durationSec, expected.int("duration_sec"))
            XCTAssertEqual(title.broadcastingType, expected.int("broadcasting_type"))
            XCTAssertEqual(title.serviceID, expected.int("service_id"))
            XCTAssertEqual(title.qualityCode, expected.int("quality_code"))
            XCTAssertEqual(title.protected, expected.bool("protected"))
            XCTAssertEqual(title.isNew, expected.bool("is_new"))
            XCTAssertEqual(title.destination, expected.string("destination"))
            XCTAssertEqual(title.sizeMB, expected.int("size_mb"))
            XCTAssertEqual(title.genreCode, expected.int("genre_code"))
            XCTAssertEqual(title.lastPlayed.map(RecorderTime.format), expected["last_played"] as? String)
            XCTAssertEqual(title.resumeSec, expected.int("resume_sec"))
        }
    }

    /// The disk in an `X_GetMediaInfo` answer, read as the server reads it: by name wherever it stands, none for an
    /// answer that describes no disk, and the sizes in bytes only for a disk of some size.
    func testADiskIsReadAsTheVectorsSay() throws {
        let cases = try Vectors.load("xsrs.json").dictionary("disks").dictionaries("cases")
        XCTAssertFalse(cases.isEmpty)
        for testCase in cases {
            let name = testCase.string("name")
            XCTAssertTrue(testCase.keys.contains("read"), name)
            let disk = XsrsParse.disk(testCase.string("result"), destination: testCase.string("destination"))
            guard let read = testCase["read"] as? [String: Any] else {
                XCTAssertNil(disk, name)
                continue
            }
            let got = try XCTUnwrap(disk, name)
            XCTAssertEqual(got.destination, read["destination"] as? String, name)
            XCTAssertEqual(got.name, read["name"] as? String, name)
            XCTAssertEqual(got.mounted, read["mounted"] as? Bool, name)
            XCTAssertEqual(got.freeMB, read.int("free_mb"), name)
            XCTAssertEqual(got.totalMB, read.int("total_mb"), name)
            XCTAssertEqual(got.registered, read["registered"] as? String, name)
            XCTAssertEqual(got.takesRecordings, read["takes_recordings"] as? Bool, name)
            XCTAssertEqual(got.freeBytes, read.int("free_bytes"), name)
            XCTAssertEqual(got.totalBytes, read.int("total_bytes"), name)
            XCTAssertEqual(got.identity, read["identity"] as? String, name)
        }
    }

    /// What an answer is, as the server reads it: an answer, a fault with its code at any status, the recorder busy,
    /// this client not registered with it, or a body that is not XML. Asked through the client, which sends a 503
    /// again before it says the recorder is busy, as the server does; here with no pause between the tries.
    func testAnAnswerIsOfTheKindTheVectorsSay() async throws {
        let answers = try Vectors.load("xsrs.json").dictionary("answers")
        let cases = answers.dictionaries("cases")
        XCTAssertFalse(cases.isEmpty)
        XCTAssertEqual(answers.string("action"), "X_DeleteRecordSchedule", "the call the client is asked for here")
        for testCase in cases {
            let name = testCase.string("name")
            let status = try XCTUnwrap(testCase.int("status"), name)
            let answer = HTTPResponse(statusCode: status, body: Data(testCase.string("body").utf8))
            let client = RecorderClient(host: Stub.host, transport: StubTransport(always: answer),
                                        busyRetryDelay: 0...0)
            let kind: (name: String, code: String?)
            do {
                try await client.deleteReservation(id: "0x1")
                kind = ("ok", nil)
            } catch let error as RecorderError {
                kind = Self.kind(of: error, name)
            }
            XCTAssertEqual(kind.name, testCase["kind"] as? String, name)
            XCTAssertEqual(kind.code, testCase["code"] as? String, name)
        }
    }

    /// The kind of answer an error of the client's is, by the names the vectors give the kinds.
    private static func kind(of error: RecorderError, _ name: String) -> (name: String, code: String?) {
        switch error {
        case .soap(_, _, let code?, _): return ("fault", code)
        case .busy: return ("busy", nil)
        case .notRegistered: return ("not_registered", nil)
        case .badResponse: return ("not_xml", nil)
        default:
            XCTFail("\(name): \(error) is of no kind the vectors name")
            return ("", nil)
        }
    }

    /// Why one of the recorder's reservations cannot be changed, as the server refuses a change and the web app
    /// offers none: one being recorded, whatever the clock says, then one whose end has passed, at its end too.
    func testWhyAReservationCannotBeChangedIsWhatTheVectorsSay() throws {
        let vectors = try Vectors.load("xsrs.json")
        let cases = vectors.dictionary("why_not_changing").dictionaries("cases")
        XCTAssertFalse(cases.isEmpty)
        let item = try XmlNode.parse(vectors.dictionary("parse_reservation").string("item"))
        var row = try XCTUnwrap(XsrsParse.reservation(item))
        for testCase in cases {
            let name = testCase.string("name")
            row.recording = try XCTUnwrap(testCase["recording"] as? Bool, name)
            row.start = try XCTUnwrap(RecorderTime.parse(testCase.string("start")), name)
            row.durationSec = try XCTUnwrap(testCase.int("duration_sec"), name)
            XCTAssertEqual(RecorderTime.format(row.end), testCase.string("end"), name)
            let now = try XCTUnwrap(RecorderTime.parse(testCase.string("now")), name)
            XCTAssertEqual(RecorderDriver.whyNot(changing: row, now: now), testCase["why"] as? String, name)
        }
    }

    func testRecorderRuleParsingMatchesTheVector() throws {
        let vector = try Vectors.load("xsrs.json").dictionary("recorder_rules")
        let rules = try XsrsParse.objects(inResult: vector.string("list_result")).map(XsrsParse.recorderRule)
        let expected = vector.dictionaries("parsed")
        XCTAssertEqual(rules.count, expected.count)
        for (rule, row) in zip(rules, expected) {
            XCTAssertEqual(rule.id, row.string("id"))
            XCTAssertEqual(rule.name, row.string("name"))
            XCTAssertEqual(rule.keywords, row["keywords"] as? [String])
            XCTAssertEqual(rule.excluded, row["excluded"] as? [String])
            XCTAssertEqual(rule.logic, row.string("logic"))
            XCTAssertEqual(rule.genreLevel1, row.int("genre_level1"))
            XCTAssertEqual(rule.genreLevel2, row.int("genre_level2"))
            XCTAssertEqual(rule.timeScope, row.string("time_scope"))
            XCTAssertEqual(rule.broadcastingScope, row.string("broadcasting_scope"))
            XCTAssertEqual(rule.qualityCode, row.int("quality_code"))
            XCTAssertEqual(rule.qualityCode4K, row.int("quality_code_4k"))
            XCTAssertEqual(rule.destination, row.string("destination"))
        }
    }

    func testRecorderRuleElementsMatchTheVectors() throws {
        let cases = try Vectors.load("xsrs.json").dictionary("recorder_rules").dictionaries("create_elements")
        XCTAssertFalse(cases.isEmpty)
        for testCase in cases {
            let input = testCase.dictionary("input")
            let request = RecorderRuleRequest(keywords: input["keywords"] as? [String] ?? [],
                                              excluded: input["excluded"] as? [String] ?? [],
                                              logic: input["logic"] as? String ?? "OR",
                                              genreLevel1: input.int("genre_level1"),
                                              genreLevel2: input.int("genre_level2"),
                                              timeScope: input["time_scope"] as? String ?? "ALL",
                                              broadcastingScope: input["broadcasting_scope"] as? String ?? "ALL",
                                              qualityCode: try XCTUnwrap(input.int("quality_code")))
            XCTAssertEqual(XsrsElements.recorderRule(request), testCase.string("elements"), testCase.string("name"))
        }
    }

    /// A keyword condition to the USB disk is each condition the vectors pin with its disk changed and nothing
    /// else: the recorder took every other element of those as they are, and a condition is created and deleted,
    /// never written back, so an element that moved could not be put right in place.
    func testAConditionToTheUSBDiskIsTheConditionWithOnlyItsDiskChanged() throws {
        let cases = try Vectors.load("xsrs.json").dictionary("recorder_rules").dictionaries("create_elements")
        XCTAssertFalse(cases.isEmpty)
        for testCase in cases {
            let input = testCase.dictionary("input")
            let request = RecorderRuleRequest(keywords: input["keywords"] as? [String] ?? [],
                                              excluded: input["excluded"] as? [String] ?? [],
                                              logic: input["logic"] as? String ?? "OR",
                                              genreLevel1: input.int("genre_level1"),
                                              genreLevel2: input.int("genre_level2"),
                                              timeScope: input["time_scope"] as? String ?? "ALL",
                                              broadcastingScope: input["broadcasting_scope"] as? String ?? "ALL",
                                              qualityCode: try XCTUnwrap(input.int("quality_code")),
                                              destination: "USBHDD")
            let pinned = testCase.string("elements")
            XCTAssertEqual(pinned.components(separatedBy: ">HDD<").count, 2, "the internal disk is named once")
            XCTAssertEqual(XsrsElements.recorderRule(request),
                           pinned.replacingOccurrences(of: "<recordDestinationID>HDD</recordDestinationID>",
                                                       with: "<recordDestinationID>USBHDD</recordDestinationID>"),
                           testCase.string("name"))
        }
    }

    /// A condition's disk is read from the list as the request carries it, and one listed with none is on the
    /// internal disk. The list is the captured one with its disk changed, a made-up answer until the recorder has
    /// been seen to list a condition to its USB disk.
    func testAConditionsDiskIsReadBack() throws {
        let captured = try Vectors.load("xsrs.json").dictionary("recorder_rules").string("list_result")
        let onUSB = captured.replacingOccurrences(of: "<recordDestinationID>HDD</recordDestinationID>",
                                                  with: "<recordDestinationID>USBHDD</recordDestinationID>")
        XCTAssertNotEqual(onUSB, captured, "the captured list names a disk")

        let rules = try XsrsParse.objects(inResult: onUSB).map(XsrsParse.recorderRule)
        let named = try XsrsParse.objects(inResult: captured).map { $0.child("recordDestinationID") != nil }
        XCTAssertEqual(rules.map(\.destination), named.map { $0 ? "USBHDD" : "HDD" })
        XCTAssertTrue(named.contains(false), "every condition in the list names a disk")
    }
}
