import Foundation
import RecorderKit

/// Choosing the recorder: the demo and leaving it, an address typed in or picked from a scan, and the
/// scan of the subnet itself, which looks for the recorder and the television together.
extension AppModel {
    // MARK: - the demo

    /// Shows the invented recorder, offered in the tutorial to anyone with no recorder to hand (`DemoData`).
    public func enterDemo() async {
        guard !demo, canChangeRecorder else { return }
        // A scan still asking behind the local network question has nothing to do with the invented recorder,
        // and the demo is exactly the path that must never raise that question.
        stopScanning()
        // The real television is let go of for the demo's length, or it would answer beside the invented recorder,
        // and so is a registration of it under way: its client id is not to be the demo's.
        dropTVLink()
        tvClientID = nil
        DemoData.turnOn(realHost: host, realMac: mac, in: defaults)
        demo = true
        await openStore()
        host = DemoRecorder.host
        // The invented recorder's MAC, and no wireless one, which it has none of, nor the one the reader typed for
        // the real one, as at a launch in the demo: in the session alone, the demo being on
        // (`RecorderHost.remember(mac:)`).
        recorderHost.remember(mac: DemoRecorder.mac)
        recorderHost.forgetWirelessMAC()
        recorderHost.forgetTypedMAC()
        await connect()
    }

    /// Puts back whatever was there before, and takes the demo's guide with it: the invented programmes live
    /// in their own database, which is deleted here rather than left to be mistaken for a real one.
    public func leaveDemo() async {
        guard demo, canChangeRecorder else { return }
        // A look still going in the demo would list the invented devices outside it.
        stopScanning()
        host = endDemo()
        await openStore()
        if !host.isEmpty { await connect() }
    }

    /// Turns the demo off, deletes its guide and puts back the MACs from before it, and hands back the address
    /// from before it for the caller to go back to or not: leaving the demo does, choosing a recorder from
    /// inside it does not (see `adopt`). The demo's own MAC is nobody's, so it goes either way.
    ///
    /// The wired MAC comes back from what the demo was turned on with (`DemoData.turnOff`) rather than from the
    /// defaults, where an earlier version wrote the demo's own, and is written down again; with none from before,
    /// the wired MAC is forgotten alone. The wireless MAC, which the demo leaves in the defaults, is taken up from
    /// there either way: a recorder may be known by it alone (`RecorderHost.takeUpTheMACsKept`).
    ///
    /// The demo's television goes first, whole: its link, which would otherwise stand where the real one's is
    /// made below, then the television, what it was registered with and a registration of it under way. What
    /// waited for it goes with the demo's guide, and the device the remote was last turned to in the demo with
    /// the demo.
    private func endDemo() -> String {
        dropTVLink()
        demoTV = nil
        demoTVCredentials = nil
        demoTVHost = nil
        demoRemoteDevice = nil
        tvClientID = nil
        let before = DemoData.turnOff(in: defaults)
        demo = false
        demoRecorder = nil
        if let folder = try? surroundings.folder() { Storage.removeDemoGuide(in: folder) }
        recorderHost.takeUpTheMACsKept(wired: before.mac)
        // The real television, when one is saved, comes back with the real recorder.
        makeTVLink()
        if let tv { Task { await tv.connect() } }
        return before.host
    }

    /// The invented recorder, made the first time the demo needs it and kept for as long as the demo lasts,
    /// because it holds what the reader has done to it: the link's requests and the demo's search both reach
    /// this one. It has a USB disk, so that the screens of a home with one can be seen in the demo.
    func theDemoRecorder() -> DemoRecorder {
        let recorder = demoRecorder ?? DemoRecorder(delay: DemoRecorder.answerDelay, usbDisk: true)
        demoRecorder = recorder
        return recorder
    }

    /// Takes the recorder at this address, whichever way the reader chose it: from what a scan found, or by
    /// typing it in. Everything that sets a recorder on the reader's say-so comes through here.
    ///
    /// In the demo this is the way out of it as well: the demo ends, its guide with it, and the recorder from
    /// before it is not put back, since the reader has just said which one they want. (Left on, the choice
    /// went to the invented recorder, and was lost when the demo ended.) The MACs from before do come back,
    /// until a recorder recognised as another answers (`RecorderDriver.settle`). Not for the invented recorder
    /// itself, which the demo's search finds: chosen, the demo goes on and it is connected to as 再接続 does.
    /// Ended, the app would be left pointing at an invented address through the real transport.
    ///
    /// Outside the demo, any address other than the one in use is another recorder for all the app can tell
    /// before something answers there, and the last one is let go of at the choice (`forgetTheRecorder`): its
    /// lists must not stand over a client that points elsewhere. That includes the same recorder at an
    /// address the router has moved it to, at the cost of reading its lists again. The address in use, chosen
    /// again, forgets nothing and connects as 再接続 does. Only memory goes here; what the phone keeps is
    /// decided by who answers (`RecorderDriver.attach`) -- but for what the last one said it is, which would
    /// otherwise offer the next the last one's buttons until it answered (`RecorderHost.forgetWhatItIs`). So too
    /// from inside the demo, unless the one chosen is the recorder from before it.
    ///
    /// The televisions the scan found stay listed (`foundTelevisions`): one the tutorial found before a
    /// recorder was chosen there is still to be registered from the settings.
    public func adopt(host chosen: String) async {
        guard canChangeRecorder else { return }
        // The reader has chosen, so the rest of the subnet no longer matters -- and a scan left running would
        // put the list back when it finished.
        stopScanning()
        scanOutcome = nil
        found = []
        // The demo's own recorder, chosen from its search, ends nothing and forgets nothing.
        if demo, !RecorderAddress.same(chosen, DemoRecorder.host) {
            // What the recorder from before the demo said it is stays only for that recorder chosen again.
            if !RecorderAddress.same(chosen, endDemo()) { recorderHost.forgetWhatItIs() }
            host = chosen
            await openStore()
        } else if !demo {
            // Before the address is set, and with nothing awaited between this and the connect: no screen
            // gets a turn in which the last recorder's lists stand over the new address, nor its button.
            if !RecorderAddress.same(chosen, host) {
                forgetTheRecorder()
                recorderHost.forgetWhatItIs()
            }
            host = chosen
        }
        await connect()
    }

    /// Lets go of the recorder in play as far as memory goes, as its host does (`RecorderHost.forgetTheRecorder`).
    func forgetTheRecorder() { recorderHost.forgetTheRecorder() }

    /// Opens the cache that belongs to whichever recorder is in play now, the demo's or a real one's, and
    /// forgets everything the other one said. The queue shown is the one in the cache opened. One that cannot be
    /// opened is said on the phone's own line, as at launch.
    private func openStore() async {
        forgetTheRecorder()
        pending = []
        // What a scan found, which a choice clears for itself (`adopt`). Not with the recorder: that is also
        // let go of when another answers a check, under a list of found recorders the reader may be reading.
        // The televisions too: no real one is to be listed in the demo, nor an invented one after it.
        found = []
        foundTelevisions = []
        scanOutcome = nil
        do {
            store = try GuideStore(path: try guidePath(),
                                   busyTimeoutMilliseconds: surroundings.storeBusyTimeoutMilliseconds)
        } catch {
            store = nil
            phoneProblem = Self.cacheNotOpened(error)
        }
        if let store {
            if demo { try? await DemoLineUp.seed(store, logo: surroundings.demoLogo) }
            await reloadFromCache()
            await loadPending()
        }
    }

    /// Looks through the subnet this device is on for a recorder and a television, as a task of its own that
    /// `stopScanning` can end: the one press, レコーダーとテレビを探す, in place of a way in for each. The search is
    /// the package's (`DeviceSearch.press`): the look, the single requests after one the system turned away,
    /// and when it is given up. Here is what the screens show of it, by the steps it tells (`show`).
    ///
    /// In the demo it asks the demo's invented devices alone, at their own addresses, and reads neither the
    /// Wi-Fi nor the scan's transport (`searchAddresses`, `searchTransport`): nothing goes on the LAN, and the
    /// system's question is never raised there. A real device is found once the demo has ended.
    public func scanForDevices() {
        scanTask?.cancel()
        scanTask = Task { await scan() }
    }

    /// Ends a scan wherever it has got to: a look, and the single requests after one that was turned away.
    public func stopScanning() {
        if scanTask != nil { surroundings.scanLog("stopped") }
        scanTask?.cancel()
        scanTask = nil
        scanRun += 1
        scanning = nil
        scanBlocked = false
    }

    /// Whether レコーダーとテレビを探す is held in the settings and the tutorial: while a scan holds it, with its small
    /// spinner (`scanHoldsTheButton`), and while the recorder works.
    public var holdsTheSearchButton: Bool { scanHoldsTheButton || busy != nil }

    /// How far the scan under way has got, as the settings and the tutorial say it under the button: none while it is
    /// held up by the local network permission, whose notice is up instead.
    public var searchProgress: (done: Int, total: Int)? { scanBlocked ? nil : scanning }

    private func scan() async {
        // Stopped in the turn it was pressed in: there is nothing to end, and nobody is asked.
        guard !Task.isCancelled else { return }
        scanRun += 1
        let run = scanRun
        // What the last search said is not about this one. The devices' lines are left as they are: only the
        // device's link and driver write one, and its host takes it down as it lets the device go
        // (`forgetTheRecorder`).
        scanOutcome = nil
        scanBlocked = false
        // Nor is how far it had got, where this press was made behind the notice with it still asking.
        scanning = nil
        found = []
        foundTelevisions = []
        // The interfaces, the transport and the pause are the surroundings' (`Surroundings`), the device's own
        // in the app: a test presses the button on a Wi-Fi it has invented. The demo's own in the demo.
        let phone = SearchEnvironment(addresses: { self.searchAddresses() }, transport: { self.searchTransport() },
                                      timeout: surroundings.scanProbeTimeout, pause: surroundings.scanPause,
                                      note: surroundings.scanLog)
        await DeviceSearch.press(in: phone, appIsActive: appIsActive) { step in
            // Not what an earlier press, or one that was stopped, tells late.
            guard self.scanRun == run else { return }
            self.show(step)
        }
    }

    /// What the screens show at each step of a press. The notice about the permission stays up through the
    /// single requests after a look that was turned away, and through a look made again on another Wi-Fi, and is
    /// left up by a press that was given up; the button is the reader's behind it (`scanHoldsTheButton`).
    private func show(_ step: DeviceSearch.Step) {
        switch step {
        case .looking(let addresses): scanning = (0, addresses)
        case .progress(let done, let total): if scanning != nil { scanning = (done, total) }
        case .found(let sighting): list(sighting)
        case .turnedAway: scanBlocked = true
        case .letOut: scanBlocked = false
        case .over(let outcome):
            scanBlocked = false
            endScan()
            report(outcome)
        case .givenUp: endScan()
        }
    }

    /// No scan is under way from here on: the log is not to go on writing the app's phases, and a stop, for one.
    private func endScan() {
        scanning = nil
        scanTask = nil
    }

    /// What a scan looks round: the addresses of the Wi-Fi, or in the demo the demo's own devices' addresses,
    /// with the interfaces never read.
    private func searchAddresses() -> [String] {
        guard !demo else { return [DemoRecorder.host, DemoTV.host] }
        return surroundings.lanInterfaces().flatMap { LocalNetwork.hosts(around: $0) }
    }

    /// What a scan sends its requests through: the surroundings' session, made anew for each look, or in the
    /// demo the demo's devices, with the session never made.
    private func searchTransport() -> any HTTPTransport {
        guard demo else { return surroundings.scanTransport() }
        return DemoDevices(recorder: theDemoRecorder(), television: televisionTransport(DemoTV.host))
    }

    /// Puts what a scan found at the end of its list, unless its address is there already.
    private func list(_ sighting: Sighting) {
        switch sighting {
        case .recorder(let recorder):
            if !found.contains(where: { $0.host == recorder.host }) { found.append(recorder) }
        case .television(let television):
            if !foundTelevisions.contains(where: { $0.host == television.host }) {
                foundTelevisions.append(television)
            }
        }
    }

    /// Whether a recorder a scan found is the one the app is set to. By its UDN as well as its address, so
    /// that it is marked once the router has moved it and before the app has followed. In the demo, the
    /// invented recorder its search finds.
    public func inUse(_ recorder: RecorderDescription) -> Bool {
        if demo { return recorder.host == DemoRecorder.host }
        if recorder.host == host { return true }
        guard let info, !info.udn.isEmpty else { return false }
        return recorder.udn == info.udn
    }

    /// Puts the outcome under the button, and says it aloud as well: the words appear below where a
    /// VoiceOver reader's focus still is, on the button they tapped.
    private func report(_ outcome: ScanOutcome) {
        scanOutcome = outcome
        surroundings.announce(outcome.text)
    }

    /// What a scan came to, in the package's words (`DeviceSearch.Outcome`): what was found of each kind,
    /// nothing, or no Wi-Fi.
    public typealias ScanOutcome = DeviceSearch.Outcome
}
