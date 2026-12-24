import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest

/// The order of the recorder's overnight run (`RecorderDriver.refreshWithNoScreen`), asked of a recorder that
/// answers it the whole way: who is there, what waits sent, the USB slot, the free space, where the guide's files
/// are, and every type of the guide. What a night asks and in which order, what it hands over and what it hands
/// back, and what silence part-way, its time running out between two requests, the cache made over to another
/// recorder meanwhile and a cache whose owner cannot be read just then each come to. What it tells once is
/// `RecorderToldOnceTests`'; its packet and whom it takes for the cache's own recorder, `NoScreenReachTests`'; its
/// guide's run, `GuideRefreshTests`'. No night here is handed a next run, so that nothing is told once, but where
/// said. Every value is invented.
///
/// On the main actor, as the app's tests are: a failure recorded off it by the last assertion of an async test
/// has been seen to go unrecorded, the test ending with one failure fewer than it had.
@MainActor
final class RecorderNightTests: XCTestCase {
    // MARK: - the scene

    /// Half past noon in Japan on 18 May 2033, when the reservations here start unless said, and the overnight run
    /// asked for next, an hour after it: none of them is over at any hour the tests are run.
    private static let start = Date(timeIntervalSince1970: 2_000_000_000)
    private static let nextRun = start + 3600

    /// The slot's wait before something that names it is sent, as a client is given it: three reads, a
    /// thousandth of a second apart.
    private static let settling = SlotSettling(every: .milliseconds(1), for: .milliseconds(2))

    /// A second recorder's name, beside the first's, which the vectors' recorder carries.
    private static let stranger = "uuid:00000000-0000-0000-0000-f84e17000002"

    /// The guide's file of one broadcasting type with a guide in it, four programmes of it.
    private func aGuide() throws -> HTTPResponse {
        HTTPResponse(statusCode: 200, body: try Vectors.data("epg-sample.dat"))
    }

    /// What a recorder of the vectors says it is, under `udn` or its own.
    private static func described(_ udn: String? = nil) async throws -> RecorderDescription {
        let page = HTTPResponse(statusCode: 200, body: Data(try Vectors.descriptionXML(udn: udn).utf8))
        return try await RecorderClient(host: Stub.host, transport: StubTransport(always: page)).describe()
    }

    /// A cache in a file of the test's own that the vectors' recorder has claimed, with `rows` waiting in it, and
    /// its path. Every broadcasting type is marked as answered for a day ahead of now, so that none is behind at
    /// any hour.
    private func home(_ rows: [PendingReservation] = []) async throws -> (store: GuideStore, path: String) {
        let path = temporaryPath()
        let store = try GuideStore(path: path)
        try await store.claim(for: Self.described())
        for type in GuideRefresh.broadcastingTypes {
            try await store.noteNoGuide(broadcasting: type, at: Date().addingTimeInterval(86_400))
        }
        for row in rows { try await store.queue(row) }
        return (store, path)
    }

    /// What waits in `store`, in the order it would be sent: each row by its title, with the reason written on it
    /// where it has one.
    private func rows(_ store: GuideStore) async throws -> [String] {
        try await store.pendingReservations().map { $0.request.title + ($0.problem.map { ": \($0)" } ?? "") }
    }

    /// Puts the cache's `meta` table out of its store's reach from a connection of the test's own, so that whose
    /// cache it is cannot be read, or back. Nothing may open a store on the file meanwhile: it would make itself an
    /// empty table of that name.
    private func owner(away: Bool, in path: String) throws {
        let (from, to) = away ? ("meta", "meta_away") : ("meta_away", "meta")
        try Sqlite(path: path).run("ALTER TABLE \(from) RENAME TO \(to)")
    }

    /// What a night handed back and handed over, and what it asked, in order.
    private struct Ran {
        let stored: Bool
        let found: [Found]
        let heard: [String]

        var kinds: [String] { found.map(\.kind) }

        /// What became of the queue, as the night handed it over.
        var round: PendingQueue.Outcome? {
            found.lazy.compactMap { found -> PendingQueue.Outcome? in
                guard case .queue(let outcome) = found else { return nil }
                return outcome
            }.first
        }
    }

    /// A night of `recorder` over `store`, no packet out, on a client of its own. `told`: what was told before,
    /// the next run handed in with it; with none, no next run and nothing told once. With `kind`, its next request
    /// of that kind is held while `meanwhile` runs, handed the night's task -- cancelled unless said, as the
    /// system's expiry cancels it -- and then let go with whatever else is held. `each` is run in the night's own
    /// task as each thing is handed over.
    private func night(_ recorder: NightRecorder, _ store: GuideStore, givesTheGuide: Bool = true,
                       told: ToldOnce? = nil, heldAt kind: String? = nil,
                       _ meanwhile: (Task<Bool, Never>) async throws -> Void = { $0.cancel() },
                       each: @escaping @Sendable (NightFound) async -> Void = { _ in }) async throws -> Ran {
        let handed = Handed()
        let client = RecorderClient(host: Stub.host, transport: recorder, busyRetryDelay: 0...0,
                                    slotSettling: Self.settling)
        let count = await recorder.heard.count
        var before = 0
        if let kind {
            before = await recorder.asked(kind)
            await recorder.hold(theNext: kind)
            addTeardownBlock { await recorder.letGo() }
        }
        let run = Task {
            await RecorderDriver.refreshWithNoScreen(client, store: store, givesTheGuide: givesTheGuide,
                                                     told: { told ?? ToldOnce() },
                                                     nextRun: told.map { _ in Self.nextRun }, sendPacket: { false },
                                                     found: { found in
                                                         handed.put(Found(found))
                                                         await each(found)
                                                     })
        }
        if let kind {
            try await until("the night never asked for \(kind)") { await recorder.asked(kind) > before }
            try await meanwhile(run)
            await recorder.letGo()
        }
        let stored = await run.value
        return Ran(stored: stored, found: handed.all, heard: Array(await recorder.heard.dropFirst(count)))
    }

    // MARK: - the order

    /// The order of a night. The recorder is asked who it is; what waits is sent, the list read first; the USB
    /// slot is read, then the free space; where the guide's files are; and every type of the guide, in turn,
    /// though the cache has each marked as answered for since the recorder's last rebuild: the night does not go
    /// by the marks. It hands over what became of the queue, then the free space, then that a guide was fetched.
    ///
    /// That last is handed over when a type answered, also with no file to give, which is all this recorder
    /// answers; and what the night hands back is whether a programme was stored, which none was. With every file
    /// answered 500, as a recorder answers that has not built them, no type answered, and nothing is handed over of
    /// the guide. With the first type's file a guide, its logos are asked for after it, and the night hands back
    /// that something was stored. And a row held after silence at an earlier create, beside one that goes, is
    /// passed over and counted as held in what became of the queue, which is what says it is held still.
    func testANightSendsWhatWaitsReadsTheSlotAndTheSpaceAndAsksForEveryTypeOfTheGuide() async throws {
        let morning = pending("朝の番組", eventID: 4321, start: Self.start)
        let (store, _) = try await home([morning])
        let recorder = try NightRecorder()

        var ran = try await night(recorder, store)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.list, Ask.create, Ask.slot, Ask.freeSpace, Ask.port]
                           + Ask.guide)
        XCTAssertEqual(ran.kinds, ["queue", "freeSpace", "fetched"])
        XCTAssertEqual(ran.round?.sent, [morning])
        XCTAssertFalse(ran.stored, "the night said a guide was stored, the recorder having given no file")
        expectEqual(try await rows(store), [], "what was sent still waits")

        for file in Ask.guide { await recorder.answer(file, with: HTTPResponse(statusCode: 500)) }
        ran = try await night(recorder, store)
        XCTAssertEqual(ran.heard, Ask.beforeTheGuide + Ask.guide)
        XCTAssertEqual(ran.kinds, ["queue", "freeSpace"],
                       "a guide was said to be fetched, no type of it having answered")
        XCTAssertFalse(ran.stored)

        await recorder.answer(Ask.guide[0], with: try aGuide())
        ran = try await night(recorder, store)
        XCTAssertEqual(ran.heard, Ask.beforeTheGuide + [Ask.guide[0], Ask.logos[0]] + Ask.guide.dropFirst())
        XCTAssertEqual(ran.kinds, ["queue", "freeSpace", "fetched"])
        XCTAssertTrue(ran.stored, "a guide was stored and the night did not say so")

        let held = pending("夜の番組", eventID: 4324, start: Self.start + 3600, problem: RecorderDriver.heldAfterSilence,
                           hold: .afterSilence)
        let noon = pending("昼の番組", eventID: 4322, start: Self.start + 1800)
        for row in [held, noon] { try await store.queue(row) }
        ran = try await night(recorder, store)
        XCTAssertEqual(ran.round?.sent, [noon])
        XCTAssertEqual(ran.round?.held, [held], "the row held after silence was not counted as held")
        expectEqual(try await rows(store), ["夜の番組: " + RecorderDriver.heldAfterSilence])
    }

    /// What a night tells once is handed over right after what became of the queue, ahead of the free space and
    /// the guide: here its own round makes the reservation told of before, and the notice is to be taken away and
    /// nothing is told of any more.
    func testWhatANightTellsOnceIsHandedOverBeforeTheFreeSpaceAndTheGuide() async throws {
        let evening = pending("夕方の番組", eventID: 4331, start: Self.start)
        let (store, _) = try await home([evening])

        let ran = try await night(try NightRecorder(), store, told: ToldOnce(rows: [evening.id]))

        XCTAssertEqual(ran.kinds, ["queue", "told", "freeSpace", "fetched"])
        XCTAssertEqual(ran.found.dropFirst().first, .told(notYet: nil, withdraws: true, kept: ToldOnce()))
        expectEqual(try await rows(store), [])
    }

    /// A night ends at its first silence, wherever it meets it: whatever it asked next would wait the same silence
    /// out again, of a recorder that has gone.
    ///
    /// At the read of the recorder's list that opens the round of what waits: nothing was sent, the row is as it
    /// was, the round is handed over as one that met silence, and the night ends there -- the slot is not read. At
    /// a reservation's create alone, the recorder answering again after it: the row is held for the reader with its
    /// reason, what became of the queue is handed over, and the night ends there. Silent from the create on, the
    /// same, and a recorder that has gone is asked nothing after the create. On the free space alone: nothing is
    /// handed over of it, and no guide is asked for. (Silent at the slot, which is read between the two, is the
    /// USB disk's own test.) In the guide: the night ends there, and the slot, which a night reads once more after
    /// its guide while a disk known does not answer, is not read again; that a guide was fetched is handed over, a
    /// type having answered before the silence, and what the night hands back is whether a programme was stored
    /// before it -- none where the type that answered had no file to give, and one where it gave a guide.
    func testANightEndsAtItsFirstSilenceHavingHandedOverWhatItHadFound() async throws {
        let (store, _) = try await home([pending("朝の番組", eventID: 4321, start: Self.start)])
        let recorder = try NightRecorder()
        let held = RecorderDriver.heldAfterSilence

        await recorder.answerInTurn(Ask.list, .silence)
        var ran = try await night(recorder, store)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.list], "silence at the read that opens the round")
        XCTAssertEqual(ran.kinds, ["queue"], "silence at the read that opens the round")
        XCTAssertEqual(ran.round?.interrupted, true, "silence at the read that opens the round")
        XCTAssertFalse(ran.stored)
        expectEqual(try await rows(store), ["朝の番組"], "the row is not as it was")

        await recorder.answerInTurn(Ask.create, .silence)
        ran = try await night(recorder, store)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.list, Ask.create], "silence at the create alone")
        XCTAssertEqual(ran.kinds, ["queue"], "silence at the create alone")
        XCTAssertEqual(ran.round?.interrupted, true)
        XCTAssertFalse(ran.stored)
        expectEqual(try await rows(store), ["朝の番組: " + held])

        // The row above is held now, and is not sent again: another, and silence from its create on -- after the
        // recorder has said who it is and given its list.
        try await store.queue(pending("昼の番組", eventID: 4322, start: Self.start + 1800))
        await recorder.goQuiet(after: 2)
        ran = try await night(recorder, store)
        await recorder.speak()
        XCTAssertEqual(ran.heard, [Ask.description, Ask.list, Ask.create], "silence from the create on")
        XCTAssertEqual(ran.kinds, ["queue"], "silence from the create on")
        XCTAssertEqual(ran.round?.interrupted, true)
        XCTAssertFalse(ran.stored)
        expectEqual(try await rows(store), ["朝の番組: " + held, "昼の番組: " + held])

        // Both rows are held, so nothing is read or sent for the queue from here on.
        await recorder.answerInTurn(Ask.freeSpace, .silence)
        ran = try await night(recorder, store)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.slot, Ask.freeSpace], "silence on the free space alone")
        XCTAssertEqual(ran.kinds, ["queue"], "silence on the free space alone")
        XCTAssertFalse(ran.stored)

        try await store.keep(knownUSBDisk: USBSlot.disk())
        await recorder.answerInTurn(Ask.guide[1], .silence)
        ran = try await night(recorder, store)
        XCTAssertEqual(ran.heard, Ask.beforeTheGuide + [Ask.guide[0], Ask.guide[1]], "silence in the guide")
        XCTAssertEqual(ran.kinds, ["queue", "freeSpace", "fetched"], "silence in the guide")
        XCTAssertFalse(ran.stored)

        await recorder.answer(Ask.guide[0], with: try aGuide())
        await recorder.answerInTurn(Ask.guide[1], .silence)
        ran = try await night(recorder, store)
        XCTAssertEqual(ran.heard, Ask.beforeTheGuide + [Ask.guide[0], Ask.logos[0], Ask.guide[1]],
                       "silence in the guide, after a type that gave one")
        XCTAssertEqual(ran.kinds, ["queue", "freeSpace", "fetched"])
        XCTAssertTrue(ran.stored, "a guide stored before the silence was not handed back as stored")
    }

    // MARK: - the time up

    /// A night whose time runs out stops between one step and the next: the request of its own that is under way
    /// is waited for, and nothing is asked after it. Cancelled as it asks who is there, it sends nothing and hands
    /// over nothing, and the queue is as it was. Cancelled while a reservation is being made, it hands over what
    /// became of the queue, in full, and then nothing: the slot is not read. Cancelled while the slot is read: the
    /// free space is not asked for. Cancelled while the free space is asked for, nothing is handed over of it and no
    /// guide is looked for; so with a USB disk in the slot that takes recordings and a recorder that will not say
    /// its own space -- the USB disk's space, which the slot had answered, is not handed over -- and so with no disk
    /// in the slot and a recorder that will not say its own space, where there is nothing to hand over: the night
    /// looks at its task before the guide as well.
    func testANightWhoseTimeIsUpAsksNothingAfterTheRequestThatWasOut() async throws {
        let morning = pending("朝の番組", eventID: 4321, start: Self.start)
        let (store, _) = try await home([morning])
        let recorder = try NightRecorder()

        var ran = try await night(recorder, store, heldAt: Ask.description)
        XCTAssertEqual(ran.heard, [Ask.description], "a night cancelled as it asked who is there went on")
        XCTAssertEqual(ran.kinds, [])
        XCTAssertFalse(ran.stored)
        expectEqual(try await rows(store), ["朝の番組"], "the queue is not as it was")

        ran = try await night(recorder, store, heldAt: Ask.create)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.list, Ask.create],
                       "a night cancelled while a reservation was being made went on")
        XCTAssertEqual(ran.kinds, ["queue"])
        XCTAssertEqual(ran.round?.sent, [morning], "what became of the queue was not handed over in full")
        XCTAssertFalse(ran.stored)
        expectEqual(try await rows(store), [])

        ran = try await night(recorder, store, heldAt: Ask.slot)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.slot],
                       "the free space was asked for by a night whose time ran out as it read the slot")
        XCTAssertEqual(ran.kinds, ["queue"])
        XCTAssertFalse(ran.stored)

        ran = try await night(recorder, store, heldAt: Ask.freeSpace)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.slot, Ask.freeSpace])
        XCTAssertEqual(ran.kinds, ["queue"], "the free space was handed over, the night's time being up")
        XCTAssertFalse(ran.stored)

        await recorder.answer(Ask.slot, with: NightRecorder.slot(USBSlot.answer()))
        await recorder.answer(Ask.freeSpace, with: Stub.fault("402"))
        ran = try await night(recorder, store, heldAt: Ask.freeSpace)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.slot, Ask.freeSpace])
        XCTAssertEqual(ran.kinds, ["queue"], "the USB disk's space was handed over, the night's time being up")

        await recorder.answer(Ask.slot, with: NightRecorder.noDisk)
        ran = try await night(recorder, store, heldAt: Ask.freeSpace)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.slot, Ask.freeSpace],
                       "the guide was looked for by a night whose time ran out as it asked for the free space")
        XCTAssertEqual(ran.kinds, ["queue"])
        XCTAssertFalse(ran.stored)
    }

    /// Cancelled from outside while the first file of the guide is out, a night asks for no further file: the
    /// guide is fetched in the night's own task, which looks for the cancellation before each type. The slot,
    /// which a night reads once more after its guide while the disk known does not answer, is not read again. With
    /// a file the recorder has not built, nothing is handed over of the guide; cancelled while the last file is
    /// out, every file one not built, the slot is not read again either. With the first file a guide, its
    /// programmes are stored, and its logos, which a night asks for after a type's guide, are not asked for; that
    /// a guide was fetched is not handed over, though a type answered: once its time is up a night tells only what
    /// became of the queue, and the time the settings show is not written by a run the system has ended.
    ///
    /// And cancelled while the slot is read once more after a guide, the disk it then answers is not handed over;
    /// that a guide was fetched had been, before the time was up. A telling kept back ends the night, which then
    /// hands back that nothing was stored, though a type of that guide gave programmes: nothing reads what a night
    /// hands back once the system has ended it.
    func testANightWhoseTimeIsUpInItsGuideAsksForNoMoreAndHandsOverNothingOfIt() async throws {
        let (store, _) = try await home()
        try await store.keep(knownUSBDisk: USBSlot.disk())
        let recorder = try NightRecorder()

        await recorder.answer(Ask.guide[0], with: HTTPResponse(statusCode: 500))
        var ran = try await night(recorder, store, heldAt: Ask.guide[0])
        XCTAssertEqual(ran.heard, Ask.beforeTheGuide + [Ask.guide[0]],
                       "a further file was asked for, or the slot read again, once the night's time was up")
        XCTAssertEqual(ran.kinds, ["queue", "freeSpace"],
                       "something was handed over of a guide of which no type answered")
        XCTAssertFalse(ran.stored)

        for file in Ask.guide { await recorder.answer(file, with: HTTPResponse(statusCode: 500)) }
        ran = try await night(recorder, store, heldAt: Ask.guide[3])
        XCTAssertEqual(ran.heard, Ask.beforeTheGuide + Ask.guide,
                       "the slot was read again by a night whose time ran out as its last file was out")
        XCTAssertEqual(ran.kinds, ["queue", "freeSpace"])

        await recorder.answer(Ask.guide[0], with: try aGuide())
        ran = try await night(recorder, store, heldAt: Ask.guide[0])
        XCTAssertEqual(ran.heard, Ask.beforeTheGuide + [Ask.guide[0]],
                       "the logos of the type that came were asked for once the night's time was up")
        XCTAssertEqual(ran.kinds, ["queue", "freeSpace"], "a guide was said to be fetched once the night's time was up")
        XCTAssertFalse(ran.stored)
        expectEqual(try await store.counts()["td"]?.programs, 4, "the type whose file was out is not in the cache")

        ran = try await night(recorder, store, heldAt: Ask.freeSpace) { run in
            await recorder.hold(theNext: Ask.slot)
            await recorder.answer(Ask.slot, with: NightRecorder.slot(USBSlot.answer()))
            let read = await recorder.asked(Ask.slot)
            await recorder.letGo(Ask.freeSpace)
            try await until("the slot was never read again") { await recorder.asked(Ask.slot) == read + 1 }
            run.cancel()
        }
        XCTAssertEqual(ran.kinds, ["queue", "freeSpace", "fetched"],
                       "the USB disk's space, read again after the guide, was handed over once the night's time was up")
        XCTAssertEqual(ran.heard,
                       Ask.beforeTheGuide + [Ask.guide[0], Ask.logos[0]] + Ask.guide.dropFirst() + [Ask.slot])
        XCTAssertFalse(ran.stored, "a guide was handed back as stored by a night that had kept a telling back")
    }

    /// Once its time is up a night hands over of the reservations that waited only what is news, and so that it
    /// holds whatever it was that cut the night short.
    ///
    /// Cancelled while a reservation is being made, the create then meeting silence: the reservation is held for
    /// the reader with its reason, and what became of the queue is handed over with the stop that says so; the
    /// night ends there. Cancelled while the recorder's list is read for the round, the read then meeting silence,
    /// with a reservation whose programme is over ahead of the one to go and one held after silence at an earlier
    /// create behind it: the one dropped is handed over, with the one held counted as held, and with no stop -- the
    /// system's suspension may be what cut the read, and the round is not told as cut short. The same night with
    /// its time not up hands it over with its stop. With nothing dropped ahead of the read there is no news, and
    /// nothing is handed over.
    ///
    /// A night whose time runs out while what became of the queue is being handed over -- as the app posts the
    /// notification -- asks nothing after it: here the telling itself cancels the task it is made in, which is the
    /// night's. And one whose time runs out while the first of two reservations is being made: both go, the round
    /// being finished row by row in a task of its own, which the night's cancellation does not reach -- the
    /// second, to the USB disk the cache knows, waits for the slot to answer a disk first, a wait that ends where
    /// its task is cancelled -- and what became of the queue is handed over, and nothing after it.
    func testANightWhoseTimeIsUpHandsOverOfTheQueueOnlyWhatIsNews() async throws {
        let morning = pending("朝の番組", eventID: 4321, start: Self.start)
        let (store, _) = try await home([morning])
        let recorder = try NightRecorder()

        await recorder.answerInTurn(Ask.create, .silence)
        var ran = try await night(recorder, store, heldAt: Ask.create)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.list, Ask.create],
                       "a night whose time was up went on after a create that met silence")
        XCTAssertEqual(ran.kinds, ["queue"], "the reservation held was not handed over, the night's time being up")
        XCTAssertEqual(ran.round?.stopped, .silent(afterSending: true), "the stop that says it is held was taken off")
        XCTAssertFalse(ran.stored)
        expectEqual(try await rows(store), ["朝の番組: " + RecorderDriver.heldAfterSilence])

        // The morning's, held now, is taken out. One that is over, one to go, which the round reads the recorder's
        // list for, and one held after silence behind them.
        try await store.removePending(morning.id)
        // Over an hour ago, at a whole second, as the queue keeps a start.
        let over = pending("終わった番組", eventID: 4323,
                           start: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down) - 7200))
        let noon = pending("昼の番組", eventID: 4322, start: Self.start + 1800)
        let behind = pending("夜の番組", eventID: 4324, start: Self.start + 3600,
                             problem: RecorderDriver.heldAfterSilence, hold: .afterSilence)
        for row in [over, noon, behind] { try await store.queue(row) }
        let asTheyWere = ["昼の番組", "夜の番組: " + RecorderDriver.heldAfterSilence]
        await recorder.answerInTurn(Ask.list, .silence)
        ran = try await night(recorder, store, heldAt: Ask.list)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.list],
                       "a night whose time was up went on after a read that met silence")
        XCTAssertEqual(ran.kinds, ["queue"], "the reservation dropped was not handed over")
        XCTAssertEqual(ran.round?.expired, [over])
        XCTAssertEqual(ran.round?.held, [behind], "the row held behind the read was not counted as held")
        XCTAssertNil(ran.round?.stopped, "a round cut short once the night's time was up was handed over as cut short")
        expectEqual(try await rows(store), asTheyWere)

        try await store.queue(over)
        await recorder.answerInTurn(Ask.list, .silence)
        ran = try await night(recorder, store)
        XCTAssertEqual(ran.round?.expired, [over])
        XCTAssertEqual(ran.round?.held, [behind])
        XCTAssertEqual(ran.round?.stopped, .silent(afterSending: false), "with its time not up")
        expectEqual(try await rows(store), asTheyWere)

        // Nothing over ahead of the read now.
        await recorder.answerInTurn(Ask.list, .silence)
        ran = try await night(recorder, store, heldAt: Ask.list)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.list])
        XCTAssertEqual(ran.kinds, [], "a round with no news was handed over, the night's time being up")
        expectEqual(try await rows(store), asTheyWere, "the queue is not as it was")

        // The noon's goes now. The night's time is up as that is handed over.
        ran = try await night(recorder, store, each: { found in
            guard case .queue = found else { return }
            withUnsafeCurrentTask { $0?.cancel() }
        })
        XCTAssertEqual(ran.kinds, ["queue"])
        XCTAssertEqual(ran.round?.sent, [noon])
        XCTAssertEqual(ran.heard, [Ask.description, Ask.list, Ask.create],
                       "a night whose time ran out as it handed over what became of the queue went on")
        XCTAssertFalse(ran.stored)

        try await store.removePending(behind.id)
        let first = pending("夕方の番組", eventID: 4325, start: Self.start + 5400)
        var second = pending("深夜の番組", eventID: 4326, start: Self.start + 7200)
        second.request.destination = RecorderDisk.usbID
        for row in [first, second] { try await store.queue(row) }
        try await store.keep(knownUSBDisk: USBSlot.disk())
        await recorder.answer(Ask.slot, with: NightRecorder.slot(USBSlot.answer()))
        ran = try await night(recorder, store, heldAt: Ask.create)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.list, Ask.create, Ask.slot, Ask.create],
                       "the round was not finished row by row")
        XCTAssertEqual(ran.kinds, ["queue"], "something was handed over after the queue, the night's time being up")
        XCTAssertEqual(ran.round?.sent, [first, second])
        expectEqual(try await rows(store), [])
    }

    // MARK: - the cache made over

    /// A night hands over nothing once the cache is another recorder's: made over, as the screens make it over
    /// when they take a recorder up, while a request of the night's is out. What the night found is of a recorder
    /// that is the reader's no longer. Each case on a cache of its own.
    ///
    /// While a reservation is being made: the reservation goes, its request being out, and what became of the
    /// queue is not handed over; the night ends there. While what became of the queue is being handed over, which
    /// is where the app posts its notification: the night ends there, and the slot is not read. While the free
    /// space is asked for: nothing is handed over of it, and no guide is asked for. So with a USB disk in the slot
    /// that takes recordings and a recorder that will not say its own space: the USB disk's is not handed over.
    /// So with no disk in the slot and a recorder that will not say its own space, where there is nothing to hand
    /// over: the guide's files are not looked for, the cache being asked whose it is before the guide as well.
    /// So too where the night fetches no guide, the television giving this home's, and a disk known would have
    /// the slot read again: it is not read. And while the second file of the guide is out, the first having given
    /// a guide: the cache takes nothing of the second, which ends the guide, and the night neither hands over that
    /// a guide was fetched nor hands back that one was stored -- the first type's programmes went with the
    /// make-over.
    func testANightHandsOverNothingOnceTheCacheIsAnotherRecorders() async throws {
        let another = try await Self.described(Self.stranger)
        func madeOver(at kind: String, answering slot: HTTPResponse = NightRecorder.noDisk,
                      freeSpace: HTTPResponse? = nil, guide: Bool = false, knowing disk: RecorderDisk? = nil,
                      givesTheGuide: Bool = true,
                      waiting: [PendingReservation] = []) async throws -> (Ran, GuideStore) {
            let (store, _) = try await home(waiting)
            if let disk { try await store.keep(knownUSBDisk: disk) }
            let recorder = try NightRecorder()
            await recorder.answer(Ask.slot, with: slot)
            if let freeSpace { await recorder.answer(Ask.freeSpace, with: freeSpace) }
            if guide { await recorder.answer(Ask.guide[0], with: try aGuide()) }
            await recorder.asTheNextComes(kind) { _ = try? await store.claim(for: another) }
            let ran = try await night(recorder, store, givesTheGuide: givesTheGuide)
            expectEqual(try await store.owner(), Self.stranger, "the cache was meant to be made over at \(kind)")
            return (ran, store)
        }

        var (ran, store) = try await madeOver(at: Ask.create,
                                              waiting: [pending("朝の番組", eventID: 4321, start: Self.start)])
        XCTAssertEqual(ran.kinds, [], "what became of the queue was handed over over a cache made over meanwhile")
        XCTAssertEqual(ran.heard, [Ask.description, Ask.list, Ask.create],
                       "the night went on over a cache made over while a reservation was being made")
        XCTAssertFalse(ran.stored)
        expectEqual(try await rows(store), [], "the reservation that was out did not go")

        (store, _) = try await home([pending("昼の番組", eventID: 4322, start: Self.start + 1800)])
        let recorder = try NightRecorder()
        ran = try await night(recorder, store, each: { [store] found in
            guard case .queue = found else { return }
            _ = try? await store.claim(for: another)
        })
        XCTAssertEqual(ran.kinds, ["queue"])
        XCTAssertEqual(ran.heard, [Ask.description, Ask.list, Ask.create],
                       "the night went on over a cache made over as what became of the queue was handed over")
        XCTAssertFalse(ran.stored)

        (ran, _) = try await madeOver(at: Ask.freeSpace)
        XCTAssertEqual(ran.kinds, ["queue"], "the free space was handed over over a cache made over meanwhile")
        XCTAssertEqual(ran.heard, [Ask.description, Ask.slot, Ask.freeSpace],
                       "the night went on over a cache made over while the free space was asked for")
        XCTAssertFalse(ran.stored)

        (ran, _) = try await madeOver(at: Ask.freeSpace,
                                      answering: NightRecorder.slot(USBSlot.answer()),
                                      freeSpace: Stub.fault("402"))
        XCTAssertEqual(ran.kinds, ["queue"], "the USB disk's space was handed over over a cache made over meanwhile")
        XCTAssertEqual(ran.heard, [Ask.description, Ask.slot, Ask.freeSpace])

        (ran, _) = try await madeOver(at: Ask.freeSpace, freeSpace: Stub.fault("402"))
        XCTAssertEqual(ran.kinds, ["queue"])
        XCTAssertEqual(ran.heard, [Ask.description, Ask.slot, Ask.freeSpace],
                       "the guide was looked for over a cache made over, there having been nothing to hand over")
        XCTAssertFalse(ran.stored)

        (ran, _) = try await madeOver(at: Ask.freeSpace, freeSpace: Stub.fault("402"), knowing: USBSlot.disk(),
                                      givesTheGuide: false)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.slot, Ask.freeSpace],
                       "the slot was read again over a cache made over, there being no guide to fetch")

        (ran, _) = try await madeOver(at: Ask.guide[1], guide: true)
        XCTAssertEqual(ran.kinds, ["queue", "freeSpace"],
                       "a guide was said to be fetched that the cache, made over, had ended")
        XCTAssertFalse(ran.stored, "a guide was handed back as stored whose programmes went with the make-over")
        XCTAssertEqual(ran.heard, Ask.beforeTheGuide + [Ask.guide[0], Ask.logos[0], Ask.guide[1]],
                       "a file was asked for after the one the cache would not take")
    }

    /// A night's guide goes only into the cache of the recorder that answered the night. While its first file is
    /// out, the cache is made over to another recorder, as the screens make it over when they take one up. The file
    /// then comes with a guide. Nothing of it is stored and no type is marked as answered for, in a cache that is
    /// the other's now; no further file is asked for; nothing is handed over of the guide; and the night hands back
    /// that nothing was stored.
    func testANightsGuideStaysOutOfACacheMadeOverToAnotherRecorderWhileAFileWasOut() async throws {
        let (store, _) = try await home()
        let recorder = try NightRecorder()
        let another = try await Self.described(Self.stranger)

        let ran = try await night(recorder, store, heldAt: Ask.guide[0]) { _ in
            expectEqual(try await store.claim(for: another), .another, "the cache was meant to be made over")
            await recorder.answer(Ask.guide[0], with: try self.aGuide())
        }

        XCTAssertFalse(ran.stored, "the night said a guide was stored")
        XCTAssertEqual(ran.heard, Ask.beforeTheGuide + [Ask.guide[0]],
                       "a file was asked for after the one the cache would not take")
        XCTAssertEqual(ran.kinds, ["queue", "freeSpace"], "a guide was said to be fetched")
        expectEqual(try await store.owner(), Self.stranger)
        let counts = try await store.counts()
        for type in GuideRefresh.broadcastingTypes {
            XCTAssertEqual(counts[type]?.programs, 0, "\(type): the night's programmes are in the other's cache")
            XCTAssertNil(counts[type]?.lastAnswered, "\(type) is marked as answered for")
        }
    }

    /// A cache whose owner cannot be read just then silences nothing: no other recorder is known to have taken the
    /// cache, and what the night found is still of the recorder it knew as it began. The cache's `meta` table is
    /// put out of reach here while a request of the night's is held, and back once the night is over.
    ///
    /// While a reservation is being made, the create then meeting silence: what became of the queue is handed
    /// over, the reservation held. While the free space is asked for: it is handed over, and the night goes on to
    /// its guide. Nothing is handed over of that guide here, which is the staging's doing and no rule's: each type
    /// is asked for, and none can be marked as answered for, the marks being kept in the table out of reach. And
    /// while a reservation is being made that then goes, so that the table is out of reach as what became of the
    /// queue is handed over: the night goes on from there, to the slot, the free space, which it hands over, and
    /// its guide.
    func testANightIsNotSilencedByACacheWhoseOwnerCannotBeReadJustThen() async throws {
        let (store, path) = try await home([pending("朝の番組", eventID: 4321, start: Self.start)])
        let recorder = try NightRecorder()
        func untilTheNightIsOver(_ run: Task<Bool, Never>) async throws {
            try owner(away: true, in: path)
            await recorder.letGo()
            _ = await run.value
            try owner(away: false, in: path)
        }

        await recorder.answerInTurn(Ask.create, .silence)
        var ran = try await night(recorder, store, heldAt: Ask.create, untilTheNightIsOver)
        XCTAssertEqual(ran.kinds, ["queue"], "an owner that could not be read silenced what became of the queue")
        XCTAssertEqual(ran.round?.stopped, .silent(afterSending: true))
        expectEqual(try await rows(store), ["朝の番組: " + RecorderDriver.heldAfterSilence])

        // That row is held now, so nothing is read or sent for the queue.
        ran = try await night(recorder, store, heldAt: Ask.freeSpace, untilTheNightIsOver)
        XCTAssertEqual(ran.kinds, ["queue", "freeSpace"], "an owner that could not be read silenced the free space")
        XCTAssertEqual(ran.heard, Ask.beforeTheGuide + Ask.guide, "the night did not go on to its guide")
        XCTAssertFalse(ran.stored)

        // One more waits, and goes: the table out of reach from its create on, and so as its round is handed over.
        let noon = pending("昼の番組", eventID: 4322, start: Self.start + 1800)
        try await store.queue(noon)
        ran = try await night(recorder, store, heldAt: Ask.create, untilTheNightIsOver)
        XCTAssertEqual(ran.round?.sent, [noon], "the reservation was meant to go")
        XCTAssertEqual(ran.heard, [Ask.description, Ask.list, Ask.create, Ask.slot, Ask.freeSpace, Ask.port]
                           + Ask.guide,
                       "an owner that could not be read as the queue was handed over ended the night there")
        XCTAssertEqual(ran.kinds, ["queue", "freeSpace"],
                       "an owner that could not be read as the queue was handed over silenced what came after")
    }

    // MARK: - the disks

    /// A night hands over what is free as the free space and what the disk holds as its size, each as the recorder
    /// answered it and neither for the other: here a disk that holds two terabytes with thirty gigabytes of them
    /// free. The notice the app makes of the two reads the first against its line: handed over the other way
    /// round, a disk nearly full would be taken for one with all its room.
    ///
    /// A recorder that will not say how much room it has, by the rule the screens read the free space by: one that
    /// refuses, and one that answers a disk of no size, which is a recorder that has not said and not a disk that
    /// is full. Nothing is handed over of the free space of either, and the guide is fetched as ever: the recorder
    /// answered, and the night goes on.
    func testANightHandsOverTheFreeSpaceAsTheRecorderSaysItAndNothingOfSpaceItWillNotSay() async throws {
        let (store, _) = try await home()
        let recorder = try NightRecorder()
        var ran = try await night(recorder, store)
        XCTAssertEqual(ran.found.dropFirst().first,
                       .freeSpace(free: 30_000_000_000, total: 2_000_000_000_000, naming: nil),
                       "what is free and what the disk holds were not each handed over as the recorder answered them")

        await recorder.answer(Ask.freeSpace, with: Stub.fault("402"))
        ran = try await night(recorder, store)
        XCTAssertEqual(ran.kinds, ["queue", "fetched"], "a recorder that would not say")
        XCTAssertEqual(ran.heard, Ask.beforeTheGuide + Ask.guide, "a recorder that would not say")

        await recorder.answer(Ask.freeSpace, with: NightRecorder.space(free: 0, total: 0))
        ran = try await night(recorder, store)
        XCTAssertEqual(ran.kinds, ["queue", "fetched"], "a disk of no size was handed over as a disk")
        XCTAssertEqual(ran.heard, Ask.beforeTheGuide + Ask.guide, "a disk of no size")
    }

    /// The night reads the slot once, before the internal disk's space, through the rule the screens use: in a
    /// home with no USB disk too, which pays that one request a night and no more. A USB disk that takes recordings
    /// has its space handed over after the internal disk's, whose notice then names its disk; with no such disk --
    /// nothing in the slot, a disk the recorder says is not mounted, one it never registered -- the internal disk's
    /// is handed over as it always was, naming none. A slot that says nothing ends the night there: the free space
    /// and the guide are not asked for, each of which would only wait out the same silence, and nothing is handed
    /// over. And a night that meets silence on the free space, the slot having just answered a USB disk that takes
    /// recordings: the USB disk's space is handed over all the same -- it was heard before the silence, and handing
    /// it over asks nothing -- and the night ends there, with nothing of the internal disk and no guide asked for.
    func testANightReadsTheSlotOnceAndHandsOverTheUSBDisksSpaceOnlyForADiskThatTakesRecordings() async throws {
        let (store, _) = try await home()
        let internalDisk = RecorderDisk.label(RecorderDisk.internalID, named: nil)
        let free = Found.freeSpace(free: 30_000_000_000, total: 2_000_000_000_000, naming: nil)
        let named = Found.freeSpace(free: 30_000_000_000, total: 2_000_000_000_000, naming: internalDisk)
        let cases: [(String, HTTPResponse, [Found])] = [
            ("a disk that takes recordings", NightRecorder.slot(USBSlot.answer()),
             [named, .usbSpace(USBSlot.disk()), .fetched]),
            ("nothing in the slot", NightRecorder.noDisk, [free, .fetched]),
            ("a disk not mounted", NightRecorder.slot(USBSlot.answer(mount: "0")),
             [free, .fetched]),
            ("a disk never registered",
             NightRecorder.slot(USBSlot.answer(registered: nil)), [free, .fetched]),
        ]
        for (name, slot, found) in cases {
            let recorder = try NightRecorder()
            await recorder.answer(Ask.slot, with: slot)
            let ran = try await night(recorder, store)
            XCTAssertEqual(Array(ran.found.dropFirst()), found, name)
            XCTAssertEqual(ran.heard.filter { $0 == Ask.slot }.count, 1, "the slot was not read once: \(name)")
        }

        let silent = try NightRecorder()
        await silent.silence(Ask.slot)
        var ran = try await night(silent, store)
        XCTAssertFalse(ran.stored)
        XCTAssertEqual(ran.heard, [Ask.description, Ask.slot], "the night went on past a silent slot")
        XCTAssertEqual(ran.kinds, ["queue"])

        let recorder = try NightRecorder()
        await recorder.answer(Ask.slot, with: NightRecorder.slot(USBSlot.answer()))
        await recorder.silence(Ask.freeSpace)
        ran = try await night(recorder, store)
        XCTAssertEqual(Array(ran.found.dropFirst()), [.usbSpace(USBSlot.disk())],
                       "the USB disk's space, heard before the silence, was not handed over")
        XCTAssertEqual(ran.heard, [Ask.description, Ask.slot, Ask.freeSpace],
                       "the night went on after silence on the free space")
        XCTAssertFalse(ran.stored)
    }

    /// A night never lets a disk known go: a slot it reads as none -- as it is right after a waking, which the night
    /// often is -- while the disk known takes recordings is read once more after the guide, by which time the disk
    /// has had a while to come up. Read as none again, there is no USB notice that night, and the disk kept with
    /// the cache stays for the screens to settle; there are still two disks, so the internal disk's notice names its
    /// disk. Answering the disk then, its space is handed over, and nothing is kept of that read: the screens'
    /// attach says what the slot holds.
    ///
    /// A night that fetches no guide, the television giving this home's, has no guide for the second read to come
    /// after, which is what gave the disk its while: the slot is waited for instead, as before something that names
    /// it is sent, and the disk it answers on a later read has its space handed over. The slot is read three times
    /// there: the night's first read, and two of the wait's.
    func testANightWhoseSlotAnswersNoneWhileADiskIsKnownReadsItAgainAndKeepsTheDisk() async throws {
        let (store, _) = try await home()
        try await store.keep(knownUSBDisk: USBSlot.disk())
        let named = Found.freeSpace(free: 30_000_000_000, total: 2_000_000_000_000,
                                    naming: RecorderDisk.label(RecorderDisk.internalID, named: nil))
        let afterAWaking = NightRecorder.slot(USBSlot.answerAfterAWaking)
        let lower = NightRecorder.slot(USBSlot.answer(remain: "12345"))
        var lowerDisk = USBSlot.disk()
        lowerDisk.freeMB = 12_345

        var recorder = try NightRecorder()
        await recorder.answer(Ask.slot, with: afterAWaking)
        var ran = try await night(recorder, store)
        XCTAssertEqual(Array(ran.found.dropFirst()), [named, .fetched])
        XCTAssertEqual(ran.heard.filter { $0 == Ask.slot }.count, 2, "the slot was not read again after the guide")
        expectEqual(try await store.knownUSBDisk(), USBSlot.disk(), "the night let the disk known go")

        recorder = try NightRecorder()
        await recorder.answer(Ask.slot, with: lower)
        await recorder.answerInTurn(Ask.slot, .response(afterAWaking))
        ran = try await night(recorder, store)
        XCTAssertEqual(Array(ran.found.dropFirst()), [named, .fetched, .usbSpace(lowerDisk)])
        XCTAssertEqual(ran.heard, Ask.beforeTheGuide + Ask.guide + [Ask.slot])
        expectEqual(try await store.knownUSBDisk(), USBSlot.disk(), "the night kept what it read again")

        recorder = try NightRecorder()
        await recorder.answer(Ask.slot, with: NightRecorder.slot(USBSlot.answer()))
        await recorder.answerInTurn(Ask.slot, .response(afterAWaking), .response(afterAWaking))
        ran = try await night(recorder, store, givesTheGuide: false)
        XCTAssertFalse(ran.stored)
        XCTAssertEqual(Array(ran.found.dropFirst()), [named, .usbSpace(USBSlot.disk())],
                       "the USB disk's space was not handed over by a night that fetched no guide")
        XCTAssertEqual(ran.heard, [Ask.description, Ask.slot, Ask.freeSpace, Ask.slot, Ask.slot])
    }
}

/// What a recorder is asked, by the name `NightRecorder` puts it down by.
private enum Ask {
    static let description = "description.xml", list = "X_GetRecordScheduleList", create = "X_CreateRecordSchedule",
               slot = "X_GetMediaInfo", freeSpace = "X_HDLnkGetRecordDestinationInfo", port = "Browse"
    /// The guide's files, one for each broadcasting type in the order they are asked for, and each type's logos.
    static let guide = GuideRefresh.broadcastingTypes.compactMap { Codes.epgFiles[$0] }
    static let logos = GuideRefresh.broadcastingTypes.compactMap { Codes.logoFiles[$0] }
    /// What a night with nothing to send asks before the guide's files.
    static let beforeTheGuide = [description, slot, freeSpace, port]
}

/// What a night handed over, as it can be compared.
private enum Found: Equatable {
    case heldBack, queue(PendingQueue.Outcome), told(notYet: String?, withdraws: Bool, kept: ToldOnce)
    case freeSpace(free: Int, total: Int, naming: String?), usbSpace(RecorderDisk), fetched

    init(_ found: NightFound) {
        self = switch found {
        case .heldBack: .heldBack
        case .queue(let outcome): .queue(outcome)
        case .told(let notYet, let withdraws, let kept): .told(notYet: notYet, withdraws: withdraws, kept: kept)
        case .freeSpace(let free, let total, let naming): .freeSpace(free: free, total: total, naming: naming)
        case .usbSpace(let disk): .usbSpace(disk)
        case .fetched: .fetched
        }
    }

    /// Its kind alone, for an order.
    var kind: String {
        switch self {
        case .heldBack: "heldBack"
        case .queue: "queue"
        case .told: "told"
        case .freeSpace: "freeSpace"
        case .usbSpace: "usbSpace"
        case .fetched: "fetched"
        }
    }
}

/// What a night handed over, in order, put down from its own task.
private final class Handed: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [Found] = []
    func put(_ found: Found) { lock.withLock { list.append(found) } }
    var all: [Found] { lock.withLock { list } }
}

/// A recorder of the vectors for a night, on no network. It puts down each request it is sent by name -- the
/// description's page, the SOAP action, or the guide's file -- and answers as a recorder with nothing in it to
/// show: who it is, an empty list of reservations, every create taken, nothing in its USB slot, thirty gigabytes
/// free of two terabytes, the port its files are served from, and no file of the guide, as for a type it has no
/// channels of. A test gives a kind of request another answer for good, or answers to give first, in turn;
/// silences every request from one on; holds the next request of a kind until it lets it go; or has something done
/// as the next of a kind comes, while it is out.
private actor NightRecorder: HTTPTransport {
    enum Answer: Sendable {
        case response(HTTPResponse)
        case silence
    }

    /// What a slot with no disk in it answers: nothing.
    static let noDisk = Stub.soap(Ask.slot, service: Upnp.pvrService)

    /// The slot's answer with `result`, as `USBSlot` writes one.
    static func slot(_ result: String) -> HTTPResponse { Stub.soap(Ask.slot, result: result, service: Upnp.pvrService) }

    /// The free space's answer, in bytes.
    static func space(free: Int, total: Int) -> HTTPResponse {
        let info = "<recordDestinationInfo totalCapacity=\"\(total)\" availableCapacity=\"\(free)\" />"
        return Stub.soap(Ask.freeSpace, extra: "<RecordDestinationInfo>\(Soap.escape(info))</RecordDestinationInfo>",
                         service: Upnp.contentDirectoryService)
    }

    private(set) var heard: [String] = []
    private let page: Data
    private var answers: [String: Answer] = [:]
    private var first: [String: [Answer]] = [:]
    private var silentFrom: Int?
    private var toHold: [String: Latch] = [:]
    private var holding: [String: Latch] = [:]
    private var asItComes: [String: @Sendable () async -> Void] = [:]

    init(udn: String? = nil) throws {
        page = Data(try Vectors.descriptionXML(udn: udn).utf8)
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let kind = request.headers["SOAPACTION"].map { action in
            String(action.split(separator: "#").last ?? "").replacingOccurrences(of: "\"", with: "")
        } ?? request.url.lastPathComponent
        let index = heard.count
        heard.append(kind)
        if let meanwhile = asItComes.removeValue(forKey: kind) { await meanwhile() }
        if let latch = toHold.removeValue(forKey: kind) {
            holding[kind] = latch
            await latch.wait()
        }
        let answer: Answer
        if let silentFrom, index >= silentFrom {
            answer = .silence
        } else if let next = first[kind]?.first {
            first[kind]?.removeFirst()
            answer = next
        } else {
            answer = answers[kind] ?? .response(Self.answer(to: kind, page: page))
        }
        guard case .response(let response) = answer else { throw TransportError.transport("The request timed out.") }
        return response
    }

    private static func answer(to kind: String, page: Data) -> HTTPResponse {
        switch kind {
        case Ask.description: HTTPResponse(statusCode: 200, body: page)
        case Ask.list: Stub.soap(Ask.list, result: "<xsrs></xsrs>", totalMatches: 0)
        case Ask.create: Stub.soap(Ask.create, extra: "<RecordScheduleID>0x1</RecordScheduleID>")
        case Ask.slot: noDisk
        case Ask.freeSpace: space(free: 30_000_000_000, total: 2_000_000_000_000)
        case Ask.port: Stub.soap(Ask.port, result: Stub.didl(resourcePort: Upnp.defaultStreamPort),
                                 service: Upnp.contentDirectoryService)
        default: HTTPResponse(statusCode: 404)
        }
    }

    /// How many requests of `kind` it has been sent.
    func asked(_ kind: String) -> Int { heard.filter { $0 == kind }.count }

    func answer(_ kind: String, with response: HTTPResponse) { answers[kind] = .response(response) }
    func silence(_ kind: String) { answers[kind] = .silence }
    /// `answers` to the next requests of `kind`, one each, before what it answers otherwise.
    func answerInTurn(_ kind: String, _ answers: Answer...) { first[kind, default: []] += answers }
    /// Silence from the request `count` requests from now on, 0 the next, until `speak`.
    func goQuiet(after count: Int) { silentFrom = heard.count + count }
    func speak() { silentFrom = nil }

    func hold(theNext kind: String) { toHold[kind] = Latch() }
    func letGo(_ kind: String) async {
        await (toHold.removeValue(forKey: kind) ?? holding.removeValue(forKey: kind))?.open()
    }

    /// Lets go whatever it holds or was to hold.
    func letGo() async {
        let latches = Array(toHold.values) + Array(holding.values)
        (toHold, holding) = ([:], [:])
        for latch in latches { await latch.open() }
    }

    /// Runs `work` as the next request of `kind` comes, before it is answered.
    func asTheNextComes(_ kind: String, _ work: @escaping @Sendable () async -> Void) { asItComes[kind] = work }
}
