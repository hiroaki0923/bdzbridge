import Foundation
import RecorderKit

/// The recorder as the screens saved it: its address and the MACs it is woken at. Read by the model as it is made and
/// by the runs with no screen, which have no model to ask. Whether the demo is on is the reader's to ask first: what
/// is read here is the real recorder's.
struct SavedRecorder: Equatable, Sendable {
    /// Nil where none is saved. An address saved empty is none.
    let host: String?
    /// As they were saved, with an address saved or without one.
    let macs: RecorderMacs

    init(host: String?, macs: RecorderMacs) {
        self.host = host
        self.macs = macs
    }

    init(in defaults: UserDefaults) {
        host = defaults.savedAddress(DefaultsKey.recorderHost)
        macs = RecorderMacs(typed: defaults.string(forKey: DefaultsKey.recorderTypedMac),
                            wired: defaults.string(forKey: DefaultsKey.recorderMac),
                            wireless: defaults.string(forKey: DefaultsKey.recorderWirelessMac))
    }
}

/// The television as the screens saved it: its address, and the MAC it is told from any other by. Its registration
/// is kept elsewhere (`TVCredentialStore`). Whether the demo is on is the reader's to ask first, as it is for the
/// recorder.
struct SavedTelevision: Equatable, Sendable {
    let host: String
    /// Nil when it gave none.
    let mac: String?

    init(host: String, mac: String?) {
        self.host = host
        self.mac = mac
    }

    /// Nil where none is saved: with no address, or an empty one, a MAC alone is no television.
    init?(in defaults: UserDefaults) {
        guard let host = defaults.savedAddress(DefaultsKey.tvHost) else { return nil }
        self.init(host: host, mac: defaults.string(forKey: DefaultsKey.tvMac))
    }
}

private extension UserDefaults {
    func savedAddress(_ key: String) -> String? {
        guard let host = string(forKey: key), !host.isEmpty else { return nil }
        return host
    }
}
