import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// What a television says it speaks (`TVCapabilities`, `ScalarClient.capabilities`), as the settings report it.
final class TVCapabilitiesTests: XCTestCase {

    /// An older television: the recording service in version 1.0 alone, an avContent it does not have, and an
    /// accessControl that answers an error. It serves no description, and answers a GET with 405 where it takes keys
    /// and 404 elsewhere. Nothing it is asked needs a registration.
    private func anOlderTelevision() -> StubTransport {
        StubTransport { request, _ in
            XCTAssertNil(request.headers["Cookie"], "a registration was sent")
            if request.method == "GET" { return HTTPResponse(statusCode: request.url.path == "/sony/IRCC" ? 405 : 404) }
            let object = try JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any] ?? [:]
            let service = String(request.url.path.dropFirst("/sony/".count))
            switch (service, object["method"] as? String ?? "") {
            case ("system", "getInterfaceInformation"):
                return json(["result": [["productCategory": "tv", "productName": "BRAVIA", "modelName": "KDL-SAMPLE",
                                              "serverName": "", "interfaceVersion": "2.4.0"]], "id": 1])
            case ("system", "getVersions"):
                return json(["result": [["1.0"]], "id": 1])
            case ("system", "getMethodTypes"):
                return json(["results": [["getPowerStatus", [], ["{\"status\":\"string\"}"], "1.0"],
                                              ["getCurrentTime", [], ["string"], "1.0"]], "id": 1])
            case ("recording", "getVersions"):
                return json(["result": [["1.0"]], "id": 1])
            case ("recording", "getMethodTypes"):
                // As `result`, which some answer with in place of `results`.
                return json(["result": [["getScheduleList", ["{\"stIdx\":\"int\",\"cnt\":\"int\"}"],
                                              ["{\"id\":\"string\"}*"], "1.0"]], "id": 1])
            case ("avContent", _):
                return HTTPResponse(statusCode: 404)
            default:
                return json(["error": [12, "nope"], "id": 1])
            }
        }
    }

    func testAnOlderTelevisionIsReadServiceByServiceAndWhatCouldNotBeReadIsSaid() async throws {
        let client = ScalarClient(host: Stub.host, transport: anOlderTelevision(), credentials: MemoryTVCredentials())
        let capabilities = await client.capabilities(knownAs: nil)
        XCTAssertEqual(capabilities.model, "KDL-SAMPLE")
        XCTAssertEqual(capabilities.interfaceVersion, "2.4.0")
        XCTAssertEqual(capabilities.services.map(\.name), TVCapabilities.servicesAsked)
        let recording = try XCTUnwrap(capabilities.services.first { $0.name == "recording" })
        XCTAssertEqual(recording.versions, ["1.0"])
        XCTAssertEqual(recording.methods, [.init(name: "getScheduleList", version: "1.0",
                                                 parameters: ["{\"stIdx\":\"int\",\"cnt\":\"int\"}"],
                                                 results: ["{\"id\":\"string\"}*"])])
        XCTAssertEqual(capabilities.services.first { $0.name == "avContent" }?.failure, "読めませんでした（HTTP 404）")
        XCTAssertEqual(capabilities.services.first { $0.name == "accessControl" }?.failure, "読めませんでした（エラー 12）")

        XCTAssertEqual(capabilities.report(app: "0.5 (1)"), """
            RecBridge 0.5 (1)
            機種: KDL-SAMPLE（2.4.0）
            電源: 読めませんでした（エラー 12）

            予約の一覧: 調べていません（テレビの登録がないため）
            予約の追加: 機能が見当たりません（addSchedule 1.0）
            予約の変更: 機能が見当たりません（addSchedule 1.2）
            予約の削除: 機能が見当たりません（deleteSchedule 1.1、1.0）
            局の一覧: 調べていません（テレビの登録がないため）
            USB ハードディスク: 調べていません（テレビの登録がないため）
            録画の一覧: 調べていません（テレビの登録がないため）
            録画の保護: 分かりません（avContent を読めなかったため）
            録画の削除: 分かりません（avContent を読めなかったため）
            リモコン: 機能が見当たりません（getRemoteControllerInfo 1.0）

            ―― 以下は、お問い合わせ用の詳細です ――
            録画の状態: 読めませんでした（エラー 12）
            Wake-on-LAN の MAC: 読めませんでした（エラー 12）
            リモコンの送り先（機器の説明）: 読めませんでした（HTTP 404）
            リモコンの送り先の応答: /sony/ircc → 404、/sony/IRCC → 405

            system 1.0
              getPowerStatus 1.0 () → ({"status":"string"})
              ほか: getCurrentTime 1.0

            recording 1.0
              getScheduleList 1.0 ({"stIdx":"int","cnt":"int"}) → ({"id":"string"}*)

            avContent: 読めませんでした（HTTP 404）

            accessControl: 読めませんでした（エラー 12）

            読み取りの試し: このテレビの登録が無いため、していません
            """)
    }

    func testATelevisionThatSaysNothingIsReportedAsSuch() async {
        let silent = StubTransport { _, _ in throw TransportError.transport("no answer") }
        let capabilities = await ScalarClient(host: Stub.host, transport: silent, credentials: MemoryTVCredentials())
            .capabilities(knownAs: nil)
        XCTAssertNil(capabilities.model)
        XCTAssertTrue(capabilities.services.allSatisfy { $0.failure != nil })
        XCTAssertTrue(capabilities.report(app: "x").contains("機種: 読めませんでした"))
        XCTAssertEqual(capabilities.keyPlaces.map(\.said), ["/sony/ircc → 応答なし", "/sony/IRCC → 応答なし"])
        XCTAssertEqual(capabilities.keyPlaces.map(\.status), [nil, nil])
    }

    func testTheDemosTelevisionSaysWhatTheAppSpeaksToIt() async throws {
        let client = ScalarClient(host: DemoTV.host, transport: DemoTV(), credentials: MemoryTVCredentials())
        let capabilities = await client.capabilities(knownAs: nil)
        XCTAssertEqual(capabilities.model, DemoTV.model)
        XCTAssertTrue(capabilities.services.allSatisfy { $0.failure == nil })
        let recording = try XCTUnwrap(capabilities.services.first { $0.name == "recording" })
        XCTAssertEqual(recording.versions, ["1.0", "1.1", "1.2"])
        let sent = Set(capabilities.services.flatMap(\.methods).map(\.name))
        XCTAssertEqual(sent, TVCapabilities.methodsSent, "the demo says it speaks every method the app sends")
    }

    /// Where the keys go, read with no cookie where the app holds a registration as well: the description, and a
    /// GET of each place a key is sent to. A newer set names `/sony/ircc` and answers a GET there with 405; an older
    /// one names `/sony/IRCC`, and answers so there; one that takes no keys lists no IRCC service and answers 404 at
    /// both. Nothing else of the description is in the report, and no key is pressed.
    func testWhereTheKeysGoIsReadWithNoCookieByTheDescriptionAndAGetOfEachPlace() async throws {
        let none = DemoTV()
        await none.takesNoKeys()
        let cases: [(String, DemoTV, String, [String])] = [
            ("newer", DemoTV(), "/sony/ircc", ["/sony/ircc → 405", "/sony/IRCC → 404"]),
            ("older", DemoTV(older: true), "/sony/IRCC", ["/sony/ircc → 404", "/sony/IRCC → 405"]),
            ("none", none, "IRCC のサービスが載っていません", ["/sony/ircc → 404", "/sony/IRCC → 404"]),
        ]
        for (name, television, described, answered) in cases {
            await television.knows("BDBridge:test", cookie: "kept")
            let transport = StubTransport { request, _ in try await television.send(request) }
            let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                                cookieReceived: Date(), cookieMaxAge: 1_209_600))
            let capabilities = await ScalarClient(host: Stub.host, transport: transport, credentials: credentials)
                .capabilities(knownAs: nil)
            XCTAssertEqual(capabilities.keysGo, described, name)
            XCTAssertEqual(capabilities.keyPlaces.map(\.said), answered, name)
            let report = capabilities.report(app: "x")
            XCTAssertTrue(report.contains("リモコンの送り先（機器の説明）: \(described)\n"), report)
            XCTAssertTrue(report.contains("リモコンの送り先の応答: \(answered.joined(separator: "、"))\n"), report)
            for secret in ["uuid:", "f84e1700000a", "BRAVIA", "IRCCSCPD", Stub.host] {
                XCTAssertFalse(report.contains(secret), "\(name): \(secret) is in the report")
            }
            let gets = await transport.requests.filter { $0.method == "GET" }
            XCTAssertEqual(gets.map(\.url.path), [TVCapabilities.descriptionPath] + ScalarClient.keyPaths, name)
            XCTAssertEqual(gets.compactMap { $0.headers["Cookie"] }, [], "\(name): a GET carried the cookie")
            let calls = await television.calls
            XCTAssertFalse(calls.contains { $0.hasPrefix("X_SendIRCC") }, "\(name): a key was pressed")
        }
    }

    /// What a description says of where a key goes: the path of its IRCC service's `controlURL` alone, found among
    /// other services and with no host, whatever the description names; or why it says none.
    func testADescriptionIsReadForThePathOfItsIRCCServiceAlone() {
        func described(_ services: String) -> HTTPResponse {
            HTTPResponse(statusCode: 200, body: Data((
                #"<?xml version="1.0"?><root xmlns="urn:schemas-upnp-org:device-1-0"><device>"#
                    + "<friendlyName>見せてはならない名前</friendlyName>"
                    + "<UDN>uuid:00000000-0000-1010-8000-f84e17000000</UDN>"
                    + "<serviceList>\(services)</serviceList></device></root>").utf8))
        }
        let other = "<service><serviceType>urn:schemas-sony-com:service:ScalarWebAPI:1</serviceType>"
            + "<controlURL>/sony/other</controlURL></service>"
        let ircc = { (control: String) in
            "<service><serviceType> urn:schemas-sony-com:service:IRCC:1 </serviceType>"
                + "<controlURL>\(control)</controlURL></service>"
        }
        XCTAssertEqual(TVCapabilities.keyPlace(in: described(other + ircc("/sony/IRCC"))), "/sony/IRCC")
        XCTAssertEqual(TVCapabilities.keyPlace(in: described(ircc("http://\(Stub.host):80/sony/ircc"))), "/sony/ircc",
                       "the host was kept")
        XCTAssertEqual(TVCapabilities.keyPlace(in: described(ircc("/sony/番組"))), "/sony/…")
        XCTAssertEqual(TVCapabilities.keyPlace(in: described(ircc("/sony/ircc?id=見せない"))), "/sony/ircc")
        XCTAssertEqual(TVCapabilities.keyPlace(in: described(ircc(""))), "(空)")
        XCTAssertEqual(TVCapabilities.keyPlace(in: described(ircc("http://\(Stub.host):80"))), "(空)")
        XCTAssertEqual(TVCapabilities.keyPlace(in: described(other)), "IRCC のサービスが載っていません")
        XCTAssertEqual(TVCapabilities.keyPlace(in: HTTPResponse(statusCode: 200, body: Data("OK".utf8))),
                       "読めませんでした（XML ではありません）")
        XCTAssertEqual(TVCapabilities.keyPlace(in: HTTPResponse(statusCode: 404)), "読めませんでした（HTTP 404）")
    }
}

/// The reads the app makes, tried with the registration where the app holds one (`TVCapabilities.Trial`), and what
/// of their rows is put in the report: what they are made of, never what they say.
final class TVCapabilityTrialsTests: XCTestCase {
    /// Nine in the evening in Japan on Sunday 1 November 2026.
    private static let start = Date(timeIntervalSince1970: 1_793_534_400)
    private static let title = "見せてはならない題名"
    private static let station = DemoTV.Station(serviceID: 0x428, name: "見せてはならない局")

    private func registered(_ television: DemoTV) async -> ScalarClient {
        await television.knows("BDBridge:test", cookie: "kept")
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                            cookieReceived: Date(), cookieMaxAge: 1_209_600))
        return ScalarClient(host: Stub.host, transport: television, credentials: credentials)
    }

    private func television(older: Bool) async -> DemoTV {
        let television = DemoTV(stations: [Self.station],
                                recordings: [DemoTV.Recording(contentID: 7, title: Self.title, station: Self.station.name,
                                                              start: Self.start, sizeMB: 624, protected: true)],
                                older: older)
        await television.put([DemoTV.Schedule(id: "recording.3", serviceID: Self.station.serviceID,
                                              station: Self.station.name, title: Self.title, start: Self.start,
                                              eventId: 5)])
        return television
    }

    private func trial(_ label: String, in capabilities: TVCapabilities) throws -> TVCapabilities.Trial {
        try XCTUnwrap(capabilities.trials?.first { $0.label == label }, label)
    }

    func testANewerTelevisionsReadsAreTriedInEveryVersionTheAppMaySend() async throws {
        let newer = await television(older: false)
        let capabilities = await registered(newer).capabilities(knownAs: nil)
        XCTAssertEqual(capabilities.power, "standby")
        XCTAssertEqual(capabilities.recordingStatus, "notStarted")
        XCTAssertEqual(capabilities.trials?.map(\.label), [
            "getStorageList 1.1", "getScheduleList 1.1", "getScheduleList 1.0", "getContentList 1.5（録画）",
            "getContentList 1.2（録画）", "getContentList 1.0（録画）", "getContentList 1.0（地上デジタルの局）",
            "getContentList 1.0（BSの局）", "getContentList 1.0（CSの局）",
            "getConflictScheduleList 1.0（アプリが送る予約の形で）",
        ])
        XCTAssertEqual(capabilities.wakeOnLAN, "あり")
        let storage = try trial("getStorageList 1.1", in: capabilities)
        XCTAssertEqual([storage.rows, storage.taken], [1, 1])
        XCTAssertTrue(storage.forms.contains("mounted: mounted"), "\(storage.forms)")
        let schedules = try trial("getScheduleList 1.1", in: capabilities)
        XCTAssertEqual([schedules.rows, schedules.taken], [1, 1])
        XCTAssertTrue(schedules.fields.contains("eventId:string"), "\(schedules.fields)")
        XCTAssertTrue(schedules.forms.contains("startDateTime: 9999-99-99T99:99:99+9999（アプリが読める）"))
        XCTAssertTrue(schedules.forms.contains("uri: tv:isdbt?trip&srvName"), "\(schedules.forms)")
        XCTAssertEqual(try trial("getScheduleList 1.0", in: capabilities).failure, "エラー 7（Illegal State）",
                       "listed among its methods and answered with an error, as a real one does")
        let newest = try trial("getContentList 1.5（録画）", in: capabilities)
        XCTAssertEqual([newest.rows, newest.taken], [1, 1])
        XCTAssertTrue(newest.fields.contains("duration.durationSec:int"), "\(newest.fields)")
        XCTAssertTrue(newest.fields.contains("isProtected:string"), "\(newest.fields)")
        let older = try trial("getContentList 1.2（録画）", in: capabilities)
        XCTAssertEqual([older.rows, older.taken], [1, 1])
        XCTAssertTrue(older.fields.contains("isProtected:bool"), "\(older.fields)")
        let stations = try trial("getContentList 1.0（地上デジタルの局）", in: capabilities)
        XCTAssertEqual([stations.rows, stations.taken], [1, 1])
        let question = try trial("getConflictScheduleList 1.0（アプリが送る予約の形で）", in: capabilities)
        XCTAssertNil(question.failure, "the television took a reservation as the app writes one")
        let calls = await newer.calls
        XCTAssertFalse(calls.contains { $0.hasPrefix("addSchedule") || $0.hasPrefix("deleteSchedule") }, "\(calls)")
    }

    /// As a 2015 set answered: 12 for a method it has in no version, 14 for one it has in another.
    func testAnOlderTelevisionSaysWhichVersionsAnswer() async throws {
        let capabilities = await registered(await television(older: true)).capabilities(knownAs: nil)
        let disk = try trial("getStorageList 1.1", in: capabilities)
        XCTAssertEqual(disk.failure, "エラー 12（getStorageList）")
        XCTAssertEqual([disk.cause, disk.code.map(String.init)], ["エラー 12", "12"])
        XCTAssertEqual(disk.read, .disk)
        XCTAssertEqual(disk.version, "1.1")
        XCTAssertEqual(try trial("getScheduleList 1.1", in: capabilities).failure, "エラー 14（getScheduleList）")
        XCTAssertEqual(try trial("getScheduleList 1.1", in: capabilities).code, 14)
        let schedules = try trial("getScheduleList 1.0", in: capabilities)
        XCTAssertNil(schedules.failure)
        XCTAssertEqual([schedules.rows, schedules.taken], [1, 1])
        XCTAssertFalse(schedules.fields.contains("eventId:string"), "\(schedules.fields)")
        XCTAssertEqual(try trial("getContentList 1.5（録画）", in: capabilities).failure, "エラー 14（getContentList）")
        let recordings = try trial("getContentList 1.2（録画）", in: capabilities)
        XCTAssertEqual([recordings.rows, recordings.taken], [1, 1])
    }

    /// Nor in the summary, which the report begins with and the screens show: the newer television's and the
    /// older's.
    func testNothingTheRowsSayIsInTheReport() async throws {
        for older in [false, true] {
            let capabilities = await registered(await television(older: older)).capabilities(knownAs: nil)
            let report = capabilities.report(app: "x")
            XCTAssertTrue(report.contains("読み取りの試し（"), report)
            XCTAssertTrue(report.contains(capabilities.summary.map(\.said).joined(separator: "\n")), report)
            for secret in [Self.title, Self.station.name, "trip=", "srvName=", "2026-", "recording.3", "contentId=",
                           DemoTV.mac, Stub.host] {
                XCTAssertFalse(report.contains(secret), "\(secret) is in the report:\n\(report)")
            }
        }
    }

    func testWithNoRegistrationNothingIsTriedAndNoCookieIsSent() async throws {
        let television = await television(older: false)
        let capabilities = await ScalarClient(host: Stub.host, transport: television,
                                              credentials: MemoryTVCredentials()).capabilities(knownAs: nil)
        XCTAssertNil(capabilities.trials)
        let calls = await television.calls
        XCTAssertFalse(calls.contains { $0.contains("cookie=yes") }, "\(calls)")
    }

    /// The reads carry the registration, so none goes out before the television has said by its MAC that it is the
    /// one saved, asked right before them. Another, and one whose answer does not say which it is, are sent no
    /// cookie, and the summary and the copied text say why; the rest is read of them all the same. A television
    /// that gives no MAC, or was saved with none, is taken for the one saved, as an attach takes it.
    func testNoReadIsTriedBeforeTheTelevisionSavedHasSaidItIsTheOne() async throws {
        enum Says { case itsMAC, noMAC, nothingThatReads }
        let another = "f8:4e:17:00:00:0b"
        let cases: [(name: String, says: Says, saved: String?, untried: TVCapabilities.Untried?)] = [
            ("the one saved", .itsMAC, DemoTV.mac, nil), ("saved with no MAC", .itsMAC, nil, nil),
            ("gives no MAC", .noMAC, another, nil), ("another", .itsMAC, another, .another),
            ("does not say", .nothingThatReads, DemoTV.mac, .unheard),
        ]
        for (name, says, saved, untried) in cases {
            let television = await television(older: false)
            let line = StubTransport { request, _ in
                let object = try? JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any]
                guard object?["method"] as? String == "getSystemSupportedFunction" else {
                    return try await television.send(request)
                }
                switch says {
                case .itsMAC: return try await television.send(request)
                case .noMAC: return json(["result": [[]], "id": 1])
                case .nothingThatReads: return HTTPResponse(statusCode: 500)
                }
            }
            let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                                cookieReceived: Date(), cookieMaxAge: 1_209_600))
            let capabilities = await ScalarClient(host: Stub.host, transport: line, credentials: credentials)
                .capabilities(knownAs: saved)

            let requests = await line.requests
            let first = requests.firstIndex { $0.headers["Cookie"] != nil }
            XCTAssertEqual(first == nil, untried != nil, name)
            XCTAssertEqual(capabilities.trials == nil, untried != nil, name)
            XCTAssertEqual(capabilities.model, DemoTV.model, name)
            if let first {
                let before = String(decoding: requests[first - 1].body ?? Data(), as: UTF8.self)
                XCTAssertTrue(before.contains("getSystemSupportedFunction"), "\(name): \(before)")
            }
            guard let untried else { continue }
            XCTAssertEqual(capabilities.untried, untried, name)
            XCTAssertEqual(capabilities.summary.first?.said, "予約の一覧: 調べていません（\(untried.note)）", name)
            XCTAssertTrue(capabilities.report(app: "x").hasSuffix("読み取りの試し: \(untried.said)"), name)
        }
        XCTAssertEqual([TVCapabilities.Untried.another.note, TVCapabilities.Untried.unheard.note],
                       ["別の機器が応答したため", "追加したテレビか確かめられなかったため"])
    }

    func testATelevisionThatStopsAnsweringEndsTheTrials() async throws {
        let stops = StubTransport { request, _ in
            if request.headers["Cookie"] != nil { throw TransportError.transport("no answer") }
            let object = try JSONSerialization.jsonObject(with: request.body ?? Data("{}".utf8)) as? [String: Any]
            if object?["method"] as? String == "getSystemSupportedFunction" { return json(["result": [[]], "id": 1]) }
            return json(["error": [12, "nope"], "id": 1])
        }
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                            cookieReceived: Date(), cookieMaxAge: 1_209_600))
        let capabilities = await ScalarClient(host: Stub.host, transport: stops, credentials: credentials).capabilities(knownAs: nil)
        XCTAssertEqual(capabilities.trials?.map(\.label), ["getStorageList 1.1", "ここで止めました"])
        XCTAssertEqual(capabilities.trials?.map(\.cause), ["応答なし", nil])
        XCTAssertEqual(capabilities.trials?.map(\.read), [.disk, nil])
    }

    func testTheFormsSayNothingOfWhatIsNamed() {
        XCTAssertEqual(TVCapabilities.uriForm("tv:isdbt?trip=32736.32736.1024&srvName=ＮＨＫ"), "tv:isdbt?trip&srvName")
        XCTAssertEqual(TVCapabilities.uriForm("usb:recStorage?contentId=12"), "usb:recStorage?contentId")
        XCTAssertEqual(TVCapabilities.uriForm("usb:recStorage"), "usb:recStorage")
        XCTAssertEqual(TVCapabilities.uriForm("file:///番組/1.mts"), "file:///…/9.mts")
        XCTAssertEqual(TVCapabilities.timeForm("2026-11-01T21:00:00+0900"), "9999-99-99T99:99:99+9999")
        XCTAssertEqual(TVCapabilities.word("DR"), "DR")
        XCTAssertEqual(TVCapabilities.word("毎週"), "…")
        XCTAssertEqual(TVCapabilities.word(""), "(空)")
        XCTAssertEqual(TVCapabilities.phrase("Illegal State"), "Illegal State")
        XCTAssertEqual(TVCapabilities.phrase("番組が見つかりません"), "…")
    }

    func testTheFieldsSayTheirTypesAndHowManyRowsHaveThem() {
        let rows: [[String: ScalarValue]] = [
            ["title": .string("a"), "duration": .object(["durationSec": .int(60)]),
             "broadcastGenreInfo": .list([.object(["genreId": .int(1)])]), "isProtected": .bool(true)],
            ["title": .string("b"), "duration": .object(["durationSec": .int(30)]), "isProtected": .string("true"),
             "tags": .list([])],
        ]
        XCTAssertEqual(TVCapabilities.fields(of: rows), [
            "broadcastGenreInfo[].genreId:int (1/2)", "duration.durationSec:int", "isProtected:bool|string",
            "tags:[] (1/2)", "title:string",
        ])
        XCTAssertEqual(TVCapabilities.shape(of: .list([.object(["b": .int(1), "a": .null])])), "[{a,b}]")
    }
}

private func json(_ object: Any) -> HTTPResponse {
    HTTPResponse(statusCode: 200, body: try! JSONSerialization.data(withJSONObject: object))
}
