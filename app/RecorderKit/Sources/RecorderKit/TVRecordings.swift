import Foundation

/// What has become of a television's recording the app holds, in the list just read from it
/// (`Array.tvTarget(of:)`).
public enum TitleFoundAgain: Equatable, Sendable {
    /// It is there: the row just read, which is what a write goes by.
    case found(RecordedTitle)
    /// The television does not list it. Not that it has gone: a list can lack what the disk holds, as one does for a
    /// minute or two after a restart.
    case notListed
    /// The uri is listed, and names another recording.
    case changed
}

public extension Array where Element == RecordedTitle {
    /// What has become of `wanted`, in this list just read from a television. Its uri alone does not say: that one
    /// goes on naming the recording it named through a restart, a disk swapped, or a delete and a new recording has
    /// not been measured, and a write by a uri that names another would protect or delete that one. So the row
    /// under it has to have the start and the title held as well, as a television's reservation is held to its
    /// programme (`tvTarget(of:)` of a reservation). Anything else may change: a row's flags, its size, its length.
    func tvTarget(of wanted: RecordedTitle) -> TitleFoundAgain {
        guard let row = first(where: { $0.id == wanted.id }) else { return .notListed }
        return row.start == wanted.start && row.title == wanted.title ? .found(row) : .changed
    }
}

extension RecordedTitle {
    /// A size in bytes as megabytes the way 1.5 writes `sizeMB`, a megabyte being 1,048,576 bytes and the figure
    /// rounded (654,213,120 bytes were 624): nil for none, and for -1.
    static func megabytes(_ bytes: Int?) -> Int? {
        guard let bytes, bytes >= 0 else { return nil }
        return Int((Double(bytes) / 1_048_576).rounded())
    }

    /// The recorder's code for the genre a television wrote on a recording. A television writes 100 and ARIB's
    /// first level of the genre, nought to fifteen, and no second level: one number for each first level among
    /// the programme's genres, in their order, as a set of 2022 wrote them beside the same programmes in a
    /// recorder's guide, and a set of 2026 wrote nothing else. The set of 2022 was also seen to write another
    /// number on a recording for a while, well after it had ended, one the guide had not for the programme;
    /// Sony's own app showed the genre the same way, so what the television says is what is read. The code is
    /// that first level with the second level that is none of its others, fifteen. Any other number is no genre:
    /// a recorder's own code, which a television's was once taken for, would read as a film from 100 to 111.
    static func genreCode(televisionGenre written: Int) -> Int? {
        (100...115).contains(written) ? (written - 100) * 16 + 15 : nil
    }

    /// A row of a television's list (`ScalarClient.recordings`), by what was measured of version 1.5: the uri, its
    /// name for the recording, as the id; the start with its offset written `+0900`; the length in `duration`; the
    /// size in `sizeMB`, since `fileSizeByte` is -1 on a large one; and `isProtected`, `isAlreadyPlayed` and
    /// `recordingInfo.isRecording` as the strings `true` and `false`. There is no `eventId`, no service id and no
    /// mode, and a resume point has not been seen.
    ///
    /// A television may write -1 for a size it does not say, one of them writing it in `sizeMB` and `fileSizeByte`
    /// alike on every recording. A figure below nought is no size: `sizeMB` is passed over for `fileSizeByte`, and
    /// with neither the row has none.
    ///
    /// A row being recorded says nought for its length and its size, which do not grow until it ends: its size is
    /// none, and its length is not to be said (`lengthKnown`). The text may be absent, or there and empty, which is
    /// none either way. The genre is the first of `broadcastGenreInfo` (`genreCode(televisionGenre:)`).
    ///
    /// Nil without a uri, or a start that reads as a time, so that such a row is left out, as a recorder's is,
    /// rather than the whole list refused for it.
    ///
    /// A row of 1.2 or 1.0, which an older television lists, has the length at the top, the two flags as booleans,
    /// and its size in bytes alone, which is -1 for a recording past what a 32-bit number holds: no size then.
    /// It says nothing of a recording under way, nor its text or its genre.
    init?(televisionRow row: [String: ScalarValue], of slot: DeviceSlot) {
        guard let uri = row["uri"]?.text, !uri.isEmpty,
              let start = row["startDateTime"]?.text.flatMap(RecorderTime.parse) else { return nil }
        // 1.5 writes the flags as text, 1.2 and 1.0 as booleans.
        func flag(_ value: ScalarValue?) -> Bool {
            if case .bool(let flag)? = value { return flag }
            return value?.text == "true"
        }
        func said(_ value: ScalarValue?) -> String? { value?.text.flatMap { $0.isEmpty ? nil : $0 } }
        let recording = flag(row["recordingInfo"]?["isRecording"])
        var genre: Int?
        if case .list(let genres)? = row["broadcastGenreInfo"], let written = genres.first?["genreId"]?.whole {
            genre = Self.genreCode(televisionGenre: written)
        }
        self.init(id: uri, title: row["title"]?.text ?? "", start: start,
                  durationSec: row["duration"]?["durationSec"]?.whole ?? row["durationSec"]?.whole ?? 0,
                  broadcastingType: 0, serviceID: 0,
                  qualityCode: 0, protected: flag(row["isProtected"]), isNew: !flag(row["isAlreadyPlayed"]),
                  recording: recording, destination: TVDriver.recordsTo,
                  sizeMB: recording ? nil : row["sizeMB"]?.whole.flatMap { $0 >= 0 ? $0 : nil }
                      ?? Self.megabytes(row["fileSizeByte"]?.whole),
                  genreCode: genre, device: slot,
                  channelName: said(row["channelName"]), summary: said(row["description"]?["summary"]),
                  details: said(row["description"]?["detail"]))
    }
}

/// What a read of a television's recordings comes to beside what its disk says it has used. A television's list
/// can lack what its own screen shows: empty for a minute or two after a restart, the disk full all the same, and
/// short of rows for as long as they are not played there. A recording was also seen to leave the list as it
/// was played there, and to be in it again once it was played another time. No other route to the list has
/// been found, so the two figures are all that says so.
public enum TVTitlesAccount: Sendable, Equatable {
    /// Nothing to say: the rows come to what the disk has used, within the margin, or nothing can be compared.
    case addsUp
    /// No rows, and something on the disk: it may be just after a start, and the list is read again for a while
    /// (`TVDriver.waitForTitles`).
    case mayStillBeComing
    /// There is more on the disk than the list holds, and no use waiting: said under the list.
    case someAreMissing
}

/// A television's recordings as a read found them, and what they come to beside its disk.
public struct TVTitles: Sendable, Equatable {
    public var rows: [RecordedTitle]
    public var account: TVTitlesAccount

    public init(rows: [RecordedTitle], account: TVTitlesAccount) {
        self.rows = rows
        self.account = account
    }
}

/// How often a list that may still be coming is read again, and for how long at most (`TVDriver.waitForTitles`),
/// counted from when it was first read so.
public struct TVTitlesWait: Sendable, Equatable {
    public var interval: Duration
    public var limit: TimeInterval

    public init(every interval: Duration, for limit: TimeInterval) {
        self.interval = interval
        self.limit = limit
    }

    /// Every ten seconds for three minutes: a real one's list came back whole within two minutes of a restart.
    public static let afterAStart = TVTitlesWait(every: .seconds(10), for: 180)
}

/// What is asked of a television's recordings: the list with what its disk says, and what it comes to. The steps,
/// and what each says on the host's screen; what the app keeps is handed to it as the read goes through (`keep`),
/// and goes with the host, which is let go of with the link. A recording is played on the television itself, and
/// paused, played on and stopped by the keys of its remote (`press`).
extension TVDriver {
    /// What a television's recordings are filtered by, beside the recorder's disks: it has the one disk.
    public nonisolated static let recordsTo = "TV"
    /// The line on screen while the recordings are read: it says which device, beside the recorder's own.
    public static let titlesLine = "テレビの録画一覧を取得中"
    /// Said on the host's line for as long as a list that may still be coming is waited for.
    public nonisolated static let titlesComingLine = "テレビの録画を読み込んでいます"
    /// Said under the list when there is more on the disk than the list holds (`TVTitlesAccount.someAreMissing`).
    public nonisolated static let titlesMissing = "テレビには、ここに出ていない録画があります。テレビで再生すると出ることがあります"

    /// How far the disk's use may run ahead of the list's rows, in the television's MB, with nothing said: a disk
    /// with nothing on it used about 72, and a real one read 11,715 used against 11,643 listed.
    nonisolated static let titlesMarginMB = 1000

    /// What `rows` come to on `storage`: the rule, for the read and for its tests. The disk's use is its total less
    /// what is free, and the rows' its `sizeMB`. A row being recorded fills the disk while it says nought, so
    /// nothing is compared beside one. Nor beside a row whose size is not known: what the rows come to is then not
    /// known, and saying that some are missing would be a guess. Neither is anything on a disk that has not said its
    /// sizes.
    public nonisolated static func account(of rows: [RecordedTitle], on storage: TVStorage) -> TVTitlesAccount {
        guard !rows.contains(where: { $0.recording || $0.sizeMB == nil }),
              let total = storage.totalMB, let free = storage.freeMB else {
            return .addsUp
        }
        let listed = rows.compactMap(\.sizeMB).reduce(0, +)
        guard total - free - listed > titlesMarginMB else { return .addsUp }
        return rows.isEmpty ? .mayStillBeComing : .someAreMissing
    }

    /// Reads the recordings, as a screen does when it appears, and hands `keep` what it found. Whether they were
    /// read: when they were not, the host's line says why, and what the app holds stays. A television that cannot
    /// be asked is sent nothing and nothing is said of it, as for its reservations.
    public func titles(keep: @MainActor (TVTitles) -> Void) async -> Bool {
        guard let link, canBeAsked(on: link), let read = await readTitles(on: link, underALine: true) else {
            return false
        }
        keep(read)
        return true
    }

    /// What pulling the list down asks for: the list read now, or, when the television cannot be asked, a connect,
    /// the reader having asked for another go. What that connect reaches, the screen reads.
    public func refreshTitles(keep: @MainActor (TVTitles) -> Void) async {
        guard let link else { return }
        guard canBeAsked(on: link) else {
            await link.connect()
            return
        }
        _ = await titles(keep: keep)
    }

    /// Reads a list that may still be coming again, each `titlesWait.interval`, handing `keep` each read, so that
    /// rows that come are shown as they come, until one says something else (`settled`) -- it adds up, or the wait
    /// is over -- or the read cannot be made: the television let go of, not to be asked, or failing, which it says.
    /// Cancelled with the task it runs in, the screen's, in the turn that is, and nothing more is sent. Under no line
    /// of the driver's: what is under way is nothing that holds the television's buttons
    /// (`TVHost.waitingForTitles`).
    public func waitForTitles(keep: @MainActor (TVTitles) -> Void) async {
        while (try? await Task.sleep(for: titlesWait.interval)) != nil {
            guard let link, canBeAsked(on: link), let read = await readTitles(on: link, underALine: false) else {
                return
            }
            keep(read)
            guard read.account == .mayStillBeComing else { return }
        }
    }

    /// One read at a time (`OneRead`): the tab, a pull-down and the wait come together, and whoever asks while a
    /// read is out gets its answer, with no second request sent.
    private func readTitles(on link: DeviceLink, underALine: Bool) async -> TVTitles? {
        await readingTitles.read(joining: .whateverIsOut) {
            await self.readTitlesNow(on: link, underALine: underALine)
        }
    }

    /// The read itself, as one operation through the link (`DeviceLink.run`): the television made sure of first,
    /// the disk read and then its list, and a read that goes through clears the line of what went wrong. How it
    /// failed the link says; what that tells of the registration is kept (`note`). A check that heard something else
    /// than the television saying which it is sends nothing, as for the reservations. What comes back from a
    /// television let go of meanwhile is not handed back, nor said.
    ///
    /// A disk that is not there has no list to read: empty, with nothing to say of it. So too where it went
    /// between the two requests, 41020.
    private func readTitlesNow(on link: DeviceLink, underALine: Bool) async -> TVTitles? {
        let began = link.generation
        let read = await link.run(line: underALine ? Self.titlesLine : nil, evenIfRecent: link.checksAgain,
                                  since: began) { _ -> TVTitles? in
            if let heard = link.heardInstead { throw heard }
            guard self.canBeAsked(on: link), let client = link.client as? ScalarClient else { return nil }
            let storage = try await client.storage()
            guard !link.letGo(since: began) else { return nil }
            self.facts.storage = storage
            // A television that does not say its disk is read as one whose disk is there, and its list taken
            // for all it holds.
            guard storage?.mounted ?? true else { return TVTitles(rows: [], account: self.settled(.addsUp)) }
            do {
                let rows = try await client.recordings()
                return TVTitles(rows: rows,
                                account: self.settled(storage.map { Self.account(of: rows, on: $0) } ?? .addsUp))
            } catch ScalarError.rpc(_, _, 41020, _) {
                self.facts.storage = TVStorage(mounted: false, freeMB: nil, totalMB: nil)
                return TVTitles(rows: [], account: self.settled(.addsUp))
            }
        }
        switch read {
        case .success(let titles):
            return titles
        case .failure(let failure):
            note(failure)
            return nil
        }
    }

    /// `account`, the time the list has been waited for taken into it. A list that adds up puts the wait behind it.
    /// One short of rows with no wait begun is said to be at once. Once a list has been read empty, it may still be
    /// coming, rows having begun to come or not, until `titlesWait.limit` has gone by since it was first read so,
    /// and is short of what the disk holds from then on. So the wait does not begin again each time the screen is
    /// opened, and goes on with what is left of it for one left and come back to. An attach starts it again
    /// (`attach`): the television may be back from a restart.
    private func settled(_ account: TVTitlesAccount, now: Date = Date()) -> TVTitlesAccount {
        guard account != .addsUp else {
            listEmptySince = nil
            return account
        }
        guard account == .mayStillBeComing || listEmptySince != nil else { return account }
        let since = listEmptySince ?? now
        listEmptySince = since
        return now.timeIntervalSince(since) < titlesWait.limit ? .mayStillBeComing : .someAreMissing
    }

    // MARK: - one recording

    /// The lines on screen while a recording is protected, or its protection taken off, and while one is deleted:
    /// they say which device, beside the recorder's own.
    public static let protectingTitleLine = "テレビの録画を保護中"
    public static let unprotectingTitleLine = "テレビの録画の保護を解除中"
    public static let deletingTitleLine = "テレビの録画を削除中"

    /// Said when a recording to write to is not in the list just read. Not that it was deleted: all that is seen is
    /// that the television lists nothing under its uri, and a list can lack what the disk holds.
    public static let titleNotInList = "この録画はテレビの録画一覧に見つかりませんでした。一覧を更新しました"
    /// Said when its uri is listed and is no longer the recording held (`TitleFoundAgain.changed`).
    public static let titleChanged = "テレビ側で録画が変わっていました。一覧を更新したので、もう一度お試しください"
    /// Said where a recording that is not this television's -- a recorder's, or another television's -- was handed
    /// to it to protect, delete or play: nothing was sent, as the recorder says of one that is not its own
    /// (`RecorderDriver.notTheRecordersRecording`). No screen hands one over.
    public nonisolated static let notTheTelevisionsRecording = "この録画はテレビの録画ではないため、テレビには何も送っていません。"

    /// Said of a recording still being recorded: nothing has been measured of a write to one, and its row says
    /// nothing of it until the list is read after it ends.
    public nonisolated static let stillRecording = RecorderDriver.recordingOnTheUSBDisk

    /// Why a recording cannot be changed now, or nil when it can: it is being recorded. For the doors below and for
    /// the screens, which offer no write the door would turn away.
    public nonisolated static func whyNot(altering title: RecordedTitle) -> String? {
        title.recording ? stillRecording : nil
    }

    /// Why a recording cannot be deleted now, or nil when it can: what stands in the way of changing it, and then
    /// its protection, which the television refuses to delete past, in the sentence the screens know a protected
    /// row by. For the doors and the screens, of the row as it is held, and of the row as it is listed now, once
    /// the door has been passed (`written`).
    public nonisolated static func whyNot(deleting title: RecordedTitle) -> String? {
        whyNot(altering: title) ?? (title.protected ? RecorderDriver.protectedCannotBeDeleted : nil)
    }

    /// Why a run does not send a recording to be protected, or to have its protection taken off: it is being
    /// recorded, or it is already the way it should be, in the sentences a recorder's is said in.
    public nonisolated static func whyNot(protecting title: RecordedTitle, _ on: Bool) -> String? {
        whyNot(altering: title) ?? RecorderDriver.whyNot(protecting: title, on)
    }

    /// Why nothing that needs the registration can be asked now, for a door to say: the registration it wants, or
    /// that the app is not connected.
    var whyCannotBeAsked: String {
        facts.needsPairing ? ScalarError.notRegistered.explanation : whyNotConnected
    }

    /// A write: the television refuses to delete it until this is taken off. What it came to, with its sentence,
    /// and whether the list is to be read again; `keep` is how the app's list shows it, called once the television
    /// has taken it. Turned away at the door with nothing sent and the line left, the result saying why: the link
    /// gone, a row being recorded, a television that cannot be asked. Otherwise as `written`. A recording the
    /// television stops listing between that and the protect is said to be so in the result alone, and the list is
    /// to be read again.
    public func protect(_ title: RecordedTitle, _ on: Bool, keep: @MainActor () -> Void) async -> Written {
        guard !isAnothers(title.device) else { return (.notDone(Self.notTheTelevisionsRecording), false) }
        guard let link else { return (.notDone(Self.notConnected), false) }
        if let why = Self.whyNot(altering: title) { return (.notDone(why), false) }
        guard canBeAsked(on: link) else { return (.notDone(whyCannotBeAsked), false) }
        return await written(title, by: Self.whyNot(altering:), on: link,
                             under: on ? Self.protectingTitleLine : Self.unprotectingTitleLine) { client in
            do {
                try await client.setDeleteProtection(uri: title.id, on)
                keep()
                return (.done(saying: nil), false)
            } catch let error as any DeviceError where error.failure == .unknownItem {
                return (.notDone(ItemCame.alreadyGone), true)
            }
        }
    }

    /// A write, and not one that can be undone: the recording is gone from the television's disk. What it came to,
    /// with its sentence, and whether the list is to be read again; `keep` takes the row out of the app's list,
    /// called once the television has taken it, and the disk is read again, for the free space, which cannot fail
    /// the delete. Turned away at the door as `protect` is, a protected row among it (`whyNot(deleting:)`).
    ///
    /// Otherwise as `written`, whose read says what a delete goes by. In the moment after that read, a recording
    /// protected there is 41000: said in the result alone, in the sentence of a protected row, with the row left and
    /// the list to be read again, which shows it. One the television has stopped knowing is 41001, gone as a
    /// recorder's 820 is, a uri listed a moment ago being no list that lacks a row: the row is taken out and the
    /// result says that it was.
    public func delete(_ title: RecordedTitle, keep: @MainActor () -> Void) async -> Written {
        guard !isAnothers(title.device) else { return (.notDone(Self.notTheTelevisionsRecording), false) }
        guard let link else { return (.notDone(Self.notConnected), false) }
        if let why = Self.whyNot(deleting: title) { return (.notDone(why), false) }
        guard canBeAsked(on: link) else { return (.notDone(whyCannotBeAsked), false) }
        return await written(title, by: Self.whyNot(deleting:), on: link, under: Self.deletingTitleLine) { client in
            do {
                try await client.deleteContent(uri: title.id)
                keep()
                await self.learnTheDisk(on: client)
                return (.done(saying: nil), false)
            } catch ScalarError.rpc(_, _, 41000, _) {
                return (.notDone(RecorderDriver.protectedCannotBeDeleted), true)
            } catch let error as any DeviceError where error.failure == .unknownItem {
                keep()
                return (.done(saying: ItemCame.alreadyGone), false)
            }
        }
    }

    /// What a write came to, with its sentence, and whether the list is to be read again.
    public typealias Written = (altered: Altered, readAgain: Bool)

    /// One write, asked through the link's parts as a change of a reservation is (`update`): under `line`, the
    /// television made sure of first, and sent on the link's client once the check has answered, the read before it
    /// and the write in one turn under that check (`Asking.aWriteAfterAsking`). A check that said
    /// no, or heard something else than the television saying which it is, has nothing sent, and the result says
    /// what it left on the line.
    ///
    /// The list is read before anything is sent, a uri read earlier saying nothing of what it names by now
    /// (`tvTarget(of:)`), and the read clears the line of what went wrong. A row not listed, or another recording
    /// under the uri, is sent nothing, and the row as it is now is asked `rule` again: each is said in the result
    /// alone, and the list is to be read again. A row not listed is never said to be deleted. Silence on that read is
    /// a read's, nothing having been sent.
    ///
    /// Silence on the write may be one that arrived: nothing is sent after it, the television is given up on, and
    /// the line and the result say so. Any other refusal is said in the television's words, on the line and in the
    /// result, and one for the cookie puts down that the registration is wanted; a disk that is away, 41020, has the
    /// list read again, which empties it. Carried through though the app lets go of the television meanwhile, as a
    /// delete of a reservation is.
    private func written(_ title: RecordedTitle, by rule: (RecordedTitle) -> String?, on link: DeviceLink,
                         under line: String, _ send: @MainActor (ScalarClient) async throws -> Written) async -> Written {
        // Held to the end: what the result says is read off the line of the host the write began under.
        let owner = link.owner
        let sending = Sending()
        // Whether the television answered 41020, its disk away: the list is to be read again.
        var diskAway = false
        let came = await asked(line, .aWriteAfterAsking(sending: Self.mayHaveArrived, from: sending), on: link,
                               since: nil) { _, client -> Written in
            // On the client the write was asked on, which sends nothing once the television has been let go of
            // (`RecorderDriver.afterTheListRead`).
            await self.afterTheListRead()
            do {
                let found = try await client.recordings().tvTarget(of: title)
                owner?.problem = nil
                switch found {
                case .notListed: return (.notDone(Self.titleNotInList), true)
                case .changed: return (.notDone(Self.titleChanged), true)
                case .found(let row):
                    if let why = rule(row) { return (.notDone(why), true) }
                }
                sending.begin()
                let came = try await send(client)
                owner?.problem = nil
                return came
            } catch let error as ScalarError {
                if case .rpc(_, _, 41020, _) = error { diskAway = true }
                throw error
            }
        }
        switch came {
        case .went(let written):
            return written
        case .notSent(let why):
            // Not sent after the check, or by a client retired with its link, as for a delete of a reservation.
            return (.notDone(why), false)
        case .failed(let failure):
            return (.notDone(sentence(for: failure, onTheLineOf: owner)), diskAway)
        }
    }

    // MARK: - one played on the television

    /// The line on screen while a recording is played on the television: it says which device, beside the
    /// recorder's own. While the television is switched on to play one, once the reader has said yes, the line is
    /// the one of switching it on (`switchingOnLine`).
    public static let playingTitleLine = "テレビの録画の再生を指示中"

    /// Said of a recording still being recorded, in the sentence a recorder's is said in: what a television does
    /// with a play of one has not been measured, and its row says nothing of how far it has got.
    public nonisolated static let notPlayedWhileRecording = RecorderDriver.notPlayedWhileRecording

    /// The keys of the television's remote that a recording's sheet presses while one plays: to pause it, to play
    /// it on from where it was paused, and to stop it. Pause, and play after it, were seen to work on a recording
    /// played so; a second pause, and the stop key, have not been measured.
    public nonisolated static let pauseKey = "Pause"
    public nonisolated static let playOnKey = "Play"
    public nonisolated static let stopKey = "Stop"

    /// Why a recording cannot be played on the television now, or nil when it can: it is being recorded. For the
    /// doors below and for the sheet, which holds 再生 and says why.
    public nonisolated static func whyNot(playing title: RecordedTitle) -> String? {
        title.recording ? notPlayedWhileRecording : nil
    }

    /// Plays a recording of the television's disk on the television, for the recording's sheet. What it came to,
    /// for the sheet to say or to ask on, and whether the list is to be read again; `keep` marks the app's row as
    /// played, as the television marks it, called once the television has taken the play. Where to start is the
    /// television's: a real one started a recording not yet played, or played to its end, at its start, and one
    /// stopped part way where it was stopped, and asked nothing on its screen.
    ///
    /// Turned away at the door with nothing sent, no line put up and the line left, the result saying why: the
    /// link gone, a recording being recorded (`whyNot(playing:)`), a television that cannot be asked. Then by the
    /// steps of anything shown on the television (`show`): a television in standby is sent nothing, for the sheet
    /// to ask whether to switch it on, and to call `switchOnAndPlay` on a yes. Before the play the list is read and
    /// the recording found in it as a write finds it (`written`), a uri read earlier saying nothing of what it names
    /// by now: one not listed, listed as another, or being recorded by now, is sent nothing, each said in the result
    /// alone, and the list is to be read again.
    public func play(_ title: RecordedTitle, keep: @MainActor () -> Void) async -> Played {
        guard !isAnothers(title.device) else { return (.notDone(Self.notTheTelevisionsRecording), false) }
        guard let link else { return (.notDone(Self.notConnected), false) }
        if let why = Self.whyNot(playing: title) { return (.notDone(why), false) }
        guard canBeAsked(on: link) else { return (.notDone(whyCannotBeAsked), false) }
        return await show(under: Self.playingTitleLine, switchingOn: false, on: link,
                          find: { try await self.listed(title, on: $0) }, taken: keep)
    }

    /// Switches the television on and plays the recording, for the sheet to call once the reader has said yes to
    /// switching it on: as `play`, under a line of its own, its power read first whatever was known of it, and one
    /// in standby sent its power key once the recording has been found in the list, and the play once it has said it
    /// is on (`show`). A television that lists no power key is sent nothing, and that is said (`cannotSwitchOn`).
    /// Nothing but this switches a television on to play: never the play itself.
    public func switchOnAndPlay(_ title: RecordedTitle, keep: @MainActor () -> Void) async -> Played {
        guard !isAnothers(title.device) else { return (.notDone(Self.notTheTelevisionsRecording), false) }
        guard let link else { return (.notDone(Self.notConnected), false) }
        if let why = Self.whyNot(playing: title) { return (.notDone(why), false) }
        guard listsAPowerKey else { return (.notDone(Self.cannotSwitchOn), false) }
        guard canBeAsked(on: link) else { return (.notDone(whyCannotBeAsked), false) }
        return await show(under: Self.switchingOnLine, switchingOn: true, on: link,
                          find: { try await self.listed(title, on: $0) }, taken: keep)
    }

    /// The recording as the list reads it now, to be played by its uri; or, where it is not listed, is listed as
    /// another, or cannot be played by now, the result, with nothing sent and the list to be read again.
    private func listed(_ title: RecordedTitle, on client: ScalarClient) async throws -> Showing {
        // On the client the play was asked on, as a write waits (`written`).
        await afterTheListRead()
        switch try await client.recordings().tvTarget(of: title) {
        case .notListed: return .notSent((.notDone(Self.titleNotInList), true))
        case .changed: return .notSent((.notDone(Self.titleChanged), true))
        case .found(let row):
            if let why = Self.whyNot(playing: row) { return .notSent((.notDone(why), true)) }
            return .uri(row.id)
        }
    }

    /// The disk read again, for the free space: only shown, so a television that does not say leaves it as it was
    /// and nothing that came before it is said to have failed.
    private func learnTheDisk(on client: ScalarClient) async {
        if let storage = try? await client.storage() { facts.storage = storage }
    }

    /// The disk read again for a screen that shows it and asks for nothing else, the television's page of the
    /// settings as it opens: one just restarted can say as it is connected to that its disk is not there, and that
    /// would stand until something else read the disk.
    ///
    /// Nothing is sent, and nothing said, where the television cannot be asked or is known to be away: the page
    /// offers 再接続 or 登録する there, and opening it is not the reader asking for either. One read at a time, whoever
    /// asks while one is out waiting for that one (`OneRead`).
    public func readTheDisk() async {
        guard let link, !link.offline, canBeAsked(on: link) else { return }
        await readingTheDisk.read(joining: .whateverIsOut) { await self.readTheDiskNow(on: link) }
    }

    /// The read itself, as one read through the skeleton of an operation (`asked`), with no line of its own: it
    /// carries the registration's cookie, so the television is made sure of first, and a check that heard something
    /// else than the television saying which it is sends nothing.
    ///
    /// It leaves the line of what went wrong (`leavingTheLine`), since nobody asked for it: the screen that opens
    /// is where that line is read, and a read that went through is not to take away what the last operation left
    /// there, nor a refusal to put there the answer to something the reader never asked. What has become of the
    /// television is said all the same: silence loses it in the link's sentence, and a refusal of the cookie is kept
    /// as the want of a registration (`note`), which the screens say by themselves. What comes back from a
    /// television let go of meanwhile is not written, and one that does not say its disk leaves what was held.
    private func readTheDiskNow(on link: DeviceLink) async {
        let began = link.generation
        let came = await asked(nil, .aRead, on: link, since: began, leavingTheLine: true) { _, client in
            guard self.canBeAsked(on: link) else { return }
            guard let storage = try await client.storage(), !link.letGo(since: began) else { return }
            self.facts.storage = storage
        }
        if case .failed(let failure) = came { note(failure) }
    }

    // MARK: - a run over many

    /// Begins a run, by the doors of a single write: the link gone, or a television that cannot be asked, or one a
    /// connect is under way for, whose client has yet to hear which television answers it. Nothing is asked, and
    /// nothing is said on the line.
    public func beginRun(_ kind: RunKind) -> Result<Run, RunStop> {
        guard let link else { return .failure(.said(Self.notConnected)) }
        guard canBeAsked(on: link), !link.session.connecting else { return .failure(.said(whyCannotBeAsked)) }
        return .success(Run(kind: kind, began: link.generation))
    }

    /// Whether a run may go on to a recording: nil when it may, or why it stops there with nothing sent. The
    /// television let go of since the run began, a door of a single write, or the check before it, which is made
    /// for each recording as anything else the reader asks for: a no, and a check that heard something else than
    /// the television saying which it is, stop the run with what it left on the line.
    public func mayGoOn(_ run: Run) async -> RunStop? {
        guard let link, !link.letGo(since: run.began) else { return .said(Self.notConnected) }
        guard canBeAsked(on: link) else { return .said(whyCannotBeAsked) }
        let check = await link.check(evenIfRecent: link.checksAgain)
        guard !link.letGo(since: run.began) else { return .said(Self.notConnected) }
        guard case .up = check, mayBeSent(on: link) else { return .said(link.owner?.problem ?? whyNotConnected) }
        return nil
    }

    /// Deletes one recording of a run, and says what that came to. One that cannot be deleted now is passed over
    /// with its sentence and nothing asked; for what is asked, `written(_:by:in:_:)`.
    public func delete(_ title: RecordedTitle, in run: Run) async -> ItemCame {
        if let why = Self.whyNot(deleting: title) { return .passedOver(why) }
        return await written(title, by: Self.whyNot(deleting:), in: run) { try await $0.deleteContent(uri: title.id) }
    }

    /// Protects one recording of a run, or takes its protection off, and says what that came to, as `delete(_:in:)`.
    public func protect(_ title: RecordedTitle, _ on: Bool, in run: Run) async -> ItemCame {
        if let why = Self.whyNot(protecting: title, on) { return .passedOver(why) }
        return await written(title, by: { Self.whyNot(protecting: $0, on) }, in: run) {
            try await $0.setDeleteProtection(uri: title.id, on)
        }
    }

    /// One recording of a run, on the client the link has in hand, the recording's check made (`mayGoOn`).
    ///
    /// The list is read first, as for a single write (`written`): for a run left half way that can be hours after
    /// the row was read, across a restart or a disk swapped, with nothing having read the list since. A row not
    /// listed, or another recording under its uri, stops the run with that sentence and nothing sent: what is true
    /// of one row of an old list is likely to be true of the next, and a list being put back together is no reason
    /// to go on. One that `rule` turns away as it is now is passed over. A read that fails stops the run, there
    /// being nothing to go by: silence as a read's, anything else with what it said.
    ///
    /// Past that, a recording protected in the moment between is passed over in that sentence, one no longer known
    /// is gone, and any other refusal passes it over in the television's words, said of that row alone. A disk that
    /// is away stops the run, every recording after it being on that disk. Silence stops the run at it: it may have
    /// arrived, the line says so and the television is given up on, and every recording after it would wait out the
    /// same timeout. A television let go of stops the run with nothing said.
    private func written(_ title: RecordedTitle, by rule: (RecordedTitle) -> String?, in run: Run,
                         _ send: @MainActor (ScalarClient) async throws -> Void) async -> ItemCame {
        guard let link, !link.letGo(since: run.began), let client = link.client as? ScalarClient else {
            return .stopped(.said(Self.notConnected))
        }
        var sending = false
        do {
            switch try await client.recordings().tvTarget(of: title) {
            case .notListed: return .stopped(.said(Self.titleNotInList))
            case .changed: return .stopped(.said(Self.titleChanged))
            case .found(let row):
                if let why = rule(row) { return .passedOver(why) }
            }
            sending = true
            try await send(client)
            return .done
        } catch ScalarError.rpc(_, _, 41000, _) {
            return .passedOver(RecorderDriver.protectedCannotBeDeleted)
        } catch let error as any DeviceError where error.failure == .unknownItem {
            return .gone
        } catch let error as any DeviceError where error.failure == .silent {
            guard sending else {
                _ = link.say(OperationFailure(error, sending: nil), since: run.began, ofARead: true)
                return .stopped(.silent(afterSending: false))
            }
            _ = link.say(.silentAfterSending(sentence: Self.mayHaveArrived), since: run.began)
            return .stopped(.silent(afterSending: true))
        } catch is DeviceLetGo {
            return .stopped(.said(Self.notConnected))
        } catch let error as ScalarError {
            note(OperationFailure(error, sending: nil))
            if !sending { return .stopped(.said(error.explanation)) }
            if case .rpc(_, _, 41020, _) = error { return .stopped(.said(error.explanation)) }
            return .passedOver(error.explanation)
        } catch {
            note(OperationFailure(error, sending: nil))
            return .passedOver(DeviceFailure.explanation(of: error))
        }
    }

    /// Ends a run: after one that deleted something and that nothing stopped, the disk is read again, for the free
    /// space, on the television it began with.
    public func end(_ run: Run, deleted: Int, stopped: RunStop?) async {
        guard deleted > 0, stopped == nil, let link, !link.letGo(since: run.began),
              let client = link.client as? ScalarClient else { return }
        await learnTheDisk(on: client)
    }
}

extension TVDriver: RunDriver {
    /// Returns once the read of the list that is out, if one is, has ended, as the recorder's does
    /// (`RecorderDriver.afterTheListRead`): a write waits for it before it is sent, and a run before it looks a
    /// recording up.
    public func afterTheListRead() async {
        await readingTitles.afterTheOneOut()
    }
}
