import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The search as the reader works it (`SearchState`): what the screen says before anything is typed, the guide's
/// answer and the old one left up while the next comes, a genre picked with words and without, its list read on a page
/// at a time, and the lists searched in memory. And the channels'
/// screen (`ChannelsState`): a channel hidden, the order dragged, the reset, each saved in turn.
@MainActor
final class SearchAndChannelsTests: XCTestCase {
    /// A model with the demo's guide cached and a recorder that never answered, given up on: the guide and the
    /// queue are the phone's own. `storeBusyTimeout`, in milliseconds, is how long its writes to the cache wait
    /// for another connection's, where it is not the app's five seconds.
    private func offline(storeBusyTimeout: Int32? = nil) async throws -> (bench: Bench, model: AppModel) {
        let bench = try aBench()
        if let storeBusyTimeout { bench.storeBusyTimeoutMilliseconds = storeBusyTimeout }
        try await bench.cacheAGuide()
        let model = bench.model(recorder: SilentRecorder())
        await model.start()
        try await untilGivenUp(model)
        return (bench, model)
    }

    /// Before anything is typed the screen says what can be searched, and once the field is in use what the chosen
    /// scope searches and how; the box and the scope start from what the defaults hold for the screenshots.
    func testBeforeAnythingIsTypedTheScreenSaysWhatCanBeSearched() async throws {
        let (bench, model) = try await offline()
        let search = SearchState(model: model)
        XCTAssertEqual(SearchState.title, "検索")
        XCTAssertEqual(search.shows, .invitation)
        XCTAssertNil(search.countLine)
        search.searching = true
        XCTAssertEqual(search.shows, .scopeExplained)
        XCTAssertEqual(search.scopeExplained.title, "番組表を検索")
        XCTAssertTrue(search.scopeExplained.detail?.hasPrefix(SearchState.Scope.guide.explanation(withTelevision: false))
                      ?? false)
        search.query = "   "
        XCTAssertEqual(search.shows, .scopeExplained, "spaces alone were taken for something to look for")

        bench.defaults.set("ニュース", forKey: DefaultsKey.searchFor)
        bench.defaults.set("recordings", forKey: DefaultsKey.searchScope)
        let launched = SearchState(model: model)
        XCTAssertEqual(launched.query, "ニュース")
        XCTAssertEqual(launched.scope, .recordings)
    }

    /// The guide's answer comes after the words, and while the next words are on their way the old answer is left
    /// up; coming back to the guide from another scope with other words, it is not, since nothing would say it is
    /// the old one.
    func testTheGuidesAnswerIsLeftUpWhileTypingButNotAcrossAScope() async throws {
        let (_, model) = try await offline()
        let search = SearchState(model: model)
        search.query = "サンプル"
        XCTAssertEqual(search.shows, .waiting)
        await search.searchTheGuide()
        XCTAssertEqual(search.shows, .results)
        XCTAssertGreaterThan(search.count, 0)
        XCTAssertTrue(search.countLine?.hasPrefix("番組表 \(search.count) 件") ?? false, search.countLine ?? "none")

        search.query = "サンプル 番組"
        XCTAssertEqual(search.shows, .results, "the old answer was taken down while the next was on its way")
        search.scope = .reservations
        search.query = "まだ探していない語"
        search.scope = .guide
        XCTAssertEqual(search.shows, .waiting, "the old answer was left up across a scope")
        await search.searchTheGuide()
        XCTAssertEqual(search.shows, .nothingFound)
    }

    // MARK: - by genre

    /// Programmes from an hour ahead on, each an hour after the one before, all of `genre`: 番組１ and so on.
    private func programmes(_ count: Int, genre: Int, on service: Int, firstEvent: Int = 1) -> GuideService {
        let first = Date().addingTimeInterval(3600)
        return GuideService(serviceID: service, name: "局\(service)", programs: (0..<count).map { index in
            let start = first.addingTimeInterval(TimeInterval(index * 3600))
            return GuideProgram(serviceID: service, eventID: firstEvent + index, start: start,
                                end: start.addingTimeInterval(3600), title: "番組\(index)",
                                genres: [Genre(level1: genre, level2: 0)])
        })
    }

    /// A model with a guide of these stations and a recorder that never answered.
    private func offline(with services: [GuideService]) async throws -> (store: GuideStore, model: AppModel) {
        let bench = try aBench()
        let store = try GuideStore(path: bench.guidePath)
        try await store.replace(services, broadcasting: "td")
        let model = bench.model(recorder: SilentRecorder())
        await model.start()
        try await untilGivenUp(model)
        return (store, model)
    }

    /// A search as its screen opens it: the genres read.
    private func opened(_ model: AppModel) async -> SearchState {
        let search = SearchState(model: model)
        await search.readTheGenres()
        return search
    }

    /// The menu has every programme first and then the genres of the guide, without how many; it is the guide's
    /// scope's alone, and what the screen says before anything is asked names it only while it is there.
    func testTheGenreIsOfferedInTheGuidesScopeAlone() async throws {
        let (_, model) = try await offline(with: [programmes(2, genre: 3, on: 1024), programmes(1, genre: 1, on: 1032),
                                                  programmes(1, genre: 0xC, on: 1040)])
        let search = SearchState(model: model)
        XCTAssertFalse(search.offersGenres, "offered with nothing to pick")
        XCTAssertFalse(search.invitation.detail?.contains("ジャンル") ?? true)
        XCTAssertFalse(search.scopeExplained.detail?.contains("ジャンル") ?? true)

        await search.readTheGenres()
        XCTAssertTrue(search.offersGenres)
        XCTAssertEqual(search.genreChoices.map(\.label), ["すべて", "スポーツ", "ドラマ"], "a code with no name is offered")
        XCTAssertEqual(search.genreChoices.map(\.genre), [nil, 1, 3])
        XCTAssertEqual(search.genreSaid, "すべて")
        XCTAssertFalse(search.narrowedToAGenre)
        XCTAssertEqual(search.shows, .invitation)
        XCTAssertTrue(search.invitation.detail?.contains("ジャンルを選んで") ?? false)
        XCTAssertTrue(search.scopeExplained.detail?.contains("ジャンルだけを選ぶと") ?? false)

        search.genre = 3
        XCTAssertEqual(search.genreSaid, "ドラマ")
        XCTAssertTrue(search.narrowedToAGenre)
        search.scope = .reservations
        XCTAssertFalse(search.offersGenres)
        XCTAssertEqual(search.shows, .invitation, "the genre was taken for something to look for in the reservations")
        XCTAssertFalse(search.scopeExplained.detail?.contains("ジャンル") ?? true)
        XCTAssertNil(search.nothingFoundInTheGenre)
    }

    /// A genre alone lists all of it, counted whole and with no line about adding words; words and a genre are the
    /// words' search narrowed; and with neither the screen is as it was.
    func testWhatIsShownForEachOfWordsAndAGenre() async throws {
        let (_, model) = try await offline(with: [programmes(350, genre: 3, on: 1024), programmes(2, genre: 1, on: 1032)])
        let search = await opened(model)
        search.genre = 3
        XCTAssertEqual(search.shows, .waiting)
        XCTAssertNil(search.countLine)
        await search.searchTheGuide()
        XCTAssertEqual(search.shows, .results)
        XCTAssertEqual(search.countLine, "番組表 350 件")
        XCTAssertNil(search.moreLine)
        XCTAssertEqual(search.guide.hits.count, SearchState.pageSize)
        XCTAssertEqual(search.guide.hits.first?.program.title, "番組0")
        XCTAssertTrue(search.guide.hits.allSatisfy { $0.snippet == nil })

        search.query = "番組"
        XCTAssertEqual(search.shows, .results, "the old answer was taken down while typing")
        await search.searchTheGuide()
        XCTAssertEqual(search.countLine, "番組表 300 件以上")
        XCTAssertEqual(search.moreLine, "300 件以上あります。語を足して絞り込んでください")
        XCTAssertNil(search.nextPage, "the words' answer is read on")

        search.genre = 1
        XCTAssertEqual(search.shows, .waiting, "another genre's programmes were left up")
        await search.searchTheGuide()
        XCTAssertEqual(search.countLine, "番組表 2 件")
        XCTAssertNil(search.moreLine)

        search.query = "番組349"
        await search.searchTheGuide()
        XCTAssertEqual(search.shows, .nothingFound)
        XCTAssertEqual(search.nothingFoundInTheGenre?.detail,
                       "ジャンルが「スポーツ」の番組に、「番組349」に当てはまるものはありません。"
                           + "ジャンルを「すべて」にすると、すべての番組から探します。")
        search.genre = nil
        await search.searchTheGuide()
        XCTAssertEqual(search.countLine, "番組表 1 件")
        XCTAssertNil(search.nothingFoundInTheGenre)

        search.query = " "
        XCTAssertEqual(search.shows, .invitation)
        search.genre = 1
        await search.searchTheGuide()
        XCTAssertEqual(search.countLine, "番組表 2 件", "a space was taken for words")
        search.genre = nil
        await search.searchTheGuide()
        XCTAssertEqual(search.shows, .invitation)
        XCTAssertTrue(search.guide.hits.isEmpty)
    }

    /// The pages of a genre go one after the other until there are no more, each once however often it is asked for;
    /// and the list asked for again, as on coming back to the tab, is as long as it had been read.
    func testAGenresListIsReadOnAPageAtATime() async throws {
        let (_, model) = try await offline(with: [programmes(250, genre: 3, on: 1024)])
        let search = await opened(model)
        search.genre = 3
        await search.searchTheGuide()
        let second = try XCTUnwrap(search.nextPage)
        let once = Task { await search.readOn() }
        let twice = Task { await search.readOn() }
        await once.value
        await twice.value
        XCTAssertEqual(search.guide.hits.count, 200)
        let third = try XCTUnwrap(search.nextPage)
        XCTAssertNotEqual(third, second)
        XCTAssertNotEqual(third.key, second.key)

        await search.searchTheGuide()
        XCTAssertEqual(search.guide.hits.count, 200, "the reader was taken back up the list")
        XCTAssertNotEqual(search.nextPage, third, "the list's end, still in view, would not ask again")

        await search.readOn()
        XCTAssertEqual(search.guide.hits.map(\.program.title), (0..<250).map { "番組\($0)" })
        XCTAssertNil(search.nextPage)
        XCTAssertEqual(search.countLine, "番組表 250 件")
        await search.readOn()
        XCTAssertEqual(search.guide.hits.count, 250)
    }

    /// `-searchPage` on the command line makes a genre's pages that long, and what is no count leaves them as they
    /// are.
    func testTheCommandLineCanShortenAGenresPages() async throws {
        let bench = try aBench()
        try await GuideStore(path: bench.guidePath).replace([programmes(30, genre: 3, on: 1024)], broadcasting: "td")
        let model = bench.model(recorder: SilentRecorder())
        await model.start()
        try await untilGivenUp(model)

        // As the command line gives it: a string.
        bench.defaults.set("20", forKey: DefaultsKey.searchPage)
        let short = await opened(model)
        short.genre = 3
        await short.searchTheGuide()
        XCTAssertEqual(short.guide.hits.count, 20)
        XCTAssertEqual(short.countLine, "番組表 30 件")
        await short.readOn()
        XCTAssertEqual(short.guide.hits.count, 30)
        XCTAssertNil(short.nextPage)

        bench.defaults.set("0", forKey: DefaultsKey.searchPage)
        let whole = await opened(model)
        whole.genre = 3
        await whole.searchTheGuide()
        XCTAssertEqual(whole.guide.hits.count, 30, "no programmes to a page")
        XCTAssertNil(whole.nextPage)
    }

    /// What was asked before the genre was changed is let go when it comes: neither a list nor a page of the old
    /// genre is put under the new one's name.
    func testAnAnswerToTheGenreBeforeIsLetGo() async throws {
        let (_, model) = try await offline(with: [programmes(250, genre: 3, on: 1024), programmes(2, genre: 1, on: 1032)])
        let search = await opened(model)
        search.genre = 3
        let drama = Task { await search.searchTheGuide() }
        // The task's first turn: it has asked the cache, and its answer waits for this one to end.
        await Task.yield()
        search.genre = 1
        await drama.value
        XCTAssertEqual(search.shows, .waiting, "the old genre's list was shown")
        await search.searchTheGuide()
        XCTAssertEqual(search.countLine, "番組表 2 件")

        search.genre = 3
        await search.searchTheGuide()
        let page = Task { await search.readOn() }
        await Task.yield()
        search.genre = 1
        await page.value
        XCTAssertTrue(search.guide.hits.isEmpty, "the old genre's page was put under the new one's name")
        XCTAssertEqual(search.shows, .waiting)
        await search.searchTheGuide()
        XCTAssertEqual(search.guide.hits.count, 2)
        XCTAssertNil(search.nextPage)
    }

    /// The guide read again from the cache has the genres and the list asked for again; a genre it no longer has, or
    /// has on hidden stations alone, goes back to every one.
    func testAGenreTheGuideNoLongerHasGoesBackToEveryOne() async throws {
        let (store, model) = try await offline(with: [programmes(2, genre: 3, on: 1024), programmes(3, genre: 1, on: 1032)])
        let search = await opened(model)
        search.genre = 1
        await search.searchTheGuide()
        XCTAssertEqual(search.countLine, "番組表 3 件")

        let request = search.guideRequest, wanted = search.genresWanted
        try await store.replace([programmes(2, genre: 3, on: 1024), programmes(5, genre: 1, on: 1032)], broadcasting: "td")
        await model.reloadFromCache()
        XCTAssertNotEqual(search.guideRequest, request, "the guide changed and the search is not asked again")
        XCTAssertNotEqual(search.genresWanted, wanted)
        await search.readTheGenres()
        XCTAssertEqual(search.genre, 1)
        await search.searchTheGuide()
        XCTAssertEqual(search.countLine, "番組表 5 件")

        try await model.setChannelPreferences(broadcasting: "td", hidden: [1032])
        await search.searchTheGuide()
        XCTAssertEqual(search.shows, .nothingFound)
        XCTAssertEqual(search.nothingFoundInTheGenre?.detail, "放送中とこれからの番組に、ジャンルが「スポーツ」のものはありません。")
        await search.readTheGenres()
        XCTAssertNil(search.genre)
        XCTAssertEqual(search.genreChoices.map(\.genre), [nil, 3])
        await search.searchTheGuide()
        XCTAssertEqual(search.shows, .invitation)
    }

    /// The guide written between two pages, before the screen has heard of it: no programme is listed twice, and a
    /// list that has grown shorter ends.
    func testAGuideWrittenBetweenTwoPagesListsNothingTwice() async throws {
        let (store, model) = try await offline(with: [programmes(150, genre: 3, on: 1024)])
        let search = await opened(model)
        search.genre = 3
        await search.searchTheGuide()
        // Another station's programmes now stand between the ones already read.
        try await store.replace([programmes(150, genre: 3, on: 1024), programmes(50, genre: 3, on: 1032)],
                                broadcasting: "td")
        await search.readOn()
        XCTAssertEqual(Set(search.guide.hits.map(\.id)).count, search.guide.hits.count, "a programme is listed twice")

        search.genre = nil
        search.genre = 3
        await search.searchTheGuide()
        XCTAssertNotNil(search.nextPage)
        try await store.replace([programmes(10, genre: 3, on: 1024)], broadcasting: "td")
        await search.readOn()
        XCTAssertNil(search.nextPage)
    }

    /// The other scope and back: the genre's list as it was left, and with other words typed meanwhile not the old
    /// one, nor a claim that nothing was found before the answer has come.
    func testComingBackToTheGuidesScopeWithAGenrePicked() async throws {
        let (_, model) = try await offline(with: [programmes(3, genre: 3, on: 1024)])
        let search = await opened(model)
        search.genre = 3
        await search.searchTheGuide()
        search.scope = .recordings
        XCTAssertNil(search.countLine)
        XCTAssertNil(search.nextPage)
        search.scope = .guide
        XCTAssertEqual(search.countLine, "番組表 3 件")
        search.scope = .recordings
        search.query = "番組1"
        search.scope = .guide
        XCTAssertEqual(search.shows, .waiting)
        search.query = ""
        XCTAssertEqual(search.shows, .waiting, "nothing was said to be found before it was looked for")
        await search.searchTheGuide()
        XCTAssertEqual(search.countLine, "番組表 3 件")
    }

    /// What is set to record is searched by its title in memory, every word of the box in it.
    func testTheReservationsAreSearchedByTheirTitles() async throws {
        let (_, model) = try await offline()
        let program = try await aProgramme(model)
        expectTrue(await reserveOnTheRecorder(model, program, quality: "DR", repeating: "none"))
        let search = SearchState(model: model)
        search.scope = .reservations
        search.query = program.title
        XCTAssertEqual(search.reservations.map(\.title), model.allReservations.filter { $0.title == program.title }
                                                              .map(\.title))
        search.query = program.title + " 含まれない語"
        XCTAssertEqual(search.shows, .nothingFound)
    }

    /// A channel turned off is off in the list at once and in the guide once saved; the order dragged is the order
    /// saved; the reset shows every channel in the recorder's order again.
    func testAChannelHiddenAndTheOrderDraggedAreSavedAndTheResetUndoesBoth() async throws {
        let (_, model) = try await offline()
        let channels = ChannelsState(broadcasting: model.broadcasting, model: model)
        await channels.load()
        XCTAssertTrue(channels.loaded)
        let first = try XCTUnwrap(channels.channels.first)
        XCTAssertGreaterThan(channels.channels.count, 2)
        XCTAssertFalse(channels.customised)
        XCTAssertTrue(channels.isShown(first))

        channels.show(first, false)
        XCTAssertFalse(channels.isShown(first))
        XCTAssertTrue(channels.customised)
        await channels.load()
        XCTAssertFalse(model.channels.contains { $0.serviceID == first.serviceID }, "the guide still shows it")

        let order = channels.channels.map(\.serviceID)
        channels.move(from: IndexSet(integer: 0), to: order.count)
        let moved = Array(order.dropFirst()) + [order[0]]
        XCTAssertEqual(channels.channels.map(\.serviceID), moved)
        await channels.load()
        XCTAssertEqual(channels.channels.map(\.serviceID), moved, "the order dragged was not the order saved")

        XCTAssertEqual(channels.resetQuestion,
                       "\(Codes.broadcastingInSentence(model.broadcasting))の局をすべて表示して、レコーダーの順に戻しますか？")
        channels.reset()
        await channels.load()
        XCTAssertFalse(channels.customised, "the reset left a channel hidden or an order")
        XCTAssertEqual(channels.channels.map(\.serviceID), order)
    }

    /// A second channels screen opened while the first screen's saves wait for the cache -- here behind another
    /// connection's write -- shows what they come to, the channel turned off and the order dragged: it reads once
    /// they are done, as the screen that made them does. Read in between, it would show the list without the later
    /// save, would have nothing to read it again for, and a drag there would write that list back over the save.
    func testAScreenOpenedWhileTheSavesWaitShowsWhatWasSaved() async throws {
        // Long enough for the steps below to be made while the first save waits: the save waits only until the
        // other connection lets go, never this long.
        let (bench, model) = try await offline(storeBusyTimeout: 30_000)
        let first = ChannelsState(broadcasting: model.broadcasting, model: model)
        await first.load()
        let hiding = try XCTUnwrap(first.channels.last)

        let writer = Writer(to: bench.guidePath)
        first.show(hiding, false)
        // The drag, and then the second screen opened, each in a turn of the main actor's own, as the reader's
        // touches and a screen's appearing come. A task's first turn comes after those already waiting, so by the
        // drag the first save's write has gone to the store, and waits there behind the other connection; and the
        // second screen's read has set out by the turn the other connection lets go in.
        await Task { first.move(from: IndexSet(integer: 0), to: first.channels.count) }.value
        let moved = first.channels.map(\.serviceID)
        let second = ChannelsState(broadcasting: model.broadcasting, model: model)
        let source = second.source
        let loading = Task { await second.load() }
        await Task { writer.letGo() }.value
        _ = try await within(10, "the second screen's list was never read") { await loading.value }

        await first.load()
        let saved = try await model.channelsToArrange(broadcasting: model.broadcasting)
        XCTAssertEqual(saved.map(\.serviceID), moved, "the first screen's saves did not land")
        XCTAssertEqual(saved.first { $0.id == hiding.id }?.hidden, true, "the channel turned off was not saved so")
        XCTAssertEqual(second.source, source, "the second screen was given something to read again for")
        XCTAssertFalse(second.isShown(hiding), "the second screen shows the channel turned off as on")
        XCTAssertEqual(second.channels.map(\.serviceID), moved,
                       "the second screen shows an order the cache no longer holds")

        second.move(from: IndexSet(integer: 1), to: 0)
        await second.load()
        let after = try await model.channelsToArrange(broadcasting: model.broadcasting).map(\.serviceID)
        XCTAssertEqual(after, [moved[1], moved[0]] + moved.dropFirst(2), "the drag wrote the old order back")
    }

    /// Rows are moved as a list moves them: those taken out keep their order, and go before the row that was at the
    /// place they were dropped.
    func testRowsAreMovedAsAListMovesThem() async throws {
        let (_, model) = try await offline()
        let channels = ChannelsState(broadcasting: model.broadcasting, model: model)
        await channels.load()
        let id = channels.channels.map(\.serviceID)
        XCTAssertGreaterThan(id.count, 4)
        func firstFour() -> [Int] { Array(channels.channels.map(\.serviceID).prefix(4)) }

        channels.move(from: IndexSet(integer: 0), to: 2)
        XCTAssertEqual(firstFour(), [id[1], id[0], id[2], id[3]], "a row moved down")
        channels.move(from: IndexSet(integer: 3), to: 0)
        XCTAssertEqual(firstFour(), [id[3], id[1], id[0], id[2]], "a row moved to the top")
        channels.move(from: IndexSet([0, 2]), to: 4)
        XCTAssertEqual(firstFour(), [id[1], id[2], id[3], id[0]], "two rows moved together")
        await channels.load()
        XCTAssertEqual(firstFour(), [id[1], id[2], id[3], id[0]], "the moves were not saved in turn")
    }

    /// The words of the stations screen as it has always said them, byte for byte: its title, the button at the foot
    /// and the one of the question it asks, which name the recorder in a home whose guide the recorder gives (where
    /// the television gives it, `GuideSourceTests`), and the title of the alert that says a change was not saved.
    /// The button that closes that alert is the sheets' (`SheetWords.okLabel`).
    func testTheStationsScreenSaysWhatItSaid() async throws {
        let (_, model) = try await offline()
        let channels = ChannelsState(broadcasting: model.broadcasting, model: model)
        XCTAssertEqual(ChannelsState.title, "チャンネルの表示と並び順")
        XCTAssertEqual(channels.resetLabel, "レコーダーの順に戻して、すべて表示")
        XCTAssertEqual(channels.confirmResetLabel, "レコーダーの順に戻す")
        XCTAssertEqual(channels.empty.detail, "局の一覧は、番組表と一緒にレコーダーから取得します")
        XCTAssertEqual(ChannelsState.failureTitle, "保存できませんでした")
        XCTAssertEqual(SheetWords.okLabel, "OK")

        // The report of a save that failed, in the same words, until it is closed.
        XCTAssertNil(channels.asked)
        channels.failure = "書けませんでした"
        let report = try XCTUnwrap(channels.asked)
        XCTAssertEqual(report.subject, "書けませんでした")
        XCTAssertEqual(report.key, "failed-書けませんでした")
        XCTAssertEqual(report.title, ChannelsState.failureTitle)
        XCTAssertEqual(report.message, "書けませんでした。")
        XCTAssertNil(report.action)
        XCTAssertEqual(report.closing, "OK")
        channels.failureClosed()
        XCTAssertNil(channels.asked)
    }
}
