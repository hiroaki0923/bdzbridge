import Foundation
import Observation
@testable import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// The settings windows: the recorder's part and its fields, the television registered from its sheet and taken away,
/// the registration kept sealed in the folder that stays on the device, the stations hidden, moved and put back, and the
/// fields following the address and the MAC the model sets.
final class SettingsWindowTests: WindowTestCase {
    /// When the overnight run last fetched the guide is said after when the guide was fetched, once the run has
    /// written a time, read from what it wrote as the screen is made.
    @MainActor
    func testTheSettingsSayWhenTheOvernightRunLastFetchedTheGuide() async throws {
        let app = await demo()
        let settings = await app.settings()
        let before = await until(settings.read) { $0.guide.contains { $0.label == SettingsWords.lastRefreshLabel } }
        XCTAssertEqual(before.guide.map(\.label), ["地上デジタル", "BS", "CS", SettingsWords.lastRefreshLabel])

        WrittenDefaults.android(files: folder.path).set(RecorderTime.format(Date(timeIntervalSince1970: 1_700_000_000)),
                                                        forKey: DefaultsKey.lastBackgroundRefresh)
        let after = await app.settings().read()
        XCTAssertEqual(after.guide.map(\.label), ["地上デジタル", "BS", "CS", SettingsWords.lastRefreshLabel,
                                                  SettingsWords.lastOvernightRefreshLabel])
        XCTAssertEqual(after.guide.last?.value, "11/15(水) 07:13")
    }

    /// What the settings say by what the model holds is the model's too: the recorder's facts, its wireless MAC under
    /// the MAC field, the modes offered, the guide's counts and its last refresh, the footers in the demo and out of it,
    /// and how far a search has got, which the tutorial says in the same words.
    @MainActor
    func testTheSettingsSayWhatTheModelHoldsInItsWords() async throws {
        let app = await demo()
        let settings = await app.settings()
        let shown = await until(settings.read) { !$0.facts.isEmpty && !$0.guide.isEmpty }
        let info = try XCTUnwrap(app.model.info)
        XCTAssertEqual(Array(shown.facts.map(\.label).prefix(2)),
                       [RecorderSettingsState.productLabel, RecorderSettingsState.nameLabel])
        let guideRow = shown.facts.first { $0.label == RecorderSettingsState.guideLabel }
        XCTAssertEqual(guideRow?.value, RecorderSettingsState.guideShown(info.epgCapable))
        XCTAssertEqual(shown.facts.map(\.label), RecorderSettingsState(model: app.model).facts.map(\.label))
        XCTAssertEqual(shown.wirelessMac, RecorderSettingsState.noWirelessMac, "the demo's recorder has none")
        XCTAssertEqual(shown.qualities.map(\.label), RecorderDriver.recordsIn.map(SheetWords.qualityLabel))
        XCTAssertEqual(shown.guide.first { $0.label == Codes.broadcastingLabel["td"] }?.value,
                       SettingsWords.countsLine(app.model.counts["td"]))
        XCTAssertTrue(shown.guide.contains { $0.label == SettingsWords.lastRefreshLabel && !$0.value.isEmpty })
        // The demo's types, the 4K one it has no guide of left out, then when the guide was fetched.
        XCTAssertEqual(shown.guide.map(\.label), ["地上デジタル", "BS", "CS", SettingsWords.lastRefreshLabel])
        XCTAssertEqual(shown.searchFooter, SettingsWords.searchFooter(inDemo: true))
        XCTAssertEqual(shown.demoFooter, SettingsWords.demoFooter(inDemo: true))
        XCTAssertEqual(shown.guideSourceFooter, "", "a footer of a choice was said with no choice to make")
        XCTAssertEqual(shown.guideSourceAlone, "")
        XCTAssertEqual(shown.helperProblem, "")
        XCTAssertEqual(shown.searchingLine, "")

        // What the helper's last fetch said is a line of its own, as a body says it, and no part of the footer.
        app.model.helperProblem = TVHelperError.transport("").explanation
        let said = await until(settings.read) { !$0.helperProblem.isEmpty }
        XCTAssertEqual(said.helperProblem, "テレビのヘルパーが応答しません。")
        XCTAssertEqual(said.guideSourceFooter, "")
        app.model.helperProblem = nil
        _ = await until(settings.read) { $0.helperProblem.isEmpty }

        let devices = await app.devices()
        app.model.scanning = (done: 3, total: 1024)
        let searching = await until(settings.read) { $0.toSearch == 1024 }
        XCTAssertTrue(searching.searchHeld)
        XCTAssertEqual(searching.searchingLine, SettingsWords.searchingLine((done: 3, total: 1024)))
        let tutorial = await until(devices.read) { $0.toSearch == 1024 }
        XCTAssertEqual(tutorial.searchingLine, SettingsWords.searchingLine((done: 3, total: 1024)))
        XCTAssertEqual(tutorial.tutorial.typeAddressLabel, Tutorial.typeAddressLabel)
        XCTAssertEqual(tutorial.tutorial.introduction,
                       "ソニーのブルーレイディスクレコーダー（BDZ シリーズ）用のアプリです。"
                       + "レコーダーの番組表をこの端末で見て、録画予約や録画した番組の整理ができます。"
                       + "USB ハードディスクに録画できるソニーのテレビにも、録画予約を送れます。"
                       + "テレビにアプリ「RecBridge ヘルパー」を入れると、レコーダーがなくても、テレビの番組表から録画予約ができます。"
                       + "まず、お使いのレコーダーとテレビを追加しましょう。")
        XCTAssertEqual(tutorial.tutorial.step2Title, "この端末をレコーダーやテレビと同じ Wi-Fi につなぐ")
        app.model.scanning = nil

        await settings.leaveDemo()
        let after = await until(settings.read) { !$0.demo }
        XCTAssertEqual(after.searchFooter, SettingsWords.searchFooter(inDemo: false))
        XCTAssertEqual(after.demoFooter, SettingsWords.demoFooter(inDemo: false))
    }

    /// The settings say the demo's recorder and the guide kept, take what is typed as the reader's and what the model
    /// sets as its own, keep the mode chosen, and end the demo, the fields following and the recorder's row saying
    /// that there is none.
    @MainActor
    func testTheSettingsSayTheRecorderAndFollowTheFields() async throws {
        let app = await demo()
        let settings = await app.settings()
        await settings.appeared()
        let shown = await until(settings.read) { !$0.facts.isEmpty && $0.canChoose && $0.typedHost == DemoRecorder.host }
        XCTAssertTrue(shown.demo)
        XCTAssertEqual(shown.facts.first?.label, RecorderSettingsState.productLabel)
        XCTAssertFalse(shown.standing.isEmpty)
        XCTAssertEqual(shown.problem, "", "the demo's recorder was said to have a problem")
        XCTAssertFalse(shown.offersConnect)
        XCTAssertFalse(shown.offersReconnect)
        XCTAssertEqual(shown.version, "0.1 (1)")
        XCTAssertTrue(shown.guide.contains { $0.label == Codes.broadcastingLabel["td"] && $0.value.hasSuffix(" 番組") })
        XCTAssertGreaterThan(shown.hostSet, 0, "the address the field started at was not said to be the model's")

        // Typed, the address is offered the connect and said back, and is not taken for the model's own setting.
        await settings.typeHost("192.0.2.10:64220", seen: shown.hostSet)
        let typed = await until(settings.read) { $0.offersConnect }
        XCTAssertEqual(typed.typedHost, "192.0.2.10:64220")
        XCTAssertEqual(typed.hostSet, shown.hostSet, "what was typed was taken for the model's")
        XCTAssertTrue(typed.addressNote.contains("「:64220」"))
        XCTAssertFalse(typed.addressWarning)
        XCTAssertFalse(typed.connectHeld)
        // A keystroke typed over a value the model has replaced since is dropped.
        await settings.typeHost("192.0.2.1", seen: shown.hostSet - 1)
        let stale = await settings.read()
        XCTAssertEqual(stale.typedHost, "192.0.2.10:64220", "a keystroke over the model's older value was kept")

        // このアドレスに接続 held back, for an address no URL can be built on, does nothing: pressed all the same, it
        // would have ended the demo for that address.
        await settings.typeHost("192.0.2.10/guide", seen: shown.hostSet)
        let unusable = await until(settings.read) { $0.addressWarning }
        XCTAssertTrue(unusable.connectHeld)
        await settings.connect()
        let held = await settings.read()
        XCTAssertTrue(held.demo, "a press held back went through")
        XCTAssertEqual(held.hostSet, unusable.hostSet)
        await settings.typeHost("192.0.2.10:64220", seen: shown.hostSet)

        XCTAssertEqual(shown.quality, "LSR", "the mode before any was chosen")
        await settings.chooseQuality("DR")
        _ = await until(settings.read) { $0.quality == "DR" }
        let written = WrittenDefaults.android(files: folder.path)
        XCTAssertEqual(written.string(forKey: DefaultsKey.defaultQuality), "DR", "the mode was not kept")
        await settings.chooseQuality("not a mode")
        let kept = await settings.read()
        XCTAssertEqual(kept.quality, "DR")
        XCTAssertEqual(written.string(forKey: DefaultsKey.defaultQuality), "DR", "a mode not offered was kept")
        let again = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path,
                                      version: "0.1 (1)")
        let next = await again.settings().read()
        XCTAssertEqual(next.quality, "DR", "the mode kept was not where the next start began")

        let disclaimer = settings.disclaimer()
        XCTAssertEqual(disclaimer.title, Disclaimer.title)
        XCTAssertEqual(disclaimer.sections.map(\.label), Disclaimer.sections.map(\.heading))

        // Nothing was set up before the demo, so ending it leaves no address, which the field follows.
        await settings.leaveDemo()
        let after = await until(settings.read) { !$0.demo && $0.typedHost.isEmpty }
        XCTAssertGreaterThan(after.hostSet, typed.hostSet, "the model's moving the address was not said")
        XCTAssertTrue(after.facts.isEmpty)
        XCTAssertEqual(after.standing, "")
        XCTAssertEqual([after.recorderSummary.lead, after.recorderSummary.standing], ["", RecorderSettingsState.notSetUp])
        XCTAssertFalse(after.recorderSummary.troubled)
    }

    /// The demo's television, found by the search, registered from its sheet by the number the sheet says -- a wrong
    /// one turned down, the field emptied, and a keystroke typed over the number before it dropped -- and then in the
    /// settings: what its row says, beside the recorder's, before it is added and after; what its page says of it;
    /// and テレビを外す, which asks with what waits for it and takes it away.
    @MainActor
    func testTheDemosTelevisionIsRegisteredFromItsSheetAndTakenAwayFromTheSettings() async throws {
        let app = await demo()
        let devices = await app.devices()
        let settings = await app.settings()
        let before = await until(settings.read) { $0.canChoose && $0.recorderSummary.standing == "接続済み" }
        XCTAssertFalse(before.television.added)
        XCTAssertTrue(before.television.facts.isEmpty)
        XCTAssertEqual(before.television.standing, "")
        XCTAssertEqual(before.television.host, "")
        // Each row as the model has it: the demo's recorder by its model and how its link stands, and no television.
        XCTAssertEqual([before.recorderSummary.lead, before.recorderSummary.standing], ["Sony-BDZ · ", "接続済み"])
        XCTAssertFalse(before.recorderSummary.troubled)
        XCTAssertEqual([before.television.summary.lead, before.television.summary.standing],
                       ["", TVSettingsState.noTelevision])
        XCTAssertFalse(before.television.summary.troubled)
        let noneRead = await settings.tvCapabilities()
        XCTAssertEqual([noneRead.about.count, noneRead.summary.count], [0, 0])
        XCTAssertEqual(noneRead.text, "", "a television none was added was read")

        await devices.search()
        let found = await until(devices.read, within: 20) { !$0.televisions.isEmpty && !$0.searching }
        let television = try XCTUnwrap(found.televisions.first)
        XCTAssertEqual(television.host, DemoTV.host)
        XCTAssertEqual(television.name, DemoTV.model)
        XCTAssertTrue(television.registers)
        XCTAssertFalse(television.inUse)
        XCTAssertFalse(found.choosing)
        XCTAssertEqual(found.televisionsFooter, SettingsWords.foundTelevisionsFooter(registers: true))

        let sheet = await app.registerTV(host: television.host, connectAtOnce: true, again: false)
        await sheet.appeared()
        let asking = await until(sheet.read) { $0.askingForPIN && !$0.working }
        XCTAssertEqual(asking.title, "テレビを追加")
        XCTAssertEqual(asking.typedHost, DemoTV.host)
        XCTAssertTrue(asking.addressHeld)
        XCTAssertEqual(asking.pressLabel, TVRegisterState.registerLabel)
        XCTAssertTrue(asking.pressHeld, "an empty number could be pressed")
        XCTAssertTrue(asking.pinNote.contains(DemoTV.pin), "the demo's number was not said")
        await sheet.typeHost("192.0.2.99")
        let held = await sheet.read()
        XCTAssertEqual(held.typedHost, DemoTV.host, "the address changed with the PIN asked for")

        await sheet.typePIN("0000", seen: asking.pinSet)
        _ = await until(sheet.read) { !$0.pressHeld }
        await sheet.press()
        let turnedDown = await until(sheet.read) { !$0.message.isEmpty && !$0.working }
        XCTAssertEqual(turnedDown.pin, "")
        XCTAssertGreaterThan(turnedDown.pinSet, asking.pinSet, "the model's emptying the field was not said")
        await sheet.typePIN("9", seen: asking.pinSet)
        let stale = await sheet.read()
        XCTAssertEqual(stale.pin, "", "a keystroke over the number turned down was kept")
        XCTAssertEqual(stale.pinSet, turnedDown.pinSet)

        await sheet.typePIN(DemoTV.pin, seen: turnedDown.pinSet)
        _ = await until(sheet.read) { $0.pin == DemoTV.pin }
        await sheet.press()
        _ = await until(sheet.read) { $0.done }
        await sheet.closed()

        let added = await until(settings.read) {
            $0.television.standing == "接続済み" && $0.television.summary.lead == DemoTV.model + " · "
        }
        XCTAssertTrue(added.television.added)
        XCTAssertTrue(added.television.facts.contains {
            $0.label == TVSettingsState.productLabel && $0.value == DemoTV.model
        })
        XCTAssertEqual(added.television.host, DemoTV.host)
        XCTAssertEqual(added.television.summary.standing, "接続済み")
        XCTAssertFalse(added.television.summary.troubled)
        XCTAssertFalse(added.recorderSummary.troubled)
        XCTAssertFalse(added.television.offersRegistering)
        XCTAssertFalse(added.television.offersReconnect)
        XCTAssertFalse(added.television.offersTheHelper, "the demo's television was offered a helper")
        XCTAssertEqual(added.televisions.first?.inUse, true)
        XCTAssertEqual(added.televisions.first?.registers, false, "a found television could be tapped with one added")
        XCTAssertEqual(added.televisionsFooter, SettingsWords.foundTelevisionsFooter(registers: false))
        let listed = await until(devices.read) { $0.televisions.first?.inUse == true }
        XCTAssertEqual(listed.televisionsFooter, SettingsWords.foundTelevisionsFooter(registers: false))
        // What the part says of the television, in its labels and by the model's rules: the disk as the recorder's
        // disks are said, and the helper's value though the demo's television has none to offer.
        let said = await until(settings.read) {
            $0.television.facts.contains { $0.label == TVSettingsState.storageLabel }
        }
        let part = TVSettingsState(model: app.model)
        XCTAssertEqual(said.television.facts.map(\.label), [TVSettingsState.productLabel, TVSettingsState.storageLabel])
        XCTAssertEqual(said.television.facts.map(\.value), [part.productName, part.storageLine].compactMap { $0 })
        XCTAssertEqual(said.television.standing, part.standing)
        XCTAssertEqual(said.television.helperShown, part.helperShown)
        XCTAssertEqual(said.television.noTelevisionFooter, TVSettingsState.noTelevisionFooter(inDemo: true))

        // 対応状況を調べる: what the television is and what it can do, as rows in the device's words, and the whole as
        // text to copy, as the model reads them of it -- here with the registration, so its reads were tried.
        let capabilities = await settings.tvCapabilities()
        let read = await app.model.tvCapabilities(at: DemoTV.host)
        XCTAssertEqual(capabilities.about.map(\.label), ["機種", "電源"])
        XCTAssertEqual(capabilities.about.map(\.value), read.about.map(\.value))
        XCTAssertEqual(capabilities.summary.map(\.label), read.summary.map(\.label))
        XCTAssertEqual(capabilities.summary.map(\.value), read.summary.map(\.value))
        XCTAssertEqual(capabilities.summary.map(\.note), read.summary.map { $0.note ?? "" })
        XCTAssertEqual(capabilities.summary.first.map { [$0.value, $0.note] }, ["読めます", "getScheduleList 1.1"])
        XCTAssertTrue(capabilities.text.hasPrefix("RecBridge 0.1 (1)\n機種: \(DemoTV.model)"), capabilities.text)
        XCTAssertTrue(capabilities.text.contains(read.summary.map(\.said).joined(separator: "\n")), capabilities.text)
        XCTAssertTrue(capabilities.text.contains("\n読み取りの試し（"), capabilities.text)

        // Something said in red on its page -- here why 外す left it in place -- draws its row's standing as a problem.
        app.model.whyTheTelevisionStays = "外せませんでした"
        let troubled = await until(settings.read) { $0.television.summary.troubled }
        XCTAssertEqual(troubled.television.footer, part.footer)
        XCTAssertEqual(troubled.television.summary.standing, "接続済み")
        XCTAssertFalse(troubled.recorderSummary.troubled, "the television's problem was drawn on the recorder's row")
        app.model.whyTheTelevisionStays = nil
        _ = await until(settings.read) { !$0.television.summary.troubled && $0.television.footer.isEmpty }

        await settings.removeTV()
        let asked = await until(settings.read) { $0.television.asksToRemove }
        XCTAssertTrue(asked.television.removalMessage.hasPrefix("この端末から、テレビのアドレスと登録を消します。"))
        await settings.removalClosed()
        let kept = await until(settings.read) { !$0.television.asksToRemove }
        XCTAssertTrue(kept.television.added, "closing the question took the television away")
        await settings.confirmRemovingTV()
        let still = await settings.read()
        XCTAssertTrue(still.television.added, "外す went through with no question up")
        await settings.removeTV()
        _ = await until(settings.read) { $0.television.asksToRemove }
        await settings.confirmRemovingTV()
        let removed = await until(settings.read) { !$0.television.added }
        XCTAssertFalse(removed.television.asksToRemove)
        XCTAssertTrue(removed.demo)
        XCTAssertEqual([removed.television.summary.lead, removed.television.summary.standing],
                       ["", TVSettingsState.noTelevision])
        XCTAssertEqual(removed.television.host, "")
    }

    /// The television's page as it opens has the state read the disk and the helper's version again
    /// (`TVSettingsState.opened`), and the part carries the version, empty until the helper has said it and once the
    /// registration is forgotten. The demo has no helper, so one that answers through a stub is put in its place.
    @MainActor
    func testTheTelevisionsPageOpeningBringsTheHelpersVersion() async throws {
        let app = await demoWithItsTelevision()
        let settings = await app.settings()
        let helper = StubTransport { _, _ in try HelperSamples.answer("ping", adding: ["version": "0.1.3"]) }
        app.model.tvHelper = TVHelperGuide(client: TVHelperClient(host: DemoTV.host, transport: helper,
                                                                  tokens: MemoryTVHelperToken("token")))
        let before = await until(settings.read) {
            $0.television.helperRegistered && $0.television.facts.contains { $0.label == TVSettingsState.storageLabel }
        }
        XCTAssertEqual(before.television.helperVersion, "", "a version was said before the helper had said it")
        let disk = before.television.facts.first { $0.label == TVSettingsState.storageLabel }
        let away = Format.storage(mounted: false, freeBytes: nil, totalBytes: nil, onA: .television)
        XCTAssertNotNil(disk, "set up wrong: the disk was never read")
        XCTAssertNotEqual(disk?.value, away, "set up wrong: the disk was away already")
        await app.model.theDemo?.television.unmount()

        await settings.openedTV()

        let opened = await until(settings.read) { !$0.television.helperVersion.isEmpty }
        XCTAssertEqual(opened.television.helperVersion, "0.1.3")
        XCTAssertEqual(opened.television.facts.first { $0.label == TVSettingsState.storageLabel }?.value, away,
                       "the disk was not read again")
        let asked = await helper.requests.map(\.url.path)
        XCTAssertEqual(asked, ["/ping"])

        await settings.forgetHelper()
        let forgotten = await until(settings.read) { !$0.television.helperRegistered }
        XCTAssertEqual(forgotten.television.helperVersion, "")
    }

    /// The television's registration and the helper's token are kept in files of the folder that never leaves the
    /// device, sealed: read back as written, never on file as they were written, gone once removed, and a file that
    /// does not open -- one written unsealed among them -- or that does not read as one is none. With no sealer, or a
    /// seal that fails, nothing is written.
    func testTheRegistrationIsKeptSealedInTheFolderThatStaysOnTheDevice() throws {
        let kept = folder.appendingPathComponent("kept")
        let registration = TVCredentials(clientID: "BDBridge:kept", cookie: "cookie-kept", cookieReceived: Date(),
                                         cookieMaxAge: 1_209_600)

        let unsealed = KeptSeal()
        KeptTVCredentials(folder: kept, seal: unsealed).save(registration)
        KeptTVHelperToken(folder: kept, seal: unsealed).save("token-kept")
        XCTAssertFalse(FileManager.default.fileExists(atPath: KeptTVCredentials(folder: kept).file.path),
                       "a registration was written with no sealer")
        XCTAssertFalse(FileManager.default.fileExists(atPath: KeptTVHelperToken(folder: kept).file.path),
                       "a token was written with no sealer")

        let seal = KeptSeal()
        seal.set(MarkedSealer())
        let credentials = KeptTVCredentials(folder: kept, seal: seal)
        XCTAssertNil(credentials.load())
        credentials.save(registration)
        XCTAssertEqual(KeptTVCredentials(folder: kept, seal: seal).load(), registration, "not read back as written")
        let onFile = try String(contentsOf: credentials.file, encoding: .utf8)
        XCTAssertFalse(onFile.contains("cookie-kept"), "the registration is on file as it was written")
        credentials.remove()
        XCTAssertNil(credentials.load())
        try JSONEncoder().encode(registration).write(to: credentials.file)
        XCTAssertNil(credentials.load(), "a registration written unsealed read as one")
        try Data(MarkedSealer().seal("not a registration")!.utf8).write(to: credentials.file)
        XCTAssertNil(credentials.load(), "a file that is no registration read as one")

        let token = KeptTVHelperToken(folder: kept, seal: seal)
        XCTAssertNil(token.load())
        token.save("token-kept")
        XCTAssertEqual(KeptTVHelperToken(folder: kept, seal: seal).load(), "token-kept")
        XCTAssertFalse(try String(contentsOf: token.file, encoding: .utf8).contains("token-kept"),
                       "the token is on file as it was written")
        token.remove()
        XCTAssertNil(token.load())
        try Data("token-kept".utf8).write(to: token.file)
        XCTAssertNil(token.load(), "a token written unsealed read as one")

        seal.set(FailingSealer())
        token.save("another")
        XCTAssertEqual(try String(contentsOf: token.file, encoding: .utf8), "token-kept",
                       "a seal that failed wrote over the token's file")
        let before = try Data(contentsOf: credentials.file)
        credentials.save(registration)
        XCTAssertEqual(try Data(contentsOf: credentials.file), before, "a seal that failed wrote over the registration")
    }

    /// A file read again as it was opens without asking the sealer again; one written over is opened anew, and so is
    /// everything once another sealer is handed over.
    func testAFileReadAgainAsItWasAsksTheSealerNothing() throws {
        let kept = folder.appendingPathComponent("kept")
        let counting = CountingSealer()
        let seal = KeptSeal()
        seal.set(counting)
        let token = KeptTVHelperToken(folder: kept, seal: seal)
        token.save("first")
        XCTAssertEqual(token.load(), "first")
        XCTAssertEqual(token.load(), "first")
        XCTAssertEqual(counting.opens, 0, "what was just sealed was opened again")

        try Data(MarkedSealer().seal("second")!.utf8).write(to: token.file)
        XCTAssertEqual(token.load(), "second", "a file written over read as it was before")
        XCTAssertEqual(token.load(), "second")
        XCTAssertEqual(counting.opens, 1)

        seal.set(counting)
        XCTAssertEqual(token.load(), "second")
        XCTAssertEqual(counting.opens, 2, "what was opened stayed through another sealer")
    }

    /// A station hidden, moved and put back, as the guide then shows them; kept in the cache, so that the list read
    /// again has them as they were left.
    @MainActor
    func testTheStationsAreHiddenMovedAndPutBack() async throws {
        let app = await demo()
        let guide = app.guide()
        _ = await until(guide.read) { $0.shows == .programmes }
        let channels = await app.channels()
        defer { Task { await channels.closed() } }
        let listed = await until(channels.read) { $0.loaded && $0.stations.count >= 3 }
        XCTAssertEqual(listed.broadcasting, "td")
        XCTAssertFalse(listed.customised)
        XCTAssertEqual(listed.footer, ChannelsState.footer)
        // The reset's words come with the screen, naming the device that gives the guide: the demo's recorder.
        XCTAssertEqual([listed.resetLabel, listed.resetQuestion, listed.confirmResetLabel],
                       ["レコーダーの順に戻して、すべて表示", "地上デジタルの局をすべて表示して、レコーダーの順に戻しますか？",
                        "レコーダーの順に戻す"])
        XCTAssertTrue(listed.types.contains { $0.code == "bs" })
        XCTAssertNil(listed.asked)
        let first = listed.stations[0], third = listed.stations[2]

        await channels.show(first.id, false)
        let hidden = await until(channels.read) { !$0.stations[0].shown }
        XCTAssertTrue(hidden.customised)
        _ = await until(guide.read) { shown in !shown.stations.contains { $0.name == first.name } }

        let movedDown = await channels.move(first.id, from: 0, to: 2)
        XCTAssertTrue(movedDown)
        let moved = await until(channels.read) { $0.stations[2].id == first.id }
        XCTAssertEqual(moved.stations[1].id, third.id)
        // A move for a list that has changed since -- the station is no longer where the drag began -- is refused.
        let stale = await channels.move(first.id, from: 0, to: 1)
        XCTAssertFalse(stale)
        // In the cache once the window's saves are done, each after the one before it: the list read again is
        // read from there.
        _ = await until({ (try? await app.model.channelsToArrange(broadcasting: "td"))?.map(\.id) ?? [] }, within: 20) {
            $0 == moved.stations.map(\.id)
        }
        let again = await app.channels()
        defer { Task { await again.closed() } }
        let reread = await until(again.read) { $0.loaded && !$0.stations.isEmpty }
        XCTAssertEqual(reread.stations.map(\.id), moved.stations.map(\.id), "the order was not kept")
        let movedUp = await channels.move(first.id, from: 2, to: 0)
        XCTAssertTrue(movedUp)
        let up = await until(channels.read) { $0.stations[0].id == first.id }
        XCTAssertEqual(up.stations.map(\.id), listed.stations.map(\.id), "moved back up, the order is the first")

        await channels.reset()
        let back = await until(channels.read) { !$0.customised }
        XCTAssertEqual(back.stations.map(\.id), listed.stations.map(\.id))
        XCTAssertTrue(back.stations.allSatisfy(\.shown))

        await channels.choose("bs")
        let bs = await until(channels.read) { $0.broadcasting == "bs" && $0.stations.first?.id.hasPrefix("bs") == true }
        XCTAssertFalse(bs.stations.isEmpty)
        await channels.choose("none of them")
        let still = await channels.read()
        XCTAssertEqual(still.broadcasting, "bs")
    }

    /// The settings' fields follow the address and the MAC the model sets itself, rather than what was typed: the
    /// demo's as it is entered, and none as it is left, each count moving once for each. A window made in the demo
    /// starts at them once its screen has appeared, as Kotlin tells it.
    @MainActor
    func testTheSettingsFieldsFollowTheAddressAndTheMACTheModelSets() async throws {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path,
                                    version: "0.1 (1)")
        await app.start()
        let settings = await app.settings()
        await settings.appeared()
        let none = await settings.read()
        XCTAssertEqual([none.typedHost, none.typedMac], ["", ""])
        XCTAssertEqual([none.hostSet, none.macSet], [0, 0])

        await settings.enterDemo()
        let entered = await until(settings.read, within: 20) { shown in
            shown.typedHost == "192.0.2.63" && shown.typedMac == "f8:4e:17:00:00:00"
        }
        XCTAssertEqual([entered.hostSet, entered.macSet], [1, 1])

        let another = await app.settings()
        await another.appeared()
        let started = await another.read()
        XCTAssertEqual([started.typedHost, started.typedMac], ["192.0.2.63", "f8:4e:17:00:00:00"])
        XCTAssertEqual([started.hostSet, started.macSet], [1, 1])

        _ = await until(settings.read, within: 20) { $0.canChoose }
        await settings.leaveDemo()
        let left = await until(settings.read, within: 20) { shown in
            !shown.demo && shown.typedHost.isEmpty && shown.typedMac.isEmpty
        }
        XCTAssertEqual([left.hostSet, left.macSet], [2, 2])
        let anotherLeft = await until(another.read) { $0.typedHost.isEmpty && $0.typedMac.isEmpty }
        XCTAssertEqual([anotherLeft.hostSet, anotherLeft.macSet], [2, 2])
    }
}

/// A sealer for the tests: marks the text and turns it round, so that nothing is on file as it was given and only what
/// it sealed opens. Not a cipher: the Keystore's is Kotlin's (Kept.kt), tried on a device.
private struct MarkedSealer: KeptSealer {
    func seal(_ text: String) -> String? { "sealed:" + String(text.reversed()) }
    func open(_ sealed: String) -> String? {
        sealed.hasPrefix("sealed:") ? String(sealed.dropFirst("sealed:".count).reversed()) : nil
    }
}

/// The marking sealer, counting what it is asked to open.
private final class CountingSealer: KeptSealer, @unchecked Sendable {
    private(set) var opens = 0
    func seal(_ text: String) -> String? { MarkedSealer().seal(text) }
    func open(_ sealed: String) -> String? {
        opens += 1
        return MarkedSealer().open(sealed)
    }
}

/// A sealer whose every seal fails, as a Keystore that cannot be reached would.
private struct FailingSealer: KeptSealer {
    func seal(_ text: String) -> String? { nil }
    func open(_ sealed: String) -> String? { nil }
}
