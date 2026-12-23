import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// What a delete of a waiting row and a forgetting of the warning come to in a home with a television saved: a delete
/// or a taking away that waits for a sending with no screen, a delete whose row a sending took, and the warning
/// forgotten once none of its rows waits, also across the demo.
@MainActor
final class WaitingRowDeleteTests: QueueWithATelevisionBench {
    /// A sending of the screens' own whose turn a run with no screen has waited for, the run then telling as
    /// the screens forget: what the screens forget of what was told once, once their sending leaves none of
    /// it waiting, is made in the queue's turn, and so after the run's telling and not while it is out. Kept
    /// before: a reservation waiting for the television, told of as not yet there. The screens' sending is
    /// held at its create; the run, begun meanwhile, reads the MAC and is waited for until it has asked for the
    /// queue's turn behind it. Let go, the screens send the reservation and ask for the forgetting; the run's
    /// turn comes, and it is held as it tells. What was kept is not written while the run is telling. Once both
    /// are done and the queue's turn has come round, the reservation is told of no more, and what the run kept
    /// stands. What the run read as its turn came is what was kept before: a run that read anything else had
    /// its turn after the screens' forgetting, and the row was not set up as it means to be.
    func testTheScreensForgettingAfterTheirSendingWaitsForARunsTelling() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television, door) = (home.model, home.television, home.door)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await afterTheQueuesTurn()
        let host = try XCTUnwrap(model.tvHost)
        let row = forTheTelevision(Self.dueRow)
        try await home.store.queue(row)
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        let warned = ToldOnce(stop: .disk, rows: [row.id])
        kept.value = warned
        let held = Held()
        addTeardownBlock { await held.letGo() }
        let client = ScalarClient(host: Bench.tvHost, transport: door, credentials: model.surroundings.tvCredentials)
        let theirs = try GuideStore(path: try model.guidePath())
        let readsTheMAC = "getSystemSupportedFunction cookie=no pin=no"
        await door.hold(only: Self.tvCreate)

        let screens = Task { await host.refreshReservations() }
        try await until("the screens' sending never reached the create") { await door.isHolding }
        try await untilInLineForTheTurn(1, "set up wrong: another than the screens' sending was in line")
        let macReads = await television.calls.filter { $0 == readsTheMAC }.count
        let read = Read()
        let run = Task {
            await televisionsRun(client: client, store: theirs, told: {
                let told = kept.value
                read.note(told)
                return told ?? ToldOnce()
            }, nextRun: Self.nextRun, tell: { _, told in
                await held.wait()
                kept.value = told
            })
        }
        try await until("the run never read the MAC") {
            await television.calls.filter { $0 == readsTheMAC }.count > macReads
        }
        try await untilInLineForTheTurn(2, "the run did not wait for the queue's turn behind the screens' sending")
        await door.letGo()
        try await within(10, "the screens' sending never ended") { await screens.value }
        try await within(10, "the run never came to tell what it tells once") { await held.untilCome() }
        XCTAssertEqual(read.value, warned, "set up wrong: the run's turn came after the screens' forgetting")

        for _ in 0..<100_000 where kept.value == warned { await Task.yield() }
        XCTAssertEqual(kept.value, warned, "what the screens forget after their sending was made while the run told")
        await held.letGo()
        let ran = try await within(10, "the run never ended") { await run.value }
        try await afterTheQueuesTurn(until: { kept.value?.rows.isEmpty == true })

        expectEqual(await television.schedules.map(\.eventId), [4331], "the screens did not send the reservation")
        XCTAssertEqual(kept.value?.rows, [], "the reservation the screens sent is still told of")
        XCTAssertEqual(kept.value, ran.told, "what the run kept does not stand")
    }

    /// 外す and 削除する on a television's row wait for a sending under way with no screen, which the guards
    /// on the television's own work do not see: the action's sending, here held at the television's create
    /// while the model's link is idle. Neither has come back a moment after the create was held. Let go, the
    /// sending makes the row, and 外す then finds that what waits is no longer what its question counted: the
    /// television stays, with its registration. Deleted, a row the sending had in hand is made all the same,
    /// once, and the delete comes back after it, with the television's list read again and the row said as
    /// made, in the strip's sentence for a row sent: not as deleted.
    func testTakingTheTelevisionAwayAndDeletingItsRowWaitForASendingWithNoScreen() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television, door) = (home.model, home.television, home.door)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let theirs = try GuideStore(path: try model.guidePath())
        let client = ScalarClient(host: Bench.tvHost, transport: door, credentials: model.surroundings.tvCredentials)
        // The action's sending, held at the television's create: what it came to, once let go.
        func heldAction() async throws -> Task<NoScreenSending, Never> {
            await door.hold(only: Self.tvCreate)
            let action = Task {
                await televisionsRun(client: client, store: theirs).sending
            }
            try await until("the action never reached the create") { await door.isHolding }
            try await untilInLineForTheTurn(1, "set up wrong: another than the action's sending was in line")
            return action
        }

        let first = forTheTelevision(waiting("サンプル劇場", startingIn: 120, programme: 4401))
        try await home.store.queue(first)
        let sending = try await heldAction()
        let returned = Returned()
        let takingAway = Task {
            let taken = await model.takeTheTelevisionAway(counted: 1)
            returned.yes = true
            return taken
        }
        try await untilInLineForTheTurn(2, "外す did not wait for the queue's turn behind the sending under way")
        XCTAssertFalse(returned.yes, "外す did not wait for the sending under way")
        await door.letGo()

        expectFalse(await takingAway.value, "taken away over a reservation the sending made")
        XCTAssertNotNil(model.tvHost, "the television was taken away")
        XCTAssertNotNil(model.surroundings.tvCredentials.load(), "its registration went")
        expectEqual(await television.schedules.map(\.eventId), [4401])
        guard case .sent(let round) = await sending.value else { return XCTFail("the action ran no round") }
        XCTAssertEqual(round.sent.map(\.id), [first.id])

        let second = forTheTelevision(waiting("サンプル紀行", startingIn: 180, programme: 4402))
        try await home.store.queue(second)
        let again = try await heldAction()
        returned.yes = false
        let deleting = Task {
            let instead = await model.deleteWaiting(second)
            returned.yes = true
            return instead
        }
        try await untilInLineForTheTurn(2, "the delete did not wait for the queue's turn behind the sending under way")
        XCTAssertFalse(returned.yes, "the delete did not wait for the sending under way")
        await door.letGo()
        let instead = await deleting.value

        expectEqual(await television.schedules.map(\.eventId), [4401, 4402])
        XCTAssertEqual(instead, Said.madeBeforeItsDelete("サンプル紀行", on: "テレビ"),
                       "a reservation made was said to be deleted")
        XCTAssertEqual(model.tvHost?.reservations.compactMap(\.eventID).sorted(), [4401, 4402],
                       "the television's list was not read again")
        guard case .sent(let made) = await again.value else { return XCTFail("the action ran no round again") }
        XCTAssertEqual(made.sent.map(\.id), [second.id])
        expectEqual(try await home.store.pendingReservations(), [])
    }

    /// A recorder's waiting row is deleted in the queue's turn, as a television's is, whichever device the
    /// sending under way with no screen is for: here the television's action, held at the television's
    /// create, which the delete waits for. That round does not take the recorder's row, so the row is deleted
    /// once it is over, and nothing is said in place of that. The recorder's row has a reason on it, so that
    /// no sending of the recorder's takes it meanwhile.
    func testARecordersWaitingRowWaitsForATelevisionsSendingWithNoScreen() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, door) = (home.model, home.door)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await home.store.queue(forTheTelevision(waiting("サンプル劇場", startingIn: 120, programme: 4401)))
        let morning = turnedDown(waiting("朝の番組", startingIn: 150, programme: 4321), for: "前に断られた理由")
        try await home.store.queue(morning)
        let theirs = try GuideStore(path: try model.guidePath())
        let client = ScalarClient(host: Bench.tvHost, transport: door, credentials: model.surroundings.tvCredentials)
        await door.hold(only: Self.tvCreate)
        let action = Task {
            await televisionsRun(client: client, store: theirs)
        }
        try await until("the action never reached the create") { await door.isHolding }
        try await untilInLineForTheTurn(1, "set up wrong: another than the action's sending was in line")

        let returned = Returned()
        let deleting = Task {
            let instead = await model.deleteWaiting(morning)
            returned.yes = true
            return instead
        }
        try await untilInLineForTheTurn(2, "the delete did not wait for the queue's turn behind the television's sending")
        XCTAssertFalse(returned.yes, "the recorder's row did not wait for the television's sending")
        expectEqual(try await home.store.pendingReservations().map(\.request.eventID), [4401, 4321])
        await door.letGo()
        let instead = await deleting.value
        _ = await action.value
        XCTAssertNil(instead, "a row no sending took was said to be made")
        expectEqual(try await home.store.pendingReservations(), [])
    }

    /// A reservation on the recorder is kept on the phone and then waits for the queue's turn, which a sending
    /// with no screen can hold for as long as its round takes: here the television's action, held at the
    /// television's create. Another recorder answers a connect meanwhile. Once the turn comes the reservation is
    /// not done, saying that another recorder answered, and nothing is left waiting for whichever recorder
    /// answers next: the row is taken out, and nothing is created, then or at the pull-down after.
    func testAReservationWaitingForTheQueuesTurnWhenAnotherRecorderAnswersKeepsNothing() async throws {
        let recorder = NamedRecorder(1)
        addTeardownBlock { await recorder.letGo() }
        let home = try await launch(with: recorder)
        let (model, door) = (home.model, home.door)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let program = try await programmesNotReserved(model, 1)[0]
        try await home.store.queue(forTheTelevision(waiting("サンプル劇場", startingIn: 120, programme: 4401)))
        let theirs = try GuideStore(path: try model.guidePath())
        let client = ScalarClient(host: Bench.tvHost, transport: door, credentials: model.surroundings.tvCredentials)
        await door.hold(only: Self.tvCreate)
        let action = Task {
            await televisionsRun(client: client, store: theirs)
        }
        try await until("the action never reached the create") { await door.isHolding }
        try await untilInLineForTheTurn(1, "set up wrong: another than the action's sending was in line")
        let asked = await recorder.asked

        let reserving = Task { await model.reserve(program, on: .recorder, quality: "DR", repeating: "none") }
        try await until("the reservation was never kept") {
            (try? await home.store.pendingReservations())?.contains { $0.target == .recorder } == true
        }
        try await untilInLineForTheTurn(2, "the reservation's round did not wait for the queue's turn")
        await recorder.become(2)
        await model.connect()
        XCTAssertEqual(model.info?.udn, NamedRecorder.udn(2), model.problem(for: .recorder) ?? "no reason given")
        await door.letGo()
        let came = await reserving.value
        _ = await action.value
        try await untilIdle(model)

        XCTAssertEqual(came, .notDone(Said.anotherAnswered))
        expectEqual(try await home.store.pendingReservations().filter { $0.target == .recorder }, [],
                    "the reservation waits for the recorder that answered next")
        XCTAssertNil(model.pending(for: program, on: .recorder), "the reservation is shown as waiting")
        await model.refreshReservations()
        try await untilIdle(model)
        expectEqual(await recorder.asked(Self.create, since: asked), 0, "the reservation went to a recorder")
    }

    /// The same reservation, its row taken while it waits for the queue's turn by a sending with no screen that
    /// queued behind the television's action, for another row that waits for the recorder: once the action is
    /// let go, that sending's round reads the reservation's row with the other, and holds the turn with the
    /// reservation's create held while another recorder answers a connect; then it makes the reservation, its
    /// create having been out. The reservation's own round does not see the row, and the list that would say
    /// what became of it is not read across the arrival: it is answered that it could not be confirmed, as
    /// without one, and not that nothing was done because another recorder answered -- the sending may have
    /// made it on the recorder let go of. Nothing more is created: the other row, which the arrival held for
    /// the recorder before while the round was out, is not sent, and waits with that reason.
    ///
    /// And with the other row ahead of the reservation, so that it is the other's create that is held across
    /// the arrival: that sending's round, which read the reservation's row with no reason, finds it held by the
    /// arrival and does not send it, and the reservation's own round finds it held as well. It was not made,
    /// and that is what is answered: nothing was done because another recorder answered. One create, the
    /// other row's, and nothing waits for the recorder: the other row was made, and a reservation that was
    /// not is not kept for whichever recorder answers next.
    func testAReservationTakenByAnotherSendingAcrossAnotherRecordersArrivalIsNotSaidUndone() async throws {
        let cases = [(name: "the reservation's create out", behind: true, answer: Said.couldNotBeConfirmed),
                     (name: "the reservation behind the create that was out", behind: false,
                      answer: Said.anotherAnswered)]
        for (name, behind, answer) in cases {
            let recorder = NamedRecorder(1)
            addTeardownBlock { await recorder.letGo() }
            let home = try await launch(with: recorder)
            let (model, door) = (home.model, home.door)
            try await untilConnected(model)
            try await untilTheTelevisionIsConnected(model)
            try await afterTheQueuesTurn()
            let program = try await programmesNotReserved(model, 1)[0]
            try await home.store.queue(forTheTelevision(waiting("サンプル劇場", startingIn: 120, programme: 4401)))
            // Behind the reservation, so that the reservation's create is the one held; or half an hour ahead
            // of it, which is still ahead of now, so that its own is.
            var other = waiting("朝の番組", startingIn: 30, programme: 4321)
            other.request.start = program.start.addingTimeInterval(behind ? 3600 : -1800)
            try await home.store.queue(other)
            let theirs = try GuideStore(path: try model.guidePath())
            let client = ScalarClient(host: Bench.tvHost, transport: door,
                                      credentials: model.surroundings.tvCredentials)
            await door.hold(only: Self.tvCreate)
            addTeardownBlock { await door.letGo() }
            let action = Task {
                await televisionsRun(client: client, store: theirs)
            }
            try await until("\(name): the action never reached the create") { await door.isHolding }
            try await untilInLineForTheTurn(1, "\(name): set up wrong: another than the action's sending was in line")
            let asked = await recorder.asked
            let sending = Task {
                await BackgroundWork.sendWaiting(client: aClient(of: recorder), store: theirs, macs: .none)
            }
            try await untilInLineForTheTurn(2, "\(name): the recorder's sending never waited for the queue's turn")

            let reserving = Task { await model.reserve(program, on: .recorder, quality: "DR", repeating: "none") }
            try await until("\(name): the reservation was never kept") {
                (try? await home.store.pendingReservations())?.filter { $0.target == .recorder }.count == 2
            }
            try await untilInLineForTheTurn(3, "\(name): the reservation's round never waited behind that sending")
            await recorder.holdTheNext(Self.create)
            await door.letGo()
            try await until("\(name): the sending never got to the recorder") {
                await recorder.asked(Self.create, since: asked) == 1
            }
            await recorder.become(2)
            await model.connect()
            XCTAssertEqual(model.info?.udn, NamedRecorder.udn(2), model.problem(for: .recorder) ?? "no reason given")
            await recorder.letGo()
            let came = await reserving.value
            _ = await action.value
            _ = await sending.value
            try await untilIdle(model)

            XCTAssertEqual(came, .notDone(answer), name)
            expectEqual(await recorder.asked(Self.create, since: asked), 1,
                        "\(name): the reservation was sent again, or the row behind, held meanwhile, was sent")
            let left = try await home.store.pendingReservations().filter { $0.target == .recorder }
            XCTAssertEqual(left.map(\.id), behind ? [other.id] : [],
                           "\(name): a row made still waits for the recorder, or the reservation not made is kept")
            XCTAssertEqual(left.map(\.problem), behind ? [Said.heldForAnotherRecorder] : [],
                           "\(name): the row behind it does not wait held")
            XCTAssertNil(model.pending(for: program, on: .recorder), "\(name): the reservation is shown as waiting")
        }
    }

    /// 削除する on a recorder's row waits for a sending under way with no screen, which the guard on the
    /// recorder's own work does not see, as a television's row's does: here the action's, held at the
    /// recorder's create while the model's link is idle. The delete has not come back a moment after the create
    /// was held. Let go, the sending makes the row it had in hand, and the delete comes back after it, saying
    /// the row was made, in the strip's sentence for a row sent, naming the recorder now that a television is
    /// saved: not as deleted.
    func testADeleteOfARecordersRowWaitsForASendingWithNoScreenAndSaysItWasMade() async throws {
        let recorder = NamedRecorder(1)
        addTeardownBlock { await recorder.letGo() }
        let home = try await launch(with: recorder)
        let model = home.model
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let row = waiting("朝の番組", startingIn: 120, programme: 4321)
        try await home.store.queue(row)
        await model.loadPending()
        let theirs = try GuideStore(path: try model.guidePath())
        let asked = await recorder.asked
        await recorder.hold(only: Self.create)
        let action = Task {
            await BackgroundWork.sendWaiting(client: aClient(of: recorder), store: theirs, macs: .none)
        }
        try await until("the action never reached the create") { await recorder.asked(Self.create, since: asked) == 1 }
        try await untilInLineForTheTurn(1, "set up wrong: another than the action's sending was in line")

        let returned = Returned()
        let deleting = Task {
            let instead = await model.deleteWaiting(row)
            returned.yes = true
            return instead
        }
        try await untilInLineForTheTurn(2, "the delete did not wait for the queue's turn behind the sending under way")
        XCTAssertFalse(returned.yes, "the delete did not wait for the sending under way")
        await recorder.letGo()
        let instead = await deleting.value

        XCTAssertEqual(instead, Said.madeBeforeItsDelete("朝の番組"),
                       "a reservation made was said to be deleted")
        guard case .sent(let made) = await action.value else { return XCTFail("the action ran no round") }
        XCTAssertEqual(made.sent.map(\.id), [row.id])
        expectEqual(await recorder.asked(Self.create, since: asked), 1)
        expectEqual(try await home.store.pendingReservations(), [])
        XCTAssertTrue(model.pending.isEmpty, "the row made is still shown as waiting")
    }

    /// A delete whose row a sending made before its turn says the row was made though the app's own link
    /// cannot read the television's list -- here given up after a read met silence, while the action still
    /// reaches the television: a row not over leaves the queue only by being made or found there. One the
    /// same sending dropped because its programme was over is not said to be made.
    func testADeleteWhoseRowASendingTookIsSaidAsMadeThoughTheListCannotBeRead() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television, store) = (home.model, home.television, home.store)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let host = try XCTUnwrap(model.tvHost)
        await television.goSilent()
        await host.loadReservations()
        await television.goSilent(false)
        XCTAssertFalse(try XCTUnwrap(model.tvDriver).canBeAsked, "the app's link can still ask the television")
        let made = forTheTelevision(waiting("サンプル劇場", startingIn: 120, programme: 4401))
        let over = forTheTelevision(waiting("サンプル朝市", startingIn: -120, programme: 4408))
        for row in [made, over] { try await store.queue(row) }
        let client = ScalarClient(host: Bench.tvHost, transport: television,
                                  credentials: model.surroundings.tvCredentials)
        _ = await televisionsRun(client: client, store: try GuideStore(path: try model.guidePath()))
        expectEqual(await television.schedules.map(\.eventId), [4401])
        expectEqual(try await store.pendingReservations(), [])

        let instead = await model.deleteWaiting(made)
        XCTAssertEqual(instead, Said.madeBeforeItsDelete("サンプル劇場", on: "テレビ"),
                       "a reservation made was said to be deleted")
        let dropped = await model.deleteWaiting(over)
        XCTAssertNil(dropped, "a reservation dropped as over was said to be made")
    }

    /// A delete whose row still waits, but whose programme the television lists -- the action's create taken
    /// and its answer lost -- says the row was made, takes it out of the queue as a row made, and keeps the
    /// list it read: deleted unsent, it would be a reservation on the television that the reader believes
    /// gone, which no later sending would look for.
    func testADeleteOfARowWhoseCreateTheTelevisionTookSaysItWasMade() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television, store) = (home.model, home.television, home.store)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let row = forTheTelevision(waiting("サンプル劇場", startingIn: 120, programme: 4401))
        try await store.queue(row)
        await television.atTheNextCreate(.carriedOutAndNotAnswered)
        let client = ScalarClient(host: Bench.tvHost, transport: television,
                                  credentials: model.surroundings.tvCredentials)
        let run = await televisionsRun(client: client, store: try GuideStore(path: try model.guidePath()))
        guard case .sent(let round) = run.sending, round.stopped == .silent(afterSending: true) else {
            return XCTFail("the create's answer was not lost: \(run.sending)")
        }
        expectEqual(try await store.pendingReservations().map(\.id), [row.id])

        let instead = await model.deleteWaiting(row)
        XCTAssertEqual(instead, Said.madeBeforeItsDelete("サンプル劇場", on: "テレビ"),
                       "a reservation made was said to be deleted")
        expectEqual(try await store.pendingReservations(), [], "the row made was left waiting")
        XCTAssertEqual(model.tvHost?.reservations.compactMap(\.eventID), [4401], "the list read was not kept")
        expectEqual(await television.schedules.map(\.eventId), [4401])
    }

    /// A delete of a waiting row that asks for a weekly repeat, whose programme the television lists recorded
    /// once, deletes the row as asked and says nothing: what the television holds is less than the row asks
    /// for, as the television's own sending finds it, and is no sign that the row was made. The television
    /// holds what it held.
    func testADeleteOfAWaitingRepeatWhoseProgrammeTheTelevisionListsOnceSaysNothing() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television, store) = (home.model, home.television, home.store)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        var row = forTheTelevision(waiting("サンプル劇場", startingIn: 120, programme: 4401))
        var japan = Calendar(identifier: .gregorian)
        japan.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let day = (japan.component(.weekday, from: row.request.start) + 5) % 7 + 1
        row.request.repeatCode = "w\(day)"
        try await store.queue(row)
        let once = DemoTV.Schedule(id: "recording.31", title: "サンプル劇場", start: row.request.start, eventId: 4401)
        await television.put([once])

        let instead = await model.deleteWaiting(row)

        XCTAssertNil(instead, "a weekly reservation the television holds once was said to be made")
        expectEqual(try await store.pendingReservations(), [], "the row was not deleted")
        expectEqual(await television.schedules, [once])
        XCTAssertEqual(model.tvHost?.reservations.map(\.repeatCode), ["1"], "the list read was not kept")
    }

    /// A delete that waited its turn behind 外す, itself waiting behind the action's sending, finds its row
    /// gone with the television: it was deleted unsent, and is not said to be made. The row carries a reason,
    /// so that the sending leaves it to 外す.
    func testADeleteWhoseRowWentWithTheTelevisionIsNotSaidToBeMade() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, door, store) = (home.model, home.door, home.store)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await afterTheQueuesTurn()
        try await store.queue(forTheTelevision(waiting("サンプル劇場", startingIn: 120, programme: 4401)))
        let held = turnedDown(forTheTelevision(waiting("サンプル紀行", startingIn: 180, programme: 4402)),
                              for: "前に断られた理由")
        try await store.queue(held)
        let client = ScalarClient(host: Bench.tvHost, transport: door, credentials: model.surroundings.tvCredentials)
        let theirs = try GuideStore(path: try model.guidePath())
        await door.hold(only: Self.tvCreate)
        let action = Task {
            await televisionsRun(client: client, store: theirs)
        }
        try await until("the action never reached the create") { await door.isHolding }
        try await untilInLineForTheTurn(1, "set up wrong: another than the action's sending was in line")
        let takingAway = Task { await model.takeTheTelevisionAway(counted: 1) }
        try await untilInLineForTheTurn(2, "外す never waited for the queue's turn")
        let deleting = Task { await model.deleteWaiting(held) }
        try await untilInLineForTheTurn(3, "the delete never waited for the queue's turn behind 外す")
        await door.letGo()
        _ = await action.value

        expectTrue(await takingAway.value, "外す did not take the television away")
        let instead = await deleting.value
        XCTAssertNil(instead, "a reservation gone with the television was said to be made")
    }

    /// A delete that waited its turn while the television was registered again goes by the television in play as the
    /// turn comes, and not by the link it was asked under, which is gone by then: the row the action's sending made
    /// meanwhile is said to be made. Asked of the link let go of, it would be said to be deleted, with the
    /// reservation on the television.
    func testADeleteThatWaitedAcrossARegistrationGoesByTheTelevisionInPlay() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television, door, store) = (home.model, home.television, home.door, home.store)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await afterTheQueuesTurn()
        let row = forTheTelevision(waiting("サンプル劇場", startingIn: 120, programme: 4401))
        try await store.queue(row)
        let client = ScalarClient(host: Bench.tvHost, transport: door, credentials: model.surroundings.tvCredentials)
        let theirs = try GuideStore(path: try model.guidePath())
        await door.hold(only: Self.tvCreate)
        let action = Task {
            await televisionsRun(client: client, store: theirs)
        }
        try await until("the action never reached the create") { await door.isHolding }
        try await untilInLineForTheTurn(1, "set up wrong: another than the action's sending was in line")
        let before = try XCTUnwrap(model.tvHost)
        let deleting = Task { await model.deleteWaiting(row) }
        try await untilInLineForTheTurn(2, "the delete never waited for the queue's turn")

        // Not waited for yet: a registration connects, and its connect sends what waits, in a turn after the delete's.
        let registering = Task { await model.registerTV(at: Bench.tvHost, pin: nil) }
        try await until("the television was never registered again") {
            model.tvHost != nil && model.tvHost !== before
        }
        await door.letGo()
        _ = await action.value

        let instead = await deleting.value
        expectEqual(await registering.value, .registered)
        XCTAssertEqual(instead, Said.madeBeforeItsDelete("サンプル劇場", on: "テレビ"),
                       "a reservation made was said to be deleted")
        expectEqual(await television.schedules.map(\.eventId), [4401])
        expectEqual(try await store.pendingReservations(), [])
    }

    /// A sending of the app's own that leaves none of the reservations a run with no screen warned of
    /// waiting takes that warning away and tells of them no more, the stop told kept; one that leaves one of
    /// them waiting -- here stopped for the television's disk -- changes nothing.
    func testTheAppsOwnSendingForgetsTheWarningOnceNoneOfItsRowsWaits() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television, store) = (home.model, home.television, home.store)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let host = try XCTUnwrap(model.tvHost)
        let late = forTheTelevision(waiting("サンプル紀行", startingIn: 120, programme: 4402))
        try await store.queue(late)
        let warned = ToldOnce(stop: .disk, rows: [late.id])
        model.defaults.set(try JSONEncoder().encode(warned), forKey: DefaultsKey.tvTold)
        func told() throws -> ToldOnce? {
            try model.defaults.data(forKey: DefaultsKey.tvTold).map { try JSONDecoder().decode(ToldOnce.self, from: $0) }
        }

        await television.unmount()
        await host.refreshReservations()
        try await afterTheQueuesTurn()
        XCTAssertEqual(try told(), warned, "forgotten while a reservation warned of still waits")

        await television.unmount(false)
        await host.refreshReservations()
        expectEqual(await television.schedules.map(\.eventId), [4402])
        try await afterTheQueuesTurn(until: { try told() == ToldOnce(stop: .disk) })
        XCTAssertEqual(try told(), ToldOnce(stop: .disk), "the reservations warned of still told of once sent")
    }

    /// A row has one delete at a time. A second delete of a television's row, asked for while the first waits
    /// its turn behind a sending with no screen -- the action's, held at the television's create -- comes back
    /// with nil, as the first does once it has deleted the row unsent: waiting behind the first, the second
    /// would find the row gone and say it was made. The row carries a reason, so that the sending leaves it.
    func testASecondDeleteOfARowBeingDeletedIsNotSaidAsMade() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television, door, store) = (home.model, home.television, home.door, home.store)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await store.queue(forTheTelevision(waiting("サンプル劇場", startingIn: 120, programme: 4401)))
        let held = turnedDown(forTheTelevision(waiting("サンプル紀行", startingIn: 180, programme: 4402)),
                              for: "前に断られた理由")
        try await store.queue(held)
        let client = ScalarClient(host: Bench.tvHost, transport: door, credentials: model.surroundings.tvCredentials)
        let theirs = try GuideStore(path: try model.guidePath())
        await door.hold(only: Self.tvCreate)
        let action = Task {
            await televisionsRun(client: client, store: theirs)
        }
        try await until("the action never reached the create") { await door.isHolding }
        try await untilInLineForTheTurn(1, "set up wrong: another than the action's sending was in line")
        let first = Task { await model.deleteWaiting(held) }
        try await untilInLineForTheTurn(2, "the first delete did not wait for the queue's turn behind the sending")
        // Back at once, with the sending and the first delete still out.
        let secondSaid = try await within(10, "the second delete waited behind the first") {
            await model.deleteWaiting(held)
        }
        await door.letGo()
        _ = await action.value

        let firstSaid = await first.value
        XCTAssertNil(firstSaid, "a reservation deleted unsent was said to be made")
        XCTAssertNil(secondSaid, "a reservation the delete before it took away was said to be made")
        expectEqual(await television.schedules.map(\.eventId), [4401])
        expectEqual(try await store.pendingReservations(), [])
    }

    /// A delete that leaves none of the reservations a run with no screen warned of waiting takes that warning
    /// away and tells of them no more, the stop told kept; one that leaves one of them waiting changes
    /// nothing. Both are deleted unsent.
    func testADeleteForgetsTheWarningOnceNoneOfItsRowsWaits() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, store) = (home.model, home.store)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let early = forTheTelevision(waiting("サンプル劇場", startingIn: 120, programme: 4401))
        let late = forTheTelevision(waiting("サンプル紀行", startingIn: 150, programme: 4402))
        for row in [early, late] { try await store.queue(row) }
        let warned = ToldOnce(stop: .disk, rows: [early.id, late.id])
        model.defaults.set(try JSONEncoder().encode(warned), forKey: DefaultsKey.tvTold)
        func told() throws -> ToldOnce? {
            try model.defaults.data(forKey: DefaultsKey.tvTold).map { try JSONDecoder().decode(ToldOnce.self, from: $0) }
        }

        let earlySaid = await model.deleteWaiting(early)
        XCTAssertNil(earlySaid, "a reservation deleted unsent was said to be made")
        try await afterTheQueuesTurn()
        XCTAssertEqual(try told(), warned, "forgotten while a reservation warned of still waits")

        let lateSaid = await model.deleteWaiting(late)
        XCTAssertNil(lateSaid, "a reservation deleted unsent was said to be made")
        try await afterTheQueuesTurn(until: { try told() == ToldOnce(stop: .disk) })
        XCTAssertEqual(try told(), ToldOnce(stop: .disk), "the reservations warned of still told of once deleted")
        expectEqual(try await store.pendingReservations(), [])
    }

    /// A reservation made by hand takes the place of a row that waited for its programme on the television.
    /// One the television takes, leaving none of the reservations a run with no screen warned of waiting,
    /// takes that warning away and tells of them no more, the stop told kept, as a sending or a delete does.
    /// One that leaves the row waiting -- the television given up on, the reservation kept to go by itself --
    /// changes nothing.
    func testAReservationMadeByHandForgetsTheWarningOnceNoneOfItsRowsWaits() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television, store) = (home.model, home.television, home.store)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let link = try XCTUnwrap(model.tv)
        let programmes = try await programmesNotReserved(model, 2)
        let (taken, kept) = (programmes[0], programmes[1])
        await television.receives(programmes.map(station(of:)))
        func told() throws -> ToldOnce? {
            try model.defaults.data(forKey: DefaultsKey.tvTold).map { try JSONDecoder().decode(ToldOnce.self, from: $0) }
        }
        /// A reservation of `programme` waiting for the television, as one kept for it waits, told of by a
        /// run with no screen as not yet there: what was told.
        func warnedOf(_ programme: GuideProgramRow) async throws -> ToldOnce {
            let request = try XCTUnwrap(ReservationRequest(program: programme, quality: TVDriver.recordsIn,
                                                           repeating: "none"))
            let row = PendingReservation(request: request, serviceName: programme.serviceName, target: .tv)
            try await store.queue(row)
            let warned = ToldOnce(stop: .disk, rows: [row.id])
            model.defaults.set(try JSONEncoder().encode(warned), forKey: DefaultsKey.tvTold)
            return warned
        }

        _ = try await warnedOf(taken)
        let made = await model.reserve(taken, on: .tv, quality: "DR", repeating: "none")
        XCTAssertEqual(made, .made(saying: nil))
        expectEqual(await television.schedules.map(\.eventId), [taken.eventID])
        expectEqual(try await store.pendingReservations(), [], "the reservation made by hand still waits")
        try await afterTheQueuesTurn(until: { try told() == ToldOnce(stop: .disk) })
        XCTAssertEqual(try told(), ToldOnce(stop: .disk),
                       "the reservation warned of still told of once reserved by hand")

        await television.goSilent()
        _ = await link.ensureUp(evenIfRecent: true)
        XCTAssertTrue(link.session.gaveUp, "the television was meant to be given up on")
        let warned = try await warnedOf(kept)
        let waiting = await model.reserve(kept, on: .tv, quality: "DR", repeating: "none")
        let onThePhone = try await store.pendingReservations()
        let row = try XCTUnwrap(onThePhone.first, "the reservation was not kept")
        XCTAssertEqual(waiting, .waiting(row, saying: TVDriver.waitsNotConnected))
        XCTAssertNil(row.problem, "the reservation kept was meant to wait to go by itself")
        try await afterTheQueuesTurn()
        XCTAssertEqual(try told(), warned, "forgotten while the reservation warned of still waits")
    }

    /// A forgetting of the warning the runs with no screen left, asked for real -- a reservation made by hand,
    /// the television given up on, so that it is kept to go by itself and takes no turn of the queue's -- that
    /// waits for the queue's turn while the demo begins: it is made all the same, of the real queue, as it was
    /// asked. Told of: a reservation no longer in the queue. The test holds the queue's turn while the
    /// reservation is made and the demo begun, and lets it go once the demo's cache has taken the real one's
    /// place; the demo's connect, whose sending waits for the turn, ends after it. Once the queue's turn has come
    /// round, the reservation is told of no more.
    func testAForgettingAskedBeforeTheDemoBeganIsMadeOfTheRealQueue() async throws {
        try await aForgettingAcrossTheDemo(toldOfTheRowKept: false)
    }

    /// The same with the reservation just kept told of: it still waits in the real queue, and nothing changes,
    /// though the demo's queue, the one in play by the turn, has none of it.
    func testAForgettingAskedBeforeTheDemoBeganReadsTheRealQueue() async throws {
        try await aForgettingAcrossTheDemo(toldOfTheRowKept: true)
    }

    /// The two rows above.
    private func aForgettingAcrossTheDemo(toldOfTheRowKept: Bool) async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television) = (home.model, home.television)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let link = try XCTUnwrap(model.tv)
        let programme = try await theDemosProgramme(model, in: home.store)
        await television.receives([station(of: programme)])
        await television.goSilent()
        _ = await link.ensureUp(evenIfRecent: true)
        XCTAssertTrue(link.session.gaveUp, "set up wrong: the television was meant to be given up on")
        let real = try XCTUnwrap(model.store)
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        let turn = Held()
        addTeardownBlock { await turn.letGo() }
        let holding = Task { await PendingQueue.betweenFlushes { await turn.wait() } }
        try await within(10, "the queue's turn was never had") { await turn.untilCome() }

        let reserved = try await within(10, "the reservation never came back while the queue's turn was held") {
            await model.reserve(programme, on: .tv, quality: "DR", repeating: "none")
        }
        guard case .waiting(let row, _) = reserved else {
            return XCTFail("set up wrong: the reservation was meant to be kept to go by itself: \(reserved)")
        }
        let told = ToldOnce(stop: .disk, rows: [toldOfTheRowKept ? row.id : "サンプルの行"])
        kept.value = told
        let entering = Task { await model.enterDemo() }
        try await until("the demo's cache never took the real one's place") { model.store !== real }
        await turn.letGo()
        _ = try await within(10, "the queue's turn held was never over") { await holding.value }
        try await within(10, "the demo was never entered") { await entering.value }

        if toldOfTheRowKept {
            try await afterTheQueuesTurn()
            XCTAssertEqual(kept.value, told, "forgotten while the reservation told of still waits in the real queue")
        } else {
            try await afterTheQueuesTurn(until: { kept.value == ToldOnce(stop: .disk) })
            XCTAssertEqual(kept.value, ToldOnce(stop: .disk),
                           "a reservation no longer in the queue still told of once the demo began")
        }
    }

    /// The other way round: a forgetting asked in the demo -- a reservation made by hand on the demo's television,
    /// given up on, so that it is kept to go by itself and takes no turn of the queue's -- that waits for the
    /// queue's turn while the demo ends is not made: what was told is of the real television, and the real queue
    /// is not read for a forgetting the demo asked. Told of: a reservation not in the real queue, which a
    /// forgetting made of the real queue would tell of no more. The real television is silent, so that its connect
    /// as the demo ends sends nothing and forgets nothing of its own. The test holds the queue's turn while the
    /// reservation is made and the demo ended, and lets it go once the real cache has taken the demo's place; the
    /// real recorder's connect, whose sending waits for the turn, ends after it. Once the queue's turn has come
    /// round, what was told is as it was.
    func testAForgettingAskedInTheDemoIsNotMadeThoughTheDemoHasEndedByItsTurn() async throws {
        let home = try await launch(with: NamedRecorder(1))
        let (model, television) = (home.model, home.television)
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let kept = KeptIn(model.defaults, DefaultsKey.tvTold)
        let told = ToldOnce(stop: .disk, rows: ["サンプルの行"])
        kept.value = told
        await television.goSilent()
        await model.enterDemo()
        try await untilIdle(model)
        XCTAssertTrue(model.demo, "set up wrong: the demo was not entered")
        expectEqual(await model.findTV(at: DemoTV.host), .on(model: DemoTV.model))
        expectEqual(await model.registerTV(at: DemoTV.host, pin: nil), .pinNeeded)
        expectEqual(await model.registerTV(at: DemoTV.host, pin: DemoTV.pin), .registered)
        try await untilTheTelevisionIsConnected(model)
        let link = try XCTUnwrap(model.tv)
        await model.theDemo?.television.goSilent()
        _ = await link.ensureUp(evenIfRecent: true)
        XCTAssertTrue(link.session.gaveUp, "set up wrong: the demo's television was meant to be given up on")
        let theDemos = try XCTUnwrap(model.store)
        let programme = try await theDemosProgramme(model, in: theDemos)
        try await afterTheQueuesTurn()
        let turn = Held()
        addTeardownBlock { await turn.letGo() }
        let holding = Task { await PendingQueue.betweenFlushes { await turn.wait() } }
        try await within(10, "the queue's turn was never had") { await turn.untilCome() }

        let reserved = try await within(10, "the reservation never came back while the queue's turn was held") {
            await model.reserve(programme, on: .tv, quality: "DR", repeating: "none")
        }
        guard case .waiting(let row, _) = reserved, row.problem == nil else {
            return XCTFail("set up wrong: the reservation was meant to be kept to go by itself: \(reserved)")
        }
        let leaving = Task { await model.leaveDemo() }
        try await until("the real cache never took the demo's place") {
            !model.demo && model.store.map { $0 !== theDemos } == true
        }
        await turn.letGo()
        _ = try await within(10, "the queue's turn held was never over") { await holding.value }
        try await within(10, "the demo was never left") { await leaving.value }
        try await afterTheQueuesTurn()

        XCTAssertEqual(kept.value, told, "a forgetting asked in the demo was made of the real queue once it had ended")
    }
}
