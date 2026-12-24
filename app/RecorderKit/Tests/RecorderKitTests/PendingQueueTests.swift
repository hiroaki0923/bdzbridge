import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The rules the flush follows, which the app and the overnight run share.
final class PendingQueueTests: XCTestCase {
    /// One that is over, one on air, one still to come: the first goes, the other two are sent.
    func testWhatIsSentAndWhatIsDropped() async throws {
        let store = try temporaryStore()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let over = pending("終わった番組", eventID: 1, start: now.addingTimeInterval(-7200))
        let onAir = pending("放送中の番組", eventID: 2, start: now.addingTimeInterval(-600))
        let later = pending("これからの番組", eventID: 3, start: now.addingTimeInterval(3600))
        for one in [over, onAir, later] { try await store.queue(one) }

        let transport = StubTransport(always: Stub.soap("X_CreateRecordSchedule",
                                                        extra: "<RecordScheduleID>0x1</RecordScheduleID>"))
        let client = RecorderClient(host: "192.0.2.1", transport: transport)
        let outcome = await PendingQueue.flush(client: client, store: store, now: now)

        XCTAssertEqual(outcome.sent.map(\.request.title), ["放送中の番組", "これからの番組"])
        XCTAssertEqual(outcome.expired.map(\.request.title), ["終わった番組"])
        XCTAssertTrue(outcome.refused.isEmpty)
        let left = try await store.pendingReservations()
        XCTAssertTrue(left.isEmpty, "nothing waits after a flush that reached the recorder")
    }

    /// A row waiting for the USB disk is sent there, as it was kept: nothing between the cache and the create puts
    /// the internal disk in its place, and a row for the internal disk is sent to it as before.
    func testAWaitingRowIsSentToItsDisk() async throws {
        let store = try temporaryStore()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        var usb = pending("USBに録る番組", eventID: 1, start: now.addingTimeInterval(3600))
        usb.request.destination = "USBHDD"
        let own = pending("本体に録る番組", eventID: 2, start: now.addingTimeInterval(7200))
        for one in [usb, own] { try await store.queue(one) }

        let transport = StubTransport(always: Stub.soap("X_CreateRecordSchedule",
                                                        extra: "<RecordScheduleID>0x1</RecordScheduleID>"))
        let client = RecorderClient(host: "192.0.2.1", transport: transport)
        let outcome = await PendingQueue.flush(client: client, store: store, now: now)

        XCTAssertEqual(outcome.sent.map(\.request.title), ["USBに録る番組", "本体に録る番組"])
        let bodies = await transport.bodies.filter { $0.contains("X_CreateRecordSchedule") }
        let sent = try bodies.map { try XCTUnwrap(XmlNode.parse($0).firstDescendantText("Elements")) }
        XCTAssertEqual(sent, [XsrsElements.create(usb.request), XsrsElements.create(own.request)])
        XCTAssertTrue(sent[0].contains("<recordDestinationID>USBHDD</recordDestinationID>"), sent[0])
        XCTAssertTrue(sent[1].contains("<recordDestinationID>HDD</recordDestinationID>"), sent[1])
    }

    /// A row waiting for the USB disk that the recorder turns down, for a reason the disk could be behind, is
    /// told what to do: it cannot be sent to another disk as it waits, so it is to be deleted and reserved again
    /// to another. Its row names the disk on the line above, so the reason does not. A row for the internal
    /// disk, and one turned down for a cause of its own, keep the recorder's own sentence, character for
    /// character.
    func testAWaitingRowTurnedDownOffTheInternalDiskIsToldToBeReservedAgainElsewhere() async throws {
        let store = try temporaryStore()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        var usb = pending("USBに録る番組", eventID: 1, start: now.addingTimeInterval(3600))
        usb.request.destination = "USBHDD"
        let own = pending("本体に録る番組", eventID: 2, start: now.addingTimeInterval(7200))
        var unreceived = pending("受信できない局の番組", eventID: 3, start: now.addingTimeInterval(10800))
        unreceived.request.destination = "USBHDD"
        for one in [usb, own, unreceived] { try await store.queue(one) }

        let transport = StubTransport { request, _ in
            Stub.fault(String(decoding: request.body ?? Data(), as: UTF8.self).contains("受信できない局") ? "831" : "402")
        }
        let client = RecorderClient(host: "192.0.2.1", transport: transport)
        let outcome = await PendingQueue.flush(client: client, store: store, now: now)

        XCTAssertEqual(outcome.refused.count, 3)
        let reasons = try await store.pendingReservations().reduce(into: [String: String]()) {
            $0[$1.request.title] = $1.problem
        }
        let refused = RecorderError.soap(action: "X_CreateRecordSchedule", status: 500, code: "402", body: "")
        XCTAssertEqual(reasons["USBに録る番組"], RecorderDisk.waitingRowTurnedDown(refused, sentTo: RecorderDisk.usbID))
        XCTAssertEqual(reasons["本体に録る番組"], refused.explanation,
                       "the internal disk")
        XCTAssertEqual(reasons["受信できない局の番組"], "このチャンネルは受信できないため、番組を指定した予約はできません。"
                           + "契約状況やアンテナの設定を確かめてください (831: X_CreateRecordSchedule)",
                       "a channel the recorder cannot receive")
    }

    // MARK: - a row to the USB slot, and the slot right after a waking

    /// The slot answering the disk kept with the cache in these tests (`USBSlot.disk()`).
    private static let diskAnswered = Stub.soap("X_GetMediaInfo", result: USBSlot.answer())
    /// The slot as it answered right after a waking with a disk connected, which is no disk.
    private static let noneAnswered = Stub.soap("X_GetMediaInfo", result: USBSlot.answerAfterAWaking)
    private static let created = Stub.soap("X_CreateRecordSchedule", extra: "<RecordScheduleID>0x1</RecordScheduleID>")

    /// The slot answering a disk it has registered that is not mounted, which takes no recordings.
    private static let unmountedAnswered = Stub.soap("X_GetMediaInfo", result: USBSlot.answer(mount: "0"))
    /// The reason a row to the slot is given when the slot answers no disk that takes recordings while it is waited
    /// for, as the reader reads it under the row's line that names the disk.
    private static let notAnswered = "録画先のディスクが応答しませんでした。"
        + "つなぎ直してからもう一度送るか、この予約を消して別の録画先で予約し直してください"

    /// A recorder whose slot answers `slot` -- or is silent, with none -- and which takes every reservation, and its
    /// client, which waits for the slot as the app's does in milliseconds for seconds: six reads at most.
    private func recorder(answeringTheSlotWith slot: HTTPResponse?) -> (RecorderClient, StubTransport) {
        let transport = StubTransport { request, _ in
            guard request.headers["SOAPACTION"]?.contains("#X_GetMediaInfo") == true else { return Self.created }
            guard let slot else { throw TransportError.transport("The request timed out.") }
            return slot
        }
        return (RecorderClient(host: "192.0.2.1", transport: transport,
                               slotSettling: SlotSettling(every: .milliseconds(2), for: .milliseconds(10))),
                transport)
    }

    /// What each request asked for, by its SOAP action.
    private func actions(_ transport: StubTransport) async -> [String] {
        await transport.requests.map { $0.headers["SOAPACTION"]?.split(separator: "#").last.map(String.init) ?? "" }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
    }

    /// A row to the USB slot, while a USB disk is kept with the cache, goes only once the slot answers a disk. The
    /// slot is waited for before it; answering none throughout, as right after a waking or with the disk unplugged,
    /// nothing is sent for the row, and it is given a reason of its own, which holds it for the reader and is told
    /// as a refusal is: passed over in silence, it could wait until its programme was over. Sent again as
    /// もう一度送る sends it, its reason cleared, it waits for the slot afresh and goes there once the slot answers.
    func testARowToTheSlotIsToldWhenTheSlotDoesNotAnswerAndSentOnceItDoes() async throws {
        let store = try temporaryStore()
        try await store.keep(knownUSBDisk: USBSlot.disk())
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        var usb = pending("USBに録る番組", eventID: 1, start: now.addingTimeInterval(3600))
        usb.request.destination = "USBHDD"
        try await store.queue(usb)

        let (quiet, quietTransport) = recorder(answeringTheSlotWith: Self.noneAnswered)
        let first = await PendingQueue.flush(client: quiet, store: store, now: now)

        XCTAssertEqual(first.refused.map(\.request.title), ["USBに録る番組"])
        XCTAssertTrue(first.sent.isEmpty, "a row to the slot was sent on a disk the slot did not answer")
        XCTAssertTrue(first.deferred.isEmpty, "a row to a slot that did not answer was passed over unsaid")
        expectEqual(await actions(quietTransport),
                    ["X_GetRecordScheduleList"] + Array(repeating: "X_GetMediaInfo", count: 6))
        let left = try await store.pendingReservations()
        XCTAssertEqual(left.map(\.id), [usb.id])
        XCTAssertEqual(left.map(\.problem), [Self.notAnswered])
        // Told on the strip, in the notification and in the Shortcuts action's answer, as a refusal is.
        XCTAssertFalse(first.isEmpty, "a round where only this happened would tell nobody")
        XCTAssertEqual(first.summary, "「USBに録る番組」はレコーダーに予約できませんでした。理由は予約タブにあります")

        let (answering, answeringTransport) = recorder(answeringTheSlotWith: Self.diskAnswered)
        let held = await PendingQueue.flush(client: answering, store: store, now: now)
        XCTAssertEqual(held.held.map(\.request.title), ["USBに録る番組"], "a row with a reason was sent by itself")
        expectEqual(await actions(answeringTransport), [])

        try await store.setPendingProblem(usb.id, nil)
        let again = await PendingQueue.flush(client: answering, store: store, now: now)

        XCTAssertEqual(again.sent.map(\.request.title), ["USBに録る番組"])
        expectEqual(await actions(answeringTransport),
                    ["X_GetRecordScheduleList", "X_GetMediaInfo", "X_CreateRecordSchedule"])
        let body = await answeringTransport.bodies.last ?? ""
        let sent = try XCTUnwrap(XmlNode.parse(body).firstDescendantText("Elements"))
        XCTAssertEqual(sent, XsrsElements.create(usb.request))
        expectTrue(try await store.pendingReservations().isEmpty)
    }

    /// The slot answering a disk that takes no recordings -- registered, and not mounted -- is read as the screens
    /// read it: as no disk to send to. The row is given the same reason at once, nothing sent for it.
    func testARowToTheSlotIsToldWhenTheSlotAnswersADiskThatTakesNoRecordings() async throws {
        let store = try temporaryStore()
        try await store.keep(knownUSBDisk: USBSlot.disk())
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        var usb = pending("USBに録る番組", eventID: 1, start: now.addingTimeInterval(3600))
        usb.request.destination = "USBHDD"
        try await store.queue(usb)

        let (client, transport) = recorder(answeringTheSlotWith: Self.unmountedAnswered)
        let outcome = await PendingQueue.flush(client: client, store: store, now: now)

        XCTAssertEqual(outcome.refused.map(\.request.title), ["USBに録る番組"])
        XCTAssertTrue(outcome.sent.isEmpty, "a row was sent to a disk that takes no recordings")
        expectEqual(await actions(transport), ["X_GetRecordScheduleList", "X_GetMediaInfo"])
        expectEqual(try await store.pendingReservations().map(\.problem), [Self.notAnswered])
    }

    /// Silence while the slot is waited for ends the round there, as silence anywhere in a round does: the recorder
    /// has gone. Nothing is sent, the row to the slot and the row after it stay as they were, with nothing written
    /// on them, and the round is told as cut short.
    func testSilenceWhileTheSlotIsWaitedForEndsTheRound() async throws {
        let store = try temporaryStore()
        try await store.keep(knownUSBDisk: USBSlot.disk())
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        var usb = pending("USBに録る番組", eventID: 1, start: now.addingTimeInterval(3600))
        usb.request.destination = "USBHDD"
        let own = pending("本体に録る番組", eventID: 2, start: now.addingTimeInterval(7200))
        for one in [usb, own] { try await store.queue(one) }

        let (client, transport) = recorder(answeringTheSlotWith: nil)
        let outcome = await PendingQueue.flush(client: client, store: store, now: now)

        XCTAssertEqual(outcome.stopped, .silent(afterSending: false))
        XCTAssertTrue(outcome.interrupted)
        XCTAssertTrue(outcome.sent.isEmpty, "the round went on past the silence")
        XCTAssertTrue(outcome.refused.isEmpty, "silence was written on the row")
        XCTAssertTrue(outcome.deferred.isEmpty)
        expectEqual(await actions(transport), ["X_GetRecordScheduleList", "X_GetMediaInfo"])
        let left = try await store.pendingReservations()
        XCTAssertEqual(Set(left.map(\.id)), [usb.id, own.id])
        XCTAssertEqual(left.map(\.problem), [nil, nil])
    }

    /// With no USB disk kept with the cache, a row to the slot is sent as it waits and the recorder's answer
    /// decides: the slot is not asked.
    func testARowToTheSlotIsSentAsItWaitsWithNoDiskKnown() async throws {
        let store = try temporaryStore()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        var usb = pending("USBに録る番組", eventID: 1, start: now.addingTimeInterval(3600))
        usb.request.destination = "USBHDD"
        try await store.queue(usb)

        let (client, transport) = recorder(answeringTheSlotWith: Self.noneAnswered)
        let outcome = await PendingQueue.flush(client: client, store: store, now: now)

        XCTAssertEqual(outcome.sent.map(\.request.title), ["USBに録る番組"])
        expectEqual(await actions(transport), ["X_GetRecordScheduleList", "X_CreateRecordSchedule"],
                    "the slot was asked with no disk known")
    }

    /// A row on the internal disk is not held back by the slot: in a round where the slot answers none throughout,
    /// the rows to the slot are given the reason and the internal disk's row between them is sent. The slot is
    /// waited for once in the round, before the first row that names it.
    func testARowOnTheInternalDiskIsNotHeldBackByTheSlot() async throws {
        let store = try temporaryStore()
        try await store.keep(knownUSBDisk: USBSlot.disk())
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        var first = pending("先にUSBに録る番組", eventID: 1, start: now.addingTimeInterval(3600))
        first.request.destination = "USBHDD"
        let own = pending("本体に録る番組", eventID: 2, start: now.addingTimeInterval(7200))
        var later = pending("あとでUSBに録る番組", eventID: 3, start: now.addingTimeInterval(10800))
        later.request.destination = "USBHDD"
        for one in [first, own, later] { try await store.queue(one) }

        let (client, transport) = recorder(answeringTheSlotWith: Self.noneAnswered)
        let outcome = await PendingQueue.flush(client: client, store: store, now: now)

        XCTAssertEqual(outcome.sent.map(\.request.title), ["本体に録る番組"])
        XCTAssertEqual(outcome.refused.map(\.request.title), ["先にUSBに録る番組", "あとでUSBに録る番組"])
        XCTAssertEqual(outcome.refused.map(\.problem), [Self.notAnswered, Self.notAnswered])
        expectEqual(await actions(transport), ["X_GetRecordScheduleList"] + Array(repeating: "X_GetMediaInfo", count: 6)
                        + ["X_CreateRecordSchedule"])
    }

    /// The recorder is sent what waits for the recorder. What waits for another device is not asked of it,
    /// and is as it was afterwards: still waiting, with no reason written on it. One whose programme is over
    /// is left as well: whether it is dropped is for whatever sends that device its own.
    func testWhatWaitsForAnotherDeviceIsNotSentToTheRecorder() async throws {
        let store = try temporaryStore()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let television = DeviceSlot(rawValue: "tv")
        let recorders = pending("レコーダーに送る番組", eventID: 1, start: now.addingTimeInterval(3600))
        let televisions = pending("テレビに送る番組", eventID: 2, start: now.addingTimeInterval(7200), target: television)
        let over = pending("テレビ宛の終わった番組", eventID: 3, start: now.addingTimeInterval(-7200), target: television)
        for one in [recorders, televisions, over] { try await store.queue(one) }

        let transport = StubTransport(always: Stub.soap("X_CreateRecordSchedule",
                                                        extra: "<RecordScheduleID>0x1</RecordScheduleID>"))
        let client = RecorderClient(host: "192.0.2.1", transport: transport)
        let outcome = await PendingQueue.flush(client: client, store: store, now: now)

        XCTAssertEqual(outcome.sent.map(\.request.title), ["レコーダーに送る番組"])
        XCTAssertTrue(outcome.expired.isEmpty, "the recorder's flush dropped what waits for another device")
        let asked = await transport.bodies.filter { $0.contains("X_CreateRecordSchedule") }.count
        XCTAssertEqual(asked, 1, "the recorder was asked for a reservation that waits for another device")
        let left = try await store.pendingReservations()
        XCTAssertEqual(left.map(\.id), [over.id, televisions.id])
        XCTAssertEqual(left.map(\.problem), [nil, nil])
    }

    /// A recorder that answers and refuses: the reservation stays, with the reason on it. Refused once is
    /// refused until the reader asks again: the recorder is not asked on every connect and every night, and
    /// the reader is not told about it every morning.
    func testARefusedReservationKeepsItsReasonAndIsNotSentAgain() async throws {
        let store = try temporaryStore()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        try await store.queue(pending("受信できない局の番組", eventID: 1, start: now.addingTimeInterval(3600)))
        let transport = StubTransport(always: Stub.fault("831"))
        let client = RecorderClient(host: "192.0.2.1", transport: transport)

        let first = await PendingQueue.flush(client: client, store: store, now: now)

        XCTAssertTrue(first.sent.isEmpty)
        XCTAssertEqual(first.refused.count, 1)
        XCTAssertFalse(first.interrupted)
        var left = try await store.pendingReservations()
        XCTAssertEqual(left.count, 1, "it is still waiting")
        XCTAssertTrue(left.first?.problem?.contains("831") ?? false, "with what the recorder said")
        let asked = await transport.requests.count

        let again = await PendingQueue.flush(client: client, store: store, now: now)

        expectEqual(await transport.requests.count, asked, "nothing is sent for it the second time")
        XCTAssertTrue(again.refused.isEmpty, "and it is not news the second time")
        XCTAssertTrue(again.isEmpty)
        XCTAssertEqual(again.held.map(\.request.title), ["受信できない局の番組"])
        left = try await store.pendingReservations()
        XCTAssertNotNil(left.first?.problem, "it keeps its reason")
    }

    /// Clearing the reason is the reader asking for another try, and the next flush sends it.
    func testAClearedRefusalIsSentAgain() async throws {
        let store = try temporaryStore()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let refused = pending("契約した局の番組", eventID: 1, start: now.addingTimeInterval(3600))
        try await store.queue(refused)
        try await store.setPendingProblem(refused.id, "このチャンネルは受信できません")
        try await store.setPendingProblem(refused.id, nil)

        let transport = StubTransport(always: Stub.soap("X_CreateRecordSchedule",
                                                        extra: "<RecordScheduleID>0x1</RecordScheduleID>"))
        let client = RecorderClient(host: "192.0.2.1", transport: transport)
        let outcome = await PendingQueue.flush(client: client, store: store, now: now)

        XCTAssertEqual(outcome.sent.map(\.request.title), ["契約した局の番組"])
        expectTrue(try await store.pendingReservations().isEmpty)
    }

    /// A refused one whose programme has finished goes like any other, and the reader is told.
    func testARefusedReservationStillExpires() async throws {
        let store = try temporaryStore()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let over = pending("終わった番組", eventID: 1, start: now.addingTimeInterval(-7200))
        try await store.queue(over)
        try await store.setPendingProblem(over.id, "このチャンネルは受信できません")

        let transport = StubTransport(always: Stub.fault("831"))
        let client = RecorderClient(host: "192.0.2.1", transport: transport)
        let outcome = await PendingQueue.flush(client: client, store: store, now: now)

        XCTAssertEqual(outcome.expired.map(\.request.title), ["終わった番組"])
        XCTAssertTrue(outcome.held.isEmpty)
        expectTrue(try await store.pendingReservations().isEmpty)
    }

    /// A recorder busy with somebody else's request, or answering without a reason, has said nothing about
    /// the reservation: it waits as it was and goes next time, the ones after it are still tried, and
    /// nothing is said about it overnight.
    func testAFailureWithoutAReasonIsSentAgainNextTime() async throws {
        let store = try temporaryStore()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        for (i, title) in ["503 の番組", "理由のない 500 の番組", "通る番組"].enumerated() {
            try await store.queue(pending(title, eventID: i + 1, start: now.addingTimeInterval(3600 + Double(i))))
        }
        let noCode = "<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\">"
            + "<s:Body><s:Fault><faultcode>s:Server</faultcode></s:Fault></s:Body></s:Envelope>"
        // The client sends a 503 again twice before it gives up on it, so the first reservation takes three, after
        // the list read as the round opens.
        let transport = StubTransport { _, index in
            switch index {
            case 1...3: return HTTPResponse(statusCode: 503)
            case 4: return HTTPResponse(statusCode: 500, body: Data(noCode.utf8))
            default: return Stub.soap("X_CreateRecordSchedule", extra: "<RecordScheduleID>0x1</RecordScheduleID>")
            }
        }
        let client = RecorderClient(host: "192.0.2.1", transport: transport, busyRetryDelay: 0...0)
        let outcome = await PendingQueue.flush(client: client, store: store, now: now)

        XCTAssertEqual(outcome.deferred.map(\.request.title), ["503 の番組", "理由のない 500 の番組"])
        XCTAssertEqual(outcome.sent.map(\.request.title), ["通る番組"], "the ones after are still tried")
        XCTAssertTrue(outcome.refused.isEmpty)
        XCTAssertFalse(outcome.interrupted)
        var left = try await store.pendingReservations()
        XCTAssertEqual(left.count, 2)
        XCTAssertTrue(left.allSatisfy { $0.problem == nil }, "no reason written, so nothing holds them back")

        let next = await PendingQueue.flush(client: client, store: store, now: now)
        XCTAssertEqual(next.sent.count, 2, "and they go the next time")
        left = try await store.pendingReservations()
        XCTAssertTrue(left.isEmpty)
    }

    /// The screens and the overnight run each flush with a client and a connection of their own, and can
    /// be at it together in one process. The second waits for the first and reads the queue after it, so a
    /// reservation is sent once, not once each.
    func testTwoFlushesAtOnceSendAReservationOnce() async throws {
        let path = temporaryPath()
        let screens = try GuideStore(path: path)
        let overnight = try GuideStore(path: path)
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        try await screens.queue(pending("一度だけ送る番組", eventID: 1, start: now.addingTimeInterval(3600)))

        let transport = StubTransport { _, _ in
            // long enough for both flushes to have read the queue, were they let in together
            try await Task.sleep(for: .milliseconds(100))
            return Stub.soap("X_CreateRecordSchedule", extra: "<RecordScheduleID>0x1</RecordScheduleID>")
        }
        let first = RecorderClient(host: "192.0.2.1", transport: transport)
        let second = RecorderClient(host: "192.0.2.1", transport: transport)
        async let one = PendingQueue.flush(client: first, store: screens, now: now)
        async let other = PendingQueue.flush(client: second, store: overnight, now: now)
        let outcomes = await [one, other]

        let sent = await transport.bodies.filter { $0.contains("X_CreateRecordSchedule") }.count
        XCTAssertEqual(sent, 1, "sent once, not by each")
        XCTAssertEqual(outcomes.map(\.sent.count).sorted(), [0, 1])
        expectTrue(try await overnight.pendingReservations().isEmpty)
    }

    /// A recorder that goes away part way leaves the rest alone rather than marking them refused.
    func testTheRestStayQueuedWhenTheRecorderGoesAway() async throws {
        let store = try temporaryStore()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        for (i, title) in ["一番目", "二番目"].enumerated() {
            try await store.queue(pending(title, eventID: i + 1, start: now.addingTimeInterval(3600)))
        }
        // The list read as the round opens, and the first create.
        let transport = StubTransport { _, index in
            if index <= 1 {
                return Stub.soap("X_CreateRecordSchedule", extra: "<RecordScheduleID>0x1</RecordScheduleID>")
            }
            throw TransportError.transport("the recorder went away")
        }
        let client = RecorderClient(host: "192.0.2.1", transport: transport)
        let outcome = await PendingQueue.flush(client: client, store: store, now: now)

        XCTAssertEqual(outcome.sent.count, 1)
        XCTAssertTrue(outcome.interrupted)
        let left = try await store.pendingReservations()
        XCTAssertEqual(left.count, 1)
        XCTAssertEqual(left.first?.problem, RecorderDriver.heldAfterSilence,
                       "the row whose create met silence is not held for the reader with the recorder's sentence")
        XCTAssertEqual(left.first?.hold, .afterSilence, "the row is not held as one whose create met silence")
        XCTAssertTrue(outcome.refused.isEmpty, "not refused: the recorder said nothing of it")
    }

    /// A row held after silence at its create that the reader sends again -- its reason handed in as their
    /// consent, as the recorder's driver hands it -- goes only where the list the round opens on is the whole of
    /// what the recorder holds: fewer items returned than the 200 one read asks for, counted as they came and not
    /// as they read, and no more said to be there (`TotalMatches`). On 200 returned, one of which does not read as
    /// a reservation, or on fewer with more said to be there, nothing is sent: the round stops saying that the row
    /// is not known not to be there on a list that was read, and the row keeps its reason. On a list that could
    /// not be read -- a fault -- the same, the stop saying the list was not read. On 199 returned, it is sent.
    func testARowHeldAfterSilenceSentAgainGoesOnlyOnAWholeList() async throws {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let open = "<xsrs xmlns=\"\(Upnp.xsrsMetadataNamespace)\">"
        func list(_ readable: Int, unreadable: Int = 0) -> String {
            let items = (0..<readable).map { index in
                XsrsElements.update(id: "0x\(String(0x9000 + index, radix: 16))",
                                    pending("ほかの予約", eventID: 0x9000 + index,
                                            start: now.addingTimeInterval(Double(index + 2) * 3600)).request)
                    .replacingOccurrences(of: open, with: "").replacingOccurrences(of: "</xsrs>", with: "")
            }
            let unread = Array(repeating: "<item id=\"0xbad\"><title>読めない予約</title></item>", count: unreadable)
            return open + (items + unread).joined() + "</xsrs>"
        }
        let cases: [(name: String, list: HTTPResponse, stop: SendingStop?)] = [
            ("200 returned, one of which does not read",
             Stub.soap("X_GetRecordScheduleList", result: list(199, unreadable: 1)), .notKnownThere(listRead: true)),
            ("150 returned, 250 said to be there",
             Stub.soap("X_GetRecordScheduleList", result: list(150), totalMatches: 250),
             .notKnownThere(listRead: true)),
            ("a list that cannot be read", Stub.fault("501"), .notKnownThere(listRead: false)),
            ("199 returned", Stub.soap("X_GetRecordScheduleList", result: list(199), totalMatches: 199), nil),
        ]
        for (name, answer, stop) in cases {
            let sent = stop == nil
            let store = try temporaryStore()
            let row = pending("確かめてから送る番組", eventID: 1, start: now.addingTimeInterval(3600),
                              problem: RecorderDriver.heldAfterSilence, hold: .afterSilence)
            try await store.queue(row)
            let transport = StubTransport { request, _ in
                request.headers["SOAPACTION"]?.contains("#X_GetRecordScheduleList") == true ? answer : Self.created
            }
            let client = RecorderClient(host: "192.0.2.1", transport: transport)

            let outcome = await PendingQueue.flush(client: client, store: store,
                                                   consenting: [row.id: RecorderDriver.heldAfterSilence],
                                                   only: row.id, now: now)

            expectEqual(await actions(transport), sent ? ["X_GetRecordScheduleList", "X_CreateRecordSchedule"]
                                                       : ["X_GetRecordScheduleList"], name)
            XCTAssertEqual(outcome.sent.map(\.id), sent ? [row.id] : [], name)
            XCTAssertEqual(outcome.stopped, stop, name)
            if !sent { XCTAssertNil(outcome.summary, "the strip would say something of a row not sent: \(name)") }
            expectEqual(try await store.pendingReservations().map(\.problem),
                        sent ? [] : [RecorderDriver.heldAfterSilence], name)
        }
    }

    /// The recorder's round opens with one read of its list, and a row a reservation there answers for leaves the
    /// queue unsent, as there. Not a row whose listed reservation falls short of it -- recorded once, where the row
    /// asks for every day -- nor one whose programme only the recorder's own reservation holds: those two are sent.
    /// Silence at that read stops the round with nothing sent, and every row waits as it did.
    func testTheRecordersRoundLooksForWhatWaitsInItsListAndStopsAtItsSilence() async throws {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        var daily = pending("毎日の番組", eventID: 1, start: now.addingTimeInterval(3600))
        daily.request.repeatCode = "d"
        let theirs = pending("レコーダーが録る番組", eventID: 2, start: now.addingTimeInterval(7200))
        let there = pending("予約済みの番組", eventID: 3, start: now.addingTimeInterval(10_800))
        var once = daily.request
        once.repeatCode = "1"
        let open = "<xsrs xmlns=\"\(Upnp.xsrsMetadataNamespace)\">"
        let items = [("0x9001", once, "2200"), ("0x9002", theirs.request, "1100"), ("0x9003", there.request, "2200")]
            .map { id, request, creator in
                XsrsElements.update(id: id, request).replacingOccurrences(of: open, with: "")
                    .replacingOccurrences(of: "</item></xsrs>",
                                          with: "<reservationCreatorID>\(creator)</reservationCreatorID></item>")
            }
        let list = Stub.soap("X_GetRecordScheduleList", result: open + items.joined() + "</xsrs>", totalMatches: 3)

        for silent in [false, true] {
            let store = try temporaryStore()
            for row in [daily, theirs, there] { try await store.queue(row) }
            let transport = StubTransport { request, _ in
                guard request.headers["SOAPACTION"]?.contains("#X_GetRecordScheduleList") == true else {
                    return Self.created
                }
                if silent { throw TransportError.transport("The request timed out.") }
                return list
            }
            let outcome = await PendingQueue.flush(client: RecorderClient(host: "192.0.2.1", transport: transport),
                                                   store: store, now: now)

            if silent {
                expectEqual(await actions(transport), ["X_GetRecordScheduleList"], "something was sent after silence")
                XCTAssertEqual(outcome.stopped, .silent(afterSending: false))
                XCTAssertEqual(outcome.sent + outcome.alreadyThere, [])
                expectEqual(try await store.pendingReservations(), [daily, theirs, there],
                            "a row did not wait as it did")
            } else {
                expectEqual(await actions(transport),
                            ["X_GetRecordScheduleList", "X_CreateRecordSchedule", "X_CreateRecordSchedule"])
                XCTAssertEqual(outcome.sent, [daily, theirs], "a row the list does not answer for was not sent")
                XCTAssertEqual(outcome.alreadyThere, [there], "a row the list answers for was not taken out as there")
                expectEqual(try await store.pendingReservations(), [])
            }
        }
    }
}
