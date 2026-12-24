import Foundation
import RecorderKit
import XCTest
@testable import RecBridgeModel

/// The recorder's part of the settings as the reader works it (`RecorderSettingsState`): the address and MAC fields
/// starting at what is saved and following the model, what an address typed offers and says, and the presses. The
/// connect itself is the model's, held elsewhere.
@MainActor
final class RecorderSettingsTests: XCTestCase {
    /// The recorder's wireless MAC, handed over at an attach, is kept for the next launch and the runs with no
    /// screen, beside the MAC the field shows and not in it; one reported as none leaves it, another reported takes
    /// its place, and forgetting the MAC forgets it with the others (issue #185).
    func testTheWirelessMACIsKeptBesideTheOneShownAndGoesWithIt() async throws {
        let bench = try aBench()
        bench.keep(mac: WhichRecorderTests.firstsMAC)
        let model = bench.model(recorders: [:])
        let wireless = "f8:4e:17:00:00:0a"

        model.recorderHost.keepWirelessMAC("F8-4E-17-00-00-0A")
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), wireless)
        XCTAssertEqual(model.recorder.session.macsToWake, [WhichRecorderTests.firstsMAC, wireless])
        XCTAssertEqual(model.mac, WhichRecorderTests.firstsMAC, "the MAC shown is the wired one")
        XCTAssertEqual(bench.model(recorders: [:]).recorder.session.wirelessMac, wireless,
                       "the next launch did not read the wireless MAC")

        model.recorderHost.keepWirelessMAC("")
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), wireless,
                       "an answer of none took the MAC kept")
        XCTAssertEqual(model.recorder.session.wirelessMac, wireless, "an answer of none took the MAC kept")

        model.recorderHost.keepWirelessMAC("f8:4e:17:00:00:0b")
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), "f8:4e:17:00:00:0b")
        model.remember(typedMac: "f8:4e:17:00:00:0c")
        model.forgetMac()
        XCTAssertNil(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), "forgetting the MAC kept the other")
        XCTAssertNil(bench.defaults.string(forKey: DefaultsKey.recorderTypedMac), "forgetting the MAC kept the one typed")
        XCTAssertEqual(model.recorder.session.macsToWake, [])
    }

    /// The fields start at what is saved. A MAC typed is kept as it is typed, apart from the wired one, and is what
    /// the field shows; a half-typed one is not kept, and an emptied field forgets every MAC. The field follows the
    /// MAC it shows -- the one typed, or else the wired one -- but for a half-typed MAC with none, which already
    /// agrees with none.
    func testTheFieldsStartAtWhatIsSavedAndTheMACIsKeptAsItIsTyped() async throws {
        let bench = try aBench()
        bench.keep(mac: WhichRecorderTests.firstsMAC)
        let model = bench.model(recorders: [:])
        let saved = try XCTUnwrap(model.mac, "the MAC kept was not read")
        let settings = RecorderSettingsState(model: model)
        settings.appeared()
        settings.macMoved()
        XCTAssertEqual(settings.typedHost, Bench.host)
        XCTAssertEqual(settings.typedMac, saved)

        let typed = "F8-4E-17-00-00-02"
        settings.typedMac = typed
        XCTAssertEqual(model.session.typedMac, WakeOnLan.normalise(typed), "the MAC typed was not kept")
        XCTAssertEqual(model.mac, saved, "the MAC typed took the wired one's place")
        XCTAssertEqual(settings.macShown, WakeOnLan.normalise(typed))
        settings.typedMac = "02:00"
        XCTAssertEqual(model.session.typedMac, WakeOnLan.normalise(typed), "a half-typed MAC replaced the one before it")
        settings.typedMac = ""
        XCTAssertNil(model.session.typedMac, "the emptied field did not forget the MAC typed")
        XCTAssertNil(model.mac, "the emptied field did not forget the MAC")

        model.recorderHost.remember(mac: WhichRecorderTests.firstsMAC)
        settings.macMoved()
        XCTAssertEqual(settings.typedMac, saved, "the field did not follow the MAC the model kept")
        model.forgetMac()
        settings.macMoved()
        XCTAssertEqual(settings.typedMac, "", "the field kept a MAC the model forgot")
        settings.typedMac = "02:00"
        settings.macMoved()
        XCTAssertEqual(settings.typedMac, "02:00", "a half-typed MAC was taken away with no MAC saved")

        // An address field that is not empty is not put back as the screen appears again.
        settings.typedHost = Bench.otherHost
        settings.appeared()
        XCTAssertEqual(settings.typedHost, Bench.otherHost)
    }

    /// Typing a MAC forgets nothing the recorder reported, whatever is typed -- the wired MAC again, however it is
    /// written, half a MAC, another MAC -- and with no wired MAC kept as well: the wired one and the wireless one
    /// stay in the session and for the runs with no screen, and are woken at beside the one typed.
    func testTypingAMACForgetsNothingTheRecorderReported() async throws {
        let wireless = "f8:4e:17:00:00:0a"
        for wired in [WhichRecorderTests.firstsMAC, nil] {
            let bench = try aBench()
            if let wired { bench.keep(mac: wired) }
            bench.defaults.set(wireless, forKey: DefaultsKey.recorderWirelessMac)
            let model = bench.model(recorders: [:])
            let settings = RecorderSettingsState(model: model)
            settings.appeared()
            settings.macMoved()
            let reported = [DefaultsKey.recorderMac, DefaultsKey.recorderMacHost, DefaultsKey.recorderWirelessMac]
            let kept = reported.map { bench.defaults.string(forKey: $0) }

            for typed in ["F8-4E-17-00-00-01", "02:00", "F8-4E-17-00-00-02"] {
                settings.typedMac = typed
                XCTAssertEqual(model.mac, wired, typed)
                XCTAssertEqual(model.session.wirelessMac, wireless, "forgotten for \(typed)")
                XCTAssertEqual(reported.map { bench.defaults.string(forKey: $0) }, kept,
                               "the runs with no screen lost a MAC for \(typed)")
            }
            XCTAssertEqual(model.session.macsToWake, ["f8:4e:17:00:00:02", wired, wireless].compactMap { $0 })
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderTypedMac), "f8:4e:17:00:00:02")
        }
    }

    /// The field following the model's MAC is not the reader typing: the model's MAC gone to none, or moved to
    /// another, by itself -- as the demo's end or an attach moves it -- leaves what the defaults keep for waking the
    /// recorder as it was. Typed, none would forget every MAC kept, and another would be written down.
    func testTheFieldFollowingTheModelChangesNothingKept() async throws {
        let bench = try aBench()
        bench.keep(mac: WhichRecorderTests.firstsMAC)
        bench.defaults.set("f8:4e:17:00:00:0a", forKey: DefaultsKey.recorderWirelessMac)
        let model = bench.model(recorders: [:])
        let settings = RecorderSettingsState(model: model)
        settings.appeared()
        settings.macMoved()
        let kept = Self.macsKept(in: bench)

        model.session.forgetMac()
        settings.macMoved()
        XCTAssertEqual(settings.typedMac, "", "the field did not follow the model to none")
        XCTAssertEqual(Self.macsKept(in: bench), kept, "following the model to none forgot what is kept")

        model.session.remember(mac: "f8:4e:17:00:00:02")
        settings.macMoved()
        XCTAssertEqual(settings.typedMac, "f8:4e:17:00:00:02", "the field did not follow the model's MAC")
        XCTAssertEqual(Self.macsKept(in: bench), kept, "following the model to another MAC wrote it down")

        model.session.remember(typedMac: "f8:4e:17:00:00:0c")
        settings.macMoved()
        XCTAssertEqual(settings.typedMac, "f8:4e:17:00:00:0c", "the field did not follow the MAC typed")
        model.session.remember(mac: "f8:4e:17:00:00:03")
        settings.macMoved()
        XCTAssertEqual(settings.typedMac, "f8:4e:17:00:00:0c", "the wired MAC moving took the MAC typed off the field")
        XCTAssertEqual(Self.macsKept(in: bench), kept, "following the model wrote down what it holds")
    }

    /// What the defaults keep for waking the recorder: the wired MAC, where it was read, the wireless MAC and the
    /// MAC typed.
    private static func macsKept(in bench: Bench) -> [String?] {
        [DefaultsKey.recorderMac, DefaultsKey.recorderMacHost, DefaultsKey.recorderWirelessMac,
         DefaultsKey.recorderTypedMac]
            .map { bench.defaults.string(forKey: $0) }
    }

    /// A recorder that has stopped letting this device in, as 再接続 finds it: the state says that a registration is
    /// needed, as a television's does, 再接続 is offered beside it, and the line says where on the recorder to let
    /// the device in, by the name the app gives it. Once the reader has, 再接続 goes through: 接続済み, and no 再接続.
    func testARecorderThatHasNotLetTheDeviceInSaysARegistrationIsNeeded() async throws {
        let (_, recorder, model) = try await connectedHome()
        let settings = RecorderSettingsState(model: model)
        settings.appeared()
        XCTAssertEqual(settings.standing, "接続済み")
        XCTAssertFalse(settings.offersReconnect)

        await recorder.answer(Ask.firmware, with: .status(403))
        await reconnect(model)

        XCTAssertEqual(settings.standing, "登録が必要です")
        XCTAssertTrue(settings.offersReconnect)
        XCTAssertEqual(model.problem(for: .recorder),
                       RecorderError.notRegistered(as: Surroundings.defaultClientName).explanation)

        await reconnect(model)

        XCTAssertEqual(settings.standing, "接続済み")
        XCTAssertFalse(settings.offersReconnect)
    }

    /// The recorder's row on the settings screen: 未設定 with no address; how the link stands alone before the recorder
    /// has said its model; the model and how the link stands once it has. The standing is drawn as a problem while one
    /// is said on the recorder's page: given up on, or not letting this device in.
    func testTheRecordersRowSaysItsModelAndHowItsLinkStands() async throws {
        let none = RecorderSettingsState(model: try aBench().modelWithNoRecorder())
        XCTAssertEqual(none.summary, DeviceSummary(standing: RecorderSettingsState.notSetUp, troubled: false))
        XCTAssertEqual(none.summary.text, RecorderSettingsState.notSetUp)

        let silent = try aBench().model(recorders: [:])
        let unheard = RecorderSettingsState(model: silent)
        XCTAssertEqual(unheard.summary, DeviceSummary(standing: "接続していません", troubled: false))
        XCTAssertEqual(unheard.summary.text, "接続していません")
        await silent.start()
        try await untilGivenUp(silent)
        XCTAssertEqual(unheard.problem, try XCTUnwrap(silent.problem(for: .recorder), "giving up said nothing").asABody)
        XCTAssertEqual(unheard.summary, DeviceSummary(standing: "応答がありません", troubled: true))

        let (_, recorder, model) = try await connectedHome()
        let settings = RecorderSettingsState(model: model)
        let product = try XCTUnwrap(model.info?.product, "the recorder said nothing of itself")
        XCTAssertNil(settings.problem)
        XCTAssertEqual(settings.summary, DeviceSummary(product: product, standing: "接続済み", troubled: false))
        XCTAssertEqual(settings.summary.text, "\(product) · 接続済み")

        await recorder.answer(Ask.firmware, with: .status(403))
        await reconnect(model)
        XCTAssertNotNil(settings.problem, "a recorder that did not let the device in said nothing")
        XCTAssertEqual(settings.summary, DeviceSummary(product: product, standing: "登録が必要です", troubled: true))
    }

    /// With the saved address in the field and nothing connected, 再接続 is offered; an address typed offers
    /// このアドレスに接続 in its place, said back with a port it will not use, and held for an address no URL can be
    /// built on.
    func testAnAddressTypedOffersTheConnectAndTheSavedOneTheReconnect() async throws {
        let bench = try aBench()
        let model = bench.model(recorders: [:])
        await model.start()
        try await untilGivenUp(model)
        let settings = RecorderSettingsState(model: model)
        settings.appeared()
        XCTAssertFalse(settings.offersConnect)
        XCTAssertTrue(settings.offersReconnect)
        XCTAssertFalse(settings.holdsReconnect)
        XCTAssertEqual(settings.standing, model.session.standing())
        XCTAssertNil(settings.tidied.note)

        settings.typedHost = "\(Bench.otherHost):64220"
        XCTAssertTrue(settings.offersConnect)
        XCTAssertFalse(settings.offersReconnect)
        XCTAssertFalse(settings.holdsConnect)
        XCTAssertEqual(settings.tidied.note?.text, "ポート番号は不要です。「:64220」は使わずに \(Bench.otherHost) に接続します。")
        XCTAssertEqual(settings.tidied.note?.warning, false)

        settings.typedHost = "192.0.2.10/guide"
        XCTAssertTrue(settings.offersConnect)
        XCTAssertTrue(settings.holdsConnect, "an address no URL can be built on could be connected to")
        XCTAssertEqual(settings.tidied.note?.text,
                       "アドレスの形式が正しくありません。192.168.1.10 のような IP アドレスを入力してください。")
        XCTAssertEqual(settings.tidied.note?.warning, true)

        // An address saved untidy, as an older version saved one typed with its port: the field shows it as saved,
        // and this offers the connect that saves it tidied, where 再接続 would only try it again.
        let older = try aBench().model(recorders: [:], saved: "\(Bench.host):64220")
        let untidy = RecorderSettingsState(model: older)
        untidy.appeared()
        XCTAssertEqual(untidy.typedHost, "\(Bench.host):64220")
        XCTAssertTrue(untidy.offersConnect, "an address saved untidy was offered only 再接続")

        // With no address saved there is nothing to say of the link, nor to connect to again.
        let first = try aBench().modelWithNoRecorder()
        let none = RecorderSettingsState(model: first)
        none.appeared()
        XCTAssertNil(none.standing)
        XCTAssertFalse(none.offersConnect)
        XCTAssertFalse(none.offersReconnect)
    }

    /// このアドレスに接続 saves the address tidied, which the field then shows, and connects to it; a recorder the search
    /// found, tapped, does the same; and the field follows the address when the model moves it.
    func testTheConnectSavesTheAddressTidiedAndTheFieldShowsIt() async throws {
        let bench = try aBench()
        let model = bench.model(recorders: [Bench.host: NamedRecorder(1), Bench.otherHost: NamedRecorder(2)])
        await model.start()
        try await untilConnected(model)
        let settings = RecorderSettingsState(model: model)
        settings.appeared()
        XCTAssertFalse(settings.offersConnect)
        XCTAssertFalse(settings.offersReconnect, "再接続 was offered for the recorder connected to")

        settings.typedHost = " \(Bench.otherHost):64220 "
        await settings.connect()
        XCTAssertEqual(settings.typedHost, Bench.otherHost, "the field did not show the address saved")
        XCTAssertEqual(model.host, Bench.otherHost)
        try await untilConnected(model, "the address typed was never connected to")
        XCTAssertFalse(settings.offersConnect)

        await settings.choose(Bench.host)
        XCTAssertEqual(settings.typedHost, Bench.host)
        XCTAssertEqual(model.host, Bench.host)

        settings.typedHost = Bench.otherHost
        settings.hostMoved()
        XCTAssertEqual(settings.typedHost, model.host, "the field kept an address the model had moved from")
    }

    /// 無線 MAC アドレス, under the MAC field, is the wireless MAC kept, before a connect as well; none once the
    /// recorder has answered with none -- one on Wi-Fi then wakes only at a MAC typed, as a BDZ-EW520 did --, and
    /// nothing before it has answered with none kept; the one reported once there is one. The MAC typed is not it,
    /// and what the recorder says of itself is there once it has answered, without it.
    func testTheWirelessMACIsShownUnderTheMACOnceKeptOrAnsweredFor() async throws {
        let kept = try aBench()
        kept.defaults.set("f8:4e:17:00:00:0b", forKey: DefaultsKey.recorderWirelessMac)
        XCTAssertEqual(RecorderSettingsState(model: kept.model(recorders: [:])).wirelessMacShown, "f8:4e:17:00:00:0b",
                       "the wireless MAC kept was not shown before a connect")

        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        await recorder.answer("X_GetPrivateIp", with: AppModelTests.networkSettings(wireless: ""))
        let model = bench.model(recorders: [Bench.host: recorder])
        let settings = RecorderSettingsState(model: model)
        XCTAssertNil(settings.wirelessMacShown, "none was said before the recorder answered")
        XCTAssertEqual(settings.facts, [], "said before the recorder did")

        await model.start()
        try await untilConnected(model)
        XCTAssertEqual(settings.wirelessMacShown, RecorderSettingsState.noWirelessMac)
        XCTAssertEqual(settings.facts.first?.label, RecorderSettingsState.productLabel)
        XCTAssertFalse(settings.facts.contains { $0.label == RecorderSettingsState.wirelessMacLabel },
                       "the wireless MAC was among what the recorder says of itself")
        settings.typedMac = "F8-4E-17-00-00-0C"
        XCTAssertEqual(settings.wirelessMacShown, RecorderSettingsState.noWirelessMac,
                       "the MAC typed was shown as the wireless one")

        await recorder.answer("X_GetPrivateIp", with: AppModelTests.networkSettings(wireless: "F8-4E-17-00-00-0A"))
        await reconnect(model)
        XCTAssertEqual(settings.wirelessMacShown, "f8:4e:17:00:00:0a", "the wireless MAC reported was not shown")
    }
}
