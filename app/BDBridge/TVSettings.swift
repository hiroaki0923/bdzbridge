import RecBridgeModel
import RecorderKit
import SwiftUI

/// What the television's sheet is put up for: the address it opens on, and whether it goes straight on to
/// テレビに接続 -- a television a scan found, tapped -- or waits for the reader's tap, for an address to be typed
/// or a registration again. One value, so that the one presenter on a screen can be handed either.
struct TVSheetRequest: Identifiable {
    let id = UUID()
    var host: String
    var connectAtOnce: Bool
    /// A registration again with the television already added, which the sheet's title says.
    var again = false
}

/// The television's page, pushed from its row on the settings screen (`TVSettingsState`, the settings screen's own,
/// handed on): once one is added, how its link stands and what brings it back, with what went wrong under them; what it
/// says of itself and the way to what it speaks; its address; the helper's registration and version; and テレビを外す
/// with its question. Its disk and that version are read again as the page appears (`TVSettingsState.opened`). With
/// none, a way to add one by its address: a television is found by the search on the settings screen, and this is the
/// way in for one the search did not find. In the demo it is the demo's television, which the demo's search finds and
/// which goes with the demo.
struct TVSettingsScreen: View {
    @Environment(AppModel.self) private var model
    let television: TVSettingsState
    /// The sheet that adds a television, or registers with it again, asked for by this page's buttons. Hung on the
    /// page's form, which stays as the page turns from one form to the other under it as a registration is made or
    /// the television is taken away. Hung on a section it was hung on each of the section's rows -- a modifier on a
    /// group goes to each of its children, and a section in a form hands it on to each of its rows -- and with several
    /// presenters on the one state the sheet went by itself at the first press, and again as a registration turned
    /// the section from one form to the other under it.
    @State private var sheet: TVSheetRequest?
    /// Whether the sheet that registers with the helper on the television is up, hung on its own button.
    @State private var registeringHelper = false

    var body: some View {
        Form {
            if let tv = model.tv {
                Section {
                    if let standing = television.standing {
                        LabeledContent(TVSettingsState.standingLabel, value: standing)
                    }
                    if television.offersRegistering {
                        Button(TVSettingsState.registerLabel) {
                            sheet = TVSheetRequest(host: tv.host, connectAtOnce: false, again: true)
                        }
                    } else if television.offersReconnect {
                        Button(TVSettingsState.reconnectLabel) { Task { await television.reconnect() } }
                            .disabled(television.holdsReconnect)
                    }
                } footer: {
                    if let footer = television.footer { Text(footer).foregroundStyle(.red).font(.callout) }
                }

                Section(TVSettingsState.factsHeading) {
                    ForEach(television.facts, id: \.label) { fact in
                        LabeledContent(fact.label, value: fact.value)
                    }
                    NavigationLink(TVSettingsState.capabilitiesLabel) { TVCapabilitiesScreen(host: tv.host) }
                }

                Section(TVSettingsState.linkHeading) {
                    LabeledContent(TVSettingsState.hostLabel, value: tv.host)
                }

                if television.offersTheHelper {
                    Section(TVSettingsState.helperLabel) {
                        LabeledContent(TVSettingsState.helperRegistrationLabel, value: television.helperShown)
                        if let version = television.helperVersion {
                            LabeledContent(TVSettingsState.helperVersionLabel, value: version)
                        }
                        if television.helperRegistered {
                            Button(TVSettingsState.forgetHelperLabel, role: .destructive) { television.forgetHelper() }
                        } else {
                            Button(TVSettingsState.registerHelperLabel) { registeringHelper = true }
                                .sheet(isPresented: $registeringHelper) { HelperRegisterSheet(model: model) }
                        }
                    }
                }

                Section {
                    Button(TVSettingsState.removeLabel, role: .destructive) { Task { await television.remove() } }
                        .disabled(television.holdsRemoving)
                        // On the button, which is where the question then points from on an iPad. Hung on the
                        // section it went to each of the section's rows (see `sheet`), and could point at another.
                        .confirmationDialog(TVSettingsState.removalQuestion,
                                            isPresented: Binding(get: { television.asksToRemove },
                                                                 set: { if !$0 { television.removalClosed() } }),
                                            titleVisibility: .visible) {
                            Button(TVSettingsState.confirmRemovingLabel, role: .destructive) {
                                Task { await television.confirmRemoving() }
                            }
                        } message: {
                            Text(television.removalMessage)
                        }
                }
            } else {
                Section {
                    Button(TVSettingsState.addLabel) { sheet = TVSheetRequest(host: "", connectAtOnce: false) }
                } footer: {
                    Text(TVSettingsState.noTelevisionFooter(inDemo: model.demo))
                }
            }
        }
        .navigationTitle(TVSettingsState.heading)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings-tv-page")
        .task { await television.opened() }
        .sheet(item: $sheet) {
            TVRegisterSheet(model: model, host: $0.host, connectAtOnce: $0.connectAtOnce, again: $0.again)
        }
    }
}

/// Registering with the helper on the television, by the six-digit code its screen shows for five minutes
/// (`AppModel.registerHelper`). The television has been added already; the helper is at its address.
struct HelperRegisterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var helper: HelperRegisterState

    init(model: AppModel) {
        _helper = State(initialValue: HelperRegisterState(model: model))
    }

    var body: some View {
        @Bindable var helper = helper
        NavigationStack {
            Form {
                Section {
                    TextField(HelperRegisterState.codePlaceholder, text: $helper.code)
                        // Not `.numberPad`, as for the television's number below.
                        .keyboardType(.asciiCapableNumberPad)
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(HelperRegisterState.codeNote)
                        Text(HelperRegisterState.instructionsNote)
                        Link(HelperRegisterState.instructionsLink,
                             destination: URL(string: HelperRegisterState.instructionsURL)!)
                    }
                }
                if let message = helper.message {
                    Section { Text(message.asABody).foregroundStyle(.red).font(.callout) }
                }
                Section {
                    Button(HelperRegisterState.pressLabel) { helper.press() }
                        .disabled(helper.holdsThePress)
                    if helper.working { ProgressView() }
                }
            }
            .navigationTitle(HelperRegisterState.sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(SheetWords.cancelLabel) { dismiss() }
                }
            }
            .onChange(of: helper.done) { if $1 { dismiss() } }
        }
    }
}

/// Adding a television, or registering with it again: its address, and then the PIN it shows on its screen
/// (`TVRegisterState`, which says what the sheet goes by).
struct TVRegisterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var register: TVRegisterState

    init(model: AppModel, host: String, connectAtOnce: Bool = false, again: Bool = false) {
        _register = State(initialValue: TVRegisterState(model: model, host: host, connectAtOnce: connectAtOnce,
                                                        again: again))
    }

    var body: some View {
        @Bindable var register = register
        NavigationStack {
            Form {
                Section {
                    LabeledContent(TVRegisterState.hostLabel) {
                        TextField(TVRegisterState.hostPlaceholder, text: $register.typedHost)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.numbersAndPunctuation)
                    }
                    .disabled(register.holdsTheAddress)
                } footer: {
                    Text(TVRegisterState.hostNote)
                }
                if register.askingForPIN {
                    Section {
                        TextField(TVRegisterState.pinPlaceholder, text: $register.pin)
                            // Not `.numberPad`: with that keyboard up in a sheet on an iPad, the first tap on
                            // the button below only put the keyboard away (seen on iPadOS 27). An iPhone shows
                            // the same pad for either.
                            .keyboardType(.asciiCapableNumberPad)
                    } footer: {
                        Text(register.pinNote)
                    }
                }
                if register.turnedAway {
                    // In place of the address not answering: the sheet goes on by itself once it is allowed.
                    Section {
                        LocalNetworkNotice(aboutAConnect: true)
                        OpenSettingsButton()
                    }
                } else if let message = register.message {
                    Section { Text(message.asABody).foregroundStyle(.red).font(.callout) }
                }
                Section {
                    Button(register.pressLabel) { register.press() }
                        .disabled(register.holdsThePress)
                    if register.showsWorking { ProgressView() }
                }
            }
            .navigationTitle(register.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(SheetWords.cancelLabel) { dismiss() }
                }
            }
            .onAppear { register.appeared() }
            .onDisappear { register.closed() }
            .onChange(of: register.done) { if $1 { dismiss() } }
        }
    }
}

/// What the television says it speaks, for the reader to copy and send on when the app does not work with it: an
/// older television answers an error to a version the app speaks (`TVCapabilities`). With the registration, the
/// app's reads are tried too, and what their rows are made of said, never what they say. Nothing on the
/// television changes. The screen shows what the television is and what it can do, a row for each as the device
/// words them, what each can do going by its note; the copy takes the whole text, the detail under those lines with
/// it.
struct TVCapabilitiesScreen: View {
    @Environment(AppModel.self) private var model
    let host: String
    @State private var report: TVCapabilitiesReport?
    @State private var reading = false

    var body: some View {
        List {
            Section {
                Button(TVCapabilitiesWords.checkLabel) {
                    reading = true
                    Task {
                        report = await model.tvCapabilities(at: host)
                        reading = false
                    }
                }
                .disabled(reading)
            } footer: {
                Text(TVCapabilitiesWords.footer)
            }
            if reading {
                Section { ProgressView().frame(maxWidth: .infinity) }
            } else if let report {
                Section {
                    Button(TVCapabilitiesWords.copyLabel, systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = report.text
                    }
                }
                Section {
                    ForEach(report.about, id: \.label) { LabeledContent($0.label, value: $0.value) }
                }
                Section {
                    ForEach(report.summary, id: \.label) { CapabilityRow(line: $0) }
                }
            }
        }
        .navigationTitle(TVCapabilitiesWords.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One thing the app does with the television: what it is, with what that goes by under it, and the verdict at the
/// trailing side.
private struct CapabilityRow: View {
    let line: TVCapabilities.Line

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.label)
                if let note = line.note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Text(line.value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
