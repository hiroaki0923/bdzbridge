import Foundation
import XCTest
@testable import RecBridgeModel
@testable import RecorderKit
import RecorderKitTesting

/// What a row of the reservations' list and of the recordings' says, and the line under the reservations' list, as
/// the model says them for every screen that lists them (`AppModel.listRow(for:)`, `ReservationsState.line`). How the
/// parts are laid out and joined is each platform's, and is not here.
@MainActor
final class ListRowsTests: XCTestCase {
    /// 21:00 on a Monday, Japanese time, which a stored time reads as.
    private let start = RecorderTime.parse("2026-11-23T21:00:00+09:00")!

    /// A model asked nothing: with a television saved where `television` says so, and the station every row here is
    /// on named as the guide would name it.
    private func aModel(television: Bool = false) throws -> AppModel {
        let bench = try aBench()
        let model = television
            ? bench.model(recorder: SilentRecorder(), television: NoTelevision(), credentials: MemoryTVCredentials())
            : bench.model(recorder: SilentRecorder())
        model.channelNames["2-1024"] = "サンプルテレビ"
        return model
    }

    /// The recorder's reservation of a programme on that station: 54 minutes in DR, once, to the internal disk, put in
    /// from an app, with no genre and nothing marked.
    private func aReservation() -> Reservation {
        Reservation(id: "0x0001", title: "番組", start: start, durationSec: 3240, repeatCode: "1", broadcastingType: 2,
                    serviceID: 1024, eventID: 7, qualityCode: 100, recording: false, conflict: false,
                    destination: RecorderDisk.internalID, creator: "2200")
    }

    /// The recorder's recording of a programme on that station: 54 minutes in DR on the internal disk, played to its
    /// end, with no size, no genre and nothing marked.
    private func aRecording() -> RecordedTitle {
        RecordedTitle(id: "12", title: "録画した番組", start: start, durationSec: 3240, broadcastingType: 2,
                      serviceID: 1024, qualityCode: 100, protected: false, isNew: false, recording: false,
                      destination: RecorderDisk.internalID)
    }

    // MARK: - a reservation's row

    /// Every part said, in order: the device, the disk, the station, the mode, the repeat by its label and the genre
    /// by its first level; with the key, the time, the length and the title.
    func testAReservationsRowSaysEveryPartInOrder() throws {
        let model = try aModel(television: true)
        var reservation = aReservation()
        reservation.destination = RecorderDisk.usbID
        reservation.repeatCode = "w1"
        reservation.genreCode = 0x3F
        let row = model.listRow(for: reservation)
        XCTAssertEqual(row.details, ["レコーダー", "USBHDD", "サンプルテレビ", "DR", "毎週(月)", "ドラマ"])
        XCTAssertEqual(row.id, rowKey("0x0001"))
        XCTAssertEqual(row.when, "21:00")
        XCTAssertEqual(row.length, "54分")
        XCTAssertEqual(row.title, "番組")
    }

    /// The device that holds the row is said only with a television saved, whichever device holds it.
    func testTheDeviceIsSaidOnlyWithATelevisionSaved() throws {
        var televisions = aReservation()
        televisions.device = .tv

        let alone = try aModel()
        XCTAssertEqual(alone.listRow(for: aReservation()).details, ["サンプルテレビ", "DR"])
        XCTAssertEqual(alone.listRow(for: televisions).details, ["サンプルテレビ", "DR"])

        let both = try aModel(television: true)
        XCTAssertEqual(both.listRow(for: aReservation()).details, ["レコーダー", "サンプルテレビ", "DR"])
        XCTAssertEqual(both.listRow(for: televisions).details, ["テレビ", "サンプルテレビ", "DR"])
        XCTAssertEqual(both.listRow(for: televisions).id, rowKey("0x0001", on: .tv))
    }

    /// The disk is said only of a recorder's row off its internal disk, by the slot's id while no disk in it is
    /// known.
    func testTheDiskIsSaidOnlyOffTheInternalDisk() throws {
        let model = try aModel()
        var usb = aReservation()
        usb.destination = RecorderDisk.usbID
        XCTAssertEqual(model.listRow(for: usb).details, ["USBHDD", "サンプルテレビ", "DR"])
        XCTAssertEqual(model.listRow(for: aReservation()).details, ["サンプルテレビ", "DR"])
        usb.device = .tv
        XCTAssertEqual(model.listRow(for: usb).details, ["サンプルテレビ", "DR"], "a television's row named a disk")
    }

    /// The repeat is said by its label, and not at all for none or for a code the tables do not know. Every name the
    /// codes give has a label, so none is ever said as it is.
    func testTheRepeatIsSaidByItsLabelButNotForNone() throws {
        let model = try aModel()
        var reservation = aReservation()
        for (name, code) in Codes.repeatCodes {
            reservation.repeatCode = code
            let label = try XCTUnwrap(Codes.repeatLabel[name], "\(name) has no label, and would be said as it is")
            let expected = name == "none" ? ["サンプルテレビ", "DR"] : ["サンプルテレビ", "DR", label]
            XCTAssertEqual(model.listRow(for: reservation).details, expected, name)
        }
        reservation.repeatCode = "w15"
        XCTAssertEqual(model.listRow(for: reservation).details.last, "月−金")
        reservation.repeatCode = "w9"
        XCTAssertEqual(model.listRow(for: reservation).details, ["サンプルテレビ", "DR"])
    }

    /// The genre is said by its first level, and not at all where the tables name none.
    func testTheGenreIsSaidByItsFirstLevelOnlyWhereTheTablesNameIt() throws {
        let model = try aModel()
        var reservation = aReservation()
        for (code, said) in [(0x30, "ドラマ"), (0x3F, "ドラマ"), (0x70, "アニメ／特撮"), (0x0F, "ニュース／報道")] {
            reservation.genreCode = code
            XCTAssertEqual(model.listRow(for: reservation).details, ["サンプルテレビ", "DR", said], "\(code)")
        }
        for code in [0xC0, 0xDF, nil] {
            reservation.genreCode = code
            XCTAssertEqual(model.listRow(for: reservation).details, ["サンプルテレビ", "DR"], "\(String(describing: code))")
        }
    }

    /// A station with no name is left out, and so is a mode the tables do not know.
    func testAnEmptyStationAndAnUnknownModeAreLeftOut() throws {
        let model = try aModel(television: true)
        model.channelNames["2-1024"] = ""
        var reservation = aReservation()
        reservation.repeatCode = "d"
        XCTAssertEqual(model.listRow(for: reservation).details, ["レコーダー", "DR", "毎日"])
        reservation.qualityCode = 9999
        XCTAssertEqual(model.listRow(for: reservation).details, ["レコーダー", "毎日"])
    }

    /// Dated, the time comes after its day, as the search's results say it; otherwise it is the time alone.
    func testADatedRowSaysItsDayBeforeItsTime() throws {
        let model = try aModel()
        XCTAssertEqual(model.listRow(for: aReservation()).when, "21:00")
        XCTAssertEqual(model.listRow(for: aReservation(), dated: true).when, "11/23(月) 21:00")
        XCTAssertEqual(model.listRow(for: aReservation(), dated: false).when, "21:00")
    }

    /// Each mark by what it marks, and none by the others.
    func testEachMarkIsMarkedByItsOwnFact() throws {
        let model = try aModel()
        let plain = model.listRow(for: aReservation())
        XCTAssertEqual([plain.recording, plain.conflict, plain.viewing, plain.madeByTheRecorder],
                       [false, false, false, false])

        var reservation = aReservation()
        reservation.recording = true
        var row = model.listRow(for: reservation)
        XCTAssertEqual([row.recording, row.conflict, row.viewing, row.madeByTheRecorder], [true, false, false, false])

        reservation = aReservation()
        reservation.conflict = true
        row = model.listRow(for: reservation)
        XCTAssertEqual([row.recording, row.conflict, row.viewing, row.madeByTheRecorder], [false, true, false, false])

        reservation = aReservation()
        reservation.kind = .viewing
        row = model.listRow(for: reservation)
        XCTAssertEqual([row.recording, row.conflict, row.viewing, row.madeByTheRecorder], [false, false, true, false])

        reservation = aReservation()
        reservation.creator = "1100"
        row = model.listRow(for: reservation)
        XCTAssertEqual([row.recording, row.conflict, row.viewing, row.madeByTheRecorder], [false, false, false, true])
    }

    /// The logo is the station's, where the guide has one.
    func testTheRowCarriesItsStationsLogo() throws {
        let model = try aModel()
        XCTAssertNil(model.listRow(for: aReservation()).logo)
        model.channelLogos["td-1024"] = Data([1, 2, 3])
        XCTAssertEqual(model.listRow(for: aReservation()).logo, Data([1, 2, 3]))
        var other = aReservation()
        other.serviceID = 1025
        XCTAssertNil(model.listRow(for: other).logo)
    }

    // MARK: - the reservations' screen

    /// Under the list: what the app is doing comes before what went wrong, and is said as it is; the recorder's
    /// problem comes before the television's, each said as a body; and with neither, nothing.
    func testTheLineSaysTheWorkBeforeAProblemAndTheRecordersBeforeTheTelevisions() throws {
        let model = try aModel(television: true)
        let state = ReservationsState(model: model)
        XCTAssertNil(state.line)

        model.tvHost?.problem = "テレビが応答しません"
        XCTAssertEqual(state.line, ReservationsState.Line(says: "テレビが応答しません。", isAProblem: true))
        model.recorderHost.problem = "レコーダーが応答しません"
        XCTAssertEqual(state.line, ReservationsState.Line(says: "レコーダーが応答しません。", isAProblem: true))

        let working = model.activities.begin("レコーダーに接続中…")
        XCTAssertEqual(state.line, ReservationsState.Line(says: "レコーダーに接続中…", isAProblem: false))
        model.activities.end(working)
        XCTAssertEqual(state.line?.says, "レコーダーが応答しません。")

        model.recorderHost.problem = nil
        XCTAssertEqual(state.line?.says, "テレビが応答しません。")
        model.tvHost?.problem = nil
        XCTAssertNil(state.line)
    }

    /// The way to the keyword conditions is held until the app is connected.
    func testTheWayToTheConditionsIsHeldUntilTheAppIsConnected() async throws {
        XCTAssertTrue(ReservationsState(model: try aModel()).holdsTheConditions)
        let (_, _, model) = try await connectedHome(guide: false)
        XCTAssertFalse(ReservationsState(model: model).holdsTheConditions)
    }

    // MARK: - a recording's row

    /// Every part said, in order: when and the disk before the station, the length, the size and the mode after it;
    /// with the key, the title and the marks.
    func testARecordingsRowSaysEveryPartInOrder() throws {
        let model = try aModel()
        var title = aRecording()
        title.destination = RecorderDisk.usbID
        title.sizeMB = 3000
        let row = model.listRow(for: title)
        XCTAssertEqual(row.beforeTheStation, ["11/23(月) 21:00", "USBHDD"])
        XCTAssertEqual(row.station, "サンプルテレビ")
        XCTAssertEqual(row.afterTheStation, ["54分", "3.0 GB", "DR"])
        XCTAssertEqual(row.id, rowKey("12"))
        XCTAssertEqual(row.title, "録画した番組")
        XCTAssertFalse(row.recording)
        XCTAssertFalse(row.protected)

        let internalDisk = model.listRow(for: aRecording())
        XCTAssertEqual(internalDisk.beforeTheStation, ["11/23(月) 21:00"])
        XCTAssertEqual(internalDisk.afterTheStation, ["54分", "DR"])
    }

    /// The marks before the title, each by its own fact.
    func testARecordingIsMarkedRecordingAndProtectedByItsOwnFacts() throws {
        let model = try aModel()
        var title = aRecording()
        title.recording = true
        XCTAssertEqual([model.listRow(for: title).recording, model.listRow(for: title).protected], [true, false])
        title = aRecording()
        title.protected = true
        XCTAssertEqual([model.listRow(for: title).recording, model.listRow(for: title).protected], [false, true])
    }

    /// The length is left out where it is not known, which is of a recording a television is making; a recorder's
    /// says what it was set to from the start. A television's row is named by the device in the disk's place.
    func testTheLengthIsLeftOutWhereItIsNotKnown() throws {
        let model = try aModel()
        var title = aRecording()
        title.recording = true
        XCTAssertEqual(model.listRow(for: title).afterTheStation, ["54分", "DR"])

        title.device = .tv
        title.channelName = "テレビの局"
        let making = model.listRow(for: title)
        XCTAssertEqual(making.beforeTheStation, ["11/23(月) 21:00", "テレビ"])
        XCTAssertEqual(making.station, "テレビの局")
        XCTAssertEqual(making.afterTheStation, ["DR"])
        title.recording = false
        XCTAssertEqual(model.listRow(for: title).afterTheStation, ["54分", "DR"])
    }

    /// What is not known is left out: the station's name, the size and the mode.
    func testARecordingLeavesOutWhatItDoesNotKnow() throws {
        let model = try aModel()
        var title = aRecording()
        title.channelName = ""
        title.qualityCode = 9999
        let row = model.listRow(for: title)
        XCTAssertEqual(row.beforeTheStation, ["11/23(月) 21:00"])
        XCTAssertEqual(row.station, "")
        XCTAssertEqual(row.afterTheStation, ["54分"])
    }

    /// The watch state's word, 未視聴 marked as such, and how far it was watched only of one watched partway: not of
    /// one never played that holds a resume point all the same.
    func testTheWatchStateAndHowFarOnlyOfOneWatchedPartway() throws {
        let model = try aModel()
        var title = aRecording()
        title.resumeSec = 810
        title.isNew = true
        var row = model.listRow(for: title)
        XCTAssertEqual(row.watched, "未視聴")
        XCTAssertTrue(row.unwatched)
        XCTAssertNil(row.resume)

        title.isNew = false
        row = model.listRow(for: title)
        XCTAssertEqual(row.watched, "途中")
        XCTAssertFalse(row.unwatched)
        XCTAssertEqual(row.resume, 0.25)

        title.resumeSec = nil
        row = model.listRow(for: title)
        XCTAssertEqual(row.watched, "視聴済み")
        XCTAssertFalse(row.unwatched)
        XCTAssertNil(row.resume)
    }

    /// The genre by its first level, nil where the tables name none; the logo the station's, where it has one.
    func testARecordingsGenreAndLogo() throws {
        let model = try aModel()
        var title = aRecording()
        XCTAssertNil(model.listRow(for: title).genre)
        title.genreCode = 0x3F
        XCTAssertEqual(model.listRow(for: title).genre, "ドラマ")
        title.genreCode = 0xC0
        XCTAssertNil(model.listRow(for: title).genre)

        XCTAssertNil(model.listRow(for: title).logo)
        model.channelLogos["td-1024"] = Data([4, 5])
        XCTAssertEqual(model.listRow(for: title).logo, Data([4, 5]))
    }
}
