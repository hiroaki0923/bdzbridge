import Foundation
import RecorderKit

/// The words of the guide's screen and of a programme's row that are typed in no state of their own, for the screen
/// to lay out: the menu item that goes to now and the two arrows beside the day, the choice of every station and the
/// button that shows them again, the word on a programme that is on the air, the front of the line the search puts
/// under a programme found only in its details, the way to which stations the guide shows, a broadcasting type's
/// name, the button that turns the guide between the list and the grid, the press that fetches the guide again with
/// its alert's title, and the phone's own line for a cache it could not open or read.
public enum GuideWords {
    public static let nowLabel = "今"
    public static let previousDayLabel = "前の日"
    public static let nextDayLabel = "次の日"

    /// What the heading says, and the picker offers, with no station picked; and the button that picks none again when
    /// the one picked leaves nothing to show.
    public static let allStationsLabel = "すべての局"
    public static let showAllStationsLabel = "すべての局を表示"

    /// Said of a programme that is on the air, in its row and in what VoiceOver reads of it.
    public static let onAirLabel = "放送中"

    /// The front of the line the search puts under a programme found only in its details, before the words found and
    /// what is on either side of them.
    public static let detailsPrefix = "詳細："

    /// The way to which stations the guide shows and in what order, called as the settings call it.
    public static let channelsLabel = SettingsWords.channelsLabel

    /// A broadcasting type's name, as the guide's bar offers it and the settings count it: `地上デジタル`, `BS` and the
    /// rest, and a code with no name as it is.
    public static func broadcastingLabel(_ broadcasting: String) -> String {
        Codes.broadcastingLabel[broadcasting] ?? broadcasting
    }

    /// What the heading says when no station is picked and the broadcasting type has no name.
    static let headingFallback = "番組表"

    /// What the button that turns the guide between the list and the grid is called: what a press of it does, from
    /// the one on screen.
    public static func modeLabel(grid: Bool) -> String {
        grid ? "リスト表示にする" : "表形式で表示"
    }

    /// The press's button, and the title of the alert that says what it had to say, on the guide's tab and in
    /// Settings alike (`GuideRefreshPress`).
    public static let refreshGuideLabel = "番組表を更新"
    static let refreshFailedTitle = "番組表を取得できませんでした"

    /// What the phone's line says of a cache that could not be opened, at launch or as the demo begins or ends.
    static func cacheNotOpened(_ error: any Error) -> String {
        "番組表の保存領域を開けませんでした: \(error)"
    }

    /// What the phone's line says of a day the cache could not be read for.
    static func cacheNotRead(_ error: any Error) -> String {
        "番組表を読み込めませんでした: \(error)"
    }
}
