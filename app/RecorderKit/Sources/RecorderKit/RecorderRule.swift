import Foundation

/// One of the recorder's own おまかせ・まる録 conditions: what the box records by itself, by keyword.
///
/// The channel narrowing the box can hold is neither reported nor accepted over the LAN, so it is not here. A
/// condition read this way and written back would lose it, which is why the client creates and deletes and
/// never updates (docs/xsrs-api.md).
public struct RecorderRule: Equatable, Sendable, Identifiable {
    public var id: String
    /// Composed by the recorder from the genre and the keywords; whatever is sent is replaced.
    public var name: String
    public var keywords: [String]
    public var excluded: [String]
    /// `OR`: any keyword matches; `AND`: all of them.
    public var logic: String
    /// The ARIB level-1 genre; on the wire as hex, `0x50` (type="2") or `0x5*` (type="3").
    public var genreLevel1: Int?
    /// The sub-genre; nil means the whole level-1 genre, the recorder's `0x5*` form.
    public var genreLevel2: Int?
    public var timeScope: String
    public var broadcastingScope: String
    /// 録画モード(地上/BS/CS); the recorder only sends it when asked with Filter "*".
    public var qualityCode: Int?
    /// 録画モード(BS4K/CS4K); DR where the condition was made without one, and not reported for a scope
    /// without the 4K waves.
    public var qualityCode4K: Int?
    public var destination: String

    public var qualityName: String? { qualityCode.flatMap(Codes.quality(code:)) }
    public var qualityName4K: String? { qualityCode4K.flatMap(Codes.quality(code:)) }
    public var logicLabel: String { Codes.ruleLogicLabel[logic] ?? logic }
    public var timeScopeLabel: String { Codes.timeScopeLabel[timeScope] ?? timeScope }
    public var broadcastingScopeLabel: String { Codes.broadcastingScopeLabel[broadcastingScope] ?? broadcastingScope }
    /// The genre as a reader sees it: the level-1 name, or "バラエティ / クイズ" when a sub-genre is set.
    public var genreLabel: String? {
        guard let level1 = genreLevel1, let name = Codes.genreLabel[level1] else { return nil }
        guard let sub = Codes.subGenre(level1: level1, level2: genreLevel2) else { return name }
        return "\(name) / \(sub)"
    }
}
