import Foundation
import XCTest
import RecorderKit
import RecorderKitTesting

/// A recorder that says who it is as the vectors' recorder does, and answers each SOAP action with the answers a
/// test gives for it, in turn and the last again once they run out; an action the test names as met by silence
/// with nothing at all; anything else with a 500, as a recorder that refuses what an attach reads besides its
/// description. It can be told to say nothing when asked who it is, that it is busy with somebody else, or to
/// answer with a fault; to say nothing to one more action from then on, at once or once it has answered it so many
/// times; and to hold the next request for one action, or the next ask of who it is, until it is let go. It can
/// also say it is another product than the vectors' one.
/// It puts down everything it was asked, answered or not: each action with its body, and an ask of who it is by
/// its file's name with an empty body, so that a test that counts what was asked, or finds nothing asked, counts
/// a look at who is there as well.
actor PlayingRecorder: HTTPTransport {
    private var answers: [String: [HTTPResponse]]
    private var silent: Set<String>
    /// The actions it says nothing to once it has answered each so many times.
    private var silentAfter: [String: Int] = [:]
    private let description: String
    private(set) var actions: [String] = []
    private(set) var bodies: [String] = []
    private var saysWhoItIs = true
    private var busyWhenAsked = false
    private var faultWhenAsked = false
    private var holdsTheNext: String?
    private var held: CheckedContinuation<Void, Never>?
    /// The actions answered so far, in the order they were answered: what a test can look at without a turn on
    /// the recorder, from a thread it keeps busy.
    nonisolated let answered = Answered()
    /// The actions asked so far, held or not, in the order they came: the same, for what has reached the recorder
    /// whether or not it has been answered.
    nonisolated let heard = Answered()

    /// `product` is what its description says it is in place of the vectors' BDZ-FBT4100.
    init(_ answers: [String: [HTTPResponse]], silentTo silent: Set<String> = [], udn: String,
         product: String? = nil) throws {
        self.answers = answers
        self.silent = silent
        let described = try Vectors.descriptionXML(udn: udn)
        description = product.map { described.replacingOccurrences(of: ">BDZ-FBT4100</", with: ">\($0)</") }
            ?? described
    }

    /// Puts down nothing of what was asked before now: what a connect asked.
    func forget() {
        actions = []
        bodies = []
    }

    /// Says nothing from now on when asked who it is, as a recorder that has left the network.
    func sayNothingOfWhoItIs() {
        saysWhoItIs = false
    }

    /// Busy with somebody else from now on whenever it is asked who it is: a 503, through every try.
    func beBusyWhenAskedWhoItIs() {
        busyWhenAsked = true
    }

    /// Answers with a fault from now on whenever it is asked who it is: a bare 500, which is no recorder's
    /// description.
    func faultWhenAskedWhoItIs() {
        faultWhenAsked = true
    }

    /// Says who it is again from now on.
    func sayWhoItIs() {
        saysWhoItIs = true
        busyWhenAsked = false
        faultWhenAsked = false
    }

    /// Says nothing to `action` from now on.
    func sayNothing(to action: String) {
        silent.insert(action)
    }

    /// Says nothing to `action` once it has answered it `answers` times.
    func sayNothing(to action: String, afterAnswering answers: Int) {
        silentAfter[action] = answers
    }

    /// The next request for `action` gets no answer until `letGo`, and then whatever it would get. An ask of who
    /// it is is held by its file's name, `description.xml`.
    func holdTheNext(_ action: String) { holdsTheNext = action }

    /// Whether a request is being held now.
    var isHolding: Bool { held != nil }

    /// Returns once a request is being held, waited for as `eventually` waits, and a failure, thrown on, when none
    /// has come by then.
    nonisolated func whenHeld() async throws {
        guard await eventually({ await isHolding }) else {
            XCTFail("the request that was to be held never came")
            throw NothingHeld()
        }
    }

    func letGo() {
        held?.resume()
        held = nil
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        guard request.url.lastPathComponent != "description.xml" else {
            actions.append("description.xml")
            bodies.append("")
            if holdsTheNext == "description.xml" {
                holdsTheNext = nil
                await withCheckedContinuation { held = $0 }
            }
            guard saysWhoItIs else { throw TransportError.transport("timed out") }
            guard !busyWhenAsked else { return HTTPResponse(statusCode: 503) }
            guard !faultWhenAsked else { return HTTPResponse(statusCode: 500) }
            return HTTPResponse(statusCode: 200, body: Data(description.utf8))
        }
        let action = String((request.headers["SOAPACTION"] ?? "").split(separator: "#").last ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        actions.append(action)
        heard.put(action)
        bodies.append(String(decoding: request.body ?? Data(), as: UTF8.self))
        if holdsTheNext == action {
            holdsTheNext = nil
            await withCheckedContinuation { held = $0 }
        }
        guard !silent.contains(action), silentAfter[action].map({ answered.count(action) < $0 }) ?? true else {
            throw TransportError.transport("timed out")
        }
        guard var given = answers[action], let answer = given.first else { return HTTPResponse(statusCode: 500) }
        if given.count > 1 { given.removeFirst() }
        answers[action] = given
        answered.put(action)
        return answer
    }
}

/// What a recorder has answered, behind a lock: looked at from any thread, in no turn of the recorder's.
final class Answered: @unchecked Sendable {
    private let lock = NSLock()
    private var actions: [String] = []

    func put(_ action: String) { lock.withLock { actions.append(action) } }

    func contains(_ action: String) -> Bool { lock.withLock { actions.contains(action) } }

    func count(_ action: String) -> Int { lock.withLock { actions.filter { $0 == action }.count } }
}
