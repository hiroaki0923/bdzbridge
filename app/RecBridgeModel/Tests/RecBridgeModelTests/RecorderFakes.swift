import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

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
        throw TransportError.transport("The request timed out.")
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
    private static func failure(_ code: Int) -> TransportError {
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
            throw TransportError.transport("The request timed out.")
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
            throw TransportError.transport("The request timed out.")
        }
        if quiet > 0 {
            if answersBeforeQuiet > 0 {
                answersBeforeQuiet -= 1
            } else {
                quiet -= 1
                throw TransportError.transport("The request timed out.")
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
            .body(Stub.soap("", extra: "<\(element)>\(Soap.escape(text))</\(element)>").body)
        }

        /// The fault's body is the one the package's own tests use (`Stub.fault`), and the code in it has nothing
        /// around it: it is compared as text. The `Result` is in the envelope the demo builds, with no action
        /// named (`Stub.soap`). Silence is thrown, as a transport throws it.
        var response: HTTPResponse {
            get throws {
                switch self {
                case .status(let status):
                    return HTTPResponse(statusCode: status)
                case .fault(let code):
                    return Stub.fault(String(code))
                case .result(let text):
                    return Stub.soap("", result: text)
                case .body(let body):
                    return HTTPResponse(statusCode: 200, body: body)
                case .silence:
                    throw TransportError.transport("The request timed out.")
                }
            }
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

/// The demo's recorder behind a door of the test's own, for the remote: the actions it was asked and the keys it was
/// sent by their names, in the order they came, whether or not it took them; the requests of one action held until
/// the test lets them go; and one action answered once as the test says (`NamedRecorder.Answer`). It can say it is a
/// model of its own, which the demo's does not, and keep saying it shows a broadcast, or none, whatever it is sent.
actor KeyedRecorder: HTTPTransport {
    private let recorder = DemoRecorder()
    private(set) var heard: [String] = []
    private(set) var keys: [String] = []
    /// The model its description says it is, besides the demo's make; none unless a test gives one.
    private let product: String?
    /// How many stations of the broadcast it says it shows, whatever it is sent; what the demo's says while nil.
    private var shows: Int?

    init(product: String? = nil) {
        self.product = product
    }

    /// Whether the recorder behind it is on.
    var isOn: Bool {
        get async { await recorder.isOn }
    }
    /// What the recorder behind it shows.
    var screen: DemoRecorder.Screen {
        get async { await recorder.screen }
    }
    private var holds: String?
    private var held: [CheckedContinuation<Void, Never>] = []
    private var told: [String: NamedRecorder.Answer] = [:]

    /// Says it shows `count` stations of the broadcast from now on, whatever it is sent: a screen that does not move.
    /// Nil gives the demo's answer back.
    func keepShowing(_ count: Int?) { shows = count }

    /// How many requests are held now.
    var holding: Int { held.count }

    /// Holds every request of `action` from now until `letGo`.
    func hold(_ action: String) { holds = action }

    func letGo() {
        holds = nil
        for request in held { request.resume() }
        held = []
    }

    /// Lets the request held longest go, and holds the next as before.
    func letTheFirstGo() {
        guard !held.isEmpty else { return }
        held.removeFirst().resume()
    }

    /// Answers the next request of `action` with `answer` in place of the demo's.
    func answerNext(_ action: String, with answer: NamedRecorder.Answer) { told[action] = answer }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let action = NamedRecorder.kind(of: request)
        heard.append(action)
        if action == "X_InputRemoteKey" {
            keys.append((try? XmlNode.parse(request.body ?? Data()))?.firstDescendantText("RemoteKey") ?? "?")
        }
        if holds == action { await withCheckedContinuation { held.append($0) } }
        if let answer = told.removeValue(forKey: action) { return try answer.response }
        if action == "X_GetWatchingChInfo", let shows {
            return try NamedRecorder.Answer.text("\(shows)", in: "NumberReturned").response
        }
        let answer = try await recorder.send(request)
        guard action == "description.xml", let product else { return answer }
        let named = "<s-bras:productName xmlns:s-bras=\"urn:s-bras-org:s-bras\">\(product)</s-bras:productName>"
        let described = String(decoding: answer.body, as: UTF8.self)
            .replacingOccurrences(of: "</device>", with: named + "</device>")
        return HTTPResponse(statusCode: answer.statusCode, body: Data(described.utf8))
    }
}
