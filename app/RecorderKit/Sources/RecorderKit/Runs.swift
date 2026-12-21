import Foundation

/// What a run over many recordings does to each of them: deletes it, protects it or takes its protection off,
/// or, for the scan for duplicates, asks the recorder what it is about, which changes nothing.
public enum RunKind: Sendable, Equatable {
    case delete
    case protecting(Bool)
    case scanning
}

/// What a device's driver knows of a run between two of its recordings: what the run does, and the count of
/// devices let go of as it began (`DeviceLink.generation`), which says which device the run is about: asked
/// again before anything of the run is sent and as each answer comes back (`DeviceLink.letGo(since:)`). Made as
/// the run begins (`RunDriver.beginRun`), in the turn its job is set up, and handed back with each of its
/// steps. It holds no client: each request of a run goes on the client the link has in hand as it is sent.
public struct Run: Sendable {
    let kind: RunKind
    let began: Int
}

/// What a run over many recordings asks of the device that holds them, the same five steps on either: whether it
/// may begin, whether it may go on to a recording, one deleted, one protected or its protection taken off, and what
/// is read as it ends. The loop around them walks one list of both devices' rows and asks each row's driver
/// (`BulkRuns`). The scan for duplicates is the recorder's alone.
@MainActor
public protocol RunDriver: AnyObject, Sendable {
    func beginRun(_ kind: RunKind) -> Result<Run, RunStop>
    func mayGoOn(_ run: Run) async -> RunStop?
    func delete(_ title: RecordedTitle, in run: Run) async -> ItemCame
    func protect(_ title: RecordedTitle, _ on: Bool, in run: Run) async -> ItemCame
    func end(_ run: Run, deleted: Int, stopped: RunStop?) async
    /// Returns once a read of the device's list that is out has handed its list over, at once with none out: a
    /// run waits for it before each recording, before it asks whether it may go on, and looks the recording up in
    /// the list that read brought (`BulkRuns`).
    func afterTheListRead() async
}

/// Why a run stopped before its end, or did not begin, on a device's account: what its job keeps once it has
/// stopped, for what it says then (`RecorderDriver.outcome`) and for the line under that. An `Error` only so that
/// it can be the failure of `RunDriver.beginRun`'s `Result`, which asks that of it; nothing throws it. What follows
/// is written of the recorder; a television's run goes by the same cases (`TVDriver.mayGoOn`).
public enum RunStop: Error, Sendable, Equatable {
    /// Turned away, with a sentence. For a run that did not begin, that the app is not connected
    /// (`RecorderDriver.beginRun`). For one stopped before a recording, or before a later request for one
    /// (`RecorderDriver.mayGoOn`): at a door, that the app is not connected; after a check that said no, what
    /// that check left on the host's line of what went wrong, or that the app is not connected where it left
    /// nothing; and after a check that heard something in place of the recorder saying which it is, what it
    /// heard, in the recorder's words. The same for one stopped at a recording's own request, which is asked as
    /// a single write is and not sent then. For a run whose recorder was let go of, before a request or with its
    /// answer, what a single write says then (`RecorderDriver.whyLetGo`): that another recorder answered, or,
    /// with no recorder in hand since, what whatever let go of it left on the line.
    case said(String)
    /// The recorder said nothing to a request of the run, which the link has said on the line of what went
    /// wrong as it says any silence (`DeviceLink.say`). `afterSending` says whether that request was one that
    /// changes the recorder, a delete or a protect: it may have arrived all the same, and the list of recordings
    /// is to be read again once the recorder answers. Not after silence to a request that only asks.
    case silent(afterSending: Bool)

    /// The sentence handed back with a run turned away, as `.said` has it, for the job to show under what it
    /// says once it has stopped. Nil for silence, which what the job says then says itself
    /// (`RecorderDriver.outcome`).
    public var said: String? {
        if case .said(let why) = self { why } else { nil }
    }
}

/// What deleting or protecting one recording of a run came to (`RecorderDriver.delete(_:in:)`,
/// `protect(_:_:in:)`).
public enum ItemCame: Sendable, Equatable {
    /// The recorder took it.
    case done
    /// The recorder no longer had it: deleted there since the list was read. Nothing went wrong, and the
    /// caller's list should stop showing it. A case of its own so that the caller need not tell it from the
    /// other reasons by the words of the sentence.
    case gone
    /// Nothing was changed, and why. The run goes on.
    case passedOver(String)
    /// The run stops at this recording, and why (`RunStop`): nothing more is sent for it, and it counts neither
    /// as changed nor as passed over.
    case stopped(RunStop)

    /// Said of a recording the device no longer had.
    public static let alreadyGone = "すでに削除されています"

    /// Why nothing was changed, for the run's list of what it passed over. Nil when something was, and when the
    /// run stopped.
    public var reason: String? {
        switch self {
        case .done, .stopped: nil
        case .gone: Self.alreadyGone
        case .passedOver(let reason): reason
        }
    }
}

/// What asking the recorder for one recording's programme text came to, for the duplicate scan
/// (`RecorderDriver.text(of:in:)`).
public enum TextCame: Sendable, Equatable {
    /// What the recorder holds. An empty text is an answer too: some recordings come with none.
    case read(String)
    /// UPnP error 820: the recorder no longer has the recording.
    case gone
    /// The recorder answered, but not with the text, and this is why.
    case failed(String)
    /// The scan stops at this recording, and why (`RunStop`).
    case stopped(RunStop)
}
