import Foundation
import Observation

/// What the recorder's driver has learnt of the recorder for the screens, kept apart from `SessionState`, which
/// holds what every device has, as a television's is (`TVFacts`). Nil, empty and false until the recorder has said.
///
/// As the session does, it changes by what happened: each event is one call, which puts every field it bears on
/// where that event leaves it. The driver tells them, in the turn each happened in. Three are the session's events
/// as well, told right beside it: another recorder describing itself (`RecorderDriver.settle`), and, by the link
/// through the driver's hooks, the device forgotten (`LinkDriver.forgotTheDevice`) and a connect begun
/// (`LinkDriver.connectBegan`).
@MainActor
@Observable
public final class RecorderFacts {
    /// Set when the recorder answers its description and refuses the rest, not having let this device in
    /// (`RecorderError.notRegistered`): at an attach, which ends there, or at anything said since
    /// (`RecorderDriver.saidRefusal`). The settings say so (`SessionState.standing`), nothing is asked of the
    /// recorder until another attach (`canBeAsked`), and what is not sent says where to let it in
    /// (`RecorderDriver.whyNotConnected`). An attach that gets past its first call takes it back: the reader has
    /// registered the device on the recorder, which the app cannot know until it asks. Nothing else does, another
    /// recorder answering and the device forgotten among them.
    public internal(set) var needsPairing = false
    /// Empty, and `storage` nil, when the recorder would not say. Both are only shown.
    public private(set) var firmware = ""
    public private(set) var storage: (free: Int, total: Int)?
    /// The internal disk's own size, read once an attach (`RecorderDriver.internalSize`), nil where it gave none:
    /// each read of the free space after it is shown against this.
    public private(set) var internalSize: Int?
    /// The disk in the USB slot as last known: the last registered disk the slot answered with
    /// (`RecorderDriver.usbDisk`), which one answer of none does not take away until the slot has been read again
    /// (`RecorderDriver.learnTheSlot`); nil when none is known. Only shown, as `storage` is, and it goes where
    /// `storage` goes.
    public private(set) var usbDisk: RecorderDisk?
    /// Set while the USB disk known has not been answered by the slot since the recorder last answered: from the
    /// start of a connect with a disk known, whose recorder may be coming up from sleep while it is asked; from an
    /// attach that finds the recorder answering with a disk known -- by this run, or kept with the cache --
    /// before anything waiting is sent; and from an answer of none that keeps the disk, until the slot answers a
    /// disk or none (`slotAnswered`), or the disk is let go of. Right after a waking the slot answers none with the
    /// disk in it, so while this is set nothing that names the slot is sent on the strength of the disk
    /// (`RecorderDriver.settleTheSlot`, which waits for the slot then and only then). It goes where `usbDisk` goes.
    public private(set) var usbDiskUnanswered = false
    /// Set while the USB slot is waited for before something that names it is sent
    /// (`RecorderDriver.settleTheSlot`), some seconds at most, or as long as a connect or a check it waits for
    /// takes: a sheet says so, as it says a waking (`SessionState.waking`).
    public var settlingTheSlot: Bool { slotSettlings > 0 }
    private var slotSettlings = 0
    /// The slot, when the last request that could name a disk of the recorder's -- a reservation, a change, a
    /// condition, a clash check -- was not sent because the slot answered no disk it could record to while it was
    /// waited for (`slotHadNoDisk`); nil once the next such request begins (`requestNamingADiskBegan`). A sheet goes
    /// back to the internal disk on it. It is the last request's and not the recorder's: nothing else changes it,
    /// another recorder answering and the device forgotten among them.
    public private(set) var diskNotHad: String?
    /// Set when the recorder answered that it is in standby, so that the screen can offer to turn it on.
    public private(set) var needsPower = false

    public init() {}

    // MARK: - an attach

    func learned(firmware: String) { self.firmware = firmware }
    /// The free space, shown against the disk's own size where an attach read one (`internalSize`).
    func learned(storage: (free: Int, total: Int)?) {
        self.storage = storage.map { ($0.free, internalSize ?? $0.total) }
    }
    func learned(internalSize: Int?) { self.internalSize = internalSize }
    /// It answered with a USB disk known that the slot has not answered since: the disk is waited for from here
    /// (`usbDiskUnanswered`). Told in the same turn as `SessionState.answered`, so that nothing is sent between the
    /// two.
    func answeredWithAUSBDiskKnown() { usbDiskUnanswered = true }

    // MARK: - the USB slot

    /// A USB disk known that the slot has not answered: one kept through an answer of none, which is then waited
    /// for (`usbDiskUnanswered`), or none, the one known let go of with no answer behind it -- the cache made over
    /// to another recorder.
    func learned(usbDisk: RecorderDisk?) {
        self.usbDisk = usbDisk
        usbDiskUnanswered = usbDisk != nil
    }
    /// The slot answered: `disk`, the USB disk known from now, or none, which lets the one known go. Either way
    /// there is nothing left to wait for.
    func slotAnswered(_ disk: RecorderDisk?) {
        usbDisk = disk
        usbDiskUnanswered = false
    }
    func beganSettlingTheSlot() { slotSettlings += 1 }
    func endedSettlingTheSlot() { slotSettlings = max(0, slotSettlings - 1) }
    /// The slot was waited for before a request that names `disk`, and answered no disk it could record to: the
    /// request is not sent, and `disk` cannot be had now (`diskNotHad`).
    func slotHadNoDisk(for disk: String) { diskNotHad = disk }
    /// A request that can name a disk begins, whichever disk it names: what the last one found not to be had is
    /// forgotten.
    func requestNamingADiskBegan() { diskNotHad = nil }

    // MARK: - the rest

    func powerNeeded(_ needed: Bool) { needsPower = needed }

    /// A connect has begun (`SessionState.beginConnecting`). A disk known is waited for from here: what is sent
    /// while the recorder is being asked whether it answers goes to a recorder that may be waking, before its attach
    /// has read the slot.
    func connectBegan() {
        if usbDisk != nil { usbDiskUnanswered = true }
    }

    /// The recorder these were read from is let go of: another has described itself in its place, or the device was
    /// forgotten. What it said of itself goes -- that it wanted powering on among it. The internal disk's size stays,
    /// which the next attach reads before the free space shown against it; and so do the last request's disk not
    /// had, the waits for the slot under way, each of which ends itself, and the registration wanted.
    func letGo() {
        firmware = ""
        storage = nil
        usbDisk = nil
        usbDiskUnanswered = false
        needsPower = false
    }
}
