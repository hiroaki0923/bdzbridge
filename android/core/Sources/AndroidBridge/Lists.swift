import Foundation
import RecBridgeModel
import RecorderKit

// The reservations' and the recordings' screens as the iOS app lists them, over the model's states of them
// (`ReservationsState`, `RecordingsState`).

/// The words of the reservations' list and of the recordings' that never change, as the model words them (`ListWords`,
/// and each list's own on `ReservationsState` and `RecordingsState`) -- for Kotlin to keep from the model's start. What
/// the lists say by what the model holds comes with the read of their screens (`ReservationsScreen`,
/// `RecordingsScreen`).
public struct ListWordsText: Sendable {
    /// What the two lists say alike: the swipe that deletes, the heading of the sort and the mark of a row being
    /// recorded. The first choice of a menu that narrows comes with the menu's choices, in the screens' reads.
    public var deleteLabel: String
    public var sortHeading: String
    public var recordingMark: String
    /// The reservations' list: its title, the way to the keyword conditions, the menu's button and the heading of its
    /// kinds, what a row marks (a clash, made by the recorder's own conditions, or a viewing reservation) and the
    /// button that sends a waiting row again.
    public var reservationsTitle: String
    public var conditionsLabel: String
    public var menuLabel: String
    public var kindHeading: String
    public var conflictMark: String
    public var recorderMadeMark: String
    public var viewingMark: String
    public var sendAgainLabel: String
    /// The recordings' list: the button that changes the view, and the headings of the disk, the genre and the watch
    /// state in the menu that narrows.
    public var viewMenuLabel: String
    public var destinationHeading: String
    public var genreHeading: String
    public var viewingHeading: String

    static let all = ListWordsText(
        deleteLabel: ListWords.deleteLabel, sortHeading: ListWords.sortHeading,
        recordingMark: ListWords.recordingMark,
        reservationsTitle: ReservationsState.title, conditionsLabel: ReservationsState.conditionsLabel,
        menuLabel: ReservationsState.menuLabel, kindHeading: ReservationsState.kindHeading,
        conflictMark: ReservationsState.conflictMark, recorderMadeMark: ReservationsState.recorderMadeMark,
        viewingMark: ReservationsState.viewingMark,
        sendAgainLabel: ReservationsState.sendAgainLabel, viewMenuLabel: RecordingsState.viewMenuLabel,
        destinationHeading: RecordingsState.destinationHeading, genreHeading: RecordingsState.genreHeading,
        viewingHeading: RecordingsState.viewingHeading)
}

/// The logos of the stations a list's rows are of, each handed over once and named by a key the rows carry, as the
/// search's are: a row that carried its own would send the same picture again for every recording of a station.
@MainActor
final class LogoShelf {
    private(set) var logos: [StationLogo] = []
    private var listed: Set<String> = []

    /// The key of `png` for a station named by the broadcasting type's number and its service, or nothing for none.
    func key(_ png: Data?, broadcastingType: Int, serviceID: Int) -> String {
        guard let png else { return "" }
        let key = "\(broadcastingType)-\(serviceID)"
        if listed.insert(key).inserted { logos.append(StationLogo(key: key, image: [UInt8](png))) }
        return key
    }
}

/// The reservations' screen (`ReservationsScreen`).
public struct ReservationsScreen: Sendable {
    /// With no recorder to talk to and nothing to show, what is said in place of the list.
    public var hasNoRecorder: Bool
    public var noRecorder: NoRecorder
    /// Nothing listed and nothing waiting: what is said over the list.
    public var isEmpty: Bool
    public var empty: Said
    /// `12 件 · 録画中 1`, under the screen's title.
    public var subtitle: String
    /// The menu, as the iOS screen's offers it: 種類 and 並び順; `filtering` when either is not its default.
    public var kinds: [Labelled]
    public var kind: String
    /// おまかせ・まる録 is held while the app is not connected, as the iOS button is.
    public var conditionsHeld: Bool
    public var sorts: [Labelled]
    public var sort: String
    public var filtering: Bool
    /// A device's list that is old, by the device and when it was read: what is said of it is read with `stale`,
    /// again each minute and each time this moves.
    public var staleKey: String
    /// The reservations waiting on this device to be sent, under the heading that counts them, with what is said of
    /// when they go, then the list under its headings.
    public var waitingHeading: String
    public var waiting: [WaitingRow]
    public var waitingSays: String
    public var sections: [ReservationSection]
    /// The question a row's delete asks, or what a delete or a sending came to: one at a time (`hasAsked`).
    public var hasAsked: Bool
    public var asked: Asked
    /// The recorder's line while it works, or what went wrong, in red.
    public var line: String
    public var lineIsAProblem: Bool
    /// What the recorder's list is read again by: when it changes, the screen loads it (`load`), as the iOS screen
    /// does each time the app connects. The television's is read once each time the screen appears (`loadTV`).
    public var loadKey: String
    /// The logos of the stations the rows are of, each once.
    public var logos: [StationLogo]
}

public struct ReservationSection: Sendable {
    public var title: String
    public var rows: [ReservationRow]
}

public struct ReservationRow: Sendable {
    public var id: String
    /// `21:00`, `54分`, and what is marked of it: recording now, clashing with another.
    public var time: String
    public var length: String
    public var recording: Bool
    public var conflict: Bool
    /// Made by the recorder's own keyword conditions (おまかせ).
    public var byTheRecorder: Bool
    /// A viewing reservation (視聴予約), marked as such beside the time as the iOS row marks it.
    public var viewing: Bool
    public var title: String
    /// The device and the disk where they are said, the station, the mode, the repeat and the genre.
    public var details: String
    /// Its delete is held while its own device works.
    public var deleteHeld: Bool
    /// The key of its station's logo among the screen's `logos`, or nothing where the station has none. The logo
    /// goes first on the meta line; its space is held when there is none, as on iOS.
    public var logo: String
}

public struct WaitingRow: Sendable {
    public var id: String
    public var title: String
    public var details: String
    /// What the device said when it refused it, or nothing.
    public var problem: String
    /// もう一度送る is offered on one a device refused; it and the delete are held while the row's device works.
    public var offersSendingAgain: Bool
    public var held: Bool
}

public final class ReservationsWindow: Sendable {
    let model: AppModel
    let state: ReservationsState
    private let shown: Watched<ReservationsScreen>

    @MainActor
    init(_ model: AppModel) {
        self.model = model
        let state = ReservationsState(model: model)
        self.state = state
        shown = Watched { ReservationsWindow.screen(state, model) }
        // As the iOS screen follows them with `onChange`, for as long as the app runs: the screen is the app's.
        _ = onChange(of: { model.timesForgotten }) { _ in state.recordersListsLetGo() }
        _ = onChange(of: { model.tvTimesForgotten }) { _ in state.televisionsListsLetGo() }
    }

    public func read() async -> ReservationsScreen { await shown.read() }
    public func observe(_ listener: some ScreenListener) { shown.watch(listener) }

    /// The sheet of the reservation whose row has `id` (`Reservation.listKey`), while the list has it: a window of
    /// its own, ended as the sheet closes (`ReservationSheetWindow.closed`).
    public func open(_ id: String) async -> ReservationSheetWindow? {
        await MainActor.run {
            model.reservation(listKey: id).map {
                ReservationSheetWindow(ReservationSheetState(reservation: $0, model: model), model: model)
            }
        }
    }

    /// The queue on this device, then the recorder's list.
    public func load() async {
        await model.loadPending()
        await model.loadReservations()
    }

    /// The television's list, apart from the recorder's: keyed with it, the recorder would be made sure of, and
    /// woken, whenever the television's state moved (`ReservationsScreen`).
    public func loadTV() async {
        await model.loadReservations(of: .tv)
    }

    /// Pulled down, which is the reader asking: what waits sent and both devices' lists read, side by side.
    public func pullDown() async {
        await model.pullDownReservations()
    }

    public func chooseKind(_ code: String) async {
        await MainActor.run { if let kind = AppModel.ReservationKind(rawValue: code) { model.reservationKind = kind } }
    }

    public func chooseSort(_ code: String) async {
        await MainActor.run { if let sort = AppModel.ReservationSort(rawValue: code) { model.reservationSort = sort } }
    }

    /// What is said of each list that is old, at this minute (`ReservationsState.staleLine`), a line for each.
    public func stale() async -> String {
        await MainActor.run {
            let now = Date()
            return state.stale.map { state.staleLine($0, at: now) }.joined(separator: "\n")
        }
    }

    // A swipe does nothing while the model holds its button back, as the iOS row's disabled button does: what
    // Compose shows comes a turn after the model.

    /// 削除 on the reservation whose row has `id`, asked first.
    public func delete(_ id: String) async {
        await MainActor.run {
            guard let reservation = model.reservation(listKey: id), !state.holdsDeleting(reservation) else { return }
            state.delete(reservation)
        }
    }

    /// 削除 on the waiting row with `id`, asked first.
    public func deleteWaiting(_ id: String) async {
        await MainActor.run {
            guard let waiting = model.pending.first(where: { $0.id == id }), !state.holds(waiting) else { return }
            state.deleteWaiting(waiting)
        }
    }

    /// もう一度送る on the waiting row with `id`.
    public func sendAgain(_ id: String) async {
        await MainActor.run {
            guard let waiting = model.pending.first(where: { $0.id == id }), state.offersSendingAgain(waiting),
                  !state.holds(waiting) else { return }
            state.sendAgain(waiting)
        }
    }

    /// The button of the question shown with `key` that does something, and the question closed with it, in the
    /// order the iOS alert takes them: what the press came to is said after the close.
    public func act(_ key: String) async {
        await MainActor.run {
            guard let asked = state.ask, Self.key(asked) == key else { return }
            state.act(on: asked)
            state.askClosed()
        }
    }

    /// The question or the answer shown with `key` closed.
    public func closeAsked(_ key: String) async {
        await MainActor.run {
            guard let asked = state.ask, Self.key(asked) == key else { return }
            state.askClosed()
        }
    }

    /// What tells one question or answer from another: the row it is about, or what it says.
    static func key(_ asked: ReservationsState.Ask) -> String {
        switch asked {
        case .confirm(let reservation): "confirm-\(reservation.listKey)"
        case .confirmPending(let waiting): "waiting-\(waiting.id)"
        case .failed(let said): "failed-\(said)"
        case .said(let said): "said-\(said)"
        }
    }

    @MainActor
    private static func screen(_ state: ReservationsState, _ model: AppModel) -> ReservationsScreen {
        let problem = model.problem(for: .recorder) ?? model.problem(for: .tv)
        let asked = state.ask.map { asked in
            let action = state.actionLabel(for: asked)
            return Asked(key: key(asked), title: state.askTitle, message: state.message(for: asked),
                         action: action?.label ?? "", destructive: action?.destructive ?? false,
                         closing: state.closingLabel(for: asked))
        }
        let shelf = LogoShelf()
        let sections = model.reservationSections.map { section in
            ReservationSection(title: section.title, rows: section.items.map { row($0, model, shelf) })
        }
        return ReservationsScreen(
            hasNoRecorder: model.reservationsHaveNoRecorder, noRecorder: NoRecorder(model),
            isEmpty: model.reservationsAreEmpty, empty: Said(AppModel.noReservations),
            subtitle: state.subtitle,
            kinds: AppModel.ReservationKind.allCases.map { Labelled(code: $0.rawValue, label: $0.label) },
            kind: model.reservationKind.rawValue, conditionsHeld: !model.connected,
            sorts: AppModel.ReservationSort.allCases.map { Labelled(code: $0.rawValue, label: $0.label) },
            sort: model.reservationSort.rawValue, filtering: state.narrowedOrSorted,
            staleKey: state.stale.map { "\($0.device.rawValue)-\(seconds($0.since))" }.joined(separator: " "),
            waitingHeading: ReservationsState.waitingHeading(model.pending.count),
            waiting: model.pending.map { waiting in
                WaitingRow(id: waiting.id, title: waiting.request.title,
                           details: ReservationsState.waitingDetails(waiting, device: model.deviceSaid(for: waiting),
                                                                     disk: model.diskShown(waiting)),
                           problem: waiting.problem?.asABody ?? "",
                           offersSendingAgain: state.offersSendingAgain(waiting), held: state.holds(waiting))
            },
            waitingSays: model.whatWaitsSays,
            sections: sections,
            hasAsked: asked != nil,
            asked: asked ?? Asked(key: "", title: "", message: "", action: "", destructive: false, closing: ""),
            line: model.busy ?? problem?.asABody ?? "", lineIsAProblem: model.busy == nil && problem != nil,
            loadKey: "\(model.connected && !model.offline)", logos: shelf.logos)
    }

    @MainActor
    static func row(_ reservation: Reservation, _ model: AppModel, _ shelf: LogoShelf? = nil) -> ReservationRow {
        var parts = [model.tv != nil ? reservation.device.label : nil, model.diskShown(reservation)].compactMap { $0 }
        let channel = model.channelName(for: reservation)
        if !channel.isEmpty { parts.append(channel) }
        if let quality = reservation.qualityName { parts.append(quality) }
        if let name = reservation.repeatName, name != "none" { parts.append(Codes.repeatLabel[name] ?? name) }
        if let genre = reservation.genreCode.flatMap({ Codes.genreLabel[$0 / 16] }) { parts.append(genre) }
        return ReservationRow(id: reservation.listKey, time: Format.time.string(from: reservation.start),
                              length: Format.duration(reservation.durationSec), recording: reservation.recording,
                              conflict: reservation.conflict, byTheRecorder: reservation.createdByRecorder,
                              viewing: reservation.kind == .viewing,
                              title: reservation.title, details: parts.joined(separator: " · "),
                              deleteHeld: model.isBusy(for: reservation.device),
                              logo: shelf?.key(model.logo(for: reservation),
                                               broadcastingType: reservation.broadcastingType,
                                               serviceID: reservation.serviceID) ?? "")
    }
}

/// The recordings' screen (`RecordingsScreen`): every recording on every disk, newest first, or the same recordings
/// gathered into programmes; the ones recorded more than once have a window of their own (`DuplicatesWindow`).
public struct RecordingsScreen: Sendable {
    /// 一覧, まとめ and 重複, and the one on (`RecordingsState.Mode`).
    public var modes: [Labelled]
    public var mode: String
    public var hasNoRecorder: Bool
    public var noRecorder: NoRecorder
    /// Being read, with none read yet: what is said in place of the list.
    public var isLoading: Bool
    public var loading: Said
    /// Nothing listed: what is said over the list.
    public var empty: Said
    /// `残り 120.5 GB` when the free space is known, `録画` when it is not.
    public var heading: String
    /// The recorder's line while it works, or what is shown: the disk and the genre picked, and how many. It is the
    /// one place the screen says what the recorder is doing, as on iOS, where it is also what a test waits on.
    public var subtitle: String
    /// The filters, as the iOS screen's menu offers them: 録画先 (only where there is more than one place), ジャンル
    /// with how many of each, 並び順 and 視聴状態. An empty code is すべて; `filtering` when any is not its default.
    public var destinations: [Labelled]
    public var destination: String
    public var genres: [Labelled]
    public var genre: String
    public var sorts: [Labelled]
    public var sort: String
    public var states: [Labelled]
    public var state: String
    public var filtering: Bool
    /// What the menu's button is called, by what it filters by: the disk only where there is more than one.
    public var filterMenuLabel: String
    /// More on the television's disk than the list holds, said under it.
    public var tvNote: String
    public var rows: [RecordingRow]
    /// The programmes, while まとめ is on.
    public var groups: [GroupRow]
    /// The question a row's delete asks, or what a delete or 保護解除 came to: one at a time (`hasAsked`), its
    /// button held while the row's device works (`actionHeld`).
    public var hasAsked: Bool
    public var asked: Asked
    public var actionHeld: Bool
    /// What each list is read again by, as on the iOS screen: the recorder's (`load`) each time the app connects,
    /// the television's (`loadTV`) each time it is attached, and the recorder's afresh (`loadOutdated`) when the
    /// disk in the USB slot is no longer the one the list was read from. What becomes of the television is no
    /// reason to ask the recorder again. The wait for a television's list that may still be coming is the window's
    /// own, for as long as the screen is shown (`RecordingsWindow.shown`).
    public var loadKey: String
    public var tvKey: String
    public var outdatedKey: String
    /// The logos of the stations the rows are of, each once.
    public var logos: [StationLogo]
}

public struct RecordingRow: Sendable {
    public var id: String
    public var title: String
    public var recording: Bool
    public var protected: Bool
    /// When, the disk where it is said, the station, the length, the size and the mode.
    public var details: String
    /// The key of its station's logo among the screen's `logos`, or nothing where the station has none, and how
    /// many UTF-16 units of `details` come before the channel's name, where the logo goes (never more than there
    /// are). No space is held for a station without one.
    public var logo: String
    public var logoAt: Int64
    /// `未視聴`, `視聴済み`, `途中まで`, and `unwatched` for the first, which is in the accent colour.
    public var watched: String
    public var unwatched: Bool
    /// How far a recording watched partway was watched, in hundredths; -1 for any other, which has no bar.
    public var resume: Int64
    public var genre: String
    /// What the row offers under a swipe (`AppModel.swipe(for:)`): `delete`, `unprotect`, or nothing; held while the
    /// row's device works or a run is under way.
    public var swipe: String
    /// The swipe's button, in the model's word for it (`AppModel.TitleSwipe.label`); empty where nothing is offered.
    public var swipeLabel: String
    public var held: Bool
}

/// A programme's row in まとめ: its name, how many recordings and how big, how many are new or protected where any
/// are, and from when to when they run.
public struct GroupRow: Sendable {
    public var id: String
    public var name: String
    public var count: String
    public var size: String
    public var unwatched: String
    public var locked: String
    public var span: String
}

public final class RecordingsWindow: Sendable {
    let model: AppModel
    let state: RecordingsState
    private let mode: ShownMode
    private let shown: Watched<RecordingsScreen>
    private let wait = TaskByID()

    @MainActor
    init(_ model: AppModel, mode: ShownMode) {
        self.model = model
        self.mode = mode
        let state = RecordingsState(model: model)
        self.state = state
        shown = Watched { RecordingsWindow.screen(state, mode.mode, model) }
        // As the iOS screen follows them with `onChange`, for as long as the app runs: the screen is the app's.
        _ = onChange(of: { model.timesForgotten }) { _ in state.recordersListsLetGo() }
        _ = onChange(of: { model.tvTimesForgotten }) { _ in state.televisionsListsLetGo() }
    }

    /// The screen has come on, or gone: told in the order it happened. While it is on, the window waits for a
    /// television's list that may still be coming, as the iOS screen's task keyed by `tvTitlesToWaitFor` does.
    public func shown(_ on: Bool) async {
        let model = model
        await MainActor.run {
            on ? wait.begin(id: { model.tvTitlesToWaitFor }) { await model.waitForTVTitles() } : wait.end()
        }
    }

    public func read() async -> RecordingsScreen { await shown.read() }
    public func observe(_ listener: some ScreenListener) { shown.watch(listener) }

    public func load() async {
        await model.loadTitles()
    }

    public func loadTV() async {
        await model.loadTVTitles()
    }

    public func loadOutdated() async {
        await model.loadOutdatedTitles()
    }

    /// Pulled down: the list read again from both devices, though not while a bulk job is walking it.
    public func pullDown() async {
        await model.pullDownTitles()
    }

    public func chooseDestination(_ code: String) async {
        await MainActor.run { model.titleDestination = code.isEmpty ? nil : code }
    }

    public func chooseGenre(_ code: String) async {
        await MainActor.run { model.titleGenre = Int(code) }
    }

    public func chooseSort(_ code: String) async {
        await MainActor.run { if let sort = AppModel.TitleSort(rawValue: code) { model.titleSort = sort } }
    }

    public func chooseState(_ code: String) async {
        await MainActor.run { model.titleState = WatchState(rawValue: code) }
    }

    /// 一覧, まとめ or 重複, kept as the iOS screen keeps it.
    public func chooseMode(_ code: String) async {
        await MainActor.run { if let chosen = RecordingsState.Mode(rawValue: code) { mode.choose(chosen) } }
    }

    // A swipe does nothing while the model holds its button back, as the iOS row's disabled button does.

    /// 削除 on the recording whose row has `id`, asked first.
    public func delete(_ id: String) async {
        await MainActor.run {
            guard let title = model.allTitles.first(where: { $0.listKey == id }), model.swipe(for: title) == .delete,
                  !state.holds(title) else { return }
            state.delete(title)
        }
    }

    /// 保護解除 on the protected recording whose row has `id`.
    public func unprotect(_ id: String) async {
        await MainActor.run {
            guard let title = model.allTitles.first(where: { $0.listKey == id }), model.swipe(for: title) == .unprotect,
                  !state.holds(title) else { return }
            state.unprotect(title)
        }
    }

    /// The button of the question shown with `key` that does something, and the question closed with it, in the
    /// order the iOS alert takes them.
    public func act(_ key: String) async {
        await MainActor.run {
            guard let asked = state.ask, Self.key(asked) == key, !state.holdsTheAction(for: asked) else { return }
            state.act(on: asked)
            state.askClosed()
        }
    }

    /// The question or the answer shown with `key` closed.
    public func closeAsked(_ key: String) async {
        await MainActor.run {
            guard let asked = state.ask, Self.key(asked) == key else { return }
            state.askClosed()
        }
    }

    static func key(_ asked: RecordingsState.Ask) -> String {
        switch asked {
        case .confirm(let title): "confirm-\(title.listKey)"
        case .failed(let said): "failed-\(said)"
        case .told(let said): "told-\(said)"
        }
    }

    /// The page of the programme whose row has `id`, while まとめ has it: a window of its own, ended as the page
    /// closes (`GroupWindow.closed`).
    public func openGroup(_ id: String) async -> GroupWindow? {
        await MainActor.run {
            model.titleGroups.first { $0.id == id }.map { GroupWindow(GroupSheetState(group: $0, model: model), model: model) }
        }
    }

    /// The sheet of the recording whose row has `id` (`RecordedTitle.listKey`), while the list has it.
    public func open(_ id: String) async -> TitleSheetWindow? {
        await MainActor.run {
            model.allTitles.first { $0.listKey == id }.map {
                TitleSheetWindow(TitleSheetState(title: $0, model: model), model: model)
            }
        }
    }

    @MainActor
    private static func screen(_ state: RecordingsState, _ mode: RecordingsState.Mode, _ model: AppModel) -> RecordingsScreen {
        // Only what the view that is on shows: each read filters and sorts every recording, and まとめ groups them.
        let listed = mode == .list ? model.shownTitles : []
        let groups = mode == .groups ? model.titleGroups : []
        let asked = state.ask.map { asked in
            let action = state.actionLabel(for: asked)
            return Asked(key: key(asked), title: state.askTitle, message: state.message(for: asked),
                         action: action?.label ?? "", destructive: action?.destructive ?? false,
                         closing: state.closingLabel(for: asked))
        }
        let shelf = LogoShelf()
        let rows = listed.map { row($0, model, shelf: shelf) }
        return RecordingsScreen(
            modes: RecordingsState.Mode.allCases.map { Labelled(code: $0.rawValue, label: $0.label) },
            mode: mode.rawValue,
            hasNoRecorder: model.recordingsHaveNoRecorder, noRecorder: NoRecorder(model),
            isLoading: model.recordingsAreLoading, loading: Said(AppModel.loadingRecordings),
            empty: Said(model.noRecordingsSays),
            heading: state.heading, subtitle: state.subtitle(in: mode),
            destinations: model.titleDestinations.isEmpty ? []
                : [Labelled(code: "", label: ListWords.allLabel)]
                    + model.titleDestinations.map { Labelled(code: $0.destination, label: $0.label) },
            destination: model.shownDestination ?? "",
            genres: genres(of: model.titleGenreCounts, among: model.titlesOnTheShownDisk.count),
            genre: model.titleGenre.map { "\($0)" } ?? "",
            sorts: AppModel.TitleSort.allCases.map { Labelled(code: $0.rawValue, label: $0.label) },
            sort: model.titleSort.rawValue,
            states: [Labelled(code: "", label: ListWords.allLabel)] + WatchState.allCases.map { Labelled(code: $0.rawValue, label: $0.label) },
            state: model.titleState?.rawValue ?? "",
            filtering: state.filtering,
            filterMenuLabel: RecordingsState.filterMenuLabel(hasDestinations: !model.titleDestinations.isEmpty),
            tvNote: model.tvTitlesNote?.asABody ?? "",
            rows: rows,
            groups: groups.map {
                GroupRow(id: $0.id, name: $0.name, count: $0.countSaid, size: $0.sizeSaid, unwatched: $0.newSaid ?? "",
                         locked: $0.protectedSaid ?? "", span: $0.span)
            },
            hasAsked: asked != nil,
            asked: asked ?? Asked(key: "", title: "", message: "", action: "", destructive: false, closing: ""),
            actionHeld: state.ask.map(state.holdsTheAction) ?? false,
            loadKey: "\(model.connected && !model.offline)", tvKey: model.tvTitlesToRead,
            outdatedKey: "\(model.titlesOutOfStep)", logos: shelf.logos)
    }

    /// The genre menu's choices: every recording, then each genre that has any, each with how many, as the iOS menu
    /// counts them.
    @MainActor
    static func genres(of counts: [Int: Int], among all: Int) -> [Labelled] {
        [Labelled(code: "", label: RecordingsState.allGenresLabel(count: all))]
            + Codes.genreLabel.keys.sorted().compactMap { level in
                guard let count = counts[level], count > 0 else { return nil }
                return Labelled(code: "\(level)", label: RecordingsState.genreChoiceLabel(level, count: count))
            }
    }

    /// A recording's row. On a programme's page what it offers under a swipe and when that is held are the page's
    /// to say (`swipe`, `held`); elsewhere the model's.
    @MainActor
    static func row(_ title: RecordedTitle, _ model: AppModel, swipe: AppModel.TitleSwipe?? = nil,
                    held: Bool? = nil, shelf: LogoShelf? = nil) -> RecordingRow {
        let offered = swipe ?? model.swipe(for: title)
        var parts = [Format.dateTime.string(from: title.start)]
        if let disk = model.diskShown(title) { parts.append(disk) }
        let channel = model.channelName(for: title)
        // The logo goes before the channel's name. A station with a logo but no name is a part of its own on iOS; here
        // the logo then stands before whatever follows the disk, or at the end of the line when nothing does.
        let before = parts.count
        if !channel.isEmpty { parts.append(channel) }
        if title.lengthKnown { parts.append(Format.duration(title.durationSec)) }
        if let size = Format.size(of: title) { parts.append(size) }
        if let quality = title.qualityName { parts.append(quality) }
        let details = parts.joined(separator: " · ")
        let lead = parts.prefix(before).joined(separator: " · ") + (parts.count > before ? " · " : "")
        return RecordingRow(id: title.listKey, title: title.title, recording: title.recording, protected: title.protected,
                            details: details,
                            logo: shelf?.key(model.logo(for: title), broadcastingType: title.broadcastingType,
                                             serviceID: title.serviceID) ?? "",
                            logoAt: Int64(lead.utf16.count), watched: title.watchState.label,
                            unwatched: title.watchState == .unwatched,
                            resume: title.watchState == .partway ? Int64((title.resumeFraction * 100).rounded()) : -1,
                            genre: title.genre?.label ?? "",
                            swipe: offered == .delete ? "delete" : offered == .unprotect ? "unprotect" : "",
                            swipeLabel: offered?.label ?? "",
                            held: held ?? !model.canAlter(title))
    }
}
