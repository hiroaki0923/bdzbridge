import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The summary of what a television can do (`TVCapabilities.summary`), decided from what was read alone: each line by
/// the rule the app sends by, from values built by hand, and from the demo's television, newer and older, registered
/// and not.
final class TVCapabilitySummaryTests: XCTestCase {
    typealias Trial = TVCapabilities.Trial

    /// What a newer television lists: every method the app sends, in the versions it sends them.
    private static let newer: [String: [(String, String)]] = [
        "system": [("getPowerStatus", "1.0"), ("getStorageList", "1.1"), ("getRemoteControllerInfo", "1.0")],
        "recording": [("getScheduleList", "1.0"), ("getScheduleList", "1.1"), ("addSchedule", "1.1"),
                      ("addSchedule", "1.2"), ("deleteSchedule", "1.1"), ("getConflictScheduleList", "1.0")],
        "avContent": [("getContentList", "1.5"), ("setDeleteProtection", "1.0"), ("deleteContent", "1.0")],
        "accessControl": [("actRegister", "1.0")],
    ]

    /// A newer television's places for keys: 405 where it takes them, 404 at the other.
    private static let keysAtTheFirst = [place("/sony/ircc", 405), place("/sony/IRCC", 404)]

    private static func place(_ path: String, _ status: Int?) -> TVCapabilities.KeyPlace {
        TVCapabilities.KeyPlace(path: path, status: status, answer: status.map(String.init) ?? "応答なし")
    }

    private func capabilities(listing: [String: [(String, String)]] = newer, unread: Set<String> = [],
                              trials: [Trial]?,
                              keys: [TVCapabilities.KeyPlace] = keysAtTheFirst) -> TVCapabilities {
        let services = TVCapabilities.servicesAsked.map { name in
            unread.contains(name)
                ? TVCapabilities.Service(name: name, versions: [], methods: [], failure: "読めませんでした（HTTP 404）")
                : TVCapabilities.Service(name: name, versions: ["1.0"], methods: (listing[name] ?? []).map {
                    TVCapabilities.Method(name: $0.0, version: $0.1, parameters: [], results: [])
                })
        }
        return TVCapabilities(model: "KDL-SAMPLE", interfaceVersion: "2.4.0", power: "active",
                              recordingStatus: "notStarted", wakeOnLAN: "あり", keysGo: "/sony/ircc",
                              keyPlaces: keys, services: services, trials: trials)
    }

    /// A read that answered `rows` rows, of which the app's reader took `taken`, every one by default.
    private func read(_ read: TVCapabilities.Read, _ version: String, rows: Int = 1, taken: Int? = nil) -> Trial {
        var trial = Trial(read, version)
        (trial.rows, trial.taken) = (rows, taken ?? rows)
        return trial
    }

    private func failed(_ read: TVCapabilities.Read, _ version: String, code: Int) -> Trial {
        var trial = Trial(read, version)
        trial.failed(ScalarError.rpc(method: read.method, version: version, code: code, message: "Not Here"))
        return trial
    }

    /// Every read a newer television answers, in the order the app tries them, with any of them put in place of the
    /// one of the same read and version.
    private func trials(_ replacing: Trial...) -> [Trial] {
        let all = [read(.disk, "1.1"), read(.reservations, "1.1"), failed(.reservations, "1.0", code: 7),
                   read(.recordings, "1.5"), read(.recordings, "1.2"), read(.recordings, "1.0"),
                   read(.stations("td"), "1.0", rows: 12), read(.stations("bs"), "1.0", rows: 8),
                   read(.stations("cs"), "1.0", rows: 0), read(.clash, "1.0", rows: 0)]
        return all.map { trial in replacing.first { $0.read == trial.read && $0.version == trial.version } ?? trial }
    }

    /// The line of `label`, as the copied text says it after the label: `value（note）`.
    private func value(_ label: String, of capabilities: TVCapabilities,
                       file: StaticString = #filePath, line: UInt = #line) -> String? {
        let found = capabilities.summary.filter { $0.label == label }
        XCTAssertEqual(found.count, 1, "\(label) is not one line of the summary", file: file, line: line)
        return found.first.map { String($0.said.dropFirst(label.count + 2)) }
    }

    /// The few words a line's value is one of: the rest is its note.
    private static let values: Set<String> = ["読めます", "一部だけ読めます", "読めません", "調べていません", "機能があります",
                                              "機能が見当たりません", "分かりません", "できません"]

    func testEachThingTheAppDoesIsOneLineInTheOrderItIsUsed() {
        let summary = capabilities(trials: trials()).summary
        XCTAssertEqual(summary.map(\.label), [
            "予約の一覧", "予約の追加", "予約の変更", "予約の削除", "局の一覧", "USB ハードディスク", "録画の一覧", "録画の保護",
            "録画の削除", "リモコン",
        ])
        XCTAssertEqual(capabilities(trials: nil).about, [TVCapabilities.Line(label: "機種", value: "KDL-SAMPLE（2.4.0）"),
                                                         TVCapabilities.Line(label: "電源", value: "active")])
    }

    /// Each line is a value of a few words, and a note of what it goes by; the copied text puts the note in brackets,
    /// and a line with none without them.
    func testEachLineIsAShortValueWithANote() {
        let all = [capabilities(trials: trials()), capabilities(trials: nil),
                   capabilities(unread: ["system", "recording", "avContent"],
                                trials: trials(failed(.disk, "1.1", code: 7))),
                   capabilities(listing: [:], trials: trials(failed(.reservations, "1.1", code: 7)),
                                keys: [Self.place("/sony/ircc", 404), Self.place("/sony/IRCC", 404)]),
                   capabilities(trials: trials(failed(.clash, "1.0", code: 7),
                                               read(.recordings, "1.5", rows: 3, taken: 2),
                                               failed(.stations("bs"), "1.0", code: 3)))]
        for line in all.flatMap(\.summary) {
            XCTAssertTrue(Self.values.contains(line.value), "\(line.label): \(line.value)")
            XCTAssertNotNil(line.note, line.label)
        }
        XCTAssertEqual(TVCapabilities.Line(label: "予約の一覧", value: "読めます", note: "getScheduleList 1.1").said,
                       "予約の一覧: 読めます（getScheduleList 1.1）")
        XCTAssertEqual(TVCapabilities.Line(label: "電源", value: "active").said, "電源: active")
    }

    /// A read is said in the version the app would end on: the next of its versions only after 12 or 14, the first
    /// that answered or failed otherwise, or the last. A version listed and answered with an error is not gone on to
    /// where an earlier one answered.
    func testAReadIsSaidInTheVersionTheAppWouldEndOn() {
        let cases: [([Trial], String, String)] = [
            (trials(), "予約の一覧", "読めます（getScheduleList 1.1）"),
            (trials(failed(.reservations, "1.1", code: 14), read(.reservations, "1.0")), "予約の一覧",
             "読めます（getScheduleList 1.0）"),
            (trials(failed(.reservations, "1.1", code: 12), read(.reservations, "1.0")), "予約の一覧",
             "読めます（getScheduleList 1.0）"),
            (trials(failed(.reservations, "1.1", code: 7), read(.reservations, "1.0")), "予約の一覧",
             "読めません（getScheduleList 1.1、エラー 7）"),
            (trials(failed(.reservations, "1.1", code: 12), failed(.reservations, "1.0", code: 7)), "予約の一覧",
             "読めません（getScheduleList 1.0、エラー 7）"),
            (trials(), "録画の一覧", "読めます（getContentList 1.5）"),
            (trials(failed(.recordings, "1.5", code: 14)), "録画の一覧", "読めます（getContentList 1.2）"),
            (trials(failed(.recordings, "1.5", code: 14), failed(.recordings, "1.2", code: 12)), "録画の一覧",
             "読めます（getContentList 1.0）"),
            (trials(failed(.recordings, "1.5", code: 12), failed(.recordings, "1.2", code: 12),
                    failed(.recordings, "1.0", code: 12)), "録画の一覧", "読めません（getContentList 1.0、エラー 12）"),
            (trials(failed(.recordings, "1.5", code: 41020)), "録画の一覧", "読めません（getContentList 1.5、エラー 41020）"),
            (trials(), "USB ハードディスク", "読めます（getStorageList 1.1）"),
            (trials(failed(.disk, "1.1", code: 12)), "USB ハードディスク", "読めません（getStorageList 1.1、エラー 12）"),
        ]
        for (tried, label, said) in cases {
            XCTAssertEqual(value(label, of: capabilities(trials: tried)), said)
        }
    }

    /// Rows the app's reader does not take are said: some of them as partly read, all of them as not read. A list
    /// with no rows is read; a disk with no row is not, as the app has nothing to take of it.
    func testRowsTheAppDoesNotTakeAreSaid() {
        XCTAssertEqual(value("録画の一覧", of: capabilities(trials: trials(read(.recordings, "1.5", rows: 3, taken: 2)))),
                       "一部だけ読めます（getContentList 1.5、3 件中 2 件）")
        XCTAssertEqual(value("予約の一覧", of: capabilities(trials: trials(read(.reservations, "1.1", rows: 3, taken: 0)))),
                       "読めません（getScheduleList 1.1、3 件中 0 件）")
        XCTAssertEqual(value("予約の一覧", of: capabilities(trials: trials(read(.reservations, "1.1", rows: 0)))),
                       "読めます（getScheduleList 1.1）")
        XCTAssertEqual(value("USB ハードディスク", of: capabilities(trials: trials(read(.disk, "1.1", rows: 0)))),
                       "読めません（getStorageList 1.1、0 件）")
        XCTAssertEqual(value("USB ハードディスク", of: capabilities(trials: trials(read(.disk, "1.1", taken: 0)))),
                       "読めません（getStorageList 1.1、1 件中 0 件）")
    }

    /// With no registration nothing was tried: the lines that need a trial say so, and the lines a listing decides
    /// still say, the version of a reservation by the version the television lists its reservations in.
    func testWithNoRegistrationWhatNeedsATrialWasNotLookedAtAndTheListingsStillSay() {
        let summary = capabilities(trials: nil).summary
        XCTAssertEqual(summary.map(\.said), [
            "予約の一覧: 調べていません（テレビの登録がないため）",
            "予約の追加: 機能があります（addSchedule 1.1）",
            "予約の変更: 機能があります（addSchedule 1.2）",
            "予約の削除: 機能があります（deleteSchedule 1.1）",
            "局の一覧: 調べていません（テレビの登録がないため）",
            "USB ハードディスク: 調べていません（テレビの登録がないため）",
            "録画の一覧: 調べていません（テレビの登録がないため）",
            "録画の保護: 機能があります（setDeleteProtection 1.0）",
            "録画の削除: 機能があります（deleteContent 1.0）",
            "リモコン: 機能があります（getRemoteControllerInfo 1.0、送り先 /sony/ircc）",
        ])
        // An older one lists its reservations in 1.0 alone: a reservation is looked for in 1.0, and a change by the
        // listing, which says nothing of a reservation by its times.
        let older = capabilities(listing: ["recording": [("getScheduleList", "1.0"), ("addSchedule", "1.0"),
                                                         ("deleteSchedule", "1.0")]], trials: nil)
        XCTAssertEqual(value("予約の追加", of: older), "機能があります（addSchedule 1.0）")
        XCTAssertEqual(value("予約の変更", of: older), "機能が見当たりません（addSchedule 1.2）")
        XCTAssertEqual(value("予約の削除", of: older), "機能があります（deleteSchedule 1.0）")
    }

    /// What the app only sends is said by whether the television lists it, in the first version the app sends it in;
    /// where not, with the versions looked for; and a service that could not be read says that it is not known.
    func testWhatIsOnlySentIsSaidByTheListing() {
        let none = capabilities(listing: ["recording": [("getScheduleList", "1.1")]], trials: trials())
        XCTAssertEqual(value("予約の追加", of: none), "機能が見当たりません（addSchedule 1.1）")
        XCTAssertEqual(value("予約の変更", of: none), "機能が見当たりません（addSchedule 1.2）")
        XCTAssertEqual(value("予約の削除", of: none), "機能が見当たりません（deleteSchedule 1.1、1.0）")
        XCTAssertEqual(value("録画の保護", of: none), "機能が見当たりません（setDeleteProtection 1.0）")
        XCTAssertEqual(value("録画の削除", of: none), "機能が見当たりません（deleteContent 1.0）")
        let olderDelete = capabilities(listing: ["recording": [("deleteSchedule", "1.0")]], trials: trials())
        XCTAssertEqual(value("予約の削除", of: olderDelete), "機能があります（deleteSchedule 1.0）")
        let unread = capabilities(unread: ["recording", "avContent"], trials: trials())
        for label in ["予約の追加", "予約の変更", "予約の削除"] {
            XCTAssertEqual(value(label, of: unread), "分かりません（recording を読めなかったため）", label)
        }
        XCTAssertEqual(value("録画の保護", of: unread), "分かりません（avContent を読めなかったため）")
        XCTAssertEqual(value("予約の一覧", of: unread), "読めます（getScheduleList 1.1）", "a trial went by the listing")
    }

    /// A write the app makes only after a read or a question cannot be made where that cannot: a reservation after
    /// the disk, the list and the question, a change and a delete after the list, and a recording's protect and
    /// delete after the disk and the recordings. A disk answered with 12 or 14 stops nothing: the app goes on with it
    /// not known.
    func testAWriteAfterAReadThatCannotBeMadeCannotBeMade() {
        let noDisk = capabilities(trials: trials(failed(.disk, "1.1", code: 7)))
        XCTAssertEqual(value("予約の追加", of: noDisk), "できません（USB ハードディスクを読めないため）")
        XCTAssertEqual(value("録画の一覧", of: noDisk), "読めません（USB ハードディスクを読めないため）")
        XCTAssertEqual(value("録画の保護", of: noDisk), "できません（録画の一覧を読めないため）")
        XCTAssertEqual(value("予約の変更", of: noDisk), "機能があります（addSchedule 1.2）")

        let olderDisk = capabilities(trials: trials(failed(.disk, "1.1", code: 12)))
        XCTAssertEqual(value("予約の追加", of: olderDisk), "機能があります（addSchedule 1.1）")
        XCTAssertEqual(value("録画の一覧", of: olderDisk), "読めます（getContentList 1.5）")

        let noList = capabilities(trials: trials(failed(.reservations, "1.1", code: 40005)))
        for label in ["予約の追加", "予約の変更", "予約の削除"] {
            XCTAssertEqual(value(label, of: noList), "できません（予約の一覧を読めないため）", label)
        }
        XCTAssertEqual(value("録画の削除", of: noList), "機能があります（deleteContent 1.0）")

        // The question is no line of its own: it is said where it stops a reservation.
        let noQuestion = capabilities(trials: trials(failed(.clash, "1.0", code: 7)))
        XCTAssertEqual(value("予約の追加", of: noQuestion), "できません（予約の重なりの確認ができないため）")
        XCTAssertEqual(value("予約の変更", of: noQuestion), "機能があります（addSchedule 1.2）")

        let noRecordings = capabilities(trials: trials(read(.recordings, "1.5", rows: 2, taken: 0)))
        XCTAssertEqual(value("録画の削除", of: noRecordings), "できません（録画の一覧を読めないため）")
        let someRecordings = capabilities(trials: trials(read(.recordings, "1.5", rows: 2, taken: 1)))
        XCTAssertEqual(value("録画の削除", of: someRecordings), "機能があります（deleteContent 1.0）")
    }

    /// Reservations listed in 1.0 are made in 1.0 by their times, as the app sends them (`ScalarClient.send`), and are
    /// sent no change (`TVDriver.whyNot(changing:)`), whether the television lists 1.2 or not.
    func testATelevisionThatListsInTheOlderVersionReservesByTimesAndChangesNothing() {
        for with12 in [true, false] {
            let methods = [("getScheduleList", "1.0"), ("addSchedule", "1.0"), ("deleteSchedule", "1.0")]
                + (with12 ? [("addSchedule", "1.2")] : [])
            let older = capabilities(listing: ["recording": methods],
                                     trials: trials(failed(.reservations, "1.1", code: 14),
                                                    read(.reservations, "1.0")))
            XCTAssertEqual(value("予約の追加", of: older), "機能があります（addSchedule 1.0）")
            XCTAssertEqual(value("予約の変更", of: older),
                           "できません（予約の一覧を getScheduleList 1.0 で読むテレビには、変更を送らないため）",
                           "a television was said to change what the app never changes, with 1.2 listed: \(with12)")
            XCTAssertEqual(value("予約の削除", of: older), "機能があります（deleteSchedule 1.0）")
        }
    }

    /// Where the trials stopped for silence, what was not reached was not looked at; the read that met the silence
    /// says it.
    func testWhereTheTrialsStoppedTheRestWasNotLookedAt() {
        var silent = Trial(.reservations, "1.1")
        silent.failed(ScalarError.transport("timed out"))
        let stopped = capabilities(trials: [read(.disk, "1.1"), silent,
                                            Trial(label: "ここで止めました", failure: "テレビが答えないため")])
        XCTAssertEqual(value("予約の一覧", of: stopped), "読めません（getScheduleList 1.1、応答なし）")
        XCTAssertEqual(value("USB ハードディスク", of: stopped), "読めます（getStorageList 1.1）")
        for label in ["局の一覧", "録画の一覧"] {
            XCTAssertEqual(value(label, of: stopped), "調べていません（テレビが答えなくなったため）", label)
        }
        XCTAssertEqual(value("予約の追加", of: stopped), "できません（予約の一覧を読めないため）")
    }

    /// The stations by kind of broadcast: how many, more where the page was full, of how many where the app took only
    /// some, and a kind that could not be read or was not reached: read where every kind was read whole, in part
    /// where some kind was not, not where none was. And the question, not asked where no station was read, stops no
    /// reservation.
    func testTheStationsAreCountedByKind() {
        let counted = capabilities(trials: trials(read(.stations("td"), "1.0", rows: 3, taken: 2),
                                                  read(.stations("bs"), "1.0", rows: ScalarClient.stationsToAPage),
                                                  failed(.stations("cs"), "1.0", code: 3)))
        XCTAssertEqual(value("局の一覧", of: counted),
                       "一部だけ読めます（地上デジタル 3 局中 2 局、BS 50 局以上、CS 読めません、getContentList 1.0）")
        XCTAssertEqual(value("局の一覧", of: capabilities(trials: trials())),
                       "読めます（地上デジタル 12 局、BS 8 局、CS 0 局、getContentList 1.0）")
        let noKind = capabilities(trials: trials(failed(.stations("td"), "1.0", code: 3),
                                                 read(.stations("bs"), "1.0", rows: 2, taken: 0),
                                                 failed(.stations("cs"), "1.0", code: 3)))
        XCTAssertEqual(value("局の一覧", of: noKind),
                       "読めません（地上デジタル 読めません、BS 読めません、CS 読めません、getContentList 1.0）")
        let oneKind = capabilities(trials: [read(.disk, "1.1"), read(.reservations, "1.1"),
                                            read(.stations("td"), "1.0", rows: 12),
                                            Trial(label: "ここで止めました", failure: "テレビが答えないため")])
        XCTAssertEqual(value("局の一覧", of: oneKind),
                       "一部だけ読めます（地上デジタル 12 局、BS 調べていません、CS 調べていません、getContentList 1.0）")

        var notAsked = Trial(.clash, "1.0")
        notAsked.asked = false
        notAsked.failure = "局が読めなかったため、していません"
        let noStation = capabilities(trials: trials(read(.stations("td"), "1.0", rows: 0),
                                                    read(.stations("bs"), "1.0", rows: 0), notAsked))
        XCTAssertEqual(value("予約の追加", of: noStation), "機能があります（addSchedule 1.1）",
                       "a question not asked was taken for one that failed")
    }

    /// The remote: whether the television lists its keys, and where a key goes -- the first place a GET found
    /// anything but 404 at, as the app keeps the first that answers a key so. A 404 at both is no place to take a key;
    /// a place that did not answer first leaves where unknown.
    func testTheRemoteIsSaidByItsKeysAndWhereTheyGo() {
        let cases: [([TVCapabilities.KeyPlace], String)] = [
            (Self.keysAtTheFirst, "機能があります（getRemoteControllerInfo 1.0、送り先 /sony/ircc）"),
            ([Self.place("/sony/ircc", 404), Self.place("/sony/IRCC", 405)],
             "機能があります（getRemoteControllerInfo 1.0、送り先 /sony/IRCC）"),
            ([Self.place("/sony/ircc", 403), Self.place("/sony/IRCC", 404)],
             "機能があります（getRemoteControllerInfo 1.0、送り先 /sony/ircc）"),
            ([Self.place("/sony/ircc", 404), Self.place("/sony/IRCC", 404)], "機能が見当たりません（キーの送り先がありません）"),
            ([Self.place("/sony/ircc", nil), Self.place("/sony/IRCC", 405)],
             "機能があります（getRemoteControllerInfo 1.0、送り先は分かりません）"),
        ]
        for (keys, said) in cases {
            XCTAssertEqual(value("リモコン", of: capabilities(trials: nil, keys: keys)), said)
        }
        XCTAssertEqual(value("リモコン", of: capabilities(listing: [:], trials: nil)),
                       "機能が見当たりません（getRemoteControllerInfo 1.0）")
        XCTAssertEqual(value("リモコン", of: capabilities(unread: ["system"], trials: nil)),
                       "分かりません（system を読めなかったため）")
    }

    // MARK: - the demo's television

    private static let station = DemoTV.Station(serviceID: 0x428, name: "見せてはならない局")

    private func demoTV(older: Bool) async -> DemoTV {
        let television = DemoTV(stations: [Self.station],
                                recordings: [DemoTV.Recording(contentID: 7, title: "見せてはならない題名",
                                                              station: Self.station.name,
                                                              start: Date(timeIntervalSince1970: 1_793_534_400),
                                                              sizeMB: 624, protected: true)],
                                older: older)
        await television.put([DemoTV.Schedule(id: "recording.3", serviceID: Self.station.serviceID,
                                              station: Self.station.name, title: "見せてはならない題名",
                                              start: Date(timeIntervalSince1970: 1_793_534_400), eventId: 5)])
        await television.knows("BDBridge:test", cookie: "kept")
        return television
    }

    private func read(_ television: DemoTV, registered: Bool) async -> TVCapabilities {
        let credentials = registered
            ? MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept", cookieReceived: Date(),
                                                cookieMaxAge: 1_209_600))
            : MemoryTVCredentials()
        return await ScalarClient(host: Stub.host, transport: television, credentials: credentials).capabilities(knownAs: nil)
    }

    func testTheDemosNewerTelevisionCanDoAllOfIt() async {
        let capabilities = await read(await demoTV(older: false), registered: true)
        XCTAssertEqual(capabilities.about.map(\.said), ["機種: \(DemoTV.model)（5.7.0）", "電源: standby"])
        typealias Line = TVCapabilities.Line
        XCTAssertEqual(capabilities.summary, [
            Line(label: "予約の一覧", value: "読めます", note: "getScheduleList 1.1"),
            Line(label: "予約の追加", value: "機能があります", note: "addSchedule 1.1"),
            Line(label: "予約の変更", value: "機能があります", note: "addSchedule 1.2"),
            Line(label: "予約の削除", value: "機能があります", note: "deleteSchedule 1.1"),
            Line(label: "局の一覧", value: "読めます", note: "地上デジタル 1 局、BS 0 局、CS 0 局、getContentList 1.0"),
            Line(label: "USB ハードディスク", value: "読めます", note: "getStorageList 1.1"),
            Line(label: "録画の一覧", value: "読めます", note: "getContentList 1.5"),
            Line(label: "録画の保護", value: "機能があります", note: "setDeleteProtection 1.0"),
            Line(label: "録画の削除", value: "機能があります", note: "deleteContent 1.0"),
            Line(label: "リモコン", value: "機能があります", note: "getRemoteControllerInfo 1.0、送り先 /sony/ircc"),
        ])
    }

    /// As a 2014 set: its reservations in 1.0, made by their times and never changed; no disk to read; its
    /// recordings in 1.2; and its keys at `/sony/IRCC`.
    func testTheDemosOlderTelevisionSaysWhatItCannotDo() async {
        let capabilities = await read(await demoTV(older: true), registered: true)
        XCTAssertEqual(capabilities.summary.map(\.said), [
            "予約の一覧: 読めます（getScheduleList 1.0）",
            "予約の追加: 機能があります（addSchedule 1.0）",
            "予約の変更: できません（予約の一覧を getScheduleList 1.0 で読むテレビには、変更を送らないため）",
            "予約の削除: 機能があります（deleteSchedule 1.0）",
            "局の一覧: 読めます（地上デジタル 1 局、BS 0 局、CS 0 局、getContentList 1.0）",
            "USB ハードディスク: 読めません（getStorageList 1.1、エラー 12）",
            "録画の一覧: 読めます（getContentList 1.2）",
            "録画の保護: 機能があります（setDeleteProtection 1.0）",
            "録画の削除: 機能があります（deleteContent 1.0）",
            "リモコン: 機能があります（getRemoteControllerInfo 1.0、送り先 /sony/IRCC）",
        ])
    }

    func testTheDemosTelevisionsNotRegisteredSayWhatTheyList() async {
        let newer = await read(await demoTV(older: false), registered: false)
        XCTAssertEqual(newer.summary.map(\.said), [
            "予約の一覧: 調べていません（テレビの登録がないため）",
            "予約の追加: 機能があります（addSchedule 1.1）",
            "予約の変更: 機能があります（addSchedule 1.2）",
            "予約の削除: 機能があります（deleteSchedule 1.1）",
            "局の一覧: 調べていません（テレビの登録がないため）",
            "USB ハードディスク: 調べていません（テレビの登録がないため）",
            "録画の一覧: 調べていません（テレビの登録がないため）",
            "録画の保護: 機能があります（setDeleteProtection 1.0）",
            "録画の削除: 機能があります（deleteContent 1.0）",
            "リモコン: 機能があります（getRemoteControllerInfo 1.0、送り先 /sony/ircc）",
        ])
        let older = await read(await demoTV(older: true), registered: false)
        XCTAssertEqual(older.summary.map(\.said), [
            "予約の一覧: 調べていません（テレビの登録がないため）",
            "予約の追加: 機能があります（addSchedule 1.0）",
            "予約の変更: 機能が見当たりません（addSchedule 1.2）",
            "予約の削除: 機能があります（deleteSchedule 1.0）",
            "局の一覧: 調べていません（テレビの登録がないため）",
            "USB ハードディスク: 調べていません（テレビの登録がないため）",
            "録画の一覧: 調べていません（テレビの登録がないため）",
            "録画の保護: 機能があります（setDeleteProtection 1.0）",
            "録画の削除: 機能があります（deleteContent 1.0）",
            "リモコン: 機能があります（getRemoteControllerInfo 1.0、送り先 /sony/IRCC）",
        ])
    }

    /// The copied text: what the television is and what it can do first, the line that says the detail follows, and
    /// the detail -- everything else that was read, none of it lost and none of it said twice.
    func testTheCopiedTextHasTheSummaryThenTheDetail() async throws {
        let capabilities = await read(await demoTV(older: false), registered: true)
        let text = capabilities.report(app: "0.7 (1)")
        let lines = text.components(separatedBy: "\n")
        let divider = try XCTUnwrap(lines.firstIndex(of: "―― 以下は、お問い合わせ用の詳細です ――"))
        XCTAssertEqual(Array(lines[..<divider]),
                       ["RecBridge 0.7 (1)"] + capabilities.about.map(\.said) + [""] + capabilities.summary.map(\.said)
                       + [""])
        XCTAssertEqual(Array(lines[(divider + 1)...].prefix(4)), [
            "録画の状態: notStarted", "Wake-on-LAN の MAC: あり", "リモコンの送り先（機器の説明）: /sony/ircc",
            "リモコンの送り先の応答: /sony/ircc → 405、/sony/IRCC → 404",
        ])
        XCTAssertTrue(text.contains("\nrecording 1.0 1.1 1.2\n"), text)
        XCTAssertTrue(text.contains("\n読み取りの試し（"), text)
        XCTAssertTrue(text.contains("\ngetScheduleList 1.0: エラー 7（Illegal State）\n"), text)
    }
}
