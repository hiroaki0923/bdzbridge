import Foundation

/// How something asked of a device through its link failed, for whoever asked to act on: what kind of failure
/// it was, and the sentence for it where the operation has one to say.
public enum OperationFailure: Error, Sendable, Equatable {
    /// Nothing was sent: the check before it said no, and why. No sentence comes with it, since what there is
    /// to say the check or the host has put on the line already. Only the check's no is carried here: what an
    /// operation says when its driver turns it away at a door of its own is not decided by this type, and
    /// the rule for it is written at `Reserved`.
    case notSent(NotUp)
    /// Not silence. Something answered, and not as asked -- a refusal, busy, an answer that could not be read
    /// -- or the request failed without the device: an address nothing can be sent to, an error that is no
    /// device's. The kind is the device's (`DeviceError.failure`) and the sentence its own; nil, and the error
    /// as Swift describes it, for an error that is no device's.
    case refused(DeviceFailure?, sentence: String)
    /// Silence on something that changes the device: it may have arrived all the same, and is not sent again.
    /// The sentence is the one the operation gave for that.
    case silentAfterSending(sentence: String)
    /// Silence on a read: nothing is in doubt but whether the device is there. The sentence is the error's own.
    case silentOnARead(sentence: String)
    /// What came back went through, but the device was let go of while it was out (`DeviceLink.letGo(since:)`):
    /// it is not about the device in play, and was neither kept nor said.
    case letGoMeanwhile

    /// What `error` is, thrown by the work. `sending` is the sentence to say if what was sent
    /// changes the device and met silence -- an operation gives its own, since what the reader is to check
    /// afterwards differs from one to the next -- and nil for a read.
    public init(_ error: any Error, sending: String?) {
        // A client retired since the device was let go of sent nothing (`DeviceLetGo`): the request was for the
        // device let go of, as surely as an answer that came back across the let-go.
        if error is DeviceLetGo {
            self = .letGoMeanwhile
            return
        }
        guard let error = error as? any DeviceError else {
            self = .refused(nil, sentence: DeviceFailure.explanation(of: error))
            return
        }
        guard error.failure == .silent else {
            self = .refused(error.failure, sentence: error.explanation)
            return
        }
        if let sending {
            self = .silentAfterSending(sentence: sending)
        } else {
            self = .silentOnARead(sentence: error.explanation)
        }
    }
}

/// What asking a device to record a programme came to, for the app to keep and a screen to say. The first
/// result a driver's operation hands back as a value: where there is something to say, the sentence is in it,
/// and whoever asked says it.
///
/// What an operation says at its own door -- where its driver turns it away before anything is sent -- goes
/// by what the operation hands back, and is one rule for every operation a driver hands the app:
///
/// - One whose result carries a sentence says in that result what its door turned away, and leaves the
///   device's line of what went wrong as it was: nothing was sent, and the line an earlier operation left
///   is not its to write over. Reserving a programme on a television is one. A waiting row sent again is
///   another: what it came to is handed back for the screen the reader asked on, and is nil where there is
///   nothing to say of the row -- one that is another device's, which its driver refuses as it refuses a
///   delete of another's reservation, and one that no longer waits. Changing a television's reservation is
///   a third (`Altered`), nil for a row of another device in the same way, and deleting one, on either
///   device, a fourth (`Altered` too). Reserving on the recorder hands back the same `Reserved`, and
///   changing one of its reservations the same `Altered`, nil for another device's row too.
/// - One that hands a screen nothing to say says nothing at its door: a sending of what waits, a read of
///   the list.
///
/// What was sent and failed is written on the line by the link, whichever operation it was
/// (`DeviceLink.say`), and what the check before an operation writes there is the check's; an operation
/// with a result says either again in it. A row a delete or a change finds gone or changed in the list just
/// read, or that the device answers it does not hold, is said in its result alone: the read that found it has
/// cleared the line.
///
/// Again means as the line holds it once the operation is over, and not as the operation wrote it: the
/// result is read off the line. So a read before a delete or a change that met silence the link does not
/// say -- the device known to be away already, its silence said once (`LinkDriver.takesSilenceOnARead`) --
/// leaves the line as it was, and the result repeats whatever is there, which can be what another operation
/// left: that something it sent may have arrived, among them. Both devices go by that, the television's
/// change and delete as the recorder's.
public enum Reserved: Sendable, Equatable {
    /// The device holds it: made now, or found there already. `saying` is what there is to add, in the
    /// device's own sentence -- that it was there already; what making it did beyond itself (another
    /// reservation left marked as sharing its time, the new one marked so itself) -- and nil for nothing.
    case made(saying: String?)
    /// Kept on the phone, and held for a question (`PendingReservation.question`): making it would stop other
    /// reservations from recording, which the reason on the row names, or would put it beside others made by their
    /// times at the same station and start, which the reason counts, or both. Nothing was made. It is for the reader
    /// to say whether to make it all the same, which sending the row again is: the consent is to the reason as it
    /// stands on this row.
    case asks(PendingReservation)
    /// Kept on the phone and not on the device: the row as it waits now, and what to say of it. With a reason
    /// on the row it waits for the reader, and `saying` is that reason, which the device turned it down
    /// with -- or, where the row was sent again and nothing could be asked about it, why it was not sent.
    /// With none it goes by itself the next time what waits is sent.
    case waiting(PendingReservation, saying: String)
    /// Not kept, and not known to have been made, and why.
    case notDone(String)
}

/// What asking a device to change a reservation it holds, or to delete one, came to, for a screen to say: a
/// result with its sentence, as `Reserved` is, and under the same rule for what its door turns away. A change
/// or a delete is made or it is not, and nothing of it is kept on the phone to go later, so there are two
/// cases and no third.
public enum Altered: Sendable, Equatable {
    /// The device holds the reservation as it was asked to, or no longer holds it. `saying` is what there is
    /// to add, in the device's own sentence -- reservations a change left marked as losing to others, the
    /// changed one itself among them -- and nil for nothing, as for every delete.
    case done(saying: String?)
    /// Not done, or not known to have been, and why.
    case notDone(String)
}

/// What pressing a key of a device's remote came to, for a screen to say: a result as `Altered` is, under the
/// same rule for what its door turns away (`Reserved`). Nothing of a key is kept on the phone to go later: a key
/// that was not sent is not sent by itself afterwards. Also what a recording played on the television came to
/// (`TVDriver.play`), and the television switched to a station (`TVDriver.tune`): each an instruction to a device
/// that may be in standby, as a key is.
public enum Pressed: Sendable, Equatable {
    /// The device took the key. Of the way to the recorder's recordings list (`RecorderDriver.openTheRecordings`),
    /// which is several keys: the list is open, its last key taken. A way whose key the recorder answered 880 part
    /// way is in standby (below), with the keys before it sent. Of a play on the television, or a station switched
    /// to: the television took it.
    case pressed
    /// Nothing was sent: the device is in standby, and a key other than its power key is not sent to one. A
    /// recorder is not switched on by a key: Sony's own app asks the reader first, and switching a recorder on
    /// can light the television wired to it, so the screen is to ask, and to call
    /// `RecorderDriver.switchOnAndPress` once the reader says yes. A television in standby is pressed its power
    /// key alone (`TVDriver.press`): a television was seen to light its panel for keys other than that one.
    ///
    /// Of the power key: the device was in standby already where it was pressed wanting it there, and nothing
    /// was sent; or a recorder switched on had not said it was on by the end of the wait, and is in standby
    /// still.
    ///
    /// Of a play on the television, or a station switched to: the television is in standby, and nothing was sent,
    /// the request not lighting a panel (`TVDriver.play`, `TVDriver.tune`). The screen is to ask, and to call
    /// `TVDriver.switchOnAndPlay` or `switchOnAndTune` once the reader says yes.
    case inStandby
    /// The device is on by its power key. A recorder that was not on, switched on by the request that does that
    /// (`RecorderDriver.press`, `switchOnAndPress`) with no key sent: sent to a recorder that is on, the power
    /// key switches it off. Or a device that was on already where its power key was pressed wanting it on, to
    /// which nothing was sent: a television's power key switches it on and off by turns, and would have
    /// switched it off.
    case switchedOn
    /// Nothing was sent: the device lists no key of that name. A television's alone, whose keys are the ones its
    /// list gave at its last attach (`TVFacts.remoteKeys`).
    case notListed
    /// Not done, or not known to have been, and why, in the device's or the driver's sentence.
    case notDone(String)
}

/// What a quiet read of a device's power said (`RecorderDriver.power`, `TVDriver.power`), for a screen to show
/// before anything is pressed. Only a clear answer is either: a read that came to anything else hands back no
/// power at all, and the screen shows none. Also what the reader wants of the power, pressing the power key with
/// the screen showing the other (`RecorderDriver.press(_:wanting:)`, `TVDriver.press(_:wanting:)`).
public enum DevicePower: Sendable {
    /// The recorder said `PowerOn`, or the television `active`.
    case on
    /// The device said something else of its power: a recorder in network standby, a television in standby.
    case standby
}

public extension Reserved {
    /// What is left to say of it on a screen that shows the waiting row itself, its reason with it, once the
    /// row has been sent again there: the reservations tab says this. Nil where the screen says it all.
    ///
    /// A row that was made has left what waits, and what there is to say of it is the sending's to say, as
    /// of any row that had been waiting. A row held for a question is said by its reason, whole: on that
    /// screen the answer only ever comes with a sentence the reader did not press on, and sending the row
    /// once more is the consent to it. A row that waits says its own reason, so only
    /// another sentence is left to say: why it was not sent, or how it goes by itself.
    var besideItsRow: String? {
        switch self {
        case .made: nil
        case .asks(let row): row.problem
        case .waiting(let row, let saying): saying == row.problem ? nil : saying
        case .notDone(let why): why
        }
    }

    /// Whether a row that waits is left for the reader with a reason this result has not said: it carries
    /// one, and that reason is not what is being said. Such a row was not sent at all -- `saying` is why
    /// nothing could be asked about it -- and the reason it was held with before still stands, so it does
    /// not go by itself the next time what waits is sent. A screen that said `saying` and went on as for any
    /// reservation kept would have it read as one that does: the programme's sheet stays open on the row.
    ///
    /// Not so for a row with no reason, which goes by itself, nor for one whose reason is what is being
    /// said, which the reader has then been told. The comparison `besideItsRow` makes, as a yes or a no.
    var leftForTheReader: Bool {
        switch self {
        case .waiting(let row, let saying): row.problem != nil && row.problem != saying
        case .made, .asks, .notDone: false
        }
    }
}

/// What an operation asked of a device is made of, whichever device it is, beside the check before it (`check`)
/// and what silence leaves behind (`lost`), which are the link's already: the line on the screen while it is
/// out, and what is said and done about the way it failed. `run` is the four in the order a read of one request
/// keeps. An operation a driver hands the app goes through the same four in the drivers' one skeleton
/// (`OperationDriver.asked`), which hands it the driver's own client: the television's deletes and changes of its
/// reservations, its writes to a recording, its keys and what is shown on it, and the recorder's operations on its
/// recordings, its keyword conditions and its remote, with the write of a delete and of a change of its
/// reservations, the list read before it and after it as any read of the list is. What waits is sent in rounds of
/// its own. One of several requests can be written on the parts themselves, as the recorder's reservation is.
extension DeviceLink {
    /// Runs `body` under a line of its own on the host's screen, taken away when it ends; with no text, under
    /// whatever line is up already. `body` is handed the line's token, to say how far it has got, or nil with
    /// no line or no host. The host is read once, here: the line is taken away from the host it was put up
    /// on, though the link has another by then, or none.
    public func underALine<T>(_ text: String?, _ body: @MainActor (Activities.Token?) async -> T) async -> T {
        let owner = owner
        let line = text.flatMap { owner?.beginActivity($0) }
        defer { if let line { owner?.endActivity(line) } }
        return await body(line)
    }

    /// Puts how something that was sent failed where the screens read it, and leaves the link where silence
    /// leaves it: given up until the network changes or the reader asks. The device is lost before the line is
    /// written. Silence on something sent is always said, in the operation's sentence: it may have arrived.
    /// Silence on a read is the device's rule (`LinkDriver.takesSilenceOnARead`): where the driver says no,
    /// nothing is touched, neither the link nor the line. A refusal is said in the device's words and the
    /// device kept: it was not silence, and its driver keeps what the refusal says of the device
    /// (`LinkDriver.saidRefusal`). Nothing is said for what was not sent: the check has said it.
    ///
    /// Apart from telling what a failure is (`OperationFailure.init`), so that an operation handed an outcome
    /// rather than an error can say it here all the same. Hands back what it was given, for a caller that
    /// tells, says and answers in one expression.
    ///
    /// `since` is the count an operation noted as it began (`generation`). When the device was let go of since
    /// then, silence is not the device's in play: silence on something sent is still said, since it may have
    /// arrived whatever became of the device, but loses nobody, and silence on a read is neither said nor taken.
    /// A refusal of something sent is said as ever: it is the answer to what the reader asked for. A read's
    /// (`ofARead`) is not, any more than what a read that went through brought back: it is about the device let
    /// go of, and the line is the newcomer's. A client made anew for the same device meanwhile moves nothing.
    public func say(_ failure: OperationFailure, since generation: Int? = nil,
                    ofARead: Bool = false) -> OperationFailure {
        let letGo = generation.map { letGo(since: $0) } ?? false
        switch failure {
        case .notSent, .letGoMeanwhile:
            break
        case .refused(let kind, let sentence):
            guard !(letGo && ofARead) else { break }
            owner?.problem = sentence
            driver.saidRefusal(kind)
        case .silentAfterSending(let sentence):
            if !letGo { lost() }
            owner?.problem = sentence
        case .silentOnARead(let sentence):
            guard !letGo, driver.takesSilenceOnARead(self) else { break }
            lost()
            owner?.problem = sentence
        }
        return failure
    }

    /// One thing asked of the device, as the reader asked for it: under `line` when it has one of its own, the
    /// device made sure of first (`check`), then `work`. What `work` returned, or how it failed.
    ///
    /// The line goes up before the check, so that the screen says what was asked for from the moment it was.
    /// When the check says no, `work` is not run and nothing more is written: the line of what went wrong is
    /// the check's. Going through clears that line; it is not cleared on the way in, where it would wipe the
    /// failure of the request before. A failure is said (`say`). `sending` is the sentence for silence met by
    /// what changes the device, nil for a read. `work` is handed the client that was in hand as the check was
    /// asked (`check`), which `evenIfRecent` is handed to.
    ///
    /// `since` is the count the operation noted as it began (`generation`), nil for one that does not ask. When
    /// the device was let go of since then, what `work` returned is not handed back and the line is not cleared
    /// (`OperationFailure.letGoMeanwhile`), and a failure is said by that count (`say(_:since:ofARead:)`), a read
    /// being one with no `sending`. A client made anew for the same device meanwhile lets go of nothing, and the
    /// value is handed back.
    ///
    /// The three reads that go through it -- each device's reservations and the television's recordings -- are the
    /// skeleton's read (`OperationDriver.asked` with `Asking.aRead`) in all but one thing: `work` is handed the
    /// client as it is, of whatever kind, and a read that makes nothing of it goes through with nothing, clearing
    /// the line, where the skeleton turns a client not of its driver's kind away before `work`, with a sentence
    /// and the line left. So they stay here.
    public func run<T>(line: String? = nil, sending: String? = nil, evenIfRecent: Bool = false, since: Int? = nil,
                       _ work: @MainActor (_ client: any LinkClient) async throws -> T)
        async -> Result<T, OperationFailure> {
        // Read once, as the line's is: what went wrong is cleared on the host the operation began under.
        let owner = owner
        return await underALine(line) { _ in
            switch await self.check(evenIfRecent: evenIfRecent) {
            case .notUp(let why):
                return .failure(.notSent(why))
            case .up(let client):
                do {
                    let value = try await work(client)
                    if let since, self.letGo(since: since) { return .failure(.letGoMeanwhile) }
                    owner?.problem = nil
                    return .success(value)
                } catch {
                    return .failure(self.say(OperationFailure(error, sending: sending), since: since,
                                             ofARead: sending == nil))
                }
            }
        }
    }
}

extension OperationFailure {
    /// What the link said of it on the line, for a result to say again; nil for what the link says nothing of
    /// there, a check's no and a device let go of.
    var sentence: String? {
        switch self {
        case .refused(_, let sentence), .silentAfterSending(let sentence), .silentOnARead(let sentence): sentence
        case .notSent, .letGoMeanwhile: nil
        }
    }
}

// MARK: - one thing the reader asked, on either device

/// What is asked through `OperationDriver.asked`, for the check before it and for its failure: a read of a list,
/// or something that acts on the device, `sending` being the sentence for its silence -- nil where that is said as
/// a read's, for the question a delete asks before it.
///
/// Or something that acts on the device after asking it what it goes by, in the same turn and under the one check
/// (`aWriteAfterAsking`): silence is a read's until the work has begun to send (`Sending.begin`), and `sending`'s
/// from then on. The line of what went wrong is then the work's to clear, as each of its requests goes through,
/// as the line of a question and a write asked one after the other is cleared after each; `asked` does not clear it
/// once the work is over. The television's operations are written so: its delete and its change read the list
/// first, a write to a recording reads the recordings, a key and anything shown read the power.
enum Asking {
    case aRead
    case aWrite(sending: String?)
    case aWriteAfterAsking(sending: String, from: Sending)

    /// The sentence for silence met now: nil while it is a read's.
    @MainActor
    var silence: String? {
        switch self {
        case .aRead: nil
        case .aWrite(let sending): sending
        case .aWriteAfterAsking(let sending, let from): from.begun ? sending : nil
        }
    }
}

/// Where an operation asked as `Asking.aWriteAfterAsking` marks that what it asks from now on acts on the device.
@MainActor
final class Sending {
    private(set) var begun = false

    func begin() { begun = true }
}

/// What an operation asked through `asked` came to.
enum Asked<T> {
    /// It went through, and what it brought back.
    case went(T)
    /// Something that acts on the device, not sent after the check before it, and why, for its result
    /// (`OperationDriver.whyNotSent`); or turned away part way (`TurnedAway`).
    case notSent(String)
    /// The check said no, or what was asked failed, as the link tells it.
    case failed(OperationFailure)

    /// Whether it went through.
    var wentThrough: Bool {
        if case .went = self { return true }
        return false
    }

    /// Whether what was sent met silence: it may have arrived.
    var silentAfterSending: Bool {
        if case .failed(.silentAfterSending) = self { return true }
        return false
    }
}

/// Thrown by a step of an operation that turns the rest of it away before a later request, with the sentence
/// for its result: nothing more is sent, and the link says nothing of it. Thrown too by a write the device answered
/// with what the operation is to say itself (`RecorderDriver.whyNotWritten`).
struct TurnedAway: Error {
    let why: String
}

/// What a driver answers for the operations asked of its device through `asked`, where the two devices differ:
/// the client a request goes on, whether something that acts on the device may be sent once the check before it
/// has answered, and what a result says where it was not, or failed. The rest of an operation -- the line, the
/// check, the device let go of, how a failure is told and said -- is the same for both, and written once, here.
@MainActor
protocol OperationDriver: LinkDriver {
    /// The kind of client the driver's requests go on.
    associatedtype Client

    /// The client to send on, once the check before an operation has said the device is up; nil where there is
    /// none of the driver's kind. `checked` is the one the check was asked with, which the recorder's sends on.
    /// The television's sends on the link's client as it is once the check has answered, as its operations did
    /// before they went through here (`TVDriver.readNow` says why that was kept).
    func client(checked: any LinkClient, on link: DeviceLink) -> Client?
    /// What the result says where there is no such client: the recorder's, that the app is not connected
    /// (`LinkDriver.whyNotConnected`); the television's, what the line holds, or that.
    func whyNoClient(on link: DeviceLink) -> String
    /// Whether something that acts on the device may be sent, read after the check before it has answered: the
    /// link's rule (`DeviceLink.mayBeSent`), to which the television's adds that no registration is wanted.
    func mayBeSent(on link: DeviceLink) -> Bool
    /// Why it may not, for the result. The recorder's puts what its check heard on the line as well; the
    /// television's says what the line holds, or that the app is not connected.
    func whyNotSent(on link: DeviceLink) -> String
    /// What something that acts on the device says when the device it was asked of was let go of on the way:
    /// the recorder's goes by what took its place (`RecorderDriver.whyLetGo`); the television's says that the
    /// app is not connected.
    func whyLetGo(on link: DeviceLink) -> String
    /// What a result says of a failure as the link tells it, the line being the one of `owner`, the host the
    /// operation began under. A refusal and silence on something sent are said in their own sentences by both;
    /// so is a read's silence by the recorder, whose link says it unless the recorder was known to be away
    /// already. The television's says what the line holds there, which is that sentence where the link said it,
    /// and what an earlier operation left where it did not -- a television the session no longer has connected
    /// (`TVDriver.takesSilenceOnARead`). A check's no is what the check left on the line, or that the app is not
    /// connected.
    func sentence(for failure: OperationFailure, onTheLineOf owner: (any LinkHost)?) -> String
}

extension OperationDriver {
    /// One thing the reader asked of the device, as `DeviceLink.run` makes it, written out so that what is asked
    /// in it can be the operation's own: under `line` -- nil for a step of an operation that has put up its own,
    /// or for one that puts up none --, the device made sure of first (`DeviceLink.check`), then `work`, handed the
    /// line's token and the client to send on (`client(checked:on:)`). What `work` returned, or why not: the check
    /// said no -- it has said why -- or `work` was turned away part way (`TurnedAway`), or failed, which is said
    /// (`DeviceLink.say`), silence on something sent in the sentence `asking` gives. Going through clears the line
    /// of what went wrong, once `work` is over, unless `asking` leaves that to the work.
    ///
    /// After a check that heard something in place of the device saying which it is -- busy with somebody else, a
    /// fault (`DeviceLink.heardInstead`) -- nothing goes: a read fails with what it heard, which the link says;
    /// something that acts on the device is not sent (`mayBeSent(on:)`), and the result says why
    /// (`whyNotSent(on:)`). The check after such a check asks however lately the device answered
    /// (`DeviceLink.checksAgain`).
    ///
    /// `began` is the count the operation noted at its door (`DeviceLink.generation`): what is asked is for the
    /// device in play then. Something that acts on it, let go of by the time the check has answered, is not sent,
    /// and says why (`whyLetGo(on:)`), whatever the check said; so too what was handed to the client and waited its
    /// turn there, which the client, retired with the device it was made for, does not send (`LinkClients`) -- a
    /// read is then let go of meanwhile, as below. What was sent before the let-go, and what comes back once the
    /// device has been let go of, is about that one: a read's list is not handed back
    /// (`OperationFailure.letGoMeanwhile`), something that acts on it is done, and the line, which is the
    /// newcomer's, is not cleared either way; a failure is said by that count (`DeviceLink.say(_:since:ofARead:)`),
    /// silence on something sent losing nobody. `work` reads the count too, for what it keeps. A client made anew
    /// for the same device meanwhile lets go of nothing. With no count -- the television's operations, which do not
    /// ask -- none of that is asked; what the retired client did not send still says why (`whyLetGo(on:)`).
    ///
    /// `leavingTheLine` is for a request the line of what went wrong is not about. One of a run over many
    /// recordings (`RecorderDriver.asked(in:_:_:)`), whose recordings come and go under whatever that line holds:
    /// going through does not clear it, and a refusal is handed back and not said, being the run's to list beside
    /// that recording. And a read made for a screen that only shows what it brings, which the reader did not ask
    /// for (`TVDriver.readTheDisk`): going through leaves what the last operation left there, and a refusal is
    /// handed back and not said, being the answer to nothing asked. Everything else is as for any request: what the
    /// check says, what was heard in place of the device, and silence, which is said.
    func asked<T>(_ line: String?, _ asking: Asking, on link: DeviceLink, since began: Int?,
                  leavingTheLine: Bool = false,
                  _ work: @MainActor (Activities.Token?, Client) async throws -> T) async -> Asked<T> {
        let owner = link.owner
        let read: Bool, clears: Bool
        switch asking {
        case .aRead: (read, clears) = (true, !leavingTheLine)
        case .aWrite: (read, clears) = (false, !leavingTheLine)
        case .aWriteAfterAsking: (read, clears) = (false, false)
        }
        func letGo() -> Bool { began.map { link.letGo(since: $0) } ?? false }
        return await link.underALine(line) { token in
            switch await link.check(evenIfRecent: link.checksAgain) {
            case .notUp(let why):
                // Something that acts on the device, let go of while the check was out, says so, as a reservation
                // does: what the check met was the device let go of.
                if !read, letGo() { return .notSent(self.whyLetGo(on: link)) }
                return .failed(.notSent(why))
            case .up(let checked):
                guard let client = self.client(checked: checked, on: link) else {
                    return .notSent(self.whyNoClient(on: link))
                }
                if !read {
                    guard !letGo() else { return .notSent(self.whyLetGo(on: link)) }
                    guard self.mayBeSent(on: link) else { return .notSent(self.whyNotSent(on: link)) }
                }
                do {
                    if read, let heard = link.heardInstead { throw heard }
                    let value = try await work(token, client)
                    if letGo() { return read ? .failed(.letGoMeanwhile) : .went(value) }
                    if clears { owner?.problem = nil }
                    return .went(value)
                } catch let away as TurnedAway {
                    return .notSent(away.why)
                } catch {
                    let failure = OperationFailure(error, sending: asking.silence)
                    // Not sent: the client was retired, the device let go of while the write waited its turn.
                    if !read, failure == .letGoMeanwhile { return .notSent(self.whyLetGo(on: link)) }
                    if leavingTheLine, case .refused = failure { return .failed(failure) }
                    return .failed(link.say(failure, since: began, ofARead: read))
                }
            }
        }
    }

    /// Throws why nothing more is to be sent for an operation that began at `began`, part way through: the device
    /// let go of since (`whyLetGo(on:)`), or not to be sent to now (`whyNotSent(on:)`) -- a check meanwhile heard
    /// something else than the device saying which it is. A step of an operation asks it before each later request,
    /// as one that waits for the device it has switched on does.
    func mayGoOn(_ link: DeviceLink, since began: Int) throws {
        guard !link.letGo(since: began) else { throw TurnedAway(why: whyLetGo(on: link)) }
        guard mayBeSent(on: link) else { throw TurnedAway(why: whyNotSent(on: link)) }
    }

    /// What a write asked through `asked` came to, for its result: done, or not, saying why. What was sent and
    /// failed is the link's sentence on the line; where the check before it said no, whatever it left there, and
    /// that the app is not connected where it left nothing -- the reservations' rule (`Reserved`). As the driver
    /// says it (`sentence(for:onTheLineOf:)`).
    func altered<T>(_ came: Asked<T>, on link: DeviceLink) -> Altered {
        switch came {
        case .went:
            .done(saying: nil)
        case .notSent(let why):
            .notDone(why)
        case .failed(let failure):
            .notDone(sentence(for: failure, onTheLineOf: link.owner))
        }
    }
}
