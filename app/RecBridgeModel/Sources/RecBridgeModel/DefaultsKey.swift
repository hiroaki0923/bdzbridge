import Foundation
import RecorderKit

/// Every name the app keeps something under in UserDefaults, in one place.
///
/// Some are read in more than one file -- the runs with no screen read the address, the MAC and whether the
/// recorder gives a guide as the screens write them -- where a slip on either side reads nothing, without a word.
/// They are names on the reader's phone rather than in the code: renaming one forgets whatever was saved under
/// it. The UI tests and the screenshots set several as launch arguments (`-startTab guide`) and spell them out
/// there, since that is another target.
///
/// What is kept of a device -- everything under the recorder and the television below but where the guide comes from,
/// and the two low-space marks -- is kept under the name here for the first recorder and the first television alone,
/// and for any other under the name made its own (`DeviceSlot.name(for:)`). It is read and written only through what
/// is kept of one device (`MemoryOfDevice`), which makes the name.
public enum DefaultsKey {
    // MARK: - the devices

    /// The slots of the devices saved (`DeviceSlot.rawValue`), joined by commas, in their order. Nothing in the product
    /// writes it: absent, it is the first recorder and the first television, as in every home yet (`SavedDevices`).
    static let savedDevices = "savedDevices"

    // MARK: - the recorder

    /// Its address. Written whenever it changes and again whenever the recorder answers there, and read by
    /// the overnight run, which has no screen to ask. Never the demo's: what is saved of the real one stays through it.
    public static let recorderHost = "recorderHost"
    /// Its wired MAC, for waking it. Neither written nor taken away in the demo, through which what is kept of the
    /// real recorder's MACs stays as it was. See `RecorderHost.remember(mac:)`.
    static let recorderMac = "recorderMac"
    /// The address the recorder was at when it reported the MAC. See `RecorderDriver.findElsewhere`.
    static let recorderMacHost = "recorderMacHost"
    /// Its wireless MAC, which it is woken at as well, being on Wi-Fi for all the app can tell (issue #185). Read
    /// from the recorder at each attach, never typed, and left alone in the demo; an attach that reads none
    /// leaves it. Gone with the MAC above, and when a recorder answers that is recognised as another, by the session
    /// or by the cache's owner -- one first heard over a cache of no owner cannot be told from the last. It stays
    /// where no wired MAC is kept, a recorder being known by it alone. See `RecorderHost.keepWirelessMAC`.
    static let recorderWirelessMac = "recorderWirelessMac"
    /// A MAC the reader typed, which it is woken at as well, and which nothing the recorder reports replaces: a
    /// recorder on Wi-Fi that reports no wireless MAC is woken by the one typed (`SessionState.typedMac`). Left
    /// alone in the demo. Gone with the MACs above, and when a recorder answers that is recognised as another. See
    /// `RecorderHost.remember(typedMac:)`.
    static let recorderTypedMac = "recorderTypedMac"
    /// Whether it gives a guide, as it said of itself (`RecorderDescription.epgCapable`): written either way at
    /// every attach that takes a recorder up (`RecorderHost.keepWhetherItGivesAGuide`), so that one that gives a
    /// guide, put in the place of one that gives none, puts it right. Unset, a recorder never heard, it counts as
    /// giving one. One of the facts that decide which device the guide is fetched from (`GuideSourceChoice.of`),
    /// read by the screens before a connect and by the overnight run. Never written in the demo, whose recorder is
    /// nobody's: what is kept of the real one stays through it.
    static let recorderGivesAGuide = "recorderGivesAGuide"
    /// What it said it is (`RecorderDescription.product`): written at every attach that takes a recorder up
    /// (`RecorderHost.keepWhatItIs`), so that what the remote offers for it, 録画リスト, is known before a connect
    /// and stands through silence (`AppModel.remoteOpensTheRecordings`). Unlike whether it gives a guide, it goes
    /// when the reader chooses another recorder, and when another answers where it was before that one has been
    /// taken up (`RecorderHost.forgetWhatItIs`), so that nothing is offered for a recorder by another's name. Never
    /// written in the demo, whose recorder is nobody's: what is kept of the real one stays through it.
    static let recorderProduct = "recorderProduct"
    /// What the runs with no screen have told of it (`ToldOnce`, in the recorder's words), as JSON: the stop told
    /// last, which for a recorder is another one answering, and the reservations warned of as not having
    /// reached it in time. Read and written by the overnight run and the Shortcuts action
    /// (`BackgroundWork.refreshNow(in:)`, `sendWaiting(in:)`), whether or not a notification could be heard;
    /// written by the screens once none of the reservations warned of waits to go
    /// (`AppModel.forgetTheWarningOnceSent(of:)`); forgotten when the cache is made over to another recorder
    /// (`RecorderHost.cacheMadeOver`). The name is the package's (`KeptOnce.name(of:)`).
    static let recorderTold = KeptOnce.name(of: .recorder)

    // MARK: - the television

    /// Its address, written as the recorder's is. The registration that goes with it is in the Keychain
    /// (`KeychainTVCredentials`), not here.
    public static let tvHost = "tvHost"
    /// The MAC it wakes on, which is what tells it from any other. Kept to recognise it, never to wake it.
    static let tvMac = "tvMac"
    /// The way a viewing reservation was asked for when the television turned it down as an operation it does not
    /// have: `TVDriver.viewingAskedBy` as it then was, and no flag, so that a value that is no longer the way the app
    /// asks counts for nothing (`TVDriver.hasNoViewing(refused:)`). Written by `TVHost` as a round the screens sent
    /// hears it (`TVHost.keepTheWayViewingWasRefused`), so that the programme's sheet no longer offers what the
    /// television does not have (`AppModel.televisionHasNoViewing`); never by the runs with no screen. Forgotten when
    /// a round the screens sent makes a viewing reservation, when the television is registered and when it is taken
    /// away. In the demo it is the demo's memory that holds it (`Surroundings.memory`): what is kept
    /// of the real television stays through it.
    static let tvViewingRefused = "tvViewingRefused"
    /// The stations it last listed (`TVListedStation`), by their broadcasting type and in its order, as JSON: what the
    /// sheet that reserves by time offers before the television is asked, and where it cannot be. Written by `TVHost`
    /// as it reads them (`TVHost.readStations`); forgotten when a television is registered or taken away. In the demo
    /// it is the demo's memory that holds it, as with `tvViewingRefused`.
    static let tvStations = "tvStations"
    /// What the runs with no screen have told of it (`ToldOnce`), as JSON; forgotten when a television is
    /// registered or taken away. The recorder's is kept apart from it (`recorderTold`). The name is the package's
    /// (`KeptOnce.name(of:)`).
    static let tvTold = KeptOnce.name(of: .television)
    /// Which device the guide is fetched from where both could give it (`GuideSourceChoice`): the reader's
    /// choice in the settings, unset meaning the recorder. The helper's token is in the Keychain
    /// (`KeychainTVHelperToken`).
    static let guideSource = "guideSource"

    // MARK: - what the screens keep between launches

    static let guideBroadcasting = "guideBroadcasting"
    public static let guideMode = "guideMode"
    public static let gridPointsPerMinute = "gridPointsPerMinute"
    static let reservationSort = "reservationSort"
    static let recordingsSort = "recordingsSort"
    public static let recordingsMode = "recordingsMode"
    /// 既定の録画モード in the settings. The name the sheets used to write, so a mode picked in an earlier
    /// version is where it starts. See `DefaultQuality`.
    public static let defaultQuality = "defaultQuality"
    /// The device the reader last turned the remote to (`DeviceSlot.rawValue`), which a remote opens on while that
    /// device is still among those it offers. Neither read nor written in the demo, which keeps its own in memory
    /// (`AppModel.lastRemoteDevice`).
    static let remoteDevice = "remoteDevice"

    // MARK: - set only from the command line, for the screenshots and for checking a screen in a simulator

    public static let startTab = "startTab"
    /// The time of day the guide opens at instead of now, as `HH:mm`. See `GuideStore.minuteOfTheBroadcastDay`.
    public static let guideOpenAt = "guideOpenAt"
    static let searchFor = "searchFor"
    static let searchScope = "searchScope"
    /// How many programmes of a genre the search reads at a time, in place of `SearchState.pageSize`. No genre of the
    /// demo's guide is longer than that, and the list's reading on at its end is checked on it with shorter pages.
    static let searchPage = "searchPage"

    // MARK: - the overnight run

    /// When the overnight run last fetched a guide, from whichever device gives it. Shown on the settings screen
    /// (`AppModel.lastOvernightRefresh`), so that something invisible can still be seen to be working. Written
    /// by a run that still has its time when a broadcasting type answered: the recorder's part, whose cache is
    /// still its recorder's, or the television's, through the helper (`BackgroundWork.refreshNow(in:)`). This
    /// and the two marks below go with the cache when it is made over to another recorder.
    public static let lastBackgroundRefresh = "lastBackgroundRefresh"
    /// Whether the low-space warning has been given since the disk last had room. See `LowSpaceWarning`.
    static let warnedLowSpace = "warnedLowSpace"
    /// The same for the disk in the recorder's USB slot, as which disk was warned about (`RecorderDisk.identity`),
    /// so that another disk in the slot has not been. See `LowSpaceWarning`.
    static let warnedLowSpaceOnUSB = "warnedLowSpaceOnUSB"

    // MARK: - the demo

    /// Also the name of the launch argument (`-demoData 1`), which is how the screenshots turn it on.
    static let demoData = "demoData"
    /// See `DemoData.banner(in:)`.
    static let demoBanner = "demoBanner"
    /// Where the versions up to 0.6 set the real recorder's address and MAC aside while the demo had the screen: read
    /// as the demo ends, on a phone updated in the middle of it, and never written (`DemoData.turnOff(in:)`).
    static let hostBeforeDemo = "hostBeforeDemo"
    static let macBeforeDemo = "macBeforeDemo"
}

/// The defaults handed in, as the store what the runs with no screen told once is kept in (`KeptOnce`): the
/// runs' own (`NoScreenSurroundings.defaults`), or the screens' (`AppModel.defaults`).
///
/// Handed to a run's own task, and Sendable by hand for that: `UserDefaults` is not marked so, and Apple's page
/// for it says that it "is thread-safe, and you can use the same object in multiple threads or tasks
/// simultaneously".
struct DefaultsData: KeptData, @unchecked Sendable {
    let defaults: UserDefaults

    func data(forKey key: String) -> Data? { defaults.data(forKey: key) }
    func set(_ data: Data, forKey key: String) { defaults.set(data, forKey: key) }
    func removeData(forKey key: String) { defaults.removeObject(forKey: key) }
}
