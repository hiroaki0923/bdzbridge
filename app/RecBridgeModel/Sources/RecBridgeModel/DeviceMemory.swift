import Foundation
import RecorderKit

/// What the phone keeps about the devices, by its names in `DefaultsKey`, each device's made its own (`of(_:)`): the
/// recorder's address, the MACs it is woken at, whether it gives a guide and what it is, the television's address and
/// MAC, the device the remote was last turned to, and what the runs with no screen told once of either. The model reads
/// and writes it through the surroundings in play (`Surroundings.memory`): the app's is its defaults, where the runs
/// with no screen read it, and the demo's is in memory alone (`DemoMemory`).
///
/// What the reader chooses on the screens -- the guide's type and form, the orders, the default mode -- is of no
/// device: it is in `Surroundings.defaults`, in the demo as out of it.
protocol DeviceMemory {
    /// Nil where nothing is kept.
    func text(_ key: String) -> String?
    /// Nil where nothing is kept, which is not false.
    func flag(_ key: String) -> Bool?
    func keep(_ text: String, as key: String)
    func keep(_ flag: Bool, as key: String)
    func forget(_ key: String)
    /// Where what was told once is kept (`KeptOnce`).
    var told: any KeptData { get }
}

extension DeviceMemory {
    /// What is kept of the device in `slot`.
    func of(_ slot: DeviceSlot) -> MemoryOfDevice { MemoryOfDevice(slot: slot, memory: self) }
}

/// What is kept of one device: a `DeviceMemory` as seen for the device in `slot`. What is of a device is read and
/// written through one of these alone, which takes its name from `DefaultsKey` and makes it the device's own
/// (`DeviceSlot.name(for:)`): a name given to the memory itself is the first device's, whichever device was meant.
struct MemoryOfDevice {
    let slot: DeviceSlot
    fileprivate let memory: any DeviceMemory

    fileprivate init(slot: DeviceSlot, memory: any DeviceMemory) {
        self.slot = slot
        self.memory = memory
    }

    func text(_ name: String) -> String? { memory.text(slot.name(for: name)) }
    func flag(_ name: String) -> Bool? { memory.flag(slot.name(for: name)) }
    func keep(_ text: String, as name: String) { memory.keep(text, as: slot.name(for: name)) }
    func keep(_ flag: Bool, as name: String) { memory.keep(flag, as: slot.name(for: name)) }
    func forget(_ name: String) { memory.forget(slot.name(for: name)) }
    /// What the runs with no screen told once of it.
    var toldOnce: KeptOnce { KeptOnce(of: slot, in: memory.told) }
}

extension UserDefaults: DeviceMemory {
    func text(_ key: String) -> String? { string(forKey: key) }
    func flag(_ key: String) -> Bool? { object(forKey: key) == nil ? nil : bool(forKey: key) }
    func keep(_ text: String, as key: String) { set(text, forKey: key) }
    func keep(_ flag: Bool, as key: String) { set(flag, forKey: key) }
    func forget(_ key: String) { removeObject(forKey: key) }
    var told: any KeptData { DefaultsData(defaults: self) }
}

/// The demo's, for as long as the demo lasts: it begins with the invented recorder set up, and nothing else. That one
/// is in the slot of the recorder's link, which outlasts the demo and keeps its slot through it.
final class DemoMemory: DeviceMemory, KeptData, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [String: Any]

    init(recorder slot: DeviceSlot) {
        kept = [slot.name(for: DefaultsKey.recorderHost): DemoRecorder.host,
                slot.name(for: DefaultsKey.recorderMac): DemoRecorder.mac]
    }

    func text(_ key: String) -> String? { read(key) as? String }
    func flag(_ key: String) -> Bool? { read(key) as? Bool }
    func keep(_ text: String, as key: String) { write(text, key) }
    func keep(_ flag: Bool, as key: String) { write(flag, key) }
    func forget(_ key: String) { write(nil, key) }
    var told: any KeptData { self }

    func data(forKey key: String) -> Data? { read(key) as? Data }
    func set(_ data: Data, forKey key: String) { write(data, key) }
    func removeData(forKey key: String) { write(nil, key) }

    private func read(_ key: String) -> Any? { lock.withLock { kept[key] } }
    private func write(_ value: Any?, _ key: String) { lock.withLock { kept[key] = value } }
}
