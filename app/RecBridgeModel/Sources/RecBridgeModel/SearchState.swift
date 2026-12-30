import Foundation
import Observation
import RecorderKit

/// One box that searches the three lists the app holds: programmes still to come, what is set to record, and what
/// is already recorded. The guide's can be narrowed to a genre too, or read down by a genre alone. The guide half
/// reads the on-device cache, so it works away from home; the other two read what the recorder has said, which needs
/// it to be reachable -- and, of what is set to record, what the television has said as well. The screen lays it out
/// and hands this what is typed and picked.
@MainActor
@Observable
public final class SearchState {
    @ObservationIgnored private let model: AppModel

    public enum Scope: String, CaseIterable, Identifiable, Sendable {
        case guide, reservations, recordings
        public var id: Self { self }

        public var label: String {
            switch self {
            case .guide: "番組表"
            case .reservations: "予約"
            case .recordings: "録画"
            }
        }

        public var prompt: String {
            switch self {
            case .guide: "番組名・出演者・番組内容"
            case .reservations: "予約した番組名"
            case .recordings: "録画した番組名"
            }
        }

        /// What the scope looks through. The reservations' names the television too where one is registered,
        /// since its reservations are among what is found.
        public func explanation(withTelevision: Bool) -> String {
            switch self {
            case .guide:
                "番組名、番組内容、出演者などの詳細に含まれる言葉で、今後 8 日分の番組を検索します。"
                    + "番組名に含まれるものから順に並びます。"
            case .reservations:
                (withTelevision ? "レコーダーとテレビ" : "レコーダー")
                    + "にある予約を番組名で検索します。おまかせ・まる録による予約も含みます。"
            case .recordings:
                (withTelevision ? "レコーダーとテレビ" : "レコーダー") + "に録画されている番組を番組名で検索します。"
            }
        }
    }

    public var query: String
    /// Coming back to the guide with other words than the list on screen answers: that list is not left up while
    /// the new one comes, as it is while typing, since nothing on screen would say it is the old one.
    public var scope: Scope {
        didSet { if scope != oldValue, scope == .guide, answered != question { takeDownTheAnswer() } }
    }
    /// The top-level genre the guide's programmes are narrowed to, nil for every one: this screen's own, and not kept
    /// between launches. With no words it is looked for by itself. Another genre takes the list down at once: under
    /// the new genre's name it would be the wrong one.
    public var genre: Int? {
        didSet { if genre != oldValue { takeDownTheAnswer() } }
    }
    /// The genres that programmes still to come have, on the stations shown, in the order of their codes.
    private var genres: [Int] = []
    /// Whether the search field is in use. The scopes show only while it is, so before that the screen says what
    /// can be searched rather than what the chosen scope searches.
    public var searching = false
    /// What the guide's answer lists: the best matches of the words, or, of a genre alone, as far as it has been
    /// read (`nextPage`).
    public private(set) var guide = GuideSearchResults()
    /// What `guide` is the answer to, nil while there is none. While it differs from what is asked the answer is on
    /// its way, and the old one is left up so that the list does not blink at every character typed.
    private var answered: Question?
    /// How far a genre's list has been read, while `guide` is one.
    private var listing: Listing?
    /// Counts what the guide was asked, so that an answer that comes after a later one was asked for is let go.
    @ObservationIgnored private var asked = 0
    /// The words last looked for, which are waited for no more: the wait is for words still being typed.
    @ObservationIgnored private var lookedFor = ""
    /// The page being read, which is not asked for twice.
    @ObservationIgnored private var pageOut: NextPage?

    /// What the guide is searched for: the words in the box, none for spaces alone, and the genre.
    private struct Question: Equatable {
        var words: String
        var genre: Int?
    }

    private var question: Question {
        Question(words: Search.terms(query).isEmpty ? "" : query, genre: genre)
    }

    /// A genre's list as it stands. `since` is when it was asked for, kept for all of its pages: by the clock of each
    /// page, a programme that ended between two would move the rest up, and one would be passed over.
    private struct Listing {
        var asked: Int
        var since: Date
        var read: Int
        var total: Int
    }

    /// How many programmes of a genre are read at a time, unless a test or the command line asks for shorter pages.
    public static let pageSize = 100
    @ObservationIgnored private let pageSize: Int

    private func takeDownTheAnswer() {
        guide = GuideSearchResults()
        answered = nil
        listing = nil
    }

    /// A search, with `-searchFor ニュース` in the model's defaults filling the box at launch, which is how the
    /// results are checked without typing, and `-searchScope recordings` picking which of the three to search, the
    /// same way `-startTab` picks a tab. `-searchPage 20` makes a genre's pages that long, for a test that has none
    /// to hand in.
    public init(model: AppModel, pageSize: Int? = nil) {
        self.model = model
        let asked = model.defaults.integer(forKey: DefaultsKey.searchPage)
        self.pageSize = pageSize ?? (asked > 0 ? asked : Self.pageSize)
        query = model.defaults.string(forKey: DefaultsKey.searchFor) ?? ""
        scope = Scope(rawValue: model.defaults.string(forKey: DefaultsKey.searchScope) ?? "") ?? .guide
    }

    // MARK: - what is found

    /// The same normalisation and the same words the cache search uses in SQL, so that what matches in one place
    /// matches in the others: full width and half width, upper and lower case, all the same, and every word
    /// separated by a space has to be there.
    private func matches(_ text: String) -> Bool { Search.matches(query, in: text) }

    /// Of both devices, as the reservations' own tab lists them.
    public var reservations: [Reservation] { model.allReservations.filter { matches($0.title) } }
    public var recordings: [RecordedTitle] { model.allTitles.filter { matches($0.title) } }

    /// Nothing to look for: an empty box, or spaces alone, which would otherwise match every reservation. In the
    /// guide a genre is something to look for by itself.
    public var blank: Bool { question.words.isEmpty && (scope != .guide || genre == nil) }

    public var count: Int {
        guard !blank else { return 0 }
        switch scope {
        case .guide: return listing?.total ?? guide.hits.count
        case .reservations: return reservations.count
        case .recordings: return recordings.count
        }
    }

    /// What the screen shows.
    public enum Shows: Equatable, Sendable {
        /// Nothing to look for and the field not in use: what can be searched.
        case invitation
        /// Nothing to look for, the field in use: what the chosen scope searches, and how.
        case scopeExplained
        /// The guide's answer is still on its way and there is nothing from before to show meanwhile.
        case waiting
        /// Nothing found.
        case nothingFound
        case results
    }

    public var shows: Shows {
        if blank { return searching ? .scopeExplained : .invitation }
        if scope == .guide, answered != question, guide.hits.isEmpty { return .waiting }
        return count == 0 ? .nothingFound : .results
    }

    /// The screen's title.
    public static let title = TabWords.search

    /// That a genre can be picked is said only while there is one to pick (`offersGenres`), here and in
    /// `scopeExplained`.
    public var invitation: AppModel.ScreenSays {
        AppModel.ScreenSays(Self.title, "番組表・予約・録画を検索できます。検索欄をタップすると、どれを検索するか選べます。"
                                + (offersGenres ? "\n番組表の番組は、ジャンルを選んで探すこともできます。" : ""))
    }

    public var scopeExplained: AppModel.ScreenSays {
        AppModel.ScreenSays("\(scope.label)を検索", scope.explanation(withTelevision: model.tv != nil)
                                + (offersGenres ? "\nジャンルを選ぶと、そのジャンルの番組に絞り込みます。"
                                    + "言葉を入れずにジャンルだけを選ぶと、放送中とこれからの番組が早い順に並びます。" : "")
                                + "\nスペースで区切ると、すべての語を含むものに絞り込みます。"
                                + "全角と半角、大文字と小文字は区別しません。")
    }

    /// What is said where nothing was found with a genre picked, which the words alone do not explain; nil with none
    /// picked, and in the other two scopes.
    public var nothingFoundInTheGenre: AppModel.ScreenSays? {
        guard scope == .guide, let genre else { return nil }
        let name = Codes.genreLabel[genre] ?? ""
        return AppModel.ScreenSays("見つかりませんでした", question.words.isEmpty
            ? "放送中とこれからの番組に、ジャンルが「\(name)」のものはありません。"
            : "ジャンルが「\(name)」の番組に、「\(query)」に当てはまるものはありません。"
                + "ジャンルを「\(ListWords.allLabel)」にすると、すべての番組から探します。")
    }

    /// Under the screen's title, while something is found: the scope and how many, the guide's best matches being
    /// what it holds, and a genre alone being counted whole, however far its list has been read.
    public var countLine: String? {
        count > 0 ? "\(scope.label) \(listing == nil ? "\(count)" : Format.count(count)) 件"
            + (scope == .guide && guide.more ? "以上" : "") : nil
    }

    /// At the top of the guide's results, where it is read before the list is taken for everything there is: the
    /// best matches are what the list holds, so narrowing is the way to the rest.
    public var moreLine: String? {
        guide.more ? "\(guide.hits.count) 件以上あります。語を足して絞り込んでください" : nil
    }

    // MARK: - the genre

    /// The control's name, which says whose genre it is: before the field is in use no scope is on the screen.
    public static let genreHeading = "番組表のジャンル"

    /// One of the menu's choices: a genre, or every one.
    public struct GenreChoice: Identifiable, Equatable, Sendable {
        public var genre: Int?
        public var id: Int { genre ?? -1 }
        public var label: String { genre.map { Codes.genreLabel[$0] ?? "" } ?? ListWords.allLabel }
    }

    /// Every programme first, then the genres that the guide has something of.
    public var genreChoices: [GenreChoice] { [GenreChoice(genre: nil)] + genres.map { GenreChoice(genre: $0) } }

    /// Whether the genre can be picked: in the guide's scope alone, and while the guide has any.
    public var offersGenres: Bool { scope == .guide && !genres.isEmpty }

    /// What the control says is picked, and whether that narrows anything, which its icon marks.
    public var genreSaid: String { GenreChoice(genre: genre).label }
    public var narrowedToAGenre: Bool { genre != nil }

    /// What the genres are read again for: coming to the guide's scope, and the guide read again from the cache.
    public struct GenresWanted: Equatable, Sendable {
        var scope: Scope
        var guideRead: Int
    }

    public var genresWanted: GenresWanted { GenresWanted(scope: scope, guideRead: model.guideReadsDone) }

    /// Reads which genres there are to pick. One picked that the guide no longer has goes back to every one, since the
    /// menu would no longer name it.
    public func readTheGenres() async {
        guard scope == .guide, let held = await model.genresStillToCome(), !Task.isCancelled else { return }
        genres = held.filter { Codes.genreLabel[$0] != nil }
        if let genre, !genres.contains(genre) { self.genre = nil }
    }

    // MARK: - asking

    /// What the guide search is run again for: new words, another genre, coming back to the guide from the other two,
    /// or the guide read again from the cache, its programmes or its stations changed.
    public struct GuideRequest: Equatable, Sendable {
        var query: String
        var genre: Int?
        var scope: Scope
        var guideRead: Int
    }

    public var guideRequest: GuideRequest {
        GuideRequest(query: query, genre: genre, scope: scope, guideRead: model.guideReadsDone)
    }

    /// Searches the guide for what is in the box and the genre picked: a moment after the last change of the words,
    /// since the screen cancels the one under way whenever the request changes, so that the wait is the debounce, and
    /// at once for anything else. The guide is searched only while it is the scope.
    public func searchTheGuide() async {
        guard scope == .guide else { return }
        guard !blank else {
            takeDownTheAnswer()
            lookedFor = ""
            return
        }
        let question = question
        if !question.words.isEmpty, question.words != lookedFor {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
        }
        lookedFor = question.words
        asked += 1
        let turn = asked
        if question.words.isEmpty, let genre = question.genre {
            await list(genre, for: question, turn: turn)
        } else {
            let found = await model.search(question.words, genre: question.genre)
            guard stands(question, turn: turn) else { return }
            guide = found
            listing = nil
            answered = question
        }
    }

    /// The first page of a genre's list, or, asked again for the list on screen, as much of it as had been read, so
    /// that the reader is not taken back up it.
    private func list(_ genre: Int, for question: Question, turn: Int) async {
        let since = Date()
        let read = answered == question ? listing?.read ?? 0 : 0
        let page = await model.programmes(ofGenre: genre, since: since, limit: max(pageSize, read), offset: 0)
        guard stands(question, turn: turn) else { return }
        let programs = page?.programs ?? []
        guide = GuideSearchResults(hits: programs.map(GuideSearchHit.init(listed:)))
        listing = Listing(asked: turn, since: since, read: programs.count, total: page?.total ?? 0)
        answered = question
    }

    /// Whether the answer to what was asked in `turn` is still the one wanted: nothing was asked since, and what is
    /// picked and typed is as it was.
    private func stands(_ question: Question, turn: Int) -> Bool {
        !Task.isCancelled && turn == asked && question == self.question
    }

    /// A page of a genre's list that is still to be read: which list, and from where in it.
    public struct NextPage: Hashable, Sendable {
        var asked: Int
        var offset: Int

        /// The same as a text, for a screen that cannot be handed the value.
        public var key: String { "\(asked)-\(offset)" }
    }

    /// The page after the ones on screen, nil when there is none: the list is all there, or is the answer to words.
    /// While there is one the screen has something at the list's end that asks for it as it comes into view, once for
    /// each value of this (`readOn`).
    public var nextPage: NextPage? {
        guard scope == .guide, let listing, listing.read < listing.total else { return nil }
        return NextPage(asked: listing.asked, offset: listing.read)
    }

    /// Reads the next page and puts it after the ones on screen. One at a time, and none while another answer is on
    /// its way, which would replace the list. A page once asked for is put on whether or not the screen's task was
    /// cancelled, as it is when the list's end is scrolled out of view again.
    public func readOn() async {
        guard let next = nextPage, let listing, next != pageOut, next.asked == asked, answered == question,
              let genre else { return }
        pageOut = next
        let page = await model.programmes(ofGenre: genre, since: listing.since, limit: pageSize,
                                          offset: next.offset)
        if pageOut == next { pageOut = nil }
        guard let page, next == nextPage, next.asked == asked, answered == question else { return }
        // The guide can have been written since the list was asked for, by a refresh that has not reached the screen
        // yet: a programme moved down by it is not listed twice, and a list grown shorter ends.
        let held = Set(guide.hits.map(\.id))
        guide.hits += page.programs.filter { !held.contains($0.id) }.map(GuideSearchHit.init(listed:))
        self.listing?.read += page.programs.count
        self.listing?.total = page.programs.isEmpty ? listing.read : page.total
    }

    /// What has the reservations and the recordings read: the scope turned to, and the app becoming connected.
    public struct ListsWanted: Equatable, Sendable {
        var scope: Scope
        var connected: Bool
    }

    public var listsWanted: ListsWanted { ListsWanted(scope: scope, connected: model.recordersListsToRead) }

    /// The other two lists are searched where they already are, in memory, so they have to be there. Whichever
    /// screen fetched them first pays for it; this one only asks, and asks again when the app becomes connected, as
    /// their own screens do, since the lists go when another recorder answers.
    public func readTheRecordersList() async {
        switch scope {
        case .guide: break
        case .reservations: await model.loadReservations()
        case .recordings: await model.loadTitles()
        }
    }

    /// The television's, apart from the recorder's, as on their own tabs: that one asks the recorder, and is not to
    /// run again for anything that becomes of the television.
    public func readTheTelevisionsList() async {
        if scope == .reservations { await model.loadReservations(of: .tv) }
        if scope == .recordings { await model.loadTVTitles() }
    }
}
