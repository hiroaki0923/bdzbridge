import Foundation
import RecorderKit

/// Which devices are saved, by their slots, as far as the app goes now: one recorder and one television, each the first
/// of its kind in the list kept (`DefaultsKey.savedDevices`), with what is kept of it. The model and the runs with no
/// screen both read it here, so that they go by the same two. Where no list is kept, and where the list has none of a
/// kind, the slot is the one a home has always had: nothing in the product writes the list yet, so that is every home.
/// Whether a device is saved in its slot is what is kept there to say (`SavedRecorder.host`, `SavedTelevision`).
struct SavedDevices {
    let recorder: MemoryOfDevice
    let television: MemoryOfDevice

    init(in memory: any DeviceMemory) {
        let slots = (memory.text(DefaultsKey.savedDevices) ?? "").split(separator: ",")
            .map { DeviceSlot(rawValue: String($0)) }
        recorder = memory.of(slots.first { $0.kind == .recorder } ?? .recorder)
        television = memory.of(slots.first { $0.kind == .television } ?? .tv)
    }
}

/// The recorder as the screens saved it: its address and the MACs it is woken at. Read by the model, as it is made and
/// as the demo begins or ends, from what is kept of the devices in play; and by the runs with no screen, which have no
/// model to ask, from the defaults, where the real recorder's is: whether the demo is on is theirs to ask first.
struct SavedRecorder: Equatable, Sendable {
    /// Which saved device it is.
    let slot: DeviceSlot
    /// Nil where none is saved. An address saved empty is none.
    let host: String?
    /// As they were saved, with an address saved or without one.
    let macs: RecorderMacs

    init(in memory: MemoryOfDevice) {
        slot = memory.slot
        host = memory.savedAddress(DefaultsKey.recorderHost)
        macs = RecorderMacs(typed: memory.text(DefaultsKey.recorderTypedMac),
                            wired: memory.text(DefaultsKey.recorderMac),
                            wireless: memory.text(DefaultsKey.recorderWirelessMac))
    }
}

/// The television as the screens saved it: its address, and the MAC it is told from any other by. Its registration
/// is kept elsewhere (`TVCredentialStore`). Read as the recorder's is.
struct SavedTelevision: Equatable, Sendable {
    /// Which saved device it is.
    let slot: DeviceSlot
    let host: String
    /// Nil when it gave none.
    let mac: String?

    /// Nil where none is saved: with no address, or an empty one, a MAC alone is no television.
    init?(in memory: MemoryOfDevice) {
        guard let host = memory.savedAddress(DefaultsKey.tvHost) else { return nil }
        slot = memory.slot
        self.host = host
        mac = memory.text(DefaultsKey.tvMac)
    }
}

private extension MemoryOfDevice {
    func savedAddress(_ key: String) -> String? {
        guard let host = text(key), !host.isEmpty else { return nil }
        return host
    }
}
