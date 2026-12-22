import Foundation

/// What a driver answers for one waiting row that was sent, in a round of its own, because the reader asked for
/// that reservation: one asked for a moment ago, or a row sent again. Where the two devices differ is in what is
/// said of each way the round can have gone; how the round is read is the same for both, and written once, here.
@MainActor
protocol OneRowDriver: OperationDriver {
    /// Said of a row the round passed over: it waits with no reason on it, to go by itself.
    static var passedOver: String { get }
    /// Said when nothing tells whether the row was made.
    static var couldNotBeConfirmed: String { get }
    /// Each sentence a reservation just asked for is kept with, and the one said in its place of a row sent again,
    /// which was on the phone before it was sent: that it is left there, not saved there now.
    static var keptStill: [String: String] { get }

    /// Whether the device can be asked for something that is the reader's (`RecorderDriver.canBeAsked`,
    /// `TVDriver.canBeAsked`).
    func canBeAsked(on link: DeviceLink) -> Bool
    /// Said of a row found on the device already.
    func saysFoundThere(_ row: PendingReservation) -> String
    /// Said of a row that has lapsed (`PendingReservation.lapses`): it is neither made nor kept.
    func saysLapsed(_ row: PendingReservation) -> String
    /// What a row that waits with `reason` on it came to.
    func held(_ row: PendingReservation, for reason: String) -> Reserved
    /// What a row came to that the round stopped at, or before.
    func stopped(_ row: PendingReservation, by stop: SendingStop) -> Reserved
    /// What `list`, the device's as read after a round that did not see the row, says the row came to; nil where
    /// it holds nothing of it.
    func listed(_ row: PendingReservation, in list: [Reservation]) -> Reserved?
    /// What a row came to that no round ran for: it waits as it was, and why it was not sent.
    func notSent(_ row: PendingReservation) -> Reserved
    /// What a row came to that is in the queue still after a round that saw nothing of it.
    func notSeen(_ row: PendingReservation) -> Reserved
}

extension OneRowDriver {
    /// What a round for one row, and the list read after it, hand back: nil for a round that never ran, and
    /// for a list that was not read.
    typealias OneSent = (round: PendingQueue.Outcome?, list: [Reservation]?)

    /// Whether the device's list is to be read after `round`, which was for the row `id` alone: when it did not
    /// leave the row waiting or drop it as over, nothing stopped it, and the device can still be asked. So after a
    /// row that was made or found there, for the caller to have the list with the reservation in it; and after a
    /// round that had the row in none of its lists, where the list is all that says what became of it
    /// (`reserved`). After anything else nothing is read: silence at a create is followed by no request at all, and
    /// a read that goes through clears the line of what went wrong, which a reservation that was not made is not
    /// to do.
    func readsTheList(after round: PendingQueue.Outcome, for id: String, on link: DeviceLink) -> Bool {
        let waitsOrIsOver = round.refused + round.held + round.deferred + round.expired
        return round.stopped == nil && !waitsOrIsOver.contains { $0.id == id } && canBeAsked(on: link)
    }

    /// What one row sent because the reader asked for that reservation came to, which is how reserving a
    /// programme and sending a row again both end. `row` is the row as it waits now: for one sent again, with its
    /// reason gone where that was taken off.
    ///
    /// The round is read by `reserved`, but for an empty one. A round for one row that has it in none of its
    /// lists, with nothing stopped, is an empty one, and that is all a round shows whose own read of the queue
    /// failed. So the queue is read once more before the list is taken for the answer: a row that waits still is
    /// answered as one that waits (`notSeen`), and not by a list that does not have what was never sent.
    func came(_ row: PendingReservation, _ sent: OneSent, from store: GuideStore,
              now: Date = Date()) async -> Reserved {
        if let round = sent.round, round == PendingQueue.Outcome(slot: round.slot),
           let waits = (try? await store.pendingReservations())?.first(where: { $0.id == row.id }) {
            return notSeen(waits)
        }
        return reserved(row, by: sent.round, listing: sent.list, now: now)
    }

    /// What a round for one row came to, a round that never ran included. The first of these that fits:
    ///
    /// - No round ran: not sent, and kept (`notSent`).
    /// - The round made the row: made, with what the device said that did beyond the row itself. One row was
    ///   sent, so every remark of the round is this one's.
    /// - The round found it on the device: made, and said to have been there already.
    /// - Refused now, or held with a reason written before: kept with that reason on it (`held`).
    /// - Dropped because it had lapsed: neither made nor kept.
    /// - Passed over: kept with no reason, to go by itself (`passedOver`).
    /// - The round stopped at it, or before: kept, and what stopped the round says in which sentence
    ///   (`stopped`).
    ///
    /// A row in none of the round's lists, with nothing stopped, was not in the queue when the round came to
    /// it: another sending took it first, the reader deleted it, or the queue could not be read. Its absence
    /// is not read as made. The answer is taken from the device's list as read after the round (`list`) and from
    /// nothing else (`listed`); with nothing of the row there, or no list read, nothing is known to have been made.
    /// Where the queue could not be read the row waits still: `came` looks for it there, and answers for it,
    /// before this is asked.
    func reserved(_ row: PendingReservation, by round: PendingQueue.Outcome?, listing list: [Reservation]?,
                  now: Date = Date()) -> Reserved {
        guard let round else { return notSent(row) }
        func has(_ rows: [PendingReservation]) -> Bool { rows.contains { $0.id == row.id } }
        if has(round.sent) {
            return .made(saying: round.remarks.isEmpty ? nil : round.remarks.joined(separator: "。"))
        }
        if has(round.alreadyThere) { return .made(saying: saysFoundThere(row)) }
        if let kept = (round.refused + round.held).first(where: { $0.id == row.id }), let reason = kept.problem {
            return held(kept, for: reason)
        }
        if has(round.expired) { return .notDone(saysLapsed(row)) }
        if has(round.deferred) { return .waiting(row, saying: Self.passedOver) }
        if let stop = round.stopped { return stopped(row, by: stop) }
        if let list, let came = listed(row, in: list) { return came }
        return .notDone(row.lapses < now ? saysLapsed(row) : Self.couldNotBeConfirmed)
    }

    /// What a row sent again is answered as where it is kept with a sentence a reservation just asked for is
    /// kept with: in that sentence's own for a row sent again (`keptStill`). Any other answer is as it came.
    static func sentAgain(_ came: Reserved?) -> Reserved? {
        guard case .waiting(let row, let said)? = came, let still = keptStill[said] else { return came }
        return .waiting(row, saying: still)
    }
}
