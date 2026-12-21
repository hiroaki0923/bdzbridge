import Foundation

/// What a television's registration leaves the app with: who the app is to the television, and the cookie it
/// was given. The client id is the secret of the two: anything on the LAN that knows a registered one can get a
/// cookie for it without a PIN, so it is kept like a password and never shown or logged.
public struct TVCredentials: Codable, Sendable, Equatable {
    public var clientID: String
    /// The value of the `auth` cookie, without its name.
    public var cookie: String?
    /// When the cookie arrived, by this device's clock: the television's answers carry no Date header, so its
    /// expiry is the arrival plus its Max-Age.
    public var cookieReceived: Date?
    public var cookieMaxAge: TimeInterval?

    public init(clientID: String, cookie: String? = nil, cookieReceived: Date? = nil, cookieMaxAge: TimeInterval? = nil) {
        self.clientID = clientID
        self.cookie = cookie
        self.cookieReceived = cookieReceived
        self.cookieMaxAge = cookieMaxAge
    }

    /// Whether the cookie is past half its life, when a connect renews it. The deadline is not a cliff -- a
    /// registered client gets a new cookie whenever it asks -- but a cookie that runs out leaves the overnight
    /// run, which never renews, with nothing to send with.
    public func renewalDue(now: Date) -> Bool {
        guard let cookieReceived, let cookieMaxAge else { return cookie != nil }
        return now.timeIntervalSince(cookieReceived) > cookieMaxAge / 2
    }
}

/// Where a television's credentials are kept: the Keychain in the app, memory in the tests. Read at every
/// request rather than held, so that a cookie one client renews is the one the next request of any client sends.
public protocol TVCredentialStore: Sendable {
    func load() -> TVCredentials?
    func save(_ credentials: TVCredentials)
    func remove()
}

/// Credentials that live as long as the store does: the tests', and the demo's, whose television is invented.
public final class MemoryTVCredentials: TVCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: TVCredentials?

    public init(_ credentials: TVCredentials? = nil) {
        kept = credentials
    }

    public func load() -> TVCredentials? { lock.withLock { kept } }
    public func save(_ credentials: TVCredentials) { lock.withLock { kept = credentials } }
    public func remove() { lock.withLock { kept = nil } }
}
