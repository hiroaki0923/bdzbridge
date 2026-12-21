import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// A recorder that has not let this device in as one of its clients answers it a plain HTTP 403 to everything but
/// its description (docs/xsrs-api.md, クライアント機器の登録). The client throws that as the recorder not having let
/// it in (`RecorderError.notRegistered`), a want of registration (`DeviceFailure.needsPairing`) whose sentence says
/// where to let it in and by which name; a round of what waits stops there with nothing sent; the driver says it
/// on the line and keeps the row waiting for the registration; and the runs with no screen tell it in the
/// recorder's words.
@MainActor
final class NotRegisteredTests: XCTestCase {
    private static let named = "レコーダーにこの端末が登録されていません。"
        + "レコーダーの［設定］＞［通信設定］＞［ホームサーバー設定］＞［未登録機器一覧］で「RecBridge (iPhone)」を登録してください"
    private static let nameless = "レコーダーにこの端末が登録されていません。"
        + "レコーダーの［設定］＞［通信設定］＞［ホームサーバー設定］＞［未登録機器一覧］でこの端末を登録してください"

    /// A 403 to a SOAP call, to a guide file and to a logo file is the recorder not having let in the client by
    /// the name it gives, or by none: a want of registration, said with where to let it in and the name the
    /// recorder's lists show it by, or この端末 with none.
    func testA403IsTheRecorderNotHavingLetTheDeviceIn() async throws {
        for (name, sentence) in [("RecBridge (iPhone)", Self.named), (nil, Self.nameless)] as [(String?, String)] {
            let client = RecorderClient(host: Stub.host, transport: StubTransport(always: HTTPResponse(statusCode: 403)),
                                        streamPort: 60151, clientName: name)
            let reads: [(String, () async throws -> Void)] = [
                ("a SOAP call", { _ = try await client.reservations() }),
                ("a guide file", { _ = try await client.epgFile("td") }),
                ("a logo file", { _ = try await client.logoFile("td") }),
            ]
            for (what, read) in reads {
                do {
                    try await read()
                    XCTFail("\(what) went through, \(name ?? "no name")")
                } catch let error as RecorderError {
                    XCTAssertEqual(error, .notRegistered(as: name), what)
                    XCTAssertEqual(error.failure, .needsPairing, what)
                    XCTAssertEqual(error.explanation, sentence, what)
                }
            }
        }
    }

    /// A round of what waits on a recorder that has not let this device in stops at the list it opens with, with
    /// no create sent, and one whose list went through stops at the first create: nothing is made, and the rows
    /// wait as they were, with no reason written on them, for the registration.
    func testARoundStopsWhereTheRecorderHasNotLetTheDeviceIn() async throws {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let rows = [pending("サンプル劇場", eventID: 0x3101, start: now + 3600),
                    pending("サンプル紀行", eventID: 0x3102, start: now + 7200)]
        let atTheList = StubTransport(always: HTTPResponse(statusCode: 403))
        let atTheCreate = StubTransport { request, _ in
            request.body.map { String(decoding: $0, as: UTF8.self).contains("X_GetRecordScheduleList") } == true
                ? Stub.soap("X_GetRecordScheduleList", result: "<xsrs></xsrs>", totalMatches: 0)
                : HTTPResponse(statusCode: 403)
        }
        for (name, transport, asked) in [("at the list", atTheList, 1), ("at the create", atTheCreate, 2)] {
            let store = try temporaryStore()
            for row in rows { try await store.queue(row) }
            let client = RecorderClient(host: Stub.host, transport: transport, busyRetryDelay: 0...0)

            let outcome = await PendingQueue.flush(client: client, store: store, now: now)

            XCTAssertEqual(outcome.stopped, .needsPairing, name)
            XCTAssertEqual(outcome.sent, [], name)
            let requests = await transport.requests
            XCTAssertEqual(requests.count, asked, "\(name): \(requests.map(\.url.path))")
            expectEqual(try await store.pendingReservations(), rows, name)
        }
    }

    /// A row sent again to a recorder that has stopped letting this device in waits for the registration, said
    /// to be left on the phone, and the line says where to let it in, by the name the link gives the recorder.
    /// A reservation asked for a moment ago is said to be saved there.
    func testARowSentToARecorderThatHasNotLetTheDeviceInWaitsForTheRegistration() async throws {
        XCTAssertEqual(RecorderDriver.waitsForTheRegistration,
                       "この端末がレコーダーに登録されていないため、予約をこの端末に保存しました。"
                           + "登録が済むと、次にレコーダーにつながったときに送ります。予約タブで削除できます。")
        XCTAssertEqual(RecorderDriver.stillWaitsForTheRegistration,
                       "この端末がレコーダーに登録されていないため、予約はこの端末に残しています。"
                           + "登録が済むと、次にレコーダーにつながったときに送ります。予約タブで削除できます。")
        let world = LinkWorld()
        world.clientName = "RecBridge (iPhone)"
        let store = try temporaryStore()
        world.cache = store
        let recorder = try ScriptedRecorder(at: Stub.host, udn: DeviceLinkTests.udn, world: world)
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        // At a whole second, as the cache keeps a start, so that the row read back is the one queued.
        let tomorrow = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 86_400).rounded(.down))
        let row = pending("サンプル劇場", eventID: 0x3121, start: tomorrow)
        try await store.queue(row)
        await recorder.refuse(with: 403)

        let came = await driver.resend(row).came

        XCTAssertEqual(came, .waiting(row, saying: RecorderDriver.stillWaitsForTheRegistration))
        XCTAssertEqual(world.problem, Self.named)
        expectEqual(try await store.pendingReservations(), [row])
        XCTAssertTrue(driver.facts.needsPairing, "the refusal said was not put down")
        XCTAssertTrue(link.clientIsAttached)
        XCTAssertFalse(driver.canBeAsked, "a recorder that refused this device could be asked")
        let justAsked = await driver.resend(row, neverWaited: true).came
        XCTAssertEqual(justAsked, .waiting(row, saying: RecorderDriver.waitsForTheRegistration))
    }

    /// A connect to a recorder that has not let this device in ends at the first call after the description: the
    /// recorder is described, and so connected, but its attach did not go through, and nothing more is asked of it,
    /// so that nothing known of it goes for want of an answer. That it wants the registration is put down, the line
    /// says where to let the device in by its name, and so does anything not sent meanwhile. Once the reader has, a
    /// connect goes through and takes it back.
    func testAConnectToARecorderThatHasNotLetTheDeviceInEndsAtItsFirstCall() async throws {
        let world = LinkWorld()
        world.clientName = "RecBridge (iPhone)"
        let recorder = try ScriptedRecorder(at: Stub.host, udn: DeviceLinkTests.udn, world: world)
        world.devices[Stub.host] = recorder
        await recorder.refuse(with: 403)
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world

        await link.connect()

        XCTAssertTrue(driver.facts.needsPairing)
        XCTAssertTrue(link.session.connected, "the recorder that described itself was not taken as connected")
        XCTAssertFalse(link.clientIsAttached)
        XCTAssertFalse(driver.canBeAsked)
        XCTAssertEqual(world.problem, Self.named)
        XCTAssertEqual(driver.whyNotConnected, Self.named)
        let asked = world.events.filter { $0.hasPrefix("ask ") && !$0.contains("description.xml") }
        XCTAssertEqual(asked.count, 1, "\(asked)")

        // Registered: it refuses only what an attach does without, as the scripted recorder always has.
        await recorder.refuse(with: 500)
        await link.connect()

        XCTAssertFalse(driver.facts.needsPairing)
        XCTAssertTrue(link.clientIsAttached)
        XCTAssertNil(world.problem)
    }

    /// With no screen, a round stopped by a recorder that has not let this device in is said by the Shortcuts
    /// action as where to let it in, with no name; told once in the recorder's words as what stands in the way of
    /// a reservation not yet there, and as the stop it is, kept as the want of a registration.
    func testWithNoScreenTheRecorderNotHavingLetTheDeviceInIsSaidInItsWords() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let stopped = NoScreenSending.sent(PendingQueue.Outcome(slot: .recorder, stopped: .needsPairing))
        XCTAssertEqual(RecorderDriver.says(stopped, naming: nil), Self.nameless)
        XCTAssertEqual(stopped.stop, .registration)

        let late = pending("サンプル劇場", eventID: 0x3101, start: now + 3600)
        let (notices, told) = ToldOnce().after(stopped, waiting: [late], before: now + 6 * 3600, now: now,
                                               naming: nil, words: .recorder)
        XCTAssertEqual(notices.notYet.map { $0.hasSuffix("）。" + Self.nameless) }, true, notices.notYet ?? "none")
        XCTAssertEqual(told.stop, .registration)

        let later = pending("サンプル紀行", eventID: 0x3102, start: now + 24 * 3600)
        let alone = ToldOnce().after(stopped, waiting: [later], before: now + 6 * 3600, now: now, naming: nil,
                                     words: .recorder)
        XCTAssertEqual(alone.notices.queue, Self.nameless)
    }
}
