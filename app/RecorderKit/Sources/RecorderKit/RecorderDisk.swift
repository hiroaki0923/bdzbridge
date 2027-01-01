import Foundation

/// One of the disks the recorder records to, as `X_GetMediaInfo` describes it: its own, or whatever disk is in
/// its USB slot. The slot is one id: with one disk registered and connected it was that disk's, and every other id
/// tried was refused. What it names with another disk, or with two connected at once, has not been seen, so the
/// disk behind it is taken to change: unplugged, swapped, or renamed on the recorder's own screen. Codable so
/// that the USB disk last known can be kept with the cache for the next launch (`GuideStore.knownUSBDisk`).
public struct RecorderDisk: Equatable, Sendable, Codable {
    /// The recorder's id for it: `internalID` or `usbID`.
    public var destination: String
    /// The name the recorder gives the disk, which its owner can change on the recorder; empty for its own.
    public var name: String
    /// `<mount>` is 1.
    public var mounted: Bool
    /// `<remain>`, the free space, in the recorder's MB (`bytesPerMB`).
    public var freeMB: Int?
    public var totalMB: Int?
    /// `<registeredTime>` as the recorder writes it, offset and all. Never read as a time, only compared: it is
    /// what tells one registered disk from another. The recorder's own disk has the element, empty; what a USB
    /// disk it has not registered is given has not been seen, and empty is read as not registered.
    public var registered: String

    public init(destination: String, name: String, mounted: Bool, freeMB: Int?, totalMB: Int?, registered: String) {
        self.destination = destination
        self.name = name
        self.mounted = mounted
        self.freeMB = freeMB
        self.totalMB = totalMB
        self.registered = registered
    }

    /// The recorder's own disk. The literal the official app sends, and what a row that names no disk is on.
    public static let internalID = "HDD"
    /// The USB slot. Every other id tried for a USB disk is answered with 803 (docs/upnp/service-sweep.md).
    public static let usbID = "USBHDD"

    /// Bytes to the recorder's MB. A USB disk's total and the internal disk's free space both read right at a
    /// million bytes on a BDZ-FBT4100; the figures have not yet been printed undivided beside each other.
    public static let bytesPerMB = 1_000_000

    /// What could be offered as somewhere to record: there, and of some size. Asked only of a disk already known
    /// to be registered (`RecorderDriver.usbDisk`).
    public var takesRecordings: Bool { mounted && (totalMB ?? 0) > 0 }

    /// The sizes in bytes, the unit the internal disk's come in (`RecorderClient.recordDestinationInfo`). Nil for
    /// a disk of no size, which has not said how full it is, as `RecorderDriver.storage` reads the internal one:
    /// shown as sizes, it would be a full disk.
    public var freeBytes: Int? { sized(freeMB) }
    public var totalBytes: Int? { sized(totalMB) }

    private func sized(_ megabytes: Int?) -> Int? {
        guard (totalMB ?? 0) > 0 else { return nil }
        return megabytes.map { $0 * Self.bytesPerMB }
    }

    /// What tells this disk from another in the same slot, as text a phone can keep: the slot, when it was
    /// registered and its name. A renamed disk counts as another, which errs the safe way: what was read from the
    /// one before is read again. Neither id nor time holds a line break, so the three cannot run into each other.
    public var identity: String { [destination, registered, name].joined(separator: "\n") }

    public func isSameDisk(as other: RecorderDisk?) -> Bool { other?.identity == identity }

    /// Whether what was read from this disk still stands with `usb` the disk known in the slot now: it is the same
    /// disk, and takes recordings.
    public func isStill(_ usb: RecorderDisk?) -> Bool { usb?.takesRecordings == true && isSameDisk(as: usb) }

    /// What a disk is called on screen: the recorder's own name for it, or, where it gives none, the recorder's
    /// own id. So the internal disk is `HDD`, as the recorder writes it, and a slot whose disk is not known is
    /// `USBHDD`. Never a name of the app's own: the owner may have renamed the disk on the recorder.
    public static func label(_ destination: String, named name: String?) -> String {
        guard let name, !name.isEmpty else { return destination }
        return name
    }

    /// The recorder's own disk as a choice beside a USB disk: its id, and no name, so that it is labelled as the
    /// recorder writes it. Nothing that offers it reads its sizes, and it is always there.
    public static let internalDisk = RecorderDisk(destination: internalID, name: "", mounted: true, freeMB: nil,
                                                  totalMB: nil, registered: "")

    /// What a new reservation can be made to: the internal disk first, the default, then the USB disk known, and
    /// only while that disk takes recordings. Otherwise nothing, which is no choice at all: a home with no USB
    /// disk is offered nothing to choose, and its reservations go to the internal disk as they always have.
    public static func choices(with usb: RecorderDisk?) -> [RecorderDisk] {
        guard let usb, usb.takesRecordings else { return [] }
        return [internalDisk, usb]
    }

    /// What a reservation already on `destination` can be moved between: what a new one is offered, while that
    /// holds its disk or it is on the internal disk. A reservation on a disk not offered -- one gone from the
    /// slot, or there and not mounted -- is the one a reader most wants to move, and the internal disk is always
    /// there: so it is offered that and its own disk, which is the USB disk known when that is in its slot, and
    /// otherwise a disk known by its id alone. Left on its own disk, or put back on it, a change names no disk, so
    /// that a disk not offered is never sent from here. A television's reservation is offered nothing, as `shown`
    /// names no disk of one: what its rows carry for a disk is never read by what sends to the television.
    public static func choices(keeping destination: String, on device: DeviceSlot,
                               with usb: RecorderDisk?) -> [RecorderDisk] {
        guard device.kind == .recorder else { return [] }
        let offered = choices(with: usb)
        if destination == internalID || offered.contains(where: { $0.destination == destination }) { return offered }
        let own = usb.flatMap { $0.destination == destination ? $0 : nil }
            ?? RecorderDisk(destination: destination, name: "", mounted: false, freeMB: nil, totalMB: nil,
                            registered: "")
        return [internalDisk, own]
    }

    /// Whether a disk chosen on a screen may be sent: the internal disk always, any other only while it is
    /// offered. Asked just before sending, since the USB disk can have gone between the choice and the press, and
    /// sending the internal disk in its place would make a reservation the reader did not agree to.
    public static func offers(_ destination: String, with usb: RecorderDisk?) -> Bool {
        destination == internalID || choices(with: usb).contains { $0.destination == destination }
    }

    /// The one rule for naming the disk of a row on screen, or nil to name none: only a recorder's row, and only
    /// off the internal disk, so that a home with no USB disk sees no disk named anywhere. A television's row is
    /// never named: its listed reservations carry no disk, and what waits for it carries the internal disk's id,
    /// neither of which it reads. A row on the slot is named after the disk known there, or by the slot's id
    /// when none is known.
    public static func shown(_ destination: String, on device: DeviceSlot, usb: RecorderDisk?) -> String? {
        device.kind == .recorder ? shown(destination, usb: usb) : nil
    }

    /// The same of a row known to be a recorder's.
    private static func shown(_ destination: String, usb: RecorderDisk?) -> String? {
        guard destination != internalID else { return nil }
        return label(destination, named: usb?.destination == destination ? usb?.name : nil)
    }

    /// What a screen says when the disk the reader picked is no longer offered as it is sent (`offers`): nothing
    /// has been sent, and what is offered instead is the screen's own choice with that disk taken out -- the
    /// internal disk, and on the programme's sheet the television where it can take the programme. The disk is
    /// named as it is known now: by its name while the slot's disk is known, by the slot's id once it has gone.
    public static func chooseAnother(than destination: String, usb: RecorderDisk?) -> String {
        spaced(label(destination, usb: usb)) + "はいま使えません。別の録画先を選んでください。"
    }

    /// What the reservation's sheet says when a move to `destination` is no longer offered as it is sent and the
    /// sheet has nothing else to offer -- a reservation on the internal disk, with the USB disk gone -- so that
    /// it does not ask for a choice it cannot show: the disk cannot be had, and the reservation stays on its own
    /// disk, `keeping`, named as the sheet names it.
    public static func stays(on keeping: String, notMovedTo destination: String, usb: RecorderDisk?) -> String {
        spaced(label(destination, usb: usb)) + "はいま使えません。録画先は"
            + spaced(label(keeping, usb: usb), before: true) + "のままです。"
    }

    /// What to say when the recorder turns down a request that names `destination` -- a reservation, or a change
    /// that moves one -- so that one sent to the USB disk and turned down says which disk and what to do, rather
    /// than a code alone; the code and the action stay, as in every refusal, for looking it up. It says the
    /// reservation was not taken there, not that the disk was refused: the code alone does not say which. For
    /// the internal disk, for anything but a refusal, and for a refusal that names a cause of its own
    /// (`refusalTheDiskCanBeBehind`), what the error says, as it always has.
    public static func turnedDown(_ error: any DeviceError, sentTo destination: String,
                                  usb: RecorderDisk?) -> String {
        guard let disk = shown(destination, usb: usb),
              let (code, action) = refusalTheDiskCanBeBehind(error) else { return error.explanation }
        return turnedDown(on: disk, code: code, action: action)
    }

    /// What `turnedDown` says of a reservation just asked for, read from the reason the round that sent it wrote
    /// on its row (`waitingRowTurnedDown`) in the same turn: the reader is at the sheet that offered the disk, and
    /// is asked for another there, rather than told to delete a row and reserve again. Nil for any other reason,
    /// and for a destination no disk is named for (`shown`), whose row keeps the reason it was given.
    public static func turnedDown(asWaiting reason: String, sentTo destination: String,
                                  usb: RecorderDisk?) -> String? {
        let lead = waitingRowTurnedDownLead + " ("
        guard let disk = shown(destination, usb: usb), reason.hasPrefix(lead), reason.hasSuffix(")")
        else { return nil }
        let inside = reason.dropFirst(lead.count).dropLast()
        guard let colon = inside.range(of: ": ") else { return nil }
        return turnedDown(on: disk, code: String(inside[..<colon.lowerBound]),
                          action: String(inside[colon.upperBound...]))
    }

    private static func turnedDown(on disk: String, code: String, action: String) -> String {
        "レコーダーが\(spaced(disk, before: true))への予約を受け付けませんでした。"
            + "別の録画先を選んでください (\(code): \(action))"
    }

    /// The reason a row waiting for `destination` carries when the recorder turns it down
    /// (`QueueTarget.sentByCreating`), by the same rule as `turnedDown`. A row that waits keeps the disk it was made
    /// to, and has no way to another, so it is told to be deleted and reserved again elsewhere. It does not name the
    /// disk: what sends it does not know the disk's name, and the row says its disk on the line above its reason.
    public static func waitingRowTurnedDown(_ error: any DeviceError, sentTo destination: String) -> String {
        guard destination != internalID, let (code, action) = refusalTheDiskCanBeBehind(error) else {
            return error.explanation
        }
        return waitingRowTurnedDownLead + " (\(code): \(action))"
    }

    private static let waitingRowTurnedDownLead = "レコーダーがこの録画先への予約を受け付けませんでした。この予約を消して、別の録画先で予約し直してください"

    /// The reason a row waiting for the USB slot carries when the slot, waited for before it is sent, answers no
    /// disk that takes recordings (`RecorderClient`'s round): nothing was sent for it. Passed over in silence, the
    /// row could wait until its programme was over -- a run with no screen never lets the disk known go, and
    /// nothing sends the row again when the disk answers later -- so it is held for the reader as a refusal is, and
    /// told what to do: connect the disk and send it again, or delete it and reserve again elsewhere. It does not
    /// name the disk, which the row says on the line above it, as `waitingRowTurnedDown` does not.
    public static let waitingRowNotAnswered = "録画先のディスクが応答しませんでした。"
        + "つなぎ直してからもう一度送るか、この予約を消して別の録画先で予約し直してください"

    /// The code and the action of a recorder turning a request down for a reason the disk could be behind:
    /// any code it refuses with (`DeviceFailure.refused`) but those that name a cause of their own, which
    /// another disk would not change (docs/xsrs-api.md): 831, a channel the recorder cannot receive, for a
    /// reservation that follows a programme; 401, an action the recorder does not have; 501 and 701, no such
    /// item. 804, an id that is no longer the
    /// reservation's -- the recorder renumbers its automatic ones -- is read as the reservation gone rather than
    /// as a refusal (`DeviceFailure.unknownItem`), and so is never the disk's either. Nil for anything else.
    private static func refusalTheDiskCanBeBehind(_ error: any DeviceError) -> (code: String, action: String)? {
        guard case .soap(let action, _, let code?, _) = error as? RecorderError, case .refused = error.failure,
              !["831", "401", "501", "701"].contains(code) else { return nil }
        return (code, action)
    }

    /// One of the recorder's disks named as the screens name it: the slot by the name of the disk known there.
    private static func label(_ destination: String, usb: RecorderDisk?) -> String {
        label(destination, named: usb?.destination == destination ? usb?.name : nil)
    }

    /// What the low-space notification says of a disk with `freeGB` left. Without a disk to name it is the
    /// sentence a recorder with its own disk alone has always had; with two disks it says which, by its label.
    /// The number goes in by itself, so that a `%` in a name the owner gave the disk is not read as a format.
    public static func lowSpaceBody(freeGB: Double, naming disk: String?) -> String {
        let left = String(format: "%.0f", freeGB)
        let advice = "古い録画を整理するか、録画モードを見直してください。"
        guard let disk else { return "残り \(left) GB です。" + advice }
        return "\(spaced(disk))の残りが \(left) GB です。" + advice
    }

    /// A disk's label set into a sentence, with a half-width space between it and the kana on a side where it
    /// begins or ends with a half-width letter or digit (USBHDD はいま使えません, レコーダーが USBHDD への): a
    /// full-width name (ＵＳＢ ＨＤＤ１) runs on as it is. `before` where the sentence goes on before the label as
    /// well as after it.
    private static func spaced(_ label: String, before: Bool = false) -> String {
        func halfWidth(_ end: Character?) -> Bool { end.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false }
        return (before && halfWidth(label.first) ? " " : "") + label + (halfWidth(label.last) ? " " : "")
    }

    /// What is to be done about a disk's space, for the low-space notice.
    public enum SpaceNotice: Equatable, Sendable {
        case nothing
        /// The disk warned about has room again: its mark goes, and the next fall is worth saying.
        case roomAgain
        /// Below the line and not yet warned about: the warning, and `mark`, what is kept as the disk warned about.
        case warn(freeGB: Double, mark: String)
    }

    /// The USB disk's space against `marked`, the disk last warned about: a disk below the line is warned about
    /// unless it is that disk, and that disk with room again takes the mark away. A disk that takes no recordings
    /// says nothing of its room, and the mark is left as it was. The mark a warning leaves is the disk's identity,
    /// so that another disk in the slot has not been warned about. The line is `warnBelowGB`, in the GB the
    /// recorder's screen shows (`Gigabytes`).
    public static func usbSpace(_ disk: RecorderDisk, marked: String?, warnBelowGB: Double) -> SpaceNotice {
        guard disk.takesRecordings, let free = disk.freeBytes else { return .nothing }
        let freeGB = Gigabytes.of(bytes: free, onA: .recorder)
        let warned = marked == disk.identity
        if freeGB >= warnBelowGB { return warned ? .roomAgain : .nothing }
        return warned ? .nothing : .warn(freeGB: freeGB, mark: disk.identity)
    }

    /// The same for the recorder's own disk, from its free space and its size in bytes, against `warned`,
    /// whether the warning has been given since the disk last had room: warned once per fall below the line, not
    /// every night. There is one such disk, so its mark is a yes or a no, and the mark a warning hands back is
    /// its id.
    ///
    /// The size is not looked at. A disk of no size is a recorder that has not said how full it is, not one that
    /// is full, and it does not come here: what reads the free space takes it for a recorder that will not say
    /// (`RecorderDriver.storage(of:)`), and nothing is told of it.
    public static func internalSpace(freeBytes: Int, totalBytes: Int, warned: Bool,
                                     warnBelowGB: Double) -> SpaceNotice {
        let freeGB = Gigabytes.of(bytes: freeBytes, onA: .recorder)
        if freeGB >= warnBelowGB { return warned ? .roomAgain : .nothing }
        return warned ? .nothing : .warn(freeGB: freeGB, mark: internalID)
    }
}
