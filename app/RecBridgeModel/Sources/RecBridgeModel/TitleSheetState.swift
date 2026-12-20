import Foundation
import Observation
import RecorderKit

/// One recording's sheet as the reader works it: what it says of the recording, playing it on the television,
/// protecting it, deleting it, and the one question or report up at a time. The screen lays it out and hands this the
/// reader's presses; what each press does, what is held back and what the sheet says are here, where a test can hold
/// them. A recorder's recording plays on the television the recorder is wired to, and a television's on the
/// television itself; what a television's row says of itself is all that is shown of it.
@MainActor
@Observable
public final class TitleSheetState {
    public let title: RecordedTitle
    @ObservationIgnored private let model: AppModel
    /// How often the television's power is read again while the sheet is open (`followThePower`).
    @ObservationIgnored private let poll: Duration

    /// The programme's summary and details, read as the sheet opens.
    public private(set) var detail: (summary: String, details: [String])?
    /// The question before a delete is up.
    public private(set) var confirmingDelete = false
    /// What the sheet asked for and did not come to pass: the device's answer, or why nothing was sent.
    public private(set) var failure: String?
    /// What a delete that went through had to say -- that the recording was deleted already -- said in the report,
    /// whose closing closes the sheet.
    public private(set) var told: String?
    public private(set) var deleted = false
    /// Whether one of the sheet's own requests is out -- playback, the power, the protect, the delete -- which holds
    /// the sheet open until it is answered, so that what it came to is said here rather than lost with a closed sheet,
    /// and its controls from the press, before the recorder's line is up. Not its details, which are asked as it opens
    /// and may be left behind.
    public private(set) var requestOut = false
    /// The question before a television in standby is switched on to play a recording is up.
    public private(set) var askingToSwitchOn = false
    /// What is known of the television's power, for a television's recording: read quietly as the sheet opens, and
    /// learnt from what a play or a key came to. Nil while it is not known, and for a recorder's recording.
    public private(set) var televisionPower: DevicePower?
    /// Whether 一時停止 / 再開 sends the pause next, rather than the play that goes on from it: the two go by turns,
    /// beginning again with the pause as the sheet opens, as 再生 is pressed and once a 停止 is taken.
    @ObservationIgnored private var pausesNext = true
    /// How many plays and keys have been answered, so that a quiet read of the power sent before one is not put
    /// over what it learnt.
    @ObservationIgnored private var answered = 0

    /// `poll` is short only in the tests, which have no seconds to wait.
    public init(title: RecordedTitle, model: AppModel, poll: Duration = RemoteState.powerReadEvery) {
        self.title = title
        self.model = model
        self.poll = poll
    }

    /// The sheet has opened: the programme's details are read, and for a television's recording, after them, the
    /// television's power, quietly.
    public func opened() async {
        detail = await model.detail(of: title)
        guard title.device == .tv else { return }
        // A play or a key answered meanwhile knows the power better than a read sent before it.
        let asked = answered
        let power = await model.power(of: .tv)
        if answered == asked, let power { televisionPower = power }
    }

    /// For a television's recording, reads the television's power again every `poll` until the task it is awaited
    /// in is cancelled, as the remote does (`RemoteState`), so that 一時停止 / 再開 and 停止 are faint exactly while
    /// the television is in standby, though it be switched on or off with its own remote. The screen awaits it after
    /// `opened`, in the task the sheet's opening has, which ends it as the sheet goes. Nothing is read while the app
    /// is away, nor while a play or a key of the sheet's is out or the question before switching the television on
    /// is up: what they come to says the power. A read is kept only where no play or key was answered while it was
    /// out, and one with no clear answer leaves what is known. For a recorder's recording it returns at once.
    public func followThePower() async {
        guard title.device == .tv else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: poll)
            guard !Task.isCancelled else { return }
            guard !requestOut, !askingToSwitchOn, !model.inBackground else { continue }
            let asked = answered
            guard let power = await model.power(of: .tv), answered == asked, !requestOut else { continue }
            televisionPower = power
        }
    }

    // MARK: - what the sheet shows

    /// The live copy, since protecting it changes the list underneath.
    public var current: RecordedTitle { model.row(like: title) ?? title }

    /// Whether the list still has the recording: a bulk delete, or the list read again, can take it away under the
    /// sheet, which then closes as after its own delete. By the whole list, not by what a filter shows.
    var listed: Bool { model.row(like: title) != nil }

    /// Whether the sheet is to close for a recording gone from the list: once nothing of its own is out or up -- a
    /// request, or the question or report, the delete's question among them, whose closing closes it then.
    var goneFromTheList: Bool {
        !listed && !requestOut && !deleted && failure == nil && told == nil && !confirmingDelete
    }

    /// Set once the sheet is to close: its own delete went through, or the recording went from the list under it.
    public var done: Bool { deleted || goneFromTheList }

    /// 視聴状態: recording now, or how far it was watched, with the minutes where it was watched partway.
    public var viewing: String {
        if current.recording { return "録画中" }
        guard current.watchState == .partway, let resume = current.resumeSec else { return current.watchState.label }
        return "\(current.watchState.label)（\(resume / 60)分）"
    }

    /// テレビで再生: every recording, a recorder's on the television the recorder is wired to and a television's on
    /// the television itself.
    public var offersPlayback: Bool { true }

    /// The recorder cannot be told where to start: `play` begins at the beginning whatever position is sent
    /// (docs/xsrs-api.md). A recording watched partway says so on the button, rather than surprise a reader who
    /// expected to carry on where they left off. A television chooses where to start by itself, and goes on from
    /// where a recording was stopped (docs/bravia-api.md), so its recordings' button is 再生 whatever they were
    /// watched to.
    public var playLabel: String {
        current.device == .recorder && current.watchState == .partway ? "最初から再生" : "再生"
    }

    /// Why 再生 is held, where its own door would turn it away: 一時停止 and 停止 are about what is on the television.
    public var whyNotPlayed: String? { model.whyNot(playing: current) }

    /// What is said under the playback's buttons: why 再生 is held, or where it plays.
    public var playbackNote: String {
        whyNotPlayed ?? (current.device == .tv ? Self.televisionPlaybackNote : Self.recorderPlaybackNote)
    }

    /// 一時停止 / 再開: a recorder's, whose pause is a toggle; a television's where it lists both the pause key and
    /// the play key its press sends by turns.
    public var offersPause: Bool {
        current.device == .recorder || [TVDriver.pauseKey, TVDriver.playOnKey].allSatisfy(lists)
    }

    /// 停止: a recorder's; a television's where it lists the stop key.
    public var offersStop: Bool { current.device == .recorder || lists(TVDriver.stopKey) }

    /// Whether the television lists the key of this name, as its last attach read them.
    private func lists(_ name: String) -> Bool { model.tvRemoteKeys.contains { $0.name == name } }

    /// The playback's buttons are held while the device that holds the recording works, and from the press until
    /// the sheet's own request is answered. 一時停止 is one toggle on the recorder, so a second tap while the first was
    /// still on its way resumed what the reader had meant to pause; and turning the recorder on to play takes long
    /// enough to invite a second tap too.
    public var holdsPlayback: Bool { model.isBusy(for: current.device) || requestOut || askingToSwitchOn }

    /// 一時停止 / 再開 and 停止 are held as the playback's buttons are, and, for a television's recording, while the
    /// television is known to be in standby: it is pressed no key but its power key then, and what is not pressed is
    /// faint. 再生 is not, its press being what asks whether to switch the television on.
    public var holdsPauseAndStop: Bool {
        holdsPlayback || (current.device == .tv && televisionPower == .standby)
    }

    /// 再生 is held where the recording cannot be played (`whyNotPlayed`) and while the rest of the playback is
    /// (`holdsPlayback`); not for a television in standby, whose press is what asks to switch it on.
    public var holdsPlaying: Bool { whyNotPlayed != nil || holdsPlayback }

    /// レコーダーの電源を入れる, for a recorder's recording, while the recorder is in a standby that playing cannot
    /// reach.
    public var offersPower: Bool { current.device == .recorder && model.needsPower }

    public var protectLabel: String { current.device == .tv ? "保護" : "保護（自動削除の対象外にする）" }

    /// The protect is held while a run is under way as well as while the device works (`AppModel.canAlter`): a run
    /// walks the list it writes to. Not by an id about to go, nor one of a disk gone from the slot: the protect's
    /// door's rule, which the sentence under the delete says as well.
    public var holdsProtect: Bool { model.whyNot(altering: current) != nil || !model.canAlter(current) || requestOut }

    /// Why the delete is held, where its own door would turn it away: said under it.
    public var whyNotDeleted: String? { model.whyNot(deleting: current) }

    /// この録画を削除: offered only where the delete's own door would let it through.
    public var holdsDelete: Bool { whyNotDeleted != nil || !model.canAlter(current) || requestOut }

    // MARK: - the sheet's words

    /// The sheet's title, and the words only this sheet says: the labels of when it was recorded, of its size and of
    /// how far it was watched, the section that plays it with its buttons beside 再生, and the button that deletes it.
    /// What it says as the other sheets do is `SheetWords`. The recordings' menu that narrows heads the watch state
    /// with 視聴状態 in the same word (`RecordingsState`).
    public static let sheetTitle = "録画"
    public static let recordedLabel = "録画"
    public static let sizeLabel = "サイズ"
    public static let viewingLabel = "視聴状態"
    public static let playbackHeading = "テレビで再生"
    public static let pauseLabel = "一時停止 / 再開"
    public static let stopLabel = "停止"
    public static let powerLabel = "レコーダーの電源を入れる"
    public static let deleteLabel = "この録画を削除"

    /// What is said under the playback's buttons, where 再生 is not held: a recorder's recording plays on the
    /// television the recorder is wired to, a television's on the television itself, going on from where it was
    /// stopped as the television's own player does.
    public static let recorderPlaybackNote = "レコーダーに接続されたテレビで再生されます。"
    public static let televisionPlaybackNote = "テレビで再生されます。途中まで見た録画は、続きから再生されます。"

    /// The question before a television in standby is switched on to play, and its yes: the remote's word for
    /// switching a device on (`RemoteState.confirmLabel`). Its no is `SheetWords.cancelLabel`.
    public static let switchOnQuestion = "テレビの電源を入れて再生しますか？"
    public static let switchOnLabel = RemoteState.confirmLabel

    /// The recording's mode as a value, in the words a picker offers it in: nil where its code is none the tables
    /// know, and the row is left out.
    public var qualityLabel: String? { current.qualityName.map(SheetWords.qualityLabel) }

    // MARK: - the question or the report

    /// What the one question or report is for: what went wrong wins, then what a delete had to say, then the
    /// question before a television in standby is switched on, then the one before a delete.
    public enum Ask: Equatable, Sendable {
        case delete
        case switchOn
        case failed(String)
        case told(String)
    }

    public var ask: Ask? {
        if let failure { return .failed(failure) }
        if let told { return .told(told) }
        if askingToSwitchOn { return .switchOn }
        return confirmingDelete ? .delete : nil
    }

    /// The question or the report up, as the screens draw it: 削除する, held while the device works or a run is
    /// under way, or 電源を入れる, each with キャンセル; OK alone under a report.
    public var asked: AppModel.Asked<Ask>? {
        ask.map { asked in
            let action: (label: String, destructive: Bool)? = switch asked {
            case .delete: (SheetWords.confirmDeleteLabel, true)
            case .switchOn: (Self.switchOnLabel, false)
            case .failed, .told: nil
            }
            return AppModel.Asked(asked, key: key, title: askTitle, message: askMessage, action: action,
                                  held: asked == .delete && holdsConfirmingDelete,
                                  closing: action == nil ? SheetWords.okLabel : SheetWords.cancelLabel)
        }
    }

    /// What tells the question or report up from the next, for a press that comes back with it.
    var key: String { "\(confirmingDelete)|\(askingToSwitchOn)|\(failure ?? "")|\(told ?? "")" }

    /// Whether the one question or report is up.
    var isAsking: Bool { confirmingDelete || askingToSwitchOn || failure != nil || told != nil }

    var askTitle: String {
        failure != nil ? SheetWords.failureTitle : told != nil ? "録画"
            : askingToSwitchOn ? Self.switchOnQuestion : SheetWords.deleteRecordingQuestion
    }

    /// The report's sentence, or what the delete's question says; the question before switching the television on
    /// says nothing under it.
    var askMessage: String {
        if let failure { return failure.asABody }
        if let told { return told.asABody }
        if askingToSwitchOn { return "" }
        return "\(current.title)\n" + [current].deletedForGood.asABody
    }

    /// Whether it is the question before a delete, with 削除する and キャンセル, rather than a report with OK.
    var asksBeforeDeleting: Bool { failure == nil && told == nil && !askingToSwitchOn }

    /// Whether it is the question before a television in standby is switched on to play, with 電源を入れる and
    /// キャンセル.
    var asksBeforeSwitchingOn: Bool { failure == nil && told == nil && askingToSwitchOn }

    /// 削除する under the question is held while the device works or a run is under way.
    var holdsConfirmingDelete: Bool { !model.canAlter(current) }

    // MARK: - the reader's presses

    /// 再生, 一時停止 / 再開 or 停止 on the television: `play`, `pause` or `stop`. 一時停止 / 再開 sends a pause and
    /// a play that goes on from it by turns (`AppModel.play`'s `pause` and `resume`), the next turn being the pause
    /// again once 再生 has been pressed or a 停止 taken; a turn passes only with a press that was taken. A second
    /// pause sent to a television, and its stop key, have not been measured (docs/bravia-api.md): what a television
    /// does with either is what its own remote's key does.
    ///
    /// A play a television in standby was not sent asks whether to switch it on (`switchOnAndPlay`); a key it was
    /// not sent says nothing, its buttons going faint (`holdsPauseAndStop`).
    public func play(_ operation: String) {
        let current = current
        if operation == "play" { pausesNext = true }
        let sent = operation == "pause" && !pausesNext ? "resume" : operation
        pressing {
            let came = await self.model.play(current, sent)
            if came == .pressed, operation == "pause" { self.pausesNext.toggle() }
            if came == .pressed, operation == "stop" { self.pausesNext = true }
            if came == .inStandby, operation == "play" { self.askingToSwitchOn = true }
            return came
        }
    }

    /// 電源を入れる, under the question: the television switched on and the recording played on it.
    func switchOnAndPlay() {
        let current = current
        askingToSwitchOn = false
        pausesNext = true
        pressing { await self.model.switchOnAndPlay(current) }
    }

    /// レコーダーの電源を入れる.
    public func powerOn() {
        request { await self.model.powerOn() }
    }

    /// 保護, turned on or off.
    public func setProtected(_ on: Bool) {
        let current = current
        request { await self.model.setProtected(current, on) }
    }

    /// この録画を削除: the question first.
    public func delete() { confirmingDelete = true }

    /// 削除する under the question before a delete, or 電源を入れる under the one before a television in standby is
    /// switched on to play: a report has no button that does something.
    public func act(on asked: Ask) {
        switch asked {
        case .delete: confirmDelete()
        case .switchOn: switchOnAndPlay()
        case .failed, .told: break
        }
    }

    /// 削除する, under the question.
    func confirmDelete() {
        let title = current
        request {
            let came = await self.model.delete(title)
            switch came {
            case .done(let more?): self.told = more
            case .done(nil): self.deleted = true
            case .notDone: break
            }
            return came
        }
    }

    /// The question or report has been closed, whichever it was: a delete that went through with something to say
    /// closes the sheet with it.
    public func askClosed() {
        if told != nil { deleted = true }
        confirmingDelete = false
        askingToSwitchOn = false
        failure = nil
        told = nil
    }

    /// Asks `operation` with the sheet held until it is answered, and says what it came to.
    private func request(_ operation: @escaping @MainActor () async -> Altered) {
        requestOut = true
        Task {
            let came = await operation()
            requestOut = false
            if case .notDone(let why) = came { failure = why }
        }
    }

    /// Asks a play or a key with the sheet held until it is answered, as `request` does, and learns from what it came
    /// to whether a television is on: a play taken, or the power key's own, says it is; one in standby, that it is
    /// not. Nothing is said of a play taken, or of a television in standby: the question, or the faint buttons, say
    /// that. A key the television does not list is said as the remote says it.
    private func pressing(_ operation: @escaping @MainActor () async -> Pressed) {
        requestOut = true
        let onTelevision = current.device == .tv
        Task {
            let came = await operation()
            requestOut = false
            answered += 1
            switch came {
            case .pressed, .switchedOn: if onTelevision { televisionPower = .on }
            case .inStandby: if onTelevision { televisionPower = .standby }
            case .notListed: failure = RemoteState.notListed
            case .notDone(let why): failure = why
            }
        }
    }
}

/// Each state is one opening of one recording, so the object itself is what tells one from another: what a
/// screen that presents a state keys the presentation by.
extension TitleSheetState: Identifiable {}
