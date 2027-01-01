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

/// Which of a household's devices something is for. A name of the app's own, written on what waits to be
/// sent, and never anything the hardware calls itself: the recorder that takes another's place is still the
/// recorder. A string underneath, so that one written by a version that knows more devices than this one is
/// read as what it is, and left alone. It stands in front of every key of the device's rows (`key`), and has no
/// `|` in it.
public struct DeviceSlot: RawRepresentable, Hashable, Sendable {
    public var rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let recorder = DeviceSlot(rawValue: "recorder")
    /// The household's television. The spelling will be written on what waits for it, as the recorder's is,
    /// so it is not to change.
    public static let tv = DeviceSlot(rawValue: "tv")
}

public extension DeviceSlot {
    /// The device's word on the screens, where a row or a sentence has to say which of the two it is about.
    var label: String { self == .tv ? "テレビ" : "レコーダー" }

    /// Why nothing could be asked of the device in this slot when the app holds no link to it: its driver's
    /// sentence for not being connected.
    @MainActor var notConnected: String { self == .tv ? TVDriver.notConnected : RecorderDriver.notConnected }
}
