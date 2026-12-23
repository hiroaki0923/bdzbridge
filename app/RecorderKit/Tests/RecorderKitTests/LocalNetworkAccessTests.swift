// Built where `LocalNetworkAccess.swift` is: with Apple's Network framework.
#if canImport(Network)
import Network
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The permission itself cannot be tested here: the Mac running the tests answers the question for the
/// terminal, not for the app, and the simulator does not implement it at all. What can be held still is how
/// a path is read and where, what a wait and the one look do with what their connection comes to -- on
/// connections the tests play -- and what a real connection comes to on this machine's loopback.
final class LocalNetworkAccessTests: XCTestCase {
    func testAPathIsReadAsThePermission() {
        XCTAssertEqual(LocalNetwork.verdict(status: .satisfied, reason: .notAvailable, ended: false), .allowed)
        XCTAssertEqual(LocalNetwork.verdict(status: .satisfied, reason: .notAvailable, ended: true), .allowed,
                       "a connection that was refused still reached the local network")
        XCTAssertEqual(LocalNetwork.verdict(status: .unsatisfied, reason: .localNetworkDenied, ended: false),
                       .blocked)
        XCTAssertEqual(LocalNetwork.verdict(status: .unsatisfied, reason: .localNetworkDenied, ended: true),
                       .blocked)
        XCTAssertEqual(LocalNetwork.verdict(status: .unsatisfied, reason: .notAvailable, ended: false),
                       .unavailable, "no network is not a question of permission")
    }

    func testNoPathYetIsNoAnswerYet() {
        XCTAssertNil(LocalNetwork.verdict(status: nil, reason: nil, ended: false))
        XCTAssertNil(LocalNetwork.verdict(status: .requiresConnection, reason: .notAvailable, ended: false))
        XCTAssertEqual(LocalNetwork.verdict(status: nil, reason: nil, ended: true), .unavailable)
    }

    /// What a wait writes to the log of each reading (`ScanLog`): the system's words for the path and for why
    /// it is unsatisfied, how the connection stands with the number of what stopped it, and what the two were
    /// taken for. Nothing of where the probe was aimed is handed to it.
    func testAReadingIsWrittenInTheSystemsWordsAndNumbers() {
        XCTAssertEqual(LocalNetwork.reading(status: .unsatisfied, reason: .localNetworkDenied,
                                            connection: .waiting(.posix(.ENETDOWN)), verdict: .blocked),
                       "path unsatisfied (localNetworkDenied), connection waiting (posix 50), taken for blocked")
        XCTAssertEqual(LocalNetwork.reading(status: .unsatisfied, reason: .notAvailable,
                                            connection: .preparing, verdict: .unavailable),
                       "path unsatisfied (notAvailable), connection preparing, taken for unavailable")
        XCTAssertEqual(LocalNetwork.reading(status: .satisfied, reason: .notAvailable,
                                            connection: .failed(.posix(.ECONNREFUSED)), verdict: .allowed),
                       "path satisfied, connection failed (posix 61), taken for allowed")
        XCTAssertEqual(LocalNetwork.reading(status: .requiresConnection, reason: nil, connection: .setup,
                                            verdict: nil),
                       "path requires a connection, connection setup, taken for nothing yet")
        XCTAssertEqual(LocalNetwork.reading(status: nil, reason: nil, connection: nil, verdict: .unavailable),
                       "path none yet, connection gone, taken for unavailable")
    }

    /// Loopback, so that nothing leaves this machine: nothing listens on port 9, the connection is refused,
    /// and the path was there all along.
    func testAProbeOfThisMachineIsAllowedAtOnce() async {
        let started = Date()
        let looking = Task { await LocalNetwork.access(probing: "127.0.0.1", within: .seconds(5)) }
        expectEqual(await outcome(of: looking, within: 6, "the look"), .allowed)
        XCTAssertLessThan(Date().timeIntervalSince(started), 4, "answered by the refusal, not by the time limit")

        let waiting = Task {
            await LocalNetwork.waitForAccess(probing: "127.0.0.1") {
                XCTFail("loopback is never held back by local network privacy")
            }
        }
        expectEqual(await outcome(of: waiting), .allowed)
    }

    /// Letting go of a recorder or a television, or connecting to it again, cancels the watcher waiting for
    /// its permission (`stopWaitingForPermission`), which must then stop rather than take the wait's end for a
    /// yes. Cancelled before it starts, so that loopback's immediate answer cannot win a race with the
    /// cancelling.
    func testACancelledWaitIsNotAYes() async {
        let waiting = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await LocalNetwork.waitForAccess(probing: "127.0.0.1") {}
        }
        expectEqual(await outcome(of: waiting), .unavailable)
    }

    // MARK: - where the wait reads the path

    /// The wait reads a connection's path once the connection has come to something, and not before. A
    /// connection has a path before it has tried anything -- satisfied, on this machine's loopback -- and that
    /// says nothing of the permission: the system's question comes up when the connection tries.
    func testAPathSaysNothingBeforeItsConnectionHasComeToAnything() {
        func settled(_ state: NWConnection.State, _ status: NWPath.Status?,
                     _ reason: NWPath.UnsatisfiedReason? = .notAvailable) -> LocalNetwork.Access? {
            LocalNetwork.settled(LocalNetwork.Sighting(state: state, status: status, reason: reason))
        }
        XCTAssertNil(settled(.setup, .satisfied), "a path was read before the connection had started")
        XCTAssertNil(settled(.preparing, .satisfied), "a path was read while the connection was still on its way")
        XCTAssertNil(settled(.preparing, .unsatisfied, .localNetworkDenied))
        XCTAssertNil(settled(.cancelled, .satisfied))

        XCTAssertEqual(settled(.ready, .satisfied), .allowed)
        XCTAssertEqual(settled(.waiting(.posix(.ECONNREFUSED)), .satisfied), .allowed,
                       "an address that refused the connection was reached")
        XCTAssertEqual(settled(.waiting(.posix(.ETIMEDOUT)), .satisfied), .allowed,
                       "a handshake that ran out of time is taken for the local network reached")
        XCTAssertEqual(settled(.waiting(.posix(.ENETDOWN)), .unsatisfied, .localNetworkDenied), .blocked)
        XCTAssertEqual(settled(.waiting(.posix(.ENETDOWN)), .unsatisfied, .notAvailable), .unavailable)
        XCTAssertNil(settled(.waiting(.posix(.ENETDOWN)), nil, nil), "waiting with no path yet is still to come")
        XCTAssertEqual(settled(.failed(.posix(.ENETDOWN)), .unsatisfied, .localNetworkDenied), .blocked)
        XCTAssertEqual(settled(.failed(.posix(.ECONNRESET)), .satisfied), .allowed)
        XCTAssertEqual(settled(.failed(.posix(.ENETDOWN)), nil, nil), .unavailable)
    }

    // MARK: - the wait, on connections the tests play

    /// A connection that is answered or refused has had an answer from the local network, and one left
    /// unanswered until its handshake ran out is taken for one that reached it: the wait is over at once,
    /// nothing was said of the permission, and the connection is ended.
    func testAConnectionThatGotOutIsAllowedAndNothingIsSaidOfThePermission() async {
        for outcome in [Sighting.answered, .refused, .unanswered] {
            let played = Played([PlayedConnection([.onItsWay, outcome], thenGoes: true)])

            let access = await self.outcome(of: Task { await played.wait() })

            XCTAssertEqual(access, .allowed, "\(outcome.state)")
            XCTAssertEqual(played.timesBlocked, 0, "\(outcome.state): the permission was said to be in the way")
            XCTAssertEqual(played.pauses, [])
            XCTAssertEqual(played.made.count, 1)
            XCTAssertTrue(played.made[0].stopped, "\(outcome.state): the connection was left open")
        }
    }

    /// The system's question is up: the connection waits, with the permission as the reason. The wait says
    /// so and goes on waiting on that one connection, however long: it is not over, and no other connection
    /// is made. When the system tries the connection again, as it does once the reader allows it, what the
    /// connection comes to then is the answer.
    func testAConnectionKeptWaitingSaysSoAndIsTheAnswerWhenTheSystemTriesItAgain() async throws {
        let connection = PlayedConnection([.onItsWay, .denied])
        let played = Played([connection])
        let waiting = Task { await played.wait() }

        try await until("the wait never said the permission was in the way", within: 3) { played.timesBlocked == 1 }
        // Turns enough for a wait that did not stay on its connection to have ended or made another.
        await aThousandTurns()
        XCTAssertFalse(played.over, "the wait ended with the permission still in the way")
        XCTAssertEqual(played.made.count, 1, "another connection was made while the system kept the first")
        XCTAssertFalse(connection.stopped)

        connection.comes(to: .onItsWay)
        connection.comes(to: .refused)
        expectEqual(await outcome(of: waiting), .allowed)

        XCTAssertEqual(played.timesBlocked, 1)
        XCTAssertEqual(played.pauses, [], "nothing is tried again by the wait while the system tries for it")
        XCTAssertEqual(played.made.count, 1)
        XCTAssertTrue(connection.stopped)
    }

    /// A connection that has come to nothing the wait reads when the time it is given is up -- still on its
    /// way, as one the system held behind its question without a sign would be -- is said to be held back,
    /// once, so that the screen says something and leaves its button live. The wait is not over for it, and
    /// goes on watching the same connection: what that comes to afterwards is the answer.
    func testAConnectionThatComesToNothingInItsTimeIsSaidToBeHeldBackOnceAndStillWatched() async throws {
        let connection = PlayedConnection([.onItsWay])
        let played = Played([connection])
        let waiting = Task { await played.wait() }

        try await until("the connection was never seen on its way", within: 3) {
            played.lines.count == 1 && played.timesGiven.count == 1
        }
        XCTAssertEqual(played.timesGiven, [.seconds(LocalNetwork.handshakeSeconds + 2)],
                       "the connection was not given its handshake's seconds and two more")
        XCTAssertEqual(played.timesBlocked, 0, "said to be held back before the connection's time was up")
        played.letTheTimeRunOut()
        try await until("the wait never said the permission may be in the way when the time was up", within: 3) {
            played.timesBlocked == 1
        }
        // Turns enough for a wait that said so again, ended, or made another connection to have done it.
        await aThousandTurns()
        XCTAssertEqual(played.timesBlocked, 1, "said more than once for one connection")
        XCTAssertFalse(played.over, "the wait ended when the connection's time was up")
        XCTAssertEqual(played.made.count, 1, "another connection was made when the first one's time was up")
        XCTAssertFalse(connection.stopped, "the connection was ended when its time was up")

        connection.comes(to: .refused)
        expectEqual(await outcome(of: waiting), .allowed, "what the connection came to afterwards was not the answer")

        XCTAssertEqual(played.timesBlocked, 1)
        XCTAssertEqual(played.pauses, [])
        XCTAssertTrue(connection.stopped)
        XCTAssertEqual(played.lines.map { $0.replacing(/in \d+\.\d\d s$/, with: "in some s") }, [
            "wait: path satisfied, connection preparing, taken for nothing yet",
            "wait: come to nothing in 4 s, taken for blocked, still watched",
            "wait: path satisfied, connection waiting (posix 61), taken for allowed",
            "wait: ended, allowed, after 2 readings of 1 connections in some s",
        ])
    }

    /// A connection that comes to something within its time is not said to be held back for want of it, and
    /// the time it was given ends with the wait, whichever way the wait ends: answered, or cancelled with the
    /// connection still on its way. Nothing the wait started is left going after it.
    func testTheTimeGivenAConnectionEndsWithTheWait() async throws {
        for cancelled in [false, true] {
            let ending = cancelled ? "cancelled" : "answered"
            let connection = PlayedConnection(cancelled ? [.onItsWay] : [.onItsWay, .refused])
            let played = Played([connection])
            let waiting = Task { await played.wait() }
            if cancelled {
                try await until("\(ending): the connection was never given its time", within: 3) {
                    played.timesGiven.count == 1
                }
                waiting.cancel()
            }

            let access = await outcome(of: waiting, "\(ending): the wait")

            XCTAssertEqual(access, cancelled ? .unavailable : .allowed, ending)
            XCTAssertEqual(played.timesStillGoing, 0, "\(ending): the time given was left going after the wait")
            XCTAssertTrue(connection.stopped, "\(ending): the connection was left open")
            XCTAssertEqual(played.timesBlocked, 0, "\(ending): said to be held back")
        }
    }

    /// A connection that fails outright with the permission in the way is one the system will not try again,
    /// so the wait makes another a second later: three times here, and the fourth is refused by the address,
    /// which is the local network reached.
    func testAConnectionThatFailsOutrightIsMadeAgainASecondLater() async {
        let played = Played([PlayedConnection([.failedDenied], thenGoes: true),
                             PlayedConnection([.failedDenied], thenGoes: true),
                             PlayedConnection([.failedDenied], thenGoes: true),
                             PlayedConnection([.refused])])

        let access = await outcome(of: Task { await played.wait() })

        XCTAssertEqual(access, .allowed)
        XCTAssertEqual(played.timesBlocked, 3, "each connection the permission stopped is said")
        XCTAssertEqual(played.pauses, [.seconds(1), .seconds(1), .seconds(1)])
        XCTAssertEqual(played.made.count, 4)
        XCTAssertTrue(played.made.allSatisfy(\.stopped))
    }

    /// And that is not done without end. Every connection fails outright, the permission in the way: after
    /// as many as the wait allows it gives up, saying the permission is still in the way, and makes no more.
    func testTheWaitGivesUpBlockedWhenEveryConnectionItIsAllowedHasFailed() async {
        let played = Played(thenAlways: { PlayedConnection([.failedDenied], thenGoes: true) })

        let access = await outcome(of: Task { await played.wait() })

        XCTAssertEqual(access, .blocked)
        XCTAssertEqual(LocalNetwork.turnsAllowed, 120)
        XCTAssertEqual(played.made.count, 120, "more connections were made than the wait allows, or fewer")
        XCTAssertEqual(played.timesBlocked, 120)
        XCTAssertEqual(played.pauses, Array(repeating: .seconds(1), count: 119),
                       "a pause between one connection and the next, and none after the last")
    }

    /// Nor when every connection it makes has gone without coming to anything at all: after as many as the
    /// wait allows it gives up, not with a yes, and with nothing said of the permission.
    func testTheWaitGivesUpWithNoYesWhenNoConnectionCameToAnything() async {
        let played = Played()

        let access = await outcome(of: Task { await played.wait() })

        XCTAssertEqual(access, .unavailable)
        XCTAssertEqual(played.timesBlocked, 0, "the permission was said to be in the way")
        XCTAssertEqual(played.made.count, 120, "more connections were made than the wait allows, or fewer")
        XCTAssertEqual(played.pauses.count, 119)
    }

    /// The screen that asked goes away while the connection waits: the wait's task is cancelled. The wait is
    /// over, not with a yes, and its connection is ended.
    func testAWaitCancelledWhileItsConnectionWaitsEndsTheConnection() async throws {
        let connection = PlayedConnection([.denied])
        let played = Played([connection])
        let waiting = Task { await played.wait() }

        try await until("the wait never said the permission was in the way", within: 3) { played.timesBlocked == 1 }
        waiting.cancel()

        expectEqual(await outcome(of: waiting), .unavailable)
        XCTAssertTrue(connection.stopped, "the connection was left waiting after the wait was cancelled")
        XCTAssertEqual(played.made.count, 1, "another connection was made after the wait was cancelled")
        XCTAssertEqual(played.pauses, [])
    }

    /// No path for another reason than the permission, the Wi-Fi gone above all: the wait is over without a
    /// yes, and without a word of the permission.
    func testNoPathForAnotherReasonEndsTheWaitWithNothingSaidOfThePermission() async {
        let played = Played([PlayedConnection([.onItsWay, .noNetwork])])

        let access = await outcome(of: Task { await played.wait() })

        XCTAssertEqual(access, .unavailable)
        XCTAssertEqual(played.timesBlocked, 0)
        XCTAssertEqual(played.made.count, 1)
        XCTAssertTrue(played.made[0].stopped)
    }

    /// What a wait leaves in the log: each thing its connection came to, the first time it came to it, in the
    /// system's words and numbers, and what ended the wait, after how many readings of how many connections.
    func testAWaitWritesWhatItsConnectionCameToAndWhatEndedIt() async {
        let played = Played([PlayedConnection([.failedDenied], thenGoes: true),
                             PlayedConnection([.onItsWay, .denied, .denied, .onItsWay, .refused])])

        let access = await outcome(of: Task { await played.wait() })

        XCTAssertEqual(access, .allowed)
        XCTAssertEqual(played.timesBlocked, 3)
        // How long the wait took is the one thing in a line that is not the same at every run.
        XCTAssertEqual(played.lines.map { $0.replacing(/in \d+\.\d\d s$/, with: "in some s") }, [
            "wait: path unsatisfied (localNetworkDenied), connection failed (posix 50), taken for blocked",
            "wait: path satisfied, connection preparing, taken for nothing yet",
            "wait: path unsatisfied (localNetworkDenied), connection waiting (posix 50), taken for blocked",
            "wait: path satisfied, connection waiting (posix 61), taken for allowed",
            "wait: ended, allowed, after 6 readings of 2 connections in some s",
        ])
    }

    // MARK: - the one look, on connections the tests play

    /// The first thing the look's connection comes to that says anything of the permission is the answer:
    /// answered, refused, or left unanswered until its handshake ran out is the local network reached; kept
    /// waiting for the permission is the permission in the way, whatever the connection comes to after it; no
    /// path for another reason is neither. The connection is ended then, and the time the look was given with
    /// it.
    func testTheLookIsTheFirstThingItsConnectionComesTo() async {
        let cases: [(comesTo: [Sighting], answer: LocalNetwork.Access)] = [
            ([.onItsWay, .answered], .allowed),
            ([.onItsWay, .refused], .allowed),
            ([.onItsWay, .unanswered], .allowed),
            ([.onItsWay, .denied, .refused], .blocked),
            ([.onItsWay, .noNetwork], .unavailable),
        ]
        for (comesTo, expected) in cases {
            let played = Played([PlayedConnection(comesTo)])

            let access = await outcome(of: Task { await played.look(within: .seconds(7)) }, "the look")

            XCTAssertEqual(access, expected, "\(comesTo.map(\.state))")
            XCTAssertEqual(played.made.count, 1)
            XCTAssertTrue(played.made[0].stopped, "\(comesTo.map(\.state)): the connection was left open")
            XCTAssertEqual(played.timesGiven, [.seconds(7)], "the look was not given the time it was asked for")
            XCTAssertEqual(played.timesStillGoing, 0, "\(comesTo.map(\.state)): the time given outlived the look")
        }
    }

    /// A connection has a path before it has tried anything -- satisfied, on this machine's loopback, while it
    /// is set up and on its way -- and the look does not take that for an answer: it goes on watching. When its
    /// time is up with the connection still on its way, the look has nothing to say, and ends the connection.
    func testTheLookTakesNoPathForAnAnswerAndHasNoneWhenItsTimeIsUp() async throws {
        let connection = PlayedConnection([.settingUp, .onItsWay])
        let played = Played([connection])
        let looking = Task { await played.look() }

        try await until("the look was never given its time", within: 3) { played.timesGiven.count == 1 }
        // Turns enough for a look that took the path for an answer to have ended.
        await aThousandTurns()
        XCTAssertFalse(played.over, "the look took a path for an answer before its connection had come to any")
        XCTAssertFalse(connection.stopped, "the connection was ended before the look's time was up")

        played.letTheTimeRunOut()
        let access = await outcome(of: looking, "the look")

        XCTAssertEqual(access, .some(nil), "the look said something when nothing had been said to it")
        XCTAssertTrue(connection.stopped, "the connection was left open when the look's time was up")
    }

    /// A connection that has gone without coming to anything leaves the look nothing to watch: it has nothing
    /// to say, at once, rather than when its time is up.
    func testALookWhoseConnectionHasGoneHasNothingToSayAtOnce() async {
        let played = Played([PlayedConnection([.settingUp, .onItsWay], thenGoes: true)])

        let access = await outcome(of: Task { await played.look() }, "the look")

        XCTAssertEqual(access, .some(nil), "the look did not end with nothing to say once its connection had gone")
        XCTAssertEqual(played.timesStillGoing, 0, "the time given outlived the look")
    }

    /// A look whose task is cancelled says nothing, and ends its connection and the time it was given:
    /// cancelled while the connection is on its way, and cancelled just as the connection has been kept waiting
    /// for the permission -- the caller's task cancelled at that moment -- when the look has an answer to hand.
    func testACancelledLookSaysNothingAndEndsItsConnection() async throws {
        for asItAnswers in [false, true] {
            let ending = asItAnswers ? "cancelled as it answered" : "cancelled on the way"
            let connection = asItAnswers ? PlayedConnection([.onItsWay, .denied], cancelsItsWatcherWhenStopped: true)
                : PlayedConnection([.onItsWay])
            let played = Played([connection])
            let looking = Task { await played.look() }
            if !asItAnswers {
                try await until("\(ending): the look was never given its time", within: 3) {
                    played.timesGiven.count == 1
                }
                looking.cancel()
            }

            let access = await outcome(of: looking, "\(ending): the look")

            XCTAssertEqual(access, .some(nil), "\(ending): a cancelled look said something")
            XCTAssertTrue(connection.stopped, "\(ending): the connection was left open")
            XCTAssertEqual(played.timesStillGoing, 0, "\(ending): the time given outlived the look")
        }
    }

    /// What a look leaves in the log, one line however it ends: the first thing its connection came to that
    /// says anything of the permission, in the words of a wait's reading, past what came before it and not what
    /// came after; or that it came to nothing, in the time it was given, before its connection had gone, or
    /// before its task was cancelled; and how long it took. The address is not handed to it.
    func testALookWritesWhatItReadOrThatItCameToNothingAndHowLongItTook() async throws {
        let answered = Played([PlayedConnection([.settingUp, .onItsWay, .denied, .refused])])
        _ = await outcome(of: Task { await answered.look() }, "the answered look")

        // Nothing it comes to says anything, so whether the time or the connection is heard first, it is the time.
        let timeUp = Played([PlayedConnection([.settingUp, .onItsWay])])
        timeUp.letTheTimeRunOut()
        _ = await outcome(of: Task { await timeUp.look(within: .seconds(7)) }, "the look whose time was up")

        let gone = Played([PlayedConnection([.onItsWay], thenGoes: true)])
        _ = await outcome(of: Task { await gone.look() }, "the look whose connection had gone")

        let cancelled = Played([PlayedConnection([.onItsWay])])
        let looking = Task { await cancelled.look() }
        try await until("the cancelled look was never given its time", within: 3) { cancelled.timesGiven.count == 1 }
        looking.cancel()
        _ = await outcome(of: looking, "the cancelled look")

        // How long the look took is the one thing in a line that is not the same at every run.
        let written = [answered, timeUp, gone, cancelled].map {
            $0.lines.map { $0.replacing(/after \d+\.\d\d s$/, with: "after some s") }
        }
        XCTAssertEqual(written, [
            ["look: path unsatisfied (localNetworkDenied), connection waiting (posix 50), taken for blocked, "
                + "after some s"],
            ["look: come to nothing in 7 s, no answer, after some s"],
            ["look: its connection gone without coming to anything, no answer, after some s"],
            ["look: cancelled, no answer, after some s"],
        ])
    }

    // MARK: - the wait and the look, on this machine's loopback

    /// Skips a test that needs an address where nothing answers, on a Mac where 127.0.0.2 does. On most it
    /// is nobody's and silent; on Xcode Cloud's a connection there was seen to come to an end at once. Asked with a socket of the test's own, and not through what is tested: a third of a second in which
    /// the handshake comes to nothing is the silence.
    private func needASilentAddress() throws {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(9).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.2")
        let handle = socket(AF_INET, SOCK_STREAM, 0)
        try XCTSkipIf(handle < 0, "no socket to ask with")
        defer { close(handle) }
        _ = fcntl(handle, F_SETFL, O_NONBLOCK)
        let begun = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(handle, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        var silent = begun != 0 && errno == EINPROGRESS
        if silent {
            var waiting = pollfd(fd: handle, events: Int16(POLLOUT), revents: 0)
            silent = poll(&waiting, 1, 300) == 0
        }
        try XCTSkipUnless(silent, "127.0.0.2 is not silent on this machine")
    }

    /// The wait's own connection, towards an address where nothing answers: 127.0.0.2 is the loopback
    /// network's and nobody's, so what is sent there never leaves this machine and is never answered. The
    /// connection has a satisfied path from the start and is on its way for as long as its handshake is given,
    /// and the wait does not take that path for an answer: it is over when the two seconds are, the handshake
    /// having run out, and not before. Stopped by the test if it is not over long after that. The connection is
    /// given a minute to come to something rather than the wait's own seconds, which a machine that stands still
    /// around the handshake's end could see run out first: it is the handshake that is to end it.
    func testTheWaitDoesNotAnswerBeforeItsConnectionHasComeToAnything() async throws {
        try needASilentAddress()
        let began = ContinuousClock.now
        let waiting = Task {
            await LocalNetwork.waitForAccess(connecting: { WaitConnection(host: "127.0.0.2") },
                                             pause: { try? await Task.sleep(for: $0) },
                                             timeGiven: { _ in try? await Task.sleep(for: .seconds(60)) },
                                             note: { _ in }) {
                XCTFail("loopback is never held back by local network privacy")
            }
        }
        let patience = Task {
            try? await Task.sleep(for: .seconds(30))
            waiting.cancel()
        }
        let access = await waiting.value
        patience.cancel()

        XCTAssertEqual(access, .allowed, "silence was not an answer once the handshake had run out")
        let took = ContinuousClock.now - began
        XCTAssertGreaterThan(took, .milliseconds(1500), "answered before the connection had come to anything")
        // Far above the two seconds, so that a machine that stood still for some is not taken for a longer
        // handshake.
        XCTAssertLessThan(took, .seconds(20), "the handshake was given far more than its two seconds")
    }

    /// The one look, towards the same address, given the time it is given when nothing else is said: the
    /// connection's satisfied path is not taken for an answer, and its handshake runs out within that time, so
    /// that the look answers -- the local network reached, as it must for a device asleep -- and not nothing.
    func testALookAtASilentAddressAnswersOnceItsHandshakeHasRunOut() async throws {
        try needASilentAddress()
        let began = ContinuousClock.now
        let looking = Task { await LocalNetwork.access(probing: "127.0.0.2") }

        let access = await outcome(of: looking, within: 6, "the look")

        XCTAssertEqual(access, .allowed, "the look's time was up before the handshake had run out")
        XCTAssertGreaterThan(ContinuousClock.now - began, .milliseconds(1500),
                             "answered before the connection had come to anything")
        // A look given only the handshake's seconds races it, and this machine was seen to answer in time even
        // so: the second more is held as it is written, and the public default naming it by reading only.
        XCTAssertGreaterThan(LocalNetwork.secondsALookIsGiven, LocalNetwork.handshakeSeconds,
                             "the look is given no longer than its connection's handshake")
    }

    /// The wait's own connection is never made over the mobile network, where there is no local network to
    /// be allowed onto and a handshake that ran out would be taken for one reached. Aimed at this machine's
    /// loopback, and stopped at once.
    func testTheWaitsConnectionIsNeverMadeOverTheMobileNetwork() {
        let made = WaitConnection(host: "127.0.0.1")
        defer { made.stop() }

        XCTAssertEqual(made.connection.parameters.prohibitedInterfaceTypes, [.cellular])
    }

    /// The wait's own connection, towards this machine, where nothing listens on port 9: it is refused and
    /// comes to something the wait reads, and stopped then, it ends, and what it reports with it. A wait
    /// stops its connection once it has its answer; one left going would be tried again by the system.
    func testTheWaitsOwnConnectionEndsWhenItIsStopped() async {
        let made = WaitConnection(host: "127.0.0.1")
        let watched = Task { () -> Bool in
            var stopped = false
            for await sighting in made.sightings where !stopped && LocalNetwork.settled(sighting) != nil {
                made.stop()
                stopped = true
            }
            return stopped
        }

        let ended = await outcome(of: watched, within: 3, "the connection, stopped,")

        XCTAssertEqual(ended, true, "the connection had come to nothing the wait reads when it ended")
    }

    // MARK: - what the tests do

    private typealias Sighting = LocalNetwork.Sighting

    /// What a task of the test's came to, or nil, with the test failed, if it had not come to anything within
    /// `seconds`: it is cancelled then, which ends a wait. Every wait the tests await is awaited through this,
    /// so that a fault of the wait fails a test instead of leaving `swift test` waiting for good, and with it
    /// the pre-commit hook and the archive.
    private func outcome<T: Sendable>(of task: Task<T, Never>, within seconds: Double = 5,
                                      _ what: String = "the wait", file: StaticString = #filePath,
                                      line: UInt = #line) async -> T? {
        let limit = Task { () -> Bool in
            guard (try? await Task.sleep(for: .seconds(seconds))) != nil else { return false }
            task.cancel()
            return true
        }
        let value = await task.value
        limit.cancel()
        let ranOut = await limit.value
        guard !ranOut else {
            XCTFail("\(what) was still going after \(Int(seconds)) seconds", file: file, line: line)
            return nil
        }
        return value
    }

}

/// What a played connection comes to, in the words of the tests. The number given for the permission is
/// invented: nothing documents which the system gives.
private extension LocalNetwork.Sighting {
    /// Not yet started, with the path any connection has on a network.
    static let settingUp = Self(state: .setup, status: .satisfied, reason: .notAvailable)
    /// Started and not yet anywhere, with the path any connection has on a network.
    static let onItsWay = Self(state: .preparing, status: .satisfied, reason: .notAvailable)
    static let answered = Self(state: .ready, status: .satisfied, reason: .notAvailable)
    static let refused = Self(state: .waiting(.posix(.ECONNREFUSED)), status: .satisfied, reason: .notAvailable)
    static let unanswered = Self(state: .waiting(.posix(.ETIMEDOUT)), status: .satisfied, reason: .notAvailable)
    /// Kept waiting by the system for want of the permission, as the technote has it.
    static let denied = Self(state: .waiting(.posix(.ENETDOWN)), status: .unsatisfied,
                             reason: .localNetworkDenied)
    static let failedDenied = Self(state: .failed(.posix(.ENETDOWN)), status: .unsatisfied,
                                   reason: .localNetworkDenied)
    static let noNetwork = Self(state: .waiting(.posix(.ENETDOWN)), status: .unsatisfied, reason: .notAvailable)
}

/// A connection the test plays: it comes to what the test says, when the test says, and has gone once the
/// wait or the look ends it or, `thenGoes`, by itself after the last of what it was made with.
/// `cancelsItsWatcherWhenStopped` has ending it cancel the task that ends it, as the caller's task cancelled at
/// that moment would.
private final class PlayedConnection: WatchedConnection, @unchecked Sendable {
    let sightings: AsyncStream<LocalNetwork.Sighting>
    private let continuation: AsyncStream<LocalNetwork.Sighting>.Continuation
    private let cancelsItsWatcher: Bool
    private let lock = NSLock()
    private var ended = false

    init(_ comesTo: [LocalNetwork.Sighting], thenGoes: Bool = false, cancelsItsWatcherWhenStopped: Bool = false) {
        (sightings, continuation) = AsyncStream.makeStream(of: LocalNetwork.Sighting.self)
        cancelsItsWatcher = cancelsItsWatcherWhenStopped
        for sighting in comesTo { continuation.yield(sighting) }
        if thenGoes { continuation.finish() }
    }

    func comes(to sighting: LocalNetwork.Sighting) {
        continuation.yield(sighting)
    }

    func stop() {
        lock.withLock { ended = true }
        continuation.finish()
        if cancelsItsWatcher { withUnsafeCurrentTask { $0?.cancel() } }
    }

    var stopped: Bool { lock.withLock { ended } }
}

/// What a wait or a look under test reaches: the connections it is handed, in order, and what it did meanwhile
/// -- how often it said the permission was in the way, each pause it asked for, the time it gave each
/// connection, each line it wrote, and whether it is over. Behind a lock: the wait or the look runs in a task of
/// its own while the test looks.
private final class Played: @unchecked Sendable {
    private let lock = NSLock()
    private var lined: [PlayedConnection]
    private let rest: (@Sendable () -> PlayedConnection)?
    private var connections: [PlayedConnection] = []
    private var blocked = 0
    private var paused: [Duration] = []
    private var given: [Duration] = []
    private var stillGiven = 0
    private var timeRunsOut = false
    private var written: [String] = []
    private var isOver = false

    init(_ lined: [PlayedConnection] = [], thenAlways rest: (@Sendable () -> PlayedConnection)? = nil) {
        self.lined = lined
        self.rest = rest
    }

    /// The wait, on the connections this hands out, pausing between them for no time at all. The time each
    /// connection is given to come to something is never up unless the test says so (`letTheTimeRunOut`).
    func wait() async -> LocalNetwork.Access {
        let access = await LocalNetwork.waitForAccess(connecting: { self.connect() },
                                                      pause: { self.paused(for: $0) },
                                                      timeGiven: { await self.giveTime($0) },
                                                      note: { self.wrote($0) }) { self.saidBlocked() }
        lock.withLock { isOver = true }
        return access
    }

    /// The one look, on the first connection this hands out, given `limit`, which is up only when the test
    /// says so (`letTheTimeRunOut`).
    func look(within limit: Duration = .seconds(3)) async -> LocalNetwork.Access? {
        let access = await LocalNetwork.access(on: connect(), within: limit, timeGiven: { await self.giveTime($0) },
                                               note: { self.wrote($0) })
        lock.withLock { isOver = true }
        return access
    }

    /// The time a connection is given, as the wait or the look lets it go by: over when the test has let the
    /// time run out, or when the wait or the look ends it.
    private func giveTime(_ time: Duration) async {
        lock.withLock {
            given.append(time)
            stillGiven += 1
        }
        while !lock.withLock({ timeRunsOut }), !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(10))
        }
        lock.withLock { stillGiven -= 1 }
    }

    /// Lets the time given to each connection run out: now for the one waited on, and at once for any after it.
    func letTheTimeRunOut() { lock.withLock { timeRunsOut = true } }

    /// The next connection: one that has already gone, when the test lined up no more.
    func connect() -> PlayedConnection {
        lock.withLock {
            let next = lined.isEmpty ? rest?() ?? PlayedConnection([], thenGoes: true) : lined.removeFirst()
            connections.append(next)
            return next
        }
    }

    func saidBlocked() { lock.withLock { blocked += 1 } }
    func paused(for time: Duration) { lock.withLock { paused.append(time) } }
    func wrote(_ line: String) { lock.withLock { written.append(line) } }

    var made: [PlayedConnection] { lock.withLock { connections } }
    var timesBlocked: Int { lock.withLock { blocked } }
    var pauses: [Duration] { lock.withLock { paused } }
    /// How long each connection was given to come to something, in order.
    var timesGiven: [Duration] { lock.withLock { given } }
    /// How many of those times are still going by.
    var timesStillGoing: Int { lock.withLock { stillGiven } }
    var lines: [String] { lock.withLock { written } }
    var over: Bool { lock.withLock { isOver } }
}
#endif
