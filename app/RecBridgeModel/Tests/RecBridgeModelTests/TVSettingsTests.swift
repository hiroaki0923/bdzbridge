import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The television's sheets and its part of the settings as the reader works them (`TVRegisterState`,
/// `HelperRegisterState`, `TVSettingsState`): what each offers and holds, what it says, and the presses. The steps
/// behind them are the model's and the package's, held elsewhere (`TVLinkTests`).
@MainActor
final class TVSettingsTests: XCTestCase {
    /// The sheet asks for an address a URL can be built on, goes on to the PIN the television shows, says a wrong one
    /// was turned down with the field emptied, and with the right one registers and is done. The address is held once
    /// the PIN is asked for, and the button until it is four long.
    func testTheSheetAddsATelevisionByThePINAndSaysAWrongOne() async throws {
        let bench = try aBench()
        let television = DemoTV(power: "active")
        let model = bench.modelWithNoRecorder(television: television, credentials: MemoryTVCredentials(),
                                              saved: false)
        let sheet = TVRegisterState(model: model, host: "")
        XCTAssertEqual(sheet.title, "テレビを追加")
        XCTAssertEqual(sheet.pressLabel, "テレビに接続")
        XCTAssertTrue(sheet.holdsThePress, "an empty address could be pressed")
        sheet.typedHost = "192.0.2.30/guide"
        XCTAssertTrue(sheet.holdsThePress, "an address no URL can be built on could be pressed")
        sheet.typedHost = Bench.tvHost
        XCTAssertFalse(sheet.holdsThePress)
        XCTAssertFalse(sheet.holdsTheAddress)

        sheet.press()
        try await until("the PIN was never asked for") { sheet.askingForPIN && !sheet.working }
        XCTAssertEqual(sheet.pressLabel, TVRegisterState.registerLabel)
        XCTAssertTrue(sheet.holdsTheAddress, "the address could be changed with the PIN asked for")
        XCTAssertTrue(sheet.holdsThePress, "a PIN not typed could be pressed")
        XCTAssertFalse(sheet.pinNote.contains(DemoTV.pin), "a real television's number was said")
        XCTAssertNil(sheet.message)

        sheet.pin = "0000"
        XCTAssertFalse(sheet.holdsThePress)
        sheet.press()
        try await until("the wrong number was never turned down") { !sheet.working && sheet.message != nil }
        XCTAssertEqual(sheet.message, TVDriver.pinTurnedDown)
        XCTAssertEqual(sheet.pin, "", "the field kept the number turned down")
        XCTAssertFalse(sheet.done)
        XCTAssertNil(model.tv)

        sheet.pin = DemoTV.pin
        sheet.press()
        try await until("the television was never registered") { sheet.done }
        XCTAssertNil(sheet.message)
        XCTAssertEqual(model.tv?.host, Bench.tvHost)
    }

    /// Opened for a television a scan found, the sheet goes on to it as it appears, and only once however often it
    /// appears. Closed while its step waits for the local network permission -- said in place of a wait, with no
    /// working shown -- the step ends there: the permission coming after it asks the television nothing.
    func testASheetForAFoundTelevisionGoesOnOnceAndClosingItEndsTheStep() async throws {
        let bench = try aBench()
        let television = DemoTV(power: "active")
        let model = bench.modelWithNoRecorder(television: television, credentials: MemoryTVCredentials(),
                                              saved: false)
        let sheet = TVRegisterState(model: model, host: Bench.tvHost, connectAtOnce: true)
        sheet.appeared()
        sheet.appeared()
        try await until("the sheet never went on to the PIN") { sheet.askingForPIN && !sheet.working }
        let registrations = await television.calls.filter { $0.hasPrefix("actRegister") }
        XCTAssertEqual(registrations, ["actRegister cookie=no pin=no"], "appearing again sent the step again")

        bench.permissionLookSays = .blocked
        await television.goSilent()
        let closing = TVRegisterState(model: model, host: Bench.tvHost, connectAtOnce: true, again: true)
        XCTAssertEqual(closing.title, "テレビを登録")
        closing.appeared()
        try await until("the sheet never said the app is kept off the local network") {
            closing.turnedAway
        }
        XCTAssertTrue(closing.working)
        XCTAssertFalse(closing.showsWorking, "a wait was shown beside the notice of what it waits for")
        let before = await television.calls

        closing.closed()
        XCTAssertFalse(closing.turnedAway, "the notice stayed up after the sheet had gone")
        await television.goSilent(false)
        bench.permissionComes()
        try await until("the step never ended") { !closing.working }
        expectEqual(await television.calls, before, "the television was asked something after the sheet went")
        XCTAssertFalse(closing.askingForPIN)
        XCTAssertFalse(closing.done)
    }

    /// A second press before the first step has begun does nothing, and closing the sheet then ends the first: the
    /// television is asked for no registration, and no number goes on its panel.
    func testASecondPressIsHeldAndClosingEndsTheFirstStep() async throws {
        let bench = try aBench()
        let television = DemoTV(power: "active")
        let model = bench.modelWithNoRecorder(television: television, credentials: MemoryTVCredentials(),
                                              saved: false)
        let sheet = TVRegisterState(model: model, host: Bench.tvHost)
        sheet.press()
        XCTAssertTrue(sheet.holdsThePress, "the button was not held from the press on")
        sheet.press()
        sheet.closed()
        // Once the step has asked what is at the address, which it does closed or not, and has ended.
        try await until("the step never ended") {
            await television.calls.contains { $0.hasPrefix("getPowerStatus") } && !sheet.working
        }
        let registrations = await television.calls.filter { $0.hasPrefix("actRegister") }
        XCTAssertEqual(registrations, [], "a registration was asked for after the sheet had closed")
        XCTAssertFalse(sheet.askingForPIN)
    }

    /// The helper's code is six figures: anything else holds the button, and so does a registration out. What went
    /// wrong is said, and the sheet stays.
    func testTheHelpersCodeIsSixFiguresAndWhatWentWrongIsSaid() async throws {
        let bench = try aBench()
        let television = DemoTV(power: "active")
        let credentials = await registered(with: television)
        let model = bench.modelWithNoRecorder(television: television, credentials: credentials)
        await model.start()
        try await untilTheTelevisionIsConnected(model)
        XCTAssertNotNil(model.tvHelper)

        let sheet = HelperRegisterState(model: model)
        XCTAssertTrue(sheet.holdsThePress, "an empty code could be pressed")
        sheet.code = "12345"
        XCTAssertTrue(sheet.holdsThePress, "five figures could be pressed")
        sheet.code = "12345a"
        XCTAssertTrue(sheet.holdsThePress, "a letter could be pressed")
        sheet.code = "123456"
        XCTAssertFalse(sheet.holdsThePress)

        sheet.press()
        XCTAssertTrue(sheet.working)
        XCTAssertTrue(sheet.holdsThePress, "the button was not held while the registration was out")
        try await until("the registration never ended", within: 10) { !sheet.working }
        XCTAssertNotNil(sheet.message, "a helper that is not there said nothing")
        XCTAssertFalse(sheet.done)
        XCTAssertFalse(model.helperRegistered)
    }

    /// The helper's code is six ASCII digits (`TVHelperClient.isACode`): six full-width ones, which a paste or a
    /// hardware keyboard can type past the number pad, hold the button, and so does a digit with a mark combined on
    /// it.
    func testAFullWidthCodeHoldsTheHelpersPress() async throws {
        let sheet = HelperRegisterState(model: try aBench().modelWithNoRecorder())
        sheet.code = "１２３４５６"
        XCTAssertTrue(sheet.holdsThePress, "six full-width digits could be pressed")
        sheet.code = "12345" + "6\u{0301}"
        XCTAssertTrue(sheet.holdsThePress, "a digit with a mark combined on it could be pressed")
        sheet.code = "123456"
        XCTAssertFalse(sheet.holdsThePress)
    }

    /// A registration the helper made and the phone could not keep the token of is said under the field, and the
    /// sheet stays: the settings go on saying 未登録, as the next fetch would find it.
    func testARegistrationThePhoneCouldNotKeepIsSaidAndTheSettingsSayNotRegistered() async throws {
        let bench = try aBench()
        let television = DemoTV(power: "active")
        let credentials = await registered(with: television)
        let helper = HelperOnTheTelevision()
        let model = bench.modelWithNoRecorder(television: TelevisionWithAHelper(television: television, helper: helper),
                                              credentials: credentials, helperTokens: KeepsNoToken())
        await model.start()
        try await untilTheTelevisionIsConnected(model)
        let settings = TVSettingsState(model: model)
        XCTAssertEqual(settings.helperShown, "未登録")

        let sheet = HelperRegisterState(model: model)
        sheet.code = "123456"
        sheet.press()
        try await until("the registration never ended") { !sheet.working }

        XCTAssertEqual(helper.asked, ["/ping", "/v1/pair"], "set up wrong: the helper never registered the app")
        XCTAssertEqual(sheet.message, TVHelperGuide.registrationNotKept)
        XCTAssertFalse(sheet.done, "the sheet closed on a registration the phone did not keep")
        XCTAssertFalse(settings.helperRegistered)
        XCTAssertEqual(settings.helperShown, "未登録")
    }

    /// The television's page as it opens reads the disk again, one that was away as the television was connected to
    /// and has come back since, and asks the helper its version, which nothing had said with the recorder giving the
    /// guide. The version is said for as long as the registration is held.
    func testOpeningThePageReadsTheDiskAndTheHelpersVersion() async throws {
        let bench = try aBench()
        let television = DemoTV(power: "active")
        await television.unmount()
        let credentials = await registered(with: television)
        let helper = HelperOnTheTelevision()
        let model = bench.model(recorder: NamedRecorder(1),
                                television: TelevisionWithAHelper(television: television, helper: helper),
                                credentials: credentials, helperTokens: MemoryTVHelperToken("token"))
        await model.start()
        try await untilTheTelevisionIsConnected(model)
        let settings = TVSettingsState(model: model)
        XCTAssertTrue(settings.helperRegistered, "set up wrong: no registration is held")
        XCTAssertEqual(helper.asked, [], "set up wrong: the helper was asked before the page opened")
        XCTAssertNil(settings.helperVersion, "a version was said before the helper had said it")
        let away = settings.storageLine
        XCTAssertEqual(away, Format.storage(mounted: false, freeBytes: nil, totalBytes: nil, onA: .television))
        await television.unmount(false)

        await settings.opened()

        XCTAssertNotEqual(settings.storageLine, away, "the disk was not read again")
        XCTAssertTrue(settings.storageLine?.hasPrefix("残り ") == true, settings.storageLine ?? "nothing")
        XCTAssertEqual(settings.helperVersion, "0.1.0")
        XCTAssertEqual(helper.asked, ["/ping"])

        settings.forgetHelper()
        XCTAssertNil(settings.helperVersion, "said with no registration held")
        await settings.opened()
        XCTAssertNil(settings.helperVersion)
        XCTAssertEqual(helper.asked, ["/ping"], "the helper was asked with no registration held")
    }

    /// What the last operation left under 状態 is still there once the page has opened: the page is where it is read,
    /// and the read the page makes as it opens was not asked for.
    func testOpeningThePageLeavesWhatIsSaidUnderItsStanding() async throws {
        let bench = try aBench()
        let television = DemoTV(power: "active")
        let credentials = await registered(with: television)
        let model = bench.modelWithNoRecorder(television: television, credentials: credentials)
        await model.start()
        try await untilTheTelevisionIsConnected(model)
        let settings = TVSettingsState(model: model)
        let left = "前の操作の失敗"
        model.tvHost?.problem = left
        let before = await television.calls.count

        await settings.opened()

        expectTrue(await television.calls.dropFirst(before).contains { $0.hasPrefix("getStorageList ") },
                   "set up wrong: the disk was not read")
        XCTAssertEqual(settings.footer, left.asABody)
        XCTAssertTrue(settings.summary.troubled)
    }

    /// The two are asked at once: the helper's version is said while the television still keeps its disk to itself.
    func testTheHelpersVersionDoesNotWaitForTheTelevisionsDisk() async throws {
        let bench = try aBench()
        let television = DemoTV(power: "active")
        let door = HeldTelevision(television, holding: false)
        addTeardownBlock { await door.letGo() }
        let credentials = await registered(with: television)
        let model = bench.model(recorder: NamedRecorder(1),
                                television: TelevisionWithAHelper(television: television,
                                                                  helper: HelperOnTheTelevision(), door: door),
                                credentials: credentials, helperTokens: MemoryTVHelperToken("token"))
        await model.start()
        try await untilTheTelevisionIsConnected(model)
        let settings = TVSettingsState(model: model)
        await door.hold(only: "getStorageList")

        let opening = Task { await settings.opened() }
        try await until("the disk was never asked for") { await door.isHolding }
        try await until("the version waited for the disk") { settings.helperVersion != nil }
        let stillHeld = await door.isHolding
        XCTAssertTrue(stillHeld, "set up wrong: the disk had answered")
        await door.letGo()
        await opening.value
    }

    /// With no television the page opening asks nothing and says nothing.
    func testOpeningThePageWithNoTelevisionAsksNothing() async throws {
        let bench = try aBench()
        let television = DemoTV(power: "active")
        let helper = HelperOnTheTelevision()
        let model = bench.modelWithNoRecorder(television: TelevisionWithAHelper(television: television, helper: helper),
                                              credentials: MemoryTVCredentials(), saved: false,
                                              helperTokens: MemoryTVHelperToken("token"))
        await model.start()
        let settings = TVSettingsState(model: model)
        await settings.opened()
        expectEqual(await television.calls, [])
        XCTAssertEqual(helper.asked, [])
        XCTAssertNil(settings.storageLine)
        XCTAssertNil(settings.helperVersion)
        XCTAssertNil(settings.footer)
    }

    /// With the television connected, its part offers neither 登録する nor 再接続; once it falls silent, 再接続, which
    /// brings it back. A television that wants the app registered again offers 登録する in its place.
    func testTheTelevisionsPartOffersWhatBringsItBack() async throws {
        let bench = try aBench()
        let television = DemoTV(power: "active")
        let credentials = await registered(with: television)
        let model = bench.modelWithNoRecorder(television: television, credentials: credentials)
        await model.start()
        try await untilTheTelevisionIsConnected(model)
        let settings = TVSettingsState(model: model)
        XCTAssertEqual(settings.standing, "接続済み")
        XCTAssertFalse(settings.offersRegistering)
        XCTAssertFalse(settings.offersReconnect)
        XCTAssertTrue(settings.offersTheHelper)
        XCTAssertFalse(settings.helperRegistered)
        XCTAssertNil(settings.footer)

        await television.goSilent()
        await settings.reconnect()
        try await until("the television's silence was never taken for its absence") {
            model.tv?.session.connected == false && model.tv?.session.connecting == false
        }
        XCTAssertTrue(settings.offersReconnect)
        XCTAssertFalse(settings.holdsReconnect)
        let problem = try XCTUnwrap(model.problem(for: .tv), "the television's silence said nothing")
        XCTAssertEqual(settings.footer, problem.asABody)
        await television.goSilent(false)
        await settings.reconnect()
        try await untilTheTelevisionIsConnected(model)
        XCTAssertFalse(settings.offersReconnect)

        let unknown = try aBench()
        let stranger = unknown.modelWithNoRecorder(television: DemoTV(power: "active"),
                                                   credentials: MemoryTVCredentials())
        await stranger.start()
        try await until("the television was not said to need a registration") {
            stranger.tvDriver?.facts.needsPairing == true
        }
        let asked = TVSettingsState(model: stranger)
        XCTAssertTrue(asked.offersRegistering)
        XCTAssertFalse(asked.offersReconnect, "再接続 was offered beside 登録する")
        XCTAssertEqual(asked.standing, "登録が必要です")
    }

    /// The television's row on the settings screen: 未設定 with no television; how the link stands alone before the
    /// television has said its model; the model and how the link stands once it has. The standing is drawn as a
    /// problem while anything is said under 状態: the television fallen silent.
    func testTheTelevisionsRowSaysItsModelAndHowItsLinkStands() async throws {
        let none = TVSettingsState(model: try aBench().modelWithNoRecorder())
        XCTAssertEqual(none.summary, DeviceSummary(standing: TVSettingsState.noTelevision, troubled: false))
        XCTAssertEqual(none.summary.text, TVSettingsState.noTelevision)

        let bench = try aBench()
        let television = DemoTV(power: "active")
        let credentials = await registered(with: television)
        let model = bench.modelWithNoRecorder(television: television, credentials: credentials)
        let settings = TVSettingsState(model: model)
        XCTAssertEqual(settings.summary, DeviceSummary(standing: "接続していません", troubled: false))
        XCTAssertEqual(settings.summary.text, "接続していません")

        await model.start()
        try await untilTheTelevisionIsConnected(model)
        XCTAssertEqual(settings.summary, DeviceSummary(product: DemoTV.model, standing: "接続済み", troubled: false))
        XCTAssertEqual(settings.summary.text, "KJ-SAMPLE · 接続済み")

        await television.goSilent()
        await settings.reconnect()
        try await until("the television's silence was never taken for its absence") {
            model.tv?.session.connected == false && model.tv?.session.connecting == false
        }
        XCTAssertNotNil(settings.footer, "the television's silence said nothing")
        XCTAssertEqual(settings.summary, DeviceSummary(product: DemoTV.model, standing: "応答がありません",
                                                       troubled: true))
    }

    /// テレビを外す counts what waits for the television into its question, and goes only with 外す: closed, the
    /// question leaves everything as it was. With nothing waiting it says nothing of what waits.
    func testTakingTheTelevisionAwayAsksWithWhatWaitsForIt() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let television = DemoTV(power: "active")
        let credentials = await registered(with: television)
        let model = bench.model(recorder: DemoRecorder(), television: television, credentials: credentials)
        await model.start()
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        let settings = TVSettingsState(model: model)

        await settings.remove()
        XCTAssertTrue(settings.asksToRemove)
        XCTAssertFalse(settings.removalMessage.contains("送信待ち"), "said something of what waits with nothing waiting")
        settings.removalClosed()

        let programme = try await programmesNotReserved(model, 1)[0]
        let request = try XCTUnwrap(ReservationRequest(program: programme, quality: "DR", repeating: "none"))
        let store = try XCTUnwrap(model.store)
        try await store.queue(PendingReservation(request: request, serviceName: programme.serviceName, target: .tv))
        await settings.remove()
        XCTAssertTrue(settings.removalMessage.hasSuffix("\nこのテレビ宛の送信待ちの予約 1 件は、送らずに削除します。"),
                      settings.removalMessage)
        settings.removalClosed()
        XCTAssertFalse(settings.asksToRemove)
        XCTAssertNotNil(model.tv, "closing the question took the television away")
        expectEqual(await model.waitingForTheTelevision(), 1)

        await settings.remove()
        await settings.confirmRemoving()
        XCTAssertFalse(settings.asksToRemove)
        XCTAssertNil(model.tv)
        XCTAssertNil(settings.standing)
        expectEqual(await model.waitingForTheTelevision(), 0, "what waited for it stayed")
    }

    /// テレビを外す is held while the television works -- a read of its reservations, held at its door -- and not by
    /// the recorder's work, which sends nothing the question would count.
    func testTakingTheTelevisionAwayIsHeldWhileTheTelevisionWorks() async throws {
        let (recorder, door, model) = try await atHomeWithBothDevices()
        let settings = TVSettingsState(model: model)
        XCTAssertFalse(settings.holdsRemoving, "held with both devices at rest")

        let host = try XCTUnwrap(model.tvHost)
        await door.hold(only: "getScheduleList")
        let reading = Task { await host.loadReservations() }
        try await until("the television was never busy") { await door.isHolding && model.isBusy(for: .tv) }
        XCTAssertTrue(settings.holdsRemoving, "not held while the television worked")
        await door.letGo()
        await reading.value
        try await until("the television was still busy after its read") { !model.isBusy(for: .tv) }
        XCTAssertFalse(settings.holdsRemoving, "still held once the television's work was over")

        await recorder.hold(only: "X_GetTitleList")
        let titles = Task { await model.recorderHost.loadTitles(force: true) }
        try await until("the recorder was never busy") { model.isBusy(for: .recorder) }
        XCTAssertFalse(model.isBusy(for: .tv), "set up wrong: the television was at work")
        XCTAssertFalse(settings.holdsRemoving, "held by the recorder's work")
        await recorder.letGo()
        await titles.value
        try await until("the recorder was still busy after its read") { !model.isBusy(for: .recorder) }
        XCTAssertFalse(settings.holdsRemoving, "held once both devices were at rest")
    }
}

/// The helper's token kept through a save that keeps nothing: as a store that cannot write keeps nothing and says
/// nothing.
private struct KeepsNoToken: TVHelperTokenStore {
    let kept = MemoryTVHelperToken()

    func load() -> String? { kept.load() }
    func save(_ token: String) {}
    func remove() { kept.remove() }
}
