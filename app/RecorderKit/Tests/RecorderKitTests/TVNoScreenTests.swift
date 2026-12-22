import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// What the overnight run and the Shortcuts action do for the television, which have no screen and no link:
/// one attempt at it (`TVDriver.sendWithNoScreen`), asked of the invented television in standby (`DemoTV`)
/// over a line a test can bend at one request (`TVGate`). Every value is invented, and every row starts hours
/// ahead by the real clock, at a whole second as the cache keeps a start.
final class TVNoScreenTests: XCTestCase {
    private static let kept = TVCredentials(clientID: "BDBridge:test", cookie: "kept")

    // What is asked of a television, by its method.
    private static let mac = "getSystemSupportedFunction", disk = "getStorageList", list = "getScheduleList"
    private static let stations = "getContentList", question = "getConflictScheduleList", create = "addSchedule"

    /// An answer that is not what any of the reads gives.
    private static let unreadable = HTTPResponse(statusCode: 200, body: Data(#"{"result":[],"id":1}"#.utf8))

    private struct Home {
        let television: DemoTV
        let gate: TVGate
        let client: ScalarClient
        let store: GuideStore
    }

    /// An invented television in standby that wakes on `mac`, knows the client and receives the one sample
    /// station, behind a gate, and a queue holding `rows`. The client has `credentials` unless said.
    private func home(_ rows: [PendingReservation] = [], mac: String = DemoTV.mac,
                      credentials: TVCredentials? = TVNoScreenTests.kept) async throws -> Home {
        let television = DemoTV(mac: mac)
        await television.knows(Self.kept.clientID, cookie: "kept")
        await television.receives([DemoTV.Station()])
        let gate = TVGate(television)
        let store = try temporaryStore()
        for row in rows { try await store.queue(row) }
        let client = ScalarClient(host: Stub.host, transport: gate, credentials: MemoryTVCredentials(credentials))
        return Home(television: television, gate: gate, client: client, store: store)
    }

    /// One attempt from `home`, as a run with no screen makes it, against the MAC saved as `mac`.
    private func send(_ home: Home, knownAs mac: String? = DemoTV.mac) async -> NoScreenSending {
        await TVDriver.sendWithNoScreen(home.client, store: home.store, knownAs: mac)
    }

    /// A reservation of the programme `programme` on the sample station, waiting for the television unless
    /// said, `hours` from now.
    private func waiting(_ title: String, _ programme: Int, in hours: Double = 2, reason: String? = nil,
                         for target: DeviceSlot = .tv) -> PendingReservation {
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + hours * 3600).rounded(.down))
        let station = DemoTV.Station()
        let request = ReservationRequest(title: title, start: start, durationSec: 1800, repeatCode: "1",
                                         broadcastingType: Codes.broadcasting["td"] ?? 0,
                                         serviceID: station.serviceID, qualityCode: 100, eventID: programme)
        return PendingReservation(request: request, serviceName: station.name,
                                  queuedAt: Date(timeIntervalSince1970: 1_793_000_000), problem: reason,
                                  target: target)
    }

    /// Each request the television was sent, as it puts them down: the method, and whether a cookie came.
    private func sent(_ methods: [String], cookie: Bool) -> [String] {
        methods.map { "\($0) cookie=\(cookie ? "yes" : "no") pin=no" }
    }

    // MARK: - the attempt

    /// With nothing the television could be sent, nothing is asked of it: no row, only the recorder's, only
    /// one with a reason on it, which waits for the reader, or only one whose programme is over -- which is
    /// not dropped here either: no flush runs. With no registration kept on the phone, none at all or one
    /// with no cookie, the MAC is read with no cookie and nothing else goes: the round stops for want of a
    /// registration before its first request that needs one, and the row waits as it was.
    func testNothingWaitingAsksNothingAndNoRegistrationStopsAfterTheMAC() async throws {
        let cases: [(String, [PendingReservation])] = [
            ("nothing waiting", []),
            ("the recorder's alone", [waiting("サンプル紀行", 50102, for: .recorder)]),
            ("a row with a reason on it", [waiting("サンプル劇場", 50101, reason: "この局は録画できません")]),
            ("a row that is over", [waiting("サンプル天気", 50103, in: -2)]),
        ]
        for (name, rows) in cases {
            let home = try await home(rows)
            expectEqual(await send(home), .nothingWaiting, name)
            expectEqual(await home.gate.asked, [], name)
            expectEqual(try await home.store.pendingReservations(), rows, name)
        }

        let row = waiting("サンプル劇場", 50101)
        let unregistered: [(String, TVCredentials?)] = [
            ("no registration", nil), ("a registration with no cookie", TVCredentials(clientID: "BDBridge:test")),
        ]
        for (name, credentials) in unregistered {
            let home = try await home([row], credentials: credentials)
            expectEqual(await send(home), .sent(PendingQueue.Outcome(slot: .tv, stopped: .needsPairing)), name)
            expectEqual(await home.television.calls, sent([Self.mac], cookie: false), name)
            expectEqual(try await home.store.pendingReservations(), [row], name)
        }
    }

    /// A television in standby is asked, in this order and each once: the MAC with no cookie, then the round
    /// with the cookie -- the disk, the list, the stations, the question, the create and the list again. The
    /// reservation is then on it once and gone from the queue. Nothing renews the registration, reads the
    /// power or the model, sets the power or deletes anything. Two rows of one kind read the stations once.
    func testInStandbyTheMACAndTheRoundGoAndNothingElse() async throws {
        let row = waiting("サンプル劇場", 50101)
        let home = try await home([row])

        let sending = await send(home)

        guard case .sent(let outcome) = sending else { return XCTFail("no round ran: \(sending)") }
        XCTAssertEqual(outcome.sent.map(\.id), [row.id])
        XCTAssertNil(outcome.stopped)
        let calls = await home.television.calls
        XCTAssertEqual(calls, sent([Self.mac], cookie: false)
                       + sent([Self.disk, Self.list, Self.stations, Self.question, Self.create, Self.list],
                              cookie: true))
        let never = ["actRegister", "setPowerStatus", "deleteSchedule", "getPowerStatus", "getInterfaceInformation"]
        XCTAssertEqual(calls.filter { call in never.contains { call.hasPrefix("\($0) ") } }, [])
        expectEqual(await home.television.schedules.map(\.eventId), [50101])
        expectEqual(try await home.store.pendingReservations(), [])

        let two = try await self.home([waiting("サンプル劇場", 50101), waiting("サンプル紀行", 50102, in: 3)])
        guard case .sent(let both) = await send(two) else { return XCTFail("no round ran for two") }
        XCTAssertEqual(both.sent.count, 2)
        expectEqual(await two.gate.asked.filter { $0 == Self.stations }.count, 1, "the stations read for each row")
        expectEqual(await two.television.schedules.map(\.eventId), [50101, 50102])
    }

    /// Another television at the address, with the MAC saved: nothing more is sent, no cookie goes, and the
    /// row waits as it was. The MAC a television gives is read as an attach reads it, and held against the
    /// one saved by the rule a connect holds it by: given in capitals with dashes, against the saved one as
    /// the app writes it; given as the app writes it, against one saved in capitals; and with none saved.
    func testAnotherTelevisionIsSentNoCookieAndTheMACIsHeldAsAConnectHoldsIt() async throws {
        let row = waiting("サンプル劇場", 50101)
        let another = try await home([row])
        await another.television.becomeAnother(mac: "f8:4e:17:00:00:0b")

        expectEqual(await send(another), .anotherAnswered)
        expectEqual(await another.television.calls, sent([Self.mac], cookie: false))
        expectEqual(try await another.store.pendingReservations(), [row])

        let cases: [(String, television: String, saved: String?)] = [
            ("given in capitals with dashes", "F8-4E-17-00-00-0A", DemoTV.mac),
            ("saved in capitals", DemoTV.mac, "F8:4E:17:00:00:0A"),
            ("none saved", DemoTV.mac, nil),
        ]
        for (name, television, saved) in cases {
            let home = try await home([row], mac: television)
            let sending = await send(home, knownAs: saved)
            guard case .sent(let outcome) = sending else {
                XCTFail("\(name): \(sending)")
                continue
            }
            XCTAssertEqual(outcome.sent.map(\.id), [row.id], name)
        }
    }

    /// Silence at the MAC, and an answer to it that does not read, are a television that did not answer:
    /// no round, and the row as it was, with no reason. A create that is carried out and whose answer is lost
    /// stops the round there, with nothing sent after it and nothing written on the row; the next attempt
    /// finds it in the television's list and sends no create.
    func testSilenceLosesNothingAndACreateThatMetItIsFoundNextTime() async throws {
        let row = waiting("サンプル劇場", 50101)
        let silent = try await home([row])
        await silent.television.goSilent()
        expectEqual(await send(silent), .unreachable)
        expectEqual(await silent.gate.asked, [Self.mac])
        expectEqual(try await silent.store.pendingReservations(), [row])

        let unread = try await home([row])
        await unread.gate.answer(Self.mac, with: Self.unreadable)
        expectEqual(await send(unread), .unreachable, "an answer that does not read")
        expectEqual(try await unread.store.pendingReservations(), [row])

        let lost = try await home([row])
        await lost.television.atTheNextCreate(.carriedOutAndNotAnswered)
        let first = await send(lost)
        guard case .sent(let outcome) = first else { return XCTFail("no round ran: \(first)") }
        XCTAssertEqual(outcome.stopped, .silent(afterSending: true))
        expectEqual(await lost.gate.asked.last, Self.create, "something was sent after the create")
        expectEqual(await lost.gate.asked.filter { $0 == Self.create }.count, 1)
        expectEqual(try await lost.store.pendingReservations(), [row])

        let creates = await lost.gate.asked.filter { $0 == Self.create }.count
        let second = await send(lost)
        guard case .sent(let found) = second else { return XCTFail("no round ran the second time: \(second)") }
        XCTAssertEqual(found.alreadyThere.map(\.id), [row.id])
        expectEqual(await lost.gate.asked.filter { $0 == Self.create }.count, creates, "a create was sent again")
        expectEqual(await lost.television.schedules.map(\.eventId), [50101])
        expectEqual(try await lost.store.pendingReservations(), [])
    }

    /// There is nobody to consent with no screen. A row held for what it would stop from recording -- the
    /// very reason the television would give now -- waits for the reader beside a row that goes by itself:
    /// the free one is made, and the held one keeps its reason with no question or create sent for it.
    func testARowHeldForWhatItWouldStopWaitsWithNoScreen() async throws {
        var held = waiting("サンプル映画", 50105)
        let holding = [
            DemoTV.Schedule(id: "recording.21", serviceID: 1032, station: "サンプル放送", title: "サンプル寄席",
                            start: held.request.start),
            DemoTV.Schedule(id: "recording.22", serviceID: 1040, station: "サンプル放送2", title: "サンプル音楽館",
                            start: held.request.start),
        ]
        held.problem = TVDriver.wouldStop(naming: [holding[0].row])
        let free = waiting("サンプル紀行", 50102, in: 4)
        let home = try await home([held, free])
        await home.television.put(holding)

        let sending = await send(home)

        guard case .sent(let outcome) = sending else { return XCTFail("no round ran: \(sending)") }
        XCTAssertEqual(outcome.sent.map(\.id), [free.id])
        XCTAssertEqual(outcome.held, [held])
        expectEqual(try await home.store.pendingReservations(), [held])
        let asked = await home.gate.asked
        XCTAssertEqual(asked.filter { $0 == Self.question }.count, 1, "the held row was asked about")
        XCTAssertEqual(asked.filter { $0 == Self.create }.count, 1, "the held row was sent")
        expectEqual(await home.television.schedules.map(\.id), ["recording.21", "recording.22", "recording.23"])
    }

    // MARK: - what it says

    /// What the Shortcuts action is told of a run, every time and in the reader's words: what the queue says of the
    /// round, naming the device it is handed, then what stands in the way of what still waits. Nothing where nothing
    /// waited, or where another sending had taken what did. The television not answering, at its MAC or at the round's
    /// opening; another television; the disk away, said after the queue's sentence for a row dropped on the way, a
    /// viewing reservation begun among them, and after the one for a viewing reservation made with the disk away, which
    /// keeps the recordings back; a registration wanted, none kept or one the television no longer takes; silence at a
    /// create, said in its own sentence only where the queue has none for the round cut short; answers that say nothing
    /// at the opening; a row passed over, which is the queue's to say. Silence after a row was made or passed over is
    /// the queue's to say as well: the television had answered that run, and is not said not to.
    func testWhatARunSaysIsWhatTheQueueSaysAndThenWhatStandsInTheWay() async throws {
        let row = waiting("サンプル劇場", 50101), later = waiting("サンプル紀行", 50102, in: 3)
        let over = waiting("サンプル天気", 50103, in: -2)
        var watching = waiting("サンプル映画", 50104, in: 4), begun = waiting("サンプル寄席", 50105, in: -0.25)
        watching.kind = .viewing
        begun.kind = .viewing
        let cutShort = "途中でテレビの応答がなくなったため、残りは次につながったときに送ります"
        let theDisk = "録画用の USB HDD が見つからないため、テレビへの録画予約は送っていません"
        let notAnswering = "テレビが応答しないため送っていません。次にテレビにつながったときに送ります"
        let toRegister = "テレビへの登録が必要です。設定の「テレビ」から登録してください"
        let metSilence = "送信の途中でテレビの応答がなくなりました。届いている場合もあるため、"
            + "送り直していません。次にテレビにつながったときに一覧で確かめ、届いていなければ送ります。"

        let cases: [(String, NoScreenSending, String?)] = [
            ("nothing waiting", await send(try await home()), nil),
            ("nothing left to send", .sent(PendingQueue.Outcome(slot: .tv)), nil),
            ("silent at the MAC", await run([row]) { await $0.television.goSilent() }, notAnswering),
            ("silent at the opening", await run([row]) { home in
                let television = home.television
                await home.gate.before(Self.disk) { await television.goSilent() }
            }, notAnswering),
            ("another television", await run([row]) { await $0.television.becomeAnother(mac: "f8:4e:17:00:00:0b") },
             "追加したテレビとは別の機器が応答しました。設定の「テレビ」で「テレビを外す」を選んでから、もう一度追加してください。"),
            ("one row made", await run([row]), "送信待ちだった「サンプル劇場」をテレビに予約しました"),
            ("the disk away", await run([row]) { await $0.television.unmount() }, theDisk),
            ("a row over, then the disk away", await run([over, row]) { await $0.television.unmount() },
             "テレビ宛の「サンプル天気」は放送が終わっていたため、送らずに削除しました。" + theDisk),
            ("a viewing reservation made with the disk away, a recording kept back",
             await run([watching, row]) { await $0.television.unmount() },
             "送信待ちだった「サンプル映画」をテレビに予約しました。" + theDisk),
            ("a viewing reservation begun, then the disk away",
             await run([begun, row]) { await $0.television.unmount() },
             "テレビ宛の視聴予約「サンプル寄席」は放送が始まっていたため、送らずに削除しました。" + theDisk),
            ("no registration kept", await run([row], credentials: nil), toRegister),
            ("a cookie it no longer takes",
             await run([row], credentials: TVCredentials(clientID: "BDBridge:test", cookie: "run out")), toRegister),
            ("silent at the first create",
             await run([row]) { await $0.television.atTheNextCreate(.carriedOutAndNotAnswered) }, metSilence),
            ("silent at the second create", await run([row, later]) { home in
                let television = home.television
                await home.gate.before(Self.create) {
                    if await television.calls.filter({ $0.hasPrefix(Self.create) }).count == 1 {
                        await television.goSilent()
                    }
                }
            }, "送信待ちだった「サンプル劇場」をテレビに予約しました。"
                + "途中でテレビの応答がなくなったため、残りは次につながったときに送ります"),
            ("one row made, then silent at the next question", await run([row, later]) { home in
                let television = home.television
                await home.gate.before(Self.question) {
                    if await television.calls.filter({ $0.hasPrefix(Self.create) }).count == 1 {
                        await television.goSilent()
                    }
                }
            }, "送信待ちだった「サンプル劇場」をテレビに予約しました。" + cutShort),
            ("one row passed over, then silent",
             .sent(PendingQueue.Outcome(slot: .tv, deferred: [row], stopped: .silent(afterSending: false))),
             "「サンプル劇場」はテレビに送れなかったため、次の機会にもう一度送ります。" + cutShort),
            ("nothing that reads at the opening",
             await run([row]) { await $0.gate.answer(Self.disk, with: Self.unreadable) },
             "テレビの応答を読み取れなかったため、テレビへの予約は送っていません"),
            ("a row passed over", await run([row]) { await $0.gate.answer(Self.stations, with: Self.unreadable) },
             "「サンプル劇場」はテレビに送れなかったため、次の機会にもう一度送ります"),
        ]
        for (name, sending, says) in cases {
            XCTAssertEqual(TVDriver.says(sending, naming: "テレビ"), says, name)
        }
    }

    /// What a run tells once is handed when the cookie in hand arrived (`TVCredentials.cookieReceived`): as
    /// its own turn begins with no round -- nothing waiting -- and as its round begins. A round refused for
    /// its cookie while the cookie in the store stays as it was is handed on with its stop, not as refused for
    /// the cookie before, and back as it came; so is a run with no round.
    func testWhatIsToldOnceIsHandedTheCookieItsTurnOrItsRoundBeganUnder() async throws {
        let arrived = Date(timeIntervalSince1970: 1_793_000_000)
        let given = TVCredentials(clientID: Self.kept.clientID, cookie: "never given", cookieReceived: arrived)

        let idle = try await home(credentials: given)
        let alone = await TVDriver.sendWithNoScreen(idle.client, store: idle.store, knownAs: DemoTV.mac,
                                                    now: Self.now) { sending, registration, before in
            (sending, registration, before)
        }
        XCTAssertEqual(alone.sending, .nothingWaiting)
        XCTAssertEqual(alone.after.0, .nothingWaiting)
        XCTAssertEqual(alone.after.1, arrived, "a run with no round was not handed when its cookie arrived")
        XCTAssertFalse(alone.after.2, "a run with no round was handed as refused for the cookie before")

        let refused = try await home([row("サンプル劇場", 50101, at: 60)], credentials: given)
        let ran = await TVDriver.sendWithNoScreen(refused.client, store: refused.store, knownAs: DemoTV.mac,
                                                  now: Self.now) { sending, registration, before in
            (sending, registration, before)
        }
        guard case .sent(let told) = ran.after.0, case .sent(let came) = ran.sending else {
            return XCTFail("no round ran: \(ran)")
        }
        XCTAssertEqual(told.stopped, .needsPairing, "a refusal of the cookie in hand was not handed on")
        XCTAssertEqual(came.stopped, .needsPairing)
        XCTAssertEqual(ran.after.1, arrived, "a round was not handed when its cookie arrived")
        XCTAssertFalse(ran.after.2, "a refusal of the cookie in hand was handed as one of the cookie before")
    }

    /// A round refused for its cookie after the cookie in the store has changed under it -- the television
    /// registered again, or the cookie renewed, as the round's first request that needs one goes -- heard
    /// that of the cookie before: what the run tells once is handed the round without that stop, as refused
    /// for the cookie before, and when the cookie it began with arrived. The round is handed back as it came,
    /// refused.
    func testARoundRefusedOnceItsCookieHasChangedIsHandedOnWithoutTheStop() async throws {
        let arrived = Date(timeIntervalSince1970: 1_793_000_000)
        let later = Date(timeIntervalSince1970: 1_793_000_600)
        let television = DemoTV()
        await television.knows(Self.kept.clientID, cookie: "kept")
        await television.receives([DemoTV.Station()])
        let gate = TVGate(television)
        let store = try temporaryStore()
        try await store.queue(row("サンプル劇場", 50101, at: 60))
        let credentials = MemoryTVCredentials(TVCredentials(clientID: Self.kept.clientID, cookie: "never given",
                                                            cookieReceived: arrived))
        await gate.before(Self.disk) {
            credentials.save(TVCredentials(clientID: Self.kept.clientID, cookie: "never given either",
                                           cookieReceived: later))
        }
        let client = ScalarClient(host: Stub.host, transport: gate, credentials: credentials)

        let ran = await TVDriver.sendWithNoScreen(client, store: store, knownAs: DemoTV.mac, now: Self.now) {
            sending, registration, before in (sending, registration, before)
        }

        guard case .sent(let told) = ran.after.0, case .sent(let came) = ran.sending else {
            return XCTFail("no round ran: \(ran)")
        }
        XCTAssertNil(told.stopped, "a refusal of the cookie before was handed on as a registration wanted")
        XCTAssertTrue(ran.after.2, "a refusal of the cookie before was not handed on as such")
        XCTAssertEqual(ran.after.1, arrived, "the round was not handed when the cookie it began with arrived")
        XCTAssertEqual(came.stopped, .needsPairing, "the round was not handed back as it came")
        expectEqual(await gate.asked.filter { $0 == Self.disk }.count, 2, "the newer cookie was not tried")
    }

    /// A run with no round is handed when the cookie in the store arrived as the run began, not as its turn
    /// came: what it found -- here, another television answering -- was found of the television as registered
    /// then, before it asked for the turn. The cookie in the store changes as the MAC is read: a registration
    /// made as the run reads it. And it changes as the queue is read, before the MAC: the queue is out of the
    /// run's reach until the cookie in the store is first read, and is put back then, with a cookie that
    /// arrived later saved in its place. A run that read the cookie only after the queue would find nothing
    /// waiting; one that read it again after the queue would be handed the later one.
    func testARunWithNoRoundIsHandedTheCookieInTheStoreAsItBegan() async throws {
        let arrived = Date(timeIntervalSince1970: 1_793_000_000)
        let later = Date(timeIntervalSince1970: 1_793_000_600)
        let television = DemoTV(mac: "f8:4e:17:00:00:0b")
        await television.knows(Self.kept.clientID, cookie: "kept")
        await television.receives([DemoTV.Station()])
        let gate = TVGate(television)
        let store = try temporaryStore()
        try await store.queue(row("サンプル劇場", 50101, at: 60))
        let credentials = MemoryTVCredentials(TVCredentials(clientID: Self.kept.clientID, cookie: "kept",
                                                            cookieReceived: arrived))
        await gate.before(Self.mac) {
            credentials.save(TVCredentials(clientID: Self.kept.clientID, cookie: "kept again", cookieReceived: later))
        }
        let client = ScalarClient(host: Stub.host, transport: gate, credentials: credentials)

        let ran = await TVDriver.sendWithNoScreen(client, store: store, knownAs: DemoTV.mac, now: Self.now) {
            sending, registration, before in (sending, registration, before)
        }

        XCTAssertEqual(ran.sending, .anotherAnswered, "the run was meant to find another television")
        XCTAssertEqual(ran.after.0, .anotherAnswered)
        XCTAssertEqual(ran.after.1, arrived, "a run with no round was handed the cookie of its turn, not its own")
        XCTAssertFalse(ran.after.2, "a run with no round was handed as refused for the cookie before")

        let path = temporaryPath()
        let queued = try GuideStore(path: path)
        try await queued.queue(row("サンプル劇場", 50101, at: 60))
        let behind = QueueBehindTheCookie(TVCredentials(clientID: Self.kept.clientID, cookie: "kept",
                                                        cookieReceived: arrived),
                                          then: TVCredentials(clientID: Self.kept.clientID, cookie: "kept again",
                                                              cookieReceived: later),
                                          queueIn: path)
        let another = DemoTV(mac: "f8:4e:17:00:00:0b")
        await another.knows(Self.kept.clientID, cookie: "kept")
        let reading = ScalarClient(host: Stub.host, transport: another, credentials: behind)

        let asTheQueueIsRead = await TVDriver.sendWithNoScreen(reading, store: queued, knownAs: DemoTV.mac,
                                                               now: Self.now) {
            sending, registration, before in (sending, registration, before)
        }

        XCTAssertEqual(behind.moved, [SQLITE_OK, SQLITE_OK],
                       "set up wrong: the queue was not put out of the run's reach and back")
        XCTAssertEqual(asTheQueueIsRead.sending, .anotherAnswered,
                       "the run read the queue before the cookie in the store: \(asTheQueueIsRead.sending)")
        XCTAssertEqual(asTheQueueIsRead.after.1, arrived,
                       "a run with no round was handed a cookie read after the queue, not the one as it began")
    }

    /// What a run tells once is decided by the rule after its round, then whether the television is still saved is
    /// asked, and only then is it handed over, with what to keep, and handed back the same. A television taken away
    /// while the run was out is told nothing and nothing is to be kept of it, though what was found is news; what
    /// the run came to is handed back.
    func testWhetherTheTelevisionIsStillSavedIsAskedOnceWhatToTellIsDecided() async throws {
        for saved in [true, false] {
            let home = try await home([waiting("サンプル劇場", 50101)])
            let steps = Steps()
            await home.gate.before(Self.create) { steps.note("create") }

            let ran = await TVDriver.sendWithNoScreen(
                home.client, store: home.store, knownAs: DemoTV.mac,
                told: { steps.note("told"); return ToldOnce() }, nextRun: Date().addingTimeInterval(6 * 3600),
                stillSaved: { steps.note("saved"); return saved }) { notices, kept in
                steps.note("tell \(notices.queue ?? "nothing"), \(kept == nil ? "nothing to keep" : "to keep")")
            }

            let said = "送信待ちだった「サンプル劇場」をテレビに予約しました"
            XCTAssertEqual(steps.all, ["create", "told", "saved"] + (saved ? ["tell \(said), to keep"] : []))
            guard case .sent(let round) = ran.sending else { return XCTFail("no round ran: \(ran.sending)") }
            XCTAssertEqual(round.sent.map(\.request.title), ["サンプル劇場"])
            XCTAssertEqual(ran.told?.notices, saved ? NoScreenNotices(queue: said) : nil)
            XCTAssertEqual(ran.told?.kept, saved ? ToldOnce() : nil)
        }
    }

    /// Once its time is up a run hands over only what the queue says of a round with news, without its sentence for
    /// being cut short by silence, and nothing to keep. Silence alone, at a read or at the create, another
    /// television, and a registration wanted hand over nothing, each of which a run with its time left tells of here:
    /// the reservation starts before the next run.
    func testOnceItsTimeIsUpARunTellsOnlyWhatTheQueueSaysAndKeepsNothing() async throws {
        let theatre = waiting("サンプル劇場", 50101), travels = waiting("サンプル紀行", 50102, in: 3)
        let silentAtTheSecond: @Sendable (TVGate) async -> Void = { gate in
            await gate.before(Self.create) { [weak gate] in
                guard let gate, await gate.asked.filter({ $0 == Self.create }).count == 2 else { return }
                await gate.silence(Self.create)
            }
        }
        let cases: [(name: String, rows: [PendingReservation], mac: String, credentials: TVCredentials?,
                     bend: @Sendable (TVGate) async -> Void, says: String?)] = [
            ("one made and silence at the next create", [theatre, travels], DemoTV.mac, Self.kept, silentAtTheSecond,
             "送信待ちだった「サンプル劇場」をテレビに予約しました"),
            ("silence at the only create", [theatre], DemoTV.mac, Self.kept, { await $0.silence(Self.create) }, nil),
            ("silence at a read", [theatre], DemoTV.mac, Self.kept, { await $0.silence(Self.list) }, nil),
            ("nobody reached", [theatre], DemoTV.mac, Self.kept, { await $0.silence(Self.mac) }, nil),
            ("another television", [theatre], "f8:4e:17:00:00:0b", Self.kept, { _ in }, nil),
            ("a registration wanted", [theatre], DemoTV.mac, nil, { _ in }, nil),
        ]
        for (name, rows, mac, credentials, bend, says) in cases {
            for timeIsUp in [false, true] {
                let home = try await home(rows, mac: mac, credentials: credentials)
                await bend(home.gate)
                let handed = Steps()
                // The task is cancelled in the turn, after the round: a rule that looked earlier would not see it.
                let ran = await Task {
                    await TVDriver.sendWithNoScreen(
                        home.client, store: home.store, knownAs: DemoTV.mac,
                        told: {
                            if timeIsUp { withUnsafeCurrentTask { $0?.cancel() } }
                            return ToldOnce()
                        }, nextRun: Date().addingTimeInterval(6 * 3600), stillSaved: { true },
                        tell: { _, _ in handed.note("handed") })
                }.value

                if timeIsUp {
                    XCTAssertEqual(ran.told?.notices, says.map { NoScreenNotices(queue: $0) }, name)
                    XCTAssertNil(ran.told?.kept, name)
                    XCTAssertEqual(handed.all, says == nil ? [] : ["handed"], name)
                } else {
                    let notices = ran.told?.notices
                    XCTAssertNotNil(notices?.queue ?? notices?.notYet, "nothing to tell with its time left: \(name)")
                    XCTAssertNotEqual(notices?.queue, says ?? "", "nothing kept back once the time is up: \(name)")
                    XCTAssertNotNil(ran.told?.kept, name)
                    XCTAssertEqual(handed.all, ["handed"], name)
                }
            }
        }
    }

    /// One attempt from a home of `rows`, bent first as a test says.
    private func run(_ rows: [PendingReservation], credentials: TVCredentials? = TVNoScreenTests.kept,
                     _ bend: (Home) async -> Void = { _ in }) async -> NoScreenSending {
        guard let home = try? await home(rows, credentials: credentials) else { return .nothingWaiting }
        await bend(home)
        return await send(home)
    }

    // MARK: - told once

    /// Eight in the evening in Japan on Sunday 1 November 2026, and the next overnight run, at two.
    private static let now = Date(timeIntervalSince1970: 1_793_530_800)
    private static let nextRun = Date(timeIntervalSince1970: 1_793_552_400)

    /// A reservation waiting for the television unless said, starting `minutes` after eight that evening.
    private func row(_ title: String, _ programme: Int, at minutes: Double, for durationSec: Int = 1800,
                     reason: String? = nil, target: DeviceSlot = .tv) -> PendingReservation {
        let request = ReservationRequest(title: title, start: Self.now + minutes * 60, durationSec: durationSec,
                                         repeatCode: "1", broadcastingType: Codes.broadcasting["td"] ?? 0,
                                         serviceID: 1024, qualityCode: 100, eventID: programme)
        return PendingReservation(request: request, serviceName: "サンプルテレビ",
                                  queuedAt: Date(timeIntervalSince1970: 1_793_000_000), problem: reason, target: target)
    }

    /// One run with no screen, what it came to and the queue read after it, and what it is to tell.
    private struct Run {
        let name: String
        let sending: NoScreenSending
        var waiting: [PendingReservation]? = []
        var queue: String?
        var notYet: String?
        var withdraws = false
        var withdrawsQueue = false
    }

    /// The runs one after another from `told`, each held to what it is to tell. What is told after the last.
    ///
    /// Told with the process's time zone set to one that is not Japan's, whatever the machine's is: a start is
    /// to be written out in Japan's, and on a machine in Japan a start written in the machine's own would read
    /// the same.
    @discardableResult
    private func tell(_ runs: [Run], from told: ToldOnce = ToldOnce()) -> ToldOnce {
        let zone = NSTimeZone.default
        NSTimeZone.default = .gmt
        defer { NSTimeZone.default = zone }
        var told = told
        for run in runs {
            let (notices, next) = told.after(run.sending, waiting: run.waiting, before: Self.nextRun, now: Self.now,
                                             naming: "テレビ")
            XCTAssertEqual(notices, NoScreenNotices(queue: run.queue, notYet: run.notYet, withdrawsNotYet: run.withdraws,
                                                    withdrawsQueue: run.withdrawsQueue),
                           run.name)
            told = next
        }
        return told
    }

    /// A stop is told once, and again after a run that got past the round's opening, after one with nothing
    /// waiting, and after another stop. A run that learnt nothing of the television -- silent, or answering
    /// with nothing that reads -- leaves what was told as it was, and a television that does not answer is
    /// never told on its own. One silent after a row was made or passed over did learn something: it got
    /// past the opening, and says nothing of the silence beyond what the queue says. What a round made is
    /// news, as the recorder's is. Silence at a create is told each time, in its own sentence only where the
    /// queue has none for the round it cut short.
    func testAStopIsToldOnceUntilSomethingHasChanged() {
        let morning = row("サンプル天気", 50103, at: 420)
        let disk = NoScreenSending.sent(PendingQueue.Outcome(slot: .tv,
                                                             stopped: .cannotRecord(reason: TVDriver.diskNotFound)))
        let theDisk = "録画用の USB HDD が見つからないため、テレビへの録画予約は送っていません"
        let went = NoScreenSending.sent(PendingQueue.Outcome(slot: .tv, sent: [morning]))
        let unread = NoScreenSending.sent(PendingQueue.Outcome(slot: .tv, stopped: .saysNothing))
        let unregistered = NoScreenSending.sent(PendingQueue.Outcome(slot: .tv, stopped: .needsPairing))
        let waits: [PendingReservation] = [morning]

        let twice = tell([Run(name: "the disk", sending: disk, waiting: waits, queue: theDisk),
                          Run(name: "the disk again", sending: disk, waiting: waits)])
        XCTAssertEqual(twice, ToldOnce(stop: .disk))
        let afterARound = tell([Run(name: "the disk", sending: disk, waiting: waits, queue: theDisk),
                                Run(name: "a round that went", sending: went, waiting: [],
                                    queue: "送信待ちだった「サンプル天気」をテレビに予約しました"),
                                Run(name: "the disk after a round", sending: disk, waiting: waits, queue: theDisk)])
        XCTAssertEqual(afterARound, ToldOnce(stop: .disk))
        tell([Run(name: "the disk", sending: disk, waiting: waits, queue: theDisk),
              Run(name: "nothing waiting", sending: .nothingWaiting, waiting: []),
              Run(name: "the disk after nothing waiting", sending: disk, waiting: waits, queue: theDisk)])
        let silent = tell([Run(name: "the disk", sending: disk, waiting: waits, queue: theDisk),
                           Run(name: "the television silent", sending: .unreachable, waiting: waits),
                           Run(name: "the disk after a silent run", sending: disk, waiting: waits)])
        XCTAssertEqual(silent, ToldOnce(stop: .disk))
        tell([Run(name: "the disk", sending: disk, waiting: waits, queue: theDisk),
              Run(name: "nothing that reads", sending: unread, waiting: waits),
              Run(name: "the disk after nothing that reads", sending: disk, waiting: waits)])
        let another = tell([Run(name: "the disk", sending: disk, waiting: waits, queue: theDisk),
                            Run(name: "another television", sending: .anotherAnswered, waiting: waits,
                                queue: "追加したテレビとは別の機器が応答しました。設定の「テレビ」で「テレビを外す」を選んでから、もう一度追加してください。")])
        XCTAssertEqual(another, ToldOnce(stop: .another))
        tell([Run(name: "no registration", sending: unregistered, waiting: waits,
                  queue: "テレビへの登録が必要です。設定の「テレビ」から登録してください"),
              Run(name: "no registration again", sending: unregistered, waiting: waits)])
        tell([Run(name: "silent", sending: .unreachable, waiting: waits),
              Run(name: "silent again", sending: .unreachable, waiting: waits)])
        tell([Run(name: "only a row passed over", sending: .sent(PendingQueue.Outcome(slot: .tv, deferred: [morning])),
                  waiting: waits)])

        let cutShort = "途中でテレビの応答がなくなったため、残りは次につながったときに送ります"
        let madeThenSilent = NoScreenSending.sent(PendingQueue.Outcome(slot: .tv, sent: [morning],
                                                                       stopped: .silent(afterSending: false)))
        tell([Run(name: "the disk", sending: disk, waiting: waits, queue: theDisk),
              Run(name: "made, then silent", sending: madeThenSilent, waiting: [],
                  queue: "送信待ちだった「サンプル天気」をテレビに予約しました。" + cutShort),
              Run(name: "the disk after made, then silent", sending: disk, waiting: waits, queue: theDisk)])
        let passedOverThenSilent = NoScreenSending.sent(PendingQueue.Outcome(slot: .tv, deferred: [morning],
                                                                             stopped: .silent(afterSending: false)))
        tell([Run(name: "the disk", sending: disk, waiting: waits, queue: theDisk),
              Run(name: "passed over, then silent", sending: passedOverThenSilent, waiting: waits),
              Run(name: "the disk after passed over, then silent", sending: disk, waiting: waits, queue: theDisk)])

        let metSilence = "送信の途中でテレビの応答がなくなりました。届いている場合もあるため、"
            + "送り直していません。次にテレビにつながったときに一覧で確かめ、届いていなければ送ります。"
        tell([Run(name: "silent at the first create",
                  sending: .sent(PendingQueue.Outcome(slot: .tv, stopped: .silent(afterSending: true))),
                  waiting: waits, queue: metSilence),
              Run(name: "silent at the first create again",
                  sending: .sent(PendingQueue.Outcome(slot: .tv, stopped: .silent(afterSending: true))),
                  waiting: waits, queue: metSilence)])
        let madeThenSilentAtACreate = NoScreenSending.sent(PendingQueue.Outcome(slot: .tv, sent: [morning],
                                                                                stopped: .silent(afterSending: true)))
        tell([Run(name: "silent at the second create", sending: madeThenSilentAtACreate, waiting: [],
                  queue: "送信待ちだった「サンプル天気」をテレビに予約しました。" + cutShort)])
    }

    /// The notice that asked for a registration goes once the want of one is forgotten: after a run with
    /// nothing waiting, after a round that got as far as a row with nothing of its own to say, and after
    /// another stop that the late notice carries. A run that says something of the queue puts its own notice
    /// in that one's place instead, and one that learnt nothing of the television, or was refused again,
    /// leaves it. No other stop forgotten takes the queue's notice away.
    func testTheNoticeAskingForARegistrationGoesOnceTheWantOfOneIsForgotten() {
        let theatre = row("サンプル劇場", 50101, at: 60), morning = row("サンプル天気", 50103, at: 420)
        let unregistered = NoScreenSending.sent(PendingQueue.Outcome(slot: .tv, stopped: .needsPairing))
        let asked = Run(name: "no registration", sending: unregistered, waiting: [morning],
                        queue: "テレビへの登録が必要です。設定の「テレビ」から登録してください")
        let disk = NoScreenSending.sent(PendingQueue.Outcome(slot: .tv,
                                                             stopped: .cannotRecord(reason: TVDriver.diskNotFound)))
        let theDisk = "録画用の USB HDD が見つからないため、テレビへの録画予約は送っていません"

        tell([asked, Run(name: "nothing waiting", sending: .nothingWaiting, waiting: [], withdrawsQueue: true)])
        tell([asked, Run(name: "a row passed over, with nothing of its own to say",
                         sending: .sent(PendingQueue.Outcome(slot: .tv, deferred: [morning])), waiting: [morning],
                         withdrawsQueue: true)])
        tell([asked, Run(name: "the disk, carried by the late notice", sending: disk, waiting: [theatre],
                         notYet: "テレビにまだ届いていない予約があります（「サンプル劇場」21:00 から）。" + theDisk,
                         withdrawsQueue: true)])

        tell([asked, Run(name: "the disk", sending: disk, waiting: [morning], queue: theDisk)])
        tell([asked, Run(name: "a round that went", sending: .sent(PendingQueue.Outcome(slot: .tv, sent: [morning])),
                         waiting: [], queue: "送信待ちだった「サンプル天気」をテレビに予約しました")])
        tell([asked, Run(name: "silent", sending: .unreachable, waiting: [morning])])
        tell([asked, Run(name: "no registration again", sending: unregistered, waiting: [morning])])
        tell([Run(name: "the disk", sending: disk, waiting: [morning], queue: theDisk),
              Run(name: "nothing waiting after the disk", sending: .nothingWaiting, waiting: [])])
    }

    /// What the runs with no screen told is forgotten by a registration and by the television taken away, and
    /// their notices go with it: the warning of reservations not yet there always, whether anything was kept or
    /// not, and the notice of what became of the queue when the stop told last is the want of a registration,
    /// which that notice asked for. At a registration that notice goes as well when the stop told last is another
    /// television answering: it asked for the television to be added again, and only the one saved can be
    /// registered. With the television taken away it stays, as it does for any other stop told last, or none.
    func testWhatIsForgottenAtARegistrationOrARemovalTakesItsNoticesAway() {
        let first = Date(timeIntervalSince1970: 1_793_000_000)
        let theatre = row("サンプル劇場", 50101, at: 60)
        let cases: [(String, ToldOnce?, atARegistration: Bool, atARemoval: Bool)] = [
            ("nothing kept", nil, false, false),
            ("nothing told", ToldOnce(), false, false),
            ("rows alone", ToldOnce(rows: [theatre.id], registration: first), false, false),
            ("a registration wanted", ToldOnce(stop: .registration, registration: first), true, true),
            ("a registration wanted, with rows", ToldOnce(stop: .registration, rows: [theatre.id]), true, true),
            ("the disk", ToldOnce(stop: .disk, registration: first), false, false),
            ("another television", ToldOnce(stop: .another, registration: first), true, false),
        ]
        for (name, told, atARegistration, atARemoval) in cases {
            XCTAssertEqual(ToldOnce.withdrawn(forgetting: told, by: .registration),
                           NoScreenNotices(withdrawsNotYet: true, withdrawsQueue: atARegistration),
                           "\(name), at a registration")
            XCTAssertEqual(ToldOnce.withdrawn(forgetting: told, by: .removal),
                           NoScreenNotices(withdrawsNotYet: true, withdrawsQueue: atARemoval),
                           "\(name), at the television taken away")
        }
    }

    /// What a registration or the television taken away leaves kept of what the runs with no screen told, for
    /// the next run and the next forgetting to read: nothing, but for another television answering told last
    /// as the television is taken away. That stop is kept alone, with no rows and under no registration: its
    /// notice, which asked for the television to be added again, stays as the television is taken away, and
    /// the registration that adds it reads the stop and takes the notice away. After any other stop, or none,
    /// a registration after the television was taken away reads nothing, and the queue's notice that the
    /// television taken away left stays.
    func testWhatIsKeptOnceARegistrationOrARemovalForgetsWhatWasTold() {
        let first = Date(timeIntervalSince1970: 1_793_000_000)
        let theatre = row("サンプル劇場", 50101, at: 60)
        let wanted = ToldOnce(stop: .registration, rows: [theatre.id], registration: first)
        let another = ToldOnce(stop: .another, rows: [theatre.id], registration: first)
        let cases: [(String, ToldOnce?, atARegistration: ToldOnce?, atARemoval: ToldOnce?, queueGoesAfter: Bool)] = [
            ("nothing kept", nil, nil, nil, false),
            ("nothing told", ToldOnce(), nil, nil, false),
            ("rows alone", ToldOnce(rows: [theatre.id], registration: first), nil, nil, false),
            ("a registration wanted", wanted, nil, nil, false),
            ("the disk", ToldOnce(stop: .disk, registration: first), nil, nil, false),
            ("another television", another, nil, ToldOnce(stop: .another), true),
        ]
        for (name, told, atARegistration, atARemoval, queueGoesAfter) in cases {
            XCTAssertEqual(ToldOnce.kept(forgetting: told, by: .registration), atARegistration,
                           "\(name), at a registration")
            let removed = ToldOnce.kept(forgetting: told, by: .removal)
            XCTAssertEqual(removed, atARemoval, "\(name), at the television taken away")
            XCTAssertEqual(ToldOnce.withdrawn(forgetting: removed, by: .registration),
                           NoScreenNotices(withdrawsNotYet: true, withdrawsQueue: queueGoesAfter),
                           "\(name), at a registration after the television was taken away")
            XCTAssertNil(ToldOnce.kept(forgetting: removed, by: .registration),
                         "\(name), kept after a registration after the television was taken away")
        }
    }

    /// A row that starts before the next run and has not reached the television is told once, by the run
    /// that first finds it so, in a notice of its own that ends with what stands in its way -- the television
    /// silent, a registration wanted, answers that say nothing, silence at a create -- or, where nothing known
    /// does, with opening the app. The queue's notice then says nothing of what the late one carries. A row
    /// late since is told with the one told before, which is still late and starts first: the notice takes
    /// the last one's place. One on air is told: it is still sent. A start after midnight is written with no
    /// leading zero. Rows that start at or after the next run, carry a reason, are the recorder's or are over
    /// are never told; nor is one the round made or found there that the queue read after it still holds.
    func testALateRowIsToldOnceWithWhatStandsInItsWay() {
        let theatre = row("サンプル劇場", 50101, at: 60), journey = row("サンプル紀行", 50102, at: 210)
        let notYet = "テレビにまだ届いていない予約があります（「サンプル劇場」21:00 から）。"
        let notAnswering = "テレビが応答しないため送っていません。次にテレビにつながったときに送ります"

        tell([Run(name: "late, the television silent", sending: .unreachable, waiting: [theatre],
                  notYet: notYet + notAnswering),
              Run(name: "still late, silent again", sending: .unreachable, waiting: [theatre]),
              Run(name: "a second late row", sending: .unreachable, waiting: [theatre, journey],
                  notYet: "テレビにまだ届いていない予約があります（「サンプル劇場」21:00 から、ほか 1 件）。" + notAnswering)])
        tell([Run(name: "late, after midnight", sending: .unreachable, waiting: [row("サンプル深夜便", 50109, at: 330)],
                  notYet: "テレビにまだ届いていない予約があります（「サンプル深夜便」1:30 から）。" + notAnswering)])
        tell([Run(name: "late, no registration",
                  sending: .sent(PendingQueue.Outcome(slot: .tv, stopped: .needsPairing)), waiting: [theatre],
                  notYet: notYet + "テレビへの登録が必要です。設定の「テレビ」から登録してください")])
        tell([Run(name: "late, nothing that reads",
                  sending: .sent(PendingQueue.Outcome(slot: .tv, stopped: .saysNothing)), waiting: [theatre],
                  notYet: notYet + "テレビの応答を読み取れなかったため、テレビへの予約は送っていません")])
        tell([Run(name: "late, silent at a create",
                  sending: .sent(PendingQueue.Outcome(slot: .tv, stopped: .silent(afterSending: true))),
                  waiting: [theatre], notYet: notYet + "送信の途中でテレビの応答がなくなりました。届いている場合もあるため、"
                    + "送り直していません。次にテレビにつながったときに一覧で確かめ、届いていなければ送ります。")])
        tell([Run(name: "late, passed over", sending: .sent(PendingQueue.Outcome(slot: .tv, deferred: [theatre])),
                  waiting: [theatre], notYet: notYet + "アプリを開くと送ります")])
        tell([Run(name: "on air", sending: .unreachable, waiting: [row("サンプル中継", 50107, at: -30, for: 3600)],
                  notYet: "テレビにまだ届いていない予約があります（「サンプル中継」19:30 から）。" + notAnswering)])

        let never = [row("サンプル天気", 50103, at: 420), row("サンプル体操", 50104, at: 360),
                     row("サンプル映画", 50105, at: 120, reason: "この局は録画できません"),
                     row("サンプル討論", 50106, at: 120, target: .recorder), row("サンプル朝市", 50108, at: -120)]
        let none = tell([Run(name: "never late", sending: .unreachable, waiting: never)])
        XCTAssertEqual(none, ToldOnce())
        tell([Run(name: "made, still read as waiting", sending: .sent(PendingQueue.Outcome(slot: .tv, sent: [theatre])),
                  waiting: [theatre], queue: "送信待ちだった「サンプル劇場」をテレビに予約しました"),
              Run(name: "found there, still read as waiting",
                  sending: .sent(PendingQueue.Outcome(slot: .tv, alreadyThere: [journey])), waiting: [journey],
                  queue: "「サンプル紀行」はテレビにすでに予約がありました")])
    }

    /// The late notice is taken away by the first run that finds none of the rows it told of waiting to go,
    /// and not while one still does, nor by a run that posts a late notice of its own, nor when there was
    /// none to take away. A queue that could not be read tells no row, takes nothing away and leaves what was
    /// told. What is told reads back from its JSON as it was.
    func testTheLateNoticeIsTakenAwayOnceNoneOfItsRowsWaits() throws {
        let theatre = row("サンプル劇場", 50101, at: 60), journey = row("サンプル紀行", 50102, at: 210)
        let notAnswering = "テレビが応答しないため送っていません。次にテレビにつながったときに送ります"
        let both = tell([
            Run(name: "two late", sending: .unreachable, waiting: [theatre, journey],
                notYet: "テレビにまだ届いていない予約があります（「サンプル劇場」21:00 から、ほか 1 件）。" + notAnswering),
            Run(name: "one made", sending: .sent(PendingQueue.Outcome(slot: .tv, sent: [theatre])), waiting: [journey],
                queue: "送信待ちだった「サンプル劇場」をテレビに予約しました"),
            Run(name: "the other made", sending: .sent(PendingQueue.Outcome(slot: .tv, sent: [journey])), waiting: [],
                queue: "送信待ちだった「サンプル紀行」をテレビに予約しました", withdraws: true),
            Run(name: "nothing to take away", sending: .nothingWaiting, waiting: []),
        ])
        XCTAssertEqual(both, ToldOnce())

        let one = ToldOnce(rows: [theatre.id])
        tell([Run(name: "another late in its place", sending: .unreachable, waiting: [journey],
                  notYet: "テレビにまだ届いていない予約があります（「サンプル紀行」23:30 から）。" + notAnswering)], from: one)
        let unread = tell([Run(name: "a queue that could not be read", sending: .unreachable, waiting: nil)], from: one)
        XCTAssertEqual(unread, one)

        let told = ToldOnce(stop: .registration, rows: [theatre.id, journey.id])
        XCTAssertEqual(try JSONDecoder().decode(ToldOnce.self, from: JSONEncoder().encode(told)), told)
    }

    /// A sending of the screens' own takes the late notice away once none of the rows it told of waits to go
    /// -- gone, held with a reason, or over -- by the rule a run with no screen takes it away by, and the
    /// rows are told no more; the stop told stays, under the registration it was told under. While one of
    /// them still waits nothing changes, and with no row told of there is nothing to take away.
    func testTheScreensSendingTakesTheLateNoticeAwayOnceNoneOfItsRowsWaits() {
        let theatre = row("サンプル劇場", 50101, at: 60), journey = row("サンプル紀行", 50102, at: 210)
        let told = ToldOnce(stop: .disk, rows: [theatre.id])
        // The same programme, and so the same row, as it would read held, and once it is over.
        let held = row("サンプル劇場", 50101, at: 60, reason: "この局は録画できません")
        let over = row("サンプル劇場", 50101, at: -60)
        let cases: [(String, ToldOnce, [PendingReservation], ToldOnce?)] = [
            ("still waiting", told, [theatre, journey], nil),
            ("sent", told, [journey], ToldOnce(stop: .disk)),
            ("held with a reason", told, [held], ToldOnce(stop: .disk)),
            ("over", told, [over], ToldOnce(stop: .disk)),
            ("none told of", ToldOnce(stop: .disk), [], nil),
            ("sent, told under a registration", ToldOnce(stop: .disk, rows: [theatre.id], registration: Self.now),
             [journey], ToldOnce(stop: .disk, registration: Self.now)),
        ]
        for (name, before, waiting, after) in cases {
            XCTAssertEqual(before.afterTheScreensSent(waiting: waiting, now: Self.now), after, name)
        }
    }

    /// What is told from then on carries the registration it was learnt under. A run that learnt something of
    /// the television -- a stop, a round that went, nothing waiting, another television -- carries the one it
    /// is handed, its round's or its turn's. A run that learnt nothing -- nobody answering, silence or answers
    /// that say nothing before any row -- carries on what was told before under the registration that was
    /// learnt under: a registration made since forgets it, as it forgets what was told under the one before.
    /// With no stop told before to carry on -- nothing told, or only rows -- what it keeps is the late rows it
    /// read, under the one it is handed: a registration made before its round began leaves them. So does a
    /// round refused for the cookie before the one in the store that got as far as no row.
    func testWhatIsToldOnceCarriesTheRegistrationItWasLearntUnder() {
        let first = Date(timeIntervalSince1970: 1_793_000_000), again = Date(timeIntervalSince1970: 1_793_000_600)
        let told = ToldOnce(stop: .registration, registration: first)
        let morning = row("サンプル天気", 50103, at: 420)
        let cases: [(String, NoScreenSending, ToldOnce.Stop?, Date)] = [
            ("nobody answering", .unreachable, .registration, first),
            ("silence before any row",
             .sent(PendingQueue.Outcome(slot: .tv, stopped: .silent(afterSending: false))), .registration, first),
            ("nothing that reads", .sent(PendingQueue.Outcome(slot: .tv, stopped: .saysNothing)), .registration, first),
            ("the disk", .sent(PendingQueue.Outcome(slot: .tv, stopped: .cannotRecord(reason: TVDriver.diskNotFound))),
             .disk, again),
            ("a round that went", .sent(PendingQueue.Outcome(slot: .tv, sent: [morning])), nil, again),
            ("nothing waiting", .nothingWaiting, nil, again),
            ("another television", .anotherAnswered, .another, again),
        ]
        for (name, sending, stop, registration) in cases {
            let (_, next) = told.after(sending, waiting: [], before: Self.nextRun, now: Self.now, naming: "テレビ",
                                       registration: again)
            XCTAssertEqual(next.registration, registration, name)
            XCTAssertEqual(next.stop, stop, name)
        }

        let theatre = row("サンプル劇場", 50101, at: 60)
        let learntNothing: [(String, NoScreenSending, Bool)] = [
            ("nobody answering", .unreachable, false),
            ("silence before any row",
             .sent(PendingQueue.Outcome(slot: .tv, stopped: .silent(afterSending: false))), false),
            ("nothing that reads", .sent(PendingQueue.Outcome(slot: .tv, stopped: .saysNothing)), false),
            ("a round refused for the cookie before", .sent(PendingQueue.Outcome(slot: .tv)), true),
        ]
        for (name, sending, refusedBefore) in learntNothing {
            for before in [ToldOnce(), ToldOnce(rows: [theatre.id], registration: first)] {
                let (_, next) = before.after(sending, waiting: [theatre], before: Self.nextRun, now: Self.now,
                                             naming: "テレビ", registration: again,
                                             refusedForTheCookieBefore: refusedBefore)
                XCTAssertEqual(next, ToldOnce(rows: [theatre.id], registration: again),
                               "\(name), with no stop told before: \(before)")
            }
        }
    }

    /// A run that learnt nothing, with no stop told before to carry on, keeps what it read under the later of
    /// the registration it is handed and the one kept before. A run with no round -- nobody answering -- reads
    /// its cookie as it begins, and can come to its turn after a run whose round began under a later
    /// registration: what that run kept stays under its own, and a registration's forgetting that leaves it
    /// leaves this too. Handed none, it keeps the one kept before. Told only of a television that did not
    /// answer, the one such run a test can hand the rule by the package's public API alone.
    func testARunThatLearntNothingKeepsTheLaterRegistration() {
        let first = Date(timeIntervalSince1970: 1_793_000_000), again = Date(timeIntervalSince1970: 1_793_000_600)
        let theatre = row("サンプル劇場", 50101, at: 60)
        for before in [ToldOnce(registration: again), ToldOnce(rows: [theatre.id], registration: again)] {
            for handed in [first, nil] {
                let (_, next) = before.after(.unreachable, waiting: [theatre], before: Self.nextRun, now: Self.now,
                                             naming: "テレビ", registration: handed)
                XCTAssertEqual(next, ToldOnce(rows: [theatre.id], registration: again),
                               "handed \(String(describing: handed)): \(before)")
            }
        }
    }

    /// A round refused for the cookie before the one in the store -- handed on without its stop -- learnt
    /// nothing of the television as it is registered now: the stop told before is carried on, under the
    /// registration it was told under, and is not told again. One that got as far as a row before it was
    /// refused -- sent, found there, turned down or passed over -- learnt that much, and forgets the stop as any
    /// round that got as far as a row does. The want of a registration told before is not carried on: the
    /// cookie in the store has changed, and a renewal shows that registration good. It is forgotten, the
    /// notice that asked for it goes, and what is kept carries the registration the round is handed.
    func testARoundRefusedForTheCookieBeforeCarriesTheStopToldBefore() {
        let first = Date(timeIntervalSince1970: 1_793_000_000), again = Date(timeIntervalSince1970: 1_793_000_600)
        let morning = row("サンプル天気", 50103, at: 420)
        let disk = ToldOnce(stop: .disk, registration: first)
        let refused = NoScreenSending.sent(PendingQueue.Outcome(slot: .tv))
        let (notices, next) = disk.after(refused, waiting: [morning], before: Self.nextRun, now: Self.now,
                                         naming: "テレビ", registration: again, refusedForTheCookieBefore: true)
        XCTAssertEqual(next, ToldOnce(stop: .disk, registration: first), "nothing sent")
        XCTAssertEqual(notices, NoScreenNotices(), "nothing sent")
        let another = ToldOnce(stop: .another, registration: first)
        let (_, afterAnother) = another.after(refused, waiting: [morning], before: Self.nextRun, now: Self.now,
                                              naming: "テレビ", registration: again, refusedForTheCookieBefore: true)
        XCTAssertEqual(afterAnother, another, "nothing sent, another television told before")

        let unregistered = ToldOnce(stop: .registration, registration: first)
        let (asked, renewed) = unregistered.after(refused, waiting: [morning], before: Self.nextRun, now: Self.now,
                                                  naming: "テレビ", registration: again,
                                                  refusedForTheCookieBefore: true)
        XCTAssertEqual(renewed, ToldOnce(registration: again), "nothing sent, a registration wanted told before")
        XCTAssertEqual(asked, NoScreenNotices(withdrawsQueue: true), "nothing sent, a registration wanted told before")

        let went = NoScreenSending.sent(PendingQueue.Outcome(slot: .tv, sent: [morning]))
        let (_, afterARow) = disk.after(went, waiting: [], before: Self.nextRun, now: Self.now, naming: "テレビ",
                                        registration: again, refusedForTheCookieBefore: true)
        XCTAssertEqual(afterARow, ToldOnce(registration: again), "a row sent")

        let lists: [(String, WritableKeyPath<PendingQueue.Outcome, [PendingReservation]>)] =
            [("a row found there", \.alreadyThere), ("a row turned down", \.refused), ("a row passed over", \.deferred)]
        for (name, list) in lists {
            var round = PendingQueue.Outcome(slot: .tv)
            round[keyPath: list] = [morning]
            let (_, afterIt) = disk.after(.sent(round), waiting: [], before: Self.nextRun, now: Self.now,
                                          naming: "テレビ", registration: again, refusedForTheCookieBefore: true)
            XCTAssertEqual(afterIt, ToldOnce(registration: again), name)
        }
    }
}

/// A television's registration kept in memory, beside a cache whose queue it keeps out of its store's reach
/// until the registration is first read: then the queue is put back, through a connection of the test's own and
/// the system's SQLite, and a cookie that arrived later is saved in place of the one read. Until then each read
/// of the queue fails at once. What the two renames answered is in `moved`.
private final class QueueBehindTheCookie: TVCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private let kept: MemoryTVCredentials
    private let later: TVCredentials
    private var connection: OpaquePointer?
    private var away = false
    private var answered: [Int32] = []

    init(_ credentials: TVCredentials, then later: TVCredentials, queueIn path: String) {
        kept = MemoryTVCredentials(credentials)
        self.later = later
        if sqlite3_open(path, &connection) == SQLITE_OK {
            answered.append(sqlite3_exec(connection, "ALTER TABLE pending_reservations RENAME TO pending_away",
                                         nil, nil, nil))
            away = answered.last == SQLITE_OK
        }
    }

    var moved: [Int32] { lock.withLock { answered } }

    func load() -> TVCredentials? {
        lock.withLock {
            let read = kept.load()
            if away {
                away = false
                answered.append(sqlite3_exec(connection, "ALTER TABLE pending_away RENAME TO pending_reservations",
                                             nil, nil, nil))
                kept.save(later)
            }
            return read
        }
    }

    func save(_ credentials: TVCredentials) { kept.save(credentials) }
    func remove() { kept.remove() }

    deinit { sqlite3_close(connection) }
}

/// What a run did, in the order it did it, put down from whichever task it is in.
private final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var steps: [String] = []

    var all: [String] { lock.withLock { steps } }

    func note(_ step: String) {
        lock.withLock { steps.append(step) }
    }
}
