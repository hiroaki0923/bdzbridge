import XCTest

/// A label that holds each of these words, wherever it has them.
private func labelContains(_ words: String...) -> NSPredicate {
    NSCompoundPredicate(andPredicateWithSubpredicates: words.map { NSPredicate(format: "label CONTAINS %@", $0) })
}

/// The demo is offered to people who have no recorder, and it has to leave nothing behind for the ones who
/// then go and set a real one up. That is the promise worth a test: the invented guide lives in its own
/// database, ending the demo deletes it and puts the previous recorder back, and choosing a recorder from
/// inside the demo ends it too and keeps the one chosen. Its invented guide is also what a screen that needs
/// a guide is tried against, as the search by a name in the cast, the channel settings and the guide's list
/// at a large text size are below, and its reservations and recordings what the sheets opened from them are.
/// Its invented television, which the reader adds from the demo's search, is what the television's screens are
/// tried against, and it has to go with the demo as well.
final class DemoModeTests: XCTestCase {
    private static let demoHost = "192.0.2.63"
    private static let demoMac = "f8:4e:17:00:00:00"
    private static let demoTVHost = "192.0.2.64"

    override func setUp() {
        continueAfterFailure = false
    }

    /// A test turned to landscape leaves the iPad as the others expect it.
    override func tearDown() {
        if onAnIPad { XCUIDevice.shared.orientation = .portrait }
        super.tearDown()
    }

    func testTheDemoFillsTheAppAndEndingItLeavesNothingBehind() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        // The recorder's page, once seen in the demo, shows its address and its MAC, which have to go with it.
        openThePage(app, of: "recorder")
        let address = addressField(app)
        XCTAssertTrue(address.waitForExistence(timeout: 10), "the recorder's page had no address field")
        XCTAssertEqual(address.value as? String, Self.demoHost)
        app.tab(.guide).tap()

        endTheDemo(app)

        // Back to a first launch: no recorder, and none of the invented programmes left in the cache.
        XCTAssertTrue(app.staticTexts["レコーダーが追加されていません"].waitForExistence(timeout: 30),
                      "ending the demo did not put the app back")
        XCTAssertFalse(demoStrip(app).exists, "the demo strip stayed after the demo ended")

        openThePage(app, of: "recorder")
        XCTAssertTrue(address.waitForExistence(timeout: 10), "the recorder's page had no address field")
        XCTAssertNotEqual(address.value as? String, Self.demoHost, "the settings kept the demo's address")
        XCTAssertNotEqual(macField(app).value as? String, Self.demoMac, "the settings kept the demo's MAC")
    }

    /// Trying the demo and then setting up the real recorder is the way most people arrive. Choosing one used
    /// to go through the invented recorder, which said it had connected, and ending the demo then put back
    /// the recorder from before it -- none -- so the one chosen was lost.
    ///
    /// The address chosen is this device's own loopback, where nothing listens on the recorder's port: the
    /// connect is refused at once and nothing leaves the machine. `-recorderMac ""` leaves the app with no
    /// MAC once the demo is over, so no magic packet is sent either.
    func testChoosingARecorderInTheDemoEndsItAndKeepsTheChoice() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        openThePage(app, of: "recorder")
        let address = addressField(app)
        XCTAssertTrue(address.waitForExistence(timeout: 10), "the recorder's page had no address field")
        // At the far end, where a right-aligned field puts the cursor after the text.
        address.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let typed = address.value as? String ?? ""
        address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: typed.count + 4))
        // The return key puts the keyboard away, which otherwise covers the tab bar.
        address.typeText("127.0.0.1\n")

        let connect = app.buttons["このアドレスに接続"]
        XCTAssertTrue(connect.waitForExistence(timeout: 10), "the recorder's page did not offer to connect")
        connect.tap()

        // Over as soon as the recorder is chosen, and the address chosen is the one kept. The demo's button is on the
        // settings screen, further down its form than the screen reaches.
        openTheSettings(app)
        let tryDemo = app.buttons["サンプルデータで試す"]
        scroll(app, to: tryDemo)
        XCTAssertTrue(tryDemo.exists, "choosing a recorder did not end the demo")
        openThePage(app, of: "recorder")
        XCTAssertTrue(address.waitForExistence(timeout: 10), "the recorder's page had no address field")
        XCTAssertEqual(address.value as? String, "127.0.0.1", "the address chosen was not kept")

        // Nothing answers there, and the app says so rather than showing the demo as connected.
        app.tab(.guide).tap()
        XCTAssertTrue(app.staticTexts["レコーダーの応答がありません"].waitForExistence(timeout: 30),
                      "the app did not say it could not reach the recorder chosen")
        XCTAssertFalse(demoStrip(app).exists, "the demo strip stayed after a recorder was chosen")
        XCTAssertFalse(app.staticTexts["レコーダーが追加されていません"].exists,
                       "the recorder chosen was forgotten")
    }

    /// A name in the cast is only in a programme's details, which the guide's search now reads. The demo's
    /// dramas list an invented cast there, so searching for one of the names finds them, and a result found
    /// that way says so on its row, since neither its title nor its description would.
    func testSearchingTheGuideByANameInTheCastSaysWhereItWasFound() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        app.tab(.search).tap()
        let field = openTheSearch(app)
        field.typeText("みほん花子")

        let detail = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "詳細：")).firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 20), "no result said it was found in the details")
        XCTAssertTrue(detail.label.contains("出演　サンプル太郎、みほん花子"), "the snippet was \(detail.label)")

        endTheDemo(app)
    }

    /// What the search finds is of every day, where the guide's list is of one day and the reservations' list is under
    /// the days' headings, so a row found says its day: a programme's above its time, in the column beside its title,
    /// and a reservation's before its time. The demo's weekly drama is in the guide on more than one day, and reserved.
    func testWhatTheSearchFindsSaysItsDay() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        app.tab(.search).tap()
        let field = openTheSearch(app)
        // The return key puts the keyboard away, which otherwise covers the results.
        field.typeText("ひかりの街\n")

        let title = app.staticTexts.matching(labelContains("ひかりの街")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 20), "the search found no programme")
        let day = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "\\d{1,2}/\\d{1,2}\\(.\\)")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 10), "a programme found did not say its day")
        XCTAssertLessThanOrEqual(day.frame.maxX, title.frame.minX, "the day was not in the column beside the title")

        let reservations = app.segmentedControls.buttons["予約"]
        XCTAssertTrue(reservations.waitForExistence(timeout: 10), "the search offered no 予約")
        reservations.tap()
        let when = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@",
                                                        "\\d{1,2}/\\d{1,2}\\(.\\) \\d{2}:\\d{2}\\s.*")).firstMatch
        XCTAssertTrue(when.waitForExistence(timeout: 20), "a reservation found did not say its day")

        clearTheSearchOnAnIPad(app)
        endTheDemo(app)
    }

    /// The guide's genre in the search. Its bar is there before the field is tapped, below the strip, saying that every
    /// programme is looked through; a genre picked with no words lists its programmes with how many there are; and the
    /// list's end reads the next of its pages, until all of them are listed. The pages are short here (`-searchPage`),
    /// no genre of the demo's guide being longer than one of the app's.
    func testAGenreAloneListsItsProgrammesAndTheListsEndReadsOn() {
        let app = launchWithoutARecorder(also: ["-searchPage", "20"])
        startTheDemo(app)

        app.tab(.search).tap()
        let genre = app.buttons["番組表のジャンル"]
        XCTAssertTrue(genre.waitForExistence(timeout: 20), "the search offered no genre")
        XCTAssertEqual(genre.value as? String, "すべて")
        // By its frame: a press of a button the strip covers is taken all the same.
        XCTAssertTrue(isBelowTheStrip(app, genre), "the genre's bar was under the strip: \(genre.frame)")
        genre.tap()
        let news = app.buttons["ニュース／報道"]
        XCTAssertTrue(news.waitForExistence(timeout: 10), "the genre's menu had no news")
        news.tap()

        let count = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "番組表 [0-9,]+ 件")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 20), "a genre alone listed nothing")
        XCTAssertGreaterThan(Int(count.label.filter(\.isNumber)) ?? 0, 40,
                             "set up wrong: the demo's news is not three of these pages")
        XCTAssertEqual(genre.value as? String, "ニュース／報道")

        // Down the list until it moves no more. While a page is still to come the list ends with the wheel that asks
        // for it, so a list that ends with no wheel has had every page read.
        let wheel = app.activityIndicators["search-reading-on"]
        var before: [String] = []
        for _ in 0..<40 {
            app.swipeUp(velocity: .fast)
            let now = app.staticTexts.allElementsBoundByIndex.map { $0.label }
            if now == before, !wheel.exists { break }
            before = now
        }
        XCTAssertFalse(wheel.exists, "the list's end did not read on")

        genre.tap()
        let every = app.buttons["すべて"]
        XCTAssertTrue(every.waitForExistence(timeout: 10), "the genre's menu had no way back to every programme")
        every.tap()
        XCTAssertTrue(app.staticTexts.matching(labelContains("ジャンルを選んで探すこと")).firstMatch
            .waitForExistence(timeout: 10), "with no genre and no words the screen did not say what it is for")

        endTheDemo(app)
    }

    /// The strip stands above a list and covers nothing of it: the programme on the air the guide's list opens at, the
    /// first of the recordings, the day the reservations begin with and the first programme the search found are below
    /// it as each list opens. An iPhone under iOS 26 and later drew a strip put outside the list's column over them,
    /// the list there taking no inset from it.
    func testTheStripCoversNothingOfAList() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        // The guide's list opens at the first programme still on the air, the first row there to say so.
        let onAir = app.collectionViews.firstMatch.cells.containing(labelContains("放送中")).firstMatch
        XCTAssertTrue(onAir.waitForExistence(timeout: 20), "the guide listed nothing on the air")
        XCTAssertGreaterThanOrEqual(onAir.frame.minY, app.buttons["終了"].frame.maxY,
                                    "the guide's list opened with the programme on the air under the strip")

        app.tab(.recordings).tap()
        XCTAssertTrue(beginsBelowTheStrip(app), "the recordings began under the strip")
        app.tab(.reservations).tap()
        XCTAssertTrue(beginsBelowTheStrip(app), "the reservations began under the strip")
        app.tab(.search).tap()
        let field = openTheSearch(app)
        // The return key puts the keyboard away, which otherwise covers the results.
        field.typeText("サンプル\n")
        XCTAssertTrue(beginsBelowTheStrip(app), "what the search found began under the strip")

        clearTheSearchOnAnIPad(app)
        endTheDemo(app)
    }

    /// The line at the foot of the reservations' list lifts the remote's button and covers nothing of it. Under iOS 26
    /// and later a line put outside the list's column was drawn over the button's lower half, the button there taking
    /// nothing from it.
    func testTheLineAtTheReservationsFootLiftsTheRemotesButton() {
        // With no demo left on, and then with a recorder that never answers, at the simulator's own address: the line
        // is up for as long as the app tries it, and after it has given up.
        launchWithoutARecorder().terminate()
        let app = XCUIApplication()
        app.launchArguments = ["-recorderHost", "127.0.0.1", "-recorderMac", "", "-tvHost", "", "-tvMac", "",
                               "-startTab", "reservations"] + ScreenshotTests.pinned
        app.launch()

        let line = app.descendants(matching: .any).matching(identifier: "reservations-line").firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 30), "the reservations' screen said nothing at its foot")
        let button = remoteButton(app)
        XCTAssertTrue(button.waitForExistence(timeout: 10), "the reservations' screen had no remote's button")
        XCTAssertLessThanOrEqual(button.frame.maxY, line.frame.minY,
                                 "the line at the foot, at \(line.frame), was over the remote's button, at \(button.frame)")
        app.terminate()
    }

    /// Channels are hidden from the settings, and the guide follows at once. A list narrowed to the channel
    /// hidden goes back to every channel rather than staying empty with nothing to say why, and a switch of
    /// broadcasting type lets go of the channel as well. The demo has no CS guide, and the guide says so
    /// rather than pointing at the refresh button.
    func testHidingAChannelTakesItOutOfTheGuide() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        // The list narrowed to the channel about to be hidden.
        guideMenu(app, "地デジ").tap()
        let narrowTo = app.buttons["サンプル教育"]
        XCTAssertTrue(narrowTo.waitForExistence(timeout: 10), "the channel menu did not list the channel")
        narrowTo.tap()
        XCTAssertTrue(guideMenu(app, "サンプル教育").waitForExistence(timeout: 10), "the list was not narrowed")

        app.tab(.settings).tap()
        let arrange = app.buttons["チャンネルの表示と並び順"]
        scroll(app, to: arrange)
        XCTAssertTrue(arrange.exists, "the settings did not offer the channels")
        arrange.tap()
        let channel = app.switches["サンプル教育"]
        XCTAssertTrue(channel.waitForExistence(timeout: 10), "the channel was not listed")
        XCTAssertEqual(channel.value as? String, "1", "the channel started hidden")
        channel.switches.firstMatch.tap()
        let hidden = expectation(for: NSPredicate(format: "value == '0'"), evaluatedWith: channel)
        wait(for: [hidden], timeout: 10)

        // Gone from the guide, and the list is no longer narrowed to it.
        app.tab(.guide).tap()
        XCTAssertTrue(guideMenu(app, "地デジ").waitForExistence(timeout: 10),
                      "the list stayed narrowed to a hidden channel")
        XCTAssertTrue(channelLine(app, "サンプルテレビ").waitForExistence(timeout: 10), "the guide went empty")
        XCTAssertFalse(channelLine(app, "サンプル教育").exists, "the hidden channel was still in the guide")

        // Back, and the reset brings it back.
        app.tab(.settings).tap()
        let reset = app.buttons["レコーダーの順に戻して、すべて表示"]
        XCTAssertTrue(reset.waitForExistence(timeout: 10), "the channels screen had no reset")
        reset.tap()
        let confirm = app.buttons["レコーダーの順に戻す"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "the reset did not ask first")
        confirm.tap()
        let shown = expectation(for: NSPredicate(format: "value == '1'"), evaluatedWith: channel)
        wait(for: [shown], timeout: 10)

        // A channel chosen on one broadcasting type is let go on another, and the demo's missing CS is said.
        app.tab(.guide).tap()
        guideMenu(app, "地デジ").tap()
        XCTAssertTrue(narrowTo.waitForExistence(timeout: 10), "the channel menu did not list the channel again")
        narrowTo.tap()
        guideMenu(app, "サンプル教育").tap()
        let cs = app.buttons["CS"]
        XCTAssertTrue(cs.waitForExistence(timeout: 10), "the menu did not offer CS")
        cs.tap()
        XCTAssertTrue(guideMenu(app, "CS").waitForExistence(timeout: 10), "the channel was kept on CS")
        XCTAssertTrue(app.staticTexts["CS の番組表はありません"].waitForExistence(timeout: 10),
                      "the empty CS guide did not say the demo has none")

        endTheDemo(app)
    }

    /// At an accessibility text size the guide's list puts the time above the title: a time column wide enough
    /// for the time left the title a few characters a line. And the channel's line under the title is one
    /// text, which wraps across the row, where it was a row of views each squeezed into a column of its own.
    func testTheGuideListStacksAtAnAccessibilityTextSize() {
        let app = launchWithoutARecorder(textSize: "UICTContentSizeCategoryAccessibilityL")
        startTheDemo(app)

        let line = channelLine(app, "サンプルテレビ")
        XCTAssertTrue(line.waitForExistence(timeout: 20), "the guide showed no programme on the channel")
        let time = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "\\d{1,2}:\\d{2}\\s+\\d+分"))
            .firstMatch
        XCTAssertTrue(time.exists, "the time and the length were not one line of their own")
        XCTAssertEqual(time.frame.minX, line.frame.minX, accuracy: 2, "the time was still in a column beside the title")
        if onAnIPad {
            // An iPad's row is wide enough for the whole line, which is then one line, as the time's is, and only as
            // wide as its words.
            XCTAssertLessThan(line.frame.height, time.frame.height * 1.5, "the channel's line was squeezed into a column")
        } else {
            XCTAssertGreaterThan(line.frame.width, app.windows.firstMatch.frame.width * 0.4,
                                 "the channel's line was squeezed into a column")
        }

        endTheDemo(app)
    }

    /// The recorder marks a reservation 重複 without saying what with, and its sheet now names the
    /// reservations at the same hours. The demo's おまかせ reservations carry the recorder's own creator id,
    /// so the list marks them, and deleting is called 削除 on the sheet as it is in the list.
    func testAReservationMarkedAsClashingNamesTheOnesAtTheSameTime() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        app.tab(.reservations).tap()
        XCTAssertTrue(app.staticTexts["おまかせ"].waitForExistence(timeout: 20),
                      "the recorder's own reservations were not marked おまかせ")
        let clashing = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "ひなたスポーツ特集"))
            .firstMatch
        scroll(app, to: clashing)
        clashing.tap()

        XCTAssertTrue(app.staticTexts["時間が重なる予約"].waitForExistence(timeout: 10),
                      "the sheet did not list the reservations at the same time")
        let named = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@",
                                                         "サンプル放送　みほんスポーツ中継「サンプルリーグ」"))
        XCTAssertTrue(named.firstMatch.exists, "the reservation at the same time was not named")
        let delete = app.buttons["予約を削除"]
        scroll(app, to: delete)
        XCTAssertTrue(delete.exists, "the sheet did not offer 予約を削除")

        app.buttons["閉じる"].firstMatch.tap()
        endTheDemo(app)
    }

    /// An episode opened from a programme's recordings comes up over them, and closing it goes back to them
    /// rather than to the list of programmes, where the programme had to be found again for the next one.
    func testAnEpisodeOpensOverItsProgrammeAndClosesBackToIt() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        app.tab(.recordings).tap()
        let mode = app.buttons["表示を変える"]
        XCTAssertTrue(mode.waitForExistence(timeout: 20), "the recordings screen had no display menu")
        mode.tap()
        let groups = app.buttons["まとめ"]
        XCTAssertTrue(groups.waitForExistence(timeout: 10), "the menu did not offer まとめ")
        groups.tap()

        let programme = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "ひかりの街")).firstMatch
        XCTAssertTrue(programme.waitForExistence(timeout: 20), "the programmes did not list the drama")
        programme.tap()
        let select = app.buttons["選択"]
        XCTAssertTrue(select.waitForExistence(timeout: 10), "the programme's sheet did not open")

        let episode = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "第４話")).firstMatch
        XCTAssertTrue(episode.waitForExistence(timeout: 10), "the programme's sheet did not list the episode")
        episode.tap()
        let recording = app.navigationBars["録画"]
        XCTAssertTrue(recording.waitForExistence(timeout: 10), "the episode did not open")
        recording.buttons["閉じる"].tap()

        XCTAssertTrue(select.waitForExistence(timeout: 10), "closing the episode closed its programme too")
        XCTAssertTrue(episode.exists, "the programme's episodes were gone")

        app.buttons["閉じる"].firstMatch.tap()
        endTheDemo(app)
    }

    /// The demo's recorder has a USB disk, and its recordings are in the one list, the disk named on their rows
    /// and on their sheets. The filter menu narrows the list to the disk, and the title bar's free space and the
    /// count under it follow; すべて puts both back.
    func testTheRecordingsOfTheUSBDiskAreInTheOneList() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        app.tab(.recordings).tap()
        // The flat list, whichever way the last test left this kept choice.
        let mode = app.buttons["表示を変える"]
        XCTAssertTrue(mode.waitForExistence(timeout: 20), "the recordings screen had no display menu")
        mode.tap()
        let flat = app.buttons["一覧"]
        XCTAssertTrue(flat.waitForExistence(timeout: 10), "the menu did not offer 一覧")
        flat.tap()
        let filter = app.buttons["録画先・ジャンル・並び順・視聴状態で絞り込む"]
        XCTAssertTrue(filter.waitForExistence(timeout: 20), "the recordings screen offered no choice of disk")
        let everything = app.staticTexts["27 件"]
        XCTAssertTrue(everything.waitForExistence(timeout: 20), "the list was not both disks': \(app.debugDescription)")
        let free = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "残り")).firstMatch
        let internalFree = free.label

        filter.tap()
        let disk = app.buttons["サンプルディスク"]
        XCTAssertTrue(disk.waitForExistence(timeout: 10), "the menu did not offer the disk by its name")
        disk.tap()
        XCTAssertTrue(app.staticTexts["サンプルディスク · 5 件"].waitForExistence(timeout: 10),
                      "the list was not narrowed to the disk")
        XCTAssertNotEqual(free.label, internalFree, "the free space did not follow the disk")

        let row = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "BS名画サンプル")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the list did not hold the disk's recording")
        row.tap()
        let sheet = opened(app, "録画")
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "the recording did not open")
        XCTAssertTrue(app.staticTexts["録画先"].waitForExistence(timeout: 10), "the sheet did not name the disk")
        closeOf(app, "録画").tap()

        filter.tap()
        let all = app.buttons["すべて"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 10), "the menu offered no way back")
        all.tap()
        XCTAssertTrue(everything.waitForExistence(timeout: 10), "すべて did not put the list back")
        XCTAssertEqual(free.label, internalFree, "the free space did not come back to the internal disk's")

        endTheDemo(app)
    }

    /// The demo's television, once added, has recordings of its own in the one list, テレビ named on their rows and
    /// offered in the filter, which the list and the title bar's free space follow. A row's sheet says what the row
    /// says and offers playing on the television; its protection holds its delete; and its delete takes it off the
    /// list. They go with the demo.
    func testTheTelevisionsRecordingsAreInTheOneList() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        app.tab(.settings).tap()
        addTheDemosTelevision(app)

        app.tab(.recordings).tap()
        let mode = app.buttons["表示を変える"]
        XCTAssertTrue(mode.waitForExistence(timeout: 20), "the recordings screen had no display menu")
        mode.tap()
        let flat = app.buttons["一覧"]
        XCTAssertTrue(flat.waitForExistence(timeout: 10), "the menu did not offer 一覧")
        flat.tap()
        let everything = app.staticTexts["31 件"]
        XCTAssertTrue(everything.waitForExistence(timeout: 20), "the list was not both devices': \(app.debugDescription)")
        let free = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "残り")).firstMatch
        let internalFree = free.label

        let filter = app.buttons["録画先・ジャンル・並び順・視聴状態で絞り込む"]
        filter.tap()
        let television = app.buttons["テレビ"]
        XCTAssertTrue(television.waitForExistence(timeout: 10), "the menu did not offer the television")
        television.tap()
        XCTAssertTrue(app.staticTexts["テレビ · 4 件"].waitForExistence(timeout: 10),
                      "the list was not narrowed to the television")
        XCTAssertNotEqual(free.label, internalFree, "the free space did not follow the television")

        let row = app.staticTexts.matching(labelContains("サンプルクイズ王")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the list did not hold the television's recording")
        XCTAssertTrue(app.staticTexts.matching(labelContains("  テレビ  ")).firstMatch.exists,
                      "no row named テレビ: \(app.debugDescription)")
        row.tap()
        let sheet = opened(app, "録画")
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "the recording did not open")
        XCTAssertTrue(app.staticTexts["テレビで再生"].waitForExistence(timeout: 10),
                      "a television's row did not offer playing")
        XCTAssertTrue(app.staticTexts["テレビで再生されます。途中まで見た録画は、続きから再生されます。"].exists,
                      "the sheet did not say where a television's recording plays")
        // The row's text is under the playback and the protection, further down than the sheet shows at first.
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["全国のサンプル名人が集まる大会。"].waitForExistence(timeout: 10),
                      "the sheet did not say the row's text")

        let protection = app.switches["保護"]
        XCTAssertTrue(protection.waitForExistence(timeout: 10), "the sheet offered no protection")
        let delete = app.buttons["この録画を削除"]
        XCTAssertTrue(delete.isEnabled, "a recording that can go could not be deleted")
        protection.switches.firstMatch.tap()
        let held = expectation(for: NSPredicate(format: "enabled == false"), evaluatedWith: delete)
        wait(for: [held], timeout: 10)
        protection.switches.firstMatch.tap()
        let free2 = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: delete)
        wait(for: [free2], timeout: 10)
        delete.tap()
        let confirm = app.alerts.buttons["削除する"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "この録画を削除 asked nothing")
        XCTAssertTrue(app.alerts.staticTexts.matching(labelContains("テレビから削除され")).firstMatch.exists,
                      "the question did not name the television")
        confirm.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 20), "the sheet did not close once deleted")
        XCTAssertTrue(app.staticTexts["テレビ · 3 件"].waitForExistence(timeout: 10), "the row stayed in the list")

        endTheDemo(app)
    }

    /// The mode a new reservation starts at is the one on the recorder's page, and choosing another on a programme
    /// is for that reservation only. The sheet used to be bound to the setting, so trying a mode changed it.
    func testChoosingAModeOnAProgrammeLeavesTheDefaultAlone() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        openThePage(app, of: "recorder")
        let setting = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "既定の録画モード")).firstMatch
        scroll(app, to: setting)
        XCTAssertTrue(setting.exists, "the recorder's page had no default recording mode")
        setting.tap()
        let dr = app.buttons["DR(高画質)"]
        XCTAssertTrue(dr.waitForExistence(timeout: 10), "the default mode offered no DR")
        dr.tap()
        XCTAssertTrue(says(setting, "DR(高画質)"), "the default was \(setting.debugDescription)")

        // A programme's sheet starts at it, and another mode chosen there stays there.
        app.tab(.search).tap()
        let field = openTheSearch(app)
        field.typeText("遠い灯台")
        let result = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "遠い灯台")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 20), "the search found nothing")
        result.tap()
        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "録画モード")).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 20), "the programme's sheet had no mode")
        XCTAssertTrue(says(picker, "DR(高画質)"), "the sheet started at \(picker.debugDescription)")
        picker.tap()
        let eer = app.buttons["EER(長時間)"]
        XCTAssertTrue(eer.waitForExistence(timeout: 10), "the sheet's mode offered no EER")
        eer.tap()
        XCTAssertTrue(says(picker, "EER(長時間)"), "the sheet's mode was \(picker.debugDescription)")
        closeOf(app, "番組").tap()

        // Opened again, it starts from the default, which the choice above has not touched. Asked here rather
        // than on the settings screen: the tab bar is under the search's keyboard.
        result.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 20), "the programme's sheet did not open again")
        XCTAssertTrue(says(picker, "DR(高画質)"), "choosing on the programme changed the default: "
                      + picker.debugDescription)
        closeOf(app, "番組").tap()

        endTheDemo(app)
    }

    /// The demo's television, added and used as a reader would, and gone with the demo. The demo's search lists
    /// it beside the demo's recorder; tapped, its sheet goes straight to the number, says the number, and stays
    /// up -- a sheet hung on the television's section went by itself at the first press, as the section turned
    /// from one form to the other under it; registered with that number, its page says it is connected. Its
    /// own recording is on the reservations tab as the television's. A programme reserved on it from its sheet
    /// is marked in the search and listed as the television's, its repeat changed, and deleted; the same programme is
    /// then reserved to watch from its sheet, asked first, said so there, and deleted. Ended, the demo takes the
    /// television with it, and started again it has none.
    func testTheDemosTelevisionIsFoundReservedAndGoesWithTheDemo() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        // The television's page is there in the demo, saying that a television can be tried there.
        openThePage(app, of: "tv")
        let add = app.buttons["アドレスを入力して追加"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the demo had no way to add a television")
        XCTAssertTrue(app.staticTexts.matching(labelContains("架空のテレビを追加して試せます")).firstMatch.exists,
                      "the television's page did not say what the demo has")
        openTheSettings(app)
        let found = searchForTheDemosTelevision(app)
        let recorder = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", Self.demoHost)).firstMatch
        XCTAssertTrue(recorder.label.contains("使用中"), "the demo's recorder was \(recorder.label)")
        found.tap()
        let number = app.textFields["4 桁の番号"]
        XCTAssertTrue(number.waitForExistence(timeout: 20), "the sheet did not go straight to the number")
        XCTAssertTrue(app.staticTexts.matching(labelContains("サンプルのテレビの番号は 1234 です。")).firstMatch.exists,
                      "the sheet did not say the demo's number")
        XCTAssertFalse(app.navigationBars["テレビを追加"].waitForNonExistence(timeout: 2), "the sheet went by itself")
        number.tap()
        app.type("1234", into: number, thenPress: app.buttons["登録する"])
        XCTAssertTrue(app.navigationBars["テレビを追加"].waitForNonExistence(timeout: 20), "the sheet did not close")
        openThePage(app, of: "tv")
        let connected = formRow(app, "状態", "接続済み")
        XCTAssertTrue(connected.waitForExistence(timeout: 10), "the demo's television was not said to be connected")
        XCTAssertTrue(formRow(app, "機種", "KJ-SAMPLE").exists, "the page did not say which television")
        XCTAssertFalse(app.buttons["アドレスを入力して追加"].exists, "the page still offered to add one")

        // What it holds from the start, as the television's.
        app.tab(.reservations).tap()
        let held = app.staticTexts.matching(labelContains("テレビ", "みほんBS")).firstMatch
        scroll(app, to: held)
        XCTAssertTrue(held.exists, "the television's own recording was not listed as the television's")

        // A programme on the air is watched on it from its sheet. The demo's television is on, so the press asks
        // nothing and says nothing, and the sheet stays as it was.
        app.tab(.guide).tap()
        inView(app, "放送中").tap()
        let watch = app.buttons["テレビで見る"]
        XCTAssertTrue(watch.waitForExistence(timeout: 20), "a programme on the air offered no テレビで見る")
        watch.tap()
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 5), "a television that is on was asked about")
        XCTAssertTrue(watch.isEnabled, "テレビで見る stayed held once the television had answered")
        closeOf(app, "番組").tap()
        XCTAssertTrue(watch.waitForNonExistence(timeout: 10), "the programme did not close")

        // A programme of the guide reserved on it, ahead of now: one under way could not have its repeat changed.
        app.tab(.search).tap()
        let field = openTheSearch(app)
        // The return key puts the keyboard away, which otherwise covers the tab bar.
        field.typeText("みほん自然紀行\n")
        let ahead = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND NOT label CONTAINS %@",
                                                         "サンプル教育", "放送中")).firstMatch
        XCTAssertTrue(ahead.waitForExistence(timeout: 20), "the search found nothing ahead")
        ahead.tap()
        let destination = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予約先")).firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 20), "the programme's sheet offered no 予約先")
        destination.tap()
        let television = app.buttons["テレビ"]
        XCTAssertTrue(television.waitForExistence(timeout: 10), "予約先 offered no television")
        television.tap()
        XCTAssertTrue(says(destination, "テレビ"), "予約先 was \(destination.debugDescription)")
        app.buttons["録画予約する"].tap()
        let reserve = app.alerts.buttons["予約する"]
        XCTAssertTrue(reserve.waitForExistence(timeout: 10), "録画予約する asked nothing")
        reserve.tap()
        if onAnIPad {
            // An iPad's column stays, and shows what became of the programme: the television's reservation of it.
            XCTAssertTrue(app.buttons["予約を削除"].waitForExistence(timeout: 20), "the column did not show what was made")
        } else {
            XCTAssertTrue(app.navigationBars["番組"].waitForNonExistence(timeout: 20), "the sheet did not close once made")
        }
        XCTAssertTrue(app.staticTexts.matching(labelContains("サンプル教育", "予約")).firstMatch.waitForExistence(timeout: 10),
                      "the search did not mark the programme reserved")
        if app.keyboards.firstMatch.exists { field.typeText("\n") }
        clearTheSearchOnAnIPad(app)

        // On the reservations tab as the television's: its repeat changed, and then deleted.
        app.tab(.reservations).tap()
        let row = app.staticTexts.matching(labelContains("テレビ", "サンプル教育")).firstMatch
        find(app, row)
        XCTAssertTrue(row.exists, "the reservation was not listed as the television's")
        row.tap()
        let repeating = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "毎回録画")).firstMatch
        XCTAssertTrue(repeating.waitForExistence(timeout: 20), "the reservation's sheet offered no repeat")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "reservation-start").firstMatch.exists,
                       "a reservation that follows a programme showed pickers for its times")
        repeating.tap()
        let daily = app.buttons["毎日"]
        XCTAssertTrue(daily.waitForExistence(timeout: 10), "the repeat offered no 毎日")
        daily.tap()
        app.buttons["変更をテレビに送る"].tap()
        XCTAssertTrue(opened(app, "予約").waitForNonExistence(timeout: 20), "the sheet did not close once changed")
        find(app, row)
        row.tap()
        XCTAssertTrue(repeating.waitForExistence(timeout: 20), "the reservation's sheet did not open again")
        XCTAssertTrue(says(repeating, "毎日"), "the change was not kept: \(repeating.debugDescription)")
        app.buttons["予約を削除"].tap()
        let delete = app.alerts.buttons["削除する"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10), "予約を削除 asked nothing")
        delete.tap()
        XCTAssertTrue(opened(app, "予約").waitForNonExistence(timeout: 20), "the sheet did not close once deleted")
        XCTAssertTrue(row.waitForNonExistence(timeout: 20), "the reservation was still listed")

        // The same programme reserved to watch on it from its sheet, asked first, said so there, and deleted.
        app.tab(.search).tap()
        let searchAgain = openTheSearch(app)
        let clearIt = searchAgain.buttons.firstMatch
        if clearIt.exists { clearIt.tap() }
        searchAgain.typeText("みほん自然紀行\n")
        XCTAssertTrue(ahead.waitForExistence(timeout: 20), "the search found nothing ahead the second time")
        ahead.tap()
        let reserveToWatch = app.buttons["視聴予約する"]
        XCTAssertTrue(reserveToWatch.waitForExistence(timeout: 20), "a programme ahead offered no 視聴予約する")
        XCTAssertFalse(app.buttons["テレビで見る"].exists, "テレビで見る was offered for a programme ahead")
        reserveToWatch.tap()
        let toWatch = app.alerts.buttons["予約する"]
        XCTAssertTrue(toWatch.waitForExistence(timeout: 10), "視聴予約する asked nothing")
        XCTAssertTrue(app.alerts.staticTexts["視聴予約しますか？"].exists, "視聴予約する asked something else")
        toWatch.tap()
        if !onAnIPad {
            XCTAssertTrue(app.navigationBars["番組"].waitForNonExistence(timeout: 20),
                          "the sheet did not close once made")
            XCTAssertTrue(app.staticTexts.matching(labelContains("サンプル教育", "視聴予約")).firstMatch
                .waitForExistence(timeout: 10), "the search did not mark the programme reserved to watch")
            ahead.tap()
        }
        XCTAssertTrue(app.staticTexts["視聴予約済みです"].waitForExistence(timeout: 20), "the sheet did not say it was made")
        XCTAssertFalse(reserveToWatch.exists, "視聴予約する was still offered once it was made")
        app.buttons["視聴予約を削除"].tap()
        let deleteToWatch = app.alerts.buttons["削除する"]
        XCTAssertTrue(deleteToWatch.waitForExistence(timeout: 10), "視聴予約を削除 asked nothing")
        deleteToWatch.tap()
        if onAnIPad {
            XCTAssertTrue(reserveToWatch.waitForExistence(timeout: 20),
                          "the column did not offer it again once deleted")
        } else {
            XCTAssertTrue(app.navigationBars["番組"].waitForNonExistence(timeout: 20),
                          "the sheet did not close once deleted")
        }
        if app.keyboards.firstMatch.exists { searchAgain.typeText("\n") }
        clearTheSearchOnAnIPad(app)

        // Gone with the demo, and not there when it starts again.
        endTheDemo(app)
        openThePage(app, of: "tv")
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the television's page did not go back to adding one")
        XCTAssertFalse(formRow(app, "機種", "KJ-SAMPLE").exists, "the demo's television stayed after the demo")
        openTheSettings(app)
        let televisionsRow = deviceRow(app, "tv")
        scrollBack(app, to: televisionsRow)
        XCTAssertTrue(televisionsRow.label.contains("未設定"), "the television's row was \(televisionsRow.label)")
        // Held back while anything is under way with the recorder in play, as entering the demo is.
        let tryAgain = app.buttons["サンプルデータで試す"]
        scroll(app, to: tryAgain)
        let enabled = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: tryAgain)
        wait(for: [enabled], timeout: 30)
        tryAgain.tap()
        // The settings have no strip of their own: the button says the demo is on. The demo's guide's rows coming in
        // above it can push it out of view.
        let endDemo = app.buttons["サンプルデータを終了する"]
        scroll(app, to: endDemo)
        XCTAssertTrue(endDemo.waitForExistence(timeout: 30), "the demo did not start again: \(tryAgain.debugDescription)")
        let again = searchForTheDemosTelevision(app)
        XCTAssertFalse(again.label.contains("使用中"), "the demo's television was kept for the next demo")
        app.tab(.guide).tap()
        endTheDemo(app)
    }

    /// The settings screen has a row for each device, the same in shape, which says what the device said it is and how
    /// its link stands, and opens the device's page: the demo's recorder's, connected, its page with its address and
    /// the mode a reservation starts at; the television's, 未設定 until the demo's television is added and opening the
    /// way to add one, and once it is added saying so, its page saying what it is.
    func testEachDevicesRowSaysHowItStandsAndOpensItsPage() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        openTheSettings(app)
        let recorder = deviceRow(app, "recorder")
        let television = deviceRow(app, "tv")
        XCTAssertTrue(recorder.waitForExistence(timeout: 10), "the settings had no recorder's row")
        XCTAssertTrue(television.exists, "the settings had no television's row")
        // Once the demo's own connect is over.
        let connected = expectation(for: NSPredicate(format: "label CONTAINS %@", "Sony-BDZ · 接続済み"),
                                    evaluatedWith: recorder)
        wait(for: [connected], timeout: 30)
        XCTAssertTrue(television.label.contains("未設定"), "the television's row was \(television.label)")

        recorder.tap()
        XCTAssertTrue(page(app, "recorder").waitForExistence(timeout: 10), "the recorder's row opened no page")
        XCTAssertTrue(app.navigationBars["レコーダー"].exists, "the recorder's page was not called レコーダー")
        XCTAssertTrue(formRow(app, "状態", "接続済み").waitForExistence(timeout: 10), "the page did not say it was connected")
        XCTAssertEqual(addressField(app).value as? String, Self.demoHost, "the page did not show the demo's address")
        let mode = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "既定の録画モード")).firstMatch
        scroll(app, to: mode)
        XCTAssertTrue(mode.exists, "the recorder's page had no default recording mode")

        openTheSettings(app)
        scrollBack(app, to: television)
        television.tap()
        XCTAssertTrue(page(app, "tv").waitForExistence(timeout: 10), "the television's row opened no page")
        XCTAssertTrue(app.navigationBars["テレビ"].exists, "the television's page was not called テレビ")
        XCTAssertTrue(app.buttons["アドレスを入力して追加"].exists, "the page offered no way to add a television")

        openTheSettings(app)
        addTheDemosTelevision(app)
        scrollBack(app, to: television)
        let added = expectation(for: NSPredicate(format: "label CONTAINS %@", "KJ-SAMPLE · 接続済み"),
                                evaluatedWith: television)
        wait(for: [added], timeout: 20)

        television.tap()
        XCTAssertTrue(page(app, "tv").waitForExistence(timeout: 10), "the television's row opened no page")
        XCTAssertTrue(formRow(app, "状態", "接続済み").waitForExistence(timeout: 10), "the page did not say it was connected")
        XCTAssertTrue(formRow(app, "機種", "KJ-SAMPLE").exists, "the page did not say which television")
        XCTAssertTrue(formRow(app, "IP アドレス", Self.demoTVHost).exists, "the page did not say the television's address")
        let remove = app.buttons["テレビを外す"]
        scroll(app, to: remove)
        XCTAssertTrue(remove.exists, "the television's page did not offer テレビを外す")

        app.tab(.guide).tap()
        endTheDemo(app)
    }

    // MARK: - reserving by time

    /// The reservations' tab opens the sheet that reserves by time, on the next full hour. 予約する asks, and on a yes
    /// the reservation is made, the sheet closes, and the list has it under the title the app gives it, the station and
    /// the start. The same again asks whether to make it all the same, naming the first, and a no leaves the form up
    /// and the list with the one.
    ///
    /// On サンプル教育, one of the stations the demo's recorder holds nothing on from the start, so that at no hour of
    /// the day is the first asked about.
    func testReservingByTimeListsItAndAsksBeforeASecond() {
        let app = launchWithoutARecorder()
        startTheDemo(app)
        app.tab(.reservations).tap()
        awayFromTheHoursEnd()

        openTheByTimeSheet(app)
        pick("サンプル教育", from: byTimePicker(app, "station"), in: app)
        pressReserveByTime(app)
        let yes = app.alerts.buttons["予約する"]
        XCTAssertTrue(yes.waitForExistence(timeout: 10), "予約する asked nothing")
        XCTAssertTrue(app.alerts.staticTexts["この時刻で録画予約しますか？"].exists, "予約する asked something else")
        yes.tap()
        XCTAssertTrue(byTimeBar(app).waitForNonExistence(timeout: 30), "the sheet did not close once made")

        // The whole of a row's title, which no other row's line of the station's name is.
        let made = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@",
                                                        "サンプル教育 [0-9]+/[0-9]+ [0-9]{2}:00"))
        find(app, made.firstMatch)
        XCTAssertTrue(made.firstMatch.exists, "the reservation was not listed")
        let title = made.firstMatch.label

        openTheByTimeSheet(app)
        pick("サンプル教育", from: byTimePicker(app, "station"), in: app)
        pressReserveByTime(app)
        XCTAssertTrue(yes.waitForExistence(timeout: 10), "予約する asked nothing the second time")
        yes.tap()
        XCTAssertTrue(app.alerts.staticTexts["それでも予約しますか？"].waitForExistence(timeout: 30),
                      "the second was not asked about")
        XCTAssertTrue(app.alerts.staticTexts.matching(labelContains("「\(title)」")).firstMatch.exists,
                      "the question did not name \(title)")
        app.alerts.buttons["キャンセル"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 10), "the question stayed")
        XCTAssertFalse(byTimeBar(app).waitForNonExistence(timeout: 3), "a no closed the form")
        byTimeBar(app).buttons["閉じる"].tap()
        XCTAssertTrue(byTimeBar(app).waitForNonExistence(timeout: 10), "the form did not close")
        find(app, made.firstMatch)
        XCTAssertTrue(made.element(boundBy: 1).waitForNonExistence(timeout: 10), "a no made or kept a second")
        XCTAssertEqual(made.count, 1, "the list did not have the first alone")

        endTheDemo(app)
    }

    /// A reservation made by its times opens with its start and its end as pickers, and offers no change while they
    /// are as it has them. The end turned five minutes later, the line under them says the new length and the change
    /// is offered; sent, the sheet closes, the list has the one row, and opened again it reads back with that length.
    /// Made on サンプル教育 as above, and deleted from its sheet.
    func testChangingTheEndOfAReservationMadeByItsTimes() {
        let app = launchWithoutARecorder()
        startTheDemo(app)
        app.tab(.reservations).tap()
        awayFromTheHoursEnd()

        openTheByTimeSheet(app)
        pick("サンプル教育", from: byTimePicker(app, "station"), in: app)
        pressReserveByTime(app)
        let yes = app.alerts.buttons["予約する"]
        XCTAssertTrue(yes.waitForExistence(timeout: 10), "予約する asked nothing")
        yes.tap()
        XCTAssertTrue(byTimeBar(app).waitForNonExistence(timeout: 30), "the sheet did not close once made")

        let made = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@",
                                                        "サンプル教育 [0-9]+/[0-9]+ [0-9]{2}:00"))
        find(app, made.firstMatch)
        XCTAssertTrue(made.firstMatch.exists, "the reservation was not listed")
        made.firstMatch.tap()
        XCTAssertTrue(opened(app, "予約").waitForExistence(timeout: 10), "the reservation's sheet did not open")

        // By the identifier alone: what kind of element a compact picker is differs from one iOS to another.
        let starts = app.descendants(matching: .any).matching(identifier: "reservation-start").firstMatch
        XCTAssertTrue(starts.waitForExistence(timeout: 20), "the sheet had no picker for the start")
        let ends = app.descendants(matching: .any).matching(identifier: "reservation-end").firstMatch
        XCTAssertTrue(ends.exists, "the sheet had no picker for the end")
        XCTAssertTrue(app.staticTexts["60分"].exists, "the line under the pickers did not say the hour it was made with")
        let change = app.buttons["変更をレコーダーに送る"]
        XCTAssertFalse(change.exists, "a change was offered with nothing changed")

        // The end is on the hour, as the sheet that made it opens: its minutes are turned to five past.
        ends.tap()
        let minutes = app.pickerWheels.element(boundBy: 1)
        XCTAssertTrue(minutes.waitForExistence(timeout: 10), "the end's picker opened no wheels")
        minutes.adjust(toPickerWheelValue: "05")
        app.buttons["PopoverDismissRegion"].tap()
        XCTAssertTrue(minutes.waitForNonExistence(timeout: 10), "the end's wheels stayed up")
        XCTAssertTrue(app.staticTexts["65分"].waitForExistence(timeout: 10),
                      "the line under the pickers did not follow the end")
        scroll(app, to: change)
        XCTAssertTrue(change.exists, "another end offered no change")
        change.tap()
        XCTAssertTrue(opened(app, "予約").waitForNonExistence(timeout: 30), "the sheet did not close once changed")

        // The recorder is given the new reservation and has the old one deleted: one row, under the title it had.
        find(app, made.firstMatch)
        XCTAssertTrue(made.firstMatch.waitForExistence(timeout: 20), "the changed reservation was not listed")
        XCTAssertTrue(made.element(boundBy: 1).waitForNonExistence(timeout: 10), "the old reservation was still listed")
        made.firstMatch.tap()
        XCTAssertTrue(opened(app, "予約").waitForExistence(timeout: 10), "the reservation's sheet did not open again")
        XCTAssertTrue(app.staticTexts["65分"].waitForExistence(timeout: 20), "the change was not kept")

        let delete = app.buttons["予約を削除"]
        scroll(app, to: delete)
        XCTAssertTrue(delete.exists, "the sheet offered no 予約を削除")
        delete.tap()
        let confirm = app.alerts.buttons["削除する"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "予約を削除 asked nothing")
        confirm.tap()
        XCTAssertTrue(opened(app, "予約").waitForNonExistence(timeout: 20), "the sheet did not close once deleted")
        XCTAssertTrue(made.firstMatch.waitForNonExistence(timeout: 20), "the reservation was still listed")

        endTheDemo(app)
    }

    /// With the demo's television added, the sheet that reserves by time offers both devices, the recorder first. On
    /// テレビ the kinds of broadcast and the stations are the television's: 4K is offered, which the demo's guide has
    /// none of, and of CS4K, of which the television lists no station, the sheet says that the television has none.
    func testReservingByTimeOffersTheTelevisionItsOwnStations() {
        let app = launchWithoutARecorder()
        startTheDemo(app)
        app.tab(.settings).tap()
        addTheDemosTelevision(app)

        app.tab(.reservations).tap()
        openTheByTimeSheet(app)
        let destination = byTimePicker(app, "destination")
        let broadcasting = byTimePicker(app, "broadcasting")
        let station = byTimePicker(app, "station")
        XCTAssertTrue(destination.waitForExistence(timeout: 10), "the sheet offered no choice of device")
        XCTAssertTrue(says(destination, "レコーダー"), "予約先 was \(destination.debugDescription)")
        broadcasting.tap()
        let bs = app.buttons["BS"]
        XCTAssertTrue(bs.waitForExistence(timeout: 10), "the recorder was not offered BS")
        XCTAssertFalse(app.buttons["CS4K"].exists, "the recorder was offered a kind the guide has nothing of")
        bs.tap()
        XCTAssertTrue(comes(station, toSay: "サンプルBS"), "the guide's BS stations did not come: \(app.debugDescription)")

        pick("テレビ", from: destination, in: app)
        pick("CS4K", from: broadcasting, in: app)
        XCTAssertTrue(app.staticTexts["テレビにCS4K の局がありません。"].waitForExistence(timeout: 20),
                      "the stations were not the television's: \(app.debugDescription)")
        XCTAssertFalse(station.exists, "a station was offered of a kind the television lists none of")
        pick("地上デジタル", from: broadcasting, in: app)
        XCTAssertTrue(comes(station, toSay: "サンプルテレビ"), "the television's stations did not come")
        pick("みほんテレビ", from: station, in: app)

        byTimeBar(app).buttons["閉じる"].tap()
        XCTAssertTrue(byTimeBar(app).waitForNonExistence(timeout: 10), "the sheet did not close")
        endTheDemo(app)
    }

    // MARK: - an iPad's column

    /// On an iPad a programme of the guide opens in the column beside it, where an iPhone has a sheet over it. Another
    /// programme tapped takes its place there, and its close closes it, leaving the guide as it was. Tried in landscape,
    /// where every iPad has room for the column beside the guide: a small iPad's portrait, the 10.2-inch's 810 points,
    /// has it over the guide as the system's overlay, which a tap on the guide closes (`OpenRow`).
    func testOnAnIPadAProgrammeOpensBesideTheGuide() throws {
        try XCTSkipUnless(onAnIPad, "an iPhone opens a programme in a sheet")
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launchWithoutARecorder()
        startTheDemo(app)

        inView(app, "サンプルテレビ").tap()
        let close = columnsClose(app)
        XCTAssertTrue(close.waitForExistence(timeout: 10), "the programme did not open")
        XCTAssertTrue(isBesideTheList(app, close), "the programme was not beside the guide: \(close.frame)")
        XCTAssertTrue(isBelowTheStrip(app, close), "the column's close was under the strip: \(close.frame)")
        XCTAssertTrue(formRow(app, "放送", "サンプルテレビ").waitForExistence(timeout: 10), "the column was not the programme's")

        let another = inView(app, "テレビみほん")
        another.tap()
        XCTAssertTrue(formRow(app, "放送", "テレビみほん").waitForExistence(timeout: 10),
                      "the programme tapped next did not take the column")
        XCTAssertFalse(formRow(app, "放送", "サンプルテレビ").exists, "the first programme stayed in the column")

        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10), "the column did not close")
        XCTAssertTrue(another.isHittable, "the guide did not stay as it was")

        endTheDemo(app)
    }

    /// On an iPad a reservation made in a programme's column is said there, where an iPhone's sheet closes: the column
    /// stays, and shows the programme reserved.
    func testOnAnIPadAReservationMadeInTheColumnIsShownThere() throws {
        try XCTSkipUnless(onAnIPad, "an iPhone's sheet closes once the reservation is made")
        let app = launchWithoutARecorder()
        startTheDemo(app)

        app.tab(.search).tap()
        let field = openTheSearch(app)
        field.typeText("みほん自然紀行\n")
        let ahead = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND NOT label CONTAINS %@",
                                                         "サンプル教育", "放送中")).firstMatch
        XCTAssertTrue(ahead.waitForExistence(timeout: 20), "the search found nothing ahead")
        ahead.tap()
        let close = columnsClose(app)
        XCTAssertTrue(close.waitForExistence(timeout: 10), "the programme did not open")
        let reserve = app.buttons["録画予約する"]
        XCTAssertTrue(reserve.waitForExistence(timeout: 20), "the column offered no reservation")
        reserve.tap()
        let confirm = app.alerts.buttons["予約する"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "録画予約する asked nothing")
        confirm.tap()

        XCTAssertTrue(app.staticTexts["この番組は予約済みです"].waitForExistence(timeout: 20),
                      "the column did not say the programme was reserved")
        XCTAssertTrue(app.buttons["予約を削除"].exists, "the column did not offer the reservation's delete")
        XCTAssertFalse(reserve.exists, "the column still offered to reserve it")
        XCTAssertTrue(close.exists, "the column closed")

        clearTheSearchOnAnIPad(app)
        endTheDemo(app)
    }

    /// On an iPad a reservation opens in the column beside the list, and its delete closes the column and takes the row
    /// off the list.
    func testOnAnIPadAReservationOpensBesideTheListAndItsDeleteClosesIt() throws {
        try XCTSkipUnless(onAnIPad, "an iPhone opens a reservation in a sheet")
        let app = launchWithoutARecorder()
        startTheDemo(app)

        app.tab(.reservations).tap()
        let row = app.staticTexts.matching(labelContains("みほんスポーツ中継")).firstMatch
        find(app, row)
        row.tap()
        let close = columnsClose(app)
        XCTAssertTrue(close.waitForExistence(timeout: 10), "the reservation did not open")
        XCTAssertTrue(isBesideTheList(app, close), "the reservation was not beside the list: \(close.frame)")
        XCTAssertTrue(isBelowTheStrip(app, close), "the column's close was under the strip: \(close.frame)")

        let delete = app.buttons["予約を削除"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10), "the column offered no delete")
        delete.tap()
        let confirm = app.alerts.buttons["削除する"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "予約を削除 asked nothing")
        confirm.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 20), "the column did not close once deleted")
        XCTAssertTrue(row.waitForNonExistence(timeout: 20), "the reservation was still listed")

        endTheDemo(app)
    }

    /// On an iPad a recording opens in the column beside the list, and its delete closes the column and takes the row
    /// off the list.
    func testOnAnIPadARecordingOpensBesideTheListAndItsDeleteClosesIt() throws {
        try XCTSkipUnless(onAnIPad, "an iPhone opens a recording in a sheet")
        let app = launchWithoutARecorder()
        startTheDemo(app)

        app.tab(.recordings).tap()
        let mode = app.buttons["表示を変える"]
        XCTAssertTrue(mode.waitForExistence(timeout: 20), "the recordings screen had no display menu")
        mode.tap()
        let flat = app.buttons["一覧"]
        XCTAssertTrue(flat.waitForExistence(timeout: 10), "the menu did not offer 一覧")
        flat.tap()
        let row = app.staticTexts.matching(labelContains("みほんクラシック館")).firstMatch
        find(app, row)
        row.tap()
        let close = columnsClose(app)
        XCTAssertTrue(close.waitForExistence(timeout: 10), "the recording did not open")
        XCTAssertTrue(isBesideTheList(app, close), "the recording was not beside the list: \(close.frame)")
        XCTAssertTrue(isBelowTheStrip(app, close), "the column's close was under the strip: \(close.frame)")

        let delete = app.buttons["この録画を削除"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10), "the column offered no delete")
        delete.tap()
        let confirm = app.alerts.buttons["削除する"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "この録画を削除 asked nothing")
        confirm.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 20), "the column did not close once deleted")
        XCTAssertTrue(row.waitForNonExistence(timeout: 20), "the recording was still listed")

        endTheDemo(app)
    }

    /// On an iPad the search's results open in one column, whichever of the three kinds they are: a programme, a
    /// reservation and a recording, each in its scope. Another scope closes it, and so do other words.
    func testOnAnIPadTheSearchOpensEachKindInTheOneColumn() throws {
        try XCTSkipUnless(onAnIPad, "an iPhone opens a result in a sheet")
        let app = launchWithoutARecorder()
        startTheDemo(app)

        app.tab(.search).tap()
        let field = openTheSearch(app)
        field.typeText("ひかりの街\n")
        let close = columnsClose(app)
        for (scope, title) in [("番組表", "番組"), ("予約", "予約"), ("録画", "録画")] {
            let chosen = app.segmentedControls.buttons[scope]
            XCTAssertTrue(chosen.waitForExistence(timeout: 10), "the search offered no \(scope)")
            chosen.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 10), "\(scope): the scope left the column open")
            let result = app.staticTexts.matching(labelContains("ひかりの街")).firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 20), "\(scope): the search found nothing")
            result.tap()
            XCTAssertTrue(close.waitForExistence(timeout: 10), "\(scope): the result did not open")
            XCTAssertTrue(isBesideTheList(app, close), "\(scope): the result was not beside the list: \(close.frame)")
            XCTAssertTrue(isBelowTheStrip(app, close), "\(scope): the column's close was under the strip: \(close.frame)")
            XCTAssertTrue(app.staticTexts[title].exists, "\(scope): the column was not titled \(title)")
            XCTAssertEqual(app.buttons.matching(identifier: "sheet-close").count, 1, "\(scope): more than one column")
        }

        field.tap()
        field.typeText("　第")
        XCTAssertTrue(close.waitForNonExistence(timeout: 10), "other words left the column open")

        clearTheSearchOnAnIPad(app)
        endTheDemo(app)
    }

    // MARK: - the remote

    /// The remote's round button is on each of the five tabs once there is a recorder, and opens the remote there. A
    /// key pressed on the demo's recorder, which is on, says nothing, and the remote's close closes it.
    func testTheRemoteOpensFromEveryTab() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        for tab in [AppTab.guide, .search, .reservations, .recordings, .settings] {
            app.tab(tab).tap()
            let button = remoteButton(app)
            XCTAssertTrue(button.waitForExistence(timeout: 20), "\(tab): the screen had no remote's button")
            XCTAssertTrue(button.isHittable, "\(tab): the remote's button was covered")
            button.tap()
            let home = app.buttons["remote-key-home"]
            XCTAssertTrue(home.waitForExistence(timeout: 10), "\(tab): the remote did not open")
            home.tap()
            XCTAssertFalse(remoteLine(app).waitForExistence(timeout: 3),
                           "\(tab): the key said \(remoteLine(app).label)")
            remotesClose(app).tap()
            XCTAssertTrue(home.waitForNonExistence(timeout: 10), "\(tab): the close did not close the remote")
        }

        // The settings have no strip, whose 終了 ends the demo.
        app.tab(.guide).tap()
        endTheDemo(app)
    }

    /// The recorder's power: its button puts the demo's recorder in standby, which the remote then says, beside the
    /// button, the keys staying where they were and enabled. A key pressed then asks before the recorder is switched
    /// on. キャンセル sends nothing: the recorder is still in standby, and the key asks again. 電源を入れる switches it
    /// on, and the line goes.
    func testTheRemoteAsksBeforeItSwitchesTheRecorderOn() {
        let app = launchWithoutARecorder()
        startTheDemo(app)
        openTheRemote(app)

        let home = app.buttons["remote-key-home"]
        let keyBefore = home.frame
        app.buttons["remote-power"].tap()
        let line = remoteLine(app)
        XCTAssertTrue(line.waitForExistence(timeout: 20), "the remote did not say the recorder was in standby")
        XCTAssertEqual(line.label, "レコーダーの電源が切れています。ボタンを押すと、電源を入れるかを尋ねます。")
        XCTAssertEqual(home.frame.minY, keyBefore.minY, accuracy: 1, "the keys moved as the line came")
        XCTAssertTrue(home.isEnabled, "a key of the recorder in standby was not enabled")

        home.tap()
        let ask = app.alerts["レコーダーの電源を入れますか？"]
        XCTAssertTrue(ask.waitForExistence(timeout: 20), "a key on the recorder in standby asked nothing")
        ask.buttons["キャンセル"].tap()
        XCTAssertTrue(ask.waitForNonExistence(timeout: 10), "キャンセル did not close the question")
        XCTAssertTrue(line.label.hasPrefix("レコーダーの電源が切れています"), "after キャンセル the line was \(line.label)")
        home.tap()
        XCTAssertTrue(ask.waitForExistence(timeout: 20), "the recorder was not in standby after キャンセル")

        ask.buttons["電源を入れる"].tap()
        XCTAssertTrue(ask.waitForNonExistence(timeout: 10), "電源を入れる did not close the question")
        XCTAssertTrue(line.waitForNonExistence(timeout: 60), "the line stayed: \(line.label)")
        home.tap()
        XCTAssertFalse(ask.waitForExistence(timeout: 3), "the recorder was not on after 電源を入れる")
        XCTAssertFalse(line.exists, "the key said \(line.label)")

        remotesClose(app).tap()
        endTheDemo(app)
    }

    /// With the demo's television added, the remote is turned to it by its picker: its buttons are the television's,
    /// the volume's among them, and its power's button puts it in standby, which the remote then says, its other
    /// keys no longer enabled. The power's button switches it on again, and the keys are enabled again.
    func testTheRemoteTurnsToTheDemosTelevision() {
        let app = launchWithoutARecorder()
        startTheDemo(app)

        app.tab(.settings).tap()
        addTheDemosTelevision(app)

        app.tab(.guide).tap()
        openTheRemote(app)
        let device = app.segmentedControls["remote-device"]
        XCTAssertTrue(device.waitForExistence(timeout: 10), "the remote offered no choice of device")
        let volume = app.buttons["remote-key-volumeUp"]
        XCTAssertFalse(volume.exists, "the recorder's remote had the television's volume")
        XCTAssertTrue(app.buttons["remote-key-options"].exists, "the remote did not open on the recorder")

        device.buttons["テレビ"].tap()
        XCTAssertTrue(volume.waitForExistence(timeout: 10), "the television's remote had no volume")
        XCTAssertTrue(app.buttons["remote-key-volumeDown"].exists, "the television's remote had no volume down")
        XCTAssertTrue(app.buttons["remote-key-mute"].exists, "the television's remote had no mute")
        XCTAssertFalse(app.buttons["remote-key-options"].exists, "the television's remote had the recorder's オプション")

        let keyBefore = volume.frame
        app.buttons["remote-power"].tap()
        let line = remoteLine(app)
        XCTAssertTrue(line.waitForExistence(timeout: 20), "the remote did not say the television was in standby")
        XCTAssertEqual(line.label, "テレビの電源が切れています。電源を入れると、ほかのボタンが使えます。")
        XCTAssertEqual(volume.frame.minY, keyBefore.minY, accuracy: 1, "the keys moved as the line came")
        XCTAssertFalse(volume.isEnabled, "a key of the television in standby was enabled")

        app.buttons["remote-power"].tap()
        XCTAssertTrue(line.waitForNonExistence(timeout: 20), "the line stayed: \(line.label)")
        XCTAssertTrue(volume.isEnabled, "a key of the television switched on was not enabled")
        volume.tap()
        XCTAssertFalse(line.waitForExistence(timeout: 3), "the key said \(line.label)")

        remotesClose(app).tap()
        endTheDemo(app)
    }

    /// In the guide's grid the zoom buttons stand to the left of the remote's button, centred on its height, and
    /// neither covers the other.
    func testTheGridsZoomButtonsStandBesideTheRemotesButton() {
        let app = launchWithoutARecorder(guideMode: "grid")
        startTheDemo(app)

        let remote = remoteButton(app)
        XCTAssertTrue(remote.waitForExistence(timeout: 20), "the grid had no remote's button")
        let shrink = app.buttons["表示を縮小"]
        let grow = app.buttons["表示を拡大"]
        XCTAssertTrue(grow.waitForExistence(timeout: 20), "the grid had no zoom buttons")
        for zoom in [shrink, grow] {
            XCTAssertFalse(zoom.frame.intersects(remote.frame),
                           "\(zoom.label) at \(zoom.frame) met the remote's button at \(remote.frame)")
            XCTAssertLessThan(zoom.frame.maxX, remote.frame.minX, "\(zoom.label) was not left of the remote's button")
            XCTAssertEqual(zoom.frame.midY, remote.frame.midY, accuracy: 1,
                           "\(zoom.label) was not centred on the remote's button")
            XCTAssertTrue(zoom.isHittable, "\(zoom.label) was covered")
        }
        XCTAssertTrue(remote.isHittable, "the remote's button was covered")

        endTheDemo(app)
    }

    /// On an iPad the remote opens from its button over the list, while a recording is open in the column beside it:
    /// the remote ends where the list does, short of the column, which is still there once the remote is closed. The
    /// button is on the list's side, never over the column.
    func testOnAnIPadTheRemoteOpensOverTheListAndLeavesTheColumn() throws {
        try XCTSkipUnless(onAnIPad, "an iPhone has no column beside its list")
        let app = launchWithoutARecorder()
        startTheDemo(app)

        app.tab(.recordings).tap()
        let mode = app.buttons["表示を変える"]
        XCTAssertTrue(mode.waitForExistence(timeout: 20), "the recordings screen had no display menu")
        mode.tap()
        let flat = app.buttons["一覧"]
        XCTAssertTrue(flat.waitForExistence(timeout: 10), "the menu did not offer 一覧")
        flat.tap()
        let row = app.staticTexts.matching(labelContains("みほんクラシック館")).firstMatch
        find(app, row)
        row.tap()
        let close = columnsClose(app)
        XCTAssertTrue(close.waitForExistence(timeout: 10), "the recording did not open")
        let delete = app.buttons["この録画を削除"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10), "the column was not the recording's")

        let button = remoteButton(app)
        XCTAssertTrue(button.waitForExistence(timeout: 10), "the list had no remote's button")
        // Left of the column, which is at least 340 points wide (`inspectorColumn`).
        XCTAssertLessThan(button.frame.maxX, app.windows.firstMatch.frame.maxX - 340,
                          "the remote's button was over the column: \(button.frame)")
        button.tap()
        let power = app.buttons["remote-power"]
        XCTAssertTrue(power.waitForExistence(timeout: 10), "the remote did not open")
        // The list ends, and the column begins, as far beyond the button as the button stands from the list's edge.
        let listEnds = button.frame.maxX + 16
        let remote = app.navigationBars["リモコン"]
        XCTAssertLessThanOrEqual(remote.frame.maxX, listEnds,
                                 "the remote, at \(remote.frame), was over the column, which begins at \(listEnds)")
        remotesClose(app).tap()
        XCTAssertTrue(power.waitForNonExistence(timeout: 10), "the remote did not close")
        XCTAssertTrue(close.exists, "the column went with the remote")
        XCTAssertTrue(delete.exists, "the column no longer showed the recording")

        endTheDemo(app)
    }

    // MARK: - steps

    /// The remote's round button on the screen in front.
    private func remoteButton(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["remote-button"]
    }

    /// The one line the remote says under its device and power, while it says anything.
    private func remoteLine(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts["remote-line"]
    }

    /// The remote, opened from its button on the screen in front, with its power's button there.
    private func openTheRemote(_ app: XCUIApplication) {
        let button = remoteButton(app)
        XCTAssertTrue(button.waitForExistence(timeout: 20), "the screen had no remote's button")
        button.tap()
        XCTAssertTrue(app.buttons["remote-power"].waitForExistence(timeout: 10), "the remote did not open")
    }

    /// The remote's close, in its bar: in the sheet on an iPhone, in the popover on an iPad.
    private func remotesClose(_ app: XCUIApplication) -> XCUIElement {
        app.navigationBars["リモコン"].buttons["閉じる"]
    }

    /// The close of the column beside a list on an iPad, which is the one close on the screen while the column is open.
    private func columnsClose(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(identifier: "sheet-close").firstMatch
    }

    /// Whether a close is the column's at the window's right edge, beside the list, and not a sheet's over it.
    private func isBesideTheList(_ app: XCUIApplication, _ close: XCUIElement) -> Bool {
        close.frame.maxX > app.windows.firstMatch.frame.maxX - 60
    }

    /// Whether something of a screen is below the demo's strip rather than under it: a column's close, which the strip,
    /// running across the window above the list and the column, took the place of (iPadOS 17 and 18), or the bar of
    /// the search's genre. The 終了's frame reaches the strip's bottom.
    private func isBelowTheStrip(_ app: XCUIApplication, _ element: XCUIElement) -> Bool {
        element.frame.minY >= app.buttons["終了"].frame.maxY
    }

    /// Whether the list on the screen begins below the demo's strip, by its topmost text, a heading's or a row's. The
    /// 終了's frame reaches the strip's bottom.
    private func beginsBelowTheStrip(_ app: XCUIApplication) -> Bool {
        let texts = app.collectionViews.firstMatch.staticTexts
        guard texts.firstMatch.waitForExistence(timeout: 20) else { return false }
        let top = texts.allElementsBoundByIndex.prefix(12).map { $0.frame.minY }.min() ?? 0
        return top >= app.buttons["終了"].frame.maxY
    }

    /// The first row of the guide's list on the screen whose line under the title names this channel. A row the list has
    /// scrolled up under the demo's strip is hittable for all XCTest can tell, and a tap on it lands on the strip.
    private func inView(_ app: XCUIApplication, _ channel: String) -> XCUIElement {
        let lines = app.staticTexts.matching(labelContains(channel))
        XCTAssertTrue(lines.firstMatch.waitForExistence(timeout: 20), "the guide had no programme on \(channel)")
        let strip = demoStrip(app).frame.maxY
        let shown = lines.allElementsBoundByIndex.first { $0.isHittable && $0.frame.minY >= strip }
        XCTAssertNotNil(shown, "no programme on \(channel) was on the screen")
        return shown ?? lines.firstMatch
    }

    /// What says that the sheet a row opened is up, by its title: on an iPhone its bar. On an iPad's regular width the
    /// row opens in the column beside its list instead, which has no bar of its own: its close, the one on the screen
    /// (`columnTitle`).
    private func opened(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        onAnIPad ? closeOf(app, title) : app.navigationBars[title]
    }

    /// The close of that sheet, or of that column.
    private func closeOf(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        onAnIPad ? app.buttons.matching(identifier: "sheet-close").firstMatch : app.navigationBars[title].buttons["閉じる"]
    }

    /// On an iPad the search field, while it holds words, stands in the window's bar where the tabs were (iPadOS 27),
    /// and clearing it with its own button brings them back. Where the tabs stay away while the field is in use, words
    /// or none (iPadOS 18), or stay under the keyboard the field keeps up (iPadOS 17, whose tabs are a bar at the
    /// bottom, where a tap meant for a tab types a letter), its キャンセル brings them back. An iPhone's tab bar stays
    /// under it.
    private func clearTheSearchOnAnIPad(_ app: XCUIApplication) {
        guard onAnIPad else { return }
        let clear = app.searchFields.firstMatch.buttons.firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 10), "the search field had nothing to clear it with")
        clear.tap()
        let cancel = app.navigationBars.buttons["キャンセル"]
        if !canBeTapped(app.tab(.guide), within: 2), cancel.exists { cancel.tap() }
    }

    /// Whether an element comes to be there and uncovered, as a tap needs it, within so many seconds.
    private func canBeTapped(_ element: XCUIElement, within seconds: TimeInterval) -> Bool {
        let uncovered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"),
                                                  object: element)
        return XCTWaiter().wait(for: [uncovered], timeout: seconds) == .completed
    }

    /// A row of a form, which reads as its name and its value joined: by "、" from iOS 18, by ", " on iOS 17.
    private func formRow(_ app: XCUIApplication, _ name: String, _ value: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label IN %@", [name + "、" + value, name + ", " + value])).firstMatch
    }

    /// The search's field, tapped and ready for words. Where the bar has no room for it beside the tabs, as an iPad's in
    /// portrait under iPadOS 18, whose tabs float in the bar, the bar folds it into a magnifier named 検索, which brings
    /// it out.
    private func openTheSearch(_ app: XCUIApplication) -> XCUIElement {
        let field = app.searchFields.firstMatch
        let folded = app.navigationBars.buttons["検索"]
        for _ in 0..<20 where !field.exists {
            if folded.exists { folded.tap() }
            _ = field.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(field.exists, "the search field never appeared")
        field.tap()
        return field
    }

    /// Whether a picker's row shows this choice, which it gives as its label or as its value.
    private func says(_ picker: XCUIElement, _ choice: String) -> Bool {
        picker.label.contains(choice) || (picker.value as? String)?.contains(choice) == true
    }

    /// Whether a picker's row comes to be there and to show this choice.
    private func comes(_ picker: XCUIElement, toSay choice: String) -> Bool {
        let shows = NSPredicate(format: "exists == true AND (label CONTAINS %@ OR value CONTAINS %@)", choice, choice)
        let shown = XCTNSPredicateExpectation(predicate: shows, object: picker)
        return XCTWaiter().wait(for: [shown], timeout: 20) == .completed
    }

    /// Picks a choice from a picker's menu, and waits for its row to show it.
    private func pick(_ choice: String, from picker: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(picker.waitForExistence(timeout: 20), "there was no picker to pick \(choice) from")
        picker.tap()
        let offered = app.buttons[choice]
        XCTAssertTrue(offered.waitForExistence(timeout: 10), "the picker did not offer \(choice)")
        offered.tap()
        XCTAssertTrue(comes(picker, toSay: choice), "the picker was \(picker.debugDescription)")
    }

    /// The bar of the sheet that reserves by time, which is a sheet on an iPad too.
    private func byTimeBar(_ app: XCUIApplication) -> XCUIElement {
        app.navigationBars["時刻を指定して予約"]
    }

    /// One of that sheet's pickers: `destination`, `broadcasting` or `station`.
    private func byTimePicker(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.buttons.matching(identifier: "by-time-" + name).firstMatch
    }

    /// Opens that sheet from the reservations' tab, which is up.
    private func openTheByTimeSheet(_ app: XCUIApplication) {
        let open = app.buttons["reserve-by-time"]
        XCTAssertTrue(open.waitForExistence(timeout: 20), "the reservations' screen had no way to reserve by time")
        open.tap()
        XCTAssertTrue(byTimeBar(app).waitForExistence(timeout: 10), "the sheet did not open")
    }

    /// Presses that sheet's 予約する once it can be: it is held while the recorder works.
    private func pressReserveByTime(_ app: XCUIApplication) {
        let reserve = app.buttons["by-time-reserve"]
        scroll(app, to: reserve)
        XCTAssertTrue(reserve.exists, "the sheet had no 予約する")
        let enabled = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: reserve)
        wait(for: [enabled], timeout: 30)
        reserve.tap()
    }

    /// Waits for the next hour where this one is about to end. That sheet opens on the next full hour, which would pass
    /// under a test that reserves the same hour twice.
    private func awayFromTheHoursEnd() {
        let left = 3600 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 3600)
        if left < 180 { Thread.sleep(forTimeInterval: left + 1) }
    }

    /// The line under a programme's title in the guide's list, by the channel it starts with. It is one text
    /// with the marks and the genre, so the channel's name is not a text of its own there.
    private func channelLine(_ app: XCUIApplication, _ channel: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", channel)).firstMatch
    }

    /// A row further down a form is not there to find until it has been scrolled into view.
    private func scroll(_ app: XCUIApplication, to element: XCUIElement) {
        for _ in 0..<8 where !element.waitForExistence(timeout: 2) || !element.isHittable {
            app.swipeUp()
        }
    }

    /// The same for a row further up, once a form has been scrolled down.
    private func scrollBack(_ app: XCUIApplication, to element: XCUIElement) {
        for _ in 0..<8 where !element.waitForExistence(timeout: 2) || !element.isHittable {
            app.swipeDown()
        }
    }

    /// A row of a list that was left scrolled somewhere earlier: looked for back up the list first, then down it.
    private func find(_ app: XCUIApplication, _ element: XCUIElement) {
        scrollBack(app, to: element)
        scroll(app, to: element)
    }

    /// A device's row on the settings screen, which opens its page: `recorder` or `tv`.
    private func deviceRow(_ app: XCUIApplication, _ device: String) -> XCUIElement {
        app.buttons["settings-" + device]
    }

    /// A device's page, `recorder` or `tv`, while it is up.
    private func page(_ app: XCUIApplication, _ device: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "settings-\(device)-page").firstMatch
    }

    /// The settings screen itself, from its tab. The tab keeps up a device's page it was left on, which is gone back
    /// from by its bar's one button.
    private func openTheSettings(_ app: XCUIApplication) {
        app.tab(.settings).tap()
        for title in ["レコーダー", "テレビ"] {
            let bar = app.navigationBars[title]
            if bar.waitForExistence(timeout: 1) { bar.buttons.firstMatch.tap() }
        }
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 10), "the settings screen did not come up")
    }

    /// A device's page, `recorder` or `tv`, opened from its row at the top of the settings screen.
    private func openThePage(_ app: XCUIApplication, of device: String) {
        openTheSettings(app)
        let row = deviceRow(app, device)
        scrollBack(app, to: row)
        XCTAssertTrue(row.exists, "the settings had no row for the \(device)")
        row.tap()
        XCTAssertTrue(page(app, device).waitForExistence(timeout: 10), "the \(device)'s row opened no page")
    }

    /// Presses レコーダーとテレビを探す in the settings, once it can be pressed -- the demo's own connect holds it
    /// back -- and hands back the demo's television's row, which says its model and its address.
    private func searchForTheDemosTelevision(_ app: XCUIApplication) -> XCUIElement {
        let search = app.buttons["レコーダーとテレビを探す"]
        find(app, search)
        XCTAssertTrue(search.exists, "the settings had no search")
        let enabled = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: search)
        wait(for: [enabled], timeout: 30)
        search.tap()
        // The rows found come under the search's own section, which on a short screen can be below the screen's end,
        // where they are not there to find until they have been scrolled to.
        let found = app.buttons.matching(labelContains(Self.demoTVHost)).firstMatch
        scroll(app, to: found)
        XCTAssertTrue(found.waitForExistence(timeout: 20), "the demo's search did not list its television")
        XCTAssertTrue(found.label.contains("KJ-SAMPLE"), "the demo's television's row was \(found.label)")
        return found
    }

    /// Adds the demo's television from the settings, which are up: the row its search lists, and the demo's number.
    private func addTheDemosTelevision(_ app: XCUIApplication) {
        searchForTheDemosTelevision(app).tap()
        let number = app.textFields["4 桁の番号"]
        XCTAssertTrue(number.waitForExistence(timeout: 20), "the sheet did not go straight to the number")
        number.tap()
        app.type("1234", into: number, thenPress: app.buttons["登録する"])
        XCTAssertTrue(app.navigationBars["テレビを追加"].waitForNonExistence(timeout: 20), "the sheet did not close")
    }

    /// The guide's broadcasting type and channel menu, by what its title says.
    private func guideMenu(_ app: XCUIApplication, _ heading: String) -> XCUIElement {
        app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", heading)).firstMatch
    }

    /// No recorder, no MAC and no television, so the tutorial is the first thing up: a television saved on this
    /// simulator would keep it down, and ending the demo would connect to that television on the Mac's LAN.
    /// `-demoData` is deliberately not passed: the argument domain outranks what the app writes, and the app has
    /// to be able to turn the demo on itself. The broadcasting type and the orders are pinned, since the app
    /// keeps them between launches and a test that switched to CS would otherwise start the next one there.
    /// `textSize` is a content size category's name, for the reader's text size. `guideMode` is the guide's form, `list`
    /// or `grid`, pinned at the start as the rest are: the app reads it once, as it starts. `also` is whatever else a
    /// test starts the app with.
    private func launchWithoutARecorder(textSize: String? = nil, guideMode: String = "list",
                                        also arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-recorderHost", "", "-recorderMac", "", "-tvHost", "", "-tvMac", "",
                               "-startTab", "guide", "-guideMode", guideMode]
            + ScreenshotTests.pinned
            + (textSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? [])
            + arguments
        app.launch()
        // A previous run on this simulator may have left the demo on. The tutorial comes up only at launch,
        // so once the demo is over the app is launched again.
        if demoStrip(app).waitForExistence(timeout: 10) {
            endTheDemo(app)
            _ = app.staticTexts["レコーダーが追加されていません"].waitForExistence(timeout: 30)
            app.terminate()
            app.launch()
        }
        return app
    }

    private func startTheDemo(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["RecBridge"].waitForExistence(timeout: 20), "the tutorial did not come up")
        // At a large text size it is further down the tutorial's list than the screen reaches, and a list row
        // is not there to find until it has been scrolled to. Waiting for the tutorial first rather than for
        // the button: the button's own wait would run its full length there before the scroll began.
        let tryDemo = app.buttons["サンプルデータで試す"]
        scroll(app, to: tryDemo)
        XCTAssertTrue(tryDemo.exists, "the tutorial did not offer the demo")
        tryDemo.tap()

        XCTAssertTrue(demoStrip(app).waitForExistence(timeout: 30), "nothing said the data was invented")
        let invented = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "サンプル")).firstMatch
        XCTAssertTrue(invented.waitForExistence(timeout: 30), "the guide did not fill")
    }

    /// Taps 終了 on the strip once it can be: it is held off while the demo's own connect is under way.
    private func endTheDemo(_ app: XCUIApplication) {
        let end = app.buttons["終了"]
        XCTAssertTrue(end.waitForExistence(timeout: 30), "the strip had no 終了")
        let enabled = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: end)
        wait(for: [enabled], timeout: 30)
        end.tap()
    }

    private func demoStrip(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts["サンプルデータを表示しています"]
    }

    private func addressField(_ app: XCUIApplication) -> XCUIElement {
        app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "192.168.1.10")).firstMatch
    }

    private func macField(_ app: XCUIApplication) -> XCUIElement {
        app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "接続時に自動で記録")).firstMatch
    }
}
