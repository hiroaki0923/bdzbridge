import Foundation

public extension TVDriver {
    /// One attempt at the television for a run with no screen. In this order, each once:
    ///  1. The queue: unless a row of the television's goes by itself and is not over, `nothingWaiting`, and
    ///     nothing is asked.
    ///  2. The MAC it wakes on (`getSystemSupportedFunction`, no cookie, five seconds as a registration waits
    ///     for it), normalised as an attach normalises it and held against `mac` by the rule a connect holds
    ///     it by (`SessionState.recognition(of:knownAs:)`, through `whoAnswers(_:knownAs:timeout:)`): no MAC
    ///     saved, or none given, is not another. Any failure of the read: `unreachable`. Another:
    ///     `anotherAnswered`.
    ///  3. The queue's flush for the television, with no consent and no row named.
    /// It is asked in standby. Nothing here can wake it -- there is no packet to send -- and nothing renews
    /// the registration, reads the power, mounts the disk, deletes or turns anything on: after the MAC read,
    /// what goes is the round's own -- the disk and the list, then for each row the stations of its kind
    /// once, the question, the create and the list again.
    nonisolated static func sendWithNoScreen(_ client: ScalarClient, store: GuideStore, knownAs mac: String?,
                                             now: Date = Date()) async -> NoScreenSending {
        await sendWithNoScreen(client, store: store, knownAs: mac, now: now, then: { _, _, _ in }).sending
    }

    /// The same, with what the run tells once beside what it came to: against what was told before, which `told`
    /// reads, and for the reservations that start before `nextRun`, by the rule of what is told once
    /// (`ToldOnce.after`) over the queue read after the run, with the television named as the screens name it.
    /// What it tells and what is told from then on, nil for nothing to write, are handed to `tell`, which is where
    /// the app posts and keeps them, and handed back as well; nil is handed back where `tell` was handed nothing.
    ///
    /// All of that is done inside the queue's turn, the round's or one of its own
    /// (`sendWithNoScreen(_:store:knownAs:now:then:)`): what the screens send or forget in the turn comes wholly
    /// before it or wholly after it. A registration also forgets at once, outside the turn, which can fall inside
    /// a telling, and once more in the turn, which then comes after that telling and takes away only what is kept
    /// under a registration before it: what is kept carries the registration it was learnt under
    /// (`ToldOnce.registration`).
    ///
    /// Nothing is handed over by a run whose television was taken away while it was out (`stillSaved`, asked once
    /// what to tell is decided), nor, once the task's time is up, by one whose queue has no news (`toldOnce`).
    /// What the run came to is handed back all the same.
    nonisolated static func sendWithNoScreen(
        _ client: ScalarClient, store: GuideStore, knownAs mac: String?,
        told reading: @escaping @Sendable () -> ToldOnce, nextRun: Date, now: Date = Date(),
        stillSaved: @escaping @Sendable () -> Bool,
        tell: @escaping @Sendable (_ notices: NoScreenNotices, _ kept: ToldOnce?) async -> Void
    ) async -> (sending: NoScreenSending, told: (notices: NoScreenNotices, kept: ToldOnce?)?) {
        let (sending, told) = await sendWithNoScreen(client, store: store, knownAs: mac,
                                                     now: now) { sending, registration, refusedBefore in
            let waiting = try? await store.pendingReservations()
            let decided = reading().after(sending, waiting: waiting, before: nextRun, now: now,
                                          naming: client.slot.label, words: .of(client.slot),
                                          registration: registration,
                                          refusedForTheCookieBefore: refusedBefore)
            let told = toldOnce(after: sending, decided, of: client.slot, stillSaved: stillSaved)
            if let told { await tell(told.notices, told.kept) }
            return told
        }
        return (sending, told)
    }

    /// What it came to, in words, for the Shortcuts action's answer: every time, nothing told once. Nil when
    /// there is nothing to say: nothing waiting, or a round that found nothing left to send (another sending
    /// had it). For a round: what the queue says of it naming `device`, then what stands in the way
    /// (`inTheWay(after:)`) -- silence at a create only when the queue said nothing, since the queue's own
    /// sentence for a round cut short says it then. Joined with 。.
    nonisolated static func says(_ sending: NoScreenSending, naming device: String) -> String? {
        var lines: [String] = []
        if case .sent(let outcome) = sending, let said = outcome.says(naming: device) { lines.append(said) }
        if let inTheWay = inTheWay(after: sending), lines.isEmpty || !sending.metSilenceAtACreate {
            lines.append(inTheWay)
        }
        return lines.isEmpty ? nil : lines.joined(separator: "。")
    }

    /// What is said of a waiting row the reader asked to delete when a sending whose turn came first made it
    /// (`PendingQueue.betweenFlushes`) -- above all one with no screen, which the screens do not see -- or
    /// when the television lists its programme though the row still waited: a create the television took
    /// whose answer was lost. Not the queue's sentence for a row it sent, which the strip says: the reader asked
    /// for a delete, and is told that the reservation was made before it, and how to undo it on `device`.
    nonisolated static func madeBeforeItsDelete(_ row: PendingReservation, naming device: String) -> String {
        "「\(row.request.title)」は、削除する前に\(device)に予約されていました。"
            + "取り消すときは、\(device)の予約を削除してください。"
    }

    /// Said when the television did not answer a run with no screen.
    nonisolated static let notAnsweringWithNoScreen = "テレビが応答しないため送っていません。次にテレビにつながったときに送ります"
    /// Said when the television's answers to a run with no screen said nothing that reads, before any row.
    nonisolated static let unreadWithNoScreen = "テレビの応答を読み取れなかったため、テレビへの予約は送っていません"
    /// What a notice of reservations that have not reached the television in time ends with, when nothing
    /// known stands in their way.
    nonisolated static let opensToSend = "アプリを開くと送ります"

    /// The notice's first sentence: the first of `rows` by its title and its start in Japan, and how many
    /// more (`ToldOnce.named`).
    nonisolated static func notYetAtTheTelevision(_ rows: [PendingReservation]) -> String {
        rows.isEmpty ? "" : "テレビにまだ届いていない予約があります（\(ToldOnce.named(rows))）"
    }

    /// A stop's sentence for the television (`ToldOnce.Stop`), the one the screens say for it.
    nonisolated static func says(_ stop: ToldOnce.Stop) -> String {
        switch stop {
        case .another: anotherAnswered
        case .registration: ScalarError.notRegistered.explanation
        case .disk: TVDriver.diskNotFound
        }
    }
}

extension TVDriver {
    /// The attempt itself, and `then` inside the queue's turn, handed what the sending came to: after the round, in the
    /// round's own turn (`PendingQueue.flush(client:store:consenting:only:now:then:)`), or, with no round, in a
    /// turn of its own. For what the run tells once, decided from what is kept as the turn has it and posted
    /// and kept there (`ToldOnce.after`). What `then` hands back is handed back beside what the sending came to.
    ///
    /// `then` is handed too when the cookie in `client`'s store arrived as the round began, or, with no round,
    /// as the run began, for what is kept to carry (`ToldOnce.registration`): a run that waited for the turn
    /// while the television was registered again sends with the new registration, and what its round finds is of
    /// the television as registered now; what a run with no round found, it found before it asked for the turn,
    /// of the television as registered then, and a registration made while it waits forgets it. A round that
    /// stopped for want of a registration while the cookie in the store changed -- registered again since the
    /// round began, or renewed -- heard that of the cookie before: `then` is handed it without that stop, so
    /// that what the run tells once does not ask for a registration that has just been made, and is told that it
    /// was so refused (`refusedForTheCookieBefore`), so that what was told before is not taken for what the
    /// round learnt (`ToldOnce.after`). It is handed back as it came, for the Shortcuts action to say what the
    /// television answered the cookie it was sent.
    nonisolated static func sendWithNoScreen<After: Sendable>(
        _ client: ScalarClient, store: GuideStore, knownAs mac: String?, now: Date = Date(),
        then: @escaping @Sendable (NoScreenSending, _ registration: Date?, _ refusedForTheCookieBefore: Bool) async
            -> After
    ) async -> (sending: NoScreenSending, after: After) {
        // The registration a run with no round finds what it finds under: the one in the store as it begins.
        let found = client.cookieReceived
        func alone(_ sending: NoScreenSending) async -> (sending: NoScreenSending, after: After) {
            (sending, await PendingQueue.inATurnOfItsOwn { await then(sending, found, false) })
        }
        let waiting = (try? await store.pendingReservations()) ?? []
        guard PendingQueue.hasSomethingToSend(waiting, for: client.slot, now: now) else {
            return await alone(.nothingWaiting)
        }
        let answering: Answering
        do {
            answering = try await whoAnswers(client, knownAs: mac, timeout: ScalarClient.probeTimeout)
        } catch {
            return await alone(.unreachable)
        }
        // Its cookie would not be good there, and what waits was made for the television registered.
        guard case .saved = answering else { return await alone(.anotherAnswered) }
        let (outcome, after) = await PendingQueue.flush(client: client, store: store, now: now,
                                                        asItBegins: { client.cookieReceived }) { came, registration in
            var round = came
            // Registered again or renewed since the round began: the refusal was of the cookie before.
            let refusedBefore = round.stopped == .needsPairing && client.cookieReceived != registration
            if refusedBefore { round.stopped = nil }
            return await then(.sent(round), registration, refusedBefore)
        }
        return (.sent(outcome), after)
    }

    /// What a run that came to `sending` hands over of what the rule `decided`; nil for nothing.
    ///
    /// Nothing once the television was taken away while the run was out: what it found is no longer anybody's to
    /// be told.
    ///
    /// Once the task's time is up, only what the queue says of its rows, when that is news, without its sentence
    /// for a round cut short by silence, and nothing to keep. That is inferred, not seen: a request the suspension
    /// cut would come back, once the process resumes, as a failure of the transport, which the client reads as
    /// silence. Apple's page on `BGProcessingTask` says that "the system can interrupt the process". Its archived
    /// TN2277, "Networking and Multitasking", is about BSD sockets and what was built on them before
    /// `URLSession`: once an app is suspended, "the socket's resources might get reclaimed by the kernel, after
    /// which all networking operations on the socket will fail". What becomes of a `URLSession` request then is in
    /// no page read. Silence so read is not the television's doing, and the television is not to be said to have
    /// stopped answering.
    ///
    /// Silence at a create is dropped too, where the recorder's run tells of it even then
    /// (`RecorderDriver.tells`): a recorder's reservation is held on the phone after it and waits for the reader,
    /// and a television's goes again by itself.
    private nonisolated static func toldOnce(after sending: NoScreenSending,
                                             _ decided: (notices: NoScreenNotices, told: ToldOnce),
                                             of slot: DeviceSlot, stillSaved: @Sendable () -> Bool)
        -> (notices: NoScreenNotices, kept: ToldOnce?)? {
        guard stillSaved() else { return nil }
        guard Task.isCancelled else { return (decided.notices, decided.told) }
        guard case .sent(var outcome) = sending, !outcome.isEmpty else { return nil }
        if outcome.interrupted { outcome.stopped = nil }
        return (NoScreenNotices(queue: outcome.says(naming: slot.label)), nil)
    }

    /// What stands in the way of what still waits, as a run with no screen that came to `sending` found it,
    /// in a sentence; nil when nothing known does.
    ///  - a stop: its sentence (`says`);
    ///  - nothing heard, or silence before any row was sent, found there, turned down or passed over:
    ///    `notAnsweringWithNoScreen`;
    ///  - silence at a create, or at the list read after one the television took: `createMetSilence`;
    ///  - answers that say nothing before any such row: `unreadWithNoScreen`.
    /// Silence or answers that say nothing after such a row are the queue's own to say (`Outcome.says`).
    nonisolated static func inTheWay(after sending: NoScreenSending) -> String? {
        if let stop = sending.stop { return says(stop) }
        if sending.metSilenceAtACreate { return createMetSilence }
        guard sending.learntNothing else { return nil }
        if case .sent(let outcome) = sending, outcome.stopped == .saysNothing { return unreadWithNoScreen }
        return notAnsweringWithNoScreen
    }
}

extension NoScreenWords {
    /// The television's. Of a round: what the queue says of it when it is news, and silence at a create, in
    /// its own sentence, only when the queue said nothing and no late notice carries it.
    static func television(at slot: DeviceSlot) -> NoScreenWords {
        NoScreenWords(
        slot: slot,
        notYet: { TVDriver.notYetAtTheTelevision($0) },
        inTheWay: { TVDriver.inTheWay(after: $0) },
        stop: { TVDriver.says($0) },
        round: { outcome, device, late in
            if !outcome.isEmpty, let said = outcome.says(naming: device) { return said }
            return !late && outcome.stopped == .silent(afterSending: true) ? TVDriver.createMetSilence : nil
        })
    }
}
