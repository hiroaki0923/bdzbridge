import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The television's guide, as the helper hands it over, turned into what the recorder's files decode to. What the
/// helper answers is its samples (`HelperSamples`, docs/port/helper.json), which its own tests make from their
/// invented inputs; what it never gives is written here. Nothing here came from a television.
final class TVGuideDecoderTests: XCTestCase {
    private func data(_ object: Any) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }

    /// The television's channels, as the helper's sample lists them.
    private func channels() throws -> [TVGuideDecoder.Channel] {
        try TVGuideDecoder.decodeChannels(HelperSamples.answer("channels").body)
    }

    /// The rows of the helper's sample of a type's guide.
    private func rows() throws -> [[String: Any]] {
        try HelperSamples.body("guide").dictionaries("programs")
    }

    func testChannelsComeOutByTypeAndServiceIDWithWhatTheTelevisionSaid() throws {
        let decoded = try channels()
        XCTAssertEqual(decoded.map(\.serviceID), [101, 1024, 1025, 1032])
        XCTAssertEqual(decoded[0].name, "")
        XCTAssertEqual(decoded[0].channelNo, 101)
        XCTAssertFalse(decoded[0].browsable)
        XCTAssertFalse(decoded[0].hasPrograms)
        XCTAssertEqual(decoded[1].originalNetworkID, 32736)
    }

    func testAGuideRowBecomesTheProgrammeTheRecorderWouldGive() throws {
        let services = try TVGuideDecoder.decodeGuide(HelperSamples.answer("guide").body, channels: channels())
        XCTAssertEqual(services.map(\.serviceID), [1024, 1025], "a channel with no programme is left out")
        XCTAssertEqual(services[0].name, "サンプル第一テレビ")
        let program = try XCTUnwrap(services[0].programs.first)
        XCTAssertEqual(program.eventID, 4660)
        XCTAssertEqual(program.start, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(program.durationSec, 3600)
        XCTAssertEqual(program.title, "[字]ニュース[再]")
        XCTAssertEqual(program.summary, "きょうの出来事")
        XCTAssertEqual(program.extended, "出演 ほか")
        XCTAssertEqual(program.genres, [Genre(level1: 0, level2: 1), Genre(level1: 0xB, level2: 5)])
        XCTAssertEqual(program.parentalRating, 15)
        XCTAssertEqual(program.copyControl, 0)
        XCTAssertFalse(program.isReference)
    }

    func testASubChannelsCopyOfItsParentBecomesAReference() throws {
        let rows = try self.rows()
        let row = try XCTUnwrap(rows.first { $0.int("sid") == 1025 })
        let program = try XCTUnwrap(TVGuideDecoder.decodeProgram(row))
        XCTAssertTrue(program.isReference)
        XCTAssertEqual(program.referenceServiceID, 1024)
        XCTAssertEqual(program.referenceEventID, 4660)
        XCTAssertEqual(program.title, "")
        // The parent lists its siblings and is not a reference to itself.
        let parent = try XCTUnwrap(rows.first { $0.int("sid") == 1024 && $0.int("eid") == 4660 })
        XCTAssertFalse(try XCTUnwrap(TVGuideDecoder.decodeProgram(parent)).isReference)
    }

    func testTheLongDescriptionIsTakenWhenThereIsNoTail() throws {
        let row = try XCTUnwrap(rows().first { $0.int("eid") == 4661 })
        XCTAssertEqual(try XCTUnwrap(TVGuideDecoder.decodeProgram(row)).extended, "全文")
        XCTAssertNil(TVGuideDecoder.decodeProgram(["sid": 1, "eid": 2, "startMs": 0]))
    }

    /// The helper serves a programme the television's store has no event ID for (internal_provider_flag3), without
    /// one; the cache keeps a programme by its event ID, and the row is left out. Pinned as it stands.
    func testARowTheHelperServesWithNoEventIDIsLeftOut() throws {
        let unnumbered = try rows().filter { $0["eid"] == nil }
        XCTAssertEqual(unnumbered.map { $0.string("title") }, ["おしらせ"], "set up wrong: the sample changed")
        XCTAssertNil(TVGuideDecoder.decodeProgram(unnumbered[0]))
        let services = try TVGuideDecoder.decodeGuide(HelperSamples.answer("guide").body, channels: channels())
        XCTAssertEqual(services.first { $0.serviceID == 1024 }?.programs.map(\.eventID), [4660, 4661])
    }

    func testRatings() {
        XCTAssertEqual(TVGuideDecoder.rating("com.sony.dtv/ISDB/ISDB_NONE"), 0)
        XCTAssertEqual(TVGuideDecoder.rating("com.android.tv/ISDB/ISDB_15"), 15)
        XCTAssertEqual(TVGuideDecoder.rating(nil), 0)
        XCTAssertEqual(TVGuideDecoder.rating("x"), 0)
    }

    func testGenresAsAndroidSpellsThem() {
        XCTAssertEqual(TVGenres.labels("news:regular/general,drama:other"), ["news:regular/general", "drama:other"])
        XCTAssertEqual(TVGenres.labels("cs-movie\",japanese movies:period dramas"), ["cs-movie,japanese movies:period dramas"])
        XCTAssertEqual(TVGenres.labels("hobby/education:japanese chess (shogi) and \"\"go\"\""),
                       ["hobby/education:japanese chess (shogi) and \"go\""])
        XCTAssertEqual(TVGenres.labels(""), [])
        XCTAssertEqual(TVGenres.decode("information/tabloid show:shopping/mail-order business"), [Genre(code: 0x24)])
        XCTAssertEqual(TVGenres.decode("drama:other"), [Genre(code: 0x3F)])
        XCTAssertEqual(TVGenres.decode("hobby/education:educational problem"), [Genre(code: 0xAC)])
        XCTAssertEqual(TVGenres.decode("weal:audio descriptions"), [Genre(code: 0xB6)])
        XCTAssertEqual(TVGenres.decode("cs-sports:american football"), [Genre(code: 0xE1)])
        XCTAssertEqual(TVGenres.decode("other"), [Genre(code: 0xFF)])
        // An unknown sub-genre of a known level is that level's "other"; an unknown level is nothing.
        XCTAssertEqual(TVGenres.decode("music:kazoo"), [Genre(code: 0x4F)])
        XCTAssertEqual(TVGenres.decode("podcast:x"), [])
    }

    /// The helper serves what the store gives as a channel's logo, and a logo that is not a PNG is passed over.
    func testLogosAreKeyedByTheChannelsNumbers() throws {
        let logos = try TVGuideDecoder.decodeLogos(HelperSamples.answer("logos").body, channels: channels())
        XCTAssertEqual(logos.map(\.serviceID), [1024, 1032])
        XCTAssertEqual(logos.map(\.channelNo), [11, 21])
    }

    func testAnAnswerOfAnotherShapeIsRefused() {
        XCTAssertThrowsError(try TVGuideDecoder.decodeChannels(Data("[]".utf8)))
        XCTAssertThrowsError(try TVGuideDecoder.decodeGuide(data(["programs": []]), channels: []))
    }
}
