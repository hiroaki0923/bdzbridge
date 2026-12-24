import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// A programme reserved on the recorder, and the question of what its reservation would clash with, asked of the
/// driver itself (`RecorderDriver.reserve`, `conflicts`): what each hands back, the line on screen while a
/// reservation is out, what the line of what went wrong holds, whether the recorder is lost, what is kept on the
/// phone and what is said where the phone cannot keep it, and what the recorder was asked: alone, where nothing may
/// be written, beside a check, a connect or another recorder's arrival. What a round for one row is read as, case by
/// case, is held in `OneRowTests`; what waits for the USB slot first, in `RecorderDriverAcrossAConnectTests` and the
/// app's tests. On a link of each test's own to a recorder that plays its answers (`PlayingRecorder`), with a cache
/// to keep what waits in.
@MainActor
final class RecorderReservingTests: XCTestCase {
    private static let list = "X_GetRecordScheduleList"
    private static let create = "X_CreateRecordSchedule"
    private static let clashes = "X_GetConflictList"
    private static let whoItIs = "description.xml"
    /// What an attach reads the USB slot by, last.
    private static let slot = "X_GetMediaInfo"
    /// A line an earlier operation left on the screen.
    private static let left = "left by the request before"
    private static let busy = RecorderError.busy(action: "description.xml").explanation
    /// Whether what runs is a sending a test started of its own, for a hook that starts one to tell its calls apart.
    @TaskLocal private static var inASending = false

    // MARK: - a reservation

    /// A reservation the recorder takes is under its own line from the read its round opens with, through the
    /// create, to the read after it: one line up for the whole, with no read's own beside it. It is made, the list
    /// read after it is handed back, the line is down once it is over, nothing waits on the phone, and the
    /// recorder was asked those three things once each.
    func testAReservationIsUnderItsOwnLineThroughItsRoundAndIsReadBack() async throws {
        let scene = try await connected(lists: [Self.answer([]), Self.answer([Self.made])])
        let begun = scene.world.begun.count
        await scene.recorder.holdTheNext(Self.list)
        let asking = Task { await self.reserve(scene.driver) }
        for (held, next) in [("the read its round opens with", Self.create), ("the create", Self.list),
                             ("the read after it", nil)] as [(String, String?)] {
            try await scene.recorder.whenHeld()
            XCTAssertEqual(scene.world.line, RecorderDriver.reservingLine, held)
            if let next { await scene.recorder.holdTheNext(next) }
            await scene.recorder.letGo()
        }

        let came = try await within(10, "the reservation never came back") { await asking.value }
        XCTAssertEqual(came.reserved, .made(saying: nil))
        XCTAssertEqual(came.list, try Self.rows([Self.made]))
        XCTAssertEqual(Array(scene.world.begun.dropFirst(begun)), [RecorderDriver.reservingLine])
        XCTAssertNil(scene.world.line)
        expectEqual(try await scene.store.pendingReservations(), [], "a reservation the recorder took waits")
        expectEqual(await scene.recorder.actions, [Self.list, Self.create, Self.list])
    }

    /// A mode or a repeat the tables do not know builds nothing to send: the reservation is not done, says so, and
    /// asks nothing, keeps nothing, puts no line up and leaves the line as it was.
    func testAReservationInAModeOrARepeatNobodyKnowsAsksAndKeepsNothing() async throws {
        let scene = try await connected()
        let begun = scene.world.begun.count
        for (quality, repeating) in [("知らない画質", "none"), ("DR", "知らない繰り返し")] {
            let came = await scene.driver.reserve(Self.programme, quality: quality, repeating: repeating,
                                                  disk: RecorderDisk.internalID)
            XCTAssertEqual(came.reserved, .notDone(RecorderDriver.notInTheTables), quality + repeating)
            XCTAssertNil(came.list, quality + repeating)
        }
        XCTAssertEqual(scene.world.problem, Self.left)
        XCTAssertEqual(scene.world.begun.count, begun, "a line went up")
        expectEqual(try await scene.store.pendingReservations(), [], "a reservation nobody can send was kept")
        expectEqual(await scene.recorder.actions, [], "something was asked")
    }

    /// One the recorder does not make is kept on the phone as its round left it, and none is sent twice: turned
    /// down with a code of its own -- 831, a channel it cannot receive -- it waits with the recorder's words as its
    /// reason, for the reader, and the line is left as it was; busy through both tries after the first, it waits
    /// with no reason, to go by itself, the line left as well; and met by silence at the create, it may have been
    /// made all the same, so it is held for the reader with the sentence the round writes on it, which the line
    /// says, and the recorder is lost. Nothing is read after any of them.
    func testAReservationTheRecorderDoesNotMakeIsKeptAsItsRoundLeftIt() async throws {
        let cases: [(name: String, answer: HTTPResponse?, asked: [String], reason: String?, saying: String,
                     line: String)] = [
            ("turned down", Stub.fault("831"), [Self.list, Self.create], Self.fault("831", Self.create),
             Self.fault("831", Self.create), Self.left),
            ("busy", HTTPResponse(statusCode: 503), [Self.list, Self.create, Self.create, Self.create], nil,
             RecorderDriver.waitsPassedOver, Self.left),
            ("met by silence", nil, [Self.list, Self.create], RecorderDriver.heldAfterSilence,
             RecorderDriver.heldAfterSilence, RecorderDriver.heldAfterSilence),
        ]
        for (name, answer, asked, reason, saying, line) in cases {
            let scene = try await connected(create: answer ?? Stub.soap(Self.create))
            if answer == nil { await scene.recorder.sayNothing(to: Self.create) }
            let came = await reserve(scene.driver)

            let waiting = try await scene.store.pendingReservations()
            XCTAssertEqual(waiting.map(\.request.eventID), [Self.programme.eventID], "\(name): not kept")
            XCTAssertEqual(waiting.first?.problem, reason, name)
            XCTAssertEqual(came.reserved, waiting.first.map { .waiting($0, saying: saying) }, name)
            XCTAssertEqual(scene.world.problem, line, name)
            XCTAssertNil(scene.world.line, name)
            XCTAssertEqual(scene.link.session.gaveUp, answer == nil, name)
            expectEqual(await scene.recorder.actions, asked, name)
        }
    }

    /// Where nothing may be written, a reservation is kept on the phone at once, to go once the recorder has said
    /// which it is, with nothing asked for it and no line of its own: during a connect, its ask of who answers
    /// held, with the app still connected from the attach before; and after a first connect the recorder answered
    /// busy as it was asked which it is. Each leaves the line as it was. After a check that heard the recorder
    /// busy as it was asked who it is, the reservation's own check asks again, however lately the recorder
    /// answered, hears busy again through the client's tries, and keeps it unsent, saying on the line what it
    /// heard.
    func testAReservationIsKeptWithNothingWrittenWhereNothingMayBeWritten() async throws {
        func keptUnsent(_ scene: Scene, _ state: String) async throws {
            let line = scene.world.line
            let came = try await within(10, "the reservation waited, \(state)") { await self.reserve(scene.driver) }
            let waiting = try await scene.store.pendingReservations()
            XCTAssertEqual(waiting.map(\.request.eventID), [Self.programme.eventID], "\(state): not kept")
            XCTAssertEqual(came.reserved, waiting.first.map { .waiting($0, saying: RecorderDriver.keptUnsent) }, state)
            XCTAssertNil(came.list, state)
            XCTAssertEqual(scene.world.line, line, state)
        }

        // During a connect.
        var scene = try await connected()
        await scene.recorder.holdTheNext(Self.whoItIs)
        let connecting = Task { await scene.link.connect() }
        try await scene.recorder.whenHeld()
        XCTAssertTrue(scene.link.session.connected, "the attach before was meant to stand")
        var begun = scene.world.begun.count
        try await keptUnsent(scene, "during a connect")
        XCTAssertEqual(scene.world.problem, Self.left, "during a connect")
        XCTAssertEqual(scene.world.begun.count, begun, "a line went up during a connect")
        await scene.recorder.letGo()
        await connecting.value
        expectFalse(await scene.recorder.actions.contains(Self.create), "a reservation was sent during a connect")

        // After a first connect answered busy.
        scene = try linked()
        await scene.recorder.beBusyWhenAskedWhoItIs()
        await scene.link.connect()
        XCTAssertFalse(scene.link.session.connected, "the recorder was meant not to have said which it is")
        await scene.recorder.forget()
        scene.world.problem = Self.left
        begun = scene.world.begun.count
        try await keptUnsent(scene, "after a first connect answered busy")
        XCTAssertEqual(scene.world.problem, Self.left, "after a first connect answered busy")
        XCTAssertEqual(scene.world.begun.count, begun, "a line went up after a first connect answered busy")
        expectEqual(await scene.recorder.actions, [], "something was asked after a first connect answered busy")

        // After a check that heard it busy.
        scene = try await connected()
        await scene.recorder.beBusyWhenAskedWhoItIs()
        expectTrue(await scene.link.ensureUp(evenIfRecent: true), "a recorder that answered busy was taken for gone")
        await scene.recorder.forget()
        scene.world.problem = Self.left
        try await keptUnsent(scene, "after a check that heard it busy")
        XCTAssertEqual(scene.world.problem, Self.busy, "the reservation kept did not say what its check heard")
        expectEqual(await scene.recorder.actions, Array(repeating: Self.whoItIs, count: 3),
                    "the reservation was sent, or its check did not ask again who answers")
    }

    /// A reservation asked while a check is out, which is silent to it, wakes the recorder and is then turned away
    /// by the waking's attach, hearing it busy as it asks which it is: nothing was sent, and the reservation is kept
    /// on the phone unsent, with what the attach said left on the line.
    func testAReservationBesideAWakingTurnedAwayIsKeptUnsent() async throws {
        let world = LinkWorld()
        let store = try temporaryStore()
        world.cache = store
        let recorder = try ScriptedRecorder(at: Stub.host, udn: DeviceLinkTests.udn, world: world)
        let holding = RecorderReservations([], guide: Data())
        await recorder.keep(holding)
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: DeviceLinkTests.mac), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")
        // The probe, the waking's ask, and the attach's with the two tries a client makes after a 503.
        await recorder.hold()
        await recorder.answerNext(.silence, .itself, .busy, .busy, .busy)
        let check = Task { await link.ensureUp(evenIfRecent: true) }
        try await RecorderDriverBench.whenHeld(recorder)
        world.events = []
        let asking = Task { await self.reserve(driver) }
        await eventually { world.line == RecorderDriver.reservingLine }
        XCTAssertEqual(world.line, RecorderDriver.reservingLine, "the reservation never put its line up")
        // Turns for it to have reached the check.
        await aThousandTurns()
        await recorder.letGo()

        expectFalse(await check.value, "the check was meant to be turned away")
        let came = await asking.value
        let waiting = try await store.pendingReservations()
        XCTAssertEqual(waiting.map(\.request.eventID), [Self.programme.eventID], "not kept")
        XCTAssertEqual(came.reserved, waiting.first.map { .waiting($0, saying: RecorderDriver.keptUnsent) })
        XCTAssertEqual(world.problem, Self.busy, "the reservation wrote over what the attach said")
        XCTAssertNil(world.line)
        XCTAssertEqual(world.events.filter { $0.hasPrefix("ask") && !$0.hasPrefix("ask description.xml") }, [],
                       "something was sent")
        expectEqual(await holding.made.count, 0)
    }

    // MARK: - a reservation the phone cannot keep

    /// A reservation the recorder cannot be sent now -- never connected to -- is kept on the phone, and one the
    /// phone cannot keep has been made nowhere: with no cache, and with one another connection holds a write on for
    /// longer than the cache waits, it is not done, saying why -- that there is no cache, or how the write failed --
    /// nothing waits, nothing is asked of the recorder, and the line is left as it was. Whether one was kept is said
    /// by its write alone: with the queue behind a view that fails every read of a row, a reservation written is
    /// kept unsent all the same, and waits once the queue is put back.
    func testAReservationThatCannotBeKeptOnThePhoneIsNotDone() async throws {
        var scene = try linked()
        scene.world.problem = Self.left
        scene.world.cache = nil
        let without = await reserve(scene.driver).reserved
        XCTAssertEqual(without, .notDone(PendingQueue.noCache))
        expectEqual(await scene.recorder.actions, [], "the recorder was asked for a reservation not kept")
        XCTAssertEqual(scene.world.problem, Self.left)

        // The lock is held on purpose and the wait for it cut short: what is tested is giving up.
        scene = try linked()
        scene.world.problem = Self.left
        var path = temporaryPath()
        let impatient = try GuideStore(path: path, busyTimeoutMilliseconds: 200)
        scene.world.cache = impatient
        let writer = try Sqlite(path: path)
        try writer.execute("BEGIN IMMEDIATE")
        let locked = await reserve(scene.driver).reserved
        // How a write of the queue fails behind that lock, written the same way.
        var failed: (any Error)?
        do { try await impatient.queue(pending("ロックの間の書き込み", eventID: 1)) } catch { failed = error }
        try writer.execute("ROLLBACK")
        let how = try XCTUnwrap(failed, "set up wrong: the queue could be written behind the lock")
        XCTAssertEqual(locked, .notDone(PendingQueue.couldNotBeKept(how)))
        expectEqual(try await impatient.pendingReservations(), [], "a reservation not kept waits")
        expectEqual(await scene.recorder.actions, [], "the recorder was asked for a reservation not kept")
        XCTAssertEqual(scene.world.problem, Self.left)

        scene = try linked()
        path = temporaryPath()
        let store = try GuideStore(path: path)
        scene.world.cache = store
        let behind = try Sqlite(path: path)
        let columns = try behind.query("PRAGMA table_info(pending_reservations)") { $0.string("name") }
        try behind.run("ALTER TABLE pending_reservations RENAME TO behind_a_view")
        // A whole number too large to be one, worked out for each row a read of the view comes upon: an error.
        try behind.run("CREATE VIEW pending_reservations AS "
                       + "SELECT *, abs(-9223372036854775807 - 1) AS overflow FROM behind_a_view")
        try behind.run("CREATE TRIGGER written_through INSTEAD OF INSERT ON pending_reservations BEGIN "
                       + "INSERT OR REPLACE INTO behind_a_view (\(columns.joined(separator: ", "))) "
                       + "VALUES (\(columns.map { "NEW.\($0)" }.joined(separator: ", "))); END")
        let kept = await reserve(scene.driver).reserved
        let unreadable = (try? await store.pendingReservations()) == nil
        try behind.run("DROP VIEW pending_reservations")
        try behind.run("ALTER TABLE behind_a_view RENAME TO pending_reservations")
        XCTAssertTrue(unreadable, "set up wrong: the queue could be read back")
        let waiting = try await store.pendingReservations()
        XCTAssertEqual(waiting.map(\.request.eventID), [Self.programme.eventID], "not kept")
        XCTAssertEqual(kept, waiting.first.map { .waiting($0, saying: RecorderDriver.keptUnsent) })
    }

    // MARK: - a reservation across a let-go

    /// A reservation that joins a check of the recorder, which is let go of before the check answers -- the
    /// address taken away -- and then answered with silence, or busy through the client's tries: nothing was sent,
    /// and the reservation is not kept either -- kept, it would wait as one made for the recorder let go of, and
    /// go to whichever answers next. It is not done, its result saying what let go of the recorder left on the
    /// line, and nothing is created.
    func testAReservationWhoseRecorderIsLetGoOfDuringItsCheckIsNotKept() async throws {
        let said = "the host's word as it let go"
        for (name, answer) in [("silent", { (recorder: PlayingRecorder) in await recorder.sayNothingOfWhoItIs() }),
                               ("busy", { (recorder: PlayingRecorder) in await recorder.beBusyWhenAskedWhoItIs() })] {
            let scene = try await connected()
            await scene.recorder.holdTheNext(Self.whoItIs)
            let check = Task { await scene.link.ensureUp(evenIfRecent: true) }
            try await scene.recorder.whenHeld()
            let asking = Task { await self.reserve(scene.driver) }
            await eventually { scene.world.line == RecorderDriver.reservingLine }
            XCTAssertEqual(scene.world.line, RecorderDriver.reservingLine, "\(name): its line never went up")
            await aThousandTurns()
            scene.link.forgetTheDevice()
            scene.world.problem = said
            await answer(scene.recorder)
            await scene.recorder.letGo()
            _ = await check.value

            let came = try await within(10, "\(name): the reservation never came back") { await asking.value }
            XCTAssertEqual(came.reserved, .notDone(said), name)
            XCTAssertNil(came.list, name)
            expectEqual(try await scene.store.pendingReservations(), [], "\(name): kept for the recorder let go of")
            expectFalse(await scene.recorder.actions.contains(Self.create), "\(name): created")
        }
    }

    /// The same let-go, the check then met by silence, busy through the client's tries, or a fault, with what the
    /// host is told watched: the reservation writes no row on the way, even for a moment, and never tells the host
    /// that the queue changed. Silence and busy end the check as the let-go's. A fault, answered by the recorder,
    /// lets the reservation through the check to its look at whether anything may be sent, which turns it away
    /// there for the recorder let go of, with the line the let-go left as it was and not the fault on it. A row
    /// kept and taken out again would stand on the reservations' list as waiting in between, and a sending to
    /// whichever recorder answers next could take it.
    func testAReservationWhoseRecorderIsLetGoOfDuringItsCheckWritesNoRowOnTheWay() async throws {
        let said = "the host's word as it let go"
        for (name, answer) in [("silent", { (recorder: PlayingRecorder) in await recorder.sayNothingOfWhoItIs() }),
                               ("busy", { (recorder: PlayingRecorder) in await recorder.beBusyWhenAskedWhoItIs() }),
                               ("a fault", { (recorder: PlayingRecorder) in await recorder.faultWhenAskedWhoItIs() })] {
            let scene = try await connected()
            var told = 0
            scene.world.onQueueWritten = { told += 1 }
            await scene.recorder.holdTheNext(Self.whoItIs)
            let check = Task { await scene.link.ensureUp(evenIfRecent: true) }
            try await scene.recorder.whenHeld()
            let asking = Task { await self.reserve(scene.driver) }
            await eventually { scene.world.line == RecorderDriver.reservingLine }
            XCTAssertEqual(scene.world.line, RecorderDriver.reservingLine, "\(name): its line never went up")
            await aThousandTurns()
            scene.link.forgetTheDevice()
            scene.world.problem = said
            await answer(scene.recorder)
            await scene.recorder.letGo()
            _ = await check.value

            let came = try await within(10, "\(name): the reservation never came back") { await asking.value }
            XCTAssertEqual(came.reserved, .notDone(said), name)
            XCTAssertEqual(scene.world.problem, said, "\(name): the line the let-go left was written over")
            XCTAssertEqual(told, 0, "\(name): a row was kept, and the host told the queue had changed")
            expectEqual(try await scene.store.pendingReservations(), [], "\(name): kept for the recorder let go of")
        }
    }

    /// A reservation that joins a check of the recorder which ends waiting for the permission, the recorder then
    /// let go of in the moment between the check's answer and the reservation's going on -- a job of the main
    /// actor's that comes first, as the reader's choice of another recorder can once the check is down. The check
    /// has answered for the recorder in play as it began, so what decides is the reservation's own look at the
    /// let-go: nothing is kept, even for a moment, the host is not told that the queue changed, nothing is created,
    /// and the reservation is not done, saying what let go of the recorder left on the line.
    func testAReservationWhoseRecorderIsLetGoOfAsItsCheckEndsKeepsNothing() async throws {
        let said = "the host's word as it let go"
        let scene = try await connected()
        var rowsSeen: [[PendingReservation]] = []
        scene.world.onQueueWritten = { rowsSeen.append((try? await scene.store.pendingReservations()) ?? []) }
        scene.world.blocked = true
        scene.world.onWaitForPermission = {
            Task { @MainActor in
                scene.link.forgetTheDevice()
                scene.world.problem = said
                scene.world.put("let go")
            }
        }
        await scene.recorder.holdTheNext(Self.whoItIs)
        let check = Task { await scene.link.check(evenIfRecent: true) }
        try await scene.recorder.whenHeld()
        let asking = Task { await self.reserve(scene.driver) }
        await eventually { scene.world.line == RecorderDriver.reservingLine }
        XCTAssertEqual(scene.world.line, RecorderDriver.reservingLine, "its line never went up")
        await aThousandTurns()
        await scene.recorder.sayNothingOfWhoItIs()
        await scene.recorder.letGo()
        let checked = await check.value
        if case .notUp(.waitingForPermission) = checked {} else {
            XCTFail("set up wrong: the check was meant to answer for the recorder in play as it began: \(checked)")
        }

        let came = try await within(10, "the reservation never came back") { await asking.value }
        XCTAssertEqual(scene.world.count("let go"), 1, "set up wrong: the recorder was never let go of")
        XCTAssertEqual(came.reserved, .notDone(said))
        XCTAssertNil(came.list)
        XCTAssertEqual(rowsSeen, [], "a row was kept for the recorder let go of, the host told that the queue changed")
        expectEqual(try await scene.store.pendingReservations(), [], "kept for the recorder let go of")
        expectFalse(await scene.recorder.actions.contains(Self.create), "created")
    }

    /// A reservation that waits for the queue's turn to keep its row -- a sending of what waits holds it, its create
    /// out -- and whose recorder is let go of meanwhile. The row is never written, even for a moment: the cache is
    /// not taken to write it in once the recorder has been let go of, the host is never told that the queue changed
    /// with it in, nothing more is created, and the reservation is not done, saying what let go of the recorder left
    /// on the line.
    func testAReservationWhoseRecorderIsLetGoOfWhileItWaitsForTheQueuesTurnWritesNothing() async throws {
        let said = "the host's word as it let go"
        let scene = try await connected()
        let before = pending("サンプル紀行", eventID: 0x3122, start: Self.programme.start + 3600)
        try await scene.store.queue(before)
        await scene.recorder.holdTheNext(Self.create)
        let sending = Task { await scene.driver.sendWhatWaits() }
        try await scene.recorder.whenHeld()
        var rowsSeen: [[PendingReservation]] = []
        scene.world.onQueueWritten = {
            let others = ((try? await scene.store.pendingReservations()) ?? []).filter { $0.id != before.id }
            if !others.isEmpty { rowsSeen.append(others) }
        }
        let asking = Task { await self.reserve(scene.driver) }
        let inLine = await eventually { await PendingQueue.inLineForTheTurn == 2 }
        XCTAssertTrue(inLine, "set up wrong: the reservation never waited for the queue's turn")
        scene.link.forgetTheDevice()
        scene.world.problem = said
        scene.world.onCacheTaken = { scene.world.put("cache taken") }
        await scene.recorder.letGo()

        _ = try await within(10, "the sending never came back") { await sending.value }
        let came = try await within(10, "the reservation never came back") { await asking.value }
        XCTAssertEqual(came.reserved, .notDone(said))
        XCTAssertNil(came.list)
        XCTAssertEqual(scene.world.count("cache taken"), 0,
                       "the cache was taken to keep a row for the recorder let go of")
        XCTAssertEqual(rowsSeen, [], "a row was kept for the recorder let go of, the host told that the queue changed")
        expectEqual(await scene.recorder.actions.filter { $0 == Self.create }.count, 1, "the reservation was created")
        expectEqual(try await scene.store.pendingReservations().filter { $0.id != before.id }, [],
                    "kept for the recorder let go of")
    }

    /// Another recorder describing itself on the client the link holds as the reservation's row is about to be
    /// written -- the cache taken to write it in, after every look the reservation makes before it -- over a cache
    /// the newcomer has claimed already, so that the row would wait with no reason. The newcomer's sending starts
    /// as the arrival lands, as the attach that heard it starts one; and whenever the host is told that the queue
    /// changed by anything but such a sending, another is run to its end before the host answers. Nothing is
    /// created on the newcomer, nothing waits, and the reservation is not done, saying that another recorder
    /// answered.
    func testAReservationWhoseRowIsWrittenAsAnotherRecorderArrivesIsNotSentToTheNewcomer() async throws {
        let newcomer = try XCTUnwrap(Discovery.parseDescription(try Vectors.descriptionXML(udn: LinkPartsTests.another),
                                                                host: Stub.host, location: "", via: "test"))
        let scene = try await connected()
        let claimed = try await scene.store.claim(for: newcomer,
                                                  holdingTheQueueWith: RecorderDriver.heldForAnotherRecorder)
        XCTAssertEqual(claimed, .another, "set up wrong: the cache was not the recorder before's")
        var sendings: [Task<Void, Never>] = []
        scene.world.onCacheTaken = {
            guard scene.world.line == RecorderDriver.reservingLine else { return }
            scene.world.onCacheTaken = nil
            XCTAssertEqual(scene.link.session.described(newcomer, heardBy: scene.link.client), .another,
                           "set up wrong: the newcomer was not taken for another recorder")
            scene.world.put("arrived")
            sendings.append(Task { await Self.$inASending.withValue(true) { _ = await scene.driver.sendWhatWaits() } })
        }
        scene.world.onQueueWritten = {
            guard !Self.inASending else { return }
            await Self.$inASending.withValue(true) { _ = await scene.driver.sendWhatWaits() }
        }

        let came = try await within(10, "the reservation never came back") { await self.reserve(scene.driver) }
        for sending in sendings {
            try await within(10, "the newcomer's sending never came back") { await sending.value }
        }

        XCTAssertEqual(scene.world.count("arrived"), 1, "set up wrong: the newcomer never arrived")
        XCTAssertEqual(came.reserved, .notDone(RecorderDriver.anotherAnswered))
        XCTAssertNil(came.list)
        expectFalse(await scene.recorder.actions.contains(Self.create), "made on the newcomer")
        expectEqual(try await scene.store.pendingReservations(), [], "kept for the recorder let go of")
    }

    /// Another recorder describing itself while the create is out, on the client the link holds, as a waking's
    /// attach hears it. Taken, the reservation is made on the recorder it was asked of, and no list is handed back:
    /// the one read after it is the recorder's let go of. Met by silence, it may have been made there: the result
    /// and the line say so, and the newcomer is neither lost nor given up on. Turned down, it is not done, another
    /// recorder having answered.
    /// None of them is left waiting on the phone -- kept, it would go to the newcomer -- and none is sent twice.
    func testAReservationWhoseCreateIsOutAsAnotherRecorderArrivesIsNotLeftWaiting() async throws {
        let newcomer = try XCTUnwrap(Discovery.parseDescription(try Vectors.descriptionXML(udn: LinkPartsTests.another),
                                                                host: Stub.host, location: "", via: "test"))
        let cases: [(name: String, answer: HTTPResponse?, reserved: Reserved, line: String, asked: [String])] = [
            ("taken", Stub.soap(Self.create), .made(saying: nil), Self.left, [Self.list, Self.create, Self.list]),
            ("met by silence", nil, .notDone(RecorderDriver.mayHaveArrived), RecorderDriver.mayHaveArrived,
             [Self.list, Self.create]),
            ("turned down", Stub.fault("831"), .notDone(RecorderDriver.anotherAnswered), Self.left,
             [Self.list, Self.create]),
        ]
        for (name, answer, reserved, line, asked) in cases {
            let scene = try await connected(lists: [Self.answer([]), Self.answer([Self.made])],
                                            create: answer ?? Stub.soap(Self.create))
            await scene.recorder.holdTheNext(Self.create)
            let asking = Task { await self.reserve(scene.driver) }
            try await scene.recorder.whenHeld()
            XCTAssertEqual(scene.link.session.described(newcomer, heardBy: scene.link.client), .another, name)
            scene.world.problem = Self.left
            if answer == nil { await scene.recorder.sayNothing(to: Self.create) }
            await scene.recorder.letGo()

            let came = try await within(10, "\(name): the reservation never came back") { await asking.value }
            XCTAssertEqual(came.reserved, reserved, name)
            XCTAssertNil(came.list, name)
            XCTAssertEqual(scene.world.problem, line, name)
            XCTAssertFalse(scene.link.session.gaveUp, "\(name): the newcomer was given up on")
            XCTAssertTrue(scene.link.session.connected, "\(name): the newcomer was lost")
            expectEqual(try await scene.store.pendingReservations(), [], "\(name): left waiting for the newcomer")
            expectEqual(await scene.recorder.actions, asked, name)
        }
    }

    // MARK: - what would clash

    /// The question of what a reservation would clash with hands back what the recorder found, none or a
    /// reservation at the programme's own hour, and leaves the line as it was: it is asked as a programme's sheet
    /// opens, before anybody has asked for anything. It puts no line up and asks nothing else of a recorder that
    /// answered a moment ago.
    func testWhatWouldClashIsHandedBackAndTheLineIsLeft() async throws {
        let clash = "サンプル特番「重なる時間」"
        let item = "<xsrs xmlns=\"\(Upnp.xsrsMetadataNamespace)\"><item id=\"0x00000000000a94ff\">"
            + "<title>\(clash)</title>"
            + "<scheduledStartDateTime>\(RecorderTime.format(Self.programme.start))</scheduledStartDateTime>"
            + "<scheduledDuration>1800</scheduledDuration></item></xsrs>"
        for (answer, titles) in [(Stub.soap(Self.clashes, result: ""), [String]()),
                                 (Stub.soap(Self.clashes, result: item), [clash])] {
            let scene = try await connected(clashes: answer)
            let begun = scene.world.begun.count
            expectEqual(await clashes(scene.driver)?.map(\.title), titles)
            XCTAssertEqual(scene.world.problem, Self.left, "the question cleared a failure nobody had read")
            XCTAssertEqual(scene.world.begun.count, begun, "the question put a line up")
            expectEqual(await scene.recorder.actions, [Self.clashes])
        }
    }

    /// Nothing is handed back where nothing is known of the clashes. A mode nobody knows asks nothing and says
    /// nothing. A fault is said on the line, with the recorder kept; silence loses it and is said, under the read's
    /// sentence; and once it is known to be away nothing is asked and nothing said.
    func testAClashCheckThatCannotBeAskedOrFailsHandsBackNothing() async throws {
        let scene = try await connected(clashes: Stub.fault("402"))
        expectNil(await scene.driver.conflicts(for: Self.programme, quality: "知らない画質", repeating: "none",
                                               disk: RecorderDisk.internalID))
        expectEqual(await scene.recorder.actions, [], "a mode nobody knows was asked about")
        XCTAssertEqual(scene.world.problem, Self.left)

        expectNil(await clashes(scene.driver), "a fault was read as an answer")
        XCTAssertEqual(scene.world.problem, Self.fault("402", Self.clashes))
        XCTAssertTrue(scene.link.session.connected, "a refusal was taken for the recorder going")

        await scene.recorder.sayNothing(to: Self.clashes)
        expectNil(await clashes(scene.driver))
        XCTAssertEqual(scene.world.problem, scene.driver.noAnswerLine)
        XCTAssertTrue(scene.link.session.gaveUp, "silence on the question did not give the recorder up")

        await scene.recorder.forget()
        scene.world.problem = Self.left
        expectNil(await clashes(scene.driver))
        expectEqual(await scene.recorder.actions, [], "a recorder known to be away was asked")
        XCTAssertEqual(scene.world.problem, Self.left)
    }

    /// A clash check out when a connect to the same recorder makes a client of its own, whose request then meets
    /// silence on the client before it. That silence is not the recorder's: nothing is handed back, the recorder is
    /// neither lost nor given up on, the line is left as it was after the connect, and nothing is asked again --
    /// nothing was let go of, and the check goes by whether its client is still the one in hand.
    func testAClashCheckOutAcrossAConnectToTheSameRecorderSaysNothingOfItsSilence() async throws {
        let scene = try await connected()
        await scene.recorder.holdTheNext(Self.clashes)
        let asking = Task { await self.clashes(scene.driver) }
        try await scene.recorder.whenHeld()
        let generation = scene.link.generation
        let before = scene.link.client
        await scene.link.connect()
        XCTAssertFalse(scene.link.client === before, "the connect was meant to make a client of its own")
        XCTAssertEqual(scene.link.generation, generation, "the connect was meant to find the same recorder")
        scene.world.problem = Self.left
        await scene.recorder.sayNothing(to: Self.clashes)
        await scene.recorder.letGo()

        let came = try await within(10, "the clash check never came back") { await asking.value }
        XCTAssertNil(came, "a clash check that met silence handed back an answer")
        XCTAssertTrue(scene.link.session.connected, "the silence of a client no longer in hand lost the recorder")
        XCTAssertFalse(scene.link.session.gaveUp, "the silence of a client no longer in hand gave the recorder up")
        XCTAssertEqual(scene.world.problem, Self.left, "the silence of a client no longer in hand was said")
        expectEqual(await scene.recorder.actions.filter { $0 == Self.clashes }.count, 1, "asked again")
    }

    /// After a check that heard the recorder busy as it was asked who it is, the clash check goes on as ever: busy
    /// says nothing of which recorder it is, and the question writes nothing. It is answered, and the line is
    /// left as it was. Beside a check out that ends in silence -- no MAC to wake the recorder at -- it hands back
    /// nothing and asks nothing of its own.
    func testAClashCheckGoesOnAfterABusyCheckAndNotBesideOneThatMetSilence() async throws {
        var scene = try await connected()
        await scene.recorder.beBusyWhenAskedWhoItIs()
        expectTrue(await scene.link.ensureUp(evenIfRecent: true), "a recorder that answered busy was taken for gone")
        await scene.recorder.forget()
        scene.world.problem = Self.left
        expectEqual(await clashes(scene.driver), [], "the clash check was not answered after a busy check")
        XCTAssertEqual(scene.world.problem, Self.left, "the clash check wrote on the line")
        expectEqual(await scene.recorder.actions.filter { $0 == Self.clashes }.count, 1)

        scene = try await connected()
        await scene.recorder.holdTheNext(Self.whoItIs)
        let check = Task { await scene.link.ensureUp(evenIfRecent: true) }
        try await scene.recorder.whenHeld()
        var begun = false
        let asking = Task {
            begun = true
            return await self.clashes(scene.driver)
        }
        await eventually { begun }
        await aThousandTurns()
        await scene.recorder.sayNothingOfWhoItIs()
        await scene.recorder.letGo()
        expectFalse(await check.value, "the check was meant to meet silence")

        let came = try await within(10, "the clash check never came back") { await asking.value }
        XCTAssertNil(came, "a clash check beside a check that met silence handed back an answer")
        expectEqual(await scene.recorder.actions, [Self.whoItIs], "the clash check was asked")
    }

    /// A clash check of a recorder not heard from lately makes sure of it before the question: here the client in
    /// hand, attached, has had no answer at all, which the rule of when to make sure (`LinkRules.needsCheck`) takes
    /// as it takes one older than the doze. The recorder is asked who answers first, and is silent; with a MAC
    /// kept, it is woken, and asked again, and the attach takes it up on that client. The question goes then,
    /// once, as the last thing asked, and its answer is handed back.
    func testAClashCheckMakesSureOfARecorderNotHeardFromLatelyAndWakesItFirst() async throws {
        let scene = try await connected()
        XCTAssertTrue(scene.link.session.remember(mac: DeviceLinkTests.mac), "set up wrong: the MAC was not kept")
        let quiet = scene.driver.makeClient(for: scene.link)
        scene.link.client = quiet
        scene.link.attachedClient = quiet
        XCTAssertTrue(scene.driver.canBeAsked, "set up wrong: the client in hand was meant to be the attached one")
        scene.world.events = []
        await scene.recorder.holdTheNext(Self.whoItIs)
        let asking = Task { await self.clashes(scene.driver) }
        // Who answers, met by silence.
        try await scene.recorder.whenHeld()
        await scene.recorder.sayNothingOfWhoItIs()
        await scene.recorder.holdTheNext(Self.whoItIs)
        await scene.recorder.letGo()
        // The waking's ask, answered.
        try await scene.recorder.whenHeld()
        await scene.recorder.sayWhoItIs()
        await scene.recorder.letGo()

        let came = try await within(10, "the clash check never came back") { await asking.value }
        expectEqual(came, [], "the question was not answered once the recorder was back")
        let asked = await scene.recorder.actions
        XCTAssertEqual(Array(asked.prefix(3)), [Self.whoItIs, Self.whoItIs, Self.whoItIs],
                       "the recorder was not asked who answers, woken and taken up before the question: \(asked)")
        XCTAssertEqual(asked.filter { $0 == Self.clashes }, [Self.clashes], "the question did not go once")
        XCTAssertEqual(asked.last, Self.clashes, "the question did not go once the recorder was back: \(asked)")
        XCTAssertGreaterThanOrEqual(scene.world.events.filter { $0.hasPrefix("packet") }.count, 2,
                                    "the recorder was not woken after the check's own packet: \(scene.world.events)")
        XCTAssertTrue(scene.link.clientIsAttached && !scene.link.offline, "the recorder was not taken up again")
    }

    /// A clash check asked while a check is out, which is silent to it, wakes the recorder and is then turned away
    /// by the waking's attach, hearing it busy as it asks which it is: the check said no, and that alone turns the
    /// question away. The recorder no longer counts as away, something having answered the attach, and the client
    /// in hand is the one it was attached on, which would let the question through, once no check is out, by
    /// everything else the clash check looks at. Nothing is handed back, nothing but who answers is asked, and
    /// what the attach said is left on the line.
    ///
    /// The looks of the clash check's own wait for a check out are held until that check has ended, as the app's
    /// wait outlasts a check of a recorder that answers.
    func testAClashCheckBesideAWakingTurnedAwayAsksNothing() async throws {
        let world = LinkWorld()
        let recorder = try ScriptedRecorder(at: Stub.host, udn: DeviceLinkTests.udn, world: world)
        await recorder.keep(RecorderReservations([], guide: Data()))
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: DeviceLinkTests.mac), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")
        let looks = Latch()
        link.environment.pauseBetweenLooks = { _ in await looks.wait() }
        // The probe, the waking's ask, and the attach's with the two tries a client makes after a 503.
        await recorder.hold()
        await recorder.answerNext(.silence, .itself, .busy, .busy, .busy)
        let check = Task { await link.ensureUp(evenIfRecent: true) }
        try await RecorderDriverBench.whenHeld(recorder)
        world.events = []
        let noted = Noted()
        let asking = Task {
            noted.begun = true
            return await self.clashes(driver)
        }
        await eventually { noted.begun }
        // Turns for it to have reached the check.
        await aThousandTurns()
        await recorder.letGo()
        expectFalse(await check.value, "the check was meant to be turned away")
        await looks.open()

        let came = try await within(10, "the clash check never came back") { await asking.value }
        XCTAssertNil(came, "a clash check beside a check that was turned away handed back an answer")
        XCTAssertTrue(!link.offline && link.clientIsAttached,
                      "set up wrong: the recorder was meant not to be away, on the client attached before")
        XCTAssertEqual(world.problem, Self.busy, "the clash check wrote over what the attach said")
        XCTAssertEqual(world.events.filter { $0.hasPrefix("ask") && !$0.hasPrefix("ask description.xml") }, [],
                       "something was asked")
    }

    /// A clash check asked while a connect is under way, its ask of who answers held: the check before the
    /// question lets it through at once, the connect being at it, and the question waits for the connect's own
    /// client to be attached. That client is attached, and the connect then meets silence as it reads the USB slot:
    /// the recorder is away, though the client in hand is still the attached one, and that the recorder is away
    /// alone turns the question away. Nothing is handed back and the question is not asked.
    ///
    /// The looks of the clash check's wait are held until the connect has ended, as the app's wait outlasts an
    /// attach that answers.
    func testAClashCheckWaitingForAConnectThatMetSilenceAsksNothing() async throws {
        let scene = try await connected()
        let looks = Latch()
        scene.link.environment.pauseBetweenLooks = { _ in await looks.wait() }
        await scene.recorder.holdTheNext(Self.whoItIs)
        let connecting = Task { await scene.link.connect() }
        try await scene.recorder.whenHeld()
        let asking = Task { await self.clashes(scene.driver) }
        await looks.whenWaiting()
        await scene.recorder.sayNothing(to: Self.slot)
        await scene.recorder.letGo()
        try await within(10, "the connect never came back") { await connecting.value }
        XCTAssertTrue(scene.link.session.unreachable && scene.link.clientIsAttached,
                      "set up wrong: the connect was meant to attach its client and then meet silence")
        await looks.open()

        let came = try await within(10, "the clash check never came back") { await asking.value }
        XCTAssertNil(came, "a clash check of a recorder that went silent handed back an answer")
        expectFalse(await scene.recorder.actions.contains(Self.clashes), "the question was asked")
    }

    // MARK: - the scene

    private typealias Scene = (world: LinkWorld, link: DeviceLink, driver: RecorderDriver, recorder: PlayingRecorder,
                               store: GuideStore)

    /// A recorder connected to a moment ago that gives `lists` in turn, the last again once they run out, answers
    /// a create with `create` and the clash check with `clashes`, with nothing put down yet and a line left.
    private func connected(lists: [HTTPResponse] = [answer([])], create: HTTPResponse = Stub.soap(create),
                           clashes: HTTPResponse = Stub.soap(clashes, result: "")) async throws -> Scene {
        let scene = try linked(lists: lists, create: create, clashes: clashes)
        await scene.link.connect()
        XCTAssertTrue(scene.link.session.connected && scene.link.clientIsAttached,
                      scene.world.problem ?? "no reason given")
        await scene.recorder.forget()
        scene.world.problem = Self.left
        return scene
    }

    /// The same recorder and link, with nothing asked yet, and a cache of the test's own.
    private func linked(lists: [HTTPResponse] = [answer([])], create: HTTPResponse = Stub.soap(create),
                        clashes: HTTPResponse = Stub.soap(clashes, result: "")) throws -> Scene {
        let world = LinkWorld()
        let store = try temporaryStore()
        world.cache = store
        let recorder = try PlayingRecorder([Self.list: lists, Self.create: [create], Self.clashes: [clashes]],
                                           udn: DeviceLinkTests.udn)
        addTeardownBlock { await recorder.letGo() }
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        return (world, link, driver, recorder, store)
    }

    private func reserve(_ driver: RecorderDriver) async -> (reserved: Reserved, list: [Reservation]?) {
        await driver.reserve(Self.programme, quality: "DR", repeating: "none", disk: RecorderDisk.internalID)
    }

    private func clashes(_ driver: RecorderDriver) async -> [Reservation]? {
        await driver.conflicts(for: Self.programme, quality: "DR", repeating: "none", disk: RecorderDisk.internalID)
    }

    /// A programme of the guide two hours from now, at a whole second.
    private static let programme: GuideProgramRow = {
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 7200).rounded(.down))
        return GuideProgramRow(broadcasting: "td", serviceID: 0x400, serviceName: "サンプルテレビ", eventID: 0x3121,
                               start: start, end: start + 1800, title: "サンプル劇場", summary: "", extended: "",
                               genres: [], copyControl: 0, parental: 0, isReference: false,
                               referenceServiceID: nil, referenceEventID: nil)
    }()

    /// The reservation of it as the recorder lists it once made.
    private static var made: (id: String, request: ReservationRequest) {
        ("0x9001", ReservationRequest(program: programme, quality: "DR", repeating: "none",
                                      destination: RecorderDisk.internalID)!)
    }

    private static func answer(_ rows: [(id: String, request: ReservationRequest)]) -> HTTPResponse {
        Stub.soap(list, result: listing(rows), totalMatches: rows.count)
    }

    private static func rows(_ rows: [(id: String, request: ReservationRequest)]) throws -> [Reservation] {
        try XsrsParse.items(inResult: listing(rows)).compactMap(XsrsParse.reservation)
    }

    private static func listing(_ rows: [(id: String, request: ReservationRequest)]) -> String {
        let open = "<xsrs xmlns=\"\(Upnp.xsrsMetadataNamespace)\">", close = "</xsrs>"
        let items = rows.map {
            XsrsElements.update(id: $0.id, $0.request).replacingOccurrences(of: open, with: "")
                .replacingOccurrences(of: close, with: "")
        }
        return open + items.joined() + close
    }

    private static func fault(_ code: String, _ action: String) -> String {
        RecorderError.soap(action: action, status: 500, code: code, body: "").explanation
    }
}
