import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// What the recorder's operations do when they are asked in the middle of a waking's attach: a check of the recorder
/// has found it silent, woken it at its MAC and is taking it up again on the client in hand, which is the one the
/// recorder was attached on before, and the attach has heard the description and reads on. The session is
/// connected again from that description and the client in hand is the attached one, so that something could be
/// written to the recorder by that rule alone (`RecorderDriver.canBeAsked`); but the recorder counts as away until
/// the attach is through (`SessionState.unreachable`, `DeviceLink.offline`), and that is what turns each operation
/// away at its door. On a link of each test's own to a recorder that plays its answers (`PlayingRecorder`), with a
/// cache to keep what waits in.
@MainActor
final class RecorderDoorsDuringAWakingTests: RecorderDriverBench {
    private static let whoItIs = "description.xml"
    /// What an attach reads after the firmware, and where these tests hold it.
    private static let networkSettings = "X_GetPrivateIp"
    /// What the recorder's reservations are read, made, changed and deleted by.
    private static let reservationsActions: Set = ["X_GetRecordScheduleList", "X_CreateRecordSchedule",
                                                    "X_UpdateRecordSchedule", "X_DeleteRecordSchedule"]

    // MARK: - the reservations

    /// A delete, a change and a reservation of the recorder's, asked in the middle of a waking's attach, are turned
    /// away at their door, which finds the recorder still counted as away: the delete and the change are not done,
    /// the app not being connected, and the reservation is kept on the phone unsent, to go once the recorder has
    /// answered. None of them puts a line up or writes on the line, which still says what the waking left there,
    /// and nothing is asked of the recorder for them, then or once the attach is through.
    func testADeleteAChangeAndAReservationAskedDuringAWakingsAttachAreTurnedAwayAtTheDoor() async throws {
        let scene = try await wakeable()
        let check = try await holdAWakingsAttach(scene)
        let row = try Self.row()
        let begun = scene.world.begun.count

        let deleted = await scene.driver.cancel(row)
        let changed = await scene.driver.update(row, quality: "SR", repeating: "none", disk: nil,
                                                now: row.start.addingTimeInterval(-86_400))
        let reserved = await scene.driver.reserve(Self.programme, quality: "DR", repeating: "none",
                                                  disk: RecorderDisk.internalID)

        XCTAssertEqual(deleted.deleted, .notDone(RecorderDriver.notConnected), "the delete")
        XCTAssertNil(deleted.list, "the delete")
        XCTAssertEqual(changed.altered, .notDone(RecorderDriver.notConnected), "the change")
        XCTAssertNil(changed.list, "the change")
        let waiting = try await scene.store.pendingReservations()
        XCTAssertEqual(waiting.map(\.request.eventID), [Self.programme.eventID], "the reservation was not kept")
        XCTAssertEqual(reserved.reserved, waiting.first.map { .waiting($0, saying: RecorderDriver.keptUnsent) })
        XCTAssertNil(reserved.list, "the reservation")
        XCTAssertEqual(Array(scene.world.begun.dropFirst(begun)), [], "a line went up")
        XCTAssertEqual(scene.world.problem, RecorderDriver.mayHaveArrived, "the line was written on")
        expectEqual(await scene.recorder.actions, [], "the recorder was asked something")

        await scene.recorder.letGo()
        expectTrue(await check.value, "the waking's attach was meant to go through")
        expectEqual(await scene.recorder.actions.filter { Self.reservationsActions.contains($0) }, [],
                    "the recorder was asked about its reservations once the attach was through")
    }

    // MARK: - the rest

    /// The same of every other door that looks at whether the recorder counts as away beside whether anything can be
    /// written to it: a recording's protect, delete and play, the power, a keyword condition added and one removed,
    /// a key of the remote and the key after switching the recorder on, the way to the recordings list and the same
    /// after switching it on, the remote's quiet read of the power, and a bulk delete and a bulk protect begun. Each,
    /// asked in the middle of a waking's attach, is turned away at its door: not done, the app not being connected,
    /// or nothing read, or no run begun. None puts a line up or writes on the line, and nothing is asked of the
    /// recorder.
    ///
    /// A bulk run begun before the check, asking then whether it may go on, waits for that check rather than finding
    /// a door shut, and goes on once the attach is through.
    func testEveryOtherOperationAskedDuringAWakingsAttachIsTurnedAwayAtItsDoorAndARunWaits() async throws {
        let scene = try await wakeable()
        let driver = scene.driver
        let subjects = try await Self.subjects()
        guard case .success(let run) = driver.beginRun(.delete) else {
            return XCTFail("set up wrong: a bulk delete would not begin with the recorder connected")
        }
        let check = try await holdAWakingsAttach(scene)
        let notConnected = RecorderDriver.notConnected
        let doors: [(name: String, turnedAway: @MainActor () async -> Bool)] = [
            ("a recording's protect",
             { await driver.protect(subjects.title, true) {}.altered == .notDone(notConnected) }),
            ("a recording's delete", { await driver.delete(subjects.title) {}.altered == .notDone(notConnected) }),
            ("a play", { await driver.play(subjects.title, "play") == .notDone(notConnected) }),
            ("the power", { await driver.powerOn() == .notDone(notConnected) }),
            ("a condition added", { await driver.addRule(subjects.request) { _ in } == .notDone(notConnected) }),
            ("a condition removed", { await driver.removeRule(subjects.rule) { _ in } == .notDone(notConnected) }),
            ("a key", { await driver.press(.home) == .notDone(notConnected) }),
            ("a key after switching it on", { await driver.switchOnAndPress(.home) == .notDone(notConnected) }),
            ("the way to the recordings", { await driver.openTheRecordings() == .notDone(notConnected) }),
            ("the way after switching it on",
             { await driver.switchOnAndOpenTheRecordings() == .notDone(notConnected) }),
            ("the remote's read of the power", { await driver.power() == nil }),
            ("a bulk delete", { Self.turnedAway(driver.beginRun(.delete)) }),
            ("a bulk protect", { Self.turnedAway(driver.beginRun(.protecting(true))) }),
        ]
        for (name, turnedAway) in doors {
            // Each door judged on its own: one that wrote on the line has not written it for those after.
            scene.world.problem = RecorderDriver.mayHaveArrived
            let begun = scene.world.begun.count
            // Bounded: one let through would wait behind the attach's request that is held.
            let came = try await within(10, "\(name) never came back") { await turnedAway() }
            XCTAssertTrue(came, "\(name) was not turned away as the app not being connected")
            XCTAssertEqual(Array(scene.world.begun.dropFirst(begun)), [], "\(name) put a line up")
            XCTAssertEqual(scene.world.problem, RecorderDriver.mayHaveArrived, "\(name) wrote on the line")
            expectEqual(await scene.recorder.actions, [], "\(name) asked the recorder something")
        }

        let noted = Noted()
        let goingOn = Task {
            let stop = await driver.mayGoOn(run)
            noted.back = true
            return stop
        }
        await aThousandTurns()
        XCTAssertFalse(noted.back, "the run did not wait for the check that is waking the recorder")
        await scene.recorder.letGo()
        expectTrue(await check.value, "the waking's attach was meant to go through")
        expectNil(await goingOn.value, "the run did not go on once the attach was through")
    }

    /// Whether a run was not begun, the app not being connected.
    private static func turnedAway(_ begun: Result<Run, RunStop>) -> Bool {
        guard case .failure(.said(let why)) = begun else { return false }
        return why == RecorderDriver.notConnected
    }

    // MARK: - the scene

    private struct Scene {
        let world: LinkWorld
        let driver: RecorderDriver
        let link: DeviceLink
        let recorder: PlayingRecorder
        let store: GuideStore
    }

    /// A recorder connected to a moment ago that answers what a single operation asks (`everythingAnswered`), with a
    /// MAC to wake it at and a cache, and a line that says something sent may have arrived, which a waking leaves up.
    private func wakeable() async throws -> Scene {
        let (world, driver, recorder) = try await Self.playing(try Self.everythingAnswered())
        let link = try XCTUnwrap(driver.link)
        addTeardownBlock { await recorder.letGo() }
        XCTAssertTrue(link.session.remember(mac: DeviceLinkTests.mac), "set up wrong: the MAC was not kept")
        let store = try temporaryStore()
        world.cache = store
        world.problem = RecorderDriver.mayHaveArrived
        return Scene(world: world, driver: driver, link: link, recorder: recorder, store: store)
    }

    /// Has a check of the recorder find it silent, wake it, and take it up again, held as the waking's attach asks
    /// for the network settings, the description heard: the check, to be heard out once the recorder is let go.
    /// Nothing is put down yet of what the recorder was asked.
    private func holdAWakingsAttach(_ scene: Scene) async throws -> Task<Bool, Never> {
        let (link, recorder) = (scene.link, scene.recorder)
        // The check's ask of who answers, met by silence.
        await recorder.holdTheNext(Self.whoItIs)
        let check = Task { await link.ensureUp(evenIfRecent: true) }
        try await recorder.whenHeld()
        await recorder.sayNothingOfWhoItIs()
        // The waking's ask, answered.
        await recorder.holdTheNext(Self.whoItIs)
        await recorder.letGo()
        try await recorder.whenHeld()
        await recorder.sayWhoItIs()
        // The attach's, answered, and then its read of the network settings, held.
        await recorder.holdTheNext(Self.networkSettings)
        await recorder.letGo()
        try await recorder.whenHeld()
        XCTAssertTrue(link.session.waking, "set up wrong: the check was meant to be waking the recorder")
        XCTAssertTrue(link.session.connected, "set up wrong: the waking's attach was meant to have heard the recorder")
        XCTAssertTrue(link.offline, "set up wrong: the recorder was meant to count as away until the attach is through")
        XCTAssertTrue(scene.driver.canBeAsked, "set up wrong: the client attached before was meant to be in hand")
        XCTAssertEqual(scene.world.problem, RecorderDriver.mayHaveArrived, "set up wrong: the waking cleared the line")
        await recorder.forget()
        return check
    }

    /// The recorder's reservation of a programme a day after the moment it is changed at, as a read of its list
    /// gives it.
    private static func row() throws -> Reservation {
        let made = (id: "0x9001", request: pending("サンプル劇場", eventID: 0x3121).request)
        return try XCTUnwrap(XsrsParse.items(inResult: XsrsElements.update(id: made.id, made.request))
            .compactMap(XsrsParse.reservation).first)
    }

    /// A programme of the guide two hours from now, at a whole second.
    private static let programme: GuideProgramRow = {
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 7200).rounded(.down))
        return GuideProgramRow(broadcasting: "td", serviceID: 0x400, serviceName: "サンプルテレビ", eventID: 0x3122,
                               start: start, end: start + 1800, title: "サンプル紀行", summary: "", extended: "",
                               genres: [], copyControl: 0, parental: 0, isReference: false,
                               referenceServiceID: nil, referenceEventID: nil)
    }()
}
