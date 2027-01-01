import Foundation
import RecorderKit
@testable import RecBridgeModel

/// What is kept of the first recorder and the first television, which all but the tests of other slots are about
/// (`OtherSlotsTests`): read from the defaults with no slot to name.
extension KeptOnce {
    static func recorder(in defaults: UserDefaults) -> KeptOnce { defaults.of(.recorder).toldOnce }
    static func television(in defaults: UserDefaults) -> KeptOnce { defaults.of(.tv).toldOnce }
}

extension SavedRecorder {
    init(in memory: any DeviceMemory) { self.init(in: memory.of(.recorder)) }
}

extension SavedTelevision {
    init?(in memory: any DeviceMemory) { self.init(in: memory.of(.tv)) }
}

extension LowSpaceWarning {
    init(defaults: UserDefaults, notifications: Notifications) {
        self.init(kept: defaults.of(.recorder), notifications: notifications)
    }
}

extension GuideSourceChoice {
    static func recorderGivesAGuide(in memory: any DeviceMemory) -> Bool {
        recorderGivesAGuide(in: memory.of(.recorder))
    }
}

extension DemoInPlay {
    convenience init(answerDelay: Duration) { self.init(answerDelay: answerDelay, recorder: .recorder) }
}
