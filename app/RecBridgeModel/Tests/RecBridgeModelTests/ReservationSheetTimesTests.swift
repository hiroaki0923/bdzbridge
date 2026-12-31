import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The start and the end on a reservation's sheet (`ReservationSheetState.times`): offered for a recording made by its
/// times on either device and for no other, by the rules of the sheet that reserves by time (`PickedTimes`), and sent
/// only where they are other than the reservation's. What each device makes of the change is its driver's, held in
/// RecorderKit (`TVDriverTimesTests`, `RecorderTimesTests`).
@MainActor
final class ReservationSheetTimesTests: XCTestCase {
    private static let hour: TimeInterval = 3600
    private static let day = 24 * hour

    /// Nine in the evening in Japan at least two days from now, as the drivers' doors and the sheet read the clock.
    private static let start: Date = {
        let nine = 12 * hour
        return Date(timeIntervalSince1970: ((Date().timeIntervalSince1970 - nine) / day).rounded(.up) * day + nine
            + 2 * day)
    }()

    /// A sheet over a reservation made by its times on `device`, for an hour from `start`, repeated on its weekday.
    private func aSheet(on device: DeviceSlot) async throws -> (model: AppModel, sheet: ReservationSheetState) {
        let (_, _, model) = try await atHomeWithBothDevices()
        // A station neither device holds a reservation on, so that nothing is asked about one it overlaps.
        let taken = Set((rows(of: .recorder, in: model) + rows(of: .tv, in: model)).map(\.serviceID))
        let station = try XCTUnwrap(model.channels.first { !taken.contains($0.serviceID) })
        let times = ReservationTimes(broadcasting: "td", serviceID: station.serviceID, stationName: station.name,
                                     start: Self.start, durationSec: 3600)
        let made = await model.reserve(at: times, on: device, quality: "DR",
                                       repeating: Codes.weekdayRepeat(for: Self.start), disk: RecorderDisk.internalID)
        XCTAssertEqual(made, .made(saying: nil))
        try await until("the device was still busy") { !model.isBusy(for: device) }
        let row = try XCTUnwrap(rows(of: device, in: model).first { $0.title == times.title })
        let sheet = ReservationSheetState(reservation: row, model: model)
        await sheet.opened()
        return (model, sheet)
    }

    private func rows(of device: DeviceSlot, in model: AppModel) -> [Reservation] {
        device == .tv ? model.tvHost?.reservations ?? [] : model.reservations
    }

    /// The pickers start on the reservation's own times, by which nothing is offered; another start or another end
    /// offers the change, and the same ones put back take it away. Times that would be turned away are warned of, and
    /// hold it. The footer says what can be changed on the device.
    func testTheTimesAreOfferedForARowMadeByItsTimes() async throws {
        for device in [DeviceSlot.recorder, .tv] {
            let (_, sheet) = try await aSheet(on: device)
            XCTAssertEqual(sheet.times?.start, Self.start)
            XCTAssertEqual(sheet.times?.end, Self.start + Self.hour)
            XCTAssertEqual(sheet.timesLine(), .init(says: "60分", warning: false))
            XCTAssertFalse(sheet.changed)
            XCTAssertEqual(sheet.changeFooter, device == .tv
                ? "テレビの予約なので、開始・終了と毎回録画だけを変えられます。"
                : "時刻を指定した予約なので、開始・終了・録画モード・毎回録画を変えられます。"
                    + "開始か終了を変えると、新しい予約を作ってから、元の予約を削除します。")

            sheet.choose(end: Self.start + 1.5 * Self.hour)
            XCTAssertTrue(sheet.changed)
            XCTAssertEqual(sheet.timesLine(), .init(says: "90分", warning: false))
            sheet.choose(end: Self.start)
            XCTAssertFalse(sheet.changed, "a change of no length was offered")
            XCTAssertEqual(sheet.timesLine(), .init(says: ReservationTimes.noLength, warning: true))
            sheet.choose(end: Self.start + Self.hour)
            XCTAssertFalse(sheet.changed)

            // The end keeps its time of day, and falls on the next day.
            sheet.choose(start: Self.start + 2 * Self.hour + 31)
            XCTAssertEqual(sheet.times?.start, Self.start + 2 * Self.hour)
            XCTAssertEqual(sheet.timesLine(), .init(says: "1380分（終了は翌日）", warning: false))
            XCTAssertTrue(sheet.changed)
            XCTAssertFalse(sheet.changed(now: Self.start + 2 * Self.hour), "a start that has passed was offered")
            XCTAssertEqual(sheet.timesLine(now: Self.start + 2 * Self.hour)?.warning, true)
            sheet.choose(start: Self.start)
            XCTAssertFalse(sheet.changed)
            sheet.choose(start: Date(timeIntervalSince1970: 0), now: Self.start - Self.day)
            XCTAssertEqual(sheet.times?.start, Self.start - Self.day + 60)
        }
    }

    /// A weekly repeat stays while the start stays on its weekday, and goes back to none as the start moves to another,
    /// whose own is offered then, as on the sheet that reserves by time.
    func testAWeeklyRepeatGoesBackToNoneAsTheStartMovesToAnotherWeekday() async throws {
        for device in [DeviceSlot.recorder, .tv] {
            let (_, sheet) = try await aSheet(on: device)
            let own = Codes.weekdayRepeat(for: Self.start)
            XCTAssertEqual(sheet.repeating, own)
            sheet.choose(start: Self.start + 600)
            XCTAssertEqual(sheet.repeating, own)
            sheet.choose(start: Self.start + Self.day)
            XCTAssertEqual(sheet.repeating, "none")
            let offered = try XCTUnwrap(sheet.howItRecords).repeats
            XCTAssertEqual(offered, device == .tv ? TVDriver.repeats(byTimeAt: Self.start + Self.day)
                : RecorderDriver.repeats(byTimeAt: Self.start + Self.day))
            XCTAssertFalse(offered.contains(own))
        }
    }

    /// The change sent gives the device the times picked: the television's row changed under its id, the recorder's old
    /// one gone and one of the new times in its place. Made, it closes the sheet.
    func testTheChangeSentGivesTheDeviceTheTimesPicked() async throws {
        for device in [DeviceSlot.recorder, .tv] {
            let (model, sheet) = try await aSheet(on: device)
            let before = rows(of: device, in: model)
            sheet.choose(start: Self.start + Self.day)
            sheet.choose(end: Self.start + Self.day + 1800)
            sheet.sendTheChange()
            try await until("the change never came back") { sheet.requestLine == nil }
            XCTAssertTrue(sheet.done, sheet.failure ?? "something was said: \(sheet.asked?.message ?? "")")

            let after = rows(of: device, in: model)
            XCTAssertEqual(after.count, before.count)
            let made = after.filter { $0.start == Self.start + Self.day && $0.durationSec == 1800
                && $0.serviceID == sheet.reservation.serviceID && $0.eventID == nil }
            XCTAssertEqual(made.map(\.repeatName), ["none"])
            XCTAssertEqual(made.first?.id == sheet.reservation.id, device == .tv)
            XCTAssertEqual(after.contains { $0.id == sheet.reservation.id }, device == .tv)
        }
    }

    /// A change that leaves the times alone names none, so that the recorder's row is changed under its id.
    func testAChangeThatLeavesTheTimesKeepsTheRecordersRow() async throws {
        let (model, sheet) = try await aSheet(on: .recorder)
        sheet.quality = "SR"
        XCTAssertTrue(sheet.changed)
        sheet.sendTheChange()
        try await until("the change never came back") { sheet.requestLine == nil }
        XCTAssertTrue(sheet.done, sheet.failure ?? "no report")
        let row = try XCTUnwrap(model.reservations.first { $0.id == sheet.reservation.id })
        XCTAssertEqual(row.qualityName, "SR")
        XCTAssertEqual(row.start, Self.start)
    }

    /// A reservation that follows a programme is offered no times on either device, whatever is asked of the state, and
    /// nor is one made by its times that is over.
    func testAReservationThatFollowsAProgrammeIsOfferedNoTimes() async throws {
        let (_, _, model) = try await atHomeWithBothDevices()
        for device in [DeviceSlot.recorder, .tv] {
            let row = try XCTUnwrap(rows(of: device, in: model).first { $0.eventID != nil && $0.start > Date() })
            let sheet = ReservationSheetState(reservation: row, model: model)
            await sheet.opened()
            let repeats = sheet.howItRecords?.repeats
            sheet.choose(start: Self.start)
            sheet.choose(end: Self.start + 60)
            XCTAssertNil(sheet.times)
            XCTAssertNil(sheet.timesLine())
            XCTAssertFalse(sheet.changed)
            XCTAssertEqual(sheet.howItRecords?.repeats, repeats)
            XCTAssertEqual(sheet.changeFooter,
                           device == .tv ? "テレビの予約なので、毎回録画だけを変えられます。" : "番組追従はそのままです。")

            var over = row
            over.eventID = nil
            over.start = Date(timeIntervalSince1970: 0)
            XCTAssertNil(ReservationSheetState(reservation: over, model: model).times)
        }
    }

    /// A length of a day or more, which no end that is picked gives, is said as it is and kept until one is picked.
    func testALengthOfADayOrMoreIsKeptUntilAnEndIsPicked() {
        var times = PickedTimes(start: Self.start, durationSec: 25 * 3600)
        XCTAssertEqual(times.durationSec, 25 * 3600)
        XCTAssertEqual(times.length.says, "1500分（終了は翌日）")
        times.choose(end: Self.start + Self.hour)
        XCTAssertEqual(times.durationSec, 3600)
    }
}
