import Foundation

/// The guide's two forms, as the screens keep the reader's pick (`DefaultsKey.guideMode`, `AppModel.guideMode`): the
/// list, of every station or of one, and the grid of every station. Anything else kept there is the list.
public enum GuideMode: String, CaseIterable, Sendable {
    case list, grid

    public init(kept: String?) {
        self = kept.flatMap(GuideMode.init(rawValue:)) ?? .list
    }
}
