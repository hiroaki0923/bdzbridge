import Foundation
import RecorderKit

// A test about one recorder or one television is about the first of its kind, as a home that has never had another
// has it. The package has nothing stand for that device by itself: whoever makes a client, a link or a row says which
// saved device it is for. Here it is said once for such tests, each of these being the package's own with the first
// device's slot handed in. A test about any other slot hands its own.

public extension RecorderClient {
    init(host: String, transport: any HTTPTransport = URLSessionTransport(), upnpPort: Int = Upnp.port,
         streamPort: Int? = nil, busyRetryDelay: ClosedRange<Double> = 0.5...1,
         slotSettling: SlotSettling = .afterAWaking, clientName: String? = nil) {
        self.init(host: host, slot: .recorder, transport: transport, upnpPort: upnpPort, streamPort: streamPort,
                  busyRetryDelay: busyRetryDelay, slotSettling: slotSettling, clientName: clientName)
    }
}

public extension ScalarClient {
    init(host: String, transport: any HTTPTransport, credentials: any TVCredentialStore) {
        self.init(host: host, slot: .tv, transport: transport, credentials: credentials)
    }
}

public extension TVHelperClient {
    init(host: String, port: Int = TVHelperClient.port, transport: any HTTPTransport,
         tokens: any TVHelperTokenStore) {
        self.init(host: host, slot: .tv, port: port, transport: transport, tokens: tokens)
    }
}

public extension DeviceLink {
    /// The first television's for its driver, and the first recorder's for any other.
    convenience init(host: String, session: SessionState, driver: any LinkDriver, environment: LinkEnvironment) {
        self.init(slot: driver is TVDriver ? .tv : .recorder, host: host, session: session, driver: driver,
                  environment: environment)
    }
}

public extension GuideStore {
    @discardableResult
    func replace(_ services: [GuideService], broadcasting: String, from recorder: RecorderDescription? = nil,
                 at now: Date = Date()) throws -> Int {
        try replace(services, broadcasting: broadcasting, from: recorder, givenBy: .recorder, at: now)
    }

    func noteNoGuide(broadcasting: String, from recorder: RecorderDescription? = nil, at now: Date = Date()) throws {
        try noteNoGuide(broadcasting: broadcasting, from: recorder, notHadBy: .recorder, at: now)
    }

    func replaceLogos(_ logos: [StationLogo], broadcasting: String,
                      from recorder: RecorderDescription? = nil) throws {
        try replaceLogos(logos, broadcasting: broadcasting, from: recorder, givenBy: .recorder)
    }

    func replaceLogos(_ logos: [(serviceID: Int, channelNo: Int, png: Data)], broadcasting: String,
                      from recorder: RecorderDescription? = nil) throws {
        try replaceLogos(logos, broadcasting: broadcasting, from: recorder, givenBy: .recorder)
    }

    func owner() throws -> String? { try owner(of: .recorder) }

    func recognises(_ description: RecorderDescription) throws -> Recognition {
        try recognises(description, in: .recorder)
    }

    @discardableResult
    func claim(for description: RecorderDescription, holdingTheQueueWith reason: String? = nil,
               knownToBeAnother: Bool = false) throws -> Recognition {
        try claim(for: description, in: .recorder, holdingTheQueueWith: reason, knownToBeAnother: knownToBeAnother)
    }

    func knownUSBDisk() throws -> RecorderDisk? { try knownUSBDisk(in: .recorder) }

    func keep(knownUSBDisk disk: RecorderDisk?) throws { try keep(knownUSBDisk: disk, in: .recorder) }
}

public extension GuideRefresh {
    static func staleTypes(_ counts: [String: GuideCounts], now: Date = Date(),
                           types: [String] = broadcastingTypes) -> [String] {
        staleTypes(counts, of: .recorder, now: now, types: types)
    }

    static func staleTypes(_ counts: [String: GuideCounts], since moment: Date,
                           types: [String] = broadcastingTypes) -> [String] {
        staleTypes(counts, of: .recorder, since: moment, types: types)
    }
}

public extension PendingQueue {
    static func hasSomethingToSend(_ waiting: [PendingReservation], now: Date = Date()) -> Bool {
        hasSomethingToSend(waiting, for: .recorder, now: now)
    }
}

public extension PendingReservation {
    init(request: ReservationRequest, serviceName: String, queuedAt: Date = Date(), problem: String? = nil,
         hold: Hold? = nil, kind: Reservation.Kind = .recording) {
        self.init(request: request, serviceName: serviceName, queuedAt: queuedAt, problem: problem, hold: hold,
                  target: .recorder, kind: kind)
    }
}

public extension XsrsParse {
    static func reservation(_ item: XmlNode) -> Reservation? { reservation(item, of: .recorder) }

    static func title(_ item: XmlNode) -> RecordedTitle? { title(item, of: .recorder) }
}

public extension TVScheduleRow {
    func reservation(now: Date = Date()) -> Reservation? { reservation(on: .tv, now: now) }
}

public extension ToldOnce {
    /// By the television's words, as most tests of the rule ask it.
    func after(_ sending: NoScreenSending, waiting: [PendingReservation]?, before nextRun: Date, now: Date,
               naming device: String?, registration: Date? = nil,
               refusedForTheCookieBefore: Bool = false) -> (notices: NoScreenNotices, told: ToldOnce) {
        after(sending, waiting: waiting, before: nextRun, now: now, naming: device, words: .of(.tv),
              registration: registration, refusedForTheCookieBefore: refusedForTheCookieBefore)
    }

    func afterTheScreensSent(waiting: [PendingReservation], now: Date = Date()) -> ToldOnce? {
        afterTheScreensSent(waiting: waiting, now: now, words: .of(.tv))
    }
}

public extension NoScreenWords {
    static let recorder = NoScreenWords.of(.recorder)
    static let television = NoScreenWords.of(.tv)
}

public extension KeptOnce {
    static func recorder(in store: any KeptData) -> KeptOnce { KeptOnce(of: .recorder, in: store) }

    static func television(in store: any KeptData) -> KeptOnce { KeptOnce(of: .tv, in: store) }
}

public extension BulkJob {
    /// A job over the first recorder's recordings.
    init(kind: Kind, total: Int, done: Int = 0, changed: [RowKey] = [], skipped: [Skip] = [],
         cancelled: Bool = false, stopped: RunStop? = nil, finished: Bool = false) {
        self.init(kind: kind, total: total, done: done, changed: changed, skipped: skipped, cancelled: cancelled,
                  stopped: stopped, stoppedOn: .recorder, devices: [.recorder], finished: finished)
    }
}

public extension RecorderDriver {
    nonisolated static func outcome(of kind: RunKind, done: Int, changed: Int, passedOver: Int, cancelled: Bool,
                                    stopped: RunStop?) -> String {
        outcome(of: kind, done: done, changed: changed, passedOver: passedOver, cancelled: cancelled,
                stopped: stopped, on: .recorder)
    }
}
