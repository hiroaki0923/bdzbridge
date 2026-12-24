import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The pull-downs and list reads that connect when the app is not connected: the reservations', the recordings' and the
/// conditions' lists, pulled down or sent again, over a connect that is under way, that found another recorder, or
/// that was answered busy.
@MainActor
final class PullDownConnectsTests: SessionRuleBench {
    /// A model whose recorder was busy with somebody else when the first connect asked who it is: there, not
    /// connected to, and not given up on. No other recorder has been chosen: an ordinary launch can end here.
    /// One reservation waits on disk, turned down before when `refused` gives the reason.
    private func leftAtTheDoor(_ bench: Bench, refused reason: String? = nil) async throws
        -> (model: AppModel, recorder: NamedRecorder, waiting: PendingReservation, program: GuideProgramRow) {
        let recorder = NamedRecorder(1)
        await recorder.busyAtTheDoor()
        try await bench.cacheAGuide()
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await until("the first connect never ended") {
            !isConnecting(model) && model.problem(for: .recorder) != nil
        }
        XCTAssertFalse(model.connected)
        XCTAssertFalse(model.offline, "it answered, so the screens do not take it for gone")
        XCTAssertFalse(model.gaveUp)
        let program = try await aProgramme(model)
        let request = try XCTUnwrap(ReservationRequest(program: program, quality: "DR", repeating: "none"))
        let waiting = PendingReservation(request: request, serviceName: program.serviceName, problem: reason)
        try await GuideStore(path: bench.guidePath).queue(waiting)
        await model.loadPending()
        XCTAssertNotNil(model.pending(for: program))
        return (model, recorder, waiting, program)
    }

    /// Pulling the reservations down is the reader asking, and when the app is not connected it connects:
    /// given up, or with a recorder there that has not said which it is. Only the first counted before. The
    /// second had its list read and the queue sent after it; and with the queue going only to a recorder that
    /// has said which it is, that would have read the list and left what waits, with nothing on that screen
    /// to say why. Asked again, a recorder that is free by now describes itself, and the connect sends it.
    func testPullingTheReservationsDownConnectsWhenTheAppIsNotConnected() async throws {
        let bench = try aBench()
        let (model, recorder, _, program) = try await leftAtTheDoor(bench)

        await model.refreshReservations()
        var made = await recorder.asked("X_CreateRecordSchedule")
        XCTAssertEqual(made, 0, "what waits was sent to a recorder that has not said which it is")
        XCTAssertFalse(model.connected)
        XCTAssertNotNil(model.pending(for: program), "the reservation waiting is no longer shown")
        let onDisk = try await GuideStore(path: bench.guidePath).pendingReservations()
        XCTAssertEqual(onDisk.map(\.request.eventID), [program.eventID])
        XCTAssertEqual(onDisk.map(\.problem), [nil], "the reservation was held back, with a reason, by nobody")

        await recorder.comeFree()
        await model.refreshReservations()
        made = await recorder.asked("X_CreateRecordSchedule")
        XCTAssertEqual(made, 1, "the recorder was not asked again, or what waits was not sent once it answered")
        XCTAssertTrue(model.connected, "the connect failed: \(model.problem(for: .recorder) ?? "no reason given")")
        XCTAssertNil(model.pending(for: program), "the reservation is still waiting")
        XCTAssertNotNil(model.reservation(for: program), "the recorder's list was not read")
    }

    /// The reader asking for a waiting reservation to be sent again does the same. Stopping where the queue
    /// stops left the reason gone from the row and nothing sent, without a word.
    func testAskingForOneToBeSentAgainConnectsWhenTheAppIsNotConnected() async throws {
        let bench = try aBench()
        let (model, recorder, waiting, program) = try await leftAtTheDoor(bench, refused: "refused")

        await model.resend(waiting)
        var made = await recorder.asked("X_CreateRecordSchedule")
        XCTAssertEqual(made, 0, "what waits was sent to a recorder that has not said which it is")
        XCTAssertFalse(model.connected)
        XCTAssertNotNil(model.problem(for: .recorder), "nothing on screen says why it was not sent")

        await recorder.comeFree()
        await model.resend(waiting)
        made = await recorder.asked("X_CreateRecordSchedule")
        XCTAssertEqual(made, 1, "the recorder was not asked again, or what waits was not sent once it answered")
        XCTAssertTrue(model.connected, "the connect failed: \(model.problem(for: .recorder) ?? "no reason given")")
        XCTAssertNil(model.pending(for: program), "the reservation is still waiting")
    }

    /// A reconnect the recorder answers busy with somebody else, as it is asked which it is, leaves the app
    /// connected from the attach before -- it answered, so nothing is given up and no 再接続 is offered -- beside
    /// a client that has not heard which recorder answers it, and nothing is written to the recorder on that
    /// client. Pulling the reservations down, and asking for a waiting one to be sent again, connect then, as
    /// they do when the app is not connected; the recorder free by then, the connect's attach sends what waits.
    func testPullingDownOrSendingAgainAfterAReconnectAnsweredBusyConnects() async throws {
        for pulling in [true, false] {
            let what = pulling ? "pulling the list down" : "sending one again"
            let bench = try aBench()
            let recorder = NamedRecorder(1)
            let model = try await started(bench, recorder: recorder)
            XCTAssertTrue(model.connected)
            let program = try await programmesNotReserved(model, 1)[0]
            let request = try XCTUnwrap(ReservationRequest(program: program, quality: "DR", repeating: "none"))
            let waiting = PendingReservation(request: request, serviceName: program.serviceName,
                                             problem: pulling ? nil : "refused")
            try await GuideStore(path: bench.guidePath).queue(waiting)
            await model.loadPending()

            await recorder.busyAtTheDoor()
            await model.connect()
            XCTAssertTrue(model.connected, "the attach before was meant to stand, \(what)")
            XCTAssertFalse(model.offline)
            XCTAssertFalse(model.gaveUp)
            await recorder.comeFree()
            let made = bench.clientsMade
            let before = await recorder.asked

            if pulling {
                await model.refreshReservations()
            } else {
                await model.resend(waiting)
            }

            XCTAssertEqual(bench.clientsMade, made + 1, "\(what) did not connect")
            expectEqual(await recorder.asked("description.xml", since: before), 1, what)
            expectEqual(await recorder.asked("X_CreateRecordSchedule", since: before), 1,
                        "what waits was not made once, by the connect's sending, \(what)")
            XCTAssertNil(model.pending(for: program), "the reservation still waits, \(what)")
            XCTAssertNotNil(model.reservation(for: program), "the recorder's list was not read, \(what)")
            XCTAssertTrue(model.connected, model.problem(for: .recorder) ?? "no reason given")
        }
    }

    /// A recorder busy with somebody else when the first connect asked who it is is there, and what is read of it
    /// is read. Silence on it is silence like any other: on a read of the recordings or of the conditions the app
    /// gives up on it and says the recorder did not answer. Not connected to is not known to be away.
    ///
    /// A protect is not sent to it at all: nothing is written to a recorder that has not said which it is. The
    /// protect says in what it hands back that the app is not connected, and nothing is given up on.
    func testSilenceFromARecorderThatAnsweredTheFirstConnectBusyIsSilence() async throws {
        for what in ["the recordings", "the conditions", "the protect"] {
            let bench = try aBench()
            let (model, recorder, _, _) = try await leftAtTheDoor(bench)
            let before = await recorder.asked
            switch what {
            case "the recordings":
                await recorder.goQuiet(on: "X_GetTitleList")
                await model.loadTitles()
                expectEqual(await recorder.asked("X_GetTitleList", since: before), 1, what)
                XCTAssertEqual(model.problem(for: .recorder), Said.noAnswer, what)
            case "the conditions":
                await recorder.goQuiet(on: "X_GetPrefRecSettingList")
                await model.loadRecorderRules()
                expectEqual(await recorder.asked("X_GetPrefRecSettingList", since: before), 1, what)
                XCTAssertEqual(model.problem(for: .recorder), Said.noAnswer, what)
                XCTAssertEqual(model.recorderRulesFailure, Said.noAnswer, what)
            default:
                await model.loadTitles()
                let title = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })
                await recorder.goQuiet(on: "X_UpdateTitle")
                expectFalse(await protectARecording(model, title, true), what)
                expectEqual(await recorder.asked("X_UpdateTitle", since: before), 0, what)
                XCTAssertEqual(whyNotJustNow(model), Said.notConnected, what)
                XCTAssertFalse(model.gaveUp, "\(what) was sent")
                continue
            }
            XCTAssertTrue(model.gaveUp, "silence on \(what) did not lose the recorder")
            XCTAssertFalse(model.connected, what)
        }
    }

    /// Pulling the recordings or the keyword conditions down, after a reconnect the recorder answered busy with
    /// somebody else, connects, as pulling the reservations down does: nothing can be written on the client that
    /// never heard which recorder answers it, and the reader has asked for another go. So does pulling the
    /// conditions down with the recorder given up on, as the recordings' pull-down always did.
    func testPullingTheRecordingsOrTheConditionsDownConnectsWhenNothingCanBeWritten() async throws {
        for (what, given) in [("the recordings", false), ("the conditions", false), ("the conditions", true)] {
            let how = "\(what), \(given ? "given up" : "after a reconnect answered busy")"
            let bench = try aBench()
            let recorder = NamedRecorder(1)
            let model = try await started(bench, recorder: recorder)
            XCTAssertTrue(model.connected)
            if given {
                await recorder.goQuiet(for: 1)
                expectFalse(await makeSure(model))
                XCTAssertTrue(model.gaveUp, how)
            } else {
                await recorder.busyAtTheDoor()
                await model.connect()
                XCTAssertTrue(model.connected, "the attach before was meant to stand, \(how)")
                XCTAssertFalse(model.offline, how)
                await recorder.comeFree()
            }
            let made = bench.clientsMade
            let before = await recorder.asked

            if what == "the recordings" {
                await model.refreshTitles()
            } else {
                await model.refreshRecorderRules()
            }

            XCTAssertEqual(bench.clientsMade, made + 1, "\(how): pulling down did not connect")
            expectEqual(await recorder.asked("description.xml", since: before), 1, how)
            XCTAssertTrue(model.connected, model.problem(for: .recorder) ?? "no reason given")
            XCTAssertFalse(model.gaveUp, how)
        }
    }

    /// Pulling the recordings or the keyword conditions down while a reconnect of an app that stays connected is
    /// under way -- as it comes back from the background, or the network changes -- brings the list, once. The
    /// screens read their lists as the app becomes connected, and it never stopped being, so nothing else reads
    /// it; and the connect's end reads only the reservations. And after a reconnect answered busy, the
    /// pull-down's own connect is followed by the list, the app having stayed connected through that one too.
    func testPullingTheRecordingsOrTheConditionsDownDuringAReconnectBringsTheListOnce() async throws {
        for what in ["the recordings", "the conditions"] {
            for busy in [false, true] {
                let how = "\(what), \(busy ? "after a reconnect answered busy" : "during a reconnect")"
                let (list, line) = what == "the recordings" ? ("X_GetTitleList", RecorderDriver.titlesLine)
                    : ("X_GetPrefRecSettingList", RecorderDriver.conditionsLine)
                let bench = try aBench()
                let recorder = NamedRecorder(1)
                let model = try await started(bench, recorder: recorder)
                XCTAssertTrue(model.connected, how)
                @MainActor func pullDown() async {
                    if what == "the recordings" {
                        await model.refreshTitles()
                    } else {
                        await model.refreshRecorderRules()
                    }
                }

                if busy {
                    await recorder.busyAtTheDoor()
                    await model.connect()
                    XCTAssertTrue(model.connected, "the attach before was meant to stand, \(how)")
                    await recorder.comeFree()
                    let before = await recorder.asked
                    await pullDown()
                    expectEqual(await recorder.asked("description.xml", since: before), 1, "no connect, \(how)")
                    expectEqual(await recorder.asked(list, since: before), 1, "the list was not read once, \(how)")
                } else {
                    await recorder.hold(only: "description.xml")
                    let before = await recorder.asked
                    let connecting = Task { await model.connect() }
                    try await until("the reconnect never asked who answers, \(how)") {
                        await recorder.asked("description.xml", since: before) == 1
                    }
                    XCTAssertTrue(model.connected, how)
                    let pulled = PulledDown()
                    let pulling = Task {
                        await pullDown()
                        pulled.back = true
                    }
                    // Back at once, or its read out on the connect's client, behind the ask held there.
                    try await until("the pull-down neither came back nor read, \(how)") {
                        pulled.back || model.busy == line
                    }
                    await recorder.letGo()
                    await connecting.value
                    await pulling.value
                    expectEqual(await recorder.asked(list, since: before), 1, "the list was not read once, \(how)")
                }
                XCTAssertTrue(what == "the recordings" ? model.titlesLoaded : model.recorderRulesLoaded, how)
                XCTAssertTrue(model.connected, model.problem(for: .recorder) ?? "no reason given")
            }
        }
    }

    /// Pulled down after a reconnect answered busy, with another recorder at the address by then: the
    /// pull-down's connect hears the newcomer describe itself, and that connect reads the list from the newcomer,
    /// whether the reader had read it or not -- the pull-down is a read of it across its connect, and a busy line
    /// over a list never read is a reason to pull it down. The pull-down reads nothing more after it: the list is
    /// read once.
    func testPullingAListDownWhoseConnectFindsAnotherRecorderReadsTheListOnce() async throws {
        for (what, readBefore) in [("the recordings", true), ("the conditions", true), ("the recordings", false),
                                   ("the conditions", false)] {
            let how = "\(what), \(readBefore ? "read before" : "never read")"
            let list = what == "the recordings" ? "X_GetTitleList" : "X_GetPrefRecSettingList"
            let bench = try aBench()
            let recorder = NamedRecorder(1)
            let model = try await started(bench, recorder: recorder)
            if readBefore, what == "the recordings" {
                await model.loadTitles()
            } else if readBefore {
                await model.loadRecorderRules()
            }
            XCTAssertEqual(what == "the recordings" ? model.titlesLoaded : model.recorderRulesLoaded, readBefore, how)
            await recorder.busyAtTheDoor()
            await model.connect()
            XCTAssertTrue(model.connected, "the attach before was meant to stand, \(how)")
            await recorder.comeFree()
            await recorder.become(2)

            let before = await recorder.asked
            if what == "the recordings" {
                await model.refreshTitles()
            } else {
                await model.refreshRecorderRules()
            }

            XCTAssertEqual(model.info?.udn, NamedRecorder.udn(2), model.problem(for: .recorder) ?? "no reason given")
            expectEqual(await recorder.asked(list, since: before), 1, "the list was not read once, \(how)")
            XCTAssertTrue(what == "the recordings" ? model.titlesLoaded : model.recorderRulesLoaded, how)
        }
    }
}

/// Whether a pull-down a test set going has come back, for a test that does not wait for it to.
@MainActor
private final class PulledDown {
    var back = false
}
