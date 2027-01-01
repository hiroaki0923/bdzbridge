import RecBridgeModel
import RecorderKit
import SwiftUI

/// One box that searches the three lists the app holds: programmes still to come, what is set to record,
/// and what is already recorded. The guide's can be narrowed to a genre, or listed by one alone. The guide half reads
/// the on-device cache, so it works away from home; the other two read what the recorder has said, which needs it to
/// be reachable -- and, of what is set to record, what the television has said as well.
struct SearchScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var search: SearchState
    /// The programme, the reservation or the recording open, made here as its row is tapped and handed to its sheet
    /// or to the one column (`OpenRow`).
    @State private var row = OpenRow<Opened>()

    /// What a result opens: the state of a programme's, a reservation's or a recording's sheet.
    enum Opened: RowSheetState {
        case program(ProgramSheetState)
        case reservation(ReservationSheetState)
        case title(TitleSheetState)

        /// The state's own, each being one opening of one row. Nonisolated, as `Identifiable` asks of it: it reads
        /// nothing that changes.
        nonisolated var id: ObjectIdentifier {
            switch self {
            case .program(let sheet): sheet.id
            case .reservation(let sheet): sheet.id
            case .title(let sheet): sheet.id
            }
        }

        var requestOut: Bool {
            switch self {
            case .program(let sheet): sheet.requestOut
            case .reservation(let sheet): sheet.requestOut
            case .title(let sheet): sheet.requestOut
            }
        }

        var hasSomethingToSay: Bool {
            switch self {
            case .program(let sheet): sheet.hasSomethingToSay
            case .reservation(let sheet): sheet.hasSomethingToSay
            case .title(let sheet): sheet.hasSomethingToSay
            }
        }
    }

    init(model: AppModel) {
        _search = State(initialValue: SearchState(model: model))
    }

    var body: some View {
        @Bindable var search = search
        NavigationStack {
            Group {
                switch search.shows {
                case .invitation:
                    ContentUnavailableView {
                        Label(search.invitation.title, systemImage: "magnifyingglass")
                    } description: {
                        Text(search.invitation.detail ?? "")
                    }
                case .scopeExplained:
                    ContentUnavailableView {
                        Label(search.scopeExplained.title, systemImage: "magnifyingglass")
                    } description: {
                        Text(search.scopeExplained.detail ?? "")
                    }
                case .waiting:
                    ProgressView().controlSize(.large)
                case .nothingFound:
                    if let said = search.nothingFoundInTheGenre {
                        ContentUnavailableView {
                            Label(said.title, systemImage: "magnifyingglass")
                        } description: {
                            Text(said.detail ?? "")
                        }
                    } else {
                        ContentUnavailableView.search(text: search.query)
                    }
                case .results:
                    results
                }
            }
            // Over whatever the screen shows, so that a genre can be picked before anything is typed, and with the
            // field in use, which takes the navigation bar's own buttons away. On the results' side of the column and
            // under the strip, which is put on after it.
            .safeAreaInset(edge: .top, spacing: 0) { if search.offersGenres { genreBar } }
            // On the results' side of the column, whatever the screen shows.
            .remoteButton()
            // The strip, where the width has it above the results alone (`recorderActivity(_:inColumn:)`).
            .recorderActivity(.onTheListsSide, inColumn: inColumn)
            // On a regular width a result opens beside the results, under the bar, rather than over them: in the
            // one column, whichever kind it is.
            .inspectorColumn(row, inColumn: inColumn) { opened in
                switch opened {
                case .program(let sheet): ProgramColumn(sheet: sheet, close: row.close)
                case .reservation(let sheet): ReservationColumn(sheet: sheet, close: row.close)
                case .title(let sheet): TitleColumn(sheet: sheet, close: row.close)
                }
            }
            // And where the width has it above the two.
            .recorderActivity(.outsideTheColumn, inColumn: inColumn)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(SearchState.title).font(.subheadline.weight(.semibold))
                        if let line = search.countLine {
                            Text(line).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .searchable(text: $search.query, isPresented: $search.searching, placement: fieldPlacement,
                        prompt: search.scope.prompt)
            // Offered as soon as the field is tapped, before anything is typed, which is what the screen says
            // until then; left to the system, they would wait for the first letter.
            .searchScopes($search.scope, activation: .onSearchPresentation) {
                ForEach(SearchState.Scope.allCases) { Text($0.label).tag($0) }
            }
            // Cancelled whenever what is asked changes, so the model's wait is the debounce.
            .task(id: search.guideRequest) { await search.searchTheGuide() }
            .task(id: search.genresWanted) { await search.readTheGenres() }
            .task(id: search.listsWanted) { await search.readTheRecordersList() }
            .task(id: search.scope) { await search.readTheTelevisionsList() }
            .sheet(item: row.sheetShown(inColumn: inColumn)) { opened in
                switch opened {
                case .program(let sheet): ProgramSheet(sheet: sheet)
                case .reservation(let sheet): ReservationSheet(sheet: sheet)
                case .title(let sheet): TitleSheet(sheet: sheet)
                }
            }
            .onChange(of: search.query) { closeOffTheResults() }
            .onChange(of: search.scope) { closeOffTheResults() }
            .onChange(of: search.genre) { closeOffTheResults() }
        }
    }

    /// The guide's genre, as a bar over the content: its name, which says that it is the guide's, and the menu, which
    /// says what is picked.
    private var genreBar: some View {
        @Bindable var search = search
        return HStack(spacing: 10) {
            Text(SearchState.genreHeading)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                // Read with the menu, as its name.
                .accessibilityHidden(true)
            Menu {
                Picker(SearchState.genreHeading, selection: $search.genre) {
                    ForEach(search.genreChoices) { Text($0.label).tag($0.genre) }
                }
            } label: {
                Label(search.genreSaid, systemImage: search.narrowedToAGenre
                    ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .font(.subheadline)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .accessibilityLabel(SearchState.genreHeading)
            .accessibilityValue(search.genreSaid)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    /// Where the field goes: where the system puts it, except on an iPad's regular width under iPadOS 26. There the
    /// system puts it at the end of the bar, where the scopes asked for on the field's tap never show, nor after the
    /// first letter; in a row of its own under the bar they show on the tap. iPadOS 27 shows them at the end of the
    /// bar.
    private var fieldPlacement: SearchFieldPlacement {
        if #available(iOS 27, *) { return .automatic }
        if #available(iOS 26, *), sizeClass == .regular { return .navigationBarDrawer }
        return .automatic
    }

    /// Whether a result opens beside the results, in the system's inspector, rather than in a sheet over them: on a
    /// regular width, an iPad's. Never on an iPhone, which keeps the sheets it has always had.
    private var inColumn: Bool { sizeClass == .regular }

    /// The result each list marks as the one in the column, by what tells that list's rows apart. None in a sheet,
    /// which covers the results.
    private var markedProgram: GuideProgramRow.ID? {
        guard inColumn, case .program(let sheet)? = row.opened else { return nil }
        return sheet.program.id
    }

    private var markedReservation: RowKey? {
        guard inColumn, case .reservation(let sheet)? = row.opened else { return nil }
        return sheet.reservation.listKey
    }

    private var markedTitle: RowKey? {
        guard inColumn, case .title(let sheet)? = row.opened else { return nil }
        return sheet.title.listKey
    }

    /// Other words, another scope or another genre take what the column shows off the results beside it, and the
    /// column goes too, unless a request of its own is out. A sheet covers the results and stays.
    private func closeOffTheResults() {
        if inColumn { row.closeUnlessAsking() }
    }

    @ViewBuilder
    private var results: some View {
        switch search.scope {
        case .guide:
            List {
                if let more = search.moreLine {
                    Text(more).font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(search.guide.hits) { hit in
                    let program = hit.program
                    Button { row.open { .program(ProgramSheetState(program: program, model: model)) } } label: {
                        ProgramRowView(program: program, logo: model.logo(for: program),
                                       reservation: model.reservation(for: program),
                                       pending: model.pending(for: program), snippet: hit.snippet, dated: true)
                            .rowHitArea()
                    }
                    .buttonStyle(.plain)
                    .markedOpen(markedProgram == program.id)
                }
                // The end of a genre's list, while there is more of it: the next page is asked for as this comes into
                // view, and again after a page that left it there.
                if let next = search.nextPage {
                    ProgressView()
                        .id(next)
                        .accessibilityIdentifier("search-reading-on")
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                        .task(id: next) { await search.readOn() }
                }
            }
            .listStyle(.plain)
        case .reservations:
            List(search.reservations, id: \.listKey) { reservation in
                Button {
                    row.open { .reservation(ReservationSheetState(reservation: reservation, model: model)) }
                } label: {
                    ReservationRowView(row: model.listRow(for: reservation, dated: true))
                        .rowHitArea()
                }
                .buttonStyle(.plain)
                .markedOpen(markedReservation == reservation.listKey)
            }
            .listStyle(.plain)
        case .recordings:
            List(search.recordings, id: \.listKey) { title in
                Button { row.open { .title(TitleSheetState(title: title, model: model)) } } label: {
                    TitleRowView(row: model.listRow(for: title))
                        .rowHitArea()
                }
                .buttonStyle(.plain)
                .markedOpen(markedTitle == title.listKey)
            }
            .listStyle(.plain)
        }
    }
}
