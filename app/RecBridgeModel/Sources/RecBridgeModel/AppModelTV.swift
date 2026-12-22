import Foundation
import RecorderKit

/// The television: its link, made when one is saved, and the steps that add it -- finding it at an address,
/// registering with it by the PIN it shows -- and take it away; and the station of a programme on the air switched
/// to on it, for the programme's sheet.
///
/// It has a link of its own beside the recorder's (`DeviceLink` with a `TVDriver`), told the same things --
/// the app coming back, the network changing -- and answering to a host of its own (`TVHost`), so that neither
/// device's silence, problem or wait for the local network permission is the other's. What the television said
/// is kept by that host too -- its reservations, and what became of what waited for it -- and goes when the
/// link is let go of.
///
/// In the demo the real television is let go of, or it would answer beside the invented recorder, and the
/// demo's own is the one in play once the reader adds it (`theDemoTV`): reached in memory, registered in
/// memory, and never through the surroundings' way to the LAN or their Keychain (`televisionTransport`,
/// `televisionCredentials`). What is saved of the real one, and what the runs with no screen told of it, are
/// left as they are.
extension AppModel {
    public var tvDriver: TVDriver? { tv?.driver as? TVDriver }

    /// What the television is listed as among the devices registered with it.
    static let tvNickname = "RecBridge"

    /// The line that says what went wrong with a device, for whatever shows a reservation's failure: each
    /// device's host's. Each device's operations write to its own.
    public func problem(for device: DeviceSlot) -> String? {
        deviceHost(for: device)?.problem
    }

    /// Whether a device is busy, for the buttons that write to the device a reservation is held by: the
    /// recorder's work is its host's (`isBusy`), the television's its own host's, and neither holds back a
    /// button of the other's. A television the app has let go of counts as busy: a row of its still on a
    /// screen has nothing to be sent to.
    public func isBusy(for device: DeviceSlot) -> Bool {
        deviceHost(for: device)?.isBusy ?? true
    }

    /// What the strip says became of what was waiting: the recorder's sending and then the television's,
    /// joined with a full stop as the sentences of one are. Each is kept apart (`flushReport`, the host's
    /// `report`), so that neither device's sending writes over what the other's said. With no television
    /// saved it is the recorder's alone, as it has always read.
    var queueReport: String? {
        let said = Self.reportedDevices.compactMap { deviceHost(for: $0)?.report }
        return said.isEmpty ? nil : said.joined(separator: "。")
    }

    /// Both go: the reader closed the line, or left the app.
    public func closeQueueReport() {
        for device in Self.reportedDevices { deviceHost(for: device)?.report = nil }
    }

    /// The devices whose sendings the strip says, in the order it says them.
    private static let reportedDevices: [DeviceSlot] = [.recorder, .tv]

    /// The television switched to the station of `program`, a programme on the air, for テレビで見る on the programme's
    /// sheet (`TVHost.tune`); with no television in play, the sentence for that. A television in standby is sent
    /// nothing and comes to `Pressed.inStandby`, for the sheet to ask, and to call `switchOnAndTune` on a yes.
    @discardableResult
    public func tune(to program: GuideProgramRow) async -> Pressed {
        guard let tvHost else { return .notDone(DeviceSlot.tv.notConnected) }
        return await tvHost.tune(to: program, switchingOn: false)
    }

    /// The television switched on and then to the station of `program`, once the reader has said yes to switching
    /// it on (`TVHost.tune`).
    @discardableResult
    public func switchOnAndTune(to program: GuideProgramRow) async -> Pressed {
        guard let tvHost else { return .notDone(DeviceSlot.tv.notConnected) }
        return await tvHost.tune(to: program, switchingOn: true)
    }

    /// Whether the television's disk is away and a reservation is waiting for it to come back: what the
    /// strip and the reservations tab say the disk for (`TVDriver.diskNotFound`). The disk is as the driver
    /// last knew it, from an attach or from a sending since. Only a row with no reason on it waits for the
    /// disk: one with a reason waits for the reader, and is not sent when the disk is back either. Nor does a
    /// viewing reservation, which is sent with the disk away.
    var tvWaitsForItsDisk: Bool {
        tvDriver?.facts.storage?.mounted == false
            && pending.contains { $0.target == .tv && $0.problem == nil && $0.kind == .recording }
    }

    /// Makes the television's link from what is saved, when a television is saved -- in the demo, the demo's
    /// once it is added: known by the MAC saved with it from the first answer, and renewing its registration
    /// only with the app in front. Connects nothing.
    func makeTVLink() {
        guard tv == nil, let host = savedTVHost else { return }
        let owner = TVHost(model: self)
        let driver = TVDriver(credentials: televisionCredentials(), nickname: Self.tvNickname,
                              inFront: { [weak self] in self.map { !$0.inBackground } ?? false },
                              titlesWait: surroundings.tvTitlesWait)
        let link = DeviceLink(host: host, session: SessionState(device: savedTVMac),
                              driver: driver, environment: tvLinkEnvironment())
        link.owner = owner
        owner.link = link
        tvHost = owner
        tv = link
        makeTVHelper(for: host)
    }

    /// Lets go of the television's link, and of a wait for the permission it had set going. The link lets go of
    /// its device first (`DeviceLink.forgetTheDevice`), as the recorder's does when another is chosen: what is
    /// queued on its clients is not sent, and only what is already on the wire still goes. What the television
    /// said goes with its host -- its reservations, and its line of what went wrong -- so no list is emptied
    /// here; the screens are told that it went (`tvTimesForgotten`), when there was a link to let go of. The
    /// lines its host had up are on the model's own list, and come down now rather than when the requests
    /// they stand for end: what is still out on a television the app has let go of says nothing on the screens.
    /// Why 外す left it in place goes with it.
    func dropTVLink() {
        tv?.forgetTheDevice()
        if tv != nil { tvTimesForgotten += 1 }
        whyTheTelevisionStays = nil
        tvHost?.stopWaitingForPermission()
        tvHost?.takeDownLines()
        tv = nil
        tvHost = nil
        tvHelper = nil
    }

    /// The LAN as the television's link sees it: requests by the television's transport (`televisionTransport`),
    /// the permission asked about as the recorder's link asks, and a television that moved looked for as the
    /// recorder's link looks for a recorder -- never in the demo or in the background, and only on a Wi-Fi whose
    /// subnet the address saved belongs to -- through one session for the whole look that keeps no cookies and
    /// follows no redirect, as every request to a television does. It is never woken.
    ///
    /// A link made in the demo is the demo's for good: let go of as the demo ends with a request of its own
    /// still to come back, what it does next looks at nothing on the LAN either.
    func tvLinkEnvironment() -> LinkEnvironment {
        let demosOwn = demo
        return LinkEnvironment(
            transport: { [weak self] host in self?.televisionTransport(host) ?? NoTelevision() },
            networkSignature: { [weak self] in self?.surroundings.networkSignature() ?? "" },
            sendPacket: { _, _ in },
            lanIsBlocked: { [weak self] host in
                guard let self, !demosOwn, !self.demo else { return false }
                return await self.surroundings.linkIsBlocked(host)
            },
            hostsNear: { [weak self] host in
                guard let self, !demosOwn, !self.demo, !self.inBackground, self.surroundings.reachesTheLAN else {
                    return []
                }
                return LocalNetwork.hostsToScan(near: host)
            },
            findRecorder: { _, _ in nil },
            findTelevision: { mac, hosts in
                await TVDiscovery.find(mac: mac, among: hosts, transport: URLSessionTransport.withoutCookies())
            },
            pauseBetweenLooks: surroundings.pauseBetweenLooks)
    }

    /// How requests reach a television at `host`: the surroundings' way outside the demo; in it, the demo's
    /// television at its own address and nothing anywhere else. The demo's address is the demo's whichever way:
    /// once the demo has ended, a client made for it -- by a link of the demo's let go of with a request still
    /// to make -- reaches nothing, and never the LAN.
    func televisionTransport(_ host: String) -> any HTTPTransport {
        if RecorderAddress.same(host, DemoTV.host) { return demo ? theDemoTV() : NoTelevision() }
        return demo ? NoTelevision() : surroundings.tvTransport(host)
    }

    /// Where the registration with the television in play is kept: the surroundings' -- the Keychain, in the app
    /// -- outside the demo, and the demo's own in memory in it, made the first time it is asked for.
    func televisionCredentials() -> any TVCredentialStore {
        guard demo else { return surroundings.tvCredentials }
        let credentials = demoTVCredentials ?? MemoryTVCredentials()
        demoTVCredentials = credentials
        return credentials
    }

    /// The demo's television, made the first time the demo reaches its address and kept for as long as the demo
    /// lasts, because it holds what the reader has done to it: its registration and its reservations. The
    /// demo's search and the demo's link both reach this one.
    func theDemoTV() -> DemoTV {
        let television = demoTV ?? DemoLineUp.television()
        demoTV = television
        return television
    }

    /// The address of the television in play: the one saved, or in the demo the demo's once it is added. Nil
    /// for none.
    private var savedTVHost: String? {
        guard !demo else { return demoTVHost }
        guard let host = defaults.string(forKey: DefaultsKey.tvHost), !host.isEmpty else { return nil }
        return host
    }

    /// The MAC saved with the television in play, or nil when none is in play or it gave none. The demo's is
    /// the invented one, which its television gives.
    private var savedTVMac: String? {
        guard savedTVHost != nil else { return nil }
        return demo ? DemoTV.mac : defaults.string(forKey: DefaultsKey.tvMac)
    }

    // MARK: - adding one

    /// Whether a television the scan found can be tapped to register it: while no television is in play, the
    /// demo's in the demo. With one the rows are listed and cannot be tapped -- a tap would register it again, or
    /// be refused for another (`registerTV`) -- and another is added after テレビを外す.
    public var canAddAFoundTelevision: Bool { tv == nil }

    /// Whether a television the scan found is the one saved, which its row says: by the address the saved
    /// one's link is at, which follows it when it moves.
    public func inUse(_ television: TVSighting) -> Bool {
        guard let tv else { return false }
        return RecorderAddress.same(television.host, tv.host)
    }

    /// What was found at an address the reader gave for the television: the package's answer, under the name
    /// the screens know it by.
    public typealias TVFound = TVPresence

    /// Asks the device at `host` what it is, without a registration and without changing anything
    /// (`ScalarClient.presence`).
    ///
    /// Nothing answering may be the system keeping the app off the local network -- behind its question, or
    /// after a no -- which looks the same from here. So the permission is then looked at once, at that address,
    /// as the links look after silence (`Surroundings.localNetworkAccess`). When the look says the app is kept
    /// off, the sheet says so (`tvAddressTurnedAway`) in place of the address not answering, the permission is
    /// waited for as the links wait, and once it comes the address is asked again and that answer is the one
    /// handed back: the sheet goes on from it by itself, to the PIN on the panel of a television that is on.
    /// Never in the demo, where only the demo's television answers, at its own address.
    ///
    /// Closing the sheet ends the wait (`stopFindingTV`): what is handed back then is that nothing answered,
    /// and the address is not asked again, so nothing goes on to the registration -- no number is put on a panel
    /// -- after the sheet has gone, a permission given after it included.
    public func findTV(at host: String) async -> TVFound {
        tvFindRun += 1
        let run = tvFindRun
        let client = ScalarClient(host: host, transport: televisionTransport(host),
                                  credentials: televisionCredentials())
        let found = await client.presence()
        guard found == .nothing, !demo, await surroundings.localNetworkAccess(host) == .blocked,
              run == tvFindRun else { return found }
        tvAddressTurnedAway = true
        let access = await surroundings.waitForLocalNetwork(host)
        guard run == tvFindRun else { return .nothing }
        tvAddressTurnedAway = false
        return access == .allowed ? await client.presence() : .nothing
    }

    /// What the television at `host` says it speaks (`ScalarClient.capabilities`): what it is and what it can do, for
    /// the screen to show, and the whole as text for the reader to copy, under the app's version. Read through the
    /// television's transport, as finding it is, and nothing changed; with the registration the app holds for the
    /// television, the app's reads are tried as well, once what answers at `host` has said by its MAC that it is
    /// the television saved. In the demo, the demo's television. The screen that shows it says what it does in
    /// `TVCapabilitiesWords`.
    public func tvCapabilities(at host: String) async -> TVCapabilitiesReport {
        let client = ScalarClient(host: host, transport: televisionTransport(host), credentials: televisionCredentials())
        let capabilities = await client.capabilities(knownAs: savedTVMac)
        return TVCapabilitiesReport(about: capabilities.about, summary: capabilities.summary,
                                    text: capabilities.report(app: surroundings.appVersion()))
    }

    /// The sheet that adds a television has closed: a wait for the permission at the address it was given ends
    /// with nothing answering, and the sheet's notice goes.
    public func stopFindingTV() {
        tvFindRun += 1
        tvAddressTurnedAway = false
    }

    /// Registers with the television at `host`: with nothing at first, when it answers by putting its PIN on its
    /// screen, and then with the PIN the reader read there. The steps, and what each failure is said as, are
    /// the client's (`ScalarClient.enrol`), and so is which client id it goes with (`TVDriver.clientID`). What
    /// is the app's is keeping that id until the registration has gone through, so that the PIN goes with the
    /// request that asked for it; and, once registered, saving the television and connecting to it on a link
    /// made afresh: an attach still out on the last one, with the last cookie, ends there.
    ///
    /// With a television saved, the registration is for that one: another, by the MAC saved with it, is
    /// refused before anything is asked of it, and what is saved and what waits for the one saved stay as they
    /// were. Another television takes its place only after テレビを外す, which asks about what waits for it.
    ///
    /// In the demo it is the demo's television's, kept in memory (`demoTVHost`, `televisionCredentials`), and
    /// nothing saved of the real one is written. A registration that went through after the demo began or ended
    /// under it is kept nowhere: it is the other side's.
    public func registerTV(at host: String, pin: String?) async -> TVRegistered {
        let inDemo = demo
        let credentials = televisionCredentials()
        let clientID = TVDriver.clientID(saved: credentials.load(), pending: tvClientID)
        tvClientID = clientID
        let client = ScalarClient(host: host, transport: televisionTransport(host), credentials: credentials)
        switch await client.enrol(clientID: clientID, nickname: Self.tvNickname, pin: pin, expecting: savedTVMac) {
        case .pinNeeded:
            return .pinNeeded
        case .failed(let why):
            return .failed(why)
        case .registered(let mac):
            guard demo == inDemo else { return .failed(TVDriver.notConnected) }
            tvClientID = nil
            dropTVLink()
            if demo {
                demoTVHost = host
            } else {
                defaults.set(host, forKey: DefaultsKey.tvHost)
                if let mac {
                    defaults.set(mac, forKey: DefaultsKey.tvMac)
                } else {
                    defaults.removeObject(forKey: DefaultsKey.tvMac)
                }
            }
            forgetWhatWasTold(by: .registration)
            // Once more in the queue's turn, not waited for, as the runs with no screen tell and keep it: a run
            // telling now is over first, and what it kept and posted of the registration before goes after it.
            // A run waiting for the turn now whose round sends with this registration, or with a cookie the
            // television has given since, and learns something keeps what it finds under either, and that stays;
            // so does what such a run keeps that learns nothing with no stop told before to carry on, as after the
            // forgetting at once. One that carries a stop told before on carries on the registration it was told
            // under, and what it keeps goes. So does what a run with no round found before the registration, unless
            // it learnt nothing and a run whose round began under this one or later told first: what is kept stays
            // under that run's.
            if !demo {
                let registration = credentials.load()?.cookieReceived
                Task { [weak self] in
                    _ = await PendingQueue.betweenFlushes { @MainActor in
                        self?.forgetWhatWasTold(by: .registration,
                                                unlessKeptUnder: [registration, credentials.load()?.cookieReceived])
                    }
                }
            }
            makeTVLink()
            await tv?.connect()
            return .registered
        }
    }

    /// What the runs with no screen told of the television (`ToldOnce`) is not held against the one in play
    /// from now on: a registration, or a television taken away, is a change, and the next run tells what it
    /// finds afresh. The notices of theirs that go with it, and what of it is kept on, are the package's to
    /// say (`ToldOnce.withdrawn`, `ToldOnce.kept`); the notices are taken away where the app asks the system
    /// about notifications at all.
    ///
    /// Not in the demo: what was told is of the real television, which the demo's registering or taking away
    /// changes nothing of.
    ///
    /// Made in the queue's turn by `takeTheTelevisionAway`, and by `registerTV` once more in it after its call at
    /// once: it cannot take the turn itself, as `takeTheTelevisionAway` holds it already as it calls, and the turn
    /// is not taken twice. What is kept under one of `registrations` is left (`ToldOnce.registration`): the
    /// registration's own cookie (`TVCredentials.cookieReceived`) and the one in the store as the turn comes,
    /// which a later registration or a renewal has given since. A run whose round began under either kept it,
    /// after the registration, when it learnt something or had no stop told before to carry on.
    private func forgetWhatWasTold(by forgetting: ToldOnce.Forgetting, unlessKeptUnder registrations: [Date?] = []) {
        guard !demo else { return }
        let kept = KeptOnce.television(in: defaults)
        let told = kept.read()
        if let under = told?.registration, registrations.contains(under) { return }
        if let left = ToldOnce.kept(forgetting: told, by: forgetting) { kept.keep(left) } else { kept.forget() }
        guard surroundings.asksAboutNotifications else { return }
        surroundings.notifications.withdrawTelevision(ToldOnce.withdrawn(forgetting: told, by: forgetting))
    }

    /// The warning the runs with no screen left of reservations not yet at the television is taken away once
    /// a sending of the app's own, a reservation made by hand, which takes the place of a row that waited for
    /// its programme (`TVHost.reserve`), or a delete leaves none of them waiting to go, and they are told of no
    /// more (`ToldOnce.afterTheScreensSent`): the next run with no screen, which would take it away otherwise,
    /// may come after their programmes have begun. Read from the phone's queue and not from the one on
    /// screen, which is empty when the queue cannot be read; a queue that cannot be read changes nothing.
    /// Not in the demo, whose queue is not the one the warning was about. In the queue's turn and in a task of
    /// its own, as the recorder's is (`forgetTheRecordersWarningOnceSent`), and, as there, whether it is the demo
    /// and the queue read are as when it is asked.
    func forgetTheWarningOnceSent() {
        guard !demo, let store else { return }
        Task { [weak self] in
            _ = await PendingQueue.betweenFlushes { @MainActor in
                guard let self else { return }
                let kept = KeptOnce.television(in: self.defaults)
                guard let told = kept.read(), let waiting = try? await store.pendingReservations(),
                      let after = told.afterTheScreensSent(waiting: waiting) else { return }
                kept.keep(after)
                if self.surroundings.asksAboutNotifications {
                    self.surroundings.notifications.withdrawTelevisionNotYet()
                }
            }
        }
    }

    /// Takes the television away: its link, its address and its registration. What the television itself
    /// lists as registered is left; it can be removed from the list in the television's settings. What the
    /// runs with no screen told of it goes too, but for what the package keeps for the registration that adds
    /// it again (`forgetWhatWasTold`). In the demo, the demo's, in memory, and nothing of the real one's.
    func removeTV() {
        if !demo { forgetHelper() }
        dropTVLink()
        televisionCredentials().remove()
        if demo {
            demoTVHost = nil
        } else {
            defaults.removeObject(forKey: DefaultsKey.tvHost)
            defaults.removeObject(forKey: DefaultsKey.tvMac)
        }
        forgetWhatWasTold(by: .removal)
        tvClientID = nil
    }

    /// How many reservations wait for the television, for the question before it is taken away. Read from
    /// the phone and not from the queue on screen, which is read only once the reservations tab has been
    /// opened. Nil when the phone's queue cannot be read, which is not none: the question then gives no
    /// count, where none would have it say nothing of reservations that 外す goes on to delete.
    public func waitingForTheTelevision() async -> Int? {
        guard let store, let rows = try? await store.pendingReservations() else { return nil }
        return rows.filter { $0.target == .tv }.count
    }

    /// What the settings' 外す asks: what waits for the television goes with it, unsent, and then the
    /// television (`removeTV`). Whether it was taken away. `counted` is what the question said waits for
    /// it, as `waitingForTheTelevision` gave it.
    ///
    /// Nothing is done while the television is busy, which is asked again here as the first step. The
    /// button is held back by the same, but the question was up for as long as the reader took, and a
    /// sending begun meanwhile has a row in hand that it would go on to make, after the reader was told
    /// that it is not sent.
    ///
    /// Nor is anything done when what waits is no longer what the question counted. A sending that began
    /// and ended while the question was up is over by now, and may have made the very reservations the
    /// reader was told are deleted unsent: taken away then, the television would hold them where the app
    /// no longer shows it, and what the strip said of them would go with its host. The television stays
    /// and nothing is said; asked again, the question counts what waits by then. A question that could give
    /// no count is acted on only while there is still none to hold against it.
    ///
    /// When what waits cannot be deleted -- the phone's cache busy past its timeout, or not open -- the
    /// television stays and nothing is deleted, and the answer says why (`whyTheTelevisionStays`), which the
    /// next press takes away whatever it comes to. A television taken away over rows
    /// that stayed would leave them with nobody to send them and nobody to drop them once their programmes
    /// are over, which is what the question is there to prevent.
    ///
    /// The first step sees the app's own work only. A run with no screen sends through the same queue with a
    /// client of its own -- the action in the app's process, as `deleteWaiting` says -- so the rest is done in the
    /// queue's turn (`PendingQueue.betweenFlushes`): a sending under way is over first, and one that made what
    /// was counted leaves a count that no longer holds. Taken away while such a run had its round out, the
    /// registration would go from under it, and the run would tell the reader to register a television that is
    /// no longer there.
    public func takeTheTelevisionAway(counted: Int?) async -> Bool {
        whyTheTelevisionStays = nil
        guard !isBusy(for: .tv) else { return false }
        // The television the question was about: the demo begun or ended while this waits for the queue's turn
        // puts another in play, which the reader was not asked about.
        let asked = tvHost
        return await PendingQueue.betweenFlushes { @MainActor in
            guard self.tvHost === asked, await self.waitingForTheTelevision() == counted else { return false }
            guard let store = self.store, (try? await store.removePending(waitingFor: .tv)) != nil else {
                self.whyTheTelevisionStays = AppModel.rowsNotTakenAway
                return false
            }
            self.removeTV()
            await self.loadPending()
            return true
        } ?? false
    }

    /// Said in the television's footer when it was not taken away because what waits for it could not be
    /// deleted (`whyTheTelevisionStays`).
    static let rowsNotTakenAway = "送信待ちの予約を削除できなかったため、テレビを外していません。"
        + "少し待ってから、もう一度お試しください。"
}

/// What the screen that says what the television speaks has to show and to copy (`AppModel.tvCapabilities(at:)`):
/// what the television is (`TVCapabilities.about`) and what it can do (`TVCapabilities.summary`), in the device's
/// labels, values and notes, each a row of the screen; and the whole as text, which the copy takes -- those lines,
/// and the detail under them that the screen does not show (`TVCapabilities.report`).
public struct TVCapabilitiesReport: Sendable, Equatable {
    public var about: [TVCapabilities.Line]
    public var summary: [TVCapabilities.Line]
    public var text: String
}
