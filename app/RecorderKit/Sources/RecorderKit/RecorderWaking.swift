import Foundation

extension RecorderDriver {
    // MARK: - waking

    /// The magic packet, then waiting for the recorder to answer; a BDZ-FBT4100 is back in about ten seconds.
    /// The wait goes on in a task of its own whatever becomes of the caller: a pull on the list abandoned half
    /// way must not leave the app given up on a recorder that is coming up. The line of what went wrong is
    /// cleared as it begins and says so when the recorder does not answer, but for a line that says something
    /// sent may have arrived, which stays as it is.
    ///
    /// It ends at the next probe once its client is retired -- the recorder let go of: another chosen, another
    /// that described itself on a connect -- and says nothing, since what let go of the recorder says why and the
    /// line is the newcomer's; no packet goes for the recorder let go of from then on. Its task is never
    /// cancelled, so a waking that comes to nothing so is one whose client was retired. Nor does it say anything
    /// when its time is up before that probe, the recorder let go of during its last wait.
    public func wakeAndAttach(_ link: DeviceLink, client: any LinkClient) async -> Bool {
        // Either MAC is enough to wake by, as it is for the packet the attempt sends: one on Wi-Fi may be known by
        // its wireless MAC alone.
        guard link.session.unreachable, canWake(link) else { return false }
        let began = link.generation
        sendPacket(link)   // again: the attempt sends one too, and a second costs nothing
        let owner = link.owner
        // Nothing is wrong yet, so nothing on screen should say there is; but that something sent may have arrived
        // is still all the reader has to go by.
        if !Self.saysItMayHaveArrived(owner?.problem) { owner?.problem = nil }
        link.session.beginWaking()
        let activity = owner?.beginActivity(Self.wakingLine(0))
        defer {
            link.session.endWaking()
            if let activity { owner?.endActivity(activity) }
        }
        let limit = wakingLimit, interval = wakingInterval
        let outcome = await Task {
            await Waking.waitForAnswer(from: client, limit: limit, interval: interval,
                                       resend: { @MainActor in
                                           if !link.letGo(since: began) { self.sendPacket(link) }
                                       },
                                       waited: { @MainActor seconds in
                                           guard let activity else { return }
                                           owner?.updateActivity(activity, to: Self.wakingLine(seconds))
                                       })
        }.value
        if outcome == .answered {
            return await attach(link, client: client, what: Self.connectingLine, timeout: probeTimeout, quiet: false)
        }
        // The client retired, or the time up with no probe since the let-go: the recorder was let go of, and
        // whatever let go of it has said why.
        if outcome == .cancelled || link.letGo(since: began) { return false }
        if !Self.saysItMayHaveArrived(owner?.problem) {
            owner?.problem = "レコーダーが応答しません。電源とネットワーク接続を確かめてください。"
        }
        return false
    }

    private static func wakingLine(_ seconds: Int) -> String {
        "レコーダーを起動しています（\(seconds) 秒）"
    }

    // MARK: - a recorder that is not where it was

    /// Looks for the recorder at another address, once, after waking it where it was came to nothing: its
    /// address is a DHCP lease, which the router hands out again after a power cut. It is told from any other by
    /// the MAC kept for waking it, the tail of its UDN. When found, the address and where the MAC was read move
    /// with it, and it is attached there with a client of its own.
    public func findElsewhere(_ link: DeviceLink) async -> DeviceFailure? {
        guard let moved = await findMoved(link) else { return .silent }
        link.host = moved.host
        // It is the recorder the MAC was read from, which its UDN has just said.
        recorderHost(link.owner)?.macWasReadAt(moved.host)
        let found = makeClient(for: link)
        link.client = found
        return await attach(link, client: found, what: Self.connectingLine, timeout: probeTimeout, quiet: false)
            ? nil : link.whyNotAttached
    }

    private func findMoved(_ link: DeviceLink) async -> RecorderDescription? {
        guard let mac = link.session.mac, macWasReadHere(link) else { return nil }
        let hosts = link.environment.hostsNear(link.host)
        guard !hosts.isEmpty else { return nil }
        let owner = link.owner
        // The waking's failure is not the last word yet: it is put back if the search finds nothing either.
        let failure = owner?.problem
        owner?.problem = nil
        link.session.beginWaking()
        let activity = owner?.beginActivity("レコーダーを探しています")
        defer {
            link.session.endWaking()
            if let activity { owner?.endActivity(activity) }
        }
        let moved = await link.environment.findRecorder(mac, hosts)
        if moved == nil { owner?.problem = failure }
        return moved
    }

    /// Whether the MAC is the one the recorder at this address reported, or nobody knows where it was read.
    /// After the reader types another recorder's address the MAC is still the old one's until the new one
    /// answers, and the search would quietly go back to the recorder just left.
    private func macWasReadHere(_ link: DeviceLink) -> Bool {
        guard let readAt = recorderHost(link.owner)?.macReadAt else { return true }
        return readAt == link.host
    }
}
