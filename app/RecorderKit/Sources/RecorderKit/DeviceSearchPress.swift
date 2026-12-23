import Foundation

/// What a press of the search reaches of the phone it was made on, given by the app: the addresses, the way out,
/// the clock and the log. In the demo they are the demo's own, and nothing here is on the LAN.
@MainActor
public struct SearchEnvironment {
    /// The addresses of the Wi-Fi the phone is on at this moment, none on none. Read anew each time, since the
    /// reader may be minutes over the system's question, and the phone off the Wi-Fi or on another by the end.
    public var addresses: () -> [String]
    /// What requests go through, both kinds: made anew for each look, and once for the single requests after one
    /// that was turned away. One that keeps no cookies and follows no redirect.
    public var transport: () -> any HTTPTransport
    /// How long a request to one address waits for its answer, and its probe a second more (`DeviceSearch.scan`,
    /// `Discovery.turnedAway`).
    public var timeout: TimeInterval
    /// Lets time go by between one single request and the next.
    public var pause: @Sendable (Duration) async -> Void
    /// Where the press writes what it did, a line at a time (`ScanLog`, which says what a line may hold).
    public var note: (String) -> Void

    public init(addresses: @escaping () -> [String], transport: @escaping () -> any HTTPTransport,
                timeout: TimeInterval = Discovery.probeTimeout,
                pause: @escaping @Sendable (Duration) async -> Void, note: @escaping (String) -> Void) {
        self.addresses = addresses
        self.transport = transport
        self.timeout = timeout
        self.pause = pause
        self.note = note
    }
}

extension DeviceSearch {
    /// What a press tells of itself as it goes, for a screen to show.
    public enum Step: Sendable, Equatable {
        /// A look through this many addresses has begun.
        case looking(addresses: Int)
        /// How far a look has got. Can come after the look it is of is over.
        case progress(done: Int, total: Int)
        /// A device answered. The same one is told of more than once: as it answers, and as its look ends.
        case found(Sighting)
        /// The look was turned away: the local network permission is taken to be in the way. The press goes on.
        case turnedAway
        /// A single request got out: the permission is no longer in the way. Another look follows.
        case letOut
        /// The press is over, and this is what is said of it. The permission is not in the way.
        case over(Outcome)
        /// The press is over with the permission still in the way, and nothing is said of having looked.
        case givenUp
    }

    /// How many single requests one press may come to after a look that was turned away: two minutes of them, a
    /// second apart.
    static let singleRequestsAllowed = 120

    /// One press of the search, from its first look to what is said of it. It looks through the addresses of the
    /// Wi-Fi the phone is on, once and at once, with nothing asked before it, and what it found is said as soon
    /// as it has. The first time, iOS asks the reader whether the app may reach the local network. With no Wi-Fi
    /// the press says so and asks nobody.
    ///
    /// Unless that look was turned away (`ScanTally.Counts.mostTurnedAway`): the requests of it the system
    /// turned away outnumber all the rest together, which on a subnet, where the addresses nobody lives at time
    /// out, is taken for a look of which nothing left the device but what the system lets through unasked. The
    /// system "may deny the operation immediately, before the user has responded to the alert" (TN3179), and on
    /// one phone, on 2026-10-06, a first press's look came back with 252 requests turned away at once and one
    /// refused (`docs/design/local-network.md`). A look that found a recorder or a television is said all the same,
    /// whatever its counts: something got out, as it should when the permission is given while the look goes
    /// (not seen). Otherwise nothing is said of having looked. The permission is told to be in the way, and the
    /// press asks again, once a second, at the address the look saw turned away first (`ScanTally.turnedAwayAt`,
    /// `Discovery.turnedAway`) until a request is let out: for what cannot wait for connectivity, the technote
    /// says "add appropriate retry logic". Then the permission is told to be out of the way and it looks again,
    /// and what that look comes to is treated the same way. One count over both kinds of request reads the look,
    /// since the permission is the app's and not a port's; the address asked again is one whose recorder's
    /// request was turned away, and the request is the recorder's, so it asks again exactly what was turned away.
    ///
    /// Never at the address that refused, nor at one fixed beforehand, nor at one whose only request turned
    /// away was the television's: the address let through unasked is asked at port 80 too, and may fail there
    /// with a code read as turned away. The one address on a subnet that was let through behind the question,
    /// on that phone, was the one that refused, and the technote names such addresses: "If your device's DNS
    /// server is on a local network, traffic to it doesn't require local network access." A request to an
    /// address the system turned away is turned away while the permission is in the way, and is let out once
    /// it is given, as the technote says of every operation: "If your program has local network access, the
    /// system allows the operation. If not, the system blocks it." Not yet seen on a phone for the request
    /// asked again.
    ///
    /// The Wi-Fi is read again before each of those requests, and before the look after one that got out. With
    /// none, the press says there is no Wi-Fi and asks nobody more. On another subnet, nothing is sent to the one
    /// the look was made on: the look is made again at once on the new one, in place of that turn's request, and
    /// what it comes to is treated the same way.
    ///
    /// That does not go on without end. The loop is a `for` over the single requests one press is allowed
    /// (`singleRequestsAllowed`): each turn of it makes at most one single request and at most one look, and
    /// nothing gives a turn back, so after its first look a press comes to at most that many single requests
    /// and that many looks. Then the press is given up (`Step.givenUp`).
    ///
    /// It is ended by its task being cancelled, wherever it has got to, and asks nobody and says nothing from
    /// then on. A step on its way at that moment may still be told: the caller, who ended it, drops it.
    ///
    /// What it did goes to the log as it goes (`ScanLog`), in counts and codes, the single requests' among them
    /// -- how the one that got out came back, and the first turned away -- since what the system does behind its
    /// question is seen nowhere but on a phone. `appIsActive` is for the log's first line alone.
    @MainActor
    public static func press(in phone: SearchEnvironment, appIsActive: Bool,
                             tell: @escaping @MainActor @Sendable (Step) -> Void) async {
        // Stopped in the turn it was made in: there is nothing to end, and nobody is asked.
        guard !Task.isCancelled else { return }
        await OnePress(phone: phone, tell: tell).run(appIsActive: appIsActive)
    }
}

/// One press under way, with what it reaches and whom it tells.
@MainActor
private struct OnePress {
    let phone: SearchEnvironment
    let tell: @MainActor @Sendable (DeviceSearch.Step) -> Void

    func run(appIsActive: Bool) async {
        let pressed = phone.addresses()
        guard !pressed.isEmpty else {
            phone.note("press: no Wi-Fi to look round")
            tell(.over(.noWiFi))
            return
        }
        phone.note("press: \(pressed.count) addresses to ask, the app \(appIsActive ? "active" : "not active")")
        guard case .turnedAway(var asking) = await look(through: pressed) else { return }
        // The look was turned away. The address it saw turned away first is asked, a second apart, through a
        // transport of the press's own kind, until a request is let out. How a request came back goes to the log
        // in its status or code: the one that got out, and the first turned away, which the rest that are would
        // only repeat.
        let transport = phone.transport()
        var turnedAwayWritten = false
        for single in 1...DeviceSearch.singleRequestsAllowed {
            await phone.pause(.seconds(1))
            guard !Task.isCancelled, let wifi = wifiStillThere() else { return }
            // The phone is on another subnet now, or the address is its own: nothing of the last look is
            // asked of it. The look is made again on the Wi-Fi it is on, as this turn's.
            guard wifi.contains(asking) else {
                phone.note("single request: none, on another Wi-Fi; looked again, turn \(single)")
                guard case .turnedAway(let next) = await look(through: wifi) else { return }
                asking = next
                continue
            }
            let request = ScanTally(transport)
            let turnedAway = await Discovery.turnedAway(at: asking, transport: request, timeout: phone.timeout)
            // A request ended by the press being stopped comes back as one that was out.
            guard !Task.isCancelled else { return }
            let cameBack = await request.counts.statusesAndCodes
            guard !turnedAway else {
                if !turnedAwayWritten {
                    phone.note("single request: turned away (\(cameBack)), written for the first only")
                    turnedAwayWritten = true
                }
                continue
            }
            phone.note("single request: got out (\(cameBack)), after \(single)")
            tell(.letOut)
            guard let again = wifiStillThere() else { return }
            guard case .turnedAway(let next) = await look(through: again) else { return }
            asking = next
        }
        phone.note("single requests: given up after \(DeviceSearch.singleRequestsAllowed)")
        tell(.givenUp)
    }

    /// The addresses of the Wi-Fi, for a press that has got past its beginning. On none the press is over, and
    /// that is said: what is in the way is the Wi-Fi.
    private func wifiStillThere() -> [String]? {
        let wifi = phone.addresses()
        if !wifi.isEmpty { return wifi }
        phone.note("no Wi-Fi left to look round")
        tell(.over(.noWiFi))
        return nil
    }

    /// How one look through the addresses ended: over, with what it found said or the press stopped meanwhile,
    /// or turned away, with nothing said and the address it saw turned away first, to ask again.
    private enum Look {
        case over
        case turnedAway(at: String)
    }

    /// One look through the addresses, each asked once of each kind, and what was found said as soon as it is
    /// over. A look that was turned away says nothing: the press is still under way then, and what comes next is
    /// the caller's.
    private func look(through hosts: [String]) async -> Look {
        tell(.looking(addresses: hosts.count))
        // A device is told of the moment it answers, so the reader can take it while the rest of the subnet is
        // still being tried. One tally counts both kinds; the address it keeps is from the recorder's.
        let transport = ScanTally(phone.transport(), keepingAddressFrom: Upnp.port)
        let began = ContinuousClock.now
        let tell = tell
        let result = await DeviceSearch.scan(hosts: hosts, transport: transport, timeout: phone.timeout,
                                             progress: { done, total in
            Task { @MainActor in tell(.progress(done: done, total: total)) }
        }, found: { sighting in
            Task { @MainActor in tell(.found(sighting)) }
        })
        // How the requests came back, how many of each kind that made and how long it took, for the log.
        let seconds = String(format: "%.2f", (ContinuousClock.now - began) / .seconds(1))
        let counts = await transport.counts
        let turnedAwayAt = await transport.turnedAwayAt
        let stopped = Task.isCancelled
        phone.note("search: \(counts.summary); recorders \(result.recorders.count); "
                   + "televisions \(result.televisions.count); \(seconds) s" + (stopped ? "; stopped" : ""))
        guard !stopped else { return .over }
        // A look that was turned away and found nobody is not to be said: nothing of it is taken to have left
        // the device but what the system lets through unasked. One that found a recorder or a television is
        // said, whatever the counts. A look turned away has at least one address the system turned away, the
        // first of which the tally kept, to ask again.
        if counts.mostTurnedAway, result.isEmpty, let turnedAwayAt {
            phone.note("search: turned away, nothing said; one address is asked a second")
            tell(.turnedAway)
            return .turnedAway(at: turnedAwayAt)
        }
        // Told again once the look is over, for one whose telling as it answered has not arrived yet: what is
        // said of the press is not to come before the devices it counts.
        for recorder in result.recorders { tell(.found(.recorder(recorder))) }
        for television in result.televisions { tell(.found(.television(television))) }
        // By address: a phone with two interfaces on one subnet asks an address twice, and it is one device.
        let recorders = Set(result.recorders.map(\.host)).count
        let televisions = Set(result.televisions.map(\.host)).count
        let devices = recorders + televisions
        phone.note(devices == 0 ? "said: nothing found" : "said: found \(devices)")
        tell(.over(devices == 0 ? .nothing : .found(recorders: recorders, televisions: televisions)))
        return .over
    }
}
