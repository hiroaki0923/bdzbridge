import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// What the recorder said of itself, through what happens to its link: another recorder describing itself in its
/// place, the device forgotten, and a connect begun. On a link of each test's own, in a world with a recorder at one
/// address (`ScriptedRecorder`).
@MainActor
final class RecorderFactsTests: XCTestCase {
    /// What is known of the recorder, as one value to compare.
    private struct Known: Equatable {
        var firmware = ""
        var free: Int?
        var usbDisk: RecorderDisk?
        var usbDiskUnanswered = false
        var needsPower = false
        var internalSize: Int?
        var diskNotHad: String?
        var settlingTheSlot = false
        var needsPairing = false
    }

    /// Everything there is to know, known.
    private static let all = Known(firmware: "1.0", free: 100, usbDisk: USBSlot.disk(), usbDiskUnanswered: true,
                                   needsPower: true, internalSize: 500, diskNotHad: RecorderDisk.usbID,
                                   settlingTheSlot: true, needsPairing: true)
    /// What is left once the recorder is let go of: the internal disk's size, and what is not the recorder's -- the
    /// last request's disk, a wait for the slot under way -- with the registration wanted.
    private static let left = Known(internalSize: 500, diskNotHad: RecorderDisk.usbID, settlingTheSlot: true,
                                    needsPairing: true)

    /// Another recorder describing itself where the last one was takes what that one said of itself with it, in the
    /// turn it is heard in: by when the host is told, which is before anything is waited for, it has gone.
    func testAnotherRecorderDescribingItselfTakesWhatTheLastOneSaidOfItself() async throws {
        let (link, world, recorder) = try await connected()
        learnEverything(on: link)
        await recorder.become(LinkPartsTests.another)
        var toldWith: Known?
        world.onAnotherDevice = { toldWith = self.known(on: link) }

        await link.connect()

        XCTAssertEqual(world.count("another device"), 1)
        XCTAssertEqual(toldWith, Self.left)
    }

    /// The device forgotten takes the same, in the same turn.
    func testForgettingTheDeviceTakesWhatItSaidOfItself() async throws {
        let (link, _, _) = try await connected()
        learnEverything(on: link)

        link.forgetTheDevice()

        XCTAssertEqual(known(on: link), Self.left)
    }

    /// From the start of a connect a USB disk known is one the slot has not answered, before anything is asked or
    /// waited for; with none known there is nothing to wait for.
    func testAConnectBegunWaitsForTheUSBDiskKnown() async throws {
        for disk in [USBSlot.disk(), nil] {
            let (link, world, _) = try await connected()
            facts(of: link).slotAnswered(disk)
            XCTAssertFalse(facts(of: link).usbDiskUnanswered)
            var begunWith: Bool?
            world.onCacheForAttempt = { begunWith = self.facts(of: link).usbDiskUnanswered }

            await link.connect()

            XCTAssertEqual(begunWith, disk != nil, "with \(disk?.name ?? "no disk") known")
        }
    }

    // MARK: - the scene

    /// A link connected a moment ago to a recorder that says who it is and refuses the rest.
    private func connected() async throws -> (DeviceLink, LinkWorld, ScriptedRecorder) {
        let world = LinkWorld()
        let recorder = try ScriptedRecorder(at: Stub.host, udn: DeviceLinkTests.udn, world: world)
        world.devices[Stub.host] = recorder
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        return (link, world, recorder)
    }

    private func facts(of link: DeviceLink) -> SessionState { link.session }

    private func learnEverything(on link: DeviceLink) {
        let facts = facts(of: link)
        facts.learned(firmware: "1.0")
        facts.learned(internalSize: 500)
        facts.learned(storage: (free: 100, total: 200))
        facts.slotAnswered(USBSlot.disk())
        facts.answeredWithAUSBDiskKnown()
        facts.powerNeeded(true)
        facts.slotHadNoDisk(for: RecorderDisk.usbID)
        facts.beganSettlingTheSlot()
        (link.driver as? RecorderDriver)?.facts.needsPairing = true
        XCTAssertEqual(known(on: link), Self.all)
    }

    private func known(on link: DeviceLink) -> Known {
        let facts = facts(of: link)
        return Known(firmware: facts.firmware, free: facts.storage?.free, usbDisk: facts.usbDisk,
                     usbDiskUnanswered: facts.usbDiskUnanswered, needsPower: facts.needsPower,
                     internalSize: facts.internalSize, diskNotHad: facts.diskNotHad,
                     settlingTheSlot: facts.settlingTheSlot,
                     needsPairing: (link.driver as? RecorderDriver)?.facts.needsPairing == true)
    }
}
