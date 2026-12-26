import Foundation
@testable import RecorderKit
import RecorderKitTesting

/// Everything beyond a link, for the tests of links: the app it tells (`RecorderLinkHost`, and for a television's link
/// `TVLinkHost`) and the network it reaches (`LinkEnvironment`). What the link did to either is put down in `events`,
/// in the order it did it, and the world answers as the test says: the device at each address in `devices`, silence
/// anywhere else.
@MainActor
final class LinkWorld: RecorderLinkHost, TVLinkHost {
    var events: [String] = []
    /// What answers at each address.
    var devices: [String: any HTTPTransport] = [:]
    /// Whether local network privacy is what stops the asks.
    var blocked = false
    /// What the world does as the link asks whether local network privacy stops the asks, once that is put down and
    /// before `blocked` is read for the answer: for a test of what lands while that ask is out.
    var onPermissionAsked: (@MainActor () async -> Void)?
    /// The addresses the app gives to look through for a device that has moved.
    var near: [String] = []
    /// What a search of them for a recorder finds. A search for a television is the package's own
    /// (`TVDiscovery.find`), sent to the devices of the world as a request to each address of `near`.
    var found: RecorderDescription?
    /// Which network the phone is on: another value is another network.
    var network = "home"
    /// How long a read of the USB slot left for later waits: a moment, unless a test that ends one before it is
    /// made gives the app's minute. Read as the link is made.
    var slotReadAgainAfter: Duration = .milliseconds(1)
    /// How long the slot is waited for before something that names it is sent: the app's two seconds for ten, as
    /// milliseconds. Read as the link is made.
    var slotSettling = SlotSettling(every: .milliseconds(2), for: .milliseconds(10))
    /// How long a request of the link's recorder clients waits while another of them has one on the wire at the
    /// same address: a moment, for tests that hold a request across a connect at its address, unless a test of
    /// that wait gives nil, the request's own timeout. Read as the link is made.
    var wireWaitLimit: TimeInterval? = 0.05
    /// Whether the home has a television saved beside the recorder, which names the recorder's lines.
    var televisionSaved = false
    /// What the link's recorder clients call this device: none unless a test gives one. Read as the link is made.
    var clientName: String?
    /// Whether each pause the link's waits ask for between two looks (`LinkEnvironment.pauseBetweenLooks`) is over
    /// at once, put down in `pausesBetweenLooks`, for a test that counts the looks and has no seconds to give them;
    /// otherwise a sleep of the time asked, as in the app. Read as the link is made.
    var looksPassAtOnce = false
    /// The pauses asked for between two looks while they pass at once, by how long each asked for, in order.
    private(set) var pausesBetweenLooks: [Duration] = []

    var problem: String?
    var macReadAt: String?
    private(set) var waitingAt: String?
    private var lines = Activities()
    private let nobody = StubTransport { _, _ in throw TransportError.transport("Nothing is here.") }

    var environment: LinkEnvironment {
        LinkEnvironment(
            transport: { host in self.device(at: host) },
            networkSignature: { self.network },
            sendPacket: { mac, host in self.events.append("packet \(mac) for \(host)") },
            lanIsBlocked: { host in
                self.events.append("permission at \(host)")
                await self.onPermissionAsked?()
                return self.blocked
            },
            hostsNear: { _ in self.near },
            findRecorder: { mac, _ in
                self.events.append("search for \(mac)")
                return self.found
            },
            findTelevision: { mac, hosts in
                self.events.append("search for television")
                // Each probe's deadline half a minute, which a machine that stands still for seconds does not use
                // up: whatever the tests put on the subnet answers or fails by itself, and the look ends with it.
                return await TVDiscovery.find(mac: mac, among: hosts, transport: Routed(world: self), timeout: 30)
            },
            slotReadAgainAfter: slotReadAgainAfter,
            slotSettling: slotSettling,
            pauseBetweenLooks: looksPassAtOnce ? { try await self.pass($0) } : { try await Task.sleep(for: $0) },
            wireWaitLimit: wireWaitLimit,
            clientName: clientName)
    }

    /// A pause between two looks that is over at once, put down.
    private func pass(_ pause: Duration) async throws {
        pausesBetweenLooks.append(pause)
    }

    func put(_ event: String) { events.append(event) }

    /// What answers at `host` now: the device the test put there, or silence.
    func device(at host: String) -> any HTTPTransport { devices[host] ?? nobody }

    /// What a look round the subnet reaches: each request goes to the device at its own address, as the world
    /// has it when the request is sent.
    private struct Routed: HTTPTransport {
        let world: LinkWorld

        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            try await world.device(at: request.url.host ?? "").send(request)
        }
    }

    /// The packets and the asks of who is there, without the rest.
    var onTheNetwork: [String] {
        events.filter { $0.hasPrefix("packet") || $0.hasPrefix("ask description.xml") }
    }

    func count(_ prefix: String) -> Int { events.filter { $0.hasPrefix(prefix) }.count }

    /// The line on screen for what is under way, or nil when nothing is.
    var line: String? { lines.current }
    /// What the host does once a connect has reached the device, inside that connect: a read, for a test of one
    /// asked for from there.
    var onReached: (@MainActor () async -> Void)?
    /// What the host does when it is told to send what waits, as an app's asks its driver: for a test of a
    /// sending, which keeps what the driver hands back.
    var onSendWhatWaits: (@MainActor () async -> Void)?
    /// Every line that was put up, in the order it was asked for: `line` says only what is up now. Beside
    /// `events` and not among them, which tests compare whole.
    private(set) var begun: [String] = []
    /// Every line a line was changed to, in the order it was asked for, beside `begun`.
    private(set) var updated: [String] = []

    func beginActivity(_ text: String) -> Activities.Token {
        begun.append(text)
        return lines.begin(text)
    }
    func updateActivity(_ token: Activities.Token, to text: String) {
        updated.append(text)
        lines.update(token, to: text)
    }
    func endActivity(_ token: Activities.Token) { lines.end(token) }
    var isBusy: Bool { false }
    /// Whether a connect is held off, as an app's is while a job runs: set by a test of a connect turned away.
    var holdsOffConnect = false
    var isDemo: Bool { false }
    /// The phone's cache, for a test of what is sent from it: none unless a test gives one.
    var cache: GuideStore? {
        get {
            onCacheTaken?()
            return keptCache
        }
        set { keptCache = newValue }
    }
    private var keptCache: GuideStore?
    /// What the host does each time the cache is taken, in that turn, before it is handed over: for a test of what
    /// lands as something is about to be written to it.
    var onCacheTaken: (@MainActor () -> Void)?
    /// What the host does as it opens the cache, the first thing a connect does once it is under way, before
    /// it makes a client of its own: for a test of what is asked for meanwhile.
    var onCacheForAttempt: (@MainActor () async -> Void)?
    func cacheForAttempt() async { await onCacheForAttempt?() }
    func keepAddress(_ host: String) { events.append("address \(host)") }
    func keepMAC(_ text: String) { events.append("MAC \(text)") }
    func macWasReadAt(_ host: String) {
        macReadAt = host
        events.append("MAC read at \(host)")
    }
    /// The wireless MAC the last attach that read the recorder's network settings handed over, as it came; nil
    /// before any. Beside `events` and not among them, which tests compare whole.
    private(set) var wirelessMAC: String?
    func keepWirelessMAC(_ text: String) { wirelessMAC = text }
    func forgetMac() { events.append("MAC forgotten") }
    /// Nothing is put down: the model's tests hold what becomes of the wireless MAC when another recorder answers.
    func forgetWirelessMAC() {}
    func forgetTypedMAC() {}
    /// What the last attach that took a recorder up said of whether it gives a guide; nil before any. Beside
    /// `events` and not among them, which tests compare whole.
    private(set) var givesAGuide: Bool?
    func keepWhetherItGivesAGuide(_ givesAGuide: Bool) { self.givesAGuide = givesAGuide }
    /// What the last attach that took a recorder up said it is; nil before any. Beside `events`, as above.
    private(set) var product: String?
    func keepWhatItIs(_ product: String) { self.product = product }
    /// Each time a television's driver had the way a viewing reservation was refused kept, or forgotten (nil), in
    /// order. Beside `events`, as above.
    private(set) var waysViewingWasRefused: [String?] = []
    func keepTheWayViewingWasRefused(_ way: String?) { waysViewingWasRefused.append(way) }
    /// What the host does when it is told that another device has described itself, after putting it down, in that
    /// turn: for a test of what is known by then.
    var onAnotherDevice: (@MainActor () -> Void)?
    func anotherDeviceDescribedItself(wasConnected: Bool) {
        events.append("another device")
        onAnotherDevice?()
    }
    func cacheMadeOver() async {}
    func cacheCouldNotBeMadeOver() {}
    func sendWhatWaits() async {
        events.append("send what waits")
        await onSendWhatWaits?()
    }
    /// What the host does when it is told the queue may have changed, after putting it down: for a test that
    /// holds a sending there, the moment before the queue is read.
    var onQueueWritten: (@MainActor () async -> Void)?
    func queueWritten() async {
        events.append("queue written")
        await onQueueWritten?()
    }
    func reached() async {
        events.append("reached")
        await onReached?()
    }
    func anotherAnsweredTheCheck() { events.append("another device on the check") }
    /// What the host does as it is told to wait for the permission, in that turn: for a test of what lands once
    /// the check that tells it has made its answer.
    var onWaitForPermission: (@MainActor () -> Void)?
    func waitForPermission(at host: String) {
        waitingAt = host
        onWaitForPermission?()
    }
    func stopWaitingForPermission() { waitingAt = nil }
}

extension DeviceLink {
    /// What a recorder's link knows of what the recorder said of itself, as its driver keeps it. Only of a
    /// recorder's link.
    var facts: RecorderFacts { (driver as! RecorderDriver).facts }
}
