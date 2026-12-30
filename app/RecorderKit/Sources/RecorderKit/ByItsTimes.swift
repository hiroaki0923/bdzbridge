import Foundation

/// What the reader asks for where they reserve by time: a station, a start and a length, with no programme of the
/// guide behind them. Neither device follows a programme for a reservation made so.
///
/// The start is a whole minute, whatever was handed in: what is offered to the reader is a minute, and seconds
/// left over from a clock would have the same minute read as another reservation's start.
public struct ReservationTimes: Sendable, Equatable {
    /// The station's broadcasting type by its name in `Codes.broadcasting`, its service id, and what the device's
    /// own list or the guide calls it.
    public let broadcasting: String
    public let serviceID: Int
    public let stationName: String
    public let start: Date
    public let durationSec: Int

    public init(broadcasting: String, serviceID: Int, stationName: String, start: Date, durationSec: Int) {
        self.broadcasting = broadcasting
        self.serviceID = serviceID
        self.stationName = stationName
        self.start = Self.wholeMinute(start)
        self.durationSec = durationSec
    }

    /// The minute `date` is in, from its first second.
    public static func wholeMinute(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.down) * 60)
    }

    /// The title such a reservation is sent with, which both devices keep, there being no programme to take one
    /// from: the station, and the start as a sentence of the app's says one (`TVDriver.said`).
    public var title: String { "\(stationName) \(TVDriver.said(start))" }

    /// Why no device is sent these, or nil when one can be: the start is not ahead of `now`, or they have no
    /// length. For both drivers' doors, and for the screen, which holds its button by this very rule.
    public func whyNot(now: Date = Date()) -> String? {
        Self.whyNot(start: start, durationSec: durationSec, now: now)
    }

    /// The rule itself, of a start and a length alone: the times a reservation is changed to go by it too
    /// (`ChangedTimes`).
    static func whyNot(start: Date, durationSec: Int, now: Date) -> String? {
        if start <= now { return startHasPassed }
        return durationSec > 0 ? nil : noLength
    }

    /// Said of a start that is not ahead, on either device: neither is sent a reservation by time for one begun.
    public static let startHasPassed = "開始時刻を過ぎているため、予約していません。"
    /// Said of an end that is the start.
    public static let noLength = "開始と終了が同じ時刻のため、予約できません。"
    /// Said where a reservation of the same station and start waits already for the device. It is not replaced: a
    /// programme asked for again is the same programme, but the row that waits here can be of another length.
    public static let waitsAlready = "同じ局・同じ開始時刻の予約がすでに送信待ちのため、予約していません。"
        + "予約タブで確かめてください。"
    /// Said at the television's door, and written on a row, where it is not sent the repeat asked for.
    static let repeatNotTaken = "時刻を指定した予約には、選んだ毎回録画の設定でテレビに予約できません。"
}

public extension ReservationRequest {
    /// What would be sent to record `times`, following no programme. `quality` and `repeating` are the names in
    /// `Codes.quality` and `Codes.repeatCodes`; nil when the tables do not know one of them, or the broadcasting
    /// type, and nil for a repeat by the programme's name, which means nothing without a programme.
    init?(at times: ReservationTimes, quality: String, repeating: String,
          destination: String = RecorderDisk.internalID) {
        guard repeating != Self.byTheProgrammesName,
              let broadcastingType = Codes.broadcasting[times.broadcasting],
              let qualityCode = Codes.quality[quality],
              let repeatCode = Codes.repeatCodes[repeating] else { return nil }
        self.init(title: times.title, start: times.start, durationSec: times.durationSec, repeatCode: repeatCode,
                  broadcastingType: broadcastingType, serviceID: times.serviceID, qualityCode: qualityCode,
                  destination: destination)
    }

    /// The repeat by the programme's name, by its own name in `Codes.repeatCodes`.
    internal static let byTheProgrammesName = "title"
}

// MARK: - changing the times of one

public extension Reservation {
    /// Whether it is a recording made by its times, which follows no programme: the one kind of reservation whose
    /// start and length can be changed. An older television says no programme of any row, so there it is every
    /// recording (`TVScheduleRow.listedByTimes`), and its driver turns the change of each away
    /// (`TVDriver.whyNot(changing:)`).
    var isByItsTimes: Bool { kind == .recording && eventID == nil }

    /// The times a change asks for, or nil where it leaves the reservation's own as they are: a start in the
    /// minute the reservation starts in is its own, and nil is no wish. Nil whatever is asked for one that is not
    /// made by its times: a reservation that follows a programme has that programme's.
    func times(changedTo start: Date?, durationSec: Int?) -> ChangedTimes? {
        guard isByItsTimes else { return nil }
        let minute = start.map(ReservationTimes.wholeMinute)
        let moved = minute != ReservationTimes.wholeMinute(self.start) ? minute : nil
        let length = durationSec != self.durationSec ? durationSec : nil
        guard moved != nil || length != nil else { return nil }
        return ChangedTimes(start: moved ?? self.start, durationSec: length ?? self.durationSec,
                            movesTheStart: moved != nil)
    }
}

/// The start and the length a reservation made by its times is changed to, at least one of them not its own
/// (`Reservation.times(changedTo:durationSec:)`).
public struct ChangedTimes: Sendable, Equatable {
    public let start: Date
    public let durationSec: Int
    /// Whether the start is another than the reservation's. Where it is not, it is the reservation's to the second.
    public let movesTheStart: Bool

    /// Why no device is sent these, or nil when one can be: the rule of a new reservation by time
    /// (`ReservationTimes.whyNot`), a start that has passed said in the words of a change.
    public func whyNot(now: Date = Date()) -> String? {
        let why = ReservationTimes.whyNot(start: start, durationSec: durationSec, now: now)
        return why == ReservationTimes.startHasPassed ? Self.startHasPassed : why
    }

    /// Said of a start that is not ahead, on either device: the reservation is there still, as it was.
    public static let startHasPassed = "開始時刻を過ぎているため、予約を変更していません。"
}

extension ReservationRequest {
    /// What would be sent to make `reservation`, made by its times, anew at `times`: a reservation by time on its
    /// station, to `destination` or the disk it is on. Nil where the tables do not know the mode, the repeat or the
    /// station's broadcasting type. The title is the reservation's, with the start it ends with, where it ends with
    /// its own as the app writes one (`ReservationTimes.title`), made the new one.
    init?(remaking reservation: Reservation, at times: ChangedTimes, quality: String, repeating: String,
          destination: String? = nil) {
        guard let broadcasting = reservation.broadcastingName else { return nil }
        let asked = ReservationTimes(broadcasting: broadcasting, serviceID: reservation.serviceID, stationName: "",
                                     start: times.start, durationSec: times.durationSec)
        self.init(at: asked, quality: quality, repeating: repeating,
                  destination: destination ?? reservation.destination)
        title = Self.title(reservation.title, movedFrom: reservation.start, to: times.start)
    }

    /// `title` for a reservation whose start moves: one that ends with the old start, as a sentence says it, ends
    /// with the new one; any other is the reader's or the recorder's own, and stays.
    static func title(_ title: String, movedFrom old: Date, to new: Date) -> String {
        let ending = " " + TVDriver.said(old)
        guard title.hasSuffix(ending) else { return title }
        return title.dropLast(ending.count) + " " + TVDriver.said(new)
    }
}

extension RecorderDriver {
    /// The repeats a reservation by time starting at `start` can be given on the recorder: those of a programme
    /// starting then (`repeats(startingAt:)`), less the one by the programme's name.
    public nonisolated static func repeats(byTimeAt start: Date) -> [String] {
        repeats(startingAt: start).filter { $0 != ReservationRequest.byTheProgrammesName }
    }

    /// The repeats the recorder's reservation can be changed to, by name, in the order a sheet lists them. One that
    /// follows a programme is offered what a programme starting then is. One made by its times is offered those of a
    /// reservation by time, and its own repeat after them where it is not among them, so that a picker can show what
    /// the row has.
    public nonisolated static func repeats(changing reservation: Reservation) -> [String] {
        guard reservation.eventID == nil else { return repeats(startingAt: reservation.start) }
        return reservation.withItsOwnRepeat(repeats(byTimeAt: reservation.start))
    }
}

extension TVDriver {
    /// The same on a television.
    public nonisolated static func repeats(byTimeAt start: Date) -> [String] {
        repeats(startingAt: start).filter { $0 != ReservationRequest.byTheProgrammesName }
    }
}

extension Reservation {
    /// The repeats `offered`, and its own after them where it is not among them, so that a picker can show it.
    func withItsOwnRepeat(_ offered: [String]) -> [String] {
        guard let own = repeatName, !offered.contains(own) else { return offered }
        return offered + [own]
    }
}

// MARK: - what overlaps it on its station

/// The recordings in a device's list that a reservation by time would overlap on its own station: the same broadcast
/// recorded twice for as long as they share. Whether one follows a programme or was made by its times, who made it,
/// its length, its mode and its repeat are not asked. Two whose times only touch do not overlap. What is compared is
/// the occurrence the list shows with the request's first: the repeats of neither are unrolled.
///
/// The reader is asked before a row goes beside one (`PendingReservation.overlapping(_:on:)`), and a row that waits
/// is never taken for one: after silence at its create nothing tells whether one of them is its own.
extension ReservationRequest {
    /// Whether a recording of `durationSec` from `start`, on the station of `broadcastingType` and `serviceID`, does.
    func overlaps(_ start: Date, for durationSec: Int, on broadcastingType: Int, _ serviceID: Int) -> Bool {
        broadcastingType == self.broadcastingType && serviceID == self.serviceID
            && start < self.start.addingTimeInterval(TimeInterval(self.durationSec))
            && self.start < start.addingTimeInterval(TimeInterval(durationSec))
    }
}

extension Array where Element == Reservation {
    /// Those in the recorder's list, in its order; none for a request that follows a programme.
    func overlapping(_ request: ReservationRequest) -> [Reservation] {
        guard request.eventID == nil else { return [] }
        return filter { held in
            held.kind == .recording
                && request.overlaps(held.start, for: held.durationSec, on: held.broadcastingType, held.serviceID)
        }
    }

    /// What is said once the times of `changed` were changed, where this list, `device`'s read after it, has other
    /// recordings that overlap it on its station: which, each as `TVDriver.name(_:station:start:)` names one, with
    /// what the station is called where it is known. Nil where none does. A change asks nothing first, on either
    /// device, so this is where the reader is told. With no full stop, as every remark is written, for the next to
    /// be put after it. A row whose station could not be read is on none, and overlaps nothing.
    func overlapping(changed: Reservation, on device: DeviceSlot, station: String?) -> String? {
        guard changed.broadcastingType != 0 else { return nil }
        let request = ReservationRequest(title: changed.title, start: changed.start, durationSec: changed.durationSec,
                                         repeatCode: changed.repeatCode, broadcastingType: changed.broadcastingType,
                                         serviceID: changed.serviceID, qualityCode: changed.qualityCode)
        let names = overlapping(request).filter { $0.id != changed.id }
            .map { TVDriver.name($0.title, station: station, start: $0.start) }
        guard !names.isEmpty else { return nil }
        return "\(device.label)には、同じ局で時間の重なる録画予約があります: \(names.joined(separator: "、"))"
    }

    /// The row a create of `request`, by its times, made on the recorder: one of its station, start and length that
    /// says no programme and that `before`, the list read before the create, did not have, as a television's is
    /// found (`made(by:since:)` of its rows).
    func made(by request: ReservationRequest, since before: [Reservation]) -> Reservation? {
        let there = Set(before.map(\.id))
        return first {
            !there.contains($0.id) && $0.isByItsTimes && $0.broadcastingType == request.broadcastingType
                && $0.serviceID == request.serviceID && $0.start == request.start
                && $0.durationSec == request.durationSec
        }
    }
}

extension TVScheduleRow {
    /// Whether the row is a recording on the station of `request`, with its start and its length.
    func isRecording(at request: ReservationRequest) -> Bool {
        guard type == TVScheduleRow.type(of: .recording), let channel = TVScheduleRow.channel(of: uri) else {
            return false
        }
        return channel.broadcastingType == request.broadcastingType && channel.serviceID == request.serviceID
            && RecorderTime.parse(startDateTime) == request.start && durationSec == request.durationSec
    }

    /// Whether the row says no programme: made by its times, or listed by an older television, whose rows never
    /// say one (`listedByTimes`).
    var saysNoProgramme: Bool { eventId?.isEmpty != false }
}

extension Array where Element == TVScheduleRow {
    /// Those in the television's list, in its order; none for a request that follows a programme. A viewing
    /// reservation records nothing and is not one.
    func overlapping(_ request: ReservationRequest) -> [TVScheduleRow] {
        guard request.eventID == nil else { return [] }
        return filter { row in
            guard row.type == TVScheduleRow.type(of: .recording), let channel = TVScheduleRow.channel(of: row.uri),
                  let start = RecorderTime.parse(row.startDateTime) else { return false }
            return request.overlaps(start, for: row.durationSec, on: channel.broadcastingType, channel.serviceID)
        }
    }

    /// The row a create of `request`, by its times, made: one of its station, start and length that says no
    /// programme and that `before`, the list read before the create, did not have. By the television's ids, since
    /// one of the same times may have stood there already.
    func made(by request: ReservationRequest, since before: [TVScheduleRow]) -> TVScheduleRow? {
        let there = Set(before.map(\.id))
        return first { !there.contains($0.id) && $0.saysNoProgramme && $0.isRecording(at: request) }
    }

    /// The row a create of `request`, by its times, was answered as held already for: one of its station, start and
    /// length, whatever made it. No television has been seen to answer such a create so.
    func standing(at request: ReservationRequest) -> TVScheduleRow? {
        first { $0.isRecording(at: request) }
    }
}

// MARK: - what is said of a row that follows no programme

/// Sentences that name a programme, each in the words for a request that follows one and for one that does not. A
/// sentence is here where a row made by its times can reach it.
extension ReservationRequest {
    /// Its end has passed, and it is neither made nor kept: the same on both devices.
    var saysItIsOver: String {
        eventID == nil ? "終了時刻を過ぎているため、予約していません。" : TVDriver.programmeIsOver
    }

    /// The television answered its create as held already, and lists it.
    @MainActor var saysFoundThere: String {
        eventID == nil ? "テレビには、同じ局・同じ時刻の予約がすでにありました。" : TVDriver.foundThere
    }

    /// The television answered its create as held already, and does not list it.
    var saysSaidThereNotListed: String {
        eventID == nil ? "テレビは予約済みと答えましたが、録画予約の一覧に見つかりませんでした。" : TVDriver.saidThereNotListed
    }

    /// A television is not sent its repeat.
    var saysRepeatNotTaken: String { eventID == nil ? ReservationTimes.repeatNotTaken : TVDriver.repeatNotTaken }

    /// The television turned its create down with `code`, or nil for a code that says nothing of the reservation
    /// (`TVDriver.refusals`). What a television answers one made by its times on a station the home is not subscribed
    /// to has not been measured, and is not said.
    func saysRefused(with code: Int) -> String? {
        eventID == nil && code == 7
            ? "テレビがこの予約を受け付けませんでした (7)。契約していない局は予約できないことがあります。"
            : TVDriver.refusals[code]
    }

    /// Nothing says whether its silent create made it, the recorder's list being too long, and what to do then.
    @MainActor var saysNotKnownThere: String {
        eventID == nil
            ? RecorderDriver.tooManyToTell + "届いていなければ、この送信待ちの予約を削除してから、時刻を指定して予約し直してください。"
            : RecorderDriver.notKnownThere
    }
}

// MARK: - the question before a row is made all the same

extension PendingReservation {
    /// What is written on a row by time where `device` holds recordings that overlap it on its station: which, each as
    /// a sentence says it (`TVDriver.name(of:)`), in the order of the device's list. After it, on the row, comes how
    /// to make it all the same (`TVDriver.sendAgainToMakeIt`), with what else a television's round asks between the
    /// two. It names them and is made of nothing else, as `TVDriver.wouldStop(naming:)` is and for its reason: the
    /// consent is to the sentence, so that another set of rows asks again.
    static func overlapping(_ names: [String], on device: DeviceSlot) -> String {
        "\(device.label)には、同じ局で時間の重なる録画予約がすでにあります: \(names.joined(separator: "、"))。"
    }

    /// What a screen asks before a row held for a question of the reader's (`Hold.asks`) is made all the same: the
    /// reason on the row without its last sentence, which tells of a button the screen that asks does not have.
    /// Nil for a row held for anything else, whatever its words. The consent is still to the reason as it stands on
    /// the row, whole: this is only how it is put to the reader.
    public var question: String? {
        guard hold?.asks == true, let reason = problem else { return nil }
        let tail = TVDriver.sendAgainToMakeIt
        return reason.hasSuffix(tail) ? String(reason.dropLast(tail.count)) : reason
    }
}
