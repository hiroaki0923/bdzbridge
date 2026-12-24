import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The recorder's reservations, each thing asked for as a screen asks for it -- a delete and a change of one it
/// holds, and a new one made from the programme's sheet -- where what is tried is the model's part: one way
/// through each entry, with what is on screen while it is out and what the model holds once it has gone through;
/// what the screens are left with when another recorder connects beside a read or a delete; and when the list on
/// screen was read.
///
/// The steps themselves -- what each asks of the recorder and in what order, which reservation a write goes to,
/// what a refusal, silence and not being connected each leave and say, what a check, a connect or another
/// recorder beside one does to it, a check that heard the recorder busy among them, what is kept on the phone,
/// and the question of what a reservation would clash with -- are held in the package
/// (`RecorderReservationWritesTests`, `RecorderReservingTests`, and for what waits, `RecorderWhatWaitsTests`), and
/// how old a list is, for both devices, in `DeviceHostTests` and `HostRuleTests`.
///
/// Gates, as `FunnelGateTests` are: each pins what the app does today, with what nobody would choose among it,
/// and says so where that is what it pins. A test asks only what a screen asks and reads only what a screen
/// reads. A delete and a change are asked as their screens ask them, so that what is held of one is held of the
/// other (`ReservationWrite`).
@MainActor
final class RecorderReservationTests: XCTestCase {
    // MARK: - a delete and a change

    /// A delete and a change that go through, each as its screen asks for it: while the write is out, its line
    /// is on the strip and the recorder in play cannot be changed; once it is done, the line is down, the line
    /// of what went wrong is clear, and the list the driver read after it is on screen, the guide's mark with
    /// it. What the driver asks and hands back on the way, and what it does when something goes otherwise, are
    /// held in the package (`RecorderReservationWritesTests`).
    func testADeleteOrAChangeThatGoesThroughIsReadBack() async throws {
        let (_, recorder, model) = try await connectedHome()
        // The change to one that can still be changed; the delete to any other the app put in.
        let changed = try ReservationWrite.rows(of: model, atLeast: 1)[0]
        let deleted = try ReservationWrite.rows(of: model, atLeast: 2, toDelete: true).filter { $0.id != changed.id }
        let rows = [deleted[0], changed]

        for (write, row) in zip(ReservationWrite.allCases, rows) {
            let found = await model.program(for: row)
            let program = try XCTUnwrap(found, "the reservation follows no programme of the guide")
            let count = await recorder.heard.count
            await recorder.hold(only: write.rawValue)
            let asking = Task { await write.ask(model, row) }
            try await until("\(write.name) never got to the recorder") {
                await recorder.heard(since: count).contains(write.rawValue)
            }

            XCTAssertEqual(model.busy, write.line)
            XCTAssertFalse(model.canChangeRecorder, "another recorder could be chosen with \(write.name) out")
            // Only once that is so: where it is not, the choice would go through, and what follows would wait
            // out its ten seconds on a recorder the model had left.
            if !model.canChangeRecorder {
                await model.adopt(host: Bench.otherHost)
                XCTAssertEqual(model.host, Bench.host, "another address was taken with \(write.name) out")
            }

            await recorder.letGo()
            expectTrue(await asking.value, "\(write.name): \(model.problem(for: .recorder) ?? "no reason given")")
            XCTAssertNil(model.problem(for: .recorder), write.name)
            XCTAssertNil(model.busy, write.name)
            let listed = model.reservations.first { $0.id == row.id }
            switch write {
            case .delete:
                XCTAssertNil(listed, "the deleted reservation is still listed")
                XCTAssertNil(model.reservation(for: program), "the guide still marks the programme as reserved")
            case .change:
                XCTAssertEqual(listed?.qualityCode, Codes.quality["ER"], "the change is not on screen")
            }
        }
    }

    /// A delete out when another recorder answers a connect beside it, and then taken: the row is not taken out
    /// of the newcomer's list, which may hold another row under the same number, and the list read after the
    /// delete is not put over it. The list on screen stays the one the newcomer's connect read.
    ///
    /// The bench's recorder answers as the newcomer from the same rows, so the row deleted is in the list the
    /// connect read, under the same number.
    ///
    /// The package's tests of a write across a let-go let go of the recorder by hand (`forgetTheDevice`) or hear
    /// a newcomer describe itself; this alone has a write's list come back across a newcomer's whole connect,
    /// with the model keeping what the newcomer said (`RecorderSaid`).
    func testADeleteTakenAcrossAnotherRecordersConnectLeavesTheNewcomersListAsItWasRead() async throws {
        let (_, recorder, model) = try await connectedHome()
        addTeardownBlock { await recorder.letGo() }
        let row = try ReservationWrite.rows(of: model, atLeast: 1)[0]
        let forgotten = model.timesForgotten
        let count = await recorder.heard.count
        await recorder.hold(only: Kind.delete)
        let deleting = Task { await deleteAReservation(model, row) }
        try await until("the delete never got to the recorder") {
            await recorder.heard(since: count).contains(Kind.delete)
        }

        await recorder.become(2)
        await model.connect()
        XCTAssertEqual(model.info?.udn, NamedRecorder.udn(2), model.problem(for: .recorder) ?? "no reason given")
        XCTAssertGreaterThan(model.timesForgotten, forgotten, "the lists were meant to go as the newcomer arrived")
        let newcomers = model.reservations
        XCTAssertTrue(newcomers.contains { $0.id == row.id }, "the newcomer's list holds nothing under that number")
        await recorder.letGo()

        expectTrue(await deleting.value, model.problem(for: .recorder) ?? "no reason given")
        let listed = try await aClient(of: recorder).reservations()
        XCTAssertFalse(listed.contains { $0.id == row.id }, "the delete was not taken")
        XCTAssertEqual(model.reservations, newcomers,
                       "the delete for the recorder let go of changed the newcomer's list on screen")
    }

    /// A read of the list out when another recorder answers a connect beside it: the newcomer's arrival empties
    /// the lists in that turn, and the connect reads its reservations, its own read going through while the first
    /// is held. The first read, asked for the recorder let go of, comes back afterwards and is not put over the
    /// newcomer's list, which is what the reader has on screen. A list read on an operation's behalf is kept only
    /// while the recorder the operation began with is still the one in play, as the television's host keeps its
    /// lists.
    ///
    /// The bench's recorder answers the held read as the newcomer, once a reservation has been made on the
    /// newcomer's own screen, so that what it read can be told from what the connect read.
    func testAListReadAcrossAnotherRecordersArrivalIsNotPutOverTheNewcomers() async throws {
        let (_, recorder, model) = try await connectedHome()
        addTeardownBlock { await recorder.letGo() }
        let program = try await programmesNotReserved(model, 1)[0]
        let forgotten = model.timesForgotten
        let before = await recorder.asked
        await recorder.holdTheNext(Kind.list)
        let reading = Task { await model.loadReservations() }
        try await until("the list was never asked for") {
            await recorder.asked(Kind.list, since: before) == 1
        }

        await recorder.become(2)
        await model.connect()
        XCTAssertEqual(model.info?.udn, NamedRecorder.udn(2), model.problem(for: .recorder) ?? "no reason given")
        XCTAssertGreaterThan(model.timesForgotten, forgotten, "the lists were meant to go as the newcomer arrived")
        let newcomers = model.reservations
        XCTAssertFalse(newcomers.isEmpty, "the newcomer's connect did not put its list on screen")
        // Made on the newcomer from its own screen, so that the list the held read comes back with is not the
        // one the connect read.
        try await aClient(of: recorder).create(try XCTUnwrap(ReservationRequest(program: program, quality: "DR",
                                                                                 repeating: "none")))
        await recorder.letGo()
        await reading.value

        expectEqual(await recorder.asked(Kind.list, since: before), 2, "a list was read again after the held one")
        XCTAssertEqual(model.reservations, newcomers,
                       "the list read for the recorder let go of was put over the newcomer's")
        XCTAssertNil(model.reservation(for: program), "the list on screen is the one read for the recorder let go of")
    }

    // MARK: - how old the list is

    /// When the recorder's list on screen was read, which says how old it is by the rule both devices share
    /// (`reservationsStaleSince`, held for both in `HostRuleTests` and in the package's `DeviceHostTests`): the
    /// time moves on with each read of the list the model keeps -- a connect's, a pull-down's -- and not with a
    /// delete turned down unread, which leaves the list and its time.
    func testTheRecordersListsTimeMovesOnWithAReadAndNotWithADeleteTurnedDownUnread() async throws {
        let (_, recorder, model) = try await connectedHome()
        addTeardownBlock { await recorder.letGo() }
        XCTAssertFalse(model.reservations.isEmpty, "the demo was meant to list reservations")
        let read = try XCTUnwrap(model.reservationsRead, "the list the connect read has no time")

        // A connect again.
        await model.connect()
        let reread = try XCTUnwrap(model.reservationsRead)
        XCTAssertGreaterThan(reread, read, "the list the connect read again has the old time")

        // Given up on after silence: a delete is turned down with nothing read.
        await recorder.goQuiet(for: 1)
        expectFalse(await makeSure(model), "a recorder that said nothing was taken for one to ask")
        let listed = model.reservations
        let row = try ReservationWrite.rows(of: model, atLeast: 1)[0]
        expectEqual(await model.cancel(row), .notDone(Said.notConnected))
        XCTAssertEqual(model.reservations, listed, "a delete turned down unread took the list")
        XCTAssertEqual(model.reservationsRead, reread, "a delete turned down unread counts as a read")

        // Pulled down: connected to, and read again.
        await model.refreshReservations()
        XCTAssertTrue(model.connected, model.problem(for: .recorder) ?? "no reason given")
        let back = try XCTUnwrap(model.reservationsRead)
        XCTAssertGreaterThan(back, reread, "the list read after the recorder came back has the old time")
    }

    // MARK: - a reservation made

    /// A reservation made from the programme's sheet that the recorder takes: while it is out its line is on the
    /// strip and the recorder in play cannot be changed; once it is made, the line is down and clear, nothing is
    /// said to wait, and the guide marks the programme as reserved. What the driver asks and keeps on the way,
    /// and what one the recorder does not make comes to, are held in the package (`RecorderReservingTests`).
    func testAReservationTheRecorderTakesIsMarkedAndNothingWaits() async throws {
        let (_, recorder, model) = try await connectedHome()
        let taken = try await programmesNotReserved(model, 1)[0]

        let count = await recorder.heard.count
        await recorder.hold(only: Kind.create)
        let asking = Task { await reserveOnTheRecorder(model, taken, quality: "DR", repeating: "none") }
        try await until("the reservation never got to the recorder") {
            await recorder.heard(since: count).contains(Kind.create)
        }
        XCTAssertEqual(model.busy, RecorderDriver.reservingLine)
        XCTAssertFalse(model.canChangeRecorder, "another recorder could be chosen with the reservation out")
        await recorder.letGo()
        expectTrue(await asking.value, model.problem(for: .recorder) ?? "no reason given")
        XCTAssertNil(model.problem(for: .recorder))
        XCTAssertNil(model.busy)
        XCTAssertNil(keptJustNow(model), "a reservation the recorder took is said to be waiting")
        XCTAssertTrue(model.pending.isEmpty, "a reservation the recorder took was queued")
        XCTAssertNotNil(model.reservation(for: taken), "the programme is not marked as reserved")
    }
}

// MARK: - what the tests ask for

/// What the recorder is asked, as its fake on the bench names a kind of request. Named once: a name misspelt in
/// a test that looks for nothing having been asked would pass.
private enum Kind {
    /// The reservations' list, read before a delete or a change and after anything written.
    static let list = "X_GetRecordScheduleList"
    static let create = "X_CreateRecordSchedule"
    static let delete = ReservationWrite.delete.rawValue
}

/// A delete or a change of one of the recorder's reservations, as a screen asks for it: each by what the
/// recorder is asked for it.
enum ReservationWrite: String, CaseIterable {
    case delete = "X_DeleteRecordSchedule"
    case change = "X_UpdateRecordSchedule"

    /// What a failure calls it.
    var name: String { self == .delete ? "the delete" : "the change" }

    /// What the strip says while it is out.
    @MainActor var line: String { self == .delete ? RecorderDriver.deletingLine : RecorderDriver.changingLine }

    /// Asks for it. The change asks for ER, a mode none of the demo's reservations has.
    @MainActor
    func ask(_ model: AppModel, _ row: Reservation) async -> Bool {
        switch self {
        case .delete: return await deleteAReservation(model, row)
        case .change: return await changeOnTheRecorder(model, row, quality: "ER", repeating: "none")
        }
    }

    /// Asks for it as `ask` does, and hands back what it came to, as the screen that asked says it.
    @MainActor
    func result(_ model: AppModel, _ row: Reservation) async -> Altered {
        switch self {
        case .delete: return await model.cancel(row)
        case .change: return await model.change(row, quality: "ER", repeating: "none")
        }
    }

    /// The recorder's reservations either can be asked of with nothing else in the way: the ones an app put in,
    /// which follow a programme and can still be changed -- not being recorded, and not over
    /// (`RecorderDriver.whyNot(changing:)`). Five in the demo, of which today's evening ones are over from their
    /// end until the demo's day turns at four; fewer than `count` ends the test. `toDelete`: for a delete alone,
    /// which nothing turns away for being over, any of the five that is not being recorded.
    @MainActor
    static func rows(of model: AppModel, atLeast count: Int, toDelete: Bool = false) throws -> [Reservation] {
        let rows = model.reservations.filter {
            $0.eventID != nil && !$0.createdByRecorder
                && (toDelete ? !$0.recording : RecorderDriver.whyNot(changing: $0) == nil)
        }
        return try XCTUnwrap(rows.count >= count ? rows : nil,
                             "the demo was meant to hold \(count) reservations to write to, and holds \(rows.count)")
    }
}
