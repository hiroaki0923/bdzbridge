import Foundation
import Observation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// What the recorder said of itself (`RecorderFacts`), through what happens to its link: another recorder describing
/// itself in its place, the same one again, silence, the device forgotten, and a connect begun. On a link of each
/// test's own, in a world with a recorder at one address (`ScriptedRecorder`). And each event by itself, on facts
/// with no device.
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
            link.facts.slotAnswered(disk)
            XCTAssertFalse(link.facts.usbDiskUnanswered)
            var begunWith: Bool?
            world.onCacheForAttempt = { begunWith = link.facts.usbDiskUnanswered }

            await link.connect()

            XCTAssertEqual(begunWith, disk != nil, "with \(disk?.name ?? "no disk") known")
        }
    }

    /// The same recorder answering again, at another address, and silence, take nothing of it. It takes this device
    /// for one it has not let in, so its attach reads nothing after the description.
    func testTheSameRecorderAnsweringAgainAndSilenceTakeNothing() async throws {
        let (link, world, _) = try await connected()
        learnEverything(on: link)
        let elsewhere = try ScriptedRecorder(at: DeviceLinkTests.moved, udn: DeviceLinkTests.udn, world: world)
        await elsewhere.refuse(with: 403)
        world.devices[DeviceLinkTests.moved] = elsewhere
        link.host = DeviceLinkTests.moved

        await link.connect()
        XCTAssertEqual(link.session.info?.host, DeviceLinkTests.moved, "it was meant to describe itself there")
        XCTAssertEqual(known(on: link), Self.all)

        link.session.wentSilent(on: "home")
        XCTAssertEqual(known(on: link), Self.all)
        link.lost()
        XCTAssertEqual(known(on: link), Self.all)
    }

    // MARK: - an event at a time

    /// The firmware and the free space are only shown. What the recorder would not say is put down as not known,
    /// over what an earlier attach read.
    func testWhatTheRecorderWouldNotSayIsNotKnown() {
        let facts = RecorderFacts()
        XCTAssertEqual(facts.firmware, "")
        XCTAssertNil(facts.storage)

        facts.learned(firmware: "1.0")
        facts.learned(storage: (free: 100, total: 200))
        XCTAssertEqual(facts.firmware, "1.0")
        XCTAssertEqual(facts.storage?.free, 100)

        // The next attach, at which it would say neither.
        facts.learned(firmware: "")
        facts.learned(storage: nil)
        XCTAssertEqual(facts.firmware, "")
        XCTAssertNil(facts.storage)
    }

    /// A disk kept with no answer from the slot is waited for, and one let go of is not.
    func testADiskKeptWithNoAnswerIsWaitedForUntilItIsLetGoOf() {
        let facts = RecorderFacts()
        facts.learned(usbDisk: Self.disk)
        XCTAssertEqual(facts.usbDisk, Self.disk)
        XCTAssertTrue(facts.usbDiskUnanswered, "a disk kept with no answer was not waited for")
        facts.letGo()
        XCTAssertNil(facts.usbDisk)
        XCTAssertFalse(facts.usbDiskUnanswered, "a disk let go of was still waited for")

        facts.learned(usbDisk: Self.disk)
        facts.learned(usbDisk: nil)
        XCTAssertNil(facts.usbDisk)
        XCTAssertFalse(facts.usbDiskUnanswered, "a disk let go of was still waited for")
    }

    /// The slot's answer -- a disk, or none -- ends the wait for it, which the recorder answering with a disk
    /// known begins, and so does a connect begun with a disk known.
    func testTheSlotsAnswerEndsTheWaitTheRecordersAnswerBegins() {
        for answer in [Self.disk, nil] {
            let facts = RecorderFacts()
            facts.slotAnswered(Self.disk)
            XCTAssertFalse(facts.usbDiskUnanswered)
            facts.answeredWithAUSBDiskKnown()
            XCTAssertTrue(facts.usbDiskUnanswered)
            facts.slotAnswered(answer)
            XCTAssertEqual(facts.usbDisk, answer)
            XCTAssertFalse(facts.usbDiskUnanswered, "the slot answered \(answer?.name ?? "none")")
            facts.connectBegan()
            XCTAssertEqual(facts.usbDiskUnanswered, answer != nil, "a connect began after \(answer?.name ?? "none")")
        }
    }

    /// A disk the slot answered no disk for, waited for before a request that names it, is put down for the
    /// sheets, and the next request that can name a disk forgets it, whichever disk that one names.
    func testTheNextRequestThatCanNameADiskForgetsTheDiskNotHad() {
        let facts = RecorderFacts()
        XCTAssertNil(facts.diskNotHad)
        facts.slotHadNoDisk(for: RecorderDisk.usbID)
        XCTAssertEqual(facts.diskNotHad, RecorderDisk.usbID)
        facts.requestNamingADiskBegan()
        XCTAssertNil(facts.diskNotHad, "the next request left the disk not to be had")
        facts.requestNamingADiskBegan()
        XCTAssertNil(facts.diskNotHad)
    }

    /// The disk not had is the last request's, not the recorder's: what happens to the recorder leaves it as it was
    /// -- a connect begun, the slot answering, the recorder let go of -- and only the next request takes it away.
    /// The same recorder answering again, another, silence and the device forgotten are the link's tests above.
    func testADiskNotHadStandsThroughWhatHappensToTheRecorder() {
        let events: [(String, @MainActor (RecorderFacts) -> Void)] = [
            ("a connect begun", { $0.connectBegan() }),
            ("the slot answering a disk", { $0.slotAnswered(Self.disk) }),
            ("the slot answering none", { $0.slotAnswered(nil) }),
            ("let go of", { $0.letGo() }),
        ]
        for (what, event) in events {
            let facts = RecorderFacts()
            facts.slotHadNoDisk(for: RecorderDisk.usbID)
            event(facts)
            XCTAssertEqual(facts.diskNotHad, RecorderDisk.usbID, "\(what) took the disk not had away")
            facts.requestNamingADiskBegan()
            XCTAssertNil(facts.diskNotHad, what)
        }
    }

    /// A wish for power that has been met is shown no more, and the slot is said to be waited for until the last of
    /// the waits under way is over.
    func testTheFlagsSayWhatIsUnderWay() {
        let facts = RecorderFacts()
        facts.powerNeeded(true)
        XCTAssertTrue(facts.needsPower)
        facts.powerNeeded(false)
        XCTAssertFalse(facts.needsPower)

        facts.beganSettlingTheSlot()
        facts.beganSettlingTheSlot()
        facts.endedSettlingTheSlot()
        XCTAssertTrue(facts.settlingTheSlot, "one of two waits was still under way")
        facts.endedSettlingTheSlot()
        XCTAssertFalse(facts.settlingTheSlot)
    }

    /// The screens are redrawn by this, as by the session (`SessionStateTests`): a reader is told when the field it
    /// read changes, and not when another does.
    func testAReaderIsToldOfTheFieldItReadAndNotOfTheRest() {
        final class Told: @unchecked Sendable { var times = 0 }
        let facts = RecorderFacts()
        let disk = Told(), power = Told()
        withObservationTracking { _ = facts.usbDisk } onChange: { disk.times += 1 }
        withObservationTracking { _ = facts.needsPower } onChange: { power.times += 1 }

        facts.learned(firmware: "1.0")
        facts.learned(storage: (free: 100, total: 200))
        facts.beganSettlingTheSlot()
        XCTAssertEqual(disk.times, 0, "told of a field it did not read")
        XCTAssertEqual(power.times, 0, "told of a field it did not read")

        facts.slotAnswered(Self.disk)
        XCTAssertEqual(disk.times, 1)
        XCTAssertEqual(power.times, 0, "told of a field it did not read")
        facts.powerNeeded(true)
        XCTAssertEqual(power.times, 1)
    }

    // MARK: - the scene

    private static let disk = USBSlot.disk()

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

    private func learnEverything(on link: DeviceLink) {
        let facts = link.facts
        facts.learned(firmware: "1.0")
        facts.learned(internalSize: 500)
        facts.learned(storage: (free: 100, total: 200))
        facts.slotAnswered(USBSlot.disk())
        facts.answeredWithAUSBDiskKnown()
        facts.powerNeeded(true)
        facts.slotHadNoDisk(for: RecorderDisk.usbID)
        facts.beganSettlingTheSlot()
        facts.needsPairing = true
        XCTAssertEqual(known(on: link), Self.all)
    }

    private func known(on link: DeviceLink) -> Known {
        let facts = link.facts
        return Known(firmware: facts.firmware, free: facts.storage?.free, usbDisk: facts.usbDisk,
                     usbDiskUnanswered: facts.usbDiskUnanswered, needsPower: facts.needsPower,
                     internalSize: facts.internalSize, diskNotHad: facts.diskNotHad,
                     settlingTheSlot: facts.settlingTheSlot,
                     needsPairing: facts.needsPairing)
    }
}
