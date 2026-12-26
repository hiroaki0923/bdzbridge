import Foundation

/// One read of a list of a device's at a time, for its driver, which holds one of these for each list it reads: the
/// recorder's reservations, recordings and keyword conditions, and a television's reservations and recordings; and,
/// kept by the same rule, the television's disk read alone (`TVDriver.readTheDisk`). A screen appearing, a pull-down,
/// a connect and the steps of an operation ask for the same list, and these come together: whoever asks while a read
/// is out that is theirs to join is handed what it came to, and no second request is sent. Which reads those are,
/// and what becomes of one that is not, differ from list to list, and each asks by its own rule (`Joining`).
///
/// A read is out from the turn it is asked in, nothing being waited for between the look at what is out and the new
/// read put there, until its task ends, which takes it down in that turn, and only it: one begun beside it since
/// stays. So whoever its answer resumes, and asks again, begins a read.
///
/// On the main actor, as the drivers are.
@MainActor
final class OneRead<Value: Sendable> {
    /// Which reads out an asker is handed the answer of, and what it does about one it is not.
    @MainActor
    enum Joining {
        /// Whatever is out. A television's lists: its driver and its link are of the one television saved, and are
        /// let go of with it, so a read out is of the television in play whatever client it went out on.
        case whateverIsOut
        /// One out for the same recorder on the same client, but none for whoever asks `insideAWaking`. One out
        /// otherwise is left to come back by itself, and the read asked now goes beside it and takes its place, for
        /// whoever asks next to join.
        ///
        /// The recorder's reservations, which are read inside an attach as well: the attach of a waking that a check
        /// began sends what waits, and reads the list after it (`RecorderDriver.sendWhatWaits`). The check can be
        /// that of a read out, of the same recorder or of one let go of since, which comes back only once the attach
        /// is over: the attach joining it, or waiting for it, would wait for ever.
        case theSameOrBeside(AskedOf, insideAWaking: Bool = false)
        /// One out for the same recorder on the same client, but none for whoever asks `afresh`, having seen what the
        /// one out handed over. Any other is waited for first, whatever it comes to, and what is out by then is
        /// looked at again, by whom the read is asked of by then: two clients do not ask the recorder at once.
        ///
        /// The recorder's recordings and keyword conditions. No attach reads either, so none that a read out waits
        /// for is held up by the wait: a connect reads them once its attach is over (`LinkHost.reached`).
        case theSameOrAfter(@MainActor () -> AskedOf, afresh: Bool = false)

        fileprivate var asked: AskedOf? {
            switch self {
            case .whateverIsOut: nil
            case .theSameOrBeside(let asked, _): asked
            case .theSameOrAfter(let asked, _): asked()
            }
        }

        fileprivate func joins(_ out: AskedOf?) -> Bool {
            switch self {
            case .whateverIsOut: true
            case .theSameOrBeside(_, let insideAWaking): !insideAWaking && out == asked
            case .theSameOrAfter(_, let afresh): !afresh && out == asked
            }
        }

        fileprivate var waits: Bool {
            if case .theSameOrAfter = self { true } else { false }
        }
    }

    /// The read that is out: whom it was asked of, where its list goes by that; which read it is, by the count of
    /// those begun, which tells it from one begun after it; and its task.
    private var out: (asked: AskedOf?, number: Int, value: Task<Value, Never>)?
    private var begun = 0

    /// What a read that is out and is the asker's to join comes to, or `read`, begun now, or once a read out that is
    /// to be waited for has ended.
    func read(joining: Joining, _ read: @escaping @MainActor () async -> Value) async -> Value {
        while let out {
            if joining.joins(out.asked) { return await out.value.value }
            guard joining.waits else { break }
            _ = await out.value.value
        }
        begun += 1
        let number = begun
        let value = Task { () -> Value in
            defer { if self.out?.number == number { self.out = nil } }
            return await read()
        }
        out = (joining.asked, number, value)
        return await value.value
    }

    /// Returns once the read out as this is asked has ended, whatever it came to; at once with none out. One begun
    /// after it is not waited for.
    func afterTheOneOut() async {
        if let out { _ = await out.value.value }
    }
}

/// Whom a read of one of the recorder's lists is asked of, which tells a read out that another asker may join: the
/// recorder, by the count of recorders let go of (`DeviceLink.generation`), and the client the link holds. A read
/// asked under an earlier count is about the recorder let go of; one on a client that a connect has since put
/// another in place of was sent where the recorder was, or before it was connected to again.
struct AskedOf: Equatable {
    let generation: Int
    let client: ObjectIdentifier

    init(under generation: Int, on client: RecorderClient) {
        self.generation = generation
        self.client = ObjectIdentifier(client)
    }
}
