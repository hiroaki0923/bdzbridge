import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// Devices in slots of their own beside the first recorder's and the first television's: what each is called, what
/// is kept under which name, and that a link's rows, a cache's and a round's are its own slot's and nobody else's.
/// No product code makes such a slot yet, so these tests are what says the package could take one.
@MainActor
final class AnotherSlotTests: XCTestCase {
    private nonisolated static let recorder = DeviceSlot.added(.recorder, id: "k2")
    private nonisolated static let television = DeviceSlot.added(.television, id: "k2")

    // MARK: - what a slot says

    /// The kind is read off the slot's spelling, for the first devices and the added ones alike, and a name this
    /// version does not know is a recorder's. The word on the screens is the kind's.
    func testASlotSaysWhatKindOfDeviceIsInIt() {
        XCTAssertEqual(Self.recorder.rawValue, "recorder:k2")
        XCTAssertEqual(Self.television.rawValue, "tv:k2")
        let kinds: [(DeviceSlot, DeviceKind, String)] = [
            (.recorder, .recorder, "レコーダー"), (Self.recorder, .recorder, "レコーダー"),
            (.tv, .television, "テレビ"), (Self.television, .television, "テレビ"),
            (DeviceSlot(rawValue: "projector"), .recorder, "レコーダー"),
            (DeviceSlot(rawValue: "tvs"), .recorder, "レコーダー"),
        ]
        for (slot, kind, label) in kinds {
            XCTAssertEqual(slot.kind, kind, slot.rawValue)
            XCTAssertEqual(slot.label, label, slot.rawValue)
        }
    }

    /// The first recorder's slot is how an added one's begins, and no key of the one begins as a key of the other
    /// does: what is looked for by the front of a key finds the rows of one device alone.
    func testNoKeyOfOneRecorderBeginsAsAnothers() {
        for (one, other) in [(DeviceSlot.recorder, Self.recorder), (.tv, Self.television)] {
            XCTAssertTrue(one.key("0x1").hasPrefix(one.front))
            XCTAssertTrue(other.key("0x1").hasPrefix(other.front))
            XCTAssertFalse(one.key("0x1").hasPrefix(other.front))
            XCTAssertFalse(other.key("0x1").hasPrefix(one.front))
        }
    }

    /// The first devices' names are the ones on every phone already, to the letter, so that an update moves nothing;
    /// an added device's are its own, and no two devices share one.
    func testANameIsTheFirstDevicesAsItIsAndAnAddedOnesWithItsSlot() {
        XCTAssertEqual(DeviceSlot.recorder.name(for: "recorder_host"), "recorder_host")
        XCTAssertEqual(DeviceSlot.tv.name(for: "tv_host"), "tv_host")
        XCTAssertEqual(Self.recorder.name(for: "recorder_host"), "recorder_host.recorder:k2")
        XCTAssertEqual(Self.television.name(for: "tv_host"), "tv_host.tv:k2")
        let other = DeviceSlot.added(.recorder, id: "k3")
        XCTAssertNotEqual(Self.recorder.name(for: "recorder_host"), other.name(for: "recorder_host"))
    }

    // MARK: - one cache for several devices

    /// One cache holding what two recorders and a television left: each one's text of a recording of the same number,
    /// a row waiting for it, its owner, its USB disk and a type of the guide it gave. Another recorder answering in
    /// one recorder's slot clears and holds what is that slot's alone, and is written down as that slot's owner --
    /// whichever of the two slots it is. Anything else would take a working recorder's queue and texts away for what
    /// happened to another.
    func testAnotherRecorderInOneSlotTakesNothingOfTheOthers() async throws {
        let slots = [DeviceSlot.recorder, Self.recorder, .tv]
        let types = ["td", "bs", "cs"]
        for taken in [DeviceSlot.recorder, Self.recorder] {
            let store = try temporaryStore()
            for (slot, type) in zip(slots, types) {
                try await store.setTitleSummary(of: recordedTitle("0x1", on: slot), slot.rawValue)
                try await store.queue(pending(target: slot))
                try await store.replace([Self.service], broadcasting: type, givenBy: slot)
            }
            for (number, slot) in [DeviceSlot.recorder, Self.recorder].enumerated() {
                expectEqual(try await store.claim(for: Self.description(number + 1), in: slot), .first, slot.rawValue)
                try await store.keep(knownUSBDisk: USBSlot.disk(name: slot.rawValue), in: slot)
            }

            expectEqual(try await store.claim(for: Self.description(9), in: taken, holdingTheQueueWith: "別の機械"),
                        .another, taken.rawValue)

            let left = slots.filter { $0 != taken }
            expectEqual(try await store.titleSummaries(slots.map { rowKey("0x1", on: $0) }),
                        Dictionary(uniqueKeysWithValues: left.map { (rowKey("0x1", on: $0), $0.rawValue) }),
                        "the texts, \(taken.rawValue) taken")
            let held = try await store.pendingReservations().filter { $0.problem != nil }
            XCTAssertEqual(held.map(\.target), [taken], "the rows held, \(taken.rawValue) taken")
            XCTAssertEqual(held.first?.hold, .forAnotherRecorder)
            let counts = try await store.counts()
            for (slot, type) in zip(slots, types) {
                XCTAssertEqual(counts[type]?.programs, slot == taken ? 0 : 1, "\(type), \(taken.rawValue) taken")
                XCTAssertEqual(counts[type]?.refreshed == nil, slot == taken, "\(type)'s mark, \(taken.rawValue) taken")
            }
            for (number, slot) in [DeviceSlot.recorder, Self.recorder].enumerated() {
                expectEqual(try await store.owner(of: slot), Self.description(slot == taken ? 9 : number + 1).udn,
                            "the owner of \(slot.rawValue), \(taken.rawValue) taken")
                expectEqual(try await store.knownUSBDisk(in: slot)?.name, slot == taken ? nil : slot.rawValue,
                            "the disk of \(slot.rawValue), \(taken.rawValue) taken")
            }
        }
    }

    /// A type a recorder answered for with none to give is marked as that recorder's, as one it gave rows of is: with
    /// no mark it would be the first recorder's, and behind for an added one at every connect, which would ask for it
    /// again each time. For the first recorder, what another slot answered for is behind as before.
    func testATypeARecorderHasNoGuideOfIsNotBehindForItAgain() async throws {
        let store = try temporaryStore()
        let now = try XCTUnwrap(RecorderTime.parse("2027-01-10T12:00:00+09:00"))
        _ = try await store.replace([Self.service], broadcasting: "td", givenBy: Self.recorder, at: now)
        try await store.noteNoGuide(broadcasting: "bs4k", notHadBy: Self.recorder, at: now)

        let counts = try await store.counts()
        XCTAssertEqual(counts["bs4k"]?.givenBy, Self.recorder)
        let before = now.addingTimeInterval(-3600)
        XCTAssertEqual(GuideRefresh.staleTypes(counts, of: Self.recorder, since: before, types: ["td", "bs4k"]), [])
        XCTAssertEqual(GuideRefresh.staleTypes(counts, of: .recorder, since: before, types: ["td", "bs4k"]),
                       ["td", "bs4k"])
    }

    // MARK: - what waits

    /// A client made for an added recorder is sent that recorder's row, and leaves the first recorder's of the same
    /// programme waiting as it was; the round says whose it was, which is what the notices are worded by.
    func testARoundSendsOnlyWhatWaitsForItsOwnSlot() async throws {
        let store = try temporaryStore()
        let first = pending(), added = pending(target: Self.recorder)
        try await store.queue(first)
        try await store.queue(added)
        expectEqual(try await store.pendingReservations().count, 2, "one programme for two recorders is two rows")
        let device = DemoRecorder()
        let client = RecorderClient(host: Stub.host, slot: Self.recorder, transport: device)
        let before = first.request.start - 86_400

        let outcome = await PendingQueue.flush(client: client, store: store, now: before)

        XCTAssertEqual(outcome.slot, Self.recorder)
        XCTAssertEqual(outcome.sent.map(\.id), [added.id])
        expectEqual(try await store.pendingReservations(), [first])
        XCTAssertTrue(PendingQueue.hasSomethingToSend([first], for: .recorder, now: before))
        XCTAssertFalse(PendingQueue.hasSomethingToSend([first], for: Self.recorder, now: before))
    }

    /// What is told once of an added device is kept under its own name, and is no answer about the first one. Only the
    /// first recorder's record can be from a version whose rows had no slot in front, so only its ids are read as
    /// today's: put in front of another's, they would name rows of a device they were never about.
    func testWhatWasToldOnceOfAnAddedDeviceIsItsOwn() throws {
        let store = Settings()
        let rows: Set<String> = ["2/1064/12575"]
        for slot in [DeviceSlot.recorder, Self.recorder, .tv, Self.television] {
            KeptOnce(of: slot, in: store).keep(ToldOnce(rows: rows))
        }
        XCTAssertEqual(store.keys, ["recorderTold", "recorderTold.recorder:k2", "tvTold", "tvTold.tv:k2"])
        XCTAssertEqual(KeptOnce(of: .recorder, in: store).read()?.rows, ["recorder|2/1064/12575"])
        XCTAssertEqual(KeptOnce(of: Self.recorder, in: store).read()?.rows, rows)

        KeptOnce(of: Self.recorder, in: store).forget()
        XCTAssertEqual(store.keys, ["recorderTold", "tvTold", "tvTold.tv:k2"])
    }

    // MARK: - what a link reads

    /// Every row a recorder's driver reads over a link in an added slot says that slot: a reservation, a recording of
    /// the internal disk and one of the USB disk. The driver's doors go by it: a recording to play and a reservation to
    /// delete of the first recorder's, with the same number, are turned away.
    func testARecordersRowsSayTheSlotOfItsLink() async throws {
        let world = LinkWorld()
        world.devices[Stub.host] = DemoRecorder(usbDisk: true)
        world.cache = try temporaryStore()
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(slot: Self.recorder, host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")

        let reservations = await driver.reservations()
        XCTAssertEqual(reservations.map { Set($0.map(\.device)) }, [Self.recorder])
        var titles: [RecordedTitle] = []
        _ = await driver.titles { list, _ in titles = list }
        XCTAssertEqual(Set(titles.map(\.device)), [Self.recorder])
        XCTAssertTrue(titles.contains { $0.readFrom != nil }, "set up wrong: no recording of the USB disk was read")
        XCTAssertTrue(titles.contains { $0.readFrom == nil },
                      "set up wrong: no recording of the internal disk was read")
        XCTAssertTrue(titles.allSatisfy { $0.listKey.rawValue.hasPrefix(Self.recorder.front) })

        var anothers = try XCTUnwrap(titles.first)
        anothers.device = .recorder
        let played = await driver.play(anothers, "play")
        XCTAssertEqual(played, .notDone(RecorderDriver.notTheRecordersRecording))
        var reserved = try XCTUnwrap(reservations?.first)
        reserved.device = .recorder
        let (deleted, _) = await driver.cancel(reserved)
        XCTAssertNil(deleted, "another recorder's reservation was deleted")

        // A recording's protect, its delete and its details go by the same door. The recorder holds a recording of
        // its own under the number, which is what it would protect or delete, and a delete cannot be undone.
        let own = try XCTUnwrap(titles.first { $0.readFrom == nil && !$0.protected && !$0.recording })
        var same = own
        same.device = .recorder
        var taken = 0
        let refusedAProtect = await driver.protect(same, true) { taken += 1 }
        XCTAssertEqual(refusedAProtect.altered, .notDone(RecorderDriver.notTheRecordersRecording))
        let refusedADelete = await driver.delete(same) { taken += 1 }
        XCTAssertEqual(refusedADelete.altered, .notDone(RecorderDriver.notTheRecordersRecording))
        expectNil(await driver.detail(of: same)?.summary)
        XCTAssertEqual(taken, 0)
        var after: [RecordedTitle] = []
        _ = await driver.titles { list, _ in after = list }
        XCTAssertEqual(after.map(\.id), titles.map(\.id), "another recorder's recording was deleted")
        XCTAssertEqual(after.first { $0.id == own.id }?.protected, false)
        // Its own goes through, so that nothing above was turned away for anything but whose it is.
        let protected = await driver.protect(own, true) { taken += 1 }
        XCTAssertEqual(protected.altered, .done(saying: nil))
        _ = await driver.titles { list, _ in after = list }
        XCTAssertEqual(after.first { $0.id == own.id }?.protected, true)
        let freed = await driver.protect(own, false) { taken += 1 }
        XCTAssertEqual(freed.altered, .done(saying: nil))
        let deletedItsOwn = await driver.delete(own) { taken += 1 }
        XCTAssertEqual(deletedItsOwn.altered, .done(saying: nil))
        XCTAssertEqual(taken, 3)
        _ = await driver.titles { list, _ in after = list }
        XCTAssertEqual(after.map(\.id), titles.map(\.id).filter { $0 != own.id })
    }

    /// The same of a television's reservations and recordings.
    func testATelevisionsRowsSayTheSlotOfItsLink() async throws {
        let start = TVDriverBench.start
        let television = DemoTV(holding: [TVDriverBench.drama, TVDriverBench.reminder],
                                recordings: [.init(contentID: 1, start: start)], diskMB: 4000)
        await television.knows("BDBridge:test", cookie: "kept")
        let world = LinkWorld()
        world.devices[Stub.host] = television
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                            cookieReceived: Date().addingTimeInterval(-86_400),
                                                            cookieMaxAge: 1_209_600))
        let driver = TVDriver(credentials: credentials, nickname: "RecBridge", inFront: { true },
                              titlesWait: TVTitlesWait(every: .milliseconds(5), for: 0.1))
        let link = DeviceLink(slot: Self.television, host: Stub.host, session: SessionState(device: nil),
                              driver: driver, environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(driver.canBeAsked, world.problem ?? "no reason given")

        let reservations = await driver.reservations()
        XCTAssertEqual(reservations?.map(\.device), [Self.television, Self.television])
        XCTAssertEqual(reservations.map { Set($0.map(\.kind)) }, [.recording, .viewing])
        var titles: [RecordedTitle] = []
        _ = await driver.titles { titles = $0.rows }
        XCTAssertEqual(titles.map(\.device), [Self.television])

        // Its doors for a recording go by the slot too: the first television's under the same uri is neither
        // protected, deleted nor played, and nothing is asked of the television for it.
        let own = try XCTUnwrap(titles.first)
        var same = own
        same.device = .tv
        let calls = await television.calls.count
        var taken = 0
        let refusedAProtect = await driver.protect(same, true) { taken += 1 }
        XCTAssertEqual(refusedAProtect.altered, .notDone(TVDriver.notTheTelevisionsRecording))
        let refusedADelete = await driver.delete(same) { taken += 1 }
        XCTAssertEqual(refusedADelete.altered, .notDone(TVDriver.notTheTelevisionsRecording))
        let refusedAPlay = await driver.play(same) { taken += 1 }
        XCTAssertEqual(refusedAPlay.pressed, .notDone(TVDriver.notTheTelevisionsRecording))
        let refusedASwitchOn = await driver.switchOnAndPlay(same) { taken += 1 }
        XCTAssertEqual(refusedASwitchOn.pressed, .notDone(TVDriver.notTheTelevisionsRecording))
        XCTAssertEqual(taken, 0)
        expectEqual(await television.calls.count, calls, "the television was asked about another's recording")
        expectEqual(await television.recordings.map(\.protected), [false])
        // Its own goes through.
        let protected = await driver.protect(own, true) { taken += 1 }
        XCTAssertEqual(protected.altered, .done(saying: nil))
        XCTAssertEqual(taken, 1)
        expectEqual(await television.recordings.map(\.protected), [true])
    }

    // MARK: - a run

    /// A bulk delete walks an added recorder's rows through its driver and takes them out of its list, and passes over
    /// a row of a slot neither device of the run has, the first recorder's with the same number: another recorder's
    /// recording would otherwise be deleted in its place.
    func testABulkDeleteGoesOverTheRecorderAtItsOwnSlot() async throws {
        let (_, driver, recorder) = try await linked([
            "X_GetTitleDetail": [RecorderDriverBench.detail], "X_DeleteTitle": [Stub.soap("X_DeleteTitle")],
        ])
        let own = recordedTitle("0x1", on: Self.recorder), anothers = recordedTitle("0x1")
        let said = Said([own, recordedTitle("0x2", on: Self.recorder)])
        let runs = BulkRuns(away: { false }, hold: { {} }, inPlay: { said }, ended: { _ in })

        runs.startBulk(.delete, over: [own, anothers], recorder: (Self.recorder, driver, said), television: nil)
        XCTAssertTrue(runs.isOnTheRecorder)
        XCTAssertFalse(runs.isOnTheTelevision)
        await runs.task?.value

        let job = try XCTUnwrap(runs.job)
        XCTAssertTrue(job.finished)
        XCTAssertEqual(job.changed, [own.listKey])
        XCTAssertEqual(job.skipped.map(\.id), [anothers.listKey])
        XCTAssertEqual(said.titles.map(\.id), ["0x2"])
        expectEqual(await recorder.actions.filter { $0 == "X_DeleteTitle" }.count, 1)
    }

    /// A scan for duplicates over an added recorder keeps each text under that recorder's key, in memory and in the
    /// cache, where the first recorder's of the same number stays as it was.
    func testAScanKeepsTheTextsUnderTheRecordersOwnKeys() async throws {
        let (_, driver, _) = try await linked(["X_GetTitleDetail": [RecorderDriverBench.detail]])
        let store = try temporaryStore()
        try await store.setTitleSummary(of: recordedTitle("c1"), "最初のレコーダーの録画")
        let said = Said([recordedTitle("c1", title: "サンプル", on: Self.recorder),
                         recordedTitle("c2", title: "サンプル", on: Self.recorder)])
        let runs = BulkRuns(away: { false }, hold: { {} }, inPlay: { said }, ended: { _ in })

        runs.startScan(of: Self.recorder, through: driver, store: store, said: said)
        await runs.task?.value

        XCTAssertNil(runs.job?.stopped)
        XCTAssertEqual(runs.job?.devices, [Self.recorder])
        let keys = ["c1", "c2"].map { rowKey($0, on: Self.recorder) }
        XCTAssertEqual(said.summaries, [keys[0]: "あらすじ", keys[1]: "あらすじ"])
        expectEqual(try await store.titleSummaries(keys), said.summaries)
        expectEqual(try await store.titleSummaries([rowKey("c1")]), [rowKey("c1"): "最初のレコーダーの録画"])
    }

    // MARK: - what the tests start from

    /// The links the tests made, kept while a test runs: their drivers hold them weakly.
    private var links: [DeviceLink] = []

    /// A recorder's driver on a connected link in the added recorder's slot, to a recorder that answers as
    /// `answers` say.
    private func linked(_ answers: [String: [HTTPResponse]]) async throws
        -> (LinkWorld, RecorderDriver, PlayingRecorder) {
        let world = LinkWorld()
        let recorder = try PlayingRecorder(answers, silentTo: [], udn: DeviceLinkTests.udn, product: nil)
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(slot: Self.recorder, host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        link.owner = world
        links.append(link)
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        await recorder.forget()
        return (world, driver, recorder)
    }

    /// A station with one programme, for a type of the guide with something in it.
    private nonisolated static let service = GuideService(serviceID: 1024, name: "サンプルテレビ", programs: [
        GuideProgram(serviceID: 1024, eventID: 1, start: Date(timeIntervalSince1970: 1_790_000_000),
                     end: Date(timeIntervalSince1970: 1_790_001_800), title: "サンプル番組"),
    ])

    /// A recorder told apart by the last digit of its MAC, Sony's OUI kept and the rest zeroed.
    private nonisolated static func description(_ last: Int) -> RecorderDescription {
        RecorderDescription(host: Stub.host, port: 64220, friendlyName: "サンプルレコーダー", product: "BDZ",
                            model: "BDZ-SAMPLE", udn: "uuid:00000000-0000-0000-0000-f84e1700000\(last)",
                            epgCapable: true, location: "http://\(Stub.host):64220/description.xml", via: "manual")
    }

    /// What the recorder said, as far as a run reads and writes it.
    private final class Said: DuplicatesHeld {
        var titles: [RecordedTitle]
        var titlesLoaded = true
        var summaries: [RowKey: String] = [:]
        var fixedBlurbs: Set<Duplicates.Blurb> = []
        var duplicates: [DuplicateSet] = []
        var lookedForDuplicates = false
        func recomputeDuplicates() {}
        init(_ titles: [RecordedTitle]) { self.titles = titles }
    }

    /// The settings, in memory.
    private final class Settings: KeptData, @unchecked Sendable {
        private var kept: [String: Data] = [:]
        var keys: [String] { kept.keys.sorted() }
        func data(forKey key: String) -> Data? { kept[key] }
        func set(_ data: Data, forKey key: String) { kept[key] = data }
        func removeData(forKey key: String) { kept[key] = nil }
    }
}
