import Foundation
@testable import RecorderKit
import RecorderKitTesting
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
import XCTest
@testable import RecBridgeModel

/// Another connection writing to the cache, until it lets go: a write of the app's waits behind it for as
/// long as the busy timeout, and then fails.
final class Writer {
    private var connection: OpaquePointer?

    init(to path: String) {
        XCTAssertEqual(sqlite3_open(path, &connection), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(connection, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
    }

    func letGo() {
        XCTAssertEqual(sqlite3_exec(connection, "ROLLBACK", nil, nil, nil), SQLITE_OK)
    }

    deinit { sqlite3_close(connection) }
}

/// Another connection that has put the queue's table out of the app's reach, until it puts it back: whatever
/// the app asks of its queue meanwhile fails at once, a read as well, which a writer's lock does not stop.
final class QueueOutOfReach {
    private var connection: OpaquePointer?

    init(in path: String) {
        XCTAssertEqual(sqlite3_open(path, &connection), SQLITE_OK)
        XCTAssertEqual(run("ALTER TABLE pending_reservations RENAME TO out_of_reach"), SQLITE_OK)
    }

    func putBack() {
        XCTAssertEqual(run("ALTER TABLE out_of_reach RENAME TO pending_reservations"), SQLITE_OK)
    }

    private func run(_ statement: String) -> Int32 { sqlite3_exec(connection, statement, nil, nil, nil) }

    deinit { sqlite3_close(connection) }
}

/// Another connection that has put the cache's `meta` table out of the app's reach, until it puts it back: whose
/// cache this is (`GuideStore.owner`) cannot be read meanwhile, nor anything else kept there -- what was fetched
/// and when, the USB disk known -- each read failing at once, as the queue's does behind `QueueOutOfReach`. The
/// only way to an owner that cannot be read: a writer's lock stops no read. The queue beside it is read and
/// written as ever. A store opened meanwhile would make itself an empty table of that name and read no owner
/// from it, with no failure: the test opens its store first, and `putBack` fails if one was.
final class MetaOutOfReach {
    private var connection: OpaquePointer?

    init(in path: String) {
        XCTAssertEqual(sqlite3_open(path, &connection), SQLITE_OK)
        XCTAssertEqual(run("ALTER TABLE meta RENAME TO meta_out_of_reach"), SQLITE_OK)
    }

    func putBack() {
        XCTAssertEqual(run("ALTER TABLE meta_out_of_reach RENAME TO meta"), SQLITE_OK)
    }

    private func run(_ statement: String) -> Int32 { sqlite3_exec(connection, statement, nil, nil, nil) }

    deinit { sqlite3_close(connection) }
}

/// Another connection that has put the queue's table behind a view of the same name, until it puts it back: a
/// row the app writes to the queue meanwhile goes into the table, and every read of the queue that comes upon a
/// row fails at once. (A read of an empty queue works nothing out, and goes through.) A write that went through
/// and a read of it that did not, which neither a writer's lock nor the table out of reach gives: each stops the
/// write as well.
final class QueueUnreadable {
    private var connection: OpaquePointer?

    init(in path: String) {
        XCTAssertEqual(sqlite3_open(path, &connection), SQLITE_OK)
        let columns = columnsOfTheQueue()
        XCTAssertFalse(columns.isEmpty, "the queue's table was not found")
        let named = columns.joined(separator: ", ")
        let new = columns.map { "NEW.\($0)" }.joined(separator: ", ")
        XCTAssertEqual(run("ALTER TABLE pending_reservations RENAME TO behind_a_view"), SQLITE_OK)
        // A whole number too large to be one, worked out for each row a read of the view comes upon: an error.
        XCTAssertEqual(run("CREATE VIEW pending_reservations AS "
                               + "SELECT *, abs(-9223372036854775807 - 1) AS overflow FROM behind_a_view"), SQLITE_OK)
        XCTAssertEqual(run("CREATE TRIGGER written_through INSTEAD OF INSERT ON pending_reservations BEGIN "
                               + "INSERT OR REPLACE INTO behind_a_view (\(named)) VALUES (\(new)); END"), SQLITE_OK)
    }

    /// The view goes, its trigger with it, and the table is the queue again.
    func putBack() {
        XCTAssertEqual(run("DROP VIEW pending_reservations"), SQLITE_OK)
        XCTAssertEqual(run("ALTER TABLE behind_a_view RENAME TO pending_reservations"), SQLITE_OK)
    }

    private func columnsOfTheQueue() -> [String] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, "PRAGMA table_info(pending_reservations)", -1, &statement, nil)
            == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        var names: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW, let name = sqlite3_column_text(statement, 1) {
            names.append(String(cString: name))
        }
        return names
    }

    private func run(_ statement: String) -> Int32 { sqlite3_exec(connection, statement, nil, nil, nil) }

    deinit { sqlite3_close(connection) }
}
