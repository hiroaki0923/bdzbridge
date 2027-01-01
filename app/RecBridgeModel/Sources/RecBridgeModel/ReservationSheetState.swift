import Foundation
import Observation
import RecorderKit

/// One reservation's sheet as the reader works it: the reservation as the device that holds it has it -- the
/// recorder, or the television -- what can still be changed of it and the change to send, its delete, and the
/// one question or report up at a time. The screen lays it out and hands this the reader's presses.
///
/// It does not go through the guide, so it works for a reservation whose programme has dropped out of the eight
/// days the recorder publishes, and for one that records by time only.
///
/// A television's viewing reservation (視聴予約) is shown by that name, with its station, its start and its length,
/// and deleted: nothing of how it records is said, having none, and no change is offered, having nothing to change
/// (`TVDriver.whyNot(changing:)`).
///
/// A television's is shown, changed and deleted. What can be changed of how it records is its repeat, until it begins,
/// to what its driver offers (`TVDriver.repeats(changing:)`): the sheet has no rule of its own, and offers nothing
/// the change's door would turn away. A recorder's is offered the modes and the repeats its driver lists
/// (`RecorderDriver.recordsIn`, `repeats(changing:)`) while its driver would change it at all
/// (`RecorderDriver.whyNot(changing:)`), and what the sheet says of one in words of the recorder's is its
/// driver's too. The start and the end of a recording made by its times can be changed on either device, by the rules
/// of the sheet that reserves by time (`times`, `PickedTimes`). What the change came to is said in the sheet's one
/// question or report, under the device's name when something is to be added to a change made. While a request of the
/// sheet's own is out, the change or the delete, its device's line for it is on the sheet, nothing on it can be
/// pressed and the sheet cannot be closed, for either device's row: what the request came to is said here, and a
/// sheet that had gone would say it nowhere. A recorder's can be out for as long as a waking and the wait for its
/// disk take. Whatever is held back, said in red or reported as a failure is the row's own device's, and the other
/// device's work and trouble are left out of it.
@MainActor
@Observable
public final class ReservationSheetState {
    public let reservation: Reservation
    @ObservationIgnored private let model: AppModel

    /// The question before a delete is up.
    private(set) var confirming = false
    private(set) var failure: String?
    /// The programme of the guide the reservation is of, once it has been looked up, for what it is about.
    public private(set) var program: GuideProgramRow?
    /// Set once the sheet's own work is over: a delete or a change made, or the report of one closed (`done`).
    private var finished = false
    /// How many times the lists of the device that holds the row had been let go of as the sheet was made.
    @ObservationIgnored private let letGoAsMade: Int
    /// What the pickers hold, seeded from the device and compared against it to know whether to offer the change.
    public var quality = ""
    public var repeating = ""
    /// The start and the end as the pickers hold them, and as they stood before any was picked: nil for a reservation
    /// that is not made by its times.
    private var picked: PickedTimes?
    @ObservationIgnored private let held: PickedTimes?
    /// The disk the reader moved it to, nil while it is left on its own, kept as picked: a move to a disk let go
    /// of since is refused when it is sent, not sent to another. Moved back, it is nil again, so that what the
    /// recorder holds it on is kept (`RecorderDriver.update`).
    private var movedTo: String?
    /// A change made, and what its device added to it, said before the sheet closes.
    private var said: String?
    /// A change of the recorder's not sent because the disk it goes to cannot be had: its report leaves the sheet
    /// open, the sentence asking for another disk on this sheet's picker, which offers what is left.
    @ObservationIgnored private var anotherDiskWanted = false
    /// The line of a request of this sheet's own to the device that holds the row, while it is out.
    public private(set) var requestLine: String?

    public init(reservation: Reservation, model: AppModel) {
        self.reservation = reservation
        self.model = model
        letGoAsMade = model.timesLetGo(of: reservation.device)
        held = reservation.isByItsTimes
            ? PickedTimes(start: reservation.start, durationSec: reservation.durationSec) : nil
        picked = held
    }

    /// Set once the sheet is to close, and the screen closes it: its own work is over, or the lists of the device
    /// that holds the row were let go of since it was made (`AppModel.timesLetGo(of:)`), with a request of its own
    /// out or not.
    public var done: Bool { finished || model.timesLetGo(of: reservation.device) != letGoAsMade }

    /// The sheet has opened: the pickers start from what the device holds, and the programme is looked up.
    public func opened() async {
        quality = reservation.qualityName ?? RecorderDriver.recordsIn.first ?? "LSR"
        repeating = reservation.repeatName ?? "none"
        picked = held
        program = await model.program(for: reservation)
    }

    // MARK: - what the sheet shows

    /// A recorder's row the change's door would turn away -- being recorded, or over -- by its driver's rule
    /// (`RecorderDriver.whyNot(changing:)`): it is shown as values, and no change is offered.
    var settled: Bool { RecorderDriver.whyNot(changing: reservation) != nil }
    public var onTelevision: Bool { reservation.device.kind == .television }
    /// A viewing reservation: said by that name, its mode, its repeat and its marks left out.
    public var isViewing: Bool { reservation.kind == .viewing }

    /// What a recorder's row can be given, as its driver offers them: the weekly one only on its own weekday, and the
    /// one by the programme's name only where it follows a programme. Once its times are picked other than they are,
    /// what a reservation by time is offered at the start picked.
    public var repeatOptions: [String] {
        otherTimes?.repeats(onA: .recorder) ?? RecorderDriver.repeats(changing: reservation)
    }

    /// What a television's row can be changed to, the row's own repeat among them: none once its programme has
    /// begun, and none for a repeat that has no name here. By the start picked, as a recorder's is.
    var televisionsRepeats: [String] {
        let own = TVDriver.repeats(changing: reservation)
        return own.isEmpty ? [] : otherTimes?.repeats(onA: .television) ?? own
    }

    /// Nothing of it can be changed: for a television's, no repeat can be sent; for the recorder's, `settled`.
    private var fixed: Bool { onTelevision ? televisionsRepeats.isEmpty : settled }

    // MARK: - its times

    /// The start and the end for the pickers, under `ByTimeWords.starts` and `ends`: nil where they are said as values,
    /// for a reservation that follows a programme, a viewing one, and one that can no longer be changed.
    public var times: PickedTimes? { fixed ? nil : picked }

    /// The times picked, where they are other than the reservation's.
    private var otherTimes: PickedTimes? { picked != held ? picked : nil }

    /// The reader picked a start. A repeat not offered for it goes back to none, as on the sheet that reserves by time.
    public func choose(start: Date, now: Date = Date()) {
        picked?.choose(start: start, now: now)
        dropTheRepeatNotOffered()
    }

    /// The reader picked an end.
    public func choose(end: Date) {
        picked?.choose(end: end)
        dropTheRepeatNotOffered()
    }

    private func dropTheRepeatNotOffered() {
        guard let otherTimes else { return }
        repeating = otherTimes.keeping(repeating, onA: reservation.device.kind)
    }

    /// The line under the pickers. Times left as the reservation's are warned of in nothing: a recorder's that has
    /// begun, and is not recording by its flag, can still be given another mode. Nil where there are no pickers.
    public func timesLine(now: Date = Date()) -> PickedTimes.Line? {
        otherTimes == nil ? times?.length : times?.line(now: now)
    }

    /// Whether the change is offered: for a television's row, its repeat and its times, and only while it has a
    /// picker, the one mode it records in being no choice made; for the recorder's, any of its pickers. Not while the
    /// times picked would be turned away.
    public var changed: Bool { changed(now: Date()) }

    /// The same as of `now`, for a screen that draws its button again as a start passes.
    public func changed(now: Date) -> Bool {
        guard !fixed, timesLine(now: now)?.warning != true else { return false }
        return otherTimes != nil || repeating != (reservation.repeatName ?? "none")
            || (!onTelevision && (quality != (reservation.qualityName ?? "") || movedTo != nil))
    }

    /// The disks it can be moved between, while it can still be changed: none for a television's row, and none in
    /// a home with no USB disk, where no picker is drawn.
    var diskChoices: [RecorderDisk] {
        settled ? [] : model.diskChoices(for: reservation)
    }

    /// 録画先 as a picker, while there is a disk to move it between (`diskChoices`): the disk it is on now, the one
    /// moved to or its own.
    public var disk: String { movedTo ?? reservation.destination }

    /// The reader picked a disk under 録画先: moved back to its own, it is left on its own again.
    public func pick(disk destination: String) {
        movedTo = destination == reservation.destination ? nil : destination
    }

    /// 録画先 as a value, where there is no disk to move it between: the one moved to, still named once it is no
    /// longer offered, or its own when that is off the internal disk. Nil in a home with no USB disk.
    var diskShown: String? { movedTo.map(model.diskLabel) ?? model.diskShown(reservation) }

    /// 録画先: a picker while there is a disk to move it to, and otherwise its disk as a value.
    var diskRow: AppModel.DiskRow {
        let choices = diskChoices.map(AppModel.DiskRow.Choice.init)
        return AppModel.DiskRow(choices: choices, picked: disk, alone: choices.isEmpty ? diskShown : nil)
    }

    /// What the sheet says of how the reservation records, under its times.
    public struct HowItRecords: Equatable, Sendable {
        /// Nothing of it can be changed here: the mode and the repeat are said as values. For a television's, no
        /// repeat can be sent (`televisionsRepeats` empty); for the recorder's, `ReservationSheetState.settled`.
        public var settled: Bool
        /// The modes a picker offers (the recorder's, while it can be changed); otherwise `quality` is said as a
        /// value, where it is not nil.
        public var qualities: [String]
        public var quality: String?
        /// The repeats a picker offers while it can be changed; `repeating` is said once it is settled.
        public var repeats: [String]
        public var repeating: String
        public var disk: AppModel.DiskRow
        /// The recorder's alone: whether it follows its programme, who made it and how large it will be.
        public var follows: String?
        public var madeBy: String?
        public var size: String?
    }

    /// Nil for a viewing reservation, which records nothing.
    public var howItRecords: HowItRecords? {
        guard !isViewing else { return nil }
        return HowItRecords(
            settled: fixed,
            qualities: onTelevision || settled ? [] : RecorderDriver.recordsIn,
            quality: onTelevision ? qualityLabel : qualityShown,
            repeats: fixed ? [] : onTelevision ? televisionsRepeats : repeatOptions,
            repeating: SheetWords.repeatShown(reservation), disk: diskRow,
            follows: onTelevision ? nil : reservation.followsItsProgramme,
            madeBy: onTelevision ? nil : reservation.madeBy,
            size: onTelevision ? nil
                : reservation.sizeMB.map { Format.gigabytes(megabytes: $0, on: reservation.device) })
    }

    /// The button that sends the change, to the device that holds the row.
    public var changeLabel: String { "変更を\(reservation.device.label)に送る" }

    /// What the change does beyond what the pickers say, under its button: the driver's words.
    public var changeFooter: String {
        onTelevision
            ? TVDriver.changeFooter(followsItsProgramme: !reservation.isByItsTimes)
            : RecorderDriver.changeFooter(followsItsProgramme: reservation.eventID != nil,
                                          offersADisk: !diskChoices.isEmpty)
    }

    /// The change and the delete are held back while the device that holds the row works.
    public var holdsItsButtons: Bool { model.isBusy(for: reservation.device) }

    /// The recorder's 重複, and the reservations at the same hours, by when, where and what: the recorder does not
    /// say which one it clashes with (`AppModel.overlapping`).
    public static let clashLine = "ほかの予約と重複しています"
    public static let noneOverlapping = "読み込んだ予約一覧には、時間が重なる予約がありません"
    public static let overlappingHeading = "時間が重なる予約"
    public struct Overlap: Identifiable, Sendable {
        /// The reservation's own id.
        public let id: String
        /// When, where and what.
        public let line: String
    }

    public var overlapping: [Overlap] {
        model.overlapping(reservation).map { other in
            Overlap(id: other.id, line: "\(Format.dateTime.string(from: other.start))〜\(Format.time.string(from: other.end))"
                        + "　\(model.channelName(for: other))　\(other.title)")
        }
    }

    // MARK: - the sheet's words

    /// The sheet's title, and the labels only this sheet's rows have: whether the reservation goes after its
    /// programme, who made it, and how large it will be. What it says as the other sheets do is `SheetWords`.
    public static let sheetTitle = "予約"
    public static let followsLabel = "番組追従"

    /// The title the sheet is shown under: a viewing reservation's own name, and 予約 for a recording.
    public var title: String { isViewing ? SheetWords.viewingName : Self.sheetTitle }

    /// The delete's button: a viewing reservation's own (`SheetWords.deleteViewingLabel`), and 予約を削除 for a
    /// recording.
    public var deleteLabel: String { isViewing ? SheetWords.deleteViewingLabel : SheetWords.deleteReservationLabel }
    public static let madeByLabel = "登録元"
    public static let sizeLabel = "録画サイズ"

    /// The reservation's mode in the words a picker offers it in: nil where its row carries none the tables know,
    /// which a television's need not, and its row is left out.
    var qualityLabel: String? { reservation.qualityName.map(SheetWords.qualityLabel) }

    /// The recorder's mode as a value, on a row no longer changed: those words, and - where there are none.
    public var qualityShown: String { qualityLabel ?? "-" }

    // MARK: - the question or the report

    /// What the one question or report is for: what went wrong wins, then what a change made added, then the question
    /// before a delete.
    public enum Ask: Equatable, Sendable {
        case delete
        case failed(String)
        case said(String)
    }

    public var ask: Ask? {
        if let failure { return .failed(failure) }
        if let said { return .said(said) }
        return confirming ? .delete : nil
    }

    /// The question or the report up, as the screens draw it: 削除する and キャンセル under the question, OK alone
    /// under a report.
    public var asked: AppModel.Asked<Ask>? {
        ask.map { asked in
            AppModel.Asked(asked, key: key, title: askTitle, message: askMessage,
                           action: asked == .delete ? (SheetWords.confirmDeleteLabel, true) : nil)
        }
    }

    /// What tells the question or report up from the next, for a press that comes back with it.
    private var key: String { "\(confirming)|\(failure ?? "")|\(said ?? "")" }

    /// Its title: what went wrong, what a change made added under the name of the device that holds the row, or
    /// the question before a delete.
    private var askTitle: String {
        failure != nil ? SheetWords.failureTitle : said != nil ? "\(reservation.device.label)の予約"
            : SheetWords.deleteQuestion(of: reservation)
    }

    /// What it says under its title.
    private var askMessage: String {
        if let failure { return failure.asABody }
        if let said { return said.asABody }
        return SheetWords.deleteMessage(of: reservation, fromTheList: false)
    }

    // MARK: - the reader's presses

    /// 予約を削除: the question first. 削除, the word the list's swipe and every other delete in the app use:
    /// 取り消す would stand beside キャンセル in the question, two words for going back on something.
    public func delete() { confirming = true }

    /// 削除する, under the question before a delete: a report has no button that does something.
    public func act(on asked: Ask) {
        if asked == .delete { confirmDelete() }
    }

    /// 削除する, under the question.
    func confirmDelete() {
        requestLine = line(TVDriver.deletingLine, or: RecorderDriver.deletingLine)
        Task {
            let deleted = await model.cancel(reservation)
            requestLine = nil
            switch deleted {
            case .done: finished = true
            case .notDone(let why): failure = why
            }
        }
    }

    /// The question or report has been closed, whichever it was. The report of a failed change or delete takes
    /// the sheet with it, for either device's row: the list was read again on the way, and the row this sheet
    /// holds may no longer be the device's as it holds it, so trying again starts from the list -- but for a
    /// change of the recorder's not sent because the disk it goes to cannot be had, whose sentence asks for
    /// another disk on this sheet (`anotherDiskWanted`). What a change made added takes the sheet with it as
    /// well, as a change made with nothing to add does at once. Looked at here and not in the button, before the
    /// report is cleared: closing it is what clears it.
    public func askClosed() {
        if failure != nil, !anotherDiskWanted { finished = true }
        if said != nil { finished = true }
        confirming = false
        failure = nil
        said = nil
        anotherDiskWanted = false
    }

    /// 変更を〈機器〉に送る: the change goes to the device that holds the row, with what the pickers hold as it is
    /// pressed, and what it came to is said. Made with nothing to add closes the sheet; made with something to add
    /// says it, and closing that closes the sheet; not made says why, and closing that closes the sheet too, unless
    /// the disk the change goes to cannot be had (`askClosed`). The request holds the sheet open until it is
    /// answered (`requestLine`).
    public func sendTheChange() {
        let moved = movedTo
        // Named only where they are other than the reservation's: what is left alone is the device's to keep.
        let start = picked?.start == held?.start ? nil : picked?.start
        let durationSec = picked?.durationSec == held?.durationSec ? nil : picked?.durationSec
        requestLine = line(TVDriver.changingLine, or: RecorderDriver.changingLine)
        Task {
            let altered = await model.change(reservation, quality: quality, repeating: repeating, disk: moved,
                                             start: start, durationSec: durationSec)
            requestLine = nil
            switch altered {
            case .done(nil): finished = true
            case .done(let more?): said = more
            case .notDone(let why):
                failure = why
                // By why the change was not sent, not by whether the reservation's own disk is offered now: a disk
                // moved to that is not offered, or the slot answering no disk for the disk it went to.
                let notOffered = moved.map { !RecorderDisk.offers($0, with: model.usbDisk) } ?? false
                anotherDiskWanted = !onTelevision
                    && (notOffered || model.diskNotHad == (moved ?? reservation.destination))
            }
            // A move to a disk that cannot be had -- no longer offered, or not answered by the slot while it was
            // waited for -- is forgotten: the reservation stays where the recorder holds it, and the picker offers
            // what is left.
            if let moved, model.diskCannotBeHad(moved) { movedTo = nil }
        }
    }

    /// The line a request of this sheet's is held under, as the device's driver puts it up: the recorder's names
    /// the recorder once a television is saved beside it (`RecorderDriver.line(_:withATelevisionSaved:)`).
    private func line(_ television: String, or recorder: String) -> String {
        onTelevision ? television : RecorderDriver.line(recorder, withATelevisionSaved: model.tv != nil)
    }
}

/// Each state is one opening of one reservation, so the object itself is what tells one from another: what a
/// screen that presents a state keys the presentation by.
extension ReservationSheetState: Identifiable {}
