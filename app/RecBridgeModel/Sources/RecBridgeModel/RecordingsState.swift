import Foundation
import Observation
import RecorderKit

/// The recordings' screen as the reader works it: which of its three views is on, what it says under its title, the
/// delete a row's swipe asks for and its question, a protected row's 保護解除, and what the one alert says. The
/// screen lays it out and hands this what is swiped and pressed; the list, its filters and its sort are the
/// model's (`shownTitles`, `titleGroups`).
@MainActor
@Observable
public final class RecordingsState {
    @ObservationIgnored private let model: AppModel

    /// The row swiped, by key rather than by value (`RecordedTitle.listKey`): the recording is read back out of
    /// the model when the question asks, so a delete can only ever be sent for a row the list still holds. Read
    /// through `picked`.
    private var removing: Picked?
    private var failure: String?
    /// What a delete that went through had to say: that the recording was deleted already.
    private var told: String?

    public init(model: AppModel) {
        self.model = model
    }

    private struct Picked {
        var listKey: String
        var device: DeviceSlot
        /// How many times each device's lists had been let go of as the row was picked.
        var recordersLetGo: Int
        var televisionsLetGo: Int
    }

    /// The key of the row picked for deletion, while it stands (`AppModel.timesLetGo(of:)`): any pick goes with the
    /// recorder's lists, a television's row among them, and a television's row goes with the television's as well.
    /// A recorder's row that has left the list stays picked through the television's going, so its question comes
    /// back if the row is listed again under the same key, as it does where no television goes in between.
    private var picked: String? {
        guard let removing, model.timesLetGo(of: .recorder) == removing.recordersLetGo,
              removing.device != .tv || model.timesLetGo(of: .tv) == removing.televisionsLetGo else { return nil }
        return removing.listKey
    }

    // MARK: - which view

    /// The screen's three views of the same recordings, as the model keeps the reader's pick
    /// (`AppModel.recordingsMode`, `DefaultsKey.recordingsMode`): every recording, the recordings gathered into
    /// programmes, and the ones recorded more than once. Anything else kept there is the list.
    public enum Mode: String, CaseIterable, Sendable {
        case list, groups, dups

        public init(kept: String?) {
            self = kept.flatMap(Mode.init(rawValue:)) ?? .list
        }

        public var label: String {
            switch self {
            case .list: "一覧"
            case .groups: "まとめ"
            case .dups: "重複"
            }
        }
    }

    // MARK: - what the screen says

    /// The button that changes the view, among the three of `Mode`, and the heading over them.
    public static let viewMenuLabel = "表示を変える"
    public static let viewHeading = "表示"

    /// The headings of the filters' menu, the sort's being `ListWords.sortHeading`: the disk, the genre and the watch
    /// state, called as the sheets call them.
    public static let destinationHeading = SheetWords.disk
    public static let genreHeading = SheetWords.genre
    public static let viewingHeading = TitleSheetState.viewingLabel

    /// The menu's button, by what it filters by: the disk only where there is more than one place to tell apart.
    public static func filterMenuLabel(hasDestinations: Bool) -> String {
        hasDestinations ? "録画先・ジャンル・並び順・視聴状態で絞り込む" : "ジャンル・並び順・視聴状態で絞り込む"
    }

    /// The genre menu's first choice: every recording, with how many there are.
    public static func allGenresLabel(count: Int) -> String {
        "\(ListWords.allLabel) \(Format.count(count))"
    }

    /// One of its other choices: a genre, with how many recordings there are of it.
    public static func genreChoiceLabel(_ level: Int, count: Int) -> String {
        "\(Codes.genreLabel[level] ?? "") \(Format.count(count))"
    }

    /// The screen's title: the free space of the disk shown, which is worth a permanent place, or 録画 while it is
    /// not known.
    public var heading: String {
        model.shownFreeBytes.map { "残り \(Format.gigabytes($0, on: model.shownFreeDevice))" } ?? "録画"
    }

    /// Under the title: what the app is doing with a device, or what is being shown in the view that is on
    /// (`AppModel.recordingsMode`), since the filters live behind a menu.
    public var subtitle: String {
        let mode = model.recordingsMode
        if let busy = model.busy { return busy }
        if mode == .dups { return "\(model.duplicates.count) 組の重複" }
        let what = mode == .groups ? "\(model.titleGroups.count) 番組" : "\(model.shownTitles.count) 件"
        let disk = model.shownDestination.map(model.titleDestinationLabel)
        let genre = model.titleGenre.flatMap { Codes.genreLabel[$0] }
        return ([disk, genre].compactMap { $0 } + [what]).joined(separator: " · ")
    }

    /// Whether the list is narrowed or sorted otherwise than newest first, which the menu's icon marks.
    public var filtering: Bool {
        model.shownDestination != nil || model.titleGenre != nil || model.titleState != nil
            || model.titleSort != .newest
    }

    /// What a recording's row says, on the list, a programme's page and in the search's results alike
    /// (`AppModel.listRow(for:)`). How the parts are laid out and joined, and where the logo goes, is each platform's.
    public struct Row: Equatable, Sendable {
        /// What tells it from the other rows (`RecordedTitle.listKey`).
        public var id: String
        public var title: String
        /// What is marked before the title: being recorded now (`ListWords.recordingMark`), and protected.
        public var recording: Bool
        public var protected: Bool
        /// The details before the station: when, then the disk where it is said.
        public var beforeTheStation: [String]
        /// The station's name, empty where it has none.
        public var station: String
        /// The details after the station, each only where it is said: the length, the size and the mode.
        public var afterTheStation: [String]
        /// The station's logo, nil for a station with none (`AppModel.logo(for:)`).
        public var logo: Data?
        /// The watch state's word (`WatchState.label`), and whether it is 未視聴, which is in the accent colour.
        public var watched: String
        public var unwatched: Bool
        /// How far one watched partway was watched, as a fraction; nil for any other, which has no bar.
        public var resume: Double?
        /// The genre's first level, nil where there is none the tables name.
        public var genre: String?
    }

    // MARK: - the question or the answer

    /// One alert does both jobs, because two on the same view is not something SwiftUI promises to honour.
    public enum Ask {
        case confirm(RecordedTitle)
        case failed(String)
        case told(String)
    }

    var ask: Ask? {
        if let failure { return .failed(failure) }
        if let told { return .told(told) }
        if let key = picked, let title = model.allTitles.first(where: { $0.listKey == key }) {
            return .confirm(title)
        }
        return nil
    }

    /// The question or the answer up, as the screens draw it. 削除する under the question is held while the device
    /// that holds the recording works, or a run walks its list.
    public var asked: AppModel.Asked<Ask>? {
        ask.map { asked in
            let (action, held): ((label: String, destructive: Bool)?, Bool) = switch asked {
            case .confirm(let title): ((SheetWords.confirmDeleteLabel, true), !model.canAlter(title))
            case .failed, .told: (nil, false)
            }
            return AppModel.Asked(asked, key: Self.key(asked), title: title(for: asked), message: message(for: asked),
                                  action: action, held: held)
        }
    }

    /// What tells one question or answer from another, for a press that comes back with it: the recording it is
    /// about, or what it says.
    private static func key(_ asked: Ask) -> String {
        switch asked {
        case .confirm(let title): "confirm-\(title.listKey)"
        case .failed(let said): "failed-\(said)"
        case .told(let said): "told-\(said)"
        }
    }

    private func title(for asked: Ask) -> String {
        switch asked {
        case .failed: SheetWords.failureTitle
        case .told: "録画"
        case .confirm: SheetWords.deleteRecordingQuestion
        }
    }

    /// What the question or the answer says under its title.
    private func message(for asked: Ask) -> String {
        switch asked {
        case .confirm(let title): AppModel.deleteMessage(title)
        case .failed(let reason), .told(let reason): reason.asABody
        }
    }

    /// 削除する, under the question: of the recording the question was asked about, as it was handed to the button.
    /// What it came to is said in the same alert, once the question has closed.
    public func act(on asked: Ask) {
        guard case .confirm(let title) = asked else { return }
        Task {
            switch await model.delete(title) {
            case .notDone(let why): failure = why
            case .done(let more): told = more
            }
        }
    }

    /// Lets go of whatever the alert was up for, as it closes.
    public func askClosed() {
        (removing, failure, told) = (nil, nil, nil)
    }

    // MARK: - a row swiped

    /// 削除 on a row: asked first -- this is the device's disk and there is no undo.
    public func delete(_ title: RecordedTitle) {
        removing = Picked(listKey: title.listKey, device: title.device,
                          recordersLetGo: model.timesLetGo(of: .recorder), televisionsLetGo: model.timesLetGo(of: .tv))
    }

    /// 保護解除 on a protected row, which has to happen before it can be deleted. Why it could not be done is said in
    /// the alert.
    public func unprotect(_ title: RecordedTitle) {
        Task {
            if case .notDone(let why) = await model.setProtected(title, false) { failure = why }
        }
    }

    /// A row's swipe is held while the device that holds the row works or a run is under way.
    public func holds(_ title: RecordedTitle) -> Bool { !model.canAlter(title) }
}

extension AppModel {
    /// What a recording's row offers under a swipe.
    public enum TitleSwipe: Sendable {
        /// 削除, asked first.
        case delete
        /// 保護解除: the device refuses to delete a protected recording, so that has to happen first.
        case unprotect

        /// The button's word: the lists' 削除 (`ListWords.deleteLabel`), or 保護解除.
        public var label: String {
            switch self {
            case .delete: ListWords.deleteLabel
            case .unprotect: "保護解除"
            }
        }
    }

    /// What `title`'s row offers under a swipe, by the delete's own door (`whyNot(deleting:)`): the delete where it
    /// would be let through, 保護解除 for a protected one, and nothing otherwise -- the device is writing to this
    /// one and refuses to delete it, and the row says 録画中, which is the answer to why there is no button; or its
    /// disk has left the slot, and the list is about to be read again.
    public func swipe(for title: RecordedTitle) -> TitleSwipe? {
        switch whyNot(deleting: title) {
        case nil: .delete
        case RecorderDriver.protectedCannotBeDeleted?: .unprotect
        default: nil
        }
    }
}
