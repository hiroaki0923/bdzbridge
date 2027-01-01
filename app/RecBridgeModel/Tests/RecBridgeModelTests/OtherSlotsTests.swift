import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
@testable import RecBridgeModel

/// A home whose recorder and television are saved in slots that are not the first of their kind, which nothing in the
/// app saves yet: the model goes by the slot of the device in hand, so that each flow goes to the right device, says
/// what it says in every home today, and leaves nothing under the names of the first recorder and the first television.
/// A route or a name still written for the first device shows here and in no other test, where the first is the only
/// one there is. The runs with no screen at such slots are in `NoScreenEntryTests`; the package's side is in
/// RecorderKit's `AnotherSlotTests`.
@MainActor
final class OtherSlotsTests: XCTestCase {
    static let recorderSlot = DeviceSlot.added(.recorder, id: "b2")
    static let televisionSlot = DeviceSlot.added(.television, id: "c3")

    struct Home {
        let bench: Bench
        let recorder: NamedRecorder
        let television: DemoTV
        let model: AppModel
        let store: GuideStore
        /// Where its devices are saved.
        let recorderSlot: DeviceSlot, televisionSlot: DeviceSlot
    }

    /// At home with both devices connected and nothing under way: a recorder with its USB disk and the demo's
    /// television, in the added slots or, with `first`, in the first ones.
    private func atHome(first: Bool = false, withACopy: Bool = false) async throws -> Home {
        let bench = try aBench()
        bench.letTheLooksGo()
        if !first { bench.saveTheDevices(in: Self.recorderSlot, and: Self.televisionSlot) }
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1, usbDisk: true)
        if withACopy { await recorder.haveACopy() }
        let television = DemoLineUp.television()
        let credentials = await registered(with: television)
        let model = bench.model(recorder: recorder, television: television, credentials: credentials)
        await model.start()
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let home = Home(bench: bench, recorder: recorder, television: television, model: model,
                        store: try GuideStore(path: bench.guidePath), recorderSlot: bench.recorderSlot,
                        televisionSlot: bench.televisionSlot)
        try await untilIdle(home)
        return home
    }

    private func untilIdle(_ home: Home) async throws {
        try await until("a device never finished its work") {
            !home.model.isBusy(for: home.recorderSlot)
                && (home.model.tvHost == nil || !home.model.isBusy(for: home.televisionSlot))
        }
    }

    /// Runs `flow` in a home with the devices in the first slots and in one with them in the added ones. What was said
    /// on the way, which the flow hands back, is the same in both, and the second home keeps nothing under the first
    /// devices' names.
    private func inBothHomes(withACopy: Bool = false, _ flow: (Home) async throws -> [String]) async throws {
        let usual = try await flow(try await atHome(first: true, withACopy: withACopy))
        let home = try await atHome(withACopy: withACopy)
        let said = try await flow(home)
        XCTAssertEqual(said, usual, "something else is said where the devices are in other slots")
        try await untilIdle(home)
        assertNothingIsOfTheFirstDevices(in: home.bench)
    }

    /// A result's case and its sentence, without the row it may carry, which says its slot.
    private func said(_ reserved: Reserved?) -> String {
        switch reserved {
        case .made(let saying): "made \(saying ?? "")"
        case .asks(let row): "asks \(row.problem ?? "")"
        case .waiting(_, let saying): "waiting \(saying)"
        case .notDone(let why): "not done \(why)"
        case nil: "nothing"
        }
    }

    // MARK: - the flows

    /// Each device's list read, a programme and a station by time reserved on each, a programme to watch on the
    /// television, and then each device's reservation changed and deleted: the device named is the one asked, its rows
    /// say its slot, and the other is told nothing.
    func testReservationsAreMadeChangedAndDeletedOnTheirOwnDevices() async throws {
        try await inBothHomes { home in
            let (model, recorder, television) = (home.model, home.recorder, home.television)
            await model.loadReservations()
            await model.loadTVReservations()
            XCTAssertFalse(model.reservations.isEmpty)
            XCTAssertEqual(Set(model.reservations.map(\.device)), [home.recorderSlot])
            XCTAssertEqual(Set(model.tvHost?.reservations.map(\.device) ?? []), [home.televisionSlot])
            XCTAssertEqual(model.destinations, [home.recorderSlot, home.televisionSlot])
            let free = try await self.programmesNotReserved(model, 3)
            let times = ReservationTimes(broadcasting: free[0].broadcasting, serviceID: free[0].serviceID,
                                         stationName: free[0].serviceName,
                                         start: Date().addingTimeInterval(20 * 86_400),
                                         durationSec: 1800)
            var lines: [String] = []

            for (device, program) in [(home.recorderSlot, free[0]), (home.televisionSlot, free[1])] {
                let created = await recorder.asked(Ask.create)
                let held = await television.schedules.count
                lines.append(self.said(await model.reserve(program, on: device, quality: "DR", repeating: "none")))
                lines.append(self.said(await model.reserve(at: times, on: device, quality: "DR", repeating: "none",
                                                           disk: RecorderDisk.internalID)))
                let isRecorders = device == home.recorderSlot
                expectEqual(await recorder.asked(Ask.create) - created, isRecorders ? 2 : 0)
                expectEqual(await television.schedules.count - held, isRecorders ? 0 : 2)
                let row = try XCTUnwrap(model.allReservations.first {
                    $0.device == device && $0.eventID == program.eventID && $0.serviceID == program.serviceID
                }, "what was made is not listed as its device's")
                lines.append("\(await model.change(row, quality: "SR", repeating: "none"))")
                let changed = try XCTUnwrap(model.reservation(listKey: row.listKey))
                lines.append("\(await model.cancel(changed))")
                XCTAssertNil(model.reservation(listKey: row.listKey), "a row deleted is still listed")
            }
            let held = await television.schedules.count
            lines.append(self.said(await model.reserveToWatch(free[2])))
            expectEqual(await television.schedules.count - held, 1)
            XCTAssertEqual(model.viewing(for: free[2])?.device, home.televisionSlot)
            XCTAssertEqual(model.pending, [])
            // The television's own stations, read for the sheet that reserves by time and kept on the phone.
            let sheet = ByTimeSheetState(model: model)
            sheet.choose(home.televisionSlot)
            await sheet.load()
            XCTAssertNotNil(home.bench.defaults.of(home.televisionSlot).text(DefaultsKey.tvStations))
            lines += [model.problem(for: home.recorderSlot) ?? "-", model.problem(for: home.televisionSlot) ?? "-"]
            return lines
        }
    }

    /// A reservation each device turns down waits with its reason, goes again by もう一度送る, and another is deleted
    /// from the phone; one that only waited goes as its device's list is read. Each row is its own device's.
    func testWhatWaitsIsSentToAndDeletedForItsOwnDevice() async throws {
        try await inBothHomes { home in
            let (model, recorder, television) = (home.model, home.recorder, home.television)
            let free = try await self.programmesNotReserved(model, 6)
            var lines: [String] = []
            for (device, programs) in [(home.recorderSlot, free[0..<3]), (home.televisionSlot, free[3..<6])] {
                let isRecorders = device == home.recorderSlot
                for program in programs.prefix(2) {
                    if isRecorders {
                        await recorder.answer(Ask.create, with: .fault(501))
                    } else {
                        await television.atTheNextCreate(.answered(code: 41_200))
                    }
                    lines.append(self.said(await model.reserve(program, on: device, quality: "DR", repeating: "none")))
                }
                let rows = model.pending.filter { $0.target == device }
                XCTAssertEqual(rows.count, 2, "what was turned down does not wait for its device: \(lines)")
                guard rows.count == 2 else { continue }
                lines += rows.map { $0.problem ?? "no reason" }
                XCTAssertEqual(model.pending(for: programs.first!, on: device)?.target, device)
                lines.append(self.said(await model.resend(rows[0])))
                lines.append("\(await model.deleteWaiting(rows[1]) ?? "deleted")")
                XCTAssertEqual(model.pending.filter { $0.target == device }, [])

                let made = isRecorders ? await recorder.asked(Ask.create) : await television.schedules.count
                let program = programs.last!
                var row = PendingReservation(request: ReservationRequest(
                    title: program.title, start: program.start, durationSec: program.durationSec, repeatCode: "1",
                    broadcastingType: program.broadcasting == "bs" ? 3 : 2, serviceID: program.serviceID,
                    qualityCode: 100, eventID: program.eventID), serviceName: program.serviceName)
                row.target = device
                try await home.store.queue(row)
                await model.loadPending()
                XCTAssertEqual(model.pending.map(\.target), [device])
                if isRecorders { await self.reconnect(model) } else { await model.tv?.connect() }
                try await until("what waited was never sent") { model.pending.isEmpty }
                expectEqual((isRecorders ? await recorder.asked(Ask.create) : await television.schedules.count) - made,
                            1)
                try await self.untilIdle(home)
            }
            return lines
        }
    }

    /// Each device's recordings read, one of each protected, freed, played and deleted, and a bulk delete over one of
    /// each and a scan for duplicates run over the list of both: each row is asked of the device it says.
    func testRecordingsAreWrittenToAndRunOverOnTheirOwnDevices() async throws {
        try await inBothHomes(withACopy: true) { home in
            let (model, recorder, television) = (home.model, home.recorder, home.television)
            await model.loadTitles()
            await model.loadTVTitles()
            XCTAssertEqual(Set(model.titles.map(\.device)), [home.recorderSlot])
            XCTAssertEqual(Set(model.tvHost?.titles.map(\.device) ?? []), [home.televisionSlot])
            XCTAssertNotNil(model.usbDisk, "the recorder's USB disk was not read")
            @MainActor func idle(_ device: DeviceSlot) throws -> RecordedTitle {
                let found = model.allTitles.first {
                    $0.device == device && !$0.recording && !$0.protected && model.whyNot(playing: $0) == nil
                }
                return try XCTUnwrap(found)
            }
            var lines: [String] = []
            for device in [home.recorderSlot, home.televisionSlot] {
                let title = try idle(device)
                let before = (await recorder.asked, await television.recordings.count)
                lines.append("\(await model.setProtected(title, true))")
                XCTAssertEqual(model.row(like: title)?.protected, true)
                lines.append("\(await model.setProtected(try XCTUnwrap(model.row(like: title)), false))")
                lines.append("\(await model.play(title, "play"))")
                lines.append("\(await model.play(title, "stop"))")
                lines.append("\(await model.delete(try XCTUnwrap(model.row(like: title))))")
                XCTAssertNil(model.row(like: title), "a recording deleted is still listed")
                let isRecorders = device == home.recorderSlot
                expectEqual(await recorder.asked(Ask.deleteRecording, since: before.0), isRecorders ? 1 : 0)
                expectEqual(before.1 - (await television.recordings.count), isRecorders ? 0 : 1)
            }

            let both = [try idle(home.recorderSlot), try idle(home.televisionSlot)]
            model.startBulk(.delete, over: both)
            try await until("the bulk delete never ended") { !model.jobRunning }
            XCTAssertEqual(model.job?.changed, both.map(\.listKey),
                           model.job?.stopped.map { "\($0)" } ?? "no reason given")
            lines.append(model.job?.stopped.map { "\($0)" } ?? "ran to its end")
            try await self.untilIdle(home)

            model.startDuplicateScan()
            try await until("the scan never ended") { !model.jobRunning }
            lines.append(model.job?.stopped.map { "\($0)" } ?? "ran to its end")
            XCTAssertFalse(self.cells(of: home.bench).filter { $0.table == "title_summaries" }.isEmpty,
                           "the scan kept no text, so where it keeps one was not looked at")
            lines += [model.problem(for: home.recorderSlot) ?? "-", model.problem(for: home.televisionSlot) ?? "-"]
            return lines
        }
    }

    /// The remote turned to each device, its choice kept as that device's slot, its power read and a key pressed: the
    /// device it is turned to is the one that is sent the key.
    func testTheRemoteGoesToTheDeviceItIsTurnedTo() async throws {
        try await inBothHomes { home in
            let model = home.model
            XCTAssertEqual(model.remoteDevices, [home.recorderSlot, home.televisionSlot])
            var lines: [String] = []
            let remote = RemoteState(model: model)
            XCTAssertEqual(remote.device, home.recorderSlot)
            await remote.opened()
            for device in [home.televisionSlot, home.recorderSlot] {
                remote.choose(device)
                XCTAssertEqual(model.lastRemoteDevice, device)
                XCTAssertEqual(RemoteState(model: model).device, device, "the choice was not read back")
                expectTrue(await model.power(of: device) != nil, "its power was not read")
                let recorders = await home.recorder.asked("X_InputRemoteKey")
                let televisions = await home.television.calls.count
                let face = try XCTUnwrap(RemotePage.allCases.flatMap { remote.blocks(on: $0).flatMap(\.faces) }
                    .first { $0.id == "num1" })
                remote.press(face)
                try await until("the press never ended") {
                    device == home.recorderSlot ? await home.recorder.asked("X_InputRemoteKey") > recorders
                        : await home.television.calls.count > televisions
                }
                if device == home.televisionSlot {
                    expectEqual(await home.recorder.asked("X_InputRemoteKey"), recorders,
                                "the recorder was sent the key")
                }
                lines.append(remote.failure ?? "-")
            }
            remote.closed()
            return lines
        }
    }

    /// The guide fetched by hand from the recorder, and then another machine answering in the recorder's place: what
    /// waited for the recorder is held, the television's row is not, the newcomer owns the cache under the recorder's
    /// slot, and the words are the usual ones.
    func testAnotherRecorderAnsweringTakesOverItsSlotAlone() async throws {
        try await inBothHomes { home in
            let model = home.model
            await model.loadTitles()
            var lines = ["\(await refreshTheGuideByHand(model))"]
            let free = try await self.programmesNotReserved(model, 1)
            await home.recorder.answer(Ask.create, with: .fault(501))
            lines.append(self.said(await model.reserve(free[0], on: home.recorderSlot, quality: "DR",
                                                       repeating: "none")))
            expectEqual(try await home.store.owner(of: home.recorderSlot), NamedRecorder.udn(1))

            await home.recorder.become(2)
            await model.connect()
            try await self.untilIdle(home)
            XCTAssertTrue(model.anotherTookOver)
            expectEqual(try await home.store.owner(of: home.recorderSlot), NamedRecorder.udn(2))
            XCTAssertEqual(model.pending.map(\.target), [home.recorderSlot])
            lines += model.pending.map { $0.problem ?? "no reason" }
            lines += [model.problem(for: home.recorderSlot) ?? "-", model.problem(for: home.televisionSlot) ?? "-"]
            return lines
        }
    }

    /// What is set up of each device and taken away again: the viewing reservations a television refused, a MAC typed,
    /// another recorder's address chosen, the television registered again, with what waits for it going as its slot's,
    /// and taken away. Each is written down for the slot of the device in play, and the television registered again is
    /// in the slot the last one was in.
    func testWhatIsSetUpIsKeptForTheSlotOfTheDeviceInPlay() async throws {
        try await inBothHomes { home in
            let (model, defaults) = (home.model, home.bench.defaults)
            let free = try await self.programmesNotReserved(model, 1)
            await home.television.atTheNextCreate(.answered(code: 15))
            var lines = [self.said(await model.reserveToWatch(free[0]))]
            XCTAssertEqual(defaults.of(home.televisionSlot).text(DefaultsKey.tvViewingRefused), TVDriver.viewingAskedBy)
            XCTAssertEqual(model.pending.map(\.target), [home.televisionSlot])

            let settings = RecorderSettingsState(model: model)
            settings.typedHost = Bench.host
            settings.typedMac = "f8:4e:17:00:00:0c"
            await settings.connect()
            try await self.untilIdle(home)
            XCTAssertEqual(defaults.of(home.recorderSlot).text(DefaultsKey.recorderTypedMac), "f8:4e:17:00:00:0c")
            XCTAssertEqual(defaults.of(home.recorderSlot).text(DefaultsKey.recorderHost), Bench.host)

            expectEqual(await model.registerTV(at: Bench.tvHost, pin: nil), .registered)
            try await self.untilTheTelevisionIsConnected(model)
            XCTAssertEqual(model.tvHost?.slot, home.televisionSlot)
            XCTAssertNotNil(defaults.of(home.televisionSlot).text(DefaultsKey.tvMac))
            XCTAssertNil(defaults.of(home.televisionSlot).text(DefaultsKey.tvViewingRefused))
            try await self.untilIdle(home)

            let waiting = await model.waitingForTheTelevision()
            lines.append("\(waiting ?? -1)")
            expectTrue(await model.takeTheTelevisionAway(counted: waiting), "the television was not taken away")
            XCTAssertEqual(model.televisionSlot, home.televisionSlot)
            XCTAssertNil(defaults.of(home.televisionSlot).text(DefaultsKey.tvHost))
            expectEqual(try await home.store.pendingReservations(), [], "what waited for the television stayed")
            try await until("the recorder never finished its work") { !model.isBusy(for: home.recorderSlot) }
            lines += [model.problem(for: home.recorderSlot) ?? "-", model.problem(for: home.televisionSlot) ?? "-"]
            return lines
        }
    }

    // MARK: - a slot no saved device has

    /// Rows waiting for a recorder and a television that are not saved -- taken off the list of the devices, say --
    /// beside the home's two: each is listed, no connect, no read and no もう一度送る sends it to the devices that are
    /// there, and its delete takes it off the phone with no device asked. Sent to the home's own, it would be made on
    /// a device the reader did not choose; held for good, nothing would ever take it off the phone.
    func testARowOfASlotNoSavedDeviceHasIsListedSentNowhereAndDeletable() async throws {
        let home = try await atHome()
        let model = home.model
        let slots = [DeviceSlot.added(.recorder, id: "gone"), .added(.television, id: "gone"), .recorder, .tv]
        for (place, slot) in slots.enumerated() {
            var row = PendingReservation(request: ReservationRequest(
                title: "サンプル紀行", start: Date().addingTimeInterval(7200), durationSec: 1800, repeatCode: "1",
                broadcastingType: 2, serviceID: 1024, qualityCode: 100, eventID: 4400 + place),
                serviceName: "サンプルテレビ")
            row.target = slot
            try await home.store.queue(row)
        }
        await model.loadPending()
        let created = await home.recorder.asked(Ask.create)
        let held = await home.television.schedules
        await reconnect(model)
        await model.tv?.connect()
        await model.loadReservations()
        await model.loadTVReservations()
        try await untilIdle(home)
        XCTAssertEqual(Set(model.pending.map(\.target)), Set(slots))

        let list = ReservationsState(model: model)
        let heard = await home.recorder.heard.count, calls = await home.television.calls.count
        for row in model.pending {
            XCTAssertNil(model.deviceHost(for: row.target))
            expectNil(await model.resend(row))
            XCTAssertFalse(list.holds(row), "the delete of a row nothing could have in hand was held")
            expectNil(await model.deleteWaiting(row))
        }
        XCTAssertEqual(model.pending, [])
        expectEqual(try await home.store.pendingReservations(), [])
        expectEqual(await home.recorder.asked(Ask.create), created)
        expectEqual(await home.television.schedules, held)
        expectEqual(await home.recorder.heard(since: heard), [], "the recorder was asked about another's row")
        expectEqual(await home.television.calls.count, calls, "the television was asked about another's row")
    }

    // MARK: - what is kept

    private func cells(of bench: Bench) -> [Cell] { everyCell(in: bench.guidePath) }
}

/// One value of a cache's table, as text.
struct Cell {
    let table: String, column: String, text: String
}

/// Everything in the cache at `path` that reads as text: every column of every row of every table, by a connection of
/// its own, so that a table or a column added later is looked at as well.
func everyCell(in path: String) -> [Cell] {
    var connection: OpaquePointer?
    defer { sqlite3_close(connection) }
    XCTAssertEqual(sqlite3_open(path, &connection), SQLITE_OK)
    func rows(_ query: String) -> [[(column: String, text: String)]] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_prepare_v2(connection, query, -1, &statement, nil), SQLITE_OK, query)
        var rows: [[(column: String, text: String)]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(statement)).compactMap { column in
                guard sqlite3_column_type(statement, column) == SQLITE_TEXT,
                      let text = sqlite3_column_text(statement, column),
                      let name = sqlite3_column_name(statement, column) else { return nil }
                return (String(cString: name), String(cString: text))
            })
        }
        return rows
    }
    return rows("SELECT name FROM sqlite_master WHERE type = 'table'").flatMap { $0 }.flatMap { table in
        rows("SELECT * FROM \"\(table.text)\"").flatMap { $0 }
            .map { Cell(table: table.text, column: $0.column, text: $0.text) }
    }
}

/// Nothing `bench` keeps, in its settings or its cache, is under a name of the first recorder or the first television
/// or says one of them: what every flow with the devices in other slots is to leave.
@MainActor
func assertNothingIsOfTheFirstDevices(in bench: Bench, file: StaticString = #filePath, line: UInt = #line) {
    let names = [DefaultsKey.recorderHost, DefaultsKey.recorderMac, DefaultsKey.recorderMacHost,
                 DefaultsKey.recorderWirelessMac, DefaultsKey.recorderTypedMac, DefaultsKey.recorderGivesAGuide,
                 DefaultsKey.recorderProduct, DefaultsKey.recorderTold, DefaultsKey.warnedLowSpace,
                 DefaultsKey.warnedLowSpaceOnUSB, DefaultsKey.tvHost, DefaultsKey.tvMac, DefaultsKey.tvTold,
                 DefaultsKey.tvViewingRefused, DefaultsKey.tvStations]
    let settings = bench.settingsKept
    XCTAssertEqual(names.filter { settings[$0] != nil }, [], "kept under a first device's name", file: file, line: line)
    XCTAssertNotNil(settings[bench.recorderSlot.name(for: DefaultsKey.recorderHost)],
                    "the settings looked at are not the bench's", file: file, line: line)
    let firsts = [DeviceSlot.recorder.rawValue, DeviceSlot.tv.rawValue]
    func saysOne(_ text: String) -> Bool {
        firsts.contains { text == $0 || text.hasPrefix($0 + "|") || text.contains("\"\($0)\"") }
    }
    XCTAssertEqual(settings.filter { ($0.value as? String).map(saysOne) ?? false }.map(\.key), [],
                   "a setting says a first device", file: file, line: line)
    for (name, value) in settings {
        guard let data = value as? Data, let text = String(data: data, encoding: .utf8) else { continue }
        XCTAssertFalse(firsts.contains { text.contains("\"\($0)\"") || text.contains("\"\($0)|") },
                       "\(name) says a first device: \(text)", file: file, line: line)
    }
    let cells = everyCell(in: bench.guidePath)
    XCTAssertFalse(cells.isEmpty, "nothing was read of the cache", file: file, line: line)
    for cell in cells where saysOne(cell.text) || ["recorder_udn", "usb_disk"].contains(cell.text) {
        XCTFail("the cache's \(cell.table).\(cell.column) says \(cell.text)", file: file, line: line)
    }
}
