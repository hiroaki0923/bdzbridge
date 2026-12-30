import RecBridgeModel
import RecorderKit
import SwiftUI

/// What the app is doing with the recorder, on whatever screen the reader is looking at. Waking takes the
/// better part of ten seconds and the screens otherwise sit there looking broken, so it says so; it appears
/// only while something is under way and slides out when it is done. Which line it shows is the model's to
/// choose (`AppModel.strip`); this draws the one chosen.
struct RecorderActivityBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Set for the strip at the top of a sheet. The demo's strip is left to the screen underneath: its 終了
    /// would end the demo under a sheet still showing one of the demo's recordings, whose buttons would then
    /// go to whichever recorder came after it.
    var inSheet = false
    @State private var registeringTV = false

    /// Whether any strip is up: what the animation follows. Not which strip it is, nor what it says: one strip
    /// taking over from another -- レコーダーを起動しています giving way to レコーダーの応答がありません -- is
    /// swapped in place, where two sliding past each other would show both for a moment.
    private var showing: Bool { model.strip(inSheet: inSheet) != nil }

    var body: some View {
        // A container that stays when the strip goes, so that the strip's own transition has somewhere to run.
        VStack(spacing: 0) { content }
            .animation(.default, value: showing)
            .sheet(isPresented: $registeringTV) { TVRegisterSheet(model: model, host: model.tv?.host ?? "", again: true) }
    }

    /// The line the model chose, in its words and with its button (`AppModel.Strip.says`, `offer`).
    @ViewBuilder
    private var content: some View {
        if let chosen = model.strip(inSheet: inSheet) {
            switch chosen {
            case .busy:
                strip {
                    ProgressView().controlSize(.small)
                    Text(chosen.says).font(.footnote)
                    Spacer()
                }
            case .anotherTookOver:
                report(chosen, icon: "arrow.left.arrow.right")
            case .report(_, let inFull):
                // For the recorder and then for the television, whichever screen the app came back to.
                report(chosen, icon: "clock.arrow.trianglehead.counterclockwise.rotate.90", inFull: inFull)
            case .demo:
                // Said on every screen, because everything on them is invented and a reader who forgets
                // that would take the free space, the recordings and the reservations for their own.
                line(chosen, icon: "theatermasks")
            case .blocked:
                // Not given up: the app connects the moment the permission comes. Beside it, the way to the
                // switch, which is the system's (`AppModel.Strip.offer`).
                strip {
                    Image(systemName: "lock.shield").font(.footnote)
                    Text(chosen.says).font(.footnote)
                    Spacer()
                    OpenSettingsButton()
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                }
            case .recorderGaveUp:
                // The app has stopped trying, and says so rather than leave it to be guessed from lists
                // that never fill. Trying again is the reader's to ask for: on this network the answer
                // will be the same, at the cost of half a minute of waking. It asks by itself only when
                // the network changes.
                line(chosen, icon: "wifi.exclamationmark")
            case .tvNeedsPairing:
                // It answers, so it is there; nothing can be asked of it until the app is registered with
                // it again.
                line(chosen, icon: "tv")
            case .tvGaveUp:
                line(chosen, icon: "tv")
            case .tvDiskAway:
                strip {
                    Image(systemName: "externaldrive.badge.xmark").font(.footnote)
                    Text(chosen.says).font(.footnote)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// The strip's padding above and below what it says, and so as far as a button's tap area may reach up and
    /// down. Any further and the area hangs over the list's first row, where a tap meant for the row would end
    /// the demo without a question, or wake a recorder the app had given up on.
    private static let rim: CGFloat = 8

    /// A line with a button beside it.
    private func line(_ chosen: AppModel.Strip, icon: String) -> some View {
        strip {
            Image(systemName: icon).font(.footnote)
            Text(chosen.says).font(.footnote)
            Spacer()
            button(of: chosen)
        }
    }

    /// A line that stays until the reader closes it: cut at three lines, unless it is to be read `inFull`.
    private func report(_ chosen: AppModel.Strip, icon: String, inFull: Bool = false) -> some View {
        strip {
            Image(systemName: icon).font(.footnote)
            Text(chosen.says).font(.footnote).lineLimit(inFull ? nil : 3)
            Spacer(minLength: 0)
            button(of: chosen)
        }
    }

    /// The line's button, held and pressed as the model says (`AppModel.holds`, `act(on:)`, `close(_:)`): 閉じる
    /// as a mark, the others in words. 登録 opens the sheet that registers with the television again.
    @ViewBuilder
    private func button(of chosen: AppModel.Strip) -> some View {
        switch chosen.offer {
        case .close?:
            Button { model.close(chosen) } label: {
                Image(systemName: "xmark").font(.caption.weight(.semibold))
                    .hitArea(horizontal: 16, vertical: Self.rim)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(AppModel.Offer.close.label)
        case let offer?:
            Button {
                if offer == .registerTV { registeringTV = true } else { Task { await model.act(on: offer) } }
            } label: {
                Text(offer.label).hitArea(horizontal: 13, vertical: Self.rim)
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .disabled(model.holds(offer))
        case nil:
            EmptyView()
        }
    }

    private func strip(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 8) { content() }
            .padding(.horizontal, 14)
            .padding(.vertical, Self.rim)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
            // Faded rather than slid for a reader who has asked for less motion.
            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
    }
}

/// The strip above a screen's content (`recorderActivity(inSheet:)`). The screen's own says how tall it is to the
/// content it is put above, the column beside a list among it (`ScreenStripHeight`); a sheet's own leaves that as
/// it was given.
private struct RecorderActivity: ViewModifier {
    let inSheet: Bool
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        if inSheet {
            content.safeAreaInset(edge: .top, spacing: 0) { RecorderActivityBar(inSheet: true) }
        } else {
            content
                .environment(\.screenStripHeight, height)
                .safeAreaInset(edge: .top, spacing: 0) {
                    RecorderActivityBar()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                }
        }
    }
}

/// Where the strip is put on a screen whose list has a column (`inspectorColumn`). Such a screen names both places
/// for it, one on either side of the column's attaching, and the strip is in the one the width calls for
/// (`recorderActivity(_:inColumn:)`).
///
/// On a regular width, where the column stands beside the list, that is outside the column, so that the strip runs
/// across the two and its button is clear of the column. On a compact width, where a row opens as a sheet and the
/// column never shows, it is on the list's side: there the list takes no inset from a strip outside the column, and
/// the strip covered the top of the list (seen under iOS 26.5 and 27.2, not under 18.6).
enum StripPlace {
    /// On the list's side of the column, before the column is attached.
    case onTheListsSide
    /// Outside the column, after it is attached.
    case outsideTheColumn

    /// Whether the width has the strip in this place.
    func holds(inColumn: Bool) -> Bool { (self == .outsideTheColumn) == inColumn }
}

/// One of the two places of the strip of a screen with a column (`recorderActivity(_:inColumn:)`): the strip
/// itself where the width has it there, and nothing otherwise. The one outside the column says how tall it is to
/// what it is put above, as a screen's own does, and 0 while the strip is in the other place.
private struct RecorderActivityPlace: ViewModifier {
    let place: StripPlace
    let inColumn: Bool
    @State private var height: CGFloat = 0

    private var shown: Bool { place.holds(inColumn: inColumn) }

    func body(content: Content) -> some View {
        switch place {
        case .onTheListsSide:
            content.safeAreaInset(edge: .top, spacing: 0) { if shown { RecorderActivityBar() } }
        case .outsideTheColumn:
            content
                .environment(\.screenStripHeight, shown ? height : 0)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if shown {
                        RecorderActivityBar()
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                    }
                }
        }
    }
}

extension View {
    /// Puts the activity strip above a screen's content, inside its navigation stack. `inSheet` for a sheet's
    /// own, which leaves out the demo's strip (see `RecorderActivityBar.inSheet`).
    func recorderActivity(inSheet: Bool = false) -> some View {
        modifier(RecorderActivity(inSheet: inSheet))
    }

    /// The strip of a screen whose list has a column (`inspectorColumn`). Such a screen names two places for it,
    /// one on either side of the column's attaching, and the strip is in the one the width calls for (`StripPlace`):
    /// above the list and the column together on a regular width, and above the list alone on a compact one.
    func recorderActivity(_ place: StripPlace, inColumn: Bool) -> some View {
        modifier(RecorderActivityPlace(place: place, inColumn: inColumn))
    }
}

/// How tall the strip at the top of the screen is, 0 while none is up. Before iPadOS 26 the column beside a list
/// starts at the window's bar, and the strip, put above the list and the column together, runs across it: the
/// column's title row keeps clear of it by this (`columnTitle`). From iPadOS 26 the column starts under the strip.
private struct ScreenStripHeight: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var screenStripHeight: CGFloat {
        get { self[ScreenStripHeight.self] }
        set { self[ScreenStripHeight.self] = newValue }
    }
}

/// The waking, said inside a sheet, which covers the strip that says it on the screens and is where much of
/// what wakes the recorder is asked for; and the wait for the USB slot to answer before something that names it
/// is sent (`AppModel.settlingTheSlot`), which holds a sheet's request up for some seconds as a waking does: the
/// model's line for either (`AppModel.wakingLine`). A recording's sheet has the strip itself instead
/// (`recorderActivity(inSheet:)`), for the wait while the recorder is turned on to play, and so has a new keyword
/// condition's, for its registration's line from the press.
struct WakingSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let line = model.wakingLine {
            Section {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(line).font(.callout)
                }
            }
        }
    }
}
