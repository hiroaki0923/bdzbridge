import Foundation

/// A recording schedule as the recorder reports it, or as a television's row is read into the same terms
/// (`TVScheduleRow.reservation`).
public struct Reservation: Equatable, Sendable, Identifiable {
    /// The device's own name for it, as read: what a change or a delete sends back, so never rewritten. Two
    /// devices number for themselves, so it tells rows apart on one device only (see `listKey`).
    public var id: String
    public var title: String
    public var start: Date
    public var durationSec: Int
    /// `scheduledConditionID`; look it up in `Codes.repeatCodes`.
    public var repeatCode: String
    public var broadcastingType: Int
    public var serviceID: Int
    /// Present when the reservation follows the programme, so the recorder tracks schedule changes.
    public var eventID: Int?
    public var qualityCode: Int
    public var recording: Bool
    public var conflict: Bool
    public var destination: String
    public var sizeMB: Int?
    public var creator: String?
    /// ARIB content nibbles as level1 * 16 + level2.
    public var genreCode: Int?
    /// The device that holds it. Whatever writes looks here first, so that a television's row is not sent to the
    /// recorder, where the recorder's own reservation of that programme would be changed or deleted in its place.
    /// The recorder's way of finding a reservation again refuses it as well (`current`): it finds nothing for a
    /// row of another device.
    public var device: DeviceSlot = .recorder
    /// The television's row this was read from, for a television's: what a delete sends back as it was read, and
    /// what the reservation is found again by (`tvTarget`).
    public var tvRow: TVScheduleRow?
    /// Whether it records the programme or switches the television to it as it begins. A recorder's are all
    /// recordings; a television lists its viewing reservations among its recordings (`TVScheduleRow.reservation`).
    public var kind: Kind = .recording

    /// What a reservation does at its time: records the programme (録画予約), or switches the television to its
    /// station as it begins (視聴予約), which only a television does. The spelling is written on what waits for a
    /// device, as `DeviceSlot`'s is, so it is not to change.
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case recording
        case viewing
    }

    public var end: Date { start.addingTimeInterval(TimeInterval(durationSec)) }
    public var broadcastingName: String? { Codes.broadcasting(code: broadcastingType) }
    public var qualityName: String? { Codes.quality(code: qualityCode) }
    public var repeatName: String? { Codes.repeatName(code: repeatCode) }

    /// What tells the rows apart in a list that shows the reservations of more than one device: the device that
    /// holds it, then its id there.
    public var listKey: RowKey { RowKey(rawValue: device.key(id)) }

    /// An app on the network set this up: this one, or the official one.
    public var createdByApp: Bool { creator == "2200" }

    /// The recorder set this up by itself, which is what its own automatic recording does. On a BDZ-FBT4100
    /// deleting one works, and the recorder makes it again with a new id the next time it reads the guide.
    /// It renumbers the whole block of them at once, the programmes unchanged, so an id of one of these goes
    /// stale on its own: anything that writes has to find the reservation again first.
    public var createdByRecorder: Bool { creator == "1100" }
}

public extension Array where Element == Reservation {
    /// What has become of a reservation the app holds, in this list just read from the recorder, whatever it
    /// has been renumbered to (`ReservationFoundAgain`).
    ///
    /// The row under its id, while that row is still the same programme on the same channel: its broadcasting
    /// type, its service and its programme id, and for one made by its times, which has none, its start -- as a
    /// television's row is checked (`TVScheduleRow.isStill`). The start of one that follows its programme moves
    /// with its broadcast, and the id is still it; an id now on another programme, or on one that has gained or
    /// lost a programme id, is changed, and nothing is to be written to it. A repeat the recorder has moved on
    /// to its next programme, or its next start, under the same id answers so too.
    ///
    /// When the id has gone, the row is looked for by its channel and its start, as the recorder renumbers the
    /// reservations its own automatic recording made, the programmes unchanged (`Reservation.createdByRecorder`):
    /// only a row made by the same hand, and with the same programme id -- or, for one made by its times, with
    /// none either -- is it; a row there under another programme, or put there by another, means the one held
    /// has gone. Not for a reservation an app made (`Reservation.createdByApp`): the recorder has not been seen
    /// to renumber one, so one whose id has gone was deleted, and a row at its channel and start is another's.
    /// The id comes first so that two reservations of one programme are still told apart while their ids hold.
    ///
    /// Only among the rows of the device that holds it: another device numbers for itself and may hold the
    /// same programme, so its row would be found here by either, and written to in place of the one meant.
    /// Anything that writes to the recorder finds the reservation again with this first.
    func target(of wanted: Reservation) -> ReservationFoundAgain {
        if let row = first(where: { $0.device == wanted.device && $0.id == wanted.id }) {
            let same = row.broadcastingType == wanted.broadcastingType && row.serviceID == wanted.serviceID
                && row.eventID == wanted.eventID && (wanted.eventID != nil || row.start == wanted.start)
            return same ? .found(row) : .changed
        }
        guard !wanted.createdByApp else { return .gone }
        let again = first {
            $0.device == wanted.device && $0.broadcastingType == wanted.broadcastingType
                && $0.serviceID == wanted.serviceID && $0.start == wanted.start
                && $0.creator == wanted.creator && $0.eventID == wanted.eventID
        }
        return again.map(ReservationFoundAgain.found) ?? .gone
    }

    /// The same reservation as the device holds it now, in this list read from it: the row `target(of:)` finds,
    /// and nil when it has gone or its id now stands on another programme.
    func current(_ wanted: Reservation) -> Reservation? {
        if case .found(let row) = target(of: wanted) { return row }
        return nil
    }
}

/// What has become of a reservation of the recorder's that the app holds, in the list just read from it
/// (`Array.target(of:)`).
public enum ReservationFoundAgain: Equatable, Sendable {
    /// It is there: the row just read, which is the one to send.
    case found(Reservation)
    /// The recorder lists it neither under its id nor, by its channel, start, programme and maker, under another.
    case gone
    /// The id is there, and not as it was held: on another programme.
    case changed
}

/// What the recorder says about its own place on the network.
public struct NetworkSettings: Equatable, Sendable {
    /// The wired MAC. A BDZ-FBT4100 reports this whether it is wired or not, and it matches ARP.
    public var mac: String
    public var wireless: String
    public var address: String
    /// True when the address it is reachable at today is a lease rather than a setting.
    public var usesDhcp: Bool
}

/// A recording on the recorder's hard disk.
public struct RecordedTitle: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var start: Date
    public var durationSec: Int
    public var broadcastingType: Int
    public var serviceID: Int
    public var qualityCode: Int
    public var protected: Bool
    public var isNew: Bool
    /// The recorder is writing to this one now. It lists a recording from the moment it starts, and refuses
    /// to delete one in progress -- with an HTTP 500 and no error code, which says nothing to anybody.
    public var recording: Bool
    public var destination: String
    public var sizeMB: Int?
    public var genreCode: Int?
    /// Nil when the recording has never been played; the recorder writes `notplayed` there.
    public var lastPlayed: Date?
    /// Where playback stopped, in seconds.
    public var resumeSec: Int?
    /// The USB disk this row was read from, as the slot described it then; nil for a row of the internal disk's
    /// list. A row's id means something only on its own disk, so that is what says whether it can still be written
    /// to, whichever list or sheet holds the row by then (`RecorderDriver.whyNot(altering:usb:)`).
    public var readFrom: RecorderDisk?
    /// The device that holds it, as a reservation has it. A television's row is one of its USB disk, its id the uri
    /// the television lists it by, and whatever writes goes by this first (`AppModel.setProtected`).
    public var device: DeviceSlot = .recorder
    /// The station as a television's row names it: it says no service id, so the numbers above are nought. Nil for
    /// a recorder's, which is named by those numbers.
    public var channelName: String?
    /// What a television's row says the programme is about, and more of it: each nil where it says nothing. A
    /// recorder's says so only when asked (`RecorderDriver.detail`).
    public var summary: String?
    public var details: String?

    public var end: Date { start.addingTimeInterval(TimeInterval(durationSec)) }
    public var broadcastingName: String? { Codes.broadcasting(code: broadcastingType) }
    public var qualityName: String? { Codes.quality(code: qualityCode) }
    /// A recording in progress on a USB disk takes another id as it ends (seen once), so nothing is written to it
    /// by this one and no text is kept under it. Whether the internal disk's do the same has not been seen, and
    /// its recordings are left as they always were.
    public var idChangesWhenItEnds: Bool { recording && readFrom != nil }
    /// Whether its length can be said. Not of one a television is recording: its row says nought until it ends. A
    /// recorder lists what a recording was set to, from the moment it starts.
    public var lengthKnown: Bool { !(device.kind == .television && recording) }
    /// What tells this row from another past the read that gave it: the device that holds it, as its reservations
    /// have it, then its id there. One of a recorder's USB disk carries the disk between the two, since whether two
    /// disks give out the same number has not been seen, and a number means nothing off its own disk. What is held
    /// of a row by more than the list goes by this -- its programme text, kept for good, a selection on a sheet, a
    /// sheet itself -- and so does whatever finds the row in a list that can hold another disk's or another
    /// device's.
    public var listKey: RowKey {
        RowKey(rawValue: readFrom.map { device.key($0.registered, id) } ?? device.key(id))
    }
}

/// A size in GB as its own device's screen writes it, which the two kinds do not agree on, so that a figure in the
/// app is the figure the reader sees on the device. A recorder's MB are a million bytes, and its screen shows them
/// over 1000: 167,252 MB free as 167GB, a USB disk's 498,333 MB as 498GB. A television's MB are 1,048,576 bytes,
/// and its screen shows them over 1024, a recording's rounded up to a tenth: 624 MB as 0.7GB and 3011 MB as 3.0GB,
/// and 3,798,388 MB free as 3709.4GB, which rounding up gives too. All measured. A device the app does not know is
/// counted as a recorder.
public enum Gigabytes {
    /// A size `device` gave in its megabytes, as a recording's and a USB disk's are.
    public static func of(megabytes: Int, on device: DeviceSlot) -> Double {
        switch device.kind {
        case .recorder: Double(megabytes) / 1000
        case .television: tenthsUp(Double(megabytes) / 1024)
        }
    }

    /// A size in bytes, as the recorder's own disk gives its space and the app keeps every disk's, of `device`.
    public static func of(bytes: Int, on device: DeviceSlot) -> Double {
        of(bytes: bytes, onA: device.kind)
    }

    /// The same by the kind of device alone, for what only one kind has.
    public static func of(bytes: Int, onA kind: DeviceKind) -> Double {
        switch kind {
        case .recorder: Double(bytes) / 1_000_000_000
        case .television: tenthsUp(Double(bytes) / 1_073_741_824)
        }
    }

    /// What `titles` come to, each as its own device shows it: the sum of the figures the rows show. A row with no
    /// size adds nothing.
    public static func of(_ titles: [RecordedTitle]) -> Double {
        titles.reduce(0) { $0 + of(megabytes: $1.sizeMB ?? 0, on: $1.device) }
    }

    /// `of(_:)` where there is a size to go by: nil where no row among `titles` says its size.
    public static func ofKnown(_ titles: [RecordedTitle]) -> Double? {
        titles.contains { $0.sizeMB != nil } ? of(titles) : nil
    }

    /// Up to the next tenth, as a television writes a size. Exact for these: a power of two divides them.
    private static func tenthsUp(_ gigabytes: Double) -> Double { (gigabytes * 10).rounded(.up) / 10 }
}
