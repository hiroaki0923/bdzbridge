import Foundation

/// Where something is kept between runs: the platform's own store of settings, under a key -- `UserDefaults` in
/// the iOS app. Handed to a run's own task, so it is to be safe to use from any of them.
public protocol KeptData: Sendable {
    func data(forKey key: String) -> Data?
    func set(_ data: Data, forKey key: String)
    func removeData(forKey key: String)
}

/// What the runs with no screen have told once of one device (`ToldOnce`), kept as JSON under its key in the store
/// handed in. Every reader and writer of these keys reads and keeps it through one of these, so that each does
/// it the same way: the runs with no screen, whether or not a notification could be heard; the screens, once
/// none of the reservations warned of waits to go; and what forgets it -- for the recorder, the cache made over to
/// another recorder; for the television, one registered or taken away.
public struct KeptOnce: Sendable {
    /// The device whose it is.
    public let slot: DeviceSlot
    public let store: any KeptData

    /// What was told of the device in `slot`.
    public init(of slot: DeviceSlot, in store: any KeptData) {
        self.slot = slot
        self.store = store
    }

    /// The key it is kept under: a name for each kind of device, made the device's own (`DeviceSlot.name(for:)`).
    public var key: String { slot.name(for: Self.name(of: slot.kind)) }

    /// The name what was told of a device of `kind` is kept under, before it is made one device's own.
    public static func name(of kind: DeviceKind) -> String {
        switch kind {
        case .recorder: "recorderTold"
        case .television: "tvTold"
        }
    }

    /// What is kept; nil when nothing is, or what is cannot be read. The first recorder's may have been kept by a
    /// version whose rows had no slot in front of their ids, and its rows are read under the ids they have now
    /// (`DeviceSlot.keyAsMadeNow`): a row told of before the update would otherwise be told of again after it, and the
    /// warning about it be taken away while it still waits. Nothing is written for that; the next run that tells
    /// keeps what it read.
    public func read() -> ToldOnce? {
        guard let data = store.data(forKey: key),
              var told = try? JSONDecoder().decode(ToldOnce.self, from: data) else { return nil }
        if slot == .recorder { told.rows = Set(told.rows.map(DeviceSlot.keyAsMadeNow)) }
        return told
    }

    /// What a run with no screen is handed to read what was told before by: what is kept, or nothing told.
    public var reading: @Sendable () -> ToldOnce {
        { read() ?? ToldOnce() }
    }

    /// Keeps `told` in place of what was; nothing is written when it cannot be put as JSON.
    public func keep(_ told: ToldOnce) {
        if let kept = try? JSONEncoder().encode(told) { store.set(kept, forKey: key) }
    }

    public func forget() {
        store.removeData(forKey: key)
    }
}
