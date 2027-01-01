import Foundation
import RecorderKit

/// The warning that one of the recorder's disks is running out of room, given by the overnight run once per fall below
/// the line and not every night. What is to be done about a disk's space is the recorder's rule
/// (`RecorderDisk.internalSpace`, `RecorderDisk.usbSpace`); here the marks of what was warned about are read and
/// written, and the notice handed to the platform. They go with the cache when it is made over to another recorder
/// (`RecorderHost.cacheMadeOver`).
///
/// A warning counts as given only when it could be heard (`Notifications.mayPost`), or allowing notifications
/// afterwards would bring nothing until the disk had been cleared above the line and filled below it again. The mark is
/// written before the notice is posted.
///
/// Sendable by hand, for the defaults behind what it holds, as `NoScreenSurroundings` is.
public struct LowSpaceWarning: @unchecked Sendable {
    /// The disk a warning is about: each has a notice of its own, which does not take the other's place.
    public enum Disk: Sendable, Equatable {
        case own
        /// The one in the recorder's USB slot.
        case usb
    }

    /// The line it is given at, in the GB the recorder's screen shows, which the settings name as well.
    public static let line: Double = 50

    /// What is kept of the recorder whose disks these are.
    let kept: MemoryOfDevice
    let notifications: Notifications

    /// The recorder's own disk, as the night read it. A disk of no size does not come here: the run takes such an answer
    /// for a recorder that will not say (`RecorderDriver.storage(of:)`). `naming` is the disk's label, handed in only
    /// while a USB disk beside it takes recordings, so that each of the two notices says which disk it is about.
    func ownDisk(freeBytes: Int, totalBytes: Int, naming label: String?) async {
        let key = DefaultsKey.warnedLowSpace
        switch RecorderDisk.internalSpace(freeBytes: freeBytes, totalBytes: totalBytes,
                                          warned: kept.flag(key) ?? false, warnBelowGB: Self.line) {
        case .nothing:
            return
        case .roomAgain:
            kept.keep(false, as: key)
        case .warn(let freeGB, _):
            guard await notifications.mayPost() else { return }
            kept.keep(true, as: key)
            await notifications.lowSpace(.own, RecorderDisk.lowSpaceBody(freeGB: freeGB, naming: label))
        }
    }

    /// The disk in the USB slot, with a mark that says which disk was warned about: another put in the slot, already
    /// low, is warned about as well.
    func usbDisk(_ disk: RecorderDisk) async {
        let key = DefaultsKey.warnedLowSpaceOnUSB
        switch RecorderDisk.usbSpace(disk, marked: kept.text(key), warnBelowGB: Self.line) {
        case .nothing:
            return
        case .roomAgain:
            kept.forget(key)
        case .warn(let freeGB, let mark):
            guard await notifications.mayPost() else { return }
            kept.keep(mark, as: key)
            let label = RecorderDisk.label(disk.destination, named: disk.name)
            await notifications.lowSpace(.usb, RecorderDisk.lowSpaceBody(freeGB: freeGB, naming: label))
        }
    }
}
