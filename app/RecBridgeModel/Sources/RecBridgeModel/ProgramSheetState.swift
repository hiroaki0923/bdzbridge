import Foundation
import Observation
import RecorderKit

/// One programme's sheet as the reader works it: what it holds of the reservation to be made -- where it goes
/// (予約先), the recorder's disk (録画先), the mode and the repeat -- what the recorder says it would clash with,
/// the one question or answer up at a time (`Ask`), and the requests of its own that are out. The screen lays the
/// sheet out and hands this the reader's presses; what each press does, what is offered and what is held back,
/// and what the sheet says, are here, where a test can hold them.
///
/// The programme says whether the recorder is already set to record it -- or will be, once a reservation
/// waiting on this phone reaches it. With a television saved the same is said of the television beside that,
/// each device under its own name, and a new reservation says where it goes: to a device that neither holds the
/// programme nor has it waiting (`AppModel.destinations(for:)`), so what one device holds neither stands in for
/// a reservation on the other nor is in the way of one. What is offered under it is the chosen device's: the
/// recorder's modes, repeats and what it would clash with (`RecorderDriver`), or the one mode and the repeats a
/// television is sent (`TVDriver`); and what the question before reserving says of the device is its driver's
/// too. The television is asked nothing until the reader reserves, and what that came to is said in the one
/// question or answer, a case of the result to a case of it (`say`).
///
/// With the recorder alone none of that is offered, and the sheet is the one it has always been. So with the
/// recorder's disk: a new reservation on the recorder says which disk it records to only while a USB disk that
/// takes recordings is known, and a reservation or a row that waits names its disk only off the internal one.
///
/// With a television saved, a programme on the air can be watched on it (テレビで見る): the television is switched to
/// the programme's station (`TVDriver.tune`). Nothing is sent as the sheet opens; the press is what reads the
/// television's power, and a television in standby is asked about before it is switched on. A programme not yet
/// begun can be reserved to watch instead (視聴予約), in the same place and never beside テレビで見る: at its start
/// the television switches itself to the station (`TVDriver.reserveToWatch`). It is asked about first, and goes
/// as a reservation goes, by the queue; one held is said with its delete, and one waiting as a waiting row is.
/// While the sheet is open, 視聴予約 gives way to テレビで見る as the programme begins, and both go as it ends
/// (`followTheClock`).
@MainActor
@Observable
public final class ProgramSheetState {
    public let program: GuideProgramRow
    @ObservationIgnored private let model: AppModel

    /// Starts at the mode chosen in the settings, and choosing another here is for this reservation only.
    public var quality: String
    public var repeating = "none"
    public private(set) var conflicts: [Reservation]?
    private(set) var checking = false

    /// What the one question or answer is for: the screen honours one at a time, and asking and reporting never
    /// happen at once. Reporting is here because the red line at the sheet's foot is below the fold.
    public enum Ask {
        /// A reservation on the device 録画予約 was for as its button was pressed. The question keeps that
        /// device, and its words and its button use no other: the lists can be read again while it is up. It
        /// keeps the recorder's disk the same way, as the reader picked it, and names it: nil, and no disk
        /// named, where no disk was there to pick.
        case reserve(DeviceSlot, disk: String?)
        case cancel(Reservation)
        case cancelPending(PendingReservation)
        case failed(String)
        /// The reservation is waiting instead of made, and the sentence for why. `stays`: the sheet is left
        /// open on the row, which waited before or does not go by itself.
        case kept(String, stays: Bool)
        /// Made, and what its device had to say of it; or made by a sending while the reader was deleting
        /// the row it waited in, said as such a sending says it. The device names the answer.
        case said(String, DeviceSlot)
        /// Making it would stop others from recording, or overlap others on its station, which the row's reason
        /// says: whether to make it all the same. `fresh`: it was asked for just now, so a no takes the row off
        /// again.
        case asks(PendingReservation, fresh: Bool)
        /// テレビで見る found the television in standby and sent it nothing: whether to switch it on and then to the
        /// station.
        case switchOnToWatch
        /// 視聴予約する: whether to reserve the programme to watch, said with what the television will do then.
        case reserveToWatch
    }

    public private(set) var ask: Ask?
    /// Set once the sheet is to close: the screen closes it.
    public private(set) var done = false
    /// The reservation whose own sheet is open for changing it.
    public var editing: Reservation?
    /// Set when the recorder's lists were let go of under this sheet, until another recorder is attached and
    /// asked what the reservation would clash with there; `checks` is what has it asked.
    @ObservationIgnored private var lastRecorderGone = false
    private var checks = 0
    /// What was under the sheet when it was last told (`movedUnderTheSheet`), or as it was made.
    @ObservationIgnored private var seen: UnderTheSheet?
    /// The device the reader picked under 予約先, for as long as it is free for the programme.
    private var chosen: DeviceSlot?
    /// The recorder's disk the reader picked under 録画先, kept as picked though it is no longer offered: a
    /// reservation to it is then refused when it is sent rather than sent to the internal disk in its place.
    /// Nil until a disk is picked, and every sheet starts on the internal disk. A disk refused for being no
    /// longer offered puts it on the internal disk, named, so that the next press does not ask for it again.
    public var chosenDisk: String?
    /// The device a reservation asked for here is for, from 録画予約する until what it came to has been said
    /// and closed: see `device`.
    private var turn: DeviceSlot?
    /// The line of a request of this sheet's own, while it is out: a reservation on either device, a waiting
    /// row sent again, the yes to making one all the same, and a delete of either device's reservation, each
    /// under its device's line for it. Nothing on the sheet can be pressed under it and the sheet cannot be
    /// closed (`holdsTheSheet`): what the request came to is said here, and a sheet that had gone would say it
    /// nowhere. A recorder's can be out for as long as a waking and the wait for its disk take.
    public private(set) var requestLine: String?
    /// How many of the programme's two moments, its start and its end, have passed while the sheet followed the
    /// clock (`followTheClock`). The clock is nothing Observation follows, so what the sheet offers by it reads
    /// this as well: `past`, 録画予約 and where it goes, the way to change a reservation, テレビで見る and the
    /// viewing reservation's place. Whatever was drawn from them is drawn again at each moment.
    private var moments = 0
    /// When the sheet's state was made, before anything was drawn from it: a moment of the programme's that passes
    /// between then and the following of the clock is counted as the following begins.
    @ObservationIgnored private let made = Date()
    /// How many requests of this sheet's own are out and not under `requestLine`: a delete of a waiting row, which
    /// waits for the queue's turn and puts up no line. A request to the television does not begin while there
    /// is one, nor one to the recorder. As it ends, such a request closes the sheet, or puts up its own answer
    /// and takes `requestLine` down, and one begun first would do that under the other's: the sheet gone while that
    /// answer is still out, or left open to be pressed and closed while its round runs -- a reservation on the
    /// recorder waits for the same queue's turn as the delete. Read by the television's five buttons --
    /// 録画予約する, もう一度送る, the way to change its reservation, whose sheet would send a request of its own,
    /// テレビで見る and 視聴予約する -- by the recorder's 録画予約する, もう一度送る, 予約を変更する and 予約を削除 for the same reason, and by
    /// the sheet's close, as `requestLine` is: the sheet is held for such a delete as for its other requests.
    private var others = 0

    /// A sheet for `program`, starting at the mode the settings hold (`AppModel.defaultQuality`).
    public init(program: GuideProgramRow, model: AppModel) {
        self.program = program
        self.model = model
        quality = model.defaultQuality
        seen = underTheSheet
    }

    // MARK: - what the sheet shows

    /// The recorder's reservation of this programme, and the television's, held apart.
    public var reservation: Reservation? { model.reservations(for: program).first { $0.device.kind == .recorder } }
    public var televisions: Reservation? { model.reservations(for: program).first { $0.device.kind == .television } }
    /// The rows waiting on this phone for the programme, the recorder's and the television's, each section's found by
    /// the kind of device it is about: the one in play.
    public func waiting(on kind: DeviceKind) -> PendingReservation? {
        model.pending(for: program, on: kind == .recorder ? model.recorderSlot : model.televisionSlot)
    }
    public var past: Bool {
        _ = moments
        return program.end <= Date()
    }

    /// The device 録画予約 is for, or nil when no device is free for the programme: the one the reader
    /// picked while it is free, and otherwise the first that is, the recorder before the television.
    ///
    /// In a home with two it is not read afresh in the middle of a reservation (`turn`). A television's
    /// leaves the television no longer free -- the row waits, or was made -- and falling back to the
    /// recorder there would change the section under the question or the answer, and have the recorder
    /// asked what a reservation would clash with (`check`) on account of one that was the television's.
    public var device: DeviceSlot? {
        _ = moments
        if let turn, model.destinations.count > 1 { return turn }
        let free = model.destinations(for: program)
        return chosen.flatMap { free.contains($0) ? $0 : nil } ?? free.first
    }

    /// Whether 録画予約 is offered for `device`: it is the device a new reservation goes to, and the programme
    /// is not over. Not for a programme already waiting there: a second reservation would only replace it in the
    /// queue.
    func offersAReservation(on device: DeviceSlot) -> Bool { self.device == device && !past }

    /// 予約先: where a new reservation goes, among the devices free for the programme. A choice with both free
    /// (`destinationChoices`); one fixed line where a home's other device holds the programme or has it waiting
    /// (`showsTheDestinationAlone`); and nothing in a home with one device, where there is nothing to say.
    var destinationChoices: [DeviceSlot]? {
        _ = moments
        let free = model.destinations(for: program)
        return free.count > 1 ? free : nil
    }

    var showsTheDestinationAlone: Bool {
        _ = moments
        return model.destinations(for: program).count <= 1 && model.destinations.count > 1
    }

    /// The reader picked another device under 予約先.
    public func choose(_ device: DeviceSlot) { chosen = device }

    /// The disk the reader picked while it is no longer offered: let go of since, still shown as a value under
    /// 録画先, and refused when it is sent. Nil while what was picked is offered, and while nothing was picked.
    var pickedAndGone: String? {
        chosenDisk.flatMap { RecorderDisk.offers($0, with: model.usbDisk) ? nil : $0 }
    }

    /// The disk the clashes are asked for: the one the row under 録画先 shows. Nil while that is a disk no longer
    /// offered, which is asked nothing: the clashes on another disk would not be the ones of the disk shown, and
    /// a reservation to it is refused before anything is sent.
    var checkedDisk: String? {
        pickedAndGone == nil ? model.diskOffered(chosenDisk) : nil
    }

    /// The disk the question before reserving names and the reservation is sent to: the one picked, or the
    /// internal disk where a picker was there and nothing was picked; nil where there was nothing to pick.
    var askedDisk: String? {
        chosenDisk ?? (model.diskChoices.isEmpty ? nil : RecorderDisk.internalID)
    }

    /// What a reservation on the recorder can be given, as its driver offers them: the weekly one only on the
    /// programme's own weekday (`RecorderDriver.repeats(startingAt:)`).
    public var repeatOptions: [String] { RecorderDriver.repeats(startingAt: program.start) }

    /// What a reservation on the television can be given: the one mode it records in, and the repeats it is sent
    /// for this programme. Nothing is said of what it would stop, which the television is asked when the reader
    /// reserves and not before.
    var televisionRepeatOptions: [String] { TVDriver.repeats(for: program) }

    /// The heading of the section about the recorder's reservation. With a television registered the sections
    /// are named for the device each is about -- レコーダー here, テレビ over the television's -- and what is in a
    /// section says the rest. With the recorder alone there is nothing to tell apart, and the heading says what it
    /// said before there was a television.
    var recordersHeading: String { model.tv != nil ? DeviceKind.recorder.label : "この番組は予約済みです" }

    /// The heading of the section of a row that waits for `device`, named for the device once a television is
    /// saved.
    public func waitingHeading(_ device: DeviceSlot) -> String {
        model.tv != nil ? "\(device.label)・送信待ち" : "この番組は送信待ちです"
    }

    /// Whether the way to the recorder's reservation's own sheet is offered: changing it happens there rather than
    /// here, so there is one place that does it and one set of pickers to keep right. Not where that sheet's change
    /// would be turned away: being recorded, or over.
    func offersChanging(_ reservation: Reservation) -> Bool {
        _ = moments
        return reservation.device.kind == .television ? !TVDriver.repeats(changing: reservation).isEmpty
            : RecorderDriver.whyNot(changing: reservation) == nil
    }

    /// Whether a button of the recorder's reservation -- its change and its delete -- is held back: while the
    /// recorder works, and while a request of this sheet's own is out (`others`).
    var holdsTheRecordersButtons: Bool { model.isBusy(for: model.recorderSlot) || others > 0 }

    /// The television's reservation: the way to change it is held back while a request of this sheet's own is out
    /// (its sheet would send one of its own), and its delete while the television works.
    var holdsChangingTheTelevisions: Bool { others > 0 }
    public var holdsDeletingTheTelevisions: Bool { model.isBusy(for: model.televisionSlot) }

    /// A row that waits for its device is neither sent again nor deleted while that device works, since a sending
    /// that is out may have it in hand; nor sent again while another request of this sheet's is out (`others`).
    func holdsSendingAgain(_ waiting: PendingReservation) -> Bool { model.isBusy(for: waiting.target) || others > 0 }
    func holdsDeletingWaiting(_ waiting: PendingReservation) -> Bool { model.holdsDeletingWaiting(waiting) }

    /// 録画予約する for the recorder: alive even while the recorder is being woken or cannot be reached at all, a
    /// reservation made now going to the queue and sent when the recorder next answers. Held while the recorder
    /// works and while a delete of this sheet's own is out (`others`), as the television's is.
    public var holdsReservingOnTheRecorder: Bool { model.working || others > 0 }

    /// 録画予約する for the television: held back by the television's work, and by a request of this sheet's own
    /// that is still out (`others`), never by the recorder's work as such.
    var holdsReservingOnTheTelevision: Bool { model.isBusy(for: model.televisionSlot) || others > 0 }

    /// Whether the sheet is held open, and nothing on it pressed: a request of its own is out (`requestLine`,
    /// `others`).
    public var holdsTheSheet: Bool { requestLine != nil || others > 0 }

    /// Whether テレビで見る is offered: a television is saved, connected or not -- the press says why at the door --
    /// and the programme is on the air now, by the rule the television's driver switches by
    /// (`TVDriver.whyNot(tuningTo:)`). Not before it begins, nor once it is over: the station would show another.
    public var offersWatching: Bool {
        _ = moments
        return model.tv != nil && TVDriver.whyNot(tuningTo: program) == nil
    }

    /// テレビで見る and 視聴予約する are held back by the television's work, and by a request of this sheet's own that is
    /// still out (`others`), as the television's other buttons are.
    public var holdsWatching: Bool { model.isBusy(for: model.televisionSlot) || others > 0 }

    /// Whether the viewing reservation's place is the sheet's at all: a television is saved and the programme has
    /// not begun, by the rule the driver's door goes by (`TVDriver.whyNot(watching:)`). Where テレビで見る is offered
    /// it is not, so the two are never side by side; a programme that is over has neither. A television takes a
    /// viewing reservation off its list as its programme begins.
    private var watchingAhead: Bool {
        _ = moments
        return model.tv != nil && TVDriver.whyNot(watching: program) == nil
    }

    /// The television's viewing reservation of the programme, said with its delete, while the programme is ahead.
    public var viewing: Reservation? { watchingAhead ? model.viewing(for: program) : nil }
    /// The viewing reservation waiting on this phone, said as a waiting row is, while the programme is ahead.
    public var viewingWaiting: PendingReservation? { watchingAhead ? model.viewingWaiting(for: program) : nil }

    /// Whether 視聴予約する is offered: the programme is ahead, with a television saved, connected or not -- the press
    /// says why at the door, and a reservation the television cannot be sent waits -- and none is held or waits. Not
    /// for a television known to have no viewing reservations, having turned one down as an operation it does not
    /// have (`AppModel.televisionHasNoViewing`): until it has, it is offered, since nothing else tells. Opening the
    /// sheet sends nothing.
    public var offersAViewingReservation: Bool {
        watchingAhead && !model.televisionHasNoViewing
            && model.viewing(for: program) == nil && model.viewingWaiting(for: program) == nil
    }

    /// What stands under the programme in テレビで見る's place, one at most and in this order: テレビで見る while it is on
    /// the air, and before it begins its viewing reservation held, or waiting, or 視聴予約する. Nothing before it begins
    /// where the television is known to have no viewing reservations and none is held or waits: the one it turned
    /// down waits, and is still said with its reason and its delete.
    public enum WatchingPlace: Equatable, Sendable {
        case watch
        case viewingHeld(Reservation)
        case viewingWaiting(PendingReservation)
        case reserveToWatch
    }

    public var watchingPlace: WatchingPlace? {
        if offersWatching { return .watch }
        if let viewing { return .viewingHeld(viewing) }
        if let viewingWaiting { return .viewingWaiting(viewingWaiting) }
        return offersAViewingReservation ? .reserveToWatch : nil
    }

    /// What the recorder answers when asked what a new reservation would clash with: the reservations whose hours
    /// it shares (`docs/xsrs-api.md`). Said as that rather than as 重複, the recorder's own mark: it has more than
    /// one tuner, so hours in common do not by themselves mean anything will be missed.
    public static let checkingLine = "時間が重なる予約を確認中"
    public static func clashes(_ count: Int) -> String { "時間が重なる予約が \(count) 件あります" }

    /// What the row of the clashes says once the recorder has answered: that no reservation shares the hours, or how
    /// many do.
    public static func conflictsLine(_ conflicts: [Reservation]) -> String {
        conflicts.isEmpty ? RecorderDriver.noClashes : clashes(conflicts.count)
    }

    /// What the recorder answers when asked what 録画予約 would clash with, as its row says it.
    public struct ClashRow: Equatable, Sendable {
        /// A question is out: `checkingLine` is said over whatever was answered before.
        public var checking: Bool
        /// The answer's line (`conflictsLine`), nil until there is one.
        public var line: String?
        /// The answer names some, said as a warning.
        public var clashes: Bool
        /// Each named by its start and its title.
        public var others: [String]

        /// Made on the main actor, where the sheet's words are.
        @MainActor
        public init(checking: Bool, answer conflicts: [Reservation]?) {
            self.checking = checking
            line = conflicts.map(ProgramSheetState.conflictsLine)
            clashes = !(conflicts?.isEmpty ?? true)
            others = (conflicts ?? []).map { "\(Format.dateTime.string(from: $0.start)) \($0.title)" }
        }
    }

    /// Under 録画予約 on the recorder alone: the television is asked nothing of what it would clash with.
    public var clashRow: ClashRow? {
        offersAReservation(on: model.recorderSlot) ? ClashRow(checking: checking, answer: conflicts) : nil
    }

    // MARK: - the sheet's words

    /// The sheet's title, and the words only this sheet says: where a new reservation goes, the section that makes
    /// one and its button, the way to the reservation's own sheet, and the two buttons of a row that waits. What it
    /// says as the other sheets do is `SheetWords`. The reservations' list says もう一度送る in the same word, under a
    /// waiting row's swipe (`ReservationsState`).
    public static let sheetTitle = "番組"
    public static let destination = "予約先"
    public static let reserveHeading = "録画予約"
    public static let reserveLabel = "録画予約する"
    public static let changeLabel = "予約を変更する"
    public static let sendAgainLabel = "もう一度送る"
    public static let deleteWaitingLabel = "送信待ちの予約を削除"

    /// テレビで見る, and the question before a television in standby is switched on for it with its yes: the remote's
    /// word for switching a device on (`RemoteState.confirmLabel`). Its no is `SheetWords.cancelLabel`.
    public static let watchLabel = "テレビで見る"
    public static let switchOnQuestion = "テレビの電源を入れて切り替えますか？"
    public static let switchOnLabel = RemoteState.confirmLabel

    /// 視聴予約する, the question before it with what the television will do, and its yes; the line of one held, and
    /// its delete, with the question before that; and the line of one waiting, whose buttons are a waiting row's.
    public static let reserveToWatchLabel = "視聴予約する"
    public static let reserveToWatchQuestion = "視聴予約しますか？"
    public static let reserveToWatchMessage = "開始時刻になると、テレビがこの番組に切り替わります。"
        + "テレビの電源が切れているときは、開始の約 1 分前に電源が入ります。"
    public static let reserveToWatchAction = "予約する"
    public static let viewingReservedLine = "視聴予約済みです"
    public static let deleteViewingLabel = SheetWords.deleteViewingLabel
    public static let viewingWaitingLine = "視聴予約は送信待ちです"

    /// The mode of the recorder's reservation as its section says it: by its name, and - where its code is none the
    /// tables know. Not the words a picker offers it in, which the reservation's own sheet says
    /// (`ReservationSheetState.qualityShown`).
    public static func qualityName(_ reservation: Reservation) -> String { reservation.qualityName ?? "-" }

    /// The mode and the repeat a row that waits asks for, in the words they were offered in: - and しない where its
    /// codes are none the tables know.
    static func qualityShown(_ waiting: PendingReservation) -> String {
        Codes.quality(code: waiting.request.qualityCode).map(SheetWords.qualityLabel) ?? "-"
    }

    static func repeatShown(_ waiting: PendingReservation) -> String {
        Codes.repeatLabel[Codes.repeatName(code: waiting.request.repeatCode) ?? ""] ?? "しない"
    }

    /// The one mode a television records in, as 録画予約 for it says it.
    static var televisionsQuality: String { SheetWords.qualityLabel(TVDriver.recordsIn) }

    // MARK: - the question or the answer

    /// The question or the answer up, as the screens draw it.
    public var asked: AppModel.Asked<Ask>? {
        ask.map { asked in
            let action: (label: String, destructive: Bool)? = switch asked {
            case .reserve: ("予約する", false)
            case .cancel, .cancelPending: (SheetWords.confirmDeleteLabel, true)
            case .asks: (SheetWords.allTheSameLabel, false)
            case .switchOnToWatch: (Self.switchOnLabel, false)
            case .reserveToWatch: (Self.reserveToWatchAction, false)
            case .failed, .kept, .said: nil
            }
            return AppModel.Asked(asked, key: Self.key(asked), title: title(for: asked), message: message(for: asked),
                                  action: action)
        }
    }

    /// What tells one question or answer from another, for a press that comes back with it: all of it, as it is
    /// described.
    private static func key(_ asked: Ask) -> String { String(describing: asked) }

    /// 削除 throughout, as in the rest of the app, and not 取り消す beside the question's own キャンセル.
    private func title(for asked: Ask) -> String {
        switch asked {
        case .cancel(let reservation): SheetWords.deleteQuestion(of: reservation)
        case .cancelPending: SheetWords.deletePendingQuestion
        case .failed: SheetWords.failureTitle
        case .kept(_, let stays): stays ? "送信待ちのままです" : SheetWords.keptTitle
        case .said(_, let device): SheetWords.saidTitle(device)
        case .asks: SheetWords.allTheSameQuestion
        case .switchOnToWatch: Self.switchOnQuestion
        case .reserveToWatch: Self.reserveToWatchQuestion
        case .reserve(let device, _) where device.kind == .recorder && model.offline: RecorderDriver.keepingTitle
        case .reserve: "この番組を録画予約しますか？"
        }
    }

    /// What the question or the answer says under its title.
    private func message(for asked: Ask) -> String {
        switch asked {
        case .reserve(let device, let named):
            let mode = device.kind == .television ? TVDriver.recordsIn : quality
            let disk = named.map { " · " + model.diskLabel($0) } ?? ""
            let confirming = device.kind == .television ? TVDriver.confirming
                : RecorderDriver.confirming(away: model.offline)
            return "\(Format.dateTime.string(from: program.start)) \(program.serviceName)\n"
                + "\(Codes.qualityLabel[mode] ?? mode) · \(Codes.repeatLabel[repeating] ?? repeating)" + disk + "\n"
                + confirming
        case .cancel(let reservation):
            return SheetWords.deleteMessage(of: reservation, fromTheList: false)
        case .cancelPending(let waiting):
            return SheetWords.deleteMessage(of: waiting)
        case .failed(let said), .said(let said, _):
            return said.asABody
        case .kept(let why, _):
            return "\(Format.dateTime.string(from: program.start)) \(program.serviceName)\n" + why
        case .asks(let held, _):
            // The reason without the sentence about a button this question does not have. The consent is to
            // the reason whole, as it stands on the row.
            return held.question ?? held.problem ?? ""
        case .switchOnToWatch:
            return ""
        case .reserveToWatch:
            return "\(Format.dateTime.string(from: program.start)) \(program.serviceName)\n"
                + Self.reserveToWatchMessage
        }
    }

    /// The reader pressed the button that does something (the action of `asked`).
    public func act(on asked: Ask) {
        switch asked {
        case .reserve(let device, let named):
            reserve(on: device, disk: named)
        case .cancel(let reservation):
            // Held under its device's line, as this sheet's other requests to either device are.
            requestLine = line(TVDriver.deletingLine, or: RecorderDriver.deletingLine, on: reservation.device)
            Task {
                let deleted = await model.cancel(reservation)
                requestLine = nil
                switch deleted {
                case .done: done = true
                case .notDone(let why): ask = .failed(why)
                }
            }
        case .cancelPending(let waiting):
            others += 1
            Task {
                // A row is not deleted while the device it waits for works, and stays on the sheet then: a
                // sending begun under the question may have it in hand. One a sending made first is said as
                // made, and the sheet closes once that is read. By the row itself: a recording and a viewing
                // reservation of the programme can wait for the television side by side.
                let instead = await model.deleteWaiting(waiting)
                others -= 1
                if let instead {
                    ask = .said(instead, waiting.target)
                } else {
                    done = !model.pending.contains { $0.id == waiting.id }
                }
            }
        case .asks(let held, let fresh):
            let device = held.target
            request(under: line(TVDriver.sendingLine, or: RecorderDriver.sendingLine, on: device), on: device,
                    fresh: fresh) {
                await self.model.consent(to: held, askedForJustNow: fresh)
            }
        case .switchOnToWatch:
            watch(switchingOn: true)
        case .reserveToWatch:
            // Under the television's own line for it, the sheet held, by the queue's road as a reservation goes.
            request(under: TVDriver.reservingToWatchLine, on: model.televisionSlot, fresh: true) {
                await self.model.reserveToWatch(self.program)
            }
        case .failed, .kept, .said:
            break
        }
    }

    /// The reader pressed the button that closes (the closing of `asked`).
    public func close(_ asked: Ask) {
        switch asked {
        case .kept(_, let stays):
            if stays { turn = nil } else { done = true }
        case .said:
            done = true
        case .asks(let held, let fresh):
            Task {
                await model.decline(held, askedForJustNow: fresh)
                turn = nil
            }
        case .reserve, .cancel, .cancelPending, .failed:
            turn = nil
        case .switchOnToWatch, .reserveToWatch:
            break
        }
    }

    /// The question or the answer has gone from the screen, after whichever button was pressed.
    public func askClosed() { ask = nil }

    // MARK: - the reader's presses

    /// 録画予約する for the recorder. With a disk picked and let go of since, what 予約する would do is done at once:
    /// the question would promise a registration the recorder's driver is about to refuse.
    func reserveOnTheRecorder() {
        let recorder = model.recorderSlot
        turn = recorder
        if let gone = pickedAndGone {
            reserve(on: recorder, disk: gone)
        } else {
            ask = .reserve(recorder, disk: askedDisk)
        }
    }

    /// 録画予約する for the television.
    func reserveOnTheTelevision() {
        let television = model.televisionSlot
        (turn, ask) = (television, .reserve(television, disk: nil))
    }

    /// 予約を削除, for either device's reservation.
    public func delete(_ reservation: Reservation) { ask = .cancel(reservation) }

    /// 送信待ちの予約を削除.
    public func deleteWaiting(_ waiting: PendingReservation) { ask = .cancelPending(waiting) }

    /// 予約を変更する: the reservation's own sheet.
    public func change(_ reservation: Reservation) { editing = reservation }

    /// テレビで見る: the television switched to the programme's station. One in standby is sent nothing, and the sheet
    /// asks whether to switch it on (`Ask.switchOnToWatch`), whose yes switches it on and then to the station.
    public func watchOnTheTelevision() { watch(switchingOn: false) }

    /// 視聴予約する: asked first (`Ask.reserveToWatch`), and nothing sent until the yes.
    public func reserveToWatch() { ask = .reserveToWatch }

    /// もう一度送る, for a row that waits with a refusal: asking again gets the same answer until whatever it names
    /// has changed, which only the reader can know.
    public func sendAgain(_ waiting: PendingReservation) {
        let device = waiting.target
        request(under: line(TVDriver.sendingLine, or: RecorderDriver.sendingLine, on: device), on: device,
                fresh: false) {
            await self.model.sendAgain(waiting)
        }
    }

    // MARK: - what the model does under the sheet

    /// The sheet has opened. The queue on screen is otherwise read when the reservations tab has been opened or a
    /// device was connected to, and a programme that waits for the television unread would be offered here as
    /// one it can still be reserved on. With the recorder alone the sheet reads what it always has.
    public func opened() async {
        if model.tv != nil { await model.loadPending() }
    }

    /// Counts the programme's start and then its end, each that is still to come, as it passes (`moments`), so that
    /// what the sheet offers by the clock is offered afresh while it is open: テレビで見る in the place of 視聴予約する
    /// as the programme begins, and neither, nor 録画予約, once it is over. A wake that comes early by the clock the
    /// dates are read by sleeps again for what is left. Returns once both have passed, or as soon as the task it is
    /// awaited in is cancelled. The screen awaits it after `opened`, in the task the sheet's opening has, which ends
    /// it as the sheet goes; a moment that passed since the state was made, while the sheet opened, is counted
    /// first, since the screen may have been drawn before it. Nothing is sent by it, and a press that comes in
    /// after a moment and before the screen is drawn again is turned away at its door.
    public func followTheClock() async {
        let startAndEnd = [program.start, program.end]
        if startAndEnd.contains(where: { made < $0 && $0 <= Date() }) { moments += 1 }
        for moment in startAndEnd where Date() < moment {
            while Date() < moment {
                do {
                    try await Task.sleep(for: .seconds(max(0, moment.timeIntervalSinceNow)))
                } catch {
                    return
                }
            }
            moments += 1
        }
    }

    /// What the sheet is told of when it moves (`movedUnderTheSheet`): where 録画予約 goes, and what the model does
    /// under the sheet that it lets go of something for or asks again at.
    public struct UnderTheSheet: Equatable, Sendable {
        var device: DeviceSlot?
        var recordersLetGo: Int
        var usbDisk: RecorderDisk?
        var televisionsLetGo: Int
        var recordersAttached: Int
    }

    /// For the screen to follow, and to tell the sheet of each time it moves (`movedUnderTheSheet`).
    public var underTheSheet: UnderTheSheet {
        UnderTheSheet(device: device, recordersLetGo: model.timesLetGo(of: model.recorderSlot), usbDisk: model.usbDisk,
                      televisionsLetGo: model.timesLetGo(of: model.televisionSlot),
                      recordersAttached: model.timesAttached)
    }

    /// What is under the sheet has moved since it was last told, or since it was made: each part that moved is
    /// answered, in this order. What an answer moves itself, 録画予約's device as a question it held goes, is
    /// answered at the next telling, which its move brings: it is taken as seen only from what was there as this
    /// began.
    public func movedUnderTheSheet() {
        let now = underTheSheet
        let before = seen ?? now
        seen = now
        if now.device != before.device { deviceChanged(to: now.device) }
        if now.recordersLetGo != before.recordersLetGo { recordersListsLetGo() }
        if now.usbDisk != before.usbDisk { usbDiskChanged() }
        if now.televisionsLetGo != before.televisionsLetGo { televisionsListsLetGo() }
        if now.recordersAttached != before.recordersAttached { recorderAttached() }
    }

    /// 録画予約 changed devices. A repeat picked under the recorder is not carried to the television, which is not
    /// sent all of them: whenever 録画予約 becomes the television's, by the reader's choice or by the recorder
    /// turning out to hold the programme, it starts from none.
    private func deviceChanged(to device: DeviceSlot?) {
        if device?.kind == .television { repeating = "none" }
    }

    /// The recorder's lists were let go of (`AppModel.timesForgotten`). The programme is the broadcast's, and the
    /// sheet stays. What it holds of that recorder goes: the reservation picked for deletion, whose number would
    /// go to the next recorder, and the clashes that recorder named, which the next one attached is asked for. A
    /// reservation's sheet open over this one closes itself. What the reader picked of the recorder goes too: a
    /// disk picked, and the question that names one off the internal disk, a disk of the recorder let go of. One
    /// naming none, as in a home with no USB disk, stays.
    private func recordersListsLetGo() {
        if case .cancel(let picked) = ask, picked.device.kind == .recorder { ask = nil }
        if case .reserve(let device, let named?) = ask, device.kind == .recorder,
           named != RecorderDisk.internalID {
            (ask, turn) = (nil, nil)
        }
        chosenDisk = nil
        conflicts = nil
        lastRecorderGone = true
    }

    /// The USB disk known changed. A disk let go of while the question that names it is up: the question would
    /// promise a registration the recorder's driver is about to refuse. It goes, as above, and 録画予約する says why.
    private func usbDiskChanged() {
        if case .reserve(let device, let named?) = ask, device.kind == .recorder,
           !RecorderDisk.offers(named, with: model.usbDisk) {
            (ask, turn) = (nil, nil)
        }
    }

    /// The television's lists were let go of (`AppModel.tvTimesForgotten`). A television's reservation picked for
    /// deletion is not the recorder's to take, and goes with them. So does the question whether to make a
    /// reservation all the same there: the names in it are that television's. So does the question
    /// whether to switch it on: it was about a television that was in standby.
    private func televisionsListsLetGo() {
        if case .cancel(let picked) = ask, picked.device.kind == .television { ask = nil }
        if case .asks(let held, _) = ask, held.target.kind == .television { (ask, turn) = (nil, nil) }
        if case .switchOnToWatch = ask { ask = nil }
    }

    /// A recorder was attached (`AppModel.timesAttached`): after the lists of the last were let go of, it is asked
    /// what the reservation would clash with.
    private func recorderAttached() {
        guard lastRecorderGone else { return }
        lastRecorderGone = false
        checks += 1
    }

    /// What has the recorder asked again what a reservation would clash with (`check`), for the screen to run it
    /// whenever this changes. It says whether 録画予約 is the television's, so that the recorder is asked when the
    /// section becomes its own again, and only that of the device: with the recorder alone it is what it was. The
    /// disk is in it, so that the clashes asked are the ones on the disk the row under 録画先 shows, and none while
    /// that is a disk let go of.
    public var checkKey: String {
        "\(program.id)-\(quality)-\(repeating)-\(checkedDisk ?? "")-\(checks)"
            + (device?.kind == .television ? "-tv" : "")
    }

    /// Asks the recorder what the reservation would clash with. Only where 録画予約 is the recorder's: nothing is
    /// asked of the recorder on account of a reservation that goes to the television. Nor for a disk let go of
    /// (`checkedDisk`), whose row then shows nothing: the clashes said before were for a disk that is no longer the
    /// one shown. A USB disk the slot did not answer while it was waited for is said by the model, and the sheet
    /// goes back to the internal disk, asked afresh.
    public func check() async {
        guard device?.kind == .recorder, !past else { return }
        guard let disk = checkedDisk else {
            (conflicts, checking) = (nil, false)
            return
        }
        guard model.connected else { return }
        checking = true
        let found = await model.conflicts(for: program, quality: quality, repeating: repeating, disk: disk)
        // A check that set out before the row changed comes back all the same (the recorder's requests are not
        // given up halfway), and what it found is for what the row showed then.
        guard !Task.isCancelled else { return }
        conflicts = found
        checking = false
        if found == nil, model.diskCannotBeHad(disk) { chosenDisk = RecorderDisk.internalID }
    }

    // MARK: - requests

    /// 予約する: a reservation on `device`, sent with the disk the question named, or the internal disk where it
    /// named none. The mode and the repeat are read now, as the question showed them, and not when the request
    /// sets out. A disk that cannot be had -- no longer offered, or not answered by the slot while it was waited
    /// for -- is refused by the recorder's driver before anything is queued or sent, and the sheet goes back to
    /// the internal disk, named, with the television beside it under 予約先 where it is free.
    private func reserve(on device: DeviceSlot, disk named: String?) {
        let (quality, repeating) = (quality, repeating)
        let sent = named ?? RecorderDisk.internalID
        request(under: line(TVDriver.reservingLine, or: RecorderDriver.reservingLine, on: device), on: device,
                fresh: true) {
            let came = await self.model.reserve(self.program, on: device, quality: quality, repeating: repeating,
                                                disk: sent)
            if self.model.diskCannotBeHad(sent) { self.chosenDisk = RecorderDisk.internalID }
            return came
        }
    }

    /// What テレビで見る asks of the television, under its driver's line, the sheet held while it is out: switched to the
    /// station, or, on the yes, switched on first. Taken, nothing is said: the television's screen says it. In
    /// standby, the question; not done, the driver's sentence. A key the television does not list cannot come of it,
    /// and would be said as the remote says one.
    private func watch(switchingOn: Bool) {
        requestLine = switchingOn ? TVDriver.switchingOnLine : TVDriver.tuningLine
        Task {
            let came = switchingOn ? await model.switchOnAndTune(to: program) : await model.tune(to: program)
            requestLine = nil
            switch came {
            case .pressed, .switchedOn: break
            case .inStandby: ask = .switchOnToWatch
            case .notListed: ask = .failed(RemoteState.notListed)
            case .notDone(let why): ask = .failed(why)
            }
        }
    }

    /// The line a request of this sheet's is held under, as the device's driver puts it up: the recorder's names
    /// the recorder once a television is saved beside it (`RecorderDriver.line(_:withATelevisionSaved:)`).
    private func line(_ television: String, or recorder: String, on device: DeviceSlot) -> String {
        device.kind == .television ? television : RecorderDriver.line(recorder, withATelevisionSaved: model.tv != nil)
    }

    /// What this sheet asks for a reservation: one on a device, a waiting row sent again, or the yes to making
    /// one all the same. What it came to is said (`say`), and with nothing put up and the sheet staying, 録画予約
    /// is read afresh. `line` is the line of `device`, the one the request is for, and is up for as long as that
    /// is out (`requestLine`).
    private func request(under line: String, on device: DeviceSlot, fresh: Bool,
                         _ work: @escaping @MainActor () async -> Reserved?) {
        requestLine = line
        Task {
            let came = await work()
            requestLine = nil
            say(came, on: device, fresh: fresh)
            if ask == nil, !done { turn = nil }
        }
    }

    /// What a reservation, or a waiting row sent again, came to on `device`, as this sheet says it and what it
    /// does then: a case of the result to a case of the question or answer. `fresh` is a reservation asked for
    /// just now, on this sheet, and not a row that was waiting before: it travels with the question whether to
    /// make it all the same, however often that is asked again.
    ///
    /// Made closes the sheet, after what there is to say of it. Kept closes it too, the row then being on the
    /// reservations tab -- but not over a row that was waiting before, nor over one that carries a reason which
    /// is not what is being said (`Reserved.leftForTheReader`): that row was not sent at all, and waits for the
    /// reader whatever its device does next, so the sheet is left open on its section. Nil is nothing to say: the
    /// sections say what became of the row.
    private func say(_ came: Reserved?, on device: DeviceSlot, fresh: Bool) {
        guard let came else { return }
        switch came {
        case .made(nil): done = true
        case .made(let more?): ask = .said(more, device)
        case .asks(let held): ask = .asks(held, fresh: fresh)
        case .waiting(_, let why): ask = .kept(why, stays: !fresh || came.leftForTheReader)
        case .notDone(let why): ask = .failed(why)
        }
    }
}

/// Each state is one opening of one programme, so the object itself is what tells one from another: what a
/// screen that presents a state keys the presentation by.
extension ProgramSheetState: Identifiable {}

// MARK: - what each section says

extension ProgramSheetState {
    /// A device's reservation of the programme as its section says it.
    public struct HeldRow: Equatable, Sendable {
        /// レコーダー or テレビ with a television saved; この番組は予約済みです for the recorder's in a home with none.
        public var heading: String
        /// The mode by its name (`qualityName`); nil on a television's, whose section says none.
        public var quality: String?
        public var repeating: String
        /// The disk, only off the internal disk (`AppModel.diskShown`).
        public var disk: String?
        public var recording: Bool
        public var offersChanging: Bool
        public var changingHeld: Bool
        public var deletingHeld: Bool
        /// The television's line, under its section; nil on the recorder's, whose line is the sheet's foot's.
        public var problem: String?
    }

    /// What the section of `reservation`, the recorder's (`reservation`) or the television's (`televisions`), says.
    public func heldRow(_ reservation: Reservation) -> HeldRow {
        let onTV = reservation.device.kind == .television
        return HeldRow(
            heading: onTV ? DeviceKind.television.label : recordersHeading,
            quality: onTV ? nil : Self.qualityName(reservation),
            repeating: SheetWords.repeatShown(reservation), disk: model.diskShown(reservation),
            recording: reservation.recording, offersChanging: offersChanging(reservation),
            changingHeld: onTV ? holdsChangingTheTelevisions : holdsTheRecordersButtons,
            deletingHeld: onTV ? holdsDeletingTheTelevisions : holdsTheRecordersButtons,
            problem: onTV ? model.problem(for: model.televisionSlot)?.asABody : nil)
    }

    /// A reservation waiting on this phone, as its section says it, or a viewing reservation's in テレビで見る's place.
    public struct WaitingRow: Equatable, Sendable {
        /// レコーダー・送信待ち and the like (`waitingHeading`); for a viewing reservation `viewingWaitingLine`, said as
        /// its line.
        public var heading: String
        /// What was asked for (`qualityShown`, `repeatShown`, the disk off the internal one); all nil for a viewing
        /// reservation, which records nothing.
        public var quality: String?
        public var repeating: String?
        public var disk: String?
        /// What the device said as it refused it, as a body says it; nil until it is refused.
        public var refusal: String?
        /// When it goes (`PendingQueue.notYetAt`), said while it has not been refused.
        public var notYet: String
        /// もう一度送る, offered once the device has refused it.
        public var offersSendingAgain: Bool
        public var sendingAgainHeld: Bool
        public var deletingHeld: Bool
    }

    /// What the section of `waiting`, or the viewing reservation's place where it is one, says.
    public func waitingRow(_ waiting: PendingReservation) -> WaitingRow {
        let viewing = waiting.kind == .viewing
        return WaitingRow(
            heading: viewing ? Self.viewingWaitingLine : waitingHeading(waiting.target),
            quality: viewing ? nil : Self.qualityShown(waiting),
            repeating: viewing ? nil : Self.repeatShown(waiting),
            disk: viewing ? nil : model.diskShown(waiting), refusal: waiting.problem?.asABody,
            notYet: PendingQueue.notYetAt(waiting.target), offersSendingAgain: waiting.problem != nil,
            sendingAgainHeld: holdsSendingAgain(waiting), deletingHeld: holdsDeletingWaiting(waiting))
    }
}

extension ProgramSheetState {
    /// 録画予約 as the sheet offers it, for the one device it goes to.
    public struct NewReservation: Equatable, Sendable {
        public var device: DeviceSlot
        /// The two devices, where both are free (`destinationChoices`).
        public var destinations: [DeviceSlot]?
        /// The one device, said as a value, where the other holds or waits for the programme already.
        public var destinationAlone: String?
        /// The recorder's disks (`AppModel.newDiskRow`); nil on a television.
        public var disk: AppModel.DiskRow?
        /// The modes a picker offers; on a television none, and its one mode is `qualityAlone`.
        public var qualities: [String]
        public var qualityAlone: String?
        public var repeats: [String]
        /// What it would clash with (`clashRow`); nil on a television.
        public var clashes: ClashRow?
        public var held: Bool
    }

    /// 録画予約, on the recorder where it is offered there and otherwise on the television; nil where neither is.
    public var newReservation: NewReservation? {
        guard let device = [model.recorderSlot, model.televisionSlot].first(where: { offersAReservation(on: $0) })
        else { return nil }
        let onTV = device.kind == .television
        return NewReservation(
            device: device, destinations: destinationChoices,
            destinationAlone: showsTheDestinationAlone ? device.label : nil,
            disk: onTV ? nil : model.newDiskRow(chosen: chosenDisk),
            qualities: onTV ? [] : RecorderDriver.recordsIn,
            qualityAlone: onTV ? Self.televisionsQuality : nil,
            repeats: onTV ? televisionRepeatOptions : repeatOptions,
            clashes: clashRow, held: onTV ? holdsReservingOnTheTelevision : holdsReservingOnTheRecorder)
    }

    /// 録画予約する, on the device it is offered for; nothing while it is held.
    public func reserve() {
        guard let offer = newReservation, !offer.held else { return }
        if offer.device.kind == .television { reserveOnTheTelevision() } else { reserveOnTheRecorder() }
    }
}
