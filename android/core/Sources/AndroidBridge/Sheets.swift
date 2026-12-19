import Foundation
import Observation
import RecBridgeModel
import RecorderKit

// The programme's sheet, the reservation's and the recording's, over the model's own states of them
// (`ProgramSheetState`, `ReservationSheetState`, `TitleSheetState`): what each holds, offers, holds back and says, and
// what each press does, are the model's, as on iOS, and so are the words each labels its rows and buttons with
// (`SheetWords`, kept by Kotlin as `SheetWordsText`, and each sheet's own in its read). A window is made as its sheet
// opens and ended as it closes. While it is open it does for the sheet what the iOS sheet does with `onChange` and
// `task(id:)`: it tells the state when the model's lists are let go of or a recorder is attached, and asks the
// recorder again what a reservation would clash with when what it is asked for changes.

/// A value with its words: what a picker offers and what a row says.
public struct Labelled: Sendable {
    public var code: String
    public var label: String
}

/// The words the sheets say alike (`SheetWords`), for Kotlin to keep from the model's start: a programme's sheet
/// opens with its rows' labels beside what its row already says, before its window is first read. What a sheet alone
/// says comes with its window's read.
public struct SheetWordsText: Sendable {
    public var station: String
    public var starts: String
    public var length: String
    public var genre: String
    public var quality: String
    public var repeating: String
    public var disk: String
    public var summaryHeading: String
    public var detailsHeading: String
    public var recordingLine: String
    public var deleteReservationLabel: String
    /// The button that closes a report, and the one that gives up a question.
    public var okLabel: String
    public var cancelLabel: String

    static let all = SheetWordsText(
        station: SheetWords.station, starts: SheetWords.starts, length: SheetWords.length, genre: SheetWords.genre,
        quality: SheetWords.quality, repeating: SheetWords.repeating, disk: SheetWords.disk,
        summaryHeading: SheetWords.summaryHeading, detailsHeading: SheetWords.detailsHeading,
        recordingLine: SheetWords.recordingLine, deleteReservationLabel: SheetWords.deleteReservationLabel,
        okLabel: SheetWords.okLabel, cancelLabel: SheetWords.cancelLabel)
}

/// The one question or answer up at a time: its title and what it says, the button that does something (`action`,
/// red when `destructive`, none when empty) and the one that closes. `key` tells this question from the next: a press
/// is for the one it was shown with, and does nothing once another has taken its place, as an iOS alert's button
/// acts on the value it was presented with.
public struct Asked: Sendable {
    public var key: String
    public var title: String
    public var message: String
    public var action: String
    public var destructive: Bool
    public var closing: String
}

/// A device's reservation of the programme, as the programme's sheet shows it.
public struct HeldReservation: Sendable {
    public var heading: String
    /// Empty where the device's row does not say.
    public var quality: String
    public var repeating: String
    public var disk: String
    public var recording: Bool
    /// 予約を変更する is offered, and whether it is held back now; 予約を削除 likewise.
    public var offersChanging: Bool
    public var changeHeld: Bool
    public var deleteHeld: Bool
    /// What went wrong with the device, said under its buttons (the television's; the recorder's is at the foot).
    public var problem: String
}

/// A reservation waiting on this device for one device, as the programme's sheet shows it.
public struct WaitingReservation: Sendable {
    public var heading: String
    public var quality: String
    public var repeating: String
    public var disk: String
    /// What the device said when it refused it, with もう一度送る; or, with none, when it goes.
    public var problem: String
    public var notYet: String
    public var sendAgainHeld: Bool
    public var deleteHeld: Bool
}

/// The programme's sheet (`ProgramSheet` on iOS).
public struct ProgrammeSheetScreen: Sendable {
    /// The words only this sheet says (`ProgramSheetState`): テレビで見る; 視聴予約する, the line of a viewing reservation
    /// held with its delete, and the line of one waiting; 予約先, the heading of 録画予約 and its button, the way to the
    /// reservation's own sheet, and the two buttons of a row that waits.
    public var watchLabel: String
    public var reserveToWatchLabel: String
    public var viewingReservedLine: String
    public var deleteViewingLabel: String
    public var viewingWaitingLine: String
    public var destinationLabel: String
    public var reserveHeading: String
    public var reserveLabel: String
    public var changeLabel: String
    public var sendAgainLabel: String
    public var deleteWaitingLabel: String
    public var title: String
    public var station: String
    public var starts: String
    public var length: String
    public var genre: String
    public var summary: String
    public var extended: String
    /// The recorder being woken, or its USB slot waited for, while the sheet is up.
    public var waking: String
    /// テレビで見る, under the programme's information, while the programme is on the air with a television saved,
    /// and whether it is held back now (`holdsWatching`). Its press reads the television's power first, and the
    /// question before one in standby is switched on is the sheet's one question (`asked`), with 電源を入れる and
    /// キャンセル.
    public var offersWatching: Bool
    public var watchHeld: Bool
    /// In the same place for a programme not yet begun with a television saved, never beside テレビで見る: the viewing
    /// reservation the television holds, with its delete and whether that is held back now
    /// (`holdsDeletingTheTelevisions`); or one waiting on this device, with a waiting row's buttons (its `heading` is
    /// the line 視聴予約は送信待ちです, and it says no mode, repeat or disk); or, with neither, 視聴予約する, held as
    /// テレビで見る is (`holdsWatching`), whose question is the sheet's one question (`asked`).
    public var hasViewing: Bool
    public var viewingDeleteHeld: Bool
    public var hasViewingWaiting: Bool
    public var viewingWaiting: WaitingReservation
    public var offersAViewingReservation: Bool
    public var hasRecorders: Bool
    public var recorders: HeldReservation
    public var hasTelevisions: Bool
    public var televisions: HeldReservation
    public var hasWaitingForTheRecorder: Bool
    public var waitingForTheRecorder: WaitingReservation
    public var hasWaitingForTheTelevision: Bool
    public var waitingForTheTelevision: WaitingReservation
    /// The line of a request of the sheet's own while it is out: nothing on the sheet can be pressed then, and it
    /// cannot be closed (`holdsTheSheet`).
    public var asking: String
    public var held: Bool
    /// 録画予約 for `recorder` or `tv`, or nothing.
    public var offer: String
    /// 予約先: a choice with both devices free, or one fixed line (`destinationAlone`), or nothing.
    public var destinations: [Labelled]
    public var destinationAlone: String
    public var device: String
    /// 録画先, the recorder's disk: a choice while a USB disk that takes recordings is known, or the disk picked
    /// and let go of since as a value, or nothing.
    public var disks: [Labelled]
    public var disk: String
    public var diskAlone: String
    /// 録画モード: the recorder's choice, or the television's one mode as a value (`qualityAlone`).
    public var qualities: [Labelled]
    public var quality: String
    public var qualityAlone: String
    public var repeats: [Labelled]
    public var repeating: String
    /// What the recorder answers when asked what the reservation would clash with.
    public var checking: Bool
    public var checkingLine: String
    public var conflictsLine: String
    public var clashes: Bool
    public var conflicts: [String]
    public var reserveHeld: Bool
    /// What went wrong with the recorder, at the sheet's foot.
    public var problem: String
    public var hasAsked: Bool
    public var asked: Asked
    /// The sheet is to close.
    public var done: Bool
}

/// The reservation's sheet (`ReservationSheet` on iOS).
public struct ReservationSheetScreen: Sendable {
    /// The labels only this sheet's rows have (`ReservationSheetState`): 番組追従, 登録元 and 録画サイズ.
    public var followsLabel: String
    public var madeByLabel: String
    public var sizeLabel: String
    /// What the sheet is of, as the iOS sheet's title says it (`ReservationSheetState.title`): 視聴予約 for a viewing
    /// reservation, and 予約 for a recording. A viewing reservation (`isViewing`) shows its station, its start and its
    /// length and nothing of how it records -- no mode, no repeat, no disk -- and offers no change, its delete under
    /// its own label (`deleteLabel`) and its own question.
    public var sheetTitle: String
    public var isViewing: Bool
    public var deleteLabel: String
    public var title: String
    public var station: String
    public var starts: String
    public var length: String
    public var waking: String
    public var onTelevision: Bool
    /// The mode and the repeat as values (`settled`, or a television's), or as choices.
    public var settled: Bool
    public var qualityValue: String
    public var repeatValue: String
    public var qualities: [Labelled]
    public var quality: String
    public var repeats: [Labelled]
    public var repeating: String
    public var disks: [Labelled]
    public var disk: String
    public var diskAlone: String
    public var follows: String
    public var madeBy: String
    public var size: String
    public var recording: Bool
    /// The recorder's 重複, with the reservations at the same hours.
    public var conflict: Bool
    public var clashLine: String
    public var overlappingHeading: String
    public var overlapping: [String]
    public var noneOverlapping: String
    /// Made by the recorder's keyword conditions, and what that means for a delete.
    public var madeByItself: String
    public var summary: String
    public var extended: String
    public var asking: String
    public var changed: Bool
    public var changeLabel: String
    public var changeFooter: String
    public var buttonsHeld: Bool
    public var problem: String
    public var hasAsked: Bool
    public var asked: Asked
    public var done: Bool
}

/// What a sheet's window keeps going while its sheet is open, ended as it closes: a task added after the end is
/// ended at once, whichever thread adds it.
final class Follows: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [Task<Void, Never>] = []
    private var ended = false

    func add(_ task: Task<Void, Never>) {
        let late = lock.withLock { () -> Bool in
            if !ended { tasks.append(task) }
            return ended
        }
        if late { task.cancel() }
    }

    func end() {
        let running = lock.withLock { () -> [Task<Void, Never>] in
            ended = true
            defer { tasks = [] }
            return tasks
        }
        running.forEach { $0.cancel() }
    }
}

/// Calls `changed` each time `value` comes to something other than it was, and not for what it starts at: SwiftUI's
/// `onChange`.
@MainActor
func onChange<T: Equatable & Sendable>(of value: @escaping @MainActor @Sendable () -> T,
                                       _ changed: @escaping @MainActor (T) -> Void) -> Task<Void, Never> {
    Task { @MainActor in
        var last: T?
        var started = false
        for await now in Observations(value) {
            defer { (last, started) = (now, true) }
            if started, last != now { changed(now) }
        }
    }
}

/// SwiftUI's `task(id:)` for a screen: `work` begun as the screen comes on and begun again each time `id` moves, the
/// one before given up, and given up as the screen goes.
@MainActor
final class TaskByID {
    private var running: Task<Void, Never>?
    private var following: Task<Void, Never>?

    nonisolated init() {}

    func begin<ID: Equatable & Sendable>(id: @escaping @MainActor @Sendable () -> ID,
                                         _ work: @escaping @MainActor @Sendable () async -> Void) {
        end()
        running = Task { await work() }
        following = onChange(of: id) { [weak self] _ in
            self?.running?.cancel()
            self?.running = Task { await work() }
        }
    }

    func end() {
        running?.cancel()
        following?.cancel()
        running = nil
        following = nil
    }
}

/// Each value with the words the model gives it (`SheetWords.qualityLabel`, `repeatLabel`).
private func labelled(_ codes: [String], _ label: (String) -> String) -> [Labelled] {
    codes.map { Labelled(code: $0, label: label($0)) }
}

/// The line at the sheet's top, as the model says it (`AppModel.wakingLine`); empty when it says none.
@MainActor
private func waking(_ model: AppModel) -> String {
    model.wakingLine ?? ""
}

/// The programme's own two moments, its start and its end, counted as each passes while its sheet's window is open.
/// What the sheet offers of a programme is worked out by the time its screen is made -- テレビで見る while it is on the
/// air, 録画予約 until it is over (`ProgramSheetState.offersWatching`, `offersAReservation`) -- and nothing the model
/// holds changes as a programme begins or ends: the window's screen reads the count, and so is made again at each.
@MainActor @Observable
final class ProgrammeClock {
    private(set) var passed = 0

    nonisolated init() {}

    /// Counts the start and the end of `program` that are still to come, each as it passes, until the task is
    /// cancelled. A wake that comes early by the clock the dates are read by sleeps again for what is left.
    func follow(_ program: GuideProgramRow) async {
        for moment in [program.start, program.end] where Date() < moment {
            while Date() < moment {
                do {
                    try await Task.sleep(for: .seconds(max(0, moment.timeIntervalSinceNow)))
                } catch {
                    return
                }
            }
            passed += 1
        }
    }
}

public final class ProgrammeSheetWindow: Sendable {
    let model: AppModel
    let sheet: ProgramSheetState
    let clock = ProgrammeClock()
    private let shown: Watched<ProgrammeSheetScreen>
    private let follows = Follows()

    @MainActor
    init(_ sheet: ProgramSheetState, model: AppModel) {
        self.sheet = sheet
        self.model = model
        let clock = self.clock
        shown = Watched { ProgrammeSheetWindow.screen(sheet, model, clock) }
        follows.add(Task { await sheet.opened() })
        // The programme's start and end, which the screen is made again at: one task for the window, made once and
        // ended as the sheet closes.
        follows.add(Task { await clock.follow(sheet.program) })
        // `task(id: checkKey)`: each time what the recorder is to be asked changes, the last ask is given up and the
        // recorder asked again.
        follows.add(Task { @MainActor in
            var asking: Task<Void, Never>?
            var last: String?
            for await key in Observations({ sheet.checkKey }) where key != last {
                last = key
                asking?.cancel()
                asking = Task { await sheet.check() }
            }
            asking?.cancel()
        })
        follows.add(onChange(of: { sheet.device }) { sheet.deviceChanged(to: $0) })
        follows.add(onChange(of: { model.timesForgotten }) { _ in sheet.recordersListsLetGo() })
        follows.add(onChange(of: { model.usbDisk }) { _ in sheet.usbDiskChanged() })
        follows.add(onChange(of: { model.tvTimesForgotten }) { _ in sheet.televisionsListsLetGo() })
        follows.add(onChange(of: { model.timesAttached }) { _ in sheet.recorderAttached() })
    }

    public func read() async -> ProgrammeSheetScreen { await shown.read() }

    public func observe(_ listener: some ScreenListener) {
        follows.add(shown.watch(listener))
    }

    /// The sheet has closed: nothing more is followed for it.
    public func closed() async {
        follows.end()
    }

    // Each press does nothing while the model holds its button back, as the iOS sheet's disabled button does: what
    // Compose shows comes a turn after the model, and a second tap could otherwise send a write twice. The sheet is
    // held whole while a request of its own is out (`holdsTheSheet`, `.disabled(sheet.asking != nil)` on iOS).

    /// 予約先, `recorder` or `tv`.
    public func chooseDevice(_ code: String) async {
        await MainActor.run { if !sheet.holdsTheSheet { sheet.choose(DeviceSlot(rawValue: code)) } }
    }

    public func chooseDisk(_ destination: String) async {
        await MainActor.run { if !sheet.holdsTheSheet { sheet.chosenDisk = destination } }
    }

    public func chooseQuality(_ code: String) async {
        await MainActor.run { if !sheet.holdsTheSheet { sheet.quality = code } }
    }

    public func chooseRepeat(_ code: String) async {
        await MainActor.run { if !sheet.holdsTheSheet { sheet.repeating = code } }
    }

    /// 録画予約する, for the device it is offered for.
    public func reserve() async {
        await MainActor.run {
            guard !sheet.holdsTheSheet, sheet.ask == nil else { return }
            if sheet.offersAReservation(on: .recorder), !sheet.holdsReservingOnTheRecorder { sheet.reserveOnTheRecorder() }
            else if sheet.offersAReservation(on: .tv), !sheet.holdsReservingOnTheTelevision { sheet.reserveOnTheTelevision() }
        }
    }

    /// 予約を削除, for the reservation the device (`recorder` or `tv`) holds of the programme.
    public func delete(_ code: String) async {
        await MainActor.run {
            guard !sheet.holdsTheSheet, sheet.ask == nil else { return }
            if code == "tv", let reservation = sheet.televisions, !sheet.holdsDeletingTheTelevisions {
                sheet.delete(reservation)
            } else if code == "recorder", let reservation = sheet.reservation, !sheet.holdsTheRecordersButtons {
                sheet.delete(reservation)
            }
        }
    }

    /// 予約を変更する: the reservation's own sheet, for the reservation the device holds of the programme.
    public func change(_ code: String) async -> ReservationSheetWindow? {
        await MainActor.run {
            guard !sheet.holdsTheSheet,
                  let reservation = code == "tv" ? sheet.televisions : sheet.reservation,
                  sheet.offersChanging(reservation),
                  !(code == "tv" ? sheet.holdsChangingTheTelevisions : sheet.holdsTheRecordersButtons) else { return nil }
            sheet.change(reservation)
            return ReservationSheetWindow(ReservationSheetState(reservation: reservation, model: model), model: model)
        }
    }

    /// The reservation's own sheet, opened from here, has closed.
    public func changeClosed() async {
        await MainActor.run { sheet.editing = nil }
    }

    /// もう一度送る, for the row waiting for the device (`recorder` or `tv`), or for the viewing reservation waiting
    /// (`viewing`): offered only for a row the device refused.
    public func sendAgain(_ code: String) async {
        await MainActor.run {
            guard !sheet.holdsTheSheet, sheet.ask == nil, let waiting = waiting(code),
                  waiting.problem != nil, !sheet.holdsSendingAgain(waiting) else { return }
            sheet.sendAgain(waiting)
        }
    }

    /// 送信待ちの予約を削除, for the row waiting for the device, or for the viewing reservation waiting.
    public func deleteWaiting(_ code: String) async {
        await MainActor.run {
            guard !sheet.holdsTheSheet, sheet.ask == nil, let waiting = waiting(code),
                  !sheet.holdsDeletingWaiting(waiting) else { return }
            sheet.deleteWaiting(waiting)
        }
    }

    /// The row a waiting section's button is for: the recording waiting for the device `code` names, or, for
    /// `viewing`, the viewing reservation waiting for the television, which a recording may wait beside.
    @MainActor
    private func waiting(_ code: String) -> PendingReservation? {
        code == "viewing" ? sheet.viewingWaiting : sheet.waiting(on: DeviceSlot(rawValue: code))
    }

    /// テレビで見る: the television switched to the programme's station, or, where it is in standby, the question whether
    /// to switch it on first, whose 電源を入れる is `act`. Nothing where it is not offered -- no television, or the
    /// programme not on the air, as a press that comes in as the programme ends may find it -- nor while it is held.
    public func watch() async {
        await MainActor.run {
            guard !sheet.holdsTheSheet, sheet.ask == nil, sheet.offersWatching, !sheet.holdsWatching else { return }
            sheet.watchOnTheTelevision()
        }
    }

    /// 視聴予約する: the question first (`Ask.reserveToWatch`), whose 予約する is `act`. Nothing where it is not
    /// offered -- no television, the programme begun, one held or waiting already -- nor while it is held.
    public func reserveToWatch() async {
        await MainActor.run {
            guard !sheet.holdsTheSheet, sheet.ask == nil, sheet.offersAViewingReservation, !sheet.holdsWatching else {
                return
            }
            sheet.reserveToWatch()
        }
    }

    /// 視聴予約を削除, for the viewing reservation the television holds of the programme: the question first, in its
    /// own words, whose 削除する is `act`.
    public func deleteViewing() async {
        await MainActor.run {
            guard !sheet.holdsTheSheet, sheet.ask == nil, let viewing = sheet.viewing,
                  !sheet.holdsDeletingTheTelevisions else { return }
            sheet.delete(viewing)
        }
    }

    /// The button of the question or answer shown with `key` that does something, in the words the model gives it
    /// (`actionLabel(for:)`): 予約する, 削除する, それでも予約, or 電源を入れる under the question before a television in
    /// standby is switched on to watch, which switches it on and then to the station.
    public func act(_ key: String) async {
        await MainActor.run {
            guard let asked = sheet.ask, Self.key(asked) == key else { return }
            sheet.act(on: asked)
            sheet.askClosed()
        }
    }

    /// The button of the question or answer shown with `key` that closes it.
    public func closeAsked(_ key: String) async {
        await MainActor.run {
            guard let asked = sheet.ask, Self.key(asked) == key else { return }
            sheet.close(asked)
            sheet.askClosed()
        }
    }

    /// What tells one question or answer from another: all of it, as it is described.
    static func key(_ asked: ProgramSheetState.Ask) -> String { String(describing: asked) }

    @MainActor
    private static func screen(_ sheet: ProgramSheetState, _ model: AppModel,
                               _ clock: ProgrammeClock) -> ProgrammeSheetScreen {
        // Read so that the screen is made again as the programme begins and as it ends.
        _ = clock.passed
        let program = sheet.program
        let none = HeldReservation(heading: "", quality: "", repeating: "", disk: "", recording: false,
                                   offersChanging: false, changeHeld: false, deleteHeld: false, problem: "")
        let nothingWaits = WaitingReservation(heading: "", quality: "", repeating: "", disk: "", problem: "",
                                              notYet: "", sendAgainHeld: false, deleteHeld: false)
        func waiting(_ device: DeviceSlot) -> WaitingReservation {
            guard let row = sheet.waiting(on: device) else { return nothingWaits }
            return WaitingReservation(
                heading: sheet.waitingHeading(device), quality: ProgramSheetState.qualityShown(row),
                repeating: ProgramSheetState.repeatShown(row), disk: model.diskShown(row) ?? "",
                problem: row.problem?.asABody ?? "",
                notYet: PendingQueue.notYetAt(device), sendAgainHeld: sheet.holdsSendingAgain(row),
                deleteHeld: sheet.holdsDeletingWaiting(row))
        }
        // Said as iOS says it, under its line and with no mode, repeat or disk: a viewing reservation records nothing.
        let viewingWaiting = sheet.viewingWaiting.map { row in
            WaitingReservation(
                heading: ProgramSheetState.viewingWaitingLine, quality: "", repeating: "", disk: "",
                problem: row.problem?.asABody ?? "", notYet: PendingQueue.notYetAt(row.target),
                sendAgainHeld: sheet.holdsSendingAgain(row), deleteHeld: sheet.holdsDeletingWaiting(row))
        }
        let recorders = sheet.reservation.map { held in
            HeldReservation(heading: sheet.recordersHeading, quality: ProgramSheetState.qualityName(held),
                            repeating: SheetWords.repeatShown(held), disk: model.diskShown(held) ?? "",
                            recording: held.recording,
                            offersChanging: sheet.offersChanging(held), changeHeld: sheet.holdsTheRecordersButtons,
                            deleteHeld: sheet.holdsTheRecordersButtons, problem: "")
        }
        let televisions = sheet.televisions.map { held in
            HeldReservation(heading: DeviceSlot.tv.label, quality: "", repeating: SheetWords.repeatShown(held),
                            disk: "", recording: held.recording, offersChanging: sheet.offersChanging(held),
                            changeHeld: sheet.holdsChangingTheTelevisions, deleteHeld: sheet.holdsDeletingTheTelevisions,
                            problem: model.problem(for: .tv)?.asABody ?? "")
        }
        let offer: DeviceSlot? = sheet.offersAReservation(on: .recorder) ? .recorder
            : sheet.offersAReservation(on: .tv) ? .tv : nil
        let offered = model.diskChoices
        let conflicts = sheet.conflicts
        let asked = sheet.ask.map { asked in
            let action = sheet.actionLabel(for: asked)
            return Asked(key: Self.key(asked), title: sheet.askTitle, message: sheet.message(for: asked),
                         action: action?.label ?? "",
                         destructive: action?.destructive ?? false, closing: sheet.closingLabel(for: asked))
        }
        return ProgrammeSheetScreen(
            watchLabel: ProgramSheetState.watchLabel,
            reserveToWatchLabel: ProgramSheetState.reserveToWatchLabel,
            viewingReservedLine: ProgramSheetState.viewingReservedLine,
            deleteViewingLabel: ProgramSheetState.deleteViewingLabel,
            viewingWaitingLine: ProgramSheetState.viewingWaitingLine,
            destinationLabel: ProgramSheetState.destination, reserveHeading: ProgramSheetState.reserveHeading,
            reserveLabel: ProgramSheetState.reserveLabel, changeLabel: ProgramSheetState.changeLabel,
            sendAgainLabel: ProgramSheetState.sendAgainLabel, deleteWaitingLabel: ProgramSheetState.deleteWaitingLabel,
            title: program.title, station: program.serviceName, starts: Format.dateTime.string(from: program.start),
            length: Format.duration(program.durationSec), genre: program.genre?.label ?? "", summary: program.summary,
            extended: program.extended, waking: waking(model),
            offersWatching: sheet.offersWatching, watchHeld: sheet.holdsWatching,
            hasViewing: sheet.viewing != nil, viewingDeleteHeld: sheet.holdsDeletingTheTelevisions,
            hasViewingWaiting: viewingWaiting != nil, viewingWaiting: viewingWaiting ?? nothingWaits,
            offersAViewingReservation: sheet.offersAViewingReservation,
            hasRecorders: recorders != nil, recorders: recorders ?? none,
            hasTelevisions: televisions != nil, televisions: televisions ?? none,
            hasWaitingForTheRecorder: sheet.waiting(on: .recorder) != nil, waitingForTheRecorder: waiting(.recorder),
            hasWaitingForTheTelevision: sheet.waiting(on: .tv) != nil, waitingForTheTelevision: waiting(.tv),
            asking: sheet.asking ?? "", held: sheet.holdsTheSheet,
            offer: offer?.rawValue ?? "",
            destinations: (sheet.destinationChoices ?? []).map { Labelled(code: $0.rawValue, label: $0.label) },
            destinationAlone: sheet.showsTheDestinationAlone ? offer?.label ?? "" : "",
            device: sheet.device?.rawValue ?? "",
            disks: offer == .recorder
                ? offered.map { Labelled(code: $0.destination, label: RecorderDisk.label($0.destination, named: $0.name)) } : [],
            disk: model.diskOffered(sheet.chosenDisk),
            diskAlone: offer == .recorder && offered.isEmpty ? sheet.chosenDisk.map(model.diskLabel) ?? "" : "",
            qualities: offer == .recorder ? labelled(RecorderDriver.recordsIn, SheetWords.qualityLabel) : [],
            quality: sheet.quality,
            qualityAlone: offer == .tv ? ProgramSheetState.televisionsQuality : "",
            repeats: labelled(offer == .tv ? sheet.televisionRepeatOptions : sheet.repeatOptions, SheetWords.repeatLabel),
            repeating: sheet.repeating,
            // Under the recorder's 録画予約 only, as on iOS: the television is asked nothing of what it would clash with.
            checking: offer == .recorder && sheet.checking, checkingLine: ProgramSheetState.checkingLine,
            conflictsLine: offer == .recorder ? conflicts.map(ProgramSheetState.conflictsLine) ?? "" : "",
            clashes: offer == .recorder && !(conflicts?.isEmpty ?? true),
            conflicts: offer == .recorder ? (conflicts ?? []).map { "\(Format.dateTime.string(from: $0.start)) \($0.title)" } : [],
            reserveHeld: offer == .tv ? sheet.holdsReservingOnTheTelevision : sheet.holdsReservingOnTheRecorder,
            problem: model.problem(for: .recorder)?.asABody ?? "",
            hasAsked: asked != nil,
            asked: asked ?? Asked(key: "", title: "", message: "", action: "", destructive: false, closing: ""),
            done: sheet.done)
    }
}

/// The question before a delete, with 削除する and キャンセル, or a report, with OK, as the reservation's and the
/// recording's sheets put them up, in the words the sheets say alike (`SheetWords`).
private func asked(_ key: String, _ title: String, _ message: String, asksBeforeDeleting: Bool) -> Asked {
    Asked(key: key, title: title, message: message,
          action: asksBeforeDeleting ? SheetWords.confirmDeleteLabel : "", destructive: asksBeforeDeleting,
          closing: asksBeforeDeleting ? SheetWords.cancelLabel : SheetWords.okLabel)
}

/// What a reservation's window keeps of its own: whether the device that holds the row let its lists go while the
/// sheet was up, which closes the sheet (`closesWithItsDevice` on iOS).
@MainActor @Observable
final class LetGo {
    var happened = false

    nonisolated init() {}
}

public final class ReservationSheetWindow: Sendable {
    let model: AppModel
    let sheet: ReservationSheetState
    private let letGo = LetGo()
    private let shown: Watched<ReservationSheetScreen>
    private let follows = Follows()

    @MainActor
    init(_ sheet: ReservationSheetState, model: AppModel) {
        self.sheet = sheet
        self.model = model
        let letGo = self.letGo
        shown = Watched { ReservationSheetWindow.screen(sheet, model, letGo) }
        follows.add(Task { await sheet.opened() })
        let onTelevision = sheet.onTelevision
        follows.add(onChange(of: { onTelevision ? model.tvTimesForgotten : model.timesForgotten }) { _ in
            letGo.happened = true
        })
    }

    public func read() async -> ReservationSheetScreen { await shown.read() }

    public func observe(_ listener: some ScreenListener) {
        follows.add(shown.watch(listener))
    }

    public func closed() async {
        follows.end()
    }

    // As on the programme's sheet, each press does nothing while the model holds its button back.

    public func chooseQuality(_ code: String) async {
        await MainActor.run { if sheet.asking == nil { sheet.quality = code } }
    }

    public func chooseRepeat(_ code: String) async {
        await MainActor.run { if sheet.asking == nil { sheet.repeating = code } }
    }

    public func chooseDisk(_ destination: String) async {
        await MainActor.run { if sheet.asking == nil { sheet.pick(disk: destination) } }
    }

    /// 変更を〈機器〉に送る.
    public func sendTheChange() async {
        await MainActor.run {
            guard sheet.asking == nil, !sheet.isAsking, sheet.changed, !sheet.holdsItsButtons else { return }
            sheet.sendTheChange()
        }
    }

    /// 予約を削除: the question first.
    public func delete() async {
        await MainActor.run {
            guard sheet.asking == nil, !sheet.isAsking, !sheet.holdsItsButtons else { return }
            sheet.delete()
        }
    }

    /// 削除する, under the question shown with `key`.
    public func confirmDelete(_ key: String) async {
        await MainActor.run {
            guard sheet.confirming, sheet.asking == nil, Self.key(sheet) == key else { return }
            sheet.confirmDelete()
            sheet.askClosed()
        }
    }

    /// The question or the report shown with `key` closed, whichever button it was.
    public func closeAsked(_ key: String) async {
        await MainActor.run {
            guard sheet.isAsking, Self.key(sheet) == key else { return }
            sheet.askClosed()
        }
    }

    /// What tells the question or report up from the next.
    @MainActor
    static func key(_ sheet: ReservationSheetState) -> String {
        "\(sheet.confirming)|\(sheet.failure ?? "")|\(sheet.said ?? "")"
    }

    @MainActor
    private static func screen(_ sheet: ReservationSheetState, _ model: AppModel, _ letGo: LetGo) -> ReservationSheetScreen {
        let reservation = sheet.reservation
        let offered = sheet.diskChoices
        let televisions = sheet.televisionsRepeats
        return ReservationSheetScreen(
            followsLabel: ReservationSheetState.followsLabel, madeByLabel: ReservationSheetState.madeByLabel,
            sizeLabel: ReservationSheetState.sizeLabel,
            sheetTitle: sheet.title, isViewing: sheet.isViewing, deleteLabel: sheet.deleteLabel,
            title: reservation.title, station: model.channelName(for: reservation),
            starts: Format.dateTime.string(from: reservation.start), length: Format.duration(reservation.durationSec),
            waking: sheet.onTelevision ? "" : waking(model), onTelevision: sheet.onTelevision,
            settled: sheet.onTelevision ? televisions.isEmpty : sheet.settled,
            qualityValue: sheet.onTelevision ? sheet.qualityLabel ?? "" : sheet.qualityShown,
            // A viewing reservation happens once and records nothing: no repeat is shown for it, as on iOS.
            repeatValue: sheet.isViewing ? "" : SheetWords.repeatShown(reservation),
            qualities: sheet.onTelevision ? [] : labelled(RecorderDriver.recordsIn, SheetWords.qualityLabel),
            quality: sheet.quality,
            repeats: labelled(sheet.onTelevision ? televisions : sheet.repeatOptions, SheetWords.repeatLabel),
            repeating: sheet.repeating,
            disks: offered.map { Labelled(code: $0.destination, label: RecorderDisk.label($0.destination, named: $0.name)) },
            disk: sheet.disk, diskAlone: offered.isEmpty ? sheet.diskShown ?? "" : "",
            follows: sheet.onTelevision ? "" : reservation.followsItsProgramme ?? "",
            madeBy: sheet.onTelevision ? "" : reservation.madeBy,
            size: sheet.onTelevision ? "" : reservation.sizeMB.map { Format.gigabytes(megabytes: $0, on: reservation.device) } ?? "",
            recording: reservation.recording, conflict: reservation.conflict,
            clashLine: ReservationSheetState.clashLine, overlappingHeading: ReservationSheetState.overlappingHeading,
            overlapping: reservation.conflict ? sheet.overlapping.map(\.line) : [],
            noneOverlapping: ReservationSheetState.noneOverlapping,
            madeByItself: reservation.createdByRecorder ? RecorderDriver.madeByItself : "",
            summary: sheet.program?.summary ?? "", extended: sheet.program?.extended ?? "",
            asking: sheet.asking ?? "", changed: sheet.changed, changeLabel: sheet.changeLabel,
            changeFooter: sheet.changeFooter, buttonsHeld: sheet.holdsItsButtons,
            problem: model.problem(for: reservation.device)?.asABody ?? "",
            hasAsked: sheet.isAsking,
            asked: asked(key(sheet), sheet.askTitle, sheet.askMessage, asksBeforeDeleting: sheet.asksBeforeDeleting),
            done: sheet.done || letGo.happened)
    }
}

/// The recording's sheet (`TitleSheet` on iOS).
public struct TitleSheetScreen: Sendable {
    /// The words only this sheet says (`TitleSheetState`): the labels of 録画, サイズ and 視聴状態, the heading of
    /// テレビで再生 with its buttons beside 再生, and the button that deletes the recording.
    public var recordedLabel: String
    public var sizeLabel: String
    public var viewingLabel: String
    public var playbackHeading: String
    public var pauseLabel: String
    public var stopLabel: String
    public var powerLabel: String
    public var deleteLabel: String
    public var title: String
    public var station: String
    public var recorded: String
    /// Empty where the length, the size, the mode, the disk or the genre is not known or not said.
    public var length: String
    public var size: String
    public var quality: String
    public var disk: String
    public var viewing: String
    public var genre: String
    /// テレビで再生: 再生, held where its own door turns it away and while the playback's buttons are held
    /// (`playbackHeld`, which holds レコーダーの電源を入れる as well).
    public var offersPlayback: Bool
    public var playLabel: String
    public var playHeld: Bool
    public var playbackHeld: Bool
    /// 一時停止 / 再開 and 停止, each where offered (a television's where it lists their keys), held together as the
    /// playback's buttons are, and also while the television is known to be in standby, when they are faint.
    public var offersPause: Bool
    public var offersStop: Bool
    public var pauseAndStopHeld: Bool
    /// レコーダーの電源を入れる where offered, and what is said under the buttons: why 再生 is held, or where the
    /// recording plays.
    public var offersPower: Bool
    public var playbackNote: String
    public var protected: Bool
    public var protectLabel: String
    public var protectHeld: Bool
    public var deleteHeld: Bool
    /// Why the delete is held, where its own door would turn it away.
    public var whyNotDeleted: String
    public var summary: String
    public var details: [String]
    public var problem: String
    public var asking: Bool
    /// The one question or report up: the question before a delete, with 削除する and キャンセル; the one before a
    /// television in standby is switched on to play the recording, with 電源を入れる and キャンセル; or a report, with OK.
    public var hasAsked: Bool
    public var asked: Asked
    /// 削除する under the question before a delete is held while the device works or a run is under way; 電源を入れる
    /// is never held.
    public var actionHeld: Bool
    public var done: Bool
}

public final class TitleSheetWindow: Sendable {
    let model: AppModel
    let sheet: TitleSheetState
    private let letGo = LetGo()
    private let shown: Watched<TitleSheetScreen>
    private let follows = Follows()

    @MainActor
    init(_ sheet: TitleSheetState, model: AppModel) {
        self.sheet = sheet
        self.model = model
        let letGo = self.letGo
        shown = Watched { TitleSheetWindow.screen(sheet, model, letGo) }
        // `task { await sheet.opened(); await sheet.followThePower() }`: the details read as it opens and, for a
        // television's recording, the television's power read again every few seconds, until the sheet closes and
        // ends the task. One task for the window, made once.
        follows.add(Task {
            await sheet.opened()
            await sheet.followThePower()
        })
        let onTelevision = sheet.title.device == .tv
        follows.add(onChange(of: { onTelevision ? model.tvTimesForgotten : model.timesForgotten }) { _ in
            letGo.happened = true
        })
    }

    public func read() async -> TitleSheetScreen { await shown.read() }

    public func observe(_ listener: some ScreenListener) {
        follows.add(shown.watch(listener))
    }

    /// The sheet has closed: nothing more is followed for it, and a television's power is read no more. A request
    /// already handed to the state goes on, as on iOS.
    public func closed() async {
        follows.end()
    }

    // As on the other sheets, each press does nothing while the model holds its button back.

    /// 再生, 一時停止 / 再開 or 停止: `play`, `pause` or `stop`, each where it is offered. 一時停止 / 再開 and 停止 are
    /// held while the television is known to be in standby as well, and 再生 is not: its press is what asks whether to
    /// switch the television on.
    public func play(_ operation: String) async {
        await MainActor.run {
            guard sheet.offersPlayback, !sheet.holdsPlayback else { return }
            switch operation {
            case "play": guard sheet.whyNotPlayed == nil else { return }
            case "pause": guard sheet.offersPause, !sheet.holdsPauseAndStop else { return }
            case "stop": guard sheet.offersStop, !sheet.holdsPauseAndStop else { return }
            default: return
            }
            sheet.play(operation)
        }
    }

    public func powerOn() async {
        await MainActor.run {
            guard sheet.offersPower, !sheet.holdsPlayback else { return }
            sheet.powerOn()
        }
    }

    public func setProtected(_ on: Bool) async {
        await MainActor.run {
            guard !sheet.holdsProtect, on != sheet.current.protected else { return }
            sheet.setProtected(on)
        }
    }

    /// この録画を削除: the question first.
    public func delete() async {
        await MainActor.run {
            guard !sheet.holdsDelete, !sheet.isAsking else { return }
            sheet.delete()
        }
    }

    /// The button of the question shown with `key` that does something, and the question closed with it, in the order
    /// the iOS alert takes them: 削除する under the question before a delete, held as the model holds it, or 電源を入れる
    /// under the one before a television in standby is switched on, which switches it on and plays the recording.
    public func act(_ key: String) async {
        await MainActor.run {
            guard sheet.isAsking, !sheet.asking, Self.key(sheet) == key else { return }
            if sheet.asksBeforeSwitchingOn {
                sheet.switchOnAndPlay()
            } else if sheet.confirmingDelete, !sheet.holdsConfirmingDelete {
                sheet.confirmDelete()
            } else {
                return
            }
            sheet.askClosed()
        }
    }

    /// The question or the report shown with `key` closed, whichever button it was: キャンセル under either question
    /// puts it away and sends nothing.
    public func closeAsked(_ key: String) async {
        await MainActor.run {
            guard sheet.isAsking, Self.key(sheet) == key else { return }
            sheet.askClosed()
        }
    }

    /// What tells the question or report up from the next.
    @MainActor
    static func key(_ sheet: TitleSheetState) -> String {
        "\(sheet.confirmingDelete)|\(sheet.askingToSwitchOn)|\(sheet.failure ?? "")|\(sheet.told ?? "")"
    }

    /// The question or report up, in the model's words: the question before a television in standby is switched on
    /// with 電源を入れる and キャンセル, as the iOS alert puts it up, and the others as the reservation's sheet puts them.
    @MainActor
    private static func question(_ sheet: TitleSheetState) -> Asked {
        guard sheet.asksBeforeSwitchingOn else {
            return asked(key(sheet), sheet.askTitle, sheet.askMessage, asksBeforeDeleting: sheet.asksBeforeDeleting)
        }
        return Asked(key: key(sheet), title: sheet.askTitle, message: sheet.askMessage,
                     action: TitleSheetState.switchOnLabel, destructive: false, closing: SheetWords.cancelLabel)
    }

    @MainActor
    private static func screen(_ sheet: TitleSheetState, _ model: AppModel, _ letGo: LetGo) -> TitleSheetScreen {
        let current = sheet.current
        return TitleSheetScreen(
            recordedLabel: TitleSheetState.recordedLabel, sizeLabel: TitleSheetState.sizeLabel,
            viewingLabel: TitleSheetState.viewingLabel, playbackHeading: TitleSheetState.playbackHeading,
            pauseLabel: TitleSheetState.pauseLabel, stopLabel: TitleSheetState.stopLabel,
            powerLabel: TitleSheetState.powerLabel, deleteLabel: TitleSheetState.deleteLabel,
            title: current.title, station: model.channelName(for: current),
            recorded: Format.dateTime.string(from: current.start),
            length: current.lengthKnown ? Format.duration(current.durationSec) : "",
            size: current.sizeMB.map { Format.gigabytes(megabytes: $0, on: current.device) } ?? "",
            quality: sheet.qualityLabel ?? "",
            disk: model.diskShown(current) ?? "", viewing: sheet.viewing, genre: current.genre?.label ?? "",
            offersPlayback: sheet.offersPlayback, playLabel: sheet.playLabel,
            playHeld: sheet.whyNotPlayed != nil || sheet.holdsPlayback, playbackHeld: sheet.holdsPlayback,
            offersPause: sheet.offersPause, offersStop: sheet.offersStop, pauseAndStopHeld: sheet.holdsPauseAndStop,
            offersPower: sheet.offersPower, playbackNote: sheet.playbackNote.asABody,
            protected: current.protected, protectLabel: sheet.protectLabel, protectHeld: sheet.holdsProtect,
            deleteHeld: sheet.holdsDelete, whyNotDeleted: sheet.whyNotDeleted?.asABody ?? "",
            summary: sheet.detail?.summary ?? "", details: (sheet.detail?.details ?? []).filter { !$0.isEmpty },
            problem: model.problem(for: current.device)?.asABody ?? "",
            asking: sheet.asking, hasAsked: sheet.isAsking, asked: question(sheet),
            actionHeld: sheet.asksBeforeDeleting && sheet.holdsConfirmingDelete, done: sheet.done || letGo.happened)
    }
}
