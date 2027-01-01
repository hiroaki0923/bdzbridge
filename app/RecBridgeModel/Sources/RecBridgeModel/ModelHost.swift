import Foundation
import RecorderKit

/// What the model asks of either device's host beside what the package writes once for both (`DeviceHost`): its
/// recordings and its power. A device's own way of doing it, and its words, are its host's and its driver's, so that
/// the model only picks the host (`AppModel.deviceHost(for:)`). What one device alone has -- the television tuned, the
/// recorder's list opened on it -- is asked of that host by its own name.
@MainActor
protocol ModelHost: DeviceHost {
    /// Whether one of its recordings may be deleted or protected now, for the buttons that do it: not while the
    /// device works, and not beside a run over its rows, which walks the list those would write to.
    var canAlterARecording: Bool { get }
    /// Writes (`AppModel.setProtected`, `AppModel.delete`).
    func setProtected(_ title: RecordedTitle, _ on: Bool) async -> Altered
    func delete(_ title: RecordedTitle) async -> Altered
    /// Playback, by the screens' word for it: `play`, `pause`, `resume` or `stop` (`AppModel.play`).
    func play(_ title: RecordedTitle, _ operation: String) async -> Pressed
    /// The power, read quietly: nil for no clear answer.
    func power() async -> DevicePower?
}

extension AppModel {
    /// The host whose link is to the device in `device`'s slot: the recorder's, or the television's while one is in
    /// play. Nil for a slot neither has, whatever kind of device is in it: a row that says it has nothing to be sent
    /// to.
    func deviceHost(for device: DeviceSlot) -> (any ModelHost)? {
        if device == recorderHost.slot { return recorderHost }
        return device == tvHost?.slot ? tvHost : nil
    }

    /// The slot of the recorder in play, its link's, which the link has whether or not a recorder is saved there.
    public var recorderSlot: DeviceSlot { recorder.slot }
    /// The slot of the television in play, and while there is none the one it would be saved in.
    public var televisionSlot: DeviceSlot { tv?.slot ?? televisionKept.slot }

    /// What is kept of the recorder in play, and of the television.
    var recorderKept: MemoryOfDevice { surroundings.memory.of(recorderSlot) }
    var televisionKept: MemoryOfDevice { SavedDevices(in: surroundings.memory).television }
}

/// A host's wait for the reader to allow the local network, after its link ran into it
/// (`LinkHost.waitForPermission`): one at a time, until the permission comes, the wait gives up, or the host ends it.
/// A wait that has given up with the permission still in the way ends for the link as one that found no path: it is
/// told the permission did not come, and connecting again is the reader's. It lasts no longer than its host.
@MainActor
final class PermissionWait {
    private var task: Task<Void, Never>?

    /// Begins the wait at `host` by `wait`, in place of one under way, and tells `link` how it ended.
    func begin(at host: String, telling link: DeviceLink?,
               by wait: @escaping @Sendable (_ host: String) async -> LocalNetwork.Access) {
        task?.cancel()
        task = Task { [weak self, weak link] in
            let access = await wait(host)
            guard let self, !Task.isCancelled else { return }
            // cleared before the link connects, since connecting stops whatever wait is still set
            self.task = nil
            await link?.permissionArrived(access == .allowed, at: host)
        }
    }

    func end() {
        task?.cancel()
        task = nil
    }
}
