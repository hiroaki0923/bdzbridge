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
