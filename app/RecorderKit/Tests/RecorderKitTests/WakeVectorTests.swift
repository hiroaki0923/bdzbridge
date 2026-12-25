import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The magic packet, the MACs a recorder is woken at and in what order, and the shapes a MAC is written in, as the
/// server has them (docs/port/wake.json).
final class WakeVectorTests: XCTestCase {
    func testTheMagicPacketIsTheVectors() throws {
        let cases = try Vectors.load("wake.json").dictionaries("packets")
        XCTAssertFalse(cases.isEmpty)
        for testCase in cases {
            let mac = testCase.string("mac")
            let packet = try XCTUnwrap(WakeOnLan.magicPacket(for: mac), mac)
            XCTAssertEqual(packet.map { String(format: "%02x", $0) }.joined(), testCase.string("packet"), mac)
        }
    }

    /// The one the reader typed first, then the wired and the wireless one the recorder reported, each once.
    func testTheMacsWokenAreTheVectors() throws {
        let cases = try Vectors.load("wake.json").dictionaries("macs_to_wake")
        XCTAssertFalse(cases.isEmpty)
        for testCase in cases {
            let macs = RecorderMacs(typed: testCase["typed"] as? String, wired: testCase["wired"] as? String,
                                    wireless: testCase["wireless"] as? String)
            XCTAssertEqual(macs.toWake, testCase["to_wake"] as? [String], testCase.string("name"))
        }
    }

    func testAMacIsTakenInTheShapesTheVectorsSay() throws {
        let cases = try Vectors.load("wake.json").dictionaries("normalised")
        XCTAssertFalse(cases.isEmpty)
        for testCase in cases {
            let written = testCase.string("written")
            XCTAssertEqual(WakeOnLan.normalise(written), testCase["normalised"] as? String, written)
        }
    }
}
