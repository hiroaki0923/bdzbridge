import Foundation
import Observation
import RecorderKit

extension AppModel {
    /// The orders the reservations' list is put in.
    public enum ReservationSort: String, CaseIterable, Sendable {
        case time, genre, channel

        public var label: String {
            switch self {
            case .time: "日時"
            case .genre: "ジャンル"
            case .channel: "局"
            }
        }
    }

    /// The recorder keeps its own automatic recordings alongside the ones an app put in, and so does Sony's
    /// app: two lists rather than one.
    public enum ReservationKind: String, CaseIterable, Sendable {
        case all, mine, automatic

        public var label: String {
            switch self {
            case .all: ListWords.allLabel
            case .mine: "通常の予約"
            case .automatic: "おまかせ"
            }
        }
    }
}

/// The reservations' screen as the reader works it: the delete a row's swipe asks for and its question, a waiting
/// row sent again and what that came to, what the one alert says, and what the screen says over its list. The
/// screen lays it out and hands this what is swiped and pressed; the lists themselves, how they are sorted and
/// which kind is shown are the model's (`reservationSections`, `reservationSort`, `reservationKind`).
@MainActor
@Observable
public final class ReservationsState {
    @ObservationIgnored private let model: AppModel

    /// The row swiped, by its key in the list rather than by value: the reservation itself is read back out of the
    /// model when the question asks, so a delete can only ever be sent for a row the list still holds. By its key
    /// and not its id, which each device numbers for itself: a television's row is found by no id among the
    /// recorder's, and an id the two share would find the recorder's row for the television's. Read through
    /// `picked`.
    private var removing: Picked?
    /// The same for a reservation waiting to be sent, read back out of the queue. It is the reader's and no
    /// device's, and stays picked whichever device's lists are let go of.
    private var removingPending: String?
    private var failure: String?
    /// What a waiting reservation sent again came to, where its row does not say it, or what a sending made of one
    /// the reader was deleting: said once, in the alert.
    private var said: String?

    private struct Picked {
        var listKey: RowKey
        var device: DeviceSlot
        /// How many times the lists of the device that holds the row had been let go of as it was picked.
        var letGoAsPicked: Int
    }

    /// The row picked for deletion, while the lists of the device that holds it have not been let go of since
    /// (`AppModel.timesLetGo(of:)`). The other device's going leaves it picked.
    private var picked: Picked? {
        removing.flatMap { model.timesLetGo(of: $0.device) == $0.letGoAsPicked ? $0 : nil }
    }

    public init(model: AppModel) {
        self.model = model
    }

    // MARK: - the question or the answer

    /// One alert does every job, because two on the same view is not something SwiftUI promises to honour.
    public enum Ask {
        case confirm(Reservation)
        case confirmPending(PendingReservation)
        case failed(String)
        case said(String)
    }

    /// What the alert is up for. A failure wins: it is the answer to what was just asked. So is what a waiting
    /// reservation sent again came to.
    var ask: Ask? {
        if let failure { return .failed(failure) }
        if let said { return .said(said) }
        if let picked, let reservation = model.reservation(listKey: picked.listKey) {
            return .confirm(reservation)
        }
        if let id = removingPending, let waiting = model.pending.first(where: { $0.id == id }) {
            return .confirmPending(waiting)
        }
        return nil
    }

    /// The question or the answer up, as the screens draw it.
    public var asked: AppModel.Asked<Ask>? {
        ask.map { asked in
            let action: (label: String, destructive: Bool)? = switch asked {
            case .confirm, .confirmPending: (SheetWords.confirmDeleteLabel, true)
            case .failed, .said: nil
            }
            return AppModel.Asked(asked, key: Self.key(asked), title: title(for: asked), message: message(for: asked),
                                  action: action)
        }
    }

    /// What tells one question or answer from another, for a press that comes back with it: the row it is about, or
    /// what it says.
    private static func key(_ asked: Ask) -> String {
        switch asked {
        case .confirm(let reservation): "confirm-\(reservation.listKey.rawValue)"
        case .confirmPending(let waiting): "waiting-\(waiting.id)"
        case .failed(let said): "failed-\(said)"
        case .said(let said): "said-\(said)"
        }
    }

    private func title(for asked: Ask) -> String {
        switch asked {
        case .failed: SheetWords.failureTitle
        case .said: "送信待ちの予約"
        case .confirmPending: SheetWords.deletePendingQuestion
        case .confirm(let reservation): SheetWords.deleteQuestion(of: reservation)
        }
    }

    /// What the question or the answer says under its title.
    private func message(for asked: Ask) -> String {
        switch asked {
        case .confirm(let reservation):
            SheetWords.deleteMessage(of: reservation, fromTheList: true)
        case .confirmPending(let waiting):
            SheetWords.deleteMessage(of: waiting)
        case .failed(let reason), .said(let reason):
            reason.asABody
        }
    }

    /// 削除する, under the question: of the row the question was asked about, as it was handed to the button. What
    /// it came to is said in the same alert, once the question has closed -- why a reservation was not deleted, or
    /// that a sending made the waiting row first.
    public func act(on asked: Ask) {
        switch asked {
        case .confirm(let reservation):
            Task {
                if case .notDone(let why) = await model.cancel(reservation) { failure = why }
            }
        case .confirmPending(let waiting):
            Task { if let instead = await model.deleteWaiting(waiting) { said = instead } }
        case .failed, .said:
            break
        }
    }

    /// Lets go of whatever the alert was up for, as it closes.
    public func askClosed() {
        (removing, removingPending, failure, said) = (nil, nil, nil, nil)
    }

    // MARK: - a row swiped

    /// 削除 on a reservation's row: asked first.
    public func delete(_ reservation: Reservation) {
        removing = Picked(listKey: reservation.listKey, device: reservation.device,
                          letGoAsPicked: model.timesLetGo(of: reservation.device))
    }

    /// A row stays listed until its delete has read the list again, the recorder's as a television's, and a second
    /// delete sent meanwhile would be answered as if the first had failed: held while the row's own device works.
    public func holdsDeleting(_ reservation: Reservation) -> Bool { model.isBusy(for: reservation.device) }

    /// 削除 on a waiting row, as on the reservations below it, and asked first like every other delete.
    public func deleteWaiting(_ waiting: PendingReservation) {
        removingPending = waiting.id
    }

    /// A waiting row is held back while the device it waits for works, as that device's reservations are: a sending
    /// that is out may have this row in hand. Never by the other device's work.
    public func holds(_ waiting: PendingReservation) -> Bool { model.holdsDeletingWaiting(waiting) }

    /// もう一度送る is offered on a row a device refused. A refused one is not sent again by itself, since the answer
    /// would be the same; the reader is the one who knows when whatever it names has changed.
    public func offersSendingAgain(_ waiting: PendingReservation) -> Bool { waiting.problem != nil }

    /// もう一度送る. What it came to is said in the alert where the row does not say it, whichever device it waits
    /// for; what the sending sent is said on the strip as well. Nothing to say is not kept: it would take down what
    /// another row's sending put up meanwhile -- a recorder's can be out for as long as a waking takes, and a
    /// television's row sent after it is answered first -- before it was read.
    public func sendAgain(_ waiting: PendingReservation) {
        Task {
            if let more = await model.sendAgain(waiting)?.besideItsRow { said = more }
        }
    }

    // MARK: - what the screen says

    /// The screen's title.
    public static let title = "予約"

    /// The way to the recorder's own keyword conditions, called as that screen is.
    public static let conditionsLabel = RecorderRulesState.title

    /// That way is held while the app is not connected, as adding a condition is (`RecorderRulesState.holdsAdding`):
    /// the conditions are the recorder's own, read from it as their screen opens.
    public var holdsTheConditions: Bool { !model.connected }

    /// The menu's button, and the heading of the kinds it offers (the sort's is `ListWords.sortHeading`).
    public static let menuLabel = "並び順を変更"
    public static let kindHeading = "種類"

    /// The heading over the reservations of no genre when the list is grouped by genre, and the name of a channel
    /// that neither the guide nor the television gave one for.
    static let noGenreHeading = "ジャンルなし"
    static let unknownChannelName = "不明な局"

    /// What a row marks: a reservation that clashes with another, and one the recorder's own conditions made, which
    /// is what the kind of the same name lists.
    public static let conflictMark = "重複"
    public static let recorderMadeMark = AppModel.ReservationKind.automatic.label
    /// What a viewing reservation's row marks, held or waiting: it records nothing, and says no mode.
    public static let viewingMark = SheetWords.viewingName

    /// The button a swipe to the right on a waiting row offers, as the programme's sheet words it.
    public static let sendAgainLabel = ProgramSheetState.sendAgainLabel

    /// The heading over the reservations that wait to be sent, with how many.
    public static func waitingHeading(_ count: Int) -> String {
        "送信待ち \(Format.count(count)) 件"
    }

    /// What a waiting row says of the reservation under its title: the device and the disk where they are said, when
    /// it starts, the station, the mode where the tables know the code, and 時刻指定 where it follows no programme. A
    /// viewing reservation says 視聴予約 in the mode's place: its row carries the television's mode, which it is not
    /// sent with.
    public static func waitingDetails(_ waiting: PendingReservation, device: String?, disk: String?) -> String {
        var parts = [device, disk, Format.dateTime.string(from: waiting.request.start), waiting.serviceName]
            .compactMap { $0 }
        if waiting.kind == .viewing {
            parts.append(viewingMark)
        } else if let quality = Codes.quality(code: waiting.request.qualityCode) {
            parts.append(Codes.qualityLabel[quality] ?? quality)
        }
        if waiting.request.eventID == nil { parts.append("時刻指定") }
        return parts.joined(separator: " · ")
    }

    /// Under the screen's title: the kind shown when it is not all of them, how many, and how many of those are
    /// recording now or clash. A viewing reservation is counted among how many, and is never recording or clashing
    /// (`TVScheduleRow.reservation`).
    public var subtitle: String {
        let shown = model.shownReservations
        let recording = shown.filter(\.recording).count
        let clashing = shown.filter(\.conflict).count
        var parts: [String] = []
        if model.reservationKind != .all { parts.append(model.reservationKind.label) }
        parts.append("\(shown.count) 件")
        if recording > 0 { parts.append("\(ListWords.recordingMark) \(recording)") }
        if clashing > 0 { parts.append("\(Self.conflictMark) \(clashing)") }
        return parts.joined(separator: " · ")
    }

    /// Whether the list is narrowed to a kind or sorted otherwise than by time, which the menu's icon marks.
    public var narrowedOrSorted: Bool { !(model.reservationSort == .time && model.reservationKind == .all) }

    /// What a reservation's row says, on the reservations' list and in the search's results alike
    /// (`AppModel.listRow(for:dated:)`). How the parts are laid out and joined is each platform's.
    public struct Row: Equatable, Sendable {
        /// What tells it from the other rows (`Reservation.listKey`).
        public var id: RowKey
        /// `21:00`, or `11/23(月) 21:00` where the list is not under the days' headings.
        public var when: String
        /// `54分`.
        public var length: String
        /// What is marked of it: recording now (`ListWords.recordingMark`), clashing with another (`conflictMark`), a
        /// viewing reservation (`viewingMark`), and made by the recorder's own conditions (`recorderMadeMark`).
        public var recording: Bool
        public var conflict: Bool
        public var viewing: Bool
        public var madeByTheRecorder: Bool
        public var title: String
        /// In this order, each only where it is said: the device that holds it, the disk it records to, the station,
        /// the mode, the repeat and the genre.
        public var details: [String]
        /// The station's logo, nil for a station with none (`AppModel.logo(for:)`).
        public var logo: Data?
    }

    /// What is said under the list, and whether it is said as what went wrong, in red.
    public struct Line: Equatable, Sendable {
        public var says: String
        public var isAProblem: Bool
    }

    /// Under the list: what the app is doing with a device, and otherwise what went wrong -- the recorder's, and the
    /// television's where the recorder has nothing to say -- so that it is seen on this screen and not only on the
    /// others. Nil with nothing to say.
    public var line: Line? {
        if let busy = model.busy { return Line(says: busy, isAProblem: false) }
        let problem = model.problem(for: model.recorderSlot) ?? model.problem(for: model.televisionSlot)
        return problem.map { Line(says: $0.asABody, isAProblem: true) }
    }

    /// A device whose list on screen is old, and since when.
    public struct Stale: Identifiable, Sendable {
        public var device: DeviceSlot
        public var since: Date
        public var id: DeviceSlot { device }
    }

    /// A device that cannot be asked leaves its last list up, and what is on screen says how old that is -- above
    /// its rows only, so not while the kind shown leaves them out. The recorder's first.
    public var stale: [Stale] {
        [model.recorderSlot, model.televisionSlot].compactMap { device in
            guard let since = model.staleSince(for: device),
                  model.shownReservations.contains(where: { $0.device == device }) else { return nil }
            return Stale(device: device, since: since)
        }
    }

    /// What is said of such a list at `now`, which the screen moves on once a minute. The words never say less than
    /// one minute: a count of seconds would stand still until the next turn.
    public func staleLine(_ stale: Stale, at now: Date) -> String {
        let read = Self.ago(min(stale.since, now.addingTimeInterval(-60)))
        return "\(stale.device.label)の予約は\(read)に読んだものです"
    }

    /// How long ago, in numbers and in Japanese (5 分前, and hours and days as they come): the words are part of a
    /// Japanese sentence wherever the phone is set to, and 昨日 for a list read a day ago would say less than the
    /// count does.
    private static func ago(_ date: Date) -> String {
        date.formatted(.relative(presentation: .numeric).locale(Locale(identifier: "ja_JP")))
    }
}
