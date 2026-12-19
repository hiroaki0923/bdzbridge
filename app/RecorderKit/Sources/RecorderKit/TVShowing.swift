import Foundation

/// What is put on the television's screen by `avContent.setPlayContent` (`ScalarClient.setPlayContent`): the steps
/// every such request goes through, whatever it shows. A recording of the television's disk is played so
/// (`TVDriver.play`, in `TVRecordings.swift`), and a station is switched to so from a programme of the guide that
/// is on the air (`TVDriver.tune`, in `TVTuning.swift`): the same request with a station's uri, through the same
/// steps with a `find` of its own.
///
/// A television in standby answers the request 40005 and stays dark (`docs/bravia-api.md`), and the app does not
/// light a panel the reader did not ask to have lit: the power is read first, and one in standby is sent nothing,
/// for the screen to ask. Only the reader's yes switches it on, by its power key, as the remote does.
extension TVDriver {
    /// The line on screen while the television is switched on, once the reader has said yes, to show what was
    /// asked for: a recording played or a station switched to. It says which device, beside the recorder's own.
    public static let switchingOnLine = "テレビの電源を入れています"

    /// Said where a television in standby lists no power key: nothing here can switch it on, so nothing is asked.
    public nonisolated static let cannotSwitchOn = "テレビの電源が切れています。このテレビは RecBridge から電源を"
        + "入れられないため、テレビのリモコンで電源を入れてから、もう一度お試しください。"
    /// Said where a television switched on for this has not said it is on by the end of the wait, or said so and
    /// turned the request down for want of power all the same: nothing more is sent.
    public nonisolated static let notOnInTime = "テレビの電源が時間内に入りませんでした。テレビの画面を確かめてから、"
        + "もう一度お試しください。"

    /// The wait for a television switched on by its power key: its power read once every `powerLookEvery`,
    /// `powerLooks` times at most, and once it says it is on, `settleAfterPowerOn` before the request. Provisional
    /// until measured: how long a television takes from its power key to saying it is on, and from that to taking a
    /// play, has not been measured, so the numbers are a guess with room in it, kept here in one place.
    nonisolated static let powerLookEvery = Duration.seconds(1)
    nonisolated static let powerLooks = 15
    nonisolated static let settleAfterPowerOn = Duration.seconds(3)

    /// What a play came to, for the screen to say -- taken (`Pressed.pressed`); not sent to a television in standby,
    /// for the screen to ask whether to switch it on (`Pressed.inStandby`); or not done, and why -- and whether the
    /// list it was found in is to be read again.
    public typealias Played = (pressed: Pressed, readAgain: Bool)

    /// What is to be shown, as `find` makes it out on the television just before it is sent: the uri to send, as
    /// the television's own list gives it, or the result to end with, nothing sent.
    enum Showing {
        case uri(String)
        case notSent(Played)
    }

    /// Whether the television lists its power key, which switching it on is pressing.
    var listsAPowerKey: Bool { facts.remoteKeys.contains { $0.name == Self.powerKey } }

    /// The steps of showing something on the television, past the door of the step that asks for it, under `line`:
    /// the television made sure of first, as before any operation (`DeviceLink.ensureUp`), which asks which
    /// television answers before anything that carries the cookie goes; a check that said no, or heard something
    /// else than the television saying which it is, has nothing sent, and the result says what it left on the line.
    ///
    /// Then the power (`ScalarClient.powerStatus`), unless the television said it was active within
    /// `powerKnownFor`, as before a key. A television that says it is in standby is sent nothing more, and the
    /// result says so (`Pressed.inStandby`), or, where it lists no power key, that it cannot be switched on from
    /// here (`cannotSwitchOn`). Then `find`, which reads what it has to and makes out the uri, or the result to end
    /// with; a read that goes through clears the line of what went wrong. Then the request, once. A television that
    /// answers it 40005 has gone to standby since it said it was on: in standby as above, and its power no longer
    /// known. Taken, `taken` is called, and the television is known to be on.
    ///
    /// With `switchingOn`, the reader has said yes to switching it on: the power is read whatever was known of it,
    /// so that a television switched on meanwhile with its own remote is sent no power key, which would switch it
    /// off. One in standby is sent its power key once `find` has made out what to show, and its power read after
    /// each `powerLookEvery`, `powerLooks` times at most, until it says it is on; then `settleAfterPowerOn`, and the
    /// request. One that has not said so by then is sent nothing more, and nor is the request sent again where it
    /// is answered 40005 after the wait: either is said (`notOnInTime`). Every request after a pause goes only to
    /// the television the step began with, and only while it may be sent to.
    ///
    /// Silence before anything was sent is a read's, said and given up on as the link says one. Silence once the
    /// key or the request has gone may be one that arrived, and is said as a key's silence is
    /// (`instructionMayHaveArrived`), where to look being the television's screen; nothing is sent again. Any other
    /// refusal is said in the television's words, on the line and in the result, and one for the cookie puts down
    /// that the registration is wanted (`say`); a disk that is away, 41020, has the list read again.
    func show(under line: String, switchingOn: Bool, on link: DeviceLink,
              find: @MainActor (ScalarClient) async throws -> Showing, taken: @MainActor () -> Void) async -> Played {
        let owner = link.owner
        let began = link.generation
        return await link.underALine(line) { _ -> Played in
            guard await link.ensureUp(evenIfRecent: link.checksAgain), self.mayBeSent(on: link),
                  let client = link.client as? ScalarClient else {
                return (.notDone(owner?.problem ?? self.whyNotConnected), false)
            }
            var sending = false
            do {
                var power = DevicePower.on
                if switchingOn || !self.isKnownActive(link) {
                    power = try await client.powerStatus() == "active" ? .on : .standby
                    owner?.problem = nil
                    self.activeAt = power == .on ? (Date(), link.generation) : nil
                    if power == .standby, !switchingOn { return (self.inStandbyToShow, false) }
                }
                let uri: String
                switch try await find(client) {
                case .uri(let found): uri = found
                case .notSent(let played): return played
                }
                owner?.problem = nil
                if power == .standby {
                    sending = true
                    guard try await self.switchOn(client, link, since: began) else {
                        return (.notDone(Self.notOnInTime), false)
                    }
                    try self.mayGoOn(link, since: began)
                }
                sending = true
                do {
                    try await client.setPlayContent(uri: uri)
                } catch let error as any DeviceError where error.failure == .needsPower {
                    self.activeAt = nil
                    return (switchingOn ? .notDone(Self.notOnInTime) : self.inStandbyToShow, false)
                }
                self.activeAt = (Date(), link.generation)
                taken()
                owner?.problem = nil
                return (.pressed, false)
            } catch let error as any DeviceError where error.failure == .silent {
                guard sending else {
                    self.say(error, on: link)
                    return (.notDone(owner?.problem ?? self.whyNotConnected), false)
                }
                _ = link.say(.silentAfterSending(sentence: Self.instructionMayHaveArrived))
                return (.notDone(Self.instructionMayHaveArrived), false)
            } catch is DeviceLetGo {
                // Not sent: the client was retired, as for a delete of a reservation.
                return (.notDone(Self.notConnected), false)
            } catch let stopped as NotGoingOn {
                return (.notDone(stopped.why), false)
            } catch {
                self.say(error, on: link)
                let said = (error as? any DeviceError)?.explanation ?? String(describing: error)
                if case ScalarError.rpc(_, _, 41020, _) = error { return (.notDone(said), true) }
                return (.notDone(said), false)
            }
        }
    }

    /// What a television in standby comes to when it was not to be switched on: the screen's question, or, where
    /// it lists no power key, that it cannot be switched on from here.
    private var inStandbyToShow: Pressed { listsAPowerKey ? .inStandby : .notDone(Self.cannotSwitchOn) }

    /// The power key, and then the power read after each `powerLookEvery`, `powerLooks` times at most, until the
    /// television says it is on, and then `settleAfterPowerOn`: whether it said so. Once the key has gone the power
    /// is not known until it is read.
    private func switchOn(_ client: ScalarClient, _ link: DeviceLink, since began: Int) async throws -> Bool {
        guard let key = facts.remoteKeys.first(where: { $0.name == Self.powerKey }) else { return false }
        try mayGoOn(link, since: began)
        activeAt = nil
        try await client.sendKey(key.code)
        for _ in 0..<Self.powerLooks {
            try await pause(Self.powerLookEvery, link)
            try mayGoOn(link, since: began)
            guard try await client.powerStatus() == "active" else { continue }
            activeAt = (Date(), link.generation)
            try await pause(Self.settleAfterPowerOn, link)
            return true
        }
        return false
    }

    /// Throws why nothing more is to be sent, part way through a step that began at `began`: the television let go
    /// of since, or not to be sent to now -- a check meanwhile heard something else than the television saying
    /// which it is.
    private func mayGoOn(_ link: DeviceLink, since began: Int) throws {
        guard !link.letGo(since: began) else { throw NotGoingOn(why: Self.notConnected) }
        guard mayBeSent(on: link) else { throw NotGoingOn(why: link.owner?.problem ?? whyNotConnected) }
    }

    /// The link's pause between two looks. One cut short ends the step, with nothing more sent.
    private func pause(_ time: Duration, _ link: DeviceLink) async throws {
        do {
            try await link.environment.pauseBetweenLooks(time)
        } catch {
            throw NotGoingOn(why: Self.notOnInTime)
        }
    }
}

/// Thrown by a step of showing something that turns the rest of it away before a later request, with the sentence
/// for its result: nothing more is sent, and the link says nothing of it.
private struct NotGoingOn: Error {
    let why: String
}
