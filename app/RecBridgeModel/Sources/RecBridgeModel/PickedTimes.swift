import Foundation
import RecorderKit

/// A start and an end as pickers hold them, and the rules the two go by: for the sheet that reserves by time
/// (`ByTimeSheetState`) and for the sheet of a reservation made so, whose times can be changed
/// (`ReservationSheetState`). The start is a whole minute and never picked one that is not ahead; the end is a time of
/// day, on the start's day where it is after the start's and otherwise on the next.
public struct PickedTimes: Equatable, Sendable {
    /// The first second of the minute it starts in.
    public private(set) var start: Date
    /// The end's time of day in Japan, in seconds.
    private var endsAt: Int
    /// The whole days of a length of a day or more, which no end that is picked gives: a device may hold a reservation
    /// of one, and it is kept until an end is picked.
    private var wholeDays: Int

    /// From the minute `start` is in to the one the end is in.
    init(start: Date, durationSec: Int) {
        self.start = ReservationTimes.wholeMinute(start)
        endsAt = Self.timeOfDay(ReservationTimes.wholeMinute(start + TimeInterval(durationSec)))
        wholeDays = durationSec / Self.day
    }

    /// The first minute still ahead: the earliest start there is to pick.
    public static func earliestStart(now: Date = Date()) -> Date { ReservationTimes.wholeMinute(now) + 60 }

    /// The reader picked a start: its whole minute, and never one that is not ahead. The end keeps its time of day.
    mutating func choose(start picked: Date, now: Date) {
        start = max(ReservationTimes.wholeMinute(picked), Self.earliestStart(now: now))
    }

    /// The reader picked an end. Its time of day is what is read of it, in Japan.
    mutating func choose(end picked: Date) {
        endsAt = Self.timeOfDay(ReservationTimes.wholeMinute(picked))
        wholeDays = 0
    }

    /// The end: on the start's day where its time of day is after the start's, and otherwise on the next.
    public var end: Date { start + TimeInterval(durationSec) }

    /// From the start to the end; 0 where they are the same time of day, which is no length.
    var durationSec: Int { (endsAt - Self.timeOfDay(start) + Self.day) % Self.day + wholeDays * Self.day }

    private static let day = 24 * 3600

    private static func timeOfDay(_ date: Date) -> Int {
        let seconds = Int(date.timeIntervalSince1970.rounded(.down)) + RecorderTime.timeZone.secondsFromGMT(for: date)
        return ((seconds % day) + day) % day
    }

    /// Whether `durationSec` from `start` ends after the start's day in Japan.
    static func endsTheNextDay(_ start: Date, for durationSec: Int) -> Bool {
        timeOfDay(start) + durationSec >= day
    }

    /// The line under the times: the length in minutes, with an end on the next day said, or why they cannot be
    /// reserved, as a warning. A start that passed while the sheet was open is one.
    public struct Line: Equatable, Sendable {
        public var says: String
        public var warning: Bool
    }

    func line(now: Date) -> Line {
        if durationSec == 0 { return Line(says: ReservationTimes.noLength, warning: true) }
        if start <= now { return Line(says: ByTimeWords.startHasPassed, warning: true) }
        return length
    }

    /// The line where nothing stands against the times.
    var length: Line {
        Line(says: ByTimeWords.length(durationSec, endsTheNextDay: Self.endsTheNextDay(start, for: durationSec)),
             warning: false)
    }

    /// What a reservation by time at the start can be given on a device of `kind`, as its driver offers it: never the
    /// repeat by the programme's name.
    func repeats(onA kind: DeviceKind?) -> [String] {
        kind == .television ? TVDriver.repeats(byTimeAt: start) : RecorderDriver.repeats(byTimeAt: start)
    }

    /// `repeating` as it stands for the start: a repeat not offered for it, another weekday's for one, goes back to
    /// none.
    func keeping(_ repeating: String, onA kind: DeviceKind?) -> String {
        repeats(onA: kind).contains(repeating) ? repeating : "none"
    }
}
