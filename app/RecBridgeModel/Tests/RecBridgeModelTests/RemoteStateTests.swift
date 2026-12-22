import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The remote as the reader works it (`RemoteState`), over the model's entries for it (`AppModelRemote.swift`): the
/// devices it is offered for and the one it opens on, kept on the phone outside the demo and in memory in it; each
/// page's buttons for the recorder and for televisions that list all their keys, fewer or none; the power read as
/// it opens and the note it gives, and a television's read again every few seconds while the remote is turned to it;
/// the buttons that cannot be pressed, and the power's button that means what the screen shows; the presses, one at a
/// time with no more than ten waiting; what each press can come to, on either device; and the question before the
/// recorder is switched on. Against the demo's recorder and television behind doors of the test's own
/// (`KeyedRecorder`, `KeyedTelevision`). What a key does to a device, and what is sent for it, are the drivers', held
/// in RecorderKit's tests.
@MainActor
final class RemoteStateTests: XCTestCase {
    private static let key = "X_InputRemoteKey", status = "X_GetPlayStatus", power = "X_PowerControl"

    /// A model connected to `recorder` over a guide already cached, and to `television`, with a registration it
    /// knows, when there is one. With `looksPassAtOnce`, every pause between two looks is over at once.
    private func connected(_ recorder: KeyedRecorder, _ television: KeyedTelevision? = nil,
                           looksPassAtOnce: Bool = false) async throws -> AppModel {
        let bench = try aBench()
        if looksPassAtOnce { bench.letTheLooksGo() }
        try await bench.cacheAGuide()
        let model: AppModel
        if let television {
            model = bench.model(recorder: recorder, television: television,
                                credentials: await registered(with: television.television))
        } else {
            model = bench.model(recorder: recorder)
        }
        await model.start()
        try await untilConnected(model)
        if television != nil { try await untilTheTelevisionIsConnected(model) }
        return model
    }

    /// Every button the remote offers the device it is turned to, page by page, and then the power's.
    private func faces(_ remote: RemoteState) -> [RemoteFace] {
        RemotePage.allCases.flatMap { remote.blocks(on: $0).flatMap(\.faces) } + [remote.powerFace].compactMap { $0 }
    }

    /// The button of that id the remote offers the device it is turned to, on any page or as the power's.
    private func face(_ id: String, _ remote: RemoteState) throws -> RemoteFace {
        try XCTUnwrap(faces(remote).first { $0.id == id }, "the remote offers no \(id)")
    }

    /// Presses the buttons of those ids, in turn.
    private func press(_ ids: String..., on remote: RemoteState) throws {
        for id in ids { remote.press(try face(id, remote)) }
    }

    /// The blocks as the ids of their buttons, a line to a block: `row`, `pad` or `grid` with its columns, and the
    /// ids in order.
    private func ids(_ blocks: [RemoteBlock]) -> [String] {
        blocks.map { block in
            switch block {
            case .row(let faces): "row " + faces.map(\.id).joined(separator: " ")
            case .pad(let up, let left, let confirm, let right, let down):
                "pad " + [up, left, confirm, right, down].map(\.id).joined(separator: " ")
            case .grid(let columns, let faces): "grid\(columns) " + faces.map(\.id).joined(separator: " ")
            }
        }
    }

    private static let numbers = "grid3 " + (1...12).map { "num\($0)" }.joined(separator: " ")

    // MARK: - the devices

    /// The remote is offered for the devices set up, the recorder first: none with nothing set up, the recorder
    /// once one is, a television once one is added, alone in a home with no recorder. It opens on the first.
    func testTheRemoteIsOfferedForTheDevicesSetUpTheRecorderFirst() async throws {
        let nothing = try aBench().modelWithNoRecorder()
        XCTAssertEqual(nothing.remoteDevices, [])
        XCTAssertFalse(nothing.offersRemote)
        XCTAssertNil(RemoteState(model: nothing).device)

        let recorderAlone = try await connected(KeyedRecorder())
        XCTAssertEqual(recorderAlone.remoteDevices, [.recorder])
        XCTAssertTrue(recorderAlone.offersRemote)

        let both = try await connected(KeyedRecorder(), KeyedTelevision())
        XCTAssertEqual(both.remoteDevices, [.recorder, .tv])
        XCTAssertEqual(RemoteState(model: both).device, .recorder)

        let television = DemoTV()
        let televisionAlone = try aBench().modelWithNoRecorder(television: television,
                                                               credentials: await registered(with: television))
        XCTAssertEqual(televisionAlone.remoteDevices, [.tv])
        XCTAssertTrue(televisionAlone.offersRemote)
        XCTAssertEqual(RemoteState(model: televisionAlone).device, .tv)
    }

    /// The device chosen is kept on the phone and opened on next time, while it is still offered; a device chosen
    /// that is not offered now is not gone by. In the demo the choice is kept in memory alone: the one saved is not
    /// opened on and not written over, and the demo's goes with the demo.
    func testTheChoiceIsKeptAndReadBackAndInTheDemoKeptInMemoryAlone() async throws {
        let model = try await connected(KeyedRecorder(), KeyedTelevision())
        let remote = RemoteState(model: model)
        remote.choose(.tv)
        XCTAssertEqual(remote.device, .tv)
        XCTAssertEqual(model.defaults.string(forKey: DefaultsKey.remoteDevice), "tv")
        XCTAssertEqual(RemoteState(model: model).device, .tv, "the choice was not opened on")

        // Saved and not offered as the remote opens, the television is not gone by once it is added either.
        let bench = try aBench()
        try await bench.cacheAGuide()
        let television = DemoTV()
        let added = bench.model(recorder: KeyedRecorder(), television: television,
                                credentials: await registered(with: television), saved: false)
        await added.start()
        try await untilConnected(added)
        added.defaults.set("tv", forKey: DefaultsKey.remoteDevice)
        let before = RemoteState(model: added)
        XCTAssertEqual(before.device, .recorder, "a device not offered was gone by")
        expectEqual(await added.registerTV(at: Bench.tvHost, pin: nil), .registered)
        XCTAssertEqual(added.remoteDevices, [.recorder, .tv])
        XCTAssertEqual(before.device, .recorder, "a device saved and not offered as the remote opened was turned to")

        await model.enterDemo()
        try await untilIdle(model)
        XCTAssertEqual(model.remoteDevices, [.recorder], "the real television was offered in the demo")
        expectEqual(await model.findTV(at: DemoTV.host), .on(model: DemoTV.model))
        expectEqual(await model.registerTV(at: DemoTV.host, pin: nil), .pinNeeded)
        expectEqual(await model.registerTV(at: DemoTV.host, pin: DemoTV.pin), .registered)
        try await untilTheTelevisionIsConnected(model)
        XCTAssertEqual(model.remoteDevices, [.recorder, .tv])

        let inTheDemo = RemoteState(model: model)
        XCTAssertEqual(inTheDemo.device, .recorder, "the choice saved was opened on in the demo")
        inTheDemo.choose(.tv)
        XCTAssertEqual(RemoteState(model: model).device, .tv, "the demo's choice was not kept")
        inTheDemo.choose(.recorder)
        XCTAssertEqual(RemoteState(model: model).device, .recorder)
        XCTAssertEqual(model.defaults.string(forKey: DefaultsKey.remoteDevice), "tv", "the demo wrote the choice saved")

        await model.leaveDemo()
        try await untilIdle(model)
        XCTAssertNil(model.demoRemoteDevice, "the demo's choice outlived it")
        XCTAssertEqual(model.remoteDevices, [.recorder, .tv])
        XCTAssertEqual(RemoteState(model: model).device, .tv, "the choice saved was not opened on after the demo")
    }

    // MARK: - the buttons

    /// The recorder's three pages, in Sony's own app's order, every button of its table on one of them or as the
    /// power's, and each button pressing the key of its place.
    func testTheRecordersPages() async throws {
        let remote = RemoteState(model: try await connected(KeyedRecorder()))

        XCTAssertEqual(ids(remote.blocks(on: .basic)), [
            "row guide home options", "pad up left confirm right down", "row back description",
            "row previous rewind play fastForward next", "row replay pause stop skip", "row terrestrial bs cs fourK",
        ])
        XCTAssertEqual(ids(remote.blocks(on: .numbers)), [
            Self.numbers, "row tenKey", "row channelDown channelUp", "row blue red green yellow", "row data",
        ])
        XCTAssertEqual(ids(remote.blocks(on: .more)), [
            "row display audio subtitles", "row record chapter delete", "row popUpMenu tray input",
        ])
        XCTAssertEqual(remote.powerFace?.id, "power")

        let pressed = RemotePage.allCases.flatMap { remote.blocks(on: $0).flatMap(\.faces) }
            .map { RemoteLayout.recorderKeys[$0.id]?.name ?? "?" }
        XCTAssertEqual(pressed, [
            "PROGRAM_LIST", "HOME", "TOOL", "UP", "LEFT", "EXEC", "RIGHT", "DOWN", "BACK", "TITLE_INFO",
            "PREV", "FR", "PLAY", "FF", "NEXT", "REPLAY", "PAUSE", "PLAY_STOP", "SKIP", "DTRR", "BS", "CS", "BSCS4K",
        ] + (1...9).map { "10KEY_\($0)" } + [
            "10KEY_0", "10KEY_11", "10KEY_12", "BS_10KEY", "CH_DOWN", "CH_UP", "BLUE", "RED", "GREEN", "YELLOW", "D",
            "DISPLAY", "AUDIO_SELECT", "CAPTION_SELECT", "REC", "MARK", "CLEAR", "DVD_MENU", "OPEN_CLOSE",
            "INPUT_SELECT",
        ])
        XCTAssertEqual(RemoteLayout.recorderKeys["power"], .power)
        XCTAssertEqual(Set(pressed + ["POWER"]), Set(RecorderRemoteKey.all.map(\.name)),
                       "a key of the recorder's table is on no button, or a button presses none of them")
        XCTAssertEqual(pressed.count + 1, RecorderRemoteKey.all.count)
        expectFaces(faces(remote))
    }

    /// A television that lists every key the remote has a button for: its three pages, each button by the name its
    /// list gives the key, the 12 by `Enter` where the list has no `Num12`, and the power's.
    func testATelevisionsPages() async throws {
        let television = KeyedTelevision()
        let model = try await connected(KeyedRecorder(), television)
        let remote = RemoteState(model: model)
        remote.choose(.tv)

        XCTAssertEqual(ids(remote.blocks(on: .basic)), [
            "row guide home input", "pad up left confirm right down", "row back actionMenu display",
            "row volumeDown mute volumeUp", "row channelDown channelUp", "row tv terrestrial bscs fourK recordings",
        ])
        XCTAssertEqual(ids(remote.blocks(on: .numbers)), [
            Self.numbers, "row tenKey", "row blue red green yellow", "row data",
        ])
        XCTAssertEqual(ids(remote.blocks(on: .more)), [
            "row previous rewind play fastForward next", "row pause stop record", "row audio subtitles",
            "row satellite link help", "row hdmi1 hdmi2 hdmi3 hdmi4",
        ])
        XCTAssertEqual(remote.powerFace?.id, "power")

        let names = RemotePage.allCases.flatMap { remote.blocks(on: $0).flatMap(\.faces) }
            .map { RemoteLayout.televisionNames[$0.id] ?? [] }
        XCTAssertEqual(names, [
            ["EPG"], ["Home"], ["TvInput"], ["Up"], ["Left"], ["Confirm"], ["Right"], ["Down"], ["Return"],
            ["ActionMenu"], ["Display"], ["VolumeDown"], ["Mute"], ["VolumeUp"], ["ChannelDown"], ["ChannelUp"], ["Tv"],
            ["Digital"], ["BSCS"], ["AdvancedBSCS"], ["OneTouchView"],
        ] + (1...9).map { ["Num\($0)"] } + [
            ["Num0"], ["Num11"], ["Num12", "Enter"], ["TenKey"], ["Blue"], ["Red"], ["Green"], ["Yellow"], ["Ddata"],
            ["Prev"], ["Rewind"], ["Play"], ["Forward"], ["Next"], ["Pause"], ["Stop"], ["Rec"], ["MediaAudioTrack"],
            ["SubTitle"], ["TvSatellite"], ["SyncMenu"], ["Help"], ["Hdmi1"], ["Hdmi2"], ["Hdmi3"], ["Hdmi4"],
        ])
        XCTAssertEqual(RemoteLayout.televisionNames["power"], [TVDriver.powerKey])
        expectFaces(faces(remote))

        await television.television.turn("active")
        await remote.opened()
        try press("num12", "num10", on: remote)
        try await until("the keys never reached the television") { await television.keys.count == 2 }
        expectEqual(await television.keys, ["Enter", "Num0"])
    }

    /// A television that lists fewer keys offers fewer buttons: a row without the ones it has not, a row of none
    /// left out, a pad missing a button offered as a row of the rest, no power's button without its power key; the 12
    /// by `Num12` before `Enter` where both are listed. One that lists none offers no button and says so, and a press
    /// meant for another device sends it nothing.
    func testATelevisionListingFewerKeysOffersFewerButtons() async throws {
        let left = ["Mute", "Confirm", "TvSatellite", "SyncMenu", "Help", TVDriver.powerKey]
        let television = KeyedTelevision(listing: DemoTV.remoteKeys.map(\.name).filter { !left.contains($0) }
                                             + ["Num12"])
        let model = try await connected(KeyedRecorder(), television)
        let remote = RemoteState(model: model)
        remote.choose(.tv)

        XCTAssertEqual(ids(remote.blocks(on: .basic)), [
            "row guide home input", "row up left right down", "row back actionMenu display", "row volumeDown volumeUp",
            "row channelDown channelUp", "row tv terrestrial bscs fourK recordings",
        ])
        XCTAssertEqual(ids(remote.blocks(on: .numbers)), [
            Self.numbers, "row tenKey", "row blue red green yellow", "row data",
        ])
        XCTAssertEqual(ids(remote.blocks(on: .more)), [
            "row previous rewind play fastForward next", "row pause stop record", "row audio subtitles",
            "row hdmi1 hdmi2 hdmi3 hdmi4",
        ])
        XCTAssertNil(remote.powerFace)
        XCTAssertNil(remote.note)

        await television.television.turn("active")
        await remote.opened()
        try press("num12", on: remote)
        try await until("the key never reached the television") { await television.keys.count == 1 }
        expectEqual(await television.keys, ["Num12"], "the 12 went by another name than the first listed")

        let none = KeyedTelevision(listing: [])
        let listingNone = try await connected(KeyedRecorder(), none)
        let unlisted = RemoteState(model: listingNone)
        unlisted.choose(.tv)
        for page in RemotePage.allCases { XCTAssertEqual(unlisted.blocks(on: page), [], "a button on \(page)") }
        XCTAssertNil(unlisted.powerFace)
        XCTAssertNil(listingNone.problem(for: .tv))
        XCTAssertEqual(unlisted.note, RemoteState.noKeys)
        await none.television.turn("active")
        unlisted.press(RemoteLayout.home)
        unlisted.press(RemoteLayout.power)
        try await Task.sleep(for: .milliseconds(100))
        expectEqual(await none.keys, [], "a button the television has not was pressed on it")
    }

    /// A television whose list lacks the four direct inputs and `AdvancedBSCS` is offered none of the five, and the
    /// row of the inputs is left out whole; one that lists them is offered them, and a press of the second input
    /// reaches it as `Hdmi2`.
    func testTheDirectInputsAndTheFourKButtonFollowTheList() async throws {
        let five = ["Hdmi1", "Hdmi2", "Hdmi3", "Hdmi4", "AdvancedBSCS"]
        let without = KeyedTelevision(listing: DemoTV.remoteKeys.map(\.name).filter { !five.contains($0) })
        let bare = RemoteState(model: try await connected(KeyedRecorder(), without))
        bare.choose(.tv)
        let offered = RemotePage.allCases.flatMap { bare.blocks(on: $0).flatMap(\.faces) }.map(\.id)
        XCTAssertTrue(Set(offered).isDisjoint(with: ["hdmi1", "hdmi2", "hdmi3", "hdmi4", "fourK"]))
        XCTAssertEqual(ids(bare.blocks(on: .basic)).last, "row tv terrestrial bscs recordings")
        XCTAssertEqual(ids(bare.blocks(on: .more)).last, "row satellite link help", "an empty row was left behind")

        let with = KeyedTelevision()
        let remote = RemoteState(model: try await connected(KeyedRecorder(), with))
        remote.choose(.tv)
        XCTAssertTrue(ids(remote.blocks(on: .more)).contains("row hdmi1 hdmi2 hdmi3 hdmi4"))
        XCTAssertTrue(ids(remote.blocks(on: .basic)).contains("row tv terrestrial bscs fourK recordings"))
        await with.television.turn("active")
        await remote.opened()
        try press("hdmi2", on: remote)
        try await until("the key never reached the television") { await with.keys.count == 1 }
        expectEqual(await with.keys, ["Hdmi2"])
    }

    /// A television not reached since the app started has no list either: what went wrong with it is said, and not
    /// that it listed no keys.
    func testATelevisionNotReachedSaysWhatWentWrongAndNotThatItListedNoKeys() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let model = bench.model(recorder: KeyedRecorder(), television: SilentRecorder(),
                                credentials: MemoryTVCredentials())
        await model.start()
        try await untilConnected(model)
        try await until("the television's connect never ended") {
            model.tv?.session.connecting == false && model.tv?.session.unreachable == true
        }
        let remote = RemoteState(model: model)
        remote.choose(.tv)
        XCTAssertEqual(model.tvRemoteKeys, [])
        let problem = try XCTUnwrap(model.problem(for: .tv), "the television's silence was not said")
        XCTAssertEqual(remote.note, problem)
        XCTAssertNotEqual(remote.note, RemoteState.noKeys)
    }

    // MARK: - the power, and what is said of it

    /// As the remote opens the power is read: nothing said of a device that is on, the standby line of one in
    /// standby. A television in standby has its buttons other than the power's subdued; a recorder in standby has
    /// not, a press of one of them asking to switch it on. On both devices.
    func testTheRemoteOpensOnThePowerRead() async throws {
        let television = KeyedTelevision()
        let model = try await connected(KeyedRecorder(), television)
        let remote = RemoteState(model: model)
        await remote.opened()
        XCTAssertNil(remote.note)
        XCTAssertFalse(remote.subdued)

        expectEqual(await model.press(.power), .pressed, "the recorder was not put into standby")
        let inStandby = RemoteState(model: model)
        await inStandby.opened()
        XCTAssertEqual(inStandby.note, RemoteState.recorderInStandby)
        XCTAssertFalse(inStandby.subdued, "a recorder in standby had its buttons subdued")

        inStandby.choose(.tv)
        try await until("the television's standby was never said") { inStandby.note == RemoteState.televisionInStandby }
        XCTAssertTrue(inStandby.subdued)

        await television.television.turn("active")
        let active = RemoteState(model: model)
        XCTAssertEqual(active.device, .tv)
        await active.opened()
        XCTAssertNil(active.note)
        XCTAssertFalse(active.subdued)
        XCTAssertNil(active.progress)
    }

    /// A television in standby has its buttons other than the power's subdued: a press of one is sent nothing and
    /// says nothing, and its power's button goes. A recorder in standby has none subdued: a press of one asks.
    func testATelevisionInStandbyTakesItsPowersButtonAloneAndARecorderInStandbyAsks() async throws {
        let recorder = KeyedRecorder(), television = KeyedTelevision()
        let model = try await connected(recorder, television)
        expectEqual(await model.press(.power), .pressed, "the recorder was not put into standby")
        let remote = RemoteState(model: model, poll: .seconds(60))
        await remote.opened()
        XCTAssertEqual(remote.note, RemoteState.recorderInStandby)
        XCTAssertFalse(remote.subdued, "a recorder in standby had its buttons subdued")
        try press("home", on: remote)
        try await until("a key on the recorder in standby did not ask") { remote.isAsking }
        remote.askClosed()

        remote.choose(.tv)
        try await until("the television's standby was never said") { remote.subdued }
        let heard = await television.heard.count
        try press("home", "volumeUp", "num1", on: remote)
        try await Task.sleep(for: .milliseconds(300))
        expectEqual(await television.heard.count, heard, "a press of a subdued button reached the television")
        XCTAssertNil(remote.failure, "a press of a subdued button said something")
        XCTAssertEqual(remote.note, RemoteState.televisionInStandby)
        try press("power", on: remote)
        try await until("the power's button never reached the television") { await television.keys == ["TvPower"] }
    }

    /// While the remote is turned to a television its power is read again every `poll`, quietly: switched on behind
    /// the remote's back, with its own remote, the television has its buttons back, and switched off, loses them.
    /// A read with no clear answer keeps what was known.
    func testATelevisionsPowerIsFollowedWhileTheRemoteIsTurnedToIt() async throws {
        let television = KeyedTelevision()
        let model = try await connected(KeyedRecorder(), television)
        let remote = RemoteState(model: model, poll: .milliseconds(50))
        remote.choose(.tv)
        await remote.opened()
        try await until("the television's standby was never said") { remote.subdued }

        await television.television.turn("active")
        try await until("the television switched on was never followed") { !remote.subdued && remote.note == nil }
        await television.television.turn("standby")
        try await until("the television switched off was never followed") {
            remote.subdued && remote.note == RemoteState.televisionInStandby
        }

        // One read lost, and the read after it held, so that nothing says the power meanwhile.
        await television.hold("getPowerStatus")
        try await until("the power was never read again") { await television.holding == 1 }
        await television.silenceNext("getPowerStatus")
        let reads = await television.heard.filter { $0 == "getPowerStatus" }.count
        await television.letTheFirstGo()
        try await until("the read after the lost one never came") {
            let read = await television.heard.filter { $0 == "getPowerStatus" }.count
            let holding = await television.holding
            return read == reads + 1 && holding == 1
        }
        XCTAssertEqual(remote.power, .standby, "a read with no clear answer took what was known away")
        XCTAssertTrue(remote.subdued)
        await television.letGo()
        remote.closed()
    }

    /// The recorder's power is not read over and over: turned to the recorder, the remote reads it as it opens and
    /// nothing more, and nothing of the television's; turned to the television, it reads the television's again
    /// and again; turned back, it reads the recorder's once, and the television's no more.
    func testNoPowerIsReadAgainAndAgainWhileTheRemoteIsTurnedToTheRecorder() async throws {
        let recorder = KeyedRecorder(), television = KeyedTelevision()
        let model = try await connected(recorder, television)
        func recorderReads() async -> Int { await recorder.heard.filter { $0 == Self.status }.count }
        func televisionReads() async -> Int { await television.heard.filter { $0 == "getPowerStatus" }.count }
        let remote = RemoteState(model: model, poll: .milliseconds(50))
        let recorderBefore = await recorderReads(), televisionBefore = await televisionReads()
        await remote.opened()
        try await Task.sleep(for: .milliseconds(500))
        expectEqual(await recorderReads(), recorderBefore + 1, "the recorder's power was read again and again")
        expectEqual(await televisionReads(), televisionBefore, "the television's power was read for the recorder")

        remote.choose(.tv)
        try await until("the television's power was never read again and again") {
            await televisionReads() >= televisionBefore + 3
        }
        remote.choose(.recorder)
        try await until("the recorder's power was not read as it was chosen") {
            await recorderReads() == recorderBefore + 2
        }
        // A read of the television's may have been out as the remote was turned away.
        try await Task.sleep(for: .milliseconds(100))
        let televisionAfter = await televisionReads()
        try await Task.sleep(for: .milliseconds(500))
        expectEqual(await televisionReads(), televisionAfter, "the television's power was read for the recorder")
        expectEqual(await recorderReads(), recorderBefore + 2, "the recorder's power was read again and again")
        remote.closed()
    }

    /// The reads every `poll` end with the opening: once the remote has closed, and once the screen has let go of
    /// the state, which the reads do not keep.
    func testTheTelevisionsPowerIsReadNoMoreOnceTheRemoteIsClosedOrLetGoOf() async throws {
        let television = KeyedTelevision()
        let model = try await connected(KeyedRecorder(), television)
        func reads() async -> Int { await television.heard.filter { $0 == "getPowerStatus" }.count }

        let closing = RemoteState(model: model, poll: .milliseconds(50))
        closing.choose(.tv)
        await closing.opened()
        var before = await reads()
        try await until("the television's power was never read again") { await reads() >= before + 2 }
        closing.closed()
        try await Task.sleep(for: .milliseconds(100))
        before = await reads()
        try await Task.sleep(for: .milliseconds(500))
        expectEqual(await reads(), before, "the television's power was read once the remote had closed")

        var held: RemoteState? = RemoteState(model: model, poll: .milliseconds(50))
        weak var letGo = held
        held?.choose(.tv)
        await held?.opened()
        before = await reads()
        try await until("the television's power was never read again") { await reads() >= before + 2 }
        held = nil
        try await until("the reads kept the state") { letGo == nil }
        before = await reads()
        try await Task.sleep(for: .milliseconds(500))
        expectEqual(await reads(), before, "the television's power was read once the state was let go of")
    }

    /// The room kept for a note beside the power's button is the longer of the two notes of a device in standby.
    func testTheLongestStandbyNoteIsOneOfTheTwoAndNeitherIsLonger() {
        let notes = [RemoteState.televisionInStandby, RemoteState.recorderInStandby]
        XCTAssertTrue(notes.contains(RemoteState.longestStandbyNote))
        XCTAssertTrue(notes.allSatisfy { $0.count <= RemoteState.longestStandbyNote.count })
    }

    /// The television's power is not read while the app is away, and is read again from the first tick after it is
    /// back, the remote having stayed open all the while.
    func testTheTelevisionsPowerIsNotReadWhileTheAppIsAway() async throws {
        let television = KeyedTelevision()
        let model = try await connected(KeyedRecorder(), television)
        func reads() async -> Int { await television.heard.filter { $0 == "getPowerStatus" }.count }

        let remote = RemoteState(model: model, poll: .milliseconds(50))
        remote.choose(.tv)
        await remote.opened()
        var before = await reads()
        try await until("the television's power was never read again") { await reads() >= before + 2 }

        model.wentToBackground()
        try await Task.sleep(for: .milliseconds(100))
        before = await reads()
        try await Task.sleep(for: .milliseconds(500))
        expectEqual(await reads(), before, "the television's power was read while the app was away")

        await model.returnedToForeground()
        before = await reads()
        try await until("the television's power was never read once the app was back") { await reads() >= before + 2 }
        remote.closed()
    }

    /// The power's button means what the screen shows, and the television's power is read before anything is sent:
    /// shown in standby and in standby, it is switched on; shown in standby and on, by its own remote, it is sent
    /// nothing; shown on and on, it is switched off; shown on and in standby, by its own remote, it is sent nothing.
    /// What the screen shows after is what the television is.
    func testATelevisionsPowerButtonMeansWhatTheScreenShows() async throws {
        let television = KeyedTelevision()
        let model = try await connected(KeyedRecorder(), television)
        let remote = RemoteState(model: model, settle: .milliseconds(100), poll: .seconds(60))
        remote.choose(.tv)
        await remote.opened()
        try await until("the television's standby was never said") { remote.power == .standby }

        try press("power", on: remote)
        try await until("the television switched on was never said to be") { remote.power == .on }
        expectEqual(await television.keys, ["TvPower"])
        expectEqual(await television.television.power, "active")

        await television.television.turn("standby")
        try press("power", on: remote)
        try await until("the television in standby already was never said to be") { remote.power == .standby }
        XCTAssertEqual(remote.note, RemoteState.televisionInStandby)
        XCTAssertNil(remote.failure)
        expectEqual(await television.keys, ["TvPower"], "a television in standby already was pressed its power key")
        expectEqual(await television.television.power, "standby")

        await television.television.turn("active")
        try press("power", on: remote)
        try await until("the television on already was never said to be") { remote.power == .on }
        XCTAssertNil(remote.note)
        XCTAssertFalse(remote.subdued)
        expectEqual(await television.keys, ["TvPower"], "a television on already was pressed its power key")
        expectEqual(await television.television.power, "active")

        try press("power", on: remote)
        try await until("the television switched off was never said to be") { remote.power == .standby }
        expectEqual(await television.keys, ["TvPower", "TvPower"])
        expectEqual(await television.television.power, "standby")
    }

    /// The same on the recorder, whose power is read only as the remote opens and after its power's button: shown on
    /// and on, it is switched off; shown in standby and switched on meanwhile, it is sent nothing; shown on and put
    /// in standby meanwhile, it is sent nothing, and no question goes up; shown in standby and in standby, it is
    /// switched on.
    func testTheRecordersPowerButtonMeansWhatTheScreenShows() async throws {
        let recorder = KeyedRecorder()
        let model = try await connected(recorder)
        func switchingsOn() async -> Int { await recorder.heard.filter { $0 == Self.power }.count }
        let remote = RemoteState(model: model, settle: .milliseconds(100))
        await remote.opened()
        XCTAssertEqual(remote.power, .on)

        try press("power", on: remote)
        try await until("the recorder switched off was never said to be") { remote.power == .standby }
        expectEqual(await recorder.keys, ["POWER"])
        expectFalse(await recorder.isOn)

        expectEqual(await model.press(.power, wanting: .on), .switchedOn, "the recorder was not switched on")
        let switchedOn = await switchingsOn()
        try press("power", on: remote)
        try await until("the recorder on already was never said to be") { remote.power == .on }
        expectEqual(await switchingsOn(), switchedOn, "a recorder on already was switched on")
        expectEqual(await recorder.keys, ["POWER"], "a recorder on already was pressed its power key")
        expectTrue(await recorder.isOn)

        expectEqual(await model.press(.power), .pressed, "the recorder was not put into standby")
        try press("power", on: remote)
        try await until("the recorder in standby already was never said to be") { remote.power == .standby }
        XCTAssertFalse(remote.isAsking)
        XCTAssertNil(remote.failure)
        XCTAssertEqual(remote.note, RemoteState.recorderInStandby)
        expectEqual(await recorder.keys, ["POWER", "POWER"], "a recorder in standby already was pressed its power key")
        expectEqual(await switchingsOn(), switchedOn, "a recorder in standby already was switched on")

        try press("power", on: remote)
        try await until("the recorder switched on was never said to be") { remote.power == .on }
        expectEqual(await switchingsOn(), switchedOn + 1)
        expectTrue(await recorder.isOn)
        XCTAssertNil(remote.failure)
    }

    /// A recorder its power's button switched on that has not said it is on by the end of the wait is said not to
    /// have come on, and no question goes up.
    func testARecorderThatDoesNotComeOnForThePowersButtonIsSaidNotTo() async throws {
        let recorder = KeyedRecorder()
        let bench = try aBench()
        try await bench.cacheAGuide()
        bench.recorderPowerOnLimit = 0.5
        let model = bench.model(recorder: recorder)
        await model.start()
        try await untilConnected(model)
        expectEqual(await model.press(.power), .pressed, "the recorder was not put into standby")
        let remote = RemoteState(model: model)
        await remote.opened()
        XCTAssertEqual(remote.power, .standby)

        // Taken, and the demo's recorder never told: it stays in standby.
        await recorder.answerNext(Self.power, with: .result("<power><powerstatus>on</powerstatus></power>"))
        try press("power", on: remote)
        try await until("the recorder's answer never came") { remote.failure != nil }
        XCTAssertEqual(remote.failure, RemoteState.didNotComeOn)
        XCTAssertEqual(remote.power, .standby)
        XCTAssertFalse(remote.isAsking)
        expectFalse(await recorder.isOn)
    }

    // MARK: - the presses

    /// Presses go to the device one at a time, in the order pressed: ten wait behind the one being sent, and an
    /// eleventh is dropped.
    func testPressesGoInTurnAndNoMoreThanTenWait() async throws {
        let recorder = KeyedRecorder()
        let remote = RemoteState(model: try await connected(recorder))
        await remote.opened()

        await recorder.hold(Self.key)
        try press("guide", on: remote)
        try await until("the first key never reached the recorder") { await recorder.holding == 1 }
        for number in 1...11 { try press("num\(number)", on: remote) }
        await recorder.letGo()
        try await until("the keys that waited were never sent") { await recorder.keys.count == 11 }
        try press("home", on: remote)
        try await until("the key after them was never sent") { await recorder.keys.count == 12 }

        expectEqual(await recorder.keys,
                    ["PROGRAM_LIST"] + (1...9).map { "10KEY_\($0)" } + ["10KEY_0", "HOME"],
                    "the keys went out of turn, or the eleventh waiting was sent")
    }

    /// The recorder in standby: a key is sent nothing and the question goes up, taking down what went wrong before;
    /// what waited behind the key is dropped. A press while the question is up is dropped, and so is one while the
    /// keys are held after 電源を入れる, which shows the recorder's line as it waits; the key the question was for
    /// goes once the recorder is on, and the keys are free again.
    func testTheQuestionAndItsYesWithPressesDroppedMeanwhile() async throws {
        let recorder = KeyedRecorder()
        let model = try await connected(recorder)
        expectEqual(await model.press(.power), .pressed, "the recorder was not put into standby")
        let remote = RemoteState(model: model)

        await recorder.answerNext(Self.status, with: .fault(501))
        try press("home", on: remote)
        try await until("the refusal was never said") { remote.failure != nil }
        XCTAssertEqual(remote.failure, model.problem(for: .recorder))

        await recorder.hold(Self.status)
        try press("home", on: remote)
        try await until("the power was never read") { await recorder.holding == 1 }
        try press("guide", "up", on: remote)
        await recorder.letGo()
        try await until("the question never went up") { remote.isAsking }
        XCTAssertNil(remote.failure, "the question went up over what went wrong before")
        XCTAssertEqual(remote.note, RemoteState.recorderInStandby)
        XCTAssertFalse(remote.subdued, "a recorder in standby had its buttons subdued")
        try press("down", on: remote)

        let before = await recorder.heard.count
        remote.act(on: try XCTUnwrap(remote.ask))
        XCTAssertFalse(remote.isAsking)
        XCTAssertTrue(remote.holdsKeys)
        XCTAssertTrue(remote.subdued, "the keys held were not subdued")
        try press("back", on: remote)
        try await until("the recorder's line was never said") { remote.progress != nil }
        XCTAssertTrue(remote.progress?.contains("電源を入れています") == true, remote.progress ?? "")
        try await until("the recorder never answered") { !remote.holdsKeys }

        XCTAssertNil(remote.progress)
        XCTAssertNil(remote.failure)
        XCTAssertNil(remote.note)
        XCTAssertFalse(remote.subdued)
        let heard = await recorder.heard.dropFirst(before).filter { [Self.power, Self.key].contains($0) }
        XCTAssertEqual(heard, [Self.power, Self.key], "the key went before the recorder was switched on")
        expectEqual(await recorder.keys, ["POWER", "HOME"],
                    "a key pressed under the question or while the keys were held was sent, or what waited was")

        try press("guide", on: remote)
        try await until("a key after the recorder came on was never sent") { await recorder.keys.count == 3 }
    }

    /// The question's words; closing it sends nothing. A recorder that has not said it is on by the end of the wait
    /// -- answering the key as one in standby does -- is said not to have come on; a switching on turned down is said
    /// as the driver says it.
    func testTheQuestionClosedAndWhatItsYesCanComeTo() async throws {
        let recorder = KeyedRecorder()
        let model = try await connected(recorder)
        expectEqual(await model.press(.power), .pressed, "the recorder was not put into standby")
        let remote = RemoteState(model: model)

        try press("home", on: remote)
        try await until("the question never went up") { remote.isAsking }
        XCTAssertEqual([RemoteState.askTitle, RemoteState.askMessage, RemoteState.confirmLabel, SheetWords.cancelLabel],
                       ["レコーダーの電源を入れますか？", "電源が入ってから、押したボタンを送ります。", "電源を入れる", "キャンセル"])
        let value = try XCTUnwrap(remote.asked)
        XCTAssertEqual(value.title, "レコーダーの電源を入れますか？")
        XCTAssertEqual(value.message, "電源が入ってから、押したボタンを送ります。")
        XCTAssertEqual(value.action, .init(label: "電源を入れる", destructive: false, held: false))
        XCTAssertEqual(value.closing, "キャンセル")
        XCTAssertEqual(value.key, "key-HOME")
        remote.askClosed()
        XCTAssertFalse(remote.isAsking)
        expectFalse(await recorder.heard.contains(Self.power), "the recorder was switched on with the question closed")
        expectEqual(await recorder.keys, ["POWER"])

        try press("home", on: remote)
        try await until("the question never went up again") { remote.isAsking }
        await recorder.answerNext(Self.key, with: .fault(880))
        remote.act(on: try XCTUnwrap(remote.ask))
        try await until("the recorder never answered") { !remote.holdsKeys }
        XCTAssertEqual(remote.failure, RemoteState.didNotComeOn)

        expectEqual(await model.press(.power), .pressed, "the recorder was not put into standby again")
        try press("home", on: remote)
        try await until("the question never went up a third time") { remote.isAsking }
        await recorder.answerNext(Self.power, with: .fault(501))
        remote.act(on: try XCTUnwrap(remote.ask))
        try await until("the recorder never answered") { !remote.holdsKeys }
        XCTAssertNotNil(remote.failure)
        XCTAssertEqual(remote.failure, model.problem(for: .recorder))
    }

    /// 電源を入れる answered once the question has closed, as SwiftUI runs it, the alert taken down first: the
    /// recorder is switched on and then sent the key the question was for, which what was up carries.
    func testTheYesSwitchesTheRecorderOnWhenTheQuestionHasClosedFirst() async throws {
        let recorder = KeyedRecorder()
        let model = try await connected(recorder)
        expectEqual(await model.press(.power), .pressed, "the recorder was not put into standby")
        let remote = RemoteState(model: model)

        try press("guide", on: remote)
        try await until("the question never went up") { remote.isAsking }
        let asked = try XCTUnwrap(remote.ask)
        remote.askClosed()
        XCTAssertNil(remote.asked, "the question stayed up once closed")
        let before = await recorder.heard.count
        remote.act(on: asked)
        XCTAssertTrue(remote.holdsKeys, "the keys were not held after 電源を入れる")
        try await until("the recorder never answered") { !remote.holdsKeys }
        XCTAssertNil(remote.failure)
        let heard = await recorder.heard.dropFirst(before).filter { [Self.power, Self.key].contains($0) }
        XCTAssertEqual(heard, [Self.power, Self.key], "the key went before the recorder was switched on")
        expectEqual(await recorder.keys, ["POWER", "PROGRAM_LIST"], "the key the question was for was not sent")
    }

    /// What the recorder's keys come to: one turned down says why and drops what waited behind it; one that goes
    /// takes what went wrong away; the power key on a recorder that is on, read for first, switches it off, and its
    /// power, not known after it, is read again a moment later; on one known to be in standby it switches it on,
    /// the recorder's line said while the sheet waits, and the recorder is on.
    func testWhatTheRecordersKeysComeTo() async throws {
        let recorder = KeyedRecorder()
        let model = try await connected(recorder)
        let remote = RemoteState(model: model, settle: .milliseconds(100))
        await remote.opened()

        await recorder.hold(Self.key)
        await recorder.answerNext(Self.key, with: .fault(803))
        try press("guide", on: remote)
        try await until("the first key never reached the recorder") { await recorder.holding == 1 }
        try press("up", "down", on: remote)
        await recorder.letGo()
        try await until("the refusal was never said") { remote.failure != nil }
        XCTAssertEqual(remote.failure, model.problem(for: .recorder))
        try press("home", on: remote)
        try await until("a key that went left what went wrong") { remote.failure == nil }
        expectEqual(await recorder.keys, ["PROGRAM_LIST", "HOME"], "what waited behind a key turned down was sent")

        let reads = await recorder.heard.filter { $0 == Self.status }.count
        try press("power", on: remote)
        try await until("the power was never read again after the power key") {
            remote.note == RemoteState.recorderInStandby
        }
        XCTAssertFalse(remote.subdued, "a recorder in standby had its buttons subdued")
        expectEqual(await recorder.keys.last, "POWER")
        expectEqual(await recorder.heard.filter { $0 == Self.status }.count, reads + 2,
                    "the power was not read before the power key, or was read more than once after it")

        try press("power", on: remote)
        try await until("the recorder's line was never said") { remote.progress != nil }
        try await until("the recorder was never said to be on") { remote.note == nil }
        XCTAssertEqual(remote.power, .on)
        XCTAssertNil(remote.progress)
        expectTrue(await recorder.heard.contains(Self.power), "the recorder was not switched on")
        expectEqual(await recorder.keys.filter { $0 == "POWER" }.count, 1, "the power key was sent to it in standby")
    }

    /// A key out to a connected recorder says nothing while it is out, whatever else the app is doing with the
    /// recorder: the line of that other work is the strip's, and the sheet has none. The power's button, out to a
    /// recorder in standby as it is switched on, says the recorder's line, on the recorder's remote alone and for as
    /// long as it is out. Not for a press out to the television.
    func testAKeyOutToAConnectedRecorderSaysNothingAndThePowersButtonItsLine() async throws {
        let recorder = KeyedRecorder(), television = KeyedTelevision()
        addTeardownBlock {
            await recorder.letGo()
            await television.letGo()
        }
        let model = try await connected(recorder, television)
        let remote = RemoteState(model: model)
        await remote.opened()

        let line = beginARecorderLine("録画一覧を取得中", on: model)
        XCTAssertNil(remote.progress, "the line of other work was said with nothing of the sheet's out")

        await recorder.hold(Self.key)
        try press("home", on: remote)
        try await until("the key never reached the recorder") { await recorder.holding == 1 }
        XCTAssertTrue(model.connected)
        XCTAssertNil(remote.progress, "the line of other work was said while a key was out to a connected recorder")
        await recorder.letGo()
        try await until("the key never came back") { await recorder.keys == ["HOME"] }
        XCTAssertNil(remote.progress)
        XCTAssertNotNil(model.recorderBusy, "the line of other work went with the key")

        // Opened on the recorder in standby, so that its power's button switches it on.
        expectEqual(await model.press(.power), .pressed, "the recorder was not put into standby")
        let inStandby = RemoteState(model: model)
        await inStandby.opened()
        await recorder.hold(Self.power)
        try press("power", on: inStandby)
        try await until("the recorder was never switched on") { await recorder.holding == 1 }
        XCTAssertNotNil(inStandby.progress, "the recorder's line was not said while its power's button was out")
        XCTAssertEqual(inStandby.progress, model.recorderBusy)
        inStandby.choose(.tv)
        XCTAssertNil(inStandby.progress, "the recorder's line was said on the television's remote")
        inStandby.choose(.recorder)
        XCTAssertNotNil(inStandby.progress, "the power's button still out was not waited on")
        await recorder.letGo()
        try await until("the power's button never came back") { inStandby.progress == nil }
        expectTrue(await recorder.isOn, "the recorder was not switched on")

        await television.television.turn("active")
        inStandby.choose(.tv)
        try await until("the television was never read to be on") { inStandby.power == .on }
        await television.hold(KeyedTelevision.key)
        try press("volumeUp", on: inStandby)
        try await until("the key never reached the television") { await television.holding >= 1 }
        XCTAssertNil(inStandby.progress, "the recorder's line was said for a press out to the television")
        await television.letGo()
        endARecorderLine(line, on: model)
    }

    /// A key pressed while the recorder is being made sure of joins that check: the recorder still connected, it
    /// says nothing. Silent to the check, the recorder is no longer connected and is woken, the key waiting for the
    /// link to be made again: the sheet says the recorder's line meanwhile, and nothing once the key has gone.
    func testAKeyWaitingWhileTheRecorderIsWokenSaysItsLine() async throws {
        let recorder = KeyedRecorder()
        addTeardownBlock { await recorder.letGo() }
        let bench = try aBench()
        try await bench.cacheAGuide()
        bench.keep(mac: WhichRecorderTests.firstsMAC)
        let model = bench.model(recorder: recorder)
        await model.start()
        try await untilConnected(model)
        let remote = RemoteState(model: model)
        await remote.opened()

        await recorder.hold("description.xml")
        await recorder.answerNext("description.xml", with: .silence)
        let check = Task { await makeSure(model) }
        try await until("the recorder was never made sure of") { await recorder.holding == 1 }
        try press("home", on: remote)
        // Nothing says the key has joined the check, which has no line: a moment for it to.
        try await Task.sleep(for: .milliseconds(300))
        expectEqual(await recorder.keys, [], "the key went before the check had answered")
        XCTAssertTrue(model.connected)
        XCTAssertNil(remote.progress, "a key out to a connected recorder said something")

        // Silent to the check, which wakes it; the waking's own asks are held.
        await recorder.letTheFirstGo()
        try await until("the recorder's line was never said as it was woken") { remote.progress != nil }
        XCTAssertFalse(model.connected)
        XCTAssertEqual(remote.progress, model.recorderBusy)
        await recorder.letGo()
        try await until("the key never went") { await recorder.keys == ["HOME"] }
        try await until("the line stayed once the key had gone") { remote.progress == nil }
        _ = await check.value
    }

    /// What a television's keys come to: in standby, a key is not sent and what waited behind it is dropped, which
    /// the note says; the power key, read for first, goes, and its power is read again a moment later and found on;
    /// a key then goes; one met by silence is said as an instruction's.
    func testWhatATelevisionsKeysComeTo() async throws {
        let television = KeyedTelevision()
        let model = try await connected(KeyedRecorder(), television)
        let remote = RemoteState(model: model, settle: .milliseconds(100))
        // Its power not known as it is chosen, so that a press is what says it is in standby.
        await television.silenceNext("getPowerStatus")
        remote.choose(.tv)
        try await until("the television's power was never read") { await television.heard.contains("getPowerStatus") }

        await television.hold("getPowerStatus")
        let before = await television.heard.count
        try press("home", on: remote)
        try await until("the power was never read for the key") { await television.holding == 1 }
        try press("up", "down", on: remote)
        await television.letGo()
        try await until("the television's standby was never said") { remote.note == RemoteState.televisionInStandby }
        XCTAssertTrue(remote.subdued)
        XCTAssertFalse(remote.isAsking, "a television's standby asked to switch it on")
        try press("power", on: remote)
        try await until("the power key never reached the television") { await television.keys == ["TvPower"] }
        let asked = await television.heard.dropFirst(before)
            .filter { $0 == "getPowerStatus" || $0 == KeyedTelevision.key }
        XCTAssertEqual(asked, ["getPowerStatus", "getPowerStatus", KeyedTelevision.key],
                       "what waited behind a key the television in standby was not sent was sent, or the power key "
                       + "was not read for")

        try await until("the power was never read again after the power key") {
            await television.heard.last == "getPowerStatus"
        }
        try await until("the television was never said to be on") { remote.note == nil && !remote.subdued }
        try press("home", on: remote)
        try await until("a key never reached the television once on") { await television.keys == ["TvPower", "Home"] }

        await television.silenceNext(KeyedTelevision.key)
        try press("mute", on: remote)
        try await until("the silence was never said") { remote.failure != nil }
        XCTAssertEqual(remote.failure, TVDriver.instructionMayHaveArrived)
    }

    /// A key the television's list no longer holds by the time it is sent -- the television attached again meanwhile
    /// with another list -- is said as not listed, and what waits behind it goes on.
    func testAKeyNoLongerListedIsSaidAndWhatWaitsGoesOn() async throws {
        let television = KeyedTelevision()
        let model = try await connected(KeyedRecorder(), television)
        await television.television.turn("active")
        let remote = RemoteState(model: model)
        remote.choose(.tv)
        await remote.opened()

        await television.hold(KeyedTelevision.key)
        try press("home", on: remote)
        try await until("the first key never reached the television") { await television.holding == 1 }
        try press("mute", "home", on: remote)
        await television.list(DemoTV.remoteKeys.map(\.name).filter { $0 != "Mute" })
        await model.tv?.connect()
        XCTAssertFalse(model.tvRemoteKeys.contains { $0.name == "Mute" }, "the television's list was not read again")
        await television.letTheFirstGo()

        try await until("not listed was never said") { remote.failure != nil }
        XCTAssertEqual(remote.failure, RemoteState.notListed)
        try await until("what waited behind it never went") { await television.keys.count == 2 }
        await television.letGo()
        try await until("a key that went left what went wrong") { remote.failure == nil }
        expectEqual(await television.keys, ["Home", "Home"])
    }

    /// Another device chosen drops what waits for the one before and what the sheet said, and reads the new one's
    /// power; a press goes to the device chosen when it was pressed, after the one still out for the other. A power
    /// key's power is read again only while the device it went to is still chosen.
    func testChoosingAnotherDeviceDropsWhatWaitsAndEachPressGoesWhereItWasPressed() async throws {
        let recorder = KeyedRecorder(), television = KeyedTelevision()
        let model = try await connected(recorder, television)
        await television.television.turn("active")
        // No read every few seconds while it is turned to the television, which this counts the reads of.
        let remote = RemoteState(model: model, settle: .seconds(1), poll: .seconds(60))
        await remote.opened()

        await recorder.answerNext(Self.key, with: .fault(803))
        try press("guide", on: remote)
        try await until("the refusal was never said") { remote.failure != nil }
        await recorder.hold(Self.key)
        try press("home", on: remote)
        try await until("the key never reached the recorder") { await recorder.holding == 1 }
        try press("up", "down", on: remote)
        let read = await television.heard.filter { $0 == "getPowerStatus" }.count
        remote.choose(.tv)
        XCTAssertEqual(remote.device, .tv)
        XCTAssertNil(remote.failure, "what the sheet said of the recorder stayed")
        try await until("the television's power was not read as it was chosen") {
            await television.heard.filter { $0 == "getPowerStatus" }.count > read
        }
        try press("home", on: remote)
        // The recorder's key still out turned down: what it came to is the recorder's, and not said of the television.
        await recorder.answerNext(Self.key, with: .fault(803))
        await recorder.letGo()
        try await until("the key for the television never reached it") { await television.keys == ["Home"] }
        expectEqual(await recorder.keys, ["PROGRAM_LIST", "HOME"], "what waited for the recorder was sent after it")
        XCTAssertNil(remote.failure, "what the recorder's key came to was said with the television chosen")

        remote.choose(.recorder)
        await recorder.answerNext(Self.key, with: .fault(803))
        try press("guide", on: remote)
        try await until("the refusal was never said") { remote.failure != nil }
        try press("power", on: remote)
        try await until("the power key never went") { remote.failure == nil }
        let reads = await recorder.heard.filter { $0 == Self.status }.count
        let televisionReads = await television.heard.filter { $0 == "getPowerStatus" }.count
        remote.choose(.tv)
        try await Task.sleep(for: .milliseconds(1_300))
        expectEqual(await recorder.heard.filter { $0 == Self.status }.count, reads,
                    "the recorder's power was read again with the television chosen")
        expectEqual(await television.heard.filter { $0 == "getPowerStatus" }.count, televisionReads + 1,
                    "the power key's read again was made of the device chosen after it")
    }

    /// A second press of the power's button is dropped while one for the same device is out or waits: on a
    /// recorder in standby the first switches it on, and a second sent once it is on would switch it off again.
    /// Other buttons wait as ever.
    func testASecondPressOfTheRecordersPowerIsDroppedWhileOneIsOutOrWaits() async throws {
        let recorder = KeyedRecorder()
        let model = try await connected(recorder)
        expectEqual(await model.press(.power), .pressed, "the recorder was not put into standby")
        let remote = RemoteState(model: model)
        await remote.opened()
        XCTAssertEqual(remote.note, RemoteState.recorderInStandby)

        await recorder.hold(Self.power)
        try press("power", on: remote)
        try await until("the recorder was never switched on") { await recorder.holding == 1 }
        try press("power", "home", "power", on: remote)
        await recorder.letGo()
        try await until("the key after the power never went") {
            let keys = await recorder.keys
            return remote.isAsking || remote.failure != nil || keys.contains("HOME")
        }
        expectEqual(await recorder.heard.filter { $0 == Self.power }.count, 1)
        expectEqual(await recorder.keys, ["POWER", "HOME"], "a second press of the power was sent")
        expectTrue(await recorder.isOn, "the recorder switched on was switched off again")
        XCTAssertEqual(remote.power, .on)

        // Waiting behind another key, as well: the recorder, on, is switched off once, and not on again.
        await recorder.hold(Self.key)
        try press("home", on: remote)
        try await until("the key never reached the recorder") { await recorder.holding == 1 }
        try press("power", "power", on: remote)
        await recorder.letGo()
        try await until("the power never went") { await recorder.keys.count == 4 }
        try press("guide", on: remote)
        try await until("the key after the power never came to anything") {
            let keys = await recorder.keys
            return remote.isAsking || remote.failure != nil || keys.contains("PROGRAM_LIST")
        }
        XCTAssertTrue(remote.isAsking, "the recorder was on after its power key")
        expectEqual(await recorder.heard.filter { $0 == Self.power }.count, 1, "a second press switched it on again")
        expectEqual(await recorder.keys, ["POWER", "HOME", "HOME", "POWER"])
        remote.askClosed()
    }

    /// The same on a television: a second press of its power's button while the first is out is dropped.
    func testASecondPressOfATelevisionsPowerIsDroppedWhileOneIsOut() async throws {
        let television = KeyedTelevision()
        let withATelevision = try await connected(KeyedRecorder(), television)
        let tvRemote = RemoteState(model: withATelevision)
        tvRemote.choose(.tv)
        await tvRemote.opened()
        await television.hold(KeyedTelevision.key)
        try press("power", on: tvRemote)
        try await until("the power key never reached the television") { await television.holding == 1 }
        try press("power", on: tvRemote)
        await television.letGo()
        // Its other buttons subdued until the power key has come back, the television having been in standby.
        try await until("the power key never came back") { !tvRemote.subdued }
        try press("home", on: tvRemote)
        try await until("the key after the power never went") {
            let keys = await television.keys
            return tvRemote.failure != nil || keys.count >= 2
        }
        expectEqual(await television.keys, ["TvPower", "Home"], "a second press of the power was sent")
        expectEqual(await television.television.power, "active")
    }

    // MARK: - the recordings list

    /// An invented model of the recorders whose home the way to the recordings list fits: no real one's name.
    private static let twoRowHome = "BDZ-FBT0000"
    /// A real model whose home the way does not fit.
    private static let otherHome = "BDZ-EW1200"
    /// The basic page's last row, without 録画リスト and with it.
    private static let lastRow = "row terrestrial bs cs fourK"
    private static let lastRowWithTheRecordings = "row terrestrial bs cs fourK recordings"

    /// The recorder's 録画リスト is offered by what the recorder said it is (`AppModel.remoteOpensTheRecordings`):
    /// last on the basic page, after 4K, for one whose home the way fits, the same face as a television's 録画リスト;
    /// and not for one that says only its make, as the demo's does.
    func testTheRecordersRecordingsButtonIsOfferedByWhatItSaysItIs() async throws {
        let makeOnly = try await connected(KeyedRecorder())
        XCTAssertFalse(makeOnly.remoteOpensTheRecordings)
        XCTAssertEqual(ids(RemoteState(model: makeOnly).blocks(on: .basic)).last, Self.lastRow)

        let model = try await connected(KeyedRecorder(product: Self.twoRowHome))
        XCTAssertTrue(model.remoteOpensTheRecordings)
        let remote = RemoteState(model: model)
        XCTAssertEqual(ids(remote.blocks(on: .basic)).last, Self.lastRowWithTheRecordings)
        XCTAssertEqual(try face("recordings", remote), RemoteLayout.recordings)
        expectFaces(faces(remote))
    }

    /// What the recorder said it is is kept as an attach takes it up (`DefaultsKey.recorderProduct`), so that the
    /// button stands where it stood from the next launch on, before the connect has heard the recorder, and through
    /// silence: the row is as wide before the connect, after it and once silence has lost the recorder. Pressed while
    /// no recorder is described, it comes back as a key does then, the app not connected and nothing sent -- before
    /// the connect has heard the recorder, and once silence has lost it -- and not as a way given up on.
    func testTheRecordingsButtonStandsBeforeAConnectAndThroughSilenceByWhatTheRecorderLastSaid() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = KeyedRecorder(product: Self.twoRowHome)
        addTeardownBlock { await recorder.letGo() }
        let first = bench.model(recorder: recorder)
        XCTAssertFalse(first.remoteOpensTheRecordings, "a recorder never heard was offered the button")
        await first.start()
        try await untilConnected(first)
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderProduct), Self.twoRowHome,
                       "what the recorder said it is was not kept")

        // The next launch, its connect held at the recorder's description.
        await recorder.hold("description.xml")
        let model = bench.model(recorder: recorder)
        let remote = RemoteState(model: model)
        XCTAssertNil(model.info)
        XCTAssertTrue(model.remoteOpensTheRecordings, "what the recorder said was not known before a connect")
        XCTAssertEqual(ids(remote.blocks(on: .basic)).last, Self.lastRowWithTheRecordings)
        await model.start()
        try await until("the connect never asked the recorder") { await recorder.holding == 1 }
        expectEqual(await model.openTheRecordingsOnTheRecorder(), .notDone(RecorderDriver.notConnected),
                    "pressed before the connect had heard the recorder")
        expectEqual(await model.press(RecorderRemoteKey.home), .notDone(RecorderDriver.notConnected),
                    "set up wrong: a key said something else")
        await recorder.letGo()
        try await untilConnected(model)
        XCTAssertEqual(ids(remote.blocks(on: .basic)).last, Self.lastRowWithTheRecordings)

        model.recorder.lost()
        XCTAssertNil(model.info, "set up wrong: the recorder is described still")
        XCTAssertEqual(ids(remote.blocks(on: .basic)).last, Self.lastRowWithTheRecordings, "silence took the button")
        try press("recordings", on: remote)
        try await until("the press never came back") { !remote.holdsKeys }
        XCTAssertEqual(remote.failure, RecorderDriver.notConnected, "pressed once silence had lost the recorder")
        expectEqual(await model.press(RecorderRemoteKey.home), .notDone(RecorderDriver.notConnected),
                    "set up wrong: a key said something else")
        expectEqual(await recorder.keys, [], "something was sent to a recorder not described")
    }

    /// 録画リスト pressed while the recorder is being made sure of joins that check, as a key does: silent to it,
    /// the recorder is woken, the button standing meanwhile by what the recorder said before and the keys held, and
    /// once the link is made again the way goes, from its first read, and opens the list.
    func testTheRecordingsButtonPressedAsTheRecorderIsWokenTakesTheWayOnceItIsUp() async throws {
        let recorder = KeyedRecorder(product: Self.twoRowHome)
        addTeardownBlock { await recorder.letGo() }
        let bench = try aBench()
        bench.letTheLooksGo()
        try await bench.cacheAGuide()
        bench.keep(mac: WhichRecorderTests.firstsMAC)
        let model = bench.model(recorder: recorder)
        await model.start()
        try await untilConnected(model)
        let remote = RemoteState(model: model)
        await remote.opened()

        await recorder.hold("description.xml")
        await recorder.answerNext("description.xml", with: .silence)
        let check = Task { await makeSure(model) }
        try await until("the recorder was never made sure of") { await recorder.holding == 1 }
        try press("recordings", on: remote)
        // Nothing says the way has joined the check, which has no line: a moment for it to.
        try await Task.sleep(for: .milliseconds(300))
        expectEqual(await recorder.keys, [], "the way went before the check had answered")

        await recorder.letTheFirstGo()
        try await until("the recorder was never woken") { !model.connected && remote.progress != nil }
        XCTAssertEqual(ids(remote.blocks(on: .basic)).last, Self.lastRowWithTheRecordings, "the waking took the button")
        XCTAssertTrue(remote.holdsKeys, "the keys were let go of as the recorder was woken")
        await recorder.letGo()
        try await until("the way never came back") { !remote.holdsKeys }
        XCTAssertNil(remote.failure)
        expectEqual(await recorder.keys, ["HOME", "DOWN", "EXEC"])
        expectEqual(await recorder.screen, .recordings)
        _ = await check.value
    }

    /// Another recorder chosen is offered no 録画リスト by the last one's name before it has said what it is: what
    /// was kept of the last one goes at the choice. Once it has said it is one whose home the way does not fit, it is
    /// offered none at all, through silence too, and that is what is kept.
    func testAnotherRecorderChosenIsNotOfferedTheButtonByTheLastOnesName() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let successor = KeyedRecorder(product: Self.otherHome)
        addTeardownBlock { await successor.letGo() }
        let model = bench.model(recorders: [Bench.host: KeyedRecorder(product: Self.twoRowHome),
                                            Bench.otherHost: successor])
        await model.start()
        try await untilConnected(model)
        XCTAssertTrue(model.remoteOpensTheRecordings)
        let remote = RemoteState(model: model)

        await successor.hold("description.xml")
        let choice = Task { await model.adopt(host: Bench.otherHost) }
        try await until("the recorder chosen was never asked") { await successor.holding == 1 }
        XCTAssertFalse(model.remoteOpensTheRecordings, "the recorder chosen was offered the button by the last one's")
        XCTAssertEqual(ids(remote.blocks(on: .basic)).last, Self.lastRow)
        XCTAssertNil(bench.defaults.string(forKey: DefaultsKey.recorderProduct), "the last one's name was kept")

        await successor.letGo()
        await choice.value
        try await untilConnected(model, "the recorder chosen was never connected")
        XCTAssertEqual(model.info?.product, Self.otherHome, "set up wrong: another recorder answered")
        XCTAssertFalse(model.remoteOpensTheRecordings)
        XCTAssertEqual(ids(remote.blocks(on: .basic)).last, Self.lastRow)
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderProduct), Self.otherHome)
        model.recorder.lost()
        XCTAssertFalse(model.remoteOpensTheRecordings, "silence brought the last one's name back")
    }

    /// Another recorder heard where the last one was, by the check before an operation, takes the last one's name
    /// away: met by silence as it is connected to, the newcomer is offered no 録画リスト by that name.
    func testAnotherRecorderHeardWhereTheLastWasTakesTheLastOnesNameAway() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        await recorder.describeItself(as: Self.twoRowHome)
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await untilConnected(model)
        XCTAssertTrue(model.remoteOpensTheRecordings)

        await recorder.become(2)
        await recorder.describeItself(as: Self.otherHome)
        // The check hears the newcomer; the connect that follows it hears nothing.
        let before = await recorder.asked
        await recorder.answer(Ask.description, with: .silence, times: 10, after: 1)
        expectFalse(await makeSure(model), "set up wrong: the check went through")
        try await until("the newcomer was never connected to") {
            await recorder.asked(Ask.description, since: before) >= 2 && !isConnecting(model)
        }
        XCTAssertFalse(model.connected, "set up wrong: the newcomer was taken up")
        XCTAssertFalse(model.remoteOpensTheRecordings, "the newcomer was offered the button by the last one's name")
        XCTAssertNil(bench.defaults.string(forKey: DefaultsKey.recorderProduct), "the last one's name was kept")
    }

    /// The demo's recorder writes nothing of what it is, and the real one's is never read in the demo: none is offered
    /// there, the demo's recorder described or not, and what was kept of the real one stands through the demo and
    /// after it.
    func testTheDemoKeepsNothingOfWhatItsRecorderIsAndReadsNoneOfTheRealOnes() async throws {
        let model = try await connected(KeyedRecorder(product: Self.twoRowHome))
        let defaults = model.defaults
        XCTAssertEqual(defaults.string(forKey: DefaultsKey.recorderProduct), Self.twoRowHome)

        await model.enterDemo()
        try await untilConnected(model, "the demo's recorder was never connected")
        XCTAssertTrue(model.demo, "set up wrong: the demo did not begin")
        XCTAssertEqual(model.info?.product, "Sony-BDZ", "set up wrong: the demo's recorder said something else")
        XCTAssertFalse(model.remoteOpensTheRecordings, "the demo's recorder was offered the button")
        model.recorder.lost()
        XCTAssertFalse(model.remoteOpensTheRecordings, "the real recorder's name was read in the demo")
        XCTAssertEqual(defaults.string(forKey: DefaultsKey.recorderProduct), Self.twoRowHome, "the demo wrote over it")

        await model.leaveDemo()
        try await untilConnected(model, "the real recorder was never connected again")
        XCTAssertTrue(model.remoteOpensTheRecordings)
        model.recorder.lost()
        XCTAssertTrue(model.remoteOpensTheRecordings, "the real recorder's name did not come back with it")
        XCTAssertEqual(defaults.string(forKey: DefaultsKey.recorderProduct), Self.twoRowHome)
    }

    /// 録画リスト takes the way on the recorder (`AppModel.openTheRecordingsOnTheRecorder`), which leaves its screen
    /// on the recordings list. While the way is out every button is held back and faint, the power's among them, a
    /// press meanwhile is dropped, and the remote says the way's line; once it is back the buttons are free and
    /// nothing is said.
    func testTheRecordingsButtonTakesTheWayWithTheKeysHeldAndItsLineSaid() async throws {
        let recorder = KeyedRecorder(product: Self.twoRowHome)
        addTeardownBlock { await recorder.letGo() }
        let model = try await connected(recorder, looksPassAtOnce: true)
        let remote = RemoteState(model: model)
        await remote.opened()

        await recorder.hold(Self.key)
        try press("recordings", on: remote)
        XCTAssertTrue(remote.holdsKeys, "the keys were not held as the way was pressed")
        XCTAssertTrue(remote.subdued)
        try await until("the way's first key never reached the recorder") { await recorder.holding == 1 }
        XCTAssertEqual(remote.progress, RecorderDriver.openingTheRecordingsLine)
        try press("up", "power", on: remote)
        await recorder.letGo()
        try await until("the way never came back") { !remote.holdsKeys }

        expectEqual(await recorder.keys, ["HOME", "DOWN", "EXEC"], "a press while the way was out was sent")
        expectEqual(await recorder.screen, .recordings)
        XCTAssertNil(remote.progress)
        XCTAssertNil(remote.failure)
        XCTAssertFalse(remote.subdued)
    }

    /// A way given up on is said, as the driver says it, and the keys are free again. On a recorder in standby the
    /// question goes up for 録画リスト as for a key, and its yes switches the recorder on and takes the way, the keys
    /// held throughout.
    func testTheRecordingsButtonGivenUpOnIsSaidAndInStandbyAsksFirst() async throws {
        let recorder = KeyedRecorder(product: Self.twoRowHome)
        let model = try await connected(recorder, looksPassAtOnce: true)
        let remote = RemoteState(model: model)

        await recorder.keepShowing(1)
        try press("recordings", on: remote)
        try await until("the way never came back") { !remote.holdsKeys }
        XCTAssertEqual(remote.failure, RecorderDriver.recordingsNotOpened)
        expectEqual(await recorder.keys, ["HOME"], "something went after the home never opened")
        await recorder.keepShowing(nil)

        expectEqual(await model.press(.power), .pressed, "the recorder was not put into standby")
        try press("recordings", on: remote)
        try await until("the question never went up") { remote.isAsking }
        XCTAssertFalse(remote.holdsKeys)
        XCTAssertEqual(remote.asked?.key, "recordings")
        remote.act(on: try XCTUnwrap(remote.ask))
        XCTAssertTrue(remote.holdsKeys)
        try await until("the recorder never answered") { !remote.holdsKeys }
        XCTAssertNil(remote.failure)
        expectTrue(await recorder.heard.contains(Self.power), "the recorder was not switched on")
        expectEqual(await recorder.keys, ["HOME", "POWER", "HOME", "DOWN", "EXEC"])
        expectEqual(await recorder.screen, .recordings)
    }

    // MARK: - the words

    /// The remote's words, byte for byte; the devices are named as the picker of 予約先 names them.
    func testTheRemoteSaysTheWordsItWasGiven() {
        XCTAssertEqual(RemoteState.title, "リモコン")
        XCTAssertEqual(RemotePage.allCases.map(\.label), ["基本", "数字と色", "そのほか"])
        XCTAssertEqual([DeviceSlot.recorder.label, DeviceSlot.tv.label], ["レコーダー", "テレビ"])
        XCTAssertEqual([RemoteState.televisionInStandby, RemoteState.recorderInStandby, RemoteState.noKeys,
                        RemoteState.didNotComeOn, RemoteState.notListed], [
            "テレビの電源が切れています。電源を入れると、ほかのボタンが使えます。",
            "レコーダーの電源が切れています。ボタンを押すと、電源を入れるかを尋ねます。",
            "このテレビからは、ボタンの一覧を読めませんでした。",
            "レコーダーの電源が入りませんでした。",
            "このテレビには、そのボタンがありません。",
        ])
    }

    /// What each button says, by its id: its label, what a screen reader says where that is not the label, its
    /// glyph and its tint.
    private static let labels: [String: String] = [
        "power": "電源", "guide": "番組表", "home": "ホーム", "options": "オプション", "input": "入力切換", "up": "上",
        "left": "左", "confirm": "決定", "right": "右", "down": "下", "back": "戻る", "description": "番組説明",
        "actionMenu": "視聴中メニュー", "display": "画面表示", "previous": "前", "rewind": "早戻し", "play": "再生",
        "fastForward": "早送り", "next": "次", "replay": "少し戻る", "pause": "一時停止", "stop": "停止", "skip": "少し送る",
        "terrestrial": "地デジ", "bs": "BS", "cs": "CS", "fourK": "4K", "tv": "テレビ", "bscs": "BS/CS",
        "recordings": "録画リスト", "tenKey": "10キー", "channelDown": "チャンネル −", "channelUp": "チャンネル ＋",
        "blue": "青", "red": "赤", "green": "緑", "yellow": "黄", "data": "d データ", "audio": "音声切換", "subtitles": "字幕",
        "record": "録画", "chapter": "チャプター書込み", "delete": "削除", "popUpMenu": "ポップアップ/メニュー",
        "tray": "トレイ開閉", "volumeDown": "音量 −", "mute": "消音", "volumeUp": "音量 ＋", "satellite": "スカパー！\nプレミアム",
        "link": "ブラビアリンク", "help": "ヘルプ",
        "hdmi1": "HDMI 1", "hdmi2": "HDMI 2", "hdmi3": "HDMI 3", "hdmi4": "HDMI 4",
    ].merging((1...12).map { ("num\($0)", "\($0)") }, uniquingKeysWith: { first, _ in first })
    private static let spoken = ["channelDown": "チャンネルを戻す", "channelUp": "チャンネルを進める",
                                 "volumeDown": "音量を下げる", "volumeUp": "音量を上げる",
                                 "satellite": "スカパー！プレミアム"]
    private static let glyphs: [String: RemoteGlyph] = [
        "power": .power, "up": .up, "down": .down, "left": .left, "right": .right, "previous": .previous,
        "rewind": .rewind, "play": .play, "fastForward": .fastForward, "next": .next, "replay": .replay,
        "pause": .pause, "stop": .stop, "skip": .skip, "mute": .mute,
    ]
    private static let tints: [String: RemoteTint] = ["blue": .blue, "red": .red, "green": .green, "yellow": .yellow]

    private func expectFaces(_ faces: [RemoteFace], file: StaticString = #filePath, line: UInt = #line) {
        for face in faces {
            XCTAssertEqual(face.label, Self.labels[face.id], face.id, file: file, line: line)
            XCTAssertEqual(face.spoken, Self.spoken[face.id] ?? Self.labels[face.id], face.id, file: file, line: line)
            XCTAssertEqual(face.glyph, Self.glyphs[face.id], face.id, file: file, line: line)
            XCTAssertEqual(face.tint, Self.tints[face.id], face.id, file: file, line: line)
        }
    }
}

extension RemoteBlock {
    /// Its buttons, as they are laid out.
    var faces: [RemoteFace] {
        switch self {
        case .row(let faces), .grid(_, let faces): faces
        case .pad(let up, let left, let confirm, let right, let down): [up, left, confirm, right, down]
        }
    }
}

/// The demo's recorder behind a door of the test's own, for the remote: the actions it was asked and the keys it was
/// sent by their names, in the order they came, whether or not it took them; the requests of one action held until
/// the test lets them go; and one action answered once as the test says (`NamedRecorder.Answer`). It can say it is a
/// model of its own, which the demo's does not, and keep saying it shows a broadcast, or none, whatever it is sent.
actor KeyedRecorder: HTTPTransport {
    private let recorder = DemoRecorder()
    private(set) var heard: [String] = []
    private(set) var keys: [String] = []
    /// The model its description says it is, besides the demo's make; none unless a test gives one.
    private let product: String?
    /// How many stations of the broadcast it says it shows, whatever it is sent; what the demo's says while nil.
    private var shows: Int?

    init(product: String? = nil) {
        self.product = product
    }

    /// Whether the recorder behind it is on.
    var isOn: Bool {
        get async { await recorder.isOn }
    }
    /// What the recorder behind it shows.
    var screen: DemoRecorder.Screen {
        get async { await recorder.screen }
    }
    private var holds: String?
    private var held: [CheckedContinuation<Void, Never>] = []
    private var told: [String: NamedRecorder.Answer] = [:]

    /// Says it shows `count` stations of the broadcast from now on, whatever it is sent: a screen that does not move.
    /// Nil gives the demo's answer back.
    func keepShowing(_ count: Int?) { shows = count }

    /// How many requests are held now.
    var holding: Int { held.count }

    /// Holds every request of `action` from now until `letGo`.
    func hold(_ action: String) { holds = action }

    func letGo() {
        holds = nil
        for request in held { request.resume() }
        held = []
    }

    /// Lets the request held longest go, and holds the next as before.
    func letTheFirstGo() {
        guard !held.isEmpty else { return }
        held.removeFirst().resume()
    }

    /// Answers the next request of `action` with `answer` in place of the demo's.
    func answerNext(_ action: String, with answer: NamedRecorder.Answer) { told[action] = answer }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let action = NamedRecorder.kind(of: request)
        heard.append(action)
        if action == "X_InputRemoteKey" {
            keys.append((try? XmlNode.parse(request.body ?? Data()))?.firstDescendantText("RemoteKey") ?? "?")
        }
        if holds == action { await withCheckedContinuation { held.append($0) } }
        if let answer = told.removeValue(forKey: action) { return try answer.response }
        if action == "X_GetWatchingChInfo", let shows {
            return try NamedRecorder.Answer.text("\(shows)", in: "NumberReturned").response
        }
        let answer = try await recorder.send(request)
        guard action == "description.xml", let product else { return answer }
        let named = "<s-bras:productName xmlns:s-bras=\"urn:s-bras-org:s-bras\">\(product)</s-bras:productName>"
        let described = String(decoding: answer.body, as: UTF8.self)
            .replacingOccurrences(of: "</device>", with: named + "</device>")
        return HTTPResponse(statusCode: answer.statusCode, body: Data(described.utf8))
    }
}

/// The demo's television behind a door of the test's own, for the remote: listing the keys the test names, by the
/// demo's codes and invented ones for names the demo has not; the methods it was asked, a key as `X_SendIRCC`, and
/// the keys it was sent by their names, in the order they came; the requests of one method held until the test lets
/// them go; and one method met by silence, the next time it is asked. A key of a code the demo's has not is taken
/// here, as the demo's takes one.
actor KeyedTelevision: HTTPTransport {
    static let key = "X_SendIRCC"

    let television = DemoTV()
    private var listed: [TVRemoteKey]
    private(set) var heard: [String] = []
    private(set) var keys: [String] = []
    private var holds: String?
    private var held: [CheckedContinuation<Void, Never>] = []
    private var silentTo: String?

    /// Every key of the demo's, unless the test names others.
    init(listing names: [String]? = nil) {
        listed = names.map(Self.keys(named:)) ?? DemoTV.remoteKeys
    }

    private static func keys(named names: [String]) -> [TVRemoteKey] {
        names.map { name in
            DemoTV.remoteKeys.first { $0.name == name } ?? TVRemoteKey(name: name, code: "invented-\(name)")
        }
    }

    /// Lists the keys of these names from now on: what the next attach reads.
    func list(_ names: [String]) { listed = Self.keys(named: names) }

    /// How many requests are held now.
    var holding: Int { held.count }

    /// Holds every request of `method` from now until `letGo`.
    func hold(_ method: String) { holds = method }

    func letGo() {
        holds = nil
        for request in held { request.resume() }
        held = []
    }

    /// Lets the request held longest go, and holds the next as before.
    func letTheFirstGo() {
        guard !held.isEmpty else { return }
        held.removeFirst().resume()
    }

    /// Says nothing to the next request of `method`.
    func silenceNext(_ method: String) { silentTo = method }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let object = (try? JSONSerialization.jsonObject(with: request.body ?? Data())) as? [String: Any]
        let method = request.url.path == "/sony/ircc" ? Self.key : object?["method"] as? String ?? ""
        heard.append(method)
        let code = method == Self.key
            ? (try? XmlNode.parse(request.body ?? Data()))?.firstDescendantText("IRCCCode") : nil
        if method == Self.key { keys.append(listed.first { $0.code == code }?.name ?? "?") }
        if holds == method { await withCheckedContinuation { held.append($0) } }
        if silentTo == method {
            silentTo = nil
            throw TransportError.transport("The request timed out.")
        }
        if method == "getRemoteControllerInfo" {
            let rows = listed.map { ["name": $0.name, "value": $0.code] }
            let described: [String: Any] = ["bundled": true, "type": "IR_REMOTE_BUNDLE_TYPE_RESERVED01"]
            let answer: [String: Any] = ["result": [described, rows], "id": object?["id"] as? Int ?? 0]
            return HTTPResponse(statusCode: 200, body: try JSONSerialization.data(withJSONObject: answer))
        }
        if method == Self.key, !DemoTV.remoteKeys.contains(where: { $0.code == code }) {
            let taken = "<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" "
                + "s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body>"
                + "<u:X_SendIRCCResponse xmlns:u=\"\(ScalarClient.irccService)\"></u:X_SendIRCCResponse>"
                + "</s:Body></s:Envelope>"
            return HTTPResponse(statusCode: 200, body: Data(taken.utf8))
        }
        return try await television.send(request)
    }
}
