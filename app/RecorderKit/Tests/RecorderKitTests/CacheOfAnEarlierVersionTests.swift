import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// A cache an earlier version made, opened by this one: what waits in it can be read, marked and taken out, and the
/// recordings' texts are found, though that version kept the recorder's rows with no device in front of their keys.
/// The reader's reservations are nowhere else, and a cache that fails to open is not opened again for as long as the
/// app runs.
final class CacheOfAnEarlierVersionTests: XCTestCase {
    /// The disk of the text kept for a USB disk's recording.
    private static let disk = RecorderDisk(destination: RecorderDisk.usbID, name: "作り物の USB", mounted: true,
                                           freeMB: 1, totalMB: 1, registered: "2026-02-03T04:05:06+0900")
    private static let own = recordedTitle("1001"), second = recordedTitle("1002")
    private static let usb = recordedTitle("1001", readFrom: disk)

    /// The waiting rows as that version kept them, in the order they start, and each as it is known now.
    private static let ids: [(then: String, now: String)] = [
        ("2/1024/1001", "recorder|2/1024/1001"),
        ("2/1025/2027-01-15T19:00:00+09:00", "recorder|2/1025/2027-01-15T19:00:00+09:00"),
        ("2/1024/1003", "recorder|2/1024/1003"),
        ("2/1026/1004", "recorder|2/1026/1004"),
        ("2/1024/1005", "recorder|2/1024/1005"),
        ("2/1027/1006", "recorder|2/1027/1006"),
        ("tv|2/1027/1006", "tv|2/1027/1006"),
        ("tv|viewing|2/1027/1006", "tv|viewing|2/1027/1006"),
    ]

    /// How that version queues: the columns it names, which this version's table still has.
    private static let queued = """
    INSERT OR REPLACE INTO pending_reservations
      (id, title, start, duration_sec, repeat_code, bt, service_id, service_name, quality_code, event_id,
       queued_at, problem, target, destination, kind, hold)
    VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
    """

    private func oldCache(at path: String) throws -> Sqlite {
        let db = try Sqlite(path: path)
        try db.execute(Self.made)
        return db
    }

    private func waiting(_ db: Sqlite) throws -> [String] {
        try db.query("SELECT id FROM pending_reservations ORDER BY start, id") { $0.string("id") }
    }

    private func texts(_ db: Sqlite) throws -> [[String]] {
        try db.query("SELECT id, summary, at, slot FROM title_summaries ORDER BY id") {
            [$0.string("id"), $0.string("summary"), $0.string("at"), $0.string("slot")]
        }
    }

    /// Queues the first row once more as that version does, under the id it had for it.
    private func queueAsBefore(_ db: Sqlite, title: String) throws {
        try db.run(Self.queued, ["2/1024/1001", .text(title), 1_800_003_600, 1800, "1", 2, 1024, "作り物放送", 240,
                                 1001, 1_800_000_000, nil, "recorder", "HDD", "recording", nil])
    }

    /// Every row that waited is read as it was, and the id it is kept under is the id it is known by, which is what
    /// writing a reason on it and taking it out go by: kept under another, a row would be sent and never leave.
    func testEveryWaitingRowIsReadAndKeptUnderTheIDItIsKnownBy() async throws {
        let path = temporaryPath()
        let db = try oldCache(at: path)
        XCTAssertEqual(try waiting(db), Self.ids.map(\.then))

        let store = try GuideStore(path: path)
        let rows = try await store.pendingReservations()

        XCTAssertEqual(Set(rows.map(\.id)), Set(Self.ids.map(\.now)))
        XCTAssertEqual(rows.count, Self.ids.count)
        XCTAssertEqual(try waiting(db), Self.ids.map(\.now), "a row is kept under an id it is not known by")
        XCTAssertEqual(rows.map(\.request.title), ["一", "二", "三", "四", "五", "六", "六", "六"].map { "作り物の番組 " + $0 })
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        XCTAssertEqual(byID["recorder|2/1024/1003"]?.hold, .afterSilence)
        XCTAssertEqual(byID["recorder|2/1026/1004"]?.problem, "作り物の理由で登録できませんでした。")
        XCTAssertEqual(byID["recorder|2/1024/1005"]?.request.destination, RecorderDisk.usbID)
        XCTAssertEqual(byID["tv|viewing|2/1027/1006"]?.kind, .viewing)
        XCTAssertEqual(rows.filter { $0.target == .tv }.count, 2)
    }

    /// A reason is written on each row and taken off again, and each is taken out, one at a time and no other with
    /// it: what the strip, the round that sends and the reader's own delete do to one.
    func testEachRowCanBeGivenAReasonAndTakenOut() async throws {
        let path = temporaryPath()
        _ = try oldCache(at: path)
        let store = try GuideStore(path: path)
        var left = try await store.pendingReservations()
        XCTAssertEqual(left.count, Self.ids.count)

        for row in left {
            try await store.setPendingProblem(row.id, "作り物の理由")
            var now = try await store.pendingReservations()
            XCTAssertEqual(now.first { $0.id == row.id }?.problem, "作り物の理由", row.id)
            XCTAssertEqual(now.filter { $0.problem == "作り物の理由" }.count, 1, row.id)

            try await store.setPendingProblem(row.id, nil)
            now = try await store.pendingReservations()
            XCTAssertNil(try XCTUnwrap(now.first { $0.id == row.id }).problem, row.id)

            try await store.removePending(row.id)
            left.removeAll { $0.id == row.id }
            now = try await store.pendingReservations()
            XCTAssertEqual(Set(now.map(\.id)), Set(left.map(\.id)), "after \(row.id) was taken out")
        }
        XCTAssertEqual(left, [])
    }

    /// The texts are found under the keys the recordings have now, the USB disk's apart from the internal disk's of
    /// the same number, so that none is asked of the recorder again: each costs it a request.
    func testTheTextsAreFoundUnderTodaysKeys() async throws {
        let path = temporaryPath()
        _ = try oldCache(at: path)
        let found = try await GuideStore(path: path)
            .titleSummaries([Self.own.listKey, Self.second.listKey, Self.usb.listKey])
        XCTAssertEqual(found, [Self.own.listKey: "作り物の番組 一 の内容。", Self.second.listKey: "作り物の番組 二 の内容。",
                               Self.usb.listKey: "USB の作り物の番組の内容。"])
    }

    /// Opened again, the cache is as the first opening left it: nothing is put in front of a key twice.
    func testOpeningItAgainChangesNothing() async throws {
        let path = temporaryPath()
        let db = try oldCache(at: path)
        let first = try await GuideStore(path: path).pendingReservations()
        let kept = try texts(db)
        XCTAssertEqual(kept.map { $0[0] }, ["recorder|1001", "recorder|1002", "recorder|2026-02-03T04:05:06+0900|1001"])
        XCTAssertEqual(kept.map { $0[3] }, ["recorder", "recorder", "recorder"])

        let second = try await GuideStore(path: path).pendingReservations()
        XCTAssertEqual(second, first)
        XCTAssertEqual(try waiting(db), Self.ids.map(\.now))
        XCTAssertEqual(try texts(db), kept)
    }

    /// The same reservation, and the same recording's text, kept under both the old key and today's: an earlier
    /// version put back over this one does not see this one's, and writes its own. The cache opens all the same,
    /// with one of each, the one written later. Refused there, it would be closed at every start of the app.
    func testTheSameRowUnderBothKeysOpensAsOne() async throws {
        let path = temporaryPath()
        let db = try oldCache(at: path)
        _ = try GuideStore(path: path)
        try queueAsBefore(db, title: "あとから入れた番組")
        try db.run("INSERT INTO title_summaries (id, summary, at) VALUES ('1001','あとから読んだ内容。','')")
        XCTAssertEqual(try waiting(db).filter { $0.hasSuffix("2/1024/1001") }.count, 2)

        let store = try GuideStore(path: path)
        XCTAssertEqual(try waiting(db), Self.ids.map(\.now))
        let rows = try await store.pendingReservations()
        XCTAssertEqual(rows.first { $0.id == "recorder|2/1024/1001" }?.request.title, "あとから入れた番組")
        XCTAssertEqual(try texts(db).count, 3)
        let found = try await store.titleSummaries([Self.own.listKey, Self.usb.listKey])
        XCTAssertEqual(found, [Self.own.listKey: "あとから読んだ内容。", Self.usb.listKey: "USB の作り物の番組の内容。"])
    }

    /// What an earlier version writes once this one has opened the cache is brought over at the next opening: the
    /// keys are looked at every time, and not once with a mark that it was done.
    func testWhatAnEarlierVersionWritesAfterwardsIsBroughtOverAtTheNextOpening() async throws {
        let path = temporaryPath()
        let store = try GuideStore(path: path)
        let waitingNow = try await store.pendingReservations()
        XCTAssertEqual(waitingNow, [])
        let db = try Sqlite(path: path)
        try queueAsBefore(db, title: "作り物の番組 一")
        try db.run("INSERT OR REPLACE INTO title_summaries (id, summary, at) VALUES ('1002','作り物の内容。','')")

        let reopened = try GuideStore(path: path)
        XCTAssertEqual(try waiting(db), ["recorder|2/1024/1001"])
        let found = try await reopened.titleSummaries([Self.second.listKey])
        XCTAssertEqual(found, [Self.second.listKey: "作り物の内容。"])
        try await reopened.removePending("recorder|2/1024/1001")
        let left = try await reopened.pendingReservations()
        XCTAssertEqual(left, [])
    }

    /// Lets a connection be committed from another thread, which SQLite allows (it is opened fully mutexed).
    private final class Holder: @unchecked Sendable {
        let db: Sqlite
        init(_ db: Sqlite) { self.db = db }
    }

    /// The screens and a run with no screen each open the cache, and after an update both can be first. One finds
    /// the rows under their old keys while the other is bringing them over: it waits for its turn and looks again,
    /// and nothing is put in front of a key a second time. On the strength of its first look it would be.
    func testOpenedWhileAnotherConnectionBringsTheRowsOverItWaitsAndOpens() async throws {
        let path = temporaryPath()
        let other = Holder(try oldCache(at: path))
        // The column is there already, so that what waits is the rows' step and not the columns'.
        try other.db.execute("ALTER TABLE title_summaries ADD COLUMN slot TEXT")
        try other.db.execute("BEGIN IMMEDIATE")
        try other.db.execute("UPDATE title_summaries SET id = 'recorder|' || id, slot = 'recorder'")
        try other.db.execute("UPDATE pending_reservations SET id = 'recorder|' || id WHERE target = 'recorder'")
        // Timed from before the other is told when to let go, as in `GuideStoreTests`.
        let started = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { try? other.db.execute("COMMIT") }

        let store = try GuideStore(path: path)
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 0.2, "it did not wait for the other's write")
        XCTAssertEqual(try waiting(other.db), Self.ids.map(\.now))
        let found = try await store.titleSummaries([Self.own.listKey, Self.usb.listKey])
        XCTAssertEqual(found.count, 2)
    }

    /// The same with nothing staged: two connections open the old cache at once, both do, and it is as one leaves it.
    func testTwoOpeningsAtOnceBothOpen() async throws {
        let path = temporaryPath()
        let db = try oldCache(at: path)
        async let one = Task.detached { try await GuideStore(path: path).pendingReservations() }.value
        async let two = Task.detached { try await GuideStore(path: path).pendingReservations() }.value
        let (first, second) = try await (one, two)
        XCTAssertEqual(first, second)
        XCTAssertEqual(try waiting(db), Self.ids.map(\.now))
        XCTAssertEqual(try texts(db).map { $0[0] },
                       ["recorder|1001", "recorder|1002", "recorder|2026-02-03T04:05:06+0900|1001"])
    }

    /// The whole of a cache the version released as 0.7 made, as SQLite writes one out: its own code queued these rows
    /// and kept these texts, every one of them invented. The moment each text was kept is the one thing changed: an
    /// invented one stands in its place, the same for all three.
    private static let made = """
    PRAGMA foreign_keys=OFF;
    BEGIN TRANSACTION;
    CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT);
    INSERT INTO meta VALUES('schema_version','1');
    INSERT INTO meta VALUES('search_text_version','2');
    INSERT INTO meta VALUES('blank_summaries_cleared','1');
    CREATE TABLE channel_prefs (
      bt TEXT NOT NULL, service_id INTEGER NOT NULL, hidden INTEGER NOT NULL DEFAULT 0, position INTEGER,
      PRIMARY KEY (bt, service_id));
    CREATE TABLE title_summaries (id TEXT PRIMARY KEY, summary TEXT NOT NULL, at TEXT NOT NULL);
    INSERT INTO title_summaries VALUES('1001','作り物の番組 一 の内容。','2027-01-15T12:00:00+09:00');
    INSERT INTO title_summaries VALUES('1002','作り物の番組 二 の内容。','2027-01-15T12:00:00+09:00');
    INSERT INTO title_summaries VALUES('2026-02-03T04:05:06+0900|1001','USB の作り物の番組の内容。','2027-01-15T12:00:00+09:00');
    CREATE TABLE pending_reservations (
      id TEXT PRIMARY KEY, title TEXT NOT NULL, start INTEGER NOT NULL, duration_sec INTEGER NOT NULL,
      repeat_code TEXT NOT NULL, bt INTEGER NOT NULL, service_id INTEGER NOT NULL, service_name TEXT NOT NULL,
      quality_code INTEGER NOT NULL, event_id INTEGER, queued_at INTEGER NOT NULL, problem TEXT, target TEXT NOT NULL DEFAULT 'recorder', destination TEXT NOT NULL DEFAULT 'HDD', kind TEXT NOT NULL DEFAULT 'recording', hold TEXT);
    INSERT INTO pending_reservations VALUES('2/1024/1001','作り物の番組 一',1800003600,1800,'1',2,1024,'作り物放送',240,1001,1800000000,NULL,'recorder','HDD','recording',NULL);
    INSERT INTO pending_reservations VALUES('2/1025/2027-01-15T19:00:00+09:00','作り物の番組 二',1800007200,1800,'1',2,1025,'作り物テレビ',240,NULL,1800000000,NULL,'recorder','HDD','recording',NULL);
    INSERT INTO pending_reservations VALUES('2/1024/1003','作り物の番組 三',1800010800,1800,'1',2,1024,'作り物放送',240,1003,1800000000,'予約の登録中にレコーダーの応答がなくなりました。届いている場合もあるため、自動では送り直しません。予約一覧で確かめ、届いていなければ「もう一度送る」を選んでください。','recorder','HDD','recording','after_silence');
    INSERT INTO pending_reservations VALUES('2/1026/1004','作り物の番組 四',1800014400,1800,'1',2,1026,'作り物チャンネル',240,1004,1800000000,'作り物の理由で登録できませんでした。','recorder','HDD','recording',NULL);
    INSERT INTO pending_reservations VALUES('2/1024/1005','作り物の番組 五',1800018000,1800,'1',2,1024,'作り物放送',240,1005,1800000000,NULL,'recorder','USBHDD','recording',NULL);
    INSERT INTO pending_reservations VALUES('2/1027/1006','作り物の番組 六',1800021600,1800,'1',2,1027,'作り物ネット',240,1006,1800000000,NULL,'recorder','HDD','recording',NULL);
    INSERT INTO pending_reservations VALUES('tv|2/1027/1006','作り物の番組 六',1800021600,1800,'1',2,1027,'作り物ネット',240,1006,1800000000,NULL,'tv','HDD','recording',NULL);
    INSERT INTO pending_reservations VALUES('tv|viewing|2/1027/1006','作り物の番組 六',1800021600,1800,'1',2,1027,'作り物ネット',240,1006,1800000000,NULL,'tv','HDD','viewing',NULL);
    CREATE TABLE channels (
      bt TEXT NOT NULL, service_id INTEGER NOT NULL, name TEXT NOT NULL, sort INTEGER NOT NULL,
      PRIMARY KEY (bt, service_id));
    CREATE TABLE programs (
      bt TEXT NOT NULL, service_id INTEGER NOT NULL, event_id INTEGER NOT NULL,
      start INTEGER NOT NULL, end INTEGER NOT NULL,
      title TEXT, description TEXT, extended TEXT, genre1 INTEGER, genre2 INTEGER, genres TEXT,
      copy_control INTEGER, parental INTEGER, ref_service_id INTEGER, ref_event_id INTEGER,
      search_text TEXT,
      PRIMARY KEY (bt, service_id, event_id, start));
    CREATE TABLE logos (
      bt TEXT NOT NULL, service_id INTEGER NOT NULL, channel_no INTEGER NOT NULL, png BLOB NOT NULL,
      PRIMARY KEY (bt, service_id));
    CREATE INDEX ix_programs_time ON programs (bt, service_id, start);
    CREATE INDEX ix_programs_start ON programs (bt, start);
    CREATE INDEX ix_programs_ref ON programs (bt, ref_event_id);
    COMMIT;
    """
}
