import Foundation
import RecorderKit

/// The key of the row numbered `id` on `device` (`Reservation.listKey`, `RecordedTitle.listKey`), for one that no USB
/// disk of a recorder's holds. Written out here and not made as the package makes it, so that a key that changes its
/// form is seen: the cache on every phone has its rows under these.
public func rowKey(_ id: String, on device: DeviceSlot = .recorder) -> RowKey {
    RowKey(rawValue: "\(device.rawValue)|\(id)")
}
