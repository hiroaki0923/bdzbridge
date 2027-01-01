import Foundation

/// What sending a waiting reservation to a television is said as: the reasons written on a row that is held,
/// the one sentence for a round that could not start, and what making a reservation did beyond its own row.
/// The reasons are kept in the phone's database, and the one for a clash is held against the one made the
/// next time the television is asked (`ScalarClient.send`): so nothing in them follows the phone's settings.
extension TVDriver {
    /// Written on a reservation whose station is not in the television's list of its kind of broadcast. Not
    /// that the television cannot receive it: all that is known is that its list has no such station.
    nonisolated static let rowStationNotListed = "テレビのチャンネル一覧にこの局が見つかりませんでした。"
    /// What the reason for a reservation that would stop others from recording begins with, whichever they
    /// are. A row held for that is known by its hold (`PendingReservation.Hold.forWhatItWouldStop`), written
    /// with the reason, and not by these words; a cache from before the hold was kept has its rows known by
    /// the words as 0.4 to 0.6 wrote them, once, as the column is added. A reminder to watch named under it
    /// would read as a reservation that "is not recorded", which a reminder never is: what it would lose is
    /// the viewing. No television has named one.
    nonisolated static let wouldStop = "この予約を入れると、次の予約は録画されません"
    /// What that reason ends with: how the reader says to make the reservation all the same.
    nonisolated static let sendAgainToMakeIt = "「もう一度送る」を選ぶと、それでも予約します。"
    /// Written on a reservation whose create the television answered as taken and whose list does not have
    /// it. An answer alone takes nothing out of the queue.
    nonisolated static let acceptedNotListed = "テレビは受け付けたと答えましたが、予約一覧にありません。"
    /// Written on a reservation whose create was answered as one the television holds already (41222), when
    /// its list has no recording of the programme.
    nonisolated static let saidThereNotListed = "テレビはこの番組を予約済みと答えましたが、録画予約の一覧に見つかりませんでした。"
    /// The same of a viewing reservation, whose create was answered as one the television holds already
    /// (41230), when its list has no reminder of the programme.
    nonisolated static let viewingSaidThereNotListed = "テレビはこの番組を視聴予約済みと答えましたが、予約一覧に見つかりませんでした。"
    /// Written on a viewing reservation whose create the television answered as an operation it does not have
    /// (15, `ScalarClient.viewingNotTaken`): a television with no viewing reservations, as a set of 2026 was
    /// reported to be. In the words said of a method a television does not have (`ScalarError.explanation`).
    nonisolated static let viewingNotTaken = "このテレビは、RecBridge が使う方式での視聴予約に対応していません。"
    /// Written on a viewing reservation with no programme id: no screen offers one, and none has been sent to a
    /// television. A recording made by its times goes by a version of the method of its own
    /// (`ScalarClient.addSchedule(byTime:)`).
    nonisolated static let needsAProgramme = "番組を指定しない視聴予約は、テレビに送れません。"
    /// Written on a viewing reservation for an older television, which lists its reservations in 1.0 and is
    /// sent one by its times: a reminder has not been sent to one so, and one by its programme goes by a
    /// version it does not have.
    nonisolated static let viewingNotYet = "このテレビには、視聴予約はまだ送れません。"
    /// Written on a reservation whose repeat a television is not sent for its programme
    /// (`TVReservationBody.repeatType`). One made by its times has words of its own (`saysRepeatNotTaken`).
    nonisolated static let repeatNotTaken = "この番組には、選んだ毎回録画の設定でテレビに予約できません。"
    /// Written on a reservation that asks for a repeat, when the television holds a recording of its
    /// programme once (`TVScheduleRow.fallsShort`). It is not taken for there already: the programmes after
    /// this one would go unreserved with nothing said. Nor can it be made beside the one held, which a
    /// television answers as held already whatever the repeat. So the reader is told what would get the
    /// repeat made: the repeat of the reservation the television holds changed, which keeps the programme
    /// reserved throughout, as a delete before the row is sent again would not (`update`). Sent
    /// again then, the row is found there and not made a second time.
    nonisolated static let reservedOnceOnly = "テレビにはこの番組の 1 回だけの予約がすでにあります。"
        + "毎回録画にするには、テレビの予約の毎回録画を変更してから「もう一度送る」を選んでください。"
    /// Written on a reservation that asks for a repeat, when the television holds a repeat of its programme
    /// that takes in some of that repeat's days and not all of them (`TVScheduleRow.fallsShort`): a weekly
    /// one, say, where every day was asked for. It is held as against a programme reserved once, and for
    /// the same reasons: taken for there already, the other days would go unreserved with nothing said.
    /// The sentence is its own, since what the television holds is no reservation for once.
    nonisolated static let reservedOnFewerDays = "テレビにあるこの番組の予約は、選んだ毎回録画より録画する日が少ない設定です。"
        + "選んだ設定にするには、テレビの予約の毎回録画を変更してから「もう一度送る」を選んでください。"
    /// The codes a television answers a create with that turn the reservation itself down, each with what is
    /// written on the row: asked again, it would be answered the same. Of `addSchedule` alone: the same code
    /// means other things in other methods.
    ///
    /// 7 was seen for a create on a station the household is not subscribed to, two of them, and for a weekly
    /// repeat of another weekday than the programme's, which is not sent from here. Nothing was made by
    /// either.
    nonisolated static let refusals = [
        7: "テレビがこの予約を受け付けませんでした (7)。契約していない局の番組などは予約できません。",
    ]
    /// Why a round did not start, or kept its recordings back: the disk the television records to is not there.
    /// Said of the television and of no reservation, and nothing is written on any. Of recordings alone: a
    /// viewing reservation needs no disk, and is sent all the same. The screens say it too, while a reservation
    /// waits for the disk to come back (`facts.storage`).
    public nonisolated static let diskNotFound = "録画用の USB ハードディスクが見つからないため、テレビへの録画予約は送っていません"

    /// The reason written on a reservation that asks for more than `held`, the recording the television
    /// holds for it, or nil when that does not fall short of it (`TVScheduleRow.fallsShort`). Which of the
    /// two reasons goes by what is held: the programme once, or a repeat on fewer days. The one rule for a
    /// row the round's list has before anything is asked and for one found after a create answered as held
    /// already, so that the same row held is said the same at either.
    nonisolated static func shortfall(of held: TVScheduleRow, for request: ReservationRequest) -> String? {
        guard held.fallsShort(of: request) else { return nil }
        return held.recordsOnce ? reservedOnceOnly : reservedOnFewerDays
    }

    /// The reason written on a reservation that would stop `named` from recording: the words every such
    /// reason begins with (`wouldStop`), the rows the television named, each by its name (`name(of:)`) and in
    /// the order it named them, and how to make the reservation all the same. Written with its hold
    /// (`PendingReservation.Hold.forWhatItWouldStop`), and kept as written: it names what it was written for.
    ///
    /// It says which reservations by more than their titles, since it is also what the reader consents to:
    /// it is made of the rows named and of nothing else, so the same sentence a second time is the same
    /// reservations named, and a consent given to one sentence is not taken for a consent to another.
    nonisolated static func wouldStop(naming named: [TVScheduleRow]) -> String {
        "\(wouldStop): \(named.map(name(of:)).joined(separator: "、"))。\(sendAgainToMakeIt)"
    }

    /// What a round asks before it makes a row, or nil where it has nothing to ask: that the television has recordings
    /// that overlap the row on its station (`PendingReservation.overlapping(_:on:)`), that the row would stop `named`
    /// from recording (`wouldStop(naming:)`), or both. Both are one reason, the last sentence said once:
    /// the reader consents to a sentence, and one consent cannot answer two asked in turn. The hold is the first's
    /// where that is asked.
    nonisolated static func question(overlapping: [TVScheduleRow], naming named: [TVScheduleRow], on slot: DeviceSlot)
        -> (reason: String, hold: PendingReservation.Hold)? {
        let clash = named.isEmpty ? nil : wouldStop(naming: named)
        guard !overlapping.isEmpty else { return clash.map { ($0, .forWhatItWouldStop) } }
        let beside = PendingReservation.overlapping(overlapping.map(name(of:)), on: slot)
        return (beside + (clash ?? sendAgainToMakeIt), .forWhatItOverlaps)
    }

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
    nonisolated static func name(of row: TVScheduleRow) -> String {
        (row.type == "reminder" ? "視聴予約" : "")
            + name(row.title ?? "", station: TVScheduleRow.stationName(of: row.uri),
                   start: RecorderTime.parse(row.startDateTime))
    }

    /// The form of that name, for a row of either device.
    nonisolated static func name(_ title: String, station: String?, start: Date?) -> String {
        let which = [station, start.map { said($0) }].compactMap { $0 }.joined(separator: " ")
        return "「\(title)」" + (which.isEmpty ? "" : "（\(which)）")
    }

    /// A start as a sentence says it: the month, the day and the time of day in Japan, to the nearest minute
    /// -- a television writes a reminder's start a second before its programme's. Written out here and not by
    /// a formatter, so that nothing of the phone's calendar or clock style gets into a sentence that is kept
    /// and compared.
    nonisolated static func said(_ start: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = RecorderTime.timeZone
        let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: start.addingTimeInterval(30))
        return String(format: "%d/%d %02d:%02d", parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0,
                      parts.minute ?? 0)
    }

    /// Said of a reservation that was made and that the television's list marks as sharing its time with
    /// others. What the mark costs it is the television's to decide: a recording marked `fullyOverlapped`
    /// was seen to be the one that loses, and no other mark has been seen on a recording.
    nonisolated static func madeAndMarked(_ title: String) -> String {
        "「\(title)」はほかの予約と重なっていて、録画されないことがあります"
    }

    /// The same of a viewing reservation that was made so: it records nothing, so only that it shares its time
    /// is said. What a television does at the time of a viewing reservation that overlaps a recording has not
    /// been seen.
    nonisolated static func madeAndMarked(viewing title: String) -> String {
        "視聴予約「\(title)」はほかの予約と重なっています"
    }

    /// Said when making a reservation left others marked that were not marked before, and that the television
    /// had not named when it was asked: one sentence for rows of one kind, as `remark` hands them. Of
    /// recordings it says what the mark may cost, as `madeAndMarked` says of the row made: a recording
    /// marked `fullyOverlapped` was seen to be the one that loses. Of the others, reminders to watch, it
    /// says only that they share their time: a reminder records nothing, so no recording is lost with it.
    /// Handed both kinds it says only that much of them all, so that what is said of rows left marked
    /// never says of a viewing reservation that it may not be recorded.
    nonisolated static func leftMarked(_ title: String, _ rows: [TVScheduleRow]) -> String {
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
    nonisolated static func remark(on title: String, made: TVScheduleRow, before: [TVScheduleRow],
                                   after: [TVScheduleRow], named: [TVScheduleRow]) -> String? {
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

    /// Said when changing the repeat of the reservation titled `title`, or its times, left other recordings marked that
    /// were not marked before, as `leftMarked` says it of a create: by their names, and with what the mark may
    /// cost them. A repeat added by a change was seen to leave a recording on a later day marked
    /// `fullyOverlapped`, the one that loses.
    nonisolated static func leftMarked(changing title: String, itsTimes: Bool = false,
                                       _ rows: [TVScheduleRow]) -> String {
        "「\(title)」の\(itsTimes ? "予約" : "毎回録画")を変更したため、\(rows.map(name(of:)).joined(separator: "、"))がほかの予約と"
            + "重なり、録画されないことがあります"
    }

    /// What changing the reservation titled `title` did to the marks in the list, as a sentence
    /// for the reader, or nil when it did nothing: read from the list before the change (`before`) and the list
    /// after it (`after`), where `row` is the row that was changed.
    ///
    /// That the row itself is marked as overlapping is said in the create's own sentence, where the list
    /// after marks it and the one before did not. Then each other recording that the list after marks and
    /// the one before listed unmarked, by its name. A mark that was there before is not this change's doing,
    /// and a row new to the list is not either. Not the create's `remark`: a changed row keeps its id, so
    /// that would say it twice -- as the row made, and as one left marked -- and would say a mark it had
    /// before. Reminders to watch are left out: a reminder loses no recording, and the list a change reads
    /// has none. `itsTimes` is whether its start or its length was changed, and not its repeat alone.
    nonisolated static func remark(changing title: String, itsTimes: Bool = false, row: TVScheduleRow,
                                   before: [TVScheduleRow], after: [TVScheduleRow]) -> String? {
        let unmarked = Set(before.filter { !$0.overlaps }.map(\.id))
        let marked = after.filter { $0.type == "recording" && $0.overlaps && unmarked.contains($0.id) }
        var sentences: [String] = []
        if marked.contains(where: { $0.id == row.id }) { sentences.append(madeAndMarked(title)) }
        let others = marked.filter { $0.id != row.id }
        if !others.isEmpty { sentences.append(leftMarked(changing: title, itsTimes: itsTimes, others)) }
        return sentences.isEmpty ? nil : sentences.joined(separator: "。")
    }
}
