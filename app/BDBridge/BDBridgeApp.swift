import RecBridgeModel
import RecorderKit
import SwiftUI

@main
struct BDBridgeApp: App {
    @State private var model = AppModel(surroundings: .app)

    init() {
        guard !Self.hostingUnitTests else { return }
        BackgroundWork.register()
        BackgroundWork.schedule()
    }

    var body: some Scene {
        WindowGroup {
            if Self.hostingUnitTests {
                // Nothing on screen, so nothing that starts the model: see `hostingUnitTests`.
                Color.clear
            } else {
                RootView()
                    .environment(model)
            }
        }
    }

    /// True when the app has been launched only to host `BDBridgeTests`, which run inside it. Its own start is
    /// left out then -- the screens, which start the model, and the overnight task -- or it would connect to
    /// whatever recorder this simulator last saved, beside the models the tests make. XCTest sets this variable
    /// in the process it runs unit tests in; the UI tests launch the app as a process of its own, without it.
    static let hostingUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    /// `-startTab reservations` on the command line opens that tab, which is how the screens are checked in a
    /// simulator without tapping through them.
    @State private var tab = UserDefaults.standard.string(forKey: DefaultsKey.startTab) ?? "guide"
    /// Up until a recorder has been chosen, the tutorial is the first thing on screen.
    @State private var welcoming = false

    /// Tapping a tab that is already showing is a "take me home" gesture, and the guide's home is now.
    /// A plain binding cannot tell that apart from a change, so this one compares before it assigns.
    private var selection: Binding<String> {
        Binding(get: { tab }, set: { chosen in
            if chosen == tab, chosen == "guide" { model.goToNow() }
            tab = chosen
        })
    }

    var body: some View {
        TabView(selection: selection) {
            GuideScreen(model: model)
                .modifier(TabBarBackground())
                .tabItem { tabLabel(TabWords.guide, "squareshape.split.3x3", "guide") }
                .tag("guide")
            SearchScreen(model: model)
                .modifier(TabBarBackground())
                .tabItem { tabLabel(TabWords.search, "magnifyingglass", "search") }
                .tag("search")
            ReservationsScreen(model: model)
                .modifier(TabBarBackground())
                .tabItem { tabLabel(TabWords.reservations, "clock", "reservations") }
                .tag("reservations")
            RecordingsScreen(model: model)
                .modifier(TabBarBackground())
                .tabItem { tabLabel(TabWords.recordings, "play.rectangle", "recordings") }
                .tag("recordings")
            SettingsScreen(model: model)
                .modifier(TabBarBackground())
                .tabItem { tabLabel(TabWords.settings, "slider.horizontal.3", "settings") }
                .tag("settings")
        }
        .task {
            welcoming = model.welcomes
            await model.start()
        }
        // From the first phase too, not only from changes: a window the system makes again for a process that
        // stayed alive in the background can come up already active, and a bulk job waiting for the app to come
        // back would then wait for good. An ordinary launch has not been away: `start()` connects then.
        .onChange(of: scenePhase, initial: true) { _, phase in
            // In the turn it changes, where coming back below is a task of its own: the log of a scan for a
            // recorder has the app's phases in the order they came (`AppModel.activeChanged`).
            model.activeChanged(to: phase == .active)
            switch phase {
            case .background: model.wentToBackground()
            case .active: Task { await model.returnedToForeground() }
            default: break
            }
        }
        .fullScreenCover(isPresented: $welcoming) { WelcomeView(model: model) }
    }

    /// A tab's name and symbol. The identifier is for the UI tests, and nothing reads it aloud: an iPad's tabs, which
    /// from iPadOS 26 are buttons in the window's bar rather than a tab bar's, take it as theirs in place of their
    /// symbol's name; an iPhone's tab bar leaves it out.
    private func tabLabel(_ name: String, _ symbol: String, _ tag: String) -> some View {
        Label(name, systemImage: symbol).accessibilityIdentifier("tab-" + tag)
    }
}

/// The tab bar's background, kept shown on an iPad before iPadOS 18, where the tabs are a bar at the bottom. Left to
/// itself the system shows that bar clear while the list above it is scrolled to its end, and once a column beside the
/// list has been opened it keeps it clear over a list that is not, the rows printing through the tabs (seen on
/// iPadOS 17.5). From iPadOS 18 an iPad's tabs are in the window's bar at the top; an iPhone's bar, beside which no
/// column ever opens, is left to the system, clear at the scroll's end. Said on each tab, as the system reads it from
/// the tab shown. Kept shown this way, the tabs not chosen are drawn a shade lighter grey than the system's own bar
/// draws them.
private struct TabBarBackground: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        content.toolbarBackground(keptShown ? .visible : .automatic, for: .tabBar)
    }

    /// A regular width is an iPad's: an iPhone's window, upright only, is compact.
    private var keptShown: Bool {
        if #available(iOS 18, *) { return false }
        return sizeClass == .regular
    }
}

/// As wide as a page of prose, or a bar's one control, goes where the window is wider than this: about a
/// comfortable line of text at the default text size. Nothing narrower is touched: an iPhone, a sheet.
enum Readable {
    static let width: CGFloat = 672
}

/// The grey circle a sheet is closed with. A word there would be one the system never uses; the word stays
/// for anything reading the screen aloud. The identifier is for the screenshot tests, which check that no
/// sheet is open and cannot go by the word: the system's own button beside an open search field says it too.
struct SheetCloseButton: View {
    @Environment(\.dismiss) private var dismiss
    /// What the button does where the system's dismiss closes nothing: the guide's inspector column, which is
    /// closed by its binding.
    var close: (() -> Void)? = nil

    var body: some View {
        Button {
            if let close { close() } else { dismiss() }
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(Color(.tertiarySystemFill), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("閉じる")
        .accessibilityIdentifier("sheet-close")
    }
}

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

/// 録画先 as the model says it (`AppModel.DiskRow`): a picker while there is a disk to choose, and otherwise the
/// disk as a value, or nothing, as in a home with no USB disk. A new reservation's and a keyword condition's row is
/// the model's `newDiskRow(chosen:)`, a reservation's its sheet's `diskRow`; what a pick does is the sheet's own.
struct DiskRowView: View {
    let row: AppModel.DiskRow
    let pick: (String) -> Void

    var body: some View {
        if !row.choices.isEmpty {
            Picker(SheetWords.disk, selection: Binding(get: { row.picked }, set: { pick($0) })) {
                ForEach(row.choices, id: \.destination) { Text($0.label).tag($0.destination) }
            }
        } else if let alone = row.alone {
            LabeledContent(SheetWords.disk, value: alone)
        }
    }
}

extension View {
    /// The model's one question or report (`AppModel.Asked`) as an alert: the button that does something, with its
    /// role and held as the model holds it, then the one that closes. Both are handed the subject the alert went up
    /// for, since SwiftUI clears what is up (`closed`) before it runs the button pressed. `closingRole` is `.cancel`
    /// but for the one report whose OK has never had a role (the stations' failure to save).
    func asks<Subject>(_ asked: AppModel.Asked<Subject>?, closingRole: ButtonRole? = .cancel,
                       act: @escaping @MainActor (Subject) -> Void = { _ in },
                       close: @escaping @MainActor (Subject) -> Void = { _ in },
                       closed: @escaping @MainActor () -> Void) -> some View {
        modifier(AlertOfAsked(asked: asked, closingRole: closingRole, act: act, close: close, closed: closed))
    }
}

private struct AlertOfAsked<Subject>: ViewModifier {
    let asked: AppModel.Asked<Subject>?
    let closingRole: ButtonRole?
    let act: @MainActor (Subject) -> Void
    let close: @MainActor (Subject) -> Void
    let closed: @MainActor () -> Void
    /// The title last up, kept for the alert as it goes, when what is up is already nil.
    @State private var title = ""

    func body(content: Content) -> some View {
        content
            .alert(asked?.title ?? title,
                   isPresented: Binding(get: { asked != nil }, set: { if !$0 { closed() } }),
                   presenting: asked) { asked in
                if let action = asked.action {
                    Button(action.label, role: action.destructive ? .destructive : nil) { act(asked.subject) }
                        .disabled(action.held)
                }
                Button(asked.closing, role: closingRole) { close(asked.subject) }
            } message: { asked in
                Text(asked.message)
            }
            .onChange(of: asked?.title, initial: true) { _, new in if let new { title = new } }
    }
}

extension View {
    /// Puts the activity strip above a screen's content, inside its navigation stack. `inSheet` for a sheet's
    /// own, which leaves out the demo's strip (see `RecorderActivityBar.inSheet`).
    func recorderActivity(inSheet: Bool = false) -> some View {
        modifier(RecorderActivity(inSheet: inSheet))
    }

    /// For a sheet that holds one of a recorder's rows -- a recording, a programme's recordings: closes it
    /// when that recorder's lists are let go of (`AppModel.timesForgotten`). The row is the last recorder's
    /// from then on, and the buttons on the sheet would send its number to the next one. Said in the sheet
    /// rather than by whatever opened it, so that it holds whichever screen that was.
    func closesWithItsRecorder() -> some View {
        closesWithItsDevice(.recorder)
    }

    /// The same for a sheet whose row is either device's -- a reservation: closes it when the lists of the
    /// device that holds the row are let go of, the recorder's as above or the television's
    /// (`AppModel.tvTimesForgotten`). What becomes of the other device is nothing to the row, and leaves the
    /// sheet up. `close` is what closes it where the system's dismiss closes nothing: an iPad's inspector column,
    /// which is closed by its binding.
    func closesWithItsDevice(_ device: DeviceSlot, close: (() -> Void)? = nil) -> some View {
        modifier(ClosesWithItsDevice(device: device, close: close))
    }
}

private struct ClosesWithItsDevice: ViewModifier {
    let device: DeviceSlot
    let close: (() -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.onChange(of: device == .tv ? model.tvTimesForgotten : model.timesForgotten) {
            if let close { close() } else { dismiss() }
        }
    }
}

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
                Button(AppModel.Offer.search.label) { welcoming = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.holds(.search))
            }
        case .working:
            ContentUnavailableView {
                Label(says.title, systemImage: icon)
            } description: {
                Text(says.detail ?? "")
            } actions: {
                ProgressView()
            }
        case .blocked:
            ContentUnavailableView {
                Label(says.title, systemImage: "lock.shield")
            } description: {
                Text(LocalNetworkNotice.detail(scanning: false))
            } actions: {
                OpenSettingsButton()
                    .buttonStyle(.borderedProminent)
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

extension View {
    /// A row in a list is tapped anywhere along it, not only on the words. A plain button's hit area is
    /// its content, so a row of short text leaves the rest of the line dead and the tap does nothing,
    /// which reads as the app ignoring you.
    func rowHitArea() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    /// A row's lines each as tall as its words need. At the accessibility sizes a list gives a stack of texts
    /// that wrap less height than that: under a title on two lines, the line of small print is cut to one.
    func rowLinesInFull() -> some View {
        fixedSize(horizontal: false, vertical: true)
    }

    /// A small button's tap area grown `inset` points on every side, towards the 44 a finger needs, without
    /// moving it or anything beside it: the area reaches into the space around the button. For the ones drawn
    /// smaller than that -- a tick box, a zoom button -- which otherwise answer only to a tap on the glyph.
    func hitArea(growingBy inset: CGFloat) -> some View {
        hitArea(horizontal: inset, vertical: inset)
    }

    /// The same, grown by different amounts across and up and down. For a button in a strip not much taller
    /// than it: an area reaching past the strip's edge would take the taps meant for the row under it, so up
    /// and down it goes no further than the strip's own padding.
    func hitArea(horizontal: CGFloat, vertical: CGFloat) -> some View {
        padding(.horizontal, horizontal).padding(.vertical, vertical)
            .contentShape(Rectangle())
            .padding(.horizontal, -horizontal).padding(.vertical, -vertical)
    }
}

extension Text {
    /// What stands between the pieces of a row's line of small print, now that the line is one text: two
    /// spaces, about the six points they had between them as views side by side.
    static var rowGap: Text { Text(verbatim: "  ") }
}

extension Color {
    /// The orange of the words and marks that say a programme is reserved, waiting to be sent, or clashing
    /// with another. The system orange is about 2.2:1 against white, too faint for what is often the only
    /// sign on a row that it is reserved. In light mode this is the shade iOS itself switches to under
    /// Increase Contrast; in dark mode the system's own, which already stands out against black.
    static let legibleOrange = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.systemOrange.resolvedColor(with: traits)
            : UIColor(red: 201 / 255, green: 52 / 255, blue: 0, alpha: 1)
    })
}

/// A station's logo set inside a line of text rather than beside it, so that the logo and the words wrap as one
/// line: as a row of separate views, each is squeezed into a column of its own at a large text size.
/// Decorative: the channel's name follows it, and is what VoiceOver reads.
@MainActor
enum InlineLogo {
    /// The logo, `height` points tall, or nil when the station has none. Plenty have none: the recorder only
    /// has the ones it has been sent.
    static func text(_ png: Data?, height: CGFloat) -> Text? {
        guard let png, let image = UIImage(data: png)?.cgImage else { return nil }
        return text(image, height: height)
    }

    /// The logo, or as much blank space when there is none, for a list that lines up what follows it.
    static func holdingSpace(_ png: Data?, height: CGFloat) -> Text {
        text(png, height: height) ?? blank.map { text($0, height: height) } ?? Text("")
    }

    /// A clear image the shape of a logo, which the recorder sends at 64 by 36.
    private static let blank: CGImage? = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: 64, height: 36), format: format).image { _ in }.cgImage
    }()

    private static func text(_ image: CGImage, height: CGFloat) -> Text {
        // An image in a line of text stands on the baseline like a letter, and one as tall as the line then
        // sits above the words beside it. A fifth of its height lower centres it on them.
        Text(Image(decorative: image, scale: CGFloat(image.height) / height).renderingMode(.original))
            .baselineOffset(-height / 5)
    }
}
