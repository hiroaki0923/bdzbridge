import Foundation

/// Something on the LAN that requests are sent to: the recorder, and whatever else the app comes to talk to.
///
/// The rules the screens and the overnight run share -- waiting for a device to wake, sending what waits in
/// the queue, fetching the guide -- are written against these protocols and not against `RecorderClient`, so
/// that a device of another kind can be put behind them. Each protocol holds only what one of those rules
/// asks for; what only the recorder's own screens use stays on `RecorderClient`.
public protocol DeviceEndpoint: Actor {
    /// The short ask that shows the device is listening, and nothing more: who it is, not everything about
    /// it. Throws when it does not answer, or answers as something else.
    func probe(timeout: TimeInterval) async throws
}

/// What kind of device one is: a recorder, or a television. Which words say it, which driver's rules apply to it and
/// which section of a sheet it goes in are asked of this, and which saved device it is of its slot (`DeviceSlot`).
public enum DeviceKind: Sendable, Hashable {
    case recorder
    case television

    /// The kind's word on the screens, where a row or a sentence has to say which of the two it is about.
    public var label: String {
        switch self {
        case .recorder: "レコーダー"
        case .television: "テレビ"
        }
    }

    /// What the slots of this kind's added devices begin with, before the colon and the id, and all of the slot of
    /// the one a home had before it could have several.
    fileprivate var name: String {
        switch self {
        case .recorder: DeviceSlot.recorder.rawValue
        case .television: DeviceSlot.tv.rawValue
        }
    }
}

/// Which of a household's saved devices something is for. A name of the app's own, written on what waits to be
/// sent, and never anything the hardware calls itself: the recorder that takes another's place is still the
/// recorder in that slot. What kind of device it is, is asked of it (`kind`). A link is given its slot as it is
/// made, and everything under the link reads it from there (`DeviceLink.slot`). A string underneath, so that one
/// written by a version that knows more devices than this one is read as what it is, and left alone. It stands in
/// front of every key of the device's rows (`key`), and has no `|` in it.
public struct DeviceSlot: RawRepresentable, Hashable, Sendable {
    public var rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// The slot of the recorder a home had before it could have several: of the first recorder alone, and not of
    /// whatever is a recorder, which is asked of the kind. The spelling is on every phone, on what waits and in the
    /// keys, so it is not to change.
    public static let recorder = DeviceSlot(rawValue: "recorder")
    /// The slot of the television a home had before it could have several, by the same rules.
    public static let tv = DeviceSlot(rawValue: "tv")

    /// The slot of a device added beside the first of its kind. `id` is the app's own, lower-case letters and digits,
    /// so that nothing in it is taken for what stands between a key's parts.
    public static func added(_ kind: DeviceKind, id: String) -> DeviceSlot {
        assert(!id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber) },
               "a slot's id is lower-case letters and digits")
        return DeviceSlot(rawValue: kind.name + ":" + id)
    }

    /// The slot of a device that is only looked at, as a search asks an address whether a television is there: of no
    /// saved device, so that nothing waits for it and nothing is kept under it. An added slot's spelling with no id,
    /// which no added device has.
    static func notSaved(_ kind: DeviceKind) -> DeviceSlot { DeviceSlot(rawValue: kind.name + ":") }
}

public extension DeviceSlot {
    /// What kind of device is in this slot, by the slot's spelling, which is the app's own: a television where the
    /// name is the first television's or begins as an added one's does, and a recorder otherwise. So a name this
    /// version does not know is a recorder's by kind. That is harmless: a row under it is worded as a recorder's, and
    /// goes to no recorder, since what is asked of a device goes by its slot and never by its kind.
    var kind: DeviceKind {
        self == .tv || rawValue.hasPrefix(DeviceKind.television.name + ":") ? .television : .recorder
    }

    /// The word for the device on the screens, its kind's.
    var label: String { kind.label }

    /// The name something of this device's is kept under, in the settings and in the cache's `meta`, made from the
    /// name it was kept under while a home had one device of a kind. The first recorder's and the first television's
    /// are those very names, so that nothing already on a phone is moved; any other device's has its slot after it.
    /// The one place such a name is made.
    func name(for name: String) -> String {
        self == .recorder || self == .tv ? name : name + "." + rawValue
    }

    /// Why nothing could be asked of the device in this slot when the app holds no link to it: its driver's
    /// sentence for not being connected.
    @MainActor var notConnected: String {
        switch kind {
        case .recorder: RecorderDriver.notConnected
        case .television: TVDriver.notConnected
        }
    }
}
