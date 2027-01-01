import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The television's screens in the words they have always said, byte for byte -- its part of the settings
/// (`TVSettingsState`), the sheet that adds it or registers with it again (`TVRegisterState`), the helper's sheet
/// (`HelperRegisterState`) and the screen that says what it speaks (`TVCapabilitiesWords`) -- and the small rules of
/// what the part says: what the television says of itself, the helper's value, and what is said with no television,
/// in the demo and out of it.
@MainActor
final class TVWordsTests: XCTestCase {
    func testTheTelevisionsPartSaysWhatTheScreenSaid() {
        XCTAssertEqual(TVSettingsState.heading, "テレビ")
        XCTAssertEqual(TVSettingsState.productLabel, "機種")
        XCTAssertEqual(TVSettingsState.hostLabel, "IP アドレス")
        XCTAssertEqual(TVSettingsState.standingLabel, "状態")
        XCTAssertEqual(TVSettingsState.capabilitiesLabel, "対応状況を調べる")
        XCTAssertEqual(TVSettingsState.storageLabel, "USB ハードディスク")
        XCTAssertEqual(TVSettingsState.registerLabel, "登録する")
        XCTAssertEqual(TVSettingsState.reconnectLabel, "再接続")
        XCTAssertEqual(TVSettingsState.helperLabel, "番組表（ヘルパー）")
        XCTAssertEqual(TVSettingsState.forgetHelperLabel, "ヘルパーの登録を解除")
        XCTAssertEqual(TVSettingsState.registerHelperLabel, "ヘルパーに登録")
        XCTAssertEqual(TVSettingsState.removeLabel, "テレビを外す")
        XCTAssertEqual(TVSettingsState.removalQuestion, "テレビを外しますか？")
        XCTAssertEqual(TVSettingsState.confirmRemovingLabel, "外す")
        XCTAssertEqual(TVSettingsState.addLabel, "アドレスを入力して追加")
    }

    /// The labels of the helper's rows in its own section, under its heading, and what the television's row on the
    /// settings screen says with no television.
    func testTheHelpersRowAndTheRowWithNoTelevisionSayWhatTheyDo() {
        XCTAssertEqual(TVSettingsState.helperRegistrationLabel, "登録")
        XCTAssertEqual(TVSettingsState.helperVersionLabel, "バージョン")
        XCTAssertEqual(TVSettingsState.noTelevision, "未設定")
    }

    /// What is said under the part with no television: in the demo, that the invented one can be added and goes with
    /// the demo; out of it, the two ways to add one and the number its screen shows.
    func testWhatIsSaidWithNoTelevisionFollowsTheDemo() {
        XCTAssertEqual(TVSettingsState.noTelevisionFooter(inDemo: true),
                       "サンプルデータでは、架空のテレビを追加して試せます。"
                       + "サンプルを終了すると、架空のテレビも消えます。")
        XCTAssertEqual(TVSettingsState.noTelevisionFooter(inDemo: false),
                       "テレビは、「レコーダーとテレビを探す」で探せます。見つからないときは、テレビの IP アドレスを"
                       + "入力して追加できます。登録のときに、テレビの画面に表示される 4 桁の番号を入力します。")
    }

    /// What the television says of itself, as the part says it: nothing with no television, and once one is
    /// connected, its model as it gave it and its USB disk in the words the recorder's disks share, both sizes said.
    func testTheTelevisionsModelAndDiskAreSaidAsItGaveThem() async throws {
        let empty = try aBench()
        let none = TVSettingsState(model: empty.modelWithNoRecorder())
        XCTAssertNil(none.productName)
        XCTAssertNil(none.storageLine)

        let bench = try aBench()
        let television = DemoTV(power: "active")
        let credentials = await registered(with: television)
        let model = bench.modelWithNoRecorder(television: television, credentials: credentials)
        await model.start()
        try await untilTheTelevisionIsConnected(model)
        try await until("the television's disk was never read") { model.tvDriver?.facts.storage != nil }
        let settings = TVSettingsState(model: model)
        // The labels the screens put beside the two, in the order they put them.
        XCTAssertEqual([TVSettingsState.productLabel, TVSettingsState.storageLabel], ["機種", "USB ハードディスク"])
        XCTAssertEqual(settings.productName, DemoTV.model)
        let storage = try XCTUnwrap(model.tvDriver?.facts.storage)
        XCTAssertEqual(settings.storageLine, Format.storage(mounted: storage.mounted, freeBytes: storage.freeBytes,
                                                           totalBytes: storage.totalBytes, onA: .television))
        XCTAssertTrue(settings.storageLine?.hasPrefix("残り ") == true, "the disk's sizes were not said")
    }

    /// What the television says of itself as its page lists it: nothing with no television, and once one is
    /// connected, its model and then its disk.
    func testTheTelevisionsFactsAreItsModelThenItsDisk() async throws {
        let empty = try aBench()
        XCTAssertEqual(TVSettingsState(model: empty.modelWithNoRecorder()).facts, [])

        let bench = try aBench()
        let television = DemoTV(power: "active")
        let credentials = await registered(with: television)
        let model = bench.modelWithNoRecorder(television: television, credentials: credentials)
        await model.start()
        try await untilTheTelevisionIsConnected(model)
        try await until("the television's disk was never read") { model.tvDriver?.facts.storage != nil }
        let settings = TVSettingsState(model: model)
        XCTAssertEqual(settings.facts.map(\.label), ["機種", "USB ハードディスク"])
        XCTAssertEqual(settings.facts.map(\.value), [DemoTV.model, settings.storageLine].compactMap { $0 })
    }

    /// 番組表（ヘルパー） says whether the app holds a registration with the helper.
    func testTheHelpersValueSaysWhetherTheAppIsRegistered() throws {
        let bench = try aBench()
        let model = bench.modelWithNoRecorder()
        let settings = TVSettingsState(model: model)
        XCTAssertEqual(settings.helperShown, "未登録")
        model.tvHelper = helper(token: "token")
        XCTAssertEqual(settings.helperShown, "登録済み")
        model.tvHelper = helper(token: nil)
        XCTAssertEqual(settings.helperShown, "未登録")
    }

    /// The sheet that adds a television, or registers with it again: its address field's label, which is the part's,
    /// what the field shows while empty and what is said under it, what the PIN field shows while empty, and the button
    /// that closes it, as the other sheets say it.
    func testTheRegisterSheetSaysWhatItSaid() {
        XCTAssertEqual(TVRegisterState.hostLabel, "IP アドレス")
        XCTAssertEqual(TVRegisterState.hostPlaceholder, "192.168.1.20")
        XCTAssertEqual(TVRegisterState.hostNote, "テレビと同じ Wi-Fi につないだこの端末から登録します。")
        XCTAssertEqual(TVRegisterState.pinPlaceholder, "4 桁の番号")
        XCTAssertEqual(SheetWords.cancelLabel, "キャンセル")
    }

    /// The helper's sheet: its title, which is the name of the button that opens it, the code field, the two sentences
    /// under it with the link and where it goes, and the button.
    func testTheHelpersSheetSaysWhatItSaid() {
        XCTAssertEqual(HelperRegisterState.sheetTitle, "ヘルパーに登録")
        XCTAssertEqual(HelperRegisterState.sheetTitle, TVSettingsState.registerHelperLabel)
        XCTAssertEqual(HelperRegisterState.codePlaceholder, "6 桁の番号")
        XCTAssertEqual(HelperRegisterState.codeNote,
                       "テレビで「RecBridge ヘルパー」を開き、「登録の番号を出す」で表示された 6 桁の番号を入力してください。"
                       + "番号は 5 分で消えます。")
        XCTAssertEqual(HelperRegisterState.instructionsNote, "ヘルパーをテレビに入れる手順は、GitHub の説明書にあります。")
        XCTAssertEqual(HelperRegisterState.instructionsLink, "github.com/hiroaki0923/bdzbridge/helper")
        XCTAssertEqual(HelperRegisterState.instructionsURL,
                       "https://github.com/hiroaki0923/bdzbridge/blob/main/helper/README.md")
        XCTAssertEqual(HelperRegisterState.pressLabel, "登録する")
        // The press that registers is one word at the end of either sheet.
        XCTAssertEqual(TVRegisterState.registerLabel, "登録する")
        XCTAssertEqual(HelperRegisterState.pressLabel, TVRegisterState.registerLabel)
    }

    /// The screen that says what the television speaks: its title, its button, what is said under it, and the button
    /// that copies what it said.
    func testTheCapabilitiesScreenSaysWhatItSaid() {
        XCTAssertEqual(TVCapabilitiesWords.title, "テレビの対応状況")
        XCTAssertEqual(TVCapabilitiesWords.checkLabel, "調べる")
        XCTAssertEqual(TVCapabilitiesWords.footer,
                       "テレビが対応している機能と、予約や録画の一覧を読めるかを調べます。読むだけで、"
                       + "テレビの予約や設定は変わりません。結果に番組名や局名は含まれません。"
                       + "うまく動かないときは、結果をコピーして、お問い合わせの際にお送りください。"
                       + "コピーした結果には、画面に表示されない詳しい内容も含まれます。"
                       + "テレビに予約と録画が 1 件ずつあると、より詳しく分かります。")
        XCTAssertEqual(TVCapabilitiesWords.copyLabel, "コピー")
    }

    /// A helper at an address reserved for documentation, which nothing here asks: registered with when it holds a
    /// token.
    private func helper(token: String?) -> TVHelperGuide {
        TVHelperGuide(client: TVHelperClient(host: Bench.tvHost, transport: SilentRecorder(),
                                             tokens: MemoryTVHelperToken(token)))
    }
}
