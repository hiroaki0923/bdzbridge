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
