import Foundation

/// The MACs kept for waking a recorder, and the order a magic packet goes to them in: the one place it is written,
/// for the session, which the screens wake by (`SessionState.macsToWake`), and for a run with no screen, which has no
/// session to ask. What each is, and what replaces or forgets it, is the session's (`SessionState`).
public struct RecorderMacs: Equatable, Sendable {
    /// The one the reader typed (`SessionState.typedMac`).
    public var typed: String?
    /// The wired one the recorder reported (`SessionState.mac`).
    public var wired: String?
    /// The wireless one it reported (`SessionState.wirelessMac`).
    public var wireless: String?

    public init(typed: String? = nil, wired: String? = nil, wireless: String? = nil) {
        self.typed = typed
        self.wired = wired
        self.wireless = wireless
    }

    /// Every MAC a magic packet goes to, each once: the one the reader typed first, then the wired one and the
    /// wireless one the recorder reported, since it does not say which of the two it is on the network by.
    public var toWake: [String] {
        [typed, wired, wireless].compactMap { $0 }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
