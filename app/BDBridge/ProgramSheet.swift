import RecBridgeModel
import RecorderKit
import SwiftUI

/// One programme: what it is, whether the recorder is already set to record it -- or will be, once a
/// reservation waiting on this phone reaches it -- and the two choices that go with a new reservation. What the
/// sheet holds, offers, holds back and says, and what each press does, are the model's (`ProgramSheetState`):
/// this lays it out, in a sheet over the screen or, from the guide or the search on an iPad, in a column beside it
/// (`ProgramColumn`), the same rows over the same state either way (`ProgramDetails`).
struct ProgramSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: ProgramSheetState

    /// The sheet of a state the screen that opened it made and keeps: the guide's and the search's. A presented
    /// sheet is made afresh for each state it is handed, so the one kept here is always the one handed in.
    init(sheet: ProgramSheetState) {
        _sheet = State(initialValue: sheet)
    }

    var body: some View {
        NavigationStack {
            ProgramDetails(sheet: sheet)
                .navigationTitle(ProgramSheetState.sheetTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { SheetCloseButton().disabled(sheet.holdsTheSheet) }
                .onChange(of: sheet.done) { if $1 { dismiss() } }
        }
    }
}

/// The programme in the inspector beside the guide or the search's results, on a regular width, an iPad's, under a
/// row with its title and its close (`columnTitle`). A request that is done leaves it open, where the sheet closes
/// itself: the column holds nothing beside it up, and shows what became of the programme.
struct ProgramColumn: View {
    let sheet: ProgramSheetState
    /// What the close does: an inspector is closed by its binding, not by the system's dismiss.
    let close: () -> Void

    var body: some View {
        ProgramDetails(sheet: sheet)
            .columnTitle(ProgramSheetState.sheetTitle, held: sheet.holdsTheSheet, close: close)
    }
}

/// What the screen that keeps a programme open reads of it (`OpenRow`): its request holds the sheet, and what it put
/// up is its one question or answer.
extension ProgramSheetState: RowSheetState {
    var requestOut: Bool { holdsTheSheet }
    var hasSomethingToSay: Bool { ask != nil }
}

/// The programme's rows and what they do, in the sheet and in the column alike.
private struct ProgramDetails: View {
    @Environment(AppModel.self) private var model
    let sheet: ProgramSheetState

    private var program: GuideProgramRow { sheet.program }

    var body: some View {
        @Bindable var sheet = sheet
        List {
            WakingSection()
            Section {
                Text(program.title).font(.headline)
                LabeledContent(SheetWords.station, value: program.serviceName)
                LabeledContent(SheetWords.starts, value: Format.dateTime.string(from: program.start))
                LabeledContent(SheetWords.length, value: Format.duration(program.durationSec))
                if let genre = program.genre?.label {
                    LabeledContent(SheetWords.genre, value: genre)
                }
            }
            // Under the programme it switches to: テレビで見る while that is on the air with a television saved, and
            // its viewing reservation while it is ahead -- one or the other, never both (`watchingPlace`).
            if let place = sheet.watchingPlace {
                switch place {
                case .watch:
                    Section {
                        Button(ProgramSheetState.watchLabel) { sheet.watchOnTheTelevision() }
                            .disabled(sheet.holdsWatching)
                    }
                case .viewingHeld(let viewing):
                    Section {
                        Text(ProgramSheetState.viewingReservedLine)
                        Button(ProgramSheetState.deleteViewingLabel, role: .destructive) { sheet.delete(viewing) }
                            .disabled(sheet.holdsDeletingTheTelevisions)
                    }
                case .viewingWaiting(let waiting):
                    // Said as waiting, with a waiting row's buttons, under no heading.
                    let row = sheet.waitingRow(waiting)
                    Section {
                        Text(row.heading)
                        waitingButtons(row, waiting)
                    }
                case .reserveToWatch:
                    Section {
                        Button(ProgramSheetState.reserveToWatchLabel) { sheet.reserveToWatch() }
                            .disabled(sheet.holdsWatching)
                    }
                }
            }

            if let reservation = sheet.reservation {
                heldSection(sheet.heldRow(reservation), reservation)
            }
            if let televisions = sheet.televisions {
                heldSection(sheet.heldRow(televisions), televisions)
            }
            if let waiting = sheet.waiting(on: .recorder) {
                waitingSection(sheet.waitingRow(waiting), waiting)
            }
            if let waiting = sheet.waiting(on: .tv) {
                waitingSection(sheet.waitingRow(waiting), waiting)
            }
            if let asking = sheet.asking {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(asking).font(.callout)
                    }
                }
            }
            if sheet.offersAReservation(on: .recorder) {
                Section(ProgramSheetState.reserveHeading) {
                    destinationRow(.recorder)
                    DiskRowView(row: model.newDiskRow(chosen: sheet.chosenDisk)) { sheet.chosenDisk = $0 }
                    Picker(SheetWords.quality, selection: $sheet.quality) {
                        ForEach(RecorderDriver.recordsIn, id: \.self) { code in
                            Text(SheetWords.qualityLabel(code)).tag(code)
                        }
                    }
                    Picker(SheetWords.repeating, selection: $sheet.repeating) {
                        ForEach(sheet.repeatOptions, id: \.self) { key in
                            Text(SheetWords.repeatLabel(key)).tag(key)
                        }
                    }
                    conflictRow
                    Button(ProgramSheetState.reserveLabel) { sheet.reserveOnTheRecorder() }
                        .disabled(sheet.holdsReservingOnTheRecorder)
                }
            } else if sheet.offersAReservation(on: .tv) {
                televisionOffer
            }

            if !program.summary.isEmpty {
                Section(SheetWords.summaryHeading) { Text(program.summary) }
            }
            if !program.extended.isEmpty {
                Section(SheetWords.detailsHeading) { Text(program.extended) }
            }
            if let problem = model.problem(for: .recorder) {
                Section { Text(problem.asABody).foregroundStyle(.red).font(.callout) }
            }
        }
        .disabled(sheet.asking != nil)
        .interactiveDismissDisabled(sheet.holdsTheSheet)
        .task(id: sheet.checkKey) { await sheet.check() }
        // The programme's start and end are followed until the sheet goes, which cancels the task: what is offered
        // by the clock is drawn again at each.
        .task {
            await sheet.opened()
            await sheet.followTheClock()
        }
        .onChange(of: sheet.device) { sheet.deviceChanged(to: $1) }
        .sheet(item: $sheet.editing) { ReservationSheet(reservation: $0, model: model) }
        .onChange(of: model.timesForgotten) { sheet.recordersListsLetGo() }
        .onChange(of: model.usbDisk) { sheet.usbDiskChanged() }
        .onChange(of: model.tvTimesForgotten) { sheet.televisionsListsLetGo() }
        .onChange(of: model.timesAttached) { sheet.recorderAttached() }
        .alert(sheet.askTitle, isPresented: Binding(get: { sheet.ask != nil },
                                                    set: { if !$0 { sheet.askClosed() } }),
               presenting: sheet.ask) { asked in
            if let action = sheet.actionLabel(for: asked) {
                Button(action.label, role: action.destructive ? .destructive : nil) { sheet.act(on: asked) }
            }
            Button(sheet.closingLabel(for: asked), role: .cancel) { sheet.close(asked) }
        } message: { asked in
            Text(sheet.message(for: asked))
        }
    }

    /// 録画予約 for the television: the one mode it records in and the repeats it is sent for this programme.
    private var televisionOffer: some View {
        @Bindable var sheet = sheet
        return Section(ProgramSheetState.reserveHeading) {
            destinationRow(.tv)
            LabeledContent(SheetWords.quality, value: ProgramSheetState.televisionsQuality)
            Picker(SheetWords.repeating, selection: $sheet.repeating) {
                ForEach(sheet.televisionRepeatOptions, id: \.self) { key in
                    Text(SheetWords.repeatLabel(key)).tag(key)
                }
            }
            Button(ProgramSheetState.reserveLabel) { sheet.reserveOnTheTelevision() }
                .disabled(sheet.holdsReservingOnTheTelevision)
        }
    }

    /// 予約先: a choice with both devices free, one fixed line where the other holds the programme or has it
    /// waiting, and nothing in a home with one device.
    @ViewBuilder
    private func destinationRow(_ device: DeviceSlot) -> some View {
        if let free = sheet.destinationChoices {
            Picker(ProgramSheetState.destination, selection: Binding(get: { device }, set: { sheet.choose($0) })) {
                ForEach(free, id: \.self) { Text($0.label).tag($0) }
            }
        } else if sheet.showsTheDestinationAlone {
            LabeledContent(ProgramSheetState.destination, value: device.label)
        }
    }

    /// A device's reservation of this programme, as its section says it (`ProgramSheetState.HeldRow`): the
    /// recorder's, or the television's under the television's name. What went wrong with the television is said
    /// under the button that ran into it, and not at the sheet's foot, which is the recorder's.
    private func heldSection(_ row: ProgramSheetState.HeldRow, _ reservation: Reservation) -> some View {
        Section(row.heading) {
            if let quality = row.quality { LabeledContent(SheetWords.quality, value: quality) }
            LabeledContent(SheetWords.repeating, value: row.repeating)
            if let disk = row.disk { LabeledContent(SheetWords.disk, value: disk) }
            if row.recording { Text(SheetWords.recordingLine).foregroundStyle(.red) }
            if row.offersChanging {
                Button(ProgramSheetState.changeLabel) { sheet.change(reservation) }
                    .disabled(row.changingHeld)
            }
            Button(SheetWords.deleteReservationLabel, role: .destructive) { sheet.delete(reservation) }
                .disabled(row.deletingHeld)
            if let problem = row.problem {
                Text(problem).foregroundStyle(.red).font(.callout)
            }
        }
    }

    /// A reservation made while its device could not be reached (`ProgramSheetState.WaitingRow`): what was asked
    /// for, since the device has not made anything of it yet, and what the device said if it refused.
    private func waitingSection(_ row: ProgramSheetState.WaitingRow, _ waiting: PendingReservation) -> some View {
        Section(row.heading) {
            if let quality = row.quality { LabeledContent(SheetWords.quality, value: quality) }
            if let repeating = row.repeating { LabeledContent(SheetWords.repeating, value: repeating) }
            if let disk = row.disk { LabeledContent(SheetWords.disk, value: disk) }
            waitingButtons(row, waiting)
        }
    }

    /// What a waiting row says of its sending -- what the device said as it refused it, or when it goes -- and its
    /// buttons: もう一度送る once it was refused, and its delete. A viewing reservation's, in the place of 視聴予約する,
    /// says the same.
    @ViewBuilder
    private func waitingButtons(_ row: ProgramSheetState.WaitingRow, _ waiting: PendingReservation) -> some View {
        if let refusal = row.refusal {
            Text(refusal).foregroundStyle(.red).font(.callout)
        } else {
            Text(row.notYet)
                .foregroundStyle(.secondary)
                .font(.callout)
        }
        if row.offersSendingAgain {
            Button(ProgramSheetState.sendAgainLabel) { sheet.sendAgain(waiting) }
                .disabled(row.sendingAgainHeld)
        }
        Button(ProgramSheetState.deleteWaitingLabel, role: .destructive) { sheet.deleteWaiting(waiting) }
            .disabled(row.deletingHeld)
    }

    /// What the recorder answers when asked what a new reservation would clash with (`ProgramSheetState.ClashRow`).
    @ViewBuilder
    private var conflictRow: some View {
        if let clash = sheet.clashRow {
            if clash.checking {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(ProgramSheetState.checkingLine).foregroundStyle(.secondary)
                }
            } else if let line = clash.line {
                if !clash.clashes {
                    Label(line, systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(line, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Color.legibleOrange)
                            .font(.callout)
                        // By place: two with the same start and title are two rows.
                        ForEach(Array(clash.others.enumerated()), id: \.offset) { _, other in
                            Text(other)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}
