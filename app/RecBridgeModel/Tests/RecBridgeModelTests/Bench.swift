import Foundation
@testable import RecorderKit
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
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
    /// The addresses the hosts' waits for the permission were aimed at, in order, and the waits still under way:
    /// each lasts until the test ends it (`theLinksPermissionComes`), as those above do.
    private(set) var linksPermissionWaits: [String] = []
    private var linksWaitingForPermission: [CheckedContinuation<LocalNetwork.Access, Never>] = []
    private let suite: String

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
    /// through `television`: saved as the app's when `saved`, with its registration in `credentials`.
    func model(recorder: any HTTPTransport, television: any HTTPTransport, credentials: any TVCredentialStore,
               saved: Bool = true) -> AppModel {
        if saved {
            defaults.set(Bench.tvHost, forKey: DefaultsKey.tvHost)
        } else {
            defaults.removeObject(forKey: DefaultsKey.tvHost)
        }
        return model(transport: { _ in recorder }, tvTransport: { $0 == Bench.tvHost ? television : NoTelevision() },
                     tvCredentials: credentials)
    }

    /// A model as the app makes one in a home with a television and no recorder: no recorder saved and nothing
    /// answering as one anywhere, and the television at `tvHost` answering through `television`, saved with its
    /// registration in `credentials` unless `saved` is false, as at a first launch. The helper's token is kept in
    /// `helperTokens`.
    func modelWithNoRecorder(television: any HTTPTransport, credentials: any TVCredentialStore,
                             saved: Bool = true,
                             helperTokens: any TVHelperTokenStore = MemoryTVHelperToken()) -> AppModel {
        if saved {
            defaults.set(Bench.tvHost, forKey: DefaultsKey.tvHost)
        } else {
            defaults.removeObject(forKey: DefaultsKey.tvHost)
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
            defaults.set(saved, forKey: DefaultsKey.recorderHost)
        } else {
            defaults.removeObject(forKey: DefaultsKey.recorderHost)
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
            networkSignature: { [weak self] in self?.network ?? "" },
            reachesTheLAN: false,
            asksAboutNotifications: false,
            busyRetryDelay: 0...0,
            recorderPowerOnLimit: recorderPowerOnLimit,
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
            linkIsBlocked: { [weak self] _ in await self?.linksAreKeptOff ?? false },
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
        return AppModel(surroundings: surroundings)
    }

    /// The database a model made here opens for a real recorder.
    var guidePath: String { Storage.guidePath(demo: false, in: folder) }

    /// Puts the demo's invented guide where the model will look, as a guide fetched on an earlier day would
    /// be. Every broadcasting type counts as answered for, so a connect has nothing to fetch.
    func cacheAGuide() async throws {
        try await DemoLineUp.seed(GuideStore(path: guidePath)) { _, _ in nil }
    }

    /// Saves a MAC as the app keeps one for waking the recorder, with the address it was read at. A model made
    /// here sends nothing to it (`model(recorder:)`).
    func keep(mac: String, readAt host: String? = Bench.host) {
        defaults.set(mac, forKey: DefaultsKey.recorderMac)
        defaults.set(host, forKey: DefaultsKey.recorderMacHost)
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

/// A recorder that says nothing, as one does that has left the network, or that is at home while the phone
/// is not: every request fails the way silence does. `holding` keeps each request waiting until `letGo()`, for
/// a test that looks at the app while it is still waiting on the recorder.
actor SilentRecorder: HTTPTransport {
    private(set) var asked = 0
    private var holding: Bool
    private var held: [CheckedContinuation<Void, Never>] = []

    init(holding: Bool = false) {
        self.holding = holding
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        asked += 1
        if holding { await withCheckedContinuation { held.append($0) } }
        throw RecorderError.transport("The request timed out.")
    }

    func letGo() {
        holding = false
        for request in held { request.resume() }
        held = []
    }
}

/// The subnet of a Wi-Fi a test has put the phone on (`Bench.joinWiFi`), as a search for a recorder and a
/// television meets it: what is sent to an address goes, by its port, to the recorder the test put there (the
/// recorder's port) or to the television (port 80), and anywhere else nobody answers -- a recorder's address
/// at port 80 among them. A request to such an address and port fails as the system has one fail, in the text
/// a search's tally reads the system's code out of (`ScanTally`): timed out where the address is silent -- at
/// once, where a real one is silent for as long as the request waits -- or refused, at either port of the
/// addresses the subnet was made to have refuse.
/// `turnEverythingAway` is the phone letting nothing out, as it may behind the system's question about the
/// local network: every request, a recorder's address included, fails at once for want of a network to send
/// on, until `letEverythingOut` -- every one but those to the address the test names as let through unasked,
/// as the system lets through a DNS server or a proxy on the local network (TN3179), which come back as they
/// would with nothing turned away. `hold` keeps each request waiting until `letGo()` -- from now, or once so
/// many more have gone by, all but those to one address if the test names one -- and it then comes back
/// however the subnet is by then. `asked` counts the
/// requests, `askedOf` has the addresses they were for, in order, and `askedAt` the addresses with their
/// ports and methods.
actor Subnet: HTTPTransport {
    private let recorders: [String: any HTTPTransport]
    private let televisions: [String: any HTTPTransport]
    private let refusing: Set<String>
    private(set) var asked = 0
    private(set) var askedOf: [String] = []
    private(set) var askedAt: [(host: String, port: Int, method: String)] = []
    private var turnsAway = false
    private var letThrough: String?
    /// How many requests had been asked when the holding began: each one after them is held, but those to the
    /// address named as not held.
    private var holdingAfter: Int?
    private var notHeld: String?
    private var held: [CheckedContinuation<Void, Never>] = []

    init(_ recorders: [String: any HTTPTransport] = [:], televisions: [String: any HTTPTransport] = [:],
         refusing: Set<String> = []) {
        self.recorders = recorders
        self.televisions = televisions
        self.refusing = refusing
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        asked += 1
        let host = request.url.host() ?? ""
        let port = request.url.port ?? 80
        askedOf.append(host)
        askedAt.append((host, port, request.method))
        if let holdingAfter, asked > holdingAfter, host != notHeld {
            await withCheckedContinuation { held.append($0) }
        }
        guard !turnsAway || host == letThrough else { throw Self.failure(-1009) }
        let device = port == Upnp.port ? recorders[host] : port == 80 ? televisions[host] : nil
        guard let device else { throw Self.failure(refusing.contains(host) ? -1004 : -1001) }
        return try await device.send(request)
    }

    func turnEverythingAway(but letThrough: String? = nil) {
        turnsAway = true
        self.letThrough = letThrough
    }

    func letEverythingOut() {
        turnsAway = false
    }

    func hold(after more: Int = 0, but host: String? = nil) {
        holdingAfter = asked + more
        notHeld = host
    }

    func letGo() {
        holdingAfter = nil
        notHeld = nil
        for request in held { request.resume() }
        held = []
    }

    /// A failure in transit as `URLSessionTransport` keeps one: the system's text for it, which names the
    /// domain and the code first. No address follows here, where the system's own names the one asked.
    private static func failure(_ code: Int) -> RecorderError {
        .transport("Error Domain=NSURLErrorDomain Code=\(code) \"(null)\"")
    }
}

/// The demo's recorder while the phone is at home, and silence while it is not -- which is how a recorder that
/// is up looks from a phone that has left the Wi-Fi. It keeps its MAC to itself, so the model has nothing to
/// wake and gives up at once instead of spending the half minute of waking a real app would. `holding` keeps
/// what was sent while away waiting until `letGo()`, and then it fails however the phone is by then: a request
/// that went out while the Wi-Fi was gone is lost even if the Wi-Fi comes back before it times out. `refusing`
/// names SOAP actions it turns down with a 500 and nothing in it while at home: how another model of the series
/// might answer a call the app only makes to show something.
actor RecorderAtHome: HTTPTransport {
    private let recorder = DemoRecorder()
    private let refusing: Set<String>
    private var reachable = true
    private var holding = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private(set) var asked = 0

    init(refusing: Set<String> = []) {
        self.refusing = refusing
    }

    func setReachable(_ value: Bool, holding: Bool = false) {
        reachable = value
        self.holding = holding
    }

    func letGo() {
        holding = false
        for request in held { request.resume() }
        held = []
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        asked += 1
        guard reachable else {
            if holding { await withCheckedContinuation { held.append($0) } }
            throw RecorderError.transport("The request timed out.")
        }
        if let action = request.headers["SOAPACTION"],
           action.contains("#X_GetPrivateIp") || refusing.contains(where: { action.contains("#\($0)") }) {
            return HTTPResponse(statusCode: 500)
        }
        return try await recorder.send(request)
    }
}

/// Something at the address that is not a recorder -- a television, a router's own page: it answers, and
/// every answer is a 404. An answer, so not silence, and nothing that describes a recorder.
actor NotARecorder: HTTPTransport {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        HTTPResponse(statusCode: 404)
    }
}

/// A recorder that says which it is: the demo's answers under a UDN of its own, with the same recordings,
/// reservations and keyword conditions under the same numbers -- which is how two recorders look to the app,
/// each numbering its own from the same start. It keeps its MAC to itself, as `RecorderAtHome` does, and
/// counts what it is asked, by SOAP action or by the file's name.
///
/// `become` has it answer as another recorder from then on: the address the first one had, handed to a second;
/// `stopSayingWhich` has it go on as itself with no UDN in its description.
/// `hold` keeps every request waiting until `letGo()` -- or only the requests of one kind, or with `holdTheNext`
/// only the next of one kind -- for a test that looks at the app in between; `letGo(only:)` lets those of one
/// kind go and keeps the rest, and `letTheFirstGo(of:)` lets one request go and holds on, for a test that holds
/// one request of a kind and then the next. `goQuiet` has it say nothing to a few requests, as a recorder that
/// has left the network does: the next ones, or the ones after it has answered so many, or the next of one kind.
/// A request held and then let go is one of them. `busyAtTheDoor` has it busy with somebody else whenever it is
/// asked who it is -- a 503 to its description, as a BDZ answers a request that arrives while it is serving
/// another -- and answering everything else: there, and not saying which it is, until `comeFree()`.
///
/// `answer` has it say something of the test's own in place of the demo's answer to the next requests of one
/// kind -- a fault with a code, a bare status, a `Result`, a whole body, or nothing at all -- `beBusy` is that
/// for one whole call that fails as busy, and `beAMomentBehind` has the list after its next delete or change be
/// the one from before it. `haveACopy` puts one broadcast on its disk twice. `describeItself(givingAGuide:)` has
/// its description say whether it gives a guide. `heard` is everything it was asked, in the order it arrived, and
/// `elements(of:)` what the last of one kind carried.
actor NamedRecorder: HTTPTransport {
    /// Sony's OUI and the rest zeroed, as everywhere in this repository, with a last digit of its own.
    static func udn(_ last: Int) -> String { "uuid:00000000-0000-0000-0000-f84e1700000\(last)" }

    private var recorder: DemoRecorder
    /// Whether it holds the demo's USB disk, which what it becomes holds as well (`become`).
    private let usbDisk: Bool
    private var udn: String
    private var quiet = 0
    private var answersBeforeQuiet = 0
    private var quietOn: String?
    private var holding = false
    private var holdingOnly: String?
    private var holdingNext: String?
    /// The requests held, each with its kind, in the order they arrived.
    private var held: [(what: String, request: CheckedContinuation<Void, Never>)] = []
    private var busy = false
    private(set) var asked: [String: Int] = [:]
    /// Everything it was asked, in the order it arrived, by SOAP action or by the file's name.
    private(set) var heard: [String] = []
    /// The name each request it was asked called its client by (`Soap.clientInfo`), in order: "none" for one
    /// that gave none.
    private(set) var namesHeard: [String] = []
    /// What it was told to answer, by kind (`answer`).
    private var told: [String: (answer: Answer, times: Int, after: Int)] = [:]
    /// Whether the list after its next delete or change of a reservation is to be an old one (`beAMomentBehind`), the
    /// last list it gave, and the old one it is about to give.
    private var behind = false
    private var lastList: HTTPResponse?
    private var staleList: HTTPResponse?
    /// The `Elements` argument of the last request of each kind that carried one (`elements(of:)`).
    private var lastElements: [String: String] = [:]
    /// Whether its list of recordings gives one broadcast twice (`haveACopy`).
    private var hasACopy = false
    /// Whether its description says it gives a guide (`describeItself(givingAGuide:)`), as the demo's does.
    private var givesAGuide = true
    /// The model its description says it is besides the demo's make (`describeItself(as:)`); none unless told.
    private var product: String?

    /// With `usbDisk` it answers the slot, and lists that disk's recordings, as the demo's recorder does with one.
    init(_ last: Int, usbDisk: Bool = false) {
        udn = Self.udn(last)
        self.usbDisk = usbDisk
        recorder = DemoRecorder(usbDisk: usbDisk)
    }

    /// One that says it is a recorder and not which: its description carries no UDN.
    static func nameless() -> NamedRecorder {
        NamedRecorder(udn: "")
    }

    private init(udn: String) {
        self.udn = udn
        usbDisk = false
        recorder = DemoRecorder()
    }

    func become(_ last: Int) {
        udn = Self.udn(last)
        recorder = DemoRecorder(usbDisk: usbDisk)
        // The list it was behind with was the other recorder's. What a test told it with `answer` stays, and so
        // does a copy on its disk (`haveACopy`), the second recorder numbering its recordings as the first did.
        (behind, lastList, staleList) = (false, nil, nil)
    }

    /// The same recorder, no longer saying which it is.
    func stopSayingWhich() {
        udn = ""
    }

    /// From now on its description says that it gives a guide, or that it gives none (`EPG_CAP` 00), as a model
    /// with no guide to give says: what it becomes (`become`) says the same. Its files are as they were, and a
    /// client that has read the description asks it for none of them (`RecorderClient.guide`).
    func describeItself(givingAGuide gives: Bool) {
        givesAGuide = gives
    }

    /// From now on its description says it is `product` (`RecorderDescription.product`), which the demo's does not:
    /// what it becomes (`become`) says the same, until it is told another.
    func describeItself(as product: String) {
        self.product = product
    }

    func hold(only what: String? = nil) {
        holding = true
        holdingOnly = what
    }

    /// Holds the next request of one kind -- a SOAP action, or a file by its name -- until `letGo()`, and lets
    /// every other through, the ones of that kind after it among them.
    func holdTheNext(_ what: String) {
        holdingNext = what
    }

    func letGo() {
        holding = false
        holdingOnly = nil
        holdingNext = nil
        for (_, request) in held { request.resume() }
        held = []
    }

    /// Lets the requests of one kind that are held go, and holds no more of that kind. The requests of other
    /// kinds that are held stay held, and a hold of the next of another kind stays set.
    func letGo(only what: String) {
        if holdingOnly == what { (holding, holdingOnly) = (false, nil) }
        if holdingNext == what { holdingNext = nil }
        for (kind, request) in held where kind == what { request.resume() }
        held.removeAll { $0.what == what }
    }

    /// Lets the request of one kind that has been held longest go, and nothing else: whatever hold is set stays
    /// set. With every request of a kind held (`hold(only:)`), the next of that kind is therefore held as it
    /// arrives, which `letGo(only:)` would let through; with `holdTheNext` asked for again first, likewise. It
    /// does nothing while none of that kind is held: a test waits for the request to have arrived (`asked`).
    func letTheFirstGo(of what: String) {
        guard let first = held.firstIndex(where: { $0.what == what }) else { return }
        held.remove(at: first).request.resume()
    }

    func goQuiet(for requests: Int, after answering: Int = 0) {
        quiet = requests
        answersBeforeQuiet = answering
    }

    /// Silent to the next request of one kind -- a SOAP action, or a file by its name -- whatever comes before it.
    func goQuiet(on what: String) {
        quietOn = what
    }

    func busyAtTheDoor() {
        busy = true
    }

    func comeFree() {
        busy = false
    }

    /// Answers the next `times` requests of one kind -- a SOAP action, or a file by its name -- with `answer` in
    /// place of the demo's, once it has let `skipping` more of that kind through. One script to a kind. A request
    /// held and then let go meets it; one `goQuiet` took does not count. Counted in `asked` like any other.
    /// With `.silence` it says nothing to them: to the third of a kind, say, where `goQuiet(on:)` is the next
    /// alone.
    func answer(_ what: String, with answer: Answer, times: Int = 1, after skipping: Int = 0) {
        told[what] = (answer, times, skipping)
    }

    /// Answers requests of one kind as the demo's would from now on: what `answer` told it for that kind is
    /// forgotten, however many times were left.
    func stopAnswering(_ what: String) {
        told[what] = nil
    }

    /// Busy with somebody else for one whole call of one kind: a 503 to the request and to both tries the client
    /// makes after it, which is three in `asked`. Fewer than three is a call that goes through late.
    func beBusy(with what: String, after skipping: Int = 0) {
        answer(what, with: .status(503), times: 3, after: skipping)
    }

    /// One broadcast on its disk twice, from now on: its list gives two of its recordings one title, and what it
    /// says each is about is the same, as it is for every recording of the demo's (`RecorderWithACopy`, which
    /// can be told nothing else). A scan for duplicates therefore finds one set, on a recorder whose answers a
    /// test can still hold, script and silence.
    func haveACopy() {
        hasACopy = true
    }

    /// A moment behind itself, once: the list it gives after the next reservation it deletes or changes still has
    /// it, as it was.
    /// The old list is the last one it gave, so it has to have given one: armed before any read, it does
    /// nothing.
    func beAMomentBehind() {
        behind = true
    }

    /// How often it has been asked for `what` -- a SOAP action, or a file by its name: since it was made, or
    /// since `before`, which is its `asked` at an earlier moment.
    func asked(_ what: String, since before: [String: Int] = [:]) -> Int {
        (asked[what] ?? 0) - (before[what] ?? 0)
    }

    /// What it has been asked since it had been asked `count` things (`heard.count` at an earlier moment).
    func heard(since count: Int) -> [String] {
        Array(heard.dropFirst(count))
    }

    /// The `Elements` the last request of one kind carried, as it was sent -- a create, a change, a clash check,
    /// a condition -- whatever was answered; nil when no request of that kind carried any.
    func elements(of what: String) -> String? {
        lastElements[what]
    }

    /// What kind of request `request` is: its SOAP action, or the file it asks for by its name. The internal
    /// disk's own size is told from the slot's, which the same action asks (`Ask.ownDisk`).
    static func kind(of request: HTTPRequest) -> String {
        let kind = request.headers["SOAPACTION"].flatMap { $0.split(separator: "#").last }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) } ?? request.url.lastPathComponent
        let body = String(decoding: request.body ?? Data(), as: UTF8.self)
        guard kind == Ask.slot,
              body.contains("<recordDestinationID>\(RecorderDisk.internalID)</recordDestinationID>") else { return kind }
        return Ask.ownDisk
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let what = Self.kind(of: request)
        asked[what, default: 0] += 1
        heard.append(what)
        namesHeard.append(request.headers[Soap.clientInfoHeader] ?? "none")
        if let body = request.body, let elements = (try? XmlNode.parse(body))?.firstDescendantText("Elements") {
            lastElements[what] = elements
        }
        if holdingNext == what {
            holdingNext = nil
            await withCheckedContinuation { held.append((what, $0)) }
        }
        if holding, holdingOnly == nil || holdingOnly == what {
            await withCheckedContinuation { held.append((what, $0)) }
        }
        if quietOn == what {
            quietOn = nil
            throw RecorderError.transport("The request timed out.")
        }
        if quiet > 0 {
            if answersBeforeQuiet > 0 {
                answersBeforeQuiet -= 1
            } else {
                quiet -= 1
                throw RecorderError.transport("The request timed out.")
            }
        }
        if var script = told[what] {
            if script.after > 0 {
                script.after -= 1
                told[what] = script
            } else {
                script.times -= 1
                told[what] = script.times > 0 ? script : nil
                return try script.answer.response
            }
        }
        if busy, request.url.path == "/description.xml" { return HTTPResponse(statusCode: 503) }
        if what == "X_GetPrivateIp" { return HTTPResponse(statusCode: 500) }
        let list = "X_GetRecordScheduleList"
        if what == list, let stale = staleList {
            staleList = nil
            return stale
        }
        let response = try await recorder.send(request)
        if what == list { lastList = response }
        if what == "X_DeleteRecordSchedule" || what == "X_UpdateRecordSchedule", behind {
            behind = false
            staleList = lastList
        }
        if hasACopy, what == "X_GetTitleList" {
            let twice = response.text.replacingOccurrences(of: "第３話", with: "第４話")
            return HTTPResponse(statusCode: response.statusCode, body: Data(twice.utf8))
        }
        guard request.url.path == "/description.xml" else { return response }
        var described = response.text.replacingOccurrences(of: "uuid:00000000-0000-0000-0000-000000000000", with: udn)
        if !givesAGuide {
            described = described.replacingOccurrences(of: "<av:EPG_CAP>03</av:EPG_CAP>",
                                                       with: "<av:EPG_CAP>00</av:EPG_CAP>")
        }
        if let product {
            let named = "<s-bras:productName xmlns:s-bras=\"urn:s-bras-org:s-bras\">\(product)</s-bras:productName>"
            described = described.replacingOccurrences(of: "</device>", with: named + "</device>")
        }
        return HTTPResponse(statusCode: 200, body: Data(described.utf8))
    }
}

/// One client's way to a `NamedRecorder` (`Bench.model(clientByClient:)`): it hands the recorder everything as it
/// is, and puts down in `sent` the kind of each request with the number of the client that sent it.
struct ThroughClient: HTTPTransport {
    let client: Int
    let recorder: NamedRecorder
    let sent: SentByClient

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        await sent.put(NamedRecorder.kind(of: request), by: client)
        return try await recorder.send(request)
    }
}

/// What the clients of one model sent their recorder, in the order it was sent: each request's kind with the
/// number of the client that sent it (`ThroughClient`).
actor SentByClient {
    private(set) var sent: [(client: Int, what: String)] = []

    func put(_ what: String, by client: Int) {
        sent.append((client, what))
    }

    /// The clients that sent a request of kind `what` since `count` requests had been sent, one for each request.
    func clients(sending what: String, since count: Int) -> [Int] {
        sent.dropFirst(count).filter { $0.what == what }.map { $0.client }
    }
}

extension NamedRecorder {
    /// What it answers in place of the demo's answer, when a test has it do so (`answer`).
    ///
    /// Some of these a BDZ-FBT4100 has been seen to give (docs/xsrs-api.md, docs/porting.md): 804 to a change or
    /// a delete of a reservation it no longer has, 820 to a recording it no longer has, 831 to a reservation
    /// that follows a programme on a channel it cannot receive, 880 to playback in standby, a 503 while it is
    /// busy with somebody else, a 500 for a guide file it has not built. The rest stand in for a recorder that
    /// turns something down, or answers oddly, where none has been seen to: 402 to anything but a request of
    /// the wrong shape -- to a read, above all -- a `Result` that is not XML, and the list a moment behind
    /// (`beAMomentBehind`). Silence is a recorder that has left the network, and a body is whatever the test
    /// hands it: a guide file as a recorder serves one, or an answer a recorder is not known to give.
    enum Answer: Sendable, Equatable {
        /// A SOAP fault as a BDZ gives one: HTTP 500 with the UPnP error code in its body.
        case fault(Int)
        /// A status and nothing with it.
        case status(Int)
        /// HTTP 200 and this text as the `Result` of a SOAP answer, escaped as the recorder sends one.
        case result(String)
        /// HTTP 200 and these bytes, as they are: a guide file, or a SOAP answer the test wrote out (`text`).
        case body(Data)
        /// Nothing: the request fails as one does that nobody answered.
        case silence

        /// HTTP 200 and this text in `element` of a SOAP answer, escaped as the recorder sends one: for what a
        /// recorder answers in another element than `Result`, as it does the free space
        /// (`RecordDestinationInfo`).
        static func text(_ text: String, in element: String) -> Answer {
            .body(Data(answering("<\(element)>\(Soap.escape(text))</\(element)>").utf8))
        }

        /// The fault's body is the one the package's own tests use (`StubTransport.fault`), and the code in it
        /// has nothing around it: it is compared as text. The `Result` is in the envelope the demo builds.
        /// Silence is thrown, as a transport throws it.
        var response: HTTPResponse {
            get throws {
                let open = "<?xml version=\"1.0\"?>"
                    + "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\"><s:Body>"
                let close = "</s:Body></s:Envelope>"
                switch self {
                case .status(let status):
                    return HTTPResponse(statusCode: status)
                case .fault(let code):
                    let fault = "<s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring>"
                        + "<detail><UPnPError xmlns=\"urn:schemas-upnp-org:control-1-0\"><errorCode>\(code)</errorCode>"
                        + "</UPnPError></detail></s:Fault>"
                    return HTTPResponse(statusCode: 500, body: Data((open + fault + close).utf8))
                case .result(let text):
                    return HTTPResponse(statusCode: 200,
                                        body: Data(Self.answering("<Result>\(Soap.escape(text))</Result>").utf8))
                case .body(let body):
                    return HTTPResponse(statusCode: 200, body: body)
                case .silence:
                    throw RecorderError.transport("The request timed out.")
                }
            }
        }

        /// A SOAP answer with `inner` in it, in the envelope the demo builds.
        private static func answering(_ inner: String) -> String {
            "<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\"><s:Body>"
                + "<u:Response xmlns:u=\"\(Upnp.xsrsService)\">\(inner)</u:Response></s:Body></s:Envelope>"
        }
    }
}

/// The demo's recorder with one broadcast on its disk twice: its list gives two of its recordings one title,
/// and what it says each is about is the same, as it is for every recording of the demo's. A scan for
/// duplicates therefore finds one set and ticks a copy. It keeps its MAC to itself, as `RecorderAtHome` does,
/// so that a model which has met it wakes nothing afterwards.
actor RecorderWithACopy: HTTPTransport {
    private let recorder = DemoRecorder()

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let action = request.headers["SOAPACTION"] ?? ""
        if action.contains("#X_GetPrivateIp") { return HTTPResponse(statusCode: 500) }
        let response = try await recorder.send(request)
        guard action.contains("#X_GetTitleList") else { return response }
        let twice = response.text.replacingOccurrences(of: "第３話", with: "第４話")
        return HTTPResponse(statusCode: response.statusCode, body: Data(twice.utf8))
    }
}

/// The invented television with its answers held until `letGo()`. Unless told otherwise it holds every answer
/// from the first: a television part way through an attach. Made `holding: false` it answers, until `hold` has
/// it keep its requests waiting -- or only those of one method -- for a test that looks at the app while a read
/// or a delete is out. A request held is not among the television's `calls` until it is let go.
actor HeldTelevision: HTTPTransport {
    private let television: DemoTV
    private var holding: Bool
    private var holdingOnly: String?
    private var held: [CheckedContinuation<Void, Never>] = []

    init(_ television: DemoTV, holding: Bool = true) {
        self.television = television
        self.holding = holding
    }

    var isHolding: Bool { !held.isEmpty }

    func hold(only method: String? = nil) {
        holding = true
        holdingOnly = method
    }

    func letGo() {
        holding = false
        holdingOnly = nil
        for request in held { request.resume() }
        held = []
    }

    /// Lets the request held longest go, alone: the others stay held, and what comes next is held as before.
    /// For a test that holds two at once and lets them go one at a time, in the order they came.
    func letGoFirst() {
        guard !held.isEmpty else { return }
        held.removeFirst().resume()
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        if holding, holdingOnly == nil || holdingOnly == Self.method(of: request) {
            await withCheckedContinuation { held.append($0) }
        }
        return try await television.send(request)
    }

    /// The method a request asks for, as the television's API names it in the body.
    private static func method(of request: HTTPRequest) -> String? {
        let body = try? JSONSerialization.jsonObject(with: request.body ?? Data())
        return (body as? [String: Any])?["method"] as? String
    }
}

/// A television's registration kept in memory as `MemoryTVCredentials` keeps it, through a save shaped the way a
/// test turns it: one that drops the cookie's Max-Age, so that every cookie saved from then on is due for a
/// renewal at once (`TVCredentials.renewalDue`), and one that keeps nothing, as a Keychain that could not write
/// keeps nothing and says nothing. What is kept is read as it is.
final class ShapedTVCredentials: TVCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private let kept: MemoryTVCredentials
    private var dropping: Bool
    private var keepingNothing = false

    init(_ kept: MemoryTVCredentials, dropsMaxAge: Bool = false) {
        self.kept = kept
        dropping = dropsMaxAge
    }

    var dropsMaxAge: Bool {
        get { lock.withLock { dropping } }
        set { lock.withLock { dropping = newValue } }
    }

    var keepsNothing: Bool {
        get { lock.withLock { keepingNothing } }
        set { lock.withLock { keepingNothing = newValue } }
    }

    func load() -> TVCredentials? { kept.load() }

    func save(_ credentials: TVCredentials) {
        let (dropping, keepingNothing) = lock.withLock { (dropping, keepingNothing) }
        guard !keepingNothing else { return }
        var credentials = credentials
        if dropping { credentials.cookieMaxAge = nil }
        kept.save(credentials)
    }

    func remove() { kept.remove() }
}

/// Another connection writing to the cache, until it lets go: a write of the app's waits behind it for as
/// long as the busy timeout, and then fails.
final class Writer {
    private var connection: OpaquePointer?

    init(to path: String) {
        XCTAssertEqual(sqlite3_open(path, &connection), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(connection, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
    }

    func letGo() {
        XCTAssertEqual(sqlite3_exec(connection, "ROLLBACK", nil, nil, nil), SQLITE_OK)
    }

    deinit { sqlite3_close(connection) }
}

/// Another connection that has put the queue's table out of the app's reach, until it puts it back: whatever
/// the app asks of its queue meanwhile fails at once, a read as well, which a writer's lock does not stop.
final class QueueOutOfReach {
    private var connection: OpaquePointer?

    init(in path: String) {
        XCTAssertEqual(sqlite3_open(path, &connection), SQLITE_OK)
        XCTAssertEqual(run("ALTER TABLE pending_reservations RENAME TO out_of_reach"), SQLITE_OK)
    }

    func putBack() {
        XCTAssertEqual(run("ALTER TABLE out_of_reach RENAME TO pending_reservations"), SQLITE_OK)
    }

    private func run(_ statement: String) -> Int32 { sqlite3_exec(connection, statement, nil, nil, nil) }

    deinit { sqlite3_close(connection) }
}

/// Another connection that has put the cache's `meta` table out of the app's reach, until it puts it back: whose
/// cache this is (`GuideStore.owner`) cannot be read meanwhile, nor anything else kept there -- what was fetched
/// and when, the USB disk known -- each read failing at once, as the queue's does behind `QueueOutOfReach`. The
/// only way to an owner that cannot be read: a writer's lock stops no read. The queue beside it is read and
/// written as ever. A store opened meanwhile would make itself an empty table of that name and read no owner
/// from it, with no failure: the test opens its store first, and `putBack` fails if one was.
final class MetaOutOfReach {
    private var connection: OpaquePointer?

    init(in path: String) {
        XCTAssertEqual(sqlite3_open(path, &connection), SQLITE_OK)
        XCTAssertEqual(run("ALTER TABLE meta RENAME TO meta_out_of_reach"), SQLITE_OK)
    }

    func putBack() {
        XCTAssertEqual(run("ALTER TABLE meta_out_of_reach RENAME TO meta"), SQLITE_OK)
    }

    private func run(_ statement: String) -> Int32 { sqlite3_exec(connection, statement, nil, nil, nil) }

    deinit { sqlite3_close(connection) }
}

/// Another connection that has put the queue's table behind a view of the same name, until it puts it back: a
/// row the app writes to the queue meanwhile goes into the table, and every read of the queue that comes upon a
/// row fails at once. (A read of an empty queue works nothing out, and goes through.) A write that went through
/// and a read of it that did not, which neither a writer's lock nor the table out of reach gives: each stops the
/// write as well.
final class QueueUnreadable {
    private var connection: OpaquePointer?

    init(in path: String) {
        XCTAssertEqual(sqlite3_open(path, &connection), SQLITE_OK)
        let columns = columnsOfTheQueue()
        XCTAssertFalse(columns.isEmpty, "the queue's table was not found")
        let named = columns.joined(separator: ", ")
        let new = columns.map { "NEW.\($0)" }.joined(separator: ", ")
        XCTAssertEqual(run("ALTER TABLE pending_reservations RENAME TO behind_a_view"), SQLITE_OK)
        // A whole number too large to be one, worked out for each row a read of the view comes upon: an error.
        XCTAssertEqual(run("CREATE VIEW pending_reservations AS "
                               + "SELECT *, abs(-9223372036854775807 - 1) AS overflow FROM behind_a_view"), SQLITE_OK)
        XCTAssertEqual(run("CREATE TRIGGER written_through INSTEAD OF INSERT ON pending_reservations BEGIN "
                               + "INSERT OR REPLACE INTO behind_a_view (\(named)) VALUES (\(new)); END"), SQLITE_OK)
    }

    /// The view goes, its trigger with it, and the table is the queue again.
    func putBack() {
        XCTAssertEqual(run("DROP VIEW pending_reservations"), SQLITE_OK)
        XCTAssertEqual(run("ALTER TABLE behind_a_view RENAME TO pending_reservations"), SQLITE_OK)
    }

    private func columnsOfTheQueue() -> [String] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, "PRAGMA table_info(pending_reservations)", -1, &statement, nil)
            == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        var names: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW, let name = sqlite3_column_text(statement, 1) {
            names.append(String(cString: name))
        }
        return names
    }

    private func run(_ statement: String) -> Int32 { sqlite3_exec(connection, statement, nil, nil, nil) }

    deinit { sqlite3_close(connection) }
}

/// Thrown to end a test that is waiting for something that is not coming, once the failure is recorded.
struct StillWaiting: Error {}

extension XCTestCase {
    /// A bench for this test, thrown away when the test is over.
    @MainActor
    func aBench() throws -> Bench {
        let bench = try Bench()
        addTeardownBlock { await bench.throwAway() }
        return bench
    }

    /// Runs `work` and hands back what it returns, failing the test if it has not returned within `seconds`.
    /// What is tested here used to wait for ever, and a test of it has to fail rather than wait with it, so the
    /// work runs in a task of its own that the test can stop waiting for. The bound tells work that never returns
    /// from work that does, and is ten seconds or more, which a machine that stands still for seconds does not
    /// use up.
    @MainActor
    func within<T: Sendable>(_ seconds: TimeInterval, _ what: String,
                             _ work: @escaping @MainActor () async -> T) async throws -> T {
        let returned = expectation(description: what)
        let task = Task { @MainActor in
            let value = await work()
            returned.fulfill()
            return value
        }
        guard await XCTWaiter().fulfillment(of: [returned], timeout: seconds) == .completed else {
            XCTFail("\(what): still waiting after \(Int(seconds)) seconds")
            throw StillWaiting()
        }
        return await task.value
    }

    /// Waits for something the model does in a task of its own -- the first connect, above all -- to come
    /// about, failing the test if it has not within `seconds`: ten unless a test says otherwise, which a machine
    /// that stands still for seconds does not use up.
    @MainActor
    func until(_ what: String, within seconds: TimeInterval = 10,
               _ condition: @MainActor () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while await !condition() {
            guard Date() < deadline else {
                XCTFail("\(what): not so after \(Int(seconds)) seconds")
                throw StillWaiting()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Waits for what the model has under way to be over, whichever way it went: a connect made in a task of
    /// its own, and the reads that follow it.
    @MainActor
    func untilIdle(_ model: AppModel, _ what: String = "the connect never finished",
                   within seconds: TimeInterval = 10) async throws {
        try await until(what, within: seconds) { !isConnecting(model) && model.busy == nil }
    }

    /// Waits for a connect that met silence to have given up.
    @MainActor
    func untilGivenUp(_ model: AppModel, _ what: String = "the first connect never gave up",
                      within seconds: TimeInterval = 10) async throws {
        try await until(what, within: seconds) { model.gaveUp && !isConnecting(model) }
    }

    /// Waits for the model to be connected with nothing under way. The first connect of a launch above all,
    /// which has the cache to open first, and gets longer for it.
    @MainActor
    func untilConnected(_ model: AppModel, _ what: String = "the first connect never finished",
                        within seconds: TimeInterval = 20) async throws {
        try await until(what, within: seconds) { model.connected && !isConnecting(model) && model.busy == nil }
    }

    /// Waits for the connect under way to end, whichever way it went.
    @MainActor
    func untilTheConnectEnds(_ model: AppModel, _ what: String = "the connect never ended",
                             within seconds: TimeInterval = 10) async throws {
        try await until(what, within: seconds) { !isConnecting(model) }
    }

    /// Waits for the television to be connected and its connect to be over, which is once its reservations
    /// have been read: that read is inside the connect.
    @MainActor
    func untilTheTelevisionIsConnected(_ model: AppModel, _ what: String = "the television was never connected",
                                       within seconds: TimeInterval = 10) async throws {
        try await until(what, within: seconds) {
            model.tv?.session.connected == true && model.tv?.session.connecting == false
        }
    }

    /// Credentials the television knows, with a cookie it gave out `daysAgo`.
    @MainActor
    func registered(with television: DemoTV, daysAgo: Double = 1) async -> MemoryTVCredentials {
        await television.knows("BDBridge:test", cookie: "kept")
        return MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                 cookieReceived: Date().addingTimeInterval(-daysAgo * 86_400),
                                                 cookieMaxAge: 1_209_600))
    }

    /// A home with both devices connected, neither at work: a recorder that answers, and the demo's television,
    /// switched on and receiving every station of the guide, behind a door that holds what a test says.
    @MainActor
    func atHomeWithBothDevices() async throws -> (recorder: NamedRecorder, door: HeldTelevision, model: AppModel) {
        let bench = try aBench()
        bench.letTheLooksGo()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        let television = DemoLineUp.television()
        let door = HeldTelevision(television, holding: false)
        addTeardownBlock {
            await recorder.letGo()
            await door.letGo()
        }
        let credentials = await registered(with: television)
        let model = bench.model(recorder: recorder, television: door, credentials: credentials)
        await model.start()
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await until("a device was still busy after the connects") {
            !model.isBusy(for: .tv) && !model.isBusy(for: .recorder)
        }
        return (recorder, door, model)
    }

    /// A programme from the cached guide that starts an hour or more from now and that the model knows no
    /// reservation of: the first, or the one after as many as `skipping`. Which programmes the demo's devices hold
    /// goes by the clock, so a model that has read a recorder's or a television's list is never handed one of
    /// theirs; a model that has read none knows of none. What waits is not left out: tests queue rows of their
    /// picks and then ask again with `skipping`, which counts them.
    @MainActor
    func aProgramme(_ model: AppModel, skipping: Int = 0) async throws -> GuideProgramRow {
        let later = Date().addingTimeInterval(3600)
        let found = await model.search("サンプル").hits.map(\.program)
            .filter { $0.start > later && model.reservation(for: $0) == nil }.dropFirst(skipping).first
        return try XCTUnwrap(found, "the cached guide had nothing more an hour or more ahead that is not reserved")
    }

    /// `count` programmes of the cached guide, an hour or more ahead, that the recorder holds no reservation of
    /// and none waits for: for a test that looks at whether one was made. (`aProgramme` leaves out what the model
    /// knows to be reserved, but not what waits.)
    @MainActor
    func programmesNotReserved(_ model: AppModel, _ count: Int) async throws -> [GuideProgramRow] {
        let later = Date().addingTimeInterval(3600)
        let free = await model.search("サンプル").hits.map(\.program).filter {
            $0.start > later && model.reservation(for: $0) == nil && model.pending(for: $0) == nil
        }
        return try XCTUnwrap(free.count >= count ? Array(free.prefix(count)) : nil,
                             "the cached guide had only \(free.count) programmes ahead that are not reserved")
    }

    /// One programme of the demo's guide, as the bench caches it (`Bench.cacheAGuide`) and as the demo's own cache
    /// holds it, found in `store` by its id and not by the clock: the 19:00 programme on the first station two
    /// broadcast days on, a day and more ahead whatever the hour, which neither the demo's recorder nor its
    /// television holds a reservation of. For a test that reserves it across the demo, where the guide in play
    /// changes under it. That the model holds no reservation of it and none waits for it is held first.
    @MainActor
    func theDemosProgramme(_ model: AppModel, in store: GuideStore) async throws -> GuideProgramRow {
        let found = try await store.programs(serviceID: 1024).first { $0.eventID == 1212 }
        let programme = try XCTUnwrap(found, "the demo's guide had no programme 1212 on its first station")
        XCTAssertNil(model.reservation(for: programme), "set up wrong: the demo's programme is reserved")
        XCTAssertNil(model.pending(for: programme), "set up wrong: the demo's programme waits")
        return programme
    }

    /// The usual start of a gate: a bench, the first recorder at `Bench.host`, and a model started and connected
    /// to it with nothing under way. `guide: false` leaves the cache empty, for a gate that needs no programme:
    /// the first connect then asks for the four guide files, which the demo answers with none. `wakeable` saves
    /// the MAC the recorder's UDN carries; the model sends no packet (`Surroundings.reachesTheLAN`).
    /// `storeBusyTimeout`, in milliseconds, is how long the model's writes to its cache wait for another
    /// connection's, where it is not the app's five seconds.
    @MainActor
    func connectedHome(guide: Bool = true, wakeable: Bool = false, storeBusyTimeout: Int32? = nil) async throws
        -> (bench: Bench, recorder: NamedRecorder, model: AppModel) {
        let bench = try aBench()
        if let storeBusyTimeout { bench.storeBusyTimeoutMilliseconds = storeBusyTimeout }
        if guide { try await bench.cacheAGuide() }
        if wakeable { bench.keep(mac: WhichRecorderTests.firstsMAC) }
        let recorder = NamedRecorder(1)
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await untilConnected(model)
        return (bench, recorder, model)
    }

    /// 再接続, as the reader asks for it once silence has lost the recorder. Over when the reads that follow a
    /// connect are, the guide's among them, which the connect starts and does not wait for: ten seconds at most.
    @MainActor
    func reconnect(_ model: AppModel, file: StaticString = #filePath, line: UInt = #line) async {
        await model.connect()
        let deadline = Date().addingTimeInterval(10)
        while isConnecting(model), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(isConnecting(model), "the guide's refresh after the connect never ended", file: file, line: line)
        let why = model.problem(for: .recorder) ?? "no reason given"
        XCTAssertTrue(model.connected, "the recorder did not come back: \(why)", file: file, line: line)
    }

    /// Asks `something` of the model while the check before an operation is out, and then has that check end as
    /// `end` says. The recorder is made sure of, and that ask is held; `something` is asked meanwhile, and has
    /// got as far as the check once `begun` says so; then the ask is let go, into silence or into a recorder busy
    /// as it is asked who it is. What the check found, and what `something` came to.
    @MainActor
    func duringACheck<T: Sendable>(by model: AppModel, of recorder: NamedRecorder, endingIn end: CheckEnd,
                                   _ what: String, waitingFor begun: @MainActor () -> Bool,
                                   _ something: @escaping @MainActor () async -> T) async throws
        -> (there: Bool, came: T) {
        await recorder.hold(only: Ask.description)
        let before = await recorder.asked
        let check = Task { await makeSure(model) }
        try await until("the recorder was never made sure of") {
            await recorder.asked(Ask.description, since: before) == 1
        }
        let asking = Task { await something() }
        try await until("\(what) was never begun") { begun() }
        switch end {
        case .silence: await recorder.goQuiet(on: Ask.description)
        case .busy: await recorder.busyAtTheDoor()
        }
        await recorder.letGo()
        return (await check.value, await asking.value)
    }

    /// Asks `something` of the model while the check before an operation is out, and has that check end the one
    /// way that leaves the recorder there and not connected to: silent to the check's own ask, answering the
    /// first ask of the waking that follows -- so that nothing waits a second for it to come up -- and then busy
    /// with somebody else, through both tries after the first, as the waking's attach asks who it is.
    /// `something` has got as far as the check once the strip has a line, or once `begun` says so, for what
    /// puts no line up. What `something` came to, and what the recorder was asked from the check on besides who
    /// it is.
    @MainActor
    func duringACheckTurnedAwayAfterAWaking<T: Sendable>(by model: AppModel, of recorder: NamedRecorder,
                                                         waitingFor begun: (@MainActor () -> Bool)? = nil,
                                                         _ something: @escaping @MainActor () async -> T)
        async throws -> (came: T, heard: [String]) {
        await recorder.hold(only: Ask.description)
        let before = await recorder.asked
        let count = await recorder.heard.count
        let check = Task { await makeSure(model) }
        try await until("the recorder was never made sure of") {
            await recorder.asked(Ask.description, since: before) == 1
        }
        let asking = Task { await something() }
        try await until("what was asked for was never begun") { begun?() ?? (model.busy != nil) }
        await recorder.goQuiet(on: Ask.description)
        await recorder.answer(Ask.description, with: .status(503), times: 3, after: 1)
        await recorder.letGo()
        let there = await check.value
        let came = await asking.value

        XCTAssertFalse(there, "a recorder that turned the attach away was taken for one to ask")
        XCTAssertFalse(model.connected, "the recorder was meant not to have said which it is")
        XCTAssertFalse(model.offline, "the recorder was meant to have answered, if only as busy")
        return (came, await recorder.heard(since: count).filter { $0 != Ask.description })
    }
}

/// How the check before an operation ends: the recorder says nothing, or says it is busy with somebody else.
enum CheckEnd {
    case silence, busy
}

/// A client of the test's own asking `recorder`, with no pause before a 503 is sent again: the recorder's own
/// screen, or a look at what the recorder really holds.
@MainActor
func aClient(of recorder: any HTTPTransport) -> RecorderClient {
    RecorderClient(host: Bench.host, transport: recorder, busyRetryDelay: 0...0)
}

/// A file of the conformance vectors (docs/port) as a recorder serves one: `epg-sample.dat` is a guide file that
/// decodes, its programmes of days long past, and `logo-sample.dat` its stations' logos. Read from the
/// repository by this file's own path, or, for tests run away from the tree they were built in, from the copy
/// `RECORDERKIT_VECTORS` names, as RecorderKit's tests find them (`Vectors.directory`).
func vectorFile(_ name: String) throws -> Data {
    let directory: URL
    if let copy = ProcessInfo.processInfo.environment["RECORDERKIT_VECTORS"] {
        directory = URL(fileURLWithPath: copy)
    } else {
        var url = URL(fileURLWithPath: #filePath)
        // .../app/RecBridgeModel/Tests/RecBridgeModelTests/Bench.swift -> the repository's root
        for _ in 0..<5 { url.deleteLastPathComponent() }
        directory = url.appendingPathComponent("docs/port")
    }
    return try Data(contentsOf: directory.appendingPathComponent(name))
}

// MARK: - what a run with no screen tells

/// What a run with no screen told the reader and kept for the screens (`BackgroundWork.Telling`), each telling
/// as it was told and in the order it was. Written under a lock by the telling itself, with no task in between
/// -- `fetched` too, which is not `async` -- so that everything told is here by the time its telling returns:
/// a test can say what was not told, and in which order the rest was.
final class Tellings: @unchecked Sendable {
    enum Told: Equatable, Sendable {
        case heldBack
        case flushed(PendingQueue.Outcome)
        case freeSpace(free: Int, total: Int, naming: String?)
        case usbSpace(RecorderDisk)
        /// What is told once: the notice of reservations not yet at the recorder, whether the last such notice
        /// is taken away, and what to keep.
        case told(notYet: String?, withdraws: Bool, kept: ToldOnce)
        /// Without its time, which is the moment it was told.
        case fetched

        /// The member of `BackgroundWork.Telling` it was told through.
        var name: String {
            switch self {
            case .heldBack: "heldBack"
            case .flushed: "flushed"
            case .freeSpace: "freeSpace"
            case .usbSpace: "usbSpace"
            case .told: "told"
            case .fetched: "fetched"
            }
        }
    }

    private let lock = NSLock()
    private var told: [Told] = []

    /// Everything told so far, in order.
    var said: [Told] { lock.withLock { told } }

    /// The same by name alone, for a test that looks at what was told and in which order.
    var names: [String] { said.map(\.name) }

    /// What became of the queue, as each round was told.
    var rounds: [PendingQueue.Outcome] {
        said.compactMap { if case .flushed(let outcome) = $0 { outcome } else { nil } }
    }

    fileprivate func say(_ what: Told) {
        lock.withLock { told.append(what) }
    }
}

/// What a run with no screen is handed to tell with (`BackgroundWork.refresh`): each telling goes on `told`'s
/// record, and nowhere else.
func telling(_ told: Tellings) -> BackgroundWork.Telling {
    BackgroundWork.Telling(heldBack: { told.say(.heldBack) },
                           flushed: { told.say(.flushed($0)) },
                           freeSpace: { told.say(.freeSpace(free: $0, total: $1, naming: $2)) },
                           usbSpace: { told.say(.usbSpace($0)) },
                           kept: { told.say(.told(notYet: $0, withdraws: $1, kept: $2)) },
                           fetched: { _ in told.say(.fetched) })
}

// MARK: - what the recorder is asked

/// What the recorder is asked, as its fake on the bench names a kind of request: a SOAP action, or a file by its
/// name. Named once, for the bench's own helpers and for the tests that keep no list of their own: a name
/// misspelt in a test that looks for nothing having been asked would pass.
enum Ask {
    /// What a connect asks first, and the check before an operation.
    static let description = "description.xml"
    /// The first call a connect makes after the description, which a recorder that has not let the device in
    /// refuses.
    static let firmware = "X_GetFirmwareVersion"
    static let reservations = "X_GetRecordScheduleList"
    static let create = "X_CreateRecordSchedule"
    static let recordings = "X_GetTitleList"
    /// What is asked of one recording before it is deleted, and the text a scan for duplicates reads.
    static let details = "X_GetTitleDetail"
    static let deleteRecording = "X_DeleteTitle"
    static let changeRecording = "X_UpdateTitle"
    static let freeSpace = "X_HDLnkGetRecordDestinationInfo"
    /// The USB slot.
    static let slot = "X_GetMediaInfo"
    /// The internal disk's own size, asked by the same action beside its free space (`RecorderDriver.internalSize`).
    static let ownDisk = "X_GetMediaInfo HDD"
    /// What a client asks, once, to find the port of the guide's files before its first.
    static let portOfTheGuide = "Browse"
    /// The guide's files in the order they are fetched: 地上デジタル, BS, CS, BS4K.
    static let guide = ["EPG_TRDEPG_FILE.dat", "EPG_BSEPG_FILE.dat", "EPG_CSEPG_FILE.dat", "EPG_ADVBSDEPG_FILE.dat"]
    /// The stations' logos, each asked for after its type's guide was stored, in the same order.
    static let logos = ["EPG_TRDLOGO_FILE.dat", "EPG_BSLOGO_FILE.dat", "EPG_CSLOGO_FILE.dat",
                        "EPG_ADVBSDLOGO_FILE.dat"]
}

// MARK: - what the app says

/// What the app says about the recorder, in the words the reader sees: literals, so that a sentence moved from
/// one type to another is still the same sentence, and one changed by a character is caught.
enum Said {
    static let notConnected = "レコーダーに接続していません。「再接続」を押してから、もう一度お試しください。"
    static let mayHaveArrived = "送信の途中でレコーダーの応答がなくなりました。届いている場合もあるため、"
        + "送り直していません。再接続してから一覧で確かめてください。"
    /// What silence on playback, a pause, a stop or the power says: something was sent, and it may have arrived.
    static let instructionMayHaveArrived = "指示の途中でレコーダーの応答がなくなりました。"
        + "届いている場合もあるため、送り直していません。テレビの画面で確かめてください。"
    /// What a keyword condition's delete says of one not in the list read before it as the screen showed it.
    static let conditionNotInList = "この条件はレコーダーのおまかせ・まる録の一覧に見つかりませんでした。"
        + "レコーダーで変更された場合も含みます。一覧を更新しました。"
    static let anotherAnswered = "別のレコーダーが応答したため、この操作は行っていません。"
        + "一覧を読み直しますので、確かめてからもう一度お試しください。"
    static let cacheNotMadeOver = "この端末内のデータベースに書き込めなかったため、接続を中断しました。"
        + "少し待ってから、もう一度お試しください。"
    /// What the strip says while another recorder has taken the last one's place and the app is connected.
    static let anotherTookOver = "別のレコーダーが応答したため、一覧を読み直しました。"
        + "操作の途中だった場合は、確かめてからやり直してください。"
    /// Written on the rows of the phone's queue, and counted by being equal to this.
    static let heldForAnotherRecorder = "別のレコーダーに切り替わったため、送らずに残しています。"
        + "「もう一度送る」を選ぶと、いまのレコーダーに送ります。"
    /// Written on a row of the phone's queue whose create met silence, which holds it for the reader.
    static let heldAfterSilence = "予約の登録中にレコーダーの応答がなくなりました。届いている場合もあるため、"
        + "自動では送り直しません。予約一覧で確かめ、届いていなければ「もう一度送る」を選んでください。"
    static func heldBack(_ count: Int) -> String {
        "別のレコーダーに切り替わったため、送信待ちの予約 \(count) 件は送らずに残しています。予約タブから送り直せます"
    }
    static let anotherAnsweredWithNoScreen = "これまでとは別のレコーダーが応答したため、"
        + "送信待ちの予約はそのまま残しています。アプリを開いて確かめてください。"
    /// Said of a reservation kept on the phone because the recorder was not there.
    static let keptForTheRecorder = "レコーダーに送れなかったため、予約をこの端末に保存しました。"
        + "次にレコーダーにつながったときに送ります。予約タブで削除できます。"
    /// The same of a row sent again, which was on the phone before it was sent.
    static let stillKeptForTheRecorder = "レコーダーに送れなかったため、予約はこの端末に残しています。"
        + "次にレコーダーにつながったときに送ります。予約タブで削除できます。"
    static let gone = "この予約はレコーダーの予約一覧に見つかりませんでした。一覧を更新しました。"
    static let couldNotBeConfirmed = "予約できたか確かめられませんでした。予約タブで確かめてください。"
    static let foundThere = "レコーダーにはこの番組の予約がすでにありました。"
    static let notKnownThere = "レコーダーの予約が多いため、この予約が届いているか一覧で確かめられませんでした。送っていません。"
        + "レコーダー本体の予約一覧で確かめ、届いていなければ、この送信待ちの予約を削除してから番組表で予約し直してください。"
    static let notKnownThereUnread = "レコーダーの予約一覧を読めなかったため、この予約が届いているか確かめられませんでした。"
        + "送っていません。少し待ってから、もう一度送ってください。"
    static let renumbered = "レコーダー側で予約が変更されていました。一覧を更新したので、もう一度お試しください。"
    static let stillRecording = "録画中のため削除できません。番組が終わるまでお待ちください。"
    static let protectedCannotBeDeleted = "保護されているため削除できません。先に保護を解除してください。"
    static let notInTheTables = "この録画モードと毎回録画の組み合わせは、レコーダーに送れません。"
    static let slotWaitGivenUp = "録画先のディスクの確認を中断したため、送っていません。"
    static let changeRecording = "録画中の予約は変更できません。"
    static let changeEnded = "放送が終わった予約は変更できません。"
    static let changeNotReflected = "変更がレコーダーの予約一覧に反映されていません。一覧を更新しました。"
    static let goneAfterAChange = "レコーダーは変更を受け付けたと答えましたが、この予約が一覧に見つかりません。"
        + "レコーダー本体の予約一覧で確かめてください。"

    // What became of the queue (`PendingQueue.Outcome.summary`), a sentence for each way a reservation went:
    // about the first by its title, and how many more went that way. Here, and not in the tests that look at
    // them, so that a rewording is one edit. `naming` is the device's word, for a home with a television saved
    // beside the recorder, where each sentence says which device it is about (`says(naming:)`); with none the
    // sentence is the one a home with a recorder alone reads.
    static func sent(_ title: String, andOthers others: Int = 0, naming device: String? = nil) -> String {
        device.map { "送信待ちだった\(naming(title, others))を\($0)に予約しました" }
            ?? "送信待ちだった\(naming(title, others))を予約しました"
    }
    static func alreadyThere(_ title: String, andOthers others: Int = 0, naming device: String? = nil) -> String {
        device.map { "\(naming(title, others))は\($0)にすでに予約がありました" }
            ?? "\(naming(title, others))はすでに予約されていました"
    }
    static func expired(_ title: String, andOthers others: Int = 0, naming device: String? = nil) -> String {
        device.map { "\($0)宛の\(naming(title, others))は放送が終わっていたため、送らずに削除しました" }
            ?? "\(naming(title, others))は放送が終わっていたため、送らずに削除しました"
    }
    static func refused(_ title: String, andOthers others: Int = 0, naming device: String? = nil) -> String {
        device.map { "\(naming(title, others))は\($0)に予約できませんでした。理由は予約タブにあります" }
            ?? "\(naming(title, others))はレコーダーに予約できませんでした。理由は予約タブにあります"
    }
    static func deferred(_ title: String, andOthers others: Int = 0, naming device: String? = nil) -> String {
        device.map { "\(naming(title, others))は\($0)に送れなかったため、次の機会にもう一度送ります" }
            ?? "\(naming(title, others))は送れなかったため、次の機会にもう一度送ります"
    }
    /// What a delete of a waiting row says when a sending made the reservation first: on the recorder, which
    /// is named whether or not a television is saved, or on the device named.
    static func madeBeforeItsDelete(_ title: String, on device: String = "レコーダー") -> String {
        "「\(title)」は、削除する前に\(device)に予約されていました。取り消すときは、\(device)の予約を削除してください。"
    }
    // As a home with a recorder alone reads it. No test has a named device go silent yet, so no form names one.
    static let interrupted = "途中でレコーダーの応答がなくなったため、残りは次につながったときに送ります"
    private static func naming(_ title: String, _ others: Int) -> String {
        others == 0 ? "「\(title)」" : "「\(title)」ほか \(others) 件"
    }

    // The package's own, which do not move: by what they are called there.
    static let noAnswer = RecorderError.transport("").explanation
    static func fault(_ code: Int, _ action: String) -> String {
        RecorderError.soap(action: action, status: 500, code: "\(code)", body: "").explanation
    }
    static func busy(_ action: String) -> String { RecorderError.busy(action: action).explanation }
}

/// A line an earlier operation left, for a test that looks at whether it was cleared or written over.
let lineLeft = "前の操作が残した文"

/// Leaves it on the recorder's line of what went wrong.
@MainActor
func leaveALine(on model: AppModel) { model.recorderHost.problem = lineLeft }

/// Leaves nothing there, for a test that looks at what is said over an empty line.
@MainActor
func clearTheLine(on model: AppModel) { model.recorderHost.problem = nil }

/// Puts a line of the recorder's work up on the strip, as an operation on the recorder does: its token, for
/// `endARecorderLine`.
@MainActor
func beginARecorderLine(_ text: String, on model: AppModel) -> Activities.Token {
    model.recorderHost.beginActivity(text)
}

/// Takes that line down again.
@MainActor
func endARecorderLine(_ token: Activities.Token, on model: AppModel) { model.recorderHost.endActivity(token) }

// MARK: - what the tests do to the connection
//
// By what each does rather than by the model's name for it. Where the connection lives can change; the tests
// go on calling these, and only the bodies here change with it.

/// Makes sure of the recorder as the check before an operation does, however short a time it has been since it
/// last answered. Whether it is there to ask.
@MainActor
func makeSure(_ model: AppModel) async -> Bool {
    await model.recorder.ensureUp(evenIfRecent: true)
}

/// One look at the network, of the kind the app takes after a change is reported. Whether it led to an attempt
/// at the recorder, or to making sure of it.
@MainActor
@discardableResult
func lookAtTheNetwork(_ model: AppModel) async -> Bool {
    await model.networkChangedWhileOpen()
}

/// Whether the check before an operation is out.
@MainActor
func isMakingSure(_ model: AppModel) -> Bool {
    model.wakeCheck != nil
}

/// Whether a connect is under way, with the refresh of the guide it started, which it does not wait for.
@MainActor
func isConnecting(_ model: AppModel) -> Bool {
    model.connecting || model.recorderHost.refreshesTheGuideAfterAConnect
}

// MARK: - what the tests ask of the recorder's reservations
//
// As the screens ask for it, through the entries they use, and by what each does rather than by the model's name
// for the recorder's own operation: where that operation lives can change, and only the bodies here change with it.

/// A reservation of `program` on the recorder, as the programme's sheet asks for it: whether it was made or kept.
@MainActor
func reserveOnTheRecorder(_ model: AppModel, _ program: GuideProgramRow, quality: String, repeating: String,
                          disk: String = RecorderDisk.internalID) async -> Bool {
    let came = await model.reserve(program, on: .recorder, quality: quality, repeating: repeating, disk: disk)
    var kept: PendingReservation?
    if case .waiting(let row, _) = came { kept = row }
    keptRows.removeAll { $0.model == nil || $0.model === model }
    keptRows.append(KeptRow(model: model, row: kept))
    var why: String?
    if case .notDone(let said) = came { why = said }
    note(why, of: model)
    switch came {
    case .made, .waiting: return true
    case .wouldStop, .notDone: return false
    }
}

/// The recorder's reservations read as a screen reads them as it appears: the list this read came back with,
/// kept on the screens unless the recorder it was read from was let go of while it was out, and nil when nothing
/// was read.
@MainActor
@discardableResult
func readTheReservations(_ model: AppModel) async -> [Reservation]? {
    await model.readReservations()
}

/// The row the last reservation on the recorder kept on the phone; nil when it was made or not done.
@MainActor
func keptJustNow(_ model: AppModel) -> PendingReservation? {
    keptRows.first { $0.model === model }?.row
}

/// A change of a reservation as the recorder's own change takes it: whether it went through. A row of another
/// device is put to the recorder's door, which turns it away with nothing asked.
@MainActor
func changeOnTheRecorder(_ model: AppModel, _ row: Reservation, quality: String, repeating: String,
                         disk: String? = nil) async -> Bool {
    guard row.device == .recorder else {
        let turnedAway = await model.recorderDriver?.update(row, quality: quality, repeating: repeating, disk: disk)
        // Noted too, so that what is read after it is this call's reason, and not the one before it.
        var why: String?
        if case .notDone(let said)? = turnedAway?.altered { why = said }
        note(why, of: model)
        if case .done? = turnedAway?.altered { return true }
        return false
    }
    let altered = await model.change(row, quality: quality, repeating: repeating, disk: disk)
    var why: String?
    if case .notDone(let said) = altered { why = said }
    note(why, of: model)
    if case .done = altered { return true }
    return false
}

/// Why the last reservation or change on the recorder asked through the two above was not done, as its result
/// said it, or the last of the recordings' and the keyword conditions' writes asked through the helpers below;
/// nil when it was made, kept or done. And what the last guide asked for by hand had to say
/// (`refreshTheGuideByHand`), nil for nothing.
@MainActor
func whyNotJustNow(_ model: AppModel) -> String? {
    reasons.first { $0.model === model }?.why
}

/// A delete of a reservation as a screen asks for it, whichever device holds the row: whether it went through.
@MainActor
func deleteAReservation(_ model: AppModel, _ row: Reservation) async -> Bool {
    if case .done = await model.cancel(row) { return true }
    return false
}

/// A delete of a television's reservation asked of its host itself, as no screen asks it: whether it went
/// through.
@MainActor
func deleteThroughTheHost(_ host: TVHost, _ row: Reservation) async -> Bool {
    if case .done? = await host.cancel(row) { return true }
    return false
}

// MARK: - what the tests ask of the recordings and the keyword conditions
//
// As the screens ask for it, through the entries they use, and by what each does rather than by the model's name
// for it: where these operations live can change, and only the bodies here change with it.

/// A recording protected, or its protection taken off, as its sheet and the list's swipe ask for it: whether it
/// went through. Why not, as its result said it, is noted for `whyNotJustNow`, as for each of the five below.
@MainActor
func protectARecording(_ model: AppModel, _ title: RecordedTitle, _ on: Bool) async -> Bool {
    noted(await model.setProtected(title, on), of: model)
}

/// A recording deleted, as its sheet, the list's swipe and the group's sheet ask for it: whether it went through.
@MainActor
func deleteARecording(_ model: AppModel, _ title: RecordedTitle) async -> Bool {
    noted(await model.delete(title), of: model)
}

/// A recording played, paused or stopped, as its sheet asks for it, on the television the recorder is attached to
/// or on the television that holds it: `operation` is `play`, `pause`, `resume` or `stop` (`AppModel.play`).
@MainActor
func playARecording(_ model: AppModel, _ title: RecordedTitle, _ operation: String) async {
    _ = noted(await model.play(title, operation), of: model)
}

/// The recorder turned on, as a recording's sheet offers once the recorder has said it is in standby.
@MainActor
func turnTheRecorderOn(_ model: AppModel) async {
    _ = noted(await model.powerOn(), of: model)
}

/// A keyword condition registered on the recorder, as its sheet asks for it: whether it went through.
@MainActor
func addACondition(_ model: AppModel, _ request: RecorderRuleRequest) async -> Bool {
    noted(await model.addRecorderRule(request), of: model)
}

/// A keyword condition deleted from the recorder, as its screen's swipe asks for it: whether it went through.
@MainActor
func removeACondition(_ model: AppModel, _ rule: RecorderRule) async -> Bool {
    noted(await model.removeRecorderRule(rule), of: model)
}

/// Whether `pressed` was taken, with why not noted for `whyNotJustNow`, as `noted` does of a write: a play is
/// answered as a key is, its sheet asking on a television in standby.
@MainActor
private func noted(_ pressed: Pressed, of model: AppModel) -> Bool {
    switch pressed {
    case .pressed, .switchedOn: return noted(Altered.done(saying: nil), of: model)
    case .inStandby, .notListed: return noted(Altered.notDone("\(pressed)"), of: model)
    case .notDone(let why): return noted(Altered.notDone(why), of: model)
    }
}

/// Whether `altered` was done, with why not noted for `whyNotJustNow`.
@MainActor
private func noted(_ altered: Altered, of model: AppModel) -> Bool {
    var why: String?
    if case .notDone(let said) = altered { why = said }
    note(why, of: model)
    if case .done = altered { return true }
    return false
}

// MARK: - what the tests ask of the guide

/// The guide fetched as 番組表を更新 asks for it, on the guide's tab and in Settings: every broadcasting type.
/// Whether it went through. What it had to say, which its button shows in an alert, is noted for
/// `whyNotJustNow`, nil for nothing: one that went through says the types that failed.
@MainActor
@discardableResult
func refreshTheGuideByHand(_ model: AppModel) async -> Bool {
    let refreshed = await model.refreshGuideByHand()
    note(refreshed.said, of: model)
    return refreshed.wentThrough
}

/// What the last reservation on the recorder of each model kept on the phone (`keptJustNow`): the result hands
/// the row back once, and the model keeps nothing of it after. Held weakly, so that a model a test is done with is
/// not kept, and one made later is never taken for it.
private struct KeptRow {
    weak var model: AppModel?
    var row: PendingReservation?
}

@MainActor private var keptRows: [KeptRow] = []

/// Why the last reservation or change of each model was not done (`whyNotJustNow`), held as `KeptRow` is.
private struct Reason {
    weak var model: AppModel?
    var why: String?
}

@MainActor private var reasons: [Reason] = []

@MainActor private func note(_ why: String?, of model: AppModel) {
    reasons.removeAll { $0.model == nil || $0.model === model }
    reasons.append(Reason(model: model, why: why))
}

/// `XCTAssertEqual` for a value that has to be awaited, and the three beside it for theirs. XCTest's own take
/// their arguments as autoclosures, which cannot await, so each such check took a line to read the value and
/// another to compare it. An ordinary argument is read before the call, and a failure is still reported at
/// the line that asked.
func expectEqual<T: Equatable>(_ value: T, _ expected: T, _ message: @autoclosure () -> String = "",
                               file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(value, expected, message(), file: file, line: line)
}

func expectTrue(_ value: Bool, _ message: @autoclosure () -> String = "",
                file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(value, message(), file: file, line: line)
}

func expectFalse(_ value: Bool, _ message: @autoclosure () -> String = "",
                 file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertFalse(value, message(), file: file, line: line)
}

func expectNil<T>(_ value: T?, _ message: @autoclosure () -> String = "",
                  file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertNil(value, message(), file: file, line: line)
}

// MARK: - what is told once, held

/// What the runs with no screen have told once of one device, read and kept in a bench's defaults under its
/// key (`DefaultsKey.recorderTold`, `DefaultsKey.tvTold`), for a run a test hands a reading and a keeping of it
/// as the app's entries hand theirs. Sendable by hand: Apple's page for `UserDefaults` says that it "is
/// thread-safe, and you can use the same object in multiple threads or tasks simultaneously".
final class KeptIn: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String

    init(_ defaults: UserDefaults, _ key: String) {
        self.defaults = defaults
        self.key = key
    }

    /// What is kept; nil for nothing. Set to nil, nothing is.
    var value: ToldOnce? {
        get { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(ToldOnce.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
    }
}

/// Holds whoever waits on it until it is let go, and counts who came: for a test that holds a run's telling
/// and waits for the run to be in it.
actor Held {
    private(set) var came = 0
    private var open = false
    private var holding: [CheckedContinuation<Void, Never>] = []
    private var watching: (count: Int, test: CheckedContinuation<Void, Never>)?

    func wait() async {
        came += 1
        if let watching, came >= watching.count {
            self.watching = nil
            watching.test.resume()
        }
        guard !open else { return }
        await withCheckedContinuation { holding.append($0) }
    }

    /// Returns once `count` have come.
    func untilCome(_ count: Int = 1) async {
        guard came < count else { return }
        await withCheckedContinuation { watching = (count, $0) }
    }

    /// Lets every one held go, and whoever comes afterwards through at once.
    func letGo() {
        open = true
        holding.forEach { $0.resume() }
        holding = []
    }
}

/// Whether something begun in a task of its own has got so far, for a test to look at meanwhile.
@MainActor
final class Flag {
    var yes = false
}

/// The notices a run handed over, in order, as a test hands a run with no screen a telling of its own.
final class Notices: @unchecked Sendable {
    private let lock = NSLock()
    private var handed: [String?] = []

    var all: [String?] { lock.withLock { handed } }

    func note(_ notice: String?) {
        lock.withLock { handed.append(notice) }
    }
}

extension XCTestCase {
    /// Returns once the queue's turn has come round (`PendingQueue.betweenFlushes`), ten seconds at most, the
    /// main actor given a few turns first for a task the screens set going just now to have asked for it. For
    /// a look that expects what the screens set going in the turn -- what they forget of what was told once --
    /// to have changed nothing, which has no sign of its own to wait for: it rests on that task's having asked
    /// for the turn by then. A look that expects a change waits for the change (`afterTheQueuesTurn(until:)`).
    @MainActor
    func afterTheQueuesTurn(_ what: String = "the queue's turn never came round") async throws {
        for _ in 0..<100 { await Task.yield() }
        _ = try await within(10, what) { await PendingQueue.betweenFlushes {} }
    }

    /// Takes the queue's turn again and again until `done` holds, fifty turns at most and each in ten seconds
    /// at most: for a look that expects what the screens set going in the turn to have changed something, the
    /// change being the sign waited for. It returns either way; the look after it says whether the change came.
    @MainActor
    func afterTheQueuesTurn(until done: @MainActor () throws -> Bool) async throws {
        for _ in 0..<50 {
            if try done() { return }
            await Task.yield()
            _ = try await within(10, "the queue's turn never came round") { await PendingQueue.betweenFlushes {} }
        }
    }

    /// Returns once `count` have asked for the queue's turn and are not back from it -- whoever has it, and
    /// those waiting behind it (`PendingQueue.inLineForTheTurn`) -- failing the test if they have not within ten
    /// seconds: for a look that needs what was set going in a task of its own to be waiting behind the one that
    /// holds the turn, which has no other sign. A test waits for the one that holds it to be alone in line
    /// first, so that one still on its way back from an earlier turn is not taken for one waiting behind it.
    @MainActor
    func untilInLineForTheTurn(_ count: Int, _ what: String) async throws {
        try await until(what) { await PendingQueue.inLineForTheTurn == count }
    }
}
