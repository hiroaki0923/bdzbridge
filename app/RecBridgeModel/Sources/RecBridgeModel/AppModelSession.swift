import Foundation
import RecorderKit

/// The model's side of the connection to the recorder. What is asked of the recorder, when, and what silence
/// leaves behind is RecorderKit's (`DeviceLink`, `RecorderDriver`); what the link tells the app -- the line, the
/// keys in the defaults, the wait for the local network permission, what the recorder said -- is the recorder's
/// host's (`RecorderHost`). What is here is the model's: what the link reaches on the network, the network
/// watcher, and coming and going from the foreground. The rules are set out in docs/design/link.md (機器につなぐ)
/// and held by `SessionRuleTests`.
extension AppModel {
    /// Asks again when the network underneath changes, and only then. The app's watcher (`NWPathMonitor`,
    /// `Surroundings.watchTheNetwork`) reports rather more than that -- an interface going up on its own account,
    /// a route changing -- so the decision is left to the addresses this device holds, which is what actually
    /// says whether the recorder might be nearby. The watcher is the app's, begun once, in the demo too: begun by the
    /// surroundings in play, an app launched in the demo would be left with none after it.
    func watchNetwork() {
        guard networkWatch == nil, appSurroundings.reachesTheLAN else { return }
        // Weak here as well as in the task: the watcher, which the model holds, keeps this handler, and a
        // handler that names `self` only inside the task still holds it strongly.
        networkWatch = appSurroundings.watchTheNetwork { [weak self] in
            Task { @MainActor [weak self] in self?.networkReported() }
        }
    }

    /// Connects, and wakes the recorder first if that is what it needs (`DeviceLink.connect`).
    public func connect() async {
        await recorder.connect()
    }

    /// What the strip says while `anotherTookOver` is set and the app is connected: the recorder's driver's
    /// sentence (`RecorderDriver.tookOverLine`).
    public static let anotherTookOverLine = RecorderDriver.tookOverLine

    /// True once a MAC is known, which is what a magic packet needs.
    var canWake: Bool { session.canWake }

    /// Keeps a MAC the reader typed for waking the recorder, as its host does (`RecorderHost.remember(typedMac:)`):
    /// apart from the ones the recorder reports, which it forgets nothing of and which never replace it. Whether it
    /// was kept. Not for a MAC the app comes by itself, which its host keeps (`RecorderHost.remember(mac:)`).
    @discardableResult
    public func remember(typedMac text: String) -> Bool { recorderHost.remember(typedMac: text) }

    public func forgetMac() { recorderHost.forgetMac() }

    /// The app has stopped being active, or is active again (`ScenePhase`): told at each change, in the turn
    /// it happens and so in order. Nothing goes by it. A scan for a recorder that is under way writes it to
    /// its log (`ScanLog`), where what the system's question about the local network did to the app can be
    /// read afterwards beside how the scan's requests came back. What coming back from the background is
    /// worth is `returnedToForeground`'s to say, as before.
    public func activeChanged(to active: Bool) {
        guard active != appIsActive else { return }
        appIsActive = active
        if scanTask != nil { surroundings.scanLog("phase: \(active ? "active" : "not active")") }
    }

    /// The app has gone to the background, which is what makes coming back worth a reconnect. Only this
    /// counts: Control Centre, the app switcher or a system alert take the app out of `.active` without it
    /// going anywhere, and reconnecting after each sent a magic packet for a glance at the time.
    public func wentToBackground() {
        inBackground = true
        if scanTask != nil { surroundings.scanLog("phase: background") }
        // The line about the queue was for this visit, the television's half of it with the recorder's. Coming
        // back sends the queue again when there is anything to send, and says what became of that. So was the
        // one about another recorder, and why 外す left the television in place.
        closeQueueReport()
        anotherTookOver = false
        whyTheTelevisionStays = nil
        // The slot's read again goes with the app: made after a return, it would come beside the return's own
        // reads. A return that makes no attach leaves it for later again, and the disk known stays as it was read
        // until then.
        recorder.setTheReadLeftForLaterAside()
        // So does a connect a job held off: made once the job ends while the app is away, it would meet silence.
        recorder.dropTheConnectOwed()
        tv?.dropTheConnectOwed()
    }

    /// The app is active again. The recorder may have gone to sleep meanwhile, and connecting again also sends
    /// anything queued. What coming back is worth is the link's to say (`DeviceLink.returned`).
    public func returnedToForeground() async {
        let wasAway = inBackground
        inBackground = false
        // A bulk job waiting between two steps goes on, and makes sure of the recorder itself first.
        recorderHost.letTheJobGoOn()
        // Before any of the reasons not to connect: a day may have gone by while the app was away, with or
        // without a recorder to ask.
        if followTheClock() { await reloadFromCache() }
        // The television's beside the recorder's, so that neither waits for the other's silence, each busy with
        // its own work only.
        let recorderBusy = isBusy, televisionBusy = tvHost?.isBusy ?? false
        let television = Task { await self.tv?.returned(wasAway: wasAway, busy: televisionBusy) }
        let helper = Task { await self.refreshGuideFromTVIfBehind() }
        await recorder.returned(wasAway: wasAway, busy: recorderBusy)
        await television.value
        await helper.value
    }

    /// The watcher's report of the network, looked at again for a while (`DeviceLink.networkReported`), by each
    /// device's link.
    func networkReported() {
        recorder.networkReported()
        tv?.networkReported()
    }

    /// One look at the network (`DeviceLink.networkChangedWhileOpen`): whether it led to an attempt, or to
    /// making sure of the recorder.
    @discardableResult
    func networkChangedWhileOpen() async -> Bool {
        await recorder.networkChangedWhileOpen()
    }

    // MARK: - what the link reaches beyond the recorder

    /// What the links of both devices reach, by the surroundings in play as it is made (`Surroundings`), which the
    /// environment holds and never looks up again: a link of the demo's never comes by the real way out, nor a real one
    /// by the demo's, whatever is in play by the time it asks. `transport` is the way to its device. The permission's
    /// probe goes where those surroundings have it go, and the look for a device that moved only where the model may
    /// put anything on the network by itself, with the app in front, and on a Wi-Fi whose subnet `host` belongs to.
    /// Never woken and never looked for elsewhere, unless the device's own says how.
    ///
    /// A television's link let go of as the demo begins or ends can still be in the middle of a connect. Once its side
    /// is no longer in play it reaches nothing: no request goes by a client it makes from then on, and nothing of its
    /// own accord goes on the LAN, which in the demo would raise the system's question. Nor does a link that has
    /// outlasted the model, held weakly.
    private func linkEnvironment(reaching transport: @escaping (_ host: String) -> any HTTPTransport)
        -> LinkEnvironment {
        let surroundings = surroundings, side = theDemo
        let stillInPlay: () -> AppModel? = { [weak self] in
            guard let self, self.theDemo === side else { return nil }
            return self
        }
        return LinkEnvironment(
            transport: { stillInPlay() == nil ? Unreachable() : transport($0) },
            networkSignature: surroundings.networkSignature,
            sendPacket: { _, _ in },
            lanIsBlocked: { host in
                guard stillInPlay() != nil else { return false }
                return await surroundings.linkIsBlocked(host)
            },
            hostsNear: { host in
                guard let model = stillInPlay(), !model.inBackground, surroundings.reachesTheLAN else { return [] }
                return LocalNetwork.hostsToScan(near: host)
            },
            findRecorder: { _, _ in nil },
            pauseBetweenLooks: surroundings.pauseBetweenLooks)
    }

    /// The recorder's link's: woken by a packet to the recorder's own network, placed by the interfaces the
    /// surroundings hand in, and only where the model may put anything on it; and looked for by its MAC when it has
    /// moved. That link is the model's for life, so that this is made anew as the demo begins and ends (`turn(to:)`).
    func recorderLinkEnvironment() -> LinkEnvironment {
        let surroundings = surroundings
        var environment = linkEnvironment(reaching: surroundings.transport)
        environment.sendPacket = { [weak self] mac, host in
            guard self != nil, surroundings.reachesTheLAN else { return }
            let interfaces = surroundings.lanInterfaces()
            _ = WakeOnLan.wake(mac, addresses: WakeOnLan.addresses(forRecorderAt: host, on: interfaces))
        }
        environment.findRecorder = { mac, hosts in await Discovery.find(mac: mac, among: hosts) }
        environment.slotReadAgainAfter = surroundings.slotReadAgainAfter
        environment.slotSettling = surroundings.slotSettling
        environment.wireWaitLimit = surroundings.wireWaitLimit
        environment.clientName = surroundings.clientName
        return environment
    }

    /// A television's link's: never woken, and looked for by its MAC when it has moved, through one session for the
    /// whole look that keeps no cookies and follows no redirect, as every request to a television does.
    func tvLinkEnvironment() -> LinkEnvironment {
        var environment = linkEnvironment(reaching: surroundings.tvTransport)
        environment.findTelevision = { mac, hosts in
            await TVDiscovery.find(mac: mac, among: hosts, transport: URLSessionTransport.withoutCookies())
        }
        return environment
    }

    /// What the link has until the model is made: nothing reaches anything.
    static var nowhere: LinkEnvironment {
        LinkEnvironment(transport: { _ in Unreachable() }, networkSignature: { "" }, sendPacket: { _, _ in },
                        lanIsBlocked: { _ in false }, hostsNear: { _ in [] }, findRecorder: { _, _ in nil })
    }

    // MARK: - notifications

    /// Where the reader stands on the app's notifications, for the settings to say, in the demo as well.
    public func readNotifications() async {
        notifications = await appSurroundings.notifications.permission()
    }

    /// The system's dialog, when the reader has not answered it yet. See `Notify.askIfNeeded`. The settings' button
    /// asks it, in the demo as well.
    public func askForNotifications() async {
        guard let notifications = appSurroundings.notificationsAsked else { return }
        await notifications.askIfNeeded()
        await readNotifications()
    }

    /// The dialog for what a reservation came to: one kept to go by itself is heard of again in a notification, where
    /// the surroundings in play ask about them, which the demo's do not. Not for one held with a reason, which waits
    /// for the reader.
    func askForNotifications(of reserved: Reserved) async {
        guard case .waiting(let row, _) = reserved, row.problem == nil,
              surroundings.asksAboutNotifications else { return }
        await askForNotifications()
    }
}

/// What the recorder's host reaches the model for, and the names the screens and the tests call it by.
extension AppModel {
    /// Busy with the recorder: anything under way but the television's lines (`RecorderHost.isBusy`).
    var isBusy: Bool { recorderHost.isBusy }

    /// What waits for the recorder, sent as an attach sends it (`RecorderHost.sendWhatWaits`).
    func sendWhatWaits() async { await recorderHost.sendWhatWaits() }

    /// The recorder's bulk job, as its host runs it (`RecorderHostRuns`), under the names the screens call.
    public var jobRunning: Bool { recorderHost.jobRunning }
    var jobIsOnTheTelevision: Bool { recorderHost.jobIsOnTheTelevision }
    public var canStartARun: Bool { recorderHost.canStartARun }
    public func canStartARun(over titles: [RecordedTitle]) -> Bool { recorderHost.canStartARun(over: titles.map(\.id)) }
    public var scannedForDuplicates: Bool { recorderHost.scannedForDuplicates }
    @discardableResult
    public func startBulk(_ kind: BulkJob.Kind, ids: [String]) -> Bool { recorderHost.startBulk(kind, ids: ids) }
    public func cancelBulk() { recorderHost.cancelBulk() }
    public func clearJob() { recorderHost.clearJob() }
    public func startDuplicateScan() { recorderHost.startDuplicateScan() }

    /// The warning the runs with no screen left of reservations not yet at a device is taken away once a sending of
    /// the app's own, or a delete, leaves none of them waiting to go, and they are told of no more
    /// (`ToldOnce.afterTheScreensSent`, in the device's words): the next run with no screen, which would take it away
    /// otherwise, may come after their programmes have begun. Asked after each of them: what waits sent, a row sent
    /// again, a reservation made by hand, which takes the place of a row that waited for its programme, and a waiting
    /// row deleted. Read from the phone's queue and not from the one on screen, which is empty when the queue cannot be
    /// read; a queue that cannot be read changes nothing. In the demo nothing was told, and nothing is taken away.
    ///
    /// Read, written and taken away in the queue's turn (`PendingQueue.betweenFlushes`), as the runs with no
    /// screen tell and keep it: a run telling meanwhile is over first, and what it kept is what is read here.
    /// In a task of its own, which nothing here waits for: an attach asks for this after its sending, and is not
    /// to be held behind a round of the screens' own that has the turn, on the client the attach has retired.
    /// What was told and the queue read are those in play when it is asked, not when the turn comes: one asked for real
    /// that waits for the turn while the demo begins is made all the same, of the real queue, and one asked in the
    /// demo changes nothing of the real one's, though the demo has ended by the turn.
    func forgetTheWarningOnceSent(of device: DeviceSlot) {
        guard let store else { return }
        let kept = surroundings.toldOnce(of: device), notifications = surroundings.notificationsAsked
        let television = device == .tv
        Task { [weak self] in
            _ = await PendingQueue.betweenFlushes { @MainActor in
                guard self != nil, let told = kept.read(), let waiting = try? await store.pendingReservations(),
                      let after = told.afterTheScreensSent(waiting: waiting, words: television ? .television : .recorder)
                else { return }
                kept.keep(after)
                if television {
                    notifications?.withdrawTelevisionNotYet()
                } else {
                    await notifications?.recorder(nil, true)
                }
            }
        }
    }
}

/// What a link's client gets once the model that made it is gone, or is on the other side of the demo: silence.
private actor Unreachable: HTTPTransport {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        throw TransportError.transport("The link was let go of.")
    }
}
