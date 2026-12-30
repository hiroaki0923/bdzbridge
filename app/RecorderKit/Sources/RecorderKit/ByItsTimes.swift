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
        if start <= now { return Self.startHasPassed }
        return durationSec > 0 ? nil : Self.noLength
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
        let offered = repeats(byTimeAt: reservation.start)
        guard let own = reservation.repeatName, !offered.contains(own) else { return offered }
        return offered + [own]
    }
}

extension TVDriver {
    /// The same on a television.
    public nonisolated static func repeats(byTimeAt start: Date) -> [String] {
        repeats(startingAt: start).filter { $0 != ReservationRequest.byTheProgrammesName }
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
