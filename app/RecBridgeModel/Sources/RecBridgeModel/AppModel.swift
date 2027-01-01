import Foundation
import Observation
import RecorderKit

/// Everything the screens share: which recorder we talk to, the guide cache, and what is on screen now.
///
/// There is no server in the middle. The app holds one `RecorderClient` at a time, in its link to the
/// recorder, which serialises its own requests, and one `GuideStore` on disk, so the guide can be read while
/// away from home.
///
/// This file holds the state and how the model is made and started; the recorder's operations are its driver's
/// (`RecorderDriver`), and what the recorder's link tells the app, with what the recorder said, is its host's
/// (`RecorderHost`, with the bulk job in `RecorderHostRuns`), as the television's is `TVHost`'s. What the model
/// does is in extensions beside it, one file to a concern: `AppModelSession` (the app's side of the connection:
/// what the link reaches, coming and going from the foreground), `AppModelSetup` (the demo, the address, the
/// scan), `AppModelGuide`, `AppModelTVGuide` (which device the guide is fetched from, and fetching it from the
/// television), `AppModelReservations` (with the queue; the six entries of either device's reservations are
/// `DeviceHost`'s), `AppModelRecorderRules`, `AppModelRecordings`, `AppModelRemote`, `AppModelTV`,
/// `AppModelAsked` (the one question or report a state has up), `AppModelEmptyScreens` (what a screen with nothing
/// to list says), `AppModelStrip` (the strip's line and its button) and `AppModelScreens` (rules the screens draw
/// by). Most of what the screens read of the recorder is the host's, under the names it had here.
///
/// An extension in another file cannot reach what is private, so much of the state below is internal and
/// settable. That is for the extensions, not for the screens: nothing outside the `AppModel` files should
/// set it. The exception is `session`, which no file here can set a field of.
@MainActor
@Observable
public final class AppModel {
    /// The connection to the recorder: its address, its client, what is known of it and when it is asked again
    /// (`DeviceLink`, with the recorder's ways in `RecorderDriver`). It tells the recorder's host what the screens
    /// need to hear (`RecorderLinkHost`).
    let recorder: DeviceLink
    /// What the recorder's link tells the app, and what the recorder said (`RecorderHost`): made with the link,
    /// and kept for as long as the model is.
    let recorderHost: RecorderHost
    /// The television's link, while one is saved -- in the demo, while the demo's is added -- (`makeTVLink`), and
    /// what it tells the app: kept by a host of its own, the television's reservations with it, so that what a
    /// television said goes when its link does.
    public var tv: DeviceLink?
    var tvHost: TVHost?
    /// The helper on the television, made with its link outside the demo (`makeTVHelper`), through which the
    /// television's guide is fetched (`AppModelTVGuide.swift`).
    public var tvHelper: TVHelperGuide?
    /// What went wrong with the last fetch of the television's guide, said in the settings; nil for nothing.
    public var helperProblem: String?
    /// Bumped each time the television's link is let go of (`dropTVLink`): what is open over one of that
    /// television's rows lets go of it (`timesLetGo(of:)`), as for a recorder by `timesForgotten`.
    var tvTimesForgotten = 0
    /// The television's lines among `activities`: what the television does is no reason to hold the recorder's
    /// rules or buttons back (`isBusy`), nor the recorder's the television's.
    var televisionLines: Set<Activities.Token> = []
    /// The client id a registration under way goes with, until the PIN it asked for comes back with it.
    var tvClientID: String?
    /// Set while an address given for a television said nothing because the system keeps the app off the local
    /// network: the sheet that adds it says so, with the way to the Settings app, and goes on by itself once the
    /// permission comes (`findTV`).
    var tvAddressTurnedAway = false
    /// Counts what is asked at an address given for a television (`findTV`), so that one the sheet's closing
    /// ended (`stopFindingTV`) does not go on when the permission comes after it.
    var tvFindRun = 0
    /// Why 外す did not take the television away, for the settings to say above the television's own line
    /// (`TVSettingsState.footer`): the answer of the button that asked, and not a line of the television's, which the
    /// television said nothing of. It goes at the next press (`takeTheTelevisionAway`), with the television
    /// (`dropTVLink`), and when the app is left (`wentToBackground`).
    public var whyTheTelevisionStays: String?

    /// The recorder's address on the LAN: one a scan found or one typed in (`adopt`), or wherever the router
    /// has moved it since (`RecorderDriver.findElsewhere`). Written down whenever it is set (`keepAddress`).
    public var host: String {
        get { recorder.host }
        set { recorder.host = newValue }
    }

    /// Whether the app opens on the tutorial: nothing is set up yet, neither a recorder nor a television. A home
    /// with a television and no recorder has set up what it has, and is not to meet the tutorial at every launch.
    /// The television's link is made with the model (`makeTVLink`), so this is right before `start()`.
    public var welcomes: Bool { host.isEmpty && tv == nil }

    /// Changing it lets go of the channel the list was narrowed to: a channel belongs to one broadcasting
    /// type, and one chosen on another would leave the list empty.
    ///
    /// Kept across launches, as the two orders below are. The filters are not: a list opened narrowed to a
    /// genre, a watch state or one kind of reservation, with only a filled-in icon to say so, reads as
    /// recordings or reservations gone missing. A launch argument for any of the three keys pins it, which
    /// is how the UI tests start from the same screen.
    public var broadcasting = "td" {
        didSet {
            if broadcasting != oldValue { serviceFilter = nil }
            defaults.set(broadcasting, forKey: DefaultsKey.guideBroadcasting)
        }
    }
    public var day: Date
    public var reservationSort = ReservationSort.time {
        didSet { defaults.set(reservationSort.rawValue, forKey: DefaultsKey.reservationSort) }
    }
    public var reservationKind = ReservationKind.all
    public var titleGenre: Int?
    public var titleState: WatchState?
    /// The disk the reader narrowed the recordings to, by the recorder's id for it; nil for all of them. What is
    /// shown goes by `shownDestination`.
    public var titleDestination: String?
    public var titleSort = TitleSort.newest {
        didSet { defaults.set(titleSort.rawValue, forKey: DefaultsKey.recordingsSort) }
    }
    public var serviceFilter: Int?
    /// The guide's form, the list or the grid, kept across launches as the type is.
    var guideMode = GuideMode.list {
        didSet { defaults.set(guideMode.rawValue, forKey: DefaultsKey.guideMode) }
    }
    /// The grid's scale, in points a minute: held to its bounds as it is read, and kept by `keep(gridScale:)` alone.
    public private(set) var gridScale = GuideGridScale.standard
    /// The recordings' view, kept across launches as their order is.
    public var recordingsMode = RecordingsState.Mode.list {
        didSet { defaults.set(recordingsMode.rawValue, forKey: DefaultsKey.recordingsMode) }
    }
    /// 既定の録画モード: what a new reservation and a new keyword condition start at, a mode the recorder records in
    /// (`DefaultQuality`), chosen in the settings alone (`choose(defaultQuality:)`).
    public private(set) var defaultQuality = DefaultQuality.fallback
    /// The time of day the guide opens at in place of now, as `HH:mm`, or empty for now: set only from the command
    /// line (`DefaultsKey.guideOpenAt`), and read once, as the model is made.
    public let guideOpensAt: String

    /// What is known of the recorder and of the link to it: whether it is described, unreachable, given up
    /// on, being woken, and the rest. It changes only by what happened to it (`SessionState`), and the screens
    /// read it through the properties below, which cannot be set.
    ///
    /// What happened is the model's to say, not a screen's, since some of it has more to it than the session
    /// keeps: `forgetMac()` here also takes the MAC out of the defaults the overnight run reads, outside the demo.
    var session: SessionState { recorder.session }

    public var info: RecorderDescription? { session.info }
    /// Empty, and `storage` nil, when the recorder would not say. Both are only shown, and another model of
    /// the series need not give them: see `RecorderDriver.attach`.
    var firmware: String { recorderFacts?.firmware ?? "" }
    var storage: (free: Int, total: Int)? { recorderFacts?.storage }
    /// The disk in the recorder's USB slot as last known, a registered one; nil in a home with no USB disk, which
    /// is then shown nothing of one (`RecorderDriver.usbDisk`). Shown as it was read while the slot, right after a
    /// waking, answers none and is to be read again (`RecorderFacts.usbDisk`).
    var usbDisk: RecorderDisk? { recorderFacts?.usbDisk }
    /// What a new reservation or condition can be made to, for the pickers (`RecorderDisk.choices`): nothing in a
    /// home with no USB disk, which is then drawn no picker. A disk kept through an answer of none is offered as
    /// one answered is, as the settings show it: the recorder answers it seconds after a wake, and a picker that
    /// waited for the read again would turn up under the reader half a minute later.
    var diskChoices: [RecorderDisk] { RecorderDisk.choices(with: usbDisk) }

    /// What a reservation can be moved between on its sheet, the internal disk always among them once it is off
    /// it; nothing for a television's, nor in a home with no USB disk (`RecorderDisk.choices(keeping:on:with:)`).
    func diskChoices(for reservation: Reservation) -> [RecorderDisk] {
        RecorderDisk.choices(keeping: reservation.destination, on: reservation.device, with: usbDisk)
    }

    /// One of the recorder's disks as the screens name it: the internal disk as the recorder writes it, the slot
    /// by the name of the disk known there, or by its id once none is. For a disk picked, which a row's rule
    /// (`diskShown`) would leave unnamed when it is the internal one.
    func diskLabel(_ destination: String) -> String {
        RecorderDisk.label(destination, named: usbDisk?.destination == destination ? usbDisk?.name : nil)
    }

    /// The disk a picker shows for what the reader picked: that while it is offered, otherwise the internal
    /// disk. What is sent is what was picked, not this, so that a disk gone meanwhile is refused (`reserve`).
    func diskOffered(_ picked: String?) -> String {
        picked.flatMap { id in diskChoices.contains { $0.destination == id } ? id : nil } ?? RecorderDisk.internalID
    }

    /// Whether a disk the reader picked could not be had when it was last sent: no longer offered, or the slot
    /// answered no disk while it was waited for (`RecorderDriver.withholds`). A sheet goes back to the internal
    /// disk then.
    func diskCannotBeHad(_ picked: String) -> Bool {
        !RecorderDisk.offers(picked, with: usbDisk) || diskNotHad == picked
    }

    /// The slot, when the last request that could name a disk of the recorder's -- a reservation, a change, a
    /// condition, a clash check -- was not sent because the slot answered no disk it could record to while it was
    /// waited for; nil when that request went, or failed for anything else. The driver decides it, and its
    /// facts hold it (`RecorderFacts.diskNotHad`).
    var diskNotHad: String? { recorderFacts?.diskNotHad }

    /// Set while the USB slot is waited for before something that names it is sent, which a sheet says as it says
    /// a waking (`WakingSection`).
    var settlingTheSlot: Bool { recorderFacts?.settlingTheSlot == true }

    var recorderDriver: RecorderDriver? { recorder.driver as? RecorderDriver }
    /// What the recorder said of itself beside the session, as its driver keeps it.
    var recorderFacts: RecorderFacts? { recorderDriver?.facts }

    public var counts: [String: GuideCounts] = [:]
    public var channels: [Channel] = []
    /// Every channel's name and logo, of every broadcasting type, so a reservation or a search result can
    /// say where it comes from.
    var channelNames: [String: String] = [:]
    var channelLogos: [String: Data] = [:]
    public var programs: [GuideProgramRow] = []
    /// How many reads of the guide from the cache are under way (`reloadFromCache`). While one is, what the
    /// guide lists is about to be replaced: see `GuideScreen.scroll`.
    public var guideReads = 0
    /// Counts the reads of the guide from the cache that went through. One follows every change of what the cache
    /// holds and of which stations are shown, and the guide's own tab turning to another day or type as well: what
    /// the search is asked again by (`SearchState.guideRequest`), more often than it needs and never less.
    var guideReadsDone = 0
    /// The last of the saves of which channels the guide shows and in what order (`ChannelsState.save`), each
    /// waiting for the one before it: a save carries the whole of the order, or the whole of what is hidden, so
    /// two quick changes arriving the wrong way round would undo the second. The model's and not a screen's: the
    /// screen can be opened again, or twice at once -- from the settings and over the guide -- while a save made
    /// on another is still out, and a list read before that save lands shows what it replaces, and writes that
    /// back with the next change made there.
    @ObservationIgnored var savingChannels: Task<Void, Never>?
    /// What the recorder in play said, as its host holds it (`RecorderSaid`), under the names the screens read.
    var reservations: [Reservation] { recorderHost.said.reservations }
    var reservationsRead: Date? { recorderHost.said.reservationsRead }
    public var titles: [RecordedTitle] { recorderHost.said.titles }
    var titlesLoaded: Bool { recorderHost.said.titlesLoaded }
    var reservationsByProgram: [String: Reservation] { recorderHost.said.reservationsByProgram }
    /// The recorders the last scan found, in the order they answered.
    public var found: [RecorderDescription] = []
    /// The televisions the last scan found, in the order they answered. A choice of recorder leaves them
    /// (`adopt`); a press and a change of recorder in play clear them, as they clear `found`.
    public var foundTelevisions: [TVSighting] = []
    public var scanning: (done: Int, total: Int)?
    /// What the last scan came to, said right under the button that started it. Kept apart from the devices'
    /// lines (`problem(for:)`), which the screens show as failures, and which a scan leaves as they are.
    public var scanOutcome: ScanOutcome?
    /// Set while a scan is taken to be held up by local network privacy -- the system's question is on screen,
    /// or was answered no -- its look through the subnet having been turned away (`scanForDevices`), so that
    /// the screens can say so and offer the Settings app.
    public var scanBlocked = false
    /// Whether レコーダーとテレビを探す is held back, with its small spinner, on every screen that has it: while a
    /// scan is under way and the notice about the permission is not up. Behind the notice the button is the
    /// reader's, and a press starts over (`scanForDevices` ends the scan under way). It is a new local
    /// network operation in the foreground, which is what puts the system's question up while the permission
    /// is undecided -- of one turned away in the background, "If, later on, the app performs a local network
    /// operation while in the foreground, the system presents the alert to the user as if this were the first
    /// local network operation" (TN3179). Whether a question left unanswered comes back so has not been seen.
    var scanHoldsTheButton: Bool { scanning != nil && !scanBlocked }
    /// Set when the recorder said nothing because local network privacy stopped the app asking. The app
    /// is then waiting for the permission rather than for the recorder; see `waitForPermission(at:)`.
    var connectBlocked: Bool { session.connectBlocked }
    /// Either of the two, or the television's connect waiting for the permission as the recorder's does:
    /// something the reader wants is waiting on the local network permission. Settings and the first screen
    /// show their notice by it, having no strip.
    public var lanBlocked: Bool { scanBlocked || connectBlocked || tv?.session.connectBlocked == true }
    /// The scan under way, kept so that leaving the tutorial or turning to the demo can stop it -- above all
    /// while it asks again behind the system's question, which could otherwise outlive the screen that asked.
    var scanTask: Task<Void, Never>?
    /// Counts scans, so that what an earlier one reports late is not taken for the one running now.
    var scanRun = 0
    /// Everything under way with the recorder, each with a line of its own, since work overlaps (`Activities`).
    var activities = Activities()
    /// What the app is doing with the recorder, for the strip and the screens to say. Nil when nothing is.
    public var busy: String? { activities.current }
    /// What the app is doing with the recorder alone, the television's lines left out (`televisionLines`): for
    /// the screens that speak of the recorder while they wait. Nil when nothing is.
    var recorderBusy: String? { activities.current(besides: televisionLines) }
    /// Set while the app is only waiting for the recorder to come back from a magic packet, or looking for it
    /// at another address after that (`RecorderDriver.findElsewhere`). Nothing is being written or read, so
    /// the screens leave alive what they can: a reservation made meanwhile goes to the queue.
    var waking: Bool { session.waking }
    /// Set once the recorder has been given every chance and did not answer. Nothing is asked of it again
    /// until the network this device is on changes or the reader asks: the answer would be the same, and
    /// each ask costs a timeout, one after another in a client that serialises its requests.
    var gaveUp: Bool { session.gaveUp }
    /// Set when the recorder answered that it is in network standby, so the caller can offer to wake it.
    var needsPower: Bool { recorderFacts?.needsPower == true }
    /// Set when the recorder answered nothing at all rather than answering with an error.
    var unreachable: Bool { session.unreachable }
    /// What stands between the reader and a guide, for the places that say it where the guide would be. With no
    /// cache, the phone's own line in front of the recorder's, since a guide that cannot be shown for want of the
    /// cache is not explained by what the recorder said; with the cache open, the recorder's in front, and the
    /// phone's when the recorder's is empty: the cache is not what is missing.
    var whyNothingToShow: String? {
        store == nil ? (phoneProblem ?? recorderHost.problem) : (recorderHost.problem ?? phoneProblem)
    }
    /// What went wrong with the phone's own cache: it could not be opened, or could not be read. A line of the
    /// phone's, apart from each device's (`problem(for:)`): no device said it, and nothing a device answers
    /// takes it away. It stands until the cache has been read (`reloadFromCache`).
    public var phoneProblem: String?
    /// The wired MAC a magic packet is sent to, which the recorder reports whenever it is reached. One the reader
    /// types is kept apart (`SessionState.typedMac`), and a packet goes to every one (`SessionState.macsToWake`).
    var mac: String? { session.mac }
    /// Where notification permission stands, for the settings to say. Nil until it has been read. The app
    /// changes it itself -- provisionally after the first connect, with the dialog when a reservation is
    /// queued -- and the reader can change it in the Settings app, so it is read again after each.
    public var notifications: NotificationPermission?

    var store: GuideStore?
    /// The recorder's client: the attempt's under way, or the last one's. Nil when the recorder has been let go of.
    var client: RecorderClient? { recorder.client as? RecorderClient }
    /// Opening the cache and reading it, shared by every caller of `start()` and by `connect()`.
    private var opening: Task<Void, Never>?
    /// Set once the first connect has been set going, so that it is set going once, however many screens
    /// call `start()`.
    private var launched = false
    /// What watches the network underneath, kept for as long as it is to watch (`watchNetwork`).
    var networkWatch: AnyObject?
    /// The demo's things while the demo lasts, nil otherwise: its devices, which hold what the reader has done to them
    /// -- a reservation made in the demo is still there after a reconnect -- and what is kept of them. A launch in the
    /// demo has them anew, and so no television. Set with the surroundings in play, by `turn(to:)`.
    var theDemo: DemoInPlay?
    /// Two connects at once would mean two clients, two magic packets and two conversations with a recorder
    /// that answers 503 to the second. The network monitor can fire at any moment, so this is not academic.
    var connecting: Bool { session.connecting }
    /// Set when the app went to the background, and cleared when it is back in front. See `wentToBackground`.
    var inBackground = false
    /// Whether the app is the one in front and taking touches (`ScenePhase.active`), as the first screen tells
    /// it at each change (`activeChanged`). Not the same as being out of the background: Control Centre and the
    /// app switcher take the app out of it without its going anywhere. Whether the system's question about the
    /// local network does has not been seen; the log's phase lines will say. Nothing goes by it: it is for the
    /// log of a scan for a recorder.
    var appIsActive = true
    /// Whether a bulk job is waiting between two steps for the app to come back (`BulkRuns.waitsForTheApp`), and
    /// whether the step under way has the time the system gives it once the reader leaves the app
    /// (`RecorderHost.holdsAStep`).
    var jobWaitsForTheApp: Bool { recorderHost.runs.waitsForTheApp }
    var holdsAStep: Bool { recorderHost.holdsAStep }
    /// The app's own surroundings, for the model's life; a test's in the unit tests. What is the app's and no device's
    /// goes by these in the demo as well: the screens' choices, the watcher of the network, and what the settings say
    /// and ask of notifications.
    let appSurroundings: Surroundings
    /// The surroundings in play: the app's own, or in the demo the demo's, made from them (`Surroundings.inTheDemo`).
    /// How a device is reached, what is kept of it, what goes on the LAN and whether the system is asked about
    /// notifications for it go by these, so that nothing asks whether it is the demo. What outlasts a turn and is of
    /// the devices in play as it began -- a link, a registration, what was told once -- notes them then.
    var surroundings: Surroundings
    var defaults: UserDefaults { appSurroundings.defaults }

    public init(surroundings: Surroundings) {
        let defaults = surroundings.defaults
        let apps = surroundings.withNobodyAtTheDemosTelevision
        // For the link's life, through the demo as well: the real devices', wherever the demo is on.
        let slot = SavedDevices(in: defaults).recorder.slot
        let demo = DemoData.on(in: defaults)
            ? DemoInPlay(answerDelay: surroundings.demoAnswerDelay, recorder: slot) : nil
        let inPlay = demo.map(apps.inTheDemo) ?? apps
        appSurroundings = apps
        theDemo = demo
        self.surroundings = inPlay
        let kept = inPlay.memory.of(slot), televisionKept = SavedDevices(in: inPlay.memory).television
        recorderGivesAGuide = GuideSourceChoice.recorderGivesAGuide(in: kept)
        savedRecorderProduct = kept.text(DefaultsKey.recorderProduct)
        savedViewingRefused = televisionKept.text(DefaultsKey.tvViewingRefused)
        savedTVStations = Self.tvStations(in: televisionKept)
        let days = GuideStore.broadcastDays()
        self.days = days
        // The address as saved, or the demo's, and nothing written while the model is made: the unit-test host
        // and a launch in the background make one too. The demo's is set here rather than in `start()`: the first
        // screen decides whether to show the tutorial by looking at whether a recorder is set, before `start()`.
        // The MACs are taken as saved even where no address is.
        let known = SavedRecorder(in: kept)
        recorder = DeviceLink(
            slot: slot, host: known.host ?? "",
            session: SessionState(mac: known.macs.wired, wirelessMac: known.macs.wireless,
                                  typedMac: known.macs.typed),
            driver: RecorderDriver(busyRetryDelay: surroundings.busyRetryDelay,
                                   powerOnLimit: surroundings.recorderPowerOnLimit,
                                   settlesOnceOn: surroundings.recorderSettlesOnceOn),
            environment: Self.nowhere)
        recorderHost = RecorderHost(link: recorder)
        // Anything else saved under these -- a type the app no longer offers, an order it has dropped -- is
        // left for the defaults above.
        if let saved = defaults.string(forKey: DefaultsKey.guideBroadcasting),
           GuideRefresh.broadcastingTypes.contains(saved) {
            broadcasting = saved
        }
        if let saved = defaults.string(forKey: DefaultsKey.reservationSort).flatMap(ReservationSort.init(rawValue:)) {
            reservationSort = saved
        }
        if let saved = defaults.string(forKey: DefaultsKey.recordingsSort).flatMap(TitleSort.init(rawValue:)) {
            titleSort = saved
        }
        guideMode = GuideMode(kept: defaults.string(forKey: DefaultsKey.guideMode))
        recordingsMode = RecordingsState.Mode(kept: defaults.string(forKey: DefaultsKey.recordingsMode))
        // What was written, held to the bounds a choice is held to, or the standard where nothing was. What was saved
        // is left as it was until a choice replaces it.
        if defaults.object(forKey: DefaultsKey.gridPointsPerMinute) != nil {
            gridScale = GuideGridScale.clamped(defaults.double(forKey: DefaultsKey.gridPointsPerMinute))
        }
        defaultQuality = DefaultQuality.current(in: defaults)
        guideOpensAt = defaults.string(forKey: DefaultsKey.guideOpenAt) ?? ""
        day = days.first ?? Date()
        recorder.environment = recorderLinkEnvironment()
        recorderHost.model = self
        recorder.owner = recorderHost
        makeTVLink()
    }

    var connected: Bool { session.connected }

    /// Bumped each time a connect reaches the recorder (`RecorderDriver.attach`), which is before it goes on to
    /// read the reservations and the guide. A count rather than a flag: see `WelcomeView`.
    var timesAttached: Int { session.timesAttached }

    /// True while the app is showing the invented recorder rather than a real one. Every screen says so, and
    /// the demo writes its guide to a database of its own, so nothing of it is left behind afterwards. By what the
    /// model holds rather than `DemoData.on(in:)`: that lives in UserDefaults, where no screen sees it change.
    public var demo: Bool { theDemo != nil }

    /// Whether the recorder in play gives a guide, as far as the app knows before a connect: as it said of itself when
    /// it was last taken up, and true while it never has. A copy of what is kept of it
    /// (`DefaultsKey.recorderGivesAGuide`), which no screen sees change, written with it
    /// (`recorderSaid(givesAGuide:)`) and read again as the demo begins and ends (`turn(to:)`).
    var recorderGivesAGuide: Bool

    /// What the recorder in play said it is when it was last taken up, nil while none has been since another was chosen
    /// or answered: a copy of what is kept of it (`DefaultsKey.recorderProduct`), as `recorderGivesAGuide` is, written
    /// with it (`RecorderHost.keepWhatItIs`) and let go of with it (`RecorderHost.forgetWhatItIs`).
    var savedRecorderProduct: String?

    /// The way of asking for a viewing reservation that the television in play has turned down as an operation it
    /// does not have, nil while it has turned none down so: a copy of what is kept of it
    /// (`DefaultsKey.tvViewingRefused`), as `savedRecorderProduct` is of the recorder's, written and let go of with it
    /// (`keep(viewingRefused:)`). What the screens go by is `televisionHasNoViewing`.
    var savedViewingRefused: String?

    /// The stations the television in play last listed, by their broadcasting type: a copy of what is kept of them
    /// (`DefaultsKey.tvStations`), as `savedViewingRefused` is, written and let go of with it (`keep(tvStations:)`).
    var savedTVStations: [String: [TVListedStation]] = [:]

    /// True while something is going on that a second request would only get in the way of. Waking is not
    /// one of them, on purpose -- see `waking`.
    var working: Bool { isBusy && !waking }

    /// Whether the recorder in play may be changed now: into the demo or out of it, or to another address.
    /// Not while anything is under way with the one in play: a connect or a load carries on with the client
    /// it started with, and what it reads lands on the screens of whichever recorder came after it. `busy`
    /// alone leaves gaps inside a connect, such as the check of the local network permission, so `connecting`
    /// counts as well, and so does the refresh of the guide a connect started, for the turns before its line is
    /// up (`RecorderHost.refreshesTheGuideAfterAConnect`). Nor while a bulk job runs, which is for the recorder
    /// it began with and walks the list it was started from. Nor while the recorder is being made sure of
    /// (`DeviceLink.ensureUp`), whose first ask has no line of its own: a recorder it wakes would be attached as
    /// whichever recorder is in play by then. The television's work does not count: it is on a client of its
    /// own.
    public var canChangeRecorder: Bool {
        !isBusy && !connecting && !recorderHost.refreshesTheGuideAfterAConnect && !jobRunning && wakeCheck == nil
    }

    /// True while there is no point asking the recorder anything: either nothing has been set up, or the
    /// last ask got silence. Every list guards on it, so that going out of range costs one timeout rather
    /// than one per screen.
    var offline: Bool { client == nil || unreachable }

    /// What says when the recorder's lists are to be read again: each time it changes, a connection made or the
    /// recorder no longer marked silent. Not `connected` alone, which turns true partway through a connect, while the
    /// recorder is still marked silent from before: a read set going by that finds nothing to ask, and is not tried
    /// again.
    public var recordersListsToRead: Bool { connected && !offline }

    /// Whether this device is on a different network from the one the last attempt was made on.
    var networkChanged: Bool { recorder.networkChanged }

    /// Bumped when the reader asks to be taken back to what is on now. A count rather than a flag, so that
    /// asking twice works.
    public var nowRequests = 0

    /// Bumped each time what a recorder said is let go of (`RecorderHost.timesForgotten`).
    public var timesForgotten: Int { recorderHost.timesForgotten }

    /// How many times the lists of `device` have been let go of (`timesForgotten`, `tvTimesForgotten`). What is
    /// open over one of its rows notes this as it is made and is over once it has moved: the row is the last
    /// device's from then on, and a button under it would send the row's number to the next one. A sheet closes
    /// (`done`), whichever screen opened it, and a reservation, a recording or a keyword condition picked for
    /// deletion is no longer picked. What becomes of the other device is nothing to the row, but for a recording
    /// picked, which the recorder's going takes whatever its device (`RecordingsState`).
    /// None ever were of a slot that is neither device's.
    func timesLetGo(of device: DeviceSlot) -> Int {
        if device == recorderSlot { return timesForgotten }
        return device == televisionSlot ? tvTimesForgotten : 0
    }

    /// Opens the cache and shows what is in it. Every screen awaits this before asking for anything, and
    /// only the first caller does the work.
    ///
    /// The first call also sets the first connect going, without waiting for it. Waiting was a deadlock when
    /// something the connect did awaited this in turn, so nothing `connect()` reaches may await this; it uses
    /// the `...Now` loads, which do not. Not waiting also lets a search, which needs nothing but the cache,
    /// answer at once rather than after half a minute of waking a recorder that is not there.
    public func start() async {
        // The days were worked out when the model was made, and a process the system started in the night
        // for the overnight run is still here when the app is opened in the morning.
        let moved = followTheClock()
        await openCache()
        if moved { await reloadFromCache() }
        guard !launched, store != nil else { return }
        launched = true
        Task { await self.connectFirstTime() }
        Task { await self.refreshGuideFromTVIfBehind() }
    }

    /// Shows the cached guide before touching the network, so something is on screen at once. Safe to
    /// await from anywhere, `connect()` included, because nothing in it goes near the recorder.
    func openCache() async {
        if opening == nil { opening = Task { await self.readCache() } }
        await opening?.value
    }

    private func readCache() async {
        guard store == nil else { return }
        do {
            store = try GuideStore(path: try guidePath(),
                                   busyTimeoutMilliseconds: surroundings.storeBusyTimeoutMilliseconds)
            // Invented programmes: for the screenshots, and for anyone without a recorder to hand. See
            // DemoData.
            if demo, let store {
                try? await DemoLineUp.seed(store, for: recorderSlot, beside: televisionSlot,
                                           logo: surroundings.demoLogo)
            }
            await reloadFromCache()
            // A guide cached by a build that searched only titles and descriptions is made searchable by its
            // details here, once, in place: fetching it again would need the recorder. The guide is on
            // screen by now, and a search made meanwhile waits for this rather than missing the cast.
            if let store { Task { _ = try? await store.updateSearchText() } }
        } catch {
            phoneProblem = GuideWords.cacheNotOpened(error)
        }
    }

    /// The database of whichever recorder is in play, the demo's or a real one's.
    func guidePath() throws -> String {
        Storage.guidePath(demo: demo, in: try surroundings.folder())
    }

    private func connectFirstTime() async {
        // Beside the recorder's rather than after it: neither device's silence holds the other up.
        let television = Task { await self.tv?.connect() }
        if !host.isEmpty { await connect() }
        await television.value
        // After the first attempt, not before it: the app's watcher (`NWPathMonitor`) reports the path it
        // already has as soon as it starts, and that would be a second connect racing the first.
        watchNetwork()
    }

    /// The check under way, so that everything asked for while it runs waits for its answer rather than
    /// sending a probe -- and a magic packet -- of its own.
    var wakeCheck: Task<NotUp?, Never>? { recorder.wakeCheck }

    /// How many downloads of the recorder's guide are under way. A count, so that one ending does not say the
    /// other has. The television's helper says its own (`TVHelperGuide.isFetching`).
    var guideDownloads = 0

    // MARK: - the recorder's own keyword conditions (おまかせ・まる録)

    public var recorderRules: [RecorderRule] { recorderHost.said.recorderRules }
    var recorderRulesLoaded: Bool { recorderHost.said.recorderRulesLoaded }
    var recorderRulesFailure: String? { recorderHost.said.recorderRulesFailure }

    /// Reservations made while the recorder could not be reached, waiting for it to answer.
    public var pending: [PendingReservation] = [] {
        didSet {
            pendingByProgram = ByProgram.of(pending)
            viewingPendingByProgram = ByProgram.of(pending, kind: .viewing)
        }
    }

    /// The same by the programme each is for, so that the guide, the search results and the programme's
    /// sheet can say it is waiting: the recordings alone.
    var pendingByProgram: [String: PendingReservation] = [:]
    /// The viewing reservations waiting, by their programmes, kept apart as the television's host keeps the ones
    /// it holds (`TVHost.viewingByProgram`).
    var viewingPendingByProgram: [String: PendingReservation] = [:]

    /// The ids of the waiting rows a delete is under way for, either device's, so that a row has one delete at
    /// a time (`deleteWaiting`).
    var deletingWaiting: Set<String> = []

    /// The strip's report of the recorder's sendings (`RecorderSaid.report`).
    var flushReport: String? { recorderHost.said.report }

    /// Set when another recorder has answered where the last one had been and nobody chose it
    /// (`RecorderHost.anotherTookOver`). The strip's close button and leaving the app clear it.
    var anotherTookOver: Bool {
        get { recorderHost.anotherTookOver }
        set { recorderHost.anotherTookOver = newValue }
    }

    /// How many reads of the recordings, and of the keyword conditions, are out (`RecorderHost.titleReads`).
    var titleReads: Int { recorderHost.titleReads }
    var conditionReads: Int { recorderHost.conditionReads }

    /// The recorder's bulk job under way or last run, as its host holds it (`RecorderHost.job`).
    public var job: BulkJob? { recorderHost.job }
    public var duplicates: [DuplicateSet] { recorderHost.said.duplicates }
    /// The duplicates view ticks and unticks copies here.
    var duplicatePicks: Set<RowKey> {
        get { recorderHost.said.duplicatePicks }
        set { recorderHost.said.duplicatePicks = newValue }
    }
    var unreadDuplicates: Int { recorderHost.said.unreadDuplicates }
    var summaries: [RowKey: String] { recorderHost.said.summaries }
    var fixedBlurbs: Set<Duplicates.Blurb> { recorderHost.said.fixedBlurbs }

    /// The eight days the recorder's guide covers, starting with the broadcast day on air, which until four
    /// in the morning is yesterday's. Kept rather than worked out each time they are read, and replaced by
    /// `followTheClock` only when that first day changes, so that the day strip keeps its chips and its place.
    public var days: [Date]
}

// MARK: - what the reader chooses on the screens, kept between launches

/// The two kept choices that are checked as they are written, the grid's scale and the default mode, and set nowhere
/// else: what is `private(set)` can be set in this file alone.
extension AppModel {
    /// Keeps the grid's scale, held to its bounds: what a pinch comes to.
    public func keep(gridScale scale: Double) {
        let held = GuideGridScale.clamped(scale)
        gridScale = held
        defaults.set(held, forKey: DefaultsKey.gridPointsPerMinute)
    }

    /// A zoom button: the scale kept a step larger (`growing`) or smaller, held to its bounds.
    public func zoomGrid(growing: Bool) {
        keep(gridScale: gridScale * (growing ? GuideGridScale.step : 1 / GuideGridScale.step))
    }

    /// 既定の録画モード chosen: kept where the recorder records in it, and nothing done otherwise.
    public func choose(defaultQuality code: String) {
        guard RecorderDriver.recordsIn.contains(code) else { return }
        defaultQuality = code
        defaults.set(code, forKey: DefaultsKey.defaultQuality)
    }
}

extension AppModel {
    /// 録画先 as a sheet says it: a picker over `choices` standing on `picked` while there is a disk to choose, and
    /// otherwise `alone` as a value, or nothing. The programme's 録画予約, the keyword condition's form and a
    /// reservation's sheet say it alike; what a pick does is each sheet's.
    public struct DiskRow: Equatable, Sendable {
        /// A disk of the picker: what is sent for it, and its name (`RecorderDisk.label`).
        public struct Choice: Equatable, Sendable {
            public var destination: String
            public var label: String
        }
        public var choices: [Choice]
        public var picked: String
        public var alone: String?
    }

    /// 録画先 on a sheet that makes something new on the recorder, `chosen` being what the reader picked, kept as
    /// picked (`ProgramSheetState.chosenDisk`, `RecorderRuleSheetState.chosenDisk`): a picker while a USB disk that
    /// takes recordings is known (`diskChoices`), standing on the internal disk until another is picked; once the
    /// picker has gone, the disk picked as a value, one let go of since still named and refused when it is sent
    /// rather than swapped for another; nothing in a home with no USB disk, where nothing is picked.
    public func newDiskRow(chosen: String?) -> DiskRow {
        let choices = diskChoices.map(DiskRow.Choice.init)
        return DiskRow(choices: choices, picked: diskOffered(chosen),
                       alone: choices.isEmpty ? chosen.map(diskLabel) : nil)
    }
}

extension AppModel.DiskRow.Choice {
    init(_ disk: RecorderDisk) {
        self.init(destination: disk.destination, label: RecorderDisk.label(disk.destination, named: disk.name))
    }
}
