import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

extension XCTestCase {
    /// A bench for this test, thrown away when the test is over.
    @MainActor
    func aBench() throws -> Bench {
        let bench = try Bench()
        addTeardownBlock { await bench.throwAway() }
        return bench
    }

    /// Waits for what the model has under way to be over, whichever way it went: a connect made in a task of
    /// its own, and the reads that follow it.
    @MainActor
    func untilIdle(_ model: AppModel, _ what: String = "the connect never finished",
                   within seconds: TimeInterval = 10) async throws {
        try await until(what, within: seconds) { !isConnecting(model) && model.busy == nil }
    }

    /// Waits for a connect that met silence to have given up.
    @MainActor
    func untilGivenUp(_ model: AppModel, _ what: String = "the first connect never gave up",
                      within seconds: TimeInterval = 10) async throws {
        try await until(what, within: seconds) { model.gaveUp && !isConnecting(model) }
    }

    /// Waits for the model to be connected with nothing under way. The first connect of a launch above all,
    /// which has the cache to open first, and gets longer for it.
    @MainActor
    func untilConnected(_ model: AppModel, _ what: String = "the first connect never finished",
                        within seconds: TimeInterval = 20) async throws {
        try await until(what, within: seconds) { model.connected && !isConnecting(model) && model.busy == nil }
    }

    /// Waits for the connect under way to end, whichever way it went.
    @MainActor
    func untilTheConnectEnds(_ model: AppModel, _ what: String = "the connect never ended",
                             within seconds: TimeInterval = 10) async throws {
        try await until(what, within: seconds) { !isConnecting(model) }
    }

    /// Waits for the television to be connected and its connect to be over, which is once its reservations
    /// have been read: that read is inside the connect.
    @MainActor
    func untilTheTelevisionIsConnected(_ model: AppModel, _ what: String = "the television was never connected",
                                       within seconds: TimeInterval = 10) async throws {
        try await until(what, within: seconds) {
            model.tv?.session.connected == true && model.tv?.session.connecting == false
        }
    }

    /// Credentials the television knows, with a cookie it gave out `daysAgo`.
    @MainActor
    func registered(with television: DemoTV, daysAgo: Double = 1) async -> MemoryTVCredentials {
        await television.knows("BDBridge:test", cookie: "kept")
        return MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                 cookieReceived: Date().addingTimeInterval(-daysAgo * 86_400),
                                                 cookieMaxAge: 1_209_600))
    }

    /// A home with both devices connected, neither at work: a recorder that answers, and the demo's television,
    /// switched on and receiving every station of the guide, behind a door that holds what a test says.
    @MainActor
    func atHomeWithBothDevices() async throws -> (recorder: NamedRecorder, door: HeldTelevision, model: AppModel) {
        let bench = try aBench()
        bench.letTheLooksGo()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        let television = DemoLineUp.television()
        let door = HeldTelevision(television, holding: false)
        addTeardownBlock {
            await recorder.letGo()
            await door.letGo()
        }
        let credentials = await registered(with: television)
        let model = bench.model(recorder: recorder, television: door, credentials: credentials)
        await model.start()
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        try await until("a device was still busy after the connects") {
            !model.isBusy(for: .tv) && !model.isBusy(for: .recorder)
        }
        return (recorder, door, model)
    }

    /// A programme from the cached guide that starts an hour or more from now and that the model knows no
    /// reservation of: the first, or the one after as many as `skipping`. Which programmes the demo's devices hold
    /// goes by the clock, so a model that has read a recorder's or a television's list is never handed one of
    /// theirs; a model that has read none knows of none. What waits is not left out: tests queue rows of their
    /// picks and then ask again with `skipping`, which counts them.
    @MainActor
    func aProgramme(_ model: AppModel, skipping: Int = 0) async throws -> GuideProgramRow {
        let later = Date().addingTimeInterval(3600)
        let found = await model.search("サンプル").hits.map(\.program)
            .filter { $0.start > later && model.reservation(for: $0) == nil }.dropFirst(skipping).first
        return try XCTUnwrap(found, "the cached guide had nothing more an hour or more ahead that is not reserved")
    }

    /// `count` programmes of the cached guide, an hour or more ahead, that the recorder holds no reservation of
    /// and none waits for: for a test that looks at whether one was made. (`aProgramme` leaves out what the model
    /// knows to be reserved, but not what waits.)
    @MainActor
    func programmesNotReserved(_ model: AppModel, _ count: Int) async throws -> [GuideProgramRow] {
        let later = Date().addingTimeInterval(3600)
        let free = await model.search("サンプル").hits.map(\.program).filter {
            $0.start > later && model.reservation(for: $0) == nil && model.pending(for: $0) == nil
        }
        return try XCTUnwrap(free.count >= count ? Array(free.prefix(count)) : nil,
                             "the cached guide had only \(free.count) programmes ahead that are not reserved")
    }

    /// One programme of the demo's guide, as the bench caches it (`Bench.cacheAGuide`) and as the demo's own cache
    /// holds it, found in `store` by its id and not by the clock: the 19:00 programme on the first station two
    /// broadcast days on, a day and more ahead whatever the hour, which neither the demo's recorder nor its
    /// television holds a reservation of. For a test that reserves it across the demo, where the guide in play
    /// changes under it. That the model holds no reservation of it and none waits for it is held first.
    @MainActor
    func theDemosProgramme(_ model: AppModel, in store: GuideStore) async throws -> GuideProgramRow {
        let found = try await store.programs(serviceID: 1024).first { $0.eventID == 1212 }
        let programme = try XCTUnwrap(found, "the demo's guide had no programme 1212 on its first station")
        XCTAssertNil(model.reservation(for: programme), "set up wrong: the demo's programme is reserved")
        XCTAssertNil(model.pending(for: programme), "set up wrong: the demo's programme waits")
        return programme
    }

    /// The usual start of a gate: a bench, the first recorder at `Bench.host`, and a model started and connected
    /// to it with nothing under way. `guide: false` leaves the cache empty, for a gate that needs no programme:
    /// the first connect then asks for the four guide files, which the demo answers with none. `wakeable` saves
    /// the MAC the recorder's UDN carries; the model sends no packet (`Surroundings.reachesTheLAN`).
    /// `storeBusyTimeout`, in milliseconds, is how long the model's writes to its cache wait for another
    /// connection's, where it is not the app's five seconds.
    @MainActor
    func connectedHome(guide: Bool = true, wakeable: Bool = false, storeBusyTimeout: Int32? = nil) async throws
        -> (bench: Bench, recorder: NamedRecorder, model: AppModel) {
        let bench = try aBench()
        if let storeBusyTimeout { bench.storeBusyTimeoutMilliseconds = storeBusyTimeout }
        if guide { try await bench.cacheAGuide() }
        if wakeable { bench.keep(mac: WhichRecorderTests.firstsMAC) }
        let recorder = NamedRecorder(1)
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await untilConnected(model)
        return (bench, recorder, model)
    }

    /// 再接続, as the reader asks for it once silence has lost the recorder. Over when the reads that follow a
    /// connect are, the guide's among them, which the connect starts and does not wait for: ten seconds at most.
    @MainActor
    func reconnect(_ model: AppModel, file: StaticString = #filePath, line: UInt = #line) async {
        await model.connect()
        let deadline = Date().addingTimeInterval(10)
        while isConnecting(model), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(isConnecting(model), "the guide's refresh after the connect never ended", file: file, line: line)
        let why = model.problem(for: .recorder) ?? "no reason given"
        XCTAssertTrue(model.connected, "the recorder did not come back: \(why)", file: file, line: line)
    }

    /// Asks `something` of the model while the check before an operation is out, and then has that check end as
    /// `end` says. The recorder is made sure of, and that ask is held; `something` is asked meanwhile, and has
    /// got as far as the check once `begun` says so; then the ask is let go, into silence or into a recorder busy
    /// as it is asked who it is. What the check found, and what `something` came to.
    @MainActor
    func duringACheck<T: Sendable>(by model: AppModel, of recorder: NamedRecorder, endingIn end: CheckEnd,
                                   _ what: String, waitingFor begun: @MainActor () -> Bool,
                                   _ something: @escaping @MainActor () async -> T) async throws
        -> (there: Bool, came: T) {
        await recorder.hold(only: Ask.description)
        let before = await recorder.asked
        let check = Task { await makeSure(model) }
        try await until("the recorder was never made sure of") {
            await recorder.asked(Ask.description, since: before) == 1
        }
        let asking = Task { await something() }
        try await until("\(what) was never begun") { begun() }
        switch end {
        case .silence: await recorder.goQuiet(on: Ask.description)
        case .busy: await recorder.busyAtTheDoor()
        }
        await recorder.letGo()
        return (await check.value, await asking.value)
    }

    /// Asks `something` of the model while the check before an operation is out, and has that check end the one
    /// way that leaves the recorder there and not connected to: silent to the check's own ask, answering the
    /// first ask of the waking that follows -- so that nothing waits a second for it to come up -- and then busy
    /// with somebody else, through both tries after the first, as the waking's attach asks who it is.
    /// `something` has got as far as the check once the strip has a line, or once `begun` says so, for what
    /// puts no line up. What `something` came to, and what the recorder was asked from the check on besides who
    /// it is.
    @MainActor
    func duringACheckTurnedAwayAfterAWaking<T: Sendable>(by model: AppModel, of recorder: NamedRecorder,
                                                         waitingFor begun: (@MainActor () -> Bool)? = nil,
                                                         _ something: @escaping @MainActor () async -> T)
        async throws -> (came: T, heard: [String]) {
        await recorder.hold(only: Ask.description)
        let before = await recorder.asked
        let count = await recorder.heard.count
        let check = Task { await makeSure(model) }
        try await until("the recorder was never made sure of") {
            await recorder.asked(Ask.description, since: before) == 1
        }
        let asking = Task { await something() }
        try await until("what was asked for was never begun") { begun?() ?? (model.busy != nil) }
        await recorder.goQuiet(on: Ask.description)
        await recorder.answer(Ask.description, with: .status(503), times: 3, after: 1)
        await recorder.letGo()
        let there = await check.value
        let came = await asking.value

        XCTAssertFalse(there, "a recorder that turned the attach away was taken for one to ask")
        XCTAssertFalse(model.connected, "the recorder was meant not to have said which it is")
        XCTAssertFalse(model.offline, "the recorder was meant to have answered, if only as busy")
        return (came, await recorder.heard(since: count).filter { $0 != Ask.description })
    }
}

/// How the check before an operation ends: the recorder says nothing, or says it is busy with somebody else.
enum CheckEnd {
    case silence, busy
}

/// A client of the test's own asking `recorder`, with no pause before a 503 is sent again: the recorder's own
/// screen, or a look at what the recorder really holds.
@MainActor
func aClient(of recorder: any HTTPTransport) -> RecorderClient {
    RecorderClient(host: Bench.host, transport: recorder, busyRetryDelay: 0...0)
}

extension RecorderMacs {
    /// None kept: what a test hands a run with no screen, whose packet would go out on the network the tests are
    /// run on.
    static let none = RecorderMacs()
}

// MARK: - what a run with no screen tells

/// What a run with no screen told the reader and kept for the screens (`BackgroundWork.Telling`), each telling
/// as it was told and in the order it was. Written under a lock by the telling itself, with no task in between
/// -- `fetched` too, which is not `async` -- so that everything told is here by the time its telling returns:
/// a test can say what was not told, and in which order the rest was.
final class Tellings: @unchecked Sendable {
    enum Told: Equatable, Sendable {
        case heldBack
        case flushed(PendingQueue.Outcome)
        case freeSpace(free: Int, total: Int, naming: String?)
        case usbSpace(RecorderDisk)
        /// What is told once: the notice of reservations not yet at the recorder, whether the last such notice
        /// is taken away, and what to keep.
        case told(notYet: String?, withdraws: Bool, kept: ToldOnce)
        /// Without its time, which is the moment it was told.
        case fetched

        /// The member of `BackgroundWork.Telling` it was told through.
        var name: String {
            switch self {
            case .heldBack: "heldBack"
            case .flushed: "flushed"
            case .freeSpace: "freeSpace"
            case .usbSpace: "usbSpace"
            case .told: "told"
            case .fetched: "fetched"
            }
        }
    }

    private let lock = NSLock()
    private var told: [Told] = []

    /// Everything told so far, in order.
    var said: [Told] { lock.withLock { told } }

    /// The same by name alone, for a test that looks at what was told and in which order.
    var names: [String] { said.map(\.name) }

    /// What became of the queue, as each round was told.
    var rounds: [PendingQueue.Outcome] {
        said.compactMap { if case .flushed(let outcome) = $0 { outcome } else { nil } }
    }

    fileprivate func say(_ what: Told) {
        lock.withLock { told.append(what) }
    }
}

/// What a run with no screen is handed to tell with (`BackgroundWork.refresh`): each telling goes on `told`'s
/// record, and nowhere else.
func telling(_ told: Tellings) -> BackgroundWork.Telling {
    BackgroundWork.Telling(heldBack: { told.say(.heldBack) },
                           flushed: { told.say(.flushed($0)) },
                           freeSpace: { told.say(.freeSpace(free: $0, total: $1, naming: $2)) },
                           usbSpace: { told.say(.usbSpace($0)) },
                           kept: { told.say(.told(notYet: $0, withdraws: $1, kept: $2)) },
                           fetched: { _ in told.say(.fetched) })
}

/// A line an earlier operation left, for a test that looks at whether it was cleared or written over.
let lineLeft = "前の操作が残した文"

/// Leaves it on the recorder's line of what went wrong.
@MainActor
func leaveALine(on model: AppModel) { model.recorderHost.problem = lineLeft }

/// Leaves nothing there, for a test that looks at what is said over an empty line.
@MainActor
func clearTheLine(on model: AppModel) { model.recorderHost.problem = nil }

/// Puts a line of the recorder's work up on the strip, as an operation on the recorder does: its token, for
/// `endARecorderLine`.
@MainActor
func beginARecorderLine(_ text: String, on model: AppModel) -> Activities.Token {
    model.recorderHost.beginActivity(text)
}

/// Takes that line down again.
@MainActor
func endARecorderLine(_ token: Activities.Token, on model: AppModel) { model.recorderHost.endActivity(token) }

// MARK: - what the tests do to the connection
//
// By what each does rather than by the model's name for it. Where the connection lives can change; the tests
// go on calling these, and only the bodies here change with it.

/// Makes sure of the recorder as the check before an operation does, however short a time it has been since it
/// last answered. Whether it is there to ask.
@MainActor
func makeSure(_ model: AppModel) async -> Bool {
    await model.recorder.ensureUp(evenIfRecent: true)
}

/// One look at the network, of the kind the app takes after a change is reported. Whether it led to an attempt
/// at the recorder, or to making sure of it.
@MainActor
@discardableResult
func lookAtTheNetwork(_ model: AppModel) async -> Bool {
    await model.networkChangedWhileOpen()
}

/// Whether the check before an operation is out.
@MainActor
func isMakingSure(_ model: AppModel) -> Bool {
    model.wakeCheck != nil
}

/// Whether a connect is under way, with the refresh of the guide it started, which it does not wait for.
@MainActor
func isConnecting(_ model: AppModel) -> Bool {
    model.connecting || model.recorderHost.refreshesTheGuideAfterAConnect
}

// MARK: - what the tests ask of the recorder's reservations
//
// As the screens ask for it, through the entries they use, and by what each does rather than by the model's name
// for the recorder's own operation: where that operation lives can change, and only the bodies here change with it.

/// A reservation of `program` on the recorder, as the programme's sheet asks for it: whether it was made or kept.
@MainActor
func reserveOnTheRecorder(_ model: AppModel, _ program: GuideProgramRow, quality: String, repeating: String,
                          disk: String = RecorderDisk.internalID) async -> Bool {
    let came = await model.reserve(program, on: .recorder, quality: quality, repeating: repeating, disk: disk)
    var kept: PendingReservation?
    if case .waiting(let row, _) = came { kept = row }
    keptRows.removeAll { $0.model == nil || $0.model === model }
    keptRows.append(KeptRow(model: model, row: kept))
    var why: String?
    if case .notDone(let said) = came { why = said }
    note(why, of: model)
    switch came {
    case .made, .waiting: return true
    case .wouldStop, .notDone: return false
    }
}

/// The recorder's reservations read as a screen reads them as it appears: the list this read came back with,
/// kept on the screens unless the recorder it was read from was let go of while it was out, and nil when nothing
/// was read.
@MainActor
@discardableResult
func readTheReservations(_ model: AppModel) async -> [Reservation]? {
    await model.readReservations()
}

/// The row the last reservation on the recorder kept on the phone; nil when it was made or not done.
@MainActor
func keptJustNow(_ model: AppModel) -> PendingReservation? {
    keptRows.first { $0.model === model }?.row
}

/// A change of a reservation as the recorder's own change takes it: whether it went through. A row of another
/// device is put to the recorder's door, which turns it away with nothing asked.
@MainActor
func changeOnTheRecorder(_ model: AppModel, _ row: Reservation, quality: String, repeating: String,
                         disk: String? = nil) async -> Bool {
    guard row.device == .recorder else {
        let turnedAway = await model.recorderDriver?.update(row, quality: quality, repeating: repeating, disk: disk)
        // Noted too, so that what is read after it is this call's reason, and not the one before it.
        var why: String?
        if case .notDone(let said)? = turnedAway?.altered { why = said }
        note(why, of: model)
        if case .done? = turnedAway?.altered { return true }
        return false
    }
    let altered = await model.change(row, quality: quality, repeating: repeating, disk: disk)
    var why: String?
    if case .notDone(let said) = altered { why = said }
    note(why, of: model)
    if case .done = altered { return true }
    return false
}

/// Why the last reservation or change on the recorder asked through the two above was not done, as its result
/// said it, or the last of the recordings' and the keyword conditions' writes asked through the helpers below;
/// nil when it was made, kept or done. And what the last guide asked for by hand had to say
/// (`refreshTheGuideByHand`), nil for nothing.
@MainActor
func whyNotJustNow(_ model: AppModel) -> String? {
    reasons.first { $0.model === model }?.why
}

/// A delete of a reservation as a screen asks for it, whichever device holds the row: whether it went through.
@MainActor
func deleteAReservation(_ model: AppModel, _ row: Reservation) async -> Bool {
    if case .done = await model.cancel(row) { return true }
    return false
}

/// A delete of a television's reservation asked of its host itself, as no screen asks it: whether it went
/// through.
@MainActor
func deleteThroughTheHost(_ host: TVHost, _ row: Reservation) async -> Bool {
    if case .done? = await host.cancel(row) { return true }
    return false
}

// MARK: - what the tests ask of the recordings and the keyword conditions
//
// As the screens ask for it, through the entries they use, and by what each does rather than by the model's name
// for it: where these operations live can change, and only the bodies here change with it.

/// A recording protected, or its protection taken off, as its sheet and the list's swipe ask for it: whether it
/// went through. Why not, as its result said it, is noted for `whyNotJustNow`, as for each of the five below.
@MainActor
func protectARecording(_ model: AppModel, _ title: RecordedTitle, _ on: Bool) async -> Bool {
    noted(await model.setProtected(title, on), of: model)
}

/// A recording deleted, as its sheet, the list's swipe and the group's sheet ask for it: whether it went through.
@MainActor
func deleteARecording(_ model: AppModel, _ title: RecordedTitle) async -> Bool {
    noted(await model.delete(title), of: model)
}

/// A recording played, paused or stopped, as its sheet asks for it, on the television the recorder is attached to
/// or on the television that holds it: `operation` is `play`, `pause`, `resume` or `stop` (`AppModel.play`).
@MainActor
func playARecording(_ model: AppModel, _ title: RecordedTitle, _ operation: String) async {
    _ = noted(await model.play(title, operation), of: model)
}

/// The recorder turned on, as a recording's sheet offers once the recorder has said it is in standby.
@MainActor
func turnTheRecorderOn(_ model: AppModel) async {
    _ = noted(await model.powerOn(), of: model)
}

/// A keyword condition registered on the recorder, as its sheet asks for it: whether it went through.
@MainActor
func addACondition(_ model: AppModel, _ request: RecorderRuleRequest) async -> Bool {
    noted(await model.addRecorderRule(request), of: model)
}

/// A keyword condition deleted from the recorder, as its screen's swipe asks for it: whether it went through.
@MainActor
func removeACondition(_ model: AppModel, _ rule: RecorderRule) async -> Bool {
    noted(await model.removeRecorderRule(rule), of: model)
}

/// Whether `pressed` was taken, with why not noted for `whyNotJustNow`, as `noted` does of a write: a play is
/// answered as a key is, its sheet asking on a television in standby.
@MainActor
private func noted(_ pressed: Pressed, of model: AppModel) -> Bool {
    switch pressed {
    case .pressed, .switchedOn: return noted(Altered.done(saying: nil), of: model)
    case .inStandby, .notListed: return noted(Altered.notDone("\(pressed)"), of: model)
    case .notDone(let why): return noted(Altered.notDone(why), of: model)
    }
}

/// Whether `altered` was done, with why not noted for `whyNotJustNow`.
@MainActor
private func noted(_ altered: Altered, of model: AppModel) -> Bool {
    var why: String?
    if case .notDone(let said) = altered { why = said }
    note(why, of: model)
    if case .done = altered { return true }
    return false
}

// MARK: - what the tests ask of the guide

/// The guide fetched as 番組表を更新 asks for it, on the guide's tab and in Settings: every broadcasting type.
/// Whether it went through. What it had to say, which its button shows in an alert, is noted for
/// `whyNotJustNow`, nil for nothing: one that went through says the types that failed.
@MainActor
@discardableResult
func refreshTheGuideByHand(_ model: AppModel) async -> Bool {
    let refreshed = await model.refreshGuideByHand()
    note(refreshed.said, of: model)
    return refreshed.wentThrough
}

/// What the last reservation on the recorder of each model kept on the phone (`keptJustNow`): the result hands
/// the row back once, and the model keeps nothing of it after. Held weakly, so that a model a test is done with is
/// not kept, and one made later is never taken for it.
private struct KeptRow {
    weak var model: AppModel?
    var row: PendingReservation?
}

@MainActor private var keptRows: [KeptRow] = []

/// Why the last reservation or change of each model was not done (`whyNotJustNow`), held as `KeptRow` is.
private struct Reason {
    weak var model: AppModel?
    var why: String?
}

@MainActor private var reasons: [Reason] = []

@MainActor private func note(_ why: String?, of model: AppModel) {
    reasons.removeAll { $0.model == nil || $0.model === model }
    reasons.append(Reason(model: model, why: why))
}

// MARK: - what is told once, held

/// What the runs with no screen have told once of one device, read and kept in a bench's defaults under its
/// key (`DefaultsKey.recorderTold`, `DefaultsKey.tvTold`), for a run a test hands a reading and a keeping of it
/// as the app's entries hand theirs. Sendable by hand: Apple's page for `UserDefaults` says that it "is
/// thread-safe, and you can use the same object in multiple threads or tasks simultaneously".
final class KeptIn: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String

    init(_ defaults: UserDefaults, _ key: String) {
        self.defaults = defaults
        self.key = key
    }

    /// What is kept; nil for nothing. Set to nil, nothing is.
    var value: ToldOnce? {
        get { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(ToldOnce.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
    }
}

/// Holds whoever waits on it until it is let go, and counts who came: for a test that holds a run's telling
/// and waits for the run to be in it.
actor Held {
    private(set) var came = 0
    private var open = false
    private var holding: [CheckedContinuation<Void, Never>] = []
    private var watching: (count: Int, test: CheckedContinuation<Void, Never>)?

    func wait() async {
        came += 1
        if let watching, came >= watching.count {
            self.watching = nil
            watching.test.resume()
        }
        guard !open else { return }
        await withCheckedContinuation { holding.append($0) }
    }

    /// Returns once `count` have come.
    func untilCome(_ count: Int = 1) async {
        guard came < count else { return }
        await withCheckedContinuation { watching = (count, $0) }
    }

    /// Lets every one held go, and whoever comes afterwards through at once.
    func letGo() {
        open = true
        holding.forEach { $0.resume() }
        holding = []
    }
}

/// Whether something begun in a task of its own has got so far, for a test to look at meanwhile.
@MainActor
final class Flag {
    var yes = false
}

/// The notices a run handed over, in order, as a test hands a run with no screen a telling of its own.
final class Notices: @unchecked Sendable {
    private let lock = NSLock()
    private var handed: [String?] = []

    var all: [String?] { lock.withLock { handed } }

    func note(_ notice: String?) {
        lock.withLock { handed.append(notice) }
    }
}

extension XCTestCase {
    /// Returns once the queue's turn has come round (`PendingQueue.betweenFlushes`), ten seconds at most, a thousand
    /// turns given first (`aThousandTurns`) for a task set going just now to have asked for it. For a look that expects
    /// what was set going, in the queue's turn or out of it, to have changed nothing, which has no sign of its own to
    /// wait for: it rests on that task's having got there by then. A look that expects a change waits for the change
    /// (`afterTheQueuesTurn(until:)`), and one made while the turn is held gives the turns alone.
    @MainActor
    func afterTheQueuesTurn(_ what: String = "the queue's turn never came round") async throws {
        await aThousandTurns()
        _ = try await within(10, what) { await PendingQueue.betweenFlushes {} }
    }

    /// Takes the queue's turn again and again until `done` holds, fifty turns at most and each in ten seconds
    /// at most: for a look that expects what the screens set going in the turn to have changed something, the
    /// change being the sign waited for. It returns either way; the look after it says whether the change came.
    @MainActor
    func afterTheQueuesTurn(until done: @MainActor () throws -> Bool) async throws {
        for _ in 0..<50 {
            if try done() { return }
            await Task.yield()
            _ = try await within(10, "the queue's turn never came round") { await PendingQueue.betweenFlushes {} }
        }
    }

    /// Returns once `count` have asked for the queue's turn and are not back from it -- whoever has it, and
    /// those waiting behind it (`PendingQueue.inLineForTheTurn`) -- and are as many a thousand turns later, which
    /// one that did not wait would not be, failing the test if they have not within ten seconds: for a look that
    /// needs what was set going in a task of its own to be waiting behind the one that holds the turn. A test waits
    /// for the one that holds it to be alone in line first, so that one still on its way back from an earlier turn is
    /// not taken for one waiting behind it.
    @MainActor
    func untilInLineForTheTurn(_ count: Int, _ what: String) async throws {
        try await until(what) {
            guard await PendingQueue.inLineForTheTurn == count else { return false }
            await aThousandTurns()
            return await PendingQueue.inLineForTheTurn == count
        }
    }
}
