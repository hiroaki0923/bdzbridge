import Foundation
import Observation
import RecorderKit

/// The guide's bar as the reader works it: the broadcasting type, the station the list is narrowed to, the day with a
/// step either side, and the list or the grid. The screens lay it out; the model keeps what is chosen. A choice that
/// needs the guide read again sets what is chosen at once and starts the read, which it hands back for whoever would
/// wait for it, as going to now does (`AppModel.goToNow`).
@MainActor
@Observable
public final class GuideState {
    @ObservationIgnored private let model: AppModel
    /// 番組表を更新 on the guide's tab, and what a refresh that failed had to say there.
    public let refresh: GuideRefreshPress

    public init(model: AppModel) {
        self.model = model
        refresh = GuideRefreshPress(model: model)
    }

    /// The station picker's choice of every station.
    public static let allStations = -1

    /// A broadcasting type the bar offers: its code, and its name (`GuideWords.broadcastingLabel`).
    public struct Choice: Equatable, Sendable {
        public let code: String
        public let label: String
    }

    // MARK: - the list or the grid

    /// Whether the guide is the grid, which shows every station, rather than the list.
    public var grid: Bool { model.guideMode == .grid }

    /// The list or the grid, kept by the model. The one on screen again changes nothing.
    public func show(_ mode: GuideMode) {
        model.guideMode = mode
    }

    /// What the button that turns the guide between the two says: what a press of it does.
    public var switchLabel: String { AppModel.guideModeLabel(grid: grid) }

    // MARK: - the type

    /// The types the guide offers, a 4K one only where the cache has stations of it, by their names.
    public var broadcastings: [Choice] {
        GuideRefresh.offeredTypes(model.counts).map { Choice(code: $0, label: GuideWords.broadcastingLabel($0)) }
    }

    /// A type, chosen at once, which lets go of the station the list was narrowed to where the type is another; and
    /// the guide read again, the same type as well.
    @discardableResult
    public func choose(broadcasting: String) -> Task<Void, Never> {
        model.broadcasting = broadcasting
        return readAgain()
    }

    // MARK: - the station

    /// The station the list is narrowed to, by its service id, or `allStations`.
    public var station: Int { model.serviceFilter ?? Self.allStations }

    /// Narrows the list to a station, or with `allStations`, or any number below nought, shows every station again.
    /// The list is narrowed from what is read, so nothing is read again.
    public func choose(station: Int) {
        model.serviceFilter = station < 0 ? nil : station
    }

    /// Whether the list is narrowed to one station. The grid is not, whatever the list is narrowed to.
    public var narrowed: Bool { !grid && model.serviceFilter != nil }

    // MARK: - the day

    /// The day shown, by its place among the days; the first's where it is none of them.
    public var dayIndex: Int {
        model.days.firstIndex { Calendar.current.isDate($0, inSameDayAs: model.day) } ?? 0
    }

    /// Whether there is a day before the one shown, and one after it: what the arrows beside the day go by.
    public var canGoBack: Bool { dayIndex > 0 }
    public var canGoForward: Bool { dayIndex < model.days.count - 1 }

    /// A day, shown at once, and the guide read again, the same day as well.
    @discardableResult
    public func choose(day: Date) -> Task<Void, Never> {
        model.day = day
        return readAgain()
    }

    /// The day at `index` among the days, as `choose(day:)` shows it; nothing for a place that is none of theirs.
    @discardableResult
    public func choose(dayAt index: Int) -> Task<Void, Never>? {
        guard model.days.indices.contains(index) else { return nil }
        return choose(day: model.days[index])
    }

    /// The day `by` days on from the one shown, or back with a negative number; nothing past either end.
    @discardableResult
    public func step(_ by: Int) -> Task<Void, Never>? {
        choose(dayAt: dayIndex + by)
    }

    private func readAgain() -> Task<Void, Never> {
        Task { await model.reloadFromCache() }
    }
}
