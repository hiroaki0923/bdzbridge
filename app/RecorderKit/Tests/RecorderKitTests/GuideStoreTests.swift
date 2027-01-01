import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The cache is loaded from the sample guide file, so these also show what the decoder and the store look like
/// end to end.
final class GuideStoreTests: XCTestCase {
    private func sampleServices() throws -> [GuideService] {
        let expected = try Vectors.load("epg-sample.json")
        let data = try Data(contentsOf: Vectors.directory.appendingPathComponent(expected.string("file")))
        return try Epg.decode(data)
    }

    private func loadedStore() async throws -> GuideStore {
        let store = try GuideStore(path: ":memory:")
        let stored = try await store.replace(try sampleServices(), broadcasting: "td",
                                             at: jst("2026-09-14T03:00:00+09:00"))
        XCTAssertEqual(stored, 5, "four programmes on the main channel and one reference on the sub-channel")
        return store
    }

    private func jst(_ text: String) -> Date {
        RecorderTime.parse(text)!
    }

    func testChannelsAndProgrammesComeBackAsStored() async throws {
        let store = try await loadedStore()

        let channels = try await store.channels(broadcasting: "td")
        XCTAssertEqual(channels.map(\.serviceID), [1024, 1025])
        XCTAssertEqual(channels.first?.name, "ＮＨＫ総合１・東京")
        XCTAssertEqual(channels.first?.sort, 0)
        XCTAssertNil(channels.first?.logo, "no logo file has been decoded yet")

        let programs = try await store.programs(broadcasting: "td", serviceID: 1024)
        XCTAssertEqual(programs.map(\.eventID), [14792, 14793, 14794, 14800], "in broadcast order")
        let news = try XCTUnwrap(programs.first)
        XCTAssertEqual(news.title, "サンプルニュース　あさの放送[字]")
        XCTAssertEqual(news.summary, "朝のニュース")
        XCTAssertEqual(news.extended, "詳細テキスト")
        XCTAssertEqual(news.serviceName, "ＮＨＫ総合１・東京")
        XCTAssertEqual(news.genres, [Genre(level1: 0, level2: 0), Genre(level1: 0, level2: 1)])
        XCTAssertEqual(news.genre?.label, "ニュース／報道")
        XCTAssertEqual(news.copyControl, 2)
        XCTAssertEqual(news.durationSec, 3600)
        XCTAssertFalse(news.isReference)
    }

    func testAReferenceTakesItsTextFromTheProgrammeItPointsAt() async throws {
        let store = try await loadedStore()

        let onSubChannel = try await store.programs(broadcasting: "td", serviceID: 1025, includeReferences: true)
        let reference = try XCTUnwrap(onSubChannel.first)
        XCTAssertTrue(reference.isReference)
        XCTAssertEqual(reference.referenceServiceID, 1024)
        XCTAssertEqual(reference.referenceEventID, 14792)
        XCTAssertEqual(reference.title, "サンプルニュース　あさの放送[字]", "resolved from the parent service")
        XCTAssertEqual(reference.summary, "朝のニュース")
        XCTAssertEqual(reference.serviceName, "ＮＨＫ総合２・東京")

        let withoutReferences = try await store.programs(broadcasting: "td", serviceID: 1025)
        XCTAssertTrue(withoutReferences.isEmpty, "references are left out unless asked for")
    }

    func testSearchIgnoresWidthAndCase() async throws {
        let store = try await loadedStore()

        for query in ["sample", "SAMPLE", "ＳＡＭＰＬＥ", "日曜劇場"] {
            let found = try await store.search(query, broadcasting: "td")
            XCTAssertEqual(found.hits.map(\.program.eventID), [14794], "searching for \(query)")
        }
        let description = try await store.search("朝のニュース", broadcasting: "td")
        XCTAssertEqual(description.hits.map(\.program.eventID), [14792], "the short description is searched too")
        let details = try await store.search("詳細テキスト", broadcasting: "td")
        XCTAssertEqual(details.hits.map(\.program.eventID), [14792], "and so are the details")
        let nothing = try await store.search("そんな番組はない", broadcasting: "td")
        XCTAssertTrue(nothing.hits.isEmpty)
        XCTAssertFalse(nothing.more)
        let blank = try await store.search(" 　", broadcasting: "td")
        XCTAssertTrue(blank.hits.isEmpty, "spaces alone are not a search for everything")
    }

    func testSearchReachesReferencesThroughTheirParent() async throws {
        let store = try await loadedStore()
        let found = try await store.search("あさの放送", broadcasting: "td", includeReferences: true)
        XCTAssertEqual(found.hits.map(\.program.serviceID), [1024, 1025])
    }

    // MARK: - searching by the cast, and the order results come in

    /// Four programmes with the same name in them: in the title of two, in the description of one, and only
    /// among the cast in the details of the earliest of them all.
    private func castStore() async throws -> GuideStore {
        let store = try GuideStore(path: ":memory:")
        func program(_ id: Int, at hour: Int, _ title: String, summary: String = "",
                     extended: String = "") -> GuideProgram {
            let start = jst("2026-09-14T00:00:00+09:00").addingTimeInterval(TimeInterval(hour * 3600))
            return GuideProgram(serviceID: 1024, eventID: id, start: start, end: start.addingTimeInterval(3600),
                                title: title, summary: summary, extended: extended)
        }
        let programs = [
            program(1, at: 8, "朝の連続ドラマ「みなと」", summary: "港町の一家の物語。",
                    extended: "番組内容\n港町に暮らす一家の三代を描く。\n出演者\nサンプル太郎、みほん花子"),
            program(2, at: 9, "サンプル太郎アワー"),
            program(3, at: 10, "旅の時間", summary: "サンプル太郎が海辺の町を歩く。"),
            program(4, at: 11, "特集　サンプル太郎の部屋", extended: "ゲスト　みほん花子"),
            program(5, at: 12, "夜のニュース", extended: "出演：ＳＡＭＰＬＥ次郎"),
        ]
        try await store.replace([GuideService(serviceID: 1024, name: "サンプルテレビ", programs: programs)],
                                broadcasting: "td")
        return store
    }

    func testTitlesComeFirstThenDescriptionsThenDetailsAndTimeWithinEach() async throws {
        let store = try await castStore()
        let found = try await store.search("サンプル太郎")
        XCTAssertEqual(found.hits.map(\.program.eventID), [2, 4, 3, 1],
                       "the two titles by time, then the description, then the cast list, although it starts first")
        XCTAssertEqual(found.hits.map(\.match), [.title, .title, .summary, .extended])
        XCTAssertEqual(found.hits.map(\.snippet), [nil, nil, nil,
                                                   Search.Snippet(before: "…出演者 ", match: "サンプル太郎",
                                                                  after: "、みほん花子")],
                       "only a programme found in its details says where; the heading on the line before is kept")
    }

    func testEveryWordHasToBeThereAndTheOneFoundFurthestDownRanks() async throws {
        let store = try await castStore()

        let both = try await store.search("ドラマ　みほん花子")
        XCTAssertEqual(both.hits.map(\.program.eventID), [1], "the title has one word and the cast the other")
        XCTAssertEqual(both.hits.first?.match, .extended)
        XCTAssertEqual(both.hits.first?.snippet?.match, "みほん花子",
                       "the snippet is about the word that is only in the details")

        let two = try await store.search("サンプル太郎 部屋")
        XCTAssertEqual(two.hits.map(\.program.eventID), [4])
        XCTAssertEqual(two.hits.first?.match, .title)

        let none = try await store.search("ドラマ 旅")
        XCTAssertTrue(none.hits.isEmpty, "each word in a different programme is not a match")
    }

    func testADetailsMatchShowsTheTextAsBroadcast() async throws {
        let store = try await castStore()
        let found = try await store.search("sample次郎")
        XCTAssertEqual(found.hits.map(\.program.eventID), [5])
        XCTAssertEqual(found.hits.first?.snippet,
                       Search.Snippet(before: "出演：", match: "ＳＡＭＰＬＥ次郎", after: ""),
                       "found in half width, shown in the full width that was sent, with its label")
    }

    func testAWordDoesNotRunFromOneFieldIntoTheNext() async throws {
        let store = try await castStore()
        let found = try await store.search("みなと」港町")
        XCTAssertTrue(found.hits.isEmpty, "the end of a title and the start of its description are not one word")
    }

    /// LIKE's wildcards in a query are the characters themselves.
    func testPercentAndUnderscoreAreSearchedForAsTyped() async throws {
        let store = try GuideStore(path: ":memory:")
        let start = jst("2026-09-14T08:00:00+09:00")
        let titles = ["100%の力", "1000回目の朝", "a_b", "axb", "c\\d", "cd"]
        let programs = titles.enumerated().map { index, title in
            GuideProgram(serviceID: 1024, eventID: index + 1, start: start.addingTimeInterval(TimeInterval(index * 60)),
                         end: start.addingTimeInterval(TimeInterval(index * 60 + 60)), title: title)
        }
        try await store.replace([GuideService(serviceID: 1024, name: "サンプルテレビ", programs: programs)],
                                broadcasting: "td")

        for (query, expected) in [("100%", ["100%の力"]), ("100", ["100%の力", "1000回目の朝"]), ("a_b", ["a_b"]),
                                  ("c\\d", ["c\\d"]), ("%", ["100%の力"]), ("_", ["a_b"])] {
            expectEqual(try await store.search(query).hits.map(\.program.title), expected, "searching for \(query)")
        }
    }

    func testOneMoreThanTheLimitIsAskedForToTellThereAreMore() async throws {
        let store = try await castStore()
        let cut = try await store.search("サンプル太郎", limit: 3)
        XCTAssertEqual(cut.hits.map(\.program.eventID), [2, 4, 3], "the best of them are the ones kept")
        XCTAssertTrue(cut.more)
        let whole = try await store.search("サンプル太郎", limit: 4)
        XCTAssertEqual(whole.hits.count, 4)
        XCTAssertFalse(whole.more, "exactly the limit is not more than it")
    }

    // MARK: - by genre

    private static let genresFrom = "2026-09-14T00:00:00+09:00"

    /// Programmes of one to three genres on two terrestrial stations and a BS one, an hour each, and a reference to
    /// the first.
    private func genreStore() async throws -> GuideStore {
        let store = try GuideStore(path: ":memory:")
        func program(_ service: Int, _ id: Int, at hour: Int, _ title: String, _ genres: [(Int, Int)],
                     summary: String = "", refersTo parent: (service: Int, event: Int)? = nil) -> GuideProgram {
            let start = jst(Self.genresFrom).addingTimeInterval(TimeInterval(hour * 3600))
            return GuideProgram(serviceID: service, eventID: id, start: start, end: start.addingTimeInterval(3600),
                                title: title, summary: summary,
                                genres: genres.map { Genre(level1: $0.0, level2: $0.1) },
                                referenceServiceID: parent?.service, referenceEventID: parent?.event)
        }
        try await store.replace([
            GuideService(serviceID: 1024, name: "サンプルテレビ", programs: [
                program(1024, 1, at: 8, "野球中継", [(1, 1)]),
                program(1024, 2, at: 9, "釣りの時間", [(10, 0)], summary: "野球選手が釣りに行く。"),
                program(1024, 3, at: 10, "福祉の窓", [(11, 1)]),
                program(1024, 4, at: 11, "野球選手の休日", [(5, 1), (1, 1), (8, 6)]),
            ]),
            GuideService(serviceID: 1025, name: "サンプルテレビ２", programs: [
                program(1025, 1, at: 8, "", [], refersTo: (1024, 1)),
            ]),
            GuideService(serviceID: 1032, name: "みほんテレビ", programs: [
                program(1032, 1, at: 8, "相撲", [(1, 5)], summary: "野球はありません。"),
                program(1032, 2, at: 12, "舞台中継", [(9, 1)]),
            ]),
        ], broadcasting: "td")
        try await store.replace([
            GuideService(serviceID: 101, name: "サンプルＢＳ", programs: [program(101, 1, at: 8, "ゴルフ", [(1, 3)])]),
        ], broadcasting: "bs")
        return store
    }

    /// Any of a programme's genres finds it, by its level 1 alone and whole: 1 is neither 10 nor 11, nor the level 2
    /// of another. In the order they are broadcast, then by the type, then by the station.
    func testAGenreFindsEveryProgrammeThatHasItAmongItsOwn() async throws {
        let store = try await genreStore()
        func titles(_ genre: Int) async throws -> [String] {
            try await store.programs(genre: genre).map(\.title)
        }
        expectEqual(try await titles(1), ["ゴルフ", "野球中継", "相撲", "野球選手の休日"])
        expectEqual(try await titles(8), ["野球選手の休日"], "its third genre does not find it")
        expectEqual(try await titles(10), ["釣りの時間"])
        expectEqual(try await titles(11), ["福祉の窓"])
        expectEqual(try await titles(0), [], "found by the 0 at the end of 10, or by a level 2")
        expectEqual(try await store.programs(genre: 1, includeReferences: true).map(\.serviceID),
                    [101, 1024, 1025, 1032, 1024], "a reference has its parent's genres")
    }

    /// The pages of a genre, one after the other, are the whole of its listing, and the count is how many that is;
    /// what has ended, what a hidden station has and the references are in neither.
    func testThePagesOfAGenreAreItsListingAndTheCountAgrees() async throws {
        let store = try await genreStore()
        let from = jst(Self.genresFrom)
        let whole = try await store.programs(genre: 1, since: from)
        XCTAssertEqual(whole.count, 4)
        var read: [GuideProgramRow] = []
        for offset in stride(from: 0, to: 6, by: 2) {
            let page = try await store.page(ofGenre: 1, since: from, limit: 2, offset: offset)
            XCTAssertEqual(page.total, 4)
            read += page.programs
        }
        XCTAssertEqual(read, whole)

        let afterEight = try await store.page(ofGenre: 1, since: from.addingTimeInterval(9 * 3600), limit: 10)
        XCTAssertEqual(afterEight.programs.map(\.title), ["野球選手の休日"], "one that has ended is still listed")
        XCTAssertEqual(afterEight.total, 1)
        let stillOn = try await store.page(ofGenre: 1, since: from.addingTimeInterval(9 * 3600 - 1), limit: 10)
        XCTAssertEqual(stillOn.total, 4, "one still on the air is not listed")

        try await store.setChannelPreferences(broadcasting: "td", hidden: [1032])
        let shown = try await store.page(ofGenre: 1, since: from, limit: 10)
        XCTAssertEqual(shown.programs.map(\.title), ["ゴルフ", "野球中継", "野球選手の休日"])
        XCTAssertEqual(shown.total, 3)
    }

    /// Words with a genre are the words' search with the others left out: the same order, and the limit and `more`
    /// by what is left.
    func testWordsAndAGenreKeepTheRanking() async throws {
        let store = try await genreStore()
        expectEqual(try await store.search("野球").hits.map(\.program.title),
                    ["野球中継", "野球選手の休日", "相撲", "釣りの時間"])
        let sports = try await store.search("野球", genre: 1)
        XCTAssertEqual(sports.hits.map(\.program.title), ["野球中継", "野球選手の休日", "相撲"],
                       "the titles are no longer before the description")
        XCTAssertFalse(sports.more)
        let cut = try await store.search("野球", genre: 1, limit: 2)
        XCTAssertEqual(cut.hits.map(\.program.title), ["野球中継", "野球選手の休日"])
        XCTAssertTrue(cut.more)
        expectTrue(try await store.search("野球", genre: 9).hits.isEmpty)
    }

    /// The genres offered are the ones a listing has something of: every genre of every programme that has not
    /// ended, on the stations shown.
    func testTheGenresOfferedAreThoseOfWhatIsStillToCome() async throws {
        let store = try await genreStore()
        let from = jst(Self.genresFrom)
        expectEqual(try await store.genres(since: from), [1, 5, 8, 9, 10, 11])
        expectEqual(try await store.genres(since: from.addingTimeInterval(11 * 3600)), [1, 5, 8, 9])
        try await store.setChannelPreferences(broadcasting: "td", hidden: [1032])
        expectEqual(try await store.genres(since: from), [1, 5, 8, 10, 11], "a hidden station's genre is offered")
        expectEqual(try await store.genres(since: from.addingTimeInterval(24 * 3600)), [])
    }

    /// The extension area is no genre to pick. A CS programme has it before the genre it has, or alone: it is not
    /// among the genres offered, and the programme that has a genre is found by that one.
    func testTheExtensionAreaIsNotOfferedAsAGenre() async throws {
        let store = try GuideStore(path: ":memory:")
        let start = jst(Self.genresFrom)
        func program(_ id: Int, _ title: String, _ genres: [(Int, Int)]) -> GuideProgram {
            GuideProgram(serviceID: 301, eventID: id, start: start, end: start.addingTimeInterval(3600), title: title,
                         summary: "", genres: genres.map { Genre(level1: $0.0, level2: $0.1) },
                         referenceServiceID: nil, referenceEventID: nil)
        }
        try await store.replace([
            GuideService(serviceID: 301, name: "サンプルＣＳ", programs: [
                program(1, "サンプル洋画劇場", [(Codes.genreExtension, 1), (6, 0)]),
                program(2, "サンプル案内", [(Codes.genreExtension, 1)]),
            ]),
        ], broadcasting: "cs")
        expectEqual(try await store.genres(since: start), [6])
        expectEqual(try await store.programs(genre: 6).map(\.title), ["サンプル洋画劇場"])
    }

    // MARK: - a cache from before the details were searched

    /// What an older build left: the guide in place, its search text made of the title and the description
    /// joined by a space, and no mark saying otherwise.
    private func oldCache(at path: String) async throws {
        do {
            let store = try GuideStore(path: path)
            try await store.replace(try sampleServices(), broadcasting: "td")
            try await store.setChannelPreferences(broadcasting: "td", hidden: [1025])
        }
        let db = try Sqlite(path: path)
        try db.run("""
        UPDATE programs SET search_text = lower(COALESCE(title,'') || ' ' || COALESCE(description,''))
        WHERE ref_event_id IS NULL
        """)
        try db.run("DELETE FROM meta WHERE key='search_text_version'")
    }

    func testAnOldCacheIsBroughtUpToDateWhereItIsOnce() async throws {
        let path = temporaryPath()
        try await oldCache(at: path)

        let store = try GuideStore(path: path)
        let before = try await store.counts()
        XCTAssertEqual(before["td"]?.programs, 4, "opening it keeps the guide: the schema version is not bumped")
        let rewritten = try await store.updateSearchText()
        XCTAssertEqual(rewritten, 4, "every programme but the reference, which is searched through its parent")

        let found = try await store.search("詳細テキスト", broadcasting: "td", includeReferences: true,
                                           includeHidden: true)
        XCTAssertEqual(found.hits.map(\.program.serviceID), [1024, 1025],
                       "the details are searched, the simulcast on the sub-channel with them")
        XCTAssertEqual(found.hits.first?.match, .extended)
        let title = try await store.search("あさの放送", broadcasting: "td")
        XCTAssertEqual(title.hits.first?.match, .title, "and the fields are told apart")

        expectEqual(try await store.counts()["td"], before["td"], "nothing was thrown away or fetched")
        let channels = try await store.channels(broadcasting: "td")
        XCTAssertEqual(channels.map(\.serviceID), [1024], "what the reader set is untouched")

        expectEqual(try await store.updateSearchText(), 0)
        let reopened = try GuideStore(path: path)
        expectEqual(try await reopened.updateSearchText(), 0, "the mark is kept in the database, so it is done once")
    }

    func testASearchBringsAnOldCacheUpToDateItself() async throws {
        let path = temporaryPath()
        try await oldCache(at: path)

        let store = try GuideStore(path: path)
        expectEqual(try await store.search("詳細テキスト", broadcasting: "td").hits.map(\.program.eventID), [14792],
                    "a search made before the app got round to it waits for it rather than missing the details")
        expectEqual(try await store.updateSearchText(), 0, "and it is not done twice")
    }

    func testANewCacheHasNothingToBringUpToDate() async throws {
        let store = try GuideStore(path: ":memory:")
        expectEqual(try await store.updateSearchText(), 0)
        try await store.replace(try sampleServices(), broadcasting: "td")
        expectEqual(try await store.updateSearchText(), 0, "what replace writes is already current")
    }

    func testHidingAChannelRemovesItAndItsProgrammes() async throws {
        let store = try await loadedStore()
        try await store.setChannelPreferences(broadcasting: "td", hidden: [1025])

        expectEqual(try await store.channels(broadcasting: "td").map(\.serviceID), [1024])
        let all = try await store.channels(broadcasting: "td", includeHidden: true)
        XCTAssertEqual(all.map(\.serviceID), [1024, 1025])
        XCTAssertEqual(all.last?.hidden, true)

        let programs = try await store.programs(broadcasting: "td", includeReferences: true)
        XCTAssertTrue(programs.allSatisfy { $0.serviceID == 1024 })
        let including = try await store.programs(broadcasting: "td", includeReferences: true, includeHidden: true)
        XCTAssertEqual(including.count, 5)

        try await store.setChannelPreferences(broadcasting: "td", hidden: [])
        expectEqual(try await store.channels(broadcasting: "td").count, 2, "an empty list shows everything again")
    }

    func testChannelOrderFollowsWhatTheUserSet() async throws {
        let store = try await loadedStore()

        try await store.setChannelPreferences(broadcasting: "td", order: [1025, 1024])
        expectEqual(try await store.channels(broadcasting: "td").map(\.serviceID), [1025, 1024])

        try await store.setChannelPreferences(broadcasting: "td", order: [])
        let restored = try await store.channels(broadcasting: "td")
        XCTAssertEqual(restored.map(\.serviceID), [1024, 1025], "back to the recorder's order")
    }

    func testABroadcastDayRunsFromFourToFour() async throws {
        let store = try await loadedStore()

        let range = store.dayRange(containing: jst("2026-09-14T12:00:00+09:00"))
        XCTAssertEqual(RecorderTime.format(range.start), "2026-09-14T04:00:00+09:00")
        XCTAssertEqual(RecorderTime.format(range.end), "2026-09-15T04:00:00+09:00")

        let day = try await store.day(jst("2026-09-14T12:00:00+09:00"), broadcasting: "td", serviceID: 1024)
        XCTAssertEqual(day.map(\.eventID), [14792, 14793, 14794], "the programme on the 15th belongs to that day")

        let next = try await store.day(jst("2026-09-15T22:00:00+09:00"), broadcasting: "td", serviceID: 1024)
        XCTAssertEqual(next.map(\.eventID), [14800])
    }

    /// The first day is the one on air, and until four in the morning that is yesterday's: a late-night
    /// programme at half past midnight is on the previous day's guide, and has to be on a day in the strip.
    func testTheDaysStartWithTheBroadcastDayOnAir() {
        let cases = [
            ("2026-09-23T00:30:00+09:00", "2026-09-22"),
            ("2026-09-23T03:59:00+09:00", "2026-09-22"),
            ("2026-09-23T04:00:00+09:00", "2026-09-23"),
            ("2026-09-23T12:00:00+09:00", "2026-09-23"),
        ]
        for (now, first) in cases {
            let moment = jst(now)
            let days = GuideStore.broadcastDays(from: moment)
            XCTAssertEqual(days.count, 8, now)
            XCTAssertEqual(days.map(RecorderTime.format).first, "\(first)T00:00:00+09:00", now)
            XCTAssertEqual(days.first, GuideStore.broadcastDay(containing: moment), now)
            // and the day it names is the one that has this moment in it, which is what the guide shows
            let range = GuideStore.dayRange(containing: days[0])
            XCTAssertTrue(range.start <= moment && moment < range.end, now)
            XCTAssertEqual(days.last.map { GuideStore.dayRange(containing: $0).end },
                           range.start.addingTimeInterval(8 * 86400), "eight days on end, \(now)")
        }
    }

    func testNowOnAirTakesTheChannelOrderAndKeepsReferences() async throws {
        let store = try await loadedStore()
        let onAir = try await store.nowOnAir(broadcasting: "td", at: jst("2026-09-14T05:30:00+09:00"))
        XCTAssertEqual(onAir.map(\.serviceID), [1024, 1025], "a sub-channel simulcast is on air as well")
        XCTAssertTrue(onAir.allSatisfy { $0.title == "サンプルニュース　あさの放送[字]" })

        expectTrue(try await store.nowOnAir(broadcasting: "td", at: jst("2026-09-14T10:00:00+09:00")).isEmpty)
    }

    func testCountsReportWhatIsCachedAndWhen() async throws {
        let store = try await loadedStore()
        let counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.channels, 2)
        XCTAssertEqual(counts["td"]?.programs, 4, "references are not counted as programmes")
        XCTAssertEqual(counts["td"]?.refreshed, "2026-09-14T03:00:00+09:00")
        XCTAssertEqual(counts["td"]?.checked, "2026-09-14T03:00:00+09:00", "a type fetched is a type answered")
        XCTAssertEqual(counts["bs"]?.channels, 0)
        XCTAssertNil(counts["bs"]?.refreshed)
        XCTAssertNil(counts["bs"]?.lastAnswered, "never asked for")
    }

    /// A type the recorder has no file for is marked as answered, so that it is not asked for again until
    /// the next rebuild, and what the cache holds for it is left alone.
    func testATypeWithNoGuideIsMarkedAnsweredAndKeepsItsCache() async throws {
        let store = try await loadedStore()
        let later = jst("2026-09-15T03:00:00+09:00")
        try await store.noteNoGuide(broadcasting: "td", at: later)
        try await store.noteNoGuide(broadcasting: "bs4k", at: later)

        let counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.programs, 4, "nothing is thrown away")
        XCTAssertEqual(counts["td"]?.refreshed, "2026-09-14T03:00:00+09:00", "and the guide is as old as it was")
        XCTAssertEqual(counts["td"]?.lastAnswered, later)
        XCTAssertEqual(counts["bs4k"]?.programs, 0)
        XCTAssertNil(counts["bs4k"]?.refreshed)
        XCTAssertEqual(counts["bs4k"]?.lastAnswered, later)
    }

    // MARK: - which device gave a type's rows

    /// The cache says of each type which device its rows came from, as the write that put them in said: the
    /// recorder unless told otherwise, and the one that wrote last. A type nothing was written of is the
    /// recorder's.
    func testTheCacheKeepsWhichDeviceGaveEachTypesRows() async throws {
        let store = try GuideStore(path: ":memory:")
        let services = try sampleServices()
        try await store.replace(services, broadcasting: "td")
        try await store.replace(services, broadcasting: "bs", givenBy: .tv)

        var counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.givenBy, .recorder)
        XCTAssertEqual(counts["bs"]?.givenBy, .tv)
        XCTAssertEqual(counts["cs"]?.givenBy, .recorder, "a type with nothing written")

        try await store.replace(services, broadcasting: "td", givenBy: .tv)
        try await store.replace(services, broadcasting: "bs", givenBy: .recorder)
        counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.givenBy, .tv)
        XCTAssertEqual(counts["bs"]?.givenBy, .recorder)
    }

    /// A cache written before the device was kept has only a recorder's guide in it, and reads so: an absent
    /// device is the recorder, as an absent target on a waiting reservation is.
    func testACacheFromBeforeTheDeviceWasKeptReadsAsTheRecorders() async throws {
        let path = temporaryPath()
        do {
            let store = try GuideStore(path: path)
            try await store.replace(try sampleServices(), broadcasting: "td", givenBy: .tv)
        }
        let db = try Sqlite(path: path)
        try db.run("DELETE FROM meta WHERE key LIKE 'guide_from:%'")

        let store = try GuideStore(path: path)
        let counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.programs, 4, "set up wrong: the rows went")
        XCTAssertEqual(counts["td"]?.givenBy, .recorder)
    }

    /// The device is written in the write that puts the rows in, and with nothing else: a write the cache
    /// refuses, being another recorder's, leaves the device it had; and noting that a type has no guide, or
    /// replacing its logos, says nothing of whose its rows are.
    func testTheDeviceIsWrittenWithTheRowsAndByNothingElse() async throws {
        let store = try GuideStore(path: ":memory:")
        try await store.claim(for: recorder(1))
        let services = try sampleServices()
        try await store.replace(services, broadcasting: "td", from: recorder(1), givenBy: .tv)

        do {
            try await store.replace(services, broadcasting: "td", from: recorder(2), givenBy: .recorder)
            XCTFail("another recorder's programmes were taken")
        } catch {
            XCTAssertTrue(error is CacheIsAnothers, "\(error)")
        }
        try await store.replaceLogos([(serviceID: 1024, channelNo: 1, png: Data([1, 2, 3]))], broadcasting: "td")
        let counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.givenBy, .tv)
    }

    /// Another recorder taking the cache over takes away what the recorder gave of the guide, and no more. A
    /// type the cache holds as the television's is not what the last recorder left: it keeps its channels, its
    /// programmes, its logos and every mark, and is still the television's. A type the recorder gave goes with
    /// its marks, and so does one written before the device was kept, which reads as the recorder's.
    func testAnotherRecorderTakingTheCacheOverLeavesWhatTheTelevisionGave() async throws {
        let path = temporaryPath()
        let store = try GuideStore(path: path)
        try await store.claim(for: recorder(1))
        let fetched = jst("2026-09-14T03:00:00+09:00"), copied = jst("2026-09-14T02:00:00+09:00")
        let logo = [(serviceID: 1024, channelNo: 1, png: Data([1, 2, 3]))]
        for (type, device) in [("td", DeviceSlot.tv), ("bs", .recorder), ("cs", .recorder)] {
            try await store.replace(try sampleServices(), broadcasting: type, givenBy: device, at: fetched)
            try await store.replaceLogos(logo, broadcasting: type)
            try await store.noteHelperChanged(broadcasting: type, at: copied)
        }
        try Sqlite(path: path).run("DELETE FROM meta WHERE key = 'guide_from:cs'")

        let who = try await store.claim(for: recorder(2))

        XCTAssertEqual(who, .another, "set up wrong: the cache was not made over")
        let counts = try await store.counts()
        XCTAssertEqual(counts["td"], GuideCounts(channels: 2, programs: 4, refreshed: RecorderTime.format(fetched),
                                                 checked: RecorderTime.format(fetched), givenBy: .tv),
                       "the television's type did not stay as it was")
        expectEqual(try await store.channels(broadcasting: "td", includeHidden: true).map(\.logo),
                    [Data([1, 2, 3]), nil], "the television's logo went")
        expectEqual(try await store.helperChanged(broadcasting: "td"), copied)
        for type in ["bs", "cs"] {
            XCTAssertEqual(counts[type], GuideCounts(channels: 0, programs: 0, refreshed: nil, checked: nil),
                           "\(type): what the recorder gave stayed for another recorder")
            expectEqual(try await store.channels(broadcasting: type, includeHidden: true), [], type)
            expectNil(try await store.helperChanged(broadcasting: type), type)
        }
    }

    /// Every mark goes with the rows, the device among them: a cache whose guide a schema change threw away holds
    /// no rows, says of no type that the television gave it, and has every type as one never fetched.
    func testEveryMarkGoesWithTheRowsASchemaChangeThrowsAway() async throws {
        let path = temporaryPath()
        do {
            let store = try GuideStore(path: path, schemaVersion: "1")
            for (type, device) in [("td", DeviceSlot.tv), ("bs", .recorder)] {
                try await store.replace(try sampleServices(), broadcasting: type, givenBy: device)
                try await store.noteHelperChanged(broadcasting: type, at: jst("2026-09-14T02:00:00+09:00"))
            }
        }
        let rebuilt = try GuideStore(path: path, schemaVersion: "2")
        let counts = try await rebuilt.counts()
        for type in ["td", "bs"] {
            XCTAssertEqual(counts[type], GuideCounts(channels: 0, programs: 0, refreshed: nil, checked: nil), type)
            expectNil(try await rebuilt.helperChanged(broadcasting: type), type)
        }
    }

    /// Forgetting when a type was fetched leaves its rows, and so which device gave them; its other marks go, and
    /// no other type's.
    func testForgettingATypesMarksLeavesItsRowsAndTheDeviceThatGaveThem() async throws {
        let store = try GuideStore(path: ":memory:")
        let fetched = jst("2026-09-14T03:00:00+09:00"), copied = jst("2026-09-14T02:00:00+09:00")
        for type in ["td", "bs"] {
            try await store.replace(try sampleServices(), broadcasting: type, givenBy: .tv, at: fetched)
            try await store.noteHelperChanged(broadcasting: type, at: copied)
        }

        try await store.forgetGuideMarks(broadcasting: "td")

        let counts = try await store.counts()
        XCTAssertEqual(counts["td"], GuideCounts(channels: 2, programs: 4, refreshed: nil, checked: nil, givenBy: .tv))
        expectNil(try await store.helperChanged(broadcasting: "td"))
        XCTAssertEqual(counts["bs"], GuideCounts(channels: 2, programs: 4, refreshed: RecorderTime.format(fetched),
                                                 checked: RecorderTime.format(fetched), givenBy: .tv))
        expectEqual(try await store.helperChanged(broadcasting: "bs"), copied)
    }

    /// The keys a type's marks are kept under are in every cache there is: under another, a cache would read as
    /// one never fetched, and the television's rows as the recorder's.
    func testTheMarksAreKeptUnderTheKeysEveryCacheHasThemUnder() async throws {
        let path = temporaryPath()
        let store = try GuideStore(path: path)
        try await store.replace(try sampleServices(), broadcasting: "td", givenBy: .tv)
        try await store.noteHelperChanged(broadcasting: "td", at: jst("2026-09-14T02:00:00+09:00"))
        let keys = try Sqlite(path: path).query("SELECT key FROM meta WHERE key LIKE '%:td' ORDER BY key") {
            $0.string("key")
        }
        XCTAssertEqual(keys, ["epg_checked:td", "epg_refreshed:td", "guide_from:td", "helper_changed:td"])
    }

    // MARK: - a type the device that gives the guide does not have

    /// The television's rows of a type, with a logo, the mark of the helper's copy and a channel hidden.
    private func storeWithTheTelevisionsRows(of broadcasting: String = "td") async throws -> GuideStore {
        let store = try GuideStore(path: ":memory:")
        try await store.replace(try sampleServices(), broadcasting: broadcasting, givenBy: .tv,
                                at: jst("2026-09-14T03:00:00+09:00"))
        try await store.replaceLogos([(serviceID: 1024, channelNo: 1, png: Data([1, 2, 3]))],
                                     broadcasting: broadcasting)
        try await store.noteHelperChanged(broadcasting: broadcasting, at: jst("2026-09-14T02:00:00+09:00"))
        try await store.setChannelPreferences(broadcasting: broadcasting, hidden: [1025])
        return store
    }

    /// A type the recorder answers with no guide for, which the cache holds as the television's, is emptied in
    /// the write that notes the answer, the recorder having given another type: its channels, programmes and
    /// logos go, with the marks of the television's fetch, and it stands as a type the recorder was asked for
    /// and had none of. Which channels the reader hid stays.
    func testATypeTheRecorderHasNoGuideOfIsEmptiedOfWhatTheTelevisionGave() async throws {
        let store = try await storeWithTheTelevisionsRows()
        try await store.replace(try sampleServices(), broadcasting: "bs")
        let later = jst("2026-09-15T03:00:00+09:00")
        try await store.noteNoGuide(broadcasting: "td", at: later)

        var counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.channels, 0)
        XCTAssertEqual(counts["td"]?.programs, 0)
        XCTAssertNil(counts["td"]?.refreshed, "nothing of it was fetched")
        XCTAssertEqual(counts["td"]?.lastAnswered, later, "the recorder answered for it")
        XCTAssertEqual(counts["td"]?.givenBy, .recorder)
        expectEqual(try await store.programs(broadcasting: "td", includeReferences: true, includeHidden: true), [])
        expectNil(try await store.helperChanged(broadcasting: "td"))

        // Noted again, it is the recorder's own, with nothing to empty; and the guide back, the logo is not the
        // television's and the hidden channel is still hidden.
        try await store.noteNoGuide(broadcasting: "td", at: later.addingTimeInterval(60))
        try await store.replace(try sampleServices(), broadcasting: "td")
        let channels = try await store.channels(broadcasting: "td", includeHidden: true)
        XCTAssertEqual(channels.map(\.logo), [nil, nil])
        XCTAssertEqual(channels.filter(\.hidden).map(\.serviceID), [1025])
        counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.programs, 4)
    }

    /// A recorder that has given no type of its own empties nothing by having none to give: one with no guide
    /// at all answers so for every type, and the television's guide is not taken away for a device that has
    /// shown none to put in its place. The answer is noted all the same, the television's rows and marks
    /// staying under the note. Channels the cache holds as the television's are none the recorder gave; a type
    /// the recorder did give makes it a device with a guide, and then the television's type goes.
    func testARecorderThatHasGivenNoTypeEmptiesNothingOfWhatTheTelevisionGave() async throws {
        let store = try await storeWithTheTelevisionsRows()
        try await store.replace(try sampleServices(), broadcasting: "bs", givenBy: .tv)
        let later = jst("2026-09-15T03:00:00+09:00")
        try await store.noteNoGuide(broadcasting: "td", at: later)

        var counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.channels, 2, "the television's rows went for a recorder that has given nothing")
        XCTAssertEqual(counts["td"]?.programs, 4)
        XCTAssertEqual(counts["td"]?.givenBy, .tv)
        XCTAssertEqual(counts["td"]?.refreshed, "2026-09-14T03:00:00+09:00")
        XCTAssertEqual(counts["td"]?.lastAnswered, later, "the recorder's answer was not noted")
        expectEqual(try await store.helperChanged(broadcasting: "td"), jst("2026-09-14T02:00:00+09:00"))
        expectEqual(try await store.channels(broadcasting: "td", includeHidden: true).map(\.logo),
                    [Data([1, 2, 3]), nil])

        try await store.replace(try sampleServices(), broadcasting: "cs")
        try await store.noteNoGuide(broadcasting: "td", at: later)
        counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.channels, 0, "set up wrong: a recorder that has given a type emptied nothing")
        XCTAssertEqual(counts["bs"]?.programs, 4, "a type nothing was said of")
    }

    /// The same for the television, which is asked for no file of a type it has none of: the type the cache
    /// holds as the recorder's is emptied, and stands as one never fetched, with no mark at all. A type that is
    /// the device's own is left as it is, by either.
    func testATypeIsEmptiedOnlyOfWhatTheOtherDeviceGave() async throws {
        let store = try await loadedStore()
        try await store.noteHelperChanged(broadcasting: "td", at: jst("2026-09-14T02:00:00+09:00"))
        try await store.replaceLogos([(serviceID: 1024, channelNo: 1, png: Data([1, 2, 3]))], broadcasting: "td")

        try await store.empty(broadcasting: "td", notHadBy: .recorder)
        var counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.programs, 4, "the recorder's own")
        XCTAssertEqual(counts["td"]?.refreshed, "2026-09-14T03:00:00+09:00")

        try await store.empty(broadcasting: "td", notHadBy: .tv)
        counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.channels, 0)
        XCTAssertEqual(counts["td"]?.programs, 0)
        XCTAssertNil(counts["td"]?.refreshed)
        XCTAssertNil(counts["td"]?.lastAnswered, "a type the television does not have has no mark")
        expectNil(try await store.helperChanged(broadcasting: "td"))

        try await store.replace(try sampleServices(), broadcasting: "td", givenBy: .tv)
        expectEqual(try await store.channels(broadcasting: "td", includeHidden: true).map(\.logo), [nil, nil])
        try await store.empty(broadcasting: "td", notHadBy: .tv)
        counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.programs, 4, "the television's own")
    }

    /// Nothing is emptied in a cache that is another recorder's than the one that answered: its answer is not
    /// about this cache.
    func testNothingIsEmptiedForARecorderTheCacheIsNotOf() async throws {
        let store = try await storeWithTheTelevisionsRows()
        try await store.claim(for: recorder(1))
        do {
            try await store.noteNoGuide(broadcasting: "td", from: recorder(2))
            XCTFail("the answer was taken from another recorder")
        } catch {
            XCTAssertTrue(error is CacheIsAnothers, "\(error)")
        }
        let counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.programs, 4)
        XCTAssertEqual(counts["td"]?.givenBy, .tv)
    }

    /// Counting a type's programmes, asked each time the day changes, is answered from an index rather than by
    /// reading every programme -- and a cache made before the index gets it when it is next opened.
    func testCountsAreAnsweredFromAnIndexWhichAnOldCacheGetsOnOpening() async throws {
        let path = temporaryPath()
        do {
            let store = try GuideStore(path: path)
            try await store.replace(try sampleServices(), broadcasting: "td")
        }
        let db = try Sqlite(path: path)
        try db.run("DROP INDEX ix_programs_ref")

        _ = try GuideStore(path: path)
        let indexes = try db.query("SELECT name FROM sqlite_master WHERE type='index' AND tbl_name='programs'") {
            $0.string("name")
        }
        XCTAssertTrue(indexes.contains("ix_programs_ref"), "\(indexes)")
        let plan = try db.query("EXPLAIN QUERY PLAN SELECT COUNT(*) FROM programs WHERE bt=? AND ref_event_id IS NULL",
                                ["td"]) { $0.string("detail") }
        XCTAssertTrue(plan.contains { $0.contains("COVERING INDEX ix_programs_ref") }, "\(plan)")
    }

    /// The overnight run and the screens each open the file, and can write at once. The second waits for the
    /// first rather than failing with "database is locked".
    func testAWriteWaitsForAnotherConnectionsWriteRatherThanFailing() throws {
        let path = temporaryPath()
        let holder = Holder(try Sqlite(path: path))
        let waiter = try Sqlite(path: path)
        try holder.db.execute("CREATE TABLE t (x INTEGER)")
        try holder.db.execute("BEGIN IMMEDIATE")
        try holder.db.run("INSERT INTO t VALUES (1)")
        // Timed from before the other is told when to let go, as the cache's opening below is.
        let started = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            try? holder.db.execute("COMMIT")
        }

        try waiter.run("INSERT INTO t VALUES (2)")
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 0.2, "it waited for the other write")
        XCTAssertEqual(try waiter.count("SELECT COUNT(*) FROM t"), 2)
    }

    /// Lets a connection be committed from another thread, which SQLite allows (it is opened fully mutexed).
    private final class Holder: @unchecked Sendable {
        let db: Sqlite
        init(_ db: Sqlite) { self.db = db }
    }

    /// A full disk is the reader's to put right, so it is said in words they can use, with SQLite's code kept.
    func testAFullDiskIsExplainedAndKeepsItsCode() throws {
        let db = try Sqlite(path: temporaryPath())
        try db.execute("CREATE TABLE t (x BLOB)")
        let pages = try db.count("PRAGMA page_count")
        try db.execute("PRAGMA max_page_count=\(pages)")
        do {
            try db.run("INSERT INTO t VALUES (?)", [.blob(Data(count: 64 * 1024))])
            XCTFail("there is no room for it")
        } catch let error as SqliteError {
            XCTAssertEqual(error.primaryCode, 13, "SQLITE_FULL")
            XCTAssertTrue(error.explanation.contains("空き容量"), error.explanation)
            XCTAssertTrue(error.explanation.hasSuffix("(SQLite 13)"), error.explanation)
            XCTAssertEqual("\(error)", error.explanation, "what the screens interpolate is the explanation")
            XCTAssertTrue(error.detail.contains("INSERT INTO t"), "the statement is kept for a log")
        }
    }

    /// The guide is a copy of the recorder's: a schema change throws it away, and the marks of when each type
    /// was fetched with it, so that it is fetched again. The rest is the reader's own or slow to gather, and
    /// stays: which channels are hidden, what waits to be sent, the recordings' texts, and whose cache it is,
    /// since the texts it covers stay. Opened again with the same schema, nothing goes.
    func testASchemaChangeThrowsAwayTheGuideAndKeepsTheRest() async throws {
        let path = temporaryPath()
        let fetched = jst("2026-09-14T03:00:00+09:00")
        do {
            let store = try GuideStore(path: path, schemaVersion: "1")
            try await store.replace(try sampleServices(), broadcasting: "td", at: fetched)
            try await store.setChannelPreferences(broadcasting: "td", hidden: [1025])
            try await store.claim(for: recorder(1))
            try await store.setTitleSummary(of: recordedTitle("0x0000010000000001"), "あらすじ")
            try await store.queue(pending())
        }

        // Opened again with the same schema, then with another.
        for (schema, guideKept) in [("1", true), ("2", false)] {
            let store = try GuideStore(path: path, schemaVersion: schema)
            let counts = try await store.counts()
            XCTAssertEqual(counts["td"]?.programs, guideKept ? 4 : 0, "the guide, schema \(schema)")
            XCTAssertEqual(counts["td"]?.lastAnswered, guideKept ? fetched : nil,
                           "the mark that says it need not be fetched, schema \(schema)")
            expectEqual(try await store.recognises(recorder(1)), .same, "whose cache it is, schema \(schema)")
            expectEqual(try await store.titleSummaries([rowKey("0x0000010000000001")]).count, 1,
                        "the recordings' texts, schema \(schema)")
            expectEqual(try await store.pendingReservations(), [pending()], "the queue, schema \(schema)")

            try await store.replace(try sampleServices(), broadcasting: "td")
            expectEqual(try await store.channels(broadcasting: "td").map(\.serviceID), [1024],
                        "the hidden channel is still hidden when the guide is back, schema \(schema)")
        }
    }

    /// An empty text left by an older build may be a read that failed, so it is thrown away once and asked
    /// about again. One read after that is the recorder saying there is no text, and stays.
    func testEmptySummariesFromBeforeAreClearedOnceAndOnlyOnce() async throws {
        let path = temporaryPath()
        do {
            let store = try GuideStore(path: path)
            try await store.setTitleSummary(of: recordedTitle("0x1"), "")
            try await store.setTitleSummary(of: recordedTitle("0x2"), "あらすじ")
            // what a database written by an older build looks like: the rows, and no mark that they were seen to
            try Sqlite(path: path).run("DELETE FROM meta WHERE key='blank_summaries_cleared'")
        }

        let upgraded = try GuideStore(path: path)
        let cleared = try await upgraded.titleSummaries([rowKey("0x1"), rowKey("0x2")])
        XCTAssertEqual(cleared, [rowKey("0x2"): "あらすじ"], "the empty one is asked about again; the text is kept")

        try await upgraded.setTitleSummary(of: recordedTitle("0x1"), "")
        let reopened = try GuideStore(path: path)
        let kept = try await reopened.titleSummaries([rowKey("0x1")])
        XCTAssertEqual(kept, [rowKey("0x1"): ""], "an empty text read now is an answer, and is not thrown away again")
    }

    // MARK: - whose cache it is

    /// Two recorders, as each says who it is. Sony's OUI and the rest zeroed, with a last digit of their own.
    private func recorder(_ last: Int, host: String = "192.0.2.10") -> RecorderDescription {
        RecorderDescription(host: host, port: 64220, friendlyName: "サンプルレコーダー \(last)", product: "BDZ",
                            model: "BDZ-SAMPLE", udn: "uuid:00000000-0000-0000-0000-f84e1700000\(last)",
                            epgCapable: true, location: "http://\(host):64220/description.xml", via: "manual")
    }

    /// Runs `body` once `delay` has passed, on a thread of its own rather than one of the pool the tasks run on,
    /// and returns when it has run.
    private static func onAThreadOfItsOwn(after delay: TimeInterval, _ body: @escaping @Sendable () throws -> Void)
        async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            Thread {
                Thread.sleep(forTimeInterval: delay)
                done.resume(with: Result { try body() })
            }.start()
        }
    }

    /// A cache with something of everything a recorder leaves in it, and of what the reader does: a guide
    /// with its marks and a logo, a type the recorder had no file for, a recording's text, a channel hidden
    /// and a reservation waiting.
    private func usedStore() async throws -> GuideStore {
        let store = try await loadedStore()
        try await store.replaceLogos([(serviceID: 1024, channelNo: 1, png: Data([1, 2, 3]))], broadcasting: "td")
        try await store.noteNoGuide(broadcasting: "bs4k", at: jst("2026-09-14T03:00:00+09:00"))
        try await store.setTitleSummary(of: recordedTitle("0x0000010000000001"), "港町にもどった主人公が、古い灯台の記録を読みはじめる。")
        try await store.setChannelPreferences(broadcasting: "td", hidden: [1025])
        try await store.queue(pending())
        return store
    }

    /// The address is only where to knock: the cache is the recorder's that filled it, known by its UDN. The
    /// first to answer is written down as its owner, and the same one answering again -- at this address or
    /// another, however its UDN is cased -- finds everything as it left it. A cache from before owners were
    /// written down is one nobody has answered for: nothing in it is guessed at, and the first finds it as it is.
    func testTheFirstRecorderToAnswerOwnsTheCacheAndTheSameOneKeepsIt() async throws {
        let store = try await usedStore()
        expectNil(try await store.owner())
        expectEqual(try await store.recognises(recorder(1)), .first)

        expectEqual(try await store.claim(for: recorder(1), holdingTheQueueWith: "別のレコーダー"), .first)
        expectEqual(try await store.owner(), "uuid:00000000-0000-0000-0000-f84e17000001")

        // A UDN is a UUID, which reads the same in either case: spelled another way, after an update say, it is
        // the one known, and stays written as it was first given.
        var shouting = recorder(1)
        shouting.udn = shouting.udn.uppercased()
        expectEqual(try await store.claim(for: shouting, holdingTheQueueWith: "別のレコーダー"), .same)
        expectEqual(try await store.owner(), "uuid:00000000-0000-0000-0000-f84e17000001")

        let moved = try await store.claim(for: recorder(1, host: "192.0.2.11"), holdingTheQueueWith: "別のレコーダー")
        XCTAssertEqual(moved, .same)
        let counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.programs, 4)
        XCTAssertEqual(counts["td"]?.refreshed, "2026-09-14T03:00:00+09:00")
        XCTAssertEqual(counts["bs4k"]?.checked, "2026-09-14T03:00:00+09:00")
        let texts = try await store.titleSummaries([rowKey("0x0000010000000001")])
        XCTAssertEqual(texts.count, 1, "the texts take one request a recording to gather again")
        let queue = try await store.pendingReservations()
        XCTAssertEqual(queue.map(\.problem), [nil], "the queue goes to it as before")
    }

    /// Another recorder answering takes the cache, and what the other one left in it goes in the same
    /// transaction: the programme texts, which are kept by a recording's number alone and each recorder
    /// numbers its own; the guide with its logos; and the marks that say a type need not be fetched, without
    /// which the new one would not be asked for its guide until the next night. The reader's own stays --
    /// which channels are hidden -- and so does the queue, held with a reason rather than sent to a recorder
    /// it was not made for. The cache knows the last recorder to take it and no other, so the first one, back
    /// again, takes it over as well.
    func testAnotherRecorderTakesTheCacheAndWhatTheOtherLeftGoes() async throws {
        let store = try await usedStore()
        try await store.claim(for: recorder(1))
        // One the first recorder had refused, with its reason, beside the one still waiting.
        let refused = pending(eventID: 0x3120)
        try await store.queue(refused)
        try await store.setPendingProblem(refused.id, "契約していないチャンネルです")

        let asked = try await store.recognises(recorder(2))
        XCTAssertEqual(asked, .another)
        let untouched = try await store.titleSummaries([rowKey("0x0000010000000001")])
        XCTAssertEqual(untouched.count, 1, "asking who it is changes nothing")
        expectEqual(try await store.owner(), "uuid:00000000-0000-0000-0000-f84e17000001")

        let taken = try await store.claim(for: recorder(2), holdingTheQueueWith: "別のレコーダーが応答しました")
        XCTAssertEqual(taken, .another)
        expectEqual(try await store.owner(), "uuid:00000000-0000-0000-0000-f84e17000002")

        let texts = try await store.titleSummaries([rowKey("0x0000010000000001")])
        XCTAssertTrue(texts.isEmpty, "another recorder's text would confirm a duplicate on this one")
        let counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.programs, 0)
        XCTAssertEqual(counts["td"]?.channels, 0)
        XCTAssertNil(counts["td"]?.lastAnswered, "the mark would keep this recorder from being asked for its guide")
        XCTAssertNil(counts["bs4k"]?.lastAnswered, "nor has this one been asked for the type the other lacked")
        XCTAssertEqual(GuideRefresh.staleTypes(counts), GuideRefresh.broadcastingTypes)

        // The reader's own arrangement is still there when the guide comes back, and the other's logo is not.
        try await store.replace(try sampleServices(), broadcasting: "td")
        let channels = try await store.channels(broadcasting: "td")
        XCTAssertEqual(channels.map(\.serviceID), [1024], "the hidden channel is still hidden")
        XCTAssertNil(channels.first?.logo)

        // Both rows, the one the first recorder had refused among them: what it said of a reservation is
        // nothing this one has said, and the line that counts what is held counts by this reason.
        let queue = try await store.pendingReservations()
        XCTAssertEqual(queue.map(\.problem), ["別のレコーダーが応答しました", "別のレコーダーが応答しました"])
        XCTAssertFalse(PendingQueue.hasSomethingToSend(queue, now: refused.request.start),
                       "held until the reader asks, as one the recorder refused is")

        let again = try await store.claim(for: recorder(2), holdingTheQueueWith: "別のレコーダーが応答しました")
        XCTAssertEqual(again, .same, "it is the one known now")
        expectEqual(try await store.claim(for: recorder(1)), .another, "the first is not known any more")
        expectEqual(try await store.owner(), "uuid:00000000-0000-0000-0000-f84e17000001")
    }

    /// With no reason to hold it for, the queue is left as it was, and goes to whichever recorder answers.
    func testTheQueueIsHeldOnlyWhenAReasonIsGiven() async throws {
        let store = try await usedStore()
        try await store.claim(for: recorder(1))
        try await store.claim(for: recorder(2))
        expectEqual(try await store.pendingReservations().map(\.problem), [nil])
    }

    /// What waits for another device was never the recorder's to be sent, and one recorder taking another's
    /// place is no reason on it: only what waits for a recorder is held.
    func testAnotherRecorderTakingOverHoldsOnlyWhatWaitsForARecorder() async throws {
        let store = try await usedStore()
        try await store.claim(for: recorder(1))
        try await store.queue(pending(target: DeviceSlot(rawValue: "tv")))

        try await store.claim(for: recorder(2), holdingTheQueueWith: "別のレコーダー")

        let queue = try await store.pendingReservations()
        XCTAssertEqual(Dictionary(queue.map { ($0.target.rawValue, $0.problem) }, uniquingKeysWith: { $1 }),
                       ["recorder": "別のレコーダー", "tv": nil])
    }

    /// A cache with no owner written is the first answerer's unless the caller knows better. The session keeps
    /// which recorder its lists were read from, and when another one answers it, such a cache is that other
    /// one's all the same: its owner could not be put down the first time, or it is from before owners were
    /// kept. Left as the first answerer's, what waited for the last recorder went to this one, with the last
    /// one's texts kept under this one's numbers. An owner that is written down is what counts, whatever the
    /// caller says.
    func testACacheWithNoOwnerIsAnothersWhenTheCallerKnowsTheRecorderToBeAnother() async throws {
        let store = try await usedStore()

        let taken = try await store.claim(for: recorder(2), holdingTheQueueWith: "別のレコーダー",
                                          knownToBeAnother: true)
        XCTAssertEqual(taken, .another)
        expectTrue(try await store.titleSummaries([rowKey("0x0000010000000001")]).isEmpty)
        expectEqual(try await store.pendingReservations().map(\.problem), ["別のレコーダー"])
        let owner = try await store.owner()
        XCTAssertEqual(owner, "uuid:00000000-0000-0000-0000-f84e17000002")

        try await store.setTitleSummary(of: recordedTitle("0x0000010000000001"), "あらすじ")
        let known = try await store.claim(for: recorder(2), holdingTheQueueWith: "別のレコーダー",
                                          knownToBeAnother: true)
        XCTAssertEqual(known, .same, "the owner written down is what counts")
        expectEqual(try await store.titleSummaries([rowKey("0x0000010000000001")]).count, 1)

        // One that does not say which it is has no name to be put down under, and takes nothing over.
        var nameless = recorder(3)
        nameless.udn = ""
        let unowned = try await usedStore()
        let nobody = try await unowned.claim(for: nameless, holdingTheQueueWith: "別のレコーダー",
                                             knownToBeAnother: true)
        XCTAssertEqual(nobody, .first)
        expectEqual(try await unowned.titleSummaries([rowKey("0x0000010000000001")]).count, 1)
        expectNil(try await unowned.owner())
    }

    /// A recorder that gives no UDN cannot be told from any other: it is taken for the one known, and is not
    /// written down as anybody.
    func testARecorderThatDoesNotSayWhichItIsLeavesTheCacheAsItIs() async throws {
        var nameless = recorder(1)
        nameless.udn = ""
        let store = try await usedStore()

        expectEqual(try await store.claim(for: nameless, holdingTheQueueWith: "別のレコーダー"), .first)
        expectNil(try await store.owner())

        try await store.claim(for: recorder(1))
        expectEqual(try await store.claim(for: nameless, holdingTheQueueWith: "別のレコーダー"), .same)
        expectEqual(try await store.owner(), "uuid:00000000-0000-0000-0000-f84e17000001")
        expectEqual(try await store.titleSummaries([rowKey("0x0000010000000001")]).count, 1)
    }

    /// The recorder the cache is of is nearly every answer there is, and knowing it again writes nothing. A
    /// write would wait behind whoever else is writing to the cache -- the overnight run storing a guide, the
    /// queue being sent from another connection -- for as long as the busy timeout, and then fail: the connect
    /// held up for five seconds, and what was waiting not sent by it.
    func testTheOwnerAnsweringAgainIsKnownWithoutWaitingForAWrite() async throws {
        let path = temporaryPath()
        // A busy timeout of a minute, so that a write held up behind the other connection is told from a machine
        // that stood still for seconds.
        let store = try GuideStore(path: path, busyTimeoutMilliseconds: 60_000)
        try await store.claim(for: recorder(1))
        try await store.setTitleSummary(of: recordedTitle("0x0000010000000001"), "あらすじ")

        let other = try Sqlite(path: path)
        try other.execute("BEGIN IMMEDIATE")
        defer { try? other.execute("ROLLBACK") }
        let began = Date()
        let known = try await store.claim(for: recorder(1, host: "192.0.2.11"), holdingTheQueueWith: "別のレコーダー")
        let asked = try await store.recognises(recorder(1))
        XCTAssertEqual(known, .same)
        XCTAssertEqual(asked, .same)
        XCTAssertLessThan(Date().timeIntervalSince(began), 30, "it waited for the other connection's write")
    }

    /// Who it is is asked again once the write has its turn. Another connection can put an owner down between
    /// the first look and the write -- here it holds the cache while it does, so that the claim is waiting
    /// behind it -- and the answer of the first look, that nobody owned the cache, would then name this
    /// recorder the owner of what the other had just been given.
    func testAClaimThatWaitedForAnotherWriterLooksAgainAtWhoseTheCacheIs() async throws {
        let path = temporaryPath()
        let store = try GuideStore(path: path)
        try await store.setTitleSummary(of: recordedTitle("0x0000010000000001"), "あらすじ")
        try await store.queue(pending())

        let other = try Sqlite(path: path)
        try other.execute("BEGIN IMMEDIATE")
        let second = recorder(2)
        async let claimed = store.claim(for: second, holdingTheQueueWith: "別のレコーダー")
        // Long enough for the claim to have looked and to be waiting for its write; should it not have
        // looked yet, it finds the owner on its first look and the outcome is the same.
        try await Task.sleep(for: .milliseconds(300))
        try other.execute("INSERT OR REPLACE INTO meta (key, value) VALUES "
            + "('recorder_udn', 'uuid:00000000-0000-0000-0000-f84e17000001')")
        try other.execute("COMMIT")

        let who = try await claimed
        XCTAssertEqual(who, .another, "taken for the first to answer, on a look made before the other's write")
        expectTrue(try await store.titleSummaries([rowKey("0x0000010000000001")]).isEmpty)
        expectEqual(try await store.pendingReservations().map(\.problem), ["別のレコーダー"])
        expectEqual(try await store.owner(), "uuid:00000000-0000-0000-0000-f84e17000002")
    }

    /// A guide goes only into the cache of the recorder it was fetched from. Each of the three writes a refresh
    /// makes -- a type's programmes, the mark for a type the recorder had no file for, a type's logos -- says
    /// which recorder it was fetched from, and a cache that has been made over to another recorder since takes
    /// none of them: the write is refused, and the newcomer's cache holds no programme, no station, no logo
    /// and no mark of the last recorder's. The same three from the recorder the cache is of go in. So do they
    /// with no recorder named, which asks nothing: the demo's invented guide is written so, and a test's.
    func testAGuideFetchedFromARecorderGoesIntoNoCacheThatIsAnothers() async throws {
        let store = try GuideStore(path: ":memory:")
        try await store.claim(for: recorder(1))
        let services = try sampleServices()
        let logo = [(serviceID: 1024, channelNo: 1, png: Data([1, 2, 3]))]
        let at = jst("2026-09-14T03:00:00+09:00")

        expectEqual(try await store.replace(services, broadcasting: "td", from: recorder(1), at: at), 5)
        try await store.replaceLogos(logo, broadcasting: "td", from: recorder(1))
        try await store.noteNoGuide(broadcasting: "bs", from: recorder(1), at: at)
        var counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.programs, 4, "its own recorder's guide was not taken")
        XCTAssertEqual(counts["bs"]?.checked, "2026-09-14T03:00:00+09:00")
        expectEqual(try await store.channels(broadcasting: "td").first?.logo, Data([1, 2, 3]))

        try await store.claim(for: recorder(2))
        do {
            try await store.replace(services, broadcasting: "td", from: recorder(1), at: at)
            XCTFail("the last recorder's programmes were taken into the newcomer's cache")
        } catch {
            XCTAssertTrue(error is CacheIsAnothers, "\(error)")
        }
        do {
            try await store.noteNoGuide(broadcasting: "bs", from: recorder(1), at: at)
            XCTFail("a type was marked in the newcomer's cache for what the last recorder answered")
        } catch {
            XCTAssertTrue(error is CacheIsAnothers, "\(error)")
        }
        do {
            try await store.replaceLogos(logo, broadcasting: "td", from: recorder(1))
            XCTFail("the last recorder's logos were taken into the newcomer's cache")
        } catch {
            XCTAssertTrue(error is CacheIsAnothers, "\(error)")
        }
        counts = try await store.counts()
        for type in ["td", "bs"] {
            XCTAssertEqual(counts[type]?.programs, 0, type)
            XCTAssertEqual(counts[type]?.channels, 0, type)
            XCTAssertNil(counts[type]?.lastAnswered, "\(type) is marked as answered for")
        }
        expectEqual(try await store.owner(), "uuid:00000000-0000-0000-0000-f84e17000002")

        // The newcomer's own, and then with no recorder named.
        expectEqual(try await store.replace(services, broadcasting: "td", from: recorder(2), at: at), 5)
        try await store.replaceLogos(logo, broadcasting: "td", from: recorder(2))
        try await store.noteNoGuide(broadcasting: "bs", from: recorder(2), at: at)
        expectEqual(try await store.replace(services, broadcasting: "cs", at: at), 5)
        try await store.replaceLogos(logo, broadcasting: "cs")
        try await store.noteNoGuide(broadcasting: "bs4k", at: at)
        counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.programs, 4)
        XCTAssertEqual(counts["cs"]?.programs, 4, "a write that names no recorder was asked whose it is")
        XCTAssertNotNil(counts["bs"]?.lastAnswered)
        XCTAssertNotNil(counts["bs4k"]?.lastAnswered)
        expectEqual(try await store.channels(broadcasting: "cs").first?.logo, Data([1, 2, 3]))
    }

    /// A cache that does not say whose it is takes a guide from whoever it was fetched: one from before owners
    /// were written down, or one no recorder has answered for on the screens, where the first to answer is
    /// put down -- the overnight run puts nobody down, and fetches into such a cache as it is. And a recorder
    /// that gives no UDN cannot be told from the one the cache is of, and is taken for it, as at a connect.
    func testACacheThatDoesNotSayWhoseItIsTakesAGuideAndSoDoesOneAskedByARecorderWithNoUDN() async throws {
        let store = try GuideStore(path: ":memory:")
        let services = try sampleServices()
        expectNil(try await store.owner())
        expectEqual(try await store.replace(services, broadcasting: "td", from: recorder(1)), 5)
        try await store.noteNoGuide(broadcasting: "bs", from: recorder(2))
        try await store.replaceLogos([(serviceID: 1024, channelNo: 1, png: Data([1]))], broadcasting: "td",
                                     from: recorder(2))
        expectNil(try await store.owner(), "a write of the guide put an owner down")
        expectEqual(try await store.counts()["td"]?.programs, 4)
        expectTrue(try await store.counts()["bs"]?.lastAnswered != nil)

        try await store.claim(for: recorder(1))
        var nameless = recorder(2)
        nameless.udn = ""
        expectEqual(try await store.replace(services, broadcasting: "cs", from: nameless), 5)
    }

    /// Whose the cache is is asked inside each write's own transaction, once the write has its turn: another
    /// connection can make the cache over between a look taken before it and the write. Here that connection
    /// holds the cache while it writes another recorder down, so that each of the three writes -- from a
    /// connection of its own, as the screens and the overnight run each have one -- is waiting behind it; a
    /// look taken before the wait would have found the cache its own recorder's, and written into it.
    func testAWriteOfTheGuideThatWaitedForAnotherWriterLooksAtWhoseTheCacheIsOnceItHasItsTurn() async throws {
        let path = temporaryPath()
        let replacing = try GuideStore(path: path)
        let noting = try GuideStore(path: path)
        let withLogos = try GuideStore(path: path)
        try await replacing.claim(for: recorder(1))
        let services = try sampleServices()
        let first = recorder(1)

        nonisolated(unsafe) let other = try Sqlite(path: path)
        try other.execute("BEGIN IMMEDIATE")
        async let replaced = Result { try await replacing.replace(services, broadcasting: "td", from: first) }
        async let noted = Result { try await noting.noteNoGuide(broadcasting: "bs", from: first) }
        async let logos = Result {
            try await withLogos.replaceLogos([(serviceID: 1024, channelNo: 1, png: Data([1]))], broadcasting: "td",
                                             from: first)
        }
        // Long enough for each to be waiting for its write; should one not have got that far, it finds the
        // other recorder on any look and the outcome is the same. The other connection lets go from a thread
        // of its own: each write waits for its turn on a thread of the pool the tasks run on, which has only as
        // many as the machine has cores, and with two (Android's emulator in CI) a holder waiting among them had
        // none to let go on until two of the writes had given up.
        try await Self.onAThreadOfItsOwn(after: 0.3) {
            try other.execute("INSERT OR REPLACE INTO meta (key, value) VALUES "
                + "('recorder_udn', 'uuid:00000000-0000-0000-0000-f84e17000002')")
            try other.execute("COMMIT")
        }

        for (write, came) in [("the programmes", await replaced.map { _ in }), ("the mark", await noted),
                              ("the logos", await logos)] {
            switch came {
            case .success: XCTFail("\(write) went in on a look taken before the cache was made over")
            case .failure(let error): XCTAssertTrue(error is CacheIsAnothers, "\(write): \(error)")
            }
        }
        let counts = try await replacing.counts()
        XCTAssertEqual(counts["td"]?.programs, 0)
        XCTAssertNil(counts["bs"]?.lastAnswered)
        expectEqual(try await replacing.channels(broadcasting: "td", includeHidden: true).count, 0)
    }

    /// The vectors' guide, stored and read back, tells the same fixed texts as it does handed over directly,
    /// and the store looks only at the titles asked about.
    func testFixedBlurbsAreReadFromTheCachedGuide() async throws {
        let vectors = try Vectors.load("titles.json").dictionary("duplicates")
        let guide = vectors.dictionaries("guide")
        let programs = guide.enumerated().map { index, row in
            let start = jst(row.string("start"))
            return GuideProgram(serviceID: 101, eventID: index + 1, start: start, end: start.addingTimeInterval(180),
                                title: row.string("title"), summary: row.string("summary"))
        }
        let store = try GuideStore(path: ":memory:")
        try await store.replace([GuideService(serviceID: 101, name: "ＢＳサンプル", programs: programs)],
                                broadcasting: "bs")

        let expected = Set(vectors.dictionaries("fixed_blurbs").map {
            Duplicates.Blurb(titleKey: $0.string("same_title_key"), summaryKey: $0.string("summary_key"))
        })
        let every = Set(guide.map { Series.sameTitleKey($0.string("title")) })
        expectEqual(try await store.fixedBlurbs(among: every), expected)
        let others = try await store.fixedBlurbs(among: every.subtracting(expected.map(\.titleKey)))
        XCTAssertEqual(others, [], "the titles asked about, and no others")
        expectEqual(try await store.fixedBlurbs(among: []), [])
    }

    func testLogosAreAttachedToTheirChannels() async throws {
        let store = try await loadedStore()
        try await store.replaceLogos([(serviceID: 1024, channelNo: 11, png: Data([0x89, 0x50, 0x4E, 0x47]))],
                                     broadcasting: "td")
        let channels = try await store.channels(broadcasting: "td")
        XCTAssertEqual(channels.first?.logo, Data([0x89, 0x50, 0x4E, 0x47]))
        XCTAssertNil(channels.last?.logo, "a channel whose logo the recorder has not received yet")
    }

    // MARK: - what waits for a device that is taken away

    /// Taking out what waits for one device takes those rows and no others. The same programme waits here
    /// for both devices, so a row goes by the device it waits for and not by its programme, and what waits
    /// for the recorder stays as it was, a reason on one of them. With nothing waiting for the device,
    /// nothing is taken and nothing fails.
    func testWhatWaitsForOneDeviceIsTakenOutOfTheQueueAndNothingElse() async throws {
        let store = try temporaryStore()
        let nine = Date(timeIntervalSince1970: 1_790_000_000)
        let recorders = [pending(problem: "このチャンネルは受信できません"),
                         pending("サンプル紀行", eventID: 0x3120, start: nine.addingTimeInterval(3600))]
        let televisions = [pending(target: .tv),
                           pending("サンプル劇場", eventID: 0x3121, start: nine.addingTimeInterval(7200),
                                   problem: TVDriver.rowStationNotListed, target: .tv)]
        for row in recorders + televisions { try await store.queue(row) }

        try await store.removePending(waitingFor: .tv)

        expectEqual(try await store.pendingReservations(), recorders)
        try await store.removePending(waitingFor: .tv)
        expectEqual(try await store.pendingReservations(), recorders)
        try await store.removePending(waitingFor: .recorder)
        expectEqual(try await store.pendingReservations(), [])
    }

    // MARK: - a queue from before a reservation said which device it waits for

    /// The queue's table as every version up to 0.3.1 made it, and the statement those versions queue with.
    private static let queueTableBeforeTargets = """
    CREATE TABLE pending_reservations (
      id TEXT PRIMARY KEY, title TEXT NOT NULL, start INTEGER NOT NULL, duration_sec INTEGER NOT NULL,
      repeat_code TEXT NOT NULL, bt INTEGER NOT NULL, service_id INTEGER NOT NULL, service_name TEXT NOT NULL,
      quality_code INTEGER NOT NULL, event_id INTEGER, queued_at INTEGER NOT NULL, problem TEXT)
    """
    private static let queuedBeforeTargets = """
    INSERT OR REPLACE INTO pending_reservations
      (id, title, start, duration_sec, repeat_code, bt, service_id, service_name, quality_code, event_id,
       queued_at, problem)
    VALUES (?,?,?,?,?,?,?,?,?,?,?,?)
    """

    /// A cache as one of those versions left it: all else as it is made today, the queue's table as it was,
    /// and in it what that version queued. The connection is handed back for the test to look at the table
    /// with, since what a reservation is read as says nothing of what is in the file.
    private func cacheFromBeforeTargets(at path: String, queued rows: [[SqlValue]] = []) throws -> Sqlite {
        _ = try GuideStore(path: path)
        let db = try Sqlite(path: path)
        try db.execute("DROP TABLE pending_reservations")
        try db.execute(Self.queueTableBeforeTargets)
        for row in rows { try db.run(Self.queuedBeforeTargets, row) }
        return db
    }

    private func queueColumns(_ db: Sqlite) throws -> [String] {
        try db.query("PRAGMA table_info(pending_reservations)") { $0.string("name") }
    }

    /// The update that has a reservation say which device it waits for meets a queue filled before it. Every
    /// row in it is the recorder's, there having been nothing else it could be for, and is brought to the name
    /// the recorder's rows have now, in the table and not only as it is read: a reservation is sent, refused and
    /// removed by that name, and one not found by it once it was sent would be sent again at every chance.
    func testAQueueFromBeforeTargetsIsTheRecordersRowForRow() async throws {
        let path = temporaryPath()
        let nine = jst("2026-09-20T21:00:00+09:00")
        let ten = nine.addingTimeInterval(3600)
        let byItsTime = "3/101/" + RecorderTime.format(ten)
        let db = try cacheFromBeforeTargets(at: path, queued: [
            ["2/1064/12575", "サンプル番組", .integer(Int(nine.timeIntervalSince1970)), 3600, "1", 2, 1064,
             "サンプルテレビ", 240, 12575, .integer(Int(nine.timeIntervalSince1970) - 86_400), nil],
            [.text(byItsTime), "時刻で予約した番組", .integer(Int(ten.timeIntervalSince1970)), 1800, "1", 3, 101,
             "ＢＳサンプル", 100, nil, .integer(Int(nine.timeIntervalSince1970) - 3600), "このチャンネルは受信できません"],
        ])
        XCTAssertEqual(try queueColumns(db).count, 12)

        let store = try GuideStore(path: path)

        let waiting = try await store.pendingReservations()
        XCTAssertEqual(waiting.map(\.request.title), ["サンプル番組", "時刻で予約した番組"])
        XCTAssertEqual(waiting.map(\.problem), [nil, "このチャンネルは受信できません"])
        XCTAssertEqual(waiting.map(\.target), [.recorder, .recorder])
        // Asked of the table itself: read as a reservation, a column that is not there is no different from
        // one that says the recorder.
        let stored = try db.query("SELECT id, target FROM pending_reservations ORDER BY start") {
            [$0.string("id"), $0.string("target")]
        }
        XCTAssertEqual(stored, [["recorder|2/1064/12575", "recorder"], ["recorder|" + byItsTime, "recorder"]])
        XCTAssertEqual(waiting.map(\.id), stored.map { $0[0] }, "a row is no longer found by the name it is kept under")
        try await store.removePending(waiting[0].id)
        expectEqual(try await store.pendingReservations().map(\.request.title), ["時刻で予約した番組"])
    }

    /// Going back to an earlier version happens: a build from the store put over a later one. Its statements
    /// name the columns it knows and still run, and what it queues is the recorder's, as everything it queues is:
    /// read as that at once, and kept under the name the recorder's rows have now from the next opening on.
    func testAnEarlierVersionsQueueingStillRunsOnTheTableAsItIsNow() async throws {
        let path = temporaryPath()
        let store = try GuideStore(path: path)
        let db = try Sqlite(path: path)
        let nine = Int(jst("2026-09-20T21:00:00+09:00").timeIntervalSince1970)

        try db.run(Self.queuedBeforeTargets, ["2/1064/12575", "サンプル番組", .integer(nine), 3600, "1", 2, 1064,
                                              "サンプルテレビ", 240, 12575, .integer(nine - 86_400), nil])

        expectEqual(try await store.pendingReservations().map(\.id), ["recorder|2/1064/12575"])
        _ = try GuideStore(path: path)
        XCTAssertEqual(try db.query("SELECT id FROM pending_reservations") { $0.string("id") },
                       ["recorder|2/1064/12575"])
        XCTAssertEqual(try db.query("SELECT target FROM pending_reservations") { $0.string("target") }, ["recorder"])
    }

    /// The columns are added once: every launch opens the cache, and so does every run with no screen.
    func testOpeningTheCacheAgainAddsNothingToTheQueuesTable() throws {
        let path = temporaryPath()
        let db = try cacheFromBeforeTargets(at: path)

        _ = try GuideStore(path: path)
        let once = try queueColumns(db)
        _ = try GuideStore(path: path)

        XCTAssertEqual(try queueColumns(db), once)
        XCTAssertEqual(once.count, 16)
        XCTAssertEqual(once.filter { $0 == "target" }.count, 1)
        XCTAssertEqual(once.filter { $0 == "destination" }.count, 1)
        XCTAssertEqual(once.filter { $0 == "kind" }.count, 1)
        XCTAssertEqual(once.filter { $0 == "hold" }.count, 1)
        // As they are declared: never empty, the recorder's unless a row says otherwise, to its own disk unless a
        // row says otherwise, and a recording unless a row says otherwise, which is what an earlier version's
        // rows and its queueing both rely on; and held for nothing it names unless a row says otherwise, as a row
        // an earlier version queues is.
        let declared = try db.query("PRAGMA table_info(pending_reservations)") {
            [$0.string("name"), $0.string("type"), String($0.int("notnull")), $0.string("dflt_value")]
        }
        XCTAssertEqual(declared.first { $0[0] == "target" }, ["target", "TEXT", "1", "'recorder'"])
        XCTAssertEqual(declared.first { $0[0] == "destination" }, ["destination", "TEXT", "1", "'HDD'"])
        XCTAssertEqual(declared.first { $0[0] == "kind" }, ["kind", "TEXT", "1", "'recording'"])
        XCTAssertEqual(declared.first { $0[0] == "hold" }, ["hold", "TEXT", "0", ""])
    }

    /// The update that has a row say whether it records or reminds meets a queue filled before it, by the
    /// version before: every row in it is a recording, there having been nothing else to queue, and is read so,
    /// with its device in front of its name. That version's queueing still runs on the table as it is now, and
    /// what it queues is a recording.
    func testAQueueFromBeforeKindsIsRecordingsRowForRow() async throws {
        let path = temporaryPath()
        let db = try cacheFromBeforeDisks(at: path)
        try db.execute("ALTER TABLE pending_reservations ADD COLUMN destination TEXT NOT NULL DEFAULT 'HDD'")
        let nine = Int(jst("2026-09-20T21:00:00+09:00").timeIntervalSince1970)
        let queuedBeforeKinds = """
        INSERT OR REPLACE INTO pending_reservations
          (id, title, start, duration_sec, repeat_code, bt, service_id, service_name, quality_code, event_id,
           queued_at, problem, target, destination)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        """
        try db.run(queuedBeforeKinds, ["tv|2/1064/12576", "サンプル劇場", .integer(nine), 1800, "1", 2, 1064,
                                       "サンプルテレビ", 240, 12576, .integer(nine - 3600), nil, "tv", "HDD"])
        XCTAssertEqual(try queueColumns(db).count, 14)

        let store = try GuideStore(path: path)
        try db.run(queuedBeforeKinds, ["2/1064/12575", "サンプル番組", .integer(nine), 3600, "1", 2, 1064,
                                       "サンプルテレビ", 240, 12575, .integer(nine - 86_400), nil, "recorder", "HDD"])

        let waiting = try await store.pendingReservations()
        XCTAssertEqual(waiting.map(\.id).sorted(), ["recorder|2/1064/12575", "tv|2/1064/12576"])
        XCTAssertEqual(waiting.map(\.kind), [.recording, .recording])
    }

    // MARK: - a queue from before a reservation said which disk it records to

    /// The statement the versions that knew the device a reservation waits for, and no disk, queue with.
    private static let queuedBeforeDisks = """
    INSERT OR REPLACE INTO pending_reservations
      (id, title, start, duration_sec, repeat_code, bt, service_id, service_name, quality_code, event_id,
       queued_at, problem, target)
    VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
    """

    /// The queue's table as those versions left it: the table from before targets with the device added, as
    /// they added it.
    private func cacheFromBeforeDisks(at path: String, queued rows: [[SqlValue]] = []) throws -> Sqlite {
        let db = try cacheFromBeforeTargets(at: path)
        try db.execute("ALTER TABLE pending_reservations ADD COLUMN target TEXT NOT NULL DEFAULT 'recorder'")
        for row in rows { try db.run(Self.queuedBeforeDisks, row) }
        return db
    }

    private func declaredDisk(_ db: Sqlite) throws -> [String]? {
        try db.query("PRAGMA table_info(pending_reservations)") {
            [$0.string("name"), $0.string("type"), String($0.int("notnull")), $0.string("dflt_value")]
        }.first { $0[0] == "destination" }
    }

    /// The update that has a reservation say which disk it records to meets a queue filled before it, by the
    /// version before or by one from before targets. Every row in it was going to the internal disk, there having
    /// been nothing else it could be sent to, and is read so, the television's as much as the recorder's.
    func testAQueueFromBeforeDisksIsTheInternalDisksRowForRow() async throws {
        let nine = Int(jst("2026-09-20T21:00:00+09:00").timeIntervalSince1970)
        let recorders: [SqlValue] = ["2/1064/12575", "サンプル番組", .integer(nine), 3600, "1", 2, 1064, "サンプルテレビ",
                                     240, 12575, .integer(nine - 86_400), nil]
        let televisions: [SqlValue] = ["tv|2/1064/12576", "サンプル劇場", .integer(nine + 3600), 1800, "1", 2, 1064,
                                       "サンプルテレビ", 240, 12576, .integer(nine - 3600), nil]
        let beforeDisks = temporaryPath()
        let withTargets = try cacheFromBeforeDisks(at: beforeDisks, queued: [recorders + ["recorder"],
                                                                             televisions + ["tv"]])
        XCTAssertEqual(try queueColumns(withTargets).count, 13)
        let beforeTargets = temporaryPath()
        let withoutTargets = try cacheFromBeforeTargets(at: beforeTargets, queued: [recorders])

        for (what, path, db, rows) in [("the version before", beforeDisks, withTargets, 2),
                                       ("from before targets", beforeTargets, withoutTargets, 1)] {
            let store = try GuideStore(path: path)
            let waiting = try await store.pendingReservations()
            XCTAssertEqual(waiting.count, rows, what)
            XCTAssertEqual(waiting.map(\.request.destination), Array(repeating: "HDD", count: rows), what)
            XCTAssertEqual(try declaredDisk(db), ["destination", "TEXT", "1", "'HDD'"], what)
        }
    }

    /// A row keeps the disk it was queued for, so that it is sent there. Going back to the version before, whose
    /// statement names the columns it knows and still runs, under the name that version has for the recorder's: what
    /// it queues is the internal disk's, and its queueing of a programme this version queued for the USB disk puts that
    /// reservation on the internal disk, in the one row, once this version opens the cache again.
    func testAWaitingRowKeepsItsDisk() async throws {
        let path = temporaryPath()
        let store = try GuideStore(path: path)
        var usb = pending()
        usb.request.destination = "USBHDD"
        let own = pending("サンプル紀行", eventID: 0x3120, start: Date(timeIntervalSince1970: 1_790_003_600))
        try await store.queue(usb)
        try await store.queue(own)

        expectEqual(try await store.pendingReservations(), [usb, own])

        let db = try Sqlite(path: path)
        let r = usb.request
        try db.run(Self.queuedBeforeDisks, ["2/1064/12575", .text(r.title), .integer(Int(r.start.timeIntervalSince1970)),
                                           .integer(r.durationSec), .text(r.repeatCode), .integer(r.broadcastingType),
                                           .integer(r.serviceID), .text(usb.serviceName), .integer(r.qualityCode),
                                           SqlValue(r.eventID), .integer(Int(usb.queuedAt.timeIntervalSince1970)),
                                           nil, "recorder"])
        let waiting = try await GuideStore(path: path).pendingReservations()
        XCTAssertEqual(waiting.map(\.id), [usb.id, own.id])
        XCTAssertEqual(waiting.map(\.request.destination), ["HDD", "HDD"])
    }

    /// A cache that lacks nothing is every opening but one, and is opened with nothing held: the overnight run
    /// can be storing a guide in it as the app is opened in the morning, and an opening that had to wait for
    /// that write would fail when the write outlasted the wait.
    func testACacheThatLacksNothingOpensWithoutWaitingForAnotherWriter() throws {
        let path = temporaryPath()
        _ = try GuideStore(path: path)
        let other = try Sqlite(path: path)
        try other.execute("BEGIN IMMEDIATE")
        defer { try? other.execute("ROLLBACK") }

        let began = Date()
        XCTAssertNoThrow(try GuideStore(path: path))
        // Waiting, it would wait out the whole of the busy timeout: the other connection never lets go.
        XCTAssertLessThan(Date().timeIntervalSince(began), Double(Sqlite.busyTimeoutMilliseconds) / 2000,
                          "it waited for the other connection's write")
    }

    /// The screens and a run with no screen each open the cache, and after an update both can be first: each
    /// looks, finds the column missing and goes to add it. The one that waits for the other's write looks
    /// again once it has its turn. Adding on the strength of its first look, it would be refused a column that
    /// is there by then -- and a cache that fails to open is not opened again for as long as the app runs.
    func testACacheOpenedWhileAnotherConnectionAddsTheColumnWaitsAndOpens() throws {
        let path = temporaryPath()
        let other = Holder(try cacheFromBeforeTargets(at: path))
        try other.db.execute("BEGIN IMMEDIATE")
        try other.db.execute("ALTER TABLE pending_reservations ADD COLUMN target TEXT NOT NULL DEFAULT 'recorder'")
        // Timed from before the other is told when to let go: timed from after, a moment lost in between
        // would be taken from the wait, and the test would fail for a machine that was busy.
        let started = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            try? other.db.execute("COMMIT")
        }

        XCTAssertNoThrow(try GuideStore(path: path))
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 0.2, "it did not wait for the other's write")
        XCTAssertEqual(try queueColumns(other.db).filter { $0 == "target" }.count, 1)
    }

    func testATimeIsCountedFromFourInTheMorning() {
        XCTAssertEqual(GuideStore.dayStartHour, 4)
        XCTAssertEqual(GuideStore.minuteOfTheBroadcastDay("04:00"), 0)
        XCTAssertEqual(GuideStore.minuteOfTheBroadcastDay("19:00"), 15 * 60)
        XCTAssertEqual(GuideStore.minuteOfTheBroadcastDay("01:30"), 21.5 * 60, "after midnight is the day's end")
        XCTAssertNil(GuideStore.minuteOfTheBroadcastDay("25:00"))
        XCTAssertNil(GuideStore.minuteOfTheBroadcastDay("now"))
    }
}
