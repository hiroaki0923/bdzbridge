import Foundation
import Observation
import RecBridgeModel
import RecorderKit

/// The settings, as the iOS app's settings screen and the two device pages pushed from it have them, of what Android
/// has yet: on the screen, a row for the recorder and one for the television, the search and the recorders and
/// televisions it found, the guide kept on the phone with where it is fetched from and the stations shown, the demo,
/// and the app; on the recorder's page, how its link stands, what it says of itself, its address and MAC, and the mode
/// a new reservation starts at; on the television's page, its part (`TelevisionPart`). The notifications and the
/// Shortcuts action are the iOS app's own. The labels and the sentences that never change are the model's, kept by
/// Kotlin from the model's start (`SettingsWordsText`, and the television's in `TelevisionWordsText`); what is said
/// by what the model holds comes with each read.
public struct SettingsScreen: Sendable {
    /// What the recorder's row on the screen says (`RecorderSettingsState.summary`).
    public var recorderSummary: Summary
    /// What the recorder says of itself once connected: 機種, 名前, ファームウェア, 番組表, and its disks.
    public var facts: [Fact]
    /// 状態, once there is an address.
    public var standing: String
    /// The fields as the model has them, and how many times the model has set each itself, rather than taken what was
    /// typed: the screen keeps what the reader types as they type it, and takes the model's when the count moves.
    public var typedHost: String
    public var hostSet: Int64
    public var typedMac: String
    public var macSet: Int64
    /// 無線 MAC アドレス, under the MAC field; empty where it is not shown, before the recorder has answered.
    public var wirelessMac: String
    /// What is said under the address field, `addressWarning` in red.
    public var addressNote: String
    public var addressWarning: Bool
    /// このアドレスに接続, or 再接続 in its place, and whether each is held.
    public var offersConnect: Bool
    public var connectHeld: Bool
    public var offersReconnect: Bool
    public var reconnectHeld: Bool
    /// 既定の録画モード.
    public var qualities: [Labelled]
    public var quality: String
    /// The television's part.
    public var television: TelevisionPart
    /// レコーダーとテレビを探す, whether it is held, and how far the search has got (`searched` of `toSearch`, both 0
    /// when none runs, said as `searchingLine`); what it came to, `outcomeFailed` in red, with the line and the causes
    /// under it; and what is said under the search, in the demo or out of it.
    public var searchHeld: Bool
    public var searched: Int64
    public var toSearch: Int64
    public var searchingLine: String
    public var searchFooter: String
    public var outcome: String
    public var outcomeFailed: Bool
    public var outcomeNote: String
    public var causes: [String]
    public var recorders: [FoundRecorder]
    /// The televisions it found, and what is said under them (`FoundTelevision.footer`).
    public var televisions: [FoundTelevision]
    public var televisionsFooter: String
    /// Whether the recorder in play may be changed now (`AppModel.canChangeRecorder`): what the rows and the demo wait
    /// for.
    public var canChoose: Bool
    /// 番組表の取得元: a choice where both a recorder and a registered helper could give the guide, said alone where the
    /// television gives it with no choice to make (`guideSourceAlone`), and nothing otherwise; what is said under the
    /// guide where there is a choice (`guideSourceFooter`, empty otherwise); and what the helper's last fetch said, as
    /// a body says it, for a line of its own in red, with a choice or none.
    public var guideSources: [Labelled]
    public var guideSource: String
    public var guideSourceAlone: String
    public var helperProblem: String
    public var guideSourceFooter: String
    /// What is kept of the guide, under 番組表: each broadcasting type's stations and programmes, when the guide was last
    /// fetched, and when the overnight run last fetched it (最終自動更新), from whichever device gives the guide, which
    /// is not said until a run has fetched one (`AppModel.lastOvernightRefresh`).
    public var guide: [Fact]
    public var refreshHeld: Bool
    /// Whether the demo is on, and what is said under its button.
    public var demo: Bool
    public var demoFooter: String
    public var version: String
    /// The row that opens the tutorial again (`Tutorial.reviewRow`).
    public var tutorialRow: String
    /// The recorder's line while the app works on it, and what went wrong with the phone's own cache, at the screen's
    /// foot; what went wrong with the recorder, as a body says it, under 状態 on the recorder's page
    /// (`RecorderSettingsState.problem`).
    public var busy: String
    public var problem: String
    public var phoneProblem: String
}

/// A label and what is said beside it.
public struct Fact: Sendable {
    public var label: String
    public var value: String
}

/// What a device's row on the settings screen says (`DeviceSummary`): what comes before how its link stands -- the
/// model it said it is, with the mark that joins them --, how its link stands, or that there is no device, and whether
/// the standing is drawn as a problem, while something is said in red on the device's page.
public struct Summary: Sendable {
    public var lead: String
    public var standing: String
    public var troubled: Bool
}

extension Summary {
    init(_ summary: DeviceSummary) {
        self.init(lead: summary.lead, standing: summary.standing, troubled: summary.troubled)
    }
}

/// The settings' labels and sentences that never change, as the model words them -- the recorder's part's
/// (`RecorderSettingsState`), the rest of the screen's (`SettingsWords`), 番組表を更新's with the title of what it had
/// to say (`AppModel.refreshGuideLabel`, `refreshFailedTitle`), and ご利用上の注意 (`Disclaimer.title`) -- for Kotlin
/// to keep from the model's start. The television's own words, its part's, its sheets' and its capabilities page's,
/// are kept the same way (`TelevisionWordsText`). The tutorial says the search's button, the recorders and the
/// televisions it found, the address field's label and placeholder, このアドレスに接続 and サンプルデータで試す in the
/// same words, and the guide's tab the title of what 番組表を更新 had to say.
public struct SettingsWordsText: Sendable {
    public var title: String
    /// The headings over the devices' rows and the search, and over the guide.
    public var devicesHeading: String
    public var guideHeading: String
    /// The recorder's part: what it is called -- its row's label and its page's title --, the headings of its page's
    /// sections, what is said under its MAC, and its labels and buttons.
    public var recorderHeading: String
    public var factsHeading: String
    public var linkHeading: String
    public var reservingHeading: String
    public var recorderFooter: String
    public var standingLabel: String
    public var hostLabel: String
    public var hostPlaceholder: String
    public var macLabel: String
    public var macPlaceholder: String
    public var wirelessMacLabel: String
    public var connectLabel: String
    public var reconnectLabel: String
    public var defaultQualityLabel: String
    public var defaultQualityFooter: String
    public var searchLabel: String
    public var foundRecordersHeading: String
    /// The heading over the likely causes of a search that found nothing, or failed.
    public var causesHeading: String
    /// The televisions found: the card's heading, and what a row says at its end, the one in use -- as a recorder's
    /// row says it too -- or one a tap registers.
    public var foundTelevisionsHeading: String
    public var inUseLabel: String
    public var registerFoundLabel: String
    /// What a found recorder's row says at its end while a tap connects to it.
    public var connectFoundLabel: String
    public var channelsLabel: String
    public var guideSourceLabel: String
    public var refreshGuideLabel: String
    public var refreshFailedTitle: String
    public var enterDemoLabel: String
    public var leaveDemoLabel: String
    public var appHeading: String
    public var disclaimerLabel: String
    public var versionLabel: String

    static let all = SettingsWordsText(
        title: SettingsWords.title, devicesHeading: SettingsWords.devicesHeading,
        guideHeading: SettingsWords.guideHeading, recorderHeading: RecorderSettingsState.heading,
        factsHeading: RecorderSettingsState.factsHeading, linkHeading: RecorderSettingsState.linkHeading,
        reservingHeading: RecorderSettingsState.reservingHeading,
        recorderFooter: RecorderSettingsState.footer, standingLabel: RecorderSettingsState.standingLabel,
        hostLabel: RecorderSettingsState.hostLabel, hostPlaceholder: RecorderSettingsState.hostPlaceholder,
        macLabel: RecorderSettingsState.macLabel, macPlaceholder: RecorderSettingsState.macPlaceholder,
        wirelessMacLabel: RecorderSettingsState.wirelessMacLabel,
        connectLabel: RecorderSettingsState.connectLabel, reconnectLabel: RecorderSettingsState.reconnectLabel,
        defaultQualityLabel: SettingsWords.defaultQualityLabel,
        defaultQualityFooter: SettingsWords.defaultQualityFooter,
        searchLabel: SettingsWords.searchLabel, foundRecordersHeading: SettingsWords.foundRecordersHeading,
        causesHeading: SettingsWords.causesHeading,
        foundTelevisionsHeading: SettingsWords.foundTelevisionsHeading, inUseLabel: SettingsWords.inUseLabel,
        registerFoundLabel: SettingsWords.registerFoundLabel, connectFoundLabel: SettingsWords.connectFoundLabel,
        channelsLabel: SettingsWords.channelsLabel, guideSourceLabel: SettingsWords.guideSourceLabel,
        refreshGuideLabel: AppModel.refreshGuideLabel, refreshFailedTitle: AppModel.refreshFailedTitle,
        enterDemoLabel: SettingsWords.enterDemoLabel, leaveDemoLabel: SettingsWords.leaveDemoLabel,
        appHeading: SettingsWords.appHeading, disclaimerLabel: Disclaimer.title,
        versionLabel: SettingsWords.versionLabel)
}

/// How many times the model has set each of the settings' fields to something else itself, rather than taken what was
/// typed (`SettingsScreen.hostSet`, `macSet`).
@MainActor @Observable
final class Typing {
    var hostSet: Int64 = 0
    var macSet: Int64 = 0

    nonisolated init() {}

    /// Does `change`, which may set the fields, and counts each it set to something else, in the same turn: a keystroke
    /// then never comes between the setting and the count, to be kept over what the model set.
    func counting(_ recorder: RecorderSettingsState, _ change: () -> Void) {
        let host = recorder.typedHost, mac = recorder.typedMac
        change()
        if recorder.typedHost != host { hostSet += 1 }
        if recorder.typedMac != mac { macSet += 1 }
    }
}

/// The mode the settings hold for a new reservation, kept where the iOS screen keeps it, under its key in the model's
/// settings (`DefaultsKey.defaultQuality`), which are touched on the main actor alone, as the model touches them; and
/// here for the screen to be told when it changes.
@MainActor @Observable
final class ChosenQuality {
    @ObservationIgnored let defaults: WrittenDefaults
    private(set) var code: String

    init(_ defaults: WrittenDefaults) {
        self.defaults = defaults
        code = DefaultQuality.current(in: defaults)
    }

    /// One the recorder records in.
    func choose(_ code: String) {
        guard RecorderDriver.recordsIn.contains(code) else { return }
        defaults.set(code, forKey: DefaultsKey.defaultQuality)
        self.code = code
    }
}

public final class SettingsWindow: Sendable {
    let model: AppModel
    let recorder: RecorderSettingsState
    let television: TVSettingsState
    private let quality: ChosenQuality
    private let typing = Typing()
    private let shown: Watched<SettingsScreen>
    private let follows = Follows()

    @MainActor
    init(_ model: AppModel, quality: ChosenQuality, version: String) {
        self.model = model
        let recorder = RecorderSettingsState(model: model)
        let television = TVSettingsState(model: model)
        let typing = typing
        self.recorder = recorder
        self.television = television
        self.quality = quality
        shown = Watched { SettingsWindow.screen(model, recorder, television, quality, typing, version) }
        // As the iOS screen follows them: `onChange(of: recorder.macShown, initial: true)` and
        // `onChange(of: model.host)`.
        typing.counting(recorder) { recorder.macMoved() }
        follows.add(onChange(of: { recorder.macShown }) { _ in typing.counting(recorder) { recorder.macMoved() } })
        follows.add(onChange(of: { model.host }) { _ in typing.counting(recorder) { recorder.hostMoved() } })
    }

    public func read() async -> SettingsScreen { await shown.read() }

    public func observe(_ listener: some ScreenListener) {
        follows.add(shown.watch(listener))
    }

    /// The settings have come on screen: an empty address field starts at the saved address.
    public func appeared() async {
        await MainActor.run { typing.counting(recorder) { recorder.appeared() } }
    }

    /// What the reader typed into the address field, and into the MAC field, where the MAC is kept as it is typed:
    /// `seen` is the field's count (`hostSet`, `macSet`) the screen had taken when it was typed. Typed over a value the
    /// model has replaced since, it is dropped, as the screen drops it for the model's when the count moves; kept, the
    /// screen would show the model's value and the model hold the keystroke.
    public func typeHost(_ text: String, seen: Int64) async {
        await MainActor.run { if seen == typing.hostSet { recorder.typedHost = text } }
    }

    public func typeMac(_ text: String, seen: Int64) async {
        await MainActor.run { if seen == typing.macSet { recorder.typedMac = text } }
    }

    // Each press does nothing while the model holds its button back, as the iOS screen's disabled button does, and is
    // begun in the turn that checks it (`pressed`): what Compose shows comes a turn after the model.

    /// このアドレスに接続, and 再接続, which go by what was typed and so come after the keystrokes before them. Each
    /// answers once begun, as the iOS button's task goes on by itself: the connect goes on in the model, and the
    /// keystrokes after it are not held back behind it. The model holds a second press back meanwhile.
    public func connect() async {
        await MainActor.run {
            typing.counting(recorder) {
                _ = pressed(recorder.offersConnect && !recorder.holdsConnect) { await self.recorder.connect() }
            }
        }
    }

    public func reconnect() async {
        await MainActor.run {
            _ = pressed(recorder.offersReconnect && !recorder.holdsReconnect) { await self.recorder.reconnect() }
        }
    }

    /// A recorder the search found, tapped.
    public func choose(_ host: String) async {
        let choosing = await MainActor.run { () -> Task<Void, Never>? in
            var choosing: Task<Void, Never>?
            typing.counting(recorder) { choosing = pressed(model.canChangeRecorder) { await self.recorder.choose(host) } }
            return choosing
        }
        await choosing?.value
    }

    /// 既定の録画モード, one the recorder records in.
    public func chooseQuality(_ code: String) async {
        await MainActor.run { quality.choose(code) }
    }

    /// 再接続, for the television.
    public func reconnectTV() async {
        await MainActor.run {
            _ = pressed(television.offersReconnect && !television.holdsReconnect) { await self.television.reconnect() }
        }
    }

    /// ヘルパーの登録を解除.
    public func forgetHelper() async {
        await MainActor.run { if television.helperRegistered { television.forgetHelper() } }
    }

    /// テレビを外す: the question, once what waits for the television is counted.
    public func removeTV() async {
        await MainActor.run { pressed(!television.holdsRemoving) { await self.television.remove() } }?.value
    }

    /// 外す, under the question, and the question closed without it.
    public func confirmRemovingTV() async {
        await MainActor.run { pressed(television.asksToRemove) { await self.television.confirmRemoving() } }?.value
    }

    public func removalClosed() async {
        await MainActor.run { television.removalClosed() }
    }

    /// 番組表の取得元, `recorder` or `tv`, where there is a choice.
    public func chooseGuideSource(_ code: String) async {
        let choosing = await MainActor.run { () -> Task<Void, Never>? in
            guard model.guideSourceIsChoosable, let choice = GuideSourceChoice(rawValue: code) else { return nil }
            return Task.immediate { await self.model.setGuideSourcePreference(choice) }
        }
        await choosing?.value
    }

    /// 対応状況を調べる: what the television added says it speaks (`AppModel.tvCapabilities`) -- what it is and what it
    /// can do, as rows, and the whole as text to copy --, or nothing with none added. The page's words are kept from
    /// the model's start (`TelevisionWordsText`).
    public func tvCapabilities() async -> CapabilitiesText {
        guard let host = await MainActor.run(body: { model.tv?.host }) else {
            return CapabilitiesText(about: [], summary: [], text: "")
        }
        return CapabilitiesText(await model.tvCapabilities(at: host))
    }

    /// レコーダーとテレビを探す.
    public func search() async {
        await MainActor.run { if !model.holdsTheSearchButton { model.scanForDevices() } }
    }

    /// 番組表を更新: what it had to say, for the question that says it, or nothing.
    public func refreshGuide() async -> String {
        let refreshing = await MainActor.run { () -> Task<String?, Never>? in
            guard model.canRefreshGuideByHand else { return nil }
            return Task.immediate { await self.model.refreshGuideByHandFromSource() }
        }
        return (await refreshing?.value ?? nil)?.asABody ?? ""
    }

    /// サンプルデータで試す, and サンプルデータを終了する.
    public func enterDemo() async {
        await MainActor.run { pressed(model.canChangeRecorder && !model.demo) { await self.model.enterDemo() } }?.value
    }

    public func leaveDemo() async {
        await MainActor.run { pressed(model.canChangeRecorder && model.demo) { await self.model.leaveDemo() } }?.value
    }

    /// ご利用上の注意 (`Disclaimer`): its title, what it opens with, its sections -- each heading as the label and its
    /// text as the value --, and the link to the source.
    public func disclaimer() -> DisclaimerText {
        DisclaimerText(title: Disclaimer.title, opening: Disclaimer.opening,
                       sections: Disclaimer.sections.map { Fact(label: $0.heading, value: $0.body) },
                       link: Disclaimer.sourceLink, url: Disclaimer.sourceURL)
    }

    @MainActor
    private static func screen(_ model: AppModel, _ recorder: RecorderSettingsState, _ television: TVSettingsState,
                               _ quality: ChosenQuality, _ typing: Typing, _ version: String) -> SettingsScreen {
        let facts = recorder.facts.map { Fact(label: $0.label, value: $0.value) }
        var guide = GuideRefresh.offeredTypes(model.counts).map { broadcasting in
            Fact(label: Codes.broadcastingLabel[broadcasting] ?? broadcasting,
                 value: SettingsWords.countsLine(model.counts[broadcasting]))
        }
        if let refreshed = model.lastGuideRefresh {
            guide.append(Fact(label: SettingsWords.lastRefreshLabel, value: refreshed))
        }
        // Read from what the overnight run wrote each time the screen is made, as the iOS screen reads it: the run
        // tells nothing of it, and a screen open as it ends says it the next time something else moves.
        if let overnight = model.lastOvernightRefresh {
            guide.append(Fact(label: SettingsWords.lastOvernightRefreshLabel, value: overnight))
        }
        let note = recorder.tidied.note
        let outcome = model.scanOutcome
        let scanning = model.searchProgress
        return SettingsScreen(
            recorderSummary: Summary(recorder.summary), facts: facts, standing: recorder.standing ?? "",
            typedHost: recorder.typedHost, hostSet: typing.hostSet, typedMac: recorder.typedMac, macSet: typing.macSet,
            wirelessMac: recorder.wirelessMacShown ?? "",
            addressNote: note?.text ?? "", addressWarning: note?.warning ?? false,
            offersConnect: recorder.offersConnect, connectHeld: recorder.holdsConnect,
            offersReconnect: recorder.offersReconnect, reconnectHeld: recorder.holdsReconnect,
            qualities: RecorderDriver.recordsIn.map { Labelled(code: $0, label: SheetWords.qualityLabel($0)) },
            quality: quality.code, television: TelevisionPart(model, television),
            searchHeld: model.holdsTheSearchButton,
            searched: Int64(scanning?.done ?? 0), toSearch: Int64(scanning?.total ?? 0),
            searchingLine: scanning.map(SettingsWords.searchingLine) ?? "",
            searchFooter: SettingsWords.searchFooter(inDemo: model.demo),
            outcome: outcome?.text ?? "", outcomeFailed: outcome?.failed ?? false,
            outcomeNote: outcome?.noRecorderBeside ?? "", causes: outcome?.causes ?? [],
            recorders: model.found.map { FoundRecorder($0, inUse: model.inUse($0)) },
            televisions: FoundTelevision.all(model), televisionsFooter: FoundTelevision.footer(model),
            canChoose: model.canChangeRecorder,
            guideSources: model.guideSourceIsChoosable
                ? [Labelled(code: GuideSourceChoice.recorder.rawValue, label: SettingsWords.guideSourceName(.recorder)),
                   Labelled(code: GuideSourceChoice.tv.rawValue, label: SettingsWords.guideSourceName(.tv))] : [],
            guideSource: model.guideSourcePreference.rawValue,
            guideSourceAlone: model.guideSourceAlone ?? "",
            helperProblem: model.helperProblem?.asABody ?? "",
            guideSourceFooter: model.guideSourceIsChoosable ? SettingsWords.guideSourceFooter : "",
            guide: guide, refreshHeld: !model.canRefreshGuideByHand, demo: model.demo,
            demoFooter: SettingsWords.demoFooter(inDemo: model.demo), version: version,
            tutorialRow: Tutorial.reviewRow,
            busy: model.busy ?? "", problem: recorder.problem ?? "",
            phoneProblem: model.phoneProblem?.asABody ?? "")
    }
}

/// What the television says it speaks, for its page (`TVCapabilitiesReport`): what it is, each a label and its value,
/// and what it can do, each with what that goes by as well; and the whole as text, which the page's copy takes.
public struct CapabilitiesText: Sendable {
    public var about: [Fact]
    public var summary: [CapabilityLine]
    public var text: String
}

/// One thing the app does with the television (`TVCapabilities.Line`): what it is, the verdict, and what that goes
/// by, empty where nothing is said of it.
public struct CapabilityLine: Sendable {
    public var label: String
    public var value: String
    public var note: String
}

extension CapabilitiesText {
    init(_ report: TVCapabilitiesReport) {
        self.init(about: report.about.map { Fact(label: $0.label, value: $0.value) },
                  summary: report.summary.map { CapabilityLine(label: $0.label, value: $0.value, note: $0.note ?? "") },
                  text: report.text)
    }
}

public struct DisclaimerText: Sendable {
    public var title: String
    public var opening: String
    public var sections: [Fact]
    public var link: String
    public var url: String
}

/// Begins `work` now, on the main actor and up to its first wait, if `may` lets it: a press checked and begun in one
/// turn, so that a second press checks what the first has held by then -- a connect under way, a host changed.
@MainActor
func pressed(_ may: Bool, _ work: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
    may ? Task.immediate { await work() } : nil
}
