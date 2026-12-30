import RecBridgeModel
import RecorderKit
import SwiftUI

/// 時刻を指定して予約: a station recorded from one time to another, with no programme of the guide behind it. What the
/// sheet holds, offers, holds back and says, and what each press does, are the model's (`ByTimeSheetState`): this lays
/// it out, in a sheet over the screen on an iPhone and an iPad alike, since no row of a list opens it for a column to
/// stand beside.
struct ByTimeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: ByTimeSheetState

    /// The sheet of a state the screen that opened it made and keeps: the reservations' and the guide's.
    init(sheet: ByTimeSheetState) {
        _sheet = State(initialValue: sheet)
    }

    var body: some View {
        NavigationStack {
            List {
                WakingSection()
                if let needsTheGuide = sheet.needsTheGuide {
                    Section { Text(needsTheGuide) }
                } else {
                    stationSection
                    timesSection
                    recordingSection
                    if let requestLine = sheet.requestLine {
                        Section {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(requestLine).font(.callout)
                            }
                        }
                    }
                    reserveSection
                }
            }
            .disabled(sheet.requestLine != nil)
            .navigationTitle(ByTimeWords.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { SheetCloseButton().disabled(sheet.holdsTheSheet) }
            .interactiveDismissDisabled(sheet.holdsTheSheet)
            .task(id: sheet.source) { await sheet.load() }
            .onChange(of: sheet.done) { if $1 { dismiss() } }
            .asks(sheet.asked, act: sheet.act(on:), close: sheet.close(_:), closed: sheet.askClosed)
        }
    }

    /// Where it goes and what it records: the device, as the programme's sheet has it, the type and the station.
    private var stationSection: some View {
        Section {
            if let devices = sheet.destinationChoices, let device = sheet.device {
                Picker(ByTimeWords.destination, selection: Binding(get: { device }, set: { sheet.choose($0) })) {
                    ForEach(devices, id: \.self) { Text($0.label).tag($0) }
                }
                .accessibilityIdentifier("by-time-destination")
            } else if let alone = sheet.destinationAlone {
                LabeledContent(ByTimeWords.destination, value: alone)
            }
            Picker(ByTimeWords.broadcasting,
                   selection: Binding(get: { sheet.broadcasting }, set: { sheet.choose(broadcasting: $0) })) {
                ForEach(sheet.types, id: \.self) { type in
                    Text(Codes.broadcastingLabel[type] ?? type).tag(type)
                }
            }
            .accessibilityIdentifier("by-time-broadcasting")
            if let station = sheet.station {
                Picker(ByTimeWords.station,
                       selection: Binding(get: { station.serviceID }, set: { sheet.choose(station: $0) })) {
                    ForEach(sheet.stations) { Text($0.name).tag($0.serviceID) }
                }
                .accessibilityIdentifier("by-time-station")
            } else if let says = sheet.stationsSay {
                Text(says).foregroundStyle(.secondary)
            }
        } footer: {
            if let note = sheet.subscriptionNote { Text(note) }
        }
    }

    /// From when until when, in Japan's time wherever the phone is, as the broadcasts are. The end is a time of day
    /// alone: which day it is on follows from the start, and the line under them says when that is the next.
    private var timesSection: some View {
        Section {
            // From the start itself where it has passed: a picker shows a time before its range as the range's first,
            // which would be another minute than the line under it says has passed.
            DatePicker(ByTimeWords.starts,
                       selection: Binding(get: { sheet.start }, set: { sheet.choose(start: $0) }),
                       in: min(sheet.start, ByTimeSheetState.earliestStart())...,
                       displayedComponents: [.date, .hourAndMinute])
                .accessibilityIdentifier("by-time-start")
            DatePicker(ByTimeWords.ends,
                       selection: Binding(get: { sheet.end }, set: { sheet.choose(end: $0) }),
                       displayedComponents: .hourAndMinute)
                .accessibilityIdentifier("by-time-end")
            // Drawn again as each minute begins, as the button is (`reserveSection`): a start is a whole minute, and
            // passes with one.
            TimelineView(.everyMinute) { timeline in
                let line = sheet.timesLine(now: timeline.date)
                Text(line.says)
                    .font(.callout)
                    .foregroundStyle(line.warning ? Color.red : Color.secondary)
            }
        }
        .environment(\.timeZone, RecorderTime.timeZone)
    }

    /// How it records: the repeats of the start, and the device's modes and disks.
    private var recordingSection: some View {
        @Bindable var sheet = sheet
        return Section {
            Picker(SheetWords.repeating, selection: $sheet.repeating) {
                ForEach(sheet.repeatOptions, id: \.self) { key in
                    Text(SheetWords.repeatLabel(key)).tag(key)
                }
            }
            .accessibilityIdentifier("by-time-repeat")
            if !sheet.qualities.isEmpty {
                Picker(SheetWords.quality, selection: $sheet.quality) {
                    ForEach(sheet.qualities, id: \.self) { code in
                        Text(SheetWords.qualityLabel(code)).tag(code)
                    }
                }
            } else if let quality = sheet.qualityAlone {
                LabeledContent(SheetWords.quality, value: quality)
            }
            if let disk = sheet.disk {
                DiskRowView(row: disk) { sheet.chosenDisk = $0 }
            }
        }
    }

    /// 予約する, held from the minute the start passes with nobody touching the sheet.
    private var reserveSection: some View {
        Section {
            TimelineView(.everyMinute) { timeline in
                Button(ByTimeWords.reserveLabel) { sheet.reserve() }
                    .disabled(sheet.holdsReserving(now: timeline.date))
                    .accessibilityIdentifier("by-time-reserve")
            }
        }
    }
}

/// The button to `ByTimeSheet` under what a guide with nothing to show says, where the model offers it there
/// (`AppModel.emptyGuideOffer`) and the view it is in was given the way to open it. The sheet belongs to the screen:
/// a guide that comes in takes that view away, and a sheet hung on it would close with it.
struct ReserveByTimeOffer: View {
    @Environment(AppModel.self) private var model
    let open: (() -> Void)?

    var body: some View {
        if let open, model.emptyGuideOffer == .reserveByTime {
            Button(AppModel.Offer.reserveByTime.label, action: open)
        }
    }
}
