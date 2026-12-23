import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// What the tests of the recorder's driver on recordings and the guide start from: the links of a test's own, the
/// recordings and conditions the recorder lists, the recorder that plays, and what a test noted of its own tasks.
@MainActor
class RecorderDriverBench: XCTestCase {
    // MARK: - what the tests start from

    /// A line an earlier failure left on the screen.
    static let left = "left by the request before"

    /// One recording as a client reads it from what a recorder lists, with its number and its two flags.
    static func title(id: String = "0x1", protected: Bool = false,
                              recording: Bool = false) async throws -> RecordedTitle {
        let list = "<xsrs>" + listed(id, protected: protected, recording: recording) + "</xsrs>"
        let client = RecorderClient(host: Stub.host, transport: StubTransport(always: Stub.soap(
            "X_GetTitleList", result: list, totalMatches: 1)))
        guard let title = try await client.allTitles().first else {
            throw RecorderError.unexpectedAnswer(action: "X_GetTitleList")
        }
        return title
    }

    /// A recording as a recorder lists it.
    static func listed(_ id: String, protected: Bool, recording: Bool) -> String {
        "<item id=\"\(id)\"><title>サンプル</title>"
            + "<scheduledStartDateTime>2026-09-13T21:00:00+0900</scheduledStartDateTime>"
            + "<scheduledDuration>1800</scheduledDuration>"
            + "<titleProtectFlag>\(protected ? 1 : 0)</titleProtectFlag>"
            + "<recordingFlag>\(recording ? 1 : 0)</recordingFlag></item>"
    }

    /// A link of the test's own to a recorder at the bench's address that says who it is and answers each
    /// action as `answers` says, and those of `silentTo` not at all (`PlayingRecorder`), connected a moment ago,
    /// with the world it reaches and an earlier failure's line left. The driver asks every `interval` for up to
    /// `limit` while a play waits for the recorder's power, and takes the recorder heard to be on as on for
    /// `knownFor` before a key of the remote. The recorder has put down nothing yet. `product` is what it says it is
    /// in place of the vectors' BDZ-FBT4100, and with `looksPassAtOnce` the link's pauses between two looks are over
    /// at once, put down in the world.
    static func playing(_ answers: [String: [HTTPResponse]], silentTo silent: Set<String> = [],
                                limit: TimeInterval = 30, interval: Duration = .milliseconds(1),
                                knownFor: TimeInterval = LinkRules.powerKnownFor, product: String? = nil,
                                looksPassAtOnce: Bool = false) async throws
        -> (LinkWorld, RecorderDriver, PlayingRecorder) {
        let world = LinkWorld()
        world.looksPassAtOnce = looksPassAtOnce
        let recorder = try PlayingRecorder(answers, silentTo: silent, udn: DeviceLinkTests.udn, product: product)
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0,
                                    powerOnLimit: limit, powerOnInterval: interval, powerKnownFor: knownFor)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        await recorder.forget()
        world.problem = left
        // Held by the driver weakly: kept here for as long as the test runs.
        links.append(link)
        return (world, driver, recorder)
    }

    /// Waits, a bounded while, for `recorder` to be holding an ask of who it is: a counted loop of turns, and a
    /// failure, thrown on, when none has come by then. The recorder's own wait for it has no bound.
    static func whenHeld(_ recorder: ScriptedRecorder) async throws {
        let noted = Noted()
        Task {
            await recorder.whenHeld()
            noted.back = true
        }
        await eventually { noted.back }
        guard noted.back else {
            XCTFail("the ask that was to be held never came")
            throw NothingHeld()
        }
    }

    /// The links the tests above made, kept for as long as the tests run, their drivers holding them weakly.
    static var links: [DeviceLink] = []

    /// Another recorder than the one `playing` makes: Sony's OUI and the rest zeroed, with a last digit of its own.
    static let anotherUDN = "uuid:00000000-0000-0000-0000-f84e17000002"

    /// What a recorder answers when asked how much room its disk has: `free` bytes of a hundred.
    static func space(free: Int) -> HTTPResponse {
        let info = "<RecordDestinationInfo totalCapacity=\"100\" availableCapacity=\"\(free)\"/>"
        return Stub.soap("X_HDLnkGetRecordDestinationInfo",
                         extra: "<RecordDestinationInfo>\(Soap.escape(info))</RecordDestinationInfo>")
    }

    /// What `X_PowerControl` answers when the recorder takes it.
    static let poweredOn = Stub.soap("X_PowerControl",
                                             result: "<power><powerstatus>PowerOn</powerstatus></power>")

    /// What `X_GetPlayStatus` says, in the shape the recorder says it (docs/xsrs-api.md).
    static func playStatus(_ power: String) -> String {
        "<status><powerstatus>\(power)</powerstatus><playstatus>Stopped</playstatus></status>"
    }

    /// The six writes, asked in turn: a protect, a delete, a play, the power, a condition added and one removed.
    /// What each came to, and the protect's and the delete's word on reading the recordings again.
    static func writes(through driver: RecorderDriver, _ title: RecordedTitle, _ rule: RecorderRule,
                               _ request: RecorderRuleRequest) async -> (altered: [Altered], readAgain: [Bool]) {
        let protected = await driver.protect(title, true) {}
        let deleted = await driver.delete(title) {}
        let played = await driver.play(title, "play")
        let poweredOn = await driver.powerOn()
        let added = await driver.addRule(request) { _ in }
        let removed = await driver.removeRule(rule) { _ in }
        return ([protected.altered, deleted.altered, played, poweredOn, added, removed],
                [protected.readAgain, deleted.readAgain])
    }

    /// A link of the test's own to a recorder at the bench's address, not yet connected, and the world it
    /// reaches, with nothing put down and an earlier failure's line left. The link is handed back with the
    /// driver, which holds it weakly.
    static func linked() throws -> (LinkWorld, RecorderDriver, DeviceLink) {
        let world = LinkWorld()
        world.devices[Stub.host] = try ScriptedRecorder(at: Stub.host, udn: DeviceLinkTests.udn, world: world)
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        world.problem = left
        return (world, driver, link)
    }

    /// Four recordings, as a client reads them from what a recorder lists: one that can be deleted, one
    /// protected, one still being recorded, and one both.
    static func titles() async throws
        -> (idle: RecordedTitle, protected: RecordedTitle, recording: RecordedTitle,
            protectedAndRecording: RecordedTitle) {
        let list = "<xsrs>" + listed("0x1", protected: false, recording: false)
            + listed("0x2", protected: true, recording: false) + listed("0x3", protected: false, recording: true)
            + listed("0x4", protected: true, recording: true) + "</xsrs>"
        let client = RecorderClient(host: Stub.host, transport: StubTransport(always: Stub.soap(
            "X_GetTitleList", result: list, totalMatches: 4)))
        let titles = try await client.allTitles()
        XCTAssertEqual(titles.map(\.id), ["0x1", "0x2", "0x3", "0x4"])
        XCTAssertEqual(titles.map(\.protected), [false, true, false, true], "the flags were not read as listed")
        XCTAssertEqual(titles.map(\.recording), [false, false, true, true], "the flags were not read as listed")
        return (titles[0], titles[1], titles[2], titles[3])
    }

    /// A keyword condition as a client reads it from the recorder's list of the vectors.
    static func rule() async throws -> RecorderRule {
        let list = try Vectors.load("xsrs.json").dictionary("recorder_rules").string("list_result")
        let client = RecorderClient(host: Stub.host, transport: StubTransport(always: Stub.soap(
            "X_GetPrefRecSettingList", result: list)))
        let rules = try await client.recorderRules()
        return try XCTUnwrap(rules.first, "the vectors list no condition")
    }
}

/// What a test's own tasks and closures noted, for a test that sets something going and looks afterwards at
/// what it did.
@MainActor
final class Noted {
    /// Whether what was set going has begun: it notes that and goes on in the same turn, so by the time the
    /// test sees it, what was set going has got as far as its first wait.
    var begun = false
    /// Whether what was set going has come back.
    var back = false
    var rowsTakenOut = 0
    var list: [String]?
}

/// Thrown to end a test whose request never came to be held, once the failure is recorded.
struct NothingHeld: Error {}
