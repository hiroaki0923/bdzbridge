import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// What a model under test keeps, made fresh for one test and thrown away after it: its settings in a
/// defaults suite of their own, its database in a folder of its own, and the network it takes itself to be on,
/// which a test changes to move the phone. Nothing the app itself keeps on this simulator is read or touched.
@MainActor
final class Bench {
    let defaults: UserDefaults
    let folder: URL
    /// What the model is told the network is. A different value is a different network.
    var network = "home"
    /// How often a model made here has read which network it is on (`Surroundings.networkSignature`): at a report of
    /// the network, and twice more at each look after it (`DeviceLink.networkReported`), among others.
    private(set) var networkReads = 0
    /// How long the model's writes to its cache wait for another connection: the app's five seconds, unless a
    /// test that holds the lock on purpose shortens it before making the model.
    var storeBusyTimeoutMilliseconds: Int32 = 5000
    /// How long a model made here waits for a recorder told to come on to say it is on: the app's half minute,
    /// unless a test of a recorder that does not come on shortens it before making the model.
    var recorderPowerOnLimit = RecorderClient.powerOnLimit
    /// How long after an attach found the USB slot answering none, while a disk was known, a model made here reads
    /// it again: the app's minute, unless a test that waits for that read shortens it before making the model.
    var slotReadAgainAfter = RecorderDriver.slotReadAgainAfter
    /// How long a model made here waits for the USB slot before something that names it is sent while the slot has
    /// not answered the disk known: the app's two seconds for ten, unless a test that waits for it shortens it
    /// first.
    var slotSettling = SlotSettling.afterAWaking
    /// How many times a wait of a model made here for a connect or a check let time go by between two looks
    /// (`Surroundings.pauseBetweenLooks`), and whether those pauses are held (`holdTheLooks`), or let go and each
    /// over at once (`letTheLooksGo`). Neither, unless a test says: a sleep of the time asked, as in the app.
    private(set) var pausesBetweenLooks = 0
    private var looksHeld = false
    private var looksLetGo = false
    private var lookPausing: [CheckedContinuation<Void, Never>] = []
    /// How long a request of a model made here waits for another of its link's clients' request at the same
    /// address: a moment, where the app waits the request's own timeout. A test holds a request at the recorder
    /// across a connect at its address for as long as it likes; that a request waits is RecorderKit's to test.
    var wireWaitLimit: TimeInterval? = 0.05
    /// How long a model made here waits for a television's list that may still be coming: a moment, where the app
    /// waits three minutes. What the wait does is RecorderKit's to test.
    var tvTitlesWait = TVTitlesWait(every: .milliseconds(5), for: 0.1)
    /// How long a search of a model made here gives each address: a minute, where the app gives 1.2 seconds. A
    /// test holds a probe for as long as it likes, which its deadline would otherwise cut short on a machine that
    /// stands still for a second or two (`Discovery.raced`).
    var scanProbeTimeout: TimeInterval = 60
    /// How long the demo's recorder takes to answer a model made here: no time, where the app has the package's pace,
    /// unless a test that looks at that pace says so (`Surroundings.demoAnswerDelay`).
    var demoAnswerDelay: Duration = .zero
    /// What a model made here calls this device to the recorder and the helper: the model's own unless a test
    /// gives one (`Surroundings.clientName`).
    var clientName = Surroundings.defaultClientName
    /// How many clients a model made here has made, whatever the address: one for each attempt at a recorder.
    private(set) var clientsMade = 0
    /// What the searches of the models made here wrote for the log, in order: kept here in place of the
    /// system's log, for a test to read.
    private(set) var scanLog: [String] = []
    /// The Wi-Fi the phone is on, once a test has put it on one (`joinWiFi`) and until it takes it off
    /// (`leaveWiFi`), and who answers a search: the subnet of the Wi-Fi the phone was last put on.
    private var wifi: LocalNetwork.Interface?
    private var subnet: Subnet?
    /// How many times a model made here read the interfaces a search looks round, and made the transport a
    /// search sends through: what a search in the demo is to read and make none of.
    private(set) var interfacesRead = 0
    private(set) var scanTransportsMade = 0
    /// The addresses a model made here took the surroundings' way to a television for, in order: what nothing in
    /// the demo is to take, the demo's own address least of all.
    private(set) var televisionTransportsMade: [String] = []
    /// Each pause a search of a model made here asked for between one single request and the next, by how
    /// long it asked for, in order and from the moment it asked.
    private(set) var scanPauses: [Duration] = []
    /// Whether those pauses are held (`holdTheSingleRequests`), how many more may end, and the searches
    /// waiting in one.
    private var pausesHeld = false
    private var pausesToLetGo = 0
    private var pausing: [CheckedContinuation<Void, Never>] = []
    /// What the one look at the local network permission says at an address given for a television
    /// (`Surroundings.localNetworkAccess`): allowed, unless a test has the system keep the app off.
    var permissionLookSays: LocalNetwork.Access? = .allowed
    /// The addresses such looks of the models made here were aimed at, and those the waits for the permission
    /// that followed were aimed at, in order.
    private(set) var permissionLooks: [String] = []
    private(set) var permissionWaits: [String] = []
    /// The waits still under way. Each lasts until the test ends it (`permissionComes`), whether or not its task
    /// was cancelled meanwhile: a real one ends when its task is, and one of these stands for a wait the
    /// permission ended in that same moment.
    private var waitingForPermission: [CheckedContinuation<LocalNetwork.Access, Never>] = []
    /// Whether the links' own look at the permission, after a device was silent at its address, says the system
    /// keeps the app off (`Surroundings.linkIsBlocked`): not, unless a test says so.
    var linksAreKeptOff = false
    /// The addresses those looks were aimed at, in order.
    private(set) var linksPermissionLooks: [String] = []
    /// The addresses the hosts' waits for the permission were aimed at, in order, and the waits still under way:
    /// each lasts until the test ends it (`theLinksPermissionComes`), as those above do.
    private(set) var linksPermissionWaits: [String] = []
    private var linksWaitingForPermission: [CheckedContinuation<LocalNetwork.Access, Never>] = []
    /// Whether a model made here asks the system about notifications (`Surroundings.asksAboutNotifications`), and what
    /// it has asked of them, by name and in order: nothing, unless a test turns it on before making the model.
    var asksAboutNotifications = false
    let notifications = NotificationsAsked()
    /// Whether a model made here is on the LAN as the app's is (`Surroundings.reachesTheLAN`): not, unless a test turns
    /// it on before making the model, for the watcher of the network alone. No recorder may be saved then, whose
    /// magic packet would go on the network the test is run on.
    var reachesTheLAN = false
    /// How many watchers of the network a model made here has begun (`Surroundings.watchTheNetwork`), and the report
    /// of the last of them, for as long as the model keeps that watcher.
    private(set) var watchersBegun = 0
    private weak var watcher: Watcher?
    private let suite: String
    /// The slots the recorder and the television of a model made here are saved in: the first of each, unless a test
    /// saves them in others (`saveTheDevices`).
    private(set) var recorderSlot: DeviceSlot = .recorder
    private(set) var televisionSlot: DeviceSlot = .tv

    /// Has the models made here from now on find their recorder and their television saved in these slots, by the
    /// list of the devices saved (`DefaultsKey.savedDevices`), which nothing in the app writes yet.
    func saveTheDevices(in recorder: DeviceSlot, and television: DeviceSlot) {
        (recorderSlot, televisionSlot) = (recorder, television)
        defaults.set("\(recorder.rawValue),\(television.rawValue)", forKey: DefaultsKey.savedDevices)
    }

    /// An address reserved for documentation (RFC 5737). The model never sends anything to it: its requests
    /// go to the transport a test hands it.
    static let host = "192.0.2.10"

    init() throws {
        suite = "BDBridgeTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Another address reserved for documentation, for a test that chooses another recorder.
    static let otherHost = "192.0.2.11"

    /// A model as the app makes one at launch with a recorder saved, whose requests go to `recorder`. No MAC
    /// is saved, and nothing is put on the network by the model itself (`Surroundings.reachesTheLAN`).
    func model(recorder: any HTTPTransport) -> AppModel {
        model { _ in recorder }
    }

    /// The same on a network where each address has a device of its own: what is sent to an address goes to
    /// the recorder named for it here, and at any other address nothing answers. The address saved is `host`
    /// unless told otherwise.
    func model(recorders: [String: any HTTPTransport], saved: String = Bench.host) -> AppModel {
        let nobody = SilentRecorder()
        return model(saved: saved) { recorders[$0] ?? nobody }
    }

    /// The same with one recorder at `host`, reached through a way made afresh for each client the model makes
    /// there and given the number that client was made under (`clientsMade`): which client sent what is then the
    /// way's to put down (`ThroughClient`). Nothing answers at any other address.
    func model(clientByClient way: @escaping (_ client: Int) -> any HTTPTransport) -> AppModel {
        let nobody = SilentRecorder()
        return model(saved: Bench.host) { [weak self] in $0 == Bench.host ? way(self?.clientsMade ?? 0) : nobody }
    }

    /// A model as the app makes one at its first launch: no recorder saved, and nothing answering anywhere.
    func modelWithNoRecorder() -> AppModel {
        let nobody = SilentRecorder()
        return model(saved: nil) { _ in nobody }
    }

    /// Another address reserved for documentation, for the television.
    static let tvHost = "192.0.2.30"

    /// A model with the recorder saved as `model(recorder:)` makes it, and a television at `tvHost` that answers
    /// through `television`: saved as the app's when `saved`, with its registration in `credentials`. The helper's
    /// token is kept in `helperTokens`.
    func model(recorder: any HTTPTransport, television: any HTTPTransport, credentials: any TVCredentialStore,
               saved: Bool = true,
               helperTokens: any TVHelperTokenStore = MemoryTVHelperToken()) -> AppModel {
        if saved {
            defaults.of(televisionSlot).keep(Bench.tvHost, as: DefaultsKey.tvHost)
        } else {
            defaults.of(televisionSlot).forget(DefaultsKey.tvHost)
        }
        return model(transport: { _ in recorder }, tvTransport: { $0 == Bench.tvHost ? television : NoTelevision() },
                     tvCredentials: credentials, tvHelperTokens: helperTokens)
    }

    /// A model as the app makes one in a home with a television and no recorder: no recorder saved and nothing
    /// answering as one anywhere, and the television at `tvHost` answering through `television`, saved with its
    /// registration in `credentials` unless `saved` is false, as at a first launch. The helper's token is kept in
    /// `helperTokens`.
    func modelWithNoRecorder(television: any HTTPTransport, credentials: any TVCredentialStore,
                             saved: Bool = true,
                             helperTokens: any TVHelperTokenStore = MemoryTVHelperToken()) -> AppModel {
        if saved {
            defaults.of(televisionSlot).keep(Bench.tvHost, as: DefaultsKey.tvHost)
        } else {
            defaults.of(televisionSlot).forget(DefaultsKey.tvHost)
        }
        let nobody = SilentRecorder()
        return model(saved: nil, transport: { _ in nobody },
                     tvTransport: { $0 == Bench.tvHost ? television : NoTelevision() }, tvCredentials: credentials,
                     tvHelperTokens: helperTokens)
    }

    /// The phone's own address on a Wi-Fi a test puts it on, reserved for documentation like the others.
    static let phone = "192.0.2.20"

    /// The phone's address on another Wi-Fi, for a test that moves it there: from another range reserved for
    /// documentation, so on another subnet.
    static let phoneElsewhere = "198.51.100.20"

    /// Puts the phone on a Wi-Fi for a search for a recorder and a television to look round, before or after
    /// the model is made: a /24 as a home's is, so 253 addresses around `phone`, with `recorders` at theirs on
    /// the recorder's port, `televisions` at theirs on port 80, and nobody at the rest, who are silent but for
    /// those the test has refuse (`refusing`). The search's requests go to the subnet handed back and nowhere
    /// else. Until a test calls this the phone is on no Wi-Fi, and a search by a model made here says so and
    /// asks nobody.
    @discardableResult
    func joinWiFi(with recorders: [String: any HTTPTransport] = [:],
                  televisions: [String: any HTTPTransport] = [:], refusing: Set<String> = [],
                  as phone: String = Bench.phone) -> Subnet {
        let subnet = Subnet(recorders, televisions: televisions, refusing: refusing)
        wifi = LocalNetwork.Interface(name: "en0", address: phone, netmask: "255.255.255.0", broadcasts: true)
        self.subnet = subnet
        return subnet
    }

    /// Takes the phone off its Wi-Fi: a search finds no interface to look round. What one sent all the same
    /// would still go to the subnet of the Wi-Fi the phone was on, and be counted there.
    func leaveWiFi() {
        wifi = nil
    }

    /// Holds a search at each pause it makes before a single request, which is where one is after a look that
    /// was turned away: none is made until the test lets it (`letSingleRequestsGo`). Unless a test calls this a
    /// pause takes no time.
    func holdTheSingleRequests() {
        pausesHeld = true
    }

    /// Lets `count` pauses end, those waiting now or the next to be asked for: a search makes one single
    /// request after each.
    func letSingleRequestsGo(_ count: Int = 1) {
        pausesToLetGo += count
        while pausesToLetGo > 0, !pausing.isEmpty {
            pausesToLetGo -= 1
            pausing.removeFirst().resume()
        }
    }

    /// Holds no pause any more, and ends those waiting.
    func letEverySingleRequestGo() {
        pausesHeld = false
        pausesToLetGo = 0
        for pause in pausing { pause.resume() }
        pausing = []
    }

    /// Whether a model made here is waiting for the local network permission at an address given for a
    /// television.
    var isWaitingForPermission: Bool { !waitingForPermission.isEmpty }

    /// Ends every wait for the permission under way with `access`: the reader allowed the local network, unless
    /// the test says the wait came to something else.
    func permissionComes(_ access: LocalNetwork.Access = .allowed) {
        for wait in waitingForPermission { wait.resume(returning: access) }
        waitingForPermission = []
    }

    /// Ends every wait for the permission a host of a model made here has under way with `access`.
    func theLinksPermissionComes(_ access: LocalNetwork.Access = .allowed) {
        for wait in linksWaitingForPermission { wait.resume(returning: access) }
        linksWaitingForPermission = []
    }

    private func lookAtTheLinksPermission(at host: String) -> Bool {
        linksPermissionLooks.append(host)
        return linksAreKeptOff
    }

    private func waitForTheLinksPermission(at host: String) async -> LocalNetwork.Access {
        linksPermissionWaits.append(host)
        return await withCheckedContinuation { linksWaitingForPermission.append($0) }
    }

    private func lookAtThePermission(at host: String) -> LocalNetwork.Access? {
        permissionLooks.append(host)
        return permissionLookSays
    }

    private func waitForThePermission(at host: String) async -> LocalNetwork.Access {
        permissionWaits.append(host)
        return await withCheckedContinuation { waitingForPermission.append($0) }
    }

    /// Holds each pause between two looks of a model made here from now, until `letTheLooksGo`.
    func holdTheLooks() {
        looksHeld = true
    }

    /// Ends the pauses between two looks that are held, and each one after them at once.
    func letTheLooksGo() {
        looksLetGo = true
        lookPausing.forEach { $0.resume() }
        lookPausing = []
    }

    private func pauseBetweenLooks(for time: Duration) async throws {
        pausesBetweenLooks += 1
        if looksLetGo { return }
        guard looksHeld else { return try await Task.sleep(for: time) }
        await withCheckedContinuation { lookPausing.append($0) }
    }

    /// The pause a search of a model made here makes before a single request. It does not end for the
    /// search being stopped: a test ends it, and looks at what the search did then.
    private func pause(for time: Duration) async {
        scanPauses.append(time)
        guard pausesHeld else { return }
        if pausesToLetGo > 0 {
            pausesToLetGo -= 1
        } else {
            await withCheckedContinuation { pausing.append($0) }
        }
    }

    private func model(saved: String? = Bench.host,
                       transport: @escaping (String) -> any HTTPTransport,
                       tvTransport: @escaping (String) -> any HTTPTransport = { _ in NoTelevision() },
                       tvCredentials: any TVCredentialStore = MemoryTVCredentials(),
                       tvHelperTokens: any TVHelperTokenStore = MemoryTVHelperToken()) -> AppModel {
        if let saved {
            defaults.of(recorderSlot).keep(saved, as: DefaultsKey.recorderHost)
        } else {
            defaults.of(recorderSlot).forget(DefaultsKey.recorderHost)
        }
        let folder = folder
        var surroundings = Surroundings(
            defaults: defaults,
            folder: { folder },
            transport: { [weak self] host in
                self?.clientsMade += 1
                return transport(host)
            },
            // Weak: the looks after a network report can outlast the test that made them.
            networkSignature: { [weak self] in
                self?.networkReads += 1
                return self?.network ?? ""
            },
            reachesTheLAN: reachesTheLAN,
            asksAboutNotifications: asksAboutNotifications,
            busyRetryDelay: 0...0,
            recorderPowerOnLimit: recorderPowerOnLimit,
            recorderSettlesOnceOn: 0,
            storeBusyTimeoutMilliseconds: storeBusyTimeoutMilliseconds,
            slotReadAgainAfter: slotReadAgainAfter,
            slotSettling: slotSettling,
            pauseBetweenLooks: { [weak self] in try await self?.pauseBetweenLooks(for: $0) },
            wireWaitLimit: wireWaitLimit,
            tvTransport: { [weak self] host in
                self?.televisionTransportsMade.append(host)
                return tvTransport(host)
            },
            tvCredentials: tvCredentials,
            tvHelperTokens: tvHelperTokens,
            tvTitlesWait: tvTitlesWait,
            localNetworkAccess: { [weak self] host in
                guard let self else { return .allowed }
                return await self.lookAtThePermission(at: host)
            },
            waitForLocalNetwork: { [weak self] in await self?.waitForThePermission(at: $0) ?? .unavailable },
            linkIsBlocked: { [weak self] in await self?.lookAtTheLinksPermission(at: $0) ?? false },
            waitForTheLinksPermission: { [weak self] in
                await self?.waitForTheLinksPermission(at: $0) ?? .unavailable
            },
            lanInterfaces: { [weak self] in
                self?.interfacesRead += 1
                return (self?.wifi).map { [$0] } ?? []
            },
            scanTransport: { [weak self] in
                self?.scanTransportsMade += 1
                return self?.subnet ?? Subnet()
            },
            scanPause: { [weak self] in await self?.pause(for: $0) },
            scanProbeTimeout: scanProbeTimeout,
            scanLog: { [weak self] in self?.scanLog.append($0) })
        surroundings.clientName = clientName
        surroundings.demoAnswerDelay = demoAnswerDelay
        surroundings.notifications = notifications.asked
        surroundings.watchTheNetwork = { [weak self] reported in
            let watcher = Watcher(reported)
            self?.watchersBegun += 1
            self?.watcher = watcher
            return watcher
        }
        return AppModel(surroundings: surroundings)
    }

    /// Every setting kept here, by the name it is kept under.
    var settingsKept: [String: Any] { defaults.persistentDomain(forName: suite) ?? [:] }

    /// The database a model made here opens for a real recorder.
    var guidePath: String { Storage.guidePath(demo: false, in: folder) }

    /// Puts the demo's invented guide where the model will look, as a guide fetched on an earlier day would
    /// be. Every broadcasting type counts as answered for, so a connect has nothing to fetch.
    func cacheAGuide() async throws {
        let store = try GuideStore(path: guidePath)
        try await DemoLineUp.seed(store, for: recorderSlot, beside: televisionSlot) { _, _ in nil }
    }

    /// Saves a MAC as the app keeps one for waking the recorder, with the address it was read at. A model made
    /// here sends nothing to it (`model(recorder:)`).
    func keep(mac: String, readAt host: String? = Bench.host) {
        defaults.set(mac, forKey: DefaultsKey.recorderMac)
        defaults.set(host, forKey: DefaultsKey.recorderMacHost)
    }

    /// Leaves the defaults as a version of the app that kept the demo's address where the real recorder's is saved
    /// left them with the demo on: the flag, and the real recorder's address and MAC, empty for none, set aside. The
    /// demo's address where the real one was is for the test to put there: `model(recorders:saved:)` saves one.
    func inTheDemoOfAnEarlierVersion(realHost: String, realMac: String?) {
        defaults.set(realHost, forKey: DefaultsKey.hostBeforeDemo)
        defaults.set(realMac ?? "", forKey: DefaultsKey.macBeforeDemo)
        defaults.set(true, forKey: DefaultsKey.demoData)
    }

    /// Has the watcher of the network report a change, as the system does. Whether there was one to report by.
    func reportTheNetwork() -> Bool {
        watcher?.reported()
        return watcher != nil
    }

    /// A watcher of the network as a model keeps one: gone once the model lets go of it.
    private final class Watcher {
        let reported: @Sendable () -> Void
        init(_ reported: @escaping @Sendable () -> Void) { self.reported = reported }
    }

    func throwAway() {
        // A search still held at a pause would wait for good, and so would a wait for the permission or a look.
        letEverySingleRequestGo()
        letTheLooksGo()
        permissionComes(.unavailable)
        theLinksPermissionComes(.unavailable)
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
}

/// What a model asked of the system about notifications, by name and in order, in place of the system (`asked`).
final class NotificationsAsked: @unchecked Sendable {
    private let lock = NSLock()
    private var names: [String] = []

    /// Everything asked but where the reader stands on them, which is said to be refused.
    var all: [String] { lock.withLock { names } }
    /// How often the system's dialog was asked for.
    var dialogs: Int { all.filter { $0 == "askIfNeeded" }.count }

    private func note(_ name: String) { lock.withLock { names.append(name) } }

    var asked: Notifications {
        Notifications(permission: { .denied }, allowQuietly: { self.note("allowQuietly") },
                      askIfNeeded: { self.note("askIfNeeded") }, recorder: { _, _ in self.note("recorder") },
                      withdrawTelevision: { _ in self.note("withdrawTelevision") },
                      withdrawTelevisionNotYet: { self.note("withdrawTelevisionNotYet") })
    }
}
