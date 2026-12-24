import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The recorder's operations, each asked for as a screen asks for it -- its reservations' read, its recordings,
/// its keyword conditions and its guide fetched by hand, all of them the driver's steps (`RecorderDriver`) --
/// where what is tried is the model's part: one way through each entry, with what is on screen while it is out
/// and what the model holds once it has gone through; the recordings marked unread after a write's silence; the
/// offer to turn the recorder on; a recording's details on no line; why the keyword conditions' screen has no
/// list; what the screens are left with when another recorder connects beside a read or a condition's add, or
/// after a check that heard the recorder busy; and a waiting reservation sent again beside a check that meets
/// silence. The guide's refresh, which has its own tests beside them, is in `GuideRefreshGateTests`.
///
/// The steps themselves -- what each operation asks of the recorder and in what order, what a refusal, silence
/// and not being connected each leave and say, what a check, a reconnect or another recorder beside one does to
/// it, what is read after a write and what a write waits for -- are held in the package
/// (`RecorderRecordingsTests`, `OneReadTests`, `RecorderGuideDriverTests`, and for the reservations
/// `RecorderReservationWritesTests` and `RecorderReservingTests`).
///
/// They were written as gates: each pinned what the app did, so that the operations could be moved out of the
/// model and into RecorderKit with the test's body unchanged, and each change made on purpose afterwards
/// rewrote the tests it changed. Where a test holds something that is still to be changed on purpose, it says
/// so, and that change rewrites it. So a test asks only what a screen asks and reads only what a screen reads,
/// with the bench's own words for the rest (`Said`, `leaveALine`, `makeSure`): where an operation lives can
/// change under it, as the guide's did last. Every test that holds a file of the guide lets it go in its
/// teardown: the turn for fetching the guide is the process's, and one left held would keep every later
/// refresh waiting.
///
/// The recorder is the bench's (`NamedRecorder`), told what to answer a request at a time. It is told just
/// before the operation that is to meet it, since a connect asks for some of the same things.
@MainActor
final class FunnelGateTests: FunnelGateBench {
    // MARK: - what the tests start from

    /// At home with the first recorder (`connectedHome`), its recordings and its keyword conditions read as
    /// their screens read them, and the subjects taken from what it said. Nothing in the cache unless a guide
    /// is asked for: only a test that needs a programme does.
    private func settled(guide: Bool = false) async throws
        -> (bench: Bench, recorder: NamedRecorder, model: AppModel, subjects: Subjects) {
        let (bench, recorder, model) = try await connectedHome(guide: guide)
        await model.loadTitles()
        await model.loadRecorderRules()
        let idle = model.titles.filter { !$0.recording && !$0.protected }
        let two = try XCTUnwrap(idle.count >= 2 ? idle : nil, "the demo was meant to hold two recordings to write to")
        let rule = try XCTUnwrap(model.recorderRules.first, "the demo was meant to hold a keyword condition")
        return (bench, recorder, model, Subjects(title: two[0], spare: two[1], rule: rule))
    }

    // MARK: - an operation by itself

    /// While an operation's request is out the strip says what it is doing, a failure an earlier operation left
    /// is still on screen -- cleared on the way in, a failure nobody had read yet went with the very next request
    /// -- and the recorder in play cannot be changed, for another address or for the demo: what comes back would
    /// land on the screens of whichever came after. Once it has gone through, and only then, the failure is
    /// cleared. It went once, and the model holds what it did without reading again a list it can put right.
    /// Where an operation asks something before its own request -- a recording's delete asks whether the
    /// recording is still there, a condition's delete reads the list of conditions -- what is held is that
    /// question or that read, before which the line still stands. The room a delete freed is shown.
    ///
    /// One way through each entry: what each asks of the recorder and in what order, and how each fails, are the
    /// driver's, held in the package (`RecorderRecordingsTests`).
    func testEachOperationSaysWhatItIsDoingHoldsTheRecorderAndOnlySuccessClearsTheLine() async throws {
        let (_, recorder, model, subjects) = try await settled()
        addTeardownBlock { await recorder.letGo() }
        let atTheStart = await recorder.asked
        let room = try XCTUnwrap(model.storage?.free, "the recorder never said how much room it has")

        for row in Funnelled.all {
            leaveALine(on: model)
            let before = await recorder.asked
            let held = row.asksFirst ?? row.kind
            await recorder.hold(only: held)
            let asking = Task { await row.ask(model, subjects) }
            try await until("the recorder was never asked for \(row.name)") {
                await recorder.asked(held, since: before) == 1
            }

            XCTAssertEqual(model.busy, row.line, row.name)
            XCTAssertEqual(model.problem(for: .recorder), lineLeft, "\(row.name) cleared the line on its way in")
            XCTAssertFalse(model.canChangeRecorder, "another recorder could be chosen with \(row.name) out")
            // Only once that is so: where it is not, either of these would go through, and every row after
            // this one would wait out its ten seconds on a recorder the model had left.
            if !model.canChangeRecorder {
                await model.adopt(host: Bench.otherHost)
                XCTAssertEqual(model.host, Bench.host, "another address was taken with \(row.name) out")
                await model.enterDemo()
                XCTAssertFalse(model.demo, "the demo was entered with \(row.name) out")
            }
            if row.kind == Kind.guide[0] { XCTAssertEqual(model.guideDownloads, 1) }

            await recorder.letGo()
            let answer = await asking.value
            XCTAssertNotEqual(answer, false, "\(row.name): \(model.problem(for: .recorder) ?? "no reason given")")
            XCTAssertNil(model.problem(for: .recorder), "\(row.name) went through and left an earlier failure up")
            XCTAssertNil(model.busy, row.name)
            XCTAssertTrue(model.canChangeRecorder, row.name)
            expectEqual(await recorder.asked(row.kind, since: before), 1, "\(row.name) was sent more than once")
            XCTAssertTrue(row.holds(model, subjects), "the model does not hold what \(row.name) did")
        }

        expectEqual(await recorder.asked(Kind.recordings, since: atTheStart), 1,
                    "the recordings were read again after a protect or a delete")
        XCTAssertGreaterThan(model.storage?.free ?? 0, room, "the room the deleted recording took is not shown")
        for file in Kind.guide { expectEqual(await recorder.asked(file, since: atTheStart), 1, file) }
        XCTAssertEqual(model.guideDownloads, 0)
        XCTAssertFalse(model.needsPower)
    }

    /// Silence on a recording's protect or delete leaves the recordings marked unread, so that the list is read
    /// once the recorder answers rather than guessed at: the lists are left as they were meanwhile, and nothing is
    /// sent again once the recorder is back and the list read. What silence on each operation says, and what is
    /// asked after it, are the driver's, held in the package (`RecorderRecordingsTests`).
    func testSilenceOnAProtectOrADeleteMarksTheRecordingsUnread() async throws {
        let (_, recorder, model, subjects) = try await settled()

        for row in [Funnelled.protect, .delete] {
            let lists = Lists(model)
            let before = await recorder.asked
            await recorder.goQuiet(on: row.kind)
            let answer = await row.ask(model, subjects)

            XCTAssertNotEqual(answer, true, row.name)
            XCTAssertTrue(Lists(model) == lists, "\(row.name) met silence and a list changed")
            XCTAssertFalse(model.titlesLoaded, "\(row.name) met silence and the recordings were left as read")

            await reconnect(model)
            await model.loadTitles()
            XCTAssertTrue(model.titlesLoaded, "the recordings were not read once the recorder was back, \(row.name)")
            expectEqual(await recorder.asked(row.kind, since: before), 1,
                        "\(row.name) was sent again once the recorder was back")
        }
    }

    // MARK: - beside a check, a connect, another recorder

    /// A protect and a delete asked for while the recorder is being made sure of, turned away by a check that
    /// meets silence, leave the recordings as read: nothing was sent. A waiting reservation the reader asks to be
    /// sent again meanwhile waits for that answer too, rather than send a probe or a request of its own: nothing
    /// is sent, what is said is the check's -- the recorder could not be reached -- and not that something may
    /// have arrived, and the row still waits. Its line goes up as the asking gets to the check, its reason comes
    /// off once the check has answered, and the row is taken away before the reconnect, which would send it.
    /// What a write, a read and the clash check ask and say beside such a check, silent or busy, is held in the
    /// package (`RecorderRecordingsTests`, `RecorderReservationWritesTests`, `RecorderReservingTests`).
    func testWhatTheCheckFoundDecidesWhetherAWriteIsSent() async throws {
        let (bench, recorder, model, subjects) = try await settled(guide: true)
        for row in [Funnelled.protect, .delete] {
            let (_, done) = try await duringACheck(by: model, of: recorder, endingIn: .silence, row.name,
                                                   waitingFor: { model.busy == row.line }) {
                await row.ask(model, subjects)
            }
            XCTAssertEqual(done, false, row.name)
            XCTAssertTrue(model.titlesLoaded, "\(row.name) marked the recordings unread with nothing sent")
            await reconnect(model)
            await model.loadTitles()
        }

        let program = try await programmesNotReserved(model, 1)[0]
        let request = try XCTUnwrap(ReservationRequest(program: program, quality: "DR", repeating: "none"))
        try await GuideStore(path: bench.guidePath)
            .queue(PendingReservation(request: request, serviceName: program.serviceName, problem: "前に断られた理由"))
        await model.loadPending()
        let waiting = try XCTUnwrap(model.pending(for: program))
        leaveALine(on: model)
        let count = await recorder.heard.count
        let again = try await duringACheck(by: model, of: recorder, endingIn: .silence, "sending it again",
                                           waitingFor: { model.busy == RecorderDriver.sendingLine }) {
            await model.resend(waiting)
        }
        XCTAssertFalse(again.there)
        expectEqual(await recorder.heard(since: count), [Kind.description],
                    "what waits was sent, or a probe of its own, beside a check that met silence")
        XCTAssertNil(model.flushReport)
        XCTAssertEqual(model.problem(for: .recorder), Said.noAnswer)
        XCTAssertTrue(model.gaveUp)
        XCTAssertNotNil(model.pending(for: program), "the reservation no longer waits")
        await model.removePending(waiting)
        await reconnect(model)
    }

    /// A connect answered by another recorder while a read of the recordings is out, whose arrival empties the
    /// lists in that turn. The list read out at the arrival is the last recorder's, and is not put over the
    /// newcomer's: the newcomer's connect reads its own, the read out having said that the reader was about to see
    /// the list -- once the read out is back, so that the last recorder's client and the newcomer's do not ask at
    /// once. What a write across such an arrival comes to is the driver's, held in the package
    /// (`RecorderRecordingsTests`).
    func testAnotherRecorderDescribingItselfBesideAnOperationThatIsOut() async throws {
        let (_, recorder, model) = try await connectedHome(guide: false)

        await recorder.holdTheNext(Kind.recordings)
        let before = await recorder.asked
        let forgotten = model.timesForgotten
        let reading = Task { await model.loadTitles() }
        try await until("the recordings were never asked for") {
            await recorder.asked(Kind.recordings, since: before) == 1
        }
        await recorder.become(2)
        let connecting = Task { await model.connect() }
        // Waiting for the read out, or sent beside it, which the assertion after says is wrong.
        try await until("the newcomer's connect never asked for its recordings") {
            if model.titleReads == 2 { return true }
            return await recorder.asked(Kind.recordings, since: before) > 1
        }
        XCTAssertEqual(model.info?.udn, NamedRecorder.udn(2), model.problem(for: .recorder) ?? "no reason given")
        XCTAssertGreaterThan(model.timesForgotten, forgotten, "the lists were meant to go as the newcomer arrived")
        // Turns enough for a read sent beside the one out to have reached the recorder, or to wait for the wire there.
        try await afterTheQueuesTurn()
        XCTAssertEqual(model.recorder.session.clients.waiting(at: Bench.host), 0,
                       "a read beside the last recorder's waits for the wire")
        expectEqual(await recorder.asked(Kind.recordings, since: before), 1,
                    "the newcomer's recordings were asked for while the last recorder's read was out")
        XCTAssertTrue(model.connecting, "the newcomer's connect did not wait for the read out")
        // The read out comes back with a list of its own, to be told from the newcomer's.
        await recorder.answer(Kind.recordings, with: .result(Self.aListOfOne))
        await recorder.letGo()
        try await within(10, "the read across the arrival never came back") { await reading.value }
        try await within(10, "the newcomer's connect never came back") { await connecting.value }
        // And the newcomer's guide, which its connect started and did not wait for: a connect asked for while it
        // is out is made once it has ended.
        try await until("the newcomer's guide was never fetched") { !isConnecting(model) }
        XCTAssertTrue(model.titlesLoaded, "the newcomer's recordings were not read by its connect")
        XCTAssertGreaterThan(model.titles.count, 1, "the last recorder's list was put over the newcomer's")
        expectEqual(await recorder.asked(Kind.recordings, since: before), 2)
    }

    /// A list of the recordings with one recording, none of the demo's.
    private static let aListOfOne = "<xsrs><item id=\"0x1\"><title>サンプル</title>"
        + "<scheduledStartDateTime>2026-09-13T21:00:00+0900</scheduledStartDateTime>"
        + "<scheduledDuration>1800</scheduledDuration></item></xsrs>"

    // MARK: - standby

    /// A pause sent to a recorder in network standby says so on the recorder's line, in the recorder's words, and
    /// the model offers to turn it on (`needsPower`), which goes once the power is put on. What puts the offer up
    /// and takes it away, playback's and the power's, is the driver's, held in the package
    /// (`RecorderRecordingsTests`).
    func testStandbyIsSaidAndPowerIsOfferedUntilItIsPutOn() async throws {
        let (_, recorder, model, subjects) = try await settled()

        await recorder.answer(Kind.playback, with: .fault(880))
        await playARecording(model, subjects.title, "pause")
        XCTAssertTrue(model.needsPower, "nothing offers to turn the recorder on")
        XCTAssertEqual(model.problem(for: .recorder), Said.fault(880, Kind.playback))

        await turnTheRecorderOn(model)
        XCTAssertFalse(model.needsPower)
        XCTAssertNil(model.problem(for: .recorder))
    }

    // MARK: - a recording's details

    /// A recording's details are asked as its sheet opens, before anybody has asked for anything, and have no
    /// line: nothing on the strip while they are out, the recorder in play can still be changed, and the line of
    /// what went wrong is left as it was. Answered, they are what the recorder said. How they end otherwise, and
    /// what they wait for, are the driver's, held in the package (`RecorderRecordingsTests`).
    ///
    /// As it is, and to stay: a recording's details, as the clash check, have no line of their own.
    func testARecordingsDetailsHaveNoLineAndLeaveTheLineAsItWas() async throws {
        let (_, recorder, model, subjects) = try await settled()
        let told = try await aClient(of: recorder).titleDetail(id: subjects.title.id)

        // Answered, held for a look at the screen while they are out.
        leaveALine(on: model)
        let before = await recorder.asked
        await recorder.hold(only: Kind.details)
        let reading = Task { await model.detail(of: subjects.title) }
        try await until("the details were never asked for") {
            await recorder.asked(Kind.details, since: before) == 1
        }
        XCTAssertNil(model.busy, "the details put a line up")
        XCTAssertTrue(model.canChangeRecorder, "the details held the recorder in play")
        await recorder.letGo()
        let answered = await reading.value
        XCTAssertEqual(answered?.summary, told.summary)
        XCTAssertEqual(answered?.details, told.details)
        XCTAssertFalse(told.summary.isEmpty, "the demo was meant to say what the recording is about")
        XCTAssertEqual(model.problem(for: .recorder), lineLeft, "details that came back cleared the line")
    }

    // MARK: - the recordings' and the conditions' writes beside a connect, a busy check, another recorder

    /// After a check that heard the recorder busy with somebody else as it was asked who it is, nothing the
    /// reader asks next changes what the model holds: each write, playback, the power and the two lists' reads
    /// are turned away by the driver, which says what the check heard, and the lists on screen are left as they
    /// were, the keyword conditions' screen saying why it has no list. What each asks and says, and that a
    /// recording's details and the question of what a reservation would clash with go on after such a check, are
    /// held in the package (`RecorderRecordingsTests`, `RecorderReservationWritesTests`,
    /// `RecorderReservingTests`); the guide's, by itself (`RecorderGuideDriverTests`).
    func testNothingIsSentOrReadAfterACheckThatHeardTheRecorderBusyAndEachAsksAgain() async throws {
        let (_, recorder, model, subjects) = try await settled(guide: true)
        await recorder.busyAtTheDoor()
        expectTrue(await makeSure(model), "a recorder that answered busy was taken for gone")
        let busy = Said.busy(Kind.description)
        let lists = Lists(model)

        for row in Funnelled.all where row.kind != Kind.reservations {
            let answer = await row.ask(model, subjects)
            XCTAssertNotEqual(answer, true, "\(row.name) went through after a check that heard busy")
        }
        XCTAssertTrue(Lists(model) == lists, "a list changed after a check that heard busy")
        XCTAssertEqual(model.recorderRulesFailure, busy)
        await recorder.comeFree()
    }

    /// The keyword conditions read from the recorder in play, and still out when another recorder describes
    /// itself on a connect, whose arrival empties the lists in that turn: as the recordings are, the list that
    /// comes back afterwards is the last recorder's and is not put over the newcomer's, and the newcomer's
    /// connect reads its own, the read out having said that the reader was about to see the list, though none
    /// had been read when it arrived -- once the read out is back, as for the recordings.
    func testTheConditionsReadAcrossAnotherRecordersArrivalAreNotPutOverTheNewcomersList() async throws {
        let (_, recorder, model) = try await connectedHome(guide: false)
        XCTAssertFalse(model.recorderRulesLoaded, "the conditions were meant not to have been read yet")
        let before = await recorder.asked
        await recorder.holdTheNext(Kind.conditions)
        let reading = Task { await model.loadRecorderRules() }
        try await until("the conditions were never asked for") {
            await recorder.asked(Kind.conditions, since: before) == 1
        }
        await recorder.become(2)
        let connecting = Task { await model.connect() }
        // Waiting for the read out, or sent beside it, which the assertion after says is wrong.
        try await until("the newcomer's connect never asked for its conditions") {
            if model.conditionReads == 2 { return true }
            return await recorder.asked(Kind.conditions, since: before) > 1
        }
        XCTAssertEqual(model.info?.udn, NamedRecorder.udn(2), model.problem(for: .recorder) ?? "no reason given")
        // Turns enough for a read sent beside the one out to have reached the recorder, or to wait for the wire there.
        try await afterTheQueuesTurn()
        XCTAssertEqual(model.recorder.session.clients.waiting(at: Bench.host), 0,
                       "a read beside the last recorder's waits for the wire")
        expectEqual(await recorder.asked(Kind.conditions, since: before), 1,
                    "the newcomer's conditions were asked for while the last recorder's read was out")
        // The read out comes back with none, to be told from the newcomer's list.
        await recorder.answer(Kind.conditions, with: .result("<xsrs></xsrs>"))
        await recorder.letGo()
        await reading.value
        await connecting.value

        XCTAssertTrue(model.recorderRulesLoaded, "the newcomer's conditions were not read by its connect")
        XCTAssertFalse(model.recorderRules.isEmpty, "the last recorder's list was put over the newcomer's")
        expectEqual(await recorder.asked(Kind.conditions, since: before), 2)
        XCTAssertNil(model.recorderRulesFailure)
    }

    // MARK: - the keyword conditions

    /// Why the keyword conditions' screen has no list to show, when the recorder cannot be asked. Known to be away
    /// with none read, turned away at its door, the screen's reason is that the app is not connected, whatever line
    /// an earlier operation left. Known to be away with a list read before, the list, its screen and the line are
    /// left as they were; and so it is with the reservations and the recordings, whose reads are not made then and
    /// say nothing. Last, with no recorder in hand at all, the reason is that the app is not connected, with nothing
    /// asked. What a read that was asked gives as its reason -- a silence the line does not say among it -- is the
    /// driver's, held in the package (`RecorderRecordingsTests`), and so is the reason while the local network
    /// permission is waited for (`RecorderDriverTests`).
    func testTheConditionsReasonIsTheLineOrThatTheAppIsNotConnected() async throws {
        let (_, recorder, model) = try await connectedHome(guide: false)

        // Known to be away, with none read.
        await recorder.goQuiet(for: 1)
        expectFalse(await makeSure(model))
        XCTAssertFalse(model.recorderRulesLoaded)
        leaveALine(on: model)
        var asked = await recorder.asked
        await model.loadRecorderRules()
        XCTAssertEqual(model.recorderRulesFailure, Said.notConnected)
        XCTAssertEqual(model.problem(for: .recorder), lineLeft)
        expectEqual(await recorder.asked, asked, "a recorder known to be away was asked for its conditions")

        // Known to be away, with a list read before.
        await reconnect(model)
        await model.loadRecorderRules()
        let rules = model.recorderRules
        XCTAssertFalse(rules.isEmpty)
        await recorder.goQuiet(for: 1)
        expectFalse(await makeSure(model))
        leaveALine(on: model)
        asked = await recorder.asked
        await model.loadRecorderRules()
        XCTAssertEqual(model.recorderRules, rules, "the list read before went")
        XCTAssertTrue(model.recorderRulesLoaded)
        XCTAssertNil(model.recorderRulesFailure, "the screen says the list it shows could not be read")
        XCTAssertEqual(model.problem(for: .recorder), lineLeft)
        let listed = model.reservations
        await model.loadReservations()
        XCTAssertEqual(model.reservations, listed, "the reservations read before went")
        XCTAssertEqual(model.problem(for: .recorder), lineLeft, "the reservations' read said something, unasked")
        await model.recorderHost.loadTitles(force: true)
        XCTAssertEqual(model.problem(for: .recorder), lineLeft, "the recordings' read said something, unasked")
        XCTAssertNil(model.busy)
        expectEqual(await recorder.asked, asked, "a recorder known to be away was asked for a list")

        // With no recorder in hand.
        await model.adopt(host: "")
        XCTAssertNil(model.recorderRulesFailure, "the last recorder's reason was meant to go with it")
        asked = await recorder.asked
        await model.loadRecorderRules()
        XCTAssertEqual(model.recorderRulesFailure, Said.notConnected)
        expectEqual(await recorder.asked, asked, "a recorder the app had let go of was asked for its conditions")
    }

    /// A keyword condition added before any list of the conditions has been read -- the first read failed, and
    /// the reader pressed + all the same -- while another recorder describes itself on a connect, with the
    /// registration out or the list read after it: the add is a list the reader is about to see, so the
    /// newcomer's connect reads the newcomer's conditions, and what the last recorder answers is not put over
    /// them. With the list read after it out, the newcomer's connect reads them once that read is back, as for
    /// any read of them out at the arrival, so that the two clients do not ask at once.
    func testAConditionAddedAsAnotherRecorderArrivesHasTheNewcomersConditionsRead() async throws {
        let request = RecorderRuleRequest(keywords: ["みほん"], qualityCode: 220)
        for held in [Kind.addCondition, Kind.conditions] {
            let how = held == Kind.addCondition ? "with the registration out" : "with the read after it out"
            let (_, recorder, model) = try await connectedHome(guide: false)
            XCTAssertFalse(model.recorderRulesLoaded, "the conditions were meant not to have been read yet")
            let before = await recorder.asked
            await recorder.holdTheNext(held)
            let asking = Task { await addACondition(model, request) }
            try await until("\(held) was never asked for, \(how)") {
                await recorder.asked(held, since: before) == 1
            }
            await recorder.become(2)
            let connecting = Task { await model.connect() }
            if held == Kind.conditions {
                // Waiting for the read out, or sent beside it, which the assertion after says is wrong.
                try await until("the newcomer's connect never asked for its conditions, \(how)") {
                    if model.conditionReads == 2 { return true }
                    return await recorder.asked(Kind.conditions, since: before) > 1
                }
                // Turns enough for a read sent beside the one out to have reached the recorder, or to wait for the
                // wire there.
                try await afterTheQueuesTurn()
                XCTAssertEqual(model.recorder.session.clients.waiting(at: Bench.host), 0,
                               "a read beside the last recorder's waits for the wire")
                expectEqual(await recorder.asked(Kind.conditions, since: before), 1,
                            "the newcomer's conditions were asked for while the list after the add was out")
                XCTAssertTrue(model.connecting, "the newcomer's connect did not wait for the list after the add")
                // The last recorder answers with none, to be told from the newcomer's list.
                await recorder.answer(Kind.conditions, with: .result("<xsrs></xsrs>"))
            } else {
                await connecting.value
            }
            XCTAssertEqual(model.info?.udn, NamedRecorder.udn(2), model.problem(for: .recorder) ?? "no reason given")
            await recorder.letGo()
            _ = await asking.value
            await connecting.value

            XCTAssertTrue(model.recorderRulesLoaded, "the newcomer's conditions were not read by its connect, \(how)")
            XCTAssertFalse(model.recorderRules.isEmpty, "the last recorder's list was put over the newcomer's, \(how)")
            XCTAssertNil(model.recorderRulesFailure, how)
        }
    }
}

/// The kinds of request the funnel's tests ask for, as the tests of the guide's refresh have them too.
private typealias Kind = FunnelGateBench.Kind

/// A recording to protect and to play, another to delete, a condition to remove and one to add: none being
/// recorded, none protected, all of the demo's.
private struct Subjects {
    let title: RecordedTitle, spare: RecordedTitle, rule: RecorderRule
    let request = RecorderRuleRequest(keywords: ["みほん"], qualityCode: 220)
}

/// The three lists the model holds of what the recorder said, to be looked at again after something failed.
private struct Lists: Equatable {
    let reservations: [Reservation], titles: [RecordedTitle], rules: [RecorderRule]

    @MainActor
    init(_ model: AppModel) {
        reservations = model.reservations
        titles = model.titles
        rules = model.recorderRules
    }
}

/// One of the recorder's operations, as a screen asks for it.
@MainActor
private struct Funnelled {
    let name: String
    /// What the recorder is asked: a SOAP action, or a file by its name.
    let kind: String
    /// What the strip says while it is out.
    let line: String
    /// What it asks the recorder before its own request, where it asks something first: nil for the others.
    var asksFirst: String?
    /// Asks for it. What it returned, for the ones that say; nil for the others.
    let ask: @MainActor (AppModel, Subjects) async -> Bool?
    /// What the model holds once it has gone through.
    var holds: @MainActor (AppModel, Subjects) -> Bool = { _, _ in true }

    static let reservations = Funnelled(name: "the reservations", kind: Kind.reservations,
                                        line: RecorderDriver.readingLine,
                                        ask: { model, _ in await model.loadReservations(); return nil })
    static let recordings = Funnelled(name: "the recordings", kind: Kind.recordings, line: RecorderDriver.titlesLine,
                                      ask: { model, _ in await model.recorderHost.loadTitles(force: true); return nil })
    static let conditions = Funnelled(name: "the conditions", kind: Kind.conditions,
                                      line: RecorderDriver.conditionsLine,
                                      ask: { model, _ in await model.loadRecorderRules(); return nil })
    static let protect = Funnelled(
        name: "the protect", kind: Kind.changeRecording, line: RecorderDriver.protectingLine,
        ask: { model, subjects in await protectARecording(model, subjects.title, true) },
        holds: { model, subjects in model.titles.first { $0.id == subjects.title.id }?.protected == true })
    static let unprotect = Funnelled(
        name: "the unprotect", kind: Kind.changeRecording, line: RecorderDriver.unprotectingLine,
        ask: { model, subjects in await protectARecording(model, subjects.title, false) },
        holds: { model, subjects in model.titles.first { $0.id == subjects.title.id }?.protected == false })
    static let delete = Funnelled(
        name: "the delete", kind: Kind.deleteRecording, line: RecorderDriver.deletingTitleLine,
        asksFirst: Kind.details,
        ask: { model, subjects in await deleteARecording(model, subjects.spare) },
        holds: { model, subjects in !model.titles.contains { $0.id == subjects.spare.id } })
    static let play = Funnelled(name: "the play", kind: Kind.playback, line: RecorderDriver.playingLine,
                                ask: { model, subjects in
                                    await playARecording(model, subjects.title, "play"); return nil })
    static let pause = Funnelled(name: "the pause", kind: Kind.playback, line: RecorderDriver.playingLine,
                                 ask: { model, subjects in
                                     await playARecording(model, subjects.title, "pause"); return nil })
    static let stop = Funnelled(name: "the stop", kind: Kind.playback, line: RecorderDriver.stoppingLine,
                                ask: { model, subjects in
                                    await playARecording(model, subjects.title, "stop"); return nil })
    static let power = Funnelled(name: "the power", kind: Kind.power, line: RecorderDriver.turningOnLine,
                                 ask: { model, _ in await turnTheRecorderOn(model); return nil })
    static let add = Funnelled(
        name: "the condition added", kind: Kind.addCondition, line: RecorderDriver.registeringLine,
        ask: { model, subjects in await addACondition(model, subjects.request) },
        holds: { model, subjects in model.recorderRules.contains { $0.keywords == subjects.request.keywords } })
    static let remove = Funnelled(
        name: "the condition removed", kind: Kind.removeCondition, line: RecorderDriver.removingConditionLine,
        asksFirst: Kind.conditions,
        ask: { model, subjects in await removeACondition(model, subjects.rule) },
        holds: { model, subjects in !model.recorderRules.contains { $0.id == subjects.rule.id } })
    static let guide = Funnelled(name: "the guide", kind: Kind.guide[0], line: RecorderDriver.guideLine(for: "td"),
                                 ask: { model, _ in await refreshTheGuideByHand(model) })

    /// Every one, in an order in which each can follow the one before it on one recorder.
    static let all = [reservations, recordings, conditions, protect, unprotect, delete, play, pause, stop, power,
                      add, remove, guide]
}
