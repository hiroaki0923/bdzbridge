import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The loops of a bulk delete or protect and of the scan for duplicates (`BulkRuns`). A bulk run is walked over
/// stand-ins for both devices' drivers and lists; the scan, which asks the recorder's driver for texts, over that
/// driver on a link of the test's own (`RecorderDriverBench.playing`) and a cache of the test's own, with a
/// stand-in for what the recorder said. What a driver does with a recording, and whether it lets a run go on, are
/// its own tests' (`RecorderRunDriverTests`).
@MainActor
final class BulkRunsTests: XCTestCase {
    /// A driver that answers each recording as the test says, and puts down what it was asked.
    private final class Driver: RunDriver {
        var asked: [String] = []
        var refusesToBegin: RunStop?
        var answers: [String: ItemCame] = [:]
        /// What it says, in turn, each time it is asked whether the run may go on: that it may, once they run out.
        var goesOn: [RunStop?] = []
        /// The recordings it was handed, as the list had them then.
        var handed: [RecordedTitle] = []
        /// Holds the answer to this recording, a delete's or a protect's, until `release`.
        var holds: String?
        /// Holds the next answer to whether the run may go on until `release`.
        var holdsTheQuestion = false
        private var held: CheckedContinuation<Void, Never>?

        var isHolding: Bool { held != nil }
        func release() {
            held?.resume()
            held = nil
        }

        func beginRun(_ kind: RunKind) -> Result<Run, RunStop> {
            refusesToBegin.map { .failure($0) } ?? .success(Run(kind: kind, began: 0))
        }
        func mayGoOn(_ run: Run) async -> RunStop? {
            asked.append("may go on")
            if holdsTheQuestion {
                holdsTheQuestion = false
                await withCheckedContinuation { held = $0 }
            }
            return goesOn.isEmpty ? nil : goesOn.removeFirst()
        }
        func delete(_ title: RecordedTitle, in run: Run) async -> ItemCame {
            asked.append("delete \(title.id)")
            handed.append(title)
            if holds == title.id { await withCheckedContinuation { held = $0 } }
            return answers[title.id] ?? .done
        }
        func protect(_ title: RecordedTitle, _ on: Bool, in run: Run) async -> ItemCame {
            asked.append("protect \(title.id) \(on)")
            handed.append(title)
            if holds == title.id { await withCheckedContinuation { held = $0 } }
            return answers[title.id] ?? .done
        }
        func end(_ run: Run, deleted: Int, stopped: RunStop?) async {
            asked.append("end, \(deleted) deleted" + (stopped.map { ", stopped by \($0)" } ?? ""))
        }

        /// Holds the end of a read of the list said to be out, the first time it is waited for, until
        /// `releaseTheRead`.
        var holdsTheRead = false
        private var readHeld: CheckedContinuation<Void, Never>?
        var isHoldingTheRead: Bool { readHeld != nil }
        func releaseTheRead() {
            holdsTheRead = false
            readHeld?.resume()
            readHeld = nil
        }
        func afterTheListRead() async {
            if holdsTheRead { await withCheckedContinuation { readHeld = $0 } }
        }
    }

    /// What the recorder said, as far as a run reads and writes it.
    private final class Said: DuplicatesHeld {
        var titles: [RecordedTitle]
        var titlesLoaded = true
        var summaries: [RowKey: String] = [:]
        var fixedBlurbs: Set<Duplicates.Blurb> = []
        var duplicates: [DuplicateSet] = []
        var lookedForDuplicates = false
        private(set) var recomputed = 0
        func recomputeDuplicates() { recomputed += 1 }
        init(_ ids: [String]) { titles = ids.map { recordedTitle($0) } }
        init(_ titles: [RecordedTitle]) { self.titles = titles }
    }

    private final class TelevisionList: TitlesHeld {
        var titles: [RecordedTitle]
        init(_ ids: [String]) { titles = ids.map { recordedTitle($0, on: .tv) } }
    }

    private var away = false
    private var holds = 0
    private var released = 0
    private var endings: [Bool] = []
    /// What the recorder in play said now, which a scan's own is told apart from.
    private var inPlayNow: (any DuplicatesHeld)?
    private var runs: BulkRuns!

    override func setUp() async throws {
        away = false
        holds = 0
        released = 0
        endings = []
        inPlayNow = nil
        runs = BulkRuns(away: { [unowned self] in away },
                        hold: { [unowned self] in
                            holds += 1
                            return { [unowned self] in released += 1 }
                        },
                        inPlay: { [unowned self] in inPlayNow },
                        ended: { [unowned self] walked in endings.append(walked) })
    }

    /// Starts a run over the rows numbered `ids`, those in `onTV` the television's, as their lists would show them.
    private func startBulk(_ kind: BulkJob.Kind, ids: [String], onTV: Set<String>,
                           recorder: (driver: any RunDriver, said: any DuplicatesHeld),
                           television: (driver: any RunDriver, list: any TitlesHeld)?) {
        runs.startBulk(kind, over: ids.map { recordedTitle($0, on: onTV.contains($0) ? .tv : .recorder) },
                       recorder: recorder, television: television)
    }

    private func finished() async throws {
        let task = try XCTUnwrap(runs.task, "no run was started")
        await task.value
        XCTAssertTrue(try XCTUnwrap(runs.job).finished)
        XCTAssertFalse(runs.running)
    }

    // MARK: - a bulk delete or protect

    func testEachRowIsAskedOfItsOwnDevicesDriverAndBothAreToldTheEnd() async throws {
        let recorder = Driver(), television = Driver()
        let said = Said(["r1", "r2"]), list = TelevisionList(["t1"])
        startBulk(.delete, ids: ["r1", "t1", "r2"], onTV: ["t1"], recorder: (recorder, said),
                  television: (television, list))
        XCTAssertTrue(runs.isOnTheRecorder)
        XCTAssertTrue(runs.isOnTheTelevision)
        try await finished()
        XCTAssertEqual(recorder.asked, ["may go on", "delete r1", "may go on", "delete r2", "end, 2 deleted"])
        XCTAssertEqual(television.asked, ["may go on", "delete t1", "end, 1 deleted"])
        XCTAssertEqual(said.titles, [])
        XCTAssertEqual(list.titles, [])
        let job = try XCTUnwrap(runs.job)
        XCTAssertEqual(job.done, 3)
        XCTAssertEqual(job.changed, [rowKey("r1"), rowKey("t1", on: .tv), rowKey("r2")])
        XCTAssertNil(job.stopped)
        XCTAssertEqual(endings, [true], "what follows the end is told the run walked the television's rows")
        XCTAssertEqual(holds, 5, "each recording and each end is held")
        XCTAssertEqual(released, holds)
    }

    /// A bulk delete takes out of the list what it deleted and what the device no longer held, and leaves in it
    /// what it passed over, with why; a recording no longer listed by the time the run comes to it is passed over
    /// with nothing asked. Every recording is counted, deleted or not, and the end is told how many went.
    func testABulkDeleteTakesWhatIsGoneOutOfTheListAndLeavesWhatItPassedOver() async throws {
        let recorder = Driver()
        recorder.answers = ["r2": .gone, "r3": .passedOver("消せない理由")]
        let said = Said(["r1", "r2", "r3"])
        startBulk(.delete, ids: ["r1", "r2", "r3", "r4"], onTV: [], recorder: (recorder, said),
                  television: nil)
        XCTAssertEqual(runs.job?.total, 4)
        try await finished()
        let job = try XCTUnwrap(runs.job)
        XCTAssertEqual(job.changed, [rowKey("r1")])
        XCTAssertEqual(job.skipped, [.init(id: rowKey("r2"), reason: ItemCame.alreadyGone),
                                     .init(id: rowKey("r3"), reason: "消せない理由"),
                                     .init(id: rowKey("r4"), reason: RecorderDriver.notInTheList)])
        XCTAssertEqual(job.done, 4)
        XCTAssertEqual(said.titles.map(\.id), ["r3"], "the list does not hold what was passed over, and only that")
        XCTAssertFalse(recorder.asked.contains("delete r4"), "a row no longer listed is not sent")
        XCTAssertEqual(recorder.asked.last, "end, 1 deleted")
    }

    /// The internal disk's recordings and a USB disk's are in one list, and each disk numbers its own. A run asked
    /// for one disk's recording hands its driver that one, and takes that row out or marks it, where the other disk
    /// has a recording of the same number, whichever of the two stands first in the list. Found by its number, the
    /// first would be taken for it, and a recording nobody chose would be deleted.
    func testARunOverOneDisksRecordingLeavesTheOtherDisksOfTheSameNumber() async throws {
        let disk = RecorderDisk(destination: RecorderDisk.usbID, name: "サンプル", mounted: true, freeMB: 1, totalMB: 1,
                                registered: "2026-02-03T04:05:06+0900")
        let own = recordedTitle("7"), usb = recordedTitle("7", readFrom: disk)
        XCTAssertNotEqual(own.listKey, usb.listKey)
        for (chosen, other) in [(usb, own), (own, usb)] {
            for list in [[own, usb], [usb, own]] {
                let what = "the \(chosen.destination) recording, \(list[0].destination) listed first"
                let deleting = Driver(), said = Said(list)
                runs.startBulk(.delete, over: [chosen], recorder: (deleting, said), television: nil)
                try await finished()
                XCTAssertEqual(deleting.handed, [chosen], "deleted: \(what)")
                XCTAssertEqual(said.titles, [other], "deleted: \(what)")
                XCTAssertEqual(runs.job?.changed, [chosen.listKey], "deleted: \(what)")
                XCTAssertEqual(deleting.asked.last, "end, 1 deleted", what)

                let protecting = Driver(), listed = Said(list)
                runs.startBulk(.protecting(true), over: [chosen], recorder: (protecting, listed), television: nil)
                try await finished()
                XCTAssertEqual(protecting.handed, [chosen], "protected: \(what)")
                XCTAssertEqual(listed.titles.filter(\.protected).map(\.listKey), [chosen.listKey], "protected: \(what)")
            }
        }
    }

    /// A row goes to the device it says holds it, though the other device's has the same number: nothing but the row
    /// tells the two apart.
    func testARowGoesToItsOwnDeviceThoughTheOthersHasTheSameNumber() async throws {
        let recorder = Driver(), television = Driver()
        let said = Said(["r1"]), list = TelevisionList(["r1"])
        runs.startBulk(.delete, over: list.titles, recorder: (recorder, said), television: (television, list))
        XCTAssertFalse(runs.isOnTheRecorder)
        try await finished()
        XCTAssertEqual(recorder.asked, [])
        XCTAssertEqual(television.asked, ["may go on", "delete r1", "end, 1 deleted"])
        XCTAssertEqual(said.titles.map(\.listKey), [rowKey("r1")])
        XCTAssertEqual(list.titles, [])
    }

    /// The rows of a television let go of between the tap and the run are in no list any more: each is passed over as
    /// one no longer listed is, and the recorder is asked nothing about them.
    func testTheRowsOfATelevisionLetGoOfArePassedOverAsNotListed() async throws {
        let recorder = Driver()
        startBulk(.delete, ids: ["t1"], onTV: ["t1"], recorder: (recorder, Said(["r1"])), television: nil)
        try await finished()
        XCTAssertEqual(recorder.asked, [])
        let job = try XCTUnwrap(runs.job)
        XCTAssertEqual(job.skipped, [.init(id: rowKey("t1", on: .tv), reason: RecorderDriver.notInTheList)])
        XCTAssertEqual(job.done, 1)
    }

    /// A candidate the recorder no longer holds leaves the list by its key as well: the other disk's recording of
    /// the same number, which was read, stays.
    func testAScanTakesOutOnlyTheCopyThatIsGone() async throws {
        let (_, driver, _, store, said) = try await scene([Self.text("一"), Stub.fault("820")])
        let disk = RecorderDisk(destination: RecorderDisk.usbID, name: "サンプル", mounted: true, freeMB: 1, totalMB: 1,
                                registered: "2026-02-03T04:05:06+0900")
        let usb = recordedTitle("c1", title: Self.copied, readFrom: disk), own = recordedTitle("c1", title: Self.copied)
        try await store.setTitleSummary(of: usb, "一")
        said.titles = [usb, own, recordedTitle("c2", title: Self.copied)]
        runs.startScan(through: driver, store: store, said: said)
        try await finished()
        XCTAssertEqual(said.titles.map(\.listKey), [usb.listKey, own.listKey])
        XCTAssertEqual(said.summaries, [usb.listKey: "一", own.listKey: "一"])
    }

    func testTheFirstStopIsTheEndAndSilenceAfterSendingHasTheListReadAgain() async throws {
        let recorder = Driver()
        recorder.answers["r1"] = .stopped(.silent(afterSending: true))
        let said = Said(["r1", "r2"])
        startBulk(.delete, ids: ["r1", "r2"], onTV: [], recorder: (recorder, said), television: nil)
        try await finished()
        XCTAssertEqual(recorder.asked, ["may go on", "delete r1",
                                        "end, 0 deleted, stopped by \(RunStop.silent(afterSending: true))"])
        let job = try XCTUnwrap(runs.job)
        XCTAssertEqual(job.stopped, .silent(afterSending: true))
        XCTAssertEqual(job.stoppedOn, .recorder)
        XCTAssertEqual(job.done, 0)
        XCTAssertFalse(said.titlesLoaded, "a delete that may have gone through is read again")
        XCTAssertEqual(said.titles.map(\.id), ["r1", "r2"])
        XCTAssertEqual(endings, [false])
    }

    /// Only a write to one of the recorder's recordings that met silence has the recorder's list read again: what
    /// it changed is not known. Silence at a question, which sends nothing that changes a recording, a stop on any
    /// other account -- a check that heard the recorder busy, a door -- and silence after a write to one of the
    /// television's recordings, whose list is not the recorder's, leave that list as read. Each stops the run at
    /// its recording, which is neither counted nor passed over, and stays listed; what came before it stays done.
    func testOnlySilenceAfterAWriteToTheRecorderHasItsListReadAgain() async throws {
        let rows: [(name: String, stop: RunStop, onTV: Bool, readAgain: Bool)] = [
            ("silence after a write", .silent(afterSending: true), false, true),
            ("silence at a question", .silent(afterSending: false), false, false),
            ("a stop with a sentence", .said("確認で聞いた文"), false, false),
            ("silence after a write to the television", .silent(afterSending: true), true, false),
        ]
        for row in rows {
            let recorder = Driver(), television = Driver()
            let said = Said(["r1", "r2", "r3"]), list = TelevisionList(["t1"])
            (row.onTV ? television : recorder).answers[row.onTV ? "t1" : "r2"] = .stopped(row.stop)
            startBulk(.delete, ids: row.onTV ? ["r1", "t1", "r3"] : ["r1", "r2", "r3"],
                      onTV: row.onTV ? ["t1"] : [], recorder: (recorder, said),
                      television: row.onTV ? (television, list) : nil)
            try await finished()

            XCTAssertEqual(said.titlesLoaded, !row.readAgain,
                           row.readAgain ? "\(row.name) left the list as read" : "\(row.name) has the list read again")
            let job = try XCTUnwrap(runs.job)
            XCTAssertEqual(job.stopped, row.stop, row.name)
            XCTAssertEqual(job.changed, [rowKey("r1")], row.name)
            XCTAssertEqual(job.skipped, [], "\(row.name): the recording the run stopped at is listed as passed over")
            XCTAssertEqual(job.done, 1, row.name)
            XCTAssertFalse(recorder.asked.contains("delete r3"), "\(row.name): the run went on past its stop")
            XCTAssertEqual(said.titles.map(\.id), ["r2", "r3"], row.name)
            XCTAssertEqual(list.titles.map(\.id), ["t1"], row.name)
        }
    }

    /// What a driver says as the run is to go on to a recording can stop it there, before anything of that
    /// recording is asked: the recordings before it stay done, none after it is walked, whichever device's, and
    /// the job keeps the stop and the device it was on. The stop is told to that device alone as the run ends; the
    /// other is told only how many of its recordings went.
    func testAStopBeforeARecordingEndsTheRunThereAndIsToldOnlyToItsDevice() async throws {
        let recorder = Driver(), television = Driver()
        television.goesOn = [.said("テレビの事情")]
        let said = Said(["r1", "r2"]), list = TelevisionList(["t1"])
        startBulk(.delete, ids: ["r1", "t1", "r2"], onTV: ["t1"], recorder: (recorder, said),
                  television: (television, list))
        try await finished()
        XCTAssertEqual(recorder.asked, ["may go on", "delete r1", "end, 1 deleted"])
        XCTAssertEqual(television.asked, ["may go on", "end, 0 deleted, stopped by \(RunStop.said("テレビの事情"))"])
        var job = try XCTUnwrap(runs.job)
        XCTAssertEqual(job.stopped, .said("テレビの事情"))
        XCTAssertEqual(job.stoppedOn, .tv)
        XCTAssertEqual(job.done, 1)
        XCTAssertEqual(job.changed, [rowKey("r1")])
        XCTAssertEqual(list.titles.map(\.id), ["t1"])
        XCTAssertEqual(said.titles.map(\.id), ["r2"])
        XCTAssertTrue(said.titlesLoaded)

        // The recorder's own, before its second recording.
        let again = Driver()
        again.goesOn = [nil, .said("確認で聞いた文")]
        startBulk(.delete, ids: ["r1", "r2", "r3"], onTV: [], recorder: (again, Said(["r1", "r2", "r3"])),
                  television: nil)
        try await finished()
        XCTAssertEqual(again.asked, ["may go on", "delete r1", "may go on",
                                     "end, 1 deleted, stopped by \(RunStop.said("確認で聞いた文"))"])
        job = try XCTUnwrap(runs.job)
        XCTAssertEqual(job.stopped, .said("確認で聞いた文"))
        XCTAssertEqual(job.stoppedOn, .recorder)
        XCTAssertEqual(job.changed, [rowKey("r1")])
        XCTAssertEqual(job.done, 1)
    }

    func testWhatARecordingCameToIsKeptWithTheJob() async throws {
        let recorder = Driver()
        recorder.answers = ["r2": .gone, "r3": .passedOver("保護されています")]
        let said = Said(["r1", "r2", "r3"])
        startBulk(.protecting(true), ids: ["r1", "r2", "r3", "r4"], onTV: [], recorder: (recorder, said),
                  television: nil)
        try await finished()
        let job = try XCTUnwrap(runs.job)
        XCTAssertEqual(job.changed, [rowKey("r1")])
        XCTAssertEqual(job.skipped, [.init(id: rowKey("r2"), reason: ItemCame.alreadyGone),
                                     .init(id: rowKey("r3"), reason: "保護されています"),
                                     .init(id: rowKey("r4"), reason: RecorderDriver.notInTheList)])
        XCTAssertEqual(job.done, 4)
        XCTAssertEqual(said.titles.map(\.protected), [true, false, false])
        XCTAssertFalse(recorder.asked.contains("protect r4 true"), "a row no longer listed is not sent")
    }

    func testARunADriverWillNotBeginIsAJobThatEndedWithWhy() throws {
        let recorder = Driver()
        recorder.refusesToBegin = .said("接続していません")
        startBulk(.delete, ids: ["r1"], onTV: [], recorder: (recorder, Said(["r1"])), television: nil)
        let job = try XCTUnwrap(runs.job)
        XCTAssertTrue(job.finished)
        XCTAssertEqual(job.stopped, .said("接続していません"))
        XCTAssertNil(runs.task)
        XCTAssertEqual(recorder.asked, [])
        runs.clear()
        XCTAssertNil(runs.job)
    }

    /// A job is taken off the screens only once it has ended: asked while it runs, it stays, and afterwards it
    /// goes.
    func testAJobIsTakenAwayOnlyOnceItHasEnded() async throws {
        let recorder = Driver()
        recorder.holds = "r1"
        startBulk(.delete, ids: ["r1"], onTV: [], recorder: (recorder, Said(["r1"])), television: nil)
        let holding = await eventually { recorder.isHolding }
        XCTAssertTrue(holding)
        runs.clear()
        XCTAssertNotNil(runs.job, "a job still running was taken away")
        XCTAssertTrue(runs.running)
        recorder.release()
        try await finished()
        runs.clear()
        XCTAssertNil(runs.job, "a job that has ended could not be taken away")
    }

    func testNoStepIsStartedWhileTheAppIsAway() async throws {
        let recorder = Driver()
        recorder.holds = "r1"
        startBulk(.delete, ids: ["r1", "r2"], onTV: [], recorder: (recorder, Said(["r1", "r2"])), television: nil)
        let holding = await eventually { recorder.isHolding }
        XCTAssertTrue(holding)
        XCTAssertEqual(holds - released, 1, "the step under way is held")
        away = true
        recorder.release()
        let waits = await eventually { self.runs.waitsForTheApp }
        XCTAssertTrue(waits, "the run did not wait for the app to come back")
        XCTAssertEqual(holds, released, "nothing is held while the run waits")
        XCTAssertEqual(recorder.asked, ["may go on", "delete r1"])
        away = false
        runs.appIsBack()
        try await finished()
        XCTAssertFalse(runs.waitsForTheApp)
        XCTAssertEqual(recorder.asked, ["may go on", "delete r1", "may go on", "delete r2", "end, 2 deleted"])
    }

    /// A run that is to stop as the reader leaves the app ends there and then, in the turn after the recording
    /// that was out, and does not go round to wait for the app to come back, its job running all the while:
    /// silence at that recording, and 中止 tapped while it was out. What it did is counted, the end is told, and
    /// no hold is kept.
    func testARunToStopAsTheAppLeavesEndsThereAndDoesNotWaitForItsReturn() async throws {
        let silence = RunStop.silent(afterSending: true)
        for silent in [true, false] {
            let what = silent ? "silence" : "中止"
            let recorder = Driver()
            recorder.holds = "r1"
            if silent { recorder.answers["r1"] = .stopped(silence) }
            startBulk(.delete, ids: ["r1", "r2"], onTV: [], recorder: (recorder, Said(["r1", "r2"])),
                      television: nil)
            let holding = await eventually { recorder.isHolding }
            XCTAssertTrue(holding, what)
            if !silent { runs.cancel() }
            away = true
            recorder.release()
            let over = await eventually { !self.runs.running || self.runs.waitsForTheApp }
            XCTAssertTrue(over, "\(what): the run neither ended nor waited for the app")

            XCTAssertFalse(runs.waitsForTheApp, "\(what): the run waits for the app to come back")
            XCTAssertFalse(runs.running, what)
            XCTAssertEqual(recorder.asked, ["may go on", "delete r1",
                                            silent ? "end, 0 deleted, stopped by \(silence)" : "end, 1 deleted"], what)
            XCTAssertEqual(holds, released, "\(what): a hold was kept once the run had ended")
            // A run that waited all the same goes on, for the next to start.
            away = false
            runs.appIsBack()
            await runs.task?.value
        }
    }

    /// 中止 is heeded before the run asks whether it may go on: a run stopped while it waits for the app to come
    /// back asks nothing of its driver once the app is back -- not whether it may go on, which makes sure of the
    /// device and may wake it -- and ends, the end told how many went. Before its first recording, and after one.
    func testARunStoppedWhileItWaitsForTheAppAsksNothingOnceItIsBack() async throws {
        for deletedOne in [false, true] {
            let what = deletedOne ? "after a recording" : "before its first recording"
            let recorder = Driver()
            if deletedOne {
                recorder.holds = "r1"
            } else {
                away = true
            }
            startBulk(.delete, ids: ["r1", "r2"], onTV: [], recorder: (recorder, Said(["r1", "r2"])),
                      television: nil)
            if deletedOne {
                let holding = await eventually { recorder.isHolding }
                XCTAssertTrue(holding, what)
                away = true
                recorder.release()
            }
            let waits = await eventually { self.runs.waitsForTheApp }
            XCTAssertTrue(waits, "\(what): the run never waited for the app to come back")
            let before = recorder.asked
            runs.cancel()
            away = false
            runs.appIsBack()
            try await finished()

            XCTAssertEqual(Array(recorder.asked.dropFirst(before.count)), [deletedOne ? "end, 1 deleted" : "end, 0 deleted"],
                           "\(what): a run stopped while the app was away asked something once it was back")
            let job = try XCTUnwrap(runs.job)
            XCTAssertTrue(job.cancelled, what)
            XCTAssertNil(job.stopped, what)
            XCTAssertEqual(job.done, deletedOne ? 1 : 0, what)
        }
    }

    /// 中止 is heeded again once the driver has said that the run may go on, since that can take a while -- a
    /// check heard out, a device woken: tapped meanwhile, the recording the run was about to ask for is not sent,
    /// and the run ends there with nothing more done.
    func testARunStoppedWhileItsDriverIsAskedWhetherItMayGoOnSendsNothingMore() async throws {
        let recorder = Driver()
        recorder.holdsTheQuestion = true
        startBulk(.delete, ids: ["r1", "r2"], onTV: [], recorder: (recorder, Said(["r1", "r2"])), television: nil)
        let holding = await eventually { recorder.isHolding }
        XCTAssertTrue(holding, "the run was never asked whether it may go on")
        runs.cancel()
        recorder.release()
        try await finished()
        XCTAssertEqual(recorder.asked, ["may go on", "end, 0 deleted"], "a recording was sent after 中止")
        let job = try XCTUnwrap(runs.job)
        XCTAssertTrue(job.cancelled)
        XCTAssertEqual(job.done, 0)
        XCTAssertEqual(job.changed, [])
    }

    /// A run looks a recording up in the list a read out brings, once that read has handed it over, and not in the
    /// list the read is about to replace (`RunDriver.afterTheListRead`): a recording that list no longer has is
    /// passed over with nothing asked, and the next is asked as that list has it.
    func testARunLooksARecordingUpOnlyOnceTheListReadOutHasComeIn() async throws {
        let recorder = Driver()
        recorder.holdsTheRead = true
        let said = Said(["r1", "r2"])
        startBulk(.protecting(true), ids: ["r1", "r2"], onTV: [], recorder: (recorder, said), television: nil)
        let holding = await eventually { recorder.isHoldingTheRead }
        XCTAssertTrue(holding, "the run did not wait for the read of the list that was out")
        XCTAssertEqual(recorder.asked, [], "something was asked before the list came in")
        said.titles = [recordedTitle("r2")]
        recorder.releaseTheRead()
        try await finished()
        XCTAssertEqual(recorder.asked, ["may go on", "may go on", "protect r2 true", "end, 0 deleted"])
        let job = try XCTUnwrap(runs.job)
        XCTAssertEqual(job.skipped, [.init(id: rowKey("r1"), reason: RecorderDriver.notInTheList)])
        XCTAssertEqual(job.changed, [rowKey("r2")])
    }

    /// A run hands its driver each recording as the list has it when the run comes to it, and puts a protect's
    /// flag on the row of that number in the list as it is once the driver has answered. A recording protected
    /// from its own sheet while the run was on the one before is handed with its flag on, for the driver to pass it
    /// over by; and the list replaced while a protect is out -- a row above the recording gone, so that every row
    /// below has moved up one -- has the flag put on the recording protected and on no other.
    func testARecordingIsHandedAsTheListHasItThenAndAFlagPutOnItsOwnRow() async throws {
        let recorder = Driver()
        recorder.holds = "r1"
        let said = Said(["r1", "r2"])
        startBulk(.delete, ids: ["r1", "r2"], onTV: [], recorder: (recorder, said), television: nil)
        let holding = await eventually { recorder.isHolding }
        XCTAssertTrue(holding)
        said.titles[1].protected = true
        recorder.release()
        try await finished()
        XCTAssertEqual(recorder.handed.map(\.id), ["r1", "r2"])
        XCTAssertEqual(recorder.handed.map(\.protected), [false, true],
                       "a recording was handed as it was when the run began")

        let protecting = Driver()
        protecting.holds = "r2"
        let listed = Said(["r1", "r2", "r3"])
        startBulk(.protecting(true), ids: ["r2"], onTV: [], recorder: (protecting, listed), television: nil)
        let out = await eventually { protecting.isHolding }
        XCTAssertTrue(out)
        listed.titles = [recordedTitle("r2"), recordedTitle("r3")]
        protecting.release()
        try await finished()
        XCTAssertEqual(listed.titles.map(\.protected), [true, false],
                       "the flag is on another row than the recording protected")
    }

    /// The sets of copies were worked out from recordings a run may have taken away, so they are worked out again
    /// once one has ended; with no sets held there is nothing to work out.
    func testTheSetsOfCopiesAreWorkedOutAgainOnceARunHasEndedWhereThereAreAny() async throws {
        let said = Said(["r1", "r2"])
        said.duplicates = [DuplicateSet(title: "", confidence: .high, sizeMB: 0, items: [recordedTitle("r1"), recordedTitle("r2")],
                                        keep: rowKey("r2"), suggestDelete: [rowKey("r1")], reasons: [:])]
        startBulk(.delete, ids: ["r1"], onTV: [], recorder: (Driver(), said), television: nil)
        try await finished()
        XCTAssertEqual(said.recomputed, 1, "the sets were not worked out again once the run had ended")

        said.duplicates = []
        startBulk(.protecting(true), ids: ["r2"], onTV: [], recorder: (Driver(), said), television: nil)
        try await finished()
        XCTAssertEqual(said.recomputed, 1, "sets were worked out with none held")
    }

    func testAStoppedRunGoesNoFurtherThanTheRecordingItIsOn() async throws {
        let recorder = Driver()
        recorder.holds = "r1"
        startBulk(.delete, ids: ["r1", "r2"], onTV: [], recorder: (recorder, Said(["r1", "r2"])), television: nil)
        let holding = await eventually { recorder.isHolding }
        XCTAssertTrue(holding)
        runs.cancel()
        recorder.release()
        try await finished()
        let job = try XCTUnwrap(runs.job)
        XCTAssertTrue(job.cancelled)
        XCTAssertNil(job.stopped)
        XCTAssertEqual(job.done, 1, "what has been done stays done")
        XCTAssertEqual(recorder.asked, ["may go on", "delete r1", "end, 1 deleted"])
    }

    // MARK: - the scan for duplicates

    /// The title the copies of one broadcast share.
    private static let copied = "サンプル"
    private static let detail = "X_GetTitleDetail"

    /// What the recorder answers when asked what a recording is about.
    private static func text(_ summary: String) -> HTTPResponse {
        Stub.soap(detail, result: "<detail><summary>\(summary)</summary></detail>")
    }

    /// What a scan starts from: the recorder's driver, on a link of the test's own to a recorder that answers each
    /// text asked of it as `texts` say, in turn and the last again (`RecorderDriverBench.playing`), with the world
    /// it reaches and the recorder, which has put down nothing yet; a cache of the test's own, empty; and what the
    /// recorder said, put in play: two copies of one broadcast, `c1` and `c2`, which a scan asks about in that
    /// order, and a recording of another programme.
    private func scene(_ texts: [HTTPResponse]) async throws
        -> (world: LinkWorld, driver: RecorderDriver, recorder: PlayingRecorder, store: GuideStore, said: Said) {
        let (world, driver, recorder) = try await RecorderDriverBench.playing([Self.detail: texts])
        let said = Said([recordedTitle("c1", title: Self.copied), recordedTitle("c2", title: Self.copied),
                         recordedTitle("o1", title: "別の番組")])
        inPlayNow = said
        return (world, driver, recorder, try temporaryStore(), said)
    }

    /// A scan asks the recorder what each candidate is about, once, one at a time and each under the app's hold,
    /// and keeps what it said in what the recorder said and in the cache, where the next scan finds it; the job
    /// counts every candidate it looked at, and the sets are worked out again as it ends. A text the recorder
    /// would not give is passed over with why and kept nowhere -- two failures kept as empty texts would agree and
    /// come up as copies -- and asked for again by the next scan. A candidate the recorder no longer holds leaves
    /// the list.
    func testAScanAsksForEachTextOnceAndKeepsOnlyWhatTheRecorderSaid() async throws {
        let (_, driver, recorder, store, said) = try await scene([Self.text("一"), Self.text("二")])
        runs.startScan(through: driver, store: store, said: said)
        XCTAssertEqual(runs.job?.total, 2)
        try await finished()
        expectEqual(await recorder.actions, [Self.detail, Self.detail], "each candidate is asked about once")
        XCTAssertEqual(said.summaries, [rowKey("c1"): "一", rowKey("c2"): "二"])
        expectEqual(try await store.titleSummaries([rowKey("c1"), rowKey("c2")]), said.summaries,
                    "what the recorder said is not in the cache as it is in memory")
        var job = try XCTUnwrap(runs.job)
        XCTAssertEqual(job.done, 2)
        XCTAssertEqual(job.skipped, [])
        XCTAssertNil(job.stopped)
        XCTAssertEqual(said.recomputed, 1, "the sets were not worked out again as the scan ended")
        XCTAssertEqual(holds, 2, "each text is asked for under the app's hold")
        XCTAssertEqual(released, holds)

        // The second text refused, and then, scanned again, that candidate gone.
        let refused = RecorderError.soap(action: Self.detail, status: 500, code: "402", body: "").explanation
        let (_, again, refusing, cache, other) = try await scene([Self.text("一"), Stub.fault("402"), Stub.fault("820")])
        runs.startScan(through: again, store: cache, said: other)
        try await finished()
        XCTAssertEqual(other.summaries, [rowKey("c1"): "一"])
        expectEqual(try await cache.titleSummaries([rowKey("c1"), rowKey("c2")]), [rowKey("c1"): "一"],
                    "something is kept in the cache of a text the recorder would not give")
        job = try XCTUnwrap(runs.job)
        XCTAssertEqual(job.skipped, [.init(id: rowKey("c2"), reason: refused)])
        XCTAssertEqual(job.done, 2)

        await refusing.forget()
        runs.startScan(through: again, store: cache, said: other)
        try await finished()
        expectEqual(await refusing.actions, [Self.detail], "a text already read was asked for again, or the one refused not")
        XCTAssertEqual(other.titles.map(\.id), ["c1", "o1"], "a recording the recorder no longer holds is listed")
        XCTAssertEqual(other.summaries, [rowKey("c1"): "一"])
        job = try XCTUnwrap(runs.job)
        XCTAssertEqual(job.skipped, [])
        XCTAssertEqual(job.done, 2)
    }

    /// What the cache holds of a candidate is not asked for: a scan asks only for the texts never read, and one
    /// that has every text asks nothing. Such a scan needs no recorder: with the recorder known to be away it comes
    /// to its end all the same, and leaves the line of what went wrong as it was. With a text to read and the
    /// recorder known to be away, the scan stops before that text with why, nothing asked.
    func testAScanAsksForNoTextTheCacheHoldsAndNeedsNoRecorderForIt() async throws {
        let (world, driver, recorder, store, said) = try await scene([Self.text("一")])
        try await store.setTitleSummary(of: recordedTitle("c2"), "前に読んだ番組内容")
        runs.startScan(through: driver, store: store, said: said)
        try await finished()
        expectEqual(await recorder.actions, [Self.detail], "a text the cache holds was asked for")
        XCTAssertEqual(said.summaries, [rowKey("c1"): "一", rowKey("c2"): "前に読んだ番組内容"])

        await recorder.forget()
        runs.startScan(through: driver, store: store, said: said)
        try await finished()
        expectEqual(await recorder.actions, [], "a scan with every text read asked the recorder")
        XCTAssertEqual(runs.job?.done, 2)
        XCTAssertNil(runs.job?.stopped)

        driver.link?.lost()
        world.problem = RecorderDriverBench.left
        runs.startScan(through: driver, store: store, said: said)
        try await finished()
        expectEqual(await recorder.actions, [], "a recorder known to be away was asked")
        XCTAssertEqual(runs.job?.done, 2)
        XCTAssertNil(runs.job?.stopped, "a scan that needed no recorder was stopped for want of one")
        XCTAssertEqual(world.problem, RecorderDriverBench.left, "a scan that needed no recorder wrote on the line")

        // With a text to read.
        let (_, ofTheAway, awayOne, empty, unread) = try await scene([Self.text("一")])
        ofTheAway.link?.lost()
        runs.startScan(through: ofTheAway, store: empty, said: unread)
        try await finished()
        expectEqual(await awayOne.actions, [], "a recorder known to be away was asked")
        XCTAssertEqual(runs.job?.done, 0)
        XCTAssertEqual(runs.job?.stopped, .said(RecorderDriver.notConnected))
        XCTAssertEqual(unread.summaries, [:])
    }

    /// Silence at a candidate's text stops the scan there: nothing after it is asked for, and nothing is kept for
    /// that candidate, silence saying nothing of what it is about. What was read before it stays, in memory and in
    /// the cache, and the job counts it and keeps that silence stopped it. The recordings stay as read: a scan
    /// changes nothing on the recorder. At the first of two candidates, and at the second.
    func testSilenceAtACandidateStopsTheScanAndKeepsNothingForIt() async throws {
        for (silentAt, read) in [(1, [RowKey: String]()), (2, [rowKey("c1"): "一"])] {
            let (_, driver, recorder, store, said) = try await scene([Self.text("一")])
            await recorder.sayNothing(to: Self.detail, afterAnswering: silentAt - 1)
            runs.startScan(through: driver, store: store, said: said)
            try await finished()

            expectEqual(await recorder.actions, Array(repeating: Self.detail, count: silentAt),
                        "silence at candidate \(silentAt): asked again, or the scan went on")
            XCTAssertEqual(said.summaries, read, "candidate \(silentAt)")
            expectEqual(try await store.titleSummaries([rowKey("c1"), rowKey("c2")]), read, "candidate \(silentAt)")
            let job = try XCTUnwrap(runs.job)
            XCTAssertEqual(job.stopped, .silent(afterSending: false), "candidate \(silentAt)")
            XCTAssertEqual(job.done, silentAt - 1, "candidate \(silentAt)")
            XCTAssertTrue(said.titlesLoaded, "silence in a scan marked the recordings unread")
            XCTAssertEqual(said.titles.count, 3, "candidate \(silentAt)")
        }
    }

    /// 中止 stops a scan before its next candidate, and what it has read stays read. Tapped while a text is out,
    /// that text is kept and counted, and the next candidate is not asked about. Nor is a candidate counted after
    /// 中止 whose text the cache already holds: with the second candidate's text there beforehand, a scan stopped
    /// at the first has looked at one, not two.
    func testStoppingAScanKeepsWhatWasReadAndLooksAtNoMore() async throws {
        for cachedSecond in [false, true] {
            let what = cachedSecond ? "the second text in the cache" : "nothing in the cache"
            let (_, driver, recorder, store, said) = try await scene([Self.text("一"), Self.text("二")])
            if cachedSecond { try await store.setTitleSummary(of: recordedTitle("c2"), "前に読んだ番組内容") }
            await recorder.holdTheNext(Self.detail)
            runs.startScan(through: driver, store: store, said: said)
            try await recorder.whenHeld()
            runs.cancel()
            await recorder.letGo()
            try await finished()

            expectEqual(await recorder.actions, [Self.detail], "\(what): a candidate after 中止 was asked about")
            XCTAssertEqual(said.summaries[rowKey("c1")], "一", "\(what): the text that was out as 中止 was tapped is not kept")
            expectEqual(try await store.titleSummaries([rowKey("c1")]), [rowKey("c1"): "一"], what)
            let job = try XCTUnwrap(runs.job)
            XCTAssertEqual(job.done, 1, "\(what): a candidate was counted after 中止")
            XCTAssertTrue(job.cancelled, what)
            XCTAssertNil(job.stopped, what)
        }
    }

    /// A scan stopped before it asks for its next text asks the recorder nothing more, not even who answers -- and
    /// here it would have asked: a check has heard the recorder busy with somebody else, after which whatever makes
    /// sure of it next asks again however lately it answered. Stopped in the turn it was asked for, it does not make
    /// sure of the recorder before its first candidate; stopped while it waits for the app to come back, it asks
    /// nothing once the app is back. And stopped while it hears out a check that is out before its next text, it
    /// asks for no text once that check has answered.
    func testAScanStoppedBeforeItsNextTextAsksTheRecorderNothingMore() async throws {
        /// A check that hears the recorder busy, which is then free again and has put down nothing.
        func hearItBusy(_ driver: RecorderDriver, _ recorder: PlayingRecorder) async {
            await recorder.beBusyWhenAskedWhoItIs()
            let up = await driver.link?.ensureUp(evenIfRecent: true)
            XCTAssertEqual(up, true, "a recorder that answered busy was taken for gone")
            XCTAssertEqual(driver.link?.checksAgain, true, "the check was meant to have heard the recorder busy")
            await recorder.sayWhoItIs()
            await recorder.forget()
        }

        // In the turn it was asked for.
        var (_, driver, recorder, store, said) = try await scene([Self.text("一")])
        await hearItBusy(driver, recorder)
        runs.startScan(through: driver, store: store, said: said)
        runs.cancel()
        try await finished()
        expectEqual(await recorder.actions, [], "a scan stopped in the turn it was asked for asked the recorder something")
        XCTAssertEqual(runs.job?.done, 0)
        XCTAssertEqual(said.summaries, [:])

        // While it waits for the app.
        (_, driver, recorder, store, said) = try await scene([Self.text("一")])
        away = true
        runs.startScan(through: driver, store: store, said: said)
        let waits = await eventually { self.runs.waitsForTheApp }
        XCTAssertTrue(waits, "the scan never waited for the app to come back")
        await hearItBusy(driver, recorder)
        runs.cancel()
        away = false
        runs.appIsBack()
        try await finished()
        expectEqual(await recorder.actions, [], "a scan stopped while the app was away asked something once it was back")
        XCTAssertEqual(runs.job?.done, 0)

        // While it hears out a check that is out.
        (_, driver, recorder, store, said) = try await scene([Self.text("一")])
        let link = try XCTUnwrap(driver.link)
        away = true
        runs.startScan(through: driver, store: store, said: said)
        let waiting = await eventually { self.runs.waitsForTheApp }
        XCTAssertTrue(waiting, "the scan never waited for the app to come back")
        await recorder.holdTheNext("description.xml")
        let check = Task { await link.ensureUp(evenIfRecent: true) }
        try await recorder.whenHeld()
        away = false
        runs.appIsBack()
        // Out of its wait for the app, the scan's next step is the wait for the check, with no other before it.
        let back = await eventually { !self.runs.waitsForTheApp }
        XCTAssertTrue(back, "the scan never left its wait for the app")
        runs.cancel()
        await recorder.letGo()
        expectTrue(await check.value, "the recorder was meant to say which it is")
        try await finished()
        expectEqual(await recorder.actions, ["description.xml"],
                    "a text was asked for after 中止, tapped while the scan heard a check out")
        XCTAssertEqual(runs.job?.done, 0)
    }

    /// A scan takes no new step while the app is away. The text that is out as the reader leaves is read under the
    /// app's hold, kept and counted; the scan then waits before its next candidate, under no hold, and goes on once
    /// the app is back.
    func testAScanWaitsForTheAppBeforeItsNextTextAndGoesOnOnceItIsBack() async throws {
        let (_, driver, recorder, store, said) = try await scene([Self.text("一"), Self.text("二")])
        await recorder.holdTheNext(Self.detail)
        runs.startScan(through: driver, store: store, said: said)
        try await recorder.whenHeld()
        XCTAssertEqual(holds - released, 1, "the text that is out is under no hold")
        away = true
        await recorder.letGo()
        let waits = await eventually { self.runs.waitsForTheApp }
        XCTAssertTrue(waits, "the scan did not wait for the app to come back")
        XCTAssertEqual(runs.job?.done, 1)
        XCTAssertEqual(said.summaries, [rowKey("c1"): "一"])
        XCTAssertEqual(holds, released, "a hold was kept while the scan waited")
        expectEqual(await recorder.actions, [Self.detail], "the scan went on to its next text while the app was away")

        away = false
        runs.appIsBack()
        try await finished()
        expectEqual(await recorder.actions, [Self.detail, Self.detail])
        XCTAssertEqual(said.summaries, [rowKey("c1"): "一", rowKey("c2"): "二"])
        XCTAssertEqual(runs.job?.done, 2)
        XCTAssertNil(runs.job?.stopped)
    }

    /// A scan reads and writes what the recorder said as the scan was set up, to its end, and nothing in its place.
    /// The recorder is let go of in the turn the scan is asked for, before the cache has answered it, and what
    /// another recorder said is in play from then on. What the cache held of the candidates goes into what the scan
    /// was set up with, and not into what is in play, where the newcomer's recordings, numbered as the last one's
    /// were, would be compared on them and not asked about; so do the fixed blurbs the guide shows for the
    /// candidates' title, and the sets worked out as it ends. The scan stops before its first candidate, though
    /// every text is in the cache and nothing would be asked for it, with what a single write says then: nothing is
    /// counted or asked, its job stands, and the duplicates do not count as looked for.
    func testAScanKeepsToWhatItsRecorderSaidOnceThatRecorderWasLetGoOf() async throws {
        let (world, driver, recorder, store, said) = try await scene([Self.text("一")])
        try await store.setTitleSummary(of: recordedTitle("c1"), "前に読んだ番組内容")
        try await store.setTitleSummary(of: recordedTitle("c2"), "前に読んだ番組内容")
        // Two broadcast days a week apart, with one text: a blurb the programme carries every time.
        let day = Date(timeIntervalSince1970: 1_900_000_000)
        let programmes = [0, 7].map { days in
            GuideProgram(serviceID: 1024, eventID: 0xf000 + days, start: day.addingTimeInterval(Double(days) * 86_400),
                         end: day.addingTimeInterval(Double(days) * 86_400 + 1800), title: Self.copied,
                         summary: "毎回同じ番組紹介の文です。")
        }
        try await store.replace([GuideService(serviceID: 1024, name: "サンプルテレビ", programs: programmes)],
                                broadcasting: "td")
        expectFalse(try await store.fixedBlurbs(among: [Series.sameTitleKey(Self.copied)]).isEmpty,
                    "the guide was meant to show the copies' title with one text on two days")
        let newcomer = Said([recordedTitle("c1", title: Self.copied), recordedTitle("c2", title: Self.copied)])

        runs.startScan(through: driver, store: store, said: said)
        driver.link?.forgetTheDevice()
        world.problem = nil
        inPlayNow = newcomer
        try await finished()

        XCTAssertEqual(said.summaries, [rowKey("c1"): "前に読んだ番組内容", rowKey("c2"): "前に読んだ番組内容"])
        XCTAssertFalse(said.fixedBlurbs.isEmpty, "the scan did not read the guide's fixed blurbs for its own")
        XCTAssertEqual(said.recomputed, 1)
        XCTAssertEqual(newcomer.summaries, [:], "texts the cache held for the last recorder are in what the newcomer said")
        XCTAssertTrue(newcomer.fixedBlurbs.isEmpty, "a scan of the recorder let go of put its fixed blurbs on the newcomer")
        XCTAssertEqual(newcomer.recomputed, 0, "the newcomer's sets were worked out by the last recorder's scan")
        let job = try XCTUnwrap(runs.job, "the job of a scan whose recorder was let go of went")
        XCTAssertEqual(job.done, 0, "a scan counted candidates of a recorder let go of")
        XCTAssertEqual(job.stopped, .said(RecorderDriver.anotherAnswered))
        XCTAssertFalse(said.lookedForDuplicates)
        XCTAssertFalse(newcomer.lookedForDuplicates)
        expectEqual(await recorder.actions, [])
    }

    /// The duplicates count as looked for, for their screen to say that none were found, only once a scan has come
    /// to its end or 中止 has stopped one: either has worked the sets out from what it read. Not after a bulk run,
    /// nor while a scan is under way, nor after one the recorder stopped -- silence at a text -- or one kept from
    /// reading its first, the recorder known to be away: such a scan may have ended over a recorder let go of, with
    /// nothing left to count as unread.
    func testTheDuplicatesCountAsLookedForOnlyAfterAScanTheRecorderDidNotStop() async throws {
        // A bulk run that came to its end is not a scan.
        var (_, driver, recorder, store, said) = try await scene([Self.text("一"), Self.text("二")])
        startBulk(.delete, ids: ["o1"], onTV: [], recorder: (Driver(), said), television: nil)
        try await finished()
        XCTAssertFalse(said.lookedForDuplicates, "a bulk run that ended was taken for a scan")

        // Under way, its first text out, and 中止 tapped meanwhile.
        await recorder.holdTheNext(Self.detail)
        runs.startScan(through: driver, store: store, said: said)
        try await recorder.whenHeld()
        XCTAssertFalse(said.lookedForDuplicates, "looked for, with the scan still under way")
        runs.cancel()
        await recorder.letGo()
        try await finished()
        XCTAssertTrue(said.lookedForDuplicates, "not looked for, after a scan that 中止 stopped")

        // Silence at a text.
        (_, driver, recorder, store, said) = try await scene([])
        await recorder.sayNothing(to: Self.detail)
        runs.startScan(through: driver, store: store, said: said)
        try await finished()
        XCTAssertEqual(runs.job?.stopped, .silent(afterSending: false))
        XCTAssertFalse(said.lookedForDuplicates, "looked for, after a scan that silence stopped")

        // The recorder known to be away, with a text to read.
        (_, driver, recorder, store, said) = try await scene([])
        driver.link?.lost()
        runs.startScan(through: driver, store: store, said: said)
        try await finished()
        XCTAssertEqual(runs.job?.stopped, .said(RecorderDriver.notConnected))
        XCTAssertFalse(said.lookedForDuplicates, "looked for, after a scan that read nothing")

        // To its end.
        (_, driver, recorder, store, said) = try await scene([Self.text("一"), Self.text("二")])
        runs.startScan(through: driver, store: store, said: said)
        try await finished()
        XCTAssertNil(runs.job?.stopped)
        XCTAssertTrue(said.lookedForDuplicates, "not looked for, after a scan that came to its end")
    }

    /// A scan stopped by 中止 in the turn its recorder is let go of, as the app's host stops one when a check hears
    /// another recorder answer: nothing stopped it on the recorder's account, and still the duplicates count as
    /// looked for neither in what the recorder let go of said, which is on no screen by then, nor in what the
    /// newcomer said, whose recordings it never looked at. Stopped in the turn it was asked for, and while it waits
    /// for the app to come back; either way the recorder is asked nothing.
    func testAScanStoppedAsItsRecorderIsLetGoOfCountsNothingAsLookedFor() async throws {
        for waiting in [false, true] {
            let when = waiting ? "while it waits for the app" : "in the turn it was asked for"
            let (world, driver, recorder, store, said) = try await scene([Self.text("一")])
            let newcomer = Said([recordedTitle("c1", title: Self.copied), recordedTitle("c2", title: Self.copied)])
            away = waiting
            runs.startScan(through: driver, store: store, said: said)
            if waiting {
                let waits = await eventually { self.runs.waitsForTheApp }
                XCTAssertTrue(waits, "the scan never waited for the app to come back")
            }
            driver.link?.forgetTheDevice()
            world.problem = nil
            inPlayNow = newcomer
            runs.cancel()
            away = false
            runs.appIsBack()
            try await finished()

            let job = try XCTUnwrap(runs.job, when)
            XCTAssertTrue(job.cancelled, when)
            XCTAssertNil(job.stopped, "\(when): the scan was meant to end by 中止 alone")
            XCTAssertEqual(job.done, 0, when)
            XCTAssertFalse(said.lookedForDuplicates, "\(when): looked for, in what the recorder let go of said")
            XCTAssertFalse(newcomer.lookedForDuplicates, "\(when): looked for, in what the newcomer said")
            expectEqual(await recorder.actions, [], "\(when): the recorder was asked something")
        }
    }
}

/// A run over the first recorder and the first television, which these tests are about, by the two slots.
@MainActor
private extension BulkRuns {
    func startBulk(_ kind: BulkJob.Kind, over titles: [RecordedTitle],
                   recorder: (driver: any RunDriver, said: any DuplicatesHeld),
                   television: (driver: any RunDriver, list: any TitlesHeld)?) {
        startBulk(kind, over: titles, recorder: (.recorder, recorder.driver, recorder.said),
                  television: television.map { (.tv, $0.driver, $0.list) })
    }

    func startScan(through driver: RecorderDriver, store: GuideStore, said: any DuplicatesHeld) {
        startScan(of: .recorder, through: driver, store: store, said: said)
    }
}
