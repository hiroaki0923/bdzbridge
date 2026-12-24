import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// 番組表を更新 as the guide's tab and the settings press it (`GuideRefreshPress`), by whichever device gives the
/// guide: refused while it is held, and what a refresh that failed had to say put up as the screen's one report
/// until it is closed. The title and the body are compared with the constants whose words `SettingsWordsTests`
/// and `TVDriverTests` type.
@MainActor
final class GuideRefreshPressTests: XCTestCase {
    /// Held for want of a recorder to talk to: a press asks the recorder nothing and puts up no report.
    func testAPressWhileItIsHeldAsksNothingAndSaysNothing() async throws {
        let bench = try aBench()
        let recorder = SilentRecorder()
        let model = bench.model(recorder: recorder)
        await model.start()
        try await untilGivenUp(model)
        let press = GuideState(model: model).refresh
        XCTAssertTrue(press.held, "set up wrong: 番組表を更新 was live with the recorder silent")
        let before = await recorder.asked

        await press.press()
        let after = await recorder.asked
        XCTAssertEqual(after, before, "a press while it was held asked the recorder")
        XCTAssertNil(press.asked, "a press while it was held put up a report")
    }

    /// A refresh that failed puts up its report on the screen it was pressed on: 番組表を取得できませんでした, what it
    /// said, OK. A second press while it is up puts up no second one, and once it is closed nothing is up. The
    /// television gives the guide here, and there is no television to ask the helper through.
    func testARefreshThatFailedIsReportedOnceUntilItIsClosed() async throws {
        let model = try aBench().modelWithNoRecorder()
        model.tvHelper = TVHelperGuide(client: TVHelperClient(host: Bench.tvHost, transport: SilentRecorder(),
                                                              tokens: MemoryTVHelperToken("token")))
        XCTAssertEqual(model.guideSource, .tv, "set up wrong: the television does not give the guide")
        await model.start()
        // The fetch of what is behind that the start makes, which has no television to ask through either.
        try await until("the start's fetch never ended") {
            model.helperProblem != nil && !(model.tvHelper?.isFetching ?? false)
        }
        let guide = GuideState(model: model)
        let settings = GuideSettingsState(model: model)
        XCTAssertFalse(settings.refresh.held, "set up wrong: 番組表を更新 was held")
        XCTAssertNil(settings.refresh.asked)

        await settings.refresh.press()
        let report = try XCTUnwrap(settings.refresh.asked, "a refresh that failed put up no report")
        XCTAssertEqual(report.title, GuideWords.refreshFailedTitle)
        XCTAssertEqual(report.message, TVDriver.notConnected)
        XCTAssertNil(report.action)
        XCTAssertEqual(report.closing, "OK")
        XCTAssertEqual(report.key, "failed-\(TVDriver.notConnected)")
        XCTAssertNil(guide.refresh.asked, "the settings' report was put up on the guide's tab")

        await settings.refresh.press()
        XCTAssertEqual(settings.refresh.asked, report, "a second press while the report was up changed it")
        settings.refresh.failureClosed()
        XCTAssertNil(settings.refresh.asked, "a second report came up once the first was closed")
    }

    /// A refresh that went through, every type fetched again, puts up nothing.
    func testARefreshThatWentThroughSaysNothing() async throws {
        let (_, recorder, model) = try await connectedHome()
        let press = GuideState(model: model).refresh
        XCTAssertFalse(press.held, "set up wrong: 番組表を更新 was held")
        let heard = await recorder.heard.count

        await press.press()
        let files = await recorder.heard.dropFirst(heard).filter { Ask.guide.contains($0) }
        XCTAssertEqual(files, ["EPG_TRDEPG_FILE.dat", "EPG_BSEPG_FILE.dat", "EPG_CSEPG_FILE.dat",
                               "EPG_ADVBSDEPG_FILE.dat"], "the press did not fetch every type")
        XCTAssertNil(press.asked, "a refresh that went through put up a report")
    }

    /// The press in the settings with the recorder giving the guide: it fetches every type from the recorder and
    /// puts up nothing; met by the recorder's silence at the first file, it puts up the report on the settings,
    /// saying that the recorder did not answer, and nothing on the guide's tab.
    func testThePressInTheSettingsFetchesFromTheRecorderAndReportsItsSilence() async throws {
        let (_, recorder, model) = try await connectedHome()
        XCTAssertEqual(model.guideSource, .recorder, "set up wrong: the recorder does not give the guide")
        let guide = GuideState(model: model)
        let settings = GuideSettingsState(model: model)
        XCTAssertFalse(settings.refresh.held, "set up wrong: 番組表を更新 was held")
        let heard = await recorder.heard.count

        await settings.refresh.press()
        let files = await recorder.heard.dropFirst(heard).filter { Ask.guide.contains($0) }
        XCTAssertEqual(files, Ask.guide, "the press did not fetch every type from the recorder")
        XCTAssertNil(settings.refresh.asked, "a refresh that went through put up a report")

        await recorder.goQuiet(on: Ask.guide[0])
        await settings.refresh.press()
        let report = try XCTUnwrap(settings.refresh.asked,
                                   "a refresh the recorder did not answer put up no report")
        XCTAssertEqual(report.title, GuideWords.refreshFailedTitle)
        // The read's sentence, ended as a report's body ends it.
        XCTAssertEqual(report.message, Said.noAnswer.asABody)
        XCTAssertNil(guide.refresh.asked, "the settings' report was put up on the guide's tab")
    }
}
