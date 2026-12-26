import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The helper's samples of where it has no guide to give, in pairs made from the same inputs: what it says it has
/// (`/v1/info`), and its refusal of a file meanwhile (503), whose `error` is why, in its own words.
enum HelperNotReady {
    static let samples = [(info: "infoNotReadyWithNoPermission", refusal: "notReadyWithNoPermission"),
                          (info: "infoNotReadyWithNoTuner", refusal: "notReadyWithNoTuner"),
                          (info: "infoNotReadyBuilding", refusal: "notReadyBuilding")]
}

/// The client of the helper on the television, against a stubbed helper. What the helper answers is its samples
/// (`HelperSamples`, docs/port/helper.json), which its own tests make; what it never gives is written here.
final class TVHelperClientTests: XCTestCase {
    private func json(_ status: Int, _ object: Any) -> HTTPResponse {
        HTTPResponse(statusCode: status, body: try! JSONSerialization.data(withJSONObject: object))
    }

    /// The helper's registration, with a token of the test's own in place of the random one the sample leaves out.
    private func paired() throws -> HTTPResponse {
        try HelperSamples.answer("pairMade", adding: ["token": "secret", "deviceId": "d1"])
    }

    private func client(_ transport: StubTransport, token: String? = "tok") -> TVHelperClient {
        TVHelperClient(host: Stub.host, transport: transport, tokens: MemoryTVHelperToken(token))
    }

    func testPingSaysWhoAnswersAndProbeWantsTheHelper() async throws {
        let helper = StubTransport(always: try HelperSamples.answer("ping"))
        let identity = try await client(helper).ping()
        XCTAssertEqual(identity, TVHelperIdentity(app: "recbridge-helper", api: [1], version: "0.1.0"))
        XCTAssertTrue(identity.isHelper)
        try await client(helper).probe(timeout: 2)
        let requests = await helper.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url.absoluteString, "http://\(Stub.host):8780/ping")
        XCTAssertNil(request.headers["Authorization"])

        let other = StubTransport(always: json(200, ["app": "something", "api": [1], "version": "9"]))
        do {
            try await client(other).probe(timeout: 2)
            XCTFail("probed something else")
        } catch TVHelperError.notAHelper {
        }

        let page = StubTransport(always: HTTPResponse(statusCode: 200, body: Data("<html>".utf8)))
        do {
            _ = try await client(page).ping()
            XCTFail("read a page as the helper")
        } catch TVHelperError.notAHelper {
        }
    }

    func testPairingKeepsTheTokenAndSaysWhyItWasRefused() async throws {
        let tokens = MemoryTVHelperToken()
        let helper = StubTransport(always: try paired())
        let client = TVHelperClient(host: Stub.host, transport: helper, tokens: tokens)
        XCTAssertFalse(client.isRegistered)
        try await client.pair(code: "123456", label: "iPhone")
        XCTAssertEqual(tokens.load(), "secret")
        XCTAssertTrue(client.isRegistered)
        let requests = await helper.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/v1/pair")
        let body = try XCTUnwrap(request.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] })
        XCTAssertEqual(body, ["code": "123456", "label": "iPhone"])

        for (sample, code) in [("pairWithAnotherCode", "badCode"), ("pairWithNoCodeShown", "noCode"),
                               ("pairWhileLocked", "locked")] {
            let refusing = StubTransport(always: try HelperSamples.answer(sample))
            do {
                try await TVHelperClient(host: Stub.host, transport: refusing, tokens: MemoryTVHelperToken()).pair(code: "000000", label: "x")
                XCTFail("paired on \(code)")
            } catch TVHelperError.pairingRefused(let why) {
                XCTAssertEqual(why, code)
            }
        }
        client.forgetRegistration()
        XCTAssertFalse(client.isRegistered)
    }

    /// A code the helper could have shown is six of the ASCII digits 0 to 9 and nothing else, as the television
    /// shows it whatever its language: figures of any other kind, which a paste or a hardware keyboard can get
    /// past the number pad, are not, nor five or seven digits, nor a digit with a mark combined on it, which is one
    /// character and two scalars.
    func testACodeIsSixASCIIDigitsAndNothingElse() {
        for code in ["123456", "000000", "999999"] {
            XCTAssertTrue(TVHelperClient.isACode(code), code)
        }
        let others = [("１２３４５６", "full-width digits"), ("١٢٣٤٥٦", "Arabic-Indic digits"),
                      ("①②③④⑤⑥", "circled digits"), ("一二三四五六", "kanji digits"), ("12345６", "a full-width digit"),
                      ("12345", "five digits"), ("1234567", "seven digits"),
                      ("12345" + "6\u{0301}", "a digit with a mark combined on it"), ("12345a", "a letter"),
                      ("12 456", "a space"), ("", "nothing")]
        for (code, what) in others {
            XCTAssertFalse(TVHelperClient.isACode(code), what)
        }
        XCTAssertEqual(("12345" + "6\u{0301}").count, 6, "set up wrong: the combined digit is not one character")
    }

    /// A code of six characters Swift calls figures and the helper does not take for six digits (circled ones, and
    /// full-width ones) is held back by the sheet (`TVHelperClient.isACode`), and the client sends it all the same
    /// where it is asked to: the helper answers it 400 `badRequest`, which the client has no reading of. It is
    /// unexpected, and nothing is kept. Pinned as it stands.
    func testACodeTheHelperFindsNoSixDigitsInIsAnsweredAsUnexpected() async throws {
        for sample in ["pairWithACodeNotOfSixDigits", "pairWithFullWidthDigits"] {
            let code = try HelperSamples.request(sample).dictionary("body").string("code")
            XCTAssertEqual(code.count, 6, "\(sample): set up wrong: the code is not six characters")
            XCTAssertTrue(code.allSatisfy(\.isNumber), "\(sample): set up wrong: Swift does not call the code figures")
            XCTAssertFalse(TVHelperClient.isACode(code), "\(sample): set up wrong: the code is one the helper could show")
            let tokens = MemoryTVHelperToken()
            let helper = StubTransport(always: try HelperSamples.answer(sample))
            do {
                try await TVHelperClient(host: Stub.host, transport: helper, tokens: tokens).pair(code: code,
                                                                                                    label: "iPhone")
                XCTFail("\(sample): paired on a code of no six digits")
            } catch let error as TVHelperError {
                XCTAssertEqual(error, .unexpected("HTTP 400"), sample)
            }
            XCTAssertNil(tokens.load(), sample)
            let sent = await helper.requests.first?.body.flatMap {
                try? JSONSerialization.jsonObject(with: $0) as? [String: String]
            }
            XCTAssertEqual(sent?["code"], code, "\(sample): the code was not sent as typed")
        }
    }

    /// A token the helper gave that the device could not keep -- a store whose save keeps nothing and says
    /// nothing -- is not answered as a registration: what the store holds is read back once the token is saved.
    /// So with nothing kept before, and with an older token kept before, which is left as it was.
    func testAPairingWhoseTokenTheDeviceCouldNotKeepIsNotAnsweredAsMade() async throws {
        let helper = StubTransport(always: try paired())
        let before: [(String, String?)] = [("nothing kept before", nil), ("an older token kept before", "older")]
        for (name, kept) in before {
            let tokens = KeepsNoToken(kept)
            let client = TVHelperClient(host: Stub.host, transport: helper, tokens: tokens)
            do {
                try await client.pair(code: "123456", label: "iPhone")
                XCTFail("\(name): answered as registered")
            } catch is TVHelperClient.NotKept {
            } catch {
                XCTFail("\(name): \(error)")
            }
            XCTAssertEqual(tokens.load(), kept, "\(name): what was kept before changed")
        }
        let sent = await helper.requests.map(\.url.path)
        XCTAssertEqual(sent, ["/v1/pair", "/v1/pair"], "set up wrong: the helper was not asked to register")
    }

    /// Channels and no programmes of any type is what a television that keeps its programmes from other apps shows
    /// the helper; one type's programmes are enough, and a helper with no copy yet has no type to judge by.
    func testATelevisionShowsNoProgrammesWhenEveryTypeHasNone() {
        func info(_ programs: [String: Int]) -> TVHelperInfo {
            TVHelperInfo(version: "0.1.2", listingsPermission: true, tunerInstalled: true, building: false,
                         lastBuildError: nil, tunerLastWrite: nil,
                         types: programs.mapValues { TVHelperTypeState(changedAt: Date(), snapshotAt: Date(),
                                                                       programs: $0, channels: 1) })
        }
        XCTAssertTrue(info(["td": 0, "bs": 0, "cs": 0]).showsNoProgrammes)
        XCTAssertFalse(info(["td": 0, "bs": 3, "cs": 0]).showsNoProgrammes)
        XCTAssertFalse(info([:]).showsNoProgrammes)
    }

    /// Why the helper has no guide to give now, in its own words and in its own order: no permission to read the
    /// television's guide store first, then no tuner, whether or not copies made before are still there -- one whose
    /// permission was taken away goes on serving its old copies and can make no new one -- and then no copy made
    /// yet, whether or not one is being made. Nothing while it has a copy and both are in place, however few
    /// programmes the copy holds.
    func testWhyTheHelperHasNoGuideToGiveIsInItsOwnWordsAndOrder() {
        func info(permission: Bool = true, tuner: Bool = true, copies: Bool, building: Bool = false) -> TVHelperInfo {
            let copy = TVHelperTypeState(changedAt: Date(), snapshotAt: Date(), programs: 0, channels: 1)
            return TVHelperInfo(version: "0.1.2", listingsPermission: permission, tunerInstalled: tuner,
                                building: building, lastBuildError: nil, tunerLastWrite: nil,
                                types: copies ? ["td": copy] : [:])
        }
        for copies in [false, true] {
            XCTAssertEqual(info(permission: false, tuner: false, copies: copies).whyNotReady, "noPermission",
                           "copies: \(copies)")
            XCTAssertEqual(info(permission: false, copies: copies).whyNotReady, "noPermission", "copies: \(copies)")
            XCTAssertEqual(info(tuner: false, copies: copies).whyNotReady, "noTuner", "copies: \(copies)")
        }
        XCTAssertEqual(info(copies: false).whyNotReady, "building")
        XCTAssertEqual(info(copies: false, building: true).whyNotReady, "building")
        XCTAssertNil(info(copies: true).whyNotReady)
        XCTAssertNil(info(copies: true, building: true).whyNotReady)
    }

    /// The word the app reads in what the helper says it has is the one the helper's refusal of a file says
    /// meanwhile, each pair of samples being made from the same inputs (`HelperNotReady`). Of the helper's other
    /// answers of what it has, one with copies gives no word, one before its first copy says it has made none yet,
    /// and one whose guide store refused a copy for want of the permission says that.
    func testTheWordReadInWhatTheHelperHasIsTheOneItsRefusalOfAFileSays() async throws {
        for (info, refusal) in HelperNotReady.samples {
            let word = try HelperSamples.body(refusal).string("error")
            let read = try await client(StubTransport(always: try HelperSamples.answer(info))).info()
            XCTAssertEqual(read.whyNotReady, word, info)
        }
        let others: [(String, String?)] = [("info", nil), ("infoBeforeACopy", "building"),
                                           ("infoAfterTheStoreRefusedACopy", "noPermission")]
        for (info, word) in others {
            let read = try await client(StubTransport(always: try HelperSamples.answer(info))).info()
            XCTAssertEqual(read.whyNotReady, word, info)
        }
    }

    func testReadsCarryTheTokenAndReadTheAnswersForWhatTheySay() async throws {
        let channelsAnswer = try HelperSamples.answer("channels")
        let guideAnswer = try HelperSamples.answer("guide")
        let noSuchType = try HelperSamples.answer("guideOfATypeTheTelevisionHasNot")
        let logosAnswer = try HelperSamples.answer("logos")
        let infoAnswer = try HelperSamples.answer("info")
        let notFound = json(404, ["error": "notFound"])
        let helper = StubTransport { request, _ in
            XCTAssertEqual(request.headers["Authorization"], "Bearer tok")
            switch request.url.path {
            case "/v1/channels": return channelsAnswer
            case "/v1/guide/td": return guideAnswer
            case "/v1/guide/cs4k": return noSuchType
            case "/v1/logos/td": return logosAnswer
            case "/v1/info": return infoAnswer
            default: return notFound
            }
        }
        let client = client(helper)
        let services = try await client.guide("td")
        XCTAssertEqual(services?.map(\.serviceID), [1024, 1025])
        XCTAssertEqual(services?.first?.name, "サンプル第一テレビ")
        XCTAssertEqual(services?.first?.programs.count, 2)
        let none = try await client.guide("cs4k")
        XCTAssertNil(none)
        let logos = try await client.logos("td")
        XCTAssertEqual(logos?.map(\.serviceID), [1024, 1032])
        let types = try await client.broadcastingTypes()
        XCTAssertEqual(types, ["td", "bs"])
        let info = try await client.info()
        XCTAssertEqual(info.version, "0.1.0")
        XCTAssertTrue(info.listingsPermission)
        XCTAssertEqual(info.types["td"]?.programs, 4)
        XCTAssertEqual(info.types["td"]?.changedAt, Date(timeIntervalSince1970: 1_800_000_600))
        XCTAssertEqual(info.tunerLastWrite, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertFalse(info.showsNoProgrammes)
        // The channels were read once, for every type.
        let requests = await helper.requests
        XCTAssertEqual(requests.map(\.url.path).filter { $0 == "/v1/channels" }.count, 1)
        let atOnce = await helper.maxConcurrent
        XCTAssertEqual(atOnce, 1)
    }

    /// Asked of the channels: the helper answers 503 there while it has no copy, and for a type's guide and logos,
    /// never for /v1/info, which it answers whatever the copies are.
    func testWhatTheHelperSaysInsteadOfAnAnswer() async throws {
        for (answer, expected) in [
            (try HelperSamples.answer("unauthorized"), TVHelperError.unauthorized),
            (try HelperSamples.answer("notReadyWithNoPermission"), .notReady("noPermission")),
            (try HelperSamples.answer("notReadyWithNoTuner"), .notReady("noTuner")),
            (try HelperSamples.answer("notReadyBuilding"), .notReady("building")),
            (HTTPResponse(statusCode: 500), .unexpected("HTTP 500")),
        ] {
            let helper = StubTransport(always: answer)
            do {
                _ = try await client(helper).channels()
                XCTFail("read \(expected)")
            } catch let error as TVHelperError {
                XCTAssertEqual(error, expected)
            } catch {
                XCTFail("\(error)")
            }
        }
        // Without a token nothing is sent.
        let helper = StubTransport(always: json(200, [:]))
        do {
            _ = try await client(helper, token: nil).info()
            XCTFail("sent without a token")
        } catch TVHelperError.unauthorized {
        } catch {
            XCTFail("\(error)")
        }
        let sent = await helper.requests
        XCTAssertEqual(sent.count, 0)
    }

    /// An answer that does not decode is the helper's error, with the part that was not of the shape: the
    /// channels, a type's guide, its logos, or what is no JSON at all. Channels that did not decode are not kept:
    /// they are asked for again.
    func testAnAnswerThatDoesNotDecodeIsTheHelpersErrorWithThePart() async throws {
        let channels = try HelperSamples.answer("channels")
        let other = json(200, ["something": "else"])
        let page = HTTPResponse(statusCode: 200, body: Data("<html>".utf8))

        /// What a client throws whose helper answers `path` with `answer`, and how often `path` was asked for.
        func thrown(_ path: String, _ answer: HTTPResponse,
                    _ ask: (TVHelperClient) async throws -> Void) async -> (error: TVHelperError?, asked: Int) {
            let helper = StubTransport { request, _ in request.url.path == path ? answer : channels }
            let client = client(helper)
            var error: TVHelperError?
            for _ in 0..<2 {
                do {
                    try await ask(client)
                    XCTFail("\(path) was read")
                } catch let thrown {
                    error = thrown as? TVHelperError
                }
            }
            return (error, await helper.requests.filter { $0.url.path == path }.count)
        }

        let ofChannels = await thrown("/v1/channels", other) { _ = try await $0.channels() }
        XCTAssertEqual(ofChannels.error, .unexpected("channels"))
        XCTAssertEqual(ofChannels.asked, 2, "channels that did not decode were kept")
        let ofGuide = await thrown("/v1/guide/td", other) { _ = try await $0.guide("td") }
        XCTAssertEqual(ofGuide.error, .unexpected("guide"))
        let ofLogos = await thrown("/v1/logos/td", other) { _ = try await $0.logos("td") }
        XCTAssertEqual(ofLogos.error, .unexpected("logos"))
        let ofAPage = await thrown("/v1/guide/td", page) { _ = try await $0.guide("td") }
        XCTAssertEqual(ofAPage.error, .unexpected("json"))
    }

    /// An address no URL can be built on is asked nothing, and reads as nobody there; an IPv6 address goes in
    /// brackets.
    func testTheAddressIsMadeAURLOfOrNothingIsSent() async throws {
        let helper = StubTransport(always: try HelperSamples.answer("ping"))
        for host in ["", "192.0.2 10", "fe80::1%en0", "192.0.2.10/x", "テレビ"] {
            do {
                _ = try await TVHelperClient(host: host, transport: helper, tokens: MemoryTVHelperToken()).ping()
                XCTFail("\(host) was asked")
            } catch let error as TVHelperError {
                XCTAssertEqual(error, .transport("bad address"), host)
            }
        }
        var sent = await helper.requests.map(\.url.absoluteString)
        XCTAssertEqual(sent, [])

        _ = try await TVHelperClient(host: "2001:db8::10", transport: helper, tokens: MemoryTVHelperToken()).ping()
        sent = await helper.requests.map(\.url.absoluteString)
        XCTAssertEqual(sent, ["http://[2001:db8::10]:8780/ping"])
    }

    func testSilenceIsSilenceAndTheFailuresReadAsTheRulesDo() async {
        struct Down: Error {}
        let helper = StubTransport { _, _ in throw Down() }
        do {
            _ = try await client(helper).ping()
            XCTFail("answered")
        } catch let error as TVHelperError {
            XCTAssertEqual(error.failure, .silent)
        } catch {
            XCTFail("\(error)")
        }
        XCTAssertEqual(TVHelperError.unauthorized.failure, .needsPairing)
        XCTAssertEqual(TVHelperError.notReady("building").failure, .busy)
        XCTAssertEqual(TVHelperError.notReady("noPermission").failure,
                       .deviceCannot(reason: TVHelperError.notReady("noPermission").explanation))
        XCTAssertEqual(TVHelperError.pairingRefused("badCode").failure,
                       .refused(reason: "登録の番号が違います"))
    }
}
