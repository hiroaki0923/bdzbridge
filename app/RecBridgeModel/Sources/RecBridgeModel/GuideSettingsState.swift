import Foundation
import Observation
import RecorderKit

/// The guide's section of the settings, as the screens lay it out: where the guide comes from, chosen there only where
/// there is a choice, what the cache holds of each type and when it was fetched, the note under the choice and what
/// the helper's last fetch said. A source is chosen through the model (`AppModel.setGuideSourcePreference`).
@MainActor
@Observable
public final class GuideSettingsState {
    @ObservationIgnored private let model: AppModel
    /// 番組表を更新 in the settings, and what a refresh that failed had to say there.
    public let refresh: GuideRefreshPress

    public init(model: AppModel) {
        self.model = model
        refresh = GuideRefreshPress(model: model)
    }

    /// The two sources, the recorder's first, where a helper stands beside a recorder that gives a guide; none
    /// elsewhere, where the guide comes from the one device there is (`AppModel.guideSourceIsChoosable`).
    public var sources: [GuideSourceChoice] { model.guideSourceIsChoosable ? [.recorder, .tv] : [] }

    /// The source chosen, as it was saved (`AppModel.guideSourcePreference`).
    public var chosenSource: GuideSourceChoice { model.guideSourcePreference }

    /// 番組表の取得元 as one line with no choice to make, where the television gives the guide alone
    /// (`AppModel.guideSourceAlone`).
    public var sourceAlone: String? { model.guideSourceAlone }

    /// What the cache holds of each type the guide offers, then 最終更新, when the guide was fetched, and 最終自動更新,
    /// when the overnight run last fetched it, each once there is a time to say. The overnight run's time is read
    /// from what the run wrote each time it is asked: the run tells nothing of it.
    public var facts: [RecorderSettingsState.Fact] {
        var facts = GuideRefresh.offeredTypes(model.counts).map { broadcasting in
            RecorderSettingsState.Fact(label: GuideWords.broadcastingLabel(broadcasting),
                                       value: SettingsWords.countsLine(model.counts[broadcasting]))
        }
        if let refreshed = model.lastGuideRefresh {
            facts.append(RecorderSettingsState.Fact(label: SettingsWords.lastRefreshLabel, value: refreshed))
        }
        if let overnight = model.lastOvernightRefresh {
            facts.append(RecorderSettingsState.Fact(label: SettingsWords.lastOvernightRefreshLabel, value: overnight))
        }
        return facts
    }

    /// The note under the section where there is a source to choose.
    public var footer: String? { model.guideSourceIsChoosable ? SettingsWords.guideSourceFooter : nil }

    /// What the helper's last fetch said, as a body says it: a line of its own, under the note, in red as what any
    /// device said.
    public var problem: String? { model.helperProblem?.asABody }
}
