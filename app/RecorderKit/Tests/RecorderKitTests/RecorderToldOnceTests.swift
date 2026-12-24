import Foundation
@testable import RecorderKit
import RecorderKitTesting
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
import XCTest

/// What the recorder's runs with no screen tell once, through the two runs themselves
/// (`RecorderDriver.refreshWithNoScreen`, `sendWithNoScreen`): that another recorder answered, and a
/// reservation that starts before the next overnight run and has not reached the recorder. The rule is the
/// television's, handed the recorder's words, and is held across runs in `NoScreenReachTests`; here, that each
/// run settles what its sending came to before the rule is asked, hands over what it tells where it should, and
/// keeps it back once the time is up or the cache is another recorder's. Every value is invented.
///
/// On the main actor, as the app's tests are: a failure recorded off it by the last assertion of an async test
/// has been seen to go unrecorded, the test ending with one failure fewer than it had.
@MainActor
final class RecorderToldOnceTests: XCTestCase {
    private static let notAnswering = RecorderDriver.notAnsweringWithNoScreen
    private static let another = RecorderDriver.anotherAnsweredWithNoScreen
    private static let heldAfterSilence = RecorderDriver.heldAfterSilence

    /// The notice's first sentence for one reservation and so many more.
    private static func notYet(_ title: String, at start: String, andOthers others: Int = 0) -> String {
        "レコーダーにまだ届いていない予約があります（「\(title)」\(start) から\(others > 0 ? "、ほか \(others) 件" : "")）。"
    }

    /// A second recorder's name, beside the first's, which the vectors' recorder carries, and a third's.
    private static let stranger = "uuid:00000000-0000-0000-0000-f84e17000002"
    private static let third = "uuid:00000000-0000-0000-0000-f84e17000003"

    /// Half past noon in Japan on 18 May 2033, when the reservation of these runs starts, and the overnight run
    /// asked for next, which is put an hour after it or an hour before it: no run here is told the time, and at
    /// any hour it is run the reservation is not over.
    private static let start = Date(timeIntervalSince1970: 2_000_000_000)
    private static let afterIt = start + 3600, beforeIt = start - 3600

    /// What the runs' notice says of the one reservation.
    private static let late = notYet("サンプル劇場", at: "12:33")

    /// What a night handed over, in order.
    private enum Handed: Equatable {
        case heldBack, queue, told(notYet: String?, withdraws: Bool, kept: ToldOnce), somethingElse
    }

    private final class Record: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [Handed] = []
        func put(_ what: Handed) { lock.withLock { list.append(what) } }
        var all: [Handed] { lock.withLock { list } }
    }

    /// A recorder of the vectors under `udn`, or its own name: it says who it is, gives an empty list of
    /// reservations, takes every reservation, and refuses everything else, as a night's slot, free space and
    /// guide are refused here. `silent`: nothing answers. `atACreate` is run as each create arrives, and
    /// `whenAsked` as anything is asked of it, before it answers or does not.
    private func recorder(_ udn: String? = nil, silent: Bool = false,
                          whenAsked: @escaping @Sendable () async -> Void = {},
                          atACreate: @escaping @Sendable () async -> Void = {}) throws -> StubTransport {
        let description = try Vectors.descriptionXML(udn: udn)
        let made = Stub.soap("X_CreateRecordSchedule", extra: "<RecordScheduleID>0x1</RecordScheduleID>")
        return StubTransport { request, _ in
            await whenAsked()
            if silent { throw TransportError.transport("The request timed out.") }
            if request.url.lastPathComponent == "description.xml" {
                return HTTPResponse(statusCode: 200, body: Data(description.utf8))
            }
            let action = request.headers["SOAPACTION"] ?? ""
            if action.contains("X_CreateRecordSchedule") {
                await atACreate()
                return made
            }
            return action.contains("X_GetRecordScheduleList") ? made : HTTPResponse(statusCode: 500, body: Data())
        }
    }

    /// A cache the first recorder has claimed, with `rows` waiting in it, in the file at `path` when one is given.
    private func cache(_ rows: [PendingReservation] = [], at path: String? = nil) async throws -> GuideStore {
        let store = try GuideStore(path: path ?? temporaryPath())
        try await store.claim(for: RecorderClient(host: Stub.host, transport: recorder()).describe())
        for row in rows { try await store.queue(row) }
        return store
    }

    /// A night from `told` with the next run at `nextRun`, no packet out: what it handed over. `packet` is run
    /// where its packet would go, and `each` as each thing is handed over, both in the night's own task.
    private static func night(_ transport: StubTransport, _ store: GuideStore,
                              from told: ToldOnce = ToldOnce(),
                              before nextRun: Date? = RecorderToldOnceTests.afterIt,
                              packet: @escaping @Sendable () -> Void = {},
                              each: @escaping @Sendable (Handed) async -> Void = { _ in }) async -> [Handed] {
        let record = Record()
        _ = await RecorderDriver.refreshWithNoScreen(
            RecorderClient(host: Stub.host, transport: transport), store: store, givesTheGuide: true,
            told: { told }, nextRun: nextRun,
            sendPacket: {
                packet()
                return false
            }, found: { found in
                let handed: Handed = switch found {
                case .heldBack: .heldBack
                case .queue: .queue
                case .told(let notYet, let withdraws, let kept): .told(notYet: notYet, withdraws: withdraws, kept: kept)
                default: .somethingElse
                }
                record.put(handed)
                await each(handed)
            })
        return record.all
    }

    /// The Shortcuts action's sending from `told`, no packet out, at the moment the reservation starts.
    private static func action(_ transport: StubTransport, _ store: GuideStore,
                               from told: ToldOnce = ToldOnce(),
                               before nextRun: Date? = RecorderToldOnceTests.afterIt,
                               packet: @escaping @Sendable () -> Void = {}) async
        -> (sending: NoScreenSending, told: NoScreenTold) {
        await RecorderDriver.sendWithNoScreen(
            RecorderClient(host: Stub.host, transport: transport), store: store, told: { told }, nextRun: nextRun,
            now: Self.start, sendPacket: {
                packet()
                return false
            }, tell: { _, _ in })
    }

    /// A night that reaches nobody, with a reservation waiting that starts before the next: it hands over what
    /// is told once -- the notice, that the recorder is not answering, and the reservation as told of -- and
    /// nothing else. The next such night, handed what the first kept, hands over no notice. And the night after
    /// the reservation has gone from the queue takes the notice away. So the Shortcuts action, whose sending
    /// comes to nobody reached, and to nothing waiting once the reservation has gone. Nothing but who is there is
    /// asked by either, and the reservation waits as it did.
    ///
    /// With no next run handed in neither tells any of it.
    func testARunThatReachesNobodyTellsOnceOfAReservationDueBeforeTheNextNight() async throws {
        let theatre = pending("サンプル劇場", eventID: 0x3101, start: Self.start)
        let store = try await cache([theatre])
        let nobody = try recorder(silent: true)
        let kept = ToldOnce(rows: [theatre.id])
        let notice = Self.late + Self.notAnswering

        var handed = await Self.night(nobody, store)
        XCTAssertEqual(handed, [.told(notYet: notice, withdraws: false, kept: kept)])
        handed = await Self.night(nobody, store, from: kept)
        XCTAssertEqual(handed, [.told(notYet: nil, withdraws: false, kept: kept)], "told a second time")
        handed = await Self.night(nobody, store, before: nil)
        XCTAssertEqual(handed, [], "with no next run")

        var acted = await Self.action(nobody, store)
        XCTAssertEqual(acted.sending, .unreachable)
        XCTAssertEqual(acted.told, NoScreenTold(notYet: notice, kept: kept))
        acted = await Self.action(nobody, store, from: kept)
        XCTAssertEqual(acted.told, NoScreenTold(kept: kept), "told a second time")
        acted = await Self.action(nobody, store, before: nil)
        XCTAssertEqual(acted.told, NoScreenTold(), "with no next run")
        acted = await Self.action(nobody, store, before: Self.beforeIt)
        XCTAssertEqual(acted.told, NoScreenTold(kept: ToldOnce()), "a reservation that starts after the next run")
        expectEqual(Set(await nobody.requests.map(\.url.lastPathComponent)), ["description.xml"],
                    "something but who is there was asked of nobody")
        expectEqual(try await store.pendingReservations(), [theatre], "the reservation does not wait as it did")

        try await store.removePending(theatre.id)
        handed = await Self.night(nobody, store, from: kept)
        XCTAssertEqual(handed, [.told(notYet: nil, withdraws: true, kept: ToldOnce())])
        let asked = await nobody.requests.count
        acted = await Self.action(nobody, store, from: kept)
        XCTAssertEqual(acted.sending, .nothingWaiting)
        XCTAssertEqual(acted.told, NoScreenTold(withdrawsNotYet: true, kept: ToldOnce()))
        expectEqual(await nobody.requests.count, asked, "the recorder was asked with nothing waiting")
    }

    /// A run answered by another recorder than the cache's, a reservation waiting that starts after the next
    /// run: that the queue was held back is handed over, and then what is told once, which keeps that it was
    /// said. The next such run, handed that, hands over nothing of the queue. With a reservation that starts
    /// before the next run, the notice carries the sentence and the queue's telling is not handed over beside
    /// it. A reservation told of before, the notice not carrying the stranger: the queue held back is news, and
    /// the stop is kept beside the reservation. And a night answered by a stranger with nothing waiting that would
    /// go tells nothing, and forgets what was told: a stranger is told of only when something waits. The stranger
    /// is asked nothing but who it is, and nothing waiting is sent or dropped, not even a reservation whose
    /// programme is over.
    ///
    /// With no next run handed in, that the queue was held back is handed over each time, as it has been.
    func testAnotherRecorderAnsweringIsHandedOverOnceAndNotWithNothingWaiting() async throws {
        let theatre = pending("サンプル劇場", eventID: 0x3101, start: Self.start)
        let store = try await cache([theatre])
        let stranger = try recorder(Self.stranger)
        let said = ToldOnce(stop: .another)

        var handed = await Self.night(stranger, store, before: Self.beforeIt)
        XCTAssertEqual(handed, [.heldBack, .told(notYet: nil, withdraws: false, kept: said)])
        handed = await Self.night(stranger, store, from: said, before: Self.beforeIt)
        XCTAssertEqual(handed, [.told(notYet: nil, withdraws: false, kept: said)], "told a second time")
        handed = await Self.night(stranger, store, from: said, before: nil)
        XCTAssertEqual(handed, [.heldBack], "with no next run")

        var acted = await Self.action(stranger, store, before: Self.beforeIt)
        XCTAssertEqual(acted.sending, .anotherAnswered)
        XCTAssertEqual(acted.told, NoScreenTold(heldBackIsNews: true, kept: said))
        acted = await Self.action(stranger, store, from: said, before: Self.beforeIt)
        XCTAssertEqual(acted.told, NoScreenTold(kept: said), "told a second time")
        acted = await Self.action(stranger, store, from: said, before: nil)
        XCTAssertEqual(acted.told, NoScreenTold(heldBackIsNews: true), "with no next run")

        let late = ToldOnce(stop: .another, rows: [theatre.id])
        handed = await Self.night(stranger, store)
        XCTAssertEqual(handed, [.told(notYet: Self.late + Self.another, withdraws: false, kept: late)])
        acted = await Self.action(stranger, store)
        XCTAssertEqual(acted.told, NoScreenTold(notYet: Self.late + Self.another, kept: late))
        acted = await Self.action(stranger, store, from: ToldOnce(rows: [theatre.id]))
        XCTAssertEqual(acted.told, NoScreenTold(heldBackIsNews: true, kept: late), "the reservation told of before")
        expectEqual(try await store.pendingReservations(), [theatre], "the reservation does not wait as it did")

        // Held for the reader now: nothing waits that would go.
        try await store.setPendingProblem(theatre.id, "前に断られた理由")
        handed = await Self.night(stranger, store, from: late)
        XCTAssertEqual(handed, [.told(notYet: nil, withdraws: true, kept: ToldOnce())],
                       "a stranger with nothing waiting")
        handed = await Self.night(stranger, store, from: late, before: nil)
        XCTAssertEqual(handed, [], "a stranger with nothing waiting, and no next run")
        expectEqual(try await store.pendingReservations().map(\.problem), ["前に断られた理由"])

        // Over an hour ago, at a whole second, as the queue keeps a start.
        let over = pending("サンプル朝市", eventID: 0x3108,
                           start: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down) - 7200))
        try await store.queue(over)
        handed = await Self.night(stranger, store, before: nil)
        XCTAssertEqual(handed, [], "a stranger with a reservation over waiting")
        expectEqual(try await store.pendingReservations().map(\.id), [over.id, theatre.id],
                    "a row was dropped or sent with a stranger answering")
        expectEqual(Set(await stranger.requests.map(\.url.lastPathComponent)), ["description.xml"],
                    "something but who it is was asked of a stranger")
    }

    /// A night whose round ran hands over what became of the queue and then what is told once, ahead of
    /// whatever it finds next. Of two reservations the first's create meets silence here, by the test's own
    /// doing: that one is held with its reason, and the one behind it, which starts before the next run, is
    /// told as not having reached a recorder that is not answering. So the action hands it back.
    func testARoundThatMetSilenceIsToldAndThenTheReservationBehindItThatIsDue() async throws {
        let first = pending("サンプル寄席", eventID: 0x3110, start: Self.start - 1800)
        let theatre = pending("サンプル劇場", eventID: 0x3101, start: Self.start)
        let kept = ToldOnce(rows: [theatre.id])
        for run in ["the night", "the action"] {
            let store = try await cache([first, theatre])
            let description = try Vectors.descriptionXML()
            let transport = StubTransport { request, _ in
                if request.url.lastPathComponent == "description.xml" {
                    return HTTPResponse(statusCode: 200, body: Data(description.utf8))
                }
                guard (request.headers["SOAPACTION"] ?? "").contains("X_GetRecordScheduleList") else {
                    throw TransportError.transport("The request timed out.")
                }
                return Stub.soap("X_GetRecordScheduleList")
            }
            if run == "the night" {
                let handed = await Self.night(transport, store)
                XCTAssertEqual(handed, [.queue, .told(notYet: Self.late + Self.notAnswering, withdraws: false,
                                                      kept: kept)])
            } else {
                let acted = await Self.action(transport, store)
                XCTAssertEqual(acted.told, NoScreenTold(notYet: Self.late + Self.notAnswering, kept: kept))
            }
            expectEqual(try await store.pendingReservations().map(\.problem), [Self.heldAfterSilence, nil], run)
        }
    }

    /// A night whose round went through hands over what became of the queue and then what is told once, and
    /// goes on: here the reservation is made, nothing is late, the stop told before is forgotten -- the
    /// recorder known has answered -- and the night asks for the slot, the free space and the guide, each
    /// refused, so that nothing more is handed over. A round that makes the reservation told of before takes
    /// its notice away, and nothing is told of any more: so the night, and so the Shortcuts action.
    func testWhatIsToldOnceIsHandedOverRightAfterWhatBecameOfTheQueue() async throws {
        let theatre = pending("サンプル劇場", eventID: 0x3101, start: Self.start)
        var store = try await cache([theatre])
        let transport = try recorder()
        var handed = await Self.night(transport, store, from: ToldOnce(stop: .another))
        XCTAssertEqual(handed, [.queue, .told(notYet: nil, withdraws: false, kept: ToldOnce())])
        expectTrue(await transport.requests.count > 3, "the night ended at what it told once")

        let late = ToldOnce(stop: .another, rows: [theatre.id])
        store = try await cache([theatre])
        handed = await Self.night(try recorder(), store, from: late)
        XCTAssertEqual(handed, [.queue, .told(notYet: nil, withdraws: true, kept: ToldOnce())],
                       "the night's own round made the reservation told of")
        store = try await cache([theatre])
        let acted = await Self.action(try recorder(), store, from: late)
        guard case .sent(let round) = acted.sending else { return XCTFail("no round ran: \(acted.sending)") }
        XCTAssertEqual(round.sent, [theatre])
        XCTAssertEqual(acted.told, NoScreenTold(withdrawsNotYet: true, kept: ToldOnce()),
                       "the action's own round made the reservation told of")
    }

    /// Nothing of what is told once is handed over, and so nothing kept, by a run whose time is up, nor by one
    /// that finds the cache another recorder's after its round.
    ///
    /// The time up as the packet would go, nobody answering: nothing. So with another recorder answering. The
    /// time up as what became of the queue is told: nothing after that, and so with the cache made over to
    /// another recorder just then, as the screens make it over. The cache made over while the reservation is
    /// being made: it goes, its request being out, and the night hands over nothing at all. The
    /// Shortcuts action, cancelled the same way or over a cache made over the same way, hands back its sending
    /// with no notice and nothing to keep; that another recorder answered it still says, as it says what its
    /// sending came to whatever its task says -- unless that was what was told last -- and says again the next
    /// time, nothing having been kept.
    ///
    /// Another recorder answering a night, with a reservation that starts after the next run, so that the queue
    /// held back is news and is handed over first: nothing of what is told once after it, the time up as that
    /// is handed over, or the cache made over to another recorder just then.
    ///
    /// And a cache that no recorder had claimed as the run began, claimed for another recorder than the one
    /// that answers while what became of the queue is told, or while the reservation is being made: nothing
    /// of what is told once either. Whose cache it was as the run began cannot be said there, and it is what
    /// the recorder that answered says it is, held against the cache, that keeps the telling back.
    func testNothingIsToldOnceOrKeptOnceTheTimeIsUpOrTheCacheIsAnotherRecorders() async throws {
        let theatre = pending("サンプル劇場", eventID: 0x3101, start: Self.start)
        let cancel: @Sendable () -> Void = { withUnsafeCurrentTask { $0?.cancel() } }

        var store = try await cache([theatre])
        let nobody = try recorder(silent: true)
        var handed = await Task { [store] in await Self.night(nobody, store, packet: cancel) }.value
        XCTAssertEqual(handed, [], "nobody reached, the time up")
        let cancelled = await Task { [store] in await Self.action(nobody, store, packet: cancel) }.value
        XCTAssertEqual(cancelled.sending, .unreachable)
        XCTAssertEqual(cancelled.told, NoScreenTold(), "the action cancelled, nobody reached")

        let stranger = try recorder(Self.stranger)
        handed = await Task { [store] in await Self.night(stranger, store, packet: cancel) }.value
        XCTAssertEqual(handed, [], "another recorder, the time up")
        let heldBack = await Task { [store] in await Self.action(stranger, store, packet: cancel) }.value
        XCTAssertEqual(heldBack.sending, .anotherAnswered)
        XCTAssertEqual(heldBack.told, NoScreenTold(heldBackIsNews: true), "the action cancelled, another recorder")
        let saidBefore = await Task { [store] in
            await Self.action(stranger, store, from: ToldOnce(stop: .another), packet: cancel)
        }.value
        XCTAssertEqual(saidBefore.told, NoScreenTold(), "the action cancelled, another recorder told of before")
        handed = await Task { [store] in
            await Self.night(stranger, store, before: Self.beforeIt, each: { if $0 == .heldBack { cancel() } })
        }.value
        XCTAssertEqual(handed, [.heldBack], "another recorder, the time up as the queue held back was told")

        let answers = try recorder()
        handed = await Task { [store] in
            await Self.night(answers, store, each: { if $0 == .queue { cancel() } })
        }.value
        XCTAssertEqual(handed, [.queue], "the time up as what became of the queue was told")

        let other = try await RecorderClient(host: Stub.host, transport: recorder(Self.stranger)).describe()
        store = try await cache([theatre])
        handed = await Self.night(try recorder(), store, each: { [store] handed in
            guard handed == .queue else { return }
            _ = try? await store.claim(for: other, holdingTheQueueWith: RecorderDriver.heldForAnotherRecorder)
        })
        XCTAssertEqual(handed, [.queue], "the cache another recorder's as what became of the queue was told")
        store = try await cache([theatre])
        handed = await Self.night(stranger, store, before: Self.beforeIt, each: { [store] handed in
            guard handed == .heldBack else { return }
            _ = try? await store.claim(for: other, holdingTheQueueWith: RecorderDriver.heldForAnotherRecorder)
        })
        XCTAssertEqual(handed, [.heldBack], "another recorder, the cache made over as the queue held back was told")
        expectEqual(try await store.owner(), Self.stranger, "the cache was meant to be made over")
        for (run, claimed) in [("the night", true), ("the action", true), ("the night", false), ("the action", false)] {
            let name = "\(run), \(claimed ? "the first recorder's cache" : "a cache nobody had claimed")"
            store = claimed ? try await cache([theatre]) : try temporaryStore()
            if !claimed { try await store.queue(theatre) }
            let made = store
            let transport = try recorder(atACreate: {
                _ = try? await made.claim(for: other, holdingTheQueueWith: RecorderDriver.heldForAnotherRecorder)
            })
            if run == "the night" {
                handed = await Self.night(transport, store)
                XCTAssertEqual(handed, [], "the cache another recorder's after the round: \(name)")
            } else {
                let acted = await Self.action(transport, store)
                guard case .sent(let outcome) = acted.sending else { return XCTFail("no round ran: \(acted.sending)") }
                XCTAssertEqual(outcome.sent.map(\.id), [theatre.id], name)
                XCTAssertEqual(acted.told, NoScreenTold(),
                               "the cache another recorder's after the action's round: \(name)")
            }
            expectEqual(try await store.owner(), Self.stranger, "the cache was meant to be another's: \(name)")
        }

        store = try temporaryStore()
        try await store.queue(theatre)
        handed = await Self.night(try recorder(), store, each: { [store] handed in
            guard handed == .queue else { return }
            _ = try? await store.claim(for: other, holdingTheQueueWith: RecorderDriver.heldForAnotherRecorder)
        })
        XCTAssertEqual(handed, [.queue], "a cache nobody had claimed, another recorder's as the queue was told")
    }

    /// Nor is anything of it handed over, or kept, once the cache is another recorder's than it was as the run
    /// began, by a run that has heard nothing to hold against the cache: whose cache it is is noted as each
    /// run begins. Made over here by the test's own recorder, from inside the request that asks it who it is,
    /// as the screens make a cache over when they take a recorder up while a run with no screen is out.
    ///
    /// Nobody reached, the request then meeting silence: the night hands over nothing, where it handed over
    /// what to keep of the recorder before, and the action hands back that nobody was reached with nothing to
    /// tell or to keep. The recorder the cache was made over to answering: the round is run, for the recorder
    /// the cache is of now -- nothing goes, the make-over having held what waited -- what became of the queue
    /// is handed over, and nothing of what is told once: what was told was told of the recorder before, and
    /// the night ends there. And another recorder answering than the one the cache was made over to: neither
    /// that the queue was held back nor anything else.
    ///
    /// A cache that no recorder had claimed as the run began keeps nothing back when the first one claims it
    /// meanwhile: whose it was cannot be said, and no other recorder is known to have taken it. Nor does a
    /// cache whose owner cannot be read as the night tells, its `meta` table put out of reach from inside the
    /// request that asks who is there, nobody answering: no other recorder is known to have taken it either.
    func testNothingIsToldOnceOrKeptOnceTheCacheIsAnothersThanItWasAsTheRunBegan() async throws {
        let theatre = pending("サンプル劇場", eventID: 0x3101, start: Self.start)
        let told = ToldOnce(stop: .another, rows: [theatre.id])
        func describing(_ udn: String?) async throws -> RecorderDescription {
            try await RecorderClient(host: Stub.host, transport: recorder(udn)).describe()
        }
        let (second, third) = (try await describing(Self.stranger), try await describing(Self.third))
        /// A recorder that, as it is first asked anything, has the cache made over to `newcomer`.
        func madeOver(_ store: GuideStore, to newcomer: RecorderDescription, holding: Bool = true,
                      answering udn: String? = nil, silent: Bool = false) throws -> StubTransport {
            try recorder(udn, silent: silent, whenAsked: {
                let reason = holding ? RecorderDriver.heldForAnotherRecorder : nil
                _ = try? await store.claim(for: newcomer, holdingTheQueueWith: reason)
            })
        }

        var store = try await cache([theatre])
        var handed = await Self.night(try madeOver(store, to: second, silent: true), store, from: told)
        XCTAssertEqual(handed, [], "nobody reached, the cache made over meanwhile")
        expectEqual(try await store.owner(), Self.stranger, "the cache was meant to be made over")
        store = try await cache([theatre])
        var acted = await Self.action(try madeOver(store, to: second, silent: true), store, from: told)
        XCTAssertEqual(acted.sending, .unreachable)
        XCTAssertEqual(acted.told, NoScreenTold(), "the action, nobody reached, the cache made over meanwhile")

        store = try await cache([theatre])
        var transport = try madeOver(store, to: second, answering: Self.stranger)
        handed = await Self.night(transport, store, from: told)
        XCTAssertEqual(handed, [.queue], "the recorder the cache was made over to answering")
        expectEqual(await transport.requests.count, 1, "the night went on over a cache made over since it began")
        store = try await cache([theatre])
        acted = await Self.action(try madeOver(store, to: second, answering: Self.stranger), store, from: told)
        guard case .sent(let round) = acted.sending else { return XCTFail("no round ran: \(acted.sending)") }
        XCTAssertTrue(round.isEmpty, "something went, or was dropped, of what the make-over had held")
        XCTAssertEqual(acted.told, NoScreenTold(), "the action, the recorder the cache was made over to answering")

        store = try await cache([theatre])
        transport = try madeOver(store, to: third, holding: false, answering: Self.stranger)
        handed = await Self.night(transport, store, before: Self.beforeIt)
        XCTAssertEqual(handed, [], "another recorder answering than the one the cache was made over to")
        store = try await cache([theatre])
        transport = try madeOver(store, to: third, holding: false, answering: Self.stranger)
        acted = await Self.action(transport, store, before: Self.beforeIt)
        XCTAssertEqual(acted.sending, .anotherAnswered)
        XCTAssertEqual(acted.told, NoScreenTold(), "the action, another recorder answering than the one made over to")

        let first = try await describing(nil)
        let notice = Self.late + Self.notAnswering
        store = try temporaryStore()
        try await store.queue(theatre)
        handed = await Self.night(try madeOver(store, to: first, silent: true), store)
        XCTAssertEqual(handed, [.told(notYet: notice, withdraws: false, kept: ToldOnce(rows: [theatre.id]))],
                       "a cache nobody had claimed, claimed by the first meanwhile")
        expectEqual(try await store.owner(), first.udn, "the cache was meant to be claimed")
        store = try temporaryStore()
        try await store.queue(theatre)
        acted = await Self.action(try madeOver(store, to: first, silent: true), store)
        XCTAssertEqual(acted.told, NoScreenTold(notYet: notice, kept: ToldOnce(rows: [theatre.id])),
                       "the action, a cache nobody had claimed, claimed by the first meanwhile")

        let path = temporaryPath()
        store = try await cache([theatre], at: path)
        handed = await Self.night(try recorder(silent: true, whenAsked: {
            _ = try? Sqlite(path: path).run("ALTER TABLE meta RENAME TO meta_away")
        }), store)
        try Sqlite(path: path).run("ALTER TABLE meta_away RENAME TO meta")
        XCTAssertEqual(handed, [.told(notYet: notice, withdraws: false, kept: ToldOnce(rows: [theatre.id]))],
                       "nobody reached, the cache's owner out of reach as the night told")
    }

    /// The overnight run and the Shortcuts action at one arrival home, over one kept value, one reservation
    /// waiting that starts before the next night. What is told once is decided, handed over and kept inside the
    /// queue's turn, from what is kept as the turn has it: the night's handing over, held here by the test once
    /// the night is in it, keeps the action from deciding anything meanwhile, and once the night has kept what
    /// it told, the action decides from that.
    ///
    /// Nobody answering: the night tells of the reservation; the action finds it told of, and tells nothing
    /// of it again. The notice is handed over once across both, and what both leave kept holds the
    /// reservation. A recorder that answers: the night's round makes the reservation and nothing is late; the
    /// action, begun while the night tells after its round, finds nothing waiting, and nothing is kept.
    /// Another recorder answering: the night hands over that the queue was held back and tells of the
    /// reservation with that, and the action, answered by the same one, tells nothing of either again. A
    /// recorder that cannot be told from the one the cache is of -- its owner cannot be read -- is told of as
    /// nobody answering, by both. But for the recorder known answering, neither run asks anything but who is
    /// there, and the reservation waits as it did.
    ///
    /// An owner that cannot be read is made here by putting the cache's `meta` table out of the store's
    /// reach from a connection of the test's own, once the cache has been claimed, and putting it back at the
    /// end, nothing opened on the file meanwhile: a store opened then would make itself an empty table of that
    /// name. No other way gives it. The cache is kept in WAL mode, where a lock another connection holds stops
    /// no read; and a run's own describe sets what the recorder said it is, so a recorder that did not
    /// describe itself does not arise inside a run.
    func testANightTellingKeepsTheActionAtTheSameArrivalFromDecidingMeanwhile() async throws {
        let theatre = pending("サンプル劇場", eventID: 0x3101, start: Self.start)
        for way in Answering.allCases {
            let name = "\(way)"
            let path = temporaryPath()
            let store = try await cache([theatre], at: path)
            let transport = switch way {
            case .nobody: try recorder(silent: true)
            case .answering, .cannotBeTold: try recorder()
            case .another: try recorder(Self.stranger)
            }
            let away = way == .cannotBeTold ? MetaAway(in: path) : nil
            let kept = Kept()
            let latch = Latch()
            addTeardownBlock { await latch.open() }
            let night = Task {
                await Self.night(transport, store, told: kept, holdingAt: latch)
            }
            try await within(10, "\(name): the night never came to hand over what it tells once") {
                await kept.noted(1)
            }
            let action = Task { await Self.action(transport, store, told: kept) }

            for _ in 0..<100_000 where kept.notices.count < 2 { await Task.yield() }
            XCTAssertEqual(kept.notices.count, 1, "\(name): the action told what it tells once while the night told")
            await latch.open()
            _ = try await within(10, "\(name): the night never ended") { await night.value }
            let acted = try await within(10, "\(name): the action never ended") { await action.value }
            away?.putBack()
            switch way {
            case .answering:
                XCTAssertEqual(acted.sending, .nothingWaiting, name)
                XCTAssertEqual(kept.notices, [nil, nil], name)
                XCTAssertEqual(kept.value, ToldOnce(), "\(name): what both left kept")
            case .nobody, .cannotBeTold:
                XCTAssertEqual(acted.sending, .unreachable, name)
                expectEqual(Set(await transport.requests.map(\.url.lastPathComponent)), ["description.xml"], name)
                expectEqual(try await store.pendingReservations(), [theatre], "\(name): the reservation was touched")
                XCTAssertEqual(kept.notices, [Self.late + Self.notAnswering, nil],
                               "\(name): the notice was not handed over once")
                XCTAssertEqual(acted.told, NoScreenTold(kept: ToldOnce(rows: [theatre.id])), name)
                XCTAssertEqual(kept.value, ToldOnce(rows: [theatre.id]), "\(name): what both left kept")
            case .another:
                XCTAssertEqual(acted.sending, .anotherAnswered, name)
                expectEqual(Set(await transport.requests.map(\.url.lastPathComponent)), ["description.xml"], name)
                expectEqual(try await store.pendingReservations(), [theatre], "\(name): the reservation was touched")
                XCTAssertEqual(kept.notices, [Self.late + Self.another, nil],
                               "\(name): the notice was not handed over once")
                XCTAssertEqual(acted.told, NoScreenTold(kept: ToldOnce(stop: .another, rows: [theatre.id])), name)
                XCTAssertEqual(kept.value, ToldOnce(stop: .another, rows: [theatre.id]),
                               "\(name): what both left kept")
            }
        }
    }

    /// Who answers the night and the action of the row above.
    private enum Answering: CaseIterable, CustomStringConvertible {
        case nobody, answering, another, cannotBeTold

        var description: String {
            switch self {
            case .nobody: "nobody answering"
            case .answering: "a recorder that answers"
            case .another: "another recorder"
            case .cannotBeTold: "a recorder that cannot be told"
            }
        }
    }

    /// The same the other way round: the action, nobody answering it, held as it tells, and the night begun
    /// meanwhile, which decides nothing until the action has kept what it told, and then tells nothing of the
    /// reservation again.
    func testAnActionTellingKeepsTheNightFromDecidingMeanwhile() async throws {
        let theatre = pending("サンプル劇場", eventID: 0x3101, start: Self.start)
        let store = try await cache([theatre])
        let nobody = try recorder(silent: true)
        let kept = Kept()
        let latch = Latch()
        addTeardownBlock { await latch.open() }
        let action = Task { await Self.action(nobody, store, told: kept, holdingAt: latch) }
        try await within(10, "the action never came to tell what it tells once") { await kept.noted(1) }
        let night = Task { await Self.night(nobody, store, told: kept) }

        for _ in 0..<100_000 where kept.notices.count < 2 { await Task.yield() }
        XCTAssertEqual(kept.notices.count, 1, "the night told what it tells once while the action told")
        await latch.open()
        _ = try await within(10, "the action never ended") { await action.value }
        _ = try await within(10, "the night never ended") { await night.value }
        XCTAssertEqual(kept.notices, [Self.late + Self.notAnswering, nil], "the notice was not handed over once")
        XCTAssertEqual(kept.value, ToldOnce(rows: [theatre.id]), "what both left kept")
    }

    /// A night handed `told` to read and keep what is told once by, the next run an hour after the reservation,
    /// no packet out: what it tells once is noted on `told` as it is handed over, and kept there once `latch`,
    /// if one is given, lets it go.
    private static func night(_ transport: StubTransport, _ store: GuideStore, told: Kept,
                              holdingAt latch: Latch? = nil) async -> Bool {
        await RecorderDriver.refreshWithNoScreen(
            RecorderClient(host: Stub.host, transport: transport), store: store, givesTheGuide: true,
            told: { told.value }, nextRun: Self.afterIt, sendPacket: { false }, found: { found in
                guard case .told(let notYet, _, let kept) = found else { return }
                told.note(notYet)
                await latch?.wait()
                told.value = kept
            })
    }

    /// The Shortcuts action's sending, the same way, at the moment the reservation starts.
    private static func action(_ transport: StubTransport, _ store: GuideStore, told: Kept,
                               holdingAt latch: Latch? = nil) async
        -> (sending: NoScreenSending, told: NoScreenTold) {
        await RecorderDriver.sendWithNoScreen(
            RecorderClient(host: Stub.host, transport: transport), store: store, told: { told.value },
            nextRun: Self.afterIt, now: Self.start, sendPacket: { false }, tell: { _, news in
                told.note(news.notYet)
                await latch?.wait()
                if let kept = news.kept { told.value = kept }
            })
    }
}

/// One kept value between two runs, as the app keeps it between the night and the action, and the notices
/// they handed over, in order, with a wait for so many to have been.
private final class Kept: @unchecked Sendable {
    private let lock = NSLock()
    private var kept = ToldOnce()
    private var handed: [String?] = []
    private var waiting: (count: Int, test: CheckedContinuation<Void, Never>)?

    var value: ToldOnce {
        get { lock.withLock { kept } }
        set { lock.withLock { kept = newValue } }
    }

    var notices: [String?] { lock.withLock { handed } }

    func note(_ notice: String?) {
        let resume: CheckedContinuation<Void, Never>? = lock.withLock {
            handed.append(notice)
            guard let waiting, handed.count >= waiting.count else { return nil }
            self.waiting = nil
            return waiting.test
        }
        resume?.resume()
    }

    /// Returns once `count` notices have been handed over.
    func noted(_ count: Int) async {
        await withCheckedContinuation { test in
            let now: Bool = lock.withLock {
                guard handed.count < count else { return true }
                waiting = (count, test)
                return false
            }
            if now { test.resume() }
        }
    }
}

/// A connection of the test's own, through the system's SQLite, that has put a cache's `meta` table out of its
/// store's reach until it puts it back: whose cache it is cannot be read meanwhile, each read failing at once.
/// The queue beside it is read and written as ever.
private final class MetaAway {
    private var connection: OpaquePointer?

    init(in path: String) {
        XCTAssertEqual(sqlite3_open(path, &connection), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(connection, "ALTER TABLE meta RENAME TO meta_away", nil, nil, nil), SQLITE_OK)
    }

    func putBack() {
        XCTAssertEqual(sqlite3_exec(connection, "ALTER TABLE meta_away RENAME TO meta", nil, nil, nil), SQLITE_OK)
    }

    deinit { sqlite3_close(connection) }
}
