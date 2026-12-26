import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The disks a recorder records to: the slot read as the recorder answers it, what counts as a USB disk being
/// there, how one disk is told from another and named, what the low-space notice says, which disks a reservation
/// is offered and may be sent to, when a row's disk is named and what is said when a disk cannot be had, the
/// recordings of one disk, and the attach that reads the slot.
@MainActor
final class RecorderDiskTests: XCTestCase {
    private func client(answering response: HTTPResponse) -> (RecorderClient, StubTransport) {
        let transport = StubTransport(always: response)
        return (RecorderClient(host: Stub.host, transport: transport), transport)
    }

    // MARK: - the slot

    func testTheSlotIsReadAsTheRecorderAnswersIt() async throws {
        let (client, transport) = client(answering: Stub.soap("X_GetMediaInfo", result: USBSlot.answer()))

        let read = try await client.disk(RecorderDisk.usbID)
        let disk = try XCTUnwrap(read)

        XCTAssertEqual(disk.destination, "USBHDD")
        XCTAssertEqual(disk.name, "録画用ディスク")
        XCTAssertTrue(disk.mounted)
        XCTAssertEqual(disk.freeMB, 123_456, "the free space is <remain>")
        XCTAssertEqual(disk.totalMB, 2_000_398)
        XCTAssertEqual(disk.registered, "2026-01-02T03:04:05+0900", "kept as written, never read as a time")
        XCTAssertEqual(disk.freeBytes, 123_456_000_000, "the recorder's MB is a million bytes")
        XCTAssertEqual(disk.totalBytes, 2_000_398_000_000)
        let requests = await transport.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url.path, "/X_PvrControl")
        XCTAssertEqual(request.headers["SOAPACTION"], "\"\(Upnp.pvrService)#X_GetMediaInfo\"")
        let bodies = await transport.bodies
        let body = try XCTUnwrap(bodies.first)
        XCTAssertTrue(body.contains("<recordDestinationID>USBHDD</recordDestinationID>"), body)
    }

    /// Only a disk the recorder has registered counts. What the slot answers with no disk -- in a home that never
    /// had one, or with the disk unplugged -- has not been seen, so every answer that is not a registered disk is
    /// no disk: an empty result or none, a refusal, an answer that is not XML or names no mount, and a disk with
    /// no registration. Then nothing is drawn of a USB disk anywhere.
    func testASlotThatAnswersNoRegisteredDiskIsNoDisk() async throws {
        let answers: [(String, HTTPResponse)] = [
            ("an empty result", Stub.soap("X_GetMediaInfo", result: "")),
            ("no result", Stub.soap("X_GetMediaInfo")),
            ("refused", Stub.fault("803")),
            ("not XML", Stub.soap("X_GetMediaInfo", result: "no disk")),
            ("no mount", Stub.soap("X_GetMediaInfo", result: USBSlot.answer(mount: nil))),
            ("unmounted and unregistered", Stub.soap("X_GetMediaInfo",
                                                     result: USBSlot.answer(mount: "0", registered: nil))),
            ("an empty registration", Stub.soap("X_GetMediaInfo", result: USBSlot.answer(registered: ""))),
        ]
        for (what, response) in answers {
            let (client, _) = client(answering: response)
            let disk = try await RecorderDriver.usbDisk(of: client)
            XCTAssertNil(disk, what)
        }

        // A registered disk the recorder says is not mounted is kept, as the disk it is, and offered nowhere.
        let (client, _) = client(answering: Stub.soap("X_GetMediaInfo", result: USBSlot.answer(mount: "0")))
        let kept = try await RecorderDriver.usbDisk(of: client)
        let unplugged = try XCTUnwrap(kept)
        XCTAssertFalse(unplugged.mounted)
        XCTAssertFalse(unplugged.takesRecordings)
    }

    /// The slot is read at every attach and in every overnight run, and only silence says the recorder is gone.
    func testOnlySilenceGetsOutOfTheSlotsRead() async throws {
        let silent = RecorderClient(host: Stub.host, transport: StubTransport { _, _ in
            throw TransportError.transport("timed out")
        })
        do {
            let disk = try await RecorderDriver.usbDisk(of: silent)
            XCTFail("silence was taken for an answer: \(String(describing: disk))")
        } catch let error as RecorderError {
            XCTAssertEqual(error.failure, .silent)
        }

        let (refusing, _) = client(answering: Stub.fault("401"))
        let refused = try await RecorderDriver.usbDisk(of: refusing)
        XCTAssertNil(refused, "a model without the call")
    }

    // MARK: - one disk and another

    /// How long a screen's wait for the slot waits for a connect under way, or a check out, to attach the recorder:
    /// a connect that wakes it, each ask with its wait for the wire -- the connect's probe, the waking, the
    /// waking's last probe and the attach's describe.
    func testAWaitForTheSlotWaitsForAConnectThatWakesTheRecorderWithEachAsksWaitForTheWire() {
        XCTAssertEqual(SlotSettling.aConnect, .seconds(54))
    }

    func testADiskTakesRecordingsWhenItIsThereAndHasASize() {
        XCTAssertTrue(USBSlot.disk().takesRecordings)
        XCTAssertFalse(USBSlot.disk(mounted: false).takesRecordings)
        XCTAssertFalse(USBSlot.disk(total: 0).takesRecordings)
        XCTAssertFalse(USBSlot.disk(total: nil).takesRecordings)
        // A disk of no size has not said how full it is, and is not shown as full.
        XCTAssertNil(USBSlot.disk(total: 0).freeBytes)
        XCTAssertNil(USBSlot.disk(total: 0).totalBytes)
    }

    /// The slot is one id, and the disk behind it is taken to change. A disk is the one read before when the slot,
    /// its registration and its name are all the same, so a renamed disk counts as another.
    func testTheSameDiskIsTheSameSlotRegistrationAndName() {
        let disk = USBSlot.disk()
        XCTAssertTrue(disk.isSameDisk(as: USBSlot.disk()))
        XCTAssertTrue(disk.isSameDisk(as: USBSlot.disk(mounted: false, total: nil)), "sizes and the mount are not who")
        XCTAssertFalse(disk.isSameDisk(as: USBSlot.disk(name: "別のディスク")), "renamed")
        XCTAssertFalse(disk.isSameDisk(as: USBSlot.disk(registered: "2026-02-03T04:05:06+0900")), "another disk")
        var elsewhere = USBSlot.disk()
        elsewhere.destination = RecorderDisk.internalID
        XCTAssertFalse(disk.isSameDisk(as: elsewhere), "another slot")
        XCTAssertFalse(disk.isSameDisk(as: nil))
    }

    /// The recorder's name for a disk, or its own id where it gives none: never a name of the app's.
    func testADiskIsCalledWhatTheRecorderCallsIt() {
        XCTAssertEqual(RecorderDisk.label("HDD", named: ""), "HDD")
        XCTAssertEqual(RecorderDisk.label("USBHDD", named: nil), "USBHDD")
        XCTAssertEqual(RecorderDisk.label("USBHDD", named: "録画用ディスク"), "録画用ディスク")
    }

    /// Without a disk to name, the sentence a recorder with its own disk alone has always had, character for
    /// character; with one, the disk's label in front, a half-width space after a label that ends in a half-width
    /// letter and none after a full-width one.
    func testTheLowSpaceNoticeNamesADiskOnlyWhenToldTo() {
        XCTAssertEqual(RecorderDisk.lowSpaceBody(freeGB: 42.4, naming: nil),
                       "残り 42 GB です。古い録画を整理するか、録画モードを見直してください。")
        XCTAssertEqual(RecorderDisk.lowSpaceBody(freeGB: 42.4, naming: "HDD"),
                       "HDD の残りが 42 GB です。古い録画を整理するか、録画モードを見直してください。")
        XCTAssertEqual(RecorderDisk.lowSpaceBody(freeGB: 42.4, naming: "ＵＳＢ ＨＤＤ１"),
                       "ＵＳＢ ＨＤＤ１の残りが 42 GB です。古い録画を整理するか、録画モードを見直してください。")
        XCTAssertEqual(RecorderDisk.lowSpaceBody(freeGB: 7, naming: "100%ディスク"),
                       "100%ディスクの残りが 7 GB です。古い録画を整理するか、録画モードを見直してください。")
    }

    /// The internal disk's low-space notice, against whether it has been warned about since it last had room:
    /// warned once per fall below the line, the warning forgotten once the disk has room again, which at the
    /// line it has. The rule goes by what is free alone: a disk of no size, which is a recorder that has not
    /// said how full it is, is kept from it by what reads the free space (`RecorderDriver.storage`).
    func testTheInternalDiskIsWarnedAboutOncePerFall() {
        func notice(free: Int, warned: Bool) -> RecorderDisk.SpaceNotice {
            RecorderDisk.internalSpace(freeBytes: free, totalBytes: 2_000_000_000_000, warned: warned,
                                       warnBelowGB: 50)
        }
        // The line in the GB the recorder's own screen shows, a thousand million bytes each.
        let low = 42_000_000_000, atTheLine = 50_000_000_000, justUnder = 49_999_999_999
        XCTAssertEqual(notice(free: low, warned: false), .warn(freeGB: 42, mark: RecorderDisk.internalID))
        XCTAssertEqual(notice(free: low, warned: true), .nothing, "warned twice in one fall")
        XCTAssertEqual(notice(free: justUnder, warned: false),
                       .warn(freeGB: Double(justUnder) / 1e9, mark: RecorderDisk.internalID))
        XCTAssertEqual(notice(free: atTheLine, warned: true), .roomAgain)
        XCTAssertEqual(notice(free: atTheLine, warned: false), .nothing)
    }

    /// The internal disk's size is the one its own answer gives in the recorder's MB, which agrees with its free
    /// space and the size it is sold as, and not the bytes the free space's answer gives for it, 4000 times 1024³ on
    /// a 4 TB recorder: those only where the disk gives no size of its own. Each read of the free space after it is
    /// shown against it. The figures are a real one's.
    @MainActor
    func testTheInternalDisksSizeIsItsOwnInTheRecordersMB() async throws {
        func recorder(_ ownDisk: HTTPResponse) -> RecorderClient {
            RecorderClient(host: Stub.host, transport: StubTransport { request, _ in
                guard request.headers["SOAPACTION"]?.contains("#X_HDLnkGetRecordDestinationInfo") == true else {
                    return ownDisk
                }
                return Stub.soap("X_HDLnkGetRecordDestinationInfo", extra: "<RecordDestinationInfo>"
                    + Soap.escape("<info totalCapacity=\"4294967296000\" availableCapacity=\"167252066304\" />")
                    + "</RecordDestinationInfo>")
            })
        }
        let own = Stub.soap("X_GetMediaInfo", result: USBSlot.answer(name: "", remain: "167252", total: "4000000",
                                                                     registered: ""))
        let size = try await RecorderDriver.internalSize(of: recorder(own))
        XCTAssertEqual(size, 4_000_000_000_000, "the disk's own size, in its MB of a million bytes")
        let space = try await RecorderDriver.storage(of: recorder(own))
        XCTAssertEqual(space?.total, 4_294_967_296_000, "the free space's read asks one thing, and says its bytes")
        let facts = RecorderFacts()
        facts.learned(internalSize: size)
        facts.learned(storage: space)
        XCTAssertEqual(facts.storage?.free, 167_252_066_304)
        XCTAssertEqual(facts.storage?.total, 4_000_000_000_000, "the free space shown against the disk's own size")

        let unsaid = try await RecorderDriver.internalSize(of: recorder(Stub.fault("402")))
        XCTAssertNil(unsaid)
        facts.learned(internalSize: unsaid)
        facts.learned(storage: space)
        XCTAssertEqual(facts.storage?.total, 4_294_967_296_000, "the bytes, where the disk gives no size of its own")
    }

    /// A size is shown as its own device's screen shows it, the figures measured on each: a recorder's MB over
    /// 1000, a television's over 1024 and rounded up to a tenth; and a sum is the sum of the figures the rows show.
    func testASizeIsInTheGigabytesOfItsOwnDevice() {
        XCTAssertEqual(Gigabytes.of(megabytes: 167_252, on: .recorder), 167.252, accuracy: 1e-9)
        XCTAssertEqual(Gigabytes.of(megabytes: 498_333, on: .recorder), 498.333, accuracy: 1e-9)
        XCTAssertEqual(Gigabytes.of(bytes: 167_252_066_304, on: .recorder), 167.252066304, accuracy: 1e-9)
        XCTAssertEqual([375, 624, 991, 3011, 7633].map { Gigabytes.of(megabytes: $0, on: .tv) }, [0.4, 0.7, 1.0, 3.0, 7.5])
        XCTAssertEqual(Gigabytes.of(megabytes: 1024, on: .tv), 1.0, "a whole gigabyte is not rounded up past itself")
        XCTAssertEqual(Gigabytes.of(bytes: 3_798_388 * TVStorage.bytesPerMB, on: .tv), 3709.4)
        XCTAssertEqual(Gigabytes.of(megabytes: 1000, on: DeviceSlot(rawValue: "later")), 1.0, "counted as a recorder")

        func title(_ sizeMB: Int, on device: DeviceSlot) -> RecordedTitle {
            RecordedTitle(id: "\(device.rawValue)\(sizeMB)", title: "サンプル番組", start: Date(timeIntervalSince1970: 0),
                          durationSec: 60, broadcastingType: 0, serviceID: 0, qualityCode: 0, protected: false,
                          isNew: true, recording: false, destination: "HDD", sizeMB: sizeMB, device: device)
        }
        let mixed = [title(1000, on: .recorder), title(624, on: .tv)]
        XCTAssertEqual(Gigabytes.of(mixed), 1.7, accuracy: 1e-9)
        XCTAssertEqual(TitleGroup.group(mixed).first?.sizeGB ?? 0, 1.7, accuracy: 1e-9)
    }

    /// A total is of the sizes that are known: where no recording says its size there is none to say, and where
    /// some do, it is the sum of those.
    func testATotalIsOfTheSizesThatAreKnown() throws {
        func title(_ number: Int, _ sizeMB: Int?) -> RecordedTitle {
            RecordedTitle(id: "\(number)", title: "サンプル番組", start: Date(timeIntervalSince1970: 0),
                          durationSec: 60, broadcastingType: 0, serviceID: 0, qualityCode: 0, protected: false,
                          isNew: true, recording: false, destination: "TV", sizeMB: sizeMB, device: .tv)
        }
        let unsized = [title(1, nil), title(2, nil)]
        XCTAssertNil(Gigabytes.ofKnown(unsized))
        XCTAssertNil(Gigabytes.ofKnown([]))
        XCTAssertEqual(Gigabytes.of(unsized), 0)
        let none = try XCTUnwrap(TitleGroup.group(unsized).first)
        XCTAssertFalse(none.sizeKnown)

        let mixed = [title(1, nil), title(2, 2048), title(3, nil)]
        XCTAssertEqual(Gigabytes.ofKnown(mixed), 2.0)
        let some = try XCTUnwrap(TitleGroup.group(mixed).first)
        XCTAssertTrue(some.sizeKnown)
        XCTAssertEqual(some.sizeMB, 2048)
        XCTAssertEqual(some.sizeGB, 2.0)

        let sized = [title(1, 1024), title(2, 2048)]
        XCTAssertEqual(Gigabytes.ofKnown(sized), Gigabytes.of(sized))
        XCTAssertEqual(TitleGroup.group(sized).first?.sizeKnown, true)
    }

    // MARK: - what is offered, what is sent and what is named

    /// Nothing to choose without a USB disk that takes recordings -- none known, one not mounted, one of no size --
    /// and otherwise the internal disk first, called as the recorder calls it, then the USB disk.
    func testWhatIsOfferedIsTheInternalDiskThenAUSBDiskThatTakesRecordings() {
        XCTAssertEqual(RecorderDisk.choices(with: nil), [], "no disk known")
        XCTAssertEqual(RecorderDisk.choices(with: USBSlot.disk(mounted: false)), [], "a disk not mounted")
        XCTAssertEqual(RecorderDisk.choices(with: USBSlot.disk(total: 0)), [], "a disk of no size")

        let offered = RecorderDisk.choices(with: USBSlot.disk())
        XCTAssertEqual(offered, [RecorderDisk.internalDisk, USBSlot.disk()])
        XCTAssertEqual(offered.map { RecorderDisk.label($0.destination, named: $0.name) }, ["HDD", "録画用ディスク"])
    }

    /// A reservation on the internal disk, or on the disk offered, can be moved between what a new one is offered.
    /// One on a disk not offered -- none known in the slot, or one known there and not mounted -- can still be
    /// moved to the internal disk, or left on its own: the disk known when that is in its slot, else the slot by
    /// its id.
    func testWhatAReservationOnADiskCanBeMovedBetween() {
        let usb = USBSlot.disk()
        XCTAssertEqual(RecorderDisk.choices(keeping: "HDD", on: .recorder, with: nil), [],
                       "a choice in a home with no USB disk")
        XCTAssertEqual(RecorderDisk.choices(keeping: "HDD", on: .recorder, with: usb), [RecorderDisk.internalDisk, usb])
        XCTAssertEqual(RecorderDisk.choices(keeping: "USBHDD", on: .recorder, with: usb),
                       [RecorderDisk.internalDisk, usb])

        let gone = RecorderDisk.choices(keeping: "USBHDD", on: .recorder, with: nil)
        XCTAssertEqual(gone.map(\.destination), ["HDD", "USBHDD"], "no move off a disk that has gone")
        XCTAssertEqual(gone.map { RecorderDisk.label($0.destination, named: $0.name) }, ["HDD", "USBHDD"])

        let unplugged = USBSlot.disk(mounted: false)
        XCTAssertEqual(RecorderDisk.choices(keeping: "USBHDD", on: .recorder, with: unplugged),
                       [RecorderDisk.internalDisk, unplugged], "no move off a disk not mounted")
    }

    /// A television's reservation is offered no disk, with a USB disk that takes recordings known: not as listed,
    /// carrying no disk, nor as it waits, carrying the internal disk's id, nor with the slot's id.
    func testATelevisionsReservationIsOfferedNoDisk() {
        let usb = USBSlot.disk()
        XCTAssertEqual(RecorderDisk.choices(keeping: "", on: .tv, with: usb), [], "a television's listed reservation")
        XCTAssertEqual(RecorderDisk.choices(keeping: "HDD", on: .tv, with: usb), [], "what waits for a television")
        XCTAssertEqual(RecorderDisk.choices(keeping: "USBHDD", on: .tv, with: usb), [],
                       "a television's row with the slot's id")
    }

    /// What may be sent of a disk chosen on a screen: the internal disk whatever is known of the slot, the USB disk
    /// only while it takes recordings, and an id never offered never.
    func testOnlyWhatIsOfferedIsSent() {
        XCTAssertTrue(RecorderDisk.offers("HDD", with: nil), "the internal disk with no USB disk known")
        XCTAssertTrue(RecorderDisk.offers("HDD", with: USBSlot.disk()))
        XCTAssertTrue(RecorderDisk.offers("USBHDD", with: USBSlot.disk()))
        XCTAssertFalse(RecorderDisk.offers("USBHDD", with: nil), "no disk known")
        XCTAssertFalse(RecorderDisk.offers("USBHDD", with: USBSlot.disk(mounted: false)), "a disk not mounted")
        XCTAssertFalse(RecorderDisk.offers("USBHDD", with: USBSlot.disk(total: 0)), "a disk of no size")
        XCTAssertFalse(RecorderDisk.offers("BD", with: USBSlot.disk()), "an id never offered")
    }

    /// Only a recorder's row off the internal disk has its disk named: never a television's, whether it carries no
    /// disk as its listed reservations do, the internal disk's id as what waits for it does, or the slot's. A row
    /// on the slot is named after the disk known there, or by the slot's id with none known.
    func testARowsDiskIsNamedOnlyForTheRecorderOffItsOwnDisk() {
        let usb = USBSlot.disk()
        XCTAssertNil(RecorderDisk.shown("", on: .tv, usb: usb), "a television's listed reservation")
        XCTAssertNil(RecorderDisk.shown("HDD", on: .tv, usb: usb), "what waits for a television")
        XCTAssertNil(RecorderDisk.shown("USBHDD", on: .tv, usb: usb), "a television's row with the slot's id")
        XCTAssertNil(RecorderDisk.shown("HDD", on: .recorder, usb: usb), "the recorder's own disk")
        XCTAssertNil(RecorderDisk.shown("HDD", on: .recorder, usb: nil), "the recorder's own disk, no USB disk")
        XCTAssertEqual(RecorderDisk.shown("USBHDD", on: .recorder, usb: usb), "録画用ディスク")
        XCTAssertEqual(RecorderDisk.shown("USBHDD", on: .recorder, usb: nil), "USBHDD", "no disk known")
    }

    /// A disk picked and no longer offered as it is sent is named as it is known now -- by its name while the
    /// slot's disk is known, not mounted, by the slot's id once it has gone -- and the reader is asked for
    /// another. Pinned as written, for the review of the wording.
    func testADiskNoLongerOfferedIsNamedAndAnotherAskedFor() {
        XCTAssertEqual(RecorderDisk.chooseAnother(than: "USBHDD", usb: USBSlot.disk(mounted: false)),
                       "録画用ディスクはいま使えません。別の録画先を選んでください。")
        XCTAssertEqual(RecorderDisk.chooseAnother(than: "USBHDD", usb: nil),
                       "USBHDD はいま使えません。別の録画先を選んでください。", "no disk known")
    }

    /// The recorder turning down a request to the USB disk is said as the disk and what to do, the code kept;
    /// to the internal disk it is said as it always was, character for character, and so is a refusal that
    /// names a cause of its own, and anything that is no refusal.
    func testARefusalOfTheUSBDiskSaysWhichDiskAndWhatToDo() {
        func fault(_ code: String, _ action: String = "X_CreateRecordSchedule") -> RecorderError {
            .soap(action: action, status: 500, code: code, body: "")
        }
        let usb = USBSlot.disk()
        XCTAssertEqual(RecorderDisk.turnedDown(fault("402"), sentTo: "USBHDD", usb: usb),
                       "レコーダーが録画用ディスクへの予約を受け付けませんでした。別の録画先を選んでください"
                           + " (402: X_CreateRecordSchedule)")
        XCTAssertEqual(RecorderDisk.turnedDown(fault("701", "X_UpdateRecordSchedule"), sentTo: "USBHDD", usb: nil),
                       "レコーダーがエラーを返しました (701: X_UpdateRecordSchedule, HTTP 500)", "no disk known")
        XCTAssertEqual(RecorderDisk.turnedDown(fault("402"), sentTo: "HDD", usb: usb),
                       "レコーダーがこの要求を受け付けませんでした (402: X_CreateRecordSchedule)", "the internal disk")
        XCTAssertEqual(RecorderDisk.turnedDown(fault("831"), sentTo: "USBHDD", usb: usb), fault("831").explanation,
                       "a channel the recorder cannot receive")
        for other in [fault("880"), fault("804"), RecorderError.transport("timed out"),
                      .busy(action: "X_CreateRecordSchedule")] {
            XCTAssertEqual(RecorderDisk.turnedDown(other, sentTo: "USBHDD", usb: usb), other.explanation, "\(other)")
        }
    }

    /// Which refusals the disk could be behind, for a sheet's sentence and a waiting row's alike: any code the
    /// recorder turns a request down with, named after the disk, but those that name a cause of their own -- 831,
    /// a channel it cannot receive; 501 and 701, no such item; 804, an id no longer the reservation's -- which
    /// keep the recorder's own sentence, as the internal disk's refusals and anything that is no refusal do. A
    /// waiting row is told to be reserved again elsewhere, its disk unnamed: its row names it.
    func testOnlyARefusalTheDiskCouldBeBehindNamesTheDisk() {
        func fault(_ code: String, _ action: String = "X_CreateRecordSchedule") -> RecorderError {
            .soap(action: action, status: 500, code: code, body: "")
        }
        let usb = USBSlot.disk()
        XCTAssertEqual(RecorderDisk.turnedDown(fault("402"), sentTo: "USBHDD", usb: usb),
                       "レコーダーが録画用ディスクへの予約を受け付けませんでした。別の録画先を選んでください"
                           + " (402: X_CreateRecordSchedule)")
        XCTAssertEqual(RecorderDisk.turnedDown(fault("402", "X_UpdateRecordSchedule"), sentTo: "USBHDD", usb: nil),
                       "レコーダーが USBHDD への予約を受け付けませんでした。別の録画先を選んでください"
                           + " (402: X_UpdateRecordSchedule)", "no disk known")
        XCTAssertEqual(RecorderDisk.turnedDown(fault("402"), sentTo: "USBHDD", usb: USBSlot.disk(name: "USB録画用")),
                       "レコーダーが USB録画用への予約を受け付けませんでした。別の録画先を選んでください"
                           + " (402: X_CreateRecordSchedule)", "a name that begins with a half-width letter")
        XCTAssertEqual(RecorderDisk.turnedDown(fault("402"), sentTo: "USBHDD", usb: USBSlot.disk(name: "ＵＳＢ ＨＤＤ１")),
                       "レコーダーがＵＳＢ ＨＤＤ１への予約を受け付けませんでした。別の録画先を選んでください"
                           + " (402: X_CreateRecordSchedule)", "a full-width name")
        XCTAssertEqual(RecorderDisk.waitingRowTurnedDown(fault("402"), sentTo: "USBHDD"),
                       "レコーダーがこの録画先への予約を受け付けませんでした。この予約を消して、別の録画先で予約し直してください"
                           + " (402: X_CreateRecordSchedule)")

        for code in ["831", "401", "501", "701", "804"] {
            let error = fault(code)
            XCTAssertEqual(RecorderDisk.turnedDown(error, sentTo: "USBHDD", usb: usb), error.explanation, code)
            XCTAssertEqual(RecorderDisk.waitingRowTurnedDown(error, sentTo: "USBHDD"), error.explanation,
                           "a waiting row, \(code)")
        }

        let plain = fault("402").explanation
        XCTAssertEqual(RecorderDisk.turnedDown(fault("402"), sentTo: "HDD", usb: usb), plain, "the internal disk")
        XCTAssertEqual(RecorderDisk.waitingRowTurnedDown(fault("402"), sentTo: "HDD"), plain,
                       "a waiting row on the internal disk")

        let noCode = RecorderError.soap(action: "X_CreateRecordSchedule", status: 500, code: nil, body: "")
        for other in [fault("880"), noCode, RecorderError.transport("timed out"),
                      .busy(action: "X_CreateRecordSchedule")] {
            XCTAssertEqual(RecorderDisk.turnedDown(other, sentTo: "USBHDD", usb: usb), other.explanation, "\(other)")
            XCTAssertEqual(RecorderDisk.waitingRowTurnedDown(other, sentTo: "USBHDD"), other.explanation,
                           "a waiting row, \(other)")
        }
    }

    /// A move to a disk no longer offered, from a sheet with no other disk left to offer, says the disk cannot be
    /// had and where the reservation stays, each disk named as the sheet names it. Pinned as written, for the
    /// review of the wording.
    func testAMoveWithNothingElseToOfferSaysWhereTheReservationStays() {
        XCTAssertEqual(RecorderDisk.stays(on: "HDD", notMovedTo: "USBHDD", usb: nil),
                       "USBHDD はいま使えません。録画先は HDD のままです。", "no disk known")
        XCTAssertEqual(RecorderDisk.stays(on: "HDD", notMovedTo: "USBHDD", usb: USBSlot.disk(mounted: false)),
                       "録画用ディスクはいま使えません。録画先は HDD のままです。")
        XCTAssertEqual(RecorderDisk.stays(on: "USBHDD", notMovedTo: "BD", usb: USBSlot.disk(mounted: false)),
                       "BD はいま使えません。録画先は録画用ディスクのままです。", "its own disk named after the disk known")
    }

    // MARK: - the recordings of one disk

    private static func titleItem(_ id: String, on destination: String?) -> String {
        "<item id=\"\(id)\"><title>t</title><scheduledStartDateTime>2026-09-13T21:00:00+0900</scheduledStartDateTime>"
            + "<scheduledDuration>60</scheduledDuration>"
            + (destination.map { "<recordDestinationID>\($0)</recordDestinationID>" } ?? "") + "</item>"
    }

    /// A recorder that answers every criteria with every disk's rows, as one does with a criteria it does not
    /// know: two pages of two, the first all the internal disk's, the second one of each. Stops answering after
    /// a few requests, so that paging that never moves on fails rather than waits.
    private static func mixedPages() -> StubTransport {
        let first = "<xsrs>" + titleItem("0x1", on: "HDD") + titleItem("0x2", on: nil) + "</xsrs>"
        let second = "<xsrs>" + titleItem("0x3", on: "USBHDD") + titleItem("0x4", on: "HDD") + "</xsrs>"
        return StubTransport { request, index in
            guard index < 4 else { throw TransportError.transport("asked too often") }
            let body = String(decoding: request.body ?? Data(), as: UTF8.self)
            let page = body.contains("<StartingIndex>0</StartingIndex>") ? first : second
            return Stub.soap("X_GetTitleList", result: page, totalMatches: 4)
        }
    }

    /// A disk's list keeps the rows that say they are on it, read through every page by the page's own count; a
    /// row that names no disk is the internal disk's. With no disk named every row is kept, as it always was,
    /// whatever disk the rows say they are on.
    func testTheSlotsListKeepsOnlyTheSlotsRows() async throws {
        let usb = try await RecorderClient(host: Stub.host, transport: Self.mixedPages())
            .allTitles(pageSize: 2, on: RecorderDisk.usbID)
        XCTAssertEqual(usb.map(\.id), ["0x3"])

        let own = try await RecorderClient(host: Stub.host, transport: Self.mixedPages())
            .allTitles(pageSize: 2, on: RecorderDisk.internalID)
        XCTAssertEqual(own.map(\.id), ["0x1", "0x2", "0x4"])

        let every = try await RecorderClient(host: Stub.host, transport: Self.mixedPages()).allTitles(pageSize: 2)
        XCTAssertEqual(every.map(\.id), ["0x1", "0x2", "0x3", "0x4"], "a list with no disk named was narrowed")
    }

    /// The USB disk's recordings are asked for by its id, quoted with no spaces as the official client asks;
    /// the internal disk's with no criteria, as before.
    func testTheUSBDisksRecordingsAreAskedForByItsID() async throws {
        let transport = Self.mixedPages()
        let client = RecorderClient(host: Stub.host, transport: transport)
        _ = try await client.titles(count: 2, startingAt: 2, on: RecorderDisk.usbID)
        _ = try await client.titles(count: 2)

        let bodies = await transport.bodies
        XCTAssertTrue(bodies[0].contains("<SearchCriteria>recordDestinationID=&quot;USBHDD&quot;</SearchCriteria>"),
                      bodies[0])
        XCTAssertTrue(bodies[0].contains("<StartingIndex>2</StartingIndex>"), bodies[0])
        XCTAssertTrue(bodies[1].contains("<SearchCriteria></SearchCriteria>"), bodies[1])
    }

    // MARK: - the attach

    /// A recorder that describes itself as the recorder of the vectors does, under that one's UDN or the one it is
    /// given, answers the slot as it is told, and refuses everything else an attach reads, which the attach does
    /// without. What it answers the slot, and which recorder it says it is, can be changed between two attaches, as
    /// a disk put in or taken out, or another recorder at the address, would change them. It counts the slot's
    /// reads, and can hold them, once it has let a number through, until the test lets them go: a read held is
    /// counted as it arrives, and answered as the slot is by the time it goes.
    private actor SlotRecorder: HTTPTransport {
        enum Slot { case answer(HTTPResponse), silence }
        private var slot: Slot
        private var description = ""
        private(set) var slotReads = 0
        private var throughBeforeHolding: Int?
        private var held: [CheckedContinuation<Void, Never>] = []
        /// The answer the slot gives once so many more reads have been answered as it is now (`answer(_:after:)`).
        private var next: (after: Int, slot: Slot)?

        init(_ slot: Slot, udn: String = RecorderDiskTests.vectorUDN) {
            self.slot = slot
            description = Self.describing(udn)
        }

        private static func describing(_ udn: String) -> String {
            ((try? Vectors.load("description.json"))?.string("description_xml") ?? "")
                .replacingOccurrences(of: RecorderDiskTests.vectorUDN, with: udn)
        }

        func answer(_ slot: Slot) { self.slot = slot }
        /// Answers `slot` from the read after the next `reads`, which are answered as now.
        func answer(_ slot: Slot, after reads: Int) { next = (reads, slot) }
        func become(udn: String) { description = Self.describing(udn) }
        func holdSlotReads(after count: Int) { throughBeforeHolding = count }

        func letGo() {
            throughBeforeHolding = nil
            for read in held { read.resume() }
            held = []
        }

        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            if request.url.lastPathComponent == "description.xml" {
                return HTTPResponse(statusCode: 200, body: Data(description.utf8))
            }
            guard request.headers["SOAPACTION"]?.contains("#X_GetMediaInfo") == true else {
                return HTTPResponse(statusCode: 500)
            }
            slotReads += 1
            if let through = throughBeforeHolding {
                if through > 0 {
                    throughBeforeHolding = through - 1
                } else {
                    await withCheckedContinuation { held.append($0) }
                }
            }
            if let (left, then) = next {
                if left > 0 {
                    next = (left - 1, then)
                } else {
                    (slot, next) = (then, nil)
                }
            }
            switch slot {
            case .answer(let response): return response
            case .silence: throw TransportError.transport("The request timed out.")
            }
        }
    }

    /// The UDN of the recorder of the vectors, all zeroes, and another recorder's: Sony's OUI and the rest zeroed,
    /// as everywhere in this repository, with a last digit of its own.
    nonisolated static let vectorUDN = "uuid:00000000-0000-0000-0000-000000000000"
    nonisolated static let anotherUDN = "uuid:00000000-0000-0000-0000-f84e17000002"

    private func connected(to slot: SlotRecorder.Slot) async -> (DeviceLink, LinkWorld) {
        await connected(to: SlotRecorder(slot))
    }

    private func connected(to recorder: SlotRecorder,
                           in world: LinkWorld = LinkWorld()) async -> (DeviceLink, LinkWorld) {
        world.devices[Stub.host] = recorder
        let link = DeviceLink(host: Stub.host, session: SessionState(),
                              driver: RecorderDriver(holdingTheQueueWith: "held", wakingLimit: 0.05,
                                                     wakingInterval: .milliseconds(10), busyRetryDelay: 0...0),
                              environment: world.environment)
        link.owner = world
        await link.connect()
        return (link, world)
    }

    /// The attach reads the slot and keeps what it found. A refusal is no disk and does not fail the attach;
    /// silence does, as it does anywhere.
    func testTheAttachReadsTheSlotAndOnlySilenceFailsIt() async {
        let (link, world) = await connected(to: .answer(Stub.soap("X_GetMediaInfo", result: USBSlot.answer())))
        XCTAssertTrue(link.session.connected)
        XCTAssertEqual(link.facts.usbDisk, USBSlot.disk())
        XCTAssertEqual(link.session.timesAttached, 1)

        let (refused, refusedWorld) = await connected(to: .answer(Stub.fault("803")))
        XCTAssertTrue(refused.session.connected)
        XCTAssertNil(refused.facts.usbDisk)
        XCTAssertEqual(refused.session.timesAttached, 1, "a slot refused failed the attach")
        XCTAssertNil(refusedWorld.problem)
        XCTAssertNil(world.problem)

        let (silent, _) = await connected(to: .silence)
        XCTAssertFalse(silent.session.connected)
        XCTAssertTrue(silent.session.unreachable)
        XCTAssertEqual(silent.session.timesAttached, 0)
    }

    /// What waits is sent before the slot is read, so that a slot slow to answer, or silent, does not hold back a
    /// reservation: with a disk in the slot and with silence there alike.
    func testWhatWaitsIsSentBeforeTheSlotIsRead() async {
        let slots: [(String, SlotRecorder.Slot)] = [
            ("a disk", .answer(Stub.soap("X_GetMediaInfo", result: USBSlot.answer()))),
            ("silence", .silence),
        ]
        for (what, slot) in slots {
            let recorder = SlotRecorder(slot)
            let world = LinkWorld()
            var slotReadsWhenSent: [Int] = []
            world.onSendWhatWaits = { slotReadsWhenSent.append(await recorder.slotReads) }

            _ = await connected(to: recorder, in: world)

            XCTAssertEqual(slotReadsWhenSent, [0], "what waits was not sent first, or not at all: \(what)")
            let reads = await recorder.slotReads
            XCTAssertEqual(reads, 1, what)
        }
    }

    /// Each attach reads the slot afresh: another disk put in it is the one known after the next attach, and so is
    /// the first disk put back, a disk answered being taken at once. What one answer of none leaves is below.
    func testEveryAttachReadsTheSlotAfresh() async {
        let first = Stub.soap("X_GetMediaInfo", result: USBSlot.answer())
        let recorder = SlotRecorder(.answer(first))
        let (link, _) = await connected(to: recorder)
        XCTAssertEqual(link.facts.usbDisk, USBSlot.disk())

        await recorder.answer(.answer(Stub.soap("X_GetMediaInfo",
                                                result: USBSlot.answer(registered: "2026-02-03T04:05:06+0900"))))
        await link.connect()
        XCTAssertEqual(link.facts.usbDisk, USBSlot.disk(registered: "2026-02-03T04:05:06+0900"),
                       "the disk read before was kept")

        await recorder.answer(.answer(first))
        await link.connect()
        XCTAssertEqual(link.facts.usbDisk, USBSlot.disk())
        XCTAssertTrue(link.session.connected)
    }

    // MARK: - the slot right after a waking

    /// What the slot answered right after a waking, with a disk registered and connected: a disk with no name and
    /// no registration, not mounted and of no size, which is to say none.
    static let wakingAnswer = Stub.soap("X_GetMediaInfo", result: USBSlot.answerAfterAWaking)

    /// Waits for a read left for later to be over, half a minute at most, which a machine that stands still for
    /// seconds does not use up.
    private func untilOver(_ read: Task<Void, Never>, within seconds: TimeInterval = 30) async {
        let over = expectation(description: "the read left for later is over")
        Task {
            await read.value
            over.fulfill()
        }
        await fulfillment(of: [over], timeout: seconds)
    }

    /// A link whose recorder answered the slot with a disk at one attach and with `none` at the next, so that the
    /// slot is left to be read again after `delay`; with the recorder and the world, which the link's owner is.
    /// `holding` has the recorder hold that read when it comes, until the test lets it go.
    private func waitingToReadAgain(after delay: Duration, cache: GuideStore? = nil,
                                    none: HTTPResponse = wakingAnswer, holding: Bool = false) async
        -> (link: DeviceLink, recorder: SlotRecorder, world: LinkWorld) {
        let recorder = SlotRecorder(.answer(Stub.soap("X_GetMediaInfo", result: USBSlot.answer())))
        let world = LinkWorld()
        world.slotReadAgainAfter = delay
        world.cache = cache
        let (link, _) = await connected(to: recorder, in: world)
        await recorder.answer(.answer(none))
        if holding { await recorder.holdSlotReads(after: 1) }
        await link.connect()
        return (link, recorder, world)
    }

    /// A disk known outlasts one answer of none -- as the slot answers right after a waking, and a refusal too --
    /// and is kept, in the session as it was read and with the cache, while the slot is left to be read again.
    /// Read again and answering none once more, the disk goes, from the session and from the cache, and the
    /// recorder is still connected.
    func testAKnownDiskOutlastsOneAnswerOfNoneAndGoesWhenReadAgainFindsNone() async throws {
        let nones: [(String, HTTPResponse)] = [("as right after a waking", Self.wakingAnswer),
                                               ("refused", Stub.fault("803"))]
        for (what, none) in nones {
            let cache = try temporaryStore()
            let (link, recorder, world) = await waitingToReadAgain(after: .milliseconds(1), cache: cache, none: none,
                                                                   holding: true)
            XCTAssertEqual(link.facts.usbDisk, USBSlot.disk(), "let go of on one answer of none: \(what)")
            expectEqual(try await cache.knownUSBDisk(), USBSlot.disk(), what)
            let later = try XCTUnwrap(link.readLeftForLater, "the slot was not left to be read again: \(what)")

            await recorder.letGo()
            await untilOver(later)
            XCTAssertNil(link.facts.usbDisk, "kept after the slot answered none twice: \(what)")
            expectNil(try await cache.knownUSBDisk(), what)
            expectEqual(await recorder.slotReads, 3, what)
            XCTAssertTrue(link.session.connected, what)
            XCTAssertNil(world.problem, what)
        }
    }

    /// Read again and answering the disk, the disk is taken as it answers now, in the session and in the cache.
    func testAKnownDiskIsTakenAsItAnswersWhenReadAgainFindsIt() async throws {
        let cache = try temporaryStore()
        let (link, recorder, _) = await waitingToReadAgain(after: .milliseconds(1), cache: cache, holding: true)
        let later = try XCTUnwrap(link.readLeftForLater)

        await recorder.answer(.answer(Stub.soap("X_GetMediaInfo", result: USBSlot.answer(remain: "100000"))))
        await recorder.letGo()
        await untilOver(later)

        var fuller = USBSlot.disk()
        fuller.freeMB = 100_000
        XCTAssertEqual(link.facts.usbDisk, fuller, "the read again was not taken")
        expectEqual(try await cache.knownUSBDisk(), fuller)
    }

    /// Silence on the read again changes nothing: the disk known stays, in the session and in the cache, and the
    /// recorder is neither lost nor said to be.
    func testSilenceOnTheReadAgainChangesNothing() async throws {
        let cache = try temporaryStore()
        let (link, recorder, world) = await waitingToReadAgain(after: .milliseconds(1), cache: cache,
                                                               holding: true)
        let later = try XCTUnwrap(link.readLeftForLater)

        await recorder.answer(.silence)
        await recorder.letGo()
        await untilOver(later)

        XCTAssertEqual(link.facts.usbDisk, USBSlot.disk(), "silence was taken for no disk")
        expectEqual(try await cache.knownUSBDisk(), USBSlot.disk())
        XCTAssertTrue(link.session.connected)
        XCTAssertFalse(link.session.unreachable)
        XCTAssertNil(world.problem)
    }

    /// A recorder busy with another client's request on the read again -- a 503 to it and to both tries the client
    /// makes after it -- has said no more of the slot than silence: the disk known stays, in the session and in the
    /// cache. A refusal is an answer, and lets it go (above).
    func testABusyRecorderOnTheReadAgainChangesNothing() async throws {
        let cache = try temporaryStore()
        let (link, recorder, world) = await waitingToReadAgain(after: .milliseconds(1), cache: cache,
                                                               holding: true)
        let later = try XCTUnwrap(link.readLeftForLater)

        await recorder.answer(.answer(HTTPResponse(statusCode: 503)))
        await recorder.letGo()
        await untilOver(later)

        XCTAssertEqual(link.facts.usbDisk, USBSlot.disk(), "a busy recorder was taken for no disk")
        expectEqual(try await cache.knownUSBDisk(), USBSlot.disk())
        expectEqual(await recorder.slotReads, 5, "the read again was not made, or not sent again while busy")
        XCTAssertTrue(link.session.connected)
        XCTAssertNil(world.problem)
    }

    /// Waits for the recorder to have been asked the slot `count` times, half a minute at most, which a machine
    /// that stands still for seconds does not use up.
    private func untilTheSlotIsAsked(_ count: Int, by recorder: SlotRecorder) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while await recorder.slotReads < count {
            guard ContinuousClock.now < deadline else {
                return XCTFail("the slot was asked fewer than \(count) times")
            }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    /// An answer to the read again that comes back once the link asks through another client is left, though the
    /// read was not ended: a connect under way has made that client and has not read the slot yet, and its own
    /// read is the newer.
    func testAnAnswerThatComesBackOnceTheLinkAsksThroughAnotherClientIsLeft() async throws {
        let (link, recorder, world) = await waitingToReadAgain(after: .milliseconds(1), holding: true)
        let later = try XCTUnwrap(link.readLeftForLater)
        try await untilTheSlotIsAsked(3, by: recorder)
        let before = link.client
        var sent = false
        var knownMeanwhile: RecorderDisk?
        world.onSendWhatWaits = {
            sent = true
            XCTAssertFalse(later.isCancelled, "the connect ended the read before reading the slot")
            XCTAssertFalse(link.client === before, "the connect asks through the client of the read")
            await recorder.letGo()
            await later.value
            knownMeanwhile = link.facts.usbDisk
        }

        await link.connect()

        world.onSendWhatWaits = nil
        XCTAssertTrue(sent, "the connect never sent what waits")
        XCTAssertEqual(knownMeanwhile, USBSlot.disk(), "an answer to the client before was taken")
    }

    /// The app leaving ends the read left for later, and a return that makes no attach -- inside the minute after
    /// the recorder last answered -- leaves it for later again, so that a disk gone from the slot is not kept for as
    /// long as the reader comes and goes. Made then and answered none, it lets the disk go.
    func testAReturnWithNoAttachLeavesTheReadForLaterAgain() async throws {
        let cache = try temporaryStore()
        let (link, recorder, _) = await waitingToReadAgain(after: .milliseconds(1), cache: cache, holding: true)
        let left = try XCTUnwrap(link.readLeftForLater)

        link.setTheReadLeftForLaterAside()
        XCTAssertTrue(left.isCancelled, "the leaving did not end the read")
        XCTAssertNil(link.readLeftForLater)
        await recorder.letGo()
        await untilOver(left)
        XCTAssertEqual(link.facts.usbDisk, USBSlot.disk(), "the read the leaving ended was taken")

        let attached = link.session.timesAttached
        await link.returned(wasAway: true, busy: false)
        XCTAssertEqual(link.session.timesAttached, attached, "the return attached")
        let again = try XCTUnwrap(link.readLeftForLater, "the return left nothing for later")
        await untilOver(again)
        XCTAssertNil(link.facts.usbDisk, "the read left for later again did not settle the disk")
        expectNil(try await cache.knownUSBDisk())
        XCTAssertTrue(link.session.connected)
    }

    /// The read left for later goes with the device: when the device is let go of, and when another recorder
    /// describes itself at the address, though that attach gets no further than the description. Nor is a
    /// recorder given up on since asked: that stands until the network changes or the reader asks.
    func testTheReadLeftForLaterGoesWithTheDevice() async throws {
        let (forgotten, forgottenRecorder, _) = await waitingToReadAgain(after: .seconds(60))
        let forgottenRead = try XCTUnwrap(forgotten.readLeftForLater)
        forgotten.forgetTheDevice()
        XCTAssertTrue(forgottenRead.isCancelled, "the device let go of")
        await untilOver(forgottenRead)
        expectEqual(await forgottenRecorder.slotReads, 2)

        let (replaced, replacing, _) = await waitingToReadAgain(after: .seconds(60))
        let replacedRead = try XCTUnwrap(replaced.readLeftForLater)
        await replacing.become(udn: Self.anotherUDN)
        await replacing.answer(.silence)
        await replaced.connect()
        XCTAssertTrue(replacedRead.isCancelled, "another recorder")
        await untilOver(replacedRead)

        // Long enough for the test to give the recorder up first.
        let (lost, lostRecorder, _) = await waitingToReadAgain(after: .milliseconds(300))
        let lostRead = try XCTUnwrap(lost.readLeftForLater)
        lost.lost()
        await untilOver(lostRead)
        expectEqual(await lostRecorder.slotReads, 2, "a recorder given up on was asked")
    }

    /// While the read left for later waits, neither the link nor its driver is kept alive for it: a link let go of
    /// goes, its driver with it.
    func testTheReadLeftForLaterKeepsNeitherTheLinkNorItsDriver() async throws {
        var waiting: (link: DeviceLink, recorder: SlotRecorder, world: LinkWorld)?
            = await waitingToReadAgain(after: .seconds(60))
        weak let link = waiting?.link
        weak let driver = waiting?.link.driver as? RecorderDriver
        let later = try XCTUnwrap(link?.readLeftForLater)
        XCTAssertNotNil(driver)

        waiting = nil

        expectTrue(await eventually { link == nil && driver == nil }, "the read left for later keeps the link")
        later.cancel()
        await untilOver(later)
    }

    /// With no disk known, an answer of none is all there is: nothing is left for later, and the slot is asked
    /// once an attach and no more.
    func testNothingIsLeftForLaterWithNoDiskKnown() async throws {
        let world = LinkWorld()
        world.slotReadAgainAfter = .seconds(60)
        world.cache = try temporaryStore()
        let recorder = SlotRecorder(.answer(Self.wakingAnswer))
        let (link, _) = await connected(to: recorder, in: world)
        await link.connect()

        XCTAssertNil(link.facts.usbDisk)
        XCTAssertNil(link.readLeftForLater, "the slot was left to be read again with no disk known")
        expectEqual(await recorder.slotReads, 2)
    }

    /// The disk known is kept with the cache for the next launch, whose first attach -- usually a waking one --
    /// then has a disk to keep through the slot's answer of none, as it was read. Another recorder taking the cache
    /// over takes it out of the cache and out of the session, and nothing is left for later.
    func testADiskKnownAtAnEarlierLaunchOutlastsTheFirstAnswerOfNoneAndGoesWithTheCache() async throws {
        let cache = try temporaryStore()
        let earlier = LinkWorld()
        earlier.cache = cache
        let (_, earlierWorld) = await connected(to: SlotRecorder(.answer(Stub.soap("X_GetMediaInfo",
                                                                                   result: USBSlot.answer()))),
                                                in: earlier)
        expectEqual(try await cache.knownUSBDisk(), USBSlot.disk())
        _ = earlierWorld

        let world = LinkWorld()
        world.slotReadAgainAfter = .seconds(60)
        world.cache = cache
        let recorder = SlotRecorder(.answer(Self.wakingAnswer))
        let (link, _) = await connected(to: recorder, in: world)
        XCTAssertEqual(link.facts.usbDisk, USBSlot.disk(), "the disk kept with the cache was not taken up")
        let later = try XCTUnwrap(link.readLeftForLater)

        await recorder.become(udn: Self.anotherUDN)
        await link.connect()
        XCTAssertTrue(later.isCancelled)
        XCTAssertNil(link.facts.usbDisk)
        expectNil(try await cache.knownUSBDisk(), "the last recorder's disk was kept for another")
        XCTAssertNil(link.readLeftForLater)
    }

    /// A disk known in memory goes when the cache is made over to another recorder, though the session did not
    /// know the last one for another: it had not said which recorder it was, and the cache took it for its own.
    func testADiskKnownGoesWhenTheCacheIsMadeOver() async throws {
        let cache = try temporaryStore()
        let owner = LinkWorld()
        owner.cache = cache
        let (_, ownerWorld) = await connected(to: SlotRecorder(.answer(Self.wakingAnswer)), in: owner)
        expectEqual(try await cache.owner(), Self.vectorUDN)
        _ = ownerWorld

        let world = LinkWorld()
        world.slotReadAgainAfter = .seconds(60)
        world.cache = cache
        let recorder = SlotRecorder(.answer(Stub.soap("X_GetMediaInfo", result: USBSlot.answer())), udn: "")
        let (link, _) = await connected(to: recorder, in: world)
        XCTAssertEqual(link.facts.usbDisk, USBSlot.disk())

        await recorder.become(udn: Self.anotherUDN)
        await recorder.answer(.answer(Self.wakingAnswer))
        await link.connect()
        XCTAssertEqual(world.count("another device"), 0, "the session knew the last recorder for another")
        XCTAssertNil(link.facts.usbDisk, "the disk known stayed through the cache made over")
        XCTAssertNil(link.readLeftForLater)
    }

    // MARK: - the slot settled before something that names it is sent

    private func recorderDriver(of link: DeviceLink) throws -> RecorderDriver {
        try XCTUnwrap(link.driver as? RecorderDriver)
    }

    /// While the disk known is kept through an answer of none, the slot is settled before something that names it
    /// is sent: read, and read again while it answers none. A disk answered on a later read is taken as it answers,
    /// in the session and with the cache, and the read left for later is ended, under a line of its own.
    func testTheSettlingTakesADiskAnsweredOnALaterReadAndEndsTheReadLeftForLater() async throws {
        let cache = try temporaryStore()
        let (link, recorder, world) = await waitingToReadAgain(after: .seconds(60), cache: cache)
        let later = try XCTUnwrap(link.readLeftForLater)
        let before = await recorder.slotReads
        await recorder.answer(.answer(Stub.soap("X_GetMediaInfo", result: USBSlot.answer(remain: "100000"))), after: 1)

        let settled = try await recorderDriver(of: link).settleTheSlot(for: RecorderDisk.usbID)

        var fuller = USBSlot.disk()
        fuller.freeMB = 100_000
        XCTAssertEqual(settled, .answered(fuller))
        expectEqual(await recorder.slotReads - before, 2, "not read again after an answer of none, or past the disk")
        XCTAssertEqual(link.facts.usbDisk, fuller, "the disk answered was not taken")
        expectEqual(try await cache.knownUSBDisk(), fuller)
        XCTAssertNil(link.readLeftForLater, "the read left for later was not ended")
        XCTAssertTrue(later.isCancelled)
        XCTAssertEqual(world.begun.last, RecorderDriver.settlingLine)
        XCTAssertNil(world.line)
        XCTAssertFalse(link.facts.settlingTheSlot)
    }

    /// None throughout: the slot is read once and again every interval of the settling, six times in all, under a
    /// line of its own, and the disk known and the read left for later stay as they were, in the session and with
    /// the cache. The recorder is still connected, and nothing is said.
    func testTheSettlingLeavesTheDiskAndTheReadAsTheyWereOnNoneThroughout() async throws {
        let cache = try temporaryStore()
        let (link, recorder, world) = await waitingToReadAgain(after: .seconds(60), cache: cache)
        let later = try XCTUnwrap(link.readLeftForLater)
        let driver = try recorderDriver(of: link)
        let before = await recorder.slotReads
        await recorder.holdSlotReads(after: 0)

        let settling = Task { await driver.settleTheSlot(for: RecorderDisk.usbID) }
        try await untilTheSlotIsAsked(before + 1, by: recorder)
        XCTAssertTrue(link.facts.settlingTheSlot)
        XCTAssertEqual(world.line, RecorderDriver.settlingLine)
        await recorder.letGo()
        let settled = await settling.value

        XCTAssertEqual(settled, .noDisk)
        expectEqual(await recorder.slotReads - before, 6)
        XCTAssertEqual(link.facts.usbDisk, USBSlot.disk(), "the disk known was let go of")
        expectEqual(try await cache.knownUSBDisk(), USBSlot.disk())
        XCTAssertEqual(link.readLeftForLater, later, "the read left for later was not left as it was")
        XCTAssertFalse(later.isCancelled)
        XCTAssertFalse(link.facts.settlingTheSlot)
        XCTAssertNil(world.line)
        XCTAssertTrue(link.session.connected)
        XCTAssertNil(world.problem)
    }

    /// Nothing is settled, and the slot is not asked, for what names the internal disk, nor for the slot once the
    /// disk has been answered since the recorder woke: in a home with no USB disk, and with a disk answered, a
    /// request goes as it always has.
    func testNothingIsSettledForTheInternalDiskOrADiskAnswered() async throws {
        let (kept, keptRecorder, _) = await waitingToReadAgain(after: .seconds(60))
        let keptReads = await keptRecorder.slotReads
        expectNil(try await recorderDriver(of: kept).settleTheSlot(for: RecorderDisk.internalID))
        expectEqual(await keptRecorder.slotReads, keptReads, "the slot was asked for the internal disk")

        let answering = SlotRecorder(.answer(Stub.soap("X_GetMediaInfo", result: USBSlot.answer())))
        let (answered, _) = await connected(to: answering)
        XCTAssertNil(answered.readLeftForLater)
        let answeredReads = await answering.slotReads
        expectNil(try await recorderDriver(of: answered).settleTheSlot(for: RecorderDisk.usbID))
        expectEqual(await answering.slotReads, answeredReads, "the slot was asked again with its disk answered")
    }

    /// Silence while the slot is waited for loses the recorder and says so, as a read that meets it does, at the
    /// first read: nothing more is asked, and nothing is kept -- the disk known stays, in the session and with the
    /// cache, as it was.
    func testSilenceWhileTheScreensWaitLosesTheRecorderAndKeepsNothing() async throws {
        let cache = try temporaryStore()
        let (link, recorder, world) = await waitingToReadAgain(after: .seconds(60), cache: cache)
        let driver = try recorderDriver(of: link)
        let before = await recorder.slotReads
        await recorder.answer(.silence)

        let settled = await driver.settleTheSlot(for: RecorderDisk.usbID)

        XCTAssertEqual(settled, .silent)
        expectEqual(await recorder.slotReads - before, 1, "the slot was read on past the silence")
        XCTAssertFalse(link.session.connected, "the recorder was not lost")
        XCTAssertTrue(link.session.unreachable)
        XCTAssertEqual(world.problem, driver.noAnswerLine)
        XCTAssertEqual(link.facts.usbDisk, USBSlot.disk(), "the disk known was let go of on silence")
        expectEqual(try await cache.knownUSBDisk(), USBSlot.disk())
        XCTAssertFalse(link.facts.settlingTheSlot)
        XCTAssertNil(world.line)
    }

    /// From the moment the recorder answers an attach with a disk known, the disk is waited for: though the slot
    /// answered it at the attach before, a request to the slot made while what waits is sent -- before this attach
    /// has read the slot, and before anything has been left to read again -- waits for the slot, and finds the
    /// waking's answer of none. The wait stands once the attach has kept the disk through that answer, and ends
    /// when the slot answers a disk, after which nothing is waited for.
    func testTheSlotIsWaitedForFromTheMomentTheRecorderAnswers() async throws {
        let world = LinkWorld()
        world.slotReadAgainAfter = .seconds(60)
        let recorder = SlotRecorder(.answer(Stub.soap("X_GetMediaInfo", result: USBSlot.answer())))
        let (link, _) = await connected(to: recorder, in: world)
        let driver = try recorderDriver(of: link)
        XCTAssertFalse(link.facts.usbDiskUnanswered, "a disk the slot answered was waited for")
        await recorder.answer(.answer(Self.wakingAnswer))
        var asSent: SlotSettled?
        var readsWhileSent = 0
        world.onSendWhatWaits = {
            let before = await recorder.slotReads
            asSent = await driver.settleTheSlot(for: RecorderDisk.usbID)
            readsWhileSent = await recorder.slotReads - before
        }

        await link.connect()
        world.onSendWhatWaits = nil

        XCTAssertEqual(asSent, .noDisk, "a request to the slot was not held back as the recorder answered")
        XCTAssertEqual(readsWhileSent, 6)
        XCTAssertTrue(link.facts.usbDiskUnanswered, "the disk kept through an answer of none was not waited for")
        XCTAssertEqual(link.facts.usbDisk, USBSlot.disk())

        await recorder.answer(.answer(Stub.soap("X_GetMediaInfo", result: USBSlot.answer())))
        expectEqual(await driver.settleTheSlot(for: RecorderDisk.usbID), .answered(USBSlot.disk()))
        XCTAssertFalse(link.facts.usbDiskUnanswered, "the disk answered was still waited for")
        let answered = await recorder.slotReads
        expectNil(await driver.settleTheSlot(for: RecorderDisk.usbID))
        expectEqual(await recorder.slotReads, answered)
    }

    /// A read again that meets silence leaves the disk kept and nothing left to read later, and the slot has still
    /// not answered since the recorder woke: a request to it waits for the slot all the same.
    func testTheSlotIsWaitedForThoughTheReadAgainMetSilence() async throws {
        let (link, recorder, _) = await waitingToReadAgain(after: .milliseconds(1), holding: true)
        let later = try XCTUnwrap(link.readLeftForLater)
        await recorder.answer(.silence)
        await recorder.letGo()
        await untilOver(later)
        XCTAssertNil(link.readLeftForLater)
        XCTAssertEqual(link.facts.usbDisk, USBSlot.disk())
        let before = await recorder.slotReads
        await recorder.answer(.answer(Stub.soap("X_GetMediaInfo", result: USBSlot.answer())))

        let settled = try await recorderDriver(of: link).settleTheSlot(for: RecorderDisk.usbID)

        XCTAssertEqual(settled, .answered(USBSlot.disk()), "a request to the slot was not held back")
        expectEqual(await recorder.slotReads - before, 1)
    }
}
