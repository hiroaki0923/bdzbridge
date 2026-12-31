import Foundation
import Observation
import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// The search window: programmes, reservations and recordings found by one word, and the guide's by a genre.
final class SearchWindowTests: WindowTestCase {
    @MainActor
    func testTheSearchFindsProgrammesReservationsAndRecordings() async throws {
        let app = await demo()
        let today = await until(app.guide().read) { $0.shows == .programmes }
        let search = await app.search()
        let blank = await search.read()
        XCTAssertEqual(blank.shows, .scopeExplained, "the scopes are on the screen from the start")
        XCTAssertEqual(blank.said.title, "番組表を検索")
        XCTAssertEqual(blank.scopes.map(\.label), ["番組表", "予約", "録画"])
        // The code a chip hands back is its scope's raw value, which the screen marks the chosen one by.
        XCTAssertEqual(blank.scopes.map(\.code), [SearchScope.guide, .reservations, .recordings].map(\.rawValue))
        XCTAssertEqual(blank.scope, .guide)
        XCTAssertEqual(blank.prompt, "番組名・出演者・番組内容")

        // A programme still to come, looked for by its own title.
        let coming = try XCTUnwrap(today.programmes.last)
        await search.shown(true)
        await search.type(coming.title)
        let found = await until(search.read) { $0.shows == .results }
        XCTAssertTrue(found.countLine.hasPrefix("番組表 "), found.countLine)
        XCTAssertTrue(found.programmes.contains { $0.row.title == coming.title })
        XCTAssertTrue(found.programmes.allSatisfy { $0.day.contains("(") }, "each says its day")
        XCTAssertTrue(found.reservations.isEmpty && found.recordings.isEmpty, "only the scope's rows")
        let hit = try XCTUnwrap(found.programmes.first)
        let opening = await search.openProgramme(hit.row.id)
        let sheet = try XCTUnwrap(opening)
        let opened = await sheet.read()
        XCTAssertEqual(opened.title, hit.row.title)
        XCTAssertEqual(opened.starts, hit.row.dated, "the row says what the sheet says, so nothing swaps")
        XCTAssertTrue(hit.row.dated.contains("("), "a day, not the time alone")
        await sheet.closed()

        // The recordings: read as the scope is turned to, and narrowed by the words in the box.
        await search.type("")
        await search.chooseScope("recordings")
        let explained = await until(search.read) { $0.scope == .recordings }
        XCTAssertEqual(explained.shows, .scopeExplained)
        XCTAssertEqual(explained.said.title, "録画を検索")
        let titles = await until(await app.recordings().read) { !$0.rows.isEmpty }
        let recording = try XCTUnwrap(titles.rows.first)
        await search.type(recording.title)
        let recorded = await until(search.read) { $0.shows == .results && !$0.recordings.isEmpty }
        XCTAssertTrue(recorded.recordings.contains { $0.id == recording.id })
        XCTAssertEqual(recorded.countLine, "録画 \(recorded.recordings.count) 件", "the rows are the ones counted")
        XCTAssertLessThan(recorded.recordings.count, titles.rows.count, "the words narrowed nothing")
        let openingTitle = await search.openRecording(recording.id)
        let titleSheet = try XCTUnwrap(openingTitle)
        await titleSheet.closed()

        // The reservations the same way.
        await search.type("")
        await search.chooseScope("reservations")
        let listed = await until(await app.reservations().read) { !$0.sections.isEmpty }
        let reservation = try XCTUnwrap(listed.sections.first?.rows.first)
        await search.type(reservation.title)
        let reserved = await until(search.read) { $0.shows == .results && !$0.reservations.isEmpty }
        let foundReservation = try XCTUnwrap(reserved.reservations.first { $0.id == reservation.id })
        XCTAssertEqual(reserved.countLine, "予約 \(reserved.reservations.count) 件", "the rows are the ones counted")
        XCTAssertLessThan(reserved.reservations.count, listed.sections.flatMap(\.rows).count, "the words narrowed nothing")
        XCTAssertTrue(foundReservation.time.contains("(") && foundReservation.time.hasSuffix(reservation.time),
                      "found away from the days' headings, it says its day: \(foundReservation.time)")
        let openingReservation = await search.openReservation(reservation.id)
        let reservationSheet = try XCTUnwrap(openingReservation)
        await reservationSheet.closed()

        // Words nothing has.
        await search.type("どこにもない言葉")
        let nothing = await until(search.read) { $0.shows == .nothingFound }
        XCTAssertTrue(nothing.said.detail.contains("どこにもない言葉"))
        XCTAssertEqual(nothing.countLine, "")

        // With the screen gone the guide is searched no more: the words wait for it to come back.
        await search.chooseScope("guide")
        _ = await until(search.read) { $0.shows == .nothingFound || $0.shows == .waiting }
        await search.shown(false)
        await search.type(coming.title)
        // Another search, on screen, that the same words are typed in after: once it shows what they find, this one,
        // were it to search, would have as well.
        let onScreen = await app.search()
        await onScreen.shown(true)
        await onScreen.chooseScope("guide")
        await onScreen.type(coming.title)
        _ = await until(onScreen.read) { $0.shows == .results }
        await onScreen.shown(false)
        await aThousandTurns()
        let away = await search.read()
        XCTAssertEqual(away.shows, .waiting)
        await search.shown(true)
        _ = await until(search.read) { $0.shows == .results }
        await search.shown(false)
    }

    /// The genre's chip and its menu, a genre alone listed and read on to its end, and neither in another scope.
    @MainActor
    func testAGenreIsPickedAndItsListReadOn() async throws {
        let app = await demo()
        _ = await until(app.guide().read) { $0.shows == .programmes }
        let search = SearchWindow(app.model, clock: app.clock, pageSize: 20)
        await search.shown(true)
        let offered = await until(search.read) { !$0.genres.isEmpty }
        XCTAssertEqual(offered.genres.first?.label, "すべて")
        XCTAssertEqual(offered.genres.first?.code, "")
        XCTAssertEqual(offered.genre, "", "the code of the one ticked")
        XCTAssertEqual(offered.genreHeading, "番組表のジャンル")
        XCTAssertEqual(offered.genreLabel, "ジャンル")
        XCTAssertFalse(offered.genrePicked)
        XCTAssertEqual(offered.shows, .scopeExplained)
        XCTAssertTrue(offered.said.detail.contains("ジャンル"))

        // News, which the demo's stations have more of than these short pages hold.
        let news = try XCTUnwrap(offered.genres.first { $0.label == "ニュース／報道" })
        await search.chooseGenre(news.code)
        var listed = await until(search.read) { $0.shows == .results }
        XCTAssertEqual(listed.genre, news.code)
        XCTAssertEqual(listed.genreLabel, news.label)
        XCTAssertTrue(listed.genrePicked)
        XCTAssertEqual(listed.moreLine, "")
        XCTAssertTrue(listed.programmes.allSatisfy { !$0.hasSnippet && $0.row.genre == news.label })
        XCTAssertFalse(listed.nextPage.isEmpty, "set up wrong: the demo's news fits in one page")
        var pages = 1
        while !listed.nextPage.isEmpty, pages < 20 {
            let before = listed
            await search.readOn()
            listed = await until(search.read) { $0.nextPage != before.nextPage }
            XCTAssertGreaterThan(listed.programmes.count, before.programmes.count)
            pages += 1
        }
        XCTAssertEqual(listed.nextPage, "")
        XCTAssertEqual(Set(listed.programmes.map(\.row.id)).count, listed.programmes.count, "a key twice in one list")
        XCTAssertEqual(listed.countLine, "番組表 \(listed.programmes.count) 件", "the rows are the ones counted")

        await search.chooseScope("recordings")
        let elsewhere = await until(search.read) { $0.scope == .recordings }
        XCTAssertTrue(elsewhere.genres.isEmpty)
        XCTAssertEqual(elsewhere.shows, .scopeExplained)
        XCTAssertEqual(elsewhere.nextPage, "")

        await search.chooseScope("guide")
        await search.type("どこにもない言葉")
        let nothing = await until(search.read) { $0.shows == .nothingFound }
        XCTAssertTrue(nothing.said.detail.contains(news.label), "the genre is not named among why nothing was found")
        await search.type("")
        await search.chooseGenre("")
        let blank = await until(search.read) { $0.shows == .scopeExplained }
        XCTAssertFalse(blank.genrePicked)
        await search.shown(false)
    }
}
