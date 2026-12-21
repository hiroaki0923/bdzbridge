import Foundation

// MARK: - sending what waits

/// What a round of sending to a television stands on, carried from one waiting reservation to the next.
public struct TVRound: Sendable {
    /// The television's list as last read: before anything was sent, and again after each create it answered.
    var listed: [TVScheduleRow]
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

/// What sending a waiting reservation to a television is said as: the reasons written on a row that is held,
/// the one sentence for a round that could not start, and what making a reservation did beyond its own row.
/// The reasons are kept in the phone's database, and the one for a clash is held against the one made the
/// next time the television is asked (`send`): so nothing in them follows the phone's settings.
extension ScalarClient {
    /// Written on a reservation whose station is not in the television's list of its kind of broadcast. Not
    /// that the television cannot receive it: all that is known is that its list has no such station.
    static let stationNotListed = "テレビのチャンネル一覧にこの局が見つかりませんでした。"
    /// What the reason for a reservation that would stop others from recording begins with, whichever they
    /// are: a row held for that is known by it, so it is not to change. A reminder to watch named under it
    /// would read as a reservation that "is not recorded", which a reminder never is: what it would lose is
    /// the viewing. No television has named one.
    static let wouldStop = "この予約を入れると、次の予約は録画されません"
    /// What that reason ends with: how the reader says to make the reservation all the same.
    static let sendAgainToMakeIt = "「もう一度送る」を選ぶと、それでも予約します。"
    /// Written on a reservation whose create the television answered as taken and whose list does not have
    /// it. An answer alone takes nothing out of the queue.
    static let acceptedNotListed = "テレビは受け付けたと答えましたが、予約一覧にありません。"
    /// Written on a reservation whose create was answered as one the television holds already (41222), when
    /// its list has no recording of the programme.
    static let saidThereNotListed = "テレビはこの番組を予約済みと答えましたが、録画予約の一覧に見つかりませんでした。"
    /// The same of a viewing reservation, whose create was answered as one the television holds already
    /// (41230), when its list has no reminder of the programme.
    static let viewingSaidThereNotListed = "テレビはこの番組を視聴予約済みと答えましたが、予約一覧に見つかりませんでした。"
    /// Written on a reservation with no programme id: one made by its times goes by another version of the
    /// method, which is sent only to a television that lists its reservations in 1.0.
    static let needsAProgramme = "時刻を指定した予約は、テレビにはまだ送れません。"
    /// Written on a viewing reservation for an older television, which lists its reservations in 1.0 and is
    /// sent one by its times: a reminder has not been sent to one so, and one by its programme goes by a
    /// version it does not have.
    static let viewingNotYet = "このテレビには、視聴予約はまだ送れません。"
    /// Written on a reservation whose repeat a television is not sent for its programme
    /// (`TVReservationBody.repeatType`).
    static let repeatNotTaken = "この番組には、選んだ毎回録画の設定でテレビに予約できません。"
    /// Written on a reservation that asks for a repeat, when the television holds a recording of its
    /// programme once (`TVScheduleRow.fallsShort`). It is not taken for there already: the programmes after
    /// this one would go unreserved with nothing said. Nor can it be made beside the one held, which a
    /// television answers as held already whatever the repeat. So the reader is told what would get the
    /// repeat made: the repeat of the reservation the television holds changed, which keeps the programme
    /// reserved throughout, as a delete before the row is sent again would not (`TVDriver.update`). Sent
    /// again then, the row is found there and not made a second time.
    static let reservedOnceOnly = "テレビにはこの番組の 1 回だけの予約がすでにあります。"
        + "毎回録画にするには、テレビの予約の毎回録画を変更してから「もう一度送る」を選んでください。"
    /// Written on a reservation that asks for a repeat, when the television holds a repeat of its programme
    /// that takes in some of that repeat's days and not all of them (`TVScheduleRow.fallsShort`): a weekly
    /// one, say, where every day was asked for. It is held as against a programme reserved once, and for
    /// the same reasons: taken for there already, the other days would go unreserved with nothing said.
    /// The sentence is its own, since what the television holds is no reservation for once.
    static let reservedOnFewerDays = "テレビにあるこの番組の予約は、選んだ毎回録画より録画する日が少ない設定です。"
        + "選んだ設定にするには、テレビの予約の毎回録画を変更してから「もう一度送る」を選んでください。"
    /// The codes a television answers a create with that turn the reservation itself down, each with what is
    /// written on the row: asked again, it would be answered the same. Of `addSchedule` alone: the same code
    /// means other things in other methods.
    ///
    /// 7 was seen for a create on a station the household is not subscribed to, two of them, and for a weekly
    /// repeat of another weekday than the programme's, which is not sent from here. Nothing was made by
    /// either.
    static let refusals = [
        7: "テレビがこの予約を受け付けませんでした (7)。契約していない局の番組などは予約できません。",
    ]
    /// What a television answered a reminder's create with where it held that reminder already: the same
    /// station, start and programme sent a second time. Read so of a viewing reservation's create alone (`send`):
    /// what the code means elsewhere has not been seen.
    static let reminderThere = 41230
    /// Why a round did not start, or kept its recordings back: the disk the television records to is not there.
    /// Said of the television and of no reservation, and nothing is written on any. Of recordings alone: a
    /// viewing reservation needs no disk, and is sent all the same.
    static let diskNotFound = "録画用の USB HDD が見つからないため、テレビへの録画予約は送っていません"

    /// The reason written on a reservation that asks for more than `held`, the recording the television
    /// holds for it, or nil when that does not fall short of it (`TVScheduleRow.fallsShort`). Which of the
    /// two reasons goes by what is held: the programme once, or a repeat on fewer days. The one rule for a
    /// row the round's list has before anything is asked and for one found after a create answered as held
    /// already, so that the same row held is said the same at either.
    static func shortfall(of held: TVScheduleRow, for request: ReservationRequest) -> String? {
        guard held.fallsShort(of: request) else { return nil }
        return held.recordsOnce ? reservedOnceOnly : reservedOnFewerDays
    }

    /// The reason written on a reservation that would stop `named` from recording: the sentence that never
    /// changes, the rows the television named, each by its name (`name(of:)`) and in the order it named
    /// them, and how to make the reservation all the same.
    ///
    /// It says which reservations by more than their titles, since it is also what the reader consents to:
    /// it is made of the rows named and of nothing else, so the same sentence a second time is the same
    /// reservations named, and a consent given to one sentence is not taken for a consent to another.
    static func wouldStop(naming named: [TVScheduleRow]) -> String {
        "\(wouldStop): \(named.map(name(of:)).joined(separator: "、"))。\(sendAgainToMakeIt)"
    }

    /// Whether `reason`, written on a waiting reservation, is the one for what it would stop from recording
    /// (`wouldStop(naming:)`): the only reason that is also a consent once the reader sends the row again.
    static func holdsForWhatItWouldStop(_ reason: String) -> Bool { reason.hasPrefix(wouldStop + ": ") }

    /// How a row of the television's list is said in a sentence: its title as the television has it, and in
    /// brackets its station and the day and the time it starts. The start tells one reservation of a
    /// programme from the next day's, and the station tells it from the same title at the same minute on
    /// another station, as a simulcast is: the sentence is what a consent is held against, and what tells
    /// the reader which reservation is meant.
    ///
    /// The station is what the row's uri calls it (`TVScheduleRow.stationName`) and not its `channelName`:
    /// a row the question names has no `channelName`, and one rule serves both. A row with no station in
    /// its uri is said by its start alone, one whose start cannot be read by its station alone, and one
    /// with neither by its title. A reminder to watch says that it is one, in the television's own word
    /// for it: it is no recording, and the app lists none.
    static func name(of row: TVScheduleRow) -> String {
        let station = TVScheduleRow.stationName(of: row.uri)
        let start = RecorderTime.parse(row.startDateTime).map { said($0) }
        let which = [station, start].compactMap { $0 }.joined(separator: " ")
        return (row.type == "reminder" ? "視聴予約" : "") + "「\(row.title ?? "")」" + (which.isEmpty ? "" : "（\(which)）")
    }

    /// A start as a sentence says it: the month, the day and the time of day in Japan, to the nearest minute
    /// -- a television writes a reminder's start a second before its programme's. Written out here and not by
    /// a formatter, so that nothing of the phone's calendar or clock style gets into a sentence that is kept
    /// and compared.
    static func said(_ start: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = RecorderTime.timeZone
        let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: start.addingTimeInterval(30))
        return String(format: "%d/%d %02d:%02d", parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0,
                      parts.minute ?? 0)
    }

    /// Said of a reservation that was made and that the television's list marks as sharing its time with
    /// others. What the mark costs it is the television's to decide: a recording marked `fullyOverlapped`
    /// was seen to be the one that loses, and no other mark has been seen on a recording.
    static func madeAndMarked(_ title: String) -> String {
        "「\(title)」はほかの予約と重なっていて、録画されないことがあります"
    }

    /// The same of a viewing reservation that was made so: it records nothing, so only that it shares its time
    /// is said. What a television does at the time of a viewing reservation that overlaps a recording has not
    /// been seen.
    static func madeAndMarked(viewing title: String) -> String {
        "視聴予約「\(title)」はほかの予約と重なっています"
    }

    /// Said when making a reservation left others marked that were not marked before, and that the television
    /// had not named when it was asked: one sentence for rows of one kind, as `remark` hands them. Of
    /// recordings it says what the mark may cost, as `madeAndMarked` says of the row made: a recording
    /// marked `fullyOverlapped` was seen to be the one that loses. Of the others, reminders to watch, it
    /// says only that they share their time: a reminder records nothing, so no recording is lost with it.
    /// Handed both kinds it says only that much of them all, so that what is said of rows left marked
    /// never says of a viewing reservation that it may not be recorded.
    static func leftMarked(_ title: String, _ rows: [TVScheduleRow]) -> String {
        let cost = rows.allSatisfy { $0.type == "recording" } ? "重なり、録画されないことがあります" : "重なりました"
        return "「\(title)」を予約したため、\(rows.map(name(of:)).joined(separator: "、"))がほかの予約と\(cost)"
    }

    /// What making the reservation titled `title` did beyond its own row, as a sentence for the reader, or
    /// nil when it did nothing more: read from the list as it was before the create (`before`) and as it is
    /// after (`after`), where `made` is the row that was made.
    ///
    /// Two things are said. That the row made is itself marked as overlapping: it was made, and may not
    /// record. And each row that was not marked before and is now, by its name -- but for the rows in
    /// `named`, which the television named when it was asked and the reader consented to. A television was
    /// seen to mark a reminder to watch so, without having named it. A row that was marked already, and one
    /// that was not in the list before, are not this create's doing.
    ///
    /// The rows left marked are said in two sentences, the recordings in one and the others in another
    /// (`leftMarked`): what the mark may cost a recording is not what it costs a reminder to watch.
    static func remark(on title: String, made: TVScheduleRow, before: [TVScheduleRow], after: [TVScheduleRow],
                       named: [TVScheduleRow]) -> String? {
        let unmarked = Set(before.filter { !$0.overlaps }.map(\.id))
        let consentedTo = Set(named.map(\.id))
        let marked = after.filter { $0.overlaps && unmarked.contains($0.id) && !consentedTo.contains($0.id) }
        var sentences: [String] = []
        if made.overlaps {
            sentences.append(made.type == "reminder" ? madeAndMarked(viewing: title) : madeAndMarked(title))
        }
        let recordings = marked.filter { $0.type == "recording" }, others = marked.filter { $0.type != "recording" }
        for rows in [recordings, others] where !rows.isEmpty { sentences.append(leftMarked(title, rows)) }
        return sentences.isEmpty ? nil : sentences.joined(separator: "。")
    }

    /// Said when changing the repeat of the reservation titled `title` left other recordings marked that
    /// were not marked before, as `leftMarked` says it of a create: by their names, and with what the mark may
    /// cost them. A repeat added by a change was seen to leave a recording on a later day marked
    /// `fullyOverlapped`, the one that loses.
    static func leftMarked(changing title: String, _ rows: [TVScheduleRow]) -> String {
        "「\(title)」の毎回録画を変更したため、\(rows.map(name(of:)).joined(separator: "、"))がほかの予約と"
            + "重なり、録画されないことがあります"
    }

    /// What changing the repeat of the reservation titled `title` did to the marks in the list, as a sentence
    /// for the reader, or nil when it did nothing: read from the list before the change (`before`) and the list
    /// after it (`after`), where `row` is the row that was changed.
    ///
    /// That the row itself is marked as overlapping is said in the create's own sentence, where the list
    /// after marks it and the one before did not. Then each other recording that the list after marks and
    /// the one before listed unmarked, by its name. A mark that was there before is not this change's doing,
    /// and a row new to the list is not either. Not the create's `remark`: a changed row keeps its id, so
    /// that would say it twice -- as the row made, and as one left marked -- and would say a mark it had
    /// before. Reminders to watch are left out: a reminder loses no recording, and the list a change reads
    /// has none.
    static func remark(changing title: String, row: TVScheduleRow, before: [TVScheduleRow],
                       after: [TVScheduleRow]) -> String? {
        let unmarked = Set(before.filter { !$0.overlaps }.map(\.id))
        let marked = after.filter { $0.type == "recording" && $0.overlaps && unmarked.contains($0.id) }
        var sentences: [String] = []
        if marked.contains(where: { $0.id == row.id }) { sentences.append(madeAndMarked(title)) }
        let others = marked.filter { $0.id != row.id }
        if !others.isEmpty { sentences.append(leftMarked(changing: title, others)) }
        return sentences.isEmpty ? nil : sentences.joined(separator: "。")
    }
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
    /// (`refusals`): a code means that in that method alone.
    static let statesOfTheTelevision: Set = [7, 40005]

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
    /// recording is not looked for: it is kept back, as it would be with the round not opened.
    public func openRound(for waiting: [PendingReservation]) async -> RoundOpened<TVRound> {
        do {
            // A television that does not say its disk is sent to as one whose disk is there.
            let diskAway = try await storage().map { !$0.mounted } ?? false
            guard !diskAway || waiting.contains(where: { $0.kind == .viewing }) else {
                return .stopped(.cannotRecord(reason: Self.diskNotFound))
            }
            let listed = try await schedules()
            let there = waiting.filter { row in
                guard !diskAway || row.kind == .viewing else { return false }
                return listed.holding(row).map { !$0.fallsShort(of: row.request) } == true
            }
            return .open(TVRound(listed: listed, diskAway: diskAway), alreadyThere: Set(there.map(\.id)))
        } catch {
            return .stopped(Self.stop(for: error, afterSending: false) ?? .saysNothing)
        }
    }

    /// One waiting reservation, in this order, each request once:
    ///
    ///  0. A recording in a round opened with the disk away is kept back, with nothing asked and nothing
    ///     written on it (`RowSent.keptBack`), and the round goes on to the viewing reservations it opened for.
    ///  1. What a television is not sent is held with its reason, and nothing is asked: a reservation with
    ///     no programme id, and a repeat that is not sent for its programme -- for a viewing reservation, any
    ///     repeat. So is a viewing reservation for an older television, which is sent a reservation by its
    ///     times (`viewingNotYet`). So is a repeat whose programme the round's list has a recording of that
    ///     falls short of it, once or on fewer days (`shortfall`): its create would be answered as held
    ///     already, and what is held is less than it asks for.
    ///  2. The station, from the list of the reservation's kind of broadcast (`stations(for:in:)`): read
    ///     once in a round, and only for a kind that has a reservation to send. A station that is not in a
    ///     list that was read holds the row. A list that could not be read passes the row over, and is not
    ///     asked for again in the round.
    ///  3. What it would stop from recording. The television is asked every time, with the reader's consent
    ///     as well: the consent was given to the reservations a sentence named, and the list may have
    ///     changed since. Rows named hold the reservation with the reason that names them, whatever their
    ///     type, and nothing is sent -- unless the reader consented and the reason on the row is the very
    ///     reason this answer makes. An answer that cannot be read is never taken for nothing named. Not
    ///     asked for a viewing reservation, which records nothing: what a television would name for one has
    ///     not been seen, and a sentence of recordings it would stop is no question to put about watching.
    ///  4. The create, then the list. Listed: made, with what the list shows it did beyond its own row
    ///     (`remark`). Answered and not listed: held, since an answer alone takes nothing out of the queue.
    ///     Answered as held already (41222, and for a viewing reservation 41230, which a television answered
    ///     the same reminder sent twice with) and listed: already there, unless what is listed falls short
    ///     of the repeat the reservation asks for, which holds it as in 1; not listed: held.
    ///     A code that turns the reservation down (`refusals`): held with its reason. Silence at the create
    ///     stops the round, and nothing is sent after it, the list included: the reservation may have been
    ///     made, and the next round's list says.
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
    /// (`remark`) is then never said.
    public func send(_ waiting: PendingReservation, consented: Bool,
                     in round: TVRound) async -> (sent: RowSent, round: TVRound) {
        var round = round
        let request = waiting.request
        let viewing = waiting.kind == .viewing
        if round.diskAway, !viewing { return (.keptBack(.cannotRecord(reason: Self.diskNotFound)), round) }
        guard request.eventID != nil else { return (.refused(reason: Self.needsAProgramme), round) }
        guard let repeatType = TVReservationBody.repeatType(for: request.repeatCode, start: request.start),
              !viewing || repeatType == "1" else {
            return (.refused(reason: Self.repeatNotTaken), round)
        }
        if viewing, speaks["getScheduleList"] == "1.0" { return (.refused(reason: Self.viewingNotYet), round) }
        // Found by the round's list as it stands now, which a create earlier in the round may have read
        // again: the opening left such a row in the queue, and so does this.
        if let reason = round.listed.holding(waiting).flatMap({ Self.shortfall(of: $0, for: request) }) {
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
            return (.refused(reason: Self.stationNotListed), round)
        }

        let named: [TVScheduleRow]
        do {
            named = viewing ? [] : try await wouldPushOut(body)
        } catch {
            return Self.unanswered(error, afterSending: false, round)
        }
        if !named.isEmpty {
            let reason = Self.wouldStop(naming: named)
            guard consented, waiting.problem == reason else { return Self.settled(.refused(reason: reason), round) }
        }

        var saidThere = false
        do {
            // An older television, which lists its reservations in 1.0, is sent one by its times, in 1.0.
            if speaks["getScheduleList"] == "1.0" {
                try await addSchedule(byTime: body)
            } else {
                try await addSchedule(body)
            }
        } catch let error as ScalarError where error.failure == .alreadyThere {
            saidThere = true
        } catch ScalarError.rpc(_, _, Self.reminderThere, _) where viewing {
            saidThere = true
        } catch {
            if let reason = Self.refusal(in: error) { return Self.settled(.refused(reason: reason), round) }
            return Self.unanswered(error, afterSending: true, round)
        }

        let before = round.listed
        do {
            round.listed = try await schedules()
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
        guard let made = round.listed.holding(waiting) else {
            let reason = !saidThere ? Self.acceptedNotListed
                : viewing ? Self.viewingSaidThereNotListed : Self.saidThereNotListed
            return Self.settled(.refused(reason: reason), round)
        }
        guard !saidThere else {
            // Held already, whatever the repeat that was asked: so what is held may be less than that.
            let short = Self.shortfall(of: made, for: request)
            return Self.settled(short.map { .refused(reason: $0) } ?? .alreadyThere, round)
        }
        let remark = Self.remark(on: request.title, made: made, before: before, after: round.listed, named: named)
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

    /// What a create's failure turns the reservation down with, when its code is one that does (`refusals`).
    private static func refusal(in error: any Error) -> String? {
        guard case .rpc(_, _, let code, _)? = error as? ScalarError else { return nil }
        return refusals[code]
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
