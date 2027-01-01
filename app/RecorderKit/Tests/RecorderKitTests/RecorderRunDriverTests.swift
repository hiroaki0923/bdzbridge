import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// What the recorder's driver does with a run over many recordings (a bulk delete, a bulk protect, the scan for
/// duplicates): when it begins and goes on, what it asks for one recording, why it stops, what the run's job says
/// once it has stopped, and the free space as it ends.
@MainActor
final class RecorderRunDriverTests: RecorderDriverBench {
    // MARK: - a run over many recordings

    /// What a run of each kind does, in the letters its job shows while it runs (「削除中 3 / 12」). The three that
    /// change recordings are read in what a job says once it has stopped as well (below); the scan's is shown by a
    /// view alone.
    func testWhatARunOfEachKindDoesInTheLettersItsJobShows() {
        XCTAssertEqual(RecorderDriver.verb(of: .delete), "削除")
        XCTAssertEqual(RecorderDriver.verb(of: .protecting(true)), "保護")
        XCTAssertEqual(RecorderDriver.verb(of: .protecting(false)), "保護解除")
        XCTAssertEqual(RecorderDriver.verb(of: .scanning), "重複の検出")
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
            job.changed = [rowKey("a"), rowKey("b")]
            job.skipped = (0..<skipped).map { Job.Skip(id: rowKey("\($0)"), reason: "") }
            job.cancelled = cancelled
            job.stopped = stopped
            job.finished = true
            return job
        }
        func said(_ kind: Job.Kind, cancelled: Bool = false, stopped: RunStop? = nil, skipped: Int = 0) -> String {
            job(kind, cancelled: cancelled, stopped: stopped, skipped: skipped).outcome
        }
        let noAnswer = RecorderError.transport("").explanation
        let busy = RecorderError.busy(action: "description.xml").explanation
        let silences = [RunStop.silent(afterSending: true), .silent(afterSending: false)]
        let turnedAway = [RunStop.said(RecorderDriver.notConnected), .said(noAnswer), .said(busy), .said(Self.left)]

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
                       [RecorderDriver.notConnected, noAnswer, busy, Self.left])
        XCTAssertEqual(silences.map { job(.delete, stopped: $0).stopped?.said }, [nil, nil],
                       "silence has a sentence of its own under what the job says of it")
        XCTAssertNil(job(.delete, cancelled: true).stopped?.said)
    }

    /// A run begins only with a recorder's client in hand. With no link, and with a link that has made no
    /// client yet, none begins, whatever its kind: nothing is asked, the line an earlier failure left stays, and
    /// why is that the app is not connected. With a client in hand one begins, and beginning it asks and says
    /// nothing either. And what stopped a run says its sentence when the run was turned away, and nothing for
    /// silence, which what the job says once it has stopped says itself.
    func testARunBeginsOnlyWithARecordersClientInHandAndAStopSaysItsSentenceUnlessItIsSilence() async throws {
        func whyNot(_ begun: Result<Run, RunStop>) -> RunStop? {
            if case .failure(let stop) = begun { stop } else { nil }
        }
        let kinds = [RunKind.delete, .protecting(true), .protecting(false), .scanning]

        let alone = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        XCTAssertEqual(kinds.map { whyNot(alone.beginRun($0)) },
                       Array(repeating: .said(RecorderDriver.notConnected), count: 4))

        let (world, driver, link) = try Self.linked()
        XCTAssertEqual(kinds.map { whyNot(driver.beginRun($0)) },
                       Array(repeating: .said(RecorderDriver.notConnected), count: 4), "with no client")
        XCTAssertEqual(world.events, [], "something was asked, sent or told with no client")
        XCTAssertEqual(world.problem, Self.left, "something was said on the line with no client")

        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        world.events = []
        world.problem = Self.left
        XCTAssertEqual(kinds.map { whyNot(driver.beginRun($0)) }, Array(repeating: nil, count: 4),
                       "no run began with a client in hand")
        XCTAssertEqual(world.events, [], "beginning a run asked, sent or told something")
        XCTAssertEqual(world.problem, Self.left, "beginning a run said something on the line")

        XCTAssertEqual(RunStop.said(Self.left).said, Self.left)
        XCTAssertNil(RunStop.silent(afterSending: true).said)
        XCTAssertNil(RunStop.silent(afterSending: false).said)
    }

    /// A run that deletes or protects does not begin with the recorder known to be away, as a single protect is
    /// turned away at its door: nothing is asked, no line goes up, the line an earlier failure left stays, and
    /// why is that the app is not connected. A scan begins all the same, on the client still in hand: one that
    /// has every text in the cache asks the recorder nothing.
    func testARunThatDeletesOrProtectsDoesNotBeginWithTheRecorderKnownToBeAwayAndAScanDoes() async throws {
        func whyNot(_ begun: Result<Run, RunStop>) -> RunStop? {
            if case .failure(let stop) = begun { stop } else { nil }
        }
        let (world, driver, recorder) = try await Self.playing([:])
        driver.link?.lost()
        world.events = []
        let putUp = world.begun.count

        XCTAssertEqual([RunKind.delete, .protecting(true), .protecting(false)].map { whyNot(driver.beginRun($0)) },
                       Array(repeating: .said(RecorderDriver.notConnected), count: 3))
        XCTAssertNil(whyNot(driver.beginRun(.scanning)), "a scan was turned away for a recorder known to be away")
        expectEqual(await recorder.actions, [], "something was asked of a recorder known to be away")
        XCTAssertEqual(world.events, [], "something was sent or told as a run was begun")
        XCTAssertEqual(world.begun.count, putUp, "a line went up as a run was begun")
        XCTAssertEqual(world.problem, Self.left, "something was said on the line as a run was begun")
        XCTAssertTrue(driver.link?.client != nil, "the client went with the recorder: not that door alone")
    }

    /// A run that deletes or protects begins only on a client that has heard which recorder answers it. After a
    /// reconnect the recorder answered busy with somebody else as it was asked who it is, the app is connected
    /// from the attach before, beside a client that never heard: no such run begins, nothing is asked, the line
    /// an earlier failure left stays, and why is that the app is not connected. A scan begins all the same, as
    /// with the recorder known to be away.
    ///
    /// And a run holds no client of its own. Ended once the link has let go of the recorder, and with it of the
    /// client, a run that deleted something reads no free space: there is nobody in hand to ask, and whoever
    /// answers at the address now is not the recorder the run was about.
    func testARunBeginsOnlyOnAClientThatHasHeardWhichRecorderAnswersAndHoldsNoneOfItsOwn() async throws {
        func whyNot(_ begun: Result<Run, RunStop>) -> RunStop? {
            if case .failure(let stop) = begun { stop } else { nil }
        }
        let (world, driver, recorder) = try await Self.playing([:])
        let link = try XCTUnwrap(driver.link)
        let begun = try driver.beginRun(.delete).get()

        await recorder.beBusyWhenAskedWhoItIs()
        await link.connect()
        XCTAssertTrue(link.session.connected, "the attach before was meant to stand")
        XCTAssertFalse(link.clientIsAttached, "the reconnect's client was meant not to have heard who answers")
        await recorder.forget()
        world.events = []
        world.problem = Self.left
        let putUp = world.begun.count
        XCTAssertEqual([RunKind.delete, .protecting(true), .protecting(false)].map { whyNot(driver.beginRun($0)) },
                       Array(repeating: .said(RecorderDriver.notConnected), count: 3))
        XCTAssertNil(whyNot(driver.beginRun(.scanning)), "a scan was turned away at a door of a write")
        expectEqual(await recorder.actions, [], "something was asked as a run was begun")
        XCTAssertEqual(world.events, [], "something was sent or told as a run was begun")
        XCTAssertEqual(world.begun.count, putUp, "a line went up as a run was begun")
        XCTAssertEqual(world.problem, Self.left, "something was said on the line as a run was begun")

        link.forgetTheDevice()
        await driver.end(begun, deleted: 1, stopped: nil)
        expectEqual(await recorder.actions, [], "the free space was asked for a run whose recorder was let go of")
    }

    /// What a run stopped before a recording hands back, for its job to show as why, nothing having been asked
    /// about any recording.
    ///
    /// At a door the line of what went wrong is left as it was, and why is that the app is not connected. So it
    /// is with the recorder known to be away, whatever lost it and whatever stands on the line -- what an earlier
    /// operation left there, or what a check that met silence said -- and on a client that has not heard which
    /// recorder answers, after a reconnect the recorder answered busy, for a scan as for a run that writes. Nothing
    /// is asked at a door, not even who answers.
    ///
    /// Past the doors the run makes sure of the recorder itself. After a check that heard the recorder busy with
    /// somebody else as it was asked who it is, it asks again however lately the recorder answered: still busy,
    /// the run stops with what it heard, which goes on the line as well; saying which it is, the run goes on, and
    /// the next time asks nothing; silent, the run stops with what the check said of that silence on the line.
    func testARunTurnedAwayAtADoorLeavesTheLineAndOneStoppedByItsCheckSaysWhatThatCheckHeard() async throws {
        let notConnected = RunStop.said(RecorderDriver.notConnected)

        // Known to be away, lost by something that said nothing: the line as an earlier failure left it.
        let (world, driver, recorder) = try await Self.playing([:])
        let run = try driver.beginRun(.delete).get()
        driver.link?.lost()
        world.events = []
        expectEqual(await driver.mayGoOn(run), notConnected)
        XCTAssertEqual(world.problem, Self.left, "a run turned away at a door wrote on the line")
        expectEqual(await recorder.actions, [], "a recorder known to be away was asked")
        XCTAssertEqual(world.events, [], "something was sent or told for a recorder known to be away")

        // Known to be away, lost by a check that met silence and said so.
        let (dark, ofTheSilent, silent) = try await Self.playing([:])
        let stopped = try ofTheSilent.beginRun(.delete).get()
        await silent.sayNothingOfWhoItIs()
        let there = await ofTheSilent.link?.ensureUp(evenIfRecent: true)
        XCTAssertEqual(there, false, "the check was meant to meet silence")
        XCTAssertEqual(dark.problem, ofTheSilent.noAnswerLine, "the check was meant to say that nothing answered")
        await silent.forget()
        expectEqual(await ofTheSilent.mayGoOn(stopped), notConnected)
        XCTAssertEqual(dark.problem, ofTheSilent.noAnswerLine, "a run turned away at a door wrote on the line")
        expectEqual(await silent.actions, [], "a recorder known to be away was asked")

        // On a client that has not heard which recorder answers: a scan, which began before the reconnect.
        let (apart, ofTheUnheard, unheard) = try await Self.playing([:])
        let scan = try ofTheUnheard.beginRun(.scanning).get()
        await unheard.beBusyWhenAskedWhoItIs()
        await ofTheUnheard.link?.connect()
        XCTAssertTrue(ofTheUnheard.link?.session.connected == true, "the attach before was meant to stand")
        XCTAssertTrue(ofTheUnheard.link?.clientIsAttached == false,
                      "the reconnect was meant not to have heard who answers")
        await unheard.forget()
        apart.problem = Self.left
        expectEqual(await ofTheUnheard.mayGoOn(scan), notConnected)
        XCTAssertEqual(apart.problem, Self.left, "a run turned away at a door wrote on the line")
        expectEqual(await unheard.actions, [], "a client that never heard who answers was asked through")

        // After a check that heard the recorder busy: asked again, and still busy.
        let busy = RecorderError.busy(action: "description.xml").explanation
        let (heard, ofTheBusy, busyOne) = try await Self.playing([:])
        let held = try ofTheBusy.beginRun(.delete).get()
        await busyOne.beBusyWhenAskedWhoItIs()
        var up = await ofTheBusy.link?.ensureUp(evenIfRecent: true)
        XCTAssertEqual(up, true, "a recorder that answered busy was taken for gone")
        XCTAssertEqual(heard.problem, Self.left, "the recorder's check was meant to write nothing on the line")
        await busyOne.forget()
        expectEqual(await ofTheBusy.mayGoOn(held), .said(busy))
        XCTAssertEqual(heard.problem, busy, "what the check heard is not on the line")
        expectEqual(await busyOne.actions, Array(repeating: "description.xml", count: 3),
                    "the run did not ask again who answers, through the client's tries")

        // Free again: asked once more, and then no more.
        await busyOne.sayWhoItIs()
        await busyOne.forget()
        expectEqual(await ofTheBusy.mayGoOn(held), nil)
        expectEqual(await busyOne.actions, ["description.xml"], "the run after a busy check did not ask again")
        expectEqual(await ofTheBusy.mayGoOn(held), nil)
        expectEqual(await busyOne.actions, ["description.xml"],
                    "the run asked who answers though the recorder had just said")

        // Busy to a check once more, and then silent to the run's own ask.
        await busyOne.beBusyWhenAskedWhoItIs()
        up = await ofTheBusy.link?.ensureUp(evenIfRecent: true)
        XCTAssertEqual(up, true, "a recorder that answered busy was taken for gone")
        await busyOne.sayNothingOfWhoItIs()
        await busyOne.forget()
        expectEqual(await ofTheBusy.mayGoOn(held), .said(ofTheBusy.noAnswerLine))
        XCTAssertEqual(heard.problem, ofTheBusy.noAnswerLine)
        expectEqual(await busyOne.actions, ["description.xml"], "the run's own check asked more than who answers")
        XCTAssertTrue(ofTheBusy.link?.session.unreachable == true,
                      "silence to the run's check did not lose the recorder")
    }

    /// A check that heard a fault in place of the recorder saying which it is -- an answer that is no recorder's
    /// description -- keeps a run from going on as one that heard the recorder busy does. The check takes the
    /// address for one that answered and writes nothing on the line; the run then asks who answers itself,
    /// however lately the recorder answered, hears the fault again, and stops with what it heard, which goes on the
    /// line as well, the recorder kept. Once the recorder says which it is, the run goes on.
    func testARunAfterACheckThatHeardAFaultAsksAgainAndStopsWithWhatItHeard() async throws {
        let fault = RecorderError.notARecorder(host: Stub.host).explanation
        let (world, driver, recorder) = try await Self.playing([:])
        let link = try XCTUnwrap(driver.link)
        let run = try driver.beginRun(.delete).get()
        await recorder.faultWhenAskedWhoItIs()
        expectTrue(await link.ensureUp(evenIfRecent: true), "something that answered was taken for gone")
        XCTAssertEqual(world.problem, Self.left, "the recorder's check was meant to write nothing on the line")
        await recorder.forget()

        expectEqual(await driver.mayGoOn(run), .said(fault))
        XCTAssertEqual(world.problem, fault, "what the check heard is not on the line")
        expectEqual(await recorder.actions, ["description.xml"],
                    "the run did not ask again who answers after a check that heard a fault, or asked more")
        XCTAssertTrue(link.session.connected, "a recorder that answered with a fault was let go of")
        XCTAssertFalse(link.session.unreachable, "a recorder that answered with a fault was lost")

        await recorder.sayWhoItIs()
        await recorder.forget()
        expectEqual(await driver.mayGoOn(run), nil)
        expectEqual(await recorder.actions, ["description.xml"])
    }

    /// A recording of a run is asked for as a single write is. After a check that heard the recorder busy with
    /// somebody else as it was asked who it is, the run asks who answers again before anything of the recording
    /// is sent, hears the same, and stops with what it heard, which goes on the line: not the delete, and not the
    /// question a delete asks first either, on whose answer the delete rests; not a protect; and not a scan's
    /// text, which is kept for good. Nothing is asked but who answers, through the client's tries. And with the
    /// recorder known to be away nothing is asked at all: the run stops with what the check before the request
    /// said on the line.
    ///
    /// Each is asked for here with nothing having asked first whether the run may go on, as no caller does:
    /// what stops the run is what the recording's own request came to, read as a stop and not as a recording
    /// passed over.
    func testNothingOfARecordingOfARunIsSentAfterACheckThatHeardTheRecorderBusy() async throws {
        let (world, driver, recorder) = try await Self.playing([
            "X_GetTitleDetail": [Stub.soap("X_GetTitleDetail", result: "<detail/>")],
            "X_DeleteTitle": [Stub.soap("X_DeleteTitle")], "X_UpdateTitle": [Stub.soap("X_UpdateTitle")],
        ])
        let title = try await Self.title()
        let deleting = try driver.beginRun(.delete).get()
        let protecting = try driver.beginRun(.protecting(true)).get()
        let scanning = try driver.beginRun(.scanning).get()
        await recorder.beBusyWhenAskedWhoItIs()
        let up = await driver.link?.ensureUp(evenIfRecent: true)
        XCTAssertEqual(up, true, "a recorder that answered busy was taken for gone")

        let busy = RecorderError.busy(action: "description.xml").explanation
        let asksWhoAnswers = Array(repeating: "description.xml", count: 3)
        await recorder.forget()
        expectEqual(await driver.delete(title, in: deleting), .stopped(.said(busy)))
        expectEqual(await recorder.actions, asksWhoAnswers,
                    "a recording was asked about after a check that heard the recorder busy, or the run did not ask")
        XCTAssertEqual(world.problem, busy, "what the check heard is not on the line")

        await recorder.forget()
        world.problem = Self.left
        expectEqual(await driver.protect(title, true, in: protecting), .stopped(.said(busy)))
        expectEqual(await recorder.actions, asksWhoAnswers,
                    "a protect was sent after a check that heard the recorder busy")
        XCTAssertEqual(world.problem, busy, "what the check heard is not on the line")

        await recorder.forget()
        world.problem = Self.left
        expectEqual(await driver.text(of: title, in: scanning), .stopped(.said(busy)))
        expectEqual(await recorder.actions, asksWhoAnswers,
                    "a text was read after a check that heard the recorder busy")
        XCTAssertEqual(world.problem, busy, "what the check heard is not on the line")

        // The recorder known to be away: the check before the request says no, and why.
        driver.link?.lost()
        await recorder.forget()
        world.problem = Self.left
        expectEqual(await driver.delete(title, in: deleting), .stopped(.said(RecorderDriver.notConnected)))
        expectEqual(await driver.text(of: title, in: scanning), .stopped(.said(RecorderDriver.notConnected)))
        expectEqual(await recorder.actions, [], "a recorder known to be away was asked")
        XCTAssertEqual(world.problem, RecorderDriver.notConnected)
    }

    /// Between the question a delete asks first and the delete itself, a check of the recorder that came in
    /// behind the question is heard out before the delete is handed over. The question is held at the recorder
    /// while a check is asked for, which waits its turn behind it; the question is then answered, and the check
    /// hears the recorder busy with somebody else as it asks who it is. The run stops with what was heard, which
    /// is on the line: the delete is not sent, and nothing is asked after the question but who answers.
    ///
    /// Two things stop it there, each of which would alone: the run asks again whether it may go on before
    /// the delete, and the delete is itself asked as a single write is, which waits for a check that is out and
    /// is not sent after one that heard something else. So how often the recorder is asked who answers is not
    /// looked at here.
    func testARunHearsOutACheckThatCameInBehindTheQuestionBeforeItSendsTheDelete() async throws {
        let (world, driver, recorder) = try await Self.playing([
            "X_GetTitleDetail": [Stub.soap("X_GetTitleDetail", result: "<detail/>")],
            "X_DeleteTitle": [Stub.soap("X_DeleteTitle")],
        ])
        let link = try XCTUnwrap(driver.link)
        let title = try await Self.title()
        let run = try driver.beginRun(.delete).get()
        await recorder.holdTheNext("X_GetTitleDetail")
        let deleting = Task { await driver.delete(title, in: run) }
        try await recorder.whenHeld()
        await recorder.beBusyWhenAskedWhoItIs()
        let check = Task { await link.ensureUp(evenIfRecent: true) }
        await eventually { link.wakeCheck != nil }
        XCTAssertNotNil(link.wakeCheck, "the check was meant to be out behind the question")
        await recorder.letGo()

        let busy = RecorderError.busy(action: "description.xml").explanation
        expectEqual(await deleting.value, .stopped(.said(busy)))
        expectEqual(await check.value, true, "a recorder that answered busy was taken for gone")
        let asked = await recorder.actions
        XCTAssertEqual(asked.first, "X_GetTitleDetail")
        XCTAssertEqual(Set(asked.dropFirst()), ["description.xml"],
                       "the delete was sent after a check that heard the recorder busy: \(asked)")
        XCTAssertEqual(world.problem, busy, "what the check heard is not on the line")
    }

    /// A run that has heard a check out asks who answers for itself, as it does after any check that heard
    /// something in the recorder's place: however lately the recorder answered. A check is out, its ask of who
    /// answers held at the recorder, as a run of each kind is asked whether it may go on, so that the run is
    /// waiting for that check as it ends; and the check then hears the recorder busy with somebody else,
    /// through the client's tries. The run is not handed that check's answer again in place of its own ask.
    /// With the recorder free by then, it hears the recorder say which it is and goes on, nothing written on
    /// the line; with the recorder busy still, it hears so itself, through its own tries, and stops with what
    /// it heard, which goes on the line.
    func testARunThatHeardACheckOutAsksAgainWhoAnswersAfterOneThatHeardTheRecorderBusy() async throws {
        let busy = RecorderError.busy(action: "description.xml").explanation
        for kind in [RunKind.delete, .protecting(true), .scanning] {
            for freeAgain in [true, false] {
                let what = "\(kind), the recorder \(freeAgain ? "free again" : "busy still")"
                let (world, driver, link) = try Self.linked()
                let recorder = try XCTUnwrap(world.devices[Stub.host] as? ScriptedRecorder)
                Self.links.append(link)
                await link.connect()
                XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
                let run = try driver.beginRun(kind).get()
                world.problem = Self.left
                world.events = []

                await recorder.hold()
                addTeardownBlock { await recorder.letGo() }
                let check = Task { await link.ensureUp(evenIfRecent: true) }
                try await Self.whenHeld(recorder)
                XCTAssertNotNil(link.wakeCheck, "the check was meant to be out: \(what)")
                let noted = Noted()
                let asking = Task {
                    noted.begun = true
                    return await driver.mayGoOn(run)
                }
                await eventually { noted.begun }
                XCTAssertTrue(noted.begun, "the run was meant to be waiting for the check: \(what)")
                // Busy to the check, through both tries after the first; and then free, or busy still.
                if freeAgain {
                    await recorder.answerNext(.busy, .busy, .busy)
                } else {
                    await recorder.answer(.busy)
                }
                await recorder.letGo()

                expectEqual(await check.value, true, "a recorder that answered busy was taken for gone: \(what)")
                expectEqual(await asking.value, freeAgain ? nil : .said(busy), what)
                XCTAssertEqual(world.count("ask description.xml"), freeAgain ? 4 : 6,
                               "the run was meant to ask who answers itself, after the check's three: \(what)")
                XCTAssertEqual(world.problem, freeAgain ? Self.left : busy, what)
                XCTAssertEqual(link.checksAgain, !freeAgain, what)
            }
        }
    }

    /// A run is for the recorder it began with. Once another recorder has described itself at the address and
    /// been taken up -- the link asks through a client that has heard the newcomer, and is connected to it --
    /// nothing of a run begun before goes to it: asked whether it may go on, a bulk delete, a bulk protect and a
    /// scan each stop, saying that another recorder answered; a recording handed to the run all the same is
    /// neither asked about nor sent; and the free space is not read as the run ends. Nothing is asked of either
    /// recorder, nothing is written on the line, which is the newcomer's, and the newcomer is not lost. A run
    /// begun with the newcomer goes.
    ///
    /// With no recorder in hand since -- the app let go of the one the run began with and has taken up no other
    /// -- the run stops the same way, and says what whatever let go of the recorder left on the line, or that
    /// another recorder answered where the line holds nothing.
    func testNothingOfARunGoesToARecorderThatTookThePlaceOfTheOneItBeganWith() async throws {
        let answers = [
            "X_GetTitleDetail": [Stub.soap("X_GetTitleDetail", result: "<detail><summary>あらすじ</summary></detail>")],
            "X_DeleteTitle": [Stub.soap("X_DeleteTitle")], "X_UpdateTitle": [Stub.soap("X_UpdateTitle")],
        ]
        let (world, driver, first) = try await Self.playing(answers)
        let link = try XCTUnwrap(driver.link)
        let title = try await Self.title()
        let deleting = try driver.beginRun(.delete).get()
        let protecting = try driver.beginRun(.protecting(true)).get()
        let scanning = try driver.beginRun(.scanning).get()

        let newcomer = try PlayingRecorder(answers, udn: Self.anotherUDN)
        world.devices[Stub.host] = newcomer
        await link.connect()
        XCTAssertTrue(link.session.connected && link.clientIsAttached, world.problem ?? "no reason given")
        XCTAssertEqual(link.session.info?.udn, Self.anotherUDN, "the newcomer was meant to be taken up")
        await newcomer.forget()
        world.events = []
        world.problem = Self.left

        let another = RunStop.said(RecorderDriver.anotherAnswered)
        for run in [deleting, protecting, scanning] {
            expectEqual(await driver.mayGoOn(run), another)
        }
        expectEqual(await driver.delete(title, in: deleting), .stopped(another))
        expectEqual(await driver.protect(title, true, in: protecting), .stopped(another))
        expectEqual(await driver.text(of: title, in: scanning), .stopped(another))
        await driver.end(deleting, deleted: 1, stopped: nil)
        expectEqual(await newcomer.actions, [], "something of a run went to a recorder it did not begin with")
        expectEqual(await first.actions, [], "something of a run went to the recorder let go of")
        XCTAssertEqual(world.problem, Self.left, "a run stopped for its recorder wrote on the newcomer's line")
        XCTAssertEqual(world.events, [], "something was sent or told for a run stopped for its recorder")
        XCTAssertTrue(link.session.connected, "a run stopped for its recorder lost the newcomer")

        let begunSince = try driver.beginRun(.delete).get()
        expectEqual(await driver.mayGoOn(begunSince), nil)
        expectEqual(await driver.delete(title, in: begunSince), .done)
        expectEqual(await newcomer.actions, ["X_GetTitleDetail", "X_DeleteTitle"])

        // No recorder in hand since.
        link.forgetTheDevice()
        await newcomer.forget()
        world.problem = "why the app let go of the recorder"
        expectEqual(await driver.mayGoOn(begunSince), .said("why the app let go of the recorder"))
        expectEqual(await driver.delete(title, in: begunSince), .stopped(.said("why the app let go of the recorder")))
        XCTAssertEqual(world.problem, "why the app let go of the recorder")
        world.problem = nil
        expectEqual(await driver.mayGoOn(begunSince), another)
        XCTAssertNil(world.problem, "a run stopped for its recorder wrote on the line")
        expectEqual(await newcomer.actions, [], "something of a run went to an address the app had let go of")
    }

    /// What comes back for a run once its recorder has been let go of is not the run's. A request is held at the
    /// recorder the run began with while another describes itself at the address on a connect, whose client is
    /// another one; then the held request is answered. The run stops there, saying that another recorder
    /// answered, whatever the answer: a scan's text is not handed back to be kept, a delete taken is not handed
    /// back as done, a delete refused not as a recording passed over, and a question answered "no such
    /// recording" not as a recording gone, which would take a row out of a list that is the newcomer's by then.
    /// Nothing is written on the newcomer's line.
    ///
    /// Silence across the let-go still stops the run as silence and loses nobody. And the free space read as a
    /// run ends, answered across the let-go, is not kept: what the session shows is the newcomer's.
    ///
    /// Silence on a protect is said on the line all the same, as a single protect's is: what was sent may have
    /// arrived, whatever became of the recorder. On the question a delete asks first, which changes nothing, it
    /// is not said: the line is the newcomer's.
    func testWhatComesBackForARunOnceItsRecorderWasLetGoOfIsNotTheRuns() async throws {
        let read = Stub.soap("X_GetTitleDetail", result: "<detail><summary>あらすじ</summary></detail>")
        let another = RunStop.said(RecorderDriver.anotherAnswered)
        let title = try await Self.title()
        let unprotected = try await Self.title(protected: false)

        /// Asks `something` of a run of `kind` on a recorder that answers as `answers` say, holds the request for
        /// `held` there, has another recorder taken up at the address meanwhile, and lets the request go.
        func acrossALetGo<T: Sendable>(
            _ kind: RunKind, _ answers: [String: [HTTPResponse]], silentTo silent: Set<String> = [],
            holding held: String, _ something: @escaping @MainActor (RecorderDriver, Run) async -> T
        ) async throws -> (came: T, world: LinkWorld, link: DeviceLink) {
            let (world, driver, first) = try await Self.playing(answers, silentTo: silent)
            let link = try XCTUnwrap(driver.link)
            let run = try driver.beginRun(kind).get()
            await first.holdTheNext(held)
            let asking = Task { await something(driver, run) }
            try await first.whenHeld()
            world.devices[Stub.host] = try PlayingRecorder(["X_HDLnkGetRecordDestinationInfo": [Self.space(free: 20)]],
                                                           udn: Self.anotherUDN)
            await link.connect()
            XCTAssertTrue(link.session.connected && link.clientIsAttached, world.problem ?? "no reason given")
            world.problem = Self.left
            await first.letGo()
            return (await asking.value, world, link)
        }

        let text = try await acrossALetGo(.scanning, ["X_GetTitleDetail": [read]], holding: "X_GetTitleDetail") {
            await $0.text(of: title, in: $1)
        }
        XCTAssertEqual(text.came, .stopped(another), "a text read for the recorder let go of was handed back")
        XCTAssertEqual(text.world.problem, Self.left, "an answer across a let-go wrote on the newcomer's line")

        let deleted = Stub.soap("X_DeleteTitle")
        let taken = try await acrossALetGo(.delete, ["X_GetTitleDetail": [read], "X_DeleteTitle": [deleted]],
                                           holding: "X_DeleteTitle") { await $0.delete(title, in: $1) }
        XCTAssertEqual(taken.came, .stopped(another), "a delete answered across a let-go was handed back as done")

        let fault = Stub.fault("402")
        let refused = try await acrossALetGo(.delete, ["X_GetTitleDetail": [read], "X_DeleteTitle": [fault]],
                                             holding: "X_DeleteTitle") { await $0.delete(title, in: $1) }
        XCTAssertEqual(refused.came, .stopped(another), "a refusal across a let-go passed the recording over")

        let gone = try await acrossALetGo(.delete, ["X_GetTitleDetail": [Stub.fault("820")]],
                                          holding: "X_GetTitleDetail") { await $0.delete(title, in: $1) }
        XCTAssertEqual(gone.came, .stopped(another), "a recording was taken for gone on an answer across a let-go")

        let silent = try await acrossALetGo(.protecting(true), [:], silentTo: ["X_UpdateTitle"],
                                            holding: "X_UpdateTitle") { await $0.protect(unprotected, true, in: $1) }
        XCTAssertEqual(silent.came, .stopped(.silent(afterSending: true)))
        XCTAssertTrue(silent.link.session.connected, "silence met across a let-go lost the newcomer")
        XCTAssertEqual(silent.world.problem, RecorderDriver.mayHaveArrived,
                       "silence on a protect across a let-go is not said: it may have arrived")

        let unasked = try await acrossALetGo(.delete, [:], silentTo: ["X_GetTitleDetail"],
                                             holding: "X_GetTitleDetail") { await $0.delete(title, in: $1) }
        XCTAssertEqual(unasked.came, .stopped(.silent(afterSending: false)))
        XCTAssertTrue(unasked.link.session.connected, "silence met across a let-go lost the newcomer")
        XCTAssertEqual(unasked.world.problem, Self.left,
                       "silence on a question across a let-go wrote on the newcomer's line")

        let ended = try await acrossALetGo(.delete, ["X_HDLnkGetRecordDestinationInfo": [Self.space(free: 10)]],
                                           holding: "X_HDLnkGetRecordDestinationInfo") {
            await $0.end($1, deleted: 1, stopped: nil)
        }
        XCTAssertEqual(ended.link.facts.storage?.free, 20,
                       "the free space of the recorder let go of is shown as the newcomer's")
    }

    /// The free space is read as a run ends only after a bulk delete that deleted something and that nothing
    /// stopped on the recorder's account, as it is read after a single delete: what the recorder says is kept
    /// for the screens, and the line of what went wrong is left as it was. Nothing is asked after a run that
    /// deleted nothing; after one that was stopped, whatever it had deleted, turned away or by silence; after a
    /// bulk protect or a scan; or of a recorder known to be away.
    ///
    /// A recorder that will not say leaves the free space unknown and is not lost for it. Silence is said on the
    /// line as any read's is, and loses the recorder.
    func testTheFreeSpaceIsReadAsARunEndsOnlyAfterADeleteThatNothingStopped() async throws {
        let space = "X_HDLnkGetRecordDestinationInfo"
        let (world, driver, recorder) = try await Self.playing([
            space: [Self.space(free: 10), Self.space(free: 30), Stub.fault("402")],
        ])
        let link = try XCTUnwrap(driver.link)
        XCTAssertEqual(link.facts.storage?.free, 10, "the connect was meant to read the free space")
        let deleting = try driver.beginRun(.delete).get()

        await driver.end(deleting, deleted: 0, stopped: nil)
        await driver.end(deleting, deleted: 2, stopped: .said(RecorderDriver.notConnected))
        await driver.end(deleting, deleted: 2, stopped: .silent(afterSending: true))
        await driver.end(deleting, deleted: 2, stopped: .silent(afterSending: false))
        await driver.end(try driver.beginRun(.protecting(true)).get(), deleted: 2, stopped: nil)
        await driver.end(try driver.beginRun(.scanning).get(), deleted: 2, stopped: nil)
        expectEqual(await recorder.actions, [],
                    "the free space was read after a run that deleted nothing, was stopped, or is no delete")
        XCTAssertEqual(link.facts.storage?.free, 10)

        await driver.end(deleting, deleted: 1, stopped: nil)
        expectEqual(await recorder.actions, [space], "the free space was not read once, after a run that deleted")
        XCTAssertEqual(link.facts.storage?.free, 30, "what the recorder said is not kept for the screens")
        XCTAssertEqual(world.problem, Self.left, "the free space read as a run ends wrote on the line, or cleared it")

        // A recorder that will not say.
        await driver.end(deleting, deleted: 1, stopped: nil)
        XCTAssertNil(link.facts.storage, "the free space the recorder would not say is still shown as it was")
        XCTAssertTrue(link.session.connected, "a recorder that would not say its free space was lost")
        XCTAssertEqual(world.problem, Self.left, "a refusal to say the free space is said on the line")

        // Silence.
        await recorder.sayNothing(to: space)
        await recorder.forget()
        await driver.end(deleting, deleted: 1, stopped: nil)
        expectEqual(await recorder.actions, [space])
        XCTAssertEqual(world.problem, RecorderError.transport("").explanation,
                       "silence on the free space as a run ends is not said on the line")
        XCTAssertTrue(link.session.unreachable, "silence on the free space did not lose the recorder")

        // Known to be away.
        await recorder.forget()
        await driver.end(deleting, deleted: 1, stopped: nil)
        expectEqual(await recorder.actions, [], "the free space was asked of a recorder known to be away")
    }

    /// The free space is read only where a check of the recorder made then would have nothing to ask, whoever
    /// asks for it -- the end of a run, a single delete, the list of recordings -- since that read makes no
    /// check of its own. Beside a check that is out, here waiting its turn behind a question held at the
    /// recorder, nothing is asked: the read would have waited behind the check's ask and gone whatever that
    /// heard. After a check that heard the recorder busy with somebody else nothing is asked, and the line is
    /// left as it was. What the session holds stays as it was last read, and once the recorder has said which it
    /// is again, the next that asks reads it.
    ///
    /// A single delete, and the list, with a check behind its request that hears the recorder busy, goes
    /// through all the same -- the row taken out, the list handed over -- and no free space is asked for after
    /// it. And on a client the recorder has not answered yet, put in hand here as a connect puts its own in
    /// hand before its first ask, nothing is asked: there is no answer to go by.
    func testTheFreeSpaceIsReadOnlyWhereACheckWouldHaveNothingToAsk() async throws {
        let space = "X_HDLnkGetRecordDestinationInfo"
        let listed = "<xsrs>" + Self.listed("0x1", protected: false, recording: false) + "</xsrs>"
        let (world, driver, recorder) = try await Self.playing([
            space: [Self.space(free: 10), Self.space(free: 30)],
            "X_GetTitleDetail": [Stub.soap("X_GetTitleDetail", result: "<detail/>")],
            "X_DeleteTitle": [Stub.soap("X_DeleteTitle")],
            "X_GetTitleList": [Stub.soap("X_GetTitleList", result: listed, totalMatches: 1)],
        ])
        let link = try XCTUnwrap(driver.link)
        let title = try await Self.title()
        let run = try driver.beginRun(.delete).get()
        let noted = Noted()
        XCTAssertEqual(link.facts.storage?.free, 10, "the connect was meant to read the free space")

        // Beside a check that is out, its ask waiting its turn behind a question held at the recorder.
        await recorder.holdTheNext("X_GetTitleDetail")
        let asking = Task { await driver.detail(of: title) }
        try await recorder.whenHeld()
        let check = Task { await link.ensureUp(evenIfRecent: true) }
        await eventually { link.wakeCheck != nil }
        XCTAssertNotNil(link.wakeCheck, "the check was meant to be out behind the question")
        let ending = Task {
            await driver.end(run, deleted: 1, stopped: nil)
            noted.back = true
        }
        await eventually { noted.back }
        await recorder.letGo()
        _ = await asking.value
        await ending.value
        expectEqual(await check.value, true, "the recorder was meant to say which it is")
        expectEqual(await recorder.actions, ["X_GetTitleDetail", "description.xml"],
                    "the free space was asked for beside a check that was out")
        XCTAssertEqual(link.facts.storage?.free, 10, "the free space kept is not as it was last read")

        // After a check that heard the recorder busy with somebody else.
        await recorder.beBusyWhenAskedWhoItIs()
        var up = await link.ensureUp(evenIfRecent: true)
        XCTAssertTrue(up, "a recorder that answered busy was taken for gone")
        await recorder.forget()
        await driver.end(run, deleted: 1, stopped: nil)
        expectEqual(await recorder.actions, [],
                    "the free space was asked for after a check that heard the recorder busy")
        XCTAssertEqual(link.facts.storage?.free, 10, "the free space kept is not as it was last read")
        XCTAssertEqual(world.problem, Self.left, "a free space not asked for wrote on the line")

        // The recorder says which it is again: read, and kept.
        await recorder.sayWhoItIs()
        up = await link.ensureUp(evenIfRecent: true)
        XCTAssertTrue(up, "the recorder was meant to say which it is again")
        await recorder.forget()
        await driver.end(run, deleted: 1, stopped: nil)
        expectEqual(await recorder.actions, [space], "the free space was not read once nothing was in the way")
        XCTAssertEqual(link.facts.storage?.free, 30)

        // A single delete, with a check behind it that hears the recorder busy.
        await recorder.forget()
        await recorder.holdTheNext("X_DeleteTitle")
        let deleting = Task { await driver.delete(title) { noted.rowsTakenOut += 1 } }
        try await recorder.whenHeld()
        await recorder.beBusyWhenAskedWhoItIs()
        var behind = Task { await link.ensureUp(evenIfRecent: true) }
        await eventually { link.wakeCheck != nil }
        XCTAssertNotNil(link.wakeCheck, "the check was meant to be out behind the delete")
        await recorder.letGo()
        let deleted = await deleting.value
        expectEqual(await behind.value, true, "a recorder that answered busy was taken for gone")
        XCTAssertEqual(deleted.altered, .done(saying: nil), "a check that came in behind a delete failed it")
        XCTAssertEqual(noted.rowsTakenOut, 1, "the row of a delete that went through was not taken out")
        var asked = await recorder.actions
        XCTAssertEqual(Array(asked.prefix(2)), ["X_GetTitleDetail", "X_DeleteTitle"],
                       "a single delete asks whether the recording is still there first")
        XCTAssertEqual(Set(asked.dropFirst(2)), ["description.xml"],
                       "the free space was asked for after a delete, behind a check that heard busy: \(asked)")
        XCTAssertEqual(link.facts.storage?.free, 30, "the free space kept is not as it was last read")

        // The list, the same.
        await recorder.sayWhoItIs()
        up = await link.ensureUp(evenIfRecent: true)
        XCTAssertTrue(up, "the recorder was meant to say which it is again")
        await recorder.forget()
        await recorder.holdTheNext("X_GetTitleList")
        let reading = Task { await driver.titles { list, _ in noted.list = list.map(\.id) } }
        try await recorder.whenHeld()
        await recorder.beBusyWhenAskedWhoItIs()
        behind = Task { await link.ensureUp(evenIfRecent: true) }
        await eventually { link.wakeCheck != nil }
        XCTAssertNotNil(link.wakeCheck, "the check was meant to be out behind the list")
        await recorder.letGo()
        expectEqual(await reading.value, true, "a check that came in behind the list failed its read")
        expectEqual(await behind.value, true, "a recorder that answered busy was taken for gone")
        XCTAssertEqual(noted.list, ["0x1"], "the list read was not handed over")
        asked = await recorder.actions
        XCTAssertEqual(asked.first, "X_GetTitleList")
        XCTAssertEqual(Set(asked.dropFirst()), ["description.xml"],
                       "the free space was asked for with the list, behind a check that heard busy: \(asked)")
        XCTAssertEqual(link.facts.storage?.free, 30, "the free space kept is not as it was last read")

        // On a client the recorder has not answered yet.
        await recorder.sayWhoItIs()
        up = await link.ensureUp(evenIfRecent: true)
        XCTAssertTrue(up, "the recorder was meant to say which it is again")
        link.client = RecorderClient(host: Stub.host, transport: recorder)
        await recorder.forget()
        await driver.end(run, deleted: 1, stopped: nil)
        expectEqual(await recorder.actions, [],
                    "the free space was asked for on a client the recorder has not answered")
        XCTAssertEqual(link.facts.storage?.free, 30)
    }

    // MARK: - one recording of a run

    // The decisions a run makes about each recording. The recorder's traps are the point: it refuses a protected
    // recording, it refuses one it is still writing to, and it answers success for one it no longer has.

    /// A recording in progress: the recorder answers a bare HTTP 500, so nothing is sent at all.
    func testARecordingInProgressIsPassedOverWithoutAskingTheRecorder() async throws {
        let (run, driver, recorder) = try await Self.running(.delete, ["X_DeleteTitle": [Stub.soap("X_DeleteTitle")]])

        let came = await driver.delete(try await Self.title(recording: true), in: run)

        XCTAssertEqual(came, .passedOver(RecorderDriver.stillRecording))
        let sent = await recorder.actions.count
        XCTAssertEqual(sent, 0, "a recording in progress should not be sent to the recorder at all")
    }

    func testAProtectedRecordingIsPassedOverWithoutAskingTheRecorder() async throws {
        let (run, driver, recorder) = try await Self.running(.delete, ["X_DeleteTitle": [Stub.soap("X_DeleteTitle")]])

        let came = await driver.delete(try await Self.title(protected: true), in: run)

        let sent = await recorder.actions.count
        XCTAssertEqual(came, .passedOver(RecorderDriver.protectedCannotBeDeleted))
        XCTAssertEqual(sent, 0, "nothing should have been sent")
    }

    /// Whether a recording can be deleted is asked of one rule, wherever it is asked: over the four kinds of row
    /// -- neither flag, protected, still being recorded, both -- the sets of copies offer a recording for
    /// deleting exactly where a delete's door has nothing to say against it, and a run passes over each of the
    /// other three with that door's sentence, nothing asked. One both protected and being recorded is passed
    /// over as being recorded, which the door looks at first.
    func testTheSetsOfCopiesAndARunAskTheDeletesOwnDoorWhetherARecordingCanBeDeleted() async throws {
        let titles = try await Self.titles()
        let rows = [titles.idle, titles.protected, titles.recording, titles.protectedAndRecording]
        XCTAssertEqual(rows.map { Duplicates.deletable($0) }, [true, false, false, false])
        XCTAssertEqual(rows.map { Duplicates.deletable($0) }, rows.map { RecorderDriver.whyNot(deleting: $0, usb: nil) == nil })

        let (run, driver, recorder) = try await Self.running(.delete, ["X_DeleteTitle": [Stub.soap("X_DeleteTitle")]])
        var came: [ItemCame] = []
        for title in rows.dropFirst() { came.append(await driver.delete(title, in: run)) }
        XCTAssertEqual(came, rows.dropFirst().map { .passedOver(RecorderDriver.whyNot(deleting: $0, usb: nil) ?? "") })
        XCTAssertEqual(came.last, .passedOver(RecorderDriver.stillRecording))
        expectEqual(await recorder.actions, [], "a recording the door turns away was asked about, or sent")
    }

    /// A single delete asks whether the recording is still there first, as a run's does: the recorder answers
    /// success for an id it no longer has. Answered that it has no such recording (820), nothing is sent, the
    /// row is taken out of the list, and the result says it was deleted already, the question having gone
    /// through and cleared the line the request before left. Refused otherwise, or met by silence, nothing is
    /// sent, and the question's failure is said as a read's, on the line and in the result; the recordings are
    /// not to be read again, nothing having changed. Answered, the delete goes after it, once.
    func testASingleDeleteAsksWhetherTheRecordingIsStillThereFirst() async throws {
        let detail = Stub.soap("X_GetTitleDetail", result: "<detail><summary>あらすじ</summary></detail>")
        let title = try await Self.title()
        var kept = 0

        let (goneWorld, gone, goneRecorder) = try await Self.playing([
            "X_GetTitleDetail": [Stub.fault("820")], "X_DeleteTitle": [Stub.soap("X_DeleteTitle")],
        ])
        let wentAlready = await gone.delete(title) { kept += 1 }
        expectEqual(await goneRecorder.actions.filter { $0 == "X_DeleteTitle" }.count, 0,
                    "a recording the recorder no longer has was sent to be deleted")
        XCTAssertEqual(wentAlready.altered, .done(saying: ItemCame.gone.reason))
        XCTAssertEqual(wentAlready.altered, .done(saying: "すでに削除されています"))
        XCTAssertFalse(wentAlready.readAgain)
        XCTAssertEqual(kept, 1, "the row of a recording the recorder no longer has stayed in the list")
        XCTAssertNil(goneWorld.problem, "the question went through and left the line of the request before")
        expectEqual(await goneRecorder.actions, ["X_GetTitleDetail"])

        kept = 0
        let (faultWorld, faulting, faultRecorder) = try await Self.playing([
            "X_GetTitleDetail": [Stub.fault("402")], "X_DeleteTitle": [Stub.soap("X_DeleteTitle")],
        ])
        let refused = await faulting.delete(title) { kept += 1 }
        expectEqual(await faultRecorder.actions, ["X_GetTitleDetail"], "deleted without an answer to the question")
        let faulted = RecorderError.soap(action: "X_GetTitleDetail", status: 500, code: "402", body: "").explanation
        XCTAssertEqual(refused.altered, .notDone(faulted))
        XCTAssertEqual(faultWorld.problem, faulted)
        XCTAssertFalse(refused.readAgain)
        XCTAssertEqual(kept, 0)

        let (silentWorld, silent, silentRecorder) = try await Self.playing(
            ["X_DeleteTitle": [Stub.soap("X_DeleteTitle")]], silentTo: ["X_GetTitleDetail"])
        let unanswered = await silent.delete(title) { kept += 1 }
        expectEqual(await silentRecorder.actions, ["X_GetTitleDetail"], "deleted after silence on the question")
        XCTAssertEqual(unanswered.altered, .notDone(silent.noAnswerLine), "silence on the question is a read's")
        XCTAssertEqual(silentWorld.problem, silent.noAnswerLine)
        XCTAssertFalse(unanswered.readAgain, "nothing was sent, and the recordings are to be read again")
        XCTAssertTrue(silent.link?.session.unreachable == true, "silence on the question did not lose the recorder")
        XCTAssertEqual(kept, 0)

        let (answeredWorld, answered, answeredRecorder) = try await Self.playing([
            "X_GetTitleDetail": [detail], "X_DeleteTitle": [Stub.soap("X_DeleteTitle")],
        ])
        let deleted = await answered.delete(title) { kept += 1 }
        XCTAssertEqual(deleted.altered, .done(saying: nil))
        XCTAssertEqual(kept, 1)
        XCTAssertNil(answeredWorld.problem)
        expectEqual(Array(await answeredRecorder.actions.prefix(2)), ["X_GetTitleDetail", "X_DeleteTitle"])
        expectEqual(await answeredRecorder.actions.filter { $0 == "X_DeleteTitle" }.count, 1)
    }

    /// The lines of the recordings name the recorder in a home with a television saved beside it, as the
    /// television's name the television, and are bare in a home with the recorder alone: the list's read, a
    /// protect, its taking off and a delete, as the driver puts each up by what its host says.
    func testTheRecordingsLinesNameTheRecorderBesideATelevision() async throws {
        let detail = Stub.soap("X_GetTitleDetail", result: "<detail><summary>あらすじ</summary></detail>")
        let title = try await Self.title()
        let bare = [RecorderDriver.titlesLine, RecorderDriver.protectingLine, RecorderDriver.unprotectingLine,
                    RecorderDriver.deletingTitleLine]
        let named = bare.map { RecorderDriver.line($0, withATelevisionSaved: true) }
        for saved in [false, true] {
            let (world, driver, _) = try await Self.playing([
                "X_GetTitleList": [Stub.soap("X_GetTitleList", result: "<xsrs></xsrs>", totalMatches: 0)],
                "X_UpdateTitle": [Stub.soap("X_UpdateTitle")],
                "X_GetTitleDetail": [detail], "X_DeleteTitle": [Stub.soap("X_DeleteTitle")],
            ])
            world.televisionSaved = saved
            let before = world.begun.count
            expectTrue(await driver.titles { _, _ in })
            let protected = await driver.protect(title, true) {}
            XCTAssertEqual(protected.altered, .done(saying: nil))
            let unprotected = await driver.protect(title, false) {}
            XCTAssertEqual(unprotected.altered, .done(saying: nil))
            let deleted = await driver.delete(title) {}
            XCTAssertEqual(deleted.altered, .done(saying: nil))
            let begun = world.begun.dropFirst(before).filter { (bare + named).contains($0) }
            XCTAssertEqual(begun, saved ? named : bare, "saved: \(saved)")
        }
    }

    /// A single delete whose question is out as the recorder is let go of sends nothing, whatever the question is
    /// answered -- that the recording is there, a refusal, or nothing: the result says why (`whyLetGo`), the list
    /// is not touched, and nothing is said on the line, which is the newcomer's.
    func testASingleDeleteLetGoOfWhileItsQuestionIsOutSendsNothing() async throws {
        let detail = Stub.soap("X_GetTitleDetail", result: "<detail><summary>あらすじ</summary></detail>")
        for answer in ["answered", "refused", "silent"] {
            let (world, driver, recorder) = try await Self.playing([
                "X_GetTitleDetail": [answer == "refused" ? Stub.fault("402") : detail],
                "X_DeleteTitle": [Stub.soap("X_DeleteTitle")],
            ])
            let link = try XCTUnwrap(driver.link)
            let title = try await Self.title()
            var kept = 0
            await recorder.holdTheNext("X_GetTitleDetail")
            let deleting = Task { await driver.delete(title) { kept += 1 } }
            addTeardownBlock { await recorder.letGo() }
            try await recorder.whenHeld()
            link.forgetTheDevice()
            world.problem = nil
            if answer == "silent" { await recorder.sayNothing(to: "X_GetTitleDetail") }
            await recorder.letGo()
            let came = await deleting.value

            expectEqual(await recorder.actions.filter { $0 == "X_DeleteTitle" }.count, 0,
                        "a recording was deleted on a recorder let go of, the question \(answer)")
            XCTAssertEqual(came.altered, .notDone(RecorderDriver.anotherAnswered), "the question \(answer)")
            XCTAssertFalse(came.readAgain, "the question \(answer)")
            XCTAssertEqual(kept, 0, "the list was edited for a recorder let go of, the question \(answer)")
            XCTAssertNil(world.problem, "something was said on the newcomer's line, the question \(answer)")
        }
    }

    func testARecordingTheRecorderNoLongerHasIsNotAnError() async throws {
        let (run, driver, recorder) = try await Self.running(.delete, [
            "X_GetTitleDetail": [Stub.fault("820")], "X_DeleteTitle": [Stub.fault("820")],
        ])

        let came = await driver.delete(try await Self.title(), in: run)

        XCTAssertEqual(came, .gone)
        XCTAssertEqual(came.reason, ItemCame.alreadyGone, "the run's list of what was passed over says why")
        let bodies = await recorder.bodies
        guard bodies.count == 1 else {
            return XCTFail("it asked, and then knew better than to delete: \(bodies.count) requests")
        }
        XCTAssertTrue(bodies[0].contains("X_GetTitleDetail"), bodies[0])
    }

    func testDeletingAsksFirstAndThenDeletes() async throws {
        let (run, driver, recorder) = try await Self.running(.delete, [
            "X_GetTitleDetail": [Stub.soap("X_GetTitleDetail", result: "<detail><summary>あらすじ</summary></detail>")],
            "X_DeleteTitle": [Stub.soap("X_DeleteTitle")],
        ])

        let came = await driver.delete(try await Self.title(id: "0x0000010000034d78"), in: run)

        XCTAssertEqual(came, .done)
        let bodies = await recorder.bodies
        guard bodies.count == 2 else { return XCTFail("the question and the delete: \(bodies.count) requests") }
        XCTAssertTrue(bodies[1].contains("<TitleID>0x0000010000034d78</TitleID>"), bodies[1])
    }

    /// The delete is sent only once the question asked first has been answered. Turned down otherwise than as a
    /// recording the recorder no longer has -- with a fault, or busy with somebody else through every try the
    /// client makes -- nothing is known of whether the recording is still there, and the recorder would answer
    /// its delete as done either way: the recording is passed over with what the recorder said, and no delete
    /// is sent.
    func testARecordingThatCouldNotBeAskedAboutIsPassedOverAndNotSentToBeDeleted() async throws {
        let faulting = try await Self.running(.delete, [
            "X_GetTitleDetail": [Stub.fault("402")], "X_DeleteTitle": [Stub.soap("X_DeleteTitle")],
        ])
        let faulted = await faulting.driver.delete(try await Self.title(), in: faulting.run)
        XCTAssertEqual(faulted, .passedOver(RecorderError.soap(action: "X_GetTitleDetail", status: 500, code: "402",
                                                               body: "").explanation))
        expectEqual(await faulting.recorder.actions, ["X_GetTitleDetail"], "the delete was sent all the same")

        let busy = try await Self.running(.delete, [
            "X_GetTitleDetail": [HTTPResponse(statusCode: 503)], "X_DeleteTitle": [Stub.soap("X_DeleteTitle")],
        ])
        let turnedDown = await busy.driver.delete(try await Self.title(), in: busy.run)
        XCTAssertEqual(turnedDown, .passedOver(RecorderError.busy(action: "X_GetTitleDetail").explanation))
        expectEqual(await busy.recorder.actions, Array(repeating: "X_GetTitleDetail", count: 3),
                    "the delete was sent all the same, or the question not asked through its tries")
    }

    func testARefusedDeleteSaysWhyRatherThanStoppingTheRun() async throws {
        let (run, driver, _) = try await Self.running(.delete, [
            "X_GetTitleDetail": [Stub.soap("X_GetTitleDetail", result: "<detail/>")],
            "X_DeleteTitle": [Stub.fault("402")],
        ])

        let came = await driver.delete(try await Self.title(), in: run)

        XCTAssertEqual(came.reason?.contains("402"), true, came.reason ?? "-")
    }

    func testProtectingSendsOnlyWhenItWouldChangeSomething() async throws {
        let (run, driver, recorder) = try await Self.running(.protecting(true),
                                                             ["X_UpdateTitle": [Stub.soap("X_UpdateTitle")]])

        let already = await driver.protect(try await Self.title(protected: true), true, in: run)
        XCTAssertEqual(already, .passedOver("すでに保護されています"))
        let notProtected = await driver.protect(try await Self.title(protected: false), false, in: run)
        XCTAssertEqual(notProtected, .passedOver("保護されていません"))
        expectEqual(await recorder.actions.count, 0)

        expectEqual(await driver.protect(try await Self.title(id: "0x2", protected: false), true, in: run), .done)
        let bodies = await recorder.bodies
        guard bodies.count == 1 else { return XCTFail("the one protect: \(bodies.count) requests") }
        // the payload travels as a SOAP argument, so it arrives escaped
        XCTAssertTrue(bodies[0].contains("&lt;item id=&quot;0x2&quot;&gt;&lt;titleProtectFlag&gt;1&lt;"), bodies[0])
    }

    /// A recorder that has gone to sleep says nothing to the question asked first, and the delete is then
    /// not sent at all: it would only wait out the same silence, and the run has to stop rather than pass the
    /// recording over.
    func testSilenceBeforeTheDeleteStopsTheRunWithoutDeleting() async throws {
        let (run, driver, recorder) = try await Self.running(.delete, [:],
                                                             silentTo: ["X_GetTitleDetail", "X_DeleteTitle"])

        let came = await driver.delete(try await Self.title(), in: run)

        guard case .stopped(let stop) = came else {
            return XCTFail("silence should stop the run, not be turned into a recording passed over")
        }
        XCTAssertEqual(stop, .silent(afterSending: false))
        let bodies = await recorder.bodies
        guard bodies.count == 1 else { return XCTFail("the question alone: \(bodies.count) requests") }
        XCTAssertTrue(bodies[0].contains("X_GetTitleDetail"), bodies[0])
    }

    /// Silence on the delete itself stops the run too. Whether it arrived is unknown, which is why it must not
    /// come back as a recording passed over that the caller could take for "not deleted" -- or send again.
    func testSilenceOnTheDeleteStopsTheRunRatherThanPassingTheRecordingOver() async throws {
        let (run, driver, recorder) = try await Self.running(.delete, [
            "X_GetTitleDetail": [Stub.soap("X_GetTitleDetail", result: "<detail/>")],
        ], silentTo: ["X_DeleteTitle"])

        let came = await driver.delete(try await Self.title(), in: run)

        guard case .stopped(let stop) = came else {
            return XCTFail("silence should stop the run, not be turned into a recording passed over")
        }
        XCTAssertEqual(stop, .silent(afterSending: true))
        let sent = await recorder.actions.count
        XCTAssertEqual(sent, 2, "asked once and deleted once, and nothing sent again")
    }

    /// The duplicate scan keeps what it reads for good, so only an answer counts as read -- an empty text
    /// included, since some recordings come with none.
    func testTheTextIsReadAndAnEmptyOneIsAnAnswer() async throws {
        let described = try await Self.running(.scanning, [
            "X_GetTitleDetail": [Stub.soap("X_GetTitleDetail", result: "<detail><summary>あらすじ</summary></detail>")],
        ])
        expectEqual(await described.driver.text(of: try await Self.title(), in: described.run), .read("あらすじ"))

        let bare = try await Self.running(.scanning, [
            "X_GetTitleDetail": [Stub.soap("X_GetTitleDetail", result: "<detail/>")],
        ])
        expectEqual(await bare.driver.text(of: try await Self.title(), in: bare.run), .read(""))
    }

    func testARecordingTheRecorderNoLongerHasIsGoneRatherThanRead() async throws {
        let (run, driver, _) = try await Self.running(.scanning, ["X_GetTitleDetail": [Stub.fault("820")]])
        expectEqual(await driver.text(of: try await Self.title(), in: run), .gone)
    }

    /// A refusal is not a text. Kept as an empty one, it would be the same as every other failure's and make
    /// copies of recordings that are nothing alike.
    func testARefusedReadIsAFailureRatherThanAnEmptyText() async throws {
        let (run, driver, _) = try await Self.running(.scanning, ["X_GetTitleDetail": [Stub.fault("402")]])
        let came = await driver.text(of: try await Self.title(), in: run)
        guard case .failed(let reason) = came else { return XCTFail("\(came)") }
        XCTAssertTrue(reason.contains("402"), reason)
    }

    func testSilenceWhileReadingStopsTheScan() async throws {
        let (run, driver, _) = try await Self.running(.scanning, [:], silentTo: ["X_GetTitleDetail"])
        let came = await driver.text(of: try await Self.title(), in: run)
        guard case .stopped(let stop) = came else {
            return XCTFail("silence should stop the scan, not be turned into a failure to read")
        }
        XCTAssertEqual(stop, .silent(afterSending: false))
    }

    func testSilenceOnProtectingStopsTheRun() async throws {
        let (run, driver, recorder) = try await Self.running(.protecting(true), [:], silentTo: ["X_UpdateTitle"])

        let came = await driver.protect(try await Self.title(protected: false), true, in: run)

        guard case .stopped(let stop) = came else {
            return XCTFail("silence should stop the run, not be turned into a recording passed over")
        }
        XCTAssertEqual(stop, .silent(afterSending: true))
        expectEqual(await recorder.actions.count, 1)
    }

    /// A recording of a run comes and goes under whatever the line of what went wrong holds: done, passed over
    /// with what the recorder said, gone, or a text read, it neither clears the line nor writes on it -- a
    /// refusal is the run's to list beside that recording, and what an earlier operation left on the line is
    /// not a run's to take away.
    ///
    /// Silence is what stops the run, and is said there, once, through the link, as a single write's is, the
    /// recorder lost: after a delete or a protect, that it may have arrived; after the question a delete asks
    /// first and after a scan's text, which change nothing, what a read's silence says. The request that met it
    /// is not sent again, and nothing is asked after it.
    func testSilenceAtARecordingOfARunIsSaidOnTheLineAndAnAnswerLeavesTheLine() async throws {
        let read = Stub.soap("X_GetTitleDetail", result: "<detail><summary>あらすじ</summary></detail>")
        let title = try await Self.title()

        // Answered, whatever the answer.
        let (world, driver, _) = try await Self.playing([
            "X_GetTitleDetail": [read, Stub.fault("402"), Stub.fault("820"), read],
            "X_DeleteTitle": [Stub.soap("X_DeleteTitle"), Stub.fault("402")],
            "X_UpdateTitle": [Stub.soap("X_UpdateTitle"), Stub.fault("402")],
        ])
        let deleting = try driver.beginRun(.delete).get()
        let protecting = try driver.beginRun(.protecting(true)).get()
        let refusedToDelete = RecorderError.soap(action: "X_DeleteTitle", status: 500, code: "402", body: "")
        let refusedToSay = RecorderError.soap(action: "X_GetTitleDetail", status: 500, code: "402", body: "")
        let refusedToProtect = RecorderError.soap(action: "X_UpdateTitle", status: 500, code: "402", body: "")
        var lines: [String?] = []
        var came: [ItemCame] = []
        for _ in 0..<4 {
            came.append(await driver.delete(title, in: deleting))
            lines.append(world.problem)
        }
        for _ in 0..<2 {
            came.append(await driver.protect(title, true, in: protecting))
            lines.append(world.problem)
        }
        XCTAssertEqual(came, [.done, .passedOver(refusedToSay.explanation), .gone,
                              .passedOver(refusedToDelete.explanation), .done,
                              .passedOver(refusedToProtect.explanation)])
        expectEqual(await driver.text(of: title, in: try driver.beginRun(.scanning).get()), .read("あらすじ"))
        lines.append(world.problem)
        XCTAssertEqual(lines, Array(repeating: Self.left, count: 7),
                       "a recording of a run cleared the line, or wrote what the recorder said on it")
        XCTAssertTrue(driver.link?.session.connected == true)

        // Silence.
        let noAnswer = RecorderError.transport("").explanation
        let rows: [(what: String, kind: RunKind, silent: String, sent: [String], stop: RunStop, said: String)] = [
            ("the question a delete asks first", .delete, "X_GetTitleDetail", ["X_GetTitleDetail"],
             .silent(afterSending: false), noAnswer),
            ("a delete", .delete, "X_DeleteTitle", ["X_GetTitleDetail", "X_DeleteTitle"],
             .silent(afterSending: true), RecorderDriver.mayHaveArrived),
            ("a protect", .protecting(true), "X_UpdateTitle", ["X_UpdateTitle"],
             .silent(afterSending: true), RecorderDriver.mayHaveArrived),
            ("a scan's text", .scanning, "X_GetTitleDetail", ["X_GetTitleDetail"],
             .silent(afterSending: false), noAnswer),
        ]
        for row in rows {
            let (dark, driver, recorder) = try await Self.playing(["X_GetTitleDetail": [read]], silentTo: [row.silent])
            let run = try driver.beginRun(row.kind).get()
            var stop: RunStop?
            switch row.kind {
            case .delete:
                if case .stopped(let why) = await driver.delete(title, in: run) { stop = why }
            case .protecting(let on):
                if case .stopped(let why) = await driver.protect(title, on, in: run) { stop = why }
            case .scanning:
                if case .stopped(let why) = await driver.text(of: title, in: run) { stop = why }
            }
            XCTAssertEqual(stop, row.stop, "silence at \(row.what)")
            XCTAssertEqual(dark.problem, row.said, "silence at \(row.what) is not said on the line")
            XCTAssertTrue(driver.link?.session.unreachable == true, "silence at \(row.what) did not lose the recorder")
            expectEqual(await recorder.actions, row.sent,
                        "silence at \(row.what): sent again, or something asked after")
        }
    }

    /// A run of `kind` begun on a link of the test's own (`playing`), to a recorder that answers each action as
    /// `answers` says and says nothing at all to those of `silentTo`. The recorder has put down nothing yet.
    private static func running(_ kind: RunKind, _ answers: [String: [HTTPResponse]],
                                silentTo silent: Set<String> = []) async throws
        -> (run: Run, driver: RecorderDriver, recorder: PlayingRecorder) {
        let (_, driver, recorder) = try await playing(answers, silentTo: silent)
        return (try driver.beginRun(kind).get(), driver, recorder)
    }
}
