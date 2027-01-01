import Foundation

/// What tells a row from every other in a list that can hold the rows of more than one device, or of more than one
/// disk of a device: a reservation's or a recording's (`Reservation.listKey`, `RecordedTitle.listKey`). A device
/// numbers its rows for itself, so a row's own id says nothing beside another device's, and a type of its own keeps
/// that id from being handed over where the key is meant.
///
/// The text is for what can hold nothing else: the cache's columns, Android's screens, and another text a key is part
/// of. It is never taken apart again: what device a row is of is read from the row.
public struct RowKey: RawRepresentable, Hashable, Sendable {
    public var rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

extension DeviceSlot {
    /// Between a key's parts. No slot's name has it, so that no slot's keys can be taken for another's, though one
    /// name begin with the other.
    private static let bar = "|"

    /// The text a row of this device's is known by: the slot, then what tells the row from the device's others. The
    /// one place where it is put together, for the keys of the lists and for what waits to be sent
    /// (`PendingReservation.id`).
    func key(_ rest: String...) -> String { front + rest.joined(separator: Self.bar) }

    /// What each of this device's keys begins with.
    var front: String { rawValue + Self.bar }

    /// A waiting row's id as it is made now, of one that may have been kept by a version whose recorder's rows went
    /// by their programme alone, with no slot in front: the first recorder's, the only one such a version
    /// had. Such an id has no bar at all: it is numbers and a time.
    static func keyAsMadeNow(of id: String) -> String {
        id.contains(bar) ? id : recorder.key(id)
    }
}
