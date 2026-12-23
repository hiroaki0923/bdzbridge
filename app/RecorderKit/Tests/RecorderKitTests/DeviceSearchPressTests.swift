import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// One press of the search, by the steps it tells: what a look comes to, the single requests after one that was
/// turned away and their end, the Wi-Fi gone, and a press that is stopped. Through a stub, on addresses reserved
/// for documentation; nothing leaves the machine. What a screen makes of the steps, with the lines a press
/// leaves in the log, is tested through the model (`ScanTests`).
@MainActor
final class DeviceSearchPressTests: XCTestCase {
    private let hosts = ["192.0.2.10", "192.0.2.30", "192.0.2.40"]

    private nonisolated static func failing(_ code: Int) -> TransportError {
        TransportError.transport("Error Domain=NSURLErrorDomain Code=\(code) \"(null)\"")
    }

    /// Two requests to each address and the third single request make eight turned away and one let out: the
    /// press says the permission is in the way, then that it is not, looks again and says what it found.
    func testAPressTurnedAwayAsksAgainUntilOneIsLetOutAndLooksAgain() async throws {
        let description = try Vectors.descriptionXML()
        let turnedAway = 2 * hosts.count + 2
        let transport = StubTransport { request, before in
            if before < turnedAway { throw Self.failing(-1009) }
            guard request.url.host() == "192.0.2.10", request.url.port == Upnp.port else { throw Self.failing(-1001) }
            return HTTPResponse(statusCode: 200, body: Data(description.utf8))
        }
        let told = Told()

        await DeviceSearch.press(in: told.phone(on: hosts, transport), appIsActive: true) { told.steps.append($0) }

        XCTAssertEqual(told.withoutTheRunningOnes, [
            "looking 3", "turned away", "let out", "looking 3", "found 192.0.2.10", "over found(recorders: 1, televisions: 0)",
        ])
        XCTAssertEqual(told.pauses, 3, "not a pause before each single request")
    }

    /// Nothing ever let out: the press ends after the single requests it is allowed, telling that and no more.
    func testAPressNeverLetOutIsGivenUpAfterTheRequestsItIsAllowed() async throws {
        let transport = StubTransport { _, _ in throw Self.failing(-1009) }
        let told = Told()

        await DeviceSearch.press(in: told.phone(on: hosts, transport), appIsActive: true) { told.steps.append($0) }

        XCTAssertEqual(DeviceSearch.singleRequestsAllowed, 120)
        XCTAssertEqual(told.withoutTheRunningOnes, ["looking 3", "turned away", "given up"])
        expectEqual(await transport.requests.count, 2 * hosts.count + 120)
    }

    /// The Wi-Fi gone at a pause: the press says there is none, and nobody more is asked.
    func testTheWiFiGoneAtAPauseIsSaidAndEndsThePress() async throws {
        let transport = StubTransport { _, _ in throw Self.failing(-1009) }
        let told = Told()
        var phone = told.phone(on: hosts, transport)
        phone.addresses = { [hosts] in told.pauses == 0 ? hosts : [] }

        await DeviceSearch.press(in: phone, appIsActive: true) { told.steps.append($0) }

        XCTAssertEqual(told.withoutTheRunningOnes, ["looking 3", "turned away", "over noWiFi"])
        expectEqual(await transport.requests.count, 2 * hosts.count)
    }

    /// An address given twice, as two interfaces on one subnet give it, is one device where it is counted.
    func testADeviceAtAnAddressAskedTwiceIsCountedOnce() async throws {
        let description = try Vectors.descriptionXML()
        let transport = StubTransport { request, _ in
            guard request.url.port == Upnp.port else { throw Self.failing(-1001) }
            return HTTPResponse(statusCode: 200, body: Data(description.utf8))
        }
        let told = Told()

        await DeviceSearch.press(in: told.phone(on: ["192.0.2.10", "192.0.2.10"], transport), appIsActive: true) {
            told.steps.append($0)
        }

        XCTAssertEqual(told.steps.last, .over(.found(recorders: 1, televisions: 0)))
    }

    /// A press whose task was cancelled before it began asks nobody and tells nothing.
    func testAPressStoppedBeforeItBeganDoesNothing() async throws {
        let transport = StubTransport { _, _ in throw Self.failing(-1001) }
        let told = Told()
        let phone = told.phone(on: hosts, transport)

        let press = Task { await DeviceSearch.press(in: phone, appIsActive: true) { told.steps.append($0) } }
        press.cancel()
        await press.value

        XCTAssertEqual(told.steps, [])
        XCTAssertEqual(told.notes, [])
        expectEqual(await transport.requests.count, 0)
    }
}

/// What a press told, and the phone it was made on: its Wi-Fi the addresses given, its pauses over at once.
@MainActor
private final class Told {
    var steps: [DeviceSearch.Step] = []
    var notes: [String] = []
    private(set) var pauses = 0

    func phone(on hosts: [String], _ transport: any HTTPTransport) -> SearchEnvironment {
        // The deadline half a minute, which a machine that stands still for seconds does not use up: every
        // address here answers or fails at once.
        SearchEnvironment(addresses: { hosts }, transport: { transport }, timeout: 30,
                          pause: { [weak self] _ in await self?.paused() }, note: { [weak self] in self?.notes.append($0) })
    }

    private func paused() { pauses += 1 }

    /// The steps in words, without how far a look had got, which arrives when it may, and each device once.
    var withoutTheRunningOnes: [String] {
        var words: [String] = []
        for step in steps {
            let word: String? = switch step {
            case .looking(let addresses): "looking \(addresses)"
            case .progress: nil
            case .found(.recorder(let recorder)): "found \(recorder.host)"
            case .found(.television(let television)): "found \(television.host)"
            case .turnedAway: "turned away"
            case .letOut: "let out"
            case .over(let outcome): "over \(outcome)"
            case .givenUp: "given up"
            }
            if let word, !(word.hasPrefix("found") && words.contains(word)) { words.append(word) }
        }
        return words
    }
}
