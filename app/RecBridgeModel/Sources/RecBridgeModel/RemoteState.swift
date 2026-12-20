import Foundation
import Observation
import RecorderKit

/// A mark a button of the remote shows in place of its label, which the screens draw with images of their own.
public enum RemoteGlyph: String, Sendable {
    case power, up, down, left, right, previous, rewind, play, fastForward, next, replay, pause, stop, skip, mute
}

/// The colour of one of the four colour buttons.
public enum RemoteTint: String, Sendable {
    case blue, red, green, yellow
}

/// One button of the remote as a screen draws it.
public struct RemoteFace: Identifiable, Hashable, Sendable {
    /// The same for both devices where the button is the same -- `up`, `num1`, `power` -- so that a screen turned to
    /// the other device can keep such a button where it was.
    public let id: String
    /// The words on the button; drawn only where there is no glyph.
    public let label: String
    public let glyph: RemoteGlyph?
    public let tint: RemoteTint?
    /// What a screen reader says: the label, or the glyph's name in words.
    public let spoken: String

    init(_ id: String, _ label: String, glyph: RemoteGlyph? = nil, tint: RemoteTint? = nil, spoken: String? = nil) {
        self.id = id
        self.label = label
        self.glyph = glyph
        self.tint = tint
        self.spoken = spoken ?? label
    }
}

/// A group of the remote's buttons, as a screen lays them out.
public enum RemoteBlock: Hashable, Sendable {
    /// Buttons of equal width side by side.
    case row([RemoteFace])
    /// The arrows round the button that confirms.
    case pad(up: RemoteFace, left: RemoteFace, confirm: RemoteFace, right: RemoteFace, down: RemoteFace)
    /// The numbers, `columns` to a line.
    case grid(columns: Int, [RemoteFace])
}

/// The pages the remote's buttons are divided into, the power's button on none of them (`RemoteState.powerFace`).
public enum RemotePage: String, CaseIterable, Sendable {
    case basic, numbers, more

    public var label: String {
        switch self {
        case .basic: "基本"
        case .numbers: "数字と色"
        case .more: "そのほか"
        }
    }
}

/// One opening of the remote, as the reader works it: which device it is turned to, the page of buttons on screen,
/// the presses sent one at a time in the order they were pressed, the question before a recorder in standby is
/// switched on, and what the sheet says. The screen lays out what this offers and hands it the reader's presses;
/// what each press comes to and what is said of it are here, where a test can hold them. What a key does to a device
/// and what is sent for it are the drivers' (`AppModel.press`).
///
/// A button is drawn faint exactly when it cannot be pressed (`subdued`, `holdsKeys`), so that what the screen shows
/// is what a press does: a television known to be in standby has only its power's button, and a recorder in
/// standby keeps all of its own, a press of one asking to switch it on. What the screen shows of the power follows
/// the device: a television's is read again every few seconds while the remote is open and turned to it and the app
/// is in front (`opened`), so that one switched on or off with its own remote has its buttons back, or loses them,
/// within seconds. The recorder's is not: its buttons do not depend on it, and a recorder that has gone to sleep is
/// not to be asked over and over. Since what the screen shows can still be a moment old, the power's button means
/// what it shows -- switch on where it shows the device in standby, switch off where it shows it on -- and the
/// driver reads the power before it sends anything, and sends nothing to a device that is as wanted already.
///
/// The buttons are those Sony's own app offers for each device, a device's own only: the recorder has every key of
/// its table (`RecorderRemoteKey.all`), and a television the keys its list gave at its last attach
/// (`AppModel.tvRemoteKeys`). The recorder also has 録画リスト where the way to its recordings list through its home
/// screen fits it (`AppModel.remoteOpensTheRecordings`): no key of its opens the list, and the button is that way,
/// which holds the keys back for as long as it is out. The devices are named in the picker as the screens name them
/// elsewhere (`DeviceSlot.label`), and the question's キャンセル is `SheetWords.cancelLabel`.
@MainActor
@Observable
public final class RemoteState {
    @ObservationIgnored private let model: AppModel
    /// How long after the power key the power is read again: a device takes a moment to say it has changed.
    @ObservationIgnored private let settle: Duration
    /// How often a television's power is read again while the remote is open and turned to it.
    @ObservationIgnored private let poll: Duration
    /// The reads of a television's power every `poll`, from the opening until the remote closes (`follow`).
    @ObservationIgnored private var following: Task<Void, Never>?

    /// The page of buttons on screen.
    public var page = RemotePage.basic
    /// The device the reader chose, or the one saved as the remote opened while it was among those offered; nil to
    /// go with the first. What the remote is turned to is `device`.
    private var chosen: DeviceSlot?
    /// The power a device was last known to have, with the device: a read's answer, or what a press came to. Nil
    /// while it is not known. Of the chosen device alone, and so dropped as another is chosen.
    private var known: (device: DeviceSlot, power: DevicePower)?
    /// What the last press came to when it did not go: the device's sentence, the driver's, or the remote's own.
    public private(set) var failure: String?
    /// The recorder's button the question is up for: the recorder said it was in standby, and nothing was sent.
    private var askingFor: RemoteLayout.RecorderButton?
    /// Whether every button cannot be pressed, the power's among them, which the screens draw faint and hold back by
    /// this; a press meanwhile is dropped. From 電源を入れる under the question until the recorder's answer comes back,
    /// the key going once the recorder is on, a press meanwhile being for a recorder that is not on yet; and from a
    /// press of 録画リスト until the way it takes comes back, a key meanwhile landing on a screen the way is moving.
    public var holdsKeys: Bool { waitingForPower || takingTheWay }
    /// Set from 電源を入れる until the recorder's answer comes back: the sheet waits for the recorder to come on.
    private var waitingForPower = false
    /// Set from a press of 録画リスト taken until what the way came to is back, or until the press is dropped unsent.
    private var takingTheWay = false

    /// The presses waiting their turn behind the one being sent, in the order they were pressed.
    @ObservationIgnored private var waiting: [Press] = []
    /// The press being sent, nil while none is: the next press waits behind it. Watched, as what the sheet says
    /// while it waits goes by it (`progress`).
    private var beingSent: Press?
    /// Counts the choices of another device, so that what a press or a read of the device chosen before comes to is
    /// not said of the one chosen since.
    @ObservationIgnored private var turn = 0
    /// Counts what presses have said of the power, so that a read asked before one of them does not write over it.
    @ObservationIgnored private var powerSaid = 0

    /// How many presses may wait behind the one being sent: a press beyond them is dropped, so that a button held
    /// down, or pressed over and over against a device that does not answer, is not sent for long after.
    static let mostWaiting = 10

    /// How often a television's power is read again while a screen that holds its buttons by it is open: the remote
    /// turned to it, and a television's recording's sheet (`TitleSheetState.followThePower`).
    public static let powerReadEvery = Duration.seconds(5)

    /// `settle` and `poll` are short only in the tests, which have no seconds to wait.
    public init(model: AppModel, settle: Duration = .seconds(3), poll: Duration = RemoteState.powerReadEvery) {
        self.model = model
        self.settle = settle
        self.poll = poll
        let saved = model.lastRemoteDevice
        chosen = saved.flatMap { model.remoteDevices.contains($0) ? $0 : nil }
    }

    // MARK: - the device

    /// The devices the remote can be turned to, as the model has them now (`AppModel.remoteDevices`).
    public var devices: [DeviceSlot] { model.remoteDevices }

    /// The device the remote is turned to: the one chosen while it is still offered, otherwise the first. Nil with
    /// none, when nothing is offered.
    public var device: DeviceSlot? {
        let devices = devices
        return chosen.flatMap { devices.contains($0) ? $0 : nil } ?? devices.first
    }

    /// The remote turned to another device: the choice is kept for the next opening (`AppModel.lastRemoteDevice`),
    /// what waits is dropped -- it was pressed for the device before -- and so is what the sheet says, the question
    /// among it; and the device's power is read. Choosing the device it is turned to already keeps the choice and
    /// changes nothing else.
    public func choose(_ device: DeviceSlot) {
        guard devices.contains(device) else { return }
        model.lastRemoteDevice = device
        guard device != self.device else { return }
        chosen = device
        turn += 1
        dropWhatWaits()
        known = nil
        failure = nil
        askingFor = nil
        Task { await readThePower() }
    }

    /// The remote has opened: the power of the device it is turned to is read, quietly (`AppModel.power(of:)`), and
    /// from then on, until the remote closes, a television's every `poll` while it is turned to one and the app is
    /// in front (`follow`). The screen calls this in a task of the opening's, which it cancels as the remote goes:
    /// cancelled before the first read is back, the reads every `poll` do not begin.
    public func opened() async {
        await readThePower()
        guard !Task.isCancelled else { return }
        follow()
    }

    /// The remote has closed: the power is not read again until it opens again. Nothing else changes: a press
    /// already handed to it goes on. A screen that lets go of the state as the remote closes ends the reads by that
    /// as well, the reads holding the state no more than the screen does.
    public func closed() {
        following?.cancel()
        following = nil
    }

    // MARK: - the buttons

    /// The buttons of `page` for the device the remote is turned to: only those it has. The recorder has every one;
    /// a television, the ones whose key its list holds by one of the names the button goes by, tried in order. A row
    /// keeps the buttons it has, and is left out with none; so is the grid of numbers. The pad needs all five of its
    /// buttons, and offers the ones it has as a row otherwise. A television whose list is empty has none.
    public func blocks(on page: RemotePage) -> [RemoteBlock] {
        guard let device else { return [] }
        guard device == .tv else {
            return RemoteLayout.recorderPage(page, withTheRecordings: model.remoteOpensTheRecordings).map(\.all)
        }
        return RemoteLayout.offered(RemoteLayout.televisionPage(page), from: model.tvRemoteKeys)
    }

    /// The power's button, apart from the pages: the recorder's always, a television's while its list holds its
    /// power key.
    public var powerFace: RemoteFace? {
        guard let device else { return nil }
        return key(for: RemoteLayout.power, on: device) == nil ? nil : RemoteLayout.power
    }

    // MARK: - what the sheet says

    /// What is said of the device under its buttons: why a television has none, or that the device is in standby,
    /// each in its own words; nil otherwise. A television's list is empty as well while it has not been attached
    /// since the app started, so what went wrong with it is said where there is something (`AppModel.problem(for:)`):
    /// that its list could not be read would be the wrong thing to say of a television that has not been reached,
    /// and the sheet covers the strip that says so. Only with nothing gone wrong is it that it listed no keys.
    public var note: String? {
        guard let device else { return nil }
        if device == .tv, model.tvRemoteKeys.isEmpty { return model.problem(for: .tv) ?? Self.noKeys }
        guard power == .standby else { return nil }
        return device == .tv ? Self.televisionInStandby : Self.recorderInStandby
    }

    /// The recorder's line while the sheet waits on the recorder for what takes it seconds, as the screens that speak
    /// of the recorder while they wait read it (`AppModel.recorderBusy`): from 電源を入れる until the recorder has
    /// answered; while a press of the power's button is out to it, which switches a recorder in standby on, saying
    /// how long that has taken; and while a press is out to it with the recorder no longer connected -- the check
    /// before the press met silence -- the press waiting for the link to be made again, the recorder woken first
    /// where it has to be. A press made while the recorder is not connected is not sent, and comes back at once. A
    /// press out to a connected recorder says nothing while it is out, whatever else the app is doing with the
    /// recorder: that line is the app's other work, which the strip says and the sheet has none of. Only while the
    /// remote is turned to the recorder; nil otherwise, and nil for a television, which is never woken. And while
    /// 録画リスト is out, which takes seconds of keys and reads under the way's own line.
    public var progress: String? {
        guard device == .recorder else { return nil }
        let waitedOn = beingSent.map {
            $0.device == .recorder && ($0.isPower || $0.takesTheWay || !model.connected)
        } ?? false
        guard waitingForPower || waitedOn else { return nil }
        return model.recorderBusy
    }

    /// Whether the buttons other than the power's cannot be pressed, which the screens draw faint and hold back by
    /// this alone, so that a faint button is one that cannot be pressed and a button that can is never faint: while
    /// the remote is turned to a television known to be in standby, which is sent nothing but its power key, and
    /// while the keys are held after 電源を入れる or 録画リスト (`holdsKeys`, which holds the power's button too). Not
    /// for a recorder in standby, whose buttons ask to switch it on.
    public var subdued: Bool { holdsKeys || (device == .tv && power == .standby) }

    /// The power the device the remote is turned to is known to have, nil while it is not: what the screen shows of
    /// it, by the note and the buttons, and what the power's button means.
    var power: DevicePower? {
        guard let known, known.device == device else { return nil }
        return known.power
    }

    // MARK: - the question

    /// What the question before the recorder is switched on is for: the recorder's button that was pressed.
    public struct Ask: Equatable, Sendable {
        let button: RemoteLayout.RecorderButton
    }

    public var ask: Ask? { askingFor.map { Ask(button: $0) } }

    /// The question up, as the screens draw it: 電源を入れる, never held, and キャンセル. What tells it from the next
    /// is the button it is for: the key by the name the recorder is sent, or 録画リスト.
    public var asked: AppModel.Asked<Ask>? {
        ask.map { asked in
            let key = switch asked.button {
            case .key(let key): "key-\(key.name)"
            case .recordings: "recordings"
            }
            return AppModel.Asked(asked, key: key, title: Self.askTitle, message: Self.askMessage,
                                  action: (Self.confirmLabel, false), closing: SheetWords.cancelLabel)
        }
    }

    /// Whether the question before the recorder is switched on is up.
    var isAsking: Bool { askingFor != nil }

    /// 電源を入れる, under the question: the keys are held, and the recorder is switched on and then pressed the key
    /// the question was for (`AppModel.switchOnAndPress`), or taken the way of 録画リスト
    /// (`AppModel.switchOnAndOpenTheRecordingsOnTheRecorder`). Taken, the recorder is on; still in standby by the end
    /// of the wait, the sheet says it did not come on; anything else is said as the driver says it. The button is the
    /// one `asked` carries, since SwiftUI takes the alert down, and with it what the question was for, before it runs
    /// the button pressed.
    public func act(on asked: Ask) {
        askingFor = nil
        waitingForPower = true
        let turn = self.turn
        Task {
            let came: Pressed
            switch asked.button {
            case .key(let key): came = await model.switchOnAndPress(key)
            case .recordings: came = await model.switchOnAndOpenTheRecordingsOnTheRecorder()
            }
            waitingForPower = false
            guard turn == self.turn else { return }
            switch came {
            case .pressed, .switchedOn:
                failure = nil
                say(.on, of: .recorder)
            case .inStandby:
                failure = Self.didNotComeOn
            case .notListed:
                failure = Self.notListed
            case .notDone(let why):
                failure = why
            }
        }
    }

    /// The question has been closed, by キャンセル or otherwise: nothing is sent for it. 電源を入れる closed first is
    /// answered all the same (`act(on:)`).
    public func askClosed() {
        askingFor = nil
    }

    // MARK: - the presses

    /// A button pressed, for the device the remote is turned to now, which it goes to whatever is chosen after.
    /// Presses go one at a time, in the order pressed: up to `mostWaiting` wait behind the one being sent, and a
    /// press beyond them is dropped. So is a press while the keys are held or the question is up, one of a button the
    /// device does not have, and one of a button other than the power's while they are subdued (`subdued`): nothing
    /// is sent for it, and nothing said. So is a press of the power's button for a device a press of it is being
    /// sent to or waits for: on a recorder in standby the first switches it on and waits seconds for it, and a
    /// second, waiting behind it, would go out once the recorder is on and switch it off again.
    ///
    /// The power's button means what the screen shows as it is pressed: switch on where it shows the device in
    /// standby, switch off where it shows it on. That goes with the press to the driver (`AppModel.press`), which
    /// reads the power before it sends anything and sends nothing to a device that is as wanted already; where the
    /// screen shows no power, nothing is wanted, and the driver goes by what it reads.
    ///
    /// What a press comes to, said of the device only while it is still the one chosen:
    /// - pressed: what went wrong before goes. A key other than the power's says the device is on. After the power's
    ///   the power is not known, and is read once more `settle` later, unless a press has said it by then.
    /// - in standby: what waits is dropped, and the device is in standby. For a recorder's key other than the
    ///   power's, the question goes up for the key, which takes down what went wrong before; a television is in
    ///   standby, which the note says. For the power's button no question goes up: where it was pressed wanting the
    ///   device in standby, nothing more is said and what went wrong before goes; otherwise the recorder, switched
    ///   on, had not come on by the end of the wait, which is said.
    /// - switched on: the device is on.
    /// - not listed: the television has no such key, which is said; what waits goes on.
    /// - not done: what waits is dropped, and why is said.
    public func press(_ face: RemoteFace) {
        guard !holdsKeys, !isAsking, let device, let key = key(for: face, on: device) else { return }
        let isPower = face.id == RemoteLayout.power.id
        guard isPower || !subdued else { return }
        let wanting: DevicePower? = isPower ? power.map { $0 == .standby ? .on : .standby } : nil
        let press = Press(key: key, isPower: isPower, wanting: wanting, turn: turn)
        if press.isPower, ([beingSent].compactMap { $0 } + waiting).contains(where: {
            $0.isPower && $0.device == press.device
        }) { return }
        guard beingSent == nil else {
            guard waiting.count < Self.mostWaiting else { return }
            waiting.append(press)
            if press.takesTheWay { takingTheWay = true }
            return
        }
        beingSent = press
        if press.takesTheWay { takingTheWay = true }
        Task { await sendInTurn() }
    }

    /// One press, as it waits its turn: the key, for the device it was pressed for, what the power's button wanted
    /// of the power by what the screen showed as it was pressed, and the choice it was pressed under.
    private struct Press {
        let key: Key
        let isPower: Bool
        let wanting: DevicePower?
        let turn: Int

        var device: DeviceSlot {
            if case .television = key { return .tv }
            return .recorder
        }

        /// Whether it is 録画リスト, the way to the recorder's recordings list.
        var takesTheWay: Bool {
            if case .recordings = key { return true }
            return false
        }

        /// The recorder's button it is, for the question: nil for a television's.
        var recorderButton: RemoteLayout.RecorderButton? {
            switch key {
            case .recorder(let key): .key(key)
            case .recordings: .recordings
            case .television: nil
            }
        }
    }

    /// A key of one device or the other, or the way to the recorder's recordings list.
    private enum Key {
        case recorder(RecorderRemoteKey)
        case recordings
        case television(TVRemoteKey)
    }

    /// The key `face` presses on `device`: the recorder's of its table, or its way to the recordings list where that
    /// is offered; a television's by the first of the button's names its list holds. Nil for a button the device
    /// does not have.
    private func key(for face: RemoteFace, on device: DeviceSlot) -> Key? {
        guard device == .tv else {
            switch RemoteLayout.recorderButtons[face.id] {
            case .key(let key)?: return .recorder(key)
            case .recordings?: return model.remoteOpensTheRecordings ? .recordings : nil
            case nil: return nil
            }
        }
        let listed = model.tvRemoteKeys
        for name in RemoteLayout.televisionNames[face.id] ?? [] {
            if let key = listed.first(where: { $0.name == name }) { return .television(key) }
        }
        return nil
    }

    /// Sends the press being sent, and then whatever waits, one at a time, until nothing does.
    private func sendInTurn() async {
        while let press = beingSent {
            let came: Pressed
            switch press.key {
            case .recorder(let key): came = await model.press(key, wanting: press.wanting)
            case .recordings: came = await model.openTheRecordingsOnTheRecorder()
            case .television(let key): came = await model.press(key, wanting: press.wanting)
            }
            take(came, of: press)
            // Whatever device is chosen by now: the way is back, and the keys are free of it.
            if press.takesTheWay { takingTheWay = false }
            beingSent = waiting.isEmpty ? nil : waiting.removeFirst()
        }
    }

    /// Drops the presses waiting behind the one being sent, 録画リスト among them, whose hold on the keys goes with it
    /// unless it is the one being sent.
    private func dropWhatWaits() {
        waiting = []
        takingTheWay = beingSent?.takesTheWay == true
    }

    /// What a press came to, said of the device it went to while that is still the one chosen.
    private func take(_ came: Pressed, of press: Press) {
        guard press.turn == turn else { return }
        switch came {
        case .pressed:
            failure = nil
            if press.isPower {
                say(nil, of: press.device)
                readThePowerAgain()
            } else {
                say(.on, of: press.device)
            }
        case .inStandby:
            dropWhatWaits()
            say(.standby, of: press.device)
            if press.isPower {
                failure = press.device == .recorder && press.wanting != .standby ? Self.didNotComeOn : nil
            } else if let button = press.recorderButton {
                failure = nil
                askingFor = button
            }
        case .switchedOn:
            failure = nil
            say(.on, of: press.device)
        case .notListed:
            failure = Self.notListed
        case .notDone(let why):
            dropWhatWaits()
            failure = why
        }
    }

    // MARK: - the power

    /// What a press says of the power of the device it went to.
    private func say(_ power: DevicePower?, of device: DeviceSlot) {
        known = power.map { (device: device, power: $0) }
        powerSaid += 1
    }

    /// Reads the power of the device the remote is turned to, and keeps what it says, unless another device has been
    /// chosen or a press has said what the power is meanwhile. A read with no clear answer leaves what is known as it
    /// was, so that one answer lost does not take a television's buttons away, or give them back.
    private func readThePower() async {
        guard let device else { return }
        let turn = self.turn, said = powerSaid
        guard let read = await model.power(of: device),
              turn == self.turn, said == powerSaid, device == self.device else { return }
        known = (device: device, power: read)
    }

    /// Reads a television's power every `poll` from now until the remote closes or the state is let go of, while
    /// the remote is turned to a television, the app is in front, and nothing pressed is out to it or held, a press
    /// saying the power itself. A tick that finds the app away reads nothing, and the first one after it is back
    /// reads again. Each read goes as any other (`readThePower`). The loop holds the state only for the length of a
    /// read, so that a screen that lets go of the state ends it as well.
    private func follow() {
        guard following == nil else { return }
        let poll = self.poll
        following = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: poll)
                guard !Task.isCancelled, let remote = self else { return }
                guard remote.device == .tv, remote.beingSent == nil, !remote.holdsKeys,
                      !remote.model.inBackground else { continue }
                await remote.readThePower()
            }
        }
    }

    /// Reads the power once more, `settle` from now, if the same device is still chosen and no press has said what
    /// its power is by then: after the power key, which leaves it not known.
    private func readThePowerAgain() {
        let turn = self.turn, said = powerSaid
        Task {
            try? await Task.sleep(for: settle)
            guard turn == self.turn, said == powerSaid else { return }
            await readThePower()
        }
    }

    // MARK: - the remote's words

    /// The remote's title, which is also the label of the button that opens it.
    public static let title = "リモコン"

    /// What the note says of a device in standby: a television, which only its power key reaches there, and the
    /// recorder, which a key asks to switch on.
    public static let televisionInStandby = "テレビの電源が切れています。電源を入れると、ほかのボタンが使えます。"
    public static let recorderInStandby = "レコーダーの電源が切れています。ボタンを押すと、電源を入れるかを尋ねます。"

    /// The longer of the two notes of a device in standby: what a screen keeps room for beside the power's button,
    /// so that the keys stay where they are as a note comes and goes.
    public static let longestStandbyNote = televisionInStandby.count >= recorderInStandby.count
        ? televisionInStandby : recorderInStandby

    /// What the note says of a television that listed no keys at its last attach, which has no buttons.
    public static let noKeys = "このテレビからは、ボタンの一覧を読めませんでした。"

    /// The question before the recorder is switched on for a key, and its button that does it.
    static let askTitle = "レコーダーの電源を入れますか？"
    static let askMessage = "電源が入ってから、押したボタンを送ります。"
    static let confirmLabel = "電源を入れる"

    /// Said when the recorder had not said it was on by the end of the wait after 電源を入れる, or after the power's
    /// button that switched it on.
    public static let didNotComeOn = "レコーダーの電源が入りませんでした。"

    /// Said when the television's list holds no key of the button pressed, and nothing was sent (`Pressed.notListed`).
    public static let notListed = "このテレビには、そのボタンがありません。"
}

/// Each state is one opening of the remote, so the object itself is what tells one from another: what a screen that
/// presents a state keys the presentation by.
extension RemoteState: Identifiable {}

/// The remote's buttons, page by page for each device, each with what it presses: the recorder's names in the
/// order and the places of Sony's own app's buttons, and the television's by the names its list gives them. A button
/// that is the same on both devices is one face, with one id.
enum RemoteLayout {
    /// One button and what it presses: a key of the recorder's, or the names a television's list may give the key,
    /// tried in order.
    struct Button<Key> {
        let face: RemoteFace
        let key: Key
    }

    /// A block as laid out for one device. The pad's buttons are up, left, confirm, right and down, in that order.
    enum Laid<Key> {
        case row([Button<Key>])
        case pad([Button<Key>])
        case grid(columns: Int, [Button<Key>])

        /// Every button of it, as it is laid out.
        var all: RemoteBlock {
            switch self {
            case .row(let buttons): .row(buttons.map(\.face))
            case .pad(let buttons): RemoteLayout.pad(buttons.map(\.face))
            case .grid(let columns, let buttons): .grid(columns: columns, buttons.map(\.face))
            }
        }

        var buttons: [Button<Key>] {
            switch self {
            case .row(let buttons), .pad(let buttons), .grid(_, let buttons): buttons
            }
        }
    }

    /// The pad of five faces, in the order `Laid.pad` keeps them.
    private static func pad(_ faces: [RemoteFace]) -> RemoteBlock {
        .pad(up: faces[0], left: faces[1], confirm: faces[2], right: faces[3], down: faces[4])
    }

    /// The blocks of `laid` that a television whose list is `listed` has, as `RemoteState.blocks(on:)` says them.
    static func offered(_ laid: [Laid<[String]>], from listed: [TVRemoteKey]) -> [RemoteBlock] {
        let names = Set(listed.map(\.name))
        func has(_ button: Button<[String]>) -> Bool { button.key.contains(where: names.contains) }
        return laid.compactMap { block -> RemoteBlock? in
            let kept = block.buttons.filter(has).map(\.face)
            guard !kept.isEmpty else { return nil }
            switch block {
            case .row: return .row(kept)
            case .pad(let buttons): return kept.count == buttons.count ? pad(kept) : .row(kept)
            case .grid(let columns, _): return .grid(columns: columns, kept)
            }
        }
    }

    // MARK: - the faces

    static let power = RemoteFace("power", "電源", glyph: .power)
    static let guide = RemoteFace("guide", "番組表")
    static let home = RemoteFace("home", "ホーム")
    static let options = RemoteFace("options", "オプション")
    static let input = RemoteFace("input", "入力切換")
    static let up = RemoteFace("up", "上", glyph: .up)
    static let left = RemoteFace("left", "左", glyph: .left)
    static let confirm = RemoteFace("confirm", "決定")
    static let right = RemoteFace("right", "右", glyph: .right)
    static let down = RemoteFace("down", "下", glyph: .down)
    static let back = RemoteFace("back", "戻る")
    static let description = RemoteFace("description", "番組説明")
    static let actionMenu = RemoteFace("actionMenu", "視聴中メニュー")
    static let display = RemoteFace("display", "画面表示")
    static let previous = RemoteFace("previous", "前", glyph: .previous)
    static let rewind = RemoteFace("rewind", "早戻し", glyph: .rewind)
    static let play = RemoteFace("play", "再生", glyph: .play)
    static let fastForward = RemoteFace("fastForward", "早送り", glyph: .fastForward)
    static let next = RemoteFace("next", "次", glyph: .next)
    static let replay = RemoteFace("replay", "少し戻る", glyph: .replay)
    static let pause = RemoteFace("pause", "一時停止", glyph: .pause)
    static let stop = RemoteFace("stop", "停止", glyph: .stop)
    static let skip = RemoteFace("skip", "少し送る", glyph: .skip)
    static let terrestrial = RemoteFace("terrestrial", "地デジ")
    static let bs = RemoteFace("bs", "BS")
    static let cs = RemoteFace("cs", "CS")
    static let fourK = RemoteFace("fourK", "4K")
    static let television = RemoteFace("tv", "テレビ")
    static let bscs = RemoteFace("bscs", "BS/CS")
    static let recordings = RemoteFace("recordings", "録画リスト")
    static let hdmi = (1...4).map { RemoteFace("hdmi\($0)", "HDMI \($0)") }
    /// The number buttons, 1 to 12.
    static let numbers = (1...12).map { RemoteFace("num\($0)", "\($0)") }
    static let tenKey = RemoteFace("tenKey", "10キー")
    static let channelDown = RemoteFace("channelDown", "チャンネル −", spoken: "チャンネルを戻す")
    static let channelUp = RemoteFace("channelUp", "チャンネル ＋", spoken: "チャンネルを進める")
    static let blue = RemoteFace("blue", "青", tint: .blue)
    static let red = RemoteFace("red", "赤", tint: .red)
    static let green = RemoteFace("green", "緑", tint: .green)
    static let yellow = RemoteFace("yellow", "黄", tint: .yellow)
    static let data = RemoteFace("data", "d データ")
    static let audio = RemoteFace("audio", "音声切換")
    static let subtitles = RemoteFace("subtitles", "字幕")
    static let record = RemoteFace("record", "録画")
    static let chapter = RemoteFace("chapter", "チャプター書込み")
    static let delete = RemoteFace("delete", "削除")
    static let popUpMenu = RemoteFace("popUpMenu", "ポップアップ/メニュー")
    static let tray = RemoteFace("tray", "トレイ開閉")
    static let volumeDown = RemoteFace("volumeDown", "音量 −", spoken: "音量を下げる")
    static let mute = RemoteFace("mute", "消音", glyph: .mute)
    static let volumeUp = RemoteFace("volumeUp", "音量 ＋", spoken: "音量を上げる")
    static let satellite = RemoteFace("satellite", "スカパー！\nプレミアム", spoken: "スカパー！プレミアム")
    static let link = RemoteFace("link", "ブラビアリンク")
    static let help = RemoteFace("help", "ヘルプ")

    /// How many numbers the grid has to a line.
    private static let columns = 3

    // MARK: - the recorder's

    /// What one of the recorder's buttons presses: a key of its remote, or the way to its recordings list through its
    /// home screen, which is keys and reads of the driver's (`RecorderDriver.openTheRecordings`).
    enum RecorderButton: Hashable {
        case key(RecorderRemoteKey)
        case recordings
    }

    private typealias R = Button<RecorderButton>

    /// The recorder's buttons on `page`; 録画リスト, the way to its recordings list, last on the basic page, after 4K,
    /// `withTheRecordings` alone.
    static func recorderPage(_ page: RemotePage, withTheRecordings: Bool = true) -> [Laid<RecorderButton>] {
        switch page {
        case .basic:
            [.row([R(face: guide, key: .guide), R(face: home, key: .home), R(face: options, key: .options)]),
             .pad([R(face: up, key: .up), R(face: left, key: .left), R(face: confirm, key: .confirm),
                   R(face: right, key: .right), R(face: down, key: .down)]),
             .row([R(face: back, key: .back), R(face: description, key: .programmeDescription)]),
             .row([R(face: previous, key: .previous), R(face: rewind, key: .rewind), R(face: play, key: .play),
                   R(face: fastForward, key: .fastForward), R(face: next, key: .next)]),
             .row([R(face: replay, key: .replay), R(face: pause, key: .pause), R(face: stop, key: .stop),
                   R(face: skip, key: .skip)]),
             .row([R(face: terrestrial, key: .terrestrial), R(face: bs, key: .bs), R(face: cs, key: .cs),
                   R(face: fourK, key: .fourK)] + (withTheRecordings ? [R(face: recordings, key: .recordings)] : []))]
        case .numbers:
            [.grid(columns: columns, zip(numbers, RecorderRemoteKey.numbers).map { R(face: $0, key: $1) }),
             .row([R(face: tenKey, key: .threeDigitChannel)]),
             .row([R(face: channelDown, key: .channelDown), R(face: channelUp, key: .channelUp)]),
             .row([R(face: blue, key: .blue), R(face: red, key: .red), R(face: green, key: .green),
                   R(face: yellow, key: .yellow)]),
             .row([R(face: data, key: .data)])]
        case .more:
            [.row([R(face: display, key: .display), R(face: audio, key: .audio), R(face: subtitles, key: .subtitles)]),
             .row([R(face: record, key: .record), R(face: chapter, key: .markChapter), R(face: delete, key: .delete)]),
             .row([R(face: popUpMenu, key: .popUpMenu), R(face: tray, key: .tray), R(face: input, key: .input)])]
        }
    }

    /// What each of the recorder's buttons presses, by the button's id: every page's, and the power's.
    static let recorderButtons: [String: RecorderButton] = {
        let buttons = RemotePage.allCases.flatMap { recorderPage($0).flatMap(\.buttons) }
        return Dictionary(([R(face: power, key: .power)] + buttons).map { ($0.face.id, $0.key) },
                          uniquingKeysWith: { first, _ in first })
    }()

    /// The recorder's key for each button that presses one, by the button's id.
    static let recorderKeys: [String: RecorderRemoteKey] = recorderButtons.compactMapValues {
        switch $0 {
        case .key(let key): key
        case .recordings: nil
        }
    }

    // MARK: - the television's

    private typealias T = Button<[String]>

    /// A television's button that goes by one name.
    private static func named(_ face: RemoteFace, _ name: String) -> T { T(face: face, key: [name]) }

    /// A television's buttons on `page`, each with the names its list may give the key, tried in order.
    static func televisionPage(_ page: RemotePage) -> [Laid<[String]>] {
        switch page {
        case .basic:
            [.row([named(guide, "EPG"), named(home, "Home"), named(input, "TvInput")]),
             .pad([named(up, "Up"), named(left, "Left"), named(confirm, "Confirm"), named(right, "Right"),
                   named(down, "Down")]),
             .row([named(back, "Return"), named(actionMenu, "ActionMenu"), named(display, "Display")]),
             .row([named(volumeDown, "VolumeDown"), named(mute, "Mute"), named(volumeUp, "VolumeUp")]),
             .row([named(channelDown, "ChannelDown"), named(channelUp, "ChannelUp")]),
             .row([named(television, "Tv"), named(terrestrial, "Digital"), named(bscs, "BSCS"),
                   named(fourK, "AdvancedBSCS"), named(recordings, "OneTouchView")])]
        case .numbers:
            [.grid(columns: columns, (1...9).map { named(numbers[$0 - 1], "Num\($0)") }
                + [named(numbers[9], "Num0"), named(numbers[10], "Num11"),
                   T(face: numbers[11], key: ["Num12", "Enter"])]),
             .row([named(tenKey, "TenKey")]),
             .row([named(blue, "Blue"), named(red, "Red"), named(green, "Green"), named(yellow, "Yellow")]),
             .row([named(data, "Ddata")])]
        case .more:
            [.row([named(previous, "Prev"), named(rewind, "Rewind"), named(play, "Play"),
                   named(fastForward, "Forward"), named(next, "Next")]),
             .row([named(pause, "Pause"), named(stop, "Stop"), named(record, "Rec")]),
             .row([named(audio, "MediaAudioTrack"), named(subtitles, "SubTitle")]),
             .row([named(satellite, "TvSatellite"), named(link, "SyncMenu"), named(help, "Help")]),
             .row((1...4).map { named(hdmi[$0 - 1], "Hdmi\($0)") })]
        }
    }

    /// The names a television's list may give each button's key, by the button's id: every page's, and the power's.
    static let televisionNames: [String: [String]] = {
        let buttons = RemotePage.allCases.flatMap { televisionPage($0).flatMap(\.buttons) }
        return Dictionary(([named(power, TVDriver.powerKey)] + buttons).map { ($0.face.id, $0.key) },
                          uniquingKeysWith: { first, _ in first })
    }()
}

extension RemoteLayout.Button where Key == RemoteLayout.RecorderButton {
    /// A recorder's button that presses one key.
    init(face: RemoteFace, key: RecorderRemoteKey) {
        self.init(face: face, key: .key(key))
    }
}
