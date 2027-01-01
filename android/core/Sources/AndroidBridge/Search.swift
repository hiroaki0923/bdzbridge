import Foundation
import RecBridgeModel
import RecorderKit

/// What the search shows (`SearchState.Shows`).
public enum SearchShows: String, Sendable {
    /// What can be searched, and that the field is to be tapped for the scopes: never here, where the scopes are on
    /// the screen at all times (`SearchState.searching`).
    case invitation
    /// What the chosen scope searches, and how.
    case scopeExplained
    /// The guide's answer on its way, with nothing from before to show meanwhile.
    case waiting
    case nothingFound
    case results
}

/// What the search looks through (`SearchState.Scope`).
public enum SearchScope: String, Sendable {
    /// 番組表: the programmes still to come.
    case guide
    /// 予約: what is set to record.
    case reservations
    /// 録画: what is recorded.
    case recordings
}

/// The search (`SearchScreen` on iOS): one box over the programmes still to come, what is set to record and what is
/// recorded, as the model's `SearchState` works it.
public struct SearchScreen: Sendable {
    /// The results, or what is shown in their place.
    public var shows: SearchShows
    /// What is said in place of the results: what the chosen scope searches and how, or that nothing was found.
    public var said: Said
    /// 番組表, 予約 and 録画, each by its scope's raw value, and the one searched.
    public var scopes: [Labelled]
    public var scope: SearchScope
    /// What the field says while it is empty.
    public var prompt: String
    /// What is in the box, as the model has it: what the field starts with.
    public var query: String
    /// The genres the guide's programmes can be narrowed to, every one first, each by its code and that one by none;
    /// empty where there is no genre to pick, in the other two scopes among them.
    public var genres: [Labelled]
    public var genre: String
    /// What the genre's chip is called, whose genre it is said; what is on it, the genre picked or `ジャンル`; and
    /// whether one is picked.
    public var genreHeading: String
    public var genreLabel: String
    public var genrePicked: Bool
    /// `番組表 12 件以上`, while something is found.
    public var countLine: String
    /// At the top of the guide's results when there are more than the list holds.
    public var moreLine: String
    public var programmes: [FoundProgramme]
    /// What tells the page of programmes still to be read after these from any other, empty where there is none: the
    /// list's end asks for it as it comes into view, once for each (`SearchWindow.readOn`).
    public var nextPage: String
    /// The logos of the stations the programmes found are on, each once.
    public var logos: [StationLogo]
    public var reservations: [ReservationRow]
    public var recordings: [RecordingRow]
}

/// A programme the guide's search found: its row as the guide's list words it, the day it is on, since what is found
/// is of every day of the guide, and, for one found only in its details, the words found with a little on either side.
public struct FoundProgramme: Sendable {
    public var row: GuideRow
    /// `11/8(日)`.
    public var day: String
    /// The key of its station's logo among `SearchScreen.logos`.
    public var logo: String
    public var hasSnippet: Bool
    public var before: String
    public var match: String
    public var after: String
}

public struct StationLogo: Sendable {
    public var key: String
    /// As an image file.
    public var image: [UInt8]
}

public final class SearchWindow: Sendable {
    let model: AppModel
    let search: SearchState
    private let clock: MinuteClock
    private let shown: Watched<SearchScreen>
    private let tasks = SearchTasks()

    @MainActor
    init(_ model: AppModel, clock: MinuteClock, pageSize: Int = SearchState.pageSize) {
        self.model = model
        self.clock = clock
        let search = SearchState(model: model, pageSize: pageSize)
        // The scopes are offered beside the field all the time here, not only once the field is tapped, so the
        // screen says what the chosen one searches from the start.
        search.searching = true
        self.search = search
        shown = Watched { SearchWindow.screen(search, model) }
    }

    public func read() async -> SearchScreen { await shown.read() }
    public func observe(_ listener: some ScreenListener) { shown.watch(listener) }

    /// The screen has come on, or gone: told in the order it happened. While it is on, the window searches and reads
    /// as the iOS screen's four tasks do, each begun again when what it is keyed by moves.
    public func shown(_ on: Bool) async {
        await MainActor.run { on ? tasks.begin(search) : tasks.end() }
    }

    public func type(_ text: String) async {
        await MainActor.run { search.query = text }
    }

    /// The scope by its raw value (`SearchScope`).
    public func chooseScope(_ code: String) async {
        await MainActor.run {
            if let scope = SearchState.Scope.allCases.first(where: { SearchScope($0).rawValue == code }) {
                search.scope = scope
            }
        }
    }

    /// The genre by its code (`SearchScreen.genres`), none for every one.
    public func chooseGenre(_ code: String) async {
        await MainActor.run { search.genre = Int(code) }
    }

    /// The next page of a genre's list (`SearchScreen.nextPage`).
    public func readOn() async {
        await search.readOn()
    }

    /// The sheet of a programme found, while the results have it.
    public func openProgramme(_ id: String) async -> ProgrammeSheetWindow? {
        await MainActor.run {
            search.guide.hits.first { $0.id == id }.map {
                ProgrammeSheetWindow(ProgramSheetState(program: $0.program, model: model), model: model, clock: clock)
            }
        }
    }

    /// The sheet of a reservation found, while a device's list has it.
    public func openReservation(_ id: String) async -> ReservationSheetWindow? {
        await MainActor.run {
            model.reservation(listKey: RowKey(rawValue: id)).map {
                ReservationSheetWindow(ReservationSheetState(reservation: $0, model: model), model: model, clock: clock)
            }
        }
    }

    /// The sheet of a recording found, while a device's list has it.
    public func openRecording(_ id: String) async -> TitleSheetWindow? {
        await MainActor.run {
            model.allTitles.first { $0.listKey.rawValue == id }.map {
                TitleSheetWindow(TitleSheetState(title: $0, model: model), model: model)
            }
        }
    }

    private static func code(_ genre: Int?) -> String { genre.map { "\($0)" } ?? "" }

    @MainActor
    private static func screen(_ search: SearchState, _ model: AppModel) -> SearchScreen {
        let shows = search.shows
        var said = Said("")
        switch shows {
        case .invitation: said = Said(search.invitation)
        case .scopeExplained: said = Said(search.scopeExplained)
        case .nothingFound: said = search.nothingFoundInTheGenre.map { Said($0) }
            ?? Said("見つかりませんでした", "「\(search.query)」に当てはまるものは、\(search.scope.label)にありません。")
        case .waiting, .results: break
        }
        let hits = shows == .results && search.scope == .guide ? search.guide.hits : []
        var logos: [StationLogo] = [], listed: Set<String> = []
        let programmes = hits.map { hit -> FoundProgramme in
            let program = hit.program
            let key = "\(program.broadcasting)-\(program.serviceID)"
            if listed.insert(key).inserted, let logo = model.logo(for: program) {
                logos.append(StationLogo(key: key, image: [UInt8](logo)))
            }
            return FoundProgramme(row: GuideWindow.row(program, model), day: Format.day.string(from: program.start),
                                  logo: key, hasSnippet: hit.snippet != nil, before: hit.snippet?.before ?? "",
                                  match: hit.snippet?.match ?? "", after: hit.snippet?.after ?? "")
        }
        let shelf = LogoShelf()
        let reservations: [ReservationRow] = shows == .results && search.scope == .reservations
            ? search.reservations.map { reservation in
                // A reservation found says its day before its time: the list it is found in is not under the days'
                // headings, as the reservations' own is. Its delete is held by its device's work, as on that list
                // (`ReservationsState.holdsDeleting`): the search has no state of that list to ask.
                ReservationsWindow.row(reservation, model, shelf, dated: true,
                                       deleteHeld: model.isBusy(for: reservation.device))
            } : []
        let recordings: [RecordingRow] = shows == .results && search.scope == .recordings
            ? search.recordings.map { RecordingsWindow.row($0, model, shelf: shelf) } : []
        logos += shelf.logos
        return SearchScreen(
            shows: SearchShows(shows), said: said,
            scopes: SearchState.Scope.allCases.map { Labelled(code: SearchScope($0).rawValue, label: $0.label) },
            scope: SearchScope(search.scope), prompt: search.scope.prompt, query: search.query,
            genres: search.offersGenres ? search.genreChoices.map { Labelled(code: code($0.genre), label: $0.label) } : [],
            genre: code(search.genre), genreHeading: SearchState.genreHeading,
            genreLabel: search.narrowedToAGenre ? search.genreSaid : SheetWords.genre,
            genrePicked: search.narrowedToAGenre,
            countLine: search.countLine ?? "", moreLine: search.moreLine ?? "", programmes: programmes,
            nextPage: shows == .results ? search.nextPage?.key ?? "" : "", logos: logos,
            reservations: reservations, recordings: recordings)
    }
}

extension SearchShows {
    init(_ shows: SearchState.Shows) {
        self = switch shows {
        case .invitation: .invitation
        case .scopeExplained: .scopeExplained
        case .waiting: .waiting
        case .nothingFound: .nothingFound
        case .results: .results
        }
    }
}

extension SearchScope {
    init(_ scope: SearchState.Scope) {
        self = switch scope {
        case .guide: .guide
        case .reservations: .reservations
        case .recordings: .recordings
        }
    }
}

/// The search screen's four tasks, as the iOS screen keys them (`task(id:)`): the guide searched again as the words,
/// the genre, the scope or the guide itself change, the genres there are to pick read as the last two do, the
/// recorder's lists read as a scope is turned to and as the app connects, and the television's as a scope is turned
/// to.
@MainActor
final class SearchTasks {
    private let guide = TaskByID(), genres = TaskByID(), lists = TaskByID(), televisions = TaskByID()

    nonisolated init() {}

    func begin(_ search: SearchState) {
        guide.begin(id: { search.guideRequest }) { await search.searchTheGuide() }
        genres.begin(id: { search.genresWanted }) { await search.readTheGenres() }
        lists.begin(id: { search.listsWanted }) { await search.readTheRecordersList() }
        televisions.begin(id: { search.scope }) { await search.readTheTelevisionsList() }
    }

    func end() {
        guide.end()
        genres.end()
        lists.end()
        televisions.end()
    }
}
