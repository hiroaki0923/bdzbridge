import Foundation
import Observation
import RecBridgeModel
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import AndroidBridge

/// The words the windows hand Kotlin are the model's own: the sheets', the guide's, the lists', the recordings', the
/// conditions', the tabs', the settings' and the television's, and a found recorder's details.
final class WordsTests: WindowTestCase {
    @MainActor
    func testTheDemosGuideIsWordedAsTheIOSListWordsIt() async throws {
        let guide = await demo().guide()
        let shown = await until(guide.read) { $0.shows == .programmes }
        XCTAssertTrue(shown.demo)
        XCTAssertEqual(shown.broadcasting, "td")
        XCTAssertEqual(shown.heading, "地デジ")
        XCTAssertEqual(shown.station, -1, "every station")
        XCTAssertFalse(shown.stations.isEmpty)
        XCTAssertTrue(shown.broadcastings.contains { $0.code == "bs" && $0.label == Codes.broadcastingLabel["bs"] })
        XCTAssertEqual(shown.days.count, GuideStore.broadcastDays().count)
        XCTAssertEqual(shown.day, 0)
        XCTAssertTrue(shown.programmes.allSatisfy { $0.time.count == 5 && $0.length.hasSuffix("分") })
        XCTAssertGreaterThan(Set(shown.programmes.map(\.station)).count, 1, "every station's programmes")
        let now = Int64(Date().timeIntervalSince1970)
        XCTAssertGreaterThan(shown.programmes.filter { $0.starts <= now && now < $0.ends }.count, 0, "some on air now")

        let first = try XCTUnwrap(shown.programmes.first)
        let opening = await guide.open(first.id)
        let sheet = try XCTUnwrap(opening)
        defer { Task { await sheet.closed() } }
        let opened = await sheet.read()
        XCTAssertEqual(opened.title, first.title)
        XCTAssertEqual(opened.station, first.station)
        XCTAssertTrue(opened.starts.hasSuffix(first.time), "the sheet says the day and the time: \(opened.starts)")
        let nothing = await guide.open("none")
        XCTAssertNil(nothing)
    }

    /// The words the sheets say alike, as Kotlin keeps them, are the model's (`SheetWords`).
    @MainActor
    func testTheSheetsWordsAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.sheetWords()
        XCTAssertEqual([words.station, words.starts, words.length, words.genre, words.quality, words.repeating,
                        words.disk, words.summaryHeading, words.detailsHeading, words.recordingLine,
                        words.deleteReservationLabel],
                       [SheetWords.station, SheetWords.starts, SheetWords.length, SheetWords.genre, SheetWords.quality,
                        SheetWords.repeating, SheetWords.disk, SheetWords.summaryHeading, SheetWords.detailsHeading,
                        SheetWords.recordingLine, SheetWords.deleteReservationLabel])
        XCTAssertEqual([words.okLabel, words.cancelLabel], [SheetWords.okLabel, SheetWords.cancelLabel])
    }

    /// The guide's and the stations' screen's words that never change, as Kotlin keeps them, are the model's
    /// (`GuideWords`, `ChannelsState`).
    @MainActor
    func testTheGuidesWordsAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.guideWords()
        XCTAssertEqual([words.nowLabel, words.previousDayLabel, words.nextDayLabel, words.allStationsLabel,
                        words.showAllStationsLabel, words.onAirLabel, words.detailsPrefix, words.channelsLabel],
                       [GuideWords.nowLabel, GuideWords.previousDayLabel, GuideWords.nextDayLabel,
                        GuideWords.allStationsLabel, GuideWords.showAllStationsLabel, GuideWords.onAirLabel,
                        GuideWords.detailsPrefix, GuideWords.channelsLabel])
        XCTAssertEqual(words.channelsTitle, ChannelsState.title)
    }

    /// The lists' words that never change, as Kotlin keeps them, are the model's (`ListWords`, `ReservationsState`,
    /// `RecordingsState`).
    @MainActor
    func testTheListsWordsAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.listWords()
        XCTAssertEqual([words.deleteLabel, words.sortHeading, words.recordingMark],
                       [ListWords.deleteLabel, ListWords.sortHeading, ListWords.recordingMark])
        XCTAssertEqual([words.reservationsTitle, words.conditionsLabel, words.menuLabel, words.kindHeading,
                        words.conflictMark, words.recorderMadeMark, words.viewingMark, words.sendAgainLabel],
                       [ReservationsState.title, ReservationsState.conditionsLabel, ReservationsState.menuLabel,
                        ReservationsState.kindHeading, ReservationsState.conflictMark,
                        ReservationsState.recorderMadeMark, ReservationsState.viewingMark,
                        ReservationsState.sendAgainLabel])
        XCTAssertEqual([words.viewMenuLabel, words.destinationHeading, words.genreHeading, words.viewingHeading],
                       [RecordingsState.viewMenuLabel, RecordingsState.destinationHeading,
                        RecordingsState.genreHeading, RecordingsState.viewingHeading])
    }

    /// The words of the job bar, a programme's page and the duplicates that never change, as Kotlin keeps them, are the
    /// model's (`BulkJob`, `GroupSheetState`, `DuplicatesState`).
    @MainActor
    func testTheRecordingsWordsAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.recordingsWords()
        XCTAssertEqual([words.stopLabel, words.closeLabel, words.scanAgainLabel],
                       [BulkJob.stopLabel, BulkJob.closeLabel, DuplicatesState.scanAgainLabel])
        XCTAssertEqual([words.beginSelectingLabel, words.selectWhatCanBeDeletedLabel, words.selectNothingLabel,
                        words.protectLabel, words.unprotectLabel, words.protectAllLabel, words.unprotectAllLabel,
                        words.protectAllMenuLabel],
                       [GroupSheetState.beginSelectingLabel, GroupSheetState.selectWhatCanBeDeletedLabel,
                        GroupSheetState.selectNothingLabel, GroupSheetState.protectLabel,
                        GroupSheetState.unprotectLabel, GroupSheetState.protectAllLabel,
                        GroupSheetState.unprotectAllLabel, GroupSheetState.protectAllMenuLabel])
    }

    /// The words of the keyword conditions' page and of its form that never change, as Kotlin keeps them, are the
    /// model's, field by field in the same order as the model names them (`RecorderRulesState`,
    /// `RecorderRuleSheetState`), so that a swapped pair fails -- but for a field's placeholder and its heading,
    /// which are one word.
    @MainActor
    func testTheConditionsWordsAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.conditionsWords()
        XCTAssertEqual([words.title, words.addLabel], [RecorderRulesState.title, RecorderRulesState.addLabel])
        XCTAssertEqual([words.title, words.addLabel], ["おまかせ・まる録", "条件を追加"])
        XCTAssertEqual([words.registerLabel, words.keywordHeading, words.keywordPlaceholder, words.addKeywordLabel,
                        words.excludedHeading, words.excludedPlaceholder, words.addExclusionLabel, words.logicLabel,
                        words.narrowingHeading, words.subGenreLabel, words.scopeLabel, words.timeLabel,
                        words.removeRowLabel],
                       [RecorderRuleSheetState.registerLabel, RecorderRuleSheetState.keywordHeading,
                        RecorderRuleSheetState.keywordPlaceholder, RecorderRuleSheetState.addKeywordLabel,
                        RecorderRuleSheetState.excludedHeading, RecorderRuleSheetState.excludedPlaceholder,
                        RecorderRuleSheetState.addExclusionLabel, RecorderRuleSheetState.logicLabel,
                        RecorderRuleSheetState.narrowingHeading, RecorderRuleSheetState.subGenreLabel,
                        RecorderRuleSheetState.scopeLabel, RecorderRuleSheetState.timeLabel,
                        RecorderRuleSheetState.removeRowLabel])
        XCTAssertEqual([words.registerLabel, words.keywordHeading, words.keywordPlaceholder, words.addKeywordLabel,
                        words.excludedHeading, words.excludedPlaceholder, words.addExclusionLabel, words.logicLabel,
                        words.narrowingHeading, words.subGenreLabel, words.scopeLabel, words.timeLabel,
                        words.removeRowLabel],
                       ["レコーダーに登録", "キーワード", "キーワード", "キーワードを追加", "除外ワード", "除外ワード",
                        "除外ワードを追加", "検索方法", "絞り込み", "サブジャンル", "放送", "時間帯", "この行を削除"])
    }

    /// What the recordings' read says of its menu is the model's: the button's name by whether there is a disk to tell
    /// apart, and the first choice of each filter.
    @MainActor
    func testTheRecordingsReadSaysTheMenusInTheModelsWords() async throws {
        let app = await demo()
        let recordings = await app.recordings()
        await recordings.load()
        let shown = await until(recordings.read) { !$0.rows.isEmpty }
        XCTAssertEqual(shown.filterMenuLabel,
                       RecordingsState.filterMenuLabel(hasDestinations: !shown.destinations.isEmpty))
        XCTAssertEqual(shown.genres.first?.label, RecordingsState.allGenresLabel(count: app.model.titlesOnTheShownDisk.count))
        XCTAssertEqual(shown.states.first?.label, ListWords.allLabel)
        if let first = shown.destinations.first { XCTAssertEqual(first.label, ListWords.allLabel) }
    }

    /// The tabs' names, as Kotlin keeps them, are the model's (`TabWords`).
    @MainActor
    func testTheTabsNamesAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.tabWords()
        XCTAssertEqual([words.guide, words.search, words.reservations, words.recordings, words.settings],
                       [TabWords.guide, TabWords.search, TabWords.reservations, TabWords.recordings,
                        TabWords.settings])
    }

    /// The settings' words, as Kotlin keeps them, are the model's (`RecorderSettingsState`, `SettingsWords`, 番組表を更新's
    /// on `AppModel`, `Disclaimer.title`).
    @MainActor
    func testTheSettingsWordsAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.settingsWords()
        XCTAssertEqual([words.foundTelevisionsHeading, words.inUseLabel, words.registerFoundLabel,
                        words.connectFoundLabel, words.causesHeading],
                       [SettingsWords.foundTelevisionsHeading, SettingsWords.inUseLabel,
                        SettingsWords.registerFoundLabel, SettingsWords.connectFoundLabel,
                        SettingsWords.causesHeading])
        XCTAssertEqual([words.recorderHeading, words.factsHeading, words.linkHeading, words.reservingHeading,
                        words.recorderFooter, words.standingLabel, words.hostLabel,
                        words.hostPlaceholder, words.macLabel, words.macPlaceholder, words.wirelessMacLabel,
                        words.connectLabel, words.reconnectLabel],
                       [RecorderSettingsState.heading, RecorderSettingsState.factsHeading,
                        RecorderSettingsState.linkHeading, RecorderSettingsState.reservingHeading,
                        RecorderSettingsState.footer,
                        RecorderSettingsState.standingLabel, RecorderSettingsState.hostLabel, RecorderSettingsState.hostPlaceholder,
                        RecorderSettingsState.macLabel, RecorderSettingsState.macPlaceholder,
                        RecorderSettingsState.wirelessMacLabel,
                        RecorderSettingsState.connectLabel, RecorderSettingsState.reconnectLabel])
        XCTAssertEqual([words.title, words.devicesHeading, words.defaultQualityLabel, words.defaultQualityFooter,
                        words.searchLabel, words.foundRecordersHeading, words.guideHeading, words.channelsLabel,
                        words.guideSourceLabel, words.refreshGuideLabel, words.enterDemoLabel,
                        words.leaveDemoLabel, words.appHeading, words.disclaimerLabel, words.versionLabel],
                       [SettingsWords.title, SettingsWords.devicesHeading, SettingsWords.defaultQualityLabel,
                        SettingsWords.defaultQualityFooter, SettingsWords.searchLabel,
                        SettingsWords.foundRecordersHeading, SettingsWords.guideHeading, SettingsWords.channelsLabel,
                        SettingsWords.guideSourceLabel, GuideWords.refreshGuideLabel,
                        SettingsWords.enterDemoLabel, SettingsWords.leaveDemoLabel, SettingsWords.appHeading,
                        Disclaimer.title, SettingsWords.versionLabel])
    }

    /// The television's part says what depends on what the model holds, with none added -- what it says of a television
    /// added is held above -- in the model's words (`TVSettingsState`).
    @MainActor
    func testTheTelevisionsPartSaysTheModelsWordsWithNoneAdded() async throws {
        let app = await demo()
        let settings = await app.settings()
        let none = await until(settings.read) { $0.canChoose }.television
        XCTAssertFalse(none.added)
        XCTAssertEqual(none.noTelevisionFooter, TVSettingsState.noTelevisionFooter(inDemo: true))
    }

    /// The television's words that never change, as Kotlin keeps them, are the model's: the part's
    /// (`TVSettingsState`), the sheets' (`TVRegisterState`, `HelperRegisterState`) and the capabilities page's
    /// (`TVCapabilitiesWords`).
    @MainActor
    func testTheTelevisionsWordsAreTheModels() {
        let app = RecBridgeApp.made(files: folder.path, kept: folder.appendingPathComponent("kept").path, version: "0.1 (1)")
        let words = app.televisionWords()
        XCTAssertEqual([words.heading, words.standingLabel, words.factsHeading, words.linkHeading,
                        words.capabilitiesLabel, words.registerLabel, words.reconnectLabel,
                        words.helperLabel, words.helperRegistrationLabel, words.helperVersionLabel,
                        words.forgetHelperLabel, words.registerHelperLabel, words.removeLabel,
                        words.removalQuestion, words.confirmRemovingLabel, words.cancelRemovingLabel, words.addLabel],
                       [TVSettingsState.heading, TVSettingsState.standingLabel, TVSettingsState.factsHeading,
                        TVSettingsState.linkHeading, TVSettingsState.capabilitiesLabel, TVSettingsState.registerLabel,
                        TVSettingsState.reconnectLabel, TVSettingsState.helperLabel,
                        TVSettingsState.helperRegistrationLabel, TVSettingsState.helperVersionLabel,
                        TVSettingsState.forgetHelperLabel,
                        TVSettingsState.registerHelperLabel, TVSettingsState.removeLabel,
                        TVSettingsState.removalQuestion, TVSettingsState.confirmRemovingLabel, SheetWords.cancelLabel,
                        TVSettingsState.addLabel])
        // The address's label on the television's page is the sheet's field's, the same word.
        XCTAssertEqual([words.hostLabel, words.hostPlaceholder, words.hostNote, words.pinPlaceholder],
                       [TVRegisterState.hostLabel, TVRegisterState.hostPlaceholder, TVRegisterState.hostNote,
                        TVRegisterState.pinPlaceholder])
        XCTAssertEqual(words.hostLabel, TVSettingsState.hostLabel)
        XCTAssertEqual([words.helperSheetTitle, words.codePlaceholder, words.codeNote, words.instructionsNote,
                        words.instructionsLink, words.instructionsURL, words.helperPressLabel],
                       [HelperRegisterState.sheetTitle, HelperRegisterState.codePlaceholder,
                        HelperRegisterState.codeNote, HelperRegisterState.instructionsNote,
                        HelperRegisterState.instructionsLink, HelperRegisterState.instructionsURL,
                        HelperRegisterState.pressLabel])
        XCTAssertEqual([words.capabilitiesTitle, words.capabilitiesCheckLabel, words.capabilitiesFooter,
                        words.capabilitiesCopyLabel],
                       [TVCapabilitiesWords.title, TVCapabilitiesWords.checkLabel, TVCapabilitiesWords.footer,
                        TVCapabilitiesWords.copyLabel])
    }

    /// A found recorder's second line is the model's (`SettingsWords.foundRecorderDetails`).
    @MainActor
    func testAFoundRecordersDetailsAreTheModels() async throws {
        let app = await demo()
        let devices = await app.devices()
        await devices.search()
        let found = await until(devices.read, within: 20) { !$0.recorders.isEmpty && !$0.searching }
        XCTAssertEqual(found.recorders.map(\.details), app.model.found.map(SettingsWords.foundRecorderDetails))
    }
}
