import Foundation
import Observation
import RecBridgeModel
import RecorderKit

// The sheet that reserves a station by time with no programme behind it (時刻を指定して予約), over the model's state of it
// (`ByTimeSheetState`), and what it has alike with the sheet of a reservation made so, whose times can be changed
// (`ReservationSheetWindow`): a start and an end as pickers hold them, in Japan's time wherever the device is, as the
// broadcasts are. What the two go by is the model's (`PickedTimes`); the days and the times of day are turned into
// dates and back here, so that Kotlin does no arithmetic of time zones.

/// A start and an end held by pickers, in Japan's time: what their buttons say, what the pickers open at, and the line
/// under them.
public struct TimesShown: Sendable {
    /// 開始 and 終了 (`ByTimeWords`).
    public var startsLabel: String
    public var endsLabel: String
    /// What the three buttons say: the start's day, `11/8(日)`, its time, `21:00`, and the end's time. Which day the
    /// end is on follows from the start, and the line says when that is the next.
    public var startDay: String
    public var startTime: String
    public var endTime: String
    /// The start's day, and the earliest there is to pick, as Material 3's date picker names a day: the milliseconds of
    /// its midnight in UTC. The earliest is the start's own where the start has passed, as the iOS picker's is.
    public var startDayMillis: Int64
    public var earliestDayMillis: Int64
    /// The two times of day, for a time picker to open at.
    public var startHour: Int64
    public var startMinute: Int64
    public var endHour: Int64
    public var endMinute: Int64
    /// How long it is, or, as a warning, why the times cannot be reserved (`PickedTimes.Line`).
    public var line: String
    public var lineIsAWarning: Bool
}

extension TimesShown {
    init(start: Date, end: Date, line: PickedTimes.Line, now: Date) {
        let (starts, ends) = (JapansClock.timeOfDay(of: start), JapansClock.timeOfDay(of: end))
        self.init(startsLabel: ByTimeWords.starts, endsLabel: ByTimeWords.ends,
                  startDay: Format.day.string(from: start), startTime: Format.time.string(from: start),
                  endTime: Format.time.string(from: end),
                  startDayMillis: JapansClock.dayMillis(of: start),
                  earliestDayMillis: JapansClock.dayMillis(of: min(start, PickedTimes.earliestStart(now: now))),
                  startHour: starts.hour, startMinute: starts.minute, endHour: ends.hour, endMinute: ends.minute,
                  line: line.says, lineIsAWarning: line.warning)
    }
}

/// Days and times of day in Japan, as they cross to and from Kotlin's pickers.
enum JapansClock {
    private static let japan = calendar(RecorderTime.timeZone)
    private static let utc = calendar(TimeZone(secondsFromGMT: 0)!)

    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// The day `date` is on in Japan, as the milliseconds of that day's midnight in UTC.
    static func dayMillis(of date: Date) -> Int64 {
        let midnight = utc.date(from: japan.dateComponents([.year, .month, .day], from: date)) ?? date
        return Int64(midnight.timeIntervalSince1970) * 1000
    }

    static func timeOfDay(of date: Date) -> (hour: Int64, minute: Int64) {
        let parts = japan.dateComponents([.hour, .minute], from: date)
        return (Int64(parts.hour ?? 0), Int64(parts.minute ?? 0))
    }

    /// `date`'s time of day on the day `dayMillis` names.
    static func date(_ date: Date, movedToDay dayMillis: Int64) -> Date {
        var parts = utc.dateComponents([.year, .month, .day],
                                       from: Date(timeIntervalSince1970: TimeInterval(dayMillis) / 1000))
        let time = japan.dateComponents([.hour, .minute], from: date)
        (parts.hour, parts.minute) = (time.hour, time.minute)
        return japan.date(from: parts) ?? date
    }

    /// `hour` and `minute` on `date`'s day.
    static func date(_ date: Date, movedTo hour: Int64, _ minute: Int64) -> Date {
        var parts = japan.dateComponents([.year, .month, .day], from: date)
        (parts.hour, parts.minute) = (Int(hour), Int(minute))
        return japan.date(from: parts) ?? date
    }
}

/// The sheet that reserves by time (`ByTimeSheet` on iOS). 録画モード, 毎回録画 and 録画先 are labelled in the words the
/// sheets say alike (`SheetWordsText`).
public struct ByTimeSheetScreen: Sendable {
    public var title: String
    /// The recorder being woken, or its USB slot waited for, while the sheet is up.
    public var waking: String
    /// Said in place of the whole form, where the recorder is the only device and the guide has no station to offer
    /// for it; empty where there is a form.
    public var needsTheGuide: String
    /// 予約先: a choice with two devices, or the one as a value (`destinationAlone`); `device` is the one it goes to,
    /// empty with none.
    public var destinationLabel: String
    public var destinations: [Labelled]
    public var destinationAlone: String
    public var device: String
    /// 放送: the types to pick from, and the one picked.
    public var broadcastingLabel: String
    public var broadcastings: [Labelled]
    public var broadcasting: String
    /// 局: the stations of the type, each by its service id, and the one picked; with none, why there is none
    /// (`stationsSay`) in their place.
    public var stationLabel: String
    public var stations: [Labelled]
    public var station: String
    public var stationsSay: String
    /// Under the station, for every type but 地上デジタル.
    public var subscriptionNote: String
    public var times: TimesShown
    /// 毎回録画: the repeats offered for the start.
    public var repeats: [Labelled]
    public var repeating: String
    /// 録画モード: the recorder's choice, or the television's one mode as a value (`qualityAlone`).
    public var qualities: [Labelled]
    public var quality: String
    public var qualityAlone: String
    /// 録画先, the recorder's disk: a choice, or a disk as a value (`diskAlone`), or nothing.
    public var disks: [Labelled]
    public var disk: String
    public var diskAlone: String
    /// The line of the sheet's request while it is out: nothing on the sheet can be pressed then, and it cannot be
    /// closed (`holdsTheSheet`).
    public var requestLine: String
    public var held: Bool
    /// 予約する, and whether it is held: from the minute the start passes too, with nobody touching the sheet.
    public var reserveLabel: String
    public var reserveHeld: Bool
    public var asked: Asked?
    /// The sheet is to close.
    public var done: Bool
}

public final class ByTimeSheetWindow: Sendable {
    let model: AppModel
    let sheet: ByTimeSheetState
    private let shown: Watched<ByTimeSheetScreen>
    private let follows = Follows()
    private let stations = TaskByID()

    @MainActor
    init(_ sheet: ByTimeSheetState, model: AppModel, clock: MinuteClock) {
        self.sheet = sheet
        self.model = model
        shown = Watched { ByTimeSheetWindow.screen(sheet, model, clock) }
        // `task(id: sheet.source)`: the stations read as the sheet opens, and again each time what they are of moves.
        stations.begin(id: { sheet.source }) { await sheet.load() }
    }

    public func read() async -> ByTimeSheetScreen { await shown.read() }

    public func observe(_ listener: some ScreenListener) {
        follows.add(shown.watch(listener))
    }

    /// The sheet has closed: nothing more is followed for it.
    public func closed() async {
        follows.end()
        await stations.end()
    }

    // As on the other sheets, each press does nothing while a request of the sheet's own is out.

    @MainActor
    private func choose(_ choice: (ByTimeSheetState) -> Void) {
        if !sheet.holdsTheSheet { choice(sheet) }
    }

    /// 予約先, `recorder` or `tv`.
    public func chooseDevice(_ code: String) async {
        await MainActor.run { choose { $0.choose(DeviceSlot(rawValue: code)) } }
    }

    public func chooseBroadcasting(_ code: String) async {
        await MainActor.run { choose { $0.choose(broadcasting: code) } }
    }

    /// 局, by the service id its choice has for a code.
    public func chooseStation(_ code: String) async {
        await MainActor.run { choose { sheet in Int(code).map { sheet.choose(station: $0) } } }
    }

    /// The start's day, as the date picker names it (`TimesShown.startDayMillis`): its time of day stays.
    public func chooseStartDay(_ dayMillis: Int64) async {
        await MainActor.run { choose { $0.choose(start: JapansClock.date($0.start, movedToDay: dayMillis)) } }
    }

    /// The start's time of day in Japan: its day stays.
    public func chooseStartTime(hour: Int64, minute: Int64) async {
        await MainActor.run { choose { $0.choose(start: JapansClock.date($0.start, movedTo: hour, minute)) } }
    }

    /// The end's time of day in Japan: the model puts it on the start's day or the next.
    public func chooseEnd(hour: Int64, minute: Int64) async {
        await MainActor.run { choose { $0.choose(end: JapansClock.date($0.start, movedTo: hour, minute)) } }
    }

    public func chooseRepeat(_ code: String) async {
        await MainActor.run { choose { $0.repeating = code } }
    }

    public func chooseQuality(_ code: String) async {
        await MainActor.run { choose { $0.quality = code } }
    }

    public func chooseDisk(_ destination: String) async {
        await MainActor.run { choose { $0.chosenDisk = destination } }
    }

    /// 予約する: the question first. What holds it is the state's to look at, by the time it is and not by the minute
    /// the screen was made at: a press that comes in as the start passes is told so (`ByTimeSheetState.reserve`).
    public func reserve() async {
        await MainActor.run {
            guard !sheet.holdsTheSheet, sheet.asked == nil else { return }
            sheet.reserve()
        }
    }

    // The question or the answer is taken down before its button is answered, so that what the answer puts up in its
    // turn is never the one taken down.

    /// The button of the question shown with `key` that does something: 予約する, or それでも予約. An answer has none.
    public func act(_ key: String) async {
        await MainActor.run {
            guard let asked = sheet.asked, asked.key == key, let action = asked.action, !action.held else { return }
            sheet.askClosed()
            sheet.act(on: asked.subject)
        }
    }

    /// The button of the question or the answer shown with `key` that closes it.
    public func closeAsked(_ key: String) async {
        await MainActor.run {
            guard let asked = sheet.asked, asked.key == key else { return }
            sheet.askClosed()
            sheet.close(asked.subject)
        }
    }

    @MainActor
    private static func screen(_ sheet: ByTimeSheetState, _ model: AppModel,
                               _ clock: MinuteClock) -> ByTimeSheetScreen {
        let now = clock.now
        let disk = sheet.disk
        return ByTimeSheetScreen(
            title: ByTimeWords.title, waking: waking(model), needsTheGuide: sheet.needsTheGuide ?? "",
            destinationLabel: ByTimeWords.destination,
            destinations: (sheet.destinationChoices ?? []).map { Labelled(code: $0.rawValue, label: $0.label) },
            destinationAlone: sheet.destinationAlone ?? "", device: sheet.device?.rawValue ?? "",
            broadcastingLabel: ByTimeWords.broadcasting,
            broadcastings: labelled(sheet.types) { Codes.broadcastingLabel[$0] ?? $0 },
            broadcasting: sheet.broadcasting,
            stationLabel: ByTimeWords.station,
            stations: sheet.stations.map { Labelled(code: "\($0.serviceID)", label: $0.name) },
            station: sheet.station.map { "\($0.serviceID)" } ?? "", stationsSay: sheet.stationsSay ?? "",
            subscriptionNote: sheet.subscriptionNote ?? "",
            times: TimesShown(start: sheet.start, end: sheet.end, line: sheet.timesLine(now: now), now: now),
            repeats: labelled(sheet.repeatOptions, SheetWords.repeatLabel), repeating: sheet.repeating,
            qualities: labelled(sheet.qualities, SheetWords.qualityLabel), quality: sheet.quality,
            qualityAlone: sheet.qualityAlone ?? "",
            disks: disk.map(labelled) ?? [], disk: disk?.picked ?? "", diskAlone: disk?.alone ?? "",
            requestLine: sheet.requestLine ?? "", held: sheet.holdsTheSheet,
            reserveLabel: ByTimeWords.reserveLabel, reserveHeld: sheet.holdsReserving(now: now),
            asked: Asked(sheet.asked), done: sheet.done)
    }
}
