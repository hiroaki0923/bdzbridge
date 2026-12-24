import Foundation
import Observation
@testable import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// The remote's window: its button offered once there is a recorder, its buttons as the model has them, the recorder's
/// power and the question before it is switched on, the turn to the demo's television, and each opening a remote of its
/// own.
final class RemoteWindowTests: WindowTestCase {
    /// The remote's window on `app`'s model, its power read again a moment after the power's button rather than the
    /// three seconds the app gives a device, and a television's every `poll` rather than every five seconds
    /// (`RemoteState.init(model:settle:poll:)`).
    @MainActor
    private func remote(_ app: RecBridgeApp, poll: Duration = .seconds(5)) -> RemoteWindow {
        RemoteWindow(RemoteState(model: app.model, settle: .milliseconds(200), poll: poll))
    }

    /// A block's kind, as the window names it.
    private func kind(_ block: RemoteBlock) -> RemoteKeysKind {
        switch block {
        case .row: .row
        case .pad: .pad
        case .grid: .grid
        }
    }

    /// The round button is offered once there is a device to open the remote for, the demo's recorder among them, and
    /// is named as the model names the remote.
    @MainActor
    func testTheRemotesButtonIsOfferedOnceThereIsARecorder() async throws {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path,
                                    version: "0.1 (1)")
        await app.start()
        let offer = app.remoteOffer()
        let none = await offer.read()
        XCTAssertFalse(none.offered, "the remote was offered with no device to open it for")
        XCTAssertEqual(none.label, RemoteState.title)
        await app.devices().enterDemo()
        let offered = await until(offer.read) { $0.offered }
        XCTAssertEqual(offered.label, RemoteState.title)
    }

    /// The remote opened on the demo's recorder: the one device, so no choice; the three pages in the model's words;
    /// the page's buttons in the model's blocks, words and order, the pad's five as the window keeps them; the power's
    /// apart from the pages; the numbers' grid and the colour buttons with their colours; the question's words; and
    /// nothing said.
    @MainActor
    func testTheRemoteLaysOutTheRecordersButtonsAsTheModelHasThem() async throws {
        let app = await demo()
        let window = remote(app)
        defer { Task { await window.closed() } }
        let shown = await window.read()
        XCTAssertEqual(shown.devices.map(\.code), ["recorder"])
        XCTAssertEqual(shown.devices.map(\.label), [DeviceSlot.recorder.label])
        XCTAssertEqual(shown.device, "recorder")
        XCTAssertEqual(shown.pages.map(\.code), RemotePage.allCases.map(\.rawValue))
        XCTAssertEqual(shown.pages.map(\.label), RemotePage.allCases.map(\.label))
        XCTAssertEqual(shown.page, "basic")

        let basic = window.remote.blocks(on: .basic)
        XCTAssertEqual(shown.blocks.map(\.kind), basic.map(kind))
        let buttons = basic.flatMap(faces(of:))
        let keys = shown.blocks.flatMap(\.keys)
        XCTAssertEqual(keys.map(\.id), buttons.map(\.id))
        XCTAssertEqual(keys.map(\.label), buttons.map(\.label))
        XCTAssertEqual(keys.map(\.spoken), buttons.map(\.spoken))
        XCTAssertEqual(keys.map(\.glyph?.rawValue), buttons.map(\.glyph?.rawValue))
        let pad = try XCTUnwrap(shown.blocks.first { $0.kind == .pad })
        XCTAssertEqual(pad.keys.map(\.id), ["up", "left", "confirm", "right", "down"])

        let power = try XCTUnwrap(window.remote.powerFace)
        XCTAssertNotNil(shown.power)
        XCTAssertEqual(shown.power?.id, power.id)
        XCTAssertEqual(shown.power?.glyph, .power)
        XCTAssertEqual(shown.power?.spoken, power.spoken)
        XCTAssertFalse(keys.contains { $0.id == power.id }, "the power's button was on a page")

        XCTAssertNil(shown.asked)
        let quiet = await until(window.read) { $0.note.isEmpty && !$0.subdued }
        XCTAssertTrue(quiet.progress.isEmpty)
        XCTAssertTrue(quiet.failure.isEmpty)
        XCTAssertFalse(quiet.holdsKeys)

        await window.turnTo("numbers")
        let numbers = await until(window.read) { $0.page == "numbers" }
        let grid = try XCTUnwrap(numbers.blocks.first)
        XCTAssertEqual(grid.kind, .grid)
        XCTAssertEqual(grid.columns, 3)
        XCTAssertEqual(grid.keys.map(\.label), (1...12).map(String.init))
        let colours = try XCTUnwrap(numbers.blocks.first { $0.keys.contains { $0.tint != nil } })
        XCTAssertEqual(colours.keys.map(\.tint), [.blue, .red, .green, .yellow])
        await window.turnTo("nowhere")
        let still = await window.read()
        XCTAssertEqual(still.page, "numbers", "a page the model has not was turned to")
    }

    /// The power's button puts the demo's recorder in standby, which the line says once its power has been read again,
    /// the keys still enabled. A key then asks before the recorder is switched on: キャンセル sends nothing and the key
    /// asks again; 電源を入れる holds the keys, subdued, until the recorder is on, and the line goes. Closed after its
    /// yes, the question is not undone.
    @MainActor
    func testTheRecordersPowerAndTheQuestionBeforeItIsSwitchedOn() async throws {
        let app = await demo()
        let window = remote(app)
        defer { Task { await window.closed() } }
        _ = await until(window.read) { $0.note.isEmpty && !$0.subdued }

        await window.press("power")
        let standby = await until(window.read) { $0.note == RemoteState.recorderInStandby.asABody }
        XCTAssertFalse(standby.subdued, "the keys of a recorder in standby were not enabled")
        XCTAssertEqual(standby.longestStandbyNote, RemoteState.longestStandbyNote.asABody)
        XCTAssertTrue(standby.failure.isEmpty)
        XCTAssertFalse(standby.holdsKeys, "the keys were held for a recorder in standby")

        await window.press("home")
        let asking = await until(window.read) { $0.asked != nil }
        XCTAssertEqual(asking.asked?.title, RemoteState.askTitle)
        XCTAssertEqual(asking.asked?.message, RemoteState.askMessage)
        XCTAssertEqual(asking.asked?.action, RemoteState.confirmLabel)
        XCTAssertEqual(asking.asked?.destructive, false, "電源を入れる was drawn as a delete")
        XCTAssertEqual(asking.asked?.closing, SheetWords.cancelLabel)
        await window.askClosed()
        let declined = await window.read()
        XCTAssertNil(declined.asked)
        XCTAssertEqual(declined.note, RemoteState.recorderInStandby.asABody, "キャンセル switched the recorder on")
        XCTAssertFalse(declined.subdued)
        await window.press("home")
        _ = await until(window.read) { $0.asked != nil }

        await window.confirmSwitchOn()
        await window.askClosed()
        let switching = await window.read()
        XCTAssertNil(switching.asked)
        XCTAssertTrue(switching.holdsKeys, "a close after 電源を入れる undid it")
        XCTAssertTrue(switching.subdued, "the keys held were not subdued")
        let on = await until(window.read, within: 60) { !$0.holdsKeys }
        XCTAssertTrue(on.failure.isEmpty, on.failure)
        XCTAssertTrue(on.note.isEmpty, on.note)
        XCTAssertFalse(on.subdued)

        await window.press("home")
        // Nothing says that the press has come back: time for its few requests at the demo's pace.
        try await polls(5, every: .milliseconds(100))
        let pressed = await window.read()
        XCTAssertNil(pressed.asked, "the recorder was not on after 電源を入れる")
        XCTAssertTrue(pressed.failure.isEmpty, pressed.failure)
    }

    /// With the demo's television added, the remote offers both, the recorder first; turned to the television its
    /// buttons are the television's -- the volume, and not the recorder's オプション -- and its power's button puts it
    /// in standby, which the line says, its other keys subdued, a press of one sending nothing; switched on behind
    /// the remote's back, it has them back by the next read. The choice is the one the next opening is turned to,
    /// and a remote closed reads the television's power no more.
    @MainActor
    func testTheRemoteTurnsToTheDemosTelevision() async throws {
        let app = await demo()
        _ = await app.model.findTV(at: DemoTV.host)
        let asked = await app.model.registerTV(at: DemoTV.host, pin: nil)
        XCTAssertEqual(asked, .pinNeeded)
        let registered = await app.model.registerTV(at: DemoTV.host, pin: DemoTV.pin)
        XCTAssertEqual(registered, .registered)

        let window = remote(app, poll: .milliseconds(100))
        defer { Task { await window.closed() } }
        let both = await until(window.read, within: 20) { $0.devices.count == 2 }
        XCTAssertEqual(both.devices.map(\.code), ["recorder", "tv"])
        XCTAssertEqual(both.devices.map(\.label), [DeviceSlot.recorder.label, DeviceSlot.tv.label])
        XCTAssertEqual(both.device, "recorder")

        await window.choose("tv")
        let television = await until(window.read, within: 20) { shown in
            shown.device == "tv" && shown.blocks.flatMap(\.keys).contains { $0.id == "volumeUp" }
        }
        let ids = television.blocks.flatMap(\.keys).map(\.id)
        XCTAssertTrue(ids.contains("volumeDown"))
        XCTAssertTrue(ids.contains("mute"))
        XCTAssertFalse(ids.contains("options"), "the television's remote had the recorder's オプション")
        XCTAssertEqual(ids, window.remote.blocks(on: .basic).flatMap(faces(of:)).map(\.id))
        XCTAssertNotNil(television.power)

        await window.press("power")
        let standby = await until(window.read) { $0.note == RemoteState.televisionInStandby.asABody }
        XCTAssertTrue(standby.subdued, "the keys of a television in standby were enabled")
        await window.press("volumeUp")
        try await polls(3, every: .milliseconds(100))
        let pressed = await window.read()
        XCTAssertTrue(pressed.failure.isEmpty && pressed.subdued, "a key of a television in standby came to something")

        // Its power key pressed by other means than this remote, as its own remote would.
        let powerKey = try XCTUnwrap(app.model.tvRemoteKeys.first { $0.name == TVDriver.powerKey })
        let switchedOn = await app.model.press(powerKey)
        XCTAssertEqual(switchedOn, .pressed)
        let back = await until(window.read) { !$0.subdued && $0.note.isEmpty }
        XCTAssertTrue(back.failure.isEmpty, back.failure)

        let next = remote(app)
        let opened = await next.read()
        XCTAssertEqual(opened.device, "tv", "the next opening was not turned to the device chosen")
        await next.closed()

        await window.closed()
        let switchedOff = await app.model.press(powerKey)
        XCTAssertEqual(switchedOff, .pressed)
        try await polls(6, every: .milliseconds(100))
        let closed = await window.read()
        XCTAssertFalse(closed.subdued, "the television's power was read once the remote had closed")
    }

    /// Each opening is a remote of its own: what is turned on one is not on the next. A remote closed tells its
    /// listener nothing more.
    @MainActor
    func testEachOpeningIsARemoteOfItsOwn() async throws {
        let app = await demo()
        let first = await app.remote()
        await first.turnTo("more")
        let second = await app.remote()
        let other = await second.read()
        XCTAssertEqual(other.page, "basic", "a page turned on one remote was on the next")

        let listener = Counting()
        first.observe(listener)
        _ = await until({ listener.count }) { $0 >= 1 }
        await first.closed()
        let told = listener.count
        await first.turnTo("numbers")
        // Turns enough for a listener still told to have been told.
        await aThousandTurns()
        XCTAssertEqual(listener.count, told, "a remote closed told its listener")
        await second.closed()
    }
}
