import Foundation

extension RecorderDriver {
    /// The disk in the recorder's USB slot, when the recorder has registered one; nil when the slot is refused, its
    /// answer cannot be read or describes no disk, or the disk it describes was never registered. The one place
    /// that decides whether a USB disk is known, for the screens and for the overnight run alike, so that no
    /// answer from a recorder that never had one draws anything. Throws only silence, or, from a client a link
    /// has retired, that nothing was sent (`DeviceLetGo`).
    ///
    /// What the slot answers with the disk unplugged has not been seen. A registered disk described as not
    /// mounted is kept, and offered nowhere (`RecorderDisk.takesRecordings`).
    public nonisolated static func usbDisk(of client: RecorderClient) async throws -> RecorderDisk? {
        try await RecorderError.silenceOnly { try await registeredDisk(of: client) } ?? nil
    }

    /// The slot's answer by the same rule, every failure thrown: for the read again, to which a recorder busy with
    /// another client's request has said no more of the slot than silence has.
    private nonisolated static func registeredDisk(of client: RecorderClient) async throws -> RecorderDisk? {
        guard let disk = try await client.disk(RecorderDisk.usbID), !disk.registered.isEmpty else { return nil }
        return disk
    }

    /// How long after an attach found the slot answering no disk, while one was known, the slot is read again.
    /// Right after a waking, a BDZ-FBT4100 that had described itself about eight seconds after the packet answered
    /// the slot as if no disk were registered; timed once with the slot read every five seconds, it answered the disk
    /// by the read five seconds after it first answered at all. Thirty seconds leaves room for a slower disk while
    /// a disk that is really gone is let go of soon. Handed to the link with its surroundings
    /// (`LinkEnvironment.slotReadAgainAfter`), where a test gives less.
    public nonisolated static let slotReadAgainAfter: Duration = .seconds(30)

    /// What an attach makes of the slot's answer. A disk answered, the one known or another, is taken at once.
    /// No disk answered while one is known -- by this run, or kept with the cache by an earlier one -- does not
    /// let it go, since the waking attach is the common one: the disk known stays, shown as it was read and waited
    /// for before anything names it (`SessionState.usbDiskUnanswered`), and the slot is read once more a while
    /// later (`readTheSlotAgain`), which lets it go if it answers no disk too. With no disk known, no disk is what
    /// there is, and nothing is left for later. Whatever was left for later by an earlier attach is over: this
    /// answer is newer.
    ///
    /// The read left for later holds the driver no more than it holds the link while it waits
    /// (`DeviceLink.readLater`): a link let go of goes, its driver with it.
    func learnTheSlot(_ answered: RecorderDisk?, on link: DeviceLink, client: RecorderClient) async {
        link.endTheReadLeftForLater()
        let known = answered == nil ? await knownUSBDisk(on: link) : nil
        if let known {
            link.session.learned(usbDisk: known)
            link.readLater(after: link.environment.slotReadAgainAfter) { [weak self] link in
                await self?.readTheSlotAgain(on: link, client: client)
            }
        } else {
            await keep(answered, on: link)
        }
    }

    /// The USB disk known before the slot's answer: the session's, or at the first attach after a launch, which
    /// has none yet, the one kept with the cache.
    func knownUSBDisk(on link: DeviceLink) async -> RecorderDisk? {
        if let known = link.session.usbDisk { return known }
        return try? await link.owner?.cache?.knownUSBDisk()
    }

    /// The slot read once more, a while after an attach found no disk where one was known: one request, on that
    /// attach's client, and only while the link still asks through it and the recorder has not been given up
    /// on since. Only an answer settles it: a disk answered is taken, and no disk answered again, or a refusal,
    /// lets the one known go. Silence, and a recorder still busy with another client's request after the client's
    /// tries, change nothing, the disk known and the link alike: the next attach reads the slot anyway, and the
    /// disk is waited for before anything names it meanwhile (`settleTheSlot`). An answer that comes back after the
    /// read was ended is left, since whatever ended it knows better; so is one that comes back once the link asks
    /// through another client, a connect under way whose attach reads the slot itself.
    private func readTheSlotAgain(on link: DeviceLink, client: RecorderClient) async {
        guard link.client === client, !link.offline else { return }
        let answered: RecorderDisk?
        do {
            answered = try await Self.registeredDisk(of: client)
        } catch let error as any DeviceError where error.failure == .silent || error.failure == .busy {
            return
        } catch {
            // A refusal, or an answer that cannot be read, is no disk, as at an attach (`usbDisk`).
            answered = nil
        }
        guard !Task.isCancelled, link.client === client else { return }
        await keep(answered, on: link)
    }

    /// Puts `disk`, as the slot answered it, down as the USB disk known, in the session and with the cache, which
    /// keeps it for the next launch; nothing is waited for once the slot has answered. The cache is written only
    /// when the session held something else, so an attach answered as before writes nothing; one that cannot be
    /// written costs only that launch's first waking.
    private func keep(_ disk: RecorderDisk?, on link: DeviceLink) async {
        if disk != link.session.usbDisk { try? await link.owner?.cache?.keep(knownUSBDisk: disk) }
        link.session.slotAnswered(disk)
    }

    // MARK: - before something that names the slot is sent

    /// The slot read until it answers a disk: at once, and while it answers none, again every `settling.interval`
    /// until `settling.limit` has gone by -- six reads in about ten seconds, with the app's settling. A disk and
    /// none are what `usbDisk` reads them as, a refusal and a recorder still busy after the client's tries among
    /// none; silence ends it there. Nothing is kept of what it read: that is for whoever asked. The queue's round
    /// waits for the slot so (`RecorderClient.send`); the screens' wait reads it the same way, on the client the
    /// link has attached the recorder on (`settleTheSlot`).
    public nonisolated static func settle(_ client: RecorderClient, by settling: SlotSettling) async -> SlotSettled {
        for read in 1...settling.reads {
            if Task.isCancelled { return .cancelled }
            do {
                if let disk = try await usbDisk(of: client) { return .answered(disk) }
            } catch is DeviceLetGo {
                // The client was retired, the recorder let go of: nothing was read, and nothing is said of it.
                return .cancelled
            } catch {
                return .silent
            }
            guard read < settling.reads else { break }
            do {
                try await Task.sleep(for: settling.interval)
            } catch {
                return .cancelled
            }
        }
        return .noDisk
    }

    /// What a screen says while it waits for the slot to answer before something that names it is sent.
    public static let settlingLine = "録画先のディスクを確かめています"

    /// Before a screen sends something that names `destination` -- a reservation, a change, a keyword condition, a
    /// clash check -- once the recorder has been made sure of. Nothing is sent to the slot on the strength of a disk
    /// it has not answered since the recorder last answered: from the moment an attach finds the recorder answering
    /// with a disk known -- what waits being sent, the slot still to be read -- until the slot answers it
    /// (`SessionState.usbDiskUnanswered`), the slot is settled first, read as `settle` reads it, under a line of
    /// its own on the host's screen (`settlingLine`, `SessionState.settlingTheSlot`). That covers the whole time
    /// after a wake: the attach's own read, the read again half a minute later, and a read again that met silence
    /// or a busy recorder and left the disk kept with nothing more to read.
    ///
    /// A disk answered is taken as the read again takes one, in the session and with the cache, and the read is
    /// ended. None throughout leaves the disk known and the read as they were, still waited for, and what to say
    /// of it is the caller's, which knows what else its screen offers. Silence loses the recorder and says so, as
    /// a read that meets it does; nothing has been sent. What it came to is handed back. Nil, with nothing asked,
    /// for any other destination, and for a disk the slot has answered since the recorder last answered: in a
    /// home with no USB disk nothing is added.
    ///
    /// The slot is read only on the client the recorder was attached on (`DeviceLink.clientIsAttached`), so that
    /// two clients do not ask the recorder at once and nothing goes to one that has yet to hear which recorder
    /// answers it. A connect made meanwhile -- a return to the app, 再接続 -- puts such a client in the link: while
    /// a connect is under way whose own client has yet to attach the recorder, the wait reads nothing
    /// (`waitForAConnectOrACheck`), and gives up on one still under way past `SlotSettling.connect`. Nor does it
    /// read while the check before another operation is out (`DeviceLink.wakeCheck`), whose probe can meet silence
    /// and go on to wake the recorder on the attached client: it waits for that check the same way. What a read
    /// met once the link asks through another client is not the recorder's answer -- a disk, none, silence -- and
    /// is neither kept nor said; it counts among the reads all the same, and when the last of them was met so, the
    /// wait, the slot still unanswered once the connect has attached the recorder, ends as given up. Once the
    /// connect or the check has attached the recorder, the wait goes on on its client, one request at a time with
    /// that attach's own, unless the slot has answered by then: the attach's own read, or a read again. A connect
    /// or a check that has not attached the recorder -- silent, woken to no answer, something else at its address,
    /// the permission -- or a connect that lost it after, has said why: the wait ends there as silence, with
    /// nothing read, kept or said, and its caller says nothing over that line. A let-go ends it as given up, with
    /// nothing kept or said, for a caller that asks whether the recorder was let go of before it says anything.
    /// A check that heard something in place of the recorder saying which it is -- busy with somebody else, a
    /// fault, something else at its address (`DeviceLink.heardInstead`) -- ends it with nothing more read and
    /// nothing withheld, nil, and before its first read when what an earlier check heard still stands: an answer
    /// that does not say which device gave it says nothing of the device asked next, and each caller then answers
    /// as it does after such a check (`DeviceLink.mayBeSent`).
    public func settleTheSlot(for destination: String) async -> SlotSettled? {
        guard destination == RecorderDisk.usbID, let link, link.session.usbDiskUnanswered, !link.offline,
              link.client is RecorderClient else { return nil }
        let owner = link.owner
        let began = link.generation
        link.session.beganSettlingTheSlot()
        let line = owner?.beginActivity(Self.settlingLine)
        defer {
            link.session.endedSettlingTheSlot()
            if let line { owner?.endActivity(line) }
        }
        let settling = link.environment.slotSettling
        var reads = 0
        // Whether the last read was answered for the recorder: none met on a client the link has left is nobody's.
        var answeredForIt = true
        while true {
            if Task.isCancelled { return .cancelled }
            guard await Self.waitForAConnectOrACheck(of: link, by: settling), !link.letGo(since: began) else {
                return .cancelled
            }
            // What a check heard in place of the recorder says nothing of its slot: nothing more is read.
            guard link.heardInstead == nil else { return nil }
            guard !link.offline, link.clientIsAttached, let client = link.client as? RecorderClient else {
                return .silent
            }
            guard link.session.usbDiskUnanswered else { return link.session.usbDisk.map { .answered($0) } ?? .noDisk }
            guard reads < settling.reads else { return answeredForIt ? .noDisk : .cancelled }
            reads += 1
            var disk: RecorderDisk?
            var silent = false
            do {
                disk = try await Self.usbDisk(of: client)
            } catch {
                silent = true
            }
            answeredForIt = link.client === client
            guard answeredForIt else { continue }
            if silent {
                _ = link.say(.silentOnARead(sentence: noAnswerLine), since: began)
                return .silent
            }
            if let disk {
                link.endTheReadLeftForLater()
                await keep(disk, on: link)
                return .answered(disk)
            }
            guard reads < settling.reads else { continue }
            do {
                try await Task.sleep(for: settling.interval)
            } catch {
                return .cancelled
            }
        }
    }

    /// Waits while a connect is under way whose own client has yet to attach the recorder -- its probe out, a
    /// waking, a look at another address -- or while the check before an operation is out -- its probe, a waking
    /// (`DeviceLink.wakeCheck`) -- looking again every `settling.interval` (`LinkEnvironment.pauseBetweenLooks`),
    /// for `settling.connect` at most. Whether neither is under way by then: false past that, and when whoever
    /// waited gave up first.
    static func waitForAConnectOrACheck(of link: DeviceLink, by settling: SlotSettling) async -> Bool {
        var looks = settling.interval > .zero ? Int(settling.connect / settling.interval) : 0
        while (link.session.connecting && !link.clientIsAttached) || link.wakeCheck != nil {
            guard looks > 0 else { return false }
            looks -= 1
            do {
                try await link.environment.pauseBetweenLooks(settling.interval)
            } catch {
                return false
            }
        }
        return true
    }

    /// Why something that names a disk of the recorder's is not sent once the slot has been waited for
    /// (`withholds`).
    public enum Withheld: Sendable, Equatable {
        /// The slot answered no disk each time, or a disk that takes no recordings: the disk cannot be had now.
        /// The caller says so, by what its sheet has left to offer.
        case noDisk
        /// The recorder fell silent, which the link has said and lost it for, or a connect or a check made while
        /// the slot was waited for did not attach the recorder, or a connect lost it after, and has said why.
        /// Nothing was sent, and nothing more is said.
        case silence
        /// Whoever waited gave up first, or the wait did: on a connect or a check still under way past its time,
        /// or with its last read met on a client the link had left, the slot still unanswered. Nothing is said.
        /// A reservation keeps what it asked, unless its asker gave up (`reserve`); a change and a condition,
        /// which cannot be kept, are not done.
        case givenUp
    }

    /// Before something that names `disk` is sent, once the recorder has been made sure of: while the slot has not
    /// answered the USB disk known since the recorder last answered -- from the attach on, a waking one above all --
    /// the slot is waited for (`settleTheSlot`). Nil when it may go: nothing had to be waited for -- another disk, a
    /// disk answered, a home with no USB disk, where nothing is asked -- or the slot answered a disk that is
    /// offered, which is taken. Nil too when a check heard something in place of the recorder while the slot was
    /// waited for: nothing more was read, and the caller, asking whether it may send (`DeviceLink.mayBeSent`),
    /// sends nothing. Otherwise why not, with a disk not had put down in the session for the sheets
    /// (`SessionState.diskNotHad`): a disk answered that takes no recordings is not had either. Nothing is put
    /// down when the recorder was let go of while the slot was waited for: the session is the newcomer's.
    public func withholds(_ disk: String) async -> Withheld? {
        guard let link else { return nil }
        let began = link.generation
        switch await settleTheSlot(for: disk) {
        case nil:
            return nil
        case .answered?:
            guard RecorderDisk.offers(disk, with: link.session.usbDisk) else { break }
            return nil
        case .noDisk?:
            break
        case .silent?:
            return .silence
        case .cancelled?:
            return .givenUp
        }
        if !link.letGo(since: began) { link.session.slotHadNoDisk(for: disk) }
        return .noDisk
    }

    /// A request that can name a disk of the recorder's begins -- a reservation, a change, a condition, a clash
    /// check -- whichever disk it names: the disk the last one found not to be had is forgotten
    /// (`SessionState.diskNotHad`).
    public func clearTheDiskNotHad() {
        link?.session.requestNamingADiskBegan()
    }
}

/// How long the USB slot is waited for before something that names it is sent, while it answers none
/// (`RecorderDriver.settle`): read again every `interval`, until `limit` has gone by. Handed to a link with its
/// surroundings (`LinkEnvironment.slotSettling`) and to a client for the queue's round, where a test gives less.
/// A screen's wait also waits for a connect under way to attach the recorder, and for a check out to end, before it
/// reads, looking again every `interval`, for `connect` at most (`RecorderDriver.settleTheSlot`); a clash check
/// waits for them the same way before it asks, whatever the disk (`RecorderDriver.conflicts`).
public struct SlotSettling: Sendable, Equatable {
    public var interval: Duration
    public var limit: Duration
    public var connect: Duration

    public init(every interval: Duration, for limit: Duration, connectFor connect: Duration = Self.aConnect) {
        self.interval = interval
        self.limit = limit
        self.connect = connect
    }

    /// Every two seconds for ten: twice the five seconds after which a BDZ-FBT4100, timed once right after a
    /// waking, answered the disk it had first answered as none (`RecorderDriver.slotReadAgainAfter`).
    public static let afterAWaking = SlotSettling(every: .seconds(2), for: .seconds(10))

    /// About as long as a connect, or a check, takes to reach a recorder that has to be woken, each ask counted
    /// with as long again for its wait for the wire, behind what the client before still has out at the address
    /// (`RecorderClient`): the connect's probe; the screens' waking; the waking's last probe, which can begin just
    /// before the waking's time is up, the clock being read only before each probe (`Waking.waitForAnswer`); and
    /// the attach's first ask after it, its describe. Ten, thirty, four and ten seconds: 54. Not counted: the
    /// attach's asks after its describe and before it attaches the recorder -- the firmware, the network
    /// settings, the storage -- which a recorder that has just described itself answers at once. Past it the wait
    /// gives up, and a reservation is kept on the phone (`RecorderDriver.reserve`).
    public static let aConnect: Duration = .seconds(
        2 * RecorderClient.probeTimeout         // the connect's probe, and its wait for the wire
        + Waking.screenLimit                    // the screens' waking
        + 2 * RecorderClient.wakeProbeTimeout   // the waking's last probe, and its wait for the wire
        + 2 * RecorderClient.probeTimeout)      // the attach's describe, and its wait for the wire

    /// How many times the slot is read at most: once, and once more after each interval the limit holds.
    var reads: Int { interval > .zero ? 1 + max(0, Int(limit / interval)) : 1 }
}

/// What the USB slot came to, read until it answered a disk or its time was up (`RecorderDriver.settle`).
public enum SlotSettled: Sendable, Equatable {
    /// A registered disk, as the slot answered it.
    case answered(RecorderDisk)
    /// No disk, each time it was read.
    case noDisk
    /// Nothing answered: the recorder has gone. Or, for a screen's wait, a connect or a check made meanwhile did
    /// not attach the recorder, and has said why (`RecorderDriver.settleTheSlot`).
    case silent
    /// Whoever waited for it gave up first. Or, for a screen's wait, the wait did: on a connect or a check still
    /// under way past its time, on the recorder let go of, or with its last read met by a client the link had
    /// left, the slot still unanswered.
    case cancelled
}

/// The recorder's client as the round of a reservation the reader has just asked for goes through it
/// (`RecorderDriver.reserve`): the reservation has waited for the USB slot itself (`RecorderDriver.withholds`), so
/// the round is opened as with no disk known (`RecorderClient.openRound(for:)`), reads no slot, and the recorder's
/// answer decides, as it did of a reservation sent before it went through the queue. A read of the slot is added
/// to no reservation the slot has answered for. Everything else is the client's.
actor SlotWaitedFor: QueueTarget {
    private let client: RecorderClient

    init(_ client: RecorderClient) {
        self.client = client
    }

    static var slot: DeviceSlot { RecorderClient.slot }
    static var heldAfterSilence: String? { RecorderClient.heldAfterSilence }

    func probe(timeout: TimeInterval) async throws {
        try await client.probe(timeout: timeout)
    }

    func openRound(for waiting: [PendingReservation]) async -> RoundOpened<RecorderRound> {
        await client.openRound(for: waiting)
    }

    func send(_ waiting: PendingReservation, consented: Bool,
              in round: RecorderRound) async -> (sent: RowSent, round: RecorderRound) {
        await client.send(waiting, consented: consented, in: round)
    }
}
