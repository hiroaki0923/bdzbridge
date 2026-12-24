import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The guide's section of the settings as the screens lay it out (`GuideSettingsState`): its rows in their order,
/// where the guide comes from, with the two sources and the note under them only where there is a choice, and what
/// the helper's last fetch said. The labels of the two times and the note are compared with their constants, whose
/// words `SettingsWordsTests` types.
@MainActor
final class GuideSettingsStateTests: XCTestCase {
    /// The demo's rows: each type it offers with what the cache holds of it, then when the guide was fetched, and
    /// once the overnight run has written a time, when it last fetched the guide after that.
    func testTheRowsAreTheTypesThenWhenTheGuideWasFetched() async throws {
        let bench = try aBench()
        let model = bench.modelWithNoRecorder()
        await model.start()
        await model.enterDemo()
        let guide = GuideSettingsState(model: model)
        XCTAssertEqual(guide.facts.map(\.label), ["地上デジタル", "BS", "CS", SettingsWords.lastRefreshLabel])
        XCTAssertEqual(guide.facts.first?.value, SettingsWords.countsLine(model.counts["td"]))
        await expectSaidByTheClock({ model.lastGuideRefresh ?? "nothing" }) { guide.facts.last?.value }

        bench.defaults.set(RecorderTime.format(Date(timeIntervalSince1970: 1_700_000_000)),
                           forKey: DefaultsKey.lastBackgroundRefresh)
        XCTAssertEqual(guide.facts.map(\.label), ["地上デジタル", "BS", "CS", SettingsWords.lastRefreshLabel,
                                                    SettingsWords.lastOvernightRefreshLabel])
        XCTAssertEqual(guide.facts.last?.value, "11/15(水) 07:13")
    }

    /// No choice and nothing said of the source beside a recorder with no helper; the two sources, the one chosen
    /// and the note under them where a helper stands beside a recorder that gives a guide; テレビ alone, with no
    /// choice and no note, where a helper stands beside no recorder.
    func testTheSourcesAndTheNoteAreThereOnlyWhereThereIsAChoice() async throws {
        let recorderAlone = GuideSettingsState(model: try aBench().model(recorders: [:]))
        XCTAssertEqual(recorderAlone.sources, [])
        XCTAssertNil(recorderAlone.sourceAlone)
        XCTAssertNil(recorderAlone.footer)

        let both = try aBench().model(recorders: [:])
        both.tvHelper = registeredHelper()
        let choosing = GuideSettingsState(model: both)
        XCTAssertEqual(choosing.sources, [.recorder, .tv])
        XCTAssertEqual(choosing.sources.map(SettingsWords.guideSourceName), ["レコーダー", "テレビ"])
        XCTAssertEqual(choosing.chosenSource, .recorder)
        XCTAssertNil(choosing.sourceAlone)
        XCTAssertEqual(choosing.footer,
                       SettingsWords.guideSourceFooter)
        both.defaults.set(GuideSourceChoice.tv.rawValue, forKey: DefaultsKey.guideSource)
        XCTAssertEqual(choosing.chosenSource, .tv)
        XCTAssertNil(choosing.sourceAlone, "the television chosen was said alone where there is a choice")

        let helperAlone = try aBench().modelWithNoRecorder()
        helperAlone.tvHelper = registeredHelper()
        let alone = GuideSettingsState(model: helperAlone)
        XCTAssertEqual(alone.sources, [])
        XCTAssertEqual(alone.sourceAlone, "テレビ")
        XCTAssertNil(alone.footer)
    }

    /// What the helper's last fetch said is a line of its own, as a body says it, and nothing once it is taken down.
    func testWhatTheHelperSaidIsALineOfItsOwn() throws {
        let model = try aBench().modelWithNoRecorder()
        let guide = GuideSettingsState(model: model)
        XCTAssertNil(guide.problem)
        model.helperProblem = TVHelperError.transport("").explanation
        XCTAssertEqual(guide.problem, "テレビのヘルパーが応答しません。")
        model.helperProblem = nil
        XCTAssertNil(guide.problem)
    }

    /// A helper the app is registered with, at an address reserved for documentation, which nothing here asks.
    private func registeredHelper() -> TVHelperGuide {
        TVHelperGuide(client: TVHelperClient(host: Bench.tvHost, transport: SilentRecorder(),
                                             tokens: MemoryTVHelperToken("token")))
    }
}
