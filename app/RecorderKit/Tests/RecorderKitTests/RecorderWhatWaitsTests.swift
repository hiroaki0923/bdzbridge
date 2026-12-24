import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// What waits on the phone for the recorder, sent and deleted by the recorder's driver itself
/// (`RecorderDriver.refreshReservations`, `sendWhatWaits`, `resend`, `deleteWaiting`): what each asks the recorder,
/// the line on screen meanwhile, what the line of what went wrong holds, whether the recorder is lost, what is left
/// waiting on the phone and what is handed back -- alone, beside a check that heard the recorder busy, met silence
/// or woke it, and across another recorder's arrival. What a round for one row is read as, case by case, is held in
/// `OneRowTests`, and the round's own rules in `PendingQueueTests` and `ReasonWrittenMeanwhileTests`. On a link of
/// each test's own to a recorder that plays its answers (`PlayingRecorder`), or to one that keeps what it is sent
/// and can be woken (`ScriptedRecorder` with `RecorderReservations`), with a cache to keep what waits in. The host's
/// sending of what waits, which an attach and a pull-down ask for, is the driver's (`LinkWorld.onSendWhatWaits`).
@MainActor
final class RecorderWhatWaitsTests: XCTestCase {
    private static let list = "X_GetRecordScheduleList"
    private static let create = "X_CreateRecordSchedule"
    private static let whoItIs = "description.xml"
    /// A line an earlier operation left on the screen.
    private static let left = "left by the request before"
    private static let busy = RecorderError.busy(action: "description.xml").explanation
    private static let refusal = "前に断られた理由"

    // MARK: - pulling the list down

    /// Pulling the list down while the recorder can be written to has the host send what waits, as an attach has it
    /// (`LinkHost.sendWhatWaits`), and then reads the list, once, which is handed back. With nothing waiting, or
    /// nothing but a row turned down before, which waits for the reader, the list is all that is asked. A row that
    /// waits is sent in a round that opens with a read of the list, and the pull-down's read follows its create. One
    /// the recorder turns down with a reason of its own -- 831, a channel it cannot receive -- keeps that reason on
    /// the phone and says nothing on the line, which the pull-down's read clears, the recorder still connected. With
    /// nothing that can be written to -- the recorder never connected to -- a pull-down is a connect, and hands
    /// nothing back.
    func testPullingDownSendsWhatWaitsAndThenReadsTheList() async throws {
        let scene = try await connected(creates: [Stub.soap(Self.create), Stub.fault("831")])
        let (refused, goes, turnedDown) = (Self.row("サンプル劇場", 0x3121, reason: Self.refusal),
                                           Self.row("サンプル紀行", 0x3122, inHours: 25),
                                           Self.row("サンプル天気", 0x3123, inHours: 26))

        expectEqual(await scene.driver.refreshReservations(), [], "the list was not handed back")
        expectEqual(await scene.recorder.actions, [Self.list], "with nothing waiting, only the list is read")
        XCTAssertEqual(scene.sendings.rounds.count, 1, "the host was not asked to send what waits")

        try await scene.store.queue(refused)
        await scene.recorder.forget()
        _ = await scene.driver.refreshReservations()
        expectEqual(await scene.recorder.actions, [Self.list], "a row turned down before was sent, or read for")

        try await scene.store.queue(goes)
        await scene.recorder.forget()
        _ = await scene.driver.refreshReservations()
        expectEqual(await scene.recorder.actions, [Self.list, Self.create, Self.list])
        XCTAssertEqual(scene.sendings.rounds.last??.sent, [goes])
        expectEqual(try await scene.store.pendingReservations(), [refused], "what was sent still waits")

        try await scene.store.queue(turnedDown)
        await scene.recorder.forget()
        _ = await scene.driver.refreshReservations()
        expectEqual(await scene.recorder.actions, [Self.list, Self.create, Self.list])
        var kept = turnedDown
        kept.problem = Self.fault("831", Self.create)
        expectEqual(try await scene.store.pendingReservations(), [refused, kept], "the recorder's reason was not kept")
        XCTAssertEqual(scene.sendings.rounds.last??.refused.map(\.id), [turnedDown.id])
        XCTAssertNil(scene.world.problem, "the pull-down's read did not clear the line, or the refusal went there")
        XCTAssertTrue(scene.link.session.connected, "a refusal was taken for the recorder going")
        XCTAssertNil(scene.world.line)

        let away = try linked()
        expectNil(await away.driver.refreshReservations(), "a pull-down that had to connect handed a list back")
        XCTAssertEqual(away.world.begun.first, RecorderDriver.connectingLine, "the pull-down did not connect")
        XCTAssertTrue(away.link.session.connected, away.world.problem ?? "no reason given")
    }

    // MARK: - the line

    /// A pull-down's sending is under the sending's line from the read its round opens with through its create,
    /// and the pull-down's read after it is a read by itself, under the read's own line. A row sent again has the
    /// sending's line up from its check -- made at once after a check that heard the recorder busy, however lately
    /// it answered -- through its round to the read after its create, which has no line of its own: one line for
    /// the whole.
    func testASendingHasOneLineFromItsCheckToItsLastRead() async throws {
        let scene = try await connected()
        try await scene.store.queue(Self.row("サンプル紀行", 0x3122))
        var begun = scene.world.begun.count
        await scene.recorder.holdTheNext(Self.list)
        let pulling = Task { await scene.driver.refreshReservations() }
        let steps: [(held: String, next: String?, line: String)] = [
            ("the read the round opens with", Self.create, RecorderDriver.sendingLine),
            ("the create", Self.list, RecorderDriver.sendingLine),
            ("the pull-down's read", nil, RecorderDriver.readingLine),
        ]
        for (held, next, line) in steps {
            try await scene.recorder.whenHeld()
            XCTAssertEqual(scene.world.line, line, held)
            if let next { await scene.recorder.holdTheNext(next) }
            await scene.recorder.letGo()
        }
        _ = try await within(10, "the pull-down never came back") { await pulling.value }
        XCTAssertEqual(Array(scene.world.begun.dropFirst(begun)),
                       [RecorderDriver.sendingLine, RecorderDriver.readingLine])

        let row = Self.row("サンプル劇場", 0x3121, reason: Self.refusal)
        try await scene.store.queue(row)
        await scene.recorder.beBusyWhenAskedWhoItIs()
        expectTrue(await scene.link.ensureUp(evenIfRecent: true), "a recorder that answered busy was taken for gone")
        await scene.recorder.sayWhoItIs()
        await scene.recorder.forget()
        begun = scene.world.begun.count
        await scene.recorder.holdTheNext(Self.whoItIs)
        let asking = Task { await scene.driver.resend(row) }
        try await scene.recorder.whenHeld()
        XCTAssertEqual(scene.world.line, RecorderDriver.sendingLine, "the check before the sending showed no line")
        await scene.recorder.letGo()

        let came = try await within(10, "the row sent again never came back") { await asking.value }
        XCTAssertEqual(came.came, .made(saying: nil))
        expectEqual(await scene.recorder.actions, [Self.whoItIs, Self.list, Self.create, Self.list])
        XCTAssertEqual(Array(scene.world.begun.dropFirst(begun)), [RecorderDriver.sendingLine],
                       "the read after the row sent again had a line of its own")
        XCTAssertNil(scene.world.line)
    }

    // MARK: - silence at a create

    /// Silence at a create while a pull-down sends what waits: the recorder is lost and given up on, nothing more is
    /// sent or read -- the pull-down's read after the sending among it, nothing being handed back -- and the row is
    /// held for the reader with the sentence for it, which the line says. The same silence once another recorder
    /// has described itself on the client in hand while the create was out, the arrival having held the row for
    /// the recorder before: the silence is the recorder let go of's, nothing is said of it, the newcomer is neither
    /// lost nor given up on, and the row keeps the reason the arrival wrote.
    func testSilenceAtACreateLosesTheRecorderAndIsSaidUnlessAnotherHasAnswered() async throws {
        var scene = try await connected()
        var row = Self.row("サンプル紀行", 0x3122)
        try await scene.store.queue(row)
        await scene.recorder.sayNothing(to: Self.create)

        expectNil(await scene.driver.refreshReservations(), "a list was handed back after the create met silence")
        expectEqual(await scene.recorder.actions, [Self.list, Self.create], "something was asked after the silence")
        XCTAssertTrue(scene.link.session.gaveUp, "silence at the create did not lose the recorder")
        XCTAssertEqual(scene.world.problem, RecorderDriver.heldAfterSilence, "silence at the create was not said")
        (row.problem, row.hold) = (RecorderDriver.heldAfterSilence, .afterSilence)
        expectEqual(try await scene.store.pendingReservations(), [row], "the row is not held for the reader")
        XCTAssertNil(scene.world.line)

        scene = try await connected()
        row = Self.row("サンプル紀行", 0x3122)
        try await scene.store.queue(row)
        await scene.recorder.holdTheNext(Self.create)
        let sending = Task { await scene.driver.sendWhatWaits() }
        try await scene.recorder.whenHeld()
        try await arrives(on: scene)
        await scene.recorder.sayNothing(to: Self.create)
        await scene.recorder.letGo()

        let sent = try await within(10, "the sending never came back") { await sending.value }
        XCTAssertEqual(sent.round?.stopped, .silent(afterSending: true))
        XCTAssertEqual(scene.world.problem, Self.left, "the silence was said on the newcomer's line")
        XCTAssertFalse(scene.link.session.gaveUp, "silence for the recorder let go of gave the newcomer up")
        XCTAssertTrue(scene.link.session.connected, "silence for the recorder let go of lost the newcomer")
        (row.problem, row.hold) = (RecorderDriver.heldForAnotherRecorder, .forAnotherRecorder)
        expectEqual(try await scene.store.pendingReservations(), [row], "the reason the arrival wrote was written over")
    }

    // MARK: - a check that wakes the recorder

    /// A sending, and a row sent again, that join a check out whose probe meets silence, with a MAC kept: the
    /// recorder is woken, and what waits goes in the waking's attach, once the recorder has answered -- no create
    /// goes to a recorder that has said nothing since it dozed off the LAN. The sending finds nothing left to send
    /// after its check. The row sent again keeps its reason through the attach's sending, which sends the other
    /// row that waits, and goes in a round of its own after it, which makes it.
    func testASendingOrARowSentAgainWhoseCheckWakesTheRecorderSendsOnceItHasAnswered() async throws {
        for asker in ["a sending", "a row sent again"] {
            let scene = try await wakeable()
            let pressed = Self.row("サンプル劇場", 0x3121, reason: Self.refusal)
            let other = Self.row("サンプル紀行", 0x3122, inHours: 25)
            if asker == "a row sent again" { try await scene.store.queue(pressed) }
            try await scene.store.queue(other)
            await scene.recorder.hold()
            await scene.recorder.answerNext(.silence)
            let check = Task { await scene.link.ensureUp(evenIfRecent: true) }
            try await RecorderDriverBench.whenHeld(scene.recorder)
            let asking = Task { () -> (round: PendingQueue.Outcome?, came: Reserved?) in
                if asker == "a sending" { return (await scene.driver.sendWhatWaits().round, nil) }
                let sent = await scene.driver.resend(pressed)
                return (sent.round, sent.came)
            }
            await eventually { scene.world.line == RecorderDriver.sendingLine }
            XCTAssertEqual(scene.world.line, RecorderDriver.sendingLine, "\(asker): its line never went up")
            // Turns for it to have joined the check.
            await aThousandTurns()
            await scene.recorder.letGo()

            expectTrue(await check.value, "\(asker): the recorder was not woken")
            let came = try await within(10, "\(asker) never came back") { await asking.value }
            XCTAssertTrue(scene.world.events.contains { $0.hasPrefix("packet") }, "\(asker): no packet was sent")
            XCTAssertEqual(scene.attachSendings.map { $0?.sent }, [[other]],
                           "\(asker): the waking's attach did not send what waits, or sent the row with a reason")
            if asker == "a sending" {
                XCTAssertEqual(came.round?.sent, [], "the sending sent something after the waking's attach")
            } else {
                XCTAssertEqual(came.round?.sent.map(\.id), [pressed.id], "the row did not go in a round of its own")
                XCTAssertEqual(came.came, .made(saying: nil))
            }
            expectEqual(await scene.reservations.made.count, asker == "a sending" ? 1 : 2,
                        "\(asker): not made once each")
            expectEqual(try await scene.store.pendingReservations(), [], asker)
            XCTAssertFalse(scene.link.session.gaveUp, asker)
        }
    }

    // MARK: - a row sent again

    /// A row sent again goes in a round of its own, which reads the list as it opens and once after the create,
    /// with its reason taken off, and no other row goes with it: the other waits for the next sending. One the
    /// recorder turns down again -- 831 -- waits with the recorder's reason, which is what is answered: nothing is
    /// read after it, and the line is left as it was, a refusal being the row's and not the line's.
    ///
    /// A row held after silence at its create keeps its reason, which is handed to the round as the reader's
    /// consent: it goes only on a list read whole that does not hold it. On a list that could not be read -- a
    /// fault -- nothing is sent, the row keeps its reason and its hold, the line is left as it was, and the answer
    /// says that the list could not be read. On a list read whole without it, it is made; on one that holds it, it
    /// leaves the queue unsent, and the answer says it was there: each read after the round, which clears the line.
    func testARowSentAgainGoesAloneWithItsReasonTakenOffOrHandedOnAsConsent() async throws {
        var scene = try await connected()
        let asked = Self.row("サンプル劇場", 0x3121, reason: Self.refusal)
        let other = Self.row("サンプル紀行", 0x3122, inHours: 25)
        try await scene.store.queue(asked)
        try await scene.store.queue(other)
        var sent = await scene.driver.resend(asked)
        XCTAssertEqual(sent.came, .made(saying: nil))
        XCTAssertEqual(sent.round?.sent.map(\.id), [asked.id], "the other row went too")
        expectEqual(await scene.recorder.actions, [Self.list, Self.create, Self.list])
        expectEqual(try await scene.store.pendingReservations(), [other], "the row sent stayed, or the other left")

        scene = try await connected(creates: [Stub.fault("831")])
        try await scene.store.queue(asked)
        sent = await scene.driver.resend(asked)
        var again = asked
        again.problem = Self.fault("831", Self.create)
        XCTAssertEqual(sent.came, .waiting(again, saying: Self.fault("831", Self.create)), "turned down again")
        expectEqual(await scene.recorder.actions, [Self.list, Self.create], "a list was read after nothing was made")
        expectEqual(try await scene.store.pendingReservations(), [again], "the recorder's reason was not kept")
        XCTAssertEqual(scene.world.problem, Self.left, "the refusal went on the line")

        let held = Self.row("サンプル劇場", 0x3121, reason: RecorderDriver.heldAfterSilence, hold: .afterSilence)
        let made = (id: "0x9001", request: held.request)
        let lists: [(name: String, list: HTTPResponse, came: Reserved, asked: [String], waits: [PendingReservation],
                     line: String?)] = [
            ("a list that cannot be read", Stub.fault("501"),
             .waiting(held, saying: RecorderDriver.notKnownThereUnread), [Self.list], [held], Self.left),
            ("a whole list without it", Self.answer([]), .made(saying: nil), [Self.list, Self.create, Self.list], [],
             nil),
            ("a whole list that holds it", Self.answer([made]), .made(saying: RecorderDriver.foundThere),
             [Self.list, Self.list], [], nil),
        ]
        for (name, list, came, actions, waits, line) in lists {
            scene = try await connected(lists: [list])
            try await scene.store.queue(held)
            sent = await scene.driver.resend(held)
            XCTAssertEqual(sent.came, came, name)
            expectEqual(await scene.recorder.actions, actions, name)
            expectEqual(try await scene.store.pendingReservations(), waits, name)
            XCTAssertEqual(scene.world.problem, line, "\(name): the line")
        }
    }

    /// A row held after silence, sent again on a list read whole that does not hold it, whose create the recorder
    /// answers busy through the client's tries: nothing was taken, the round passes the row over, and only then does
    /// its reason come off, with its hold, on the phone and in the answer -- it goes by itself with the rest the next
    /// time the recorder is sent what waits. Nothing is read after a create that made nothing.
    func testARowHeldAfterSilenceWhoseCreateIsAnsweredBusyLosesItsReasonToGoByItself() async throws {
        let scene = try await connected(creates: [HTTPResponse(statusCode: 503)])
        let held = Self.row("サンプル劇場", 0x3121, reason: RecorderDriver.heldAfterSilence, hold: .afterSilence)
        try await scene.store.queue(held)

        let sent = await scene.driver.resend(held)

        var freed = held
        (freed.problem, freed.hold) = (nil, nil)
        XCTAssertEqual(sent.came, .waiting(freed, saying: RecorderDriver.stillPassedOver))
        XCTAssertEqual(sent.round?.deferred.map(\.id), [held.id], "set up wrong: the round did not pass the row over")
        let actions = await scene.recorder.actions
        XCTAssertEqual(actions.first, Self.list, "the round did not open with a read of the list: \(actions)")
        XCTAssertEqual(Set(actions.dropFirst()), [Self.create], "something was read after a create that made nothing")
        expectEqual(try await scene.store.pendingReservations(), [freed], "the row passed over kept its reason")
        XCTAssertTrue(scene.link.session.connected, "a recorder busy with somebody else was taken for gone")
    }

    /// With the recorder given up on, a row sent again connects to it, as the reader asked. A row turned down before
    /// has its reason taken off first, on the phone, so that it goes with the rest the next time the recorder
    /// answers -- here the connect meets silence, says so, and the row waits. A row held after silence keeps its
    /// reason, since the connect's attach sends no row with one: whose connect fails is said not to have been sent
    /// for the app not being connected, not by its own reason; whose connect goes through goes from here once it
    /// has, in a round of its own that reads the list first, and is made, once.
    func testARowSentAgainToARecorderGivenUpOnConnectsAndGoesOnlyAsItsReasonSays() async throws {
        let held = Self.row("サンプル劇場", 0x3121, reason: RecorderDriver.heldAfterSilence, hold: .afterSilence)
        let refused = Self.row("サンプル紀行", 0x3122, reason: Self.refusal)
        for (name, row, answers) in [("a row turned down before, the recorder still silent", refused, false),
                                     ("a row held after silence, the recorder still silent", held, false),
                                     ("a row held after silence, the recorder answering", held, true)] {
            let scene = try await connected()
            try await scene.store.queue(row)
            await scene.recorder.sayNothingOfWhoItIs()
            expectFalse(await scene.link.ensureUp(evenIfRecent: true),
                        "\(name): the recorder was meant to be given up on")
            XCTAssertTrue(scene.link.session.gaveUp, name)
            await scene.recorder.forget()
            if answers { await scene.recorder.sayWhoItIs() }

            let came = await scene.driver.resend(row).came

            let actions = await scene.recorder.actions
            XCTAssertEqual(actions.first, Self.whoItIs, "\(name): the recorder given up on was not connected to")
            let waits = try await scene.store.pendingReservations()
            if answers {
                XCTAssertEqual(came, .made(saying: nil), name)
                XCTAssertEqual(Array(actions.suffix(3)), [Self.list, Self.create, Self.list],
                               "\(name): not sent in a round of its own after the connect: \(actions)")
                XCTAssertEqual(actions.filter { $0 == Self.create }.count, 1, name)
                XCTAssertEqual(waits, [], name)
            } else if row.id == held.id {
                XCTAssertEqual(came, .waiting(held, saying: RecorderDriver.notConnected), name)
                XCTAssertEqual(actions, [Self.whoItIs], name)
                XCTAssertEqual(waits, [held], "\(name): the row lost its reason")
            } else {
                var freed = refused
                freed.problem = nil
                XCTAssertEqual(came, .waiting(freed, saying: RecorderDriver.stillKeptUnsent), name)
                XCTAssertEqual(waits, [freed], "\(name): the reason is still on the phone")
                XCTAssertEqual(scene.world.problem, scene.driver.noAnswerLine,
                               "\(name): the connect's silence was not said")
            }
        }
    }

    // MARK: - a row sent again across another recorder's arrival

    /// A row sent again -- one turned down before, one with no reason, one held after silence -- whose create is out
    /// as another recorder describes itself on the client in hand, the arrival holding the row for the recorder
    /// before. Whatever the row was, the reason the arrival wrote stands. Answered busy, nothing was made: the
    /// answer is that another recorder answered, and the line is left as it was. Met by silence, it may have been
    /// made on the recorder let go of: the answer and the line say so, and the newcomer is neither lost nor given up
    /// on.
    func testARowSentAgainAcrossAnotherRecordersArrivalIsAnsweredForTheRecorderLetGoOf() async throws {
        let cases: [(name: String, reason: String?, hold: PendingReservation.Hold?, silent: Bool)] = [
            ("a row turned down before, answered busy", Self.refusal, nil, false),
            ("a row with no reason, answered busy", nil, nil, false),
            ("a row held after silence, answered busy", RecorderDriver.heldAfterSilence, .afterSilence, false),
            ("a row turned down before, met by silence", Self.refusal, nil, true),
            ("a row held after silence, met by silence", RecorderDriver.heldAfterSilence, .afterSilence, true),
        ]
        for (name, reason, hold, silent) in cases {
            let scene = try await connected(creates: [HTTPResponse(statusCode: 503)])
            var row = Self.row("サンプル劇場", 0x3121, reason: reason, hold: hold)
            try await scene.store.queue(row)
            await scene.recorder.holdTheNext(Self.create)
            let asking = Task { await scene.driver.resend(row) }
            try await scene.recorder.whenHeld()
            try await arrives(on: scene)
            if silent { await scene.recorder.sayNothing(to: Self.create) }
            await scene.recorder.letGo()

            let came = try await within(10, "\(name): the row sent again never came back") { await asking.value }
            XCTAssertEqual(came.came, .notDone(silent ? RecorderDriver.mayHaveArrived : RecorderDriver.anotherAnswered),
                           name)
            XCTAssertEqual(scene.world.problem, silent ? RecorderDriver.mayHaveArrived : Self.left, name)
            XCTAssertFalse(scene.link.session.gaveUp, "\(name): the newcomer was given up on")
            XCTAssertTrue(scene.link.session.connected, "\(name): the newcomer was lost")
            (row.problem, row.hold) = (RecorderDriver.heldForAnotherRecorder, .forAnotherRecorder)
            expectEqual(try await scene.store.pendingReservations(), [row],
                        "\(name): the row does not wait held for the recorder before")
        }
    }

    /// A row sent again waits for the queue's turn behind a pull-down's sending whose create is out, and another
    /// recorder describes itself meanwhile, holding every row that waits for the recorder before. The sending's
    /// round makes the row whose create was out, and finds the row behind it held. The row sent again was the one
    /// made: its own round does not run across the arrival, and it is in no list -- answered that it could not be
    /// confirmed, as without the arrival, and not that nothing was done, the sending having made it on the recorder
    /// let go of. It was the one behind: it was not sent, by the sending or by its own round, and that is what is
    /// answered. One create in all, and the row behind waits with the arrival's reason.
    func testARowSentAgainThatAnotherSendingTookAcrossAnotherRecordersArrivalIsNotSaidUndone() async throws {
        let cases = [(name: "the row whose create was out", pressed: 0, came: RecorderDriver.couldNotBeConfirmed),
                     (name: "the row behind it", pressed: 1, came: RecorderDriver.anotherAnswered)]
        for (name, pressed, answer) in cases {
            let scene = try await connected()
            let rows = [Self.row("サンプル劇場", 0x3121), Self.row("サンプル紀行", 0x3122, inHours: 25)]
            for row in rows { try await scene.store.queue(row) }
            await scene.recorder.holdTheNext(Self.create)
            let sending = Task { await scene.driver.sendWhatWaits() }
            try await scene.recorder.whenHeld()
            let first = await eventually { await PendingQueue.inLineForTheTurn == 1 }
            XCTAssertTrue(first, "\(name): set up wrong: another than the sending was in line for the turn")
            let asking = Task { await scene.driver.resend(rows[pressed]) }
            let second = await eventually { await PendingQueue.inLineForTheTurn == 2 }
            XCTAssertTrue(second, "\(name): the row sent again never waited for the queue's turn")
            try await arrives(on: scene)
            await scene.recorder.letGo()

            _ = try await within(10, "\(name): the sending never came back") { await sending.value }
            let came = try await within(10, "\(name): the row sent again never came back") { await asking.value }
            XCTAssertEqual(came.came, .notDone(answer), name)
            XCTAssertFalse(scene.link.session.gaveUp, "\(name): the newcomer was given up on")
            expectEqual(await scene.recorder.actions.filter { $0 == Self.create }.count, 1,
                        "\(name): the row taken was sent again, or the row behind it, held meanwhile, was sent")
            var behind = rows[1]
            (behind.problem, behind.hold) = (RecorderDriver.heldForAnotherRecorder, .forAnotherRecorder)
            expectEqual(try await scene.store.pendingReservations(), [behind], name)
        }
    }

    /// A row sent again joins a check out, with a MAC kept, whose probe meets silence and whose waking finds another
    /// recorder answering where the first was. The row as read before the check was the recorder let go of's: no
    /// round runs for it, nothing goes to the newcomer, the reason the waking's attach wrote on every waiting row as
    /// it took the cache over stands (`GuideStore.claim`), and the answer is that another recorder answered.
    func testARowSentAgainWhoseCheckWakesAnotherRecorderIsNotSent() async throws {
        let scene = try await wakeable()
        let pressed = Self.row("サンプル劇場", 0x3121, reason: Self.refusal)
        try await scene.store.queue(pressed)
        await scene.recorder.hold()
        await scene.recorder.answerNext(.silence)
        let check = Task { await scene.link.ensureUp(evenIfRecent: true) }
        try await RecorderDriverBench.whenHeld(scene.recorder)
        let asking = Task { await scene.driver.resend(pressed) }
        await eventually { scene.world.line == RecorderDriver.sendingLine }
        XCTAssertEqual(scene.world.line, RecorderDriver.sendingLine, "its line never went up")
        // Turns for it to have joined the check.
        await aThousandTurns()
        await scene.recorder.become(RecorderDriverBench.anotherUDN)
        await scene.recorder.letGo()

        _ = await check.value
        let came = try await within(10, "the row sent again never came back") { await asking.value }
        XCTAssertTrue(scene.world.events.contains("another device"), "set up wrong: no other recorder was heard")
        XCTAssertEqual(came.came, .notDone(RecorderDriver.anotherAnswered))
        XCTAssertNil(came.round, "a round ran for the recorder let go of")
        var held = pressed
        (held.problem, held.hold) = (RecorderDriver.heldForAnotherRecorder, .forAnotherRecorder)
        expectEqual(try await scene.store.pendingReservations(), [held],
                    "the reason the arrival wrote was written over")
        expectEqual(await scene.reservations.made.count, 0, "the row went to the newcomer")
    }

    /// A row sent again that joins a check of the recorder, which is let go of before the check answers -- the
    /// address taken away -- and then answered with silence, or busy through the client's tries: no round runs, its
    /// reason is not taken off, since the row as read before the check was the recorder let go of's, and the answer
    /// is that it was not done, saying what let go of the recorder left on the line. Nothing is created.
    func testARowSentAgainWhoseRecorderIsLetGoOfDuringItsCheckKeepsItsReason() async throws {
        let said = "the host's word as it let go"
        for (name, answer) in [("silent", { (recorder: PlayingRecorder) in await recorder.sayNothingOfWhoItIs() }),
                               ("busy", { (recorder: PlayingRecorder) in await recorder.beBusyWhenAskedWhoItIs() })] {
            let scene = try await connected()
            let row = Self.row("サンプル劇場", 0x3121, reason: Self.refusal)
            try await scene.store.queue(row)
            await scene.recorder.holdTheNext(Self.whoItIs)
            let check = Task { await scene.link.ensureUp(evenIfRecent: true) }
            try await scene.recorder.whenHeld()
            let asking = Task { await scene.driver.resend(row) }
            await eventually { scene.world.line == RecorderDriver.sendingLine }
            XCTAssertEqual(scene.world.line, RecorderDriver.sendingLine, "\(name): its line never went up")
            // Turns for it to have joined the check.
            await aThousandTurns()
            scene.link.forgetTheDevice()
            scene.world.problem = said
            await answer(scene.recorder)
            await scene.recorder.letGo()
            _ = await check.value

            let came = try await within(10, "\(name): the row sent again never came back") { await asking.value }
            XCTAssertEqual(came.came, .notDone(said), name)
            XCTAssertNil(came.round, "\(name): a round ran for the recorder let go of")
            expectEqual(try await scene.store.pendingReservations(), [row], "\(name): the row's reason was taken off")
            expectFalse(await scene.recorder.actions.contains(Self.create), "\(name): created")
        }
    }

    // MARK: - after a check that heard the recorder busy

    /// After a check that heard the recorder busy as it was asked who it is, nothing waiting is sent until it says
    /// which it is: a pull-down's sending makes its own check, at once, hears busy again, and sends nothing, and
    /// the pull-down's read fails with what was heard, which goes on the line; a row sent again is not sent either,
    /// and what was heard is said. Each row waits, the row sent again with its reason off. Once the recorder says
    /// which it is again, a pull-down sends both, once each.
    func testAfterABusyCheckNothingThatWaitsIsSentUntilTheRecorderSaysWhichItIs() async throws {
        let scene = try await connected()
        let goes = Self.row("サンプル紀行", 0x3122, inHours: 25)
        let refused = Self.row("サンプル劇場", 0x3121, reason: Self.refusal)
        try await scene.store.queue(goes)
        try await scene.store.queue(refused)
        await scene.recorder.beBusyWhenAskedWhoItIs()
        expectTrue(await scene.link.ensureUp(evenIfRecent: true), "a recorder that answered busy was taken for gone")
        await scene.recorder.forget()

        expectNil(await scene.driver.refreshReservations(), "a list was handed back after a check that heard busy")
        XCTAssertEqual(scene.world.problem, Self.busy, "what the check heard was not said")
        scene.world.problem = Self.left
        let came = await scene.driver.resend(refused).came
        XCTAssertEqual(scene.world.problem, Self.busy, "what the row's check heard was not said")
        expectFalse(await scene.recorder.actions.contains(Self.create), "something was sent after a busy check")
        var freed = refused
        freed.problem = nil
        XCTAssertEqual(came, .waiting(freed, saying: RecorderDriver.stillKeptUnsent))
        expectEqual(try await scene.store.pendingReservations(), [freed, goes])

        await scene.recorder.sayWhoItIs()
        await scene.recorder.forget()
        _ = await scene.driver.refreshReservations()
        expectEqual(await scene.recorder.actions.filter { $0 == Self.create }.count, 2, "what waits was not sent once")
        expectEqual(try await scene.store.pendingReservations(), [])
    }

    /// A row sent again beside a check out that meets silence, with no MAC to wake the recorder at: nothing is sent
    /// and nothing more asked, the check's silence is what the line says and loses the recorder, and the row waits
    /// with its reason taken off, to go when the recorder next answers.
    func testARowSentAgainBesideACheckThatMeetsSilenceIsSentNothing() async throws {
        let scene = try await connected()
        let row = Self.row("サンプル劇場", 0x3121, reason: Self.refusal)
        try await scene.store.queue(row)
        await scene.recorder.holdTheNext(Self.whoItIs)
        let check = Task { await scene.link.ensureUp(evenIfRecent: true) }
        try await scene.recorder.whenHeld()
        let asking = Task { await scene.driver.resend(row) }
        await eventually { scene.world.line == RecorderDriver.sendingLine }
        XCTAssertEqual(scene.world.line, RecorderDriver.sendingLine, "its line never went up")
        // Turns for it to have joined the check.
        await aThousandTurns()
        await scene.recorder.sayNothingOfWhoItIs()
        await scene.recorder.letGo()

        expectFalse(await check.value, "the check was meant to meet silence")
        let came = try await within(10, "the row sent again never came back") { await asking.value }
        expectEqual(await scene.recorder.actions, [Self.whoItIs], "something was asked beside the check")
        XCTAssertNil(came.round, "a round ran beside a check that met silence")
        var freed = row
        freed.problem = nil
        XCTAssertEqual(came.came, .waiting(freed, saying: RecorderDriver.stillKeptUnsent))
        XCTAssertEqual(scene.world.problem, scene.driver.noAnswerLine)
        XCTAssertTrue(scene.link.session.gaveUp)
        expectEqual(try await scene.store.pendingReservations(), [freed])
    }

    // MARK: - deleting a waiting row

    /// A waiting row deleted is taken off the phone, and is said to have been made where a sending did make it:
    /// where the list, read in the queue's turn, holds a reservation that answers for it -- a create the recorder
    /// took whose answer was lost -- and where it had left the queue before the delete, its programme still to come,
    /// which only a sending that made it does. Not one whose listed reservation falls short of it -- recorded once,
    /// where the row asks for every day -- nor one whose programme only the recorder's own reservation holds, nor
    /// one held for the recorder before another took its place, whose list is the newcomer's. Each list read is
    /// handed back, and the list is all that is asked. A television's row is none of the recorder's: nothing is read
    /// or taken out, and nothing handed back.
    func testADeleteOfAWaitingRowSaysWhetherASendingMadeIt() async throws {
        let lost = Self.row("サンプル劇場", 0x3121, reason: RecorderDriver.heldAfterSilence, hold: .afterSilence)
        var daily = Self.row("サンプル紀行", 0x3122, inHours: 25, reason: RecorderDriver.heldAfterSilence,
                             hold: .afterSilence)
        daily.request.repeatCode = "d"
        let theirs = Self.row("サンプル天気", 0x3123, inHours: 26)
        let held = Self.row("サンプル音楽", 0x3124, inHours: 27, reason: RecorderDriver.heldForAnotherRecorder,
                            hold: .forAnotherRecorder)
        let taken = Self.row("サンプル寄席", 0x3125, inHours: 28)
        let televisions = Self.row("サンプル映画", 0x3126, inHours: 29, target: .tv)
        var once = daily.request
        once.repeatCode = "1"
        let listed = Self.answer([("0x9001", lost.request), ("0x9002", once), ("0x9003", theirs.request),
                                  ("0x9004", held.request)], creators: ["0x9003": "1100"])
        let scene = try await connected(lists: [listed])
        for row in [lost, daily, theirs, held, televisions] { try await scene.store.queue(row) }

        for (row, made) in [(lost, true), (daily, false), (theirs, false), (held, false), (taken, true)] {
            await scene.recorder.forget()
            let deleted = await scene.driver.deleteWaiting(row)
            XCTAssertEqual(deleted?.made, made, row.request.title)
            XCTAssertEqual(deleted?.list?.count, 4, "\(row.request.title): the list read was not handed back")
            expectEqual(await scene.recorder.actions, [Self.list], row.request.title)
            expectFalse(try await scene.store.pendingReservations().contains { $0.id == row.id },
                        "\(row.request.title): not deleted")
        }
        await scene.recorder.forget()
        expectNil(await scene.driver.deleteWaiting(televisions), "a television's row was answered")
        expectEqual(await scene.recorder.actions, [], "the recorder was asked for a television's row")
        expectEqual(try await scene.store.pendingReservations(), [televisions], "a television's row was taken out")
    }

    /// A waiting row deleted while a check is out -- its probe held: the recorder may have dozed off -- is deleted
    /// with nothing read, and the delete comes back while the probe is still out: a read for it in the queue's turn
    /// would wait for the check, and once the check woke the recorder, for the waking's attach, whose sending waits
    /// for that turn. Nothing is said to have been made, and no list is handed back.
    func testADeleteOfAWaitingRowWhileACheckIsOutReadsNothing() async throws {
        let scene = try await connected()
        let row = Self.row("サンプル劇場", 0x3121)
        try await scene.store.queue(row)
        await scene.recorder.holdTheNext(Self.whoItIs)
        let check = Task { await scene.link.ensureUp(evenIfRecent: true) }
        try await scene.recorder.whenHeld()

        let deleted = try await within(10, "the delete waited for the check") { await scene.driver.deleteWaiting(row) }
        XCTAssertEqual(deleted?.made, false, "a row no sending took was said to be made")
        XCTAssertNil(deleted?.list, "a list was read beside the check")
        expectEqual(await scene.recorder.actions, [Self.whoItIs], "the delete asked the recorder something")
        expectEqual(try await scene.store.pendingReservations(), [], "the row was not deleted")
        await scene.recorder.letGo()
        _ = await check.value
    }

    // MARK: - the scene

    private typealias Scene = (world: LinkWorld, link: DeviceLink, driver: RecorderDriver, recorder: PlayingRecorder,
                               store: GuideStore, sendings: Sendings)

    /// What each sending the host was asked for came to, in order: the round, nil where none ran.
    @MainActor
    private final class Sendings {
        var rounds: [PendingQueue.Outcome?] = []
    }

    /// A recorder connected to a moment ago that gives `lists` in turn, the last again once they run out, and
    /// `creates` likewise, with nothing put down yet and a line left. The host's sending of what waits asks the
    /// driver (`Sendings`).
    private func connected(lists: [HTTPResponse] = [answer([])],
                           creates: [HTTPResponse] = [Stub.soap(create)]) async throws -> Scene {
        let scene = try linked(lists: lists, creates: creates)
        await scene.link.connect()
        XCTAssertTrue(scene.link.session.connected && scene.link.clientIsAttached,
                      scene.world.problem ?? "no reason given")
        await scene.recorder.forget()
        scene.sendings.rounds = []
        scene.world.problem = Self.left
        return scene
    }

    /// The same recorder and link, with nothing asked yet, and a cache of the test's own.
    private func linked(lists: [HTTPResponse] = [answer([])],
                        creates: [HTTPResponse] = [Stub.soap(create)]) throws -> Scene {
        let world = LinkWorld()
        let store = try temporaryStore()
        world.cache = store
        let recorder = try PlayingRecorder([Self.list: lists, Self.create: creates], udn: DeviceLinkTests.udn)
        addTeardownBlock { await recorder.letGo() }
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        let sendings = Sendings()
        world.onSendWhatWaits = {
            let round = await driver.sendWhatWaits().round
            sendings.rounds.append(round)
        }
        return (world, link, driver, recorder, store, sendings)
    }

    /// A recorder with a MAC kept, connected to a moment ago, that holds no reservations and makes those it is sent,
    /// and can be held, met by silence and woken. What the host's sendings came to from then on is in
    /// `attachSendings`, read once the test has its answer.
    private func wakeable() async throws -> WakeableScene {
        let world = LinkWorld()
        let store = try temporaryStore()
        world.cache = store
        let recorder = try ScriptedRecorder(at: Stub.host, udn: DeviceLinkTests.udn, world: world)
        let reservations = RecorderReservations([], guide: Data())
        await recorder.keep(reservations)
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver(wakingLimit: 10, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: DeviceLinkTests.mac), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")
        let scene = WakeableScene(world: world, link: link, driver: driver, recorder: recorder,
                                  reservations: reservations, store: store)
        world.onSendWhatWaits = { [weak scene] in
            let round = await driver.sendWhatWaits().round
            scene?.attachSendings.append(round)
        }
        world.events = []
        return scene
    }

    /// The recorder that can be woken, and what the host's sendings came to.
    @MainActor
    private final class WakeableScene {
        let world: LinkWorld
        let link: DeviceLink
        let driver: RecorderDriver
        let recorder: ScriptedRecorder
        let reservations: RecorderReservations
        let store: GuideStore
        var attachSendings: [PendingQueue.Outcome?] = []

        init(world: LinkWorld, link: DeviceLink, driver: RecorderDriver, recorder: ScriptedRecorder,
             reservations: RecorderReservations, store: GuideStore) {
            (self.world, self.link, self.driver, self.recorder) = (world, link, driver, recorder)
            (self.reservations, self.store) = (reservations, store)
        }
    }

    /// Another recorder describing itself on the client the link holds, as a waking's attach hears it, and taking
    /// the cache over as that attach does, which holds every waiting row for the recorder before
    /// (`GuideStore.claim`). The line is then the one an earlier operation left.
    private func arrives(on scene: Scene) async throws {
        let newcomer = try XCTUnwrap(Discovery.parseDescription(try Vectors.descriptionXML(udn: LinkPartsTests.another),
                                                                host: Stub.host, location: "", via: "test"))
        XCTAssertEqual(scene.link.session.described(newcomer, heardBy: scene.link.client), .another,
                       "set up wrong: the newcomer was not taken for another recorder")
        let claimed = try await scene.store.claim(for: newcomer,
                                                  holdingTheQueueWith: RecorderDriver.heldForAnotherRecorder)
        XCTAssertEqual(claimed, .another, "set up wrong: the cache was not the recorder before's")
        scene.world.problem = Self.left
    }

    /// A row waiting for the recorder (or `target`), its programme `inHours` from now at a whole second, as the
    /// cache keeps a start, so that the row read back is the one queued.
    private static func row(_ title: String, _ programme: Int, inHours hours: Double = 24, reason: String? = nil,
                            hold: PendingReservation.Hold? = nil,
                            target: DeviceSlot = .recorder) -> PendingReservation {
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + hours * 3600).rounded(.down))
        return pending(title, eventID: programme, start: start, problem: reason, hold: hold, target: target)
    }

    /// The recorder's list holding `rows`, each with its id and made by an app, but for those `creators` names
    /// another maker of (1100: the recorder itself).
    private static func answer(_ rows: [(id: String, request: ReservationRequest)],
                               creators: [String: String] = [:]) -> HTTPResponse {
        let open = "<xsrs xmlns=\"\(Upnp.xsrsMetadataNamespace)\">"
        let items = rows.map {
            XsrsElements.update(id: $0.id, $0.request).replacingOccurrences(of: open, with: "")
                .replacingOccurrences(of: "</item></xsrs>", with: "<reservationCreatorID>\(creators[$0.id] ?? "2200")"
                                      + "</reservationCreatorID></item>")
        }
        return Stub.soap(list, result: open + items.joined() + "</xsrs>", totalMatches: rows.count)
    }

    private static func fault(_ code: String, _ action: String) -> String {
        RecorderError.soap(action: action, status: 500, code: code, body: "").explanation
    }
}
