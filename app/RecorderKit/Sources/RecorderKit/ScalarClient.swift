import Foundation

/// One Sony BRAVIA on the LAN, through its own control API: JSON-RPC over plain HTTP on port 80,
/// `POST /sony/<service>` with `{"method", "id", "params", "version"}`. Every answer comes back as HTTP 200, the
/// method's errors included, except 401 from the registration and 403 for a request without a working cookie.
///
/// One request at a time, as with the recorder: the television has been seen to answer several at once, but
/// the app has no need of more. The cookie is read from the store for each request and sent by
/// hand; the transport keeps none of its own (`URLSessionTransport.withoutCookies`).
public actor ScalarClient {
    public nonisolated let host: String
    /// When the television last answered anything, an error included.
    public private(set) var lastAnswer: Date?

    private let transport: any HTTPTransport
    private let credentials: any TVCredentialStore
    private let queue = SerialQueue()
    /// How many requests have been handed to the queue and are not back (`SerialQueue.inLine`): the one going,
    /// and those waiting behind it. Read by the tests, which wait for a request to be queued behind another.
    nonisolated var requestsInLine: Int {
        get async { await queue.inLine }
    }
    /// When the cookie in the store arrived (`TVCredentials.cookieReceived`), nil with none: what changes with
    /// each registration, and with each renewal.
    nonisolated var cookieReceived: Date? { credentials.load()?.cookieReceived }
    private var nextID = 1
    /// The version this television is asked a use in, and whether it has answered in it: an older television
    /// answers error 12 or 14 to a version it does not have (`ScalarError.versionNotThere`). A use that is not here
    /// is asked in its newest (`inItsVersion`).
    private var speaks: [TVCall: (version: String, answered: Bool)] = [:]
    /// For a request with no timeout of its own. The television answers in a fraction of a second, in standby
    /// as well, so this is generous.
    static let timeout: TimeInterval = 10
    /// For the short ask of whether a television is there, and which: at a connect and at the check before an
    /// operation, before a registration, before the queue is sent or the guide fetched with no link, and of an
    /// address typed by hand. A television that is off the network says nothing at all, so this is the whole wait
    /// before that is concluded.
    public static let probeTimeout: TimeInterval = 5

    /// Its place among the clients of the link that made it, nil for a client made outside any link
    /// (`LinkClients`).
    nonisolated let place: LinkPlace?

    /// The saved television the client is for: its rows say it, and it is sent what waits for it.
    public nonisolated let slot: DeviceSlot

    public init(host: String, slot: DeviceSlot, transport: any HTTPTransport, credentials: any TVCredentialStore) {
        self.init(host: host, slot: slot, transport: transport, credentials: credentials, madeBy: nil)
    }

    /// A client of a link's, given its place among the clients the link has made (`clients`).
    init(host: String, slot: DeviceSlot, transport: any HTTPTransport, credentials: any TVCredentialStore,
         madeBy clients: LinkClients?) {
        place = clients?.enrol()
        self.host = host
        self.slot = slot
        self.transport = transport
        self.credentials = credentials
    }

    // MARK: - what needs no registration

    /// `standby` or `active`. Active is not the same as a lit screen.
    public func powerStatus(timeout: TimeInterval? = nil) async throws -> String {
        let result = try await call(.power, timeout: timeout)
        guard let status = (result as? [[String: Any]])?.first?["status"] as? String else {
            throw TVCall.power.unreadable
        }
        return status
    }

    public func interface(timeout: TimeInterval? = nil) async throws -> TVInterface {
        let result = try await call(.interface, timeout: timeout)
        guard let fields = (result as? [[String: Any]])?.first else {
            throw TVCall.interface.unreadable
        }
        return TVInterface(productCategory: fields["productCategory"] as? String ?? "",
                           productName: fields["productName"] as? String ?? "",
                           modelName: fields["modelName"] as? String ?? "",
                           interfaceVersion: fields["interfaceVersion"] as? String ?? "")
    }

    /// The MAC the television wakes on, which is also what tells it from any other: nil when it gives none.
    public func wakeOnLANAddress(timeout: TimeInterval? = nil) async throws -> String? {
        let result = try await call(.supportedFunctions, timeout: timeout)
        guard let rows = (result as? [[[String: Any]]])?.first else {
            throw TVCall.supportedFunctions.unreadable
        }
        return rows.first { $0["option"] as? String == "WOL" }?["value"] as? String
    }

    /// What is at the address: `getPowerStatus`, then `getInterfaceInformation`, neither of which needs a
    /// registration or changes anything on the television. Silence is nothing there, and so is an address
    /// nothing can be sent to. Whatever else goes wrong came from something that answered, and that is no
    /// television; nor is one that names another category than `tv`.
    public func presence(timeout: TimeInterval = probeTimeout) async -> TVPresence {
        do {
            let power = try await powerStatus(timeout: timeout)
            let television = try await interface(timeout: timeout)
            guard television.isTelevision else { return .notATelevision }
            return power == "standby" ? .standby(model: television.modelName) : .on(model: television.modelName)
        } catch let error as ScalarError where error.failure == .silent || error.failure == .badAddress {
            return .nothing
        } catch {
            return .notATelevision
        }
    }

    // MARK: - registration

    public enum Registration: Sendable, Equatable {
        /// A cookie came with the answer, and has been saved: the store holds a cookie for the client id that it
        /// did not hold before, this one or a renewal of the same registration saved since.
        case registered
        /// The television asked for its PIN (HTTP 401), which it shows on its screen when it can.
        case pinNeeded
    }

    /// `actRegister`, with nothing on it but the PIN when there is one. Unregistered, the television answers
    /// 401 and puts a PIN on its screen -- not always: whether it does depends on what the television is doing
    /// -- and the same request with the PIN registers. In standby it shows nothing and answers no 401: the
    /// request is turned down with error 40005, which is thrown as any error of a method is, and no cookie
    /// comes. Registered, it answers with a new cookie without a
    /// PIN, in standby as well, and the cookies given before stay good: which is why nothing else is sent, a
    /// cookie included -- a renewal carrying one ends it before its answer arrives, and a request already out
    /// with it would then be refused as if nothing had been registered.
    ///
    /// A save after which the store holds no cookie for `clientID` that it did not hold before (`keep`) throws
    /// `NotKept`: the television has registered the app, but every request still sends what the store held before.
    public func register(clientID: String, nickname: String, pin: String?) async throws -> Registration {
        guard let cookie = try await actRegister(clientID: clientID, nickname: nickname, pin: pin) else {
            return .pinNeeded
        }
        guard keep(cookie, for: clientID) else { throw NotKept() }
        return .registered
    }

    /// Once the cookie a registration was answered with is saved, the store holds no cookie for its client id
    /// that it did not hold before: it kept nothing, as a Keychain that cannot write keeps nothing and says
    /// nothing (`TVCredentialStore.save`).
    public struct NotKept: Error, Equatable {}

    /// The steps of registering, and what each failure is said as: with no PIN at first, when the television
    /// answers by putting its PIN on its screen, and then with the PIN the reader read there, under the same
    /// client id. The MAC is read first, with the short `timeout`: it tells this television from any other
    /// afterwards, and reading it needs no registration, so a television that does not answer is found out
    /// before a PIN is asked for. Never throws: what went wrong is the sentence to show.
    ///
    /// `expecting` is the MAC of the television saved, nil when none is. Another television is refused before
    /// anything is asked to register, by the rule an attach tells a television from another by
    /// (`SessionState.recognition`): it would not be taken up once registered, and no PIN is to come up on a
    /// panel for a registration the app then refuses. A television that gives no MAC is taken for the one
    /// expected, as an attach takes it.
    public func enrol(clientID: String, nickname: String, pin: String?, expecting: String? = nil,
                      timeout: TimeInterval = probeTimeout) async -> TVEnrolment {
        do {
            let mac = try await wakeOnLANAddress(timeout: timeout).flatMap(WakeOnLan.normalise)
            let expected = expecting.map { WakeOnLan.normalise($0) ?? $0 }
            guard SessionState.recognition(of: mac ?? "", knownAs: expected) != .another else {
                return .failed(Self.anotherTelevision)
            }
            switch try await register(clientID: clientID, nickname: nickname, pin: pin) {
            case .pinNeeded: return .pinNeeded
            case .registered: return .registered(mac: mac)
            }
        } catch is NotKept {
            return .failed(Self.registrationNotKept)
        } catch let error as any DeviceError where error.failure == .needsPower {
            // Its display went off after it was found on: it shows no PIN then, and turns the request down.
            return .failed(Self.screenIsOff)
        } catch {
            return .failed(DeviceFailure.explanation(of: error))
        }
    }

    /// Said when a registration is turned down because the television shows nothing to read a PIN from.
    public static let screenIsOff = "テレビの画面が消えているため、登録できませんでした。"
        + "テレビの電源を入れて、放送を映してから、もう一度お試しください。"

    /// Said when the television registered the app and the phone could not keep what it gave (`NotKept`):
    /// nothing of the registration kept before has changed.
    public static let registrationNotKept = "テレビへの登録をこの端末に保存できませんでした。もう一度登録してください。"

    /// Said when the television at the address is not the one saved, and nothing was registered. "Answered as
    /// another" and not "is another": which MAC a television gives on Wi-Fi rather than a cable has not been
    /// seen, so the one saved may be refused after it moved from the one to the other.
    public static let anotherTelevision = "このアドレスの機器は、追加してあるテレビとは別のテレビとして応答しました。"
        + "別のテレビを使うときは、先に「テレビを外す」でいまのテレビを外してください。"

    /// A new cookie for the registration in the store: `register` with no PIN. Kept only while the store still
    /// holds that registration, so that one taken away while the request was out stays away. Whether it was kept:
    /// not when the store holds no cookie for the client id that it did not hold before the save, which leaves the
    /// cookie before in hand, renewed again at the next connect.
    @discardableResult
    public func renew(nickname: String) async throws -> Bool {
        guard let clientID = credentials.load()?.clientID,
              let cookie = try await actRegister(clientID: clientID, nickname: nickname, pin: nil),
              credentials.load()?.clientID == clientID else { return false }
        return keep(cookie, for: clientID)
    }

    /// The request itself: the cookie it was answered with, or nil when the television asked for its PIN.
    private func actRegister(clientID: String, nickname: String,
                             pin: String?) async throws -> (value: String, maxAge: TimeInterval?)? {
        var headers = ["Content-Type": "application/json"]
        if let pin {
            headers["Authorization"] = "Basic " + Data(":\(pin)".utf8).base64EncodedString()
        }
        let params: [Any] = [["clientid": clientID, "nickname": nickname, "level": "private"],
                             [["value": "no", "function": "WOL"]]]
        let use = TVCall.register
        let response = try await send(use.service.rawValue, use.method, version: use.newest, params: params,
                                      headers: headers, timeout: nil)
        if response.statusCode == 401 { return nil }
        _ = try Self.result(of: response, method: use.method, version: use.newest)
        guard let cookie = response.header("Set-Cookie").flatMap(Self.authCookie) else {
            throw use.unreadable
        }
        return cookie
    }

    /// Saves the cookie with when it arrived, and whether the store holds it then: read back, a cookie for this
    /// client id that the store did not hold before the save, by the cookie or by when it arrived, the two
    /// written anew here. Not by the cookie alone, which a television answering with the value it gave before
    /// would match after a save that kept nothing; a save that kept nothing leaves what was held before. Not by
    /// what was saved alone either: the store is shared, and another client may renew the same registration
    /// between the save and the read, whose cookie is as good as this one.
    /// A save says nothing of how it went (`TVCredentialStore.save`); this is how one that kept nothing is found.
    private func keep(_ cookie: (value: String, maxAge: TimeInterval?), for clientID: String) -> Bool {
        let before = credentials.load()
        credentials.save(TVCredentials(clientID: clientID, cookie: cookie.value, cookieReceived: Date(),
                                       cookieMaxAge: cookie.maxAge))
        guard let held = credentials.load(), held.clientID == clientID, held.cookie != nil,
              held.cookieReceived != nil else { return false }
        return held.cookie != before?.cookie || held.cookieReceived != before?.cookieReceived
    }

    /// The `auth` cookie of a `Set-Cookie` value, and its Max-Age. The Expires beside it is in a form of the
    /// television's own, and is not read.
    static func authCookie(_ header: String) -> (value: String, maxAge: TimeInterval?)? {
        let parts = header.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first, first.hasPrefix("auth=") else { return nil }
        let value = String(first.dropFirst("auth=".count))
        guard !value.isEmpty else { return nil }
        let maxAge = parts.first { $0.lowercased().hasPrefix("max-age=") }
            .flatMap { TimeInterval($0.dropFirst("max-age=".count)) }
        return (value, maxAge)
    }

    // MARK: - what needs a registration

    /// Asks `use` in the version this television has, by `ask`, which is handed the version: the one remembered, or
    /// the newest. Answered that the television has not that version (`ScalarError.versionNotThere`), it is asked in
    /// the next older, which is remembered at once for this client: whatever that one then meets, silence included,
    /// the version turned down is not asked for again. With none older the error is thrown, as any other is. So is
    /// one after an answer in that version: the television has it, and a reservation is not to go by its times
    /// (`TVCall.reservesByTimes`) for one stray error. With the answer, the version it came in.
    private func inItsVersion<Answer>(
        _ use: TVCall, _ ask: (String) async throws -> Answer
    ) async throws -> (answer: Answer, version: String) {
        var version = speaks[use]?.version ?? use.newest
        while true {
            do {
                let answer = try await ask(version)
                speaks[use] = (version, answered: true)
                return (answer, version)
            } catch let error as ScalarError where error.versionNotThere {
                guard speaks[use]?.answered != true, let older = use.older(than: version) else { throw error }
                speaks[use] = (older, answered: false)
                version = older
            }
        }
    }

    /// The USB disk: `usb:recStorage`. Version 1.1 only; 1.0 answers error 12. Nil for a television that has not
    /// 1.1 either (`ScalarError.versionNotThere`): an older one, which has no way to say its disk (a 2014 set lists
    /// no `getStorageList` at all, and a 2015 set answered it with error 12), and whose disk is then not known
    /// either way.
    public func storage() async throws -> TVStorage? {
        let result: Any
        do {
            result = try await authenticated(.disk, params: [["uri": "usb:recStorage"]])
        } catch let error as ScalarError where error.versionNotThere {
            return nil
        }
        guard let row = (result as? [[[String: Any]]])?.first?.first else {
            throw TVCall.disk.unreadable
        }
        return TVStorage(mounted: row["mounted"] as? String == "mounted",
                         freeMB: row["freeCapacityMB"] as? Int, totalMB: row["wholeCapacityMB"] as? Int)
    }

    /// What the television is set to record, and the reminders to watch it lists among them, in its own
    /// order: the reservations were seen newest first, and the one reminder ever seen came after them, which
    /// says little of where reminders go. Version 1.1. One request for 130 rows, the most it is said to
    /// hold, and never a second: what `stIdx` counts from has not been measured. A row without what every row
    /// has is left out (`TVScheduleRow.init`), as the recorder's are.
    ///
    /// An older television has the method in 1.0 alone, and answers error 12 or 14 to 1.1
    /// (`ScalarError.versionNotThere`): it is asked in 1.0 then, the same parameters, and its rows carry no
    /// `eventId`. The next read goes straight to 1.0 (`inItsVersion`).
    func schedules() async throws -> [TVScheduleRow] { try await schedulesAndHow().rows }

    /// The same read, with how the television reserves, by the version it listed them in: whether by their times
    /// alone (`TVCall.reservesByTimes`), which a list with no rows in it says as well.
    func schedulesAndHow() async throws -> (rows: [TVScheduleRow], byTimes: Bool) {
        let (rows, version) = try await inItsVersion(.reservations) { try await self.schedules(version: $0) }
        return (rows, TVCall.reservesByTimes(listingIn: version))
    }

    /// The reservations as `getScheduleList` in `version` lists them: 1.1, or 1.0 on an older television.
    func schedules(version: String) async throws -> [TVScheduleRow] {
        let result = try await authenticated(.reservations, version: version, params: [["stIdx": 0, "cnt": 130]])
        guard let rows = (result as? [Any])?.first as? [Any] else {
            throw TVCall.reservations.unreadable
        }
        return rows.compactMap { ($0 as? [String: Any]).flatMap { TVScheduleRow($0) } }.map { row in
            var row = row
            row.listedByTimes = TVCall.reservesByTimes(listingIn: version)
            return row
        }
    }

    /// Takes a reservation off the television: the row as it was read (`TVScheduleRow.deletion`), in a list of
    /// its own inside the parameters. One row to a request is all that has ever been sent. One request removes
    /// a repeating reservation whole. A row the television no longer has is answered with error 41200, an id
    /// it never gave as well. Nothing is sent a second time for silence: the first may have arrived.
    ///
    /// An older television has the method in 1.0 alone, and answers error 12 or 14 to 1.1: the same row is sent to it
    /// in 1.0, as the one object of the parameters rather than in a list, and so is the next (`inItsVersion`).
    func deleteSchedule(_ row: TVScheduleRow) async throws {
        _ = try await inItsVersion(.deleteReservation) { try await self.deleteSchedule(row, version: $0) }
    }

    /// The delete in `version`: 1.1, the row in a list of its own inside the parameters, or 1.0, the row alone.
    func deleteSchedule(_ row: TVScheduleRow, version: String) async throws {
        _ = try await authenticated(.deleteReservation, version: version,
                                    params: version == "1.0" ? [row.deletion] : [[row.deletion]])
    }

    /// How many stations a page of the list is asked for: what a television has been seen to give in one
    /// answer of this version of the method.
    static let stationsToAPage = 50
    /// The most pages one list is read for: a thousand stations, more than any kind of broadcast has. A
    /// television whose pages did not move on with `stIdx` would otherwise be asked for ever.
    static let stationPages = 20

    /// The stations of one broadcasting type, in the television's order, read a page at a time: a page of
    /// fifty rows is followed by the one after it, and a shorter one ends the list.
    ///
    /// A page asked for past the end of a list is an empty one: a television answered no rows there. So a
    /// list whose last page is exactly fifty ends on the empty page after it, as any short page ends one,
    /// and an error is thrown like any other: none is the end of a list.
    ///
    /// Any failure on any page throws, and nothing is handed back of the pages read before it: a list cut
    /// short would say of every station after the cut that the television does not have it. A list that has
    /// not ended after `stationPages` is not one that was read, and throws as an answer that cannot be read.
    func stations(of broadcastingType: Int) async throws -> [TVStation] {
        try await stations(of: broadcastingType, after: stationPage(of: broadcastingType, from: 0))
    }

    /// The same list, read on from its first page: `first` is the page at nought, as `stationPage` gave it.
    /// For whoever has to tell a failure on the first page from one further on, and so asks for that page
    /// itself: the pages after it are asked for here, each once, by the rules above.
    func stations(of broadcastingType: Int,
                  after first: (stations: [TVStation], rows: Int)) async throws -> [TVStation] {
        var stations = first.stations
        var rows = first.rows
        var index = 0
        for _ in 1..<Self.stationPages {
            guard rows >= Self.stationsToAPage else { return stations }
            index += rows
            let page = try await stationPage(of: broadcastingType, from: index)
            stations += page.stations
            rows = page.rows
        }
        guard rows < Self.stationsToAPage else { throw TVCall.stations.unreadable }
        return stations
    }

    /// One page of the stations of a broadcasting type, from the row at `index`: `avContent.getContentList`
    /// 1.0 with `{source, stIdx, cnt}`, which a television answers in standby. `rows` is how many it sent,
    /// which is what says whether a page follows: a row that is no station (`TVStation.init`) is left out of
    /// `stations` and counted all the same. A type the television has no source for has no stations, and
    /// nothing is asked.
    func stationPage(of broadcastingType: Int, from index: Int) async throws -> (stations: [TVStation], rows: Int) {
        guard let source = TVStation.source(of: broadcastingType) else { return ([], 0) }
        let asked: [String: Any] = ["source": source, "stIdx": index, "cnt": Self.stationsToAPage]
        let result = try await authenticated(.stations, params: [asked])
        guard let rows = (result as? [Any])?.first as? [Any] else {
            throw TVCall.stations.unreadable
        }
        let stations = rows.compactMap { row in
            (row as? [String: Any]).flatMap { TVStation($0, broadcastingType: broadcastingType) }
        }
        return (stations, rows.count)
    }

    /// What the television would stop recording if `body` were reserved on it:
    /// `recording.getConflictScheduleList` 1.0, which changes nothing there. The rows it names, each read as
    /// a row of the list is (`TVScheduleRow.init`; one here has seven fields) -- and every one of them,
    /// whatever its type: only recordings have been seen named, and what a reminder named here means is the
    /// caller's to say. An empty list is nothing lost. An answer that is no list throws, and so does one with
    /// a row that cannot be read: left out, it would pass for a reservation that costs nobody anything.
    func wouldPushOut(_ body: TVReservationBody) async throws -> [TVScheduleRow] {
        let result = try await authenticated(.clash, params: [body.asking])
        guard let named = (result as? [Any])?.first as? [Any] else {
            throw TVCall.clash.unreadable
        }
        return try named.map { row in
            guard let row = (row as? [String: Any]).flatMap({ TVScheduleRow($0) }) else {
                throw TVCall.clash.unreadable
            }
            return row
        }
    }

    /// Reserves `body` on the television: `recording.addSchedule` 1.1, the version that follows a programme
    /// by its id. The answer names no reservation: what was made is read from the list afterwards. The same
    /// station, start and programme a second time is answered with error 41222, whatever the repeat, and a
    /// reminder sent a second time with 41230 (`reminderThere`). Nothing is sent a second time for silence: the
    /// first may have arrived.
    ///
    /// All the answer says is a number, its `annotation`, and that is what is handed back: nil when the
    /// answer has none. Every create a television has taken answered 0, the one that cost another
    /// reservation its recording included, so what another number means is not known, and nothing is made
    /// to depend on it: it is there for whoever sends a create to see what came back.
    @discardableResult
    func addSchedule(_ body: TVReservationBody) async throws -> Int? {
        let result = try await authenticated(.create, params: [body.creating])
        return (result as? [[String: Any]])?.first?["annotation"] as? Int
    }

    /// Reserves `body` by its times alone: `recording.addSchedule` 1.0, which an older television has in place
    /// of 1.1, and one that has 1.1 takes as well: how a reservation with no programme is made on either. No
    /// programme id is sent, so the television does not follow the programme: what is made is a reservation of
    /// those times on that station. `quality` is sent where it is given: the version's signature lists one, but
    /// a television took a reservation without it and listed it in DR, as it does one made in 1.1, so the app
    /// sends none. The title sent is kept, where 1.1's is replaced by the television's own.
    @discardableResult
    func addSchedule(byTime body: TVReservationBody, quality: String? = nil) async throws -> Int? {
        var fields = body.asking.merging(["type": "recording"]) { $1 }
        if let quality { fields["quality"] = quality }
        let result = try await authenticated(.createByTimes, params: [fields])
        return (result as? [[String: Any]])?.first?["annotation"] as? Int
    }

    /// Changes the repeat of a reservation the television holds, and the times of one made by its times, in place:
    /// `recording.addSchedule` 1.2, the version that takes the list's id, sent the row as it was read with the repeat
    /// in the television's spelling (`TVScheduleRow.changing(to:startDateTime:durationSec:)`). Never a delete and a
    /// create: the programme stays reserved throughout. A television sent such a change changed the row, keeping its
    /// id and the length of its list; sent an id it no longer had, it answered with error 41200 and made nothing.
    /// Nothing is sent a second time for silence: the first may have arrived.
    ///
    /// The answer is read as a create's is (`addSchedule`): the number it says, nil when it says none. What
    /// became of the row is read from the list afterwards.
    ///
    /// `startDateTime`, as the television spells one (`TVReservationBody.start(_:)`), and `durationSec` are sent in
    /// place of the row's own where they are given. A television was seen to take each alone; the two in one request
    /// have not been sent to one.
    @discardableResult
    func changeSchedule(_ row: TVScheduleRow, repeatType: String, startDateTime: String? = nil,
                        durationSec: Int? = nil) async throws -> Int? {
        let fields = row.changing(to: repeatType, startDateTime: startDateTime, durationSec: durationSec)
        let result = try await authenticated(.change, params: [fields])
        return (result as? [[String: Any]])?.first?["annotation"] as? Int
    }

    // MARK: - the recordings on its disk

    /// Where a television keeps what it recorded: its USB disk, as a content list's source.
    static let recordingsSource = "usb:recStorage"
    /// How many recordings a page of the list is asked for: what a television was read at.
    static let recordingsToAPage = 50
    /// The most pages one list is read for: five thousand recordings, more than a disk holds. A television whose
    /// pages did not move on with `stIdx` would otherwise be asked for ever.
    static let recordingPages = 100

    /// What the television has recorded, in its own order, which is the order the rows came into its list and
    /// not by date: `avContent.getContentList` 1.5 with `{uri, stIdx, cnt}`, the version that says the most, a
    /// page at a time from nought. A short page ends it, and a list that ends on a whole page ends on the empty
    /// page after it, which is no error. A row that cannot be read is left out and counted all the same
    /// (`RecordedTitle.init(televisionRow:)`). Answered in standby with nothing lit.
    ///
    /// Any failure on any page throws, and nothing is handed back of the pages read before it: a list cut short
    /// would say of every recording past that page that the television does not have it. So does a disk that is
    /// not there, 41020. A list that has not ended after `recordingPages` throws as an answer that cannot be read.
    ///
    /// An older television answers error 12 or 14 to 1.5 (`ScalarError.versionNotThere`; a 2015 set gave 14): it is
    /// asked in 1.2 then, and in 1.0 after the same again, by `source` in place of `uri`. A version turned down so is
    /// not asked for again (`inItsVersion`).
    func recordings() async throws -> [RecordedTitle] {
        try await inItsVersion(.recordings) { try await self.recordings(version: $0) }.answer
    }

    /// The recordings as `getContentList` in `version` lists them: 1.5 by `uri`, 1.2 and 1.0 by `source`.
    func recordings(version: String) async throws -> [RecordedTitle] {
        var titles: [RecordedTitle] = []
        var index = 0
        for _ in 0..<Self.recordingPages {
            let rows = try await contentPage(version: version,
                                             params: [version == "1.5" ? "uri" : "source": .string(Self.recordingsSource),
                                                      "stIdx": .int(index), "cnt": .int(Self.recordingsToAPage)])
            titles += rows.compactMap { RecordedTitle(televisionRow: $0, of: slot) }
            guard rows.count >= Self.recordingsToAPage else { return titles }
            index += rows.count
        }
        throw TVCall.recordings.unreadable
    }

    /// One page of a content list: `avContent.getContentList` in `version`, with `params` as its one parameter
    /// object, sent with the cookie as every request that needs the registration is. The rows as the television
    /// wrote them, each an object (`contentRows`). The versions take their parameters differently -- 1.0 and 1.2
    /// a `source`, 1.5 a `uri` -- and are said to fill different fields, so which to read the recordings with, and
    /// what each of its fields is, are measured through this before a reader of them is written on it. The
    /// method's own errors are thrown as any method's are, 41020 among them, which a television answered while its
    /// disk was not connected. `timeout` is the client's own unless given.
    func contentPage(version: String, params: [String: ScalarValue],
                     timeout: TimeInterval? = nil) async throws -> [[String: ScalarValue]] {
        try Self.contentRows(try await contentResult(version: version, params: params, timeout: timeout))
    }

    /// The whole `result` of `avContent.getContentList` in `version`, sent as `contentPage` sends it, as the
    /// television wrote it: what a page is read from, and what is left to look at when it is not a page.
    func contentResult(version: String, params: [String: ScalarValue],
                       timeout: TimeInterval? = nil) async throws -> ScalarValue {
        let result = try await authenticated(.recordings, version: version,
                                             params: [params.mapValues(\.json)], timeout: timeout)
        guard let value = ScalarValue(json: result) else { throw TVCall.recordings.unreadable }
        return value
    }

    /// The rows of a content list's `result`: a list of objects in a list. Anything else throws as an answer that
    /// cannot be read.
    static func contentRows(_ result: ScalarValue) throws -> [[String: ScalarValue]] {
        guard case .list(let outer) = result, case .list(let rows)? = outer.first else {
            throw TVCall.recordings.unreadable
        }
        return try rows.map { row in
            guard case .object(let fields) = row else { throw TVCall.recordings.unreadable }
            return fields
        }
    }

    /// How many items a content list holds: `avContent.getContentCount` in `version`, with `params` as its one
    /// parameter object, sent as `contentPage` sends. An answer without a whole `count` throws as one that cannot
    /// be read.
    func contentCount(version: String, params: [String: ScalarValue],
                      timeout: TimeInterval? = nil) async throws -> Int {
        let result = try await authenticated(.recordingsCount, version: version,
                                             params: [params.mapValues(\.json)], timeout: timeout)
        guard let written = (result as? [[String: Any]])?.first?["count"],
              case .int(let count)? = ScalarValue(json: written) else {
            throw TVCall.recordingsCount.unreadable
        }
        return count
    }

    /// What the television says of its recording: `recording.getRecordingStatus` 1.0, which needs no
    /// registration. `notStarted` is all a television has been seen to say, on and in standby.
    func recordingStatus(timeout: TimeInterval? = nil) async throws -> String {
        let result = try await call(.recordingStatus, timeout: timeout)
        guard let status = (result as? [[String: Any]])?.first?["status"] as? String else {
            throw TVCall.recordingStatus.unreadable
        }
        return status
    }

    /// Protects a recording on the television from deletion, or lifts that: `avContent.setDeleteProtection` 1.0
    /// with `{uri, isProtected}`, the uri as the content list gave it. The television's signature for it says
    /// no more than that, and gives nothing back. Nothing is sent a second time for silence.
    func setDeleteProtection(uri: String, _ protected: Bool) async throws {
        _ = try await authenticated(.protectRecording, params: [["uri": uri, "isProtected": protected]])
    }

    /// Deletes a recording on the television: `avContent.deleteContent` 1.0 with `{uri}`, the uri as the content
    /// list gave it; it gives nothing back. Nothing is sent a second time for silence: the first may have arrived.
    func deleteContent(uri: String) async throws {
        _ = try await authenticated(.deleteRecording, params: [["uri": uri]])
    }

    /// Shows what `uri` names on the television: `avContent.setPlayContent` 1.0 with `{uri}`, the uri as the
    /// television's own list gave it, and nothing else, as a real one took it -- a recording of its USB disk, and a
    /// station by the uri its stations' list gives (`docs/bravia-api.md`). It gives nothing back. A television in
    /// standby answers 40005 and its panel stays dark. Nothing is sent a second time for silence: the first may have
    /// arrived, and what is on the screen is then not known.
    func setPlayContent(uri: String) async throws {
        _ = try await authenticated(.play, params: [["uri": uri]])
    }

    // MARK: - the remote

    /// The keys of the television's remote, in the television's order: `system.getRemoteControllerInfo` 1.0,
    /// which changes nothing. Its method table says it needs no registration, so it is sent with no cookie; with
    /// `withTheCookie` it is sent as every request that needs the registration is, for a television that turns
    /// it down without one. A television answered it both ways, listing the same 152 keys with no cookie as with
    /// it (2026-12-06).
    ///
    /// The result is two things: an object that describes the remote (`bundled`, and a `type` such as
    /// `IR_REMOTE_BUNDLE_TYPE_RESERVED01`), which nothing here reads, and the list of keys, which is the first
    /// list in the result. A result with no list in it cannot be read; an empty list is a television that lists
    /// no keys. A row that is not a key (`TVRemoteKey.init`) is left out, as a row of the reservations is.
    public func remoteKeys(withTheCookie: Bool = false) async throws -> [TVRemoteKey] {
        let result = withTheCookie
            ? try await authenticated(.remoteKeys)
            : try await call(.remoteKeys, timeout: nil)
        guard let rows = (result as? [Any])?.first(where: { $0 is [Any] }) as? [Any] else {
            throw TVCall.remoteKeys.unreadable
        }
        return rows.compactMap { ($0 as? [String: Any]).flatMap { TVRemoteKey($0) } }
    }

    /// The service a key is sent to: Sony's IRCC, on the same port as the control API.
    static let irccService = "urn:schemas-sony-com:service:IRCC:1"

    /// The two places a television has been seen to take a key at, in the order they are tried: `/sony/ircc`,
    /// the one Sony documents, where a 2022 set's description puts its IRCC service and where it takes keys; and
    /// `/sony/IRCC`, where a 2014 set was reported to take them, answering 404 at the other. Another set was
    /// reported the other way round, 404 at `/sony/IRCC`. Neither is right for every set, so which one a
    /// television has is learned (`keyPath`).
    static let keyPaths = ["/sony/ircc", "/sony/IRCC"]

    /// Which of `keyPaths` this television takes a key at, once known: the one that answered a key with anything
    /// but 404 -- a 403, a 401, a fault and a 200 alike, for the place is there. Kept for this client, as the
    /// versions it speaks are (`speaks`), so that every key after it goes there alone, whatever it is answered.
    private var keyPath: String?

    /// Presses one key of the remote, by its code as the list gave it (`TVRemoteKey.code`): a SOAP `X_SendIRCC`
    /// with the code as its one argument, `IRCCCode`, posted with the registration's cookie to the place this
    /// television takes a key at (`ircc`), through the same queue as every other request. Sony's own app sent a
    /// key so and was answered with an empty `X_SendIRCCResponse`, which is the one answer taken for a key
    /// pressed. Nothing is sent a second time for silence: the first may have arrived, and a key pressed twice is
    /// pressed twice.
    ///
    /// What else comes back is read as every request's is: silence as silence; 401, and a 403 after the one
    /// sending again that a newer cookie gets (`sendingTheCookie`), as the registration wanted; a 503 as busy.
    /// Then a UPnP fault with its code, at whatever status, as the key turned down (`ScalarError.fault`); a 404,
    /// which comes back only from both places or from the one kept, as a television that has no such place
    /// (`ScalarError.failure`); any other status as that status; and a 200 that is not the action's answer as an
    /// answer that cannot be read.
    public func sendKey(_ code: String) async throws {
        try await sendKey(code, withTheCookie: true)
    }

    /// The same, sent with no cookie where `withTheCookie` is false: for measuring what a television answers a
    /// key sent so, and for nothing else.
    func sendKey(_ code: String, withTheCookie: Bool) async throws {
        let response = withTheCookie
            ? try await sendingTheCookie(asking: "X_SendIRCC") { try await self.ircc(code, cookie: $0) }
            : try await ircc(code, cookie: nil)
        try Self.keyPressed(response)
    }

    /// The request that presses a key, at the place this television takes it (`keyPath`). While that is not known,
    /// it goes to the first of `keyPaths`, and only where that answers 404 the same request goes once to the other:
    /// a 404 pressed nothing, so no key is pressed twice. Silence at the first sends nothing to the second. The
    /// place that answered anything but 404 is kept. Where both answered 404 nothing is kept, the second's answer
    /// is handed back, and the next key tries both again.
    private func ircc(_ code: String, cookie: String?) async throws -> HTTPResponse {
        if let keyPath { return try await ircc(code, cookie: cookie, at: keyPath) }
        var response = HTTPResponse(statusCode: 404)
        for path in Self.keyPaths {
            response = try await ircc(code, cookie: cookie, at: path)
            if response.statusCode != 404 {
                keyPath = path
                break
            }
        }
        return response
    }

    /// The request that presses a key at `path`: the envelope Sony's example gives, with the headers its own app
    /// sent.
    private func ircc(_ code: String, cookie: String?, at path: String) async throws -> HTTPResponse {
        guard let url = RecorderAddress.url(host: host, port: 80, path: path) else {
            throw ScalarError.badAddress(host: host)
        }
        var headers = ["Content-Type": "text/xml; charset=UTF-8",
                       "SOAPACTION": "\"\(Self.irccService)#X_SendIRCC\""]
        if let cookie { headers["Cookie"] = "auth=\(cookie)" }
        let body = Soap.body(service: Self.irccService, action: "X_SendIRCC", arguments: [("IRCCCode", code)])
        return try await deliver(HTTPRequest(url: url, method: "POST", headers: headers, body: Data(body.utf8),
                                             timeout: Self.timeout), asking: "X_SendIRCC")
    }

    /// Whether `response` is a key pressed, or what it is instead (`sendKey`). The statuses every request is read
    /// by come first, so that a 401 or a 403 carrying a fault is still the registration wanted. A fault whose code
    /// is not a number carries no code, and cannot be read.
    static func keyPressed(_ response: HTTPResponse) throws {
        let action = "X_SendIRCC"
        if [401, 403, 503].contains(response.statusCode) {
            throw ScalarError.http(status: response.statusCode, method: action)
        }
        let root = try? XmlNode.parse(response.body)
        if let written = root.flatMap(Soap.errorCode(in:)) {
            guard let code = Int(written.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw ScalarError.unreadable(method: action)
            }
            throw ScalarError.fault(action: action, code: code)
        }
        guard response.statusCode == 200 else { throw ScalarError.http(status: response.statusCode, method: action) }
        guard root?.firstDescendant(action + "Response") != nil else { throw ScalarError.unreadable(method: action) }
    }

    // MARK: - plumbing

    /// The `result` of a request that needs no registration and has no parameters, in the newest version of `use`.
    private func call(_ use: TVCall, timeout: TimeInterval?) async throws -> Any {
        let response = try await send(use.service.rawValue, use.method, version: use.newest, params: [],
                                      headers: ["Content-Type": "application/json"], timeout: timeout)
        return try Self.result(of: response, method: use.method, version: use.newest)
    }

    /// A request that needs no registration, handed back as the whole answer: what `getMethodTypes` lists comes
    /// under `results` rather than `result`. An error the answer carries is thrown, as `call` throws it.
    func whole(_ service: String, _ method: String, version: String, params: [Any] = [],
               timeout: TimeInterval? = nil) async throws -> [String: Any] {
        let response = try await send(service, method, version: version, params: params,
                                      headers: ["Content-Type": "application/json"], timeout: timeout)
        guard response.statusCode == 200 else { throw ScalarError.http(status: response.statusCode, method: method) }
        guard let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any] else {
            throw ScalarError.unreadable(method: method)
        }
        if let error = object["error"] as? [Any], let code = error.first as? Int {
            throw ScalarError.rpc(method: method, version: version, code: code,
                                  message: error.dropFirst().first as? String ?? "")
        }
        return object
    }

    /// Whether the app holds a registration for this television: a cookie to send.
    nonisolated var holdsARegistration: Bool { credentials.load()?.cookie != nil }

    /// The `result` of a request that needs the cookie, as the television wrote it, sent as every such request
    /// is: what the capabilities report tries the app's reads with (`TVCapabilities.Trial`).
    func registeredResult(_ use: TVCall, version: String, params: [Any]) async throws -> Any {
        try await authenticated(use, version: version, params: params)
    }

    /// A GET of `path` on port 80 with nothing on it, no cookie either, through the same queue as every request:
    /// the reads the capabilities report makes of where the television's keys go (`TVCapabilities.keysGo`). The
    /// answer is handed back whole, whatever its status.
    func get(_ path: String, timeout: TimeInterval? = nil) async throws -> HTTPResponse {
        guard let url = RecorderAddress.url(host: host, port: 80, path: path) else {
            throw ScalarError.badAddress(host: host)
        }
        return try await deliver(HTTPRequest(url: url, method: "GET", timeout: timeout ?? Self.timeout),
                                 asking: "GET \(path)")
    }

    /// A request that needs the cookie, in the newest version of `use` unless one is given. A 403 is sent again
    /// once when the store has a newer cookie than the one it went with: another client renewed in between. A 403
    /// after that is a cookie the television no longer takes -- the app taken off its list, as seen, or a cookie
    /// that ran out -- and the registration is wanted again; a client still listed gets it without a PIN.
    private func authenticated(_ use: TVCall, version: String? = nil, params: [Any] = [],
                               timeout: TimeInterval? = nil) async throws -> Any {
        let version = version ?? use.newest
        let response = try await sendingTheCookie(asking: use.method) { cookie in
            try await self.send(use.service.rawValue, use.method, version: version, params: params,
                                headers: ["Content-Type": "application/json", "Cookie": "auth=\(cookie)"],
                                timeout: timeout)
        }
        return try Self.result(of: response, method: use.method, version: version)
    }

    /// What `request` was answered with, sent with the cookie in the store, by the rule `authenticated` states: a
    /// 403 sent again once with a newer cookie, and a 403 after that thrown as one. With no cookie in the store,
    /// nothing is sent. Any other answer is handed back for the caller to read, a 401 among them.
    private func sendingTheCookie(asking method: String,
                                  _ request: (String) async throws -> HTTPResponse) async throws -> HTTPResponse {
        var sentWith: String?
        for _ in 0..<2 {
            guard let cookie = credentials.load()?.cookie else { throw ScalarError.notRegistered }
            if cookie == sentWith { break }
            sentWith = cookie
            let response = try await request(cookie)
            if response.statusCode == 403 { continue }
            return response
        }
        throw ScalarError.http(status: 403, method: method)
    }

    private func send(_ service: String, _ method: String, version: String, params: [Any],
                      headers: [String: String], timeout: TimeInterval?) async throws -> HTTPResponse {
        guard let url = RecorderAddress.url(host: host, port: 80, path: "/sony/\(service)") else {
            throw ScalarError.badAddress(host: host)
        }
        let id = nextID
        nextID += 1
        // The keys in order, at every depth. A dictionary has no order of its own, so without this the bytes
        // of one request differ from one launch to the next, and what was tried on a television would not be
        // what is sent to it afterwards.
        let body = try JSONSerialization.data(
            withJSONObject: ["method": method, "id": id, "params": params, "version": version] as [String: Any],
            options: [.withoutEscapingSlashes, .sortedKeys])
        return try await deliver(HTTPRequest(url: url, method: "POST", headers: headers, body: body,
                                             timeout: timeout ?? Self.timeout), asking: method)
    }

    /// The one way any request goes to the television, JSON-RPC or a key: one at a time through the client's
    /// queue, never once the client is retired, and with what went wrong on the way read as the client reads it.
    /// `method` names the request in an error.
    private func deliver(_ request: HTTPRequest, asking method: String) async throws -> HTTPResponse {
        let transport = self.transport
        let place = self.place
        let response: HTTPResponse
        do {
            response = try await queue.run {
                // Nothing goes once the client is retired (`LinkClients`), as for the recorder's client.
                try place?.mayStillSend()
                return try await transport.send(request)
            }
        } catch let error as DeviceLetGo {
            // Not a transport's failure: read as one, it would be silence, and lose the television in play.
            throw error
        } catch let error as ScalarError {
            throw error
        } catch {
            // What the transport throws (`TransportError`): the television's silence.
            throw ScalarError.transport(String(describing: error))
        }
        lastAnswer = Date()
        return response
    }

    /// The `result` of an answer, or the error it carries.
    static func result(of response: HTTPResponse, method: String, version: String) throws -> Any {
        guard response.statusCode == 200 else { throw ScalarError.http(status: response.statusCode, method: method) }
        guard let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any] else {
            throw ScalarError.unreadable(method: method)
        }
        if let error = object["error"] as? [Any], let code = error.first as? Int {
            throw ScalarError.rpc(method: method, version: version, code: code,
                                  message: error.dropFirst().first as? String ?? "")
        }
        guard let result = object["result"] else { throw ScalarError.unreadable(method: method) }
        return result
    }
}

extension ScalarClient: DeviceEndpoint {
    /// `getPowerStatus`: one short request that needs no registration, and that the television answers in
    /// standby.
    public func probe(timeout: TimeInterval) async throws {
        _ = try await powerStatus(timeout: timeout)
    }
}

extension ScalarClient: LinkClient {}
