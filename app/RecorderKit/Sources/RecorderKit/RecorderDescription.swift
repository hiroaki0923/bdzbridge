import Foundation

/// What `description.xml` says about a recorder found on the LAN.
public struct RecorderDescription: Equatable, Sendable {
    public var host: String
    public var port: Int
    public var friendlyName: String
    public var product: String
    public var model: String
    public var udn: String
    /// False when `EPG_CAP` is absent or `00`; such a recorder serves no guide files.
    public var epgCapable: Bool
    public var location: String
    /// How it was found: `ssdp`, `scan` or `manual`.
    public var via: String

    /// Whether this is the recorder whose wired MAC is `mac`, written in any shape `WakeOnLan.normalise`
    /// takes. A Sony recorder's UDN ends with that MAC (`uuid:XXXXXXXX-XXXX-XXXX-XXXX-<MAC>`, the same as
    /// ARP on a BDZ-FBT4100), and it is the address `X_GetPrivateIp` reports as `macAddress`, which the app
    /// keeps for waking it. So a recorder given another address can be told from any other by what was saved.
    public func hasMAC(_ mac: String) -> Bool {
        guard let wanted = WakeOnLan.normalise(mac),
              let tail = udn.split(separator: "-").last,
              let own = WakeOnLan.normalise(String(tail)) else { return false }
        return own == wanted
    }

    /// Who this is, measured against the device whose UDN is `known`. A device that gives no UDN cannot be
    /// told from any other and is taken for the one known: read the other way, everything kept of the
    /// recorder would be forgotten each time it answered. A UDN is a UUID, so its case does not matter.
    public func recognised(as known: String?) -> Recognition {
        guard let known, !known.isEmpty else { return .first }
        return udn.isEmpty || udn.caseInsensitiveCompare(known) == .orderedSame ? .same : .another
    }
}

/// Who a device that has just described itself is, measured against the one known before.
///
/// The address is only where to knock. What the app keeps of a recorder is that device's wherever it
/// answers and nobody else's: each recorder numbers its recordings, its reservations and its keyword
/// conditions for itself, so a row kept from one names something else on the next. `RecorderDescription.udn`
/// is what is compared: by `SessionState` for what is in memory, by `GuideStore` for what is on the phone.
public enum Recognition: Sendable, Equatable {
    /// Nobody was known before.
    case first
    /// The device known before, at this address or another. What is kept of it stands.
    case same
    /// Another device than the one known before. What is kept is not this one's.
    case another
}
