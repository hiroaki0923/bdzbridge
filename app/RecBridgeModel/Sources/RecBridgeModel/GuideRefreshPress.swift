import Foundation
import Observation

/// 番組表を更新, on the guide's tab and in the settings, each screen with its own: the press, held while the guide
/// cannot be fetched by hand (`AppModel.canRefreshGuideByHand`), and what a refresh that failed had to say, as the
/// screen's one report. Said where it was pressed: the guide's tab has no line of what went wrong while a guide is on
/// screen.
@MainActor
@Observable
public final class GuideRefreshPress {
    @ObservationIgnored private let model: AppModel
    /// What a refresh that failed had to say, until its report is closed (`asked`, `failureClosed`).
    var failure: String?

    public init(model: AppModel) {
        self.model = model
    }

    /// Whether the button is held back.
    public var held: Bool { !model.canRefreshGuideByHand }

    /// The press: every type, from the device the guide comes from (`AppModel.refreshGuideByHandFromSource`). Refused
    /// while held, before anything is asked. What a refresh that failed had to say is put up; one that went through
    /// leaves what is up as it was.
    public func press() async {
        guard !held else { return }
        if let said = await model.refreshGuideByHandFromSource() { failure = said }
    }

    /// What a refresh that failed had to say, as the screen's one report: 番組表を取得できませんでした, what was said, OK.
    public var asked: AppModel.Asked<String>? {
        failure.map { AppModel.Asked($0, key: "failed-\($0)", title: GuideWords.refreshFailedTitle, message: $0.asABody,
                                     action: nil) }
    }

    /// The report has been closed.
    public func failureClosed() {
        failure = nil
    }
}
