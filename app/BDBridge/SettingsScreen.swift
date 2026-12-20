import RecBridgeModel
import RecorderKit
import SwiftUI

struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    /// The recorder's part: its row here, and its page, which is handed the same, with the address and MAC as typed
    /// and what connecting offers.
    @State private var recorder: RecorderSettingsState
    /// The television's part: its row here, and its page, which is handed the same, with テレビを外す's question.
    @State private var television: TVSettingsState
    @State private var showingGuide = false
    @State private var showingDisclaimer = false
    /// The television's sheet for a television the search found, tapped (`FoundTelevisionsSection`); this screen puts
    /// it up. The television's page puts up its own, for its own buttons.
    @State private var tvSheet: TVSheetRequest?
    /// What the last press of 番組表を更新 had to say (`AppModel.refreshGuideByHand`), until it is dismissed.
    @State private var guideFailure: String?

    init(model: AppModel) {
        _recorder = State(initialValue: RecorderSettingsState(model: model))
        _television = State(initialValue: TVSettingsState(model: model))
    }

    /// What the store calls the version, and the build behind it: `0.2 (12)`. The build number comes from
    /// Xcode Cloud, so it is the only thing that tells two TestFlight builds of one version apart.
    static var version: String {
        let info = Bundle.main.infoDictionary
        let release = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return SettingsWords.version(release: release, build: build)
    }

    var body: some View {
        NavigationStack {
            Form {
                devicesSection

                if !model.found.isEmpty {
                    Section(SettingsWords.foundRecordersHeading) {
                        ForEach(model.found, id: \.host) { found in
                            Button {
                                Task { await recorder.choose(found.host) }
                            } label: {
                                FoundRecorderRow(recorder: found, inUse: model.inUse(found))
                            }
                            .buttonStyle(.plain)
                            .disabled(!model.canChangeRecorder)
                        }
                    }
                }
                FoundTelevisionsSection(sheet: $tvSheet)

                guideSection

                notificationsSection
                arrivingHomeSection

                Section {
                    // Not while a connect, a load or a job is under way: see `canChangeRecorder`.
                    if model.demo {
                        Button(SettingsWords.leaveDemoLabel, role: .destructive) {
                            Task { await model.leaveDemo() }
                        }
                        .disabled(!model.canChangeRecorder)
                    } else {
                        Button(SettingsWords.enterDemoLabel) { Task { await model.enterDemo() } }
                            .disabled(!model.canChangeRecorder)
                    }
                } footer: {
                    Text(SettingsWords.demoFooter(inDemo: model.demo))
                }

                Section {
                    Button(Tutorial.reviewRow) { showingGuide = true }
                }

                Section(SettingsWords.appHeading) {
                    // Before the version, because it is the one thing in this section worth reading: what
                    // this app writes to the recorder, it writes for real.
                    Button(Disclaimer.title) { showingDisclaimer = true }
                    // Selectable, so that it can be copied into a report rather than read off a screen.
                    LabeledContent(SettingsWords.versionLabel, value: Self.version)
                        .textSelection(.enabled)
                }

                if let busy = model.busy {
                    Section { HStack { ProgressView().controlSize(.small); Text(busy) } }
                }
                // The phone's own: its cache, which no device said anything of. What a device said is on its page.
                if let problem = model.phoneProblem {
                    Section { Text(problem.asABody).foregroundStyle(.red).font(.callout) }
                }
            }
            // On the form, so that the pages pushed from it are without it.
            .remoteButton()
            .navigationTitle(SettingsWords.title)
            .onAppear { recorder.appeared() }
            .onChange(of: model.host) { recorder.hostMoved() }
            // Read on the way in, and again on coming back, since the switch is in the Settings app.
            .task { await model.readNotifications() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await model.readNotifications() } }
            }
            .sheet(isPresented: $showingGuide) { WelcomeView(model: model) }
            .sheet(isPresented: $showingDisclaimer) { DisclaimerView() }
            // On the form and not on the televisions found, whose rows stop being buttons as a registration is made:
            // one presenter, on a view that is still there then (`TVSettingsScreen.sheet`).
            .sheet(item: $tvSheet) {
                TVRegisterSheet(model: model, host: $0.host, connectAtOnce: $0.connectAtOnce, again: $0.again)
            }
            .alert(AppModel.refreshFailedTitle,
                   isPresented: Binding(get: { guideFailure != nil }, set: { if !$0 { guideFailure = nil } })) {
                Button(SheetWords.okLabel, role: .cancel) {}
            } message: {
                Text(guideFailure?.asABody ?? "")
            }
        }
    }

    /// The devices: a row each for the recorder and the television, the same in shape, which opens the device's page,
    /// and the search for both.
    private var devicesSection: some View {
        Section {
            NavigationLink {
                RecorderSettingsScreen(recorder: recorder)
            } label: {
                DeviceRow(name: RecorderSettingsState.heading, summary: recorder.summary)
            }
            .accessibilityIdentifier("settings-recorder")
            NavigationLink {
                TVSettingsScreen(television: television)
            } label: {
                DeviceRow(name: TVSettingsState.heading, summary: television.summary)
            }
            .accessibilityIdentifier("settings-tv")
            Button(SettingsWords.searchLabel) {
                model.scanForDevices()
            }
            .disabled(model.holdsTheSearchButton)
            // This screen has no activity strip, so a connect held up by the permission is said here
            // as well as a scan.
            if model.lanBlocked {
                LocalNetworkNotice()
                OpenSettingsButton()
            }
            if let scanning = model.searchProgress {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(SettingsWords.searchingLine(scanning))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(scanning.done),
                                 total: Double(max(1, scanning.total)))
                }
            }
            if let outcome = model.scanOutcome {
                ScanOutcomeText(outcome: outcome)
            }
        } header: {
            Text(SettingsWords.devicesHeading)
        } footer: {
            Text(SettingsWords.searchFooter(inDemo: model.demo))
        }
    }

    /// The guide held on the phone: where it is fetched from, the stations it shows, what it holds, and 番組表を更新.
    private var guideSection: some View {
        Section {
            if model.guideSourceIsChoosable {
                Picker(SettingsWords.guideSourceLabel, selection: Binding(
                    get: { model.guideSourcePreference },
                    set: { choice in Task { await model.setGuideSourcePreference(choice) } })) {
                    Text(SettingsWords.guideSourceName(.recorder)).tag(GuideSourceChoice.recorder)
                    Text(SettingsWords.guideSourceName(.tv)).tag(GuideSourceChoice.tv)
                }
            } else if let alone = model.guideSourceAlone {
                LabeledContent(SettingsWords.guideSourceLabel, value: alone)
            }
            NavigationLink(SettingsWords.channelsLabel) {
                ChannelsScreen(broadcasting: model.broadcasting, model: model)
            }
            ForEach(GuideRefresh.offeredTypes(model.counts), id: \.self) { broadcasting in
                LabeledContent(Codes.broadcastingLabel[broadcasting] ?? broadcasting) {
                    Text(SettingsWords.countsLine(model.counts[broadcasting]))
                        .foregroundStyle(.secondary)
                }
            }
            if let refreshed = model.lastGuideRefresh {
                LabeledContent(SettingsWords.lastRefreshLabel, value: refreshed)
            }
            if let overnight = model.lastOvernightRefresh {
                LabeledContent(SettingsWords.lastOvernightRefreshLabel, value: overnight)
            }
            Button(AppModel.refreshGuideLabel) {
                Task { guideFailure = await model.refreshGuideByHandFromSource() }
            }
            .disabled(!model.canRefreshGuideByHand)
        } header: {
            Text(SettingsWords.guideHeading)
        } footer: {
            // What the helper's last fetch said is a line of its own, in red as what any device said, under the
            // note where there is a source to choose.
            if model.guideSourceIsChoosable || model.helperProblem != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if model.guideSourceIsChoosable { Text(SettingsWords.guideSourceFooter) }
                    if let problem = model.helperProblem {
                        Text(problem.asABody).foregroundStyle(.red).font(.callout)
                    }
                }
            }
        }
    }

    /// Whether the overnight run can say anything, and the way to change it. The provisional permission the
    /// app takes after the first connect happens without a word, and somebody who only uses the app at home
    /// never queues a reservation and never sees the dialog, so this is the one place it shows.
    @ViewBuilder
    private var notificationsSection: some View {
        let status = model.notifications
        Section {
            LabeledContent("通知") {
                Text(status.map(Self.permissionLabel) ?? "")
                    .foregroundStyle(.secondary)
            }
            // Until the reader has answered the dialog. Provisional permission is no answer: it was taken
            // without asking.
            if status == .notDetermined || status == .provisional {
                Button("通知を許可する") { Task { await model.askForNotifications() } }
            }
            // Before the app has asked for anything, the Settings app has no notification switches for it.
            if let status, status != .notDetermined {
                Button("通知の設定を開く") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
            }
        } footer: {
            // What the runs with no screen post (`Notify`): what became of the queue, reservations not yet at a
            // device as they are about to start, and each of the recorder's disks falling below the line.
            if model.tv == nil {
                Text("送信待ちの予約をレコーダーに送ったときと、レコーダーへの予約が届かないまま始まりそうなときと、"
                     + "レコーダーの残り容量が \(Int(Notify.lowSpaceGB)) GB を下回ったときにお知らせします。"
                     + "どれも夜間の自動更新などで起きることなので、音は鳴りません。")
            } else {
                Text("送信待ちの予約をレコーダーやテレビに送ったときと、予約が届かないまま始まりそうなときと、"
                     + "レコーダーの残り容量が \(Int(Notify.lowSpaceGB)) GB を下回ったときにお知らせします。"
                     + "どれも夜間の自動更新などで起きることなので、音は鳴りません。")
            }
        }
    }

    /// How to have the queue sent on arriving home. Only the reader can set it up, in the Shortcuts app, and
    /// nothing else in the app would tell them it can be done: see `SendWaitingIntent`.
    private var arrivingHomeSection: some View {
        Section {
            Button("ショートカットを開く") {
                if let url = URL(string: "shortcuts://") { openURL(url) }
            }
        } header: {
            Text("帰宅したときに送る")
        } footer: {
            if model.tv == nil {
                Text("送信待ちの予約は、アプリを開いたときか夜間の自動更新で送られます。家に着いてすぐ送るには、"
                     + "ショートカット App のオートメーションで、自宅の Wi-Fi に接続したときにすぐに実行するものを作り、"
                     + "アクションに RecBridge の「送信待ちの予約を送る」を選んでください。送るものがないときは、"
                     + "レコーダーには何もしません。")
            } else {
                Text("送信待ちの予約は、アプリを開いたときか夜間の自動更新で、レコーダーやテレビに送られます。"
                     + "家に着いてすぐ送るには、ショートカット App のオートメーションで、"
                     + "自宅の Wi-Fi に接続したときにすぐに実行するものを作り、"
                     + "アクションに RecBridge の「送信待ちの予約を送る」を選んでください。送るものがないときは、"
                     + "レコーダーにもテレビにも何もしません。")
            }
        }
    }

    private static func permissionLabel(_ status: NotificationPermission) -> String {
        switch status {
        case .authorized, .ephemeral: "オン"
        case .provisional: "通知センターのみ"
        case .denied: "オフ"
        case .notDetermined: "未設定"
        case .unknown: ""
        }
    }
}

/// A device's row on the settings screen, which opens the device's page: what the device is, and what its part says
/// of it (`DeviceSummary`), the standing in red while something is said in red on the page. One text, so that it is
/// read out as the row says it.
private struct DeviceRow: View {
    let name: String
    let summary: DeviceSummary

    var body: some View {
        let standing = Text(summary.standing)
        LabeledContent(name) {
            Text(summary.lead) + (summary.troubled ? standing.foregroundStyle(.red) : standing)
        }
    }
}

/// The recorder's page, pushed from its row on the settings screen (`RecorderSettingsState`, the settings screen's own,
/// handed on): how its link stands and 再接続, with what went wrong with it under them; what it says of itself; how it
/// is reached -- its address, its MAC as typed or kept, the wireless one and このアドレスに接続 --; and the mode a new
/// reservation starts at. With no address, the fields to type one into.
struct RecorderSettingsScreen: View {
    @Environment(AppModel.self) private var model
    @Bindable var recorder: RecorderSettingsState

    var body: some View {
        Form {
            if recorder.standing != nil || recorder.offersReconnect || recorder.problem != nil {
                Section {
                    if let standing = recorder.standing {
                        LabeledContent(RecorderSettingsState.standingLabel, value: standing)
                    }
                    if recorder.offersReconnect {
                        Button(RecorderSettingsState.reconnectLabel) { Task { await recorder.reconnect() } }
                            .disabled(recorder.holdsReconnect)
                    }
                } footer: {
                    if let problem = recorder.problem { Text(problem).foregroundStyle(.red).font(.callout) }
                }
            }

            if !recorder.facts.isEmpty {
                Section(RecorderSettingsState.factsHeading) {
                    // By position: a disk the owner named HDD on the recorder would share the internal one's label.
                    ForEach(Array(recorder.facts.enumerated()), id: \.offset) { _, fact in
                        LabeledContent(fact.label, value: fact.value)
                    }
                }
            }

            Section {
                LabeledContent(RecorderSettingsState.hostLabel) {
                    TextField(RecorderSettingsState.hostPlaceholder, text: $recorder.typedHost)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.numbersAndPunctuation)
                }
                AddressNote(typed: recorder.tidied)
                LabeledContent(RecorderSettingsState.macLabel) {
                    TextField(RecorderSettingsState.macPlaceholder, text: $recorder.typedMac)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                }
                .onChange(of: recorder.macShown, initial: true) { recorder.macMoved() }
                if let wireless = recorder.wirelessMacShown {
                    LabeledContent(RecorderSettingsState.wirelessMacLabel, value: wireless)
                }
                if recorder.offersConnect {
                    Button(RecorderSettingsState.connectLabel) { Task { await recorder.connect() } }
                        .disabled(recorder.holdsConnect)
                }
            } header: {
                Text(RecorderSettingsState.linkHeading)
            } footer: {
                Text(RecorderSettingsState.footer)
            }

            Section {
                Picker(SettingsWords.defaultQualityLabel,
                       selection: Binding(get: { model.defaultQuality }, set: { model.choose(defaultQuality: $0) })) {
                    ForEach(RecorderDriver.recordsIn, id: \.self) { code in
                        Text(SheetWords.qualityLabel(code)).tag(code)
                    }
                }
            } header: {
                Text(RecorderSettingsState.reservingHeading)
            } footer: {
                Text(SettingsWords.defaultQualityFooter)
            }
        }
        .navigationTitle(RecorderSettingsState.heading)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings-recorder-page")
    }
}
