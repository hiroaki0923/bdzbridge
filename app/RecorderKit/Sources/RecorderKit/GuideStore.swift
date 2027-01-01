import Foundation

/// One channel as the cache holds it, in the user's order with its logo attached.
public struct Channel: Sendable, Equatable, Identifiable {
    public var broadcasting: String
    public var serviceID: Int
    public var name: String
    /// The order of the device that gave the guide.
    public var sort: Int
    public var hidden: Bool
    /// Where the user moved it, if they did.
    public var position: Int?
    public var logo: Data?

    public var id: String { "\(broadcasting)-\(serviceID)" }
}

/// A programme from the cache: the channel's name filled in, and a sub-channel reference resolved to the text
/// of the programme it points at.
public struct GuideProgramRow: Sendable, Hashable, Identifiable {
    public var broadcasting: String
    public var serviceID: Int
    public var serviceName: String
    public var eventID: Int
    public var start: Date
    public var end: Date
    public var title: String
    public var summary: String
    public var extended: String
    public var genres: [Genre]
    public var copyControl: Int
    public var parental: Int
    public var isReference: Bool
    public var referenceServiceID: Int?
    public var referenceEventID: Int?

    public var id: String { "\(broadcasting)-\(serviceID)-\(eventID)-\(Int(start.timeIntervalSince1970))" }
    public var durationSec: Int { Int(end.timeIntervalSince(start)) }
    public var genre: Genre? { genres.first }

    /// On the air at `now`: begun, and not over. The one rule the guide marks a programme on the air by and the
    /// television is switched to one by (`TVDriver.whyNot(tuningTo:now:)`), so that what is offered as on the air
    /// is what is taken as on the air.
    public func isOnAir(at now: Date) -> Bool { start <= now && now < end }
}

/// Which part of a programme a search found its words in. Results come best first: a programme named for
/// what was looked for, then one whose description mentions it, then one that has it only in its details,
/// which is where the cast is listed. With several words, a programme ranks by the one found furthest down.
public enum SearchMatch: Int, Sendable, Comparable {
    case title, summary, extended

    public static func < (lhs: SearchMatch, rhs: SearchMatch) -> Bool { lhs.rawValue < rhs.rawValue }
}

public struct GuideSearchHit: Sendable, Hashable, Identifiable {
    public var program: GuideProgramRow
    public var match: SearchMatch
    /// For a programme found only in its details, the words around what was found: the row shows the title
    /// and the description, and neither would say why the programme is there.
    public var snippet: Search.Snippet?

    public var id: String { program.id }

    init(program: GuideProgramRow, match: SearchMatch, snippet: Search.Snippet? = nil) {
        self.program = program
        self.match = match
        self.snippet = snippet
    }

    /// A programme listed by its genre alone: found by no words, so with none to rank it by or to show.
    public init(listed program: GuideProgramRow) {
        self.init(program: program, match: .title)
    }
}

public struct GuideSearchResults: Sendable, Hashable {
    public var hits: [GuideSearchHit]
    /// More programmes matched than were given back, so the reader should narrow the words rather than
    /// take the list for all there is.
    public var more: Bool

    public init(hits: [GuideSearchHit] = [], more: Bool = false) {
        self.hits = hits
        self.more = more
    }
}

/// A page of the programmes of one genre (`GuideStore.page(ofGenre:since:limit:offset:)`), and how many there are in
/// all, this page's among them.
public struct GuideGenrePage: Sendable, Hashable {
    public var programs: [GuideProgramRow]
    public var total: Int
}

public struct GuideCounts: Sendable, Equatable {
    public var channels: Int
    public var programs: Int
    /// When this broadcasting type was last refreshed, as the recorder's local time.
    public var refreshed: String?
    /// When the device last answered for this broadcasting type, with its guide or with none to give: the
    /// same as `refreshed` for a type it has, and the only mark on one it does not. What decides whether a
    /// type is fetched again. Nil in a cache written before this was kept, where `refreshed` stands in.
    public var checked: String?
    /// Which of the household's devices this type's rows came from, as the write that put them in said
    /// (`GuideStore.replace`). The first recorder where nothing says: in a cache written before this was kept,
    /// which only that one had filled, and for a type nothing has been written of.
    public var givenBy: DeviceSlot = .recorder

    /// When this broadcasting type was last asked for and answered, as a date.
    public var lastAnswered: Date? { (checked ?? refreshed).flatMap(RecorderTime.parse) }

    /// Whether this is a type `device` has given: the cache holds channels of it, as that device's. What a
    /// device is known to give a guide by, where an answer of its own does not say: a 4K file refused
    /// (`GuideRefresh`), a type it has none of (`GuideStore.noteNoGuide`).
    func given(by device: DeviceSlot) -> Bool { channels > 0 && givenBy == device }
}

/// Thrown by a write of the guide that says which recorder it was fetched from (`GuideStore.replace`,
/// `noteNoGuide`, `replaceLogos`), when the cache is another recorder's: nothing was written.
struct CacheIsAnothers: Error, Equatable {}

/// The guide cache on the device: channels, programmes, station logos, and which channels the user hides or
/// reorders. The cache tables are disposable and are rebuilt when the schema changes; the user's own
/// preferences survive that.
public actor GuideStore {
    static let currentSchemaVersion = "1"

    /// What `programs.search_text` is made of. When that changes, a cache written the old way is brought up to
    /// date where it is, by `updateSearchText`, rather than by a new schema version: that would throw the guide
    /// away, and away from home it cannot be fetched again. 2 added the details and separated the fields.
    static let currentSearchTextVersion = "2"

    private let db: Sqlite
    /// Set once the search text is known to be current, so that a search does not ask the database each time.
    private var searchTextIsCurrent = false

    private static let schema = """
    CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT);
    CREATE TABLE IF NOT EXISTS channels (
      bt TEXT NOT NULL, service_id INTEGER NOT NULL, name TEXT NOT NULL, sort INTEGER NOT NULL,
      PRIMARY KEY (bt, service_id));
    CREATE TABLE IF NOT EXISTS programs (
      bt TEXT NOT NULL, service_id INTEGER NOT NULL, event_id INTEGER NOT NULL,
      start INTEGER NOT NULL, end INTEGER NOT NULL,
      title TEXT, description TEXT, extended TEXT, genre1 INTEGER, genre2 INTEGER, genres TEXT,
      copy_control INTEGER, parental INTEGER, ref_service_id INTEGER, ref_event_id INTEGER,
      search_text TEXT,
      PRIMARY KEY (bt, service_id, event_id, start));
    CREATE TABLE IF NOT EXISTS logos (
      bt TEXT NOT NULL, service_id INTEGER NOT NULL, channel_no INTEGER NOT NULL, png BLOB NOT NULL,
      PRIMARY KEY (bt, service_id));
    CREATE TABLE IF NOT EXISTS channel_prefs (
      bt TEXT NOT NULL, service_id INTEGER NOT NULL, hidden INTEGER NOT NULL DEFAULT 0, position INTEGER,
      PRIMARY KEY (bt, service_id));
    CREATE TABLE IF NOT EXISTS title_summaries (id TEXT PRIMARY KEY, summary TEXT NOT NULL, at TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS pending_reservations (
      id TEXT PRIMARY KEY, title TEXT NOT NULL, start INTEGER NOT NULL, duration_sec INTEGER NOT NULL,
      repeat_code TEXT NOT NULL, bt INTEGER NOT NULL, service_id INTEGER NOT NULL, service_name TEXT NOT NULL,
      quality_code INTEGER NOT NULL, event_id INTEGER, queued_at INTEGER NOT NULL, problem TEXT);
    CREATE INDEX IF NOT EXISTS ix_programs_time ON programs (bt, service_id, start);
    CREATE INDEX IF NOT EXISTS ix_programs_start ON programs (bt, start);
    CREATE INDEX IF NOT EXISTS ix_programs_ref ON programs (bt, ref_event_id);
    """

    /// `busyTimeoutMilliseconds` is how long a write waits for another connection's to finish before it fails:
    /// five seconds, which only a test that holds the lock on purpose has reason to shorten.
    public init(path: String, busyTimeoutMilliseconds: Int32 = 5000) throws {
        try self.init(path: path, schemaVersion: Self.currentSchemaVersion,
                      busyTimeoutMilliseconds: busyTimeoutMilliseconds)
    }

    init(path: String, schemaVersion: String, busyTimeoutMilliseconds: Int32 = 5000) throws {
        let db = try Sqlite(path: path, busyTimeoutMilliseconds: busyTimeoutMilliseconds)
        try db.execute(Self.schema)
        let stored = try db.query("SELECT value FROM meta WHERE key='schema_version'") { $0.string("value") }.first
        if stored != schemaVersion {
            // the guide is a cache and can be fetched again; what the user set is not thrown away
            try db.execute("""
            DROP TABLE IF EXISTS programs;
            DROP TABLE IF EXISTS channels;
            DROP TABLE IF EXISTS logos;
            """)
            try Self.takeOffTheMarks(of: .allBut([]), rowsToo: true, in: db)
            try db.execute(Self.schema)
            try db.run("INSERT OR REPLACE INTO meta (key, value) VALUES ('schema_version', ?)",
                       [.text(schemaVersion)])
            // Nothing is left to bring up to date, and what `replace` writes from here on is current.
            try db.run("INSERT OR REPLACE INTO meta (key, value) VALUES ('search_text_version', ?)",
                       [.text(Self.currentSearchTextVersion)])
        }
        try Self.addColumnsTheTablesLack(db)
        try Self.bringTheRowsToTheirKeysOfToday(db)
        try Self.bringTheHeldRowsToTodaysWords(db)
        // An earlier build kept a failed read as an empty text, so an empty row from before may be a failure
        // rather than a recording with no text. Those are thrown away once and asked about again at the next
        // scan; an empty text read since is a real answer. A schema change does not rebuild the summaries.
        if try db.count("SELECT COUNT(*) FROM meta WHERE key='blank_summaries_cleared'") == 0 {
            try db.transaction {
                try db.run("DELETE FROM title_summaries WHERE summary=''")
                try db.run("INSERT OR REPLACE INTO meta (key, value) VALUES ('blank_summaries_cleared', '1')")
            }
        }
        self.db = db
    }

    /// The columns the queue's table and the recordings' texts' have gained since they were first made. Neither
    /// table is ever dropped -- the one is the reader's own, the other slow to gather -- so `CREATE TABLE IF NOT
    /// EXISTS` gives one made by an earlier version nothing: they are added. A table made today gets them the same
    /// way, so that there is one path and every cache has been down it. An earlier version names the columns it
    /// knows, and goes on writing a table that has more.
    ///
    /// Each default of the queue's is what a row from before the column was going to be: for the first recorder,
    /// the only device there was then (`DeviceSlot.recorder`), to its own disk, and a recording, as nothing else could
    /// be asked for then. A row from before the hold was kept is held for what the words on it say, once, as the column
    /// is added (`recogniseTheReleasedHolds`). A text's slot has no default: a text with none is one an earlier version
    /// wrote, under the key it had then, which is how it is known (`bringTheRowsToTheirKeysOfToday`).
    private static let columnsGained = [
        (table: "pending_reservations", name: "target",
         declaration: "TEXT NOT NULL DEFAULT '\(DeviceSlot.recorder.rawValue)'"),
        (table: "pending_reservations", name: "destination",
         declaration: "TEXT NOT NULL DEFAULT '\(RecorderDisk.internalID)'"),
        (table: "pending_reservations", name: "kind",
         declaration: "TEXT NOT NULL DEFAULT '\(Reservation.Kind.recording.rawValue)'"),
        (table: "pending_reservations", name: "hold", declaration: "TEXT"),
        (table: "title_summaries", name: "slot", declaration: "TEXT"),
    ]

    private static func columnsLacking(_ db: Sqlite) throws -> [(table: String, name: String, declaration: String)] {
        try columnsGained.filter { column in
            try !db.query("PRAGMA table_info(\(column.table))") { $0.string("name") }.contains(column.name)
        }
    }

    /// Adds them where they are missing. Looked for first with nothing held, which settles every opening but
    /// the first after an update: holding the write for the look would have every opening wait behind
    /// whoever is writing -- the overnight run storing a guide -- and fail once that outlasts the wait. Looked
    /// for again once the write is held: the screens and a run with no screen each open the cache, both can
    /// find a column missing, and the second to add it would be refused one that is there by then.
    private static func addColumnsTheTablesLack(_ db: Sqlite) throws {
        guard try !columnsLacking(db).isEmpty else { return }
        try db.transaction {
            let lacking = try columnsLacking(db)
            for column in lacking {
                try db.execute("ALTER TABLE \(column.table) ADD COLUMN \(column.name) \(column.declaration)")
            }
            if lacking.contains(where: { $0.name == "hold" }) { try recogniseTheReleasedHolds(db) }
        }
    }

    /// Has every waiting row and every recording's text kept under the key this version makes for it. The released
    /// builds kept the recorder's with no slot in front. A waiting row is read and sent whatever it is kept under,
    /// but everything done to one goes by its id (`PendingReservation.id`): one kept under another could not be
    /// taken out once it was sent, and would be sent again at every chance. A text under another key would only be
    /// asked of the recorder again.
    ///
    /// Looked for at every opening and not once with a mark: an earlier version put back over this one writes rows
    /// of its own. With nothing held first, and again once the write is held, as the columns are, so that an
    /// opening with nothing to bring over does not wait behind another connection's write.
    ///
    /// A row already under today's key gives way to the one brought to it, which was written later, by a version
    /// that could not see it: a plain `UPDATE` would be refused there, and an opening that throws leaves the app
    /// with no cache until it is started again.
    private static func bringTheRowsToTheirKeysOfToday(_ db: Sqlite) throws {
        let textsFromBefore = "slot IS NULL"
        guard try !waitingRowsUnderAnotherID(db).isEmpty
                || db.count("SELECT COUNT(*) FROM title_summaries WHERE \(textsFromBefore)") > 0 else { return }
        try db.transaction {
            for row in try waitingRowsUnderAnotherID(db) {
                try db.run("UPDATE OR REPLACE pending_reservations SET id = ? WHERE id = ?",
                           [.text(row.todays), .text(row.kept)])
            }
            // The first recorder's, which was the only device whose texts were kept.
            try db.run("UPDATE OR REPLACE title_summaries SET id = ? || id, slot = ? WHERE \(textsFromBefore)",
                       [.text(DeviceSlot.recorder.front), .text(DeviceSlot.recorder.rawValue)])
        }
    }

    /// The waiting rows kept under an id that is not the one this version makes of the row's own columns.
    private static func waitingRowsUnderAnotherID(_ db: Sqlite) throws -> [(kept: String, todays: String)] {
        try db.query("SELECT * FROM pending_reservations") { ($0.string("id"), pendingReservation($0).id) }
            .filter { $0.0 != $0.1 }.map { (kept: $0.0, todays: $0.1) }
    }

    /// The words the released builds wrote on a waiting row for each hold, and the device whose rows they
    /// wrote them on, the first recorder and the first television, a home having had one of each: 0.4 to 0.6, each in
    /// one wording, which no build changed; none before 0.4 wrote any of them. Typed as those builds wrote them, and
    /// not taken from today's sentences, which may be reworded. A television's reason for what a row would stop names
    /// the recordings after these words, and is known by beginning with them (`whole` false).
    private static let releasedHolds: [(hold: PendingReservation.Hold, target: DeviceSlot, words: String,
                                         whole: Bool)] = [
        (.forAnotherRecorder, .recorder,
         "別のレコーダーに切り替わったため、送らずに残しています。「もう一度送る」を選ぶと、いまのレコーダーに送ります。", true),
        (.afterSilence, .recorder,
         "予約の登録中にレコーダーの応答がなくなりました。届いている場合もあるため、自動では送り直しません。"
             + "予約一覧で確かめ、届いていなければ「もう一度送る」を選んでください。", true),
        (.forWhatItWouldStop, .tv, "この予約を入れると、次の予約は録画されません: ", false),
    ]

    /// Gives the rows of a queue from before the hold was kept the hold their words say, as the released builds
    /// wrote them (`releasedHolds`); every other row with a reason is held for a refusal's sentence. Once, in
    /// the turn that adds the column: from then on the hold is written with every sentence.
    private static func recogniseTheReleasedHolds(_ db: Sqlite) throws {
        for held in releasedHolds {
            let words = held.whole ? "problem = ?" : "instr(problem, ?) = 1"
            try db.run("UPDATE pending_reservations SET hold = ? WHERE target = ? AND \(words)",
                       [.text(held.hold.rawValue), .text(held.target.rawValue), .text(held.words)])
        }
    }

    /// Writes today's words (`PendingReservation.Hold.sentence`) on each row held for another recorder or after
    /// silence that says it in other words, as a rewording leaves the rows kept before it: the reader is shown
    /// today's, and what compares a row's reason to a sentence, letter for letter, finds the one it compares
    /// with. A television's reason for what a row would stop names the recordings, and stays as it was written.
    /// A row with no reason is left with none, whatever its hold. Looked for first with nothing held, as the
    /// columns are, so that an opening with nothing to write does not wait behind another connection's write.
    private static func bringTheHeldRowsToTodaysWords(_ db: Sqlite) throws {
        let todays = PendingReservation.Hold.allCases.compactMap { hold in hold.sentence.map { (hold, $0) } }
        let otherwise = "hold = ? AND problem <> '' AND problem <> ?"
        let behind = try todays.contains { hold, words in
            try db.count("SELECT COUNT(*) FROM pending_reservations WHERE \(otherwise)",
                         [.text(hold.rawValue), .text(words)]) > 0
        }
        guard behind else { return }
        try db.transaction {
            for (hold, words) in todays {
                try db.run("UPDATE pending_reservations SET problem = ? WHERE \(otherwise)",
                           [.text(words), .text(hold.rawValue), .text(words)])
            }
        }
    }

    // MARK: - a type's marks

    /// What is kept of one broadcasting type beside its rows, each under a key of its own for the type. The names
    /// are the keys' in every cache there is, and do not change.
    private enum TypeMark: String, CaseIterable {
        /// When its guide was last stored (`GuideCounts.refreshed`).
        case refreshed = "epg_refreshed"
        /// When the device last answered for it (`GuideCounts.checked`).
        case checked = "epg_checked"
        /// When the helper last saw it change, as of the copy the rows came from (`helperChanged`).
        case helperChanged = "helper_changed"
        /// Which device its rows came from (`GuideCounts.givenBy`).
        case givenBy = "guide_from"

        func key(for broadcasting: String) -> String { "\(rawValue):\(broadcasting)" }
    }

    /// Whose marks are taken off (`takeOffTheMarks`): one type's, or every type's but some.
    private enum MarkedTypes {
        case only(String)
        case allBut([String])
    }

    /// Takes off the marks of `types`, for every way a type comes to be one to fetch again. Which device gave a
    /// type goes only with the type's rows (`rowsToo`), being said of them; every other mark goes in each case.
    /// Inside the caller's transaction, where the rows go in one. On `db` rather than the cache's own, for the
    /// opening of a cache, which has none yet.
    private static func takeOffTheMarks(of types: MarkedTypes, rowsToo: Bool, in db: Sqlite) throws {
        for mark in TypeMark.allCases where rowsToo || mark != .givenBy {
            switch types {
            case .only(let broadcasting):
                try db.run("DELETE FROM meta WHERE key=?", [.text(mark.key(for: broadcasting))])
            case .allBut(let kept):
                let holes = kept.map { _ in "?" }.joined(separator: ",")
                try db.run("DELETE FROM meta WHERE key LIKE ? AND key NOT IN (\(holes))",
                           [.text(mark.key(for: "%"))] + kept.map { .text(mark.key(for: $0)) })
            }
        }
    }

    private func mark(_ mark: TypeMark, of broadcasting: String) throws -> String? {
        try meta(mark.key(for: broadcasting))
    }

    private func write(_ mark: TypeMark, of broadcasting: String, _ value: String) throws {
        try db.run("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)",
                   [.text(mark.key(for: broadcasting)), .text(value)])
    }

    // MARK: - refresh

    /// Replaces everything held for one broadcasting type. Returns how many programmes were stored.
    ///
    /// `recorder` is the recorder the guide was fetched from, for a caller that fetched it: a cache that is
    /// another recorder's by the time of the write takes nothing of it (`refuseAGuide`), and nothing is
    /// changed. Nil asks nothing, for a caller whose guide is no recorder's, the television's, or its own cache's
    /// by the way it was made: the demo's invented guide, a test's.
    ///
    /// `device` is which of the household's devices the rows came from, and whose `recorder` is. It is written down
    /// with them, in the same transaction, and is what the cache then says of the type (`GuideCounts.givenBy`).
    @discardableResult
    public func replace(_ services: [GuideService], broadcasting: String, from recorder: RecorderDescription? = nil,
                        givenBy device: DeviceSlot, at now: Date = Date()) throws -> Int {
        var programs: [[SqlValue]] = []
        for service in services {
            for program in service.programs {
                let genres = program.genres.map { "\($0.level1).\($0.level2)" }.joined(separator: ",")
                programs.append([
                    .text(broadcasting), .integer(service.serviceID), .integer(program.eventID),
                    .integer(Int(program.start.timeIntervalSince1970)), .integer(Int(program.end.timeIntervalSince1970)),
                    .text(program.title), .text(program.summary), .text(program.extended),
                    SqlValue(program.genres.first?.level1), SqlValue(program.genres.first?.level2),
                    .text(genres), .integer(program.copyControl), .integer(program.parentalRating),
                    SqlValue(program.referenceServiceID), SqlValue(program.referenceEventID),
                    // a reference carries no text of its own, so it is searched through its parent
                    program.isReference
                        ? .null
                        : .text(Search.text(title: program.title, summary: program.summary,
                                            extended: program.extended)),
                ])
            }
        }
        let channels = services.enumerated().map { index, service in
            [SqlValue.text(broadcasting), .integer(service.serviceID), .text(service.name), .integer(index)]
        }

        return try db.transaction {
            try refuseAGuide(from: recorder, in: device)
            try db.run("DELETE FROM programs WHERE bt=?", [.text(broadcasting)])
            try db.run("DELETE FROM channels WHERE bt=?", [.text(broadcasting)])
            try db.insertMany("INSERT INTO channels (bt, service_id, name, sort) VALUES (?,?,?,?)", channels)
            try db.insertMany("INSERT OR REPLACE INTO programs VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", programs)
            try write(.refreshed, of: broadcasting, RecorderTime.format(now))
            try write(.givenBy, of: broadcasting, device.rawValue)
            try write(.checked, of: broadcasting, RecorderTime.format(now))
            return programs.count
        }
    }

    /// Notes that `device` was asked for one broadcasting type's guide and had none to give -- a model without
    /// that kind of tuner, a recorder's file not built yet -- so that the type counts as answered for: a
    /// recorder is then not asked for it again on every connect until it next rebuilds its files
    /// (`GuideRefresh.staleTypes`). What is cached for it is left as it is, where it is what that device gave;
    /// what another device gave goes (`empty`), in the same transaction, once this device has given a type of
    /// its own (`GuideCounts.given`). A device that has given none -- a recorder with no guide to give at all,
    /// each type answered so -- empties nothing: it has shown no guide to put in the other's place, and the
    /// other's rows stay under the note. Not in a cache that is another recorder's than the one asked
    /// (`recorder`, as for `replace`): it is not the one that had none to give. `device` is the device that had
    /// none. A type nothing is held of is marked as its (`GuideCounts.givenBy`), as one it answered for: with no mark
    /// it would be the first recorder's, and behind for any other at every connect. Rows with no mark keep none:
    /// they are the first recorder's.
    public func noteNoGuide(broadcasting: String, from recorder: RecorderDescription? = nil,
                            notHadBy device: DeviceSlot, at now: Date = Date()) throws {
        try db.transaction {
            try refuseAGuide(from: recorder, in: device)
            if try counts().values.contains(where: { $0.given(by: device) }) {
                try emptyOfTheOthers(broadcasting: broadcasting, notHadBy: device)
            }
            if try mark(.givenBy, of: broadcasting) == nil, try holdsNothing(of: broadcasting) {
                try write(.givenBy, of: broadcasting, device.rawValue)
            }
            try write(.checked, of: broadcasting, RecorderTime.format(now))
        }
    }

    private func holdsNothing(of broadcasting: String) throws -> Bool {
        try ["channels", "programs"].allSatisfy { table in
            try db.count("SELECT COUNT(*) FROM \(table) WHERE bt=?", [.text(broadcasting)]) == 0
        }
    }

    /// Empties one broadcasting type that `device` has no guide of, where what the cache holds of it came from
    /// another device: its channels, programmes and logos go, with every mark of when it was fetched, and it
    /// stands as a type never fetched. A type whose rows `device` gave itself is left as it is.
    ///
    /// One device gives a household's guide. When that device changes, what the other gave stays until this
    /// one's comes in, a type at a time (`replace`), so that the guide is not empty meanwhile. A type this one
    /// does not have would stay the other's for good, and grow old under a setting that names this one: it is
    /// emptied, and the guide then says of it what it says in a home with this device alone. Asked for the
    /// television, whose helper says what it has before any file is asked for; the recorder says so file by
    /// file, and its answer is noted in the same write (`noteNoGuide`).
    public func empty(broadcasting: String, notHadBy device: DeviceSlot) throws {
        try db.transaction { try emptyOfTheOthers(broadcasting: broadcasting, notHadBy: device) }
    }

    /// The emptying itself, inside the caller's transaction. Which channels the reader hid, and their order,
    /// stay: they are kept by type and service, whichever device gives the guide. So does the device written
    /// for a type that `device` gave: it goes with the rows.
    private func emptyOfTheOthers(broadcasting: String, notHadBy device: DeviceSlot) throws {
        guard try givenBy(broadcasting) != device else { return }
        for table in ["programs", "channels", "logos"] {
            try db.run("DELETE FROM \(table) WHERE bt=?", [.text(broadcasting)])
        }
        try Self.takeOffTheMarks(of: .only(broadcasting), rowsToo: true, in: db)
    }

    /// Refuses what was fetched from `recorder` in a cache whose `slot` is another recorder's (`recognises`): a guide
    /// goes only into the cache of the recorder it was fetched from. The cache is made over when another
    /// recorder describes itself (`claim`), while a file asked of the last one can still be out, and what it
    /// brings would stand in the newcomer's guide, marked as fetched, until the next refresh. Asked inside the
    /// write's own transaction, as `claim` asks again inside its own: another connection may have made the
    /// cache over since the caller last looked. A cache with no owner written down takes it, as `claim` takes
    /// the first to answer, and so does every cache from a recorder that gives no UDN. Nil asks nothing.
    private func refuseAGuide(from recorder: RecorderDescription?, in slot: DeviceSlot) throws {
        guard let recorder, try recognises(recorder, in: slot) == .another else { return }
        throw CacheIsAnothers()
    }

    /// Rewrites the search text of a cache written by an older build, once, from the text the cache already
    /// holds, and returns how many programmes it rewrote. A full guide takes a moment, so the app asks for it
    /// as soon as the cache is open. A failure leaves the mark unset, and the next search tries again.
    @discardableResult
    public func updateSearchText() throws -> Int {
        guard !searchTextIsCurrent else { return 0 }
        let stored = try db.query("SELECT value FROM meta WHERE key='search_text_version'") { $0.string("value") }
        if stored.first == Self.currentSearchTextVersion {
            searchTextIsCurrent = true
            return 0
        }
        var rewritten = 0
        // A broadcasting type at a time, so that the whole guide's text is never held at once. Each read is
        // inside its own write, so a refresh on another connection cannot slip in between the two.
        let types = try db.query("SELECT DISTINCT bt FROM programs") { $0.string("bt") }
        for broadcasting in types {
            rewritten += try db.transaction {
                let rows = try db.query("""
                SELECT rowid AS row, title, description, extended FROM programs
                WHERE bt=? AND ref_event_id IS NULL
                """, [.text(broadcasting)]) { row -> [SqlValue] in
                    [.text(Search.text(title: row.string("title"), summary: row.string("description"),
                                       extended: row.string("extended"))),
                     .integer(row.int("row"))]
                }
                try db.insertMany("UPDATE programs SET search_text=? WHERE rowid=?", rows)
                return rows.count
            }
        }
        try db.run("INSERT OR REPLACE INTO meta (key, value) VALUES ('search_text_version', ?)",
                   [.text(Self.currentSearchTextVersion)])
        searchTextIsCurrent = true
        return rewritten
    }

    /// Replaces the station logos held for one broadcasting type; `recorder` and
    /// `device` as for `replace`.
    public func replaceLogos(_ logos: [StationLogo], broadcasting: String,
                             from recorder: RecorderDescription? = nil, givenBy device: DeviceSlot) throws {
        try replaceLogos(logos.map { (serviceID: $0.serviceID, channelNo: $0.channelNo, png: $0.png) },
                         broadcasting: broadcasting, from: recorder, givenBy: device)
    }

    public func replaceLogos(_ logos: [(serviceID: Int, channelNo: Int, png: Data)], broadcasting: String,
                             from recorder: RecorderDescription? = nil, givenBy device: DeviceSlot) throws {
        try db.transaction {
            try refuseAGuide(from: recorder, in: device)
            try db.run("DELETE FROM logos WHERE bt=?", [.text(broadcasting)])
            try db.insertMany("INSERT OR REPLACE INTO logos (bt, service_id, channel_no, png) VALUES (?,?,?,?)",
                              logos.map { [.text(broadcasting), .integer($0.serviceID), .integer($0.channelNo),
                                           .blob($0.png)] })
        }
    }

    // MARK: - channels

    /// Channels in the user's order when they set one, otherwise in that of the device that gave the guide.
    public func channels(broadcasting: String? = nil, includeHidden: Bool = false) throws -> [Channel] {
        var sql = """
        SELECT c.bt, c.service_id, c.name, c.sort, l.png AS logo, COALESCE(cp.hidden, 0) AS hidden, cp.position
        FROM channels c
        LEFT JOIN logos l ON l.bt=c.bt AND l.service_id=c.service_id
        LEFT JOIN channel_prefs cp ON cp.bt=c.bt AND cp.service_id=c.service_id
        """
        var conditions: [String] = []
        var values: [SqlValue] = []
        if let broadcasting {
            conditions.append("c.bt=?")
            values.append(.text(broadcasting))
        }
        if !includeHidden { conditions.append("COALESCE(cp.hidden, 0)=0") }
        if !conditions.isEmpty { sql += " WHERE " + conditions.joined(separator: " AND ") }
        sql += " ORDER BY c.bt, COALESCE(cp.position, 100000 + c.sort), c.sort"

        return try db.query(sql, values) { row in
            Channel(broadcasting: row.string("bt"), serviceID: row.int("service_id"), name: row.string("name"),
                    sort: row.int("sort"), hidden: row.int("hidden") == 1, position: row.optionalInt("position"),
                    logo: row.data("logo"))
        }
    }

    /// `order` is the service ids in the order wanted, an empty array puts them back in the device's own.
    /// `hidden` is the service ids to hide, an empty array shows everything. Passing nil leaves that alone.
    public func setChannelPreferences(broadcasting: String, order: [Int]? = nil, hidden: [Int]? = nil) throws {
        try db.transaction {
            let ids = try db.query("SELECT service_id FROM channels WHERE bt=?", [.text(broadcasting)]) {
                $0.int("service_id")
            }
            try db.insertMany("INSERT OR IGNORE INTO channel_prefs (bt, service_id) VALUES (?, ?)",
                              ids.map { [.text(broadcasting), .integer($0)] })
            if let order {
                let positions = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
                try db.insertMany("UPDATE channel_prefs SET position=? WHERE bt=? AND service_id=?",
                                  ids.map { [SqlValue(positions[$0]), .text(broadcasting), .integer($0)] })
            }
            if let hidden {
                let hiddenIDs = Set(hidden)
                try db.insertMany("UPDATE channel_prefs SET hidden=? WHERE bt=? AND service_id=?",
                                  ids.map { [SqlValue(hiddenIDs.contains($0)), .text(broadcasting), .integer($0)] })
            }
        }
    }

    // MARK: - programmes

    /// A programme's genres as every read here has them, a reference's being its parent's: `<level 1>.<level 2>`
    /// in decimal, one after the other with commas between (`replace`).
    private static let genresColumn = "COALESCE(NULLIF(p.genres,''), r.genres, '')"

    /// The programmes with what every read of them needs beside: their channels, the reader's choice of which are
    /// shown, and the programme a reference points at.
    private static let fromPrograms = """
    FROM programs p
    LEFT JOIN channels c ON c.bt=p.bt AND c.service_id=p.service_id
    LEFT JOIN channel_prefs cp ON cp.bt=p.bt AND cp.service_id=p.service_id
    LEFT JOIN programs r ON r.bt=p.bt AND r.service_id=p.ref_service_id AND r.event_id=p.ref_event_id
    """

    /// A sub-channel's reference event has only times of its own, so the text comes from the programme on the
    /// parent service that it points at. That join is what the `r.` columns are for. `extra` adds columns
    /// after the programme's own.
    private static func selectPrograms(adding extra: String = "") -> String {
        """
        SELECT p.bt, p.service_id, c.name AS service_name, p.event_id, p.start, p.end,
               COALESCE(NULLIF(p.title,''), r.title, '') AS title,
               COALESCE(NULLIF(p.description,''), r.description, '') AS description,
               COALESCE(NULLIF(p.extended,''), r.extended, '') AS extended,
               \(genresColumn) AS genres,
               COALESCE(p.copy_control, r.copy_control, 0) AS copy_control,
               COALESCE(p.parental, r.parental, 0) AS parental,
               p.ref_service_id, p.ref_event_id\(extra)
        \(fromPrograms)
        """
    }

    /// The conditions every list of programmes can be narrowed by, as SQL and the values it binds, in order. `genre`
    /// is a level-1 genre, and any of a programme's genres may be it, not the first alone.
    private static func filters(broadcasting: String?, serviceID: Int? = nil, genre: Int? = nil, since: Date?,
                                until: Date? = nil, includeReferences: Bool, includeHidden: Bool) -> ([String], [SqlValue]) {
        var conditions: [String] = []
        var values: [SqlValue] = []
        if let broadcasting {
            conditions.append("p.bt=?")
            values.append(.text(broadcasting))
        }
        if let serviceID {
            conditions.append("p.service_id=?")
            values.append(.integer(serviceID))
        }
        if let genre {
            // From the comma before it to the point after, so that 1 is not found in 10 or 11, nor in a level 2.
            conditions.append("instr(',' || \(genresColumn), ?) > 0")
            values.append(.text(",\(genre)."))
        }
        if let since {
            conditions.append("p.end>?")
            values.append(.integer(Int(since.timeIntervalSince1970)))
        }
        if let until {
            conditions.append("p.start<?")
            values.append(.integer(Int(until.timeIntervalSince1970)))
        }
        if !includeReferences { conditions.append("p.ref_event_id IS NULL") }
        if !includeHidden { conditions.append("COALESCE(cp.hidden, 0)=0") }
        return (conditions, values)
    }

    /// Programmes in the order they are broadcast, `limit` of them from the one at `offset`. The order has no ties,
    /// so that one page goes on exactly where the one before it ended.
    public func programs(broadcasting: String? = nil, serviceID: Int? = nil, genre: Int? = nil, since: Date? = nil,
                         until: Date? = nil, includeReferences: Bool = false,
                         includeHidden: Bool = false, limit: Int = 500, offset: Int = 0) throws -> [GuideProgramRow] {
        var (conditions, values) = Self.filters(broadcasting: broadcasting, serviceID: serviceID, genre: genre,
                                                since: since, until: until, includeReferences: includeReferences,
                                                includeHidden: includeHidden)
        var sql = Self.selectPrograms()
        if !conditions.isEmpty { sql += " WHERE " + conditions.joined(separator: " AND ") }
        sql += " ORDER BY p.start, p.bt, p.service_id, p.event_id LIMIT ? OFFSET ?"
        values += [.integer(limit), .integer(offset)]
        return try db.query(sql, values, Self.row)
    }

    /// The programmes of one level-1 genre on the stations shown that have not ended at `since`, a page of them, and
    /// how many there are in all (`programs(...)`).
    public func page(ofGenre genre: Int, since: Date, limit: Int, offset: Int = 0) throws -> GuideGenrePage {
        let (conditions, values) = Self.filters(broadcasting: nil, genre: genre, since: since,
                                                includeReferences: false, includeHidden: false)
        let total = try db.count("SELECT COUNT(*) \(Self.fromPrograms) WHERE " + conditions.joined(separator: " AND "),
                                 values)
        return GuideGenrePage(programs: try programs(genre: genre, since: since, limit: limit, offset: offset),
                              total: total)
    }

    /// The level-1 genres that programmes on the stations shown have which have not ended at `since`, in the order
    /// of their codes: the ones `page(ofGenre:since:)` has something of, but for the extension area, which is no
    /// genre to pick (`Codes.genreExtension`).
    public func genres(since: Date) throws -> [Int] {
        let (conditions, values) = Self.filters(broadcasting: nil, since: since, includeReferences: false,
                                                includeHidden: false)
        let held = try db.query("SELECT DISTINCT \(Self.genresColumn) AS genres \(Self.fromPrograms) WHERE "
                                    + conditions.joined(separator: " AND "), values, Self.genres)
        return Set(held.joined().map(\.level1)).subtracting([Codes.genreExtension]).sorted()
    }

    /// Programmes whose title, description or details hold every word of `query`, found in those three in
    /// that order of preference and then by start time. At most `limit` of them; `more` says whether that
    /// left any out, which is found by asking for one more than that. The ranking is done here rather than on
    /// the rows that come back, so that the limit keeps the best of them rather than the soonest. `genre` narrows
    /// it to the programmes with that level-1 genre among theirs.
    public func search(_ query: String, broadcasting: String? = nil, genre: Int? = nil, since: Date? = nil,
                       includeReferences: Bool = false, includeHidden: Bool = false,
                       limit: Int = 300) throws -> GuideSearchResults {
        let terms = Search.terms(query)
        guard !terms.isEmpty else { return GuideSearchResults() }
        // If it cannot be done now -- another connection writing, say -- the search goes on: the old text
        // still finds titles and descriptions, it only ranks everything as found in the details.
        _ = try? updateSearchText()

        // The search text is title, then summary, then details, with a different control character after
        // each of the first two, so where a word is first found says which field it is in. instr is plain
        // text, which is what the ranking wants; the LIKE that filters has its wildcards escaped instead.
        let text = "COALESCE(p.search_text, r.search_text, '')"
        let field = """
        CASE WHEN instr(\(text), ?) < instr(\(text), char(30)) THEN 0 \
        WHEN instr(\(text), ?) < instr(\(text), char(31)) THEN 1 ELSE 2 END
        """
        let fields = Array(repeating: field, count: terms.count)
        let match = terms.count == 1 ? field : "max(\(fields.joined(separator: ", ")))"
        var values = terms.flatMap { [SqlValue.text($0), .text($0)] }

        var (conditions, filterValues) = Self.filters(broadcasting: broadcasting, genre: genre, since: since,
                                                      includeReferences: includeReferences,
                                                      includeHidden: includeHidden)
        for term in terms {
            conditions.append("\(text) LIKE ? ESCAPE '\\'")
            filterValues.append(.text(Search.likePattern(term)))
        }
        values += filterValues
        var sql = Self.selectPrograms(adding: ", \(match) AS match")
        sql += " WHERE " + conditions.joined(separator: " AND ")
        sql += " ORDER BY match, p.start, p.bt, p.service_id LIMIT ?"
        values.append(.integer(limit + 1))

        let rows = try db.query(sql, values) { row in
            (program: Self.row(row), match: SearchMatch(rawValue: row.int("match")) ?? .extended)
        }
        let hits = rows.prefix(limit).map { row in
            GuideSearchHit(program: row.program, match: row.match,
                           snippet: row.match == .extended ? Self.snippet(for: terms, in: row.program) : nil)
        }
        return GuideSearchResults(hits: hits, more: rows.count > limit)
    }

    /// The words around the one that put a programme among the details-only results: the first word that is
    /// in neither its title nor its description, and so has to be in the details.
    private static func snippet(for terms: [String], in program: GuideProgramRow) -> Search.Snippet? {
        let title = Search.normalise(program.title)
        let summary = Search.normalise(program.summary)
        let term = terms.first { !title.contains($0) && !summary.contains($0) } ?? terms[0]
        return Search.snippet(of: term, in: program.extended)
    }

    /// Everything on one broadcast day for one broadcasting type, which is what a guide screen shows.
    public func day(_ day: Date, broadcasting: String, serviceID: Int? = nil,
                    includeHidden: Bool = false) throws -> [GuideProgramRow] {
        let range = dayRange(containing: day)
        return try programs(broadcasting: broadcasting, serviceID: serviceID, since: range.start,
                            until: range.end, includeHidden: includeHidden, limit: 5000)
    }

    public func program(broadcasting: String, serviceID: Int, eventID: Int) throws -> GuideProgramRow? {
        try db.query(Self.selectPrograms() + " WHERE p.bt=? AND p.service_id=? AND p.event_id=? ORDER BY p.start LIMIT 1",
                     [.text(broadcasting), .integer(serviceID), .integer(eventID)], Self.row).first
    }

    public func nowOnAir(broadcasting: String, at moment: Date = Date()) throws -> [GuideProgramRow] {
        let seconds = SqlValue.integer(Int(moment.timeIntervalSince1970))
        return try db.query(Self.selectPrograms() + " WHERE p.bt=? AND p.start<=? AND p.end>? ORDER BY c.sort",
                            [.text(broadcasting), seconds, seconds], Self.row)
    }

    /// Asked each time the day on screen changes. The count of programmes is answered from `ix_programs_ref`
    /// alone: without it SQLite reads every programme of the type to count them.
    public func counts() throws -> [String: GuideCounts] {
        var out: [String: GuideCounts] = [:]
        for broadcasting in Codes.epgFiles.keys {
            let programs = try db.count("SELECT COUNT(*) FROM programs WHERE bt=? AND ref_event_id IS NULL",
                                        [.text(broadcasting)])
            let channels = try db.count("SELECT COUNT(*) FROM channels WHERE bt=?", [.text(broadcasting)])
            let refreshed = try mark(.refreshed, of: broadcasting)
            let checked = try mark(.checked, of: broadcasting)
            let givenBy = try self.givenBy(broadcasting)
            out[broadcasting] = GuideCounts(channels: channels, programs: programs, refreshed: refreshed,
                                            checked: checked, givenBy: givenBy)
        }
        return out
    }

    private func meta(_ key: String) throws -> String? {
        try db.query("SELECT value FROM meta WHERE key=?", [.text(key)]) { $0.string("value") }.first
    }

    /// Which device one type's rows came from (`GuideCounts.givenBy`): the first recorder where nothing is written.
    private func givenBy(_ broadcasting: String) throws -> DeviceSlot {
        try mark(.givenBy, of: broadcasting).map(DeviceSlot.init(rawValue:)) ?? .recorder
    }

    // MARK: - the television's guide

    /// When the helper on the television last saw one broadcasting type's rows change, as of the copy the cache
    /// was last filled from (`noteHelperChanged`); nil where the type has not been fetched from it. What says
    /// whether the helper has anything newer than the cache.
    public func helperChanged(broadcasting: String) throws -> Date? {
        try mark(.helperChanged, of: broadcasting).flatMap(RecorderTime.parse)
    }

    public func noteHelperChanged(broadcasting: String, at moment: Date) throws {
        try write(.helperChanged, of: broadcasting, RecorderTime.format(moment))
    }

    /// Forgets when one type was fetched and answered for, and what the helper had of it, so that whichever
    /// device the guide is fetched from next fetches the type again. The programmes, channels and logos stay:
    /// away from home the guide is what the cache holds.
    public func forgetGuideMarks(broadcasting: String) throws {
        try Self.takeOffTheMarks(of: .only(broadcasting), rowsToo: false, in: db)
    }

    // MARK: - whose cache this is

    /// The UDN of the recorder that what this cache holds of the one saved in `slot` was read from. Nil in a cache
    /// from before this was written down, and where no recorder has answered in that slot yet.
    public func owner(of slot: DeviceSlot) throws -> String? {
        try meta(Self.ownerKey(slot))
    }

    private static func ownerKey(_ slot: DeviceSlot) -> String { slot.name(for: "recorder_udn") }

    /// Who `description` is to what this cache holds of the recorder in `slot`, with nothing changed: see `claim`. For
    /// a caller that will not take another recorder up by itself -- the overnight run and the Shortcuts action, which
    /// have no screen to say so on.
    public func recognises(_ description: RecorderDescription, in slot: DeviceSlot) throws -> Recognition {
        description.recognised(as: try owner(of: slot))
    }

    /// Makes what the cache holds of the recorder in `slot` the one's that has just described itself there, and says
    /// who it is to it. For every attach, before anything of the cache is sent to the recorder or judged against it.
    ///
    /// The same recorder, at any address, finds everything as it left it. It is told by reading alone and
    /// nothing is written, so a connect never waits behind another writer for this. Another recorder takes
    /// the slot over, and in one transaction what the last one left goes -- the programme texts of its
    /// recordings (kept by the recording's number, which each recorder gives out for itself), the guide it
    /// gave with its logos and every mark of each of its types (`takeOffTheMarks`), and the USB disk it was last
    /// known to have registered (`knownUSBDisk`) -- and every reservation waiting for that slot is held with
    /// `reason`, as one a recorder refused is, until the reader sends it again. What the reader set stays:
    /// which channels are hidden, and their order. So does everything of another slot, a television's and another
    /// recorder's alike, which one recorder taking another's place in this one says nothing about: what waits for it,
    /// its recordings' texts, its owner and its disk, and every type of the guide that it gave (`GuideCounts.givenBy`),
    /// rows and marks. That guide is not what the last recorder left, and where the television gives the home's guide
    /// no recorder would put it back. A cache written before the device was kept is the first recorder's in every type,
    /// and all of its guide goes with that one.
    ///
    /// A cache from before its owner was written down does not say whose it is, and nothing is guessed: the
    /// first to answer is put down as its owner and finds it as it is. (The MAC kept for waking would tell
    /// some recorders apart, but a wrong guess costs a household with one recorder its texts and its queue.)
    /// `knownToBeAnother` is for a caller that does know -- the session, whose lists were read from another
    /// recorder -- and then such a cache is taken over all the same. An owner that is written down counts,
    /// whatever the caller says.
    @discardableResult
    public func claim(for description: RecorderDescription, in slot: DeviceSlot,
                      holdingTheQueueWith reason: String? = nil,
                      knownToBeAnother: Bool = false) throws -> Recognition {
        // Whom a cache with no owner is taken from, when the caller knows. One with no name to be put down
        // under takes nothing over.
        func judged(_ asked: Recognition) -> Recognition {
            asked == .first && knownToBeAnother && !description.udn.isEmpty ? .another : asked
        }
        let asked = judged(try recognises(description, in: slot))
        guard asked == .another || (asked == .first && !description.udn.isEmpty) else { return asked }
        return try db.transaction {
            // Asked again inside: another connection may have written an owner down since.
            let who = judged(try recognises(description, in: slot))
            if who == .another {
                try db.run("DELETE FROM title_summaries WHERE slot = ?", [.text(slot.rawValue)])
                // The types another device gave stay, rows and marks; those this slot's gave go.
                let kept = try Codes.epgFiles.keys.filter { try givenBy($0) != slot }
                let holes = kept.map { _ in "?" }.joined(separator: ",")
                for table in ["programs", "channels", "logos"] {
                    try db.run("DELETE FROM \(table) WHERE bt NOT IN (\(holes))", kept.map { .text($0) })
                }
                try Self.takeOffTheMarks(of: .allBut(kept), rowsToo: true, in: db)
                try db.run("DELETE FROM meta WHERE key=?", [.text(Self.knownUSBDiskKey(slot))])
                if let reason {
                    try db.run("UPDATE pending_reservations SET problem = ?, hold = ? WHERE target = ?",
                               [.text(reason), .text(PendingReservation.Hold.forAnotherRecorder.rawValue),
                                .text(slot.rawValue)])
                }
            }
            // It has a name to write: one without is the first or the same, and did not get here.
            if who != .same {
                try db.run("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)",
                           [.text(Self.ownerKey(slot)), .text(description.udn)])
            }
            return who
        }
    }

    // MARK: - the disk in the recorder's USB slot

    /// The USB disk the recorder in `slot` was last known to have registered, or nil. Kept here, with what
    /// else the cache holds of that recorder, for the first attach after a launch: that is usually one that woke
    /// the recorder, and right after a waking the slot answers as if no disk were registered (`RecorderDriver`).
    /// It goes to no other recorder (`claim`). What cannot be read back counts as none.
    public func knownUSBDisk(in slot: DeviceSlot) throws -> RecorderDisk? {
        guard let text = try meta(Self.knownUSBDiskKey(slot)) else { return nil }
        return try? JSONDecoder().decode(RecorderDisk.self, from: Data(text.utf8))
    }

    /// Keeps `disk` as the USB disk known of the recorder in `slot`, or keeps none.
    public func keep(knownUSBDisk disk: RecorderDisk?, in slot: DeviceSlot) throws {
        guard let disk else {
            try db.run("DELETE FROM meta WHERE key=?", [.text(Self.knownUSBDiskKey(slot))])
            return
        }
        let text = String(decoding: try JSONEncoder().encode(disk), as: UTF8.self)
        try db.run("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)",
                   [.text(Self.knownUSBDiskKey(slot)), .text(text)])
    }

    private static func knownUSBDiskKey(_ slot: DeviceSlot) -> String { slot.name(for: "usb_disk") }

    // MARK: - reservations waiting for the recorder

    /// Adds one, or replaces the same programme queued before for the same device. Kept out of the tables
    /// the schema version throws away: this is the reader's, not a copy of the recorder's.
    public func queue(_ pending: PendingReservation) throws {
        try db.run("""
        INSERT OR REPLACE INTO pending_reservations
          (id, title, start, duration_sec, repeat_code, bt, service_id, service_name, quality_code, event_id,
           queued_at, problem, target, destination, kind, hold)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        """, values(for: pending))
    }

    /// Built a piece at a time: as one literal of sixteen mixed values the type checker gives up. The disk is
    /// kept by the recorder's id as it will be sent, and by no name: the recorder records to the slot, not to a
    /// disk, and a name kept now could name a disk no longer in it when the row is sent.
    private func values(for pending: PendingReservation) -> [SqlValue] {
        let r = pending.request
        var out: [SqlValue] = [.text(pending.id), .text(r.title)]
        out.append(.integer(Int(r.start.timeIntervalSince1970)))
        out.append(.integer(r.durationSec))
        out.append(.text(r.repeatCode))
        out.append(.integer(r.broadcastingType))
        out.append(.integer(r.serviceID))
        out.append(.text(pending.serviceName))
        out.append(.integer(r.qualityCode))
        out.append(SqlValue(r.eventID))
        out.append(.integer(Int(pending.queuedAt.timeIntervalSince1970)))
        out.append(SqlValue(pending.problem))
        out.append(.text(pending.target.rawValue))
        out.append(.text(r.destination))
        out.append(.text(pending.kind.rawValue))
        out.append(Self.held(pending.hold, by: pending.problem))
        return out
    }

    public func pendingReservations() throws -> [PendingReservation] {
        try db.query("SELECT * FROM pending_reservations ORDER BY start") { Self.pendingReservation($0) }
    }

    private static func pendingReservation(_ row: SqlRow) -> PendingReservation {
        let start = Date(timeIntervalSince1970: TimeInterval(row.int("start")))
        let queued = Date(timeIntervalSince1970: TimeInterval(row.int("queued_at")))
        let request = ReservationRequest(title: row.string("title"),
                                         start: start,
                                         durationSec: row.int("duration_sec"),
                                         repeatCode: row.string("repeat_code"),
                                         broadcastingType: row.int("bt"),
                                         serviceID: row.int("service_id"),
                                         qualityCode: row.int("quality_code"),
                                         eventID: row.optionalInt("event_id"),
                                         destination: row.string("destination"))
        let problem = row.string("problem")
        // The device is read as it is written: a name this version does not know is kept, and nothing
        // here sends it. A kind it does not know is read as a recording, as a row from before the kind was.
        // A hold it does not know is read as none, the row held for a refusal's sentence.
        return PendingReservation(request: request, serviceName: row.string("service_name"),
                                  queuedAt: queued, problem: problem.isEmpty ? nil : problem,
                                  hold: PendingReservation.Hold(rawValue: row.string("hold")),
                                  target: DeviceSlot(rawValue: row.string("target")),
                                  kind: Reservation.Kind(rawValue: row.string("kind")) ?? .recording)
    }

    public func removePending(_ id: String) throws {
        try db.run("DELETE FROM pending_reservations WHERE id = ?", [.text(id)])
    }

    /// Takes out of the queue everything that waits for `slot`: for a device the reader takes away, whose rows
    /// would otherwise have nobody to send them and nobody to drop them once their programmes are over.
    public func removePending(waitingFor slot: DeviceSlot) throws {
        try db.run("DELETE FROM pending_reservations WHERE target = ?", [.text(slot.rawValue)])
    }

    /// Records why the recorder refused, so the row can say so instead of silently waiting for ever, and so
    /// that it is not sent again until the reader asks. nil clears it, which is that ask.
    ///
    /// Each write of a reason writes its hold with it (`PendingReservation.Hold`), none for a refusal's, and a
    /// reason taken off takes its hold with it, in the one statement: a sentence is never left with another
    /// reason's hold.
    public func setPendingProblem(_ id: String, _ problem: String?,
                                  holding hold: PendingReservation.Hold? = nil) throws {
        try db.run("UPDATE pending_reservations SET problem = ?, hold = ? WHERE id = ?",
                   [SqlValue(problem), Self.held(hold, by: problem), .text(id)])
    }

    /// Writes `problem` on the row only while it has none: a reason written meanwhile -- another recorder's
    /// arrival, holding every row for the one before -- stands.
    public func setPendingProblemIfNone(_ id: String, _ problem: String,
                                        holding hold: PendingReservation.Hold? = nil) throws {
        try db.run("UPDATE pending_reservations SET problem = ?, hold = ? WHERE id = ? AND problem IS NULL",
                   [.text(problem), Self.held(hold, by: problem), .text(id)])
    }

    /// Writes `problem` on the row only while its reason is still `current`, letter for letter, nil for none: a
    /// reason written meanwhile -- another recorder's arrival, holding every row for the one before -- stands.
    public func setPendingProblem(_ id: String, _ problem: String, holding hold: PendingReservation.Hold? = nil,
                                  ifItIs current: String?) throws {
        if let current {
            try db.run("UPDATE pending_reservations SET problem = ?, hold = ? WHERE id = ? AND problem = ?",
                       [.text(problem), Self.held(hold, by: problem), .text(id), .text(current)])
        } else {
            try setPendingProblemIfNone(id, problem, holding: hold)
        }
    }

    /// Takes the reason off the row only while it is still `problem`, letter for letter: a reason written
    /// meanwhile -- another recorder's arrival, holding every row for the one before -- stands.
    public func clearPendingProblem(_ id: String, ifItIs problem: String) throws {
        try db.run("UPDATE pending_reservations SET problem = NULL, hold = NULL WHERE id = ? AND problem = ?",
                   [.text(id), .text(problem)])
    }

    /// The hold as a row keeps it beside `problem`: none for a row with no reason.
    private static func held(_ hold: PendingReservation.Hold?, by problem: String?) -> SqlValue {
        SqlValue(problem == nil ? nil : hold?.rawValue)
    }

    // MARK: - what a recording is about

    /// The recorder gives up a recording's programme text one recording at a time, so what it says is kept.
    /// This is not dropped when the guide's schema changes: it is slow to gather and never goes stale. Each is
    /// kept under its row's key (`RecordedTitle.listKey`), with the device that holds the recording beside it.
    public func titleSummaries(_ keys: [RowKey]) throws -> [RowKey: String] {
        guard !keys.isEmpty else { return [:] }
        let places = Array(repeating: "?", count: keys.count).joined(separator: ",")
        let rows = try db.query("SELECT id, summary FROM title_summaries WHERE id IN (\(places))",
                                keys.map { SqlValue.text($0.rawValue) }) {
            (RowKey(rawValue: $0.string("id")), $0.string("summary"))
        }
        return Dictionary(rows, uniquingKeysWith: { first, _ in first })
    }

    /// Keeps what `title` is about. The recording is handed over whole, so that the key and the device are one row's.
    public func setTitleSummary(of title: RecordedTitle, _ summary: String) throws {
        try db.run("INSERT OR REPLACE INTO title_summaries (id, summary, at, slot) VALUES (?,?,?,?)",
                   [.text(title.listKey.rawValue), .text(summary), .text(RecorderTime.format(Date())),
                    .text(title.device.rawValue)])
    }

    /// Which of `titleKeys` the guide shows with the same programme text on two or more broadcast days
    /// (`Duplicates.fixedBlurbs`). Only the programmes with one of those titles are kept from the query, so
    /// that the text of a whole guide, thirty thousand programmes or more, is neither held nor normalised.
    public func fixedBlurbs(among titleKeys: Set<String>) throws -> Set<Duplicates.Blurb> {
        guard !titleKeys.isEmpty else { return [] }
        var wanted: [String: Bool] = [:]
        let rows = try db.query("""
        SELECT title, description, start FROM programs WHERE ref_event_id IS NULL AND description<>''
        """) { row -> (title: String, summary: String, start: Date)? in
            let title = row.string("title")
            let keep = wanted[title] ?? titleKeys.contains(Series.sameTitleKey(title))
            wanted[title] = keep
            guard keep else { return nil }
            return (title, row.string("description"), Date(timeIntervalSince1970: TimeInterval(row.int("start"))))
        }
        return Duplicates.fixedBlurbs(in: rows.compactMap { $0 }, among: titleKeys)
    }

    // MARK: - time

    /// A broadcast day runs 04:00 to 04:00 in Japan, which is how the printed guides are laid out.
    public static let dayStartHour = 4

    /// `"19:00"` as minutes from the start of a broadcast day (`dayStartHour`); anything before four in the
    /// morning belongs to the end of that day. Nil for anything that is not a time.
    public static func minuteOfTheBroadcastDay(_ text: String) -> Double? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        let fromDayStart = Double(parts[0] * 60 + parts[1] - dayStartHour * 60)
        return fromDayStart >= 0 ? fromDayStart : fromDayStart + 24 * 60
    }

    /// The broadcast day named by the calendar date of `date`, rather than the one on air then: a moment just
    /// after midnight gives the day that starts at four that morning, not the one still going out. Pass a day
    /// from `broadcastDays`, which has already allowed for that.
    public nonisolated func dayRange(containing date: Date) -> (start: Date, end: Date) {
        Self.dayRange(containing: date)
    }

    public static func dayRange(containing date: Date) -> (start: Date, end: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = RecorderTime.timeZone
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = dayStartHour
        components.minute = 0
        components.second = 0
        let start = calendar.date(from: components) ?? date
        return (start, calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400))
    }

    /// The broadcast day on air at `moment`, as midnight in Japan on the date it is named after, which is what
    /// `dayRange` takes. Until four in the morning the programmes going out still belong to the day before --
    /// the late-night shows close the previous evening's guide -- so the date is read four hours back.
    public static func broadcastDay(containing moment: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = RecorderTime.timeZone
        return calendar.startOfDay(for: moment.addingTimeInterval(-Double(dayStartHour) * 3600))
    }

    /// The days the recorder's guide covers, eight of them, starting with the broadcast day on air at `now`.
    public static func broadcastDays(from now: Date = Date(), count: Int = 8) -> [Date] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = RecorderTime.timeZone
        let first = broadcastDay(containing: now)
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    // MARK: - rows

    /// The genres of a row read by `genresColumn`.
    private static func genres(_ row: SqlRow) -> [Genre] {
        row.string("genres").split(separator: ",").compactMap { pair -> Genre? in
            let levels = pair.split(separator: ".").compactMap { Int($0) }
            guard levels.count == 2 else { return nil }
            return Genre(level1: levels[0], level2: levels[1])
        }
    }

    private static func row(_ row: SqlRow) -> GuideProgramRow {
        GuideProgramRow(
            broadcasting: row.string("bt"),
            serviceID: row.int("service_id"),
            serviceName: row.string("service_name"),
            eventID: row.int("event_id"),
            start: Date(timeIntervalSince1970: TimeInterval(row.int("start"))),
            end: Date(timeIntervalSince1970: TimeInterval(row.int("end"))),
            title: row.string("title"),
            summary: row.string("description"),
            extended: row.string("extended"),
            genres: genres(row),
            copyControl: row.int("copy_control"),
            parental: row.int("parental"),
            isReference: row.optionalInt("ref_event_id") != nil,
            referenceServiceID: row.optionalInt("ref_service_id"),
            referenceEventID: row.optionalInt("ref_event_id")
        )
    }
}
