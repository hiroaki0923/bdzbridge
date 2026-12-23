import Foundation
import RecorderKit
import XCTest
@testable import RecBridgeModel

/// The warning of a disk running out of room, as the overnight run gives it night after night: once per fall, only
/// where it could be heard, and marked before it is posted. When a disk is low is the recorder's rule, tested with it
/// (`RecorderDiskTests`).
@MainActor
final class LowSpaceWarningTests: XCTestCase {
    /// Once below the line, not again the next night; and again only after it has had room.
    func testTheRecordersOwnDiskIsWarnedAboutOncePerFall() async throws {
        let bench = try aBench(), posted = Warned(in: bench.defaults)
        for (free, warnings) in [(60, 0), (42, 1), (41, 1), (60, 1), (30, 2)] {
            await night(posted, freeGB: free)
            XCTAssertEqual(posted.all.count, warnings, "after a night with \(free) GB free: \(posted.all)")
        }
        XCTAssertEqual(posted.all.first, .init(disk: .own, body: RecorderDisk.lowSpaceBody(freeGB: 42, naming: nil),
                                               marked: true), "not marked before it was posted")
    }

    /// The disk in the slot is marked as the disk it is: not warned about twice, another put in its place is, and one
    /// with room again is once it falls.
    func testTheUSBDiskIsWarnedAboutByWhichDiskItIs() async throws {
        let bench = try aBench(), posted = Warned(in: bench.defaults)
        let first = "2026-01-02T03:04:05+0900", another = "2026-02-03T04:05:06+0900"
        for (free, registered, warnings) in [(10, first, 1), (9, first, 1), (10, another, 2), (100, another, 2),
                                             (10, another, 3)] {
            await posted.warning.usbDisk(disk(freeGB: free, registered: registered))
            XCTAssertEqual(posted.all.count, warnings, "\(free) GB on the disk of \(registered): \(posted.all)")
        }
        XCTAssertEqual(posted.all.first, .init(disk: .usb, body: RecorderDisk.lowSpaceBody(freeGB: 10, naming: "録画用ディスク"),
                                               marked: true), "not marked before it was posted")
        XCTAssertNil(bench.defaults.object(forKey: DefaultsKey.warnedLowSpace), "the recorder's own disk was marked")
    }

    /// Where a notification would reach nobody nothing is posted and nothing marked, so that the warning is still to
    /// come once the reader allows them, the disk not having had room since. A platform that posts none marks nothing.
    func testAWarningNobodyCouldHearIsStillToCome() async throws {
        let bench = try aBench(), posted = Warned(in: bench.defaults)
        posted.heard = false
        await night(posted, freeGB: 42)
        await posted.warning.usbDisk(disk(freeGB: 10))
        await LowSpaceWarning(defaults: bench.defaults, notifications: Notifications())
            .ownDisk(freeBytes: 42_000_000_000, totalBytes: 2_000_000_000_000, naming: nil)

        XCTAssertEqual(posted.all, [])
        XCTAssertNil(bench.defaults.object(forKey: DefaultsKey.warnedLowSpace), "marked, and nobody was told")
        XCTAssertNil(bench.defaults.object(forKey: DefaultsKey.warnedLowSpaceOnUSB), "marked, and nobody was told")

        posted.heard = true
        await night(posted, freeGB: 42)
        await posted.warning.usbDisk(disk(freeGB: 10))
        XCTAssertEqual(posted.all.map(\.disk), [.own, .usb], "not warned about once it could be heard")
    }

    private func night(_ posted: Warned, freeGB: Int) async {
        await posted.warning.ownDisk(freeBytes: freeGB * 1_000_000_000, totalBytes: 2_000_000_000_000, naming: nil)
    }

    private func disk(freeGB: Int, registered: String = "2026-01-02T03:04:05+0900") -> RecorderDisk {
        RecorderDisk(destination: RecorderDisk.usbID, name: "録画用ディスク", mounted: true, freeMB: freeGB * 1000,
                     totalMB: 2_000_398, registered: registered)
    }
}

/// The warnings posted, each with whether its disk's mark was there as it was.
private final class Warned: @unchecked Sendable {
    struct Warning: Equatable {
        let disk: LowSpaceWarning.Disk
        let body: String
        let marked: Bool
    }

    private let lock = NSLock()
    private let defaults: UserDefaults
    private var warnings: [Warning] = []
    private var reaches = true

    init(in defaults: UserDefaults) { self.defaults = defaults }

    var all: [Warning] { lock.withLock { warnings } }
    /// Whether a notification would reach the reader.
    var heard: Bool {
        get { lock.withLock { reaches } }
        set { lock.withLock { reaches = newValue } }
    }

    var warning: LowSpaceWarning {
        LowSpaceWarning(defaults: defaults, notifications: Notifications(mayPost: { self.heard }, lowSpace: { disk, body in
            let key = disk == .own ? DefaultsKey.warnedLowSpace : DefaultsKey.warnedLowSpaceOnUSB
            let marked = self.defaults.object(forKey: key) != nil
            self.lock.withLock { self.warnings.append(Warning(disk: disk, body: body, marked: marked)) }
        }))
    }
}
