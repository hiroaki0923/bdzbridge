import RecBridgeModel
import SwiftUI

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
        .accessibilityLabel(SheetWords.close)
        .accessibilityIdentifier("sheet-close")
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
