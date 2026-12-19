import Foundation

/// The television switched to the station of a programme of the guide that is on the air, for the programme's
/// sheet (テレビで見る): the station's uri, as the television's own list of its kind of broadcast gives it, sent by
/// the request that plays a recording, through the steps of anything shown on the television (`show`). A real one
/// took a station's uri so whatever it showed, a recording under way among it, and stayed dark in standby
/// (`docs/bravia-api.md`, 局の切り替えと録画の再生).
///
/// Nothing is read back once the request is taken: what the television shows then is on its screen, where the
/// reader is looking.
extension TVDriver {
    /// The line on screen while the television is switched to a station: it says which device, beside the
    /// recorder's own. While the television is switched on for it, once the reader has said yes, the line is the
    /// one of switching it on (`switchingOnLine`).
    public static let tuningLine = "テレビのチャンネルを切り替え中"

    /// Said where the television's list of the programme's kind of broadcast has no station with its service id,
    /// or the kind is none the tables know. Not that the television cannot receive it: all that is known is that
    /// its list has no such station, as a reservation's round says of one (`ScalarClient.stationNotListed`).
    public nonisolated static let stationNotListed = "テレビのチャンネル一覧にこの局が見つからないため、切り替えていません。"
    /// Said of a programme that is not on the air, not begun or over: switched to, the station would show another.
    public nonisolated static let notOnAir = "この番組は放送中ではないため、切り替えていません。"

    /// Why the television cannot be switched to `program` now, or nil when it can: it is not on the air at `now`,
    /// by the rule the guide marks one on the air by (`GuideProgramRow.isOnAir(at:)`). For the doors below, and for
    /// the sheet, which offers テレビで見る by this very rule.
    public nonisolated static func whyNot(tuningTo program: GuideProgramRow, now: Date = Date()) -> String? {
        program.isOnAir(at: now) ? nil : notOnAir
    }

    /// Switches the television to the station of `program`, for the programme's sheet. What it came to, for the
    /// sheet to say or to ask on: taken (`Pressed.pressed`); a television in standby, sent nothing, for the sheet
    /// to ask whether to switch it on and to call `switchOnAndTune` on a yes (`Pressed.inStandby`); or not done,
    /// and why.
    ///
    /// Turned away at the door with nothing sent, no line put up and the line left, the result saying why: the link
    /// gone, a programme not on the air (`whyNot(tuningTo:)`), a television that cannot be asked. Then by the steps
    /// of anything shown on the television (`show`), under a line of its own. Before the request the station is
    /// found (`station(of:on:)`), and one the television does not list is sent nothing.
    public func tune(to program: GuideProgramRow) async -> Pressed {
        guard let link else { return .notDone(Self.notConnected) }
        if let why = Self.whyNot(tuningTo: program) { return .notDone(why) }
        guard canBeAsked(on: link) else { return .notDone(whyCannotBeAsked) }
        return await show(under: Self.tuningLine, switchingOn: false, on: link,
                          find: { try await self.station(of: program, on: $0) }, taken: {}).pressed
    }

    /// Switches the television on and to the station of `program`, for the sheet to call once the reader has said
    /// yes to switching it on: as `tune`, under the line of switching on, its power read first whatever was known
    /// of it, and one in standby sent its power key once the station has been found, and the request once it has
    /// said it is on (`show`). A television that lists no power key is sent nothing, and that is said
    /// (`cannotSwitchOn`). Nothing but this switches a television on to switch it to a station: never `tune`.
    public func switchOnAndTune(to program: GuideProgramRow) async -> Pressed {
        guard let link else { return .notDone(Self.notConnected) }
        if let why = Self.whyNot(tuningTo: program) { return .notDone(why) }
        guard listsAPowerKey else { return .notDone(Self.cannotSwitchOn) }
        guard canBeAsked(on: link) else { return .notDone(whyCannotBeAsked) }
        return await show(under: Self.switchingOnLine, switchingOn: true, on: link,
                          find: { try await self.station(of: program, on: $0) }, taken: {}).pressed
    }

    /// The station of `program` as the television lists it now, to be switched to by its uri as listed: found in
    /// the list of the programme's kind of broadcast, read whole (`ScalarClient.stations(of:)`), by the programme's
    /// service id. A page that fails fails the read, and is said as any read's failure: a list cut short would say
    /// of a station after the cut that the television does not have it. Unlike a reservation's round, which takes
    /// the television's own error on the first page for a kind it has no stations of, nothing here is passed over:
    /// there is one station to find, and a failure is said rather than taken for its absence. A station not
    /// listed, or a kind the tables do not know, is the result, with nothing sent (`stationNotListed`).
    private func station(of program: GuideProgramRow, on client: ScalarClient) async throws -> Showing {
        let notListed = Showing.notSent((.notDone(Self.stationNotListed), false))
        guard let type = Codes.broadcasting[program.broadcasting] else { return notListed }
        let found = try await client.stations(of: type).first { $0.serviceID == program.serviceID }
        return found.map { .uri($0.uri) } ?? notListed
    }
}
