import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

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

/// The demo's television behind a door of the test's own, for the remote: listing the keys the test names, by the
/// demo's codes and invented ones for names the demo has not; the methods it was asked, a key as `X_SendIRCC`, and
/// the keys it was sent by their names, in the order they came; the requests of one method held until the test lets
/// them go; and one method met by silence, the next time it is asked. A key of a code the demo's has not is taken
/// here, as the demo's takes one.
actor KeyedTelevision: HTTPTransport {
    static let key = "X_SendIRCC"

    let television = DemoTV()
    private var listed: [TVRemoteKey]
    private(set) var heard: [String] = []
    private(set) var keys: [String] = []
    private var holds: String?
    private var held: [CheckedContinuation<Void, Never>] = []
    private var silentTo: String?

    /// Every key of the demo's, unless the test names others.
    init(listing names: [String]? = nil) {
        listed = names.map(Self.keys(named:)) ?? DemoTV.remoteKeys
    }

    private static func keys(named names: [String]) -> [TVRemoteKey] {
        names.map { name in
            DemoTV.remoteKeys.first { $0.name == name } ?? TVRemoteKey(name: name, code: "invented-\(name)")
        }
    }

    /// Lists the keys of these names from now on: what the next attach reads.
    func list(_ names: [String]) { listed = Self.keys(named: names) }

    /// How many requests are held now.
    var holding: Int { held.count }

    /// Holds every request of `method` from now until `letGo`.
    func hold(_ method: String) { holds = method }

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

    /// Says nothing to the next request of `method`.
    func silenceNext(_ method: String) { silentTo = method }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let object = (try? JSONSerialization.jsonObject(with: request.body ?? Data())) as? [String: Any]
        let method = request.url.path == "/sony/ircc" ? Self.key : object?["method"] as? String ?? ""
        heard.append(method)
        let code = method == Self.key
            ? (try? XmlNode.parse(request.body ?? Data()))?.firstDescendantText("IRCCCode") : nil
        if method == Self.key { keys.append(listed.first { $0.code == code }?.name ?? "?") }
        if holds == method { await withCheckedContinuation { held.append($0) } }
        if silentTo == method {
            silentTo = nil
            throw TransportError.transport("The request timed out.")
        }
        if method == "getRemoteControllerInfo" {
            let rows = listed.map { ["name": $0.name, "value": $0.code] }
            let described: [String: Any] = ["bundled": true, "type": "IR_REMOTE_BUNDLE_TYPE_RESERVED01"]
            let answer: [String: Any] = ["result": [described, rows], "id": object?["id"] as? Int ?? 0]
            return HTTPResponse(statusCode: 200, body: try JSONSerialization.data(withJSONObject: answer))
        }
        if method == Self.key, !DemoTV.remoteKeys.contains(where: { $0.code == code }) {
            let taken = "<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" "
                + "s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body>"
                + "<u:X_SendIRCCResponse xmlns:u=\"\(ScalarClient.irccService)\"></u:X_SendIRCCResponse>"
                + "</s:Body></s:Envelope>"
            return HTTPResponse(statusCode: 200, body: Data(taken.utf8))
        }
        return try await television.send(request)
    }
}

/// The television's address as the app reaches it: the helper at the helper's port, the television itself at
/// every other, behind `door` where a test holds its answers.
struct TelevisionWithAHelper: HTTPTransport {
    let television: DemoTV
    let helper: HelperOnTheTelevision
    var door: HeldTelevision?

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        guard request.url.port == TVHelperClient.port else {
            if let door { return try await door.send(request) }
            return try await television.send(request)
        }
        return try await helper.respond(to: request)
    }
}

/// An invented helper: programmes of 地上デジタル (service 1024, the recorder's first) and BS (service 101), each
/// titled テレビの番組, the first three hours from now and one an hour after it; any token is taken. Its copies
/// do not change unless a test makes new ones (`newCopies`) or takes them away (`hasNoCopy`). `asked` is every path
/// it was asked for, in order, silence and a held answer among them.
final class HelperOnTheTelevision: @unchecked Sendable {
    static let titlePrefix = "テレビの番組"
    /// The name of its one station of a type.
    static func station(_ type: String) -> String { "テレビの局 \(type)" }

    private let lock = NSLock()
    private let services = ["td": 1024, "bs": 101]
    private var programs = ["td": 2, "bs": 1]
    private let first = Int(Date().addingTimeInterval(3 * 3600).timeIntervalSince1970) * 1000
    private var changedAt = 1_800_000_000_000
    private var paths: [String] = []
    private var silent = false
    /// Why it has no copy, in the helper's words, or nil while it has its copies (`hasNoCopy`).
    private var noCopy: String?
    /// The path whose answer is held until `letGo`, and the request held there.
    private var holds: String?
    private var held: CheckedContinuation<Void, Never>?

    var asked: [String] { lock.withLock { paths } }
    func asked(since count: Int) -> [String] { Array(asked.dropFirst(count)) }

    /// When the helper last saw its copies change, as the cache notes it from what the helper says.
    var copiesChangedAt: Date {
        lock.withLock { Date(timeIntervalSince1970: TimeInterval(changedAt) / 1000) }
    }

    /// New copies of every type, with so many programmes of each, seen to change a minute after the last.
    func newCopies(_ programs: [String: Int]) {
        lock.withLock {
            self.programs = programs
            changedAt += 60_000
        }
    }

    /// Answers nothing from now on, as a helper that is not running.
    func goSilent() {
        lock.withLock { silent = true }
    }

    /// Has no copy from now on, and why, in the helper's words: `noPermission` as one that may not read the
    /// television's guide store, `noTuner` as one that finds no tuner, `building` as one that has made none yet. It
    /// says so as the helper does: what it has holds no type, with the permission or the tuner it lacks, and a file
    /// is refused with the word. Nil has its copies again.
    func hasNoCopy(because why: String?) {
        lock.withLock { noCopy = why }
    }

    /// Holds the answer to `path` until `letGo`.
    func hold(_ path: String) {
        lock.withLock { holds = path }
    }

    var isHolding: Bool { lock.withLock { held != nil } }

    func letGo() {
        let waiting = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            holds = nil
            defer { held = nil }
            return held
        }
        waiting?.resume()
    }

    func respond(to request: HTTPRequest) async throws -> HTTPResponse {
        let path = request.url.path
        let (quiet, holding) = lock.withLock { () -> (Bool, Bool) in
            paths.append(path)
            return (silent, holds == path)
        }
        if holding { await withCheckedContinuation { continuation in lock.withLock { held = continuation } } }
        guard !quiet else { throw TransportError.transport("no answer") }
        let (programs, changedAt, noCopy) = lock.withLock { (self.programs, self.changedAt, self.noCopy) }
        let type = path.split(separator: "/").last.map(String.init) ?? ""
        if let noCopy, path == "/v1/channels" || path.hasPrefix("/v1/guide/") || path.hasPrefix("/v1/logos/") {
            var refused = Self.json(503, ["error": noCopy])
            refused.headers["Retry-After"] = "60"
            return refused
        }
        switch path {
        case "/ping":
            return Self.json(200, ["app": "recbridge-helper", "api": [1], "version": "0.1.0"])
        case "/v1/pair":
            return Self.json(200, ["token": "token"])
        case "/v1/info":
            var types: [String: Any] = [:]
            for (type, count) in programs where noCopy == nil {
                types[type] = ["changedAt": changedAt, "snapshotAt": changedAt, "programs": count,
                               "channels": 1] as [String: Any]
            }
            return Self.json(200, ["helperVersion": "0.1.0", "listingsPermission": noCopy != "noPermission",
                                   "tunerInstalled": noCopy != "noTuner", "building": false, "types": types])
        case "/v1/channels":
            let channels = services.map { type, service -> [String: Any] in
                ["bt": type, "sid": service, "number": "0\(service % 100)", "name": Self.station(type),
                 "hasPrograms": true]
            }
            return Self.json(200, ["channels": channels])
        case "/v1/guide/td", "/v1/guide/bs":
            let listed = (0..<(programs[type] ?? 0)).map { index -> [String: Any] in
                ["sid": services[type] ?? 0, "eid": 9001 + index, "startMs": first + index * 3_600_000,
                 "endMs": first + (index + 1) * 3_600_000, "title": "\(Self.titlePrefix) \(type) \(index + 1)"]
            }
            return Self.json(200, ["bt": type, "programs": listed])
        case "/v1/logos/td", "/v1/logos/bs":
            return Self.json(200, ["bt": type, "logos": [[String: Any]]()])
        default:
            return Self.json(404, ["error": "noSuchType"])
        }
    }

    private static func json(_ status: Int, _ object: Any) -> HTTPResponse {
        HTTPResponse(statusCode: status, body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
    }
}
