import RecBridgeModel
import RecorderKit
import SwiftUI

/// What to say when there is no recorder to talk to, in two situations that need different words: nothing has
/// been set up yet, or a recorder is set up and not answering — asleep, or the phone is away from home. Sending
/// someone to correct an address that is already right is worse than saying nothing, which is why looking for
/// the recorder again is offered below 再接続 and not instead of it.
struct NoRecorderView: View {
    let icon: String
    /// Whether the tutorial is up. It hangs on the screen around this view (`welcomesHere`), not on this view:
    /// choosing a recorder there connects, which turns this view to its busy state, and a television
    /// registered there can fill the reservations tab, which then shows its list in place of this view. A
    /// sheet hung on this view or on one of its states closed with it, in the middle of what the tutorial was
    /// doing.
    @Binding var welcoming: Bool
    /// Opens the sheet that reserves by time, from the guide's tab alone: under each case, where the guide has no
    /// programme to pick (`ReserveByTimeOffer`). The sheet hangs on the screen, as the tutorial does.
    var reserveByTime: (() -> Void)? = nil
    @Environment(AppModel.self) private var model

    var body: some View { states }

    /// The model's words for each case (`AppModel.says`), and its buttons with their words and holds
    /// (`AppModel.Offer`, `holds`).
    @ViewBuilder
    private var states: some View {
        let said = model.noRecorderSays
        let says = model.says(said)
        switch said {
        case .notAdded:
            ContentUnavailableView {
                Label(says.title, systemImage: icon)
            } description: {
                Text(says.detail ?? "")
            } actions: {
                VStack(spacing: 12) {
                    Button(AppModel.Offer.search.label) { welcoming = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.holds(.search))
                    ReserveByTimeOffer(open: reserveByTime)
                }
            }
        case .working:
            ContentUnavailableView {
                Label(says.title, systemImage: icon)
            } description: {
                Text(says.detail ?? "")
            } actions: {
                VStack(spacing: 12) {
                    ProgressView()
                    ReserveByTimeOffer(open: reserveByTime)
                }
            }
        case .blocked:
            ContentUnavailableView {
                Label(says.title, systemImage: "lock.shield")
            } description: {
                Text(LocalNetworkNotice.detail(scanning: false))
            } actions: {
                VStack(spacing: 12) {
                    OpenSettingsButton()
                        .buttonStyle(.borderedProminent)
                    ReserveByTimeOffer(open: reserveByTime)
                }
            }
        case .notReached(_, let phones):
            ContentUnavailableView {
                Label(says.title, systemImage: phones ? "exclamationmark.triangle" : icon)
            } description: {
                Text(says.detail ?? "")
            } actions: {
                VStack(spacing: 12) {
                    // Connecting sends a magic packet by itself when the recorder answered nothing at all, so
                    // there is nothing here about waking: trying again is the whole of it.
                    Button(AppModel.Offer.reconnect.label) { Task { await model.act(on: .reconnect) } }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.holds(.reconnect))
                    // The address itself may be what is wrong: typed with a digit out -- which is saved all
                    // the same, so the tutorial never comes back by itself -- or given to something else by
                    // the router, where the connect's own look round had no MAC to go by. Quieter than 再接続,
                    // which is still what usually works.
                    Button(AppModel.Offer.search.label) { welcoming = true }
                        .buttonStyle(.borderless)
                        .disabled(model.holds(.search))
                    ReserveByTimeOffer(open: reserveByTime)
                }
            }
        }
    }
}

extension View {
    /// The tutorial a screen's `NoRecorderView` opens, hung on the screen itself so that it stays up whatever
    /// that screen shows meanwhile.
    func welcomesHere(_ welcoming: Binding<Bool>, model: AppModel) -> some View {
        sheet(isPresented: welcoming) { WelcomeView(model: model) }
    }
}

/// What to say while local network privacy stands between the app and the recorder, or an address given for a
/// television. The app cannot tell the system's question still on screen from one answered no, so the words say
/// what is true of both -- access is not allowed, and the app carries on by itself once it is -- and point to the
/// switch for the case where the answer was no, since the question is never asked again.
struct LocalNetworkNotice: View {
    @Environment(AppModel.self) private var model
    /// Set where the notice stands for a connect whatever a search does meanwhile: the sheet that adds a
    /// television, over a search held up behind it. Elsewhere it is the search's while one is held up.
    var aboutAConnect = false

    static let title = LocalNetwork.accessNotAllowed

    static func detail(scanning: Bool) -> String {
        (scanning ? "許可されると、そのまま検索が始まります。" : "許可されると、そのまま接続します。")
            + "「許可しない」を選んだ場合は、設定アプリの「RecBridge」で「ローカルネットワーク」をオンにしてください。"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(Self.title, systemImage: "lock.shield")
                .font(.subheadline.weight(.semibold))
            Text(Self.detail(scanning: !aboutAConnect && model.scanBlocked))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

/// The app's own page in the Settings app, which is where the local network switch is.
struct OpenSettingsButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("設定を開く") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
    }
}
