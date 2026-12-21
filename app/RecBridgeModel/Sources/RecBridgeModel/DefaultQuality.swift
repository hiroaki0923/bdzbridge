import Foundation
import RecorderKit

/// The recording mode a new reservation and a new keyword condition start at, as the model reads it once, as it is
/// made (`AppModel.defaultQuality`): the one chosen in the settings, while the recorder records in it, and LSR
/// otherwise. Chosen there and only there (`AppModel.choose(defaultQuality:)`): the sheets start their own picker
/// from the model's and leave it alone, where they used to be bound to it, so that trying a mode on one programme
/// quietly changed the next one's.
enum DefaultQuality {
    static let fallback = "LSR"

    /// The mode saved in `defaults`, the model's (`Surroundings.defaults`).
    static func current(in defaults: UserDefaults) -> String {
        let saved = defaults.string(forKey: DefaultsKey.defaultQuality) ?? fallback
        return RecorderDriver.recordsIn.contains(saved) ? saved : fallback
    }
}
