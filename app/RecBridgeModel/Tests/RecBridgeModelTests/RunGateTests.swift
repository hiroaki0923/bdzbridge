import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The recorder's work over many recordings, each run asked for as a screen asks for it -- the bulk delete, the
/// bulk protect and the scan for duplicates -- where what is tried is the model's part: one way through each, and
/// through the job bar's 中止 and ✕, from the screen to what the screens read of it (the job, the strip, the list,
/// the free space, the cache);
/// when a run is started and when it is held off; the background task a step is held under as the reader leaves
/// the app; and what becomes of a run, its job and what it read when another recorder answers in place of its
/// own or that recorder is let go of.
///
/// They were written as gates, as `FunnelGateTests` was and for the same kind of move: each pinned what the app
/// did, so that a run's steps could move out of the model and into RecorderKit with the test's body unchanged
/// (`RecorderDriver.beginRun`, `mayGoOn`, `delete(_:in:)`, `protect(_:_:in:)`, `text(of:in:)`, `end`), and each
/// change made on purpose afterwards rewrote the tests it changed. The rules of a run itself are held in the
/// package: the loop of a bulk run and of the scan -- what it asks for each recording and in which order, what
/// stops it and what it keeps, 中止 and the wait while the app is away -- in `BulkRunsTests`, and what a run asks
/// of the recorder for one recording, whether it may go on, what its job says and when the free space is read,
/// in `RecorderRunDriverTests`. A few tests here hold some of those rules again, through the whole app: a bulk
/// protect to its end, a run that heard a check out, a run on a client that has not heard which recorder
/// answers, and one that cannot begin. A test asks only what a screen asks and reads only what a screen reads,
/// with the bench's own words for the rest (`Said`, `Ask`, `makeSure`).
///
/// The last section is not about a run but about what the screens go by for their buttons while one is under
/// way or the recorder works (`AppModel.canStartARun`, `RecorderHost.canAlterARecording`, `scannedForDuplicates`): the
/// views that read those are reached by no test.
///
/// The recorder is the bench's (`NamedRecorder`), told what to answer a request at a time.
@MainActor
final class RunGateTests: XCTestCase {
    // MARK: - what the tests start from

    /// At home with the first recorder (`connectedHome`), nothing in the cache, and its recordings read as their
    /// screen reads them. `idle` are the recordings a run can write to, neither being recorded nor protected, in
    /// the list's order. `withACopy` puts one broadcast on the recorder's disk twice before the list is read
    /// (`NamedRecorder.haveACopy`), for a scan to find.
    private func settled(withACopy: Bool = false) async throws
        -> (bench: Bench, recorder: NamedRecorder, model: AppModel, idle: [RecordedTitle]) {
        let (bench, recorder, model) = try await connectedHome(guide: false)
        if withACopy { await recorder.haveACopy() }
        await model.loadTitles()
        let idle = model.titles.filter { !$0.recording && !$0.protected }
        let six = try XCTUnwrap(idle.count >= 6 ? idle : nil, "the demo was meant to hold six recordings to write to")
        return (bench, recorder, model, six)
    }

    /// Waits for the run under way to be over, however it ended. One that was never started is over already, and
    /// what the test looks at next says so.
    private func untilTheRunEnds(_ model: AppModel, _ what: String = "the run never ended") async throws {
        try await until(what) { !model.jobRunning }
    }

    /// A bulk delete or protect as its screen starts one, and waited for until it is over.
    private func run(_ model: AppModel, _ kind: BulkJob.Kind, _ ids: [String]) async throws {
        model.startBulk(kind, ids: ids)
        try await untilTheRunEnds(model)
    }

    /// A scan for duplicates as its screen starts one, and waited for until it is over.
    private func scan(_ model: AppModel) async throws {
        model.startDuplicateScan()
        try await untilTheRunEnds(model, "the scan never ended")
    }

    /// The two recordings a scan of the recorder with a copy asks about, in the order it asks: one a run can
    /// delete, and the demo's protected one.
    private func copies(_ model: AppModel) throws -> (first: String, second: String) {
        let found = Duplicates.candidates(model.titles).flatMap { $0 }
        guard found.count == 2, !found[0].protected, found[1].protected else {
            XCTFail("the recorder was meant to hold one broadcast twice, the second copy protected")
            throw StillWaiting()
        }
        return (found[0].id, found[1].id)
    }

    /// A recording a run passed over, and why, as its job lists it.
    private func skip(_ title: RecordedTitle, _ reason: String) -> BulkJob.Skip {
        BulkJob.Skip(id: title.id, reason: reason)
    }

    // MARK: - a bulk delete and a bulk protect to their ends

    /// One way through a bulk delete, as its screen starts one: it puts no line on the strip, its job stands with
    /// every recording it was asked for, the recording it deleted leaves the list the screens show and the one it
    /// passed over stays there, and the room the delete made is shown once the run has ended. What a run asks of
    /// the recorder for each recording, and what it does with each answer, are the package's (`BulkRunsTests`,
    /// `RecorderRunDriverTests`).
    func testABulkDeleteFromItsScreenTakesWhatItDeletedOutOfTheListShownAndShowsTheRoomItMade() async throws {
        let (_, recorder, model, idle) = try await settled()
        let guarded = try XCTUnwrap(model.titles.first { $0.protected }, "the demo was meant to protect a recording")
        let room = try XCTUnwrap(model.storage?.free, "the recorder never said how much room it has")
        let deleted = idle[0]

        await recorder.holdTheNext(Ask.details)
        let before = await recorder.asked
        model.startBulk(.delete, ids: [guarded.id, deleted.id])
        try await until("the run never asked about a recording") { await recorder.asked(Ask.details, since: before) == 1 }
        XCTAssertNil(model.busy, "a run put a line on the strip")
        XCTAssertEqual(model.job?.total, 2)
        await recorder.letGo()
        try await untilTheRunEnds(model)

        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 1)
        XCTAssertEqual(model.job?.changed, [deleted.id])
        XCTAssertEqual(model.job?.skipped, [skip(guarded, Said.protectedCannotBeDeleted)])
        XCTAssertFalse(model.titles.contains { $0.id == deleted.id }, "the recording deleted is still listed")
        XCTAssertTrue(model.titles.contains { $0.id == guarded.id }, "a recording passed over left the list")
        XCTAssertGreaterThan(model.storage?.free ?? 0, room, "the room the deleted recording took is not shown")
        XCTAssertNil(model.busy)
    }

    /// A bulk protect, and one that takes the protection off, change each recording with one request and nothing
    /// asked first, and put the flag on the row of that number in the list. A recording already the way it is to
    /// be is listed as passed over with nothing sent, and one the recorder refuses in the recorder's words. The
    /// free space is not read after either: nothing was deleted.
    func testABulkProtectChangesEachRecordingByItsNumberAndReadsNoFreeSpace() async throws {
        let (_, recorder, model, idle) = try await settled()
        let guarded = try XCTUnwrap(model.titles.first { $0.protected }, "the demo was meant to protect a recording")
        let (first, second, open) = (idle[0], idle[1], idle[2])
        func protected() -> Set<String> { Set(model.titles.filter(\.protected).map(\.id)) }

        var count = await recorder.heard.count
        try await run(model, .protecting(true), [guarded.id, first.id, second.id])
        expectEqual(await recorder.heard(since: count), [Ask.changeRecording, Ask.changeRecording])
        XCTAssertEqual(model.job?.changed, [first.id, second.id])
        XCTAssertEqual(model.job?.skipped, [skip(guarded, "すでに保護されています")])
        XCTAssertEqual(model.job?.done, 3)
        XCTAssertEqual(model.job?.outcome, "2 件を保護しました（1 件はスキップ）")
        XCTAssertEqual(protected(), [guarded.id, first.id, second.id], "the flag is not on the rows protected")

        // Taken off again, the second of them refused.
        await recorder.answer(Ask.changeRecording, with: .fault(402), after: 1)
        count = await recorder.heard.count
        try await run(model, .protecting(false), [first.id, second.id, open.id])
        expectEqual(await recorder.heard(since: count), [Ask.changeRecording, Ask.changeRecording])
        XCTAssertEqual(model.job?.changed, [first.id])
        XCTAssertEqual(model.job?.skipped, [skip(second, Said.fault(402, Ask.changeRecording)),
                                            skip(open, "保護されていません")])
        XCTAssertEqual(model.job?.outcome, "1 件を保護解除しました（2 件はスキップ）")
        XCTAssertEqual(protected(), [guarded.id, second.id], "the flag came off a row the recorder kept protected")
    }

    // MARK: - a job from the turn it is asked for

    /// A job stands from the turn it is asked for, before its task has had a turn of its own: the screens say a
    /// run is under way, the recorder in play cannot be changed -- for another address or for the demo -- and a
    /// connect asked for in that very turn asks nothing, since a second client would be a second conversation
    /// with the recorder beside the run's, and is made once the run has ended. Pulling the recordings down while
    /// it runs reads nothing either: the run is walking that list. A run of no recordings is not started at all.
    func testAJobStandsInTheTurnItIsAskedForAndKeepsTheRecorderToItself() async throws {
        let (_, recorder, model, idle) = try await settled()
        addTeardownBlock { await recorder.letGo() }
        model.startBulk(.delete, ids: [])
        XCTAssertNil(model.job, "a run of no recordings was started")
        XCTAssertFalse(model.jobRunning)

        await recorder.hold(only: Ask.details)
        let before = await recorder.asked
        model.startBulk(.delete, ids: [idle[0].id])
        XCTAssertTrue(model.jobRunning, "the job does not stand in the turn it was asked for")
        XCTAssertEqual(model.job?.total, 1)
        XCTAssertFalse(model.canChangeRecorder, "another recorder could be chosen in the turn a job was asked for")
        try await within(10, "a connect asked for in the job's turn never came back") { await model.connect() }
        expectEqual(await recorder.asked(Ask.description, since: before), 0,
                    "a connect asked for in the turn a job was started asked the recorder who it is")
        // Only once that is so: where it is not, either of these would go through and take the recorder away
        // from under everything below.
        if !model.canChangeRecorder {
            await model.adopt(host: Bench.otherHost)
            XCTAssertEqual(model.host, Bench.host, "another address was taken with a job running")
            await model.enterDemo()
            XCTAssertFalse(model.demo, "the demo was entered with a job running")
        }

        // Pulled down beside the run, the recordings are not read: one that went on would put its line up and
        // wait there behind the run's request.
        let back = Back()
        let pulling = Task {
            await model.refreshTitles()
            back.came = true
        }
        try await until("the pull-down neither came back nor went on to read") { back.came || model.busy != nil }
        XCTAssertNil(model.busy, "the recordings were being read again beside a job")
        await recorder.letGo()
        try await within(10, "the pull-down never came back") { await pulling.value }
        try await untilTheRunEnds(model)
        // The connect asked for beside the job is made once it has ended, and only then.
        try await until("the connect asked for beside the job was never made once it had ended") {
            await recorder.asked(Ask.description, since: before) == 1 && !isConnecting(model) && model.busy == nil
        }
        expectEqual(await recorder.asked(Ask.recordings, since: before), 0, "the recordings were read beside a job")
        XCTAssertEqual(model.job?.changed, [idle[0].id])
    }

    /// A run is started only with the recorder at rest, however it is asked for: a confirm or a menu left open
    /// after its button has gone grey reaches the entries all the same. Pressed while a connect is under way --
    /// the connect's ask of who answers out -- or while a single protect is out, a bulk delete, a bulk protect
    /// or a scan starts nothing and says nothing: no job, nothing asked of the recorder for it. Once the protect
    /// is back, the same press starts its job.
    func testARunIsStartedOnlyWithTheRecorderAtRestHoweverItIsAskedFor() async throws {
        let (_, recorder, model, idle) = try await settled(withACopy: true)
        addTeardownBlock { await recorder.letGo() }

        // A connect under way, its ask of who answers held: 接続中 is up.
        await recorder.hold(only: Ask.description)
        var before = await recorder.asked
        let connecting = Task { await model.connect() }
        try await until("the connect never asked who answers") {
            await recorder.asked(Ask.description, since: before) == 1
        }
        XCTAssertFalse(model.startBulk(.delete, ids: [idle[0].id]), "a bulk delete pressed beside a connect was taken")
        XCTAssertNil(model.job, "a bulk delete pressed beside a connect started a job, or said something")
        model.startDuplicateScan()
        XCTAssertNil(model.job, "a scan pressed beside a connect started a job, or said something")
        await recorder.letGo()
        try await within(10, "the connect never ended") { await connecting.value }
        XCTAssertTrue(model.connected, model.problem(for: .recorder) ?? "no reason given")
        XCTAssertNil(model.job)
        expectEqual(await recorder.asked(Ask.details, since: before), 0, "a run beside the connect asked the recorder")
        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 0)

        // A single protect out.
        await recorder.hold(only: Ask.changeRecording)
        before = await recorder.asked
        let protecting = Task { await model.setProtected(idle[0], true) }
        try await until("the protect never went out") { await recorder.asked(Ask.changeRecording, since: before) == 1 }
        XCTAssertNotNil(model.busy, "the protect was meant to have its line up")
        XCTAssertFalse(model.startBulk(.protecting(true), ids: [idle[1].id]),
                       "a bulk protect pressed beside a protect was taken")
        XCTAssertNil(model.job, "a bulk protect pressed beside a protect started a job, or said something")
        model.startDuplicateScan()
        XCTAssertNil(model.job, "a scan pressed beside a protect started a job, or said something")
        await recorder.letGo()
        _ = try await within(10, "the protect never came back") { await protecting.value }
        expectEqual(await recorder.asked(Ask.changeRecording, since: before), 1,
                    "a run beside the protect sent a protect of its own")
        expectEqual(await recorder.asked(Ask.details, since: before), 0, "a scan beside the protect read a text")

        // At rest again, the same press starts its job.
        try await until("the protect's line never came down") { model.busy == nil }
        XCTAssertTrue(model.startBulk(.protecting(true), ids: [idle[1].id]),
                      "a bulk protect pressed with the recorder at rest was turned away")
        XCTAssertTrue(model.jobRunning, "a bulk protect pressed with the recorder at rest was not started")
        try await untilTheRunEnds(model)
        XCTAssertEqual(model.job?.changed, [idle[1].id])
    }

    /// The same while a connect is under way with no line of its own up: between the reads that follow its
    /// attach, as it waits for the cache before it decides whether the guide is behind -- the cache kept busy by
    /// a write of the app's that waits behind another connection's. Only the connect holds a run off there.
    func testARunIsNotStartedBetweenTheLinesOfAConnect() async throws {
        let bench = try aBench()
        // Long enough for the test to look while the write waits, and no longer than it takes to let it go.
        bench.storeBusyTimeoutMilliseconds = 30_000
        let recorder = NamedRecorder(1)
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await untilConnected(model)
        await model.loadTitles()
        let title = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })
        let store = try XCTUnwrap(model.store, "the model was meant to have opened its cache")
        addTeardownBlock { await recorder.letGo() }

        await recorder.hold(only: Ask.reservations)
        let before = await recorder.asked
        let connecting = Task { await model.connect() }
        try await until("the connect never read the reservations") {
            await recorder.asked(Ask.reservations, since: before) == 1
        }
        let writer = Writer(to: bench.guidePath)
        let waiting = Task { try? await store.setTitleSummary("0x0", "") }
        await recorder.letGo()
        try await until("the connect never came to the cache with no line up") {
            model.busy == nil && model.connecting
        }
        XCTAssertFalse(model.startBulk(.delete, ids: [title.id]),
                       "a bulk delete pressed between the lines of a connect was taken")
        XCTAssertNil(model.job, "a bulk delete pressed between the lines of a connect started a job, or said something")
        model.startDuplicateScan()
        XCTAssertNil(model.job, "a scan pressed between the lines of a connect started a job, or said something")
        writer.letGo()
        _ = try await within(10, "the write held behind the other connection never ended") { await waiting.value }
        try await within(20, "the connect never ended") { await connecting.value }
        XCTAssertNil(model.job)
        expectEqual(await recorder.asked(Ask.details, since: before), 0, "a run beside the connect asked the recorder")
    }

    // MARK: - the free space after a run

    /// The free space after a bulk delete is a request like a recording's: it is read under a background task,
    /// as a step of the run is, so that one that is out as the reader leaves the app is finished and not frozen
    /// half way; the job is still running while it is out, and the task is given back once it has answered.
    func testTheFreeSpaceAfterABulkDeleteIsReadUnderABackgroundTaskAsAStepIs() async throws {
        let (_, recorder, model, idle) = try await settled()
        await recorder.hold(only: Ask.freeSpace)
        let before = await recorder.asked
        model.startBulk(.delete, ids: [idle[0].id])
        try await until("the free space was never asked for") {
            await recorder.asked(Ask.freeSpace, since: before) == 1
        }
        XCTAssertTrue(model.jobRunning, "the job ended before its free space had been read")
        XCTAssertTrue(model.holdsAStep, "the free space after a run is read under no background task")
        await recorder.letGo()
        try await untilTheRunEnds(model)
        XCTAssertFalse(model.holdsAStep, "the background task was kept once the run had ended")
        XCTAssertEqual(model.job?.outcome, "1 件を削除しました")
    }

    // MARK: - the check before a recording

    /// A run that has heard a check out asks who answers for itself after one that heard the recorder busy with
    /// somebody else, as a run pressed a moment later does: it is not handed the answer of the check it waited
    /// for a second time. A check is out, its ask of who answers held at the recorder, as a bulk delete of one
    /// recording is started, so that the run is waiting for that check as it ends; and the check then hears the
    /// recorder busy, through both tries after the first.
    ///
    /// With the recorder free by the time the run asks, the run hears it say which it is and goes on: its
    /// recording is deleted, the job says so with no reason under it, and the line of what went wrong is as it
    /// was. With the recorder busy still, the run hears so through tries of its own and stops, nothing of its
    /// recording sent: the job says that it was stopped and, under that, what was heard, which is on the line.
    func testARunThatHeardACheckOutAsksAgainWhoAnswersAfterOneThatHeardTheRecorderBusy() async throws {
        for freeAgain in [true, false] {
            let what = "the recorder \(freeAgain ? "free again" : "busy still")"
            let (_, recorder, model, idle) = try await settled()
            leaveALine(on: model)
            await recorder.hold(only: Ask.description)
            addTeardownBlock { await recorder.letGo() }
            let before = await recorder.asked
            let check = Task { await makeSure(model) }
            try await until("the recorder was never made sure of") {
                await recorder.asked(Ask.description, since: before) == 1
            }
            model.startBulk(.delete, ids: [idle[0].id])
            // The run's first turn takes it to its wait for the check that is out, with no other wait before it.
            await aThousandTurns()
            XCTAssertTrue(model.jobRunning && isMakingSure(model), "the run was meant to be waiting for the check")
            if freeAgain {
                await recorder.answer(Ask.description, with: .status(503), times: 3)
            } else {
                await recorder.busyAtTheDoor()
            }
            await recorder.letGo()
            expectTrue(await check.value, "a recorder that answered busy was taken for gone: \(what)")
            try await untilTheRunEnds(model)

            expectEqual(await recorder.asked(Ask.description, since: before), freeAgain ? 4 : 6,
                        "the run was meant to ask who answers itself, after the check's three asks: \(what)")
            expectEqual(await recorder.asked(Ask.deleteRecording, since: before), freeAgain ? 1 : 0, what)
            XCTAssertEqual(model.job?.outcome, freeAgain ? "1 件を削除しました" : "0 件を削除したところで中止しました", what)
            XCTAssertEqual(model.job?.stopped, freeAgain ? nil : .said(Said.busy(Ask.description)), what)
            XCTAssertEqual(model.problem(for: .recorder), freeAgain ? lineLeft : Said.busy(Ask.description), what)
            XCTAssertTrue(model.connected, "a recorder that answered busy was let go of: \(what)")
        }
    }

    /// A reconnect the recorder answered busy with somebody else leaves the app connected from the attach
    /// before, beside a client of its own that has not heard which recorder answers it. A single delete is
    /// turned away at its door then, and so is a run: a bulk delete or a bulk protect asked for then is a job
    /// that has ended in the turn it was asked for, nothing asked of the recorder and the line of what went
    /// wrong left as it was, which says that it was stopped and, under that, that the app is not connected.
    ///
    /// A scan for duplicates begins all the same -- one that has every text needs no recorder -- and with a text
    /// to read it stops before that text, nothing asked, with the same sentence: what a scan reads is kept for
    /// good under the recorder's own numbers, so it is read only from a recorder that has said which it is.
    ///
    /// While a connect is under way, its client not having heard yet, a run asked for is held off before it
    /// gets that far: no job is set up, and nothing is asked.
    func testNoRunIsStartedOnAClientThatHasNotHeardWhichRecorderAnswers() async throws {
        let (bench, recorder, model, idle) = try await settled(withACopy: true)
        addTeardownBlock { await recorder.letGo() }
        let kinds: [(kind: BulkJob.Kind, outcome: String)] = [
            (.delete, "0 件を削除したところで中止しました"), (.protecting(true), "0 件を保護したところで中止しました"),
        ]

        // After a reconnect answered busy.
        await recorder.busyAtTheDoor()
        let made = bench.clientsMade
        await model.connect()
        XCTAssertEqual(bench.clientsMade, made + 1, "the reconnect was meant to make a client of its own")
        XCTAssertTrue(model.connected, "the attach before was meant to stand")
        await recorder.comeFree()
        let count = await recorder.heard.count
        for row in kinds {
            leaveALine(on: model)
            model.startBulk(row.kind, ids: [idle[0].id])
            XCTAssertFalse(model.jobRunning, "a run was started on a client that never heard which recorder answers")
            XCTAssertEqual(model.job?.outcome, row.outcome)
            XCTAssertEqual(model.job?.stopped, .said(Said.notConnected))
            XCTAssertEqual(model.problem(for: .recorder), lineLeft, "a run turned away at its door wrote on the line")
            try await untilTheRunEnds(model)
        }
        leaveALine(on: model)
        try await scan(model)
        XCTAssertEqual(model.job?.done, 0)
        XCTAssertEqual(model.job?.outcome, "0 件まで調べて中止しました")
        XCTAssertEqual(model.job?.stopped, .said(Said.notConnected))
        XCTAssertTrue(model.summaries.isEmpty, "a text was kept that a client which never heard who answers read")
        XCTAssertEqual(model.problem(for: .recorder), lineLeft, "a scan turned away before a text wrote on the line")
        expectEqual(await recorder.heard(since: count), [],
                    "something was asked on a client that never heard which recorder answers")
        await reconnect(model)

        // During a connect, with its ask of who answers held: the press is held off, and nothing is said.
        model.clearJob()
        await recorder.hold(only: Ask.description)
        let before = await recorder.asked
        let connecting = Task { await model.connect() }
        try await until("the connect never asked who answers") {
            await recorder.asked(Ask.description, since: before) == 1
        }
        model.startBulk(.delete, ids: [idle[1].id])
        XCTAssertFalse(model.jobRunning, "a run was started beside a connect under way")
        XCTAssertNil(model.job, "a run pressed beside a connect under way was set up as a job")
        await recorder.letGo()
        try await within(10, "the connect never ended") { await connecting.value }
        try await untilTheRunEnds(model)
        expectEqual(await recorder.asked(Ask.details, since: before), 0,
                    "a recording was asked about beside a connect under way")
        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 0,
                    "a recording was sent to be deleted beside a connect under way")
        XCTAssertTrue(model.connected)
    }

    // MARK: - why a run stopped

    /// A run that cannot begin is a job all the same, one that has ended in the turn it was asked for: nothing is
    /// asked of the recorder, the line of what went wrong is left as it was, and the job says that it was stopped
    /// with nothing done and, under that, that the app is not connected; it can be taken off the screen at once.
    /// So it is for a bulk delete and a bulk protect with the recorder known to be away, and with no recorder in
    /// hand at all.
    ///
    /// A scan is not turned away for a recorder known to be away, since one that has every text needs none. It
    /// begins, and with a text to read it stops before that text, nothing asked, with the same two sentences.
    func testARunThatCannotBeginIsAJobThatHasEndedAndSaysWhy() async throws {
        let (_, recorder, model, idle) = try await settled(withACopy: true)
        let two = [idle[0].id, idle[1].id]
        let kinds: [(kind: BulkJob.Kind, outcome: String)] = [
            (.delete, "0 件を削除したところで中止しました"), (.protecting(true), "0 件を保護したところで中止しました"),
            (.protecting(false), "0 件を保護解除したところで中止しました"),
        ]
        /// Asks for a run of each kind, which is to have ended by the time it has been asked for.
        func askForEach(_ what: String) {
            for row in kinds {
                leaveALine(on: model)
                model.startBulk(row.kind, ids: two)
                XCTAssertNotNil(model.job, "\(what): nothing says that the run did not begin")
                XCTAssertFalse(model.jobRunning, "\(what): the job did not end in the turn it was asked for")
                XCTAssertEqual(model.job?.kind, row.kind, what)
                XCTAssertEqual(model.job?.total, 2, what)
                XCTAssertEqual(model.job?.done, 0, what)
                XCTAssertEqual(model.job?.outcome, row.outcome, what)
                XCTAssertEqual(model.job?.stopped, .said(Said.notConnected), what)
                XCTAssertEqual(model.problem(for: .recorder), lineLeft, "\(what): a run turned away wrote on the line")
                model.clearJob()
                XCTAssertNil(model.job, "\(what): a job that never ran could not be taken off the screen")
            }
        }

        await recorder.goQuiet(for: 1)
        expectFalse(await makeSure(model))
        XCTAssertTrue(model.gaveUp, "the recorder was meant to be known to be away")
        let count = await recorder.heard.count
        askForEach("known to be away")

        model.startDuplicateScan()
        XCTAssertTrue(model.jobRunning, "a scan was turned away at a door for a recorder known to be away")
        try await untilTheRunEnds(model, "the scan never ended")
        XCTAssertEqual(model.job?.done, 0)
        XCTAssertEqual(model.job?.outcome, "0 件まで調べて中止しました")
        XCTAssertEqual(model.job?.stopped, .said(Said.notConnected))
        XCTAssertTrue(model.summaries.isEmpty)

        await model.adopt(host: "")
        askForEach("with no recorder")
        expectEqual(await recorder.heard(since: count), [], "a recorder the app could not ask was asked")
    }

    // MARK: - 中止, and leaving the app

    /// One way through 中止 and the job bar's ✕, as the bar asks for them: 中止 tapped while a recording's request
    /// is out stops the run once that recording is done, the next not sent and left in the list, and the job says
    /// that it was stopped. Until the run has stopped its job cannot be taken off the screen, and afterwards it
    /// can. What a run stopped so asks and counts is the package's (`BulkRunsTests`).
    func testStoppingARunFromItsBarStopsItAndItsJobIsTakenAwayOnlyOnceItHasStopped() async throws {
        let (_, recorder, model, idle) = try await settled()
        await recorder.hold(only: Ask.deleteRecording)
        let before = await recorder.asked
        model.startBulk(.delete, ids: [idle[0].id, idle[1].id])
        try await until("the run never came to its first delete") {
            await recorder.asked(Ask.deleteRecording, since: before) == 1
        }

        model.cancelBulk()
        model.clearJob()
        XCTAssertNotNil(model.job, "a job still running was taken off the screen")
        XCTAssertTrue(model.jobRunning)
        await recorder.letGo()
        try await untilTheRunEnds(model)

        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 1, "a recording after 中止 was sent")
        XCTAssertTrue(model.titles.contains { $0.id == idle[1].id }, "the recording 中止 kept from the run left the list")
        XCTAssertEqual(model.job?.cancelled, true)
        XCTAssertEqual(model.job?.outcome, "1 件を削除したところで中止しました")
        model.clearJob()
        XCTAssertNil(model.job, "a job that has stopped could not be taken off the screen")
    }

    /// A run takes no new step while the app is away: iOS suspends it soon after, and a request frozen with it
    /// comes back as a failure. The step that is out as the reader leaves is finished, under a background task
    /// of its own, and counted; the run then waits between two recordings, under no background task, and goes on
    /// when the app is back. One way through, a bulk delete, from the app's leaving and return to the background
    /// task the model holds; the scan's wait is the package's (`BulkRunsTests`).
    func testARunFinishesTheStepThatIsOutAsTheAppLeavesAndWaitsForItsReturnBeforeTheNext() async throws {
        /// Leaves while the first question of a run is out, held, and comes back once the run is waiting.
        func leaveAndComeBack(_ model: AppModel, _ recorder: NamedRecorder, _ what: String,
                              since before: [String: Int]) async throws {
            try await until("\(what) never asked its first question") {
                await recorder.asked(Ask.details, since: before) == 1
            }
            XCTAssertTrue(model.holdsAStep, "\(what): the step that is out is under no background task")
            model.wentToBackground()
            await recorder.letGo()
            try await until("\(what) never counted the recording that was out") { (model.job?.done ?? 0) > 0 }
            XCTAssertTrue(model.jobWaitsForTheApp, "\(what) did not wait for the app to come back")
            XCTAssertEqual(model.job?.done, 1, "\(what) counted more than the recording that was out")
            XCTAssertFalse(model.holdsAStep, "\(what) kept a background task while it waited")
            expectEqual(await recorder.asked(Ask.details, since: before), 1,
                        "\(what) went on to its next recording while the app was away")
            await model.returnedToForeground()
            try await untilTheRunEnds(model, "\(what) never ended once the app was back")
            expectEqual(await recorder.asked(Ask.details, since: before), 2,
                        "\(what) did not go on to its next recording once the app was back")
        }

        let (_, recorder, model, idle) = try await settled()
        await recorder.hold(only: Ask.details)
        let before = await recorder.asked
        model.startBulk(.delete, ids: [idle[0].id, idle[1].id])
        try await leaveAndComeBack(model, recorder, "the bulk delete", since: before)
        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 2)
        XCTAssertEqual(model.job?.outcome, "2 件を削除しました")
    }

    // MARK: - the list under a single write

    /// A recording protected, and another deleted, from their own sheets while the list is being read again: each is
    /// sent once that read has handed its list over (`RecorderDriver.afterTheListRead`), and the list it brought,
    /// read before either was answered, takes neither back -- the flag stays on, and the recording stays gone. On
    /// Android's emulator the list came in after a write behind it until writes waited for it.
    func testASingleWriteWaitsForTheListReadOutAndIsNotUndoneByIt() async throws {
        let (_, recorder, model, idle) = try await settled()
        addTeardownBlock { await recorder.letGo() }
        let (protecting, deleting) = (idle[0], idle[1])
        XCTAssertFalse(protecting.protected, "the recording was meant to be unprotected")
        let before = await recorder.asked
        await recorder.holdTheNext(Ask.recordings)
        let reading = Task { await model.recorderHost.loadTitles(force: true) }
        try await until("the recordings were never asked for again") {
            await recorder.asked(Ask.recordings, since: before) == 1
        }
        let protect = Task { await protectARecording(model, protecting, true) }
        let delete = Task { await deleteARecording(model, deleting) }
        await recorder.letGo()
        try await within(10, "the recordings were never read again") { await reading.value }
        let (protected, deleted) = (await protect.value, await delete.value)
        expectTrue(protected, model.problem(for: .recorder) ?? "the protect did not go through")
        expectTrue(deleted, model.problem(for: .recorder) ?? "the delete did not go through")
        XCTAssertEqual(model.titles.first { $0.id == protecting.id }?.protected, true,
                       "the list read before the protect took its flag off")
        XCTAssertFalse(model.titles.contains { $0.id == deleting.id }, "the list read before the delete put it back")
    }

    // MARK: - the scan for duplicates

    /// One way through a scan, as its screen starts one: it puts no line on the strip, its job stands with the
    /// candidates it is to look at, what the recorder said of each is in the model's memory as it is in the
    /// model's cache, and the set the copies make is found. What a scan asks and keeps of each candidate, and
    /// what stops it, are the package's (`BulkRunsTests`).
    func testAScanFromItsScreenKeepsWhatItReadInTheModelsCacheAndFindsTheSet() async throws {
        let (bench, recorder, model, _) = try await settled(withACopy: true)
        let (first, second) = try copies(model)
        await recorder.holdTheNext(Ask.details)
        let before = await recorder.asked
        model.startDuplicateScan()
        try await until("the scan never asked what its first candidate is about") {
            await recorder.asked(Ask.details, since: before) == 1
        }
        XCTAssertNil(model.busy, "a scan put a line on the strip")
        XCTAssertEqual(model.job?.total, 2)
        await recorder.letGo()
        try await untilTheRunEnds(model, "the scan never ended")

        XCTAssertEqual(Set(model.summaries.keys), [first, second])
        XCTAssertFalse(model.summaries.values.contains(""), "the demo was meant to say what each is about")
        expectEqual(try await GuideStore(path: bench.guidePath).titleSummaries([first, second]), model.summaries,
                    "what the recorder said is not in the cache as it is in memory")
        XCTAssertEqual(model.duplicates.count, 1, "the two copies were not found as one set")
        XCTAssertNil(model.busy)
    }

    /// Another recorder heard by the check before an operation while a scan is in front, a text out: the scan is
    /// stopped, as 中止 stops one, since it asks by the numbers it began with and those are the last recorder's.
    /// No further text is asked of the newcomer; what the scan read and what it came to go with the recorder it
    /// was about, the texts in memory and the job on the screen.
    ///
    /// The text that was out is in memory before the check hears who answers: the check's ask is held as well,
    /// and the text let go alone and waited for.
    func testAnotherRecorderHeardWhileAScanIsInFrontEndsItAndKeepsNothingOfIt() async throws {
        let (bench, recorder, model, _) = try await settled(withACopy: true)
        await recorder.hold(only: Ask.details)
        let before = await recorder.asked
        model.startDuplicateScan()
        try await until("the scan never asked what its first candidate is about") {
            await recorder.asked(Ask.details, since: before) == 1
        }
        await recorder.holdTheNext(Ask.description)
        bench.network = "away"
        let check = Task { await lookAtTheNetwork(model) }
        try await until("the recorder was never made sure of") { isMakingSure(model) }
        await recorder.letGo(only: Ask.details)
        try await until("the text that was out was never kept") { !model.summaries.isEmpty }
        await recorder.become(2)
        await recorder.letGo()
        _ = await check.value
        try await until("the newcomer was never taken up", within: 20) {
            model.info?.udn == NamedRecorder.udn(2) && !isConnecting(model) && model.busy == nil && !model.jobRunning
        }

        expectEqual(await recorder.asked(Ask.details, since: before), 1,
                    "the scan went on, on the newcomer, by the last recorder's numbers")
        XCTAssertTrue(model.summaries.isEmpty, "a text read for the last recorder is kept over the newcomer")
        XCTAssertNil(model.job, "what the scan came to is shown over a recorder it was not about")
    }

    // MARK: - a run whose recorder was let go of

    /// At home with the first recorder, which can be woken and holds one broadcast twice, its recordings read,
    /// over a cache that gives up on another writer after a fifth of a second: for a test in which the cache
    /// cannot be made over to another recorder, which is to wait for that and no longer.
    private func settledOverACacheThatGivesUpSoon() async throws
        -> (bench: Bench, recorder: NamedRecorder, model: AppModel) {
        let bench = try aBench()
        bench.storeBusyTimeoutMilliseconds = 200
        bench.keep(mac: WhichRecorderTests.firstsMAC)
        let recorder = NamedRecorder(1)
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await untilConnected(model)
        await recorder.haveACopy()
        await model.loadTitles()
        return (bench, recorder, model)
    }

    /// A bulk delete in front, its first delete out, when a look at the network hears another recorder at the
    /// address: the run stops there, and nothing of it is asked of the newcomer -- not its next recording, and not
    /// the free space a bulk delete reads as it ends, which is the next thing the address is asked only when the
    /// newcomer's own connect asks who it is.
    func testARunStoppedByACheckThatHeardAnotherRecorderAsksTheNewcomerNothing() async throws {
        let (bench, recorder, model, idle) = try await settled()
        await recorder.hold(only: Ask.deleteRecording)
        let count = await recorder.heard.count
        model.startBulk(.delete, ids: [idle[0].id, idle[1].id])
        try await until("the run never came to its first delete") { await recorder.heard.count == count + 2 }
        bench.network = "away"
        let check = Task { await lookAtTheNetwork(model) }
        try await until("the recorder was never made sure of") { isMakingSure(model) }
        await recorder.become(2)
        await recorder.letGo()
        _ = await check.value
        try await until("the newcomer was never taken up", within: 20) {
            model.info?.udn == NamedRecorder.udn(2) && !isConnecting(model) && model.busy == nil && !model.jobRunning
        }

        expectEqual(Array(await recorder.heard(since: count).prefix(4)),
                    [Ask.details, Ask.deleteRecording, Ask.description, Ask.description],
                    "between the check that heard the newcomer and its own connect, the run asked it something")
        XCTAssertNil(model.job, "what the run came to is shown over a recorder it was not about")
    }

    /// A run waiting for the app to come back when a look at the network hears another recorder at the address.
    /// The return asks for a connect while the run has yet to stop -- the app holds no recorder -- which is owed,
    /// and made as the run ends, and takes the newcomer up. The connect the check set going, which waits for the
    /// run by hand, is not made on top of it: the newcomer is asked who it is once.
    func testANewcomerHeardWhileARunWaitedForTheAppIsConnectedToOnceTheAppIsBack() async throws {
        let (bench, recorder, model, idle) = try await settled()
        addTeardownBlock { await recorder.letGo() }
        model.wentToBackground()
        model.startBulk(.delete, ids: [idle[0].id])
        try await until("the run never waited for the app to come back") { model.jobWaitsForTheApp }
        await recorder.become(2)
        bench.network = "another"
        await lookAtTheNetwork(model)
        XCTAssertEqual(model.problem(for: .recorder), Said.anotherAnswered,
                       "the look at the network was meant to hear another recorder, and say so")
        XCTAssertTrue(model.jobRunning, "the run was meant to be waiting still")

        let before = await recorder.asked
        try await within(10, "the return waited for the run") { await model.returnedToForeground() }
        // The run's job goes once its end has been waited for, by the check's own connect if it is made.
        try await until("the newcomer was never taken up", within: 20) {
            model.info?.udn == NamedRecorder.udn(2) && model.job == nil && !isConnecting(model) && model.busy == nil
        }
        expectEqual(await recorder.asked(Ask.description, since: before), 1,
                    "the newcomer was connected to twice, or not at all")
        expectEqual(await recorder.asked(Ask.details, since: before), 0, "the run asked the newcomer something")
    }

    /// A run waiting for the app to come back when a look at the network wakes the recorder, finds another one
    /// answering, and cannot make the cache over to it: the app lets go of the recorder the run began with, and
    /// nobody stops the job as 中止 would. Back in front the run stops, with nothing asked at the address, and
    /// its job stays on the screen and says that it was stopped and, under that, why the app let go of the
    /// recorder, as the line says it and goes on saying it -- not that the app is not connected, which is all a
    /// door could say of a recorder no longer in hand. A bulk delete, and a scan for duplicates.
    func testARunBackFromWaitingForTheAppToARecorderLetGoOfOverItsCacheSaysWhy() async throws {
        for scanning in [false, true] {
            let what = scanning ? "the scan" : "the bulk delete"
            let (bench, recorder, model) = try await settledOverACacheThatGivesUpSoon()
            let id = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected }?.id,
                                   "the demo was meant to hold a recording to write to")
            model.wentToBackground()
            if scanning {
                model.startDuplicateScan()
            } else {
                model.startBulk(.delete, ids: [id])
            }
            try await until("\(what) never waited for the app to come back") { model.jobWaitsForTheApp }

            let writer = Writer(to: bench.guidePath)
            await recorder.become(2)
            await recorder.goQuiet(for: 1)
            bench.network = "away"
            await lookAtTheNetwork(model)
            writer.letGo()
            XCTAssertEqual(model.problem(for: .recorder), Said.cacheNotMadeOver,
                           "the cache was meant not to have been made over, before \(what) came back")
            XCTAssertFalse(model.connected, "connected over a cache that is still the first recorder's")
            XCTAssertTrue(model.jobRunning, "\(what) was meant to be waiting still")
            XCTAssertEqual(model.job?.cancelled, false, "nobody was meant to have stopped \(what)")

            // Whatever the return sets going at the address is held at its first ask.
            await recorder.hold()
            let count = await recorder.heard.count
            let back = Task { await model.returnedToForeground() }
            try await untilTheRunEnds(model, "\(what) never ended once the app was back")
            XCTAssertEqual(model.job?.stopped, .said(Said.cacheNotMadeOver), what)
            XCTAssertEqual(model.job?.outcome, scanning ? "0 件まで調べて中止しました" : "0 件を削除したところで中止しました")
            XCTAssertEqual(model.problem(for: .recorder), Said.cacheNotMadeOver, "\(what) wrote on the line")
            expectEqual(await recorder.heard(since: count).filter { $0 != Ask.description }, [],
                        "\(what) asked the address something for a recorder the app had let go of")
            await recorder.letGo()
            await back.value
        }
    }

    // MARK: - what the screens go by for their buttons

    /// A run may be started only with the recorder at rest, and one recording deleted or protected only while
    /// the recorder does not work and no run is under way: what the screens go by for the buttons that start a
    /// run and for a single recording's delete and protect.
    ///
    /// Neither while the recorder works, a line of its own on the strip -- the recordings read again, that read
    /// out. No run while a connect is under way, the ask of who answers out. And neither while a run is under
    /// way, a bulk delete or a scan with a request of its own out: a run puts no line on the strip, so the
    /// recorder's work alone would let a second run be started beside it, and a single delete or protect be sent
    /// into the list it walks. Each may be done again once what held it is over.
    func testARunMayBeStartedOnlyWithTheRecorderAtRestAndARecordingAlteredOnlyWithNoRunUnderWay() async throws {
        let (_, recorder, model, idle) = try await settled(withACopy: true)
        addTeardownBlock { await recorder.letGo() }
        // Not one of the two copies, which the scan below is to find still there.
        let (first, second) = try copies(model)
        let spare = try XCTUnwrap(idle.first { $0.id != first && $0.id != second },
                                  "the demo was meant to hold a recording beside the copies")
        /// Both may be done, nothing being under way.
        func atRest(_ what: String) {
            XCTAssertNil(model.busy, "\(what): something is still under way")
            XCTAssertTrue(model.canStartARun, "\(what): no run can be started, with nothing under way")
            XCTAssertTrue(model.recorderHost.canAlterARecording, "\(what): no recording can be altered, with nothing under way")
        }
        atRest("at the start")

        // The recorder at work: the recordings pulled down, their read out.
        await recorder.hold(only: Ask.recordings)
        var before = await recorder.asked
        let pulling = Task { await model.refreshTitles() }
        try await until("the recordings were never read again") {
            await recorder.asked(Ask.recordings, since: before) == 1
        }
        XCTAssertTrue(model.isBusy(for: .recorder), "the read was meant to have its line up")
        XCTAssertFalse(isConnecting(model), "the pull-down was meant to read, not to connect")
        XCTAssertFalse(model.canStartARun, "a run could be started while the recorder works")
        XCTAssertFalse(model.recorderHost.canAlterARecording, "a recording could be altered while the recorder works")
        await recorder.letGo()
        await pulling.value
        atRest("after the read")

        // A connect under way: its ask of who answers out.
        await recorder.hold(only: Ask.description)
        before = await recorder.asked
        let connecting = Task { await model.connect() }
        try await until("the connect never asked who answers") {
            await recorder.asked(Ask.description, since: before) == 1
        }
        XCTAssertTrue(isConnecting(model), "the connect was meant to be under way")
        XCTAssertFalse(model.canStartARun, "a run could be started while a connect is under way")
        await recorder.letGo()
        await connecting.value
        try await untilConnected(model)
        atRest("after the connect")

        // A bulk delete under way, the question it asks first out: nothing on the strip.
        await recorder.hold(only: Ask.details)
        before = await recorder.asked
        model.startBulk(.delete, ids: [spare.id])
        try await until("the run never asked about its recording") {
            await recorder.asked(Ask.details, since: before) == 1
        }
        XCTAssertFalse(model.isBusy(for: .recorder), "a run was meant to put no line on the strip")
        XCTAssertFalse(model.canStartARun, "a second run could be started beside a bulk delete")
        XCTAssertFalse(model.recorderHost.canAlterARecording, "a recording could be altered beside a bulk delete")
        await recorder.letGo()
        try await untilTheRunEnds(model)
        atRest("after the bulk delete")

        // And a scan, a candidate's text out.
        await recorder.hold(only: Ask.details)
        before = await recorder.asked
        model.startDuplicateScan()
        try await until("the scan never asked what its first candidate is about") {
            await recorder.asked(Ask.details, since: before) == 1
        }
        XCTAssertFalse(model.isBusy(for: .recorder), "a scan was meant to put no line on the strip")
        XCTAssertFalse(model.canStartARun, "a second run could be started beside a scan")
        XCTAssertFalse(model.recorderHost.canAlterARecording, "a recording could be altered beside a scan")
        await recorder.letGo()
        try await untilTheRunEnds(model, "the scan never ended")
        atRest("after the scan")
    }

    /// The television's work holds neither: while a television attaches, its line on the strip and the recorder
    /// at rest, a run may be started and a recording deleted or protected. It is on a client of its own, and what
    /// the recorder's buttons go by is the recorder's work (`isBusy(for:)`), which the two 番組表を更新 buttons go
    /// by as well, and Settings' 再接続 with a run beside it.
    func testTheTelevisionsWorkHoldsNeitherARunNorARecordingsDeleteOrProtect() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let television = HeldTelevision(DemoTV())
        addTeardownBlock { await television.letGo() }
        let model = bench.model(recorder: DemoRecorder(), television: television, credentials: MemoryTVCredentials())
        await model.start()
        try await until("the television's attach was never under way") { await television.isHolding }
        try await until("the recorder's side never came to rest", within: 20) {
            model.connected && !isConnecting(model) && !model.isBusy(for: .recorder)
        }

        XCTAssertEqual(model.busy, TVDriver.connectingLine, "the television's line was meant to be on the strip")
        XCTAssertFalse(model.isBusy(for: .recorder), "the television's attach made the recorder busy")
        XCTAssertTrue(model.canStartARun, "the television's attach kept a run from being started")
        XCTAssertTrue(model.recorderHost.canAlterARecording, "the television's attach kept a recording from being altered")

        await television.letGo()
        try await until("the television's attach never ended") { model.tvHost?.isBusy == false }
        XCTAssertTrue(model.canStartARun)
        XCTAssertTrue(model.recorderHost.canAlterARecording)
    }

    /// Once looked for, the duplicates count as looked for until the recorder is let go of, whatever job comes
    /// after: a bulk run to its end, the bar's ✕ taking the job away. Their screen goes on saying what the scan
    /// found, where it went back to the prompt of a first scan. Another recorder taken up has not been looked at.
    func testTheDuplicatesStayLookedForUntilTheRecorderIsLetGoOf() async throws {
        let (bench, recorder, model, idle) = try await settled(withACopy: true)
        let (first, second) = try copies(model)
        let spare = try XCTUnwrap(idle.first { $0.id != first && $0.id != second },
                                  "the demo was meant to hold a recording beside the copies")
        try await scan(model)
        XCTAssertEqual(model.job?.outcome, "2 件の確認が完了しました")
        XCTAssertTrue(model.scannedForDuplicates, "not looked for, after a scan that came to its end")

        try await run(model, .protecting(true), [spare.id])
        XCTAssertEqual(model.job?.kind, .protecting(true))
        XCTAssertEqual(model.job?.changed, [spare.id])
        XCTAssertTrue(model.scannedForDuplicates, "a bulk protect that came to its end took the look away")
        model.clearJob()
        XCTAssertNil(model.job)
        XCTAssertTrue(model.scannedForDuplicates, "taking the job off the screen took the look away")

        await recorder.become(2)
        bench.network = "another"
        await lookAtTheNetwork(model)
        try await until("the newcomer was never taken up", within: 20) {
            model.info?.udn == NamedRecorder.udn(2) && !isConnecting(model) && model.busy == nil
        }
        XCTAssertFalse(model.scannedForDuplicates, "a recorder taken up in place of the last counts as looked for")
    }
}

/// Whether what a test set going has come back, for a test that does not wait for it to.
@MainActor
private final class Back {
    var came = false
}
