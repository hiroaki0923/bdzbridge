import Foundation
import Observation
import RecBridgeModel
import RecorderKit

// The television's screens, as the iOS app has them: the sheet that adds a television or registers with it again, the
// helper's sheet, the television's part of the settings -- its row on the settings screen and its page --, and the
// televisions a search found. What each offers, holds back and says is the model's (`TVRegisterState`,
// `HelperRegisterState`, `TVSettingsState`, and `SettingsWords` for the televisions found). The words that never
// change are handed over once, at the model's start (`TelevisionWordsText`); each window hands over what it reads, and
// the words that go with what it holds.

/// The television's words that never change, as the model words them -- its part of the settings (`TVSettingsState`),
/// its two sheets (`TVRegisterState`, `HelperRegisterState`) and the page that says what it speaks
/// (`TVCapabilitiesWords`) -- for Kotlin to keep from the model's start, so that a sheet has them from its first frame.
/// What depends on what the model holds -- the facts, the sheet's title and button, what the question says and the
/// footers -- comes with the read of its screen.
public struct TelevisionWordsText: Sendable {
    /// The part of the settings: what it is called -- its row's label and its page's title --, the label of how its
    /// link stands, the headings of what it says of itself and of how it is reached, 対応状況を調べる, 登録する,
    /// 再接続, the helper's heading with the labels of its rows and its two buttons, テレビを外す with its question
    /// and the question's two buttons, and the way to add one with none. The address's label is the sheet's field's
    /// (`hostLabel`), the same word.
    public var heading: String
    public var standingLabel: String
    public var factsHeading: String
    public var linkHeading: String
    public var capabilitiesLabel: String
    public var registerLabel: String
    public var reconnectLabel: String
    public var helperLabel: String
    public var helperRegistrationLabel: String
    public var helperVersionLabel: String
    public var forgetHelperLabel: String
    public var registerHelperLabel: String
    public var removeLabel: String
    public var removalQuestion: String
    public var confirmRemovingLabel: String
    public var cancelRemovingLabel: String
    public var addLabel: String
    /// The sheet that adds a television: the address field's label, which labels the address on the television's page
    /// as well, what the field shows while empty, what is said under it, and what the PIN field shows while empty.
    public var hostLabel: String
    public var hostPlaceholder: String
    public var hostNote: String
    public var pinPlaceholder: String
    /// The helper's sheet: its title, what the code field shows while empty, the two sentences under it, the link
    /// with where it goes, and the button.
    public var helperSheetTitle: String
    public var codePlaceholder: String
    public var codeNote: String
    public var instructionsNote: String
    public var instructionsLink: String
    public var instructionsURL: String
    public var helperPressLabel: String
    /// The page that says what the television speaks: its title, its button, what is said under it, and the button
    /// that copies what it said.
    public var capabilitiesTitle: String
    public var capabilitiesCheckLabel: String
    public var capabilitiesFooter: String
    public var capabilitiesCopyLabel: String

    static let all = TelevisionWordsText(
        heading: TVSettingsState.heading, standingLabel: TVSettingsState.standingLabel,
        factsHeading: TVSettingsState.factsHeading, linkHeading: TVSettingsState.linkHeading,
        capabilitiesLabel: TVSettingsState.capabilitiesLabel,
        registerLabel: TVSettingsState.registerLabel, reconnectLabel: TVSettingsState.reconnectLabel,
        helperLabel: TVSettingsState.helperLabel, helperRegistrationLabel: TVSettingsState.helperRegistrationLabel,
        helperVersionLabel: TVSettingsState.helperVersionLabel,
        forgetHelperLabel: TVSettingsState.forgetHelperLabel,
        registerHelperLabel: TVSettingsState.registerHelperLabel, removeLabel: TVSettingsState.removeLabel,
        removalQuestion: TVSettingsState.removalQuestion,
        confirmRemovingLabel: TVSettingsState.confirmRemovingLabel, cancelRemovingLabel: SheetWords.cancelLabel,
        addLabel: TVSettingsState.addLabel, hostLabel: TVRegisterState.hostLabel,
        hostPlaceholder: TVRegisterState.hostPlaceholder, hostNote: TVRegisterState.hostNote,
        pinPlaceholder: TVRegisterState.pinPlaceholder, helperSheetTitle: HelperRegisterState.sheetTitle,
        codePlaceholder: HelperRegisterState.codePlaceholder, codeNote: HelperRegisterState.codeNote,
        instructionsNote: HelperRegisterState.instructionsNote, instructionsLink: HelperRegisterState.instructionsLink,
        instructionsURL: HelperRegisterState.instructionsURL, helperPressLabel: HelperRegisterState.pressLabel,
        capabilitiesTitle: TVCapabilitiesWords.title, capabilitiesCheckLabel: TVCapabilitiesWords.checkLabel,
        capabilitiesFooter: TVCapabilitiesWords.footer, capabilitiesCopyLabel: TVCapabilitiesWords.copyLabel)
}

/// The sheet that adds a television, or registers with it again (`TVRegisterSheet` on iOS).
public struct TVRegisterScreen: Sendable {
    /// テレビを追加, or テレビを登録 for a registration again.
    public var title: String
    /// The address field as the state has it, which the screen's field starts at: the state never sets it itself.
    public var typedHost: String
    /// Whether the address field is held: once the PIN is asked for, and while a step is under way.
    public var addressHeld: Bool
    /// Whether the PIN is asked for, the field as the model has it, and how many times the model has set it itself
    /// -- emptied it, a PIN turned down -- for the screen to take the model's when the count moves.
    public var askingForPIN: Bool
    public var pin: String
    public var pinSet: Int64
    public var pinNote: String
    /// What keeps the app off the local network at the address, said in place of a wait; or what the last step said.
    public var turnedAway: String
    public var message: String
    /// テレビに接続 or 登録する, whether it is held, and whether a step is shown under way.
    public var pressLabel: String
    public var pressHeld: Bool
    public var working: Bool
    /// Registered: the sheet closes.
    public var done: Bool
}

/// A field of a sheet's state as typed on Android, beside the state, for one the state may set itself while the reader
/// types: how many times it has. The state's value is looked at as each keystroke comes and as the screen is made, and
/// one that is not what was last typed is the state's own: counted then, in the turn it is seen, so that a keystroke
/// typed over the value before it is dropped, as the screen drops it for the state's when the count moves. The
/// settings count their fields around the calls that set them (`Typing`); the PIN is emptied inside the state's own
/// step, which no call of the window's wraps, so it is counted as it is seen.
@MainActor
final class SetByTheState {
    private var last: String
    private(set) var count: Int64 = 0

    init(_ value: String) {
        last = value
    }

    /// The state's value now.
    func look(at value: String) {
        if value != last {
            last = value
            count += 1
        }
    }

    /// Whether a keystroke typed over the count `seen` is to be taken: once taken, it is what was last typed.
    func takes(_ typed: String, seen: Int64, now value: String) -> Bool {
        look(at: value)
        guard seen == count else { return false }
        last = typed
        return true
    }
}

public final class TVRegisterWindow: Sendable {
    let register: TVRegisterState
    private let pin: SetByTheState
    private let shown: Watched<TVRegisterScreen>
    private let follows = Follows()

    @MainActor
    init(_ register: TVRegisterState) {
        self.register = register
        let pin = SetByTheState(register.pin)
        self.pin = pin
        shown = Watched { TVRegisterWindow.screen(register, pin) }
    }

    public func read() async -> TVRegisterScreen { await shown.read() }
    public func observe(_ listener: some ScreenListener) { follows.add(shown.watch(listener)) }

    /// The sheet is up: opened for a television a search found, it goes on to it, once.
    public func appeared() async {
        await MainActor.run { register.appeared() }
    }

    /// What the reader typed into the address field, while it is not held. The state never sets it itself.
    public func typeHost(_ text: String) async {
        await MainActor.run { if !register.holdsTheAddress { register.typedHost = text } }
    }

    /// What the reader typed into the PIN field, over the count `seen` (`TVRegisterScreen.pinSet`).
    public func typePIN(_ text: String, seen: Int64) async {
        await MainActor.run { if pin.takes(text, seen: seen, now: register.pin) { register.pin = text } }
    }

    /// テレビに接続, or 登録する: nothing while it is held, as the iOS button is drawn disabled.
    public func press() async {
        await MainActor.run { if !register.holdsThePress { register.press() } }
    }

    /// The sheet has gone: its step ends, and what the window follows for it.
    public func closed() async {
        await MainActor.run { register.closed() }
        follows.end()
    }

    @MainActor
    private static func screen(_ register: TVRegisterState, _ pin: SetByTheState) -> TVRegisterScreen {
        pin.look(at: register.pin)
        return TVRegisterScreen(
            title: register.title,
            typedHost: register.typedHost, addressHeld: register.holdsTheAddress, askingForPIN: register.askingForPIN,
            pin: register.pin, pinSet: pin.count, pinNote: register.pinNote,
            // Android's way to the permission comes with the permission itself.
            turnedAway: register.turnedAway ? LocalNetwork.accessNotAllowed : "",
            message: register.message?.asABody ?? "", pressLabel: register.pressLabel,
            pressHeld: register.holdsThePress, working: register.showsWorking, done: register.done)
    }
}

/// The sheet that registers with the helper on the television (`HelperRegisterSheet` on iOS).
public struct HelperRegisterScreen: Sendable {
    /// Whether 登録する is held, whether the registration is out, what went wrong with it, and whether it is done.
    public var pressHeld: Bool
    public var working: Bool
    public var message: String
    public var done: Bool
}

public final class HelperRegisterWindow: Sendable {
    let helper: HelperRegisterState
    private let shown: Watched<HelperRegisterScreen>
    private let follows = Follows()

    @MainActor
    init(_ helper: HelperRegisterState) {
        self.helper = helper
        shown = Watched {
            HelperRegisterScreen(pressHeld: helper.holdsThePress, working: helper.working,
                                 message: helper.message?.asABody ?? "", done: helper.done)
        }
    }

    public func read() async -> HelperRegisterScreen { await shown.read() }
    public func observe(_ listener: some ScreenListener) { follows.add(shown.watch(listener)) }

    /// What the reader typed. The state never sets it itself.
    public func typeCode(_ text: String) async {
        await MainActor.run { helper.code = text }
    }

    /// 登録する: nothing while it is held.
    public func press() async {
        await MainActor.run { if !helper.holdsThePress { helper.press() } }
    }

    public func closed() async {
        follows.end()
    }
}

/// The television's part of the settings: its row on the settings screen, and its page (`TVSettingsScreen` on iOS),
/// with one added how its link stands and what brings it back, what it says of itself, its address, the helper, and
/// テレビを外す with its question; with none, the way to add one. The labels and buttons that never change are the
/// model's start's (`TelevisionWordsText`); this holds what depends on what the model holds.
public struct TelevisionPart: Sendable {
    /// What the television's row on the screen says (`TVSettingsState.summary`).
    public var summary: Summary
    public var added: Bool
    /// 状態, with one added.
    public var standing: String
    /// 機種 and the USB disk, as far as the television has said them, under 機器の情報.
    public var facts: [Fact]
    /// Its address, under アドレス; empty with none added.
    public var host: String
    /// Whether 登録する is offered, or 再接続 in its place, and whether that is held.
    public var offersRegistering: Bool
    public var offersReconnect: Bool
    public var reconnectHeld: Bool
    /// The helper's registration, where there is a helper to register with: its value, and whether the app holds one,
    /// which decides whether the button that forgets it or the one that registers is shown.
    public var offersTheHelper: Bool
    public var helperShown: String
    public var helperRegistered: Bool
    /// The helper's version (`TVSettingsState.helperVersion`); empty with no registration held, and until the helper
    /// has said it.
    public var helperVersion: String
    /// Whether テレビを外す is held, whether its question is up, and what the question says under its title.
    public var removeHeld: Bool
    public var asksToRemove: Bool
    public var removalMessage: String
    /// Why 外す left the television in place, and what went wrong with it, in red under 状態 and what brings it back.
    public var footer: String
    /// With none added, what is said under the way to add one, in the demo or out of it.
    public var noTelevisionFooter: String
}

extension TelevisionPart {
    @MainActor init(_ model: AppModel, _ television: TVSettingsState) {
        self.init(summary: Summary(television.summary), added: model.tv != nil, standing: television.standing ?? "",
                  facts: television.facts.map { Fact(label: $0.label, value: $0.value) }, host: model.tv?.host ?? "",
                  offersRegistering: television.offersRegistering,
                  offersReconnect: television.offersReconnect, reconnectHeld: television.holdsReconnect,
                  offersTheHelper: television.offersTheHelper, helperShown: television.helperShown,
                  helperRegistered: television.helperRegistered, helperVersion: television.helperVersion ?? "",
                  removeHeld: television.holdsRemoving,
                  asksToRemove: television.asksToRemove, removalMessage: television.removalMessage,
                  footer: television.footer ?? "",
                  noTelevisionFooter: TVSettingsState.noTelevisionFooter(inDemo: model.demo))
    }
}

/// One television a search found (`FoundTelevisionRow` on iOS): its name (`SettingsWords.foundTelevisionName`), its
/// address, whether it is the one added, and whether a tap registers it -- while no television is added. The card's
/// heading and what a row says at its end are kept from the model's start (`SettingsWordsText`); what is said under
/// the card comes with the read of the screen it is on (`televisionsFooter`).
public struct FoundTelevision: Sendable {
    public var host: String
    public var name: String
    public var inUse: Bool
    public var registers: Bool
}

extension FoundTelevision {
    @MainActor static func all(_ model: AppModel) -> [FoundTelevision] {
        model.foundTelevisions.map {
            FoundTelevision(host: $0.host, name: SettingsWords.foundTelevisionName($0.model), inUse: model.inUse($0),
                            registers: model.canAddAFoundTelevision)
        }
    }

    /// What is said under the televisions found, in the tutorial and the settings alike.
    @MainActor static func footer(_ model: AppModel) -> String {
        SettingsWords.foundTelevisionsFooter(registers: model.canAddAFoundTelevision)
    }
}
