import Foundation

/// Sending the reservations that were made while their device could not be reached. It lives here rather than
/// in the app so that the screens and the overnight run follow the same rules.
///
/// How a reservation is sent is the device's own (`QueueTarget`): the queue asks the device it is handed to
/// send one waiting row, and reads what that came to. What it sends is what waits for that device
/// (`PendingReservation.target`, `QueueTarget.slot`). A reservation waiting for another device is left as it
/// is: not sent, not dropped, no reason written on it.
public enum PendingQueue {
    public struct Outcome: Sendable, Equatable {
        /// The device the round was for: the one whose rows were taken (`QueueTarget.slot`).
        public var slot: DeviceSlot
        /// Sent to the device, and gone from the queue.
        public var sent: [PendingReservation] = []
        /// What making those did beyond the rows themselves: the sentences the device handed back with the
        /// rows it made (`RowSent.made`), in the order they were made. None from a device that has nothing
        /// to add, which the recorder is.
        public var remarks: [String] = []
        /// Dropped because the row had lapsed (`PendingReservation.lapses`): its programme had already finished,
        /// or, for a viewing reservation, begun.
        public var expired: [PendingReservation] = []
        /// Refused by the device this time, each keeping the reason. Still in the queue, and not sent again
        /// until the reader asks. Only the ones refused now: those refused before are in `held`.
        public var refused: [PendingReservation] = []
        /// Not sent this time for a reason that passes -- the device busy with another request, an answer
        /// with no reason in it -- and still waiting, as they were, to go at the next chance.
        public var deferred: [PendingReservation] = []
        /// Refused on an earlier try and not sent this time, or given another reason while the round was out
        /// and left for that -- not sent, nor taken out as found on the device -- each as it stands in the
        /// queue: see `flush`.
        public var held: [PendingReservation] = []
        /// Found on the device already, and gone from the queue: nothing was made for them.
        public var alreadyThere: [PendingReservation] = []
        /// Why the round ended before its rows did, or nil when it went through them all. The rows it did not
        /// come to that it would have passed over with their reason are in `held` all the same: see `flush`.
        /// Set too in a round that went through them all and kept rows back for what the device wanted for
        /// them (`RowSent.keptBack`), saying what that was: those rows are where the rows behind a stop are,
        /// waiting as they were. A stop met later in the round says itself in its place.
        public var stopped: SendingStop?

        /// True when the device stopped answering part way through, so the rest were left alone. Read from
        /// `stopped`: a round that ended for another reason ended with the device still answering.
        public var interrupted: Bool {
            if case .silent = stopped { true } else { false }
        }

        /// Whether anything happened that the reader has not been told about. `deferred` and `held` are not
        /// news: the first are waiting as they were, the second were reported when their reason was written
        /// -- refused, held after silence, or held for another recorder. One found there already is: the
        /// reader made the reservation, and it is no longer waiting.
        public var isEmpty: Bool { sent.isEmpty && expired.isEmpty && refused.isEmpty && alreadyThere.isEmpty }
    }

    /// Sends what waits for `client`'s device, in the order it starts. A programme already over is dropped
    /// rather than sent, and nothing is asked of the device for it; one on air is still sent, because the
    /// device records what is left of it. That is what a recorder does: what a television does with a
    /// reservation of a programme on air has not been seen, and it is sent one all the same. A device that
    /// goes away mid-flush leaves the rest queued. The row whose create it went away at may have been made: on
    /// a device that holds such a row for the reader it has the reason that device gives written on it
    /// (`QueueTarget.heldAfterSilence`), unless a reason was written on it while the create was out, and waits
    /// as a refused row does; on any other it is left as it was.
    ///
    /// The device is read for the round (`QueueTarget.openRound`, with the cache to hand) at the first row that
    /// is to go, and only then: a queue with nothing to send asks it nothing. A round that cannot be opened ends
    /// the flush with every row that is not over as it was. A row the opening found on the device leaves the queue
    /// unsent, whether or not a reason is on it.
    ///
    /// The queue is read once, as the round begins, and a row is read again in the turn the round acts on it:
    /// before the device is asked for it, and before it is taken out as found on the device. A round can be out
    /// for as long as a device takes over the rows ahead, and the queue need not stand as it was read by then.
    /// A row that has gone meanwhile is not sent, and is counted nowhere. One that carries another reason than
    /// the one it was read with is not sent in this round either, nor taken out as found there: it is left, and
    /// counted as held, as it stands now. Another recorder's arrival writes on every row that waits for a
    /// recorder that it is held for the one before (`GuideStore.claim`), and a row so held is the reader's to
    /// send again or to delete, not the round's to settle. The round goes on to the row after it. A queue that
    /// cannot be read just then is taken as the row gone: nothing is done on the strength of a row whose state
    /// is not known, as nothing is by a round whose first read of the queue fails. What was out when the reason
    /// was written has gone to the device all the same (below).
    ///
    /// The read comes before the device's own steps for the row, which need not begin with its create: a
    /// recorder waits for its USB slot to settle first (`RecorderClient.send`), and a reason written during
    /// that wait is not seen by the round, whose create then goes all the same. The rows passed over with a
    /// reason before the round opened are read again too, once the device has been read for the round and
    /// before any of them that it found there is taken out: they were read before that request went.
    ///
    /// One the device refused with a reason of its own keeps that reason and is not sent again, since the
    /// answer would be the same: it waits for the reader to clear the reason (`GuideStore.setPendingProblem`)
    /// or cancel it. The reason is written over the one the row was sent with alone -- none, or the one
    /// consented to: one written while the create was out stands, as it does for silence. A failure that says
    /// nothing about the reservation -- a 503, an answer with no code -- leaves it as it was.
    ///
    /// `consenting`: the rows the reader has said to make though they stop another reservation from
    /// recording, each by its id with the reason the reader consented to, letter for letter. A consent is
    /// given to a sentence: a row is consented only while the reason it carries, in the turn it is sent, is
    /// that one. Then it is sent though a reason is on it: the device is told of the consent, and what it
    /// makes of it is the device's. A row whose reason has been written anew since the reader saw it is held
    /// as any row with a reason is, so that two sendings begun on one sentence cannot make what a second
    /// sentence names. A consented row that is passed over keeps its reason here: what becomes of the reason
    /// once the round is over is for whoever handed the consent in (`TVDriver.resend`).
    ///
    /// `only`: the id of the one row to send, when the reader asked for that reservation and no other. The
    /// round is then for that row alone, and so is the reading of the device for it. Everything else that
    /// waits for the device is left exactly as it is: not sent, not dropped though its programme is over,
    /// nothing written on it. With none, as whatever sends what waits passes it, every row of the device
    /// is gone through.
    ///
    /// A round that stops, as it opens or at a row, counts as held the rows behind the stop that it would have
    /// passed over with their reason had it come to them: those that are not over and carry a reason the reader
    /// has not consented to (`Outcome.held`). They are passed over with it all the same, and whoever tells of
    /// the round how many reservations are held (`RecorderDriver.tells`) is to count them over the whole of
    /// what the round read, not over as much of it as the device let it get through. They are counted as they
    /// stand as the round breaks, the queue being read once more then: a row behind the stop that has gone
    /// meanwhile, or no longer carries the reason it was read with, is not counted, and a queue that cannot be
    /// read just then counts none. Behind the stop as ahead of it, nothing is said of a row on the strength of
    /// what it was as the round began.
    ///
    /// One flush at a time in the process, whoever asks and whichever device it is for: a second waits for the
    /// first and then reads the queue afresh. The screens and the overnight run each have a client and a
    /// connection of their own and can run at once: both could read the same waiting reservation and send it,
    /// and one sent twice is made twice.
    public static func flush<Target: QueueTarget>(client: Target, store: GuideStore,
                                                  consenting: [String: String] = [:], only: String? = nil,
                                                  now: Date = Date()) async -> Outcome {
        // Nothing in it throws, so neither does running it.
        (try? await oneAtATime.run {
            await oneRound(client: client, store: store, consenting: consenting, only: only, now: now)
        }) ?? Outcome(slot: client.slot)
    }

    /// The same, and `then` after the round in the same turn, handed what the round came to: no other flush,
    /// and no work between flushes (`betweenFlushes`), comes between the two. For what a run tells of its round
    /// and keeps, from what is kept as the turn has it (`ToldOnce`), so that nothing the screens do to what
    /// waits, or to what was told, lands between the round and its telling. The round runs in a task of its
    /// own, as a flush's does, which the caller's cancellation does not reach; `then` runs in the caller's task,
    /// and sees it. What `then` hands back is handed back beside the round. The rule of `betweenFlushes` holds
    /// for it: nothing in it may go through a link's check, nor take the queue's turn again.
    public static func flush<Target: QueueTarget, After: Sendable>(
        client: Target, store: GuideStore, consenting: [String: String] = [:], only: String? = nil,
        now: Date = Date(), then: @escaping @Sendable (Outcome) async -> After
    ) async -> (outcome: Outcome, after: After) {
        await flush(client: client, store: store, consenting: consenting, only: only, now: now,
                    asItBegins: {}) { outcome, _ in await then(outcome) }
    }

    /// The same, with `asItBegins` read in the turn just before the round and handed to `then` beside what the
    /// round came to: for what a run holds its telling against as it stood when its round began, not when the
    /// run was begun (`TVDriver.sendWithNoScreen(_:store:knownAs:now:then:)`).
    static func flush<Target: QueueTarget, Begun: Sendable, After: Sendable>(
        client: Target, store: GuideStore, consenting: [String: String] = [:], only: String? = nil,
        now: Date = Date(), asItBegins: @escaping @Sendable () -> Begun,
        then: @escaping @Sendable (Outcome, Begun) async -> After
    ) async -> (outcome: Outcome, after: After) {
        await oneAtATime.whileHeld {
            let begun = asItBegins()
            let outcome = await Task {
                await oneRound(client: client, store: store, consenting: consenting, only: only, now: now)
            }.value
            return (outcome, await then(outcome, begun))
        }
    }

    /// Whether a flush for `slot` would send anything: one that waits for that device, has not been refused
    /// and has not lapsed (`PendingReservation.lapses`: its programme over, or begun for a viewing reservation).
    /// What is worth asking before a recorder is woken for the queue's sake.
    /// The rest of what waits for it needs no device: the refused ones wait for the reader, and the finished
    /// ones are dropped whenever a flush runs. What waits for another device is not this one's to be woken
    /// for. There is no client here to say which device is meant, so it is named.
    public static func hasSomethingToSend(_ waiting: [PendingReservation], for slot: DeviceSlot,
                                          now: Date = Date()) -> Bool {
        waiting.contains { $0.target == slot && $0.problem == nil && $0.lapses >= now }
    }

    /// Runs `work` between two flushes: none is under way while it runs, and none begins until it is over.
    /// For a change to what waits that a sending must not meet half way -- the screens deleting what a run
    /// with no screen may have in hand. One turn for every device, as the flushes have. Nil never comes from
    /// a `work` that does not throw.
    ///
    /// Nothing in `work` may go through a link's check before an operation (`DeviceLink.check`): a recorder's
    /// check can wake it, and the attach after the waking sends what waits, which waits for this turn -- the
    /// work would never end, and no flush would run again until the app is started anew. What `work` asks of a
    /// device it asks of the client in hand, as `RecorderDriver.deleteWaiting` reads the recorder's list.
    public static func betweenFlushes<T: Sendable>(_ work: @escaping @Sendable () async -> T) async -> T? {
        try? await oneAtATime.run(work)
    }

    /// Runs `work` between two flushes in the caller's own task, which it sees the cancellation of: for a run
    /// with no screen that tells what it came to without a round (`flush(client:store:consenting:only:now:then:)`).
    /// The same rule as `betweenFlushes`.
    static func inATurnOfItsOwn<T: Sendable>(_ work: @escaping @Sendable () async -> T) async -> T {
        await oneAtATime.whileHeld(work)
    }

    private static let oneAtATime = SerialQueue()

    /// How many have asked for the queue's turn and not yet come back from it, whoever has it among them
    /// (`SerialQueue.inLine`): read by the tests, which wait for a flush or a turn of work to be in line.
    static var inLineForTheTurn: Int {
        get async { await oneAtATime.inLine }
    }

    /// The rows of the round's reading behind `row`, where the round stopped, that it would have passed over
    /// with their reason had it come to them: not over, and carrying a reason the reader has not consented
    /// to. What a round that stops counts as held beside the rows it did pass over (`flush`). Each only as it
    /// stands in `queue`, the queue read as the round breaks, nil where it could not be read: there still,
    /// with the reason it was read with (`standing`).
    private static func heldBehind(_ row: PendingReservation, in waiting: [PendingReservation],
                                   asItStandsIn queue: [PendingReservation]?,
                                   consenting: [String: String], now: Date) -> [PendingReservation] {
        guard let stoppedAt = waiting.firstIndex(where: { $0.id == row.id }) else { return [] }
        return waiting[(stoppedAt + 1)...].filter { behind in
            guard case .asRead = standing(of: behind, in: queue) else { return false }
            return behind.lapses >= now && behind.problem != nil && consenting[behind.id] != behind.problem
        }
    }

    private static func oneRound<Target: QueueTarget>(client: Target, store: GuideStore,
                                                      consenting: [String: String], only: String?,
                                                      now: Date) async -> Outcome {
        var outcome = Outcome(slot: client.slot)
        let waiting = ((try? await store.pendingReservations()) ?? [])
            .filter { $0.target == client.slot && (only == nil || $0.id == only) }
        var round: Target.Round?
        // The rows the opening found on the device, by id.
        var found: Set<String> = []
        sending: for pending in waiting {
            if pending.lapses < now {
                try? await store.removePending(pending.id)
                outcome.expired.append(pending)
                continue
            }
            // Against the reason as the queue has it in this turn, not as it was when the reader was asked.
            let consented = consenting[pending.id].map { $0 == pending.problem } == true
            let isToGo = pending.problem == nil || consented
            if round == nil, isToGo {
                switch await client.openRound(for: waiting.filter { $0.lapses >= now }, keeping: store) {
                case .stopped(let stop):
                    outcome.stopped = stop
                    outcome.held += heldBehind(pending, in: waiting,
                                               asItStandsIn: try? await store.pendingReservations(),
                                               consenting: consenting, now: now)
                    break sending
                case .open(let opened, let alreadyThere):
                    round = opened
                    found = alreadyThere
                    // The rows with a reason on them that were passed on the way here are looked up as well,
                    // each as the queue has it now that the device has been read (`standing`).
                    let heldBefore = outcome.held
                    let queue = heldBefore.contains { found.contains($0.id) }
                        ? try? await store.pendingReservations() : nil
                    outcome.held = []
                    for passed in heldBefore {
                        guard found.contains(passed.id) else {
                            outcome.held.append(passed)
                            continue
                        }
                        switch standing(of: passed, in: queue) {
                        case .gone:
                            break
                        case .rewritten(let asItStands):
                            outcome.held.append(asItStands)
                        case .asRead:
                            try? await store.removePending(passed.id)
                            outcome.alreadyThere.append(passed)
                        }
                    }
                }
            }
            if found.contains(pending.id) {
                // Taken out only as the round read it, as a row is sent only so (below).
                switch standing(of: pending, in: try? await store.pendingReservations()) {
                case .gone:
                    break
                case .rewritten(let asItStands):
                    outcome.held.append(asItStands)
                case .asRead:
                    try? await store.removePending(pending.id)
                    outcome.alreadyThere.append(pending)
                }
                continue
            }
            guard isToGo, let opened = round else {
                outcome.held.append(pending)
                continue
            }
            // Sent only as the round read it: gone from the queue, or its reason another by now, it is not.
            switch standing(of: pending, in: try? await store.pendingReservations()) {
            case .gone:
                continue
            case .rewritten(let asItStands):
                outcome.held.append(asItStands)
                continue
            case .asRead:
                break
            }
            let (came, next) = await client.send(pending, consented: consented, in: opened)
            round = next
            switch came {
            case .made(let remark):
                try? await store.removePending(pending.id)
                outcome.sent.append(pending)
                if let remark { outcome.remarks.append(remark) }
            case .alreadyThere:
                try? await store.removePending(pending.id)
                outcome.alreadyThere.append(pending)
            case .refused(let reason, let hold):
                try? await store.setPendingProblem(pending.id, reason, holding: hold, ifItIs: pending.problem)
                var refused = pending
                (refused.problem, refused.hold) = (reason, hold)
                outcome.refused.append(refused)
            case .passedOver:
                outcome.deferred.append(pending)
            case .keptBack(let stop):
                outcome.stopped = outcome.stopped ?? stop
            case .stopped(let stop, let passedOver):
                // Only over the reason the row went with, none for most and the one consented to for the rest: a
                // row another recorder's arrival held while the create was out stays held for the recorder before,
                // and counted so.
                if stop == .silent(afterSending: true), let held = Target.heldAfterSilence {
                    try? await store.setPendingProblem(pending.id, held, holding: .afterSilence,
                                                       ifItIs: pending.problem)
                }
                if passedOver { outcome.deferred.append(pending) }
                outcome.stopped = stop
                outcome.held += heldBehind(pending, in: waiting,
                                           asItStandsIn: try? await store.pendingReservations(),
                                           consenting: consenting, now: now)
                break sending
            }
        }
        return outcome
    }

    /// How a row the round read stands in the queue in the turn the round acts on it (`flush`).
    private enum Standing {
        /// As it was read: with the reason it had, and what it was held for, or with none still.
        case asRead
        /// Not there any more, or nothing is known of it: the queue could not be read.
        case gone
        /// Carrying another reason than it was read with, or held for another thing: the row as it stands.
        case rewritten(PendingReservation)
    }

    /// `row`, as the round read it, against `queue`, read in the turn the round acts on the row; nil for a
    /// queue that could not be read.
    private static func standing(of row: PendingReservation, in queue: [PendingReservation]?) -> Standing {
        guard let now = queue?.first(where: { $0.id == row.id }) else { return .gone }
        return now.problem == row.problem && now.hold == row.hold ? .asRead : .rewritten(now)
    }
}

public extension PendingQueue {
    /// Said when a reservation could not be kept on the phone because its cache could not be opened. No
    /// device's failure, so no device's sentence.
    static let noCache = "予約をこの端末に保存できませんでした（端末内のデータベースを開けませんでした）。"

    /// Said when a reservation could not be kept on the phone because writing it failed, with the error as
    /// Swift describes it, ended with 。 where the description does not end with one.
    static func couldNotBeKept(_ error: any Error) -> String {
        let said = "予約をこの端末に保存できませんでした: \(error)"
        return said.hasSuffix("。") ? said : said + "。"
    }
}

extension PendingQueue {
    /// What writing a reservation to the queue came to (`keep`).
    enum Kept {
        /// Written: the row as it waits.
        case row(PendingReservation)
        /// Not written, and why, for a result to say.
        case not(String)
    }

    /// Writes a reservation to the phone's queue, to wait for `device`. The write alone says whether it was kept:
    /// the queue is not read back, and a row written is one that goes. It replaces one already waiting for the same
    /// programme on the device, its reason with it (`PendingReservation.id`). But one by its times replaces none:
    /// where one of its station and start waits already it is not written (`waitsAlready`). Queued at a whole
    /// second, as the cache keeps the moment, so that the row handed back is the row that waits.
    static func keep(_ request: ReservationRequest, serviceName: String, for device: DeviceSlot,
                     kind: Reservation.Kind = .recording, in store: GuideStore) async -> Kept {
        let queuedAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let row = PendingReservation(request: request, serviceName: serviceName, queuedAt: queuedAt,
                                     target: device, kind: kind)
        if await waitsAlready(row, in: store) { return .not(ReservationTimes.waitsAlready) }
        do {
            try await store.queue(row)
        } catch {
            return .not(couldNotBeKept(error))
        }
        return .row(row)
    }

    /// Whether `row`, made by its times, would replace one that waits. A row that follows a programme never says so:
    /// it is the same programme asked for again. A queue that cannot be read says nothing, and the write says why.
    private static func waitsAlready(_ row: PendingReservation, in store: GuideStore) async -> Bool {
        guard row.request.eventID == nil else { return false }
        return (try? await store.pendingReservations())?.contains { $0.id == row.id } == true
    }
}

public extension PendingQueue {
    /// What a screen says under what waits: by the devices its rows wait for (`targets`) and not by the devices
    /// saved, so that the recorder's rows alone are said as they always have been, a television saved or not.
    /// Then how a row with a reason is sent again, while any has one (`anyHeld`). And last, while a row waits for
    /// the television's disk to come back (`diskAway`), that the disk is away: of such a row the sentences before
    /// it say only that it goes when the television is next connected to, and the television may well be.
    static func whatWaits(for targets: Set<DeviceSlot>, anyHeld: Bool, diskAway: Bool) -> String {
        let kinds = Set(targets.map(\.kind))
        let waits = kinds == [.television] ? notYetAtTheTelevision
            : kinds.contains(.television) ? notYetAtEither : notYetAtTheRecorder
        return waits + (anyHeld ? reasonsWaitForTheReader : "")
            + (diskAway ? TVDriver.diskNotFound + "。" : "")
    }

    /// What a screen says of one row that waits for `device`, with no reason held on it.
    static func notYetAt(_ device: DeviceSlot) -> String {
        switch device.kind {
        case .recorder: notYetAtTheRecorder
        case .television: notYetAtTheTelevision
        }
    }

    private static let notYetAtTheRecorder = "レコーダーにまだ届いていない予約です。次にレコーダーにつながったときに送ります。"
    private static let notYetAtTheTelevision = "テレビにまだ届いていない予約です。次にテレビにつながったときに送ります。"
    private static let notYetAtEither = "レコーダーやテレビにまだ届いていない予約です。"
        + "それぞれ、次につながったときに送ります。"
    private static let reasonsWaitForTheReader = "理由が付いているものは自動では送り直しません。"
        + "右にスワイプすると、もう一度送れます。"
}

public extension PendingQueue.Outcome {
    /// What became of the queue, as the app says it on the strip. A home with a recorder alone has one device a
    /// sentence can be about, and reads the sentences it has always read (`summary`). With a television saved
    /// the reader has two, so each sentence says which device the round was for. The notification and the
    /// Shortcuts action's answer name the device by the same rule, and say of a recorder's round what a round
    /// with no screen tells (`RecorderDriver.tells`, `says`), which is made of these sentences; the action
    /// reads this for whether the recorder's round has anything to say beside the television's.
    func said(withATelevisionSaved televisionSaved: Bool) -> String? {
        televisionSaved ? says(naming: slot.label) : summary
    }

    /// What became of the queue, where the home has one device: the sentences as they have always read. The
    /// line the app shows when it sent the queue itself; what a run with no screen tells of its round is made
    /// of the same sentences (`RecorderDriver.tells`). nil when there is nothing to say.
    var summary: String? { says(naming: nil) }

    /// What became of the queue, in a few short sentences: one for each way a row went, in the order sent,
    /// found there already, over (a viewing reservation's, begun, in a sentence of its own), refused now, passed
    /// over, joined with 。; about the first row by its title,
    /// and how many more went that way. nil when there is nothing to say.
    ///
    /// What the device said of the rows it made (`remarks`) comes straight after the sentence for what was
    /// sent, each as the device worded it, in the order made: it is about those rows, and each names its
    /// own. With none, nothing is added and every sentence reads as it did before a device could say one.
    ///
    /// `device` is the word for the device the round was for, where the home has two and a sentence has to
    /// say which. With none, the sentences are the ones a home with a recorder alone has always read.
    func says(naming device: String?) -> String? {
        var lines: [String] = []
        if !sent.isEmpty {
            lines.append(device.map { "送信待ちだった\(Self.titled(sent))を\($0)に予約しました" }
                ?? "送信待ちだった\(Self.titled(sent))を予約しました")
        }
        lines += remarks
        if !alreadyThere.isEmpty {
            lines.append(device.map { "\(Self.titled(alreadyThere))は\($0)にすでに予約がありました" }
                ?? "\(Self.titled(alreadyThere))はすでに予約されていました")
        }
        let over = expired.filter { $0.kind == .recording }, begun = expired.filter { $0.kind == .viewing }
        if !over.isEmpty {
            lines.append(device.map { "\($0)宛の\(Self.titled(over))は放送が終わっていたため、送らずに削除しました" }
                ?? "\(Self.titled(over))は放送が終わっていたため、送らずに削除しました")
        }
        // Only a television is sent a viewing reservation, and only it says that it lapses as its programme
        // begins: the device is named wherever there is one to name.
        if !begun.isEmpty {
            lines.append("\(device.map { "\($0)宛の" } ?? "")視聴予約\(Self.titled(begun))は放送が始まっていたため、"
                + "送らずに削除しました")
        }
        if !refused.isEmpty {
            lines.append(device.map { "\(Self.titled(refused))は\($0)に予約できませんでした。理由は予約タブにあります" }
                ?? "\(Self.titled(refused))はレコーダーに予約できませんでした。理由は予約タブにあります")
        }
        if !deferred.isEmpty {
            lines.append(device.map { "\(Self.titled(deferred))は\($0)に送れなかったため、次の機会にもう一度送ります" }
                ?? "\(Self.titled(deferred))は送れなかったため、次の機会にもう一度送ります")
        }
        // Only as the end of something else: an interruption before anything went is the app going offline,
        // which the strip already says. No other stop is said here: each is something about the device, not
        // about the queue.
        if interrupted, !lines.isEmpty {
            lines.append(device.map { "途中で\($0)の応答がなくなったため、残りは次につながったときに送ります" }
                ?? "途中でレコーダーの応答がなくなったため、残りは次につながったときに送ります")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "。")
    }

    /// The first by its title, and how many more. "ほか" counts the others, not all of them.
    private static func titled(_ reservations: [PendingReservation]) -> String {
        guard let first = reservations.first else { return "" }
        return reservations.count == 1 ? "「\(first.request.title)」"
            : "「\(first.request.title)」ほか \(reservations.count - 1) 件"
    }
}
