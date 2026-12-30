import Foundation

// MARK: - sending what waits

/// What a round of sending to a television stands on, carried from one waiting reservation to the next.
public struct TVRound: Sendable {
    /// The television's list as last read: before anything was sent, and again after each create it answered.
    var listed: [TVScheduleRow]
    /// Whether the television is sent a reservation by its times alone, as an older one is: by the version that list
    /// was read in, and so set wherever the list is (`ScalarClient.schedulesAndHow`).
    var byTimes: Bool
    /// The stations read in this round, by broadcasting type: a kind of broadcast is read the first time a
    /// reservation on it is to be sent, and not again. A kind the television lists nothing of is here with
    /// no stations.
    var stations: [Int: [TVStation]] = [:]
    /// The kinds whose stations could not be read in this round. They are not asked for again in it.
    var unread: Set<Int> = []
    /// How many reservations running were answered with nothing that says anything about them.
    var saidNothing = 0
    /// Whether the disk the television records to was away as the round opened: it opens so only to send
    /// viewing reservations, which need none, and keeps every recording back (`ScalarClient.send`).
    var diskAway = false
}

extension ScalarClient: QueueTarget {
    /// What waits for the television is what a television's client is sent.
    public static let slot = DeviceSlot.tv

    /// How many reservations running may be answered with nothing that says anything about them before the
    /// round stops: at the second, what is wrong is taken to be the television's and not theirs.
    static let rowsThatSayNothing = 2

    /// The codes that, answered to the list of stations, say a state the television is in and nothing of
    /// the kinds of broadcast it has: 40005, which this client reads as "has to be on" in every method
    /// (`ScalarError.failure`) and which a television in standby answered other methods with; and 7, its
    /// "illegal state", which that list has not been seen answered with. Not what 7 says of a create
    /// (`TVDriver.refusals`): a code means that in that method alone.
    static let statesOfTheTelevision: Set = [7, 40005]

    /// What a television answered a reminder's create with where it held that reminder already: the same
    /// station, start and programme sent a second time. Read so of a viewing reservation's create alone
    /// (`send`): what the code means elsewhere has not been seen.
    static let reminderThere = 41230

    /// What a television answered a reminder's create with where it has no viewing reservations: its
    /// "unsupported operation", which a set of 2026 was reported to give in every version of the method. Read
    /// so of a viewing reservation's create alone (`send`), which asked again would be answered the same: what
    /// the code says of a recording's create has not been seen.
    static let viewingNotTaken = 15

    /// The disk, then the list. A disk that is not there stops the round before anything else is asked, and
    /// nothing is written on any reservation for it: they go by themselves once it is back. But not where a
    /// viewing reservation waits among the rows, which needs no disk: the round opens then, and keeps the
    /// recordings back as it comes to them (`send`), so that the disk is a requirement of a row and not of the
    /// round. Silence stops the round, and so does a cookie the television does not take. An answer that
    /// cannot be read stops it too, as one that says nothing: without the disk known and the list read,
    /// nothing is to be sent.
    ///
    /// The rows the list holds already are handed back, the ones with a reason on them as well: each
    /// reservation the television has a row of the reservation's own kind for, by its channel and its
    /// programme (`holding`) -- a recording for a recording, a reminder for a viewing reservation. But not a
    /// reservation that asks for a repeat where the recording held is of the programme once, or repeats on
    /// some of that repeat's days and not all (`fallsShort`): what the television holds is less than was asked,
    /// and the row stays in the queue for `send` to hold with the reason for that. With the disk away, a
    /// recording is not looked for: it is kept back, as it would be with the round not opened. Nor is one made by its
    /// times ever found: two can stand side by side, so a row of its times is not known to be its own, and `send`
    /// asks the reader.
    public func openRound(for waiting: [PendingReservation]) async -> RoundOpened<TVRound> {
        do {
            // A television that does not say its disk is sent to as one whose disk is there.
            let diskAway = try await storage().map { !$0.mounted } ?? false
            guard !diskAway || waiting.contains(where: { $0.kind == .viewing }) else {
                return .stopped(.cannotRecord(reason: TVDriver.diskNotFound))
            }
            let (listed, byTimes) = try await schedulesAndHow()
            let there = waiting.filter { row in
                guard !diskAway || row.kind == .viewing else { return false }
                return listed.holding(row).map { !$0.fallsShort(of: row.request) } == true
            }
            return .open(TVRound(listed: listed, byTimes: byTimes, diskAway: diskAway),
                         alreadyThere: Set(there.map(\.id)))
        } catch {
            return .stopped(Self.stop(for: error, afterSending: false) ?? .saysNothing)
        }
    }

    /// One waiting reservation, in this order, each request once:
    ///
    ///  0. A recording in a round opened with the disk away is kept back, with nothing asked and nothing
    ///     written on it (`RowSent.keptBack`), and the round goes on to the viewing reservations it opened for.
    ///  1. What a television is not sent is held with its reason, and nothing is asked: a viewing reservation
    ///     with no programme id, and a repeat that is not sent for the start -- for a viewing reservation,
    ///     any repeat, and for a recording made by its times, the one by the programme's name. So is a
    ///     viewing reservation for an older television, which is sent a reservation by its times
    ///     (`TVDriver.viewingNotYet`). So is a repeat whose programme the round's list has a recording of
    ///     that falls short of it, once or on fewer days (`TVDriver.shortfall`): its create would be answered
    ///     as held already, and what is held is less than it asks for.
    ///  2. The station, from the list of the reservation's kind of broadcast (`stations(for:in:)`): read
    ///     once in a round, and only for a kind that has a reservation to send. A station that is not in a
    ///     list that was read holds the row. A list that could not be read passes the row over, and is not
    ///     asked for again in the round.
    ///  3. The question for the reader (`TVDriver.question`). Of a recording made by its times, which
    ///     recordings the round's list has that overlap it on its station (`overlapping`). And of every
    ///     recording, that one asked about for the first included, what it would stop from recording.
    ///     The television is asked every time, with the reader's consent as well: the consent was given to
    ///     the reservations a sentence named, and the list may have changed since. Rows named hold the
    ///     reservation with the reason that names them, whatever their type, and nothing is sent --
    ///     unless the reader consented and the reason on the row is the very reason this answer makes, what
    ///     overlaps it included: the two are one reason. An answer that cannot be read is never taken
    ///     for nothing named. Not asked for a viewing reservation, which records nothing: what a television
    ///     would name for one has not been seen, and a sentence of recordings it would stop is no question to
    ///     put about watching.
    ///  4. The create, then the list. By its times, in 1.0, for a recording with no programme id and for
    ///     every one where the television lists in 1.0; by its programme, in 1.1, otherwise. Of one with no
    ///     programme id, listed is a row of its station, start and length that the list before the create did
    ///     not have (`made(by:since:)`), or, answered as held already, any row of them (`standing(at:)`).
    ///     Listed: made, with what the list shows it did beyond its own row (`TVDriver.remark`). Answered and
    ///     not listed: held, since an answer alone takes nothing out of the queue. Answered as held already
    ///     (41222, and for a viewing reservation 41230, which a television answered the same reminder sent
    ///     twice with) and listed: already there, unless what is listed falls short of the repeat the
    ///     reservation asks for, which holds it as in 1; not listed: held. A code that turns the reservation
    ///     down (`TVDriver.refusals`): held with its reason. Silence at the create stops the round, and
    ///     nothing is sent after it, the list included: the reservation may have been made, and the next
    ///     round's list says.
    ///  5. An answer to the question or to the create that says nothing about the reservation -- a code not
    ///     known here, one that cannot be read -- passes the row over with nothing written on it, and a
    ///     second such row running stops the round. So does such an answer to the list after a create
    ///     answered as held already: nothing was made, and the list the round holds still stands.
    ///  6. Such an answer to the list after a create answered as taken ends the round there, whatever the
    ///     count: the round no longer has the list it stands on. The row is left unsaid, as after silence
    ///     at that read, with nothing written on it: by the television's answer it was made, so it is not
    ///     told as one that could not be sent, and the next round's list says.
    ///  7. The count of the rows that say nothing is started again by a reservation the television answered
    ///     about, at the question, the create or the list after it: one held for what it would stop,
    ///     turned down by a code, held for not being listed, held for what is listed falling short of
    ///     its repeat after a create answered as held already, made, or found there. A reservation that
    ///     nothing was asked about neither counts nor starts the count again: one held in 1, one whose
    ///     station is not in the list, and one passed over for a list of stations that could not be read.
    ///     A row held without a question says nothing of whether the television answers one.
    ///
    /// At any step, silence stops the round, and so does a cookie the television does not take. Silence
    /// after the create was answered as taken is told as silence at the create is: the reservation is on the
    /// television as far as its answer goes, and has not been seen in its list.
    ///
    /// Left as it is: a reservation whose create met silence, or whose list could not be read, is found by
    /// the next round's opening and told as there already, and what making it did beyond its own row
    /// (`TVDriver.remark`) is then never said. But one made by its times, which no opening finds, meets the
    /// question in 3 in that round, the one listed being perhaps its own: sent unasked, it would be made twice.
    public func send(_ waiting: PendingReservation, consented: Bool,
                     in round: TVRound) async -> (sent: RowSent, round: TVRound) {
        var round = round
        let request = waiting.request
        let viewing = waiting.kind == .viewing
        if round.diskAway, !viewing { return (.keptBack(.cannotRecord(reason: TVDriver.diskNotFound)), round) }
        let byItsTimes = request.eventID == nil
        guard !byItsTimes || !viewing else { return (.refused(reason: TVDriver.needsAProgramme), round) }
        guard let repeatType = TVReservationBody.repeatType(for: request.repeatCode, start: request.start),
              !viewing || repeatType == "1", !byItsTimes || repeatType != "title" else {
            return (.refused(reason: request.saysRepeatNotTaken), round)
        }
        if viewing, round.byTimes { return (.refused(reason: TVDriver.viewingNotYet), round) }
        // Found by the round's list as it stands now, which a create earlier in the round may have read
        // again: the opening left such a row in the queue, and so does this.
        if let reason = round.listed.holding(waiting).flatMap({ TVDriver.shortfall(of: $0, for: request) }) {
            return (.refused(reason: reason), round)
        }

        let stations: [TVStation]
        switch await self.stations(for: request.broadcastingType, in: round) {
        case .read(let read):
            stations = read
            round.stations[request.broadcastingType] = read
        case .unread:
            round.unread.insert(request.broadcastingType)
            return (.passedOver, round)
        case .stopped(let stop):
            return (.stopped(stop, passedOver: false), round)
        }
        // The body is nil for a station that is not the reservation's own channel, and for nothing else by
        // now: so with no body there is no station of its own to send it on. Nothing was asked about the
        // reservation itself, whether the list was read for it or for one before it.
        guard let station = stations.first(where: { $0.serviceID == request.serviceID }),
              let body = TVReservationBody(request, on: station, kind: waiting.kind) else {
            return (.refused(reason: TVDriver.rowStationNotListed), round)
        }

        let named: [TVScheduleRow]
        do {
            named = viewing ? [] : try await wouldPushOut(body)
        } catch {
            return Self.unanswered(error, afterSending: false, round)
        }
        // The list has what was made earlier in the round: it is read again after every create that was answered,
        // and the round goes no further after one that was answered as taken and whose list could not be read, or
        // that met silence.
        if let asks = TVDriver.question(overlapping: round.listed.overlapping(request), naming: named) {
            guard consented, waiting.problem == asks.reason else {
                return Self.settled(.refused(reason: asks.reason, holding: asks.hold), round)
            }
        }

        var saidThere = false
        do {
            // An older television, which lists its reservations in 1.0, is sent one by its times, in 1.0; and so is
            // any television one with no programme to follow.
            if round.byTimes || byItsTimes {
                try await addSchedule(byTime: body)
            } else {
                try await addSchedule(body)
            }
        } catch let error as ScalarError where error.failure == .alreadyThere {
            saidThere = true
        } catch ScalarError.rpc(_, _, Self.reminderThere, _) where viewing {
            saidThere = true
        } catch ScalarError.rpc(_, _, Self.viewingNotTaken, _) where viewing {
            return Self.settled(.refused(reason: TVDriver.viewingNotTaken), round)
        } catch {
            if let reason = Self.refusal(of: request, in: error) {
                return Self.settled(.refused(reason: reason), round)
            }
            return Self.unanswered(error, afterSending: true, round)
        }

        let before = round.listed
        do {
            (round.listed, round.byTimes) = try await schedulesAndHow()
        } catch {
            // The create was taken and the list cannot be read: the round has no list to stand on any
            // more. What the next reservation did beyond its own row would be worked out from a list from
            // before this create, and said of the wrong one. The row is left unsaid, as silence at this
            // read leaves it: a row passed over is told as one that could not be sent, and this one was
            // taken. After a create answered as held already nothing was made, and the list the round
            // holds still stands.
            if !saidThere, Self.stop(for: error, afterSending: true) == nil {
                return (.stopped(.saysNothing, passedOver: false), round)
            }
            return Self.unanswered(error, afterSending: !saidThere, round)
        }
        let found = !byItsTimes ? round.listed.holding(waiting)
            : saidThere ? round.listed.standing(at: request) : round.listed.made(by: request, since: before)
        guard let made = found else {
            let reason = !saidThere ? TVDriver.acceptedNotListed
                : viewing ? TVDriver.viewingSaidThereNotListed : request.saysSaidThereNotListed
            return Self.settled(.refused(reason: reason), round)
        }
        guard !saidThere else {
            if byItsTimes { return Self.settled(.alreadyThere, round) }
            // Held already, whatever the repeat that was asked: so what is held may be less than that.
            let short = TVDriver.shortfall(of: made, for: request)
            return Self.settled(short.map { .refused(reason: $0) } ?? .alreadyThere, round)
        }
        let remark = TVDriver.remark(on: request.title, made: made, before: before, after: round.listed, named: named)
        return Self.settled(.made(saying: remark), round)
    }

    /// What reading the stations of one kind of broadcast came to, for a round.
    private enum StationsRead {
        case read([TVStation])
        /// The list could not be read, and nothing says why that is the reservation's.
        case unread
        case stopped(SendingStop)
    }

    /// The stations of one kind of broadcast, for a round: what the round has read already, and otherwise
    /// the television's list, asked for once. Nothing is asked for a kind that could not be read in this
    /// round.
    ///
    /// The first page is asked for here, so that an error on it can be told from one further on. Answered
    /// with the method's own error, the television is taken to list no such kind of broadcast, as one with
    /// no tuner for it might, and the kind has no stations: its reservations are held as any whose station
    /// is missing, where the reader sees them, and do not wait unsaid for a list that will never come.
    ///
    /// But for an error that says a state the television is in (`statesOfTheTelevision`): that is no word
    /// on what it receives, and held for it, every reservation of the kind would stop going by itself for
    /// something that passes. It leaves the kind unread, as any other failure does, on that page or a later
    /// one: a list cut short would say of every station after the cut that the television does not have it.
    ///
    /// Both readings are taken, not seen. The list was read from a television in standby by this client, in
    /// the round, about a minute after it was switched off: it answered with its stations. No television
    /// has been seen to answer the list with 40005 or with 7, and none was asked for a kind it lacks.
    private func stations(for broadcastingType: Int, in round: TVRound) async -> StationsRead {
        if let read = round.stations[broadcastingType] { return .read(read) }
        if round.unread.contains(broadcastingType) { return .unread }
        do {
            let first: (stations: [TVStation], rows: Int)
            do {
                first = try await stationPage(of: broadcastingType, from: 0)
            } catch ScalarError.rpc(_, _, let code, _) where !Self.statesOfTheTelevision.contains(code) {
                return .read([])
            }
            return .read(try await stations(of: broadcastingType, after: first))
        } catch {
            return Self.stop(for: error, afterSending: false).map { .stopped($0) } ?? .unread
        }
    }

    /// The stop a failure is, when it is one that ends a round whatever was being asked: nothing answered,
    /// the television wants the app registered again, or the client was retired and sent nothing (`letGo`).
    /// Nil for a failure that says nothing of the kind.
    private static func stop(for error: any Error, afterSending: Bool) -> SendingStop? {
        if error is DeviceLetGo { return .letGo }
        return switch (error as? any DeviceError)?.failure {
        case .silent?: .silent(afterSending: afterSending)
        case .needsPairing?: .needsPairing
        default: nil
        }
    }

    /// What a create's failure turns the reservation down with, when its code is one that does
    /// (`TVDriver.refusals`).
    private static func refusal(of request: ReservationRequest, in error: any Error) -> String? {
        guard case .rpc(_, _, let code, _)? = error as? ScalarError else { return nil }
        return request.saysRefused(with: code)
    }

    /// A reservation the television answered about, at the question, the create or the list after it -- made,
    /// found there, or held with a reason that answer gave -- which starts the count of the rows that say
    /// nothing again: the television has said something that reads. Not for a reservation held with nothing
    /// asked about it, which shows nothing of the television either way.
    private static func settled(_ sent: RowSent, _ round: TVRound) -> (sent: RowSent, round: TVRound) {
        var round = round
        round.saidNothing = 0
        return (sent, round)
    }

    /// What a request about one reservation that failed leaves of it: the round stopped for silence or for
    /// the cookie, and otherwise the row passed over with nothing written on it, as one more that says
    /// nothing -- which stops the round at the second running.
    private static func unanswered(_ error: any Error, afterSending: Bool,
                                   _ round: TVRound) -> (sent: RowSent, round: TVRound) {
        if let stop = stop(for: error, afterSending: afterSending) {
            return (.stopped(stop, passedOver: false), round)
        }
        var round = round
        round.saidNothing += 1
        guard round.saidNothing >= rowsThatSayNothing else { return (.passedOver, round) }
        return (.stopped(.saysNothing, passedOver: true), round)
    }
}
