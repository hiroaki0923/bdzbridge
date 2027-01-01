import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The television's recordings beside the recorder's, in the one list: what the filter and the title bar offer,
/// each row sent to the device that holds it and to no other, a run over both, the two read side by side and
/// neither harmed by the other, the list that does not add up, and what goes with the television. How a television's
/// list is read and a row written to, step by step and sentence by sentence, is RecorderKit's to hold
/// (`TVDriverRecordingsTests`). And that a home with no television is shown, and asks, what it always did.
@MainActor
final class TVTitlesTests: XCTestCase {
    private nonisolated static let start = Date(timeIntervalSince1970: 1_793_534_400)

    private nonisolated static func recording(_ number: Int, sizeMB: Int = 3000, title: String? = nil,
                                              protected: Bool = false, recording: Bool = false) -> DemoTV.Recording {
        DemoTV.Recording(contentID: number, title: title ?? "テレビの録画\(number)", station: "サンプル放送", start: start,
                         sizeMB: sizeMB, protected: protected, recording: recording, summary: "あらすじ\(number)")
    }

    private struct Home {
        let bench: Bench
        let recorder: NamedRecorder
        let television: DemoTV
        let door: HeldTelevision
        let model: AppModel
    }

    /// A home with both devices connected, the recorder's recordings read and, unless `read` is false, the
    /// television's. `slot` is what the recorder's USB slot answers: no disk unless a test gives one. `listWait`
    /// is how long a list that may still be coming is waited for, where it is not the bench's moment.
    private func atHome(_ recordings: [DemoTV.Recording] = [TVTitlesTests.recording(1), TVTitlesTests.recording(2)],
                        diskMB: Int = 100_000, slot: String? = nil, read: Bool = true,
                        listWait: TVTitlesWait? = nil) async throws -> Home {
        let bench = try aBench()
        if let listWait { bench.tvTitlesWait = listWait }
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        if let slot { await recorder.answer("X_GetMediaInfo", with: .result(slot), times: 1000) }
        let television = DemoTV(recordings: recordings, diskMB: diskMB)
        let door = HeldTelevision(television, holding: false)
        let credentials = await registered(with: television)
        let model = bench.model(recorder: recorder, television: door, credentials: credentials)
        await model.start()
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        await model.loadTitles()
        if read { await model.loadTVTitles() }
        return Home(bench: bench, recorder: recorder, television: television, door: door, model: model)
    }

    /// A home with a television and no recorder, its recordings read.
    private func atHomeWithNoRecorder(_ recordings: [DemoTV.Recording]) async throws -> (DemoTV, AppModel) {
        let bench = try aBench()
        let television = DemoTV(recordings: recordings, diskMB: 100_000)
        let credentials = await registered(with: television)
        let model = bench.modelWithNoRecorder(television: television, credentials: credentials)
        await model.start()
        try await untilTheTelevisionIsConnected(model)
        await model.loadTVTitles()
        return (television, model)
    }

    /// A wait for a list that may still be coming of a minute, which a machine that stands still for seconds does
    /// not use up: for a test in which the list adding up is what ends it, and not the wait running out.
    private static let aListThatComes = TVTitlesWait(every: .milliseconds(5), for: 60)

    /// Waits for the read of the television's list a run makes as it ends to be over: the disk read once more
    /// after the free space read as the run ended, `storageReads` being how often it was read before the run, and
    /// the television's line down.
    private func untilTheListIsReadAfterTheRun(_ home: Home, storageReads: Int) async throws {
        try await until("the list was not read as the run ended") {
            await home.television.calls.filter { $0.hasPrefix("getStorageList") }.count >= storageReads + 2
                && !home.model.isBusy(for: .tv)
        }
    }

    private func tvRow(_ model: AppModel, _ number: Int = 1) throws -> RecordedTitle {
        try XCTUnwrap(model.tvHost?.titles.first { $0.id == Self.recording(number).uri })
    }

    /// The question before a delete, up on a sheet of `title` opened for it.
    private func deleteAsked(_ title: RecordedTitle, _ model: AppModel) -> AppModel.Asked<TitleSheetState.Ask>? {
        let sheet = TitleSheetState(title: title, model: model)
        sheet.delete()
        return sheet.asked
    }

    // MARK: - one list

    /// The two devices' rows are one list, sorted as the list sorts: a television's order is not by date. Each
    /// is found by what tells the rows apart, and says its station and its place: テレビ on a television's, and
    /// nothing on the internal disk's. A television's row says its own text, with nothing asked.
    func testTheTwoDevicesAreOneList() async throws {
        let early = DemoTV.Recording(contentID: 1, title: "テレビの録画", start: Self.start)
        let late = DemoTV.Recording(contentID: 2, title: "テレビの録画", start: Self.start.addingTimeInterval(86_400))
        let home = try await atHome([early, late])
        let model = home.model

        let recorders = model.titles.count
        XCTAssertGreaterThan(recorders, 0)
        XCTAssertEqual(model.allTitles.count, recorders + 2)
        XCTAssertEqual(model.titlesOnTheShownDisk.count, recorders + 2)
        let sorted = model.shownTitles.map(\.start)
        XCTAssertEqual(sorted, sorted.sorted(by: >), "the list is not newest first")
        XCTAssertEqual(Set(model.shownTitles.map(\.listKey)).count, recorders + 2)

        let row = try XCTUnwrap(model.allTitles.first { $0.device == .tv })
        XCTAssertEqual(model.diskShown(row), "テレビ")
        XCTAssertEqual(model.row(like: row)?.listKey.rawValue, "tv|\(row.id)")
        XCTAssertEqual(model.channelName(for: row), "サンプルテレビ")
        XCTAssertNil(model.logo(for: row))
        let recorderRow = try XCTUnwrap(model.titles.first)
        XCTAssertNil(model.diskShown(recorderRow))
        XCTAssertEqual(model.titleGroups.reduce(0) { $0 + $1.count }, recorders + 2)
        XCTAssertEqual(model.members(of: try XCTUnwrap(model.titleGroups.first { $0.name == "テレビの録画" })).count, 2)
    }

    /// The sheet's details are the row's own.
    func testASheetsDetailsAreTheRowsOwn() async throws {
        let home = try await atHome()
        let before = await home.television.calls.count
        let detail = await home.model.detail(of: try tvRow(home.model))
        XCTAssertEqual(detail?.summary, "あらすじ1")
        XCTAssertEqual(detail?.details, [])
        expectEqual(await home.television.calls.count, before)
    }

    /// The filter offers テレビ beside the internal disk, there being two places to tell apart though the recorder
    /// has no USB disk. Narrowed to it the list and the title bar's 残り follow, and すべて puts both back.
    func testTheFilterOffersTheTelevision() async throws {
        let home = try await atHome(diskMB: 20_000)
        let model = home.model
        XCTAssertEqual(model.titleDestinations.map(\.label), ["HDD", "テレビ"])
        let internalFree = model.shownFreeBytes
        XCTAssertNotNil(internalFree)

        model.titleDestination = TVDriver.recordsTo
        XCTAssertEqual(model.shownDestination, TVDriver.recordsTo)
        XCTAssertEqual(model.titlesOnTheShownDisk.map(\.device), [.tv, .tv])
        XCTAssertEqual(model.shownFreeBytes, 13_400 * TVStorage.bytesPerMB, "the television's MB is 1,048,576 bytes")
        XCTAssertEqual(model.titleDestinationLabel(TVDriver.recordsTo), "テレビ")

        model.titleDestination = RecorderDisk.internalID
        XCTAssertFalse(model.shownTitles.contains { $0.device == .tv })
        XCTAssertEqual(model.shownFreeBytes, internalFree)

        model.titleDestination = nil
        XCTAssertEqual(model.shownFreeBytes, internalFree, "すべて stays the internal disk's")
    }

    /// With a USB disk the filter has the three, the television last.
    func testTheFilterHasTheThree() async throws {
        let home = try await atHome(slot: USBSlot.answer())
        XCTAssertEqual(home.model.titleDestinations.map(\.destination), ["HDD", "USBHDD", TVDriver.recordsTo])
    }

    /// A television with no disk is no place to choose: the filter does not offer it, and in a home with no other
    /// choice there is none. A filter on it let go of goes with the choice.
    func testATelevisionWithNoDiskIsNotOffered() async throws {
        let home = try await atHome()
        let model = home.model
        model.titleDestination = TVDriver.recordsTo

        await home.television.unmount()
        await model.loadTVTitles()

        XCTAssertEqual(model.titleDestinations, [])
        XCTAssertNil(model.shownDestination)
        XCTAssertFalse(model.allTitles.contains { $0.device == .tv }, "a disk that is away has no rows")
        XCTAssertTrue(model.titlesOutOfStep)
        await model.loadOutdatedTitles()
        XCTAssertNil(model.titleDestination)
    }

    /// With a television and no recorder its rows are there, with no filter, there being one place: and no
    /// recorder is asked for anything to protect, delete or run over them.
    func testATelevisionWithNoRecorderHasItsRows() async throws {
        let (television, model) = try await atHomeWithNoRecorder([Self.recording(1), Self.recording(2),
                                                                  Self.recording(3)])
        XCTAssertFalse(model.connected)
        XCTAssertEqual(model.allTitles.count, 3)
        XCTAssertTrue(model.tvHasSomethingToShow, "the tab would say that no recorder was added")
        XCTAssertEqual(model.titleDestinations, [])
        XCTAssertNil(model.shownFreeBytes)

        expectTrue(await protectARecording(model, try tvRow(model), true), model.problem(for: .tv) ?? "no reason given")
        XCTAssertEqual(model.tvHost?.titles.first?.protected, true)
        expectTrue(await deleteARecording(model, try tvRow(model, 2)), model.problem(for: .tv) ?? "no reason given")

        model.startBulk(.delete, over: [try tvRow(model, 3)])
        try await until("the job never ended") { model.job?.finished == true }
        XCTAssertEqual(model.job?.changed.count, 1)
        expectEqual(await television.recordings.map(\.contentID), [1])
    }

    // MARK: - each row to its own device

    /// A protect and a delete of a television's row go to the television and to no recorder, and show in the list;
    /// a recorder's go to the recorder and to no television.
    func testEachRowIsWrittenToItsOwnDevice() async throws {
        let home = try await atHome(diskMB: 20_000)
        let model = home.model
        let row = try tvRow(model)
        let before = await home.recorder.asked

        expectTrue(await protectARecording(model, row, true), model.problem(for: .tv) ?? "no reason given")
        XCTAssertEqual(try tvRow(model).protected, true)
        expectTrue(await protectARecording(model, try tvRow(model), false), model.problem(for: .tv) ?? "no reason given")
        expectTrue(await deleteARecording(model, try tvRow(model)), model.problem(for: .tv) ?? "no reason given")

        XCTAssertNil(model.row(like: row))
        expectEqual(await home.television.recordings.map(\.contentID), [2])
        XCTAssertEqual(model.tvDriver?.facts.storage?.freeMB, 16_400, "the free space was not read again")
        expectEqual(await home.recorder.asked("X_UpdateTitle", since: before), 0, "the recorder was told")
        expectEqual(await home.recorder.asked("X_DeleteTitle", since: before), 0, "the recorder was told")

        let calls = await home.television.calls.count
        let title = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })
        expectTrue(await deleteARecording(model, title), model.problem(for: .recorder) ?? "no reason given")
        expectEqual(await home.television.calls.count, calls, "the television was told")
    }

    /// A protect and a delete of a recorder's row that the recorder turns down are said on the recorder's line, in
    /// the recorder's words, and change neither device's list; the television's line is left as it was.
    func testARecordersWriteTurnedDownIsSaidOnTheRecordersLineAlone() async throws {
        let home = try await atHome()
        let model = home.model
        let tvLine = "テレビの前の操作が残した文"
        model.tvHost?.problem = tvLine
        let (recorders, televisions) = (model.titles, model.tvHost?.titles)
        let title = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })

        await home.recorder.answer("X_UpdateTitle", with: .fault(402))
        expectFalse(await protectARecording(model, title, true))
        XCTAssertEqual(model.problem(for: .recorder), Said.fault(402, "X_UpdateTitle"))
        XCTAssertEqual(model.problem(for: .tv), tvLine, "the recorder's refusal was said on the television's line")

        await home.recorder.answer("X_DeleteTitle", with: .fault(402))
        expectFalse(await deleteARecording(model, title))
        XCTAssertEqual(model.problem(for: .recorder), Said.fault(402, "X_DeleteTitle"))
        XCTAssertEqual(model.problem(for: .tv), tvLine, "the recorder's refusal was said on the television's line")

        XCTAssertEqual(model.titles, recorders, "a write the recorder turned down changed its list")
        XCTAssertEqual(model.tvHost?.titles, televisions, "a write the recorder turned down changed the television's")
        XCTAssertTrue(model.connected, "a refusal was taken for the recorder going")
    }

    /// The rules the screens hold their buttons by are the row's device's. Nothing is written to a row being
    /// recorded, and it has no length to say.
    func testTheScreensAskTheRowsDevice() async throws {
        let home = try await atHome([Self.recording(1), Self.recording(2, protected: true),
                                     Self.recording(3, recording: true)])
        let model = home.model

        XCTAssertNil(model.whyNot(altering: try tvRow(model)))
        XCTAssertEqual(model.whyNot(deleting: try tvRow(model, 2)), RecorderDriver.protectedCannotBeDeleted)
        let being = try tvRow(model, 3)
        XCTAssertTrue(being.recording)
        XCTAssertFalse(being.lengthKnown)
        XCTAssertNil(being.sizeMB)
        XCTAssertEqual(model.whyNot(altering: being), TVDriver.stillRecording)
        XCTAssertEqual(model.whyNot(deleting: being), TVDriver.stillRecording)
    }

    /// A television that writes -1 for a size: the row's line says the length and no size, and so does the question
    /// before it is deleted.
    func testARowWhoseSizeTheTelevisionDoesNotSaySaysNone() async throws {
        var recording = Self.recording(1)
        recording.writesNoSize = true
        let home = try await atHome([recording])
        let row = try tvRow(home.model)
        XCTAssertNil(row.sizeMB)
        XCTAssertEqual(home.model.listRow(for: row).afterTheStation, ["30分"])
        XCTAssertFalse(AppModel.deleteMessage(row).contains("GB"))
        XCTAssertNil(home.model.problem(for: .tv))
    }

    /// A total over rows none of which says its size is not said: a programme's row has no size, and neither the
    /// delete's button nor its question has a figure. With one size known among them, the total is of that.
    func testATotalWithNoSizeKnownIsNotSaid() async throws {
        var unsized = [1, 2].map { Self.recording($0, title: "大きさのない番組") }
        for index in unsized.indices { unsized[index].writesNoSize = true }
        var mixed = [3, 4].map { Self.recording($0, title: "大きさが一部の番組") }
        mixed[0].writesNoSize = true
        let home = try await atHome(unsized + mixed)
        func page(_ name: String) throws -> (GroupSheetState, [RecordedTitle]) {
            let group = try XCTUnwrap(home.model.titleGroups.first { $0.name == name })
            let sheet = GroupSheetState(group: group, model: home.model)
            sheet.toggleSelecting()
            sheet.selectWhatCanBeDeleted(among: sheet.members)
            sheet.deleteChosen()
            return (sheet, sheet.chosen(among: sheet.members))
        }

        let (none, chosen) = try page("大きさのない番組")
        XCTAssertNil(none.group.sizeSaid)
        XCTAssertEqual(GroupSheetState.deleteLabel(chosen), "選択した 2 件を削除")
        let asked = try XCTUnwrap(none.asked(among: none.members, chosen: chosen))
        XCTAssertTrue(asked.message.hasPrefix("保護された録画と録画中のものは削除されません。\n"), asked.message)
        XCTAssertFalse(asked.message.contains("合計"), asked.message)
        XCTAssertFalse(asked.message.contains("GB"), asked.message)

        let (some, both) = try page("大きさが一部の番組")
        XCTAssertEqual(some.group.sizeSaid, "3.0 GB")
        XCTAssertEqual(GroupSheetState.deleteLabel(both), "選択した 2 件を削除（3.0 GB）")
        let said = try XCTUnwrap(some.asked(among: some.members, chosen: both))
        XCTAssertTrue(said.message.hasPrefix("合計 3.0 GB。保護された録画と録画中のものは削除されません。\n"), said.message)
    }

    /// A television's work holds its rows' buttons and not the recorder's, and the reverse; a run holds them all.
    /// 削除する under a recording's question is held as the row's other buttons are.
    func testEachDevicesWorkHoldsItsOwnRows() async throws {
        let home = try await atHome()
        let model = home.model
        let tv = try tvRow(model), recorders = try XCTUnwrap(model.titles.first)
        XCTAssertTrue(model.canAlter(tv))
        XCTAssertTrue(model.canAlter(recorders))
        let tvSheet = TitleSheetState(title: tv, model: model)
        let recordersSheet = TitleSheetState(title: recorders, model: model)
        // Each question up, so that what it holds of its 削除する can be read as well.
        tvSheet.delete()
        recordersSheet.delete()

        await home.door.hold(only: "getContentList")
        let reading = Task { await model.loadTVTitles() }
        try await until("the read's line never went up") { model.isBusy(for: .tv) }
        XCTAssertFalse(model.canAlter(tv), "held by nothing of its own")
        XCTAssertTrue(model.canAlter(recorders), "held by the television's work")
        XCTAssertEqual(tvSheet.asked?.action?.held, true, "削除する was not held by the television's work")
        XCTAssertEqual(recordersSheet.asked?.action?.held, false, "削除する was held by the television's work")
        await home.door.letGo()
        await reading.value
        XCTAssertTrue(model.canAlter(tv))
        XCTAssertEqual(tvSheet.asked?.action?.held, false, "削除する was still held once the television's work was over")
        XCTAssertEqual(recordersSheet.asked?.action?.held, false, "削除する was held once the television's work was over")
    }

    /// What is said before a delete names the devices it takes from, as the recorder alone, the television alone or
    /// both. In a list of the recorder's alone it reads as it always did.
    func testTheQuestionBeforeADeleteNamesTheDevices() async throws {
        let home = try await atHome()
        let model = home.model
        let tv = try tvRow(model), recorders = try XCTUnwrap(model.titles.first)

        XCTAssertEqual([recorders].deletedForGood.asABody, "レコーダーから削除され、元に戻せません。")
        XCTAssertEqual([tv].deletedForGood.asABody, "テレビから削除され、元に戻せません。")
        XCTAssertEqual([tv, recorders].deletedForGood.asABody, "レコーダーとテレビから削除され、元に戻せません。")
        XCTAssertTrue(AppModel.deleteMessage(recorders).hasSuffix("\nレコーダーから削除され、元に戻せません。"))
        XCTAssertTrue(AppModel.deleteMessage(tv).hasSuffix("\nテレビから削除され、元に戻せません。"))
    }

    // MARK: - one played on the television

    /// A television's row is played on the television from its sheet, held while the play is out: nothing goes to
    /// the recorder, nothing is said of a play taken, the row reads as played as the television marks it, and the
    /// list is not read again for it. A recorder's row is played by the recorder, and the television is sent
    /// nothing.
    func testEachRowIsPlayedOnItsOwnDevice() async throws {
        let home = try await atHome()
        let model = home.model
        await home.television.turn("active")
        let row = try tvRow(model)
        XCTAssertEqual(row.watchState, .unwatched)
        let sheet = TitleSheetState(title: row, model: model)
        await sheet.opened()
        let disk = await home.television.calls.filter { $0.hasPrefix("getStorageList") }.count
        let recorder = await home.recorder.asked

        sheet.play("play")
        XCTAssertTrue(sheet.holdsPlayback, "the playback was not held while the play was out")
        XCTAssertTrue(sheet.holdsPlaying, "再生 was not held while the play was out")
        try await until("the play never came back") { !sheet.requestOut }
        XCTAssertNil(sheet.asked, "something was said of a play taken: \(sheet.failure ?? "the question")")
        expectEqual(await home.television.recordings.map(\.played), [true, false])
        XCTAssertEqual(try tvRow(model).watchState, .watched, "the row was not kept as played")
        XCTAssertEqual(sheet.viewing, "視聴済み")
        expectEqual(await home.television.calls.filter { $0.hasPrefix("getStorageList") }.count, disk,
                    "the list was read again for a play")
        expectEqual(await home.recorder.asked("X_PlayControlTitle", since: recorder), 0, "the recorder was told")

        let calls = await home.television.calls.count
        let title = try XCTUnwrap(model.titles.first { !$0.recording && model.whyNot(playing: $0) == nil })
        let played = await model.play(title, "play")
        XCTAssertEqual(played, .pressed, model.problem(for: .recorder) ?? "no reason given")
        expectEqual(await home.recorder.asked("X_PlayControlTitle", since: recorder), 1)
        expectEqual(await home.television.calls.count, calls, "the television was told")
    }

    /// A television's row being recorded is held at 再生, in the television driver's words.
    func testARowBeingRecordedIsNotPlayed() async throws {
        let home = try await atHome([Self.recording(1, recording: true)])
        let sheet = TitleSheetState(title: try tvRow(home.model), model: home.model)
        XCTAssertEqual(sheet.whyNotPlayed, TVDriver.notPlayedWhileRecording)
        XCTAssertEqual(sheet.playbackNote, TVDriver.notPlayedWhileRecording)
        XCTAssertTrue(sheet.holdsPlaying, "再生 was not held for a row being recorded")
    }

    /// A television in standby is sent no play: the sheet asks whether to switch it on, in its own words, with 電源を
    /// 入れる and キャンセル, and a キャンセル sends nothing. The yes switches it on by its power key, and plays the
    /// recording once it says it is on; the row then reads as played. 一時停止 / 再開 and 停止 are faint while the
    /// television is known to be in standby -- from the power read quietly as the sheet opens, and from a play it
    /// turned away -- and 再生 is not.
    func testATelevisionInStandbyIsAskedFirstAndTheYesSwitchesItOn() async throws {
        let home = try await atHome()
        home.bench.letTheLooksGo()
        let model = home.model
        let sheet = TitleSheetState(title: try tvRow(model), model: model)
        await sheet.opened()
        XCTAssertTrue(sheet.holdsPauseAndStop, "the pause and the stop were pressable on a television in standby")
        XCTAssertFalse(sheet.holdsPlayback, "再生 was held on a television in standby")
        XCTAssertFalse(sheet.holdsPlaying, "再生 was held on a television in standby")

        sheet.play("play")
        try await until("the play never came back") { !sheet.requestOut }
        let question = try XCTUnwrap(sheet.asked, "the sheet did not ask")
        XCTAssertEqual(question.subject, .switchOn)
        XCTAssertEqual(question.title, "テレビの電源を入れて再生しますか？")
        XCTAssertEqual(question.message, "")
        XCTAssertEqual(TitleSheetState.switchOnLabel, "電源を入れる")
        XCTAssertTrue(sheet.holdsPauseAndStop)
        var calls = await home.television.calls
        XCTAssertFalse(calls.contains { $0.hasPrefix("setPlayContent") || $0.hasPrefix("X_SendIRCC") },
                       "something was sent to a television in standby: \(calls)")
        sheet.askClosed()
        XCTAssertNil(sheet.asked, "キャンセル left the question up")
        expectEqual(await home.television.power, "standby")
        expectEqual(await home.television.calls.count, calls.count, "キャンセル sent something")

        sheet.play("play")
        try await until("the play never came back") { !sheet.requestOut }
        XCTAssertEqual(sheet.asked?.subject, .switchOn)
        let pauses = home.bench.pausesBetweenLooks
        sheet.switchOnAndPlay()
        sheet.askClosed()
        XCTAssertTrue(sheet.requestOut, "the yes was not held while it was out")
        try await until("the yes never came back") { !sheet.requestOut }
        XCTAssertNil(sheet.asked, "something was said of a play taken: \(sheet.failure ?? "the question")")
        expectEqual(await home.television.power, "active")
        // One look at the power, which the invented television answers at once, and the pause before the play: by
        // the surroundings' pause, as the app's own sleeps.
        XCTAssertEqual(home.bench.pausesBetweenLooks - pauses, 2)
        expectEqual(await home.television.recordings.map(\.played), [true, false])
        XCTAssertEqual(try tvRow(model).watchState, .watched)
        XCTAssertFalse(sheet.holdsPauseAndStop, "the pause and the stop stayed faint on a television switched on")
        calls = await home.television.calls
        XCTAssertEqual(calls.filter { $0.hasPrefix("X_SendIRCC") }, ["X_SendIRCC TvPower cookie=yes pin=no"])
        XCTAssertEqual(calls.filter { $0.hasPrefix("setPlayContent") }.count, 1)
    }

    /// The question before a television in standby is switched on, as the screens draw it: nothing under its title,
    /// 電源を入れる, not red and not held by the television's work as 削除する is, and キャンセル; it wins over the
    /// question before a delete, in the value as in the title. Its yes switches the television on in the order iOS
    /// takes it, the question closed before the button pressed is run: closing it clears nothing the yes needs.
    func testTheYesSwitchesItOnWhenTheQuestionHasClosedFirst() async throws {
        let home = try await atHome()
        home.bench.letTheLooksGo()
        let model = home.model
        let sheet = TitleSheetState(title: try tvRow(model), model: model)
        await sheet.opened()
        sheet.play("play")
        try await until("the play never came back") { !sheet.requestOut }
        XCTAssertEqual(sheet.ask, .switchOn)
        let question = try XCTUnwrap(sheet.asked)
        XCTAssertEqual(question.title, TitleSheetState.switchOnQuestion)
        XCTAssertEqual(question.message, "")
        XCTAssertEqual(question.action, .init(label: TitleSheetState.switchOnLabel, destructive: false, held: false))
        XCTAssertEqual(question.closing, SheetWords.cancelLabel)

        await home.door.hold(only: "getContentList")
        let reading = Task { await model.loadTVTitles() }
        try await until("the read's line never went up") { model.isBusy(for: .tv) }
        XCTAssertFalse(model.canAlter(try tvRow(model)), "set up wrong: the television's work held nothing")
        XCTAssertEqual(sheet.asked?.action?.held, false, "電源を入れる was held by the television's work")
        await home.door.letGo()
        await reading.value

        sheet.delete()
        XCTAssertEqual(sheet.ask, .switchOn, "the question before a delete went over the one before switching on")
        XCTAssertEqual(sheet.asked?.title, TitleSheetState.switchOnQuestion)
        XCTAssertEqual(sheet.asked?.action?.label, TitleSheetState.switchOnLabel)

        sheet.askClosed()
        sheet.act(on: question.subject)
        XCTAssertTrue(sheet.requestOut, "the yes was not sent")
        try await until("the yes never came back") { !sheet.requestOut }
        XCTAssertNil(sheet.ask, "something was said of a play taken: \(sheet.failure ?? "the question")")
        expectEqual(await home.television.power, "active")
        expectEqual(await home.television.recordings.map(\.played), [true, false])
    }

    /// 一時停止 / 再開 sends the television's pause key and its play key by turns, beginning again with the pause
    /// each time the sheet opens, each time 再生 is pressed and once a 停止 is taken; 停止 sends its stop key. Each is
    /// offered only where the television lists its keys.
    func testThePauseAndThePlayGoByTurns() async throws {
        let television = KeyedTelevision()
        await television.television.turn("active")
        let model = try await withAKeyedTelevision(television)
        let row = try await aTelevisionsRow(model)
        let sheet = TitleSheetState(title: row, model: model)
        await sheet.opened()
        XCTAssertTrue(sheet.offersPause && sheet.offersStop)
        XCTAssertFalse(sheet.holdsPauseAndStop)

        // Three turns, the next being the play; a stop taken puts it back at the pause.
        for _ in 0..<3 { try await press(sheet, "pause") }
        try await press(sheet, "stop")
        try await press(sheet, "pause")
        // One turn, the next being the play; 再生 puts it back at the pause, though the recording is not listed.
        sheet.play("play")
        try await until("the play never came back") { !sheet.requestOut }
        sheet.askClosed()
        try await press(sheet, "pause")
        let again = TitleSheetState(title: row, model: model)
        try await press(again, "pause")
        expectEqual(await television.keys, ["Pause", "Play", "Pause", "Stop", "Pause", "Pause", "Pause"])
    }

    /// A television that does not list the pause key and the play key is offered no 一時停止 / 再開, and one that
    /// does not list the stop key no 停止; a press meant for one sends nothing, and is said as the remote says it.
    func testAKeyTheTelevisionDoesNotListIsNotOffered() async throws {
        let television = KeyedTelevision(listing: DemoTV.remoteKeys.map(\.name).filter { $0 != "Play" && $0 != "Stop" })
        await television.television.turn("active")
        let model = try await withAKeyedTelevision(television)
        let sheet = TitleSheetState(title: try await aTelevisionsRow(model), model: model)
        XCTAssertFalse(sheet.offersPause)
        XCTAssertFalse(sheet.offersStop)
        sheet.play("stop")
        try await until("the stop never came back") { !sheet.requestOut }
        XCTAssertEqual(sheet.failure, RemoteState.notListed)
        XCTAssertEqual(sheet.ask, .failed(RemoteState.notListed))
        let report = try XCTUnwrap(sheet.asked)
        XCTAssertEqual(report.title, SheetWords.failureTitle)
        XCTAssertEqual(report.message, RemoteState.notListed.asABody)
        XCTAssertNil(report.action, "a report was given a button that does something")
        XCTAssertEqual(report.closing, "OK")
        expectEqual(await television.keys, [])
    }

    /// The television's power is read again every poll while a television's recording's sheet is open
    /// (`followThePower`), so that 一時停止 / 再開 and 停止, faint while the television is in standby, can be pressed
    /// once it is switched on with its own remote, and are faint again once it is switched off. The reads end with
    /// the task they go in.
    func testTheTelevisionsPowerIsFollowedWhileTheSheetIsOpen() async throws {
        let television = KeyedTelevision()
        let model = try await withAKeyedTelevision(television)
        let sheet = TitleSheetState(title: try await aTelevisionsRow(model), model: model, poll: .milliseconds(20))
        await sheet.opened()
        XCTAssertTrue(sheet.holdsPauseAndStop, "the pause and the stop were pressable on a television in standby")
        let following = Following(sheet)

        await television.television.turn("active")
        try await until("the pause and the stop stayed faint on a television switched on") { !sheet.holdsPauseAndStop }
        await television.television.turn("standby")
        try await until("the pause and the stop stayed pressable on a television switched off") {
            sheet.holdsPauseAndStop
        }

        following.task.cancel()
        try await until("the reads went on once their task was cancelled") { following.ended }
        let reads = await powerReads(television)
        try await polls(5, every: .milliseconds(20))
        expectEqual(await powerReads(television), reads, "the power was read once the task had ended")
    }

    /// The power is not read while a play of the sheet's is out, nor while the question before switching the
    /// television on is up, the play's answer and the question's saying what it is; nor while the app is away. It is
    /// read again once neither is.
    func testThePowerIsNotReadWhileAPlayIsOutOrAskedOrTheAppIsAway() async throws {
        let television = KeyedTelevision()
        await television.television.turn("active")
        let model = try await withAKeyedTelevision(television)
        let sheet = TitleSheetState(title: try await aTelevisionsRow(model), model: model, poll: .milliseconds(20))
        await sheet.opened()
        let following = Following(sheet)
        defer { following.task.cancel() }
        try await untilThePowerIsReadAgain(television)

        await television.hold("getContentList")
        sheet.play("play")
        try await until("the play's read of the list never came") { await television.holding > 0 }
        let held = await television.heard.count
        try await expectNoPowerRead(television, "while a play was out")
        await television.letGo()
        try await until("the play never came back") { !sheet.requestOut }
        // A read asked for while the list was held would have waited behind it, the television being asked one thing
        // at a time, and gone next.
        let next = await television.heard.dropFirst(held).first
        XCTAssertNotEqual(next, "getPowerStatus", "the power was asked for while a play was out")
        sheet.askClosed()

        await television.television.turn("standby")
        try await until("the television's standby was never read") { sheet.holdsPauseAndStop }
        sheet.play("play")
        try await until("the question was never asked") { sheet.asked?.subject == .switchOn }
        try await expectNoPowerRead(television, "while the question was up")
        sheet.askClosed()
        try await untilThePowerIsReadAgain(television)

        model.wentToBackground()
        // A read may have been on its way.
        try await afterTheQueuesTurn()
        try await expectNoPowerRead(television, "while the app was away")
        await model.returnedToForeground()
        try await untilThePowerIsReadAgain(television)
    }

    /// A recorder's recording's sheet reads no television's power: the reads end at once.
    func testARecordersRecordingsSheetFollowsNothing() async throws {
        let television = KeyedTelevision()
        let model = try await withAKeyedTelevision(television)
        await model.loadTitles()
        let row = try XCTUnwrap(model.titles.first)
        let sheet = TitleSheetState(title: row, model: model, poll: .milliseconds(20))
        let reads = await powerReads(television)
        let following = Following(sheet)
        try await until("the reads of a recorder's recording's sheet did not end") { following.ended }
        expectEqual(await powerReads(television), reads, "a recorder's recording's sheet read the television's power")
    }

    /// The reads of the power a sheet makes (`followThePower`), in a task of their own, and whether they have ended.
    @MainActor
    private final class Following {
        private(set) var ended = false
        private(set) var task: Task<Void, Never>!

        init(_ sheet: TitleSheetState) {
            task = Task { [weak self] in
                await sheet.followThePower()
                self?.ended = true
            }
        }
    }

    private func powerReads(_ television: KeyedTelevision) async -> Int {
        await television.heard.filter { $0 == "getPowerStatus" }.count
    }

    private func untilThePowerIsReadAgain(_ television: KeyedTelevision) async throws {
        let before = await powerReads(television)
        try await until("the power was never read again") { await self.powerReads(television) >= before + 2 }
    }

    /// No read of the power over ten polls of the sheet's, 20 milliseconds each.
    private func expectNoPowerRead(_ television: KeyedTelevision, _ when: String) async throws {
        let before = await powerReads(television)
        try await polls(10, every: .milliseconds(20))
        expectEqual(await powerReads(television), before, "the power was read \(when)")
    }

    /// A model with the recorder and a television that answers the keys `television` lists.
    private func withAKeyedTelevision(_ television: KeyedTelevision) async throws -> AppModel {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let model = bench.model(recorder: NamedRecorder(1), television: television,
                                credentials: await registered(with: television.television))
        await model.start()
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        return model
    }

    /// A recording of the recorder's taken for the television's, which the television does not list: for what is
    /// sent by a key, which names no recording.
    private func aTelevisionsRow(_ model: AppModel) async throws -> RecordedTitle {
        await model.loadTitles()
        var row = try XCTUnwrap(model.titles.first { !$0.recording }, "the recorder listed nothing")
        row.device = .tv
        return row
    }

    /// 一時停止 / 再開 or 停止 pressed on `sheet`, and its answer waited for: it is to be taken.
    private func press(_ sheet: TitleSheetState, _ operation: String) async throws {
        sheet.play(operation)
        try await until("the \(operation) never came back") { !sheet.requestOut }
        XCTAssertNil(sheet.failure)
    }

    // MARK: - side by side

    /// Pulling down reads both, neither waiting on the other: a television held does not hold the recorder's list.
    func testPullingDownReadsBothAndNeitherWaitsOnTheOther() async throws {
        let home = try await atHome()
        let model = home.model
        await home.television.records([Self.recording(1)])
        await home.door.hold(only: "getContentList")
        let before = await home.recorder.asked("X_GetTitleList")

        let pulling = Task { await model.pullDownTitles() }
        try await until("the recorder's list was held up by the television") {
            await home.recorder.asked("X_GetTitleList") > before && !model.isBusy
        }
        await home.door.letGo()
        await pulling.value

        XCTAssertEqual(model.tvHost?.titles.count, 1)
    }

    /// A television that stops answering keeps its rows, with its usual line, and the recorder's stay as they are;
    /// back, it is read again as it is attached. A recorder that does not answer leaves the television's alone.
    func testAFailedReadHarmsOnlyItsOwnDevice() async throws {
        let home = try await atHome()
        let model = home.model
        let recorders = model.titles

        await home.television.goSilent()
        await model.loadTVTitles()

        XCTAssertEqual(model.tvHost?.titles.count, 2, "a television that does not answer lost its rows")
        XCTAssertEqual(model.strip(), .tvGaveUp)
        XCTAssertEqual(model.titles, recorders)
        XCTAssertNil(model.problem(for: .recorder))

        let bench = try aBench()
        try await bench.cacheAGuide()
        let silent = NamedRecorder(1)
        let television = DemoTV(recordings: [Self.recording(1)], diskMB: 100_000)
        let credentials = await registered(with: television)
        let other = bench.model(recorder: silent, television: television, credentials: credentials)
        await other.start()
        try await untilConnected(other)
        try await untilTheTelevisionIsConnected(other)
        await silent.goQuiet(for: 100)
        await other.pullDownTitles()
        XCTAssertEqual(other.tvHost?.titles.count, 1, "the recorder's silence kept the television's list out")
    }

    /// When the television is let go of its rows go, and a filter on it with them. The recorder's stay.
    func testItsRowsGoWithTheTelevision() async throws {
        let home = try await atHome()
        let model = home.model
        let recorders = model.titles
        model.titleDestination = TVDriver.recordsTo
        let forgotten = model.tvTimesForgotten

        model.removeTV()

        XCTAssertEqual(model.allTitles, recorders)
        XCTAssertEqual(model.titleDestinations, [])
        XCTAssertNil(model.shownDestination)
        XCTAssertTrue(model.titlesOutOfStep)
        XCTAssertEqual(model.tvTimesForgotten, forgotten + 1)
        XCTAssertNotEqual(model.tvTitlesToRead, "\(forgotten)-1", "the tab would not read the next television's")
    }

    /// A recording's sheet closes with the lists of the device that holds it, under the question before its delete,
    /// where a recording gone from the list does not close it: another recorder chosen closes the sheet over the
    /// recorder's recording and leaves the television's, which closes as テレビを外す takes the television away.
    func testARecordingsSheetClosesWithItsOwnDevicesListsUnderItsQuestion() async throws {
        let model = try await atHome().model
        let recorders = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })
        let onTheRecorder = TitleSheetState(title: recorders, model: model)
        let onTheTelevision = TitleSheetState(title: try tvRow(model), model: model)
        onTheRecorder.delete()
        onTheTelevision.delete()
        XCTAssertEqual([onTheRecorder.asked?.title, onTheTelevision.asked?.title],
                       [SheetWords.deleteRecordingQuestion, SheetWords.deleteRecordingQuestion])
        XCTAssertEqual([onTheRecorder.done, onTheTelevision.done], [false, false])

        await model.adopt(host: Bench.otherHost)
        XCTAssertEqual(model.host, Bench.otherHost, "set up wrong: the other recorder was not chosen")
        XCTAssertTrue(onTheRecorder.done, "the sheet stayed over a recording of a recorder let go of")
        XCTAssertFalse(onTheTelevision.done, "the recorder's going closed a sheet over the television's recording")

        try await until("the television was still at work") { !model.isBusy(for: .tv) }
        let settings = TVSettingsState(model: model)
        await settings.remove()
        await settings.confirmRemoving()
        XCTAssertNil(model.tv, "set up wrong: the television was not taken away")
        XCTAssertTrue(onTheTelevision.done, "the sheet stayed over a recording of a television taken away")
    }

    /// A programme's page closes with the recorder's lists, whatever devices its recordings are of: one of the
    /// television's recordings alone stays open as テレビを外す takes them off it, and closes as another recorder is
    /// chosen.
    func testAProgrammesPageClosesWithTheRecordersListsAlone() async throws {
        let model = try await atHome([Self.recording(1, title: "テレビの番組"), Self.recording(2, title: "テレビの番組")])
            .model
        let group = try XCTUnwrap(model.titleGroups.first { $0.name == "テレビの番組" })
        let page = GroupSheetState(group: group, model: model)
        XCTAssertEqual(page.members.map(\.device), [.tv, .tv])
        XCTAssertFalse(page.done)

        try await until("the television was still at work") { !model.isBusy(for: .tv) }
        let settings = TVSettingsState(model: model)
        await settings.remove()
        await settings.confirmRemoving()
        XCTAssertNil(model.tv, "set up wrong: the television was not taken away")
        XCTAssertEqual(page.members.count, 0)
        XCTAssertFalse(page.done, "the television's going closed the programme's page")

        await model.adopt(host: Bench.otherHost)
        XCTAssertEqual(model.host, Bench.otherHost, "set up wrong: the other recorder was not chosen")
        XCTAssertTrue(page.done, "the programme's page stayed open with the recorder let go of")
    }

    /// A recording picked for deletion on the list goes with the recorder's lists whatever its device: the
    /// television's row picked as well, though the television is still there and still lists it.
    func testARecordingPickedGoesWithTheRecordersListsWhateverItsDevice() async throws {
        let model = try await atHome().model
        let onTheRecorder = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })
        let onTheTelevision = try tvRow(model)
        let (recorders, televisions) = (RecordingsState(model: model), RecordingsState(model: model))
        recorders.delete(onTheRecorder)
        televisions.delete(onTheTelevision)
        XCTAssertEqual([recorders.asked?.key, televisions.asked?.key],
                       ["confirm-\(onTheRecorder.listKey.rawValue)", "confirm-\(onTheTelevision.listKey.rawValue)"])

        let televisionLetGo = model.tvTimesForgotten
        await model.adopt(host: Bench.otherHost)
        XCTAssertEqual(model.host, Bench.otherHost, "set up wrong: the other recorder was not chosen")
        XCTAssertEqual(model.tvTimesForgotten, televisionLetGo, "set up wrong: the television's lists went too")
        XCTAssertTrue(model.allTitles.contains { $0.listKey == onTheTelevision.listKey },
                      "set up wrong: the television's row left the list")
        XCTAssertEqual([recorders.asked?.title, televisions.asked?.title], [nil, nil],
                       "a recording stayed picked with the recorder let go of")
    }

    /// The television's lists going take a television's recording picked for deletion, for good, though the
    /// television registered again lists it under the same key; a recorder's recording picked stays.
    func testARecordingPickedGoesWithItsTelevisionsListsAndARecordersStays() async throws {
        let model = try await atHome().model
        let onTheRecorder = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })
        let onTheTelevision = try tvRow(model)
        let (recorders, televisions) = (RecordingsState(model: model), RecordingsState(model: model))
        recorders.delete(onTheRecorder)
        televisions.delete(onTheTelevision)
        XCTAssertEqual([recorders.asked?.title, televisions.asked?.title],
                       [SheetWords.deleteRecordingQuestion, SheetWords.deleteRecordingQuestion])

        try await until("the television was still at work") { !model.isBusy(for: .tv) }
        let (recorderLetGo, televisionLetGo) = (model.timesForgotten, model.tvTimesForgotten)
        expectEqual(await model.registerTV(at: Bench.tvHost, pin: nil), .registered)
        XCTAssertEqual([model.timesForgotten, model.tvTimesForgotten], [recorderLetGo, televisionLetGo + 1],
                       "set up wrong: the lists let go of were not the television's alone")
        XCTAssertEqual([recorders.asked?.key, televisions.asked?.key], ["confirm-\(onTheRecorder.listKey.rawValue)", nil])

        try await untilTheTelevisionIsConnected(model)
        await model.loadTVTitles()
        try await until("the television never listed its recording again") {
            model.allTitles.contains { $0.listKey == onTheTelevision.listKey }
        }
        XCTAssertNil(televisions.asked, "the television's recording listed again was picked")
        XCTAssertEqual(recorders.asked?.key, "confirm-\(onTheRecorder.listKey.rawValue)")
    }

    // MARK: - a run over both

    /// A run takes the recordings of both devices: each to its own, the job counting them as one, the list of each
    /// brought into step, and the free space of each read as it ends.
    func testARunGoesOverBothDevices() async throws {
        let home = try await atHome(diskMB: 20_000)
        let model = home.model
        let title = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })
        let chosen = [try tvRow(model), title, try tvRow(model, 2)]
        let calls = await home.television.calls.count
        let storageReads = await home.television.calls.filter { $0.hasPrefix("getStorageList") }.count

        XCTAssertTrue(model.startBulk(.delete, over: chosen))
        try await until("the job never ended") { model.job?.finished == true }
        try await untilTheListIsReadAfterTheRun(home, storageReads: storageReads)

        XCTAssertEqual(model.job?.outcome, "3 件を削除しました")
        XCTAssertEqual(model.job?.changed, chosen.map(\.listKey))
        XCTAssertFalse(model.titles.contains { $0.id == title.id })
        XCTAssertEqual(model.tvHost?.titles, [])
        expectEqual(await home.television.recordings, [])
        XCTAssertEqual(model.tvDriver?.facts.storage?.freeMB, 19_400)
        let asked = await home.television.calls.dropFirst(calls)
        XCTAssertEqual(asked.filter { $0.hasPrefix("deleteContent") }.count, 2)
        XCTAssertEqual(asked.filter { $0.hasPrefix("getStorageList") }.count, 2,
                       "the free space as the run ended, and the list's own read after it")
    }

    /// Nothing reads the list beside a run over its rows, at the tab, on a pull-down or in the wait: with a delete
    /// between a read's two requests the disk counts a row the list no longer has, which would be said as rows
    /// missing. The wait's task is told, and one read is made as the run ends.
    func testNoReadGoesBesideARunOverItsRows() async throws {
        let rows = [Self.recording(1), Self.recording(2)]
        let home = try await atHome(rows, listWait: Self.aListThatComes)
        let model = home.model
        await home.television.leavesOutOfItsList(Set(rows.map(\.uri)))
        await model.loadTVTitles()
        await home.television.leavesOutOfItsList([rows[1].uri])
        await model.loadTVTitles()
        XCTAssertEqual(model.tvHost?.titlesAccount, .mayStillBeComing)
        let row = try tvRow(model)
        let idle = model.tvTitlesToWaitFor

        await home.door.hold(only: "deleteContent")
        XCTAssertTrue(model.startBulk(.delete, over: [row]))
        try await until("the delete was never sent") { await home.door.isHolding }
        XCTAssertNotEqual(model.tvTitlesToWaitFor, idle, "the wait's task was not told")

        try await within(10, "a read went behind the delete") { await model.loadTVTitles() }
        try await within(10, "a pull-down went behind the delete") { await model.tvHost?.refreshTitles() }
        try await within(10, "the wait went on beside the job") { await model.waitForTVTitles() }
        XCTAssertFalse(model.isBusy(for: .tv), "a read's line went up beside the run")

        await home.television.leavesOutOfItsList([])
        await home.door.letGo()
        try await until("the job never ended") { model.job?.finished == true }
        try await until("the list was not read as the run ended") { model.tvHost?.titles.count == 1 }
        XCTAssertEqual(model.tvHost?.titlesAccount, .addsUp)
        XCTAssertNil(model.tvTitlesNote, "the note was said of a run's own delete")
    }

    /// What a run finds and does not act on, the end of it shows, as a single write's read again does: a row
    /// protected since it was read, and a disk gone.
    func testARunsEndShowsWhatItFound() async throws {
        let home = try await atHome()
        let model = home.model
        let row = try tvRow(model)
        await home.television.records([Self.recording(1, protected: true), Self.recording(2)])
        XCTAssertFalse(row.protected)

        XCTAssertTrue(model.startBulk(.delete, over: [row]))
        try await until("the list was not read as the run ended") {
            model.job?.finished == true && model.row(like: row)?.protected == true
        }
        XCTAssertEqual(model.job?.skipped.map(\.reason), [RecorderDriver.protectedCannotBeDeleted])

        let gone = try await atHome()
        await gone.television.unmount()
        XCTAssertTrue(gone.model.startBulk(.delete, over: [try tvRow(gone.model)]))
        try await until("the rows stayed with the disk gone") { gone.model.tvHost?.titles.isEmpty == true }
        XCTAssertEqual(gone.model.job?.stopped, .said("録画用の USB ハードディスクが見つかりません"))
        XCTAssertEqual(gone.model.titleDestinations, [], "the filter offered a disk that has gone")
    }

    /// A bulk protect the same, and what is already so is passed over in the driver's sentence.
    func testABulkProtectGoesOverBothDevices() async throws {
        let home = try await atHome([Self.recording(1), Self.recording(2, protected: true)])
        let model = home.model
        let title = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })

        model.startBulk(.protecting(true), over: [title, try tvRow(model), try tvRow(model, 2)])
        try await until("the job never ended") { model.job?.finished == true }

        XCTAssertEqual(model.job?.changed.count, 2)
        XCTAssertEqual(model.job?.skipped.map(\.reason), ["すでに保護されています"])
        XCTAssertEqual(try tvRow(model).protected, true)
        XCTAssertEqual(model.titles.first { $0.id == title.id }?.protected, true)
    }

    /// A television's silence stops the run at that row, saying which device, and is not sent again. The recorder
    /// has nothing to answer for: its list is not read again.
    func testATelevisionsSilenceStopsARunAndIsNamed() async throws {
        let home = try await atHome()
        let model = home.model
        let chosen = [try tvRow(model), try tvRow(model, 2)]
        let reads = await home.recorder.asked("X_GetTitleList")

        await home.door.hold(only: "deleteContent")
        XCTAssertTrue(model.startBulk(.delete, over: chosen))
        try await until("the delete was never sent") { await home.door.isHolding }
        await home.television.goSilent()
        await home.door.letGo()
        try await until("the job never ended") { model.job?.finished == true }

        XCTAssertEqual(model.job?.outcome, "0 件を削除したところで、テレビの応答がなくなったため中止しました")
        XCTAssertEqual(model.problem(for: .tv), TVDriver.mayHaveArrived)
        XCTAssertTrue(model.titlesLoaded, "the television's silence was taken for the recorder's")
        expectEqual(await home.recorder.asked("X_GetTitleList"), reads)
        expectEqual(await home.television.calls.filter { $0.hasPrefix("deleteContent") }.count, 1)
    }

    /// A television's silence says nothing of the recorder: what the run deleted there has its free space read as
    /// the run ends, so that the title bar's 残り is not left as it was.
    func testAStopOnOneDeviceLeavesTheOthersFreeSpaceToBeRead() async throws {
        let home = try await atHome()
        let model = home.model
        let title = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })
        await home.door.hold(only: "deleteContent")

        XCTAssertTrue(model.startBulk(.delete, over: [title, try tvRow(model)]))
        try await until("the delete was never sent") { await home.door.isHolding }
        let before = await home.recorder.asked("X_HDLnkGetRecordDestinationInfo")
        await home.television.goSilent()
        await home.door.letGo()
        try await until("the job never ended") { model.job?.finished == true }

        XCTAssertEqual(model.job?.stoppedOn, .tv)
        expectEqual(await home.recorder.asked("X_HDLnkGetRecordDestinationInfo"), before + 1,
                    "the recorder's free space was left as it was before its delete")
    }

    /// A run that cannot begin on the television says why, and asks nothing of either.
    func testARunThatCannotBeginOnTheTelevisionSaysWhy() async throws {
        let home = try await atHome()
        let model = home.model
        let title = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })
        let row = try tvRow(model)
        await home.television.goSilent()
        await model.loadTVTitles()
        XCTAssertFalse(model.tvDriver?.canBeAsked ?? true)
        let before = await home.recorder.asked("X_DeleteTitle")

        XCTAssertTrue(model.startBulk(.delete, over: [title, row]))

        XCTAssertEqual(model.job?.finished, true)
        XCTAssertEqual(model.job?.stopped, .said(TVDriver.notConnected))
        XCTAssertEqual(model.job?.stoppedOn, .tv)
        expectEqual(await home.recorder.asked("X_DeleteTitle"), before)
    }

    /// A connect a job held off is dropped with the app left, as the recorder's is: made as the job ends in the
    /// background, it would meet silence, and be given up on.
    func testAConnectAJobHeldOffGoesWithTheAppLeft() async throws {
        let home = try await atHome()
        let model = home.model
        let attached = model.tv?.session.timesAttached
        await home.door.hold(only: "deleteContent")
        XCTAssertTrue(model.startBulk(.delete, over: [try tvRow(model)]))
        try await until("the delete was never sent") { await home.door.isHolding }
        await model.tv?.connect()

        model.wentToBackground()
        await home.door.letGo()
        try await until("the job never ended") { model.job?.finished == true && model.tv?.session.connecting == false }
        for _ in 0..<10 { await Task.yield() }

        XCTAssertEqual(model.tv?.session.timesAttached, attached, "a connect was made with the app away")
        await model.returnedToForeground()
    }

    /// Two connects a job held off are made side by side as it ends: a recorder that does not answer holds nothing
    /// of the television's.
    func testTheConnectsAJobHeldOffAreMadeSideBySide() async throws {
        let home = try await atHome()
        let model = home.model
        let title = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })
        let attached = model.tv?.session.timesAttached
        await home.door.hold(only: "deleteContent")
        XCTAssertTrue(model.startBulk(.delete, over: [title, try tvRow(model)]))
        try await until("the delete was never sent") { await home.door.isHolding }
        await model.connect()
        await model.tv?.connect()
        await home.recorder.hold(only: "description.xml")

        await home.door.letGo()
        try await until("the television's connect waited for the recorder's") {
            model.tv?.session.timesAttached == attached.map { $0 + 1 }
        }
        await home.recorder.letGo()
        try await untilIdle(model)
    }

    /// While a job holds its rows a connect to the television is owed, and made as the job ends. One of the
    /// recorder's alone holds nothing of the television's.
    func testAJobOverItsRowsHoldsOffAConnectToTheTelevision() async throws {
        let home = try await atHome()
        let model = home.model
        let row = try tvRow(model)
        await home.door.hold(only: "deleteContent")

        XCTAssertTrue(model.startBulk(.delete, over: [row]))
        try await until("the delete was never sent") { await home.door.isHolding }
        XCTAssertEqual(model.tvHost?.holdsOffConnect, true)
        let attached = model.tv?.session.timesAttached
        await model.tv?.connect()
        XCTAssertEqual(model.tv?.session.timesAttached, attached, "a connect went beside the job")

        await home.door.letGo()
        try await until("the job never ended") { model.job?.finished == true }
        XCTAssertEqual(model.tvHost?.holdsOffConnect, false)
        try await until("the connect owed was not made") { model.tv?.session.timesAttached == attached.map { $0 + 1 } }

        let title = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })
        await home.recorder.hold(only: "X_DeleteTitle")
        XCTAssertTrue(model.startBulk(.delete, over: [title]))
        XCTAssertEqual(model.tvHost?.holdsOffConnect, false, "the recorder's job held the television's connect")
        await home.recorder.letGo()
        try await until("the job never ended") { model.job?.finished == true }
    }

    /// A run holds what it walks and no more: a run of the television's rows alone leaves the recorder's rows, its
    /// pull-down and its connect as they were, and a run of the recorder's alone the television's. One of both holds
    /// both. 削除する under a recording's question is held as the row's other buttons are.
    func testARunHoldsOnlyTheDevicesItHasRowsOf() async throws {
        let home = try await atHome()
        let model = home.model
        let onTV = try tvRow(model)
        let onTheRecorder = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })
        let storageReads = await home.television.calls.filter { $0.hasPrefix("getStorageList") }.count

        await home.door.hold(only: "deleteContent")
        XCTAssertTrue(model.startBulk(.delete, over: [onTV]))
        try await until("the delete was never sent") { await home.door.isHolding }
        XCTAssertFalse(model.canAlter(onTV), "its own rows were not held")
        XCTAssertTrue(model.canAlter(onTheRecorder), "a run of the television's rows held the recorder's")
        XCTAssertEqual(deleteAsked(onTV, model)?.action?.held, true, "削除する was not held")
        XCTAssertEqual(deleteAsked(onTheRecorder, model)?.action?.held, false,
                       "a run of the television's rows held 削除する on the recorder's")
        XCTAssertFalse(model.recorderHost.holdsOffConnect, "and the recorder's connect")
        let reads = await home.recorder.asked("X_GetTitleList")
        await model.pullDownTitles()
        expectTrue(await home.recorder.asked("X_GetTitleList") > reads, "and the recorder's pull-down")
        await home.door.letGo()
        try await until("the job never ended") { model.job?.finished == true }
        // The television's line is down once the list it reads as the run ends is in.
        try await untilTheListIsReadAfterTheRun(home, storageReads: storageReads)

        await home.recorder.hold(only: "X_DeleteTitle")
        XCTAssertTrue(model.startBulk(.delete, over: [onTheRecorder]))
        try await until("the delete was never sent") { await home.recorder.asked("X_DeleteTitle") > 0 }
        XCTAssertTrue(model.canAlter(try tvRow(model, 2)), "a run of the recorder's rows held the television's")
        XCTAssertFalse(model.recorderHost.canAlterARecording, "its own rows were not held")
        XCTAssertEqual(deleteAsked(try tvRow(model, 2), model)?.action?.held, false,
                       "a run of the recorder's rows held 削除する on the television's")
        XCTAssertEqual(deleteAsked(onTheRecorder, model)?.action?.held, true, "削除する was not held")
        let tvReads = await home.television.calls.filter { $0.hasPrefix("getContentList") }.count
        await model.pullDownTitles()
        expectTrue(await home.television.calls.filter { $0.hasPrefix("getContentList") }.count > tvReads,
                   "and the television's pull-down")
        await home.recorder.letGo()
        try await until("the job never ended") { model.job?.finished == true }
    }

    /// What the recorder is doing is nothing to a run of the television's rows alone, which starts; a run with a row
    /// of the recorder's among them is held as it always was, and an empty one goes by the recorder's conditions.
    func testTheRowsChosenSayWhoseConditionsAreAsked() async throws {
        let home = try await atHome()
        let model = home.model
        let onTV = try tvRow(model)
        let onTheRecorder = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })

        await home.recorder.hold(only: "X_GetTitleList")
        let reading = Task { await model.recorderHost.loadTitles(force: true) }
        try await until("the recorder was never busy") { model.isBusy }

        XCTAssertFalse(model.canStartARun)
        XCTAssertTrue(model.canStartARun(over: [onTV]), "the recorder's work held a run of the television's rows")
        XCTAssertFalse(model.canStartARun(over: [onTV, onTheRecorder]))
        XCTAssertFalse(model.canStartARun(over: []))
        XCTAssertFalse(model.startBulk(.delete, over: [onTV, onTheRecorder]))
        XCTAssertNil(model.job, "a run with a row of the recorder's started beside its work")

        XCTAssertTrue(model.startBulk(.protecting(true), over: [onTV]))
        try await until("the job never ended") { model.job?.finished == true }
        XCTAssertEqual(try tvRow(model).protected, true)

        await home.recorder.letGo()
        await reading.value
    }

    // MARK: - that it is still the same recording

    /// A uri that now names another recording is sent nothing, the sheet is told why, and the list is read again,
    /// which shows the one it names. So for a row the list does not hold, which is not said to be deleted.
    func testAWriteByAUriThatNoLongerNamesTheRowIsNotSent() async throws {
        let home = try await atHome()
        let model = home.model
        let row = try tvRow(model)
        await home.television.records([Self.recording(1, title: "別の番組"), Self.recording(2)])

        expectEqual(await model.delete(row), .notDone(TVDriver.titleChanged))
        expectEqual(await model.setProtected(row, true), .notDone(TVDriver.titleChanged))

        XCTAssertEqual(model.row(like: row)?.title, "別の番組", "the list was not read again")
        expectEqual(await home.television.recordings.count, 2, "another recording was deleted")
        expectEqual(await home.television.recordings.first?.protected, false, "another recording was protected")

        let second = try tvRow(model, 2)
        await home.television.leavesOutOfItsList([second.id])
        expectEqual(await model.delete(second), .notDone(TVDriver.titleNotInList))
        XCTAssertNil(model.row(like: second), "the list was not read again")
        expectEqual(await home.television.recordings.count, 2, "a row the list lacks was deleted")
    }

    /// A run left half way, the television restarted meanwhile, and the app come back to: its list is empty for the
    /// moment and the disk holds what it held. The return lets the run go on, a connect is held off by it and nothing
    /// has read the list, so what is held of the row is hours old: the run reads the list itself, and stops. The
    /// recording it would have deleted stays.
    func testARunComeBackToAfterARestartSendsNothing() async throws {
        let home = try await atHome()
        let model = home.model
        let chosen = [try tvRow(model), try tvRow(model, 2)]
        await home.door.hold(only: "deleteContent")
        XCTAssertTrue(model.startBulk(.delete, over: chosen))
        try await until("the delete was never sent") { await home.door.isHolding }
        model.wentToBackground()
        await home.door.letGo()
        try await until("the run did not stop to wait for the app") { model.jobWaitsForTheApp }
        await home.television.leavesOutOfItsList(Set(chosen.map(\.id)))
        let deletes = await home.television.calls.filter { $0.hasPrefix("deleteContent") }.count

        await model.returnedToForeground()
        try await until("the job never ended") { model.job?.finished == true }

        XCTAssertEqual(model.job?.stopped, .said(TVDriver.titleNotInList))
        XCTAssertEqual(model.job?.outcome, "1 件を削除したところで中止しました")
        expectEqual(await home.television.calls.filter { $0.hasPrefix("deleteContent") }.count, deletes)
        expectEqual(await home.television.recordings.map(\.contentID), [2])
    }

    // MARK: - a list that does not add up

    /// After a restart: no rows, the disk full. The line says so for as long as it is read again, holding none of
    /// the television's buttons, rows that come are shown as they come, and once they are all there nothing is
    /// said.
    func testAListThatMayStillBeComingIsWaitedFor() async throws {
        let rows = [Self.recording(1), Self.recording(2)]
        let home = try await atHome(rows, read: false, listWait: Self.aListThatComes)
        let model = home.model
        await home.television.leavesOutOfItsList(Set(rows.map(\.uri)))
        let idle = model.tvTitlesToWaitFor

        await model.loadTVTitles()
        XCTAssertNotEqual(model.tvTitlesToWaitFor, idle, "the tab would not begin the wait")
        XCTAssertEqual(model.tvHost?.titlesAccount, .mayStillBeComing)
        XCTAssertNil(model.tvTitlesNote)

        await home.door.hold(only: "getContentList")
        let waiting = Task { await model.waitForTVTitles() }
        try await until("the wait never began") { await home.door.isHolding }
        XCTAssertEqual(model.strip(), .busy(TVDriver.titlesComingLine))
        XCTAssertFalse(model.isBusy(for: .tv), "the wait held the television's buttons")
        await home.television.leavesOutOfItsList([rows[1].uri])
        await home.door.letGo()
        try await until("the rows that came were not shown") { model.tvHost?.titles.count == 1 }
        XCTAssertNil(model.tvTitlesNote, "a list some of whose rows came is still being waited for")
        await home.television.leavesOutOfItsList([])
        await waiting.value

        XCTAssertFalse(model.waitingForTVTitles)
        XCTAssertNil(model.strip())
        XCTAssertEqual(model.tvHost?.titles.count, 2)
        XCTAssertEqual(model.tvHost?.titlesAccount, .addsUp)
        XCTAssertNil(model.tvTitlesNote)
    }

    /// The wait is a television's line, after everything about the recorder: what the recorder has to say, and the
    /// way to reconnect to it, stay. Nor does it keep the tab from saying that the recorder is not there, which
    /// has the way to connect: rows, or the note, do that.
    func testTheWaitGivesWayToTheRecordersLines() async throws {
        let rows = [Self.recording(1)]
        let home = try await atHome(rows, read: false)
        let model = home.model
        await home.television.leavesOutOfItsList(Set(rows.map(\.uri)))
        await model.loadTVTitles()
        await home.recorder.goQuiet(for: 1000)
        await model.connect()
        try await untilGivenUp(model)
        XCTAssertFalse(model.connected)

        await home.door.hold(only: "getContentList")
        let waiting = Task { await model.waitForTVTitles() }
        try await until("the wait never began") { await home.door.isHolding }
        XCTAssertTrue(model.waitingForTVTitles)
        XCTAssertEqual(model.strip(), .recorderGaveUp, "the wait hid the recorder's 再接続")
        XCTAssertFalse(model.tvHasSomethingToShow, "the wait alone kept the tab from saying so")
        model.tvHost?.report = "送信の結果"
        XCTAssertEqual(model.strip(), .report("送信の結果", inFull: true), "the wait hid what a sending came to")
        model.closeQueueReport()

        waiting.cancel()
        await home.door.letGo()
        await waiting.value
    }

    /// With nothing above it, the wait is on the strip.
    func testTheWaitIsOnTheStripWithNothingAboveIt() async throws {
        let rows = [Self.recording(1)]
        let home = try await atHome(rows, read: false)
        let model = home.model
        await home.television.leavesOutOfItsList(Set(rows.map(\.uri)))
        await model.loadTVTitles()
        await home.door.hold(only: "getContentList")
        let waiting = Task { await model.waitForTVTitles() }
        try await until("the wait never began") { await home.door.isHolding }
        XCTAssertEqual(model.strip(), .busy(TVDriver.titlesComingLine))
        waiting.cancel()
        await home.door.letGo()
        await waiting.value
    }

    /// A wait a failed read ended leaves a disk that holds something and no rows: the empty list still says that they
    /// are on their way and not that there are none. Of the television's rows only: narrowed to the recorder's disk
    /// it says what that list says.
    func testAnEmptyListGoesByWhatTheLastReadSaid() async throws {
        let rows = [Self.recording(1)]
        let home = try await atHome(rows, read: false)
        let model = home.model
        XCTAssertFalse(model.tvTitlesStillComing)
        await home.television.leavesOutOfItsList(Set(rows.map(\.uri)))
        await model.loadTVTitles()
        await home.television.goSilent()

        await model.waitForTVTitles()

        XCTAssertFalse(model.waitingForTVTitles)
        XCTAssertTrue(model.tvTitlesStillComing, "the list would say that there are no recordings")
        XCTAssertEqual(model.noRecordingsSays, .init("読み込み中", "テレビの録画を読み込んでいます"))
        model.titleDestination = RecorderDisk.internalID
        XCTAssertFalse(model.tvTitlesStillComing)
        XCTAssertEqual(model.noRecordingsSays, .init("録画された番組はありません"))
    }

    /// Nothing is read with the app away: the wait's task ends as the app is left, and begins again on the return.
    func testTheWaitGoesWithTheAppLeft() async throws {
        let rows = [Self.recording(1)]
        let home = try await atHome(rows, read: false)
        let model = home.model
        await home.television.leavesOutOfItsList(Set(rows.map(\.uri)))
        await model.loadTVTitles()
        let inFront = model.tvTitlesToWaitFor

        model.wentToBackground()
        XCTAssertNotEqual(model.tvTitlesToWaitFor, inFront, "the wait's task was not told the app was left")
        let reads = await home.television.calls.count
        try await within(10, "the wait went on with the app away") { await model.waitForTVTitles() }
        expectEqual(await home.television.calls.count, reads, "asked with the app away")

        await model.returnedToForeground()
        XCTAssertEqual(model.tvTitlesToWaitFor, inFront, "the wait's task was not told the app was back")
    }

    /// Still short once the wait is over, the note is said, under the list: of the television's rows, so not of a
    /// list narrowed to the recorder's disk. Not an error: nothing is on the strip or on either device's line.
    func testAListThatNeverComesHasItsNote() async throws {
        let home = try await atHome(read: false)
        let model = home.model
        await home.television.leavesOutOfItsList(Set([Self.recording(1).uri, Self.recording(2).uri]))
        await model.loadTVTitles()

        await model.waitForTVTitles()

        XCTAssertEqual(model.tvTitlesNote, TVDriver.titlesMissing)
        XCTAssertEqual(TVDriver.titlesMissing.asABody,
                       "テレビには、ここに出ていない録画があります。テレビで再生すると出ることがあります。")
        XCTAssertNil(model.strip())
        XCTAssertNil(model.problem(for: .tv))
        model.titleDestination = RecorderDisk.internalID
        XCTAssertNil(model.tvTitlesNote)
        model.titleDestination = TVDriver.recordsTo
        XCTAssertEqual(model.tvTitlesNote, TVDriver.titlesMissing)
    }

    /// Rows, and their sum short by more than the margin: the note at once, with no waiting.
    func testRowsShortOfTheDiskHaveTheNoteAtOnce() async throws {
        let home = try await atHome(read: false)
        await home.television.leavesOutOfItsList([Self.recording(2).uri])
        await home.model.loadTVTitles()
        XCTAssertEqual(home.model.tvHost?.titlesAccount, .someAreMissing)
        XCTAssertEqual(home.model.tvTitlesNote, TVDriver.titlesMissing)
    }

    /// A list that adds up, and an empty disk, say nothing, a row being recorded with no comparison made.
    func testNothingIsSaidOfAListThatAddsUp() async throws {
        let home = try await atHome([], read: true)
        XCTAssertNil(home.model.tvTitlesNote)
        XCTAssertEqual(home.model.tvHost?.titlesAccount, .addsUp)

        let recording = try await atHome([Self.recording(1, recording: true)], read: true)
        XCTAssertEqual(recording.model.tvHost?.titlesAccount, .addsUp)
    }

    // MARK: - a home with no television

    /// Nothing changes where there is none: the list, the filter, the title bar and the sentences are the
    /// recorder's, nothing is said of a television, and pulling down asks the recorder what it always did.
    func testAHomeWithNoTelevisionIsAsItWas() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        let model = bench.model(recorder: recorder)
        await model.start()
        try await untilConnected(model)
        await model.loadTitles()

        XCTAssertNil(model.tv)
        XCTAssertEqual(model.allTitles, model.titles)
        XCTAssertEqual(model.titleDestinations, [], "a filter of one place")
        XCTAssertNil(model.shownDestination)
        XCTAssertEqual(model.shownFreeBytes, model.storage?.free)
        XCTAssertNil(model.tvTitlesNote)
        XCTAssertFalse(model.waitingForTVTitles)
        XCTAssertFalse(model.tvTitlesStillComing)
        XCTAssertFalse(model.tvHasSomethingToShow, "rows held of a recorder that is away would be shown")
        XCTAssertEqual(model.tvTitlesToRead, "0-0")
        let row = try XCTUnwrap(model.titles.first { !$0.recording && !$0.protected })
        XCTAssertNil(model.diskShown(row))
        XCTAssertEqual(model.channelName(for: row), model.channelNames["\(row.broadcastingType)-\(row.serviceID)"] ?? "")
        XCTAssertTrue(AppModel.deleteMessage(row).hasSuffix("\nレコーダーから削除され、元に戻せません。"))
        XCTAssertEqual(model.canAlter(row), model.recorderHost.canAlterARecording)

        let before = await recorder.heard.count
        await model.pullDownTitles()
        let pulled = await recorder.heard(since: before)
        await model.refreshTitles()
        let alone = await recorder.heard(since: before + pulled.count)
        XCTAssertEqual(pulled, alone, "a pull-down asks what a read of the recorder's list asks")

        XCTAssertTrue(model.startBulk(.delete, over: [row]))
        try await until("the job never ended") { model.job?.finished == true }
        XCTAssertEqual(model.job?.outcome, "1 件を削除しました")
        XCTAssertEqual(model.job?.devices, [.recorder])
    }

    /// With a USB disk and no television the filter is the two disks, as it was.
    func testAHomeWithAUSBDiskAndNoTelevisionHasItsTwoDisks() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        await recorder.answer("X_GetMediaInfo", with: .result(USBSlot.answer()), times: 1000)
        let model = bench.model(recorder: recorder)
        await model.start()
        try await untilConnected(model)

        XCTAssertEqual(model.titleDestinations.map(\.destination), model.diskChoices.map(\.destination))
        XCTAssertEqual(model.titleDestinations.map(\.label),
                       model.diskChoices.map { RecorderDisk.label($0.destination, named: $0.name) })
        XCTAssertEqual(model.titleDestinationLabel(RecorderDisk.usbID), model.diskLabel(RecorderDisk.usbID))
    }

    // MARK: - the demo's television

    /// The demo's television holds invented recordings, a real one's shape, on a disk that adds up.
    func testTheDemosTelevisionHasRecordingsThatAddUp() async throws {
        let television = DemoLineUp.television()
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "c", cookie: "kept"))
        await television.knows("c", cookie: "kept")
        let client = ScalarClient(host: DemoTV.host, transport: television, credentials: credentials)
        let disk = try await client.storage()
        let storage = try XCTUnwrap(disk)
        let recordings = await television.recordings
        XCTAssertEqual(recordings.count, 4)
        let used = try XCTUnwrap(storage.totalMB) - (try XCTUnwrap(storage.freeMB))
        XCTAssertEqual(used - recordings.reduce(0) { $0 + $1.sizeMB }, 600, "its disk does not add up")
    }
}
