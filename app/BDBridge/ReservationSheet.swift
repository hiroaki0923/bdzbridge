import RecBridgeModel
import RecorderKit
import SwiftUI

/// One reservation as the device that holds it has it -- the recorder, or the television -- with the way to
/// change it and to undo it. What the sheet holds, offers, holds back and says, and what each press does, are
/// the model's (`ReservationSheetState`): this lays it out, in a sheet over the screen or, on an iPad, in a column
/// beside the list it was opened from (`ReservationColumn`), the same rows over the same state either way
/// (`ReservationDetails`).
struct ReservationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: ReservationSheetState

    /// The sheet of a state the screen that opened it made and keeps: the reservations' and the search's. A
    /// presented sheet is made afresh for each state it is handed, so the one kept here is always the one handed in.
    init(sheet: ReservationSheetState) {
        _sheet = State(initialValue: sheet)
    }

    /// A sheet that makes its own state as it opens and lets it go as it closes, for one opened over another sheet
    /// that keeps nothing of it once it has gone: a programme's, to change its reservation.
    init(reservation: Reservation, model: AppModel) {
        self.init(sheet: ReservationSheetState(reservation: reservation, model: model))
    }

    var body: some View {
        NavigationStack {
            ReservationDetails(sheet: sheet)
                .navigationTitle(sheet.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { SheetCloseButton().disabled(sheet.requestLine != nil) }
                .onChange(of: sheet.done) { if $1 { dismiss() } }
        }
    }
}

/// The reservation in the inspector beside the list it was opened from, on a regular width, an iPad's, under a row
/// with its title and its close (`columnTitle`). It closes wherever the sheet closes itself (`done`): after a delete
/// or a change, after the report of one that failed, and with the lists of the device that holds it.
struct ReservationColumn: View {
    let sheet: ReservationSheetState
    /// What the close does: an inspector is closed by its binding, not by the system's dismiss.
    let close: () -> Void

    var body: some View {
        ReservationDetails(sheet: sheet)
            .columnTitle(sheet.title, held: sheet.requestLine != nil, close: close)
            .onChange(of: sheet.done) { if $1 { close() } }
    }
}

/// What the screen that keeps a reservation open reads of it (`OpenRow`): the change or the delete it sent, and its
/// one question or report.
extension ReservationSheetState: RowSheetState {
    var requestOut: Bool { requestLine != nil }
    var hasSomethingToSay: Bool { ask != nil }
}

/// The reservation's rows and what they do, in the sheet and in the column alike. A reservation made by its times
/// that can still be changed has its start and its end as pickers.
private struct ReservationDetails: View {
    @Environment(AppModel.self) private var model
    let sheet: ReservationSheetState

    private var reservation: Reservation { sheet.reservation }

    var body: some View {
        // Drawn again as each minute begins: a start that passes while the sheet is open turns the line under the
        // pickers red and takes the change's button away. The whole list is inside, since a section cannot be, and
        // for every reservation, so that the list stays the same one whether there are pickers or not.
        TimelineView(.everyMinute) { timeline in
            rows(now: timeline.date)
        }
        .disabled(sheet.requestLine != nil)
        .interactiveDismissDisabled(sheet.requestLine != nil)
        .task { await sheet.opened() }
        // One alert, because two on the same view is not something SwiftUI promises to honour, and asking and
        // reporting never happen at once. The red line further up the sheet was missed.
        .asks(sheet.asked, act: sheet.act(on:), closed: sheet.askClosed)
    }

    private func rows(now: Date) -> some View {
        List {
            // A television is never woken, so the recorder's waking is nothing to a row of its own.
            if !sheet.onTelevision { WakingSection() }
            Section {
                Text(reservation.title).font(.headline)
                LabeledContent(SheetWords.station, value: model.channelName(for: reservation))
                if let times = sheet.times {
                    timesRows(times, now: now)
                } else {
                    LabeledContent(SheetWords.starts, value: Format.dateTime.string(from: reservation.start))
                    LabeledContent(SheetWords.length, value: Format.duration(reservation.durationSec))
                }
                // A viewing reservation records nothing: its title says what it is, and nothing of how it records.
                if let how = sheet.howItRecords { howItRecordsRows(how) }
            }

            if reservation.recording || reservation.conflict || reservation.createdByRecorder {
                Section {
                    if reservation.recording { Text(SheetWords.recordingLine).foregroundStyle(.red) }
                    if reservation.conflict { conflictRow }
                    if reservation.createdByRecorder {
                        Text(RecorderDriver.madeByItself)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let program = sheet.program, !program.summary.isEmpty {
                Section(SheetWords.summaryHeading) { Text(program.summary) }
            }
            if let program = sheet.program, !program.extended.isEmpty {
                Section(SheetWords.detailsHeading) { Text(program.extended) }
            }

            if let requestLine = sheet.requestLine {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(requestLine).font(.callout)
                    }
                }
            }

            if sheet.changed(now: now) {
                Section {
                    Button(sheet.changeLabel) { sheet.sendTheChange() }
                        .disabled(sheet.holdsItsButtons)
                } footer: {
                    Text(sheet.changeFooter)
                }
            }

            Section {
                Button(sheet.deleteLabel, role: .destructive) { sheet.delete() }
                    .disabled(sheet.holdsItsButtons)
            }

            if let problem = model.problem(for: reservation.device) {
                Section { Text(problem.asABody).foregroundStyle(.red).font(.callout) }
            }
        }
    }

    /// The start and the end of a reservation made by its times, as the sheet that reserves by time has them
    /// (`ByTimeSheet`): in Japan's time wherever the phone is, with the line that says how long it is, or why the
    /// times picked cannot be sent.
    @ViewBuilder
    private func timesRows(_ times: PickedTimes, now: Date) -> some View {
        // From the start itself where it has passed: a picker shows a time before its range as the range's first,
        // which would be another minute than the one the reservation has.
        DatePicker(ByTimeWords.starts,
                   selection: Binding(get: { sheet.times?.start ?? times.start }, set: { sheet.choose(start: $0) }),
                   in: min(times.start, PickedTimes.earliestStart())...,
                   displayedComponents: [.date, .hourAndMinute])
            .environment(\.timeZone, RecorderTime.timeZone)
            .accessibilityIdentifier("reservation-start")
        DatePicker(ByTimeWords.ends,
                   selection: Binding(get: { sheet.times?.end ?? times.end }, set: { sheet.choose(end: $0) }),
                   displayedComponents: .hourAndMinute)
            .environment(\.timeZone, RecorderTime.timeZone)
            .accessibilityIdentifier("reservation-end")
        if let line = sheet.timesLine(now: now) {
            Text(line.says)
                .font(.callout)
                .foregroundStyle(line.warning ? Color.red : Color.secondary)
        }
    }

    /// What the sheet says of how it records (`ReservationSheetState.HowItRecords`): the mode and the repeat as
    /// values once nothing of them can be changed, and otherwise pickers over what they can be changed to, the mode
    /// a value where none is offered; the disk; and, of the recorder's alone, whether it follows its programme, who
    /// made it and how large it will be.
    @ViewBuilder
    private func howItRecordsRows(_ how: ReservationSheetState.HowItRecords) -> some View {
        @Bindable var sheet = sheet
        if how.settled {
            if let quality = how.quality { LabeledContent(SheetWords.quality, value: quality) }
            LabeledContent(SheetWords.repeating, value: how.repeating)
        } else {
            if !how.qualities.isEmpty {
                Picker(SheetWords.quality, selection: $sheet.quality) {
                    ForEach(how.qualities, id: \.self) { code in
                        Text(SheetWords.qualityLabel(code)).tag(code)
                    }
                }
            } else if let quality = how.quality {
                LabeledContent(SheetWords.quality, value: quality)
            }
            Picker(SheetWords.repeating, selection: $sheet.repeating) {
                ForEach(how.repeats, id: \.self) { key in
                    Text(SheetWords.repeatLabel(key)).tag(key)
                }
            }
        }
        DiskRowView(row: how.disk) { sheet.pick(disk: $0) }
        if let follows = how.follows { LabeledContent(ReservationSheetState.followsLabel, value: follows) }
        if let madeBy = how.madeBy { LabeledContent(ReservationSheetState.madeByLabel, value: madeBy) }
        if let size = how.size { LabeledContent(ReservationSheetState.sizeLabel, value: size) }
    }

    /// The recorder's 重複, and the reservations at the same hours.
    private var conflictRow: some View {
        let others = sheet.overlapping
        return VStack(alignment: .leading, spacing: 4) {
            Text(ReservationSheetState.clashLine).foregroundStyle(Color.legibleOrange)
            if others.isEmpty {
                Text(ReservationSheetState.noneOverlapping)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(ReservationSheetState.overlappingHeading).font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(others) { other in
                    Text(other.line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .rowLinesInFull()
    }
}
