import Foundation

extension RecorderClient: DeviceEndpoint {
    /// `description.xml`, which is one request and is bounded by `timeout` (see `describe`).
    public func probe(timeout: TimeInterval) async throws {
        try await describe(timeout: timeout)
    }
}

extension RecorderClient: GuideSource {}

/// What the recorder's round carries from one row to the next: whether a USB disk is kept with the cache, whether
/// the list read as the round opened was the whole of it, that list, and what the slot came to once a row that names
/// it was reached.
public struct RecorderRound: Sendable {
    let knowsADisk: Bool
    /// Whether the list read as the round opened is all the recorder holds: read, and fewer items returned than
    /// the one request asks for, with no more said to be there. False for a list that could not be read. Only
    /// then is a row not in it known not to be on the recorder.
    let listIsWhole: Bool
    /// Whether that list was read at all: what a row that goes only on a whole list is told when it was not
    /// (`SendingStop.notKnownThere`).
    let listRead: Bool
    /// The reservations in that list, none where it was not read, and after them each the round has made since: what
    /// a row made by its times is asked about (`send`). The list itself is read once in a round.
    var listed: [Reservation]
    /// Nil until the slot is settled in the round, which it is once at most.
    var slot: SlotSettled?
}

extension RecorderClient: QueueTarget {
    /// What waits for the recorder is what a recorder's client is sent.
    public static let slot = DeviceSlot.recorder

    /// The recorder's row whose create met silence waits for the reader to look at the recorder's list
    /// (`RecorderDriver.heldAfterSilence`), and goes again only when they send it, and only on a list that is
    /// known not to hold it (`send`).
    public static var heldAfterSilence: String? { RecorderDriver.heldAfterSilence }

    /// The recorder's list, looked at for the rows (below), with nothing the phone keeps to hand: no USB disk is
    /// known.
    public func openRound(for waiting: [PendingReservation]) async -> RoundOpened<RecorderRound> {
        await opened(for: waiting, knowsADisk: false)
    }

    /// The recorder's list, read once, and the rows it holds already: each that a reservation in it answers for
    /// (`ByProgram.lists`), the rows with a reason on them as well, leave the queue unsent, as a television's do.
    /// So not a row whose listed reservation falls short of it, nor one only the recorder's own reservation holds:
    /// those are sent as they wait. Nor a row held for another recorder (`PendingReservation.Hold.forAnotherRecorder`),
    /// which is left out of the look: it is not this recorder's until the reader sends it again, and taken out as
    /// there it would be gone with nothing said to the reader who held it back.
    ///
    /// One read lists at most 200 reservations, those that start last first, so a row not in a list of 200 is not
    /// known not to be there: the list is whole only with fewer items returned, counted before any is read, and
    /// no more said to be there (`RecorderRound.listIsWhole`). A row that goes only on a list that says it is not
    /// there -- one held after silence at its create, which the reader sends again (`send`) -- goes only on a
    /// whole one.
    ///
    /// Silence at the read stops the round there, as silence anywhere in it does, with nothing sent, and so does a
    /// recorder that has not let this device in (`RecorderError.notRegistered`), which would take no row either. A
    /// list that cannot be had otherwise -- the recorder busy, a fault, an answer that does not read -- opens the
    /// round with nothing found and the list not whole: every other row goes as it would with no look.
    ///
    /// The USB disk kept with the cache (`GuideStore.knownUSBDisk`) is read as well, by the screens and by the runs
    /// with no screen alike, for the rows that name the slot (`send`). A cache that cannot be read knows none.
    public func openRound(for waiting: [PendingReservation],
                          keeping store: GuideStore) async -> RoundOpened<RecorderRound> {
        let known = (try? await store.knownUSBDisk()) != nil
        return await opened(for: waiting, knowsADisk: known)
    }

    private func opened(for waiting: [PendingReservation], knowsADisk: Bool) async -> RoundOpened<RecorderRound> {
        let asked = 200
        let read: (reservations: [Reservation], returned: Int, total: Int?)
        do {
            read = try await reservationList(count: asked)
        } catch let error as any DeviceError where error.failure == .silent {
            return .stopped(.silent(afterSending: false))
        } catch let error as any DeviceError where error.failure == .needsPairing {
            // A recorder that has not let this device in answers nothing of it: no row would be taken.
            return .stopped(.needsPairing)
        } catch is DeviceLetGo {
            return .stopped(.letGo)
        } catch {
            return .open(RecorderRound(knowsADisk: knowsADisk, listIsWhole: false, listRead: false, listed: []),
                         alreadyThere: [])
        }
        let whole = read.returned < asked && (read.total.map { $0 <= read.returned } ?? true)
        let there = waiting.filter { row in
            row.hold != .forAnotherRecorder && ByProgram.lists(row, in: read.reservations)
        }
        return .open(RecorderRound(knowsADisk: knowsADisk, listIsWhole: whole, listRead: true,
                                   listed: read.reservations),
                     alreadyThere: Set(there.map(\.id)))
    }

    /// The create (`sentByCreating`), as for a device with a create alone, but for the USB slot. Nothing that names
    /// it is sent on the strength of a disk it has not answered since the recorder woke, which every round may
    /// follow -- the attach sends what waits before it reads the slot, and the night run and the Shortcuts action
    /// right after the wake. So before the first row that names the slot while a disk is known, the slot is
    /// settled, once in the round (`RecorderDriver.settle`), and read as the screens read it: a disk answered that
    /// takes recordings sends that row and the slot's rows after it. None throughout, or a disk that takes no
    /// recordings, gives each of them a reason of its own (`RecorderDisk.waitingRowNotAnswered`) with nothing sent:
    /// passed over in silence, a row could wait until its programme was over, a run with no screen never letting the
    /// disk known go. The reason holds it for the reader, and is told as a refusal is. Silence ends the round there,
    /// before the row was sent, with nothing written, as silence anywhere in a round does; a round given up on
    /// passes the row over. A row on the internal disk is sent as ever, the settling the most it waits. With no disk
    /// known the slot is not read, and the recorder's answer decides. The slot is read here whatever the screens
    /// know of it, the runs with no screen knowing nothing: one read more, where the disk answers at once.
    ///
    /// A row made by its times overlaps no recording on its station without the reader's yes: where the list the round
    /// opened on has one or more, or the round itself has made one (`overlapping`), it is held with the question that
    /// names them (`PendingReservation.overlapping(_:on:)`) and nothing is sent, unless the reader consented to that
    /// very sentence. With no list read, what the round has made is all it is asked about.
    ///
    /// `consented`, for a row held after silence at its create: the reader has sent it again, handing in its reason
    /// (`RecorderDriver.resend`): it may be on the recorder already, and goes only where the list the round opened
    /// on was whole and did not hold it -- had it, the row would have left the queue as there. Otherwise nothing is
    /// sent, and the round stops there, saying whether that list was read (`SendingStop.notKnownThere`), so that the
    /// row keeps its reason and nothing is said of it on the strip: why it could not be known is the screen's to
    /// say. A row by time is never found by the list, and on a whole one meets the question above instead: whether
    /// the one listed is the one its silent create made, the reader alone can say. A consent comes only with the one
    /// row the reader asked for, so the round has no other.
    public func send(_ waiting: PendingReservation, consented: Bool,
                     in round: RecorderRound) async -> (sent: RowSent, round: RecorderRound) {
        if consented, waiting.hold == .afterSilence, !round.listIsWhole {
            return (.stopped(.notKnownThere(listRead: round.listRead), passedOver: false), round)
        }
        let overlapping = round.listed.overlapping(waiting.request)
        if !overlapping.isEmpty {
            // The station is the row's own, and so is its name.
            let names = overlapping.map { TVDriver.name($0.title, station: waiting.serviceName, start: $0.start) }
            let reason = PendingReservation.overlapping(names, on: Self.slot) + TVDriver.sendAgainToMakeIt
            guard consented, waiting.problem == reason else {
                return (.refused(reason: reason, holding: .forWhatItOverlaps), round)
            }
        }
        var round = round
        if waiting.request.destination == RecorderDisk.usbID, round.knowsADisk {
            if round.slot == nil { round.slot = await RecorderDriver.settle(self, by: slotSettling) }
            switch round.slot {
            case .silent?: return (.stopped(.silent(afterSending: false), passedOver: false), round)
            case .cancelled?: return (.passedOver, round)
            case .noDisk?: return (.refused(reason: RecorderDisk.waitingRowNotAnswered), round)
            case .answered(let disk)? where !disk.takesRecordings:
                return (.refused(reason: RecorderDisk.waitingRowNotAnswered), round)
            case .answered?, nil: break
            }
        }
        let sent = await sentByCreating(waiting) { try await self.create($0) }
        if case .made = sent { round.listed.append(Self.made(waiting.request)) }
        return (sent, round)
    }

    /// A reservation the round has just made, as far as a later row is asked about it: by the values it was sent
    /// with, under no id, the list not being read again for it.
    private static func made(_ request: ReservationRequest) -> Reservation {
        Reservation(id: "", title: request.title, start: request.start, durationSec: request.durationSec,
                    repeatCode: request.repeatCode, broadcastingType: request.broadcastingType,
                    serviceID: request.serviceID, eventID: request.eventID, qualityCode: request.qualityCode,
                    recording: false, conflict: false, destination: request.destination, sizeMB: nil, creator: nil,
                    genreCode: nil)
    }
}
