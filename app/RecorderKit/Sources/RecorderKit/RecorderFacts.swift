import Foundation
import Observation

/// What the recorder's driver has learnt of the recorder for the screens, kept apart from `SessionState`, which
/// holds what every device has, as a television's is (`TVFacts`). False until the recorder has said.
@MainActor
@Observable
public final class RecorderFacts {
    /// Set when the recorder answers its description and refuses the rest, not having let this device in
    /// (`RecorderError.notRegistered`): at an attach, which ends there, or at anything said since
    /// (`RecorderDriver.saidRefusal`). The settings say so (`SessionState.standing`), nothing is asked of the
    /// recorder until another attach (`canBeAsked`), and what is not sent says where to let it in
    /// (`RecorderDriver.whyNotConnected`). An attach that gets past its first call takes it back: the reader has
    /// registered the device on the recorder, which the app cannot know until it asks.
    public internal(set) var needsPairing = false

    public init() {}
}
