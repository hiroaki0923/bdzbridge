import Foundation
import Observation
import RecorderKit

/// The recorder's part of the settings as the reader works it: its row on the settings screen, and on its own page its
/// address and its MAC as typed, what connecting offers, and how the link stands. The screen lays it out and hands this
/// what is typed and pressed, and tells it when it appears and when the model moves the address or the MAC by itself;
/// what the fields follow, what the buttons offer and what the row says are here, where a test can hold them.
@MainActor
@Observable
public final class RecorderSettingsState {
    @ObservationIgnored private let model: AppModel

    /// The address field, as typed.
    public var typedHost = ""

    /// The MAC field, as typed. Kept as the reader types rather than on the return key, because the next thing they do
    /// is tap the connect button, and a MAC that was only half committed cannot wake anything. Not when the field is
    /// following the model (`macMoved`).
    public var typedMac = "" {
        didSet { if typedMac != oldValue, !following { macTyped() } }
    }
    /// Set while the field is set to the model's MAC: the model's MAC is not the reader's typing, and handed back to
    /// the model as typed, none would forget every MAC kept, and another would be written down as the reader's.
    @ObservationIgnored private var following = false

    public init(model: AppModel) {
        self.model = model
    }

    // MARK: - what the screen tells it

    /// The screen has appeared: an empty address field starts at the saved address.
    public func appeared() {
        if typedHost.isEmpty { typedHost = model.host }
    }

    /// The app has moved the address by itself, finding the recorder somewhere else, and a field still showing the old
    /// one would offer このアドレスに接続 to take it back there.
    public func hostMoved() {
        typedHost = model.host
    }

    /// The MAC the field shows when the reader is not typing in it: the one they typed, kept, or else the wired one
    /// the recorder reported. A connect that reports the wired one again leaves one typed on screen, as it leaves
    /// it in the model.
    public var macShown: String? { model.session.typedMac ?? model.mac }

    /// The MAC the field shows has changed (`macShown`), and the field follows it: ending the demo can leave none. A
    /// half-typed MAC is left alone, since it is no MAC and so already agrees with none. Told as the screen first
    /// appears as well, which is how the field starts at the saved MAC. The field alone changes: what the model holds
    /// is not handed back to it as typed.
    public func macMoved() {
        guard WakeOnLan.normalise(typedMac) != macShown else { return }
        following = true
        typedMac = macShown ?? ""
        following = false
    }

    private func macTyped() {
        let typed = typedMac.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty { model.forgetMac() } else { model.remember(typedMac: typed) }
    }

    // MARK: - what the screen shows

    /// One line of what the recorder says of itself.
    public struct Fact: Equatable, Sendable {
        public var label: String
        public var value: String
    }

    /// What the recorder says of itself once connected, one line each, in the order the television's part gives
    /// its own: its model, its name, its firmware where it said, whether it gives a guide, and its free space.
    public var facts: [Fact] {
        guard let info = model.info else { return [] }
        var facts = [Fact(label: Self.productLabel, value: info.product),
                     Fact(label: Self.nameLabel, value: info.friendlyName)]
        // empty when the recorder would not say, which another model may not
        if !model.firmware.isEmpty { facts.append(Fact(label: Self.firmwareLabel, value: model.firmware)) }
        facts.append(Fact(label: Self.guideLabel, value: Self.guideShown(info.epgCapable)))
        facts += AppModel.storageRows(storage: model.storage, usb: model.usbDisk)
            .map { Fact(label: $0.label, value: $0.value) }
        return facts
    }

    /// 無線 MAC アドレス, under the MAC field: the wireless MAC kept, which a packet goes to beside the wired one and
    /// the one typed, or none once the recorder has answered with none; nothing before it has answered, when none
    /// would be a guess. A recorder on Wi-Fi that reports none wakes only at a MAC typed (a BDZ-EW520 did), and this
    /// is where its reader sees that it reported none. In the demo, the demo's recorder's, which has none: the real
    /// one's is not shown there.
    public var wirelessMacShown: String? {
        if let wireless = model.session.wirelessMac { return wireless }
        return model.info == nil ? nil : Self.noWirelessMac
    }

    /// 状態: how the link to the recorder stands, in the words the television's part uses for its own; once there
    /// is an address. A recorder that has not let this device in says that first, as a television to be registered
    /// does (`RecorderFacts.needsPairing`).
    public var standing: String? {
        model.host.isEmpty ? nil : model.session.standing(needsPairing: needsPairing)
    }

    private var needsPairing: Bool { model.recorderDriver?.facts.needsPairing == true }

    /// What went wrong with the recorder, as a body says it: in red under 状態, as what any device said is shown in the
    /// settings.
    public var problem: String? { model.problem(for: model.recorderSlot)?.asABody }

    /// What the recorder's row on the settings screen says: the model it said it is and how the link stands; how the
    /// link stands alone until it has said; 未設定 with no address. Drawn as a problem while there is one, whose
    /// sentence is on the recorder's page (`problem`).
    public var summary: DeviceSummary {
        guard let standing else { return DeviceSummary(standing: Self.notSetUp, troubled: problem != nil) }
        let product = model.info?.product ?? ""
        return DeviceSummary(product: product.isEmpty ? nil : product, standing: standing, troubled: problem != nil)
    }

    /// The address field, tidied: what connecting would use, and what is said under the field (`note`).
    public var tidied: RecorderAddress.Typed { RecorderAddress.tidy(typedHost) }

    /// このアドレスに接続. Connecting happens by itself at launch and after a scan, so a button is only for an address
    /// typed by hand, or for trying the saved one again after it failed. The field is compared both as typed and
    /// tidied, because the saved address can be untidy itself: an older version saved `192.168.1.10:64220` as typed,
    /// and 再接続 would only try that again.
    public var offersConnect: Bool { tidied.host != model.host || typedHost != model.host }

    /// このアドレスに接続 is held for an address no URL can be built on, and while the recorder in play may not be
    /// changed (`AppModel.canChangeRecorder`).
    public var holdsConnect: Bool { !RecorderAddress.isUsable(tidied.host) || !model.canChangeRecorder }

    /// 再接続, in the connect button's place, for the saved address while the app is not connected to it, or while the
    /// recorder has not let this device in: the reader registers it on the recorder, and the app asks again here.
    public var offersReconnect: Bool { !offersConnect && (!model.connected || needsPairing) && !model.host.isEmpty }

    /// 再接続 is held while the recorder works, and while a run is under way, when a connect is only owed until it
    /// ends, and dropped if it meets silence first (`DeviceLink.connect`); by nothing the television does.
    public var holdsReconnect: Bool { model.isBusy(for: model.recorderSlot) || model.jobRunning }

    // MARK: - the part's words

    /// What the part is called -- its row's label and its page's title, or its section's heading -- and what is said
    /// under the MAC, the labels of what the recorder says of itself and of how the link stands, the two fields with
    /// what each shows while empty, and the two buttons. The tutorial's address field shows the same while empty, and
    /// its button says このアドレスに接続 too.
    /// The television's part says 機種, IP アドレス, 状態 and 再接続 in the same words, and its sheet the address
    /// field's label (`TVSettingsState`, `TVRegisterState`).
    public static let heading = "レコーダー"
    public static let footer = "MAC アドレスは、スリープ中のレコーダーを起動するために使います。接続時に自動で記録されるので、通常は入力不要です。"
        + "入力した MAC アドレスは、接続しても置き換わらず、自動で記録したものと一緒に使います。"
    /// The headings of the page's sections: what the recorder says of itself, how it is reached, and the mode a new
    /// reservation starts at. The television's page heads its own first two with the same words.
    public static let factsHeading = "機器の情報"
    public static let linkHeading = "アドレス"
    public static let reservingHeading = "録画予約"
    /// What the row says with no address.
    public static let notSetUp = "未設定"
    public static let productLabel = "機種"
    /// The label of the recorder's free space, the one row it has when no USB disk is known (`AppModel.storageRows`).
    static let freeSpaceLabel = "残り容量"
    public static let nameLabel = "名前"
    static let firmwareLabel = "ファームウェア"
    public static let guideLabel = "番組表"
    public static let standingLabel = "状態"
    public static let hostLabel = "IP アドレス"
    public static let hostPlaceholder = "192.168.1.10"
    public static let macLabel = "MAC アドレス"
    public static let macPlaceholder = "接続時に自動で記録"
    /// The wireless MAC under the MAC field (`wirelessMacShown`), and what it shows when there is none.
    public static let wirelessMacLabel = "無線 MAC アドレス"
    public static let noWirelessMac = "なし"
    public static let connectLabel = "このアドレスに接続"
    public static let reconnectLabel = "再接続"

    /// 番組表 as a value: whether the recorder has a guide to give.
    public static func guideShown(_ epgCapable: Bool) -> String { epgCapable ? "あり" : "なし" }

    // MARK: - the reader's presses

    /// このアドレスに接続. The field shows what is saved, so that what was taken off can be seen to be gone.
    public func connect() async {
        let host = tidied.host
        typedHost = host
        await model.adopt(host: host)
    }

    /// 再接続.
    public func reconnect() async {
        await model.connect()
    }

    /// A recorder the search found, tapped: the field shows its address, and the app connects to it.
    public func choose(_ host: String) async {
        typedHost = host
        await model.adopt(host: host)
    }
}

public extension RecorderAddress.Typed {
    /// What the address field says back about what was typed, under the field in both the tutorial and the settings,
    /// `warning` for an address no URL can be built on. Tidying is done without a word, except for a port: somebody
    /// typed it on purpose, so it is said that it will not be used. Nothing is said while the field is empty or the
    /// address is fine.
    var note: (text: String, warning: Bool)? {
        if host.isEmpty { return nil }
        if !RecorderAddress.isUsable(host) {
            return ("アドレスの形式が正しくありません。192.168.1.10 のような IP アドレスを入力してください。", true)
        }
        if let port { return ("ポート番号は不要です。「:\(port)」は使わずに \(host) に接続します。", false) }
        return nil
    }
}
