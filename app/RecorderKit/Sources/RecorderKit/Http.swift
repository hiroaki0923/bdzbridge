import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A request, kept free of `URLRequest` so that everything here stays `Sendable` and the tests can stub the
/// transport without touching `URLSession`.
public struct HTTPRequest: Sendable {
    public var url: URL
    public var method: String
    public var headers: [String: String]
    public var body: Data?
    public var timeout: TimeInterval

    public init(url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil,
                timeout: TimeInterval = 30) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }
}

public struct HTTPResponse: Sendable {
    public var statusCode: Int
    public var body: Data
    /// As the server spelled the names. Only a television's registration reads any (`Set-Cookie`).
    public var headers: [String: String]

    public init(statusCode: Int, body: Data = Data(), headers: [String: String] = [:]) {
        self.statusCode = statusCode
        self.body = body
        self.headers = headers
    }

    public var text: String { String(decoding: body, as: UTF8.self) }

    /// A header by its name in any case, as HTTP compares them.
    public func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

/// What sending a request came to that was no answer over HTTP, whichever device it was for. Not a device's error
/// (`DeviceError`): a transport does not know whose request it carries, and which device was silent is for that
/// device's client to say, in the error of its own it makes of this.
public enum TransportError: Error, Equatable, Sendable {
    /// The request was lost in transit -- no route, a refused connection, a timeout -- with the text the system
    /// describes the failure with.
    case transport(String)
    /// Something came back that is not an HTTP response.
    case notHTTP
}

/// Carries one request to a device and hands its answer back, whatever its status. What it throws where there is
/// none is a `TransportError`.
public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession
    /// Whether an answer that sends the request elsewhere is followed, as `URLSession` follows one by itself,
    /// or handed back as the answer.
    private let followsRedirects: Bool

    /// The recorder is slow to answer and its files are large, so the session is patient by default.
    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 120
            configuration.httpShouldUsePipelining = false
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: configuration)
        }
        followsRedirects = true
    }

    private init(session: URLSession, followsRedirects: Bool) {
        self.session = session
        self.followsRedirects = followsRedirects
    }

    /// For a television, whose registration hands out a cookie: the client sends it by hand, and only to the
    /// television it came from, so the session neither keeps a cookie nor sends one of its own accord.
    ///
    /// Nor does it follow a redirect: what answers on port 80 at an address the app asks a television at may be
    /// anything -- a router's page, a printer's -- and such a page sends a request on to its https page or to a
    /// name off the LAN. The answer that would send it there is the answer, an HTTP status like any other, which
    /// a television never gives; so nothing goes to an address or a port the app did not choose.
    public static func withoutCookies() -> URLSessionTransport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        #if canImport(FoundationNetworking)
        let session = URLSession(configuration: configuration, delegate: RedirectsRefused(), delegateQueue: nil)
        #else
        let session = URLSession(configuration: configuration)
        #endif
        return URLSessionTransport(session: session, followsRedirects: false)
    }

    /// A request answered with a demand for a password is not sent a second time, as `URLSession` would send
    /// it: see `ChallengeRefused`, which also refuses a redirect for a session that follows none.
    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        urlRequest.timeoutInterval = request.timeout
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        let challenge = ChallengeRefused(followsRedirects: followsRedirects)
        do {
            let (data, response) = try await session.data(for: urlRequest, delegate: challenge)
            guard let http = response as? HTTPURLResponse else { throw TransportError.notHTTP }
            return HTTPResponse(statusCode: http.statusCode, body: data, headers: Self.headers(of: http))
        } catch let error as TransportError {
            throw error
        } catch {
            // Ended at the challenge, the task has no response of its own: the one that asked is the answer.
            // Only for the end the challenge made, not for whatever else went wrong after one arrived.
            let code = (error as? URLError)?.code
            if code == .cancelled || code == .userCancelledAuthentication, let asked = challenge.answer {
                return HTTPResponse(statusCode: asked.statusCode, headers: Self.headers(of: asked))
            }
            throw TransportError.transport(String(describing: error))
        }
    }

    private static func headers(of response: HTTPURLResponse) -> [String: String] {
        var headers: [String: String] = [:]
        for (name, value) in response.allHeaderFields {
            if let name = name as? String, let value = value as? String { headers[name] = value }
        }
        return headers
    }
}

/// Ends a request at the server's demand for a name and a password, and keeps the answer that made it.
///
/// Answered 401 with a Basic challenge, `URLSession` sends the request a second time before it hands the 401
/// back: unchanged, on a connection of its own. Seen on macOS against a server on the loopback, with no
/// delegate and with one that answered the challenge in every way short of cancelling it
/// (`URLSessionTransportTests`). The app has no password to give -- a television's PIN goes in a header the
/// client writes -- so the second is the first over again, and to a device two requests are two requests. A
/// television answers an unknown client that asks to register in just this way, with its PIN on the screen,
/// and takes the PIN off again for the second: tried both ways on one television (`LiveTVTests`), sent as
/// `URLSession` sends it the PIN was gone before it could be read, and sent once it stayed and registered.
/// So the challenge is cancelled, which sends nothing more. The task then fails, with no response to give,
/// and the answer that carried the challenge is what the caller gets: its status and headers. Its body is
/// not to be had this way, and nothing reads one.
///
/// Only what a device asks of the app. A server proving who it is, over TLS, and a proxy on the way that
/// wants a password, which the system may hold, are left to the system.
///
/// The one delegate a request has, so it also answers a redirect: followed, or, for a session that follows
/// none (`URLSessionTransport.withoutCookies`), refused, which per Apple's page for the method hands back "the
/// body of the redirect response" with its status, as the request's answer.
///
/// On Android a redirect is not asked of this, in either form, but of a session's own delegate
/// (`RedirectsRefused`); and a demand for a password comes back there with the request sent once. Both are
/// what `URLSessionTransportTests` saw run on Android.
private final class ChallengeRefused: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: HTTPURLResponse?
    private let followsRedirects: Bool

    init(followsRedirects: Bool) {
        self.followsRedirects = followsRedirects
    }

    var answer: HTTPURLResponse? { lock.withLock { kept } }

    /// The challenges that are TLS's: a server proving who it is, and one asking for a certificate. Android's
    /// Foundation has neither.
    #if canImport(Darwin)
    private static let systemsOwn = [NSURLAuthenticationMethodServerTrust, NSURLAuthenticationMethodClientCertificate]
    #else
    private static let systemsOwn: [String] = []
    #endif

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        followsRedirects ? request : nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        guard !Self.systemsOwn.contains(space.authenticationMethod), !space.isProxy() else {
            return (.performDefaultHandling, nil)
        }
        // Cancelled whether or not the answer came with it: without one the request fails, and is still not
        // sent again.
        if let asked = challenge.failureResponse as? HTTPURLResponse { lock.withLock { kept = asked } }
        return (.cancelAuthenticationChallenge, nil)
    }
}

#if canImport(FoundationNetworking)
/// A session's own delegate, which refuses every redirect, for a session that follows none on Android. There
/// the delegate a request is sent with is not asked whether to follow one (`ChallengeRefused`), in either form,
/// and the session's own is: measured by `URLSessionTransportTests`.
private final class RedirectsRefused: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
#endif
