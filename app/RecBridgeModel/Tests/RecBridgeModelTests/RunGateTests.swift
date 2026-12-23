import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The recorder's work over many recordings, each run asked for as a screen asks for it -- the bulk delete, the
/// bulk protect and the scan for duplicates: what a run asks of the recorder for each recording and in which
/// order, what its job says while it runs and once it has ended, and what silence, 中止, leaving the app, a check
/// beside it and another recorder's arrival each do to it.
///
/// They were written as gates, as `FunnelGateTests` was and for the same kind of move: each pinned what the app
/// did, so that a run's steps could move out of the model and into RecorderKit with the test's body unchanged
/// (`RecorderDriver.beginRun`, `mayGoOn`, `delete(_:in:)`, `protect(_:_:in:)`, `text(of:in:)`, `end`), and each
/// change made on purpose afterwards rewrote the tests it changed. They hold the rules a run keeps now, which
/// are a single write's: why a run stopped is its job's to say; nothing of it goes to a recorder that has not
/// said which it is, after a check that heard it busy, or once it was let go of; silence is said once, on the
/// line; and the free space is read only after a run that deleted something and that the recorder did not
/// stop, where a check would have nothing to ask. A test asks only what a screen asks and reads only what a
/// screen reads, with the bench's own words for the rest (`Said`, `Ask`, `makeSure`).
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
    /// (`NamedRecorder.haveACopy`), for a scan to find; `wakeable` saves the MAC the recorder's UDN carries, so
    /// that a check which meets silence wakes it. `storeBusyTimeout` is `connectedHome`'s.
    private func settled(wakeable: Bool = false, withACopy: Bool = false, storeBusyTimeout: Int32? = nil) async throws
        -> (bench: Bench, recorder: NamedRecorder, model: AppModel, idle: [RecordedTitle]) {
        let (bench, recorder, model) = try await connectedHome(guide: false, wakeable: wakeable,
                                                               storeBusyTimeout: storeBusyTimeout)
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

    /// A bulk delete asks the recorder about each recording and then deletes it, one request at a time and each
    /// once, with nothing on the strip, and reads the free space once when it has ended. What it does not delete
    /// it lists with why: a recording still being recorded and a protected one, neither of which the recorder
    /// is asked about, each in the sentence a single delete's door says of it; one the recorder says it no
    /// longer holds as it is asked about it (820), which leaves the list and is not sent for; one whose delete
    /// the recorder refuses, in the recorder's words, which stays. Every recording counts as done, deleted or
    /// not, and the job says how many went and how many did not.
    ///
    /// A recording the recorder would not be asked about -- busy with somebody else through every try, or
    /// answering with a fault that is not "no such recording" -- is not sent to be deleted: whether it is still
    /// there is not known, and the recorder answers a delete of one it no longer holds as done. It is listed as
    /// passed over in the recorder's words and stays in the list, and the run goes on to the next.
    ///
    /// The free space is read only after a run that deleted something: one that passed its recordings over, or
    /// had none it could ask about, asks nothing once it has ended.
    func testABulkDeleteAsksAboutEachRecordingDeletesItAndListsWhatItPassedOver() async throws {
        let (_, recorder, model, idle) = try await settled()
        let writing = try XCTUnwrap(model.titles.first { $0.recording }, "the demo was meant to be recording")
        let guarded = try XCTUnwrap(model.titles.first { $0.protected }, "the demo was meant to protect a recording")
        let room = try XCTUnwrap(model.storage?.free, "the recorder never said how much room it has")
        let (deleted, gone, refused, notAsked, after, faulted) = (idle[0], idle[1], idle[2], idle[3], idle[4], idle[5])

        // The second recording it is asked about has left it, and the second delete it turns down.
        await recorder.answer(Ask.details, with: .fault(820), after: 1)
        await recorder.answer(Ask.deleteRecording, with: .fault(402), after: 1)
        await recorder.holdTheNext(Ask.details)
        var count = await recorder.heard.count
        model.startBulk(.delete, ids: [writing.id, guarded.id, deleted.id, gone.id, refused.id])
        try await until("the run never asked about a recording") { await recorder.heard.count == count + 1 }
        XCTAssertNil(model.busy, "a run put a line on the strip")
        XCTAssertEqual(model.job?.total, 5)
        await recorder.letGo()
        try await untilTheRunEnds(model)

        expectEqual(await recorder.heard(since: count),
                    [Ask.details, Ask.deleteRecording, Ask.details, Ask.details, Ask.deleteRecording, Ask.freeSpace],
                    "each recording asked about and then deleted, once, and the free space once after")
        XCTAssertEqual(model.job?.changed, [deleted.id])
        XCTAssertEqual(model.job?.skipped, [skip(writing, Said.stillRecording),
                                            skip(guarded, Said.protectedCannotBeDeleted),
                                            skip(gone, "すでに削除されています"),
                                            skip(refused, Said.fault(402, Ask.deleteRecording))])
        XCTAssertEqual(model.job?.done, 5)
        XCTAssertEqual(model.job?.outcome, "1 件を削除しました（4 件はスキップ）")
        let listed = Set(model.titles.map(\.id))
        XCTAssertFalse(listed.contains(deleted.id), "the recording deleted is still listed")
        XCTAssertFalse(listed.contains(gone.id), "a recording the recorder no longer holds is still listed")
        XCTAssertTrue(listed.isSuperset(of: [writing.id, guarded.id, refused.id]),
                      "a recording passed over left the list")
        XCTAssertGreaterThan(model.storage?.free ?? 0, room, "the room the deleted recording took is not shown")
        XCTAssertNil(model.busy)

        // Busy with somebody else as it is asked about a recording, through both tries after the first.
        await recorder.beBusy(with: Ask.details)
        count = await recorder.heard.count
        try await run(model, .delete, [notAsked.id, after.id])
        expectEqual(await recorder.heard(since: count),
                    [Ask.details, Ask.details, Ask.details, Ask.details, Ask.deleteRecording, Ask.freeSpace],
                    "a recording the recorder was too busy to be asked about was sent to be deleted, or ended the run")
        XCTAssertEqual(model.job?.changed, [after.id])
        XCTAssertEqual(model.job?.skipped, [skip(notAsked, Said.busy(Ask.details))])
        XCTAssertEqual(model.job?.done, 2)
        XCTAssertEqual(model.job?.outcome, "1 件を削除しました（1 件はスキップ）")
        XCTAssertTrue(model.titles.contains { $0.id == notAsked.id }, "a recording passed over left the list")

        // Asked about, the recorder answers with a fault that says nothing of whether it holds the recording.
        await recorder.answer(Ask.details, with: .fault(402))
        let before = await recorder.asked
        try await run(model, .delete, [faulted.id])
        expectEqual(await recorder.asked(Ask.details, since: before), 1,
                    "a recording the recorder would not be asked about was asked about again")
        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 0,
                    "a recording the recorder would not be asked about was sent to be deleted")
        XCTAssertEqual(model.job?.changed, [])
        XCTAssertEqual(model.job?.skipped, [skip(faulted, Said.fault(402, Ask.details))])
        XCTAssertEqual(model.job?.outcome, "0 件を削除しました（1 件はスキップ）")
        XCTAssertTrue(model.titles.contains { $0.id == faulted.id }, "a recording passed over left the list")

        // Nothing to delete.
        count = await recorder.heard.count
        try await run(model, .delete, [guarded.id])
        expectEqual(await recorder.heard(since: count), [], "the free space was read after a run that deleted nothing")
        XCTAssertEqual(model.job?.outcome, "0 件を削除しました（1 件はスキップ）")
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

    /// The recordings of a run come and go under whatever the line of what went wrong holds. One deleted, one the
    /// recorder no longer holds, one whose delete it refuses, one protected and a scan's texts read neither clear
    /// that line nor write on it: what the recorder said of a recording is in the job's list of what it passed
    /// over, and what an earlier operation left on the line is not a run's to take away. Only what stops a run
    /// is said there.
    func testTheRecordingsOfARunLeaveTheLineOfWhatWentWrongAsItWas() async throws {
        let (_, recorder, model, idle) = try await settled(withACopy: true)
        // Not the two copies, which the scan below is to find still there.
        let copies = try copies(model)
        let spare = idle.map(\.id).filter { $0 != copies.first && $0 != copies.second }
        guard spare.count >= 4 else { return XCTFail("the demo was meant to hold four recordings beside the copies") }

        leaveALine(on: model)
        await recorder.answer(Ask.details, with: .fault(820), after: 1)
        await recorder.answer(Ask.deleteRecording, with: .fault(402), after: 1)
        try await run(model, .delete, [spare[0], spare[1], spare[2]])
        XCTAssertEqual(model.job?.changed, [spare[0]])
        XCTAssertEqual(model.job?.skipped.map(\.id), [spare[1], spare[2]],
                       "one recording was meant to be gone and one refused")
        XCTAssertEqual(model.problem(for: .recorder), lineLeft,
                       "the recordings of a bulk delete cleared the line, or wrote on it")

        try await run(model, .protecting(true), [spare[3]])
        XCTAssertEqual(model.job?.changed, [spare[3]])
        XCTAssertEqual(model.problem(for: .recorder), lineLeft, "a recording protected in a run cleared the line")

        try await scan(model)
        XCTAssertEqual(model.summaries.count, 2, "the scan was meant to read both copies' texts")
        XCTAssertEqual(model.problem(for: .recorder), lineLeft, "a text read by a scan cleared the line")
    }

    /// What a job says once it has stopped, letter for letter: how many recordings it changed, or a scan how many
    /// it looked at, whether it came to its end or was stopped before it, and how many it passed over. One the
    /// recorder's silence stopped says that the recorder stopped answering, whether the silence met something
    /// sent or something asked, and whether or not 中止 was tapped as well. One stopped for anything else on the
    /// recorder's account -- a door, a check that said no -- says only that it was stopped, in the letters of one
    /// stopped by 中止, and has the stop's own sentence for the line under that; silence has none, and nor has
    /// a run nothing stopped.
    func testWhatAJobSaysOnceItHasStoppedLetterForLetter() {
        typealias Job = BulkJob
        func job(_ kind: Job.Kind, cancelled: Bool = false, stopped: RunStop? = nil, skipped: Int = 0) -> Job {
            var job = Job(kind: kind, total: 5)
            job.done = 3
            job.changed = ["a", "b"]
            job.skipped = (0..<skipped).map { Job.Skip(id: "\($0)", reason: "") }
            job.cancelled = cancelled
            job.stopped = stopped
            job.finished = true
            return job
        }
        func said(_ kind: Job.Kind, cancelled: Bool = false, stopped: RunStop? = nil, skipped: Int = 0) -> String {
            job(kind, cancelled: cancelled, stopped: stopped, skipped: skipped).outcome
        }
        let silences = [RunStop.silent(afterSending: true), .silent(afterSending: false)]
        let turnedAway = [RunStop.said(Said.notConnected), .said(Said.noAnswer), .said(Said.busy(Ask.description)),
                          .said(lineLeft)]

        for (kind, verb) in [(Job.Kind.delete, "削除"), (.protecting(true), "保護"), (.protecting(false), "保護解除")] {
            XCTAssertEqual(said(kind), "2 件を\(verb)しました")
            XCTAssertEqual(said(kind, skipped: 1), "2 件を\(verb)しました（1 件はスキップ）")
            XCTAssertEqual(said(kind, cancelled: true), "2 件を\(verb)したところで中止しました")
            XCTAssertEqual(said(kind, cancelled: true, skipped: 2), "2 件を\(verb)したところで中止しました（2 件はスキップ）")
            for silence in silences {
                XCTAssertEqual(said(kind, stopped: silence), "2 件を\(verb)したところで、レコーダーの応答がなくなったため中止しました")
                XCTAssertEqual(said(kind, stopped: silence, skipped: 1),
                               "2 件を\(verb)したところで、レコーダーの応答がなくなったため中止しました（1 件はスキップ）")
                XCTAssertEqual(said(kind, cancelled: true, stopped: silence),
                               "2 件を\(verb)したところで、レコーダーの応答がなくなったため中止しました")
            }
            for stop in turnedAway {
                XCTAssertEqual(said(kind, stopped: stop), "2 件を\(verb)したところで中止しました", "\(stop)")
                XCTAssertEqual(said(kind, stopped: stop, skipped: 1), "2 件を\(verb)したところで中止しました（1 件はスキップ）",
                               "\(stop)")
                XCTAssertEqual(said(kind, cancelled: true, stopped: stop), "2 件を\(verb)したところで中止しました", "\(stop)")
            }
        }
        XCTAssertEqual(said(.scanning), "3 件の確認が完了しました")
        XCTAssertEqual(said(.scanning, skipped: 1), "3 件の確認が完了しました（1 件は番組内容を取得できず、比べていません）")
        XCTAssertEqual(said(.scanning, cancelled: true), "3 件まで調べて中止しました")
        XCTAssertEqual(said(.scanning, cancelled: true, skipped: 2),
                       "3 件まで調べて中止しました（2 件は番組内容を取得できず、比べていません）")
        for silence in silences {
            XCTAssertEqual(said(.scanning, stopped: silence), "3 件まで調べたところで、レコーダーの応答がなくなったため中止しました")
            XCTAssertEqual(said(.scanning, stopped: silence, skipped: 1),
                           "3 件まで調べたところで、レコーダーの応答がなくなったため中止しました（1 件は番組内容を取得できず、比べていません）")
            XCTAssertEqual(said(.scanning, cancelled: true, stopped: silence),
                           "3 件まで調べたところで、レコーダーの応答がなくなったため中止しました")
        }
        for stop in turnedAway {
            XCTAssertEqual(said(.scanning, stopped: stop), "3 件まで調べて中止しました", "\(stop)")
            XCTAssertEqual(said(.scanning, stopped: stop, skipped: 1),
                           "3 件まで調べて中止しました（1 件は番組内容を取得できず、比べていません）", "\(stop)")
            XCTAssertEqual(said(.scanning, cancelled: true, stopped: stop), "3 件まで調べて中止しました", "\(stop)")
        }

        // The line under it.
        XCTAssertEqual(turnedAway.map { job(.delete, stopped: $0).stopped?.said },
                       [Said.notConnected, Said.noAnswer, Said.busy(Ask.description), lineLeft])
        XCTAssertEqual(silences.map { job(.delete, stopped: $0).stopped?.said }, [nil, nil],
                       "silence has a sentence of its own under what the job says of it")
        XCTAssertNil(job(.delete, cancelled: true).stopped?.said)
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

    // MARK: - silence

    /// Silence at a recording of a run stops the run there: the request is not sent again -- a write that met
    /// silence may have arrived all the same -- nothing after it is asked, the free space is not read, and the
    /// app is left given up on the recorder. The job says how far it got and that the recorder stopped
    /// answering. So it is at a delete, at the question a delete asks first, and at a protect.
    ///
    /// The silence is said on the line of what went wrong, once, as a single delete's is: after a delete or a
    /// protect, that it may have arrived and was not sent again; after the question, which changes nothing, what
    /// a read's silence says. And the recordings are marked unread, to be read again once the recorder answers,
    /// only after silence on a delete or a protect: at the question nothing had been sent for the recording, and
    /// the list stays as read.
    func testSilenceAtARecordingStopsTheRunIsSaidOnTheLineAndMarksTheRecordingsUnreadOnlyAfterAWrite() async throws {
        let (_, recorder, model, _) = try await settled()
        let lost = "したところで、レコーダーの応答がなくなったため中止しました"
        let rows: [(name: String, kind: BulkJob.Kind, silent: String, heard: [String], outcome: String,
                    said: String, unread: Bool)] = [
            ("the second delete", .delete, Ask.deleteRecording,
             [Ask.details, Ask.deleteRecording, Ask.details, Ask.deleteRecording], "1 件を削除" + lost,
             Said.mayHaveArrived, true),
            ("the second recording asked about", .delete, Ask.details,
             [Ask.details, Ask.deleteRecording, Ask.details], "1 件を削除" + lost, Said.noAnswer, false),
            ("the second protect", .protecting(true), Ask.changeRecording,
             [Ask.changeRecording, Ask.changeRecording], "1 件を保護" + lost, Said.mayHaveArrived, true),
        ]
        for row in rows {
            let three = model.titles.filter { !$0.recording && !$0.protected }.prefix(3).map(\.id)
            guard three.count == 3 else {
                return XCTFail("the demo was meant to hold three recordings to write to before \(row.name)")
            }
            XCTAssertTrue(model.titlesLoaded, row.name)
            leaveALine(on: model)
            await recorder.answer(row.silent, with: .silence, after: 1)
            let count = await recorder.heard.count
            try await run(model, row.kind, three)

            expectEqual(await recorder.heard(since: count), row.heard,
                        "silence at \(row.name): sent again, or something asked after it")
            XCTAssertTrue(model.gaveUp, "silence at \(row.name) did not leave the app given up")
            XCTAssertEqual(model.problem(for: .recorder), row.said, "silence at \(row.name) is not said on the line")
            XCTAssertEqual(model.titlesLoaded, !row.unread,
                           row.unread ? "silence at \(row.name) left the recordings as read"
                               : "silence at \(row.name) marked the recordings unread, nothing having been sent")
            XCTAssertEqual(model.job?.changed, [three[0]], row.name)
            XCTAssertEqual(model.job?.done, 1, row.name)
            XCTAssertEqual(model.job?.outcome, row.outcome, row.name)
            await reconnect(model)
            await model.loadTitles()
        }
    }

    /// Silence at a recording whose request is out as the reader leaves the app ends the run there and then, as
    /// it does in front. The run does not go round to wait for the app to come back, its job still running and
    /// the recorder kept to it all the while: it is over in the turn of the silence, the app left given up on
    /// the recorder, with nothing asked after the request that met it.
    func testSilenceAtARecordingThatIsOutAsTheAppLeavesEndsTheRunAndDoesNotWaitForItsReturn() async throws {
        let (_, recorder, model, idle) = try await settled()
        await recorder.hold(only: Ask.details)
        let before = await recorder.asked
        let count = await recorder.heard.count
        model.startBulk(.delete, ids: [idle[0].id, idle[1].id])
        try await until("the run never asked about its first recording") {
            await recorder.asked(Ask.details, since: before) == 1
        }
        model.wentToBackground()
        await recorder.answer(Ask.deleteRecording, with: .silence)
        await recorder.letGo()
        try await until("the run neither ended nor waited for the app to come back") {
            !model.jobRunning || model.jobWaitsForTheApp
        }

        XCTAssertFalse(model.jobRunning, "a run that met silence while the app was away waits for its return")
        XCTAssertFalse(model.jobWaitsForTheApp, "a run that met silence while the app was away waits for its return")
        XCTAssertTrue(model.gaveUp, "silence at a delete while the app was away did not leave the app given up")
        expectEqual(await recorder.heard(since: count), [Ask.details, Ask.deleteRecording],
                    "something was asked after the silence")
        XCTAssertEqual(model.job?.outcome, "0 件を削除したところで、レコーダーの応答がなくなったため中止しました")
    }

    /// The free space read after a bulk delete is only shown, and cannot fail the run it follows. A recorder that
    /// will not say leaves it unknown and the app connected. Silence on it loses the recorder like any other,
    /// and the job still says what it deleted.
    ///
    /// That silence is said on the line of what went wrong, as the free space read after a single delete says
    /// it: the recorder did not answer.
    func testTheFreeSpaceAfterABulkDeleteIsOnlyShownAndItsSilenceIsSaidOnTheLine() async throws {
        let (_, recorder, model, idle) = try await settled()

        clearTheLine(on: model)
        await recorder.goQuiet(on: Ask.freeSpace)
        let count = await recorder.heard.count
        try await run(model, .delete, [idle[0].id])
        expectEqual(await recorder.heard(since: count), [Ask.details, Ask.deleteRecording, Ask.freeSpace])
        XCTAssertTrue(model.gaveUp, "silence on the free space did not leave the app given up")
        XCTAssertEqual(model.problem(for: .recorder), Said.noAnswer,
                       "silence on the free space after a run is not said on the line")
        XCTAssertEqual(model.job?.outcome, "1 件を削除しました")

        await reconnect(model)
        XCTAssertNotNil(model.storage, "the connect was meant to read the free space")
        await recorder.answer(Ask.freeSpace, with: .fault(402))
        try await run(model, .delete, [idle[1].id])
        XCTAssertNil(model.storage, "the free space the recorder would not say is still shown as it was")
        XCTAssertTrue(model.connected, "a recorder that would not say its free space was let go of")
        XCTAssertFalse(model.gaveUp)
        XCTAssertNil(model.problem(for: .recorder))
        XCTAssertEqual(model.job?.outcome, "1 件を削除しました")
    }

    /// The free space is read after a bulk delete only when nothing stopped the run on the recorder's account,
    /// whatever the run had deleted by then. A run of two stopped before its second recording by a check that
    /// heard the recorder busy with somebody else -- the check's ask waiting its turn behind the first delete --
    /// has deleted one and reads nothing: the read makes no check of its own, and would go straight behind that
    /// one, to a recorder that has not said which it is. And a run of two stopped before its second recording
    /// after a look at the network that met silence reads nothing either, of a recorder known to be away. Which
    /// of two sentences that run stops on is a matter of which comes first, its question whether to go on or the
    /// look giving the recorder up -- the silence the question met, or the recorder not connected -- as it would
    /// be at home: seen on Android's emulator under the whole suite's load, where the look comes first.
    func testTheFreeSpaceIsNotReadAfterARunTheRecorderStopped() async throws {
        let (bench, recorder, model, idle) = try await settled()

        // Stopped by a check that heard the recorder busy.
        await recorder.hold(only: Ask.deleteRecording)
        var before = await recorder.asked
        model.startBulk(.delete, ids: [idle[0].id, idle[1].id])
        try await until("the run never came to its first delete") {
            await recorder.asked(Ask.deleteRecording, since: before) == 1
        }
        let check = Task { await makeSure(model) }
        try await until("the recorder was never made sure of") { isMakingSure(model) }
        await recorder.busyAtTheDoor()
        await recorder.letGo()
        expectTrue(await check.value, "a recorder that answered busy was taken for gone")
        try await untilTheRunEnds(model)
        XCTAssertEqual(model.job?.changed, [idle[0].id])
        XCTAssertEqual(model.job?.stopped, .said(Said.busy(Ask.description)))
        expectEqual(await recorder.asked(Ask.details, since: before), 1, "the run went on to its next recording")
        expectEqual(await recorder.asked(Ask.freeSpace, since: before), 0,
                    "the free space was read behind a check that heard the recorder busy")
        await recorder.comeFree()
        expectTrue(await makeSure(model), "the recorder was meant to say which it is again")

        // Stopped after a look at the network that met silence.
        await recorder.hold(only: Ask.deleteRecording)
        before = await recorder.asked
        model.startBulk(.delete, ids: [idle[1].id, idle[2].id])
        try await until("the run never came to its first delete") {
            await recorder.asked(Ask.deleteRecording, since: before) == 1
        }
        bench.network = "away"
        let look = Task { await lookAtTheNetwork(model) }
        try await until("the recorder was never made sure of") { isMakingSure(model) }
        await recorder.goQuiet(on: Ask.description)
        await recorder.letGo()
        _ = await look.value
        try await untilTheRunEnds(model)
        XCTAssertTrue(model.gaveUp, "the look at the network was meant to lose the recorder")
        XCTAssertEqual(model.job?.changed, [idle[1].id])
        let away: [RunStop?] = [.said(Said.noAnswer), .said(Said.notConnected)]
        XCTAssertTrue(away.contains(model.job?.stopped), "the run stopped on \(String(describing: model.job?.stopped))")
        expectEqual(await recorder.asked(Ask.freeSpace, since: before), 0,
                    "the free space was asked of a recorder known to be away")
    }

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

    /// The free space after a bulk delete is read only where a check of the recorder made then would have
    /// nothing to ask, the read making none of its own. A run of one recording, its delete out, when the network
    /// changes and the recorder is asked whether it is still there: that ask waits its turn behind the delete,
    /// and is held at the recorder, so that the check is still out once the delete has been answered; it then
    /// hears the recorder busy with somebody else. The run has come to its end by then, nothing having stopped
    /// it, and says what it deleted; it reads no free space behind that check, of a recorder that has not said
    /// which it is, and what is shown stays as it was last read. The next read of the recordings, the recorder
    /// saying which it is again, reads it.
    func testTheFreeSpaceIsNotReadBehindACheckThatCameInBehindARunsLastDelete() async throws {
        let (bench, recorder, model, idle) = try await settled()
        let room = try XCTUnwrap(model.storage?.free, "the recorder never said how much room it has")
        await recorder.hold(only: Ask.deleteRecording)
        let before = await recorder.asked
        model.startBulk(.delete, ids: [idle[0].id])
        try await until("the run never came to its delete") {
            await recorder.asked(Ask.deleteRecording, since: before) == 1
        }
        await recorder.holdTheNext(Ask.description)
        bench.network = "away"
        let look = Task { await lookAtTheNetwork(model) }
        try await until("the recorder was never made sure of") { isMakingSure(model) }
        await recorder.letGo(only: Ask.deleteRecording)
        try await until("the run never counted its delete") { model.job?.done == 1 }
        await recorder.busyAtTheDoor()
        await recorder.letGo()
        _ = await look.value
        try await untilTheRunEnds(model)

        XCTAssertEqual(model.job?.changed, [idle[0].id])
        XCTAssertEqual(model.job?.outcome, "1 件を削除しました")
        XCTAssertNil(model.job?.stopped, "a run that had come to its end was stopped by a check behind it")
        expectEqual(await recorder.asked(Ask.description, since: before), 3,
                    "the look was meant to ask who answers, through the client's tries")
        expectEqual(await recorder.asked(Ask.freeSpace, since: before), 0,
                    "the free space was read behind a check that heard the recorder busy")
        XCTAssertEqual(model.storage?.free, room, "the free space shown is not as it was last read")
        XCTAssertTrue(model.connected, "a recorder that answered busy was let go of")

        await recorder.comeFree()
        await model.recorderHost.loadTitles(force: true)
        XCTAssertGreaterThan(model.storage?.free ?? 0, room, "the room the deleted recording took is not shown")
    }

    // MARK: - the check before a recording

    /// A run makes sure of the recorder before its first recording, as anything the reader asks for does, and
    /// one started while a check is out waits for that check's answer before it asks anything itself.
    ///
    /// With the recorder known to be away the run does not begin, at a door, as a single delete does not:
    /// nothing is asked, the line of what went wrong is left as it was, and the job says that it was stopped and,
    /// under that, that the app is not connected. With a check that meets silence nothing is asked but the
    /// check's own ask: the run ends with nothing sent, and the job says under what it came to what the check
    /// said on the line.
    ///
    /// Beside a check that heard the recorder busy with somebody else as it was asked who it is -- which says
    /// nothing of which recorder answered -- nothing of the run is sent either, the recorder being busy still
    /// as the run then asks who answers for itself: the job says that it was stopped and, under that, what was
    /// heard, which is on the line as well, the recorder still there and the app connected. The run pressed
    /// next asks who answers again, however lately the recorder answered, and its recording goes once the
    /// recorder has said.
    func testARunMakesSureOfTheRecorderBeforeItsFirstRecordingAndWaitsForACheckThatIsOut() async throws {
        let (_, recorder, model, idle) = try await settled()
        let notBegun = "0 件を削除したところで中止しました"

        // The recorder known to be away.
        await recorder.goQuiet(for: 1)
        expectFalse(await makeSure(model))
        XCTAssertTrue(model.gaveUp, "the recorder was meant to be known to be away")
        leaveALine(on: model)
        var count = await recorder.heard.count
        try await run(model, .delete, [idle[0].id])
        expectEqual(await recorder.heard(since: count), [], "a recorder known to be away was asked")
        XCTAssertEqual(model.problem(for: .recorder), lineLeft, "a run turned away at its door wrote on the line")
        XCTAssertEqual(model.job?.outcome, notBegun)
        XCTAssertEqual(model.job?.stopped, .said(Said.notConnected))
        await reconnect(model)

        // Beside a check that meets silence.
        leaveALine(on: model)
        count = await recorder.heard.count
        let silent = try await duringACheck(by: model, of: recorder, endingIn: .silence, "the run",
                                            waitingFor: { model.jobRunning }) {
            model.startBulk(.delete, ids: [idle[0].id])
        }
        try await untilTheRunEnds(model)
        XCTAssertFalse(silent.there)
        expectEqual(await recorder.heard(since: count), [Ask.description],
                    "a recording was sent, or a probe of the run's own, beside a check that met silence")
        XCTAssertEqual(model.problem(for: .recorder), Said.noAnswer)
        XCTAssertEqual(model.job?.outcome, notBegun)
        XCTAssertEqual(model.job?.stopped, .said(Said.noAnswer))
        await reconnect(model)

        // Beside a check that hears it busy with somebody else, through both tries after the first.
        leaveALine(on: model)
        var before = await recorder.asked
        let busy = try await duringACheck(by: model, of: recorder, endingIn: .busy, "the run",
                                          waitingFor: { model.jobRunning }) {
            model.startBulk(.delete, ids: [idle[0].id])
        }
        try await untilTheRunEnds(model)
        XCTAssertTrue(busy.there, "a recorder that answered busy was taken for gone")
        expectEqual(await recorder.asked(Ask.details, since: before), 0,
                    "a recording was asked about after a check that heard the recorder busy")
        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 0,
                    "a recording was sent to be deleted after a check that heard the recorder busy")
        XCTAssertEqual(model.job?.outcome, notBegun)
        XCTAssertEqual(model.job?.stopped, .said(Said.busy(Ask.description)))
        XCTAssertEqual(model.problem(for: .recorder), Said.busy(Ask.description),
                       "what the check heard is not on the line")
        XCTAssertTrue(model.connected, "a recorder that answered busy was let go of")
        XCTAssertFalse(model.gaveUp)

        // The run pressed next, the recorder free again: it is asked who it is once more, and the recording goes.
        await recorder.comeFree()
        before = await recorder.asked
        try await run(model, .delete, [idle[0].id])
        expectEqual(await recorder.asked(Ask.description, since: before), 1,
                    "the run after one a busy check stopped did not ask again who answers, or asked more than once")
        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 1)
        XCTAssertEqual(model.job?.outcome, "1 件を削除しました")
        XCTAssertNil(model.job?.stopped)
    }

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
            for _ in 0..<1_000 { await Task.yield() }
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

    /// A run started beside a check that woke the recorder and was then turned away -- silent to the check's own
    /// ask, answering the waking, and busy with somebody else as the waking's attach asks who it is -- sends none
    /// of its recordings: the recorder is there, and the app is not connected to it.
    ///
    /// The job says that it was stopped and, under that, what the waking's attach left on the line: that the
    /// recorder is busy with somebody else.
    ///
    /// Nor is the free space read once the run has stopped: nothing was deleted, and the recorder has not said
    /// which it is.
    func testARunBesideACheckTurnedAwayAfterAWakingSendsNoRecording() async throws {
        let (_, recorder, model, idle) = try await settled(wakeable: true)
        let count = await recorder.heard.count
        _ = try await duringACheckTurnedAwayAfterAWaking(by: model, of: recorder, waitingFor: { model.jobRunning }) {
            model.startBulk(.delete, ids: [idle[0].id])
        }
        try await untilTheRunEnds(model)

        expectEqual(await recorder.heard(since: count).filter { $0 != Ask.description }, [],
                    "a recording was sent to a recorder that turned the attach away, or its free space read")
        XCTAssertEqual(model.job?.changed, [])
        XCTAssertEqual(model.job?.outcome, "0 件を削除したところで中止しました")
        XCTAssertEqual(model.job?.stopped, .said(Said.busy(Ask.description)))
        XCTAssertEqual(model.problem(for: .recorder), Said.busy(Ask.description),
                       "the job says another reason than the waking left on the line")
    }

    /// A run in front, between two recordings, hears out a check that is waking the recorder. The check's own ask
    /// came between the two requests of the first recording and met silence, and the first ask of the waking that
    /// follows is held: while the recorder is being woken the second recording is not asked about. Once the same
    /// recorder answers, the run goes on to it and comes to its end, and the line of what went wrong is as the
    /// waking left it, which is with nothing on it: a waking clears the line as it begins, and its attach again.
    ///
    /// Nothing is looked at of the first recording while the waking is out, and what became of it is held only
    /// once the run has ended: where its delete stands at that moment is not this test's to say.
    func testARunInFrontHearsOutACheckThatIsWakingTheRecorderBeforeItsNextRecording() async throws {
        let (_, recorder, model, idle) = try await settled(wakeable: true)
        let two = [idle[0].id, idle[1].id]
        leaveALine(on: model)
        await recorder.holdTheNext(Ask.details)
        await recorder.hold(only: Ask.description)
        let before = await recorder.asked
        model.startBulk(.delete, ids: two)
        try await until("the run never asked about its first recording") {
            await recorder.asked(Ask.details, since: before) == 1
        }
        // The check's ask waits its turn behind the question about the first recording, and is silent.
        let check = Task { await makeSure(model) }
        try await until("the recorder was never made sure of") { isMakingSure(model) }
        await recorder.letGo(only: Ask.details)
        try await until("the check never asked who answers") {
            await recorder.asked(Ask.description, since: before) == 1
        }
        await recorder.goQuiet(on: Ask.description)
        await recorder.letTheFirstGo(of: Ask.description)
        try await until("the recorder was never being woken") {
            await recorder.asked(Ask.description, since: before) == 2
        }

        XCTAssertTrue(model.waking, "the recorder was meant to be being woken")
        expectEqual(await recorder.asked(Ask.details, since: before), 1,
                    "the run asked about its next recording while the recorder was being woken")

        await recorder.letGo()
        expectTrue(await check.value, "the recorder was meant to answer once woken")
        try await untilTheRunEnds(model)
        XCTAssertEqual(model.job?.changed, two, "the run did not go on once the recorder had answered")
        XCTAssertEqual(model.job?.done, 2)
        XCTAssertEqual(model.job?.outcome, "2 件を削除しました")
        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 2)
        XCTAssertNil(model.problem(for: .recorder), "the line is not as the waking left it")
    }

    /// A run in front, the delete of its first recording out, when the network changes and the recorder is asked
    /// whether it is still there: the ask waits its turn behind that delete and meets silence. The run hears the
    /// check out before its next recording, and that one is not sent.
    func testARunInFrontSendsNoMoreAfterALookAtTheNetworkThatMetSilence() async throws {
        let (bench, recorder, model, idle) = try await settled()
        await recorder.hold(only: Ask.deleteRecording)
        let before = await recorder.asked
        model.startBulk(.delete, ids: [idle[0].id, idle[1].id])
        try await until("the run never came to its first delete") {
            await recorder.asked(Ask.deleteRecording, since: before) == 1
        }
        bench.network = "away"
        // The order this fixes: the run comes to its door and waits for the check, and only then does the check
        // end, in silence. Ended before the run arrived, the same look would stop it at a door shut for a recorder
        // known to be away, with another sentence (rule 2 of `RecorderDriver.mayGoOn`): the model's rule as well,
        // and the subject of other tests, but not this one's. So the check's own request is held when it comes, as
        // the delete is, and goes only once the delete has been let go and counted.
        let looking = await recorder.asked(Ask.description)
        await recorder.holdTheNext(Ask.description)
        let check = Task { await lookAtTheNetwork(model) }
        try await until("the recorder was never made sure of") { isMakingSure(model) }
        await recorder.letGo(only: Ask.deleteRecording)
        try await until("the run never counted its first recording") { model.job?.done == 1 }
        try await until("the check's request never went out") {
            await recorder.asked(Ask.description) == looking + 1
        }
        // Its arrival at the door has no sign of its own: from there to its wait for the check the run has no
        // other wait, as in the test above that waits for the check with a run begun (`startBulk`).
        for _ in 0..<1_000 { await Task.yield() }
        XCTAssertTrue(model.jobRunning && isMakingSure(model), "the run was meant to be waiting for the check")
        await recorder.goQuiet(on: Ask.description)
        await recorder.letGo()
        _ = await check.value
        try await untilTheRunEnds(model)

        XCTAssertTrue(model.gaveUp, "the look at the network was meant to lose the recorder")
        expectEqual(await recorder.asked(Ask.details, since: before), 1,
                    "the run went on to its next recording after a check that met silence")
        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 1)
        XCTAssertEqual(model.job?.changed, [idle[0].id])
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

    /// Nothing of a run is sent after a check that heard something in place of the recorder saying which it is,
    /// and the job says that it was stopped and, under that, what the check heard, which is on the line too.
    ///
    /// A scan started beside a check that hears the recorder busy with somebody else reads no text: what it
    /// reads is kept, so it stops as a run that writes does.
    ///
    /// A bulk delete whose question about its first recording is out when such a check comes in behind it: the
    /// run hears the check out before it hands the delete over, and the delete is not sent. The recording is
    /// neither counted nor listed as passed over, the next is not asked about, and the recordings stay as read,
    /// nothing having been sent that changes one.
    ///
    /// And a run after a check that heard something which is no recorder's answer asks who answers itself,
    /// however lately the address answered, and stops on what it hears then.
    func testNothingOfARunIsSentAfterACheckThatHeardTheRecorderBusyOrAFault() async throws {
        let (_, recorder, model, idle) = try await settled(withACopy: true)
        let busy = Said.busy(Ask.description)

        // A scan, beside the check.
        leaveALine(on: model)
        var before = await recorder.asked
        let heard = try await duringACheck(by: model, of: recorder, endingIn: .busy, "the scan",
                                           waitingFor: { model.jobRunning }) {
            model.startDuplicateScan()
        }
        try await untilTheRunEnds(model, "the scan never ended")
        XCTAssertTrue(heard.there, "a recorder that answered busy was taken for gone")
        expectEqual(await recorder.asked(Ask.details, since: before), 0,
                    "a text was read after a check that heard the recorder busy")
        XCTAssertEqual(model.job?.done, 0)
        XCTAssertEqual(model.job?.outcome, "0 件まで調べて中止しました")
        XCTAssertEqual(model.job?.stopped, .said(busy))
        XCTAssertEqual(model.problem(for: .recorder), busy, "what the check heard is not on the line")
        XCTAssertTrue(model.summaries.isEmpty)
        await recorder.comeFree()
        expectTrue(await makeSure(model), "the recorder was meant to say which it is again")

        // A bulk delete, the check coming in behind the question about its first recording.
        leaveALine(on: model)
        await recorder.hold(only: Ask.details)
        before = await recorder.asked
        model.startBulk(.delete, ids: [idle[0].id, idle[1].id])
        try await until("the run never asked about its first recording") {
            await recorder.asked(Ask.details, since: before) == 1
        }
        let check = Task { await makeSure(model) }
        try await until("the recorder was never made sure of") { isMakingSure(model) }
        await recorder.busyAtTheDoor()
        await recorder.letGo()
        expectTrue(await check.value, "a recorder that answered busy was taken for gone")
        try await untilTheRunEnds(model)
        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 0,
                    "the delete was sent after a check that heard the recorder busy")
        expectEqual(await recorder.asked(Ask.details, since: before), 1, "the run went on to its next recording")
        XCTAssertEqual(model.job?.changed, [], "a recording whose delete was not sent is counted")
        XCTAssertEqual(model.job?.skipped, [], "a recording the run stopped at is listed as passed over")
        XCTAssertEqual(model.job?.done, 0)
        XCTAssertEqual(model.job?.outcome, "0 件を削除したところで中止しました")
        XCTAssertEqual(model.job?.stopped, .said(busy))
        XCTAssertEqual(model.problem(for: .recorder), busy, "what the check heard is not on the line")
        XCTAssertTrue(model.titles.contains { $0.id == idle[0].id }, "a recording not deleted left the list")
        XCTAssertTrue(model.titlesLoaded, "the recordings are marked unread though nothing was sent that changes one")
        await recorder.comeFree()
        expectTrue(await makeSure(model), "the recorder was meant to say which it is again")

        // A check hears something that is no recorder's answer, and so does the run's own ask after it.
        let fault = RecorderError.notARecorder(host: Bench.host).explanation
        await recorder.answer(Ask.description, with: .status(500), times: 2)
        expectTrue(await makeSure(model), "something that answered was taken for gone")
        leaveALine(on: model)
        before = await recorder.asked
        try await run(model, .delete, [idle[0].id])
        expectEqual(await recorder.asked(Ask.description, since: before), 1,
                    "the run did not ask again who answers after a check that heard a fault")
        expectEqual(await recorder.asked(Ask.details, since: before), 0,
                    "a recording was asked about after a check that heard a fault")
        XCTAssertEqual(model.job?.outcome, "0 件を削除したところで中止しました")
        XCTAssertEqual(model.job?.stopped, .said(fault))
        XCTAssertEqual(model.problem(for: .recorder), fault, "what the check heard is not on the line")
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

    /// What stopped a run is kept with its job, silence apart from everything else. A run stopped before its next
    /// recording because something else lost the recorder and said so -- a look at the network that met silence,
    /// taken while the first recording's delete was out -- says that it was stopped and, under that, the look's
    /// own sentence, as it stands on the line. A run stopped by silence at a request of its own has no sentence
    /// under what it says, which says it; what its job keeps is whether that request was one that changes the
    /// recorder -- a delete, a protect -- or one that only asks.
    func testWhatStoppedARunIsKeptWithItsJobAndSilenceHasNoSentenceUnderIt() async throws {
        let (bench, recorder, model, idle) = try await settled(withACopy: true)
        // Not the two copies, which the scan below is to find still there.
        let copies = try copies(model)
        let spare = idle.map(\.id).filter { $0 != copies.first && $0 != copies.second }
        guard spare.count >= 3 else { return XCTFail("the demo was meant to hold three recordings beside the copies") }

        // Before its next recording, the recorder lost by a look at the network.
        await recorder.hold(only: Ask.deleteRecording)
        let before = await recorder.asked
        model.startBulk(.delete, ids: [spare[0], spare[1]])
        try await until("the run never came to its first delete") {
            await recorder.asked(Ask.deleteRecording, since: before) == 1
        }
        bench.network = "away"
        // The order this fixes: the run comes to its door and waits for the check, and only then does the check
        // end, in silence. Ended before the run arrived, the same look would stop it at a door shut for a recorder
        // known to be away, with another sentence (rule 2 of `RecorderDriver.mayGoOn`): the model's rule as well,
        // and the subject of other tests, but not this one's. So the check's own request is held when it comes, as
        // the delete is, and goes only once the delete has been let go and counted.
        let looking = await recorder.asked(Ask.description)
        await recorder.holdTheNext(Ask.description)
        let check = Task { await lookAtTheNetwork(model) }
        try await until("the recorder was never made sure of") { isMakingSure(model) }
        await recorder.letGo(only: Ask.deleteRecording)
        try await until("the run never counted its first recording") { model.job?.done == 1 }
        try await until("the check's request never went out") {
            await recorder.asked(Ask.description) == looking + 1
        }
        // Its arrival at the door has no sign of its own: from there to its wait for the check the run has no
        // other wait, as in the test above that waits for the check with a run begun (`startBulk`).
        for _ in 0..<1_000 { await Task.yield() }
        XCTAssertTrue(model.jobRunning && isMakingSure(model), "the run was meant to be waiting for the check")
        await recorder.goQuiet(on: Ask.description)
        await recorder.letGo()
        _ = await check.value
        try await untilTheRunEnds(model)
        XCTAssertEqual(model.job?.outcome, "1 件を削除したところで中止しました")
        XCTAssertEqual(model.job?.stopped, .said(Said.noAnswer))
        XCTAssertEqual(model.problem(for: .recorder), Said.noAnswer,
                       "the job says another reason than the look left on the line")
        await reconnect(model)
        await model.loadTitles()

        // Silence at a request of the run's own.
        let lost = "したところで、レコーダーの応答がなくなったため中止しました"
        let rows: [(name: String, kind: BulkJob.Kind?, silent: String, afterSending: Bool, outcome: String)] = [
            ("a delete", .delete, Ask.deleteRecording, true, "0 件を削除" + lost),
            ("the question a delete asks first", .delete, Ask.details, false, "0 件を削除" + lost),
            ("a protect", .protecting(true), Ask.changeRecording, true, "0 件を保護" + lost),
            ("a text of a scan", nil, Ask.details, false, "0 件まで調べたところで、レコーダーの応答がなくなったため中止しました"),
        ]
        for row in rows {
            await recorder.answer(row.silent, with: .silence)
            if let kind = row.kind {
                try await run(model, kind, [spare[2]])
            } else {
                try await scan(model)
            }
            XCTAssertEqual(model.job?.stopped, .silent(afterSending: row.afterSending), "silence at \(row.name)")
            XCTAssertNil(model.job?.stopped?.said, "silence at \(row.name) has a sentence under what the job says")
            XCTAssertEqual(model.job?.outcome, row.outcome, "silence at \(row.name)")
            await reconnect(model)
            await model.loadTitles()
        }
    }

    // MARK: - 中止, and leaving the app

    /// 中止 stops a run before its next recording. Tapped while a recording's request is out, that recording is
    /// finished and counted, the next is not asked about, and the job says it was stopped and how far it got;
    /// the free space is still read, something having been deleted. Until the run has stopped its job cannot be
    /// taken off the screen, and afterwards it can.
    func testStoppingARunCountsTheRecordingThatIsOutAndSendsNoOther() async throws {
        let (_, recorder, model, idle) = try await settled()
        await recorder.hold(only: Ask.deleteRecording)
        let count = await recorder.heard.count
        model.startBulk(.delete, ids: [idle[0].id, idle[1].id])
        try await until("the run never came to its first delete") { await recorder.heard.count == count + 2 }

        model.cancelBulk()
        model.clearJob()
        XCTAssertNotNil(model.job, "a job still running was taken off the screen")
        XCTAssertTrue(model.jobRunning)
        await recorder.letGo()
        try await untilTheRunEnds(model)

        expectEqual(await recorder.heard(since: count), [Ask.details, Ask.deleteRecording, Ask.freeSpace],
                    "a recording after 中止 was asked about, or the free space was not read")
        XCTAssertEqual(model.job?.changed, [idle[0].id])
        XCTAssertEqual(model.job?.done, 1)
        XCTAssertEqual(model.job?.outcome, "1 件を削除したところで中止しました")
        model.clearJob()
        XCTAssertNil(model.job, "a job that has stopped could not be taken off the screen")
    }

    /// A run takes no new step while the app is away: iOS suspends it soon after, and a request frozen with it
    /// comes back as a failure. The step that is out as the reader leaves is finished, under a background task
    /// of its own, and counted; the run then waits between two recordings, under no background task, and goes on
    /// when the app is back. A bulk delete, and a scan for duplicates.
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
        var before = await recorder.asked
        model.startBulk(.delete, ids: [idle[0].id, idle[1].id])
        try await leaveAndComeBack(model, recorder, "the bulk delete", since: before)
        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 2)
        XCTAssertEqual(model.job?.outcome, "2 件を削除しました")

        let (_, withACopy, scanning, _) = try await settled(withACopy: true)
        await withACopy.hold(only: Ask.details)
        before = await withACopy.asked
        scanning.startDuplicateScan()
        try await leaveAndComeBack(scanning, withACopy, "the scan", since: before)
        XCTAssertEqual(scanning.summaries.count, 2)
        XCTAssertEqual(scanning.job?.outcome, "2 件の確認が完了しました")
    }

    /// A run waiting for the app to come back makes sure of the recorder itself once it is, and sends nothing
    /// more to one that was lost meanwhile -- here by a look at the network, taken while the app was away, that
    /// met silence. The job says that it was stopped and, under that, why the run was turned away at its door:
    /// the app is not connected.
    func testARunWaitingForTheAppToComeBackSendsNothingToARecorderLostMeanwhile() async throws {
        let (bench, recorder, model, idle) = try await settled()
        model.wentToBackground()
        model.startBulk(.delete, ids: [idle[0].id, idle[1].id])
        try await until("the run never waited for the app to come back") { model.jobWaitsForTheApp }
        bench.network = "away"
        await recorder.goQuiet(for: 1)
        await lookAtTheNetwork(model)
        XCTAssertTrue(model.gaveUp, "the look at the network was meant to lose the recorder")
        let count = await recorder.heard.count

        await model.returnedToForeground()
        try await untilTheRunEnds(model)
        expectEqual(await recorder.heard(since: count), [], "a recorder lost while the run waited was asked")
        XCTAssertEqual(model.job?.outcome, "0 件を削除したところで中止しました")
        XCTAssertEqual(model.job?.stopped, .said(Said.notConnected))
    }

    /// A run waiting for the app to come back, beside a check that is waking the recorder: back in front, it
    /// hears that check out before it makes sure of the recorder itself -- until the waking is over the app
    /// counts the recorder as not answering. The recorder answers after the return, the run's recording goes,
    /// and the line of what went wrong is as the waking left it, with nothing on it.
    func testARunWaitingForTheAppToComeBackHearsOutACheckThatIsWakingTheRecorder() async throws {
        let (_, recorder, model, idle) = try await settled(wakeable: true)
        model.wentToBackground()
        model.startBulk(.delete, ids: [idle[0].id])
        try await until("the run never waited for the app to come back") { model.jobWaitsForTheApp }
        // A check whose own ask meets silence, and the first ask of its waking held.
        leaveALine(on: model)
        await recorder.hold(only: Ask.description)
        let before = await recorder.asked
        let check = Task { await makeSure(model) }
        try await until("the check never asked who answers") {
            await recorder.asked(Ask.description, since: before) == 1
        }
        await recorder.goQuiet(on: Ask.description)
        await recorder.letTheFirstGo(of: Ask.description)
        try await until("the recorder was never being woken") {
            await recorder.asked(Ask.description, since: before) == 2
        }
        XCTAssertTrue(model.waking, "the recorder was meant to be being woken")

        await model.returnedToForeground()
        expectEqual(await recorder.asked(Ask.details, since: before), 0)
        await recorder.letGo()
        expectTrue(await check.value, "the recorder was meant to answer once woken")
        try await untilTheRunEnds(model)

        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 1,
                    "the run did not go on once the recorder being woken had answered")
        XCTAssertEqual(model.job?.outcome, "1 件を削除しました")
        XCTAssertNil(model.problem(for: .recorder), "the line is not as the waking left it")
    }

    /// 中止 is heeded before the recorder is made sure of. A run stopped while it waits for the app to come back
    /// asks nothing at all once it is back, not even who answers -- and here it would have asked: a look at the
    /// network taken while the app was away heard the recorder busy with somebody else as it was asked who it is,
    /// after which whatever is asked next asks again, however lately the recorder answered. A run that has been
    /// stopped is not worth that ask, nor the waking of a recorder gone to sleep meanwhile. The job says that it
    /// was stopped, with no reason of the recorder's under it. A bulk delete, and a scan for duplicates.
    ///
    /// A bulk delete that had deleted a recording before it waited asks nothing either once it is back, the
    /// free space no more than who answers: that read makes no check of its own, and is not made after a check
    /// that heard something in place of the recorder saying which it is.
    ///
    /// And a scan stopped in the very turn it was asked for, after such a look, asks nothing either: it makes
    /// sure of the recorder once before its first candidate, and not when it has been stopped by then.
    func testARunStoppedByTheReaderIsNotMadeSureOfBeforeItEnds() async throws {
        /// A look at the network that hears the recorder busy with somebody else, which is then free again.
        func hearItBusy(_ bench: Bench, _ recorder: NamedRecorder, _ model: AppModel, _ what: String) async {
            await recorder.busyAtTheDoor()
            let before = await recorder.asked
            bench.network = "away"
            await lookAtTheNetwork(model)
            expectEqual(await recorder.asked(Ask.description, since: before), 3,
                        "\(what): the look was meant to ask who answers, through the client's tries")
            XCTAssertTrue(model.connected, "\(what): a recorder that answered busy was taken for gone")
            await recorder.comeFree()
        }

        for scanning in [false, true] {
            let what = scanning ? "the scan" : "the bulk delete"
            let (bench, recorder, model, idle) = try await settled(withACopy: scanning)
            model.wentToBackground()
            if scanning {
                model.startDuplicateScan()
            } else {
                model.startBulk(.delete, ids: [idle[0].id])
            }
            try await until("\(what) never waited for the app to come back") { model.jobWaitsForTheApp }
            await hearItBusy(bench, recorder, model, what)

            model.cancelBulk()
            let count = await recorder.heard.count
            await model.returnedToForeground()
            try await untilTheRunEnds(model, "\(what) never ended once the app was back")
            expectEqual(await recorder.heard(since: count), [],
                        "\(what), stopped while the app was away, asked the recorder something once it was back")
            XCTAssertEqual(model.job?.outcome, scanning ? "0 件まで調べて中止しました" : "0 件を削除したところで中止しました")
            XCTAssertNil(model.job?.stopped, "\(what) stopped by 中止 says a reason of the recorder's")
        }

        // A bulk delete that had deleted a recording before it waited for the app.
        do {
            let (bench, recorder, model, idle) = try await settled()
            await recorder.hold(only: Ask.deleteRecording)
            let before = await recorder.asked
            model.startBulk(.delete, ids: [idle[0].id, idle[1].id])
            try await until("the run never came to its first delete") {
                await recorder.asked(Ask.deleteRecording, since: before) == 1
            }
            model.wentToBackground()
            await recorder.letGo()
            try await until("the run never waited for the app to come back") { model.jobWaitsForTheApp }
            XCTAssertEqual(model.job?.changed, [idle[0].id])
            await hearItBusy(bench, recorder, model, "a bulk delete that had deleted one")

            model.cancelBulk()
            let count = await recorder.heard.count
            await model.returnedToForeground()
            try await untilTheRunEnds(model, "the bulk delete never ended once the app was back")
            expectEqual(await recorder.heard(since: count), [],
                        "a bulk delete that had deleted one, stopped while the app was away, asked something once back")
            XCTAssertEqual(model.job?.outcome, "1 件を削除したところで中止しました")
            XCTAssertNil(model.job?.stopped, "a run stopped by 中止 says a reason of the recorder's")
        }

        // A scan stopped in the turn it was asked for.
        let (bench, recorder, model, _) = try await settled(withACopy: true)
        await hearItBusy(bench, recorder, model, "a scan stopped at once")
        let count = await recorder.heard.count
        model.startDuplicateScan()
        model.cancelBulk()
        try await untilTheRunEnds(model, "the scan never ended")
        expectEqual(await recorder.heard(since: count), [],
                    "a scan stopped in the turn it was asked for asked the recorder something")
        XCTAssertEqual(model.job?.outcome, "0 件まで調べて中止しました")
        XCTAssertNil(model.job?.stopped)
    }

    /// 中止 is looked at again once the recorder has been made sure of, since that can take a while: tapped while
    /// a run back from waiting for the app hears out a check that is waking the recorder, it is heeded when the
    /// recorder answers, and the recording the run was about to ask for is not asked about, nor sent. The job
    /// says that it was stopped, with no reason of the recorder's under it. A bulk delete, and a scan.
    func testStoppingARunWhileItHearsOutACheckThatIsWakingTheRecorderSendsNothingOnceItAnswers() async throws {
        for scanning in [false, true] {
            let what = scanning ? "the scan" : "the bulk delete"
            let (_, recorder, model, idle) = try await settled(wakeable: true, withACopy: scanning)
            model.wentToBackground()
            if scanning {
                model.startDuplicateScan()
            } else {
                model.startBulk(.delete, ids: [idle[0].id])
            }
            try await until("\(what) never waited for the app to come back") { model.jobWaitsForTheApp }
            // A check whose own ask meets silence, and the first ask of its waking held.
            await recorder.hold(only: Ask.description)
            let before = await recorder.asked
            let check = Task { await makeSure(model) }
            try await until("the check never asked who answers") {
                await recorder.asked(Ask.description, since: before) == 1
            }
            await recorder.goQuiet(on: Ask.description)
            await recorder.letTheFirstGo(of: Ask.description)
            try await until("the recorder was never being woken") {
                await recorder.asked(Ask.description, since: before) == 2
            }
            XCTAssertTrue(model.waking, "the recorder was meant to be being woken")

            // Back in front the run is not stopped yet, and hears the check out; 中止 comes meanwhile.
            await model.returnedToForeground()
            model.cancelBulk()
            await recorder.letGo()
            expectTrue(await check.value, "the recorder was meant to answer once woken")
            try await untilTheRunEnds(model, "\(what) never ended")
            expectEqual(await recorder.asked(Ask.details, since: before), 0,
                        "\(what) asked about a recording after 中止, tapped while the recorder was being woken")
            expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 0)
            XCTAssertEqual(model.job?.outcome, scanning ? "0 件まで調べて中止しました" : "0 件を削除したところで中止しました")
            XCTAssertNil(model.job?.stopped, "\(what) stopped by 中止 says a reason of the recorder's")
        }
    }

    /// A bulk delete stopped by 中止 beside a recorder that was lost meanwhile asks nothing as it ends, the free
    /// space no more than who answers. Its first recording is deleted as the reader leaves; while it waits for
    /// the app, a look at the network meets silence and 中止 is tapped. Back in front it ends as stopped by the
    /// reader, with no reason of the recorder's under what it says, and reads no free space of a recorder known
    /// to be away, which would only wait out the read's timeout.
    func testARunStoppedByTheReaderBesideARecorderLostMeanwhileReadsNoFreeSpace() async throws {
        let (bench, recorder, model, idle) = try await settled()
        await recorder.hold(only: Ask.deleteRecording)
        let before = await recorder.asked
        model.startBulk(.delete, ids: [idle[0].id, idle[1].id])
        try await until("the run never came to its first delete") {
            await recorder.asked(Ask.deleteRecording, since: before) == 1
        }
        model.wentToBackground()
        await recorder.letGo()
        try await until("the run never waited for the app to come back") { model.jobWaitsForTheApp }
        XCTAssertEqual(model.job?.changed, [idle[0].id])
        bench.network = "away"
        await recorder.goQuiet(for: 1)
        await lookAtTheNetwork(model)
        XCTAssertTrue(model.gaveUp, "the look at the network was meant to lose the recorder")

        model.cancelBulk()
        let count = await recorder.heard.count
        await model.returnedToForeground()
        try await untilTheRunEnds(model)
        expectEqual(await recorder.heard(since: count), [], "a recorder known to be away was asked as the run ended")
        XCTAssertEqual(model.job?.outcome, "1 件を削除したところで中止しました")
        XCTAssertNil(model.job?.stopped, "a run stopped by 中止 says a reason of the recorder's")
    }

    /// A run the reader stops on the way out of the app has ended by the time they are back. 中止 tapped while
    /// a recording's delete is out, and the app left before the recorder answers: the delete is finished under
    /// its background task and counted, and the run ends there, in the turn after it, the free space read once
    /// -- the recorder answered a moment ago, and no check is out that the read would wait behind. It does not
    /// go round to wait for the app to come back, its job still running and the recorder kept to it all the
    /// while, only to say then that it was stopped.
    func testARunStoppedAsTheAppLeavesEndsThereAndDoesNotWaitForItsReturn() async throws {
        let (_, recorder, model, idle) = try await settled()
        await recorder.hold(only: Ask.deleteRecording)
        let before = await recorder.asked
        let count = await recorder.heard.count
        model.startBulk(.delete, ids: [idle[0].id, idle[1].id])
        try await until("the run never came to its first delete") {
            await recorder.asked(Ask.deleteRecording, since: before) == 1
        }
        model.cancelBulk()
        model.wentToBackground()
        await recorder.letGo()
        try await until("the run neither ended nor waited for the app to come back") {
            !model.jobRunning || model.jobWaitsForTheApp
        }

        XCTAssertFalse(model.jobRunning, "a run stopped as the app left waits for its return")
        XCTAssertFalse(model.jobWaitsForTheApp, "a run stopped as the app left waits for its return")
        expectEqual(await recorder.heard(since: count), [Ask.details, Ask.deleteRecording, Ask.freeSpace],
                    "a recording after 中止 was asked about, or the free space was not read once")
        XCTAssertEqual(model.job?.changed, [idle[0].id])
        XCTAssertEqual(model.job?.outcome, "1 件を削除したところで中止しました")
        XCTAssertNil(model.job?.stopped, "a run stopped by 中止 says a reason of the recorder's")
        XCTAssertFalse(model.holdsAStep, "the background task was kept once the run had ended")
    }

    // MARK: - the list under a run

    /// A run looks each recording up in the list as it is when the run comes to it, not as it was when the run
    /// began, and puts a change on the row of that number in the list as it is when the recorder has answered.
    /// The list changes under the run while the run waits between two steps for the app to come back: a run is
    /// not started beside the recorder's work, and the views hold a recording's own buttons while a run is under
    /// way, so what is held here is the run's own look-up, with the model asked directly.
    ///
    /// A recording deleted from its own sheet meanwhile is passed over as not in the list, with nothing asked.
    /// One protected so is passed over with nothing asked: held here by its number among those passed over, not
    /// by the letters of why. And the list read again as the run goes on, a bulk protect's request waiting behind
    /// the read -- a list that has lost a row above the recording, deleted on the recorder's own screen, so that
    /// every row below has moved up one -- leaves the flag on the recording protected and on no other.
    func testARunLooksEachRecordingUpInTheListAsItIsWhenItComesToIt() async throws {
        let (_, recorder, model, idle) = try await settled()
        addTeardownBlock { await recorder.letGo() }
        let guarded = Set(model.titles.filter(\.protected).map(\.id))
        /// A run started with the app away, waiting before its first step for the app to come back.
        func waiting(_ kind: BulkJob.Kind, _ ids: [String]) async throws {
            model.wentToBackground()
            XCTAssertTrue(model.startBulk(kind, ids: ids), "the run was not started")
            try await until("the run never waited for the app to come back") { model.jobWaitsForTheApp }
        }

        // Deleted from its sheet meanwhile.
        var before = await recorder.asked
        try await waiting(.delete, [idle[0].id, idle[1].id])
        expectTrue(await deleteARecording(model, idle[1]), model.problem(for: .recorder) ?? "no reason given")
        // The run still waits for the app's return, and has asked nothing.
        expectEqual(await recorder.asked(Ask.details, since: before), 1,
                    "the single delete did not ask first, or asked twice")
        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 1, "the single delete's own")
        let afterTheDelete = await recorder.asked
        await model.returnedToForeground()
        try await untilTheRunEnds(model)
        XCTAssertEqual(model.job?.changed, [idle[0].id])
        XCTAssertEqual(model.job?.skipped, [skip(idle[1], "一覧に見つかりません")])
        expectEqual(await recorder.asked(Ask.details, since: afterTheDelete), 1,
                    "the run asked about a recording that had left the list, or not about the one still there")
        expectEqual(await recorder.asked(Ask.deleteRecording, since: afterTheDelete), 1,
                    "the run's first, and no other")

        // Protected from its sheet meanwhile.
        before = await recorder.asked
        try await waiting(.delete, [idle[2].id, idle[3].id])
        expectTrue(await protectARecording(model, idle[3], true), model.problem(for: .recorder) ?? "no reason given")
        await model.returnedToForeground()
        try await untilTheRunEnds(model)
        XCTAssertEqual(model.job?.changed, [idle[2].id])
        XCTAssertEqual(model.job?.skipped.map(\.id), [idle[3].id])
        expectEqual(await recorder.asked(Ask.details, since: before), 1,
                    "the run asked about a recording protected since it began")
        expectEqual(await recorder.asked(Ask.deleteRecording, since: before), 1)

        // The list read again under a protect, one row shorter above the recording.
        let (above, subject) = (idle[4], idle[5])
        XCTAssertNotEqual(model.titles.last?.id, subject.id, "the recording was meant to have a row below it")
        try await aClient(of: recorder).deleteTitle(id: above.id)
        try await waiting(.protecting(true), [subject.id])
        before = await recorder.asked
        await recorder.holdTheNext(Ask.recordings)
        let reading = Task { await model.recorderHost.loadTitles(force: true) }
        try await until("the recordings were never asked for again") {
            await recorder.asked(Ask.recordings, since: before) == 1
        }
        let back = Task { await model.returnedToForeground() }
        // The run goes on from its wait for the app, and its step waits for the read out (`afterTheListRead`).
        try await until("the run never left its wait for the app") { !model.jobWaitsForTheApp }
        await recorder.letGo()
        try await within(10, "the recordings were never read again") { await reading.value }
        try await within(10, "the return to the app never ended") { await back.value }
        try await untilTheRunEnds(model)
        XCTAssertFalse(model.titles.contains { $0.id == above.id }, "the list read again was meant to be a row shorter")
        XCTAssertEqual(model.job?.changed, [subject.id])
        XCTAssertEqual(Set(model.titles.filter(\.protected).map(\.id)), guarded.union([idle[3].id, subject.id]),
                       "the flag is on another row than the recording protected")
    }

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

    /// The sets of copies on screen were worked out from recordings that a bulk delete may have taken away, so
    /// they are worked out again when one has ended: the copy ticked, deleted by a run, leaves its set with one
    /// recording, which is no set, and nothing is left ticked.
    func testTheSetsOfCopiesAreWorkedOutAgainOnceABulkDeleteHasEnded() async throws {
        let (_, _, model, _) = try await settled(withACopy: true)
        try await scan(model)
        XCTAssertEqual(model.duplicates.count, 1, "the two copies were not found as one set")
        let ticked = try XCTUnwrap(model.duplicatePicks.first, "neither copy came up ticked")

        try await run(model, .delete, [ticked])
        XCTAssertEqual(model.job?.changed, [ticked])
        XCTAssertTrue(model.duplicates.isEmpty, "a set of one copy is still shown")
        XCTAssertTrue(model.duplicatePicks.isEmpty)
    }

    // MARK: - the scan for duplicates

    /// A scan asks the recorder what each candidate is about, once, with nothing on the strip, and keeps what
    /// it said in memory and in the cache, where it stays for the next scan; the job says how many it looked at.
    /// A candidate the recorder says it no longer holds (820) leaves the list. One whose text the recorder would
    /// not give is listed as passed over in the recorder's words and nothing is kept of it, in memory or in the
    /// cache -- two failures kept as empty texts would agree with each other and come up as copies -- and the job
    /// says that it was not compared.
    func testAScanReadsEachCandidatesTextOnceAndKeepsOnlyWhatTheRecorderSaid() async throws {
        let (bench, recorder, model, _) = try await settled(withACopy: true)
        let (first, second) = try copies(model)
        await recorder.holdTheNext(Ask.details)
        var before = await recorder.asked
        model.startDuplicateScan()
        try await until("the scan never asked what its first candidate is about") {
            await recorder.asked(Ask.details, since: before) == 1
        }
        XCTAssertNil(model.busy, "a scan put a line on the strip")
        XCTAssertEqual(model.job?.total, 2)
        await recorder.letGo()
        try await untilTheRunEnds(model, "the scan never ended")

        expectEqual(await recorder.asked(Ask.details, since: before), 2, "each candidate is asked about once")
        XCTAssertEqual(Set(model.summaries.keys), [first, second])
        XCTAssertFalse(model.summaries.values.contains(""), "the demo was meant to say what each is about")
        expectEqual(try await GuideStore(path: bench.guidePath).titleSummaries([first, second]), model.summaries,
                    "what the recorder said is not in the cache as it is in memory")
        XCTAssertEqual(model.job?.done, 2)
        XCTAssertEqual(model.job?.skipped, [])
        XCTAssertEqual(model.job?.outcome, "2 件の確認が完了しました")
        XCTAssertEqual(model.duplicates.count, 1, "the two copies were not found as one set")
        XCTAssertNil(model.busy)

        // On another phone: the second candidate's text refused, and then that candidate gone.
        let (other, refusing, another, _) = try await settled(withACopy: true)
        let cache = try GuideStore(path: other.guidePath)
        await refusing.answer(Ask.details, with: .fault(402), after: 1)
        before = await refusing.asked
        try await scan(another)
        expectEqual(await refusing.asked(Ask.details, since: before), 2)
        XCTAssertEqual(Array(another.summaries.keys), [first])
        expectEqual(try await cache.titleSummaries([first, second]), another.summaries,
                    "something is kept in the cache of a text the recorder would not give")
        XCTAssertEqual(another.job?.skipped, [.init(id: second, reason: Said.fault(402, Ask.details))])
        XCTAssertEqual(another.job?.outcome, "2 件の確認が完了しました（1 件は番組内容を取得できず、比べていません）")

        await refusing.answer(Ask.details, with: .fault(820))
        before = await refusing.asked
        try await scan(another)
        expectEqual(await refusing.asked(Ask.details, since: before), 1, "a text already read was asked for again")
        XCTAssertFalse(another.titles.contains { $0.id == second },
                       "a recording the recorder no longer holds is listed")
        XCTAssertTrue(another.titles.contains { $0.id == first })
        XCTAssertEqual(Array(another.summaries.keys), [first])
        expectEqual(try await cache.titleSummaries([first, second]), another.summaries)
        XCTAssertEqual(another.job?.skipped, [])
        XCTAssertEqual(another.job?.outcome, "2 件の確認が完了しました")
    }

    /// What the cache holds of a recording is not asked for: a scan asks the recorder only about the candidates
    /// whose text was never read, and one that has every text asks nothing. Such a scan needs no recorder: with
    /// the recorder known to be away it still comes to its end, says so, and leaves the line of what went wrong
    /// as it was -- it is made sure of only for what the cache does not hold.
    func testAScanAsksTheRecorderForNoTextTheCacheHolds() async throws {
        let (bench, recorder, model, _) = try await settled(withACopy: true)
        let (first, second) = try copies(model)
        try await GuideStore(path: bench.guidePath).setTitleSummary(second, "前に読んだ番組内容")
        var count = await recorder.heard.count
        try await scan(model)
        expectEqual(await recorder.heard(since: count), [Ask.details], "a text the cache holds was asked for")
        XCTAssertEqual(model.summaries[second], "前に読んだ番組内容")
        XCTAssertNotNil(model.summaries[first])

        count = await recorder.heard.count
        try await scan(model)
        expectEqual(await recorder.heard(since: count), [], "a scan with every text read asked the recorder")
        XCTAssertEqual(model.job?.outcome, "2 件の確認が完了しました")

        // The recorder known to be away.
        await recorder.goQuiet(for: 1)
        expectFalse(await makeSure(model))
        XCTAssertTrue(model.gaveUp, "the recorder was meant to be known to be away")
        leaveALine(on: model)
        count = await recorder.heard.count
        try await scan(model)
        expectEqual(await recorder.heard(since: count), [], "a recorder known to be away was asked")
        XCTAssertEqual(model.job?.done, 2)
        XCTAssertEqual(model.job?.outcome, "2 件の確認が完了しました")
        XCTAssertEqual(model.problem(for: .recorder), lineLeft, "a scan that needed no recorder wrote on the line")
    }

    /// Silence at a candidate of a scan stops the scan there: no candidate after it is asked about, the app is
    /// left given up on the recorder, and nothing is kept for that candidate -- silence says nothing of what it
    /// is about. What was read before it stays, and the job says how far it got and that the recorder stopped
    /// answering. The recordings stay as read: a scan changes nothing on the recorder. And the silence is said
    /// on the line of what went wrong, as any read's is.
    func testSilenceAtAScansCandidateStopsItAndKeepsNothingForThatRecording() async throws {
        let (bench, recorder, model, _) = try await settled(withACopy: true)
        let (first, second) = try copies(model)
        let cache = try GuideStore(path: bench.guidePath)
        let lost = "調べたところで、レコーダーの応答がなくなったため中止しました"

        // At the first of the two, and then, once the recorder is back, at the second.
        for (silent, read) in [(1, [String]()), (2, [first])] {
            leaveALine(on: model)
            await recorder.answer(Ask.details, with: .silence, after: silent - 1)
            let before = await recorder.asked
            try await scan(model)

            expectEqual(await recorder.asked(Ask.details, since: before), silent,
                        "silence at candidate \(silent): asked again, or the scan went on")
            XCTAssertTrue(model.gaveUp, "silence at candidate \(silent) did not leave the app given up")
            XCTAssertEqual(model.summaries.keys.sorted(), read, "candidate \(silent)")
            expectEqual(try await cache.titleSummaries([first, second]).keys.sorted(), read, "candidate \(silent)")
            XCTAssertEqual(model.job?.outcome, "\(silent - 1) 件まで" + lost)
            XCTAssertTrue(model.titlesLoaded, "silence in a scan marked the recordings unread")
            XCTAssertEqual(model.problem(for: .recorder), Said.noAnswer, "silence in a scan is not said on the line")
            await reconnect(model)
        }
    }

    /// 中止 stops a scan before its next candidate, and what it has read stays read. Tapped while a text is out,
    /// that text is kept and counted, the next candidate is not asked about, and the job says how far the scan got
    /// and that it was stopped. Nor is a candidate counted after 中止 whose text the cache already holds: with the
    /// second candidate's text there beforehand, a scan stopped at the first says one, not two. And a scan
    /// stopped while it waits for the app to come back asks about nothing once it is back.
    func testStoppingAScanKeepsWhatWasReadAndLooksAtNoMore() async throws {
        let (bench, recorder, model, _) = try await settled(withACopy: true)
        let (first, second) = try copies(model)
        await recorder.hold(only: Ask.details)
        var before = await recorder.asked
        model.startDuplicateScan()
        try await until("the scan never asked what its first candidate is about") {
            await recorder.asked(Ask.details, since: before) == 1
        }
        model.cancelBulk()
        await recorder.letGo()
        try await untilTheRunEnds(model, "the scan never ended")
        expectEqual(await recorder.asked(Ask.details, since: before), 1, "a candidate after 中止 was asked about")
        XCTAssertEqual(Array(model.summaries.keys), [first], "the text that was out as 中止 was tapped is not kept")
        expectEqual(try await GuideStore(path: bench.guidePath).titleSummaries([first, second]), model.summaries)
        XCTAssertEqual(model.job?.outcome, "1 件まで調べて中止しました")

        // Waiting for the app to come back, before the candidate still unread.
        model.wentToBackground()
        before = await recorder.asked
        model.startDuplicateScan()
        try await until("the scan never waited for the app to come back") { model.jobWaitsForTheApp }
        model.cancelBulk()
        await model.returnedToForeground()
        try await untilTheRunEnds(model, "the scan never ended")
        expectEqual(await recorder.asked(Ask.details, since: before), 0,
                    "a scan stopped while the app was away asked about a candidate once it was back")
        XCTAssertEqual(model.job?.outcome, "1 件まで調べて中止しました")

        // On another phone, whose cache holds the second candidate's text already.
        let (other, holding, another, _) = try await settled(withACopy: true)
        try await GuideStore(path: other.guidePath).setTitleSummary(second, "前に読んだ番組内容")
        await holding.hold(only: Ask.details)
        before = await holding.asked
        another.startDuplicateScan()
        try await until("the scan never asked what its first candidate is about") {
            await holding.asked(Ask.details, since: before) == 1
        }
        another.cancelBulk()
        await holding.letGo()
        try await untilTheRunEnds(another, "the scan never ended")
        XCTAssertEqual(another.job?.done, 1, "a candidate was counted after 中止, its text being in the cache")
        XCTAssertEqual(another.job?.outcome, "1 件まで調べて中止しました")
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

    /// A bulk delete waiting for the app to come back when a look at the network hears another recorder at the
    /// address, which says so on the line. Back in front, the run is turned away at its door, the app having no
    /// recorder in hand: nothing is asked, and the line still says that another recorder answered, for as long
    /// as the newcomer's own connect -- held here at its first ask -- has not taken it away. The run does not
    /// write over it that the app is not connected.
    func testARunBackFromWaitingForTheAppLeavesTheLineThatSaysAnotherRecorderAnswered() async throws {
        let (bench, recorder, model, idle) = try await settled()
        model.wentToBackground()
        model.startBulk(.delete, ids: [idle[0].id])
        try await until("the run never waited for the app to come back") { model.jobWaitsForTheApp }
        await recorder.become(2)
        bench.network = "another"
        await lookAtTheNetwork(model)
        XCTAssertEqual(model.problem(for: .recorder), Said.anotherAnswered,
                       "the look at the network was meant to hear another recorder, and say so")

        await recorder.hold(only: Ask.description)
        let before = await recorder.asked
        await model.returnedToForeground()
        try await until("the newcomer's own connect never began") {
            await recorder.asked(Ask.description, since: before) == 1
        }
        XCTAssertEqual(model.problem(for: .recorder), Said.anotherAnswered,
                       "a run that came back to no recorder wrote over what the line said")
        expectEqual(await recorder.asked(Ask.details, since: before), 0)
        expectEqual(await recorder.asked(Ask.freeSpace, since: before), 0)
        await recorder.letGo()
        try await until("the newcomer was never taken up", within: 20) {
            model.info?.udn == NamedRecorder.udn(2) && !isConnecting(model) && model.busy == nil && !model.jobRunning
        }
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

    /// What the cache holds of a scan's candidates is put into memory as the scan begins, and only for the
    /// recorder the scan was asked for. The cache is kept busy -- a write of the app's waits behind another
    /// connection's, and the scan's read of its texts behind that write -- while a look at the network hears
    /// another recorder at the address, which empties what memory held of the last one. Once the cache answers,
    /// the texts it had are the last recorder's: they are not put into memory, where the newcomer's recordings,
    /// numbered as the last one's were, would be compared on them and not asked about.
    func testAScanPutsNoTextOfTheCacheIntoMemoryOnceItsRecorderWasLetGoOf() async throws {
        // The cache's writes wait half a minute for another connection's, which a machine that stands still for
        // seconds does not use up: the writer below, and not a clock, says when the scan's read is answered.
        let (bench, recorder, model, _) = try await settled(withACopy: true, storeBusyTimeout: 30_000)
        let (first, second) = try copies(model)
        let store = try XCTUnwrap(model.store, "the model was meant to have opened its cache")
        try await store.setTitleSummary(first, "前に読んだ番組内容")
        try await store.setTitleSummary(second, "前に読んだ番組内容")

        let writer = Writer(to: bench.guidePath)
        let waiting = Task { try? await store.setTitleSummary("0x0", "") }
        model.startDuplicateScan()
        await recorder.become(2)
        bench.network = "another"
        await lookAtTheNetwork(model)
        XCTAssertEqual(model.problem(for: .recorder), Said.anotherAnswered,
                       "the look at the network was meant to hear another recorder, and say so")
        XCTAssertTrue(model.jobRunning, "the scan was meant to be waiting for the cache still")
        XCTAssertTrue(model.summaries.isEmpty, "the cache was meant not to have answered the scan yet")
        writer.letGo()
        _ = await waiting.value
        try await until("the newcomer was never taken up", within: 20) {
            model.info?.udn == NamedRecorder.udn(2) && !isConnecting(model) && model.busy == nil && !model.jobRunning
        }

        XCTAssertTrue(model.summaries.isEmpty,
                      "texts the cache held for the last recorder are in memory over the newcomer")
        XCTAssertNil(model.job, "what the scan came to is shown over a recorder it was not about")
    }

    /// What a scan works out as it ends goes on what the recorder said as the scan began, and nowhere else: the
    /// fixed blurbs the guide shows for its candidates -- here a programme of the copies' title with one text on
    /// two days -- are not put on what the newcomer said, where the newcomer's own next scan, should it fail to
    /// read the guide, would judge its copies by them. The scan is held on the cache as it begins, as above,
    /// while a look at the network hears another recorder at the address.
    func testAScanEndsOnWhatItsRecorderSaidOnceThatRecorderWasLetGoOf() async throws {
        // The cache's writes wait half a minute for another connection's, which a machine that stands still for
        // seconds does not use up: the writer below, and not a clock, says when the scan's read is answered.
        let (bench, recorder, model, _) = try await settled(withACopy: true, storeBusyTimeout: 30_000)
        let (first, second) = try copies(model)
        let title = try XCTUnwrap(model.titles.first { $0.id == first }?.title)
        let store = try XCTUnwrap(model.store, "the model was meant to have opened its cache")
        try await store.setTitleSummary(first, "前に読んだ番組内容")
        try await store.setTitleSummary(second, "前に読んだ番組内容")
        // Two broadcast days a week apart, fixed: what makes a blurb fixed is the days, not the hour.
        let day = Date(timeIntervalSince1970: 1_900_000_000)
        let programmes = [0, 7].map { days in
            GuideProgram(serviceID: 1024, eventID: 0xf000 + days, start: day.addingTimeInterval(Double(days) * 86_400),
                         end: day.addingTimeInterval(Double(days) * 86_400 + 1800), title: title,
                         summary: "毎回同じ番組紹介の文です。")
        }
        try await store.replace([GuideService(serviceID: 1024, name: "サンプルテレビ", programs: programmes)],
                                broadcasting: "td")
        expectFalse(try await store.fixedBlurbs(among: [Series.sameTitleKey(title)]).isEmpty,
                    "the guide was meant to show the copies' title with one text on two days")

        let writer = Writer(to: bench.guidePath)
        let waiting = Task { try? await store.setTitleSummary("0x0", "") }
        model.startDuplicateScan()
        await recorder.become(2)
        bench.network = "another"
        await lookAtTheNetwork(model)
        XCTAssertEqual(model.problem(for: .recorder), Said.anotherAnswered,
                       "the look at the network was meant to hear another recorder, and say so")
        XCTAssertTrue(model.jobRunning, "the scan was meant to be waiting for the cache still")
        writer.letGo()
        _ = try await within(10, "the write held behind the other connection never ended") { await waiting.value }
        try await until("the newcomer was never taken up", within: 20) {
            model.info?.udn == NamedRecorder.udn(2) && !isConnecting(model) && model.busy == nil && !model.jobRunning
        }

        XCTAssertTrue(model.fixedBlurbs.isEmpty,
                      "a scan of the recorder let go of put its fixed blurbs on what the newcomer said")
    }

    /// A scan whose recorder is let go of while it is held on the cache stops before its next candidate, though
    /// every candidate's text is in the cache and nothing would be asked for it: nothing is counted, and the job
    /// says that it was stopped and why, as a single write says it then. The job stands: nothing let go of it.
    func testAScanWhoseRecorderWasLetGoOfStopsThoughEveryTextIsCached() async throws {
        let (bench, recorder, model, _) = try await settled(withACopy: true)
        let (first, second) = try copies(model)
        let store = try XCTUnwrap(model.store, "the model was meant to have opened its cache")
        try await store.setTitleSummary(first, "前に読んだ番組内容")
        try await store.setTitleSummary(second, "前に読んだ番組内容")
        let before = await recorder.asked

        let writer = Writer(to: bench.guidePath)
        let waiting = Task { try? await store.setTitleSummary("0x0", "") }
        model.startDuplicateScan()
        model.forgetTheRecorder()
        XCTAssertTrue(model.jobRunning, "the scan was meant to be waiting for the cache still")
        writer.letGo()
        _ = try await within(10, "the write held behind the other connection never ended") { await waiting.value }
        try await untilTheRunEnds(model, "the scan never ended")

        XCTAssertEqual(model.job?.done, 0, "a scan counted candidates of a recorder let go of")
        XCTAssertEqual(model.job?.outcome, "0 件まで調べて中止しました")
        XCTAssertEqual(model.job?.stopped, .said(Said.anotherAnswered))
        expectEqual(await recorder.asked(Ask.details, since: before), 0)
    }

    /// A scan in front, waiting for a check that is out before its next candidate, when that check wakes the
    /// recorder, finds another one answering, and cannot make the cache over to it: the app lets go of the
    /// recorder it had, and nobody stops the scan as 中止 would. The scan stops all the same, on what the check
    /// found: no further candidate is asked about at the address, and the job says that it was stopped and, under
    /// that, why the app let go of the recorder, as the line says it.
    func testAScanStopsBesideACheckThatLetGoOfTheRecorderOverItsCache() async throws {
        let (bench, recorder, model) = try await settledOverACacheThatGivesUpSoon()
        await recorder.hold(only: Ask.details)
        let before = await recorder.asked
        model.startDuplicateScan()
        try await until("the scan never asked what its first candidate is about") {
            await recorder.asked(Ask.details, since: before) == 1
        }
        // The check's ask is held as well, and the text let go alone: the scan has kept it, and waits for the
        // check before its next candidate, by the time anything else happens.
        await recorder.holdTheNext(Ask.description)
        bench.network = "away"
        let check = Task { await lookAtTheNetwork(model) }
        try await until("the recorder was never made sure of") { isMakingSure(model) }
        await recorder.letGo(only: Ask.details)
        try await until("the scan never counted the text that was out") { model.job?.done == 1 }

        let writer = Writer(to: bench.guidePath)
        let freed = Task {
            try await until("the cache was never said not to have been made over") {
                model.problem(for: .recorder) == Said.cacheNotMadeOver
            }
            writer.letGo()
        }
        await recorder.become(2)
        await recorder.goQuiet(on: Ask.description)
        await recorder.letGo()
        _ = await check.value
        try await freed.value
        try await untilTheRunEnds(model, "the scan never ended")

        XCTAssertFalse(model.connected, "connected over a cache that is still the first recorder's")
        expectEqual(await recorder.asked(Ask.details, since: before), 1,
                    "the scan went on asking the address, by the numbers of the recorder let go of")
        XCTAssertEqual(model.job?.done, 1)
        XCTAssertEqual(model.job?.outcome, "1 件まで調べて中止しました")
        XCTAssertEqual(model.job?.stopped, .said(Said.cacheNotMadeOver))
        XCTAssertEqual(model.problem(for: .recorder), Said.cacheNotMadeOver)
        // The scan ended over a list that went with the recorder, so nothing is left to count as unread: the
        // duplicates do not count as looked for, or their screen would say that there are none.
        XCTAssertTrue(model.titles.isEmpty, "the recordings of the recorder let go of are still listed")
        XCTAssertEqual(model.unreadDuplicates, 0)
        XCTAssertFalse(model.scannedForDuplicates, "looked for, after a scan stopped by a recorder let go of")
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

    /// The duplicates count as looked for, for their screen to say that none were found, only once a scan has
    /// come to its end or 中止 has stopped one: either has worked the sets out from what it read. Not before any
    /// scan, a bulk run having ended meanwhile or not; not while a scan is under way; and not after a scan the
    /// recorder stopped -- silence at a candidate's text -- or one kept from reading its first text, the recorder
    /// known to be away. Such a scan says why under what it came to, and its screen offers the scan as if none
    /// had been made: the recorder may have been let go of under it, with nothing left to count as unread.
    func testTheDuplicatesCountAsLookedForOnlyAfterAScanTheRecorderDidNotStop() async throws {
        let (_, recorder, model, idle) = try await settled(withACopy: true)
        addTeardownBlock { await recorder.letGo() }
        let (first, second) = try copies(model)
        let spare = try XCTUnwrap(idle.first { $0.id != first && $0.id != second },
                                  "the demo was meant to hold a recording beside the copies")
        XCTAssertFalse(model.scannedForDuplicates, "looked for before any scan")

        // A bulk run that came to its end is not a scan: the recording is unprotected already, and nothing is sent.
        try await run(model, .protecting(false), [spare.id])
        XCTAssertEqual(model.job?.finished, true)
        XCTAssertNil(model.job?.stopped)
        XCTAssertFalse(model.scannedForDuplicates, "a bulk run that ended was taken for a scan")

        // Silence at the first candidate's text.
        await recorder.answer(Ask.details, with: .silence)
        try await scan(model)
        XCTAssertEqual(model.job?.stopped, .silent(afterSending: false), "the scan was meant to be stopped by silence")
        XCTAssertFalse(model.scannedForDuplicates, "looked for, after a scan that silence stopped")

        // The recorder known to be away since: the scan pressed next is kept from reading its first text.
        XCTAssertTrue(model.gaveUp, "the recorder was meant to be known to be away")
        var count = await recorder.heard.count
        try await scan(model)
        expectEqual(await recorder.heard(since: count), [], "a recorder known to be away was asked")
        XCTAssertEqual(model.job?.stopped, .said(Said.notConnected))
        XCTAssertFalse(model.scannedForDuplicates, "looked for, after a scan that read nothing")
        await reconnect(model)

        // A scan under way, its first text out, and 中止 tapped meanwhile.
        await recorder.hold(only: Ask.details)
        let before = await recorder.asked
        model.startDuplicateScan()
        try await until("the scan never asked what its first candidate is about") {
            await recorder.asked(Ask.details, since: before) == 1
        }
        XCTAssertFalse(model.scannedForDuplicates, "looked for, with the scan still under way")
        model.cancelBulk()
        await recorder.letGo()
        try await untilTheRunEnds(model, "the scan never ended")
        XCTAssertEqual(model.job?.outcome, "1 件まで調べて中止しました")
        XCTAssertNil(model.job?.stopped)
        XCTAssertTrue(model.scannedForDuplicates, "not looked for, after a scan that 中止 stopped")

        // And a scan that came to its end, reading the text still unread.
        count = await recorder.heard.count
        try await scan(model)
        expectEqual(await recorder.heard(since: count), [Ask.details])
        XCTAssertEqual(model.job?.outcome, "2 件の確認が完了しました")
        XCTAssertTrue(model.scannedForDuplicates, "not looked for, after a scan that came to its end")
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
