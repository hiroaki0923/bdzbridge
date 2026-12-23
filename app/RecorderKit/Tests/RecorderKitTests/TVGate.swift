import Foundation
@testable import RecorderKit
import RecorderKitTesting

/// Stands between a link and an invented television, for a test that needs something to happen at one method:
/// no answer to it from then on, or something done first -- a row taken off the television between the read and
/// the delete. What was asked is put down by its method, in order, whether or not it was passed on; a key of the
/// remote, which is no JSON-RPC, by its action, `X_SendIRCC`, at whichever place it was sent to.
actor TVGate: HTTPTransport {
    private let television: DemoTV
    private(set) var asked: [String] = []
    /// The same, each with the version it was asked in: what tells a create from a change.
    private(set) var versions: [String] = []
    private var silenced: Set<String> = []
    private var first: [String: @Sendable () async -> Void] = [:]
    private var answers: [String: HTTPResponse] = [:]

    init(_ television: DemoTV) {
        self.television = television
    }

    /// Nothing answers `method` from now on.
    func silence(_ method: String) { silenced.insert(method) }

    /// Runs `work` each time `method` is asked, before it is passed on.
    func before(_ method: String, _ work: @escaping @Sendable () async -> Void) { first[method] = work }

    /// Answers `method` itself from now on, the television not asked.
    func answer(_ method: String, with response: HTTPResponse) { answers[method] = response }

    /// Passes `method` on to the television again.
    func stopAnswering(_ method: String) { answers[method] = nil }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let object = (try? JSONSerialization.jsonObject(with: request.body ?? Data())) as? [String: Any]
        let method = request.url.path.lowercased() == "/sony/ircc" ? "X_SendIRCC" : object?["method"] as? String ?? ""
        asked.append(method)
        versions.append("\(method) \(object?["version"] as? String ?? "")")
        await first[method]?()
        if silenced.contains(method) { throw TransportError.transport("The request timed out.") }
        if let answer = answers[method] { return answer }
        return try await television.send(request)
    }
}
