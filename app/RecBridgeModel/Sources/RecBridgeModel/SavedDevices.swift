import Foundation
import RecorderKit

/// The recorder as the screens saved it: its address and the MACs it is woken at. Read by the model, as it is made and
/// as the demo begins or ends, from what is kept of the devices in play; and by the runs with no screen, which have no
/// model to ask, from the defaults, where the real recorder's is: whether the demo is on is theirs to ask first.
struct SavedRecorder: Equatable, Sendable {
    /// Nil where none is saved. An address saved empty is none.
    let host: String?
    /// As they were saved, with an address saved or without one.
    let macs: RecorderMacs

    init(host: String?, macs: RecorderMacs) {
        self.host = host
        self.macs = macs
    }

    init(in memory: any DeviceMemory) {
        host = memory.savedAddress(DefaultsKey.recorderHost)
        macs = RecorderMacs(typed: memory.text(DefaultsKey.recorderTypedMac),
                            wired: memory.text(DefaultsKey.recorderMac),
                            wireless: memory.text(DefaultsKey.recorderWirelessMac))
    }
}

/// The television as the screens saved it: its address, and the MAC it is told from any other by. Its registration
/// is kept elsewhere (`TVCredentialStore`). Read as the recorder's is.
struct SavedTelevision: Equatable, Sendable {
    let host: String
    /// Nil when it gave none.
    let mac: String?

    init(host: String, mac: String?) {
        self.host = host
        self.mac = mac
    }

    /// Nil where none is saved: with no address, or an empty one, a MAC alone is no television.
    init?(in memory: any DeviceMemory) {
        guard let host = memory.savedAddress(DefaultsKey.tvHost) else { return nil }
        self.init(host: host, mac: memory.text(DefaultsKey.tvMac))
    }
}

private extension DeviceMemory {
    func savedAddress(_ key: String) -> String? {
        guard let host = text(key), !host.isEmpty else { return nil }
        return host
    }
}
