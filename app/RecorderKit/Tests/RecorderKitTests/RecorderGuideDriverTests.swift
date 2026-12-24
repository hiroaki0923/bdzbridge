import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// The recorder's driver and the guide's refresh: what a refresh hands back and says on the line, that it is not
/// stopped by the task that asked for it, the press of 番組表を更新, the one turn of the guide and the asking once it
/// has come, a refresh across a let-go, and the files asked for one after another.
@MainActor
final class RecorderGuideDriverTests: RecorderDriverBench {
    // MARK: - the guide's refresh

    /// What a refresh of the guide hands back, which no screen reads yet. Turned away at its door -- with no
    /// cache in hand; with a cache and no recorder's client, the link not having connected; with both and the
    /// recorder known to be away, each of the three lacking that alone -- it asks nothing, puts up no line,
    /// leaves the line an earlier failure left, and says in what it hands back that the app is not connected.
    /// Asked for two types of a recorder that has built neither file, it goes through: its line goes up and
    /// says each type in turn, nothing is reported stored, both types are handed back as failed with why, and
    /// what it says is what it wrote on the line of what went wrong, a line to a reason.
    func testAGuideRefreshHandsBackWhatItCameToAndSaysWhatItWroteOnTheLine() async throws {
        let (world, driver, recorder) = try await Self.playing([:])
        let begun = world.begun.count

        let turnedAway = await driver.refreshGuide(.all) { world.put("stored \($0)") }
        XCTAssertFalse(turnedAway.wentThrough)
        XCTAssertEqual(turnedAway.said, RecorderDriver.notConnected)
        XCTAssertEqual(turnedAway.failed, [])
        expectEqual(await recorder.actions, [], "something was asked with no cache in hand")
        XCTAssertEqual(world.begun.count, begun, "a line went up with no cache in hand")
        XCTAssertEqual(world.problem, Self.left, "something was said on the line with no cache in hand")

        // A cache in hand and the recorder not known to be away, on a link that has not connected: no client.
        let (unconnected, withNoClient, link) = try Self.linked()
        unconnected.cache = try temporaryStore()
        let unasked = await withNoClient.refreshGuide(.all) { unconnected.put("stored \($0)") }
        XCTAssertFalse(unasked.wentThrough, "with no client")
        XCTAssertEqual(unasked.said, RecorderDriver.notConnected, "with no client")
        XCTAssertEqual(unconnected.events, [], "something was asked, sent or told with no client")
        XCTAssertEqual(unconnected.begun, [], "a line went up with no client")
        XCTAssertEqual(unconnected.problem, Self.left, "something was said on the line with no client")
        XCTAssertFalse(link.session.unreachable, "the recorder was known to be away too: not that door alone")

        // A cache and a client in hand, the recorder lost since: known to be away.
        let (dark, ofTheLost, lost) = try await Self.playing([:])
        dark.cache = try temporaryStore()
        ofTheLost.link?.lost()
        dark.events = []
        let putUp = dark.begun.count
        let away = await ofTheLost.refreshGuide(.all) { dark.put("stored \($0)") }
        XCTAssertFalse(away.wentThrough, "known to be away")
        XCTAssertEqual(away.said, RecorderDriver.notConnected, "known to be away")
        expectEqual(await lost.actions, [], "something was asked of a recorder known to be away")
        XCTAssertEqual(dark.events, [], "something was sent or told for a recorder known to be away")
        XCTAssertEqual(dark.begun.count, putUp, "a line went up for a recorder known to be away")
        XCTAssertEqual(dark.problem, Self.left, "something was said on the line for a recorder known to be away")
        XCTAssertTrue(ofTheLost.link?.client != nil, "the client went with the recorder: not that door alone")

        world.cache = try temporaryStore()
        let refreshed = await driver.refreshGuide(.only(["td", "bs"])) { world.put("stored \($0)") }
        func missing(_ file: String) -> String { RecorderError.guideFileMissing(name: file, status: 500).explanation }
        let lines = "地上デジタル、BS の番組表：\(missing("EPG_TRDEPG_FILE.dat"))"
        XCTAssertTrue(refreshed.wentThrough, "a file the recorder has not built was taken for the refresh failing")
        XCTAssertEqual(refreshed.stored, 0)
        XCTAssertEqual(refreshed.answered, [])
        XCTAssertEqual(refreshed.failed.map(\.broadcasting), ["td", "bs"])
        XCTAssertEqual(refreshed.said, lines)
        XCTAssertEqual(world.problem, lines)
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [RecorderDriver.guideLine])
        XCTAssertEqual(world.updated.suffix(2), ["番組表を取得中 (地上デジタル)", "番組表を取得中 (BS)"])
        XCTAssertNil(world.line, "the line was left up")
        XCTAssertFalse(world.events.contains { $0.hasPrefix("stored") }, "a type that failed was reported stored")
        XCTAssertTrue(driver.link?.session.connected == true, "a file not built was taken for the recorder going")
    }

    /// The guide is fetched only from a recorder that has said which it is. After a reconnect the recorder
    /// answered busy with somebody else, the app is connected from the attach before, beside a client that has
    /// not heard which recorder answers it. A refresh as a connect asks for it is turned away there: nothing is
    /// asked, no line goes up, the line an earlier failure left stays, and it says that the app is not
    /// connected.
    ///
    /// 番組表を更新 pressed there connects first. With the recorder busy still, that connect comes to no
    /// recorder that can be asked, and nothing is fetched after it: the press says what the connect left on
    /// the line of what went wrong, that the recorder is busy, as after a check that said no, and leaves no line
    /// up. With the recorder free, who answers is asked once, and then each file once. Pressed again, the
    /// recorder to be asked, it fetches with no connect. Pressed with the recorder known to be away, it is turned
    /// away as a refresh is, and makes no connect.
    ///
    /// And where the press's connect is answered by another recorder, which is taken up, the press fetches
    /// nothing and leaves no line up: the guide is the newcomer's connect's to fetch, and the press says that
    /// another recorder answered.
    ///
    /// Where the press's connect left nothing on the line, the press says that the app is not connected: here
    /// a connect is under way as it is pressed, its ask of who answers held at the recorder, so that the press's
    /// own does nothing beside it, nothing is asked, and the press is back before that connect is.
    func testAGuideIsFetchedOnlyFromARecorderThatHasSaidWhichItIsAndAPressConnectsFirst() async throws {
        func files(_ recorder: PlayingRecorder) async -> Int { await recorder.actions.filter(\.isEmpty).count }
        func asksOfWhoAnswers(_ recorder: PlayingRecorder) async -> Int {
            await recorder.actions.filter { $0 == "description.xml" }.count
        }
        /// Connected, and then a reconnect answered busy, the recorder busy still: with a cache in hand, an
        /// earlier failure's line left and nothing put down.
        func afterABusyReconnect() async throws -> (LinkWorld, RecorderDriver, PlayingRecorder, DeviceLink) {
            let (world, driver, recorder) = try await Self.playing([:])
            let link = try XCTUnwrap(driver.link)
            world.cache = try temporaryStore()
            await recorder.beBusyWhenAskedWhoItIs()
            await link.connect()
            XCTAssertTrue(link.session.connected, "the attach before was meant to stand")
            XCTAssertFalse(link.clientIsAttached, "the client in hand was meant not to have heard who answers")
            XCTAssertFalse(driver.canBeAsked)
            await recorder.forget()
            world.problem = Self.left
            return (world, driver, recorder, link)
        }

        let (world, driver, recorder, link) = try await afterABusyReconnect()
        let begun = world.begun.count
        let turnedAway = await driver.refreshGuide(.all) { world.put("stored \($0)") }
        XCTAssertFalse(turnedAway.wentThrough)
        XCTAssertEqual(turnedAway.said, RecorderDriver.notConnected)
        expectEqual(await recorder.actions, [], "something was asked of a recorder that has not said which it is")
        XCTAssertEqual(world.begun.count, begun, "a line went up for a refresh turned away at its door")
        XCTAssertEqual(world.problem, Self.left, "a refresh turned away at its door wrote on the line")

        let stillBusy = await driver.refreshGuideByHand { world.put("stored \($0)") }
        let busy = RecorderError.busy(action: "description.xml").explanation
        XCTAssertFalse(stillBusy.wentThrough)
        XCTAssertEqual(world.problem, busy, "the press's connect was meant to say what it heard on the line")
        XCTAssertEqual(stillBusy.said, busy, "the press does not say what its connect left on the line")
        expectEqual(await asksOfWhoAnswers(recorder), 3, "the press was meant to connect, busy through its tries")
        expectEqual(await files(recorder), 0, "a file was asked for after a connect the recorder answered busy")
        XCTAssertTrue(link.session.connected, "the attach before was meant to stand")
        XCTAssertNil(world.line, "a press whose connect was answered busy left a line up")

        await recorder.sayWhoItIs()
        await recorder.forget()
        let pressed = await driver.refreshGuideByHand { world.put("stored \($0)") }
        XCTAssertTrue(pressed.wentThrough, pressed.said ?? "nothing said")
        XCTAssertEqual(pressed.failed.map(\.broadcasting), GuideRefresh.broadcastingTypes)
        expectEqual(await asksOfWhoAnswers(recorder), 1, "the press was meant to connect once")
        expectEqual(await files(recorder), 4, "each file was meant to be asked for once")
        expectEqual(await recorder.actions.first, "description.xml", "something was asked before who answers")
        XCTAssertTrue(driver.canBeAsked)

        await recorder.forget()
        let again = await driver.refreshGuideByHand { world.put("stored \($0)") }
        XCTAssertTrue(again.wentThrough)
        expectEqual(await asksOfWhoAnswers(recorder), 0, "a press connected for a recorder that can be asked")
        expectEqual(await files(recorder), 4)

        link.lost()
        await recorder.forget()
        world.problem = Self.left
        let away = await driver.refreshGuideByHand { world.put("stored \($0)") }
        XCTAssertFalse(away.wentThrough)
        XCTAssertEqual(away.said, RecorderDriver.notConnected)
        expectEqual(await recorder.actions, [], "a press connected, or fetched, for a recorder known to be away")
        XCTAssertEqual(world.problem, Self.left)

        // Another recorder answers the press's connect.
        let (home, ofTheFirst, first, toTheFirst) = try await afterABusyReconnect()
        let newcomer = try PlayingRecorder([:], udn: Self.anotherUDN)
        home.devices[Stub.host] = newcomer
        let answeredByAnother = await ofTheFirst.refreshGuideByHand { home.put("stored \($0)") }
        XCTAssertEqual(toTheFirst.session.info?.udn, Self.anotherUDN, "the newcomer was meant to be taken up")
        XCTAssertFalse(answeredByAnother.wentThrough)
        XCTAssertEqual(answeredByAnother.said, RecorderDriver.anotherAnswered)
        expectEqual(await files(newcomer), 0, "the press fetched from a recorder it was not pressed for")
        expectEqual(await files(first), 0)
        XCTAssertNil(home.line, "a press whose connect took another recorder up left a line up")

        // Pressed while a connect is under way, which leaves nothing on the line for the press to say.
        let (waiting, ofTheWaiting, toTheWaiting) = try Self.linked()
        let scripted = try XCTUnwrap(waiting.devices[Stub.host] as? ScriptedRecorder)
        Self.links.append(toTheWaiting)
        waiting.cache = try temporaryStore()
        await toTheWaiting.connect()
        XCTAssertTrue(toTheWaiting.session.connected, waiting.problem ?? "no reason given")
        await scripted.hold()
        let connecting = Task { await toTheWaiting.connect() }
        try await Self.whenHeld(scripted)
        waiting.problem = nil
        waiting.events = []
        let noted = Noted()
        let pressing = Task {
            let came = await ofTheWaiting.refreshGuideByHand { waiting.put("stored \($0)") }
            noted.back = true
            return came
        }
        await eventually { noted.back }
        XCTAssertTrue(noted.back, "the press waits for the connect that is under way")
        XCTAssertEqual(waiting.events.filter { $0.hasPrefix("ask") }, [], "something was asked beside a connect")
        await scripted.letGo()
        await connecting.value
        let beside = await pressing.value
        XCTAssertFalse(beside.wentThrough)
        XCTAssertEqual(beside.said, RecorderDriver.notConnected, "with nothing on the line")
    }

    /// A refresh that comes to fetch and finds nothing to -- every type answered for since the moment it was
    /// asked with, or, for the refresh a connect asks for, since the recorder last rebuilt its files -- asks the
    /// recorder for no file. It went through, has nothing to say, and leaves the line of what went wrong as it
    /// stands: nothing was asked that could have put right what the line says. With one type's mark older than
    /// the moment, that type alone is asked for, and going through clears the line and has nothing to say.
    ///
    /// The marks are the test's own, a day ahead of now and two days back: the hour the recorder rebuilds its
    /// files at cannot fall between a mark and the look at it.
    func testAGuideRefreshThatFindsNothingToFetchLeavesTheLineAsItStands() async throws {
        let (world, driver, recorder) = try await Self.serving(["td": true])
        let cache = try temporaryStore()
        world.cache = cache
        let ahead = Date().addingTimeInterval(86_400), longAgo = Date().addingTimeInterval(-2 * 86_400)
        for type in GuideRefresh.broadcastingTypes { try await cache.noteNoGuide(broadcasting: type, at: ahead) }
        let asked = await recorder.requests.count

        let nothing = await driver.refreshGuide(.notAnsweredSince(Date())) { world.put("stored \($0)") }
        XCTAssertTrue(nothing.wentThrough, "a refresh with nothing left to fetch was said not to have gone through")
        XCTAssertNil(nothing.said)
        XCTAssertEqual(nothing.answered, [])
        XCTAssertEqual(nothing.failed, [])
        expectEqual(await recorder.requests.count, asked, "the recorder was asked, with nothing to fetch")
        XCTAssertEqual(world.problem, Self.left, "a refresh that asked the recorder for nothing cleared the line")
        XCTAssertNil(world.line, "the line was left up")

        let nothingBehind = await driver.refreshGuide(.whatIsBehind) { world.put("stored \($0)") }
        XCTAssertTrue(nothingBehind.wentThrough, "a connect's refresh with nothing behind was said not to have gone through")
        XCTAssertNil(nothingBehind.said)
        expectEqual(await recorder.requests.count, asked, "the recorder was asked, with nothing behind")
        XCTAssertEqual(world.problem, Self.left, "a connect's refresh that asked the recorder for nothing cleared the line")
        XCTAssertNil(world.line, "the line was left up")

        try await cache.noteNoGuide(broadcasting: "td", at: longAgo)
        let one = await driver.refreshGuide(.notAnsweredSince(Date())) { world.put("stored \($0)") }
        XCTAssertTrue(one.wentThrough, one.said ?? "nothing said")
        XCTAssertEqual(one.answered, ["td"])
        expectEqual(await Self.guideFiles(asked: recorder), ["td"], "the one type behind was meant to be asked for")
        XCTAssertNil(world.problem, "a refresh that fetched a type and went through left the line up")
        XCTAssertNil(one.said, "a refresh that fetched a type and went through had something to say")
    }

    /// What a refresh of the guide says when the check before it said no, nothing having been asked for:
    /// whatever stands on the line of what went wrong once that check has ended, and that the app is not
    /// connected where nothing stands there. That is all that is promised of it (`GuideRefreshed.said`), and it
    /// is what a screen then shows. Each refresh here is asked beside a check that is out, its ask of who answers
    /// held at the recorder, and each check then meets silence.
    ///
    /// With nothing to wake the recorder with, the check writes that it did not answer, and the refresh says
    /// that. With the local network permission in the way, the check empties the line, and the refresh says
    /// that access to the local network is not allowed. Those are the two ends a check's no decides. A check
    /// that ends on a recorder let go of meanwhile is not held here: what a refresh says of a recorder let go
    /// of is a rule of its own, held where a refresh is kept to the recorder it began with.
    func testWhatAGuideRefreshSaysAfterACheckThatSaidNoIsWhatStandsOnTheLine() async throws {
        /// A refresh asked while a check is out, the check's ask held at the recorder: `meanwhile` is done once
        /// the refresh waits for that check, and the check then meets silence. What the refresh came to, with
        /// its world and its driver.
        func refreshedBesideASilentCheck(_ meanwhile: @MainActor (LinkWorld) -> Void = { _ in })
            async throws -> (GuideRefreshed, LinkWorld, RecorderDriver) {
            let (world, driver, link) = try Self.linked()
            let recorder = try XCTUnwrap(world.devices[Stub.host] as? ScriptedRecorder)
            // Held by the driver weakly: kept for as long as the tests run.
            Self.links.append(link)
            await link.connect()
            XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
            world.cache = try temporaryStore()
            world.problem = Self.left
            world.events = []
            await recorder.hold()
            let check = Task { await link.ensureUp(evenIfRecent: true) }
            try await Self.whenHeld(recorder)
            let refreshing = Task { await driver.refreshGuide(.all) { world.put("stored \($0)") } }
            await eventually { world.line == RecorderDriver.guideLine }
            XCTAssertEqual(world.line, RecorderDriver.guideLine,
                           "the refresh was meant to be waiting for the check")
            meanwhile(world)
            await recorder.answer(.silence)
            await recorder.letGo()
            expectEqual(await check.value, false, "the check was meant to meet silence")
            let refreshed = await refreshing.value
            XCTAssertFalse(refreshed.wentThrough)
            XCTAssertEqual(world.events.filter { $0.hasPrefix("ask") }, ["ask description.xml at \(Stub.host)"],
                           "a file was asked for after a check that said no")
            XCTAssertNil(world.line, "the line was left up")
            return (refreshed, world, driver)
        }

        var (refreshed, world, driver) = try await refreshedBesideASilentCheck()
        XCTAssertEqual(world.problem, driver.noAnswerLine, "the check was meant to say that nothing answered")
        XCTAssertEqual(refreshed.said, driver.noAnswerLine)

        (refreshed, world, driver) = try await refreshedBesideASilentCheck { $0.blocked = true }
        XCTAssertNil(world.problem, "a check that ended waiting for the permission was meant to empty the line")
        XCTAssertEqual(refreshed.said, LocalNetwork.accessNotAllowed)
        XCTAssertEqual(driver.whyNotConnected, LocalNetwork.accessNotAllowed)
    }

    /// A refresh of the guide that silence stops hands back what came before the silence: the type that
    /// failed, the type that was stored and reported so, and what was stored of it. It did not go through. What
    /// it says is a line for the type that failed and then that the recorder did not answer, while the line of
    /// what went wrong holds the silence alone, said as a read's is, with the recorder lost. Nothing is asked
    /// for after the type that met it.
    ///
    /// Where the silence is not said -- the recorder known to be away by then, something else having met its
    /// silence first, while the file was out -- the line stays as it was: a refresh that silence stopped does
    /// not clear it.
    func testAGuideRefreshStoppedBySilenceHandsBackWhatCameBeforeItAndSaysItOnce() async throws {
        func missing(_ file: String) -> String { RecorderError.guideFileMissing(name: file, status: 500).explanation }
        let (world, driver, recorder) = try await Self.serving(["bs": true, "cs": false])
        world.cache = try temporaryStore()
        let begun = world.begun.count

        let stopped = await driver.refreshGuide(.all) { world.put("stored \($0)") }

        XCTAssertFalse(stopped.wentThrough, "a refresh that silence stopped was said to have gone through")
        XCTAssertEqual(stopped.failed.map(\.broadcasting), ["td"], "the type that failed before the silence")
        XCTAssertEqual(stopped.answered, ["bs"], "the type that answered before the silence")
        XCTAssertEqual(stopped.stored, 5, "what was stored before the silence")
        XCTAssertEqual(stopped.said, "地上デジタルの番組表：\(missing("EPG_TRDEPG_FILE.dat"))\n\(driver.noAnswerLine)")
        XCTAssertEqual(world.problem, driver.noAnswerLine, "the line was meant to hold the silence alone")
        XCTAssertTrue(driver.link?.session.unreachable == true, "silence in the guide did not lose the recorder")
        XCTAssertEqual(world.events.filter { $0.hasPrefix("stored") }, ["stored bs"])
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [RecorderDriver.guideLine])
        XCTAssertNil(world.line, "the line was left up")
        expectEqual(await Self.guideFiles(asked: recorder), ["td", "bs", "cs"], "a silent recorder was asked for more")
        expectEqual(try await world.cache?.counts()["bs"]?.programs, 4, "the type stored before the silence stays")

        // Lost by something else as the second type's file is asked for, with its own sentence left on the line.
        let (dark, ofTheLost, quiet) = try await Self.serving(["td": true, "bs": false]) { type, link in
            if type == "bs" { link.lost() }
        }
        dark.cache = try temporaryStore()
        let unsaid = await ofTheLost.refreshGuide(.all) { dark.put("stored \($0)") }
        XCTAssertFalse(unsaid.wentThrough)
        XCTAssertEqual(unsaid.answered, ["td"])
        XCTAssertEqual(unsaid.said, ofTheLost.noAnswerLine)
        XCTAssertEqual(dark.problem, Self.left, "a refresh whose silence was not said cleared the line, or wrote on it")
        expectEqual(await Self.guideFiles(asked: quiet), ["td", "bs"])
    }

    /// A refresh of the guide is the app's rather than a screen's: the task that asked for it being cancelled -- a
    /// pull-down's, as its screen goes away -- does not stop it before a file. Here the first file is out, held at
    /// the recorder, when that task is cancelled; the file is then answered as one not built, and the refresh asks
    /// for every type after it, once each, goes through, and hands back each type as failed. So it is for the
    /// step a connect asks, and for 番組表を更新 with the recorder to be asked.
    ///
    /// Whatever comes to fetch the guide's types in turn has to say so by name if it lets the cancellation
    /// through.
    func testAGuideRefreshGoesOnThoughTheTaskThatAskedForItIsCancelled() async throws {
        let files = GuideRefresh.broadcastingTypes.compactMap { Codes.epgFiles[$0] }
        for byHand in [false, true] {
            let entry = byHand ? "番組表を更新" : "the step"
            let (world, driver, _, recorder) = try await holdingAFile()
            let asking = Task {
                byHand ? await driver.refreshGuideByHand { world.put("stored \($0)") }
                    : await driver.refreshGuide(.all) { world.put("stored \($0)") }
            }
            expectTrue(await eventually { await recorder.isHolding }, "\(entry): the first file was meant to be out")
            asking.cancel()
            await recorder.letGo(with: .success(HTTPResponse(statusCode: 500)))
            let refreshed = await asking.value

            XCTAssertTrue(refreshed.wentThrough, "\(entry): \(refreshed.said ?? "nothing said")")
            XCTAssertEqual(refreshed.failed.map(\.broadcasting), GuideRefresh.broadcastingTypes, entry)
            expectEqual(await recorder.files, files,
                        "\(entry): the refresh stopped as the task that asked for it was cancelled")
            XCTAssertNil(world.line, "\(entry): the line was left up")
        }
    }

    /// No guide is fetched after a check that heard something in place of the recorder saying which it is. The
    /// recorder answers busy with somebody else as a check asks who it is: it is there, and connected to still.
    /// A refresh asked then puts its line up, asks again who answers, however lately the recorder answered,
    /// hears busy through its tries, and asks for no file: it did not go through, and what it says is what was
    /// heard, in the recorder's words, which is on the line of what went wrong as well. With the recorder
    /// saying who it is again, the next refresh asks once who answers and then for each file.
    func testNoGuideIsFetchedAfterACheckThatHeardTheRecorderBusyAndTheNextAsksAgainWhoAnswers() async throws {
        let (world, driver, recorder) = try await Self.playing([:])
        let link = try XCTUnwrap(driver.link)
        world.cache = try temporaryStore()
        await recorder.beBusyWhenAskedWhoItIs()
        expectTrue(await link.ensureUp(evenIfRecent: true), "a recorder that answered busy was taken for gone")
        XCTAssertTrue(link.checksAgain, "the check was meant to have heard the recorder busy")
        await recorder.forget()
        world.problem = Self.left
        let begun = world.begun.count
        let busy = RecorderError.busy(action: "description.xml").explanation

        let refreshed = await driver.refreshGuide(.all) { world.put("stored \($0)") }

        XCTAssertFalse(refreshed.wentThrough, "a guide went through after a check that heard busy")
        XCTAssertEqual(refreshed.said, busy)
        XCTAssertEqual(world.problem, busy, "what the check heard was not said on the line")
        expectEqual(await recorder.actions, ["description.xml", "description.xml", "description.xml"],
                    "who answers was meant to be asked again, through the tries, and no file")
        XCTAssertEqual(Array(world.begun.dropFirst(begun)), [RecorderDriver.guideLine])
        XCTAssertNil(world.line, "the line was left up")
        XCTAssertTrue(link.session.connected, "a recorder that answered busy was given up on")

        await recorder.sayWhoItIs()
        await recorder.forget()
        let again = await driver.refreshGuide(.all) { world.put("stored \($0)") }
        XCTAssertTrue(again.wentThrough, again.said ?? "nothing said")
        expectEqual(await recorder.actions.first, "description.xml", "who answers was not asked again first")
        expectEqual(await recorder.actions.filter { $0 == "description.xml" }.count, 1)
        expectEqual(await recorder.actions.filter(\.isEmpty).count, 4, "each file was meant to be asked for once")
        XCTAssertFalse(link.checksAgain)
    }

    /// A refresh of the guide is for the recorder in play at its door, and nothing of it goes on once that
    /// recorder has been let go of. Each refresh here has its first file out, held at the recorder, as the
    /// recorder is let go of.
    ///
    /// Let go of by the host, nobody taken up in its place, and the file then answered as one not built: the
    /// next type is not asked for, the line of what went wrong is neither cleared nor written with the type
    /// that failed, and the refresh did not go through; what it says is what a write says then, which with no
    /// recorder in hand is what the line holds. So it is where the file out was the last one asked for, and
    /// the refresh came to its end across the let-go. The file answered with nothing at all instead: the
    /// silence is not the recorder in play's, and is neither said nor taken -- nobody is lost.
    ///
    /// Another recorder taken up at the address by a connect, which makes the cache over to it, and the file
    /// then answered with a guide: nothing of it is in the newcomer's cache and no type is marked, nothing more
    /// is asked for, of either recorder, the line is as the newcomer's connect left it, and the refresh says
    /// that another recorder answered.
    ///
    /// And let go of while the check before the refresh is out, nobody taken up in its place: no file is asked
    /// for, and the refresh says what a write says then, not what a check's no says. It repeats the line, which
    /// the link has written as another recorder answering once the check heard none of the recorder in play,
    /// over a line left by whatever let go of the recorder and over an empty one alike; after a check's no it
    /// would say that the app is not connected.
    func testAGuideRefreshIsForTheRecorderInPlayAtItsDoorAndNothingOfItGoesOnAcrossALetGo() async throws {
        func missing(_ file: String) -> String { RecorderError.guideFileMissing(name: file, status: 500).explanation }
        /// A refresh begun on `driver`, of every type unless told which, its first file held at `recorder`.
        func refreshing(_ driver: RecorderDriver, _ world: LinkWorld, _ which: GuideAsked = .all,
                        heldAt recorder: HoldingAFile) async -> Task<GuideRefreshed, Never> {
            let refresh = Task { await driver.refreshGuide(which) { world.put("stored \($0)") } }
            expectTrue(await eventually { await recorder.isHolding }, "the refresh was meant to have its first file out")
            return refresh
        }

        var (world, driver, link, recorder) = try await holdingAFile()
        var refresh = await refreshing(driver, world, heldAt: recorder)
        link.forgetTheDevice()
        await recorder.letGo(with: .success(HTTPResponse(statusCode: 500)))
        var refreshed = await refresh.value
        XCTAssertFalse(refreshed.wentThrough, "a refresh went through for a recorder let go of")
        XCTAssertEqual(refreshed.failed.map(\.broadcasting), ["td"])
        XCTAssertEqual(refreshed.said, Self.left, "what a write says with no recorder in hand: the line")
        XCTAssertEqual(world.problem, Self.left, "the line was cleared, or written, across a let-go")
        expectEqual(await recorder.files, ["EPG_TRDEPG_FILE.dat"], "a file was asked for after the let-go")
        XCTAssertNil(world.line, "the line was left up")

        (world, driver, link, recorder) = try await holdingAFile()
        refresh = await refreshing(driver, world, .only(["td"]), heldAt: recorder)
        link.forgetTheDevice()
        await recorder.letGo(with: .success(HTTPResponse(statusCode: 500)))
        refreshed = await refresh.value
        XCTAssertFalse(refreshed.wentThrough, "a refresh that ended across a let-go was said to have gone through")
        XCTAssertEqual(refreshed.said, Self.left)
        XCTAssertEqual(world.problem, Self.left, "the line was cleared, or written, across a let-go")

        (world, driver, link, recorder) = try await holdingAFile()
        refresh = await refreshing(driver, world, heldAt: recorder)
        link.forgetTheDevice()
        await recorder.letGo(with: .failure(.transport("timed out")))
        refreshed = await refresh.value
        XCTAssertFalse(refreshed.wentThrough)
        XCTAssertEqual(refreshed.said, Self.left)
        XCTAssertEqual(world.problem, Self.left, "the silence of a recorder let go of was said")
        XCTAssertFalse(link.session.unreachable, "the silence of a recorder let go of was taken for the one in play's")
        expectEqual(await recorder.files, ["EPG_TRDEPG_FILE.dat"])

        // Another recorder at the address, taken up by a connect while the file is out.
        (world, driver, link, recorder) = try await holdingAFile()
        let cache = try XCTUnwrap(world.cache)
        refresh = await refreshing(driver, world, heldAt: recorder)
        let newcomer = try PlayingRecorder([:], udn: Self.anotherUDN)
        world.devices[Stub.host] = newcomer
        await link.connect()
        XCTAssertEqual(link.session.info?.udn, Self.anotherUDN, "the newcomer was meant to be taken up")
        expectEqual(try await cache.owner(), Self.anotherUDN, "the cache was meant to be made over to it")
        let lineOfTheNewcomer = world.problem
        let sample = try Vectors.load("epg-sample.json").string("file")
        let guide = try Data(contentsOf: Vectors.directory.appendingPathComponent(sample))
        await recorder.letGo(with: .success(HTTPResponse(statusCode: 200, body: guide)))
        refreshed = await refresh.value
        XCTAssertFalse(refreshed.wentThrough)
        XCTAssertEqual(refreshed.said, RecorderDriver.anotherAnswered)
        XCTAssertEqual(refreshed.stored, 0)
        XCTAssertEqual(world.problem, lineOfTheNewcomer, "the newcomer's line was cleared or written")
        let counts = try await cache.counts()
        for type in GuideRefresh.broadcastingTypes {
            XCTAssertEqual(counts[type]?.programs, 0, "\(type): the last recorder's programmes are in the cache")
            XCTAssertNil(counts[type]?.lastAnswered, "\(type) is marked as answered for")
        }
        XCTAssertFalse(world.events.contains { $0.hasPrefix("stored") }, "a type was reported stored")
        expectEqual(await recorder.files, ["EPG_TRDEPG_FILE.dat"], "more was asked of the recorder let go of")
        expectEqual(await newcomer.actions.filter(\.isEmpty).count, 0, "a file was asked of the newcomer")

        // Let go of while the check before the refresh is out: with a line left, and with the line empty.
        for (left, said) in [(Self.left as String?, RecorderDriver.anotherAnswered),
                             (nil, RecorderDriver.anotherAnswered)] {
            let what = left == nil ? "the line empty" : "a line left"
            let (checked, ofTheChecked, toTheChecked) = try Self.linked()
            let scripted = try XCTUnwrap(checked.devices[Stub.host] as? ScriptedRecorder)
            Self.links.append(toTheChecked)
            checked.cache = try temporaryStore()
            await toTheChecked.connect()
            XCTAssertTrue(toTheChecked.session.connected, checked.problem ?? "no reason given")
            checked.events = []
            await scripted.hold()
            let check = Task { await toTheChecked.ensureUp(evenIfRecent: true) }
            try await Self.whenHeld(scripted)
            let besideTheCheck = Task { await ofTheChecked.refreshGuide(.all) { checked.put("stored \($0)") } }
            await eventually { checked.line == RecorderDriver.guideLine }
            XCTAssertEqual(checked.line, RecorderDriver.guideLine,
                           "the refresh was meant to be waiting for the check")
            toTheChecked.forgetTheDevice()
            checked.problem = left
            await scripted.letGo()
            _ = await check.value
            refreshed = await besideTheCheck.value
            XCTAssertFalse(refreshed.wentThrough, what)
            XCTAssertEqual(refreshed.said, said,
                           "\(what): a check that ended across a let-go was said as a check that said no")
            XCTAssertEqual(checked.events.filter { $0.hasPrefix("ask") }, ["ask description.xml at \(Stub.host)"],
                           "\(what): a file was asked for across a let-go")
            XCTAssertEqual(checked.problem, said, "\(what): the line was written, or cleared, across a let-go")
        }
    }

    /// A refresh that waited its turn asks nothing at all for a recorder let go of meanwhile: no file, and not
    /// who answers either. The turn is another refresh's here, of the test's own, its first file held; a
    /// refresh is asked for and waits under its line; and another recorder is then taken up at the address by
    /// a connect, which lets go of the first. A check has since heard the newcomer busy with somebody else, so
    /// that whatever makes sure of it next asks who answers, however lately it answered. Once the turn comes,
    /// nothing is asked of the newcomer, and nothing of the recorder let go of: the refresh did not go
    /// through, says that another recorder answered, and leaves the newcomer's line as it was.
    func testAGuideWhoseRecorderWasLetGoOfWhileItWaitedItsTurnAsksNothingOfTheOneInItsPlace() async throws {
        let (world, driver, first) = try await Self.playing([:])
        let link = try XCTUnwrap(driver.link)
        world.cache = try temporaryStore()
        let turn = try await holdingTheTurn()
        let refreshing = Task { await driver.refreshGuide(.all) { world.put("stored \($0)") } }
        try await Self.whenWaitingUnderItsLine(world)

        let newcomer = try PlayingRecorder([:], udn: Self.anotherUDN)
        world.devices[Stub.host] = newcomer
        await link.connect()
        XCTAssertEqual(link.session.info?.udn, Self.anotherUDN, "the newcomer was meant to be taken up")
        await newcomer.beBusyWhenAskedWhoItIs()
        expectTrue(await link.ensureUp(evenIfRecent: true), "a recorder that answered busy was taken for gone")
        XCTAssertTrue(link.checksAgain, "the check was meant to have heard the newcomer busy")
        await newcomer.sayWhoItIs()
        await newcomer.forget()
        await first.forget()
        let lineOfTheNewcomer = world.problem

        await turn.giveBack()
        let refreshed = await refreshing.value
        XCTAssertFalse(refreshed.wentThrough, "a refresh went through for a recorder let go of as it waited its turn")
        XCTAssertEqual(refreshed.said, RecorderDriver.anotherAnswered)
        expectEqual(await newcomer.actions, [], "the newcomer was asked, for a refresh that is not for it")
        expectEqual(await first.actions, [], "the recorder let go of was asked")
        XCTAssertEqual(world.problem, lineOfTheNewcomer, "the newcomer's line was cleared or written")
        XCTAssertFalse(world.events.contains { $0.hasPrefix("stored") }, "a type was reported stored")
        XCTAssertNil(world.line, "the line was left up")
    }

    /// The recorder is made sure of once a refresh has its turn, and not before the wait for it, which can be as
    /// long as the refresh in front. The turn is another refresh's here, of the test's own; a refresh is asked
    /// for and waits under its line; and something else makes sure of the recorder meanwhile, before the turn is
    /// given back.
    ///
    /// That check hears the recorder busy with somebody else as it asks who it is, through its tries, and leaves
    /// the line as it stands. With the recorder busy still once the turn has come, the refresh asks again who
    /// answers, however lately the recorder answered, hears busy through its own tries, and asks for no file: it
    /// did not go through, and says what it heard, which goes on the line of what went wrong as well. With the
    /// recorder free again by then, it asks once who answers, hears it, asks for each file, and goes through.
    ///
    /// That check meets silence instead, with nothing to wake the recorder with: the recorder is known to be away
    /// by the time the turn comes, and nothing at all is asked of it. The refresh did not go through, the line is
    /// as that check left it, that the recorder did not answer, and the refresh says what stands there.
    func testAGuideThatWaitedItsTurnIsMadeSureOfOnceTheTurnHasCome() async throws {
        let busy = RecorderError.busy(action: "description.xml").explanation
        let whoAnswers = "description.xml"
        for row in ["busy still", "free again", "silent"] {
            let (world, driver, recorder) = try await Self.playing([:])
            let link = try XCTUnwrap(driver.link)
            world.cache = try temporaryStore()
            let turn = try await holdingTheTurn()
            let noted = Noted()
            let refreshing = Task {
                let came = await driver.refreshGuide(.all) { world.put("stored \($0)") }
                noted.back = true
                return came
            }
            try await Self.whenWaitingUnderItsLine(world)

            if row == "silent" {
                await recorder.sayNothingOfWhoItIs()
                expectFalse(await link.ensureUp(evenIfRecent: true), "a recorder that said nothing was taken for one to ask")
                XCTAssertTrue(link.session.unreachable, "the check was meant to have lost the recorder")
                XCTAssertEqual(world.problem, driver.noAnswerLine, "the check was meant to say that nothing answered")
            } else {
                await recorder.beBusyWhenAskedWhoItIs()
                expectTrue(await link.ensureUp(evenIfRecent: true), "a recorder that answered busy was taken for gone")
                XCTAssertTrue(link.checksAgain, "the check was meant to have heard the recorder busy")
                XCTAssertEqual(world.problem, Self.left, "the check that heard busy wrote on the line")
            }
            if row == "free again" { await recorder.sayWhoItIs() }
            XCTAssertFalse(noted.back, "\(row): the refresh did not wait for the turn")
            await recorder.forget()
            await turn.giveBack()
            let refreshed = await refreshing.value
            let asked = await recorder.actions

            switch row {
            case "busy still":
                XCTAssertFalse(refreshed.wentThrough, "a guide that waited its turn went through after a check that heard busy")
                XCTAssertEqual(asked, [whoAnswers, whoAnswers, whoAnswers],
                               "the refresh was meant to ask again who answers, through its tries, and for no file")
                XCTAssertEqual(refreshed.said, busy, "the refresh does not say what it heard")
                XCTAssertEqual(world.problem, busy, "what the refresh heard is not on the line")
                XCTAssertTrue(link.session.connected, "a recorder that answered busy was given up on")
            case "free again":
                XCTAssertTrue(refreshed.wentThrough, refreshed.said ?? "nothing said")
                // The files are put down with no name, and asked for after a look for their port.
                XCTAssertEqual(asked.filter { $0 == whoAnswers || $0.isEmpty }, [whoAnswers, "", "", "", ""],
                               "who answers was meant to be asked once more, and then each file once")
                XCTAssertEqual(refreshed.failed.map(\.broadcasting), GuideRefresh.broadcastingTypes)
                XCTAssertFalse(link.checksAgain)
            default:
                XCTAssertFalse(refreshed.wentThrough, "a guide that waited its turn went through for a recorder known to be away")
                XCTAssertEqual(asked, [], "a recorder known to be away was asked once the turn came")
                XCTAssertEqual(world.problem, driver.noAnswerLine, "the line is not as the check left it")
                XCTAssertEqual(refreshed.said, driver.noAnswerLine, "the refresh does not say what the check left")
            }
            XCTAssertNil(world.line, "\(row): the line was left up")
        }
    }

    /// A refresh whose turn comes while the recorder is being woken hears the waking out, as a run does, and
    /// goes by what it found: a recorder being woken counts as away until the waking is over, and a door asked
    /// first would turn the refresh away over a recorder that is about to answer. The turn is another
    /// refresh's here, of the test's own; a refresh is asked for and waits under its line; the recorder then
    /// says nothing as something else makes sure of it, and is being woken when the turn is given back.
    ///
    /// The recorder answers again: until then the refresh has not come back and no file is asked for; then it
    /// asks for each file, and goes through. With a waking that gets no answer, nothing is asked for: the
    /// refresh did not go through, and says what the waking left on the line.
    func testAGuideWhoseTurnComesWhileTheRecorderIsBeingWokenHearsTheWakingOut() async throws {
        func files(_ recorder: PlayingRecorder) async -> Int { await recorder.actions.filter(\.isEmpty).count }
        /// A refresh waiting its turn on a link that can wake its recorder, the recorder then silent to a check
        /// that wakes it: what is needed to give the turn back and to look at what came of it. The waking is
        /// waited for a bounded while, and whether it is under way is for the row to say: one that gives up
        /// after a twentieth of a second can be over before it is seen.
        func refreshingBesideAWaking(givingUpAfter limit: TimeInterval) async throws
            -> (world: LinkWorld, link: DeviceLink, recorder: PlayingRecorder, turn: TurnHeld, back: Noted,
                refresh: Task<GuideRefreshed, Never>, check: Task<Bool, Never>) {
            let (world, driver, link, recorder) = try await wakeable(givingUpAfter: limit)
            let turn = try await holdingTheTurn()
            let noted = Noted()
            let refresh = Task {
                let came = await driver.refreshGuide(.all) { world.put("stored \($0)") }
                noted.back = true
                return came
            }
            try await Self.whenWaitingUnderItsLine(world)
            await recorder.sayNothingOfWhoItIs()
            let check = Task { await link.ensureUp(evenIfRecent: true) }
            await eventually { link.session.waking }
            return (world, link, recorder, turn, noted, refresh, check)
        }

        var beside = try await refreshingBesideAWaking(givingUpAfter: 30)
        XCTAssertTrue(beside.link.session.waking, "the recorder was meant to be being woken")
        await beside.turn.giveBack()
        // The turn is the refresh's from here on. A refresh turned away at a door would be back by now.
        for _ in 0..<100_000 where !beside.back.back { await Task.yield() }
        XCTAssertFalse(beside.back.back, "a refresh whose turn came during a waking did not hear the waking out")
        expectEqual(await files(beside.recorder), 0, "a file was asked for of a recorder being woken")
        await beside.recorder.sayWhoItIs()
        expectTrue(await beside.check.value, "the recorder was meant to have been woken")
        var refreshed = await beside.refresh.value
        XCTAssertTrue(refreshed.wentThrough, refreshed.said ?? "nothing said")
        XCTAssertEqual(refreshed.failed.map(\.broadcasting), GuideRefresh.broadcastingTypes)
        expectEqual(await files(beside.recorder), 4, "each file was meant to be asked for once the recorder answered")

        beside = try await refreshingBesideAWaking(givingUpAfter: 0.05)
        await beside.turn.giveBack()
        expectFalse(await beside.check.value, "a recorder that said nothing was taken for one to ask")
        refreshed = await beside.refresh.value
        XCTAssertFalse(refreshed.wentThrough, "a refresh went through for a recorder that was not woken")
        XCTAssertEqual(refreshed.said, DeviceLinkTests.noAnswer, "the refresh does not say what the waking left")
        XCTAssertEqual(beside.world.problem, DeviceLinkTests.noAnswer)
        expectEqual(await files(beside.recorder), 0, "a file was asked for of a recorder that was not woken")
        XCTAssertNil(beside.world.line, "the line was left up")
    }

    /// The files of a refresh are asked of the client in hand once its turn has come, and not of the one in
    /// hand as it was asked for. The turn is another refresh's here, of the test's own; a refresh is asked for
    /// and waits under its line. Meanwhile the recorder moves: it says nothing where it was, a connect finds
    /// it at another address by its MAC and attaches there with a client of its own, and nobody is let go of,
    /// since it is the same recorder. Once the turn comes, each file is asked for at the address the recorder
    /// is at now and none where it was; the refresh goes through, and the recorder is kept.
    func testAGuideThatWaitedItsTurnIsFetchedThroughTheClientInHandOnceTheTurnHasCome() async throws {
        let world = LinkWorld()
        let recorder = DeviceLinkTests.Recorder(at: Stub.host, udn: DeviceLinkTests.udn, world: world)
        world.devices[Stub.host] = recorder
        world.cache = try temporaryStore()
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: DeviceLinkTests.mac), driver: driver,
                              environment: world.environment)
        link.owner = world
        Self.links.append(link)
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        let turn = try await holdingTheTurn()
        let refreshing = Task { await driver.refreshGuide(.all) { world.put("stored \($0)") } }
        try await Self.whenWaitingUnderItsLine(world)

        let moved = DeviceLinkTests.moved
        let began = link.generation
        await recorder.goSilent()
        let there = DeviceLinkTests.Recorder(at: moved, udn: DeviceLinkTests.udn, world: world)
        world.devices[moved] = there
        world.near = [moved]
        // As a search of the subnet finds it: what it says of itself where it is now.
        world.found = try await RecorderClient(host: moved, transport: there).describe()
        await link.connect()
        XCTAssertEqual(link.client?.host, moved, world.problem ?? "the recorder was meant to be found where it moved")
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        XCTAssertFalse(link.letGo(since: began), "a recorder that moved was meant not to be let go of")
        world.events = []

        await turn.giveBack()
        let refreshed = await refreshing.value
        let files = GuideRefresh.broadcastingTypes.compactMap { Codes.epgFiles[$0] }
        XCTAssertEqual(world.events.filter { $0.hasPrefix("ask EPG_") }, files.map { "ask \($0) at \(moved)" },
                       "the files were not asked for where the recorder is, or were asked for where it was")
        XCTAssertTrue(refreshed.wentThrough, refreshed.said ?? "nothing said")
        XCTAssertTrue(link.session.connected, "the recorder was lost over a file asked for where it no longer is")
        XCTAssertNil(world.line, "the line was left up")
    }

    /// Each file of the guide after the first is asked for only of a recorder made sure of, as each request of
    /// a run is: a refresh is as many requests as it has files, a type's guide and then its logos. Each refresh
    /// here has its first type's file out, held at the recorder, while something happens beside it; the file
    /// then comes, and the refresh comes to its next.
    ///
    /// A check asked for beside the file hears the recorder busy with somebody else as it asks who it is, and
    /// the recorder is busy still. The file comes with a guide, which is stored: the refresh asks again who
    /// answers, through its tries, hears busy, and asks for nothing more -- not the logos of the type it has
    /// just stored, and no further type. It did not go through; the type is reported as stored, with the logos
    /// it had, and handed back with what was stored of it; and what the refresh says is what was heard, in the
    /// recorder's words, which is on the line of what went wrong as well. It is not said as a recorder let go
    /// of. With the first type's file not built instead, there are no logos to ask for and the refresh stops
    /// before its second type: what it says is the first type's line and then what was heard, the line of what
    /// went wrong holding what was heard alone.
    ///
    /// The recorder free again by the time the refresh asks: it hears the recorder say which it is, having
    /// asked once more, asks for the logos, and goes on through every type to its end.
    ///
    /// Each of those three is staged in both orders the check and the refresh can come in. The check's ask of
    /// who answers waits its turn behind the file on the one client, so as a rule the check has ended by the
    /// time the refresh, with the file's programmes to store first, asks before its next file; nothing here
    /// can make that order certain, and nothing rests on it. In the other, the check's ask is held at the
    /// recorder once the file has been answered, until the refresh has stored the type and has had its turns
    /// to come to its asking, so that the refresh is waiting for the check as it ends. The refresh asks who
    /// answers itself either way, the same number of times, and comes to the same end: a check that has
    /// ended is joined by nobody.
    ///
    /// The recorder lost meanwhile, by something else that met its silence: nothing more is asked, of who
    /// answers or for a file, the line of what went wrong is left as it was, and the refresh says what stands
    /// on it, where whatever lost the recorder has said why -- and that the app is not connected only over a
    /// line that holds nothing.
    ///
    /// The recorder found at another address meanwhile, by a connect that attaches there with a client of its
    /// own and lets go of nobody: nothing more is asked for, through the client the file went out on or
    /// through the one in hand now, and the refresh ends there with nothing of a door said. It did not go
    /// through, and what it hands back says nothing of what stands on the line of what went wrong, which is
    /// left as it stands: nothing is wrong with a recorder just connected to. The type that came is stored
    /// and reported so; one that failed before the stop is handed back and said, in its line and no more; and
    /// the recorder is kept. So it is where a check has since heard the recorder busy with somebody else at
    /// its new address, after which whatever makes sure of it asks who answers: the refresh ends at its door
    /// all the same, ahead of any check of its own, and asks nothing there either.
    ///
    /// And the file that was out then meeting silence where the recorder no longer is, in place of an answer:
    /// that silence is not the recorder in play's. The recorder just connected to is kept, nothing is said
    /// and nothing written on the line, and nothing more is asked at either address.
    ///
    /// A connect that is under way still as the file comes, its ask of who answers held at the recorder: the
    /// client in hand is that connect's own by then, and has not heard which recorder answers it. The
    /// refresh ends there as well with nothing said, the line an earlier failure left neither said nor
    /// touched, the type that came stored and reported, and nothing more asked for; the connect is under way
    /// still as the refresh comes back, and then goes through.
    ///
    /// A recorder let go of meanwhile is held where a refresh is kept to the recorder it began with
    /// (`testAGuideRefreshIsForTheRecorderInPlayAtItsDoorAndNothingOfItGoesOnAcrossALetGo`), and says what it
    /// said.
    func testAFileOfTheGuideAfterTheFirstIsAskedForOnlyOfARecorderMadeSureOfAsARunsRequestIs() async throws {
        func missing(_ file: String) -> String { RecorderError.guideFileMissing(name: file, status: 500).explanation }
        let sample = try Vectors.load("epg-sample.json").string("file")
        let guide = HTTPResponse(statusCode: 200,
                                 body: try Data(contentsOf: Vectors.directory.appendingPathComponent(sample)))
        let busy = RecorderError.busy(action: "description.xml").explanation
        let first = ["EPG_TRDEPG_FILE.dat", "EPG_TRDLOGO_FILE.dat"]
        /// A refresh of every type begun on a link of its own, its first file held at the recorder.
        func refreshing(wakeable: Bool = false) async throws
            -> (world: LinkWorld, link: DeviceLink, recorder: HoldingAFile, refresh: Task<GuideRefreshed, Never>) {
            let (world, driver, link, recorder) = try await holdingAFile(wakeable: wakeable)
            let refresh = Task { await driver.refreshGuide(.all) { world.put("stored \($0)") } }
            guard await eventually({ await recorder.isHolding }) else {
                XCTFail("the refresh was meant to have its first file out")
                throw NothingHeld()
            }
            return (world, link, recorder, refresh)
        }
        /// The same with a check asked for beside the file, which hears the recorder busy for `times` asks.
        /// `waitedFor` has that check's own ask held at the recorder when it comes, which is once the file
        /// has been answered (`comeToItsAsking`).
        func refreshingBesideABusyCheck(times: Int = .max, waitedFor: Bool) async throws
            -> (world: LinkWorld, link: DeviceLink, recorder: HoldingAFile, refresh: Task<GuideRefreshed, Never>,
                check: Task<Bool, Never>, asked: Int) {
            let (world, link, recorder, refresh) = try await refreshing()
            let asked = await recorder.asksOfWhoItIs
            await recorder.beBusyWhenAskedWhoItIs(times: times)
            if waitedFor { await recorder.holdTheNextAskOfWhoItIs() }
            let check = Task { await link.ensureUp(evenIfRecent: true) }
            await eventually { link.wakeCheck != nil }
            XCTAssertNotNil(link.wakeCheck, "the check was meant to be out beside the file")
            return (world, link, recorder, refresh, check, asked)
        }
        /// The file having been let go, with the check's ask held behind it: waits until that ask is held and,
        /// where the file gave a guide, until its programmes are in the cache; gives the refresh its turns to
        /// come to its asking, where it finds the check out and waits for it; and lets the ask go. The first two
        /// waits are `eventually`'s, and either ending with nothing come is a failure, thrown on.
        func comeToItsAsking(_ world: LinkWorld, _ recorder: HoldingAFile, stored: Bool) async throws {
            let held = await eventually { await recorder.isHoldingAnAsk }
            var kept = true
            if stored { kept = try await eventually { try await world.cache?.counts()["td"]?.programs == 4 } }
            guard held, kept else {
                XCTFail("the check's ask was never held, or the type never stored")
                throw NothingHeld()
            }
            for _ in 0..<10_000 { await Task.yield() }
            await recorder.letTheAskGo()
        }

        for waitedFor in [false, true] {
            let order = waitedFor ? "the refresh waiting for the check as it ends" : "the check asked for and left to end"

            // Busy with somebody else, and busy still as the refresh comes to the logos of the type it has stored.
            var beside = try await refreshingBesideABusyCheck(waitedFor: waitedFor)
            await beside.recorder.letGo(with: .success(guide))
            if waitedFor { try await comeToItsAsking(beside.world, beside.recorder, stored: true) }
            expectTrue(await beside.check.value, "a recorder that answered busy was taken for gone")
            var refreshed = await beside.refresh.value
            XCTAssertFalse(refreshed.wentThrough, "a refresh went on after a check that heard the recorder busy")
            XCTAssertEqual(refreshed.answered, ["td"], "what came before the stop was not handed back")
            XCTAssertEqual(refreshed.stored, 5)
            XCTAssertEqual(refreshed.failed, [])
            XCTAssertEqual(refreshed.said, busy, "the stop was not said as what was heard: \(order)")
            XCTAssertEqual(beside.world.problem, busy, "what was heard is not on the line")
            expectEqual(await beside.recorder.files, [first[0]],
                        "the logos, or a further type, were asked for after a check that heard busy: \(order)")
            expectEqual(await beside.recorder.asksOfWhoItIs - beside.asked, 6,
                        "who answers was meant to be asked by the check and again before the logos, each thrice: \(order)")
            XCTAssertTrue(beside.world.events.contains("stored td"), "the type stored before the stop was not reported")
            expectEqual(try await beside.world.cache?.counts()["td"]?.programs, 4,
                        "the type that came is not in the cache")
            XCTAssertTrue(beside.link.session.connected, "a recorder that answered busy was given up on")
            XCTAssertNil(beside.world.line, "the line was left up")

            // The same with the first type's file not built: stopped before the second type.
            beside = try await refreshingBesideABusyCheck(waitedFor: waitedFor)
            await beside.recorder.letGo(with: .success(HTTPResponse(statusCode: 500)))
            if waitedFor { try await comeToItsAsking(beside.world, beside.recorder, stored: false) }
            _ = await beside.check.value
            refreshed = await beside.refresh.value
            XCTAssertFalse(refreshed.wentThrough)
            XCTAssertEqual(refreshed.failed.map(\.broadcasting), ["td"])
            XCTAssertEqual(refreshed.said, "地上デジタルの番組表：\(missing(first[0]))\n\(busy)")
            XCTAssertEqual(beside.world.problem, busy, "the type that failed before the stop was written on the line")
            expectEqual(await beside.recorder.files, [first[0]],
                        "a further type was asked for after a check that heard busy: \(order)")
            expectEqual(await beside.recorder.asksOfWhoItIs - beside.asked, 6,
                        "who answers was meant to be asked by the check and again before the next type: \(order)")

            // Busy as the check asks, through its tries, and free again by the time the refresh asks.
            beside = try await refreshingBesideABusyCheck(times: 3, waitedFor: waitedFor)
            await beside.recorder.letGo(with: .success(guide))
            if waitedFor { try await comeToItsAsking(beside.world, beside.recorder, stored: true) }
            expectTrue(await beside.check.value)
            refreshed = await beside.refresh.value
            XCTAssertTrue(refreshed.wentThrough, "\(order): \(refreshed.said ?? "nothing said")")
            // BS4K, never given while 地上デジタル has been, is taken for a type the recorder does not have.
            XCTAssertEqual(refreshed.answered, ["td"])
            XCTAssertEqual(refreshed.failed.map(\.broadcasting), ["bs", "cs"])
            expectEqual(await beside.recorder.files,
                        first + ["EPG_BSEPG_FILE.dat", "EPG_CSEPG_FILE.dat", "EPG_ADVBSDEPG_FILE.dat"],
                        "the refresh was meant to go on through every file once the recorder said which it is: \(order)")
            expectEqual(await beside.recorder.asksOfWhoItIs - beside.asked, 4,
                        "who answers was meant to be asked once more: \(order)")
            XCTAssertFalse(beside.link.checksAgain)
        }
        var refreshed: GuideRefreshed

        // Lost meanwhile, by something else: with a line left, and with the line empty.
        for (left, said) in [(Self.left as String?, Self.left), (nil, RecorderDriver.notConnected)] {
            let what = left == nil ? "the line empty" : "a line left"
            let (world, link, recorder, refresh) = try await refreshing()
            let asked = await recorder.asksOfWhoItIs
            link.lost()
            world.problem = left
            await recorder.letGo(with: .success(guide))
            refreshed = await refresh.value
            XCTAssertFalse(refreshed.wentThrough, "\(what): a refresh went on for a recorder known to be away")
            XCTAssertEqual(refreshed.answered, ["td"], what)
            XCTAssertEqual(refreshed.stored, 5, what)
            XCTAssertEqual(refreshed.said, said, "\(what): the refresh does not say what stands on the line")
            XCTAssertEqual(world.problem, left, "\(what): a refresh turned away at a door wrote on the line")
            expectEqual(await recorder.files, [first[0]], "\(what): a file was asked of a recorder known to be away")
            expectEqual(await recorder.asksOfWhoItIs, asked,
                        "\(what): a recorder known to be away was asked who answers")
            XCTAssertTrue(world.events.contains("stored td"), "\(what): the type that came was not reported")
        }

        // Found at another address meanwhile, by a connect: a client of its own, and nobody let go of. With the
        // file that was out a guide and a line left since; with it not built and nothing on the line; with the
        // recorder heard busy by a check since, where it is now; and with the file that was out meeting silence
        // where the recorder was.
        let cameAs: [Came: Result<HTTPResponse, TransportError>] = [
            .guide: .success(guide), .notBuilt: .success(HTTPResponse(statusCode: 500)),
            .nothing: .failure(.transport("timed out")),
        ]
        for (came, left, heardBusy) in [(Came.guide, Self.left as String?, false), (.notBuilt, nil, false),
                                        (.guide, Self.left, true), (.nothing, nil, false)] {
            let what = "\(came.rawValue), \(left == nil ? "the line empty" : "a line left")"
                + (heardBusy ? ", heard busy since" : "")
            let (world, link, recorder, refresh) = try await refreshing(wakeable: true)
            let moved = DeviceLinkTests.moved
            let began = link.generation
            await recorder.sayNothingOfWhoItIs()
            let there = DeviceLinkTests.Recorder(at: moved, udn: DeviceLinkTests.udn, world: world)
            world.devices[moved] = there
            world.near = [moved]
            world.found = try await RecorderClient(host: moved, transport: there).describe()
            await link.connect()
            XCTAssertEqual(link.client?.host, moved, world.problem ?? "the recorder was meant to be found where it moved")
            XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
            XCTAssertFalse(link.letGo(since: began), "a recorder that moved was meant not to be let go of")
            XCTAssertNil(world.problem, "the connect was meant to leave nothing on the line")
            if heardBusy {
                await there.goBusy()
                expectTrue(await link.ensureUp(evenIfRecent: true), "a recorder that answered busy was taken for gone")
                XCTAssertTrue(link.checksAgain, "the check was meant to have heard the recorder busy")
            }
            world.problem = left
            world.events = []
            await recorder.letGo(with: try XCTUnwrap(cameAs[came]))
            refreshed = await refresh.value
            XCTAssertFalse(refreshed.wentThrough, "\(what): a refresh went on through a client that is in hand no longer")
            XCTAssertEqual(refreshed.answered, came == .guide ? ["td"] : [], what)
            XCTAssertEqual(refreshed.failed.map(\.broadcasting), came == .notBuilt ? ["td"] : [], what)
            XCTAssertEqual(refreshed.said, came == .notBuilt ? "地上デジタルの番組表：\(missing(first[0]))" : nil,
                           "\(what): a refresh ended for another client in hand says the types that failed, and no more")
            expectEqual(await recorder.files, [first[0]], "\(what): a file was asked for where the recorder no longer is")
            XCTAssertEqual(world.events.filter { $0.hasPrefix("ask") }, [],
                           "\(what): something was asked where the recorder is now")
            XCTAssertEqual(world.events.contains("stored td"), came == .guide,
                           "\(what): the type that came was not reported")
            XCTAssertEqual(world.problem, left, "\(what): a refresh ended for another client in hand wrote on the line")
            XCTAssertTrue(link.session.connected, "\(what): the recorder just connected to was given up on")
            XCTAssertFalse(link.session.unreachable, "\(what): the recorder just connected to was lost")
            XCTAssertNil(world.line, "\(what): the line was left up")
        }

        // A connect under way as the file comes, its ask of who answers held at the recorder: its own client
        // in hand, which has not heard which recorder answers it.
        let (world, link, recorder, refresh) = try await refreshing()
        await recorder.holdTheNextAskOfWhoItIs()
        let connecting = Task { await link.connect() }
        expectTrue(await eventually { await recorder.isHoldingAnAsk },
                   "the connect's ask of who answers was meant to be held")
        XCTAssertFalse(link.clientIsAttached, "the connect's own client was meant to be in hand, unheard")
        world.events = []
        await recorder.letGo(with: .success(guide))
        refreshed = await refresh.value
        XCTAssertTrue(link.session.connecting, "the connect was meant to be under way still as the refresh ended")
        XCTAssertFalse(refreshed.wentThrough, "a refresh went on beside a connect with a client of its own in hand")
        XCTAssertEqual(refreshed.answered, ["td"])
        XCTAssertNil(refreshed.said, "a refresh ended for the client of a connect under way said something")
        XCTAssertEqual(world.problem, Self.left, "a refresh ended for the client of a connect under way wrote on the line")
        XCTAssertTrue(world.events.contains("stored td"), "the type that came was not reported")
        expectEqual(await recorder.files, [first[0]], "a file was asked for beside a connect under way")
        await recorder.letTheAskGo()
        await connecting.value
        XCTAssertTrue(link.clientIsAttached, world.problem ?? "the connect was meant to go through")
        XCTAssertNil(world.line, "a line was left up")
    }

    /// What the file a refresh has out comes to, once it is let go.
    private enum Came: String {
        case guide = "a guide"
        case notBuilt = "not built"
        case nothing = "nothing at all"
    }

    /// A link as `playing` makes one, connected a moment ago with an earlier failure's line left, to a recorder
    /// that says who it is and gives the guide's files as `files` says, by the type each is of: the sample
    /// guide for a type listed as true, nothing at all for one listed as false, and for the rest, as for
    /// everything else it is asked, a 500, as for a file it has not built. `asEachIsAsked` is done on the main
    /// actor as the guide of a type listed is asked for, before it is answered, with that type and the link:
    /// for a test in which something else happens to the link while a file is out.
    private static func serving(_ files: [String: Bool],
                                asEachIsAsked: (@MainActor @Sendable (String, DeviceLink) -> Void)? = nil)
        async throws -> (LinkWorld, RecorderDriver, StubTransport) {
        let description = try Vectors.descriptionXML(udn: DeviceLinkTests.udn)
        let sample = try Vectors.load("epg-sample.json").string("file")
        let guide = try Data(contentsOf: Vectors.directory.appendingPathComponent(sample))
        let world = LinkWorld()
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: nil), driver: driver,
                              environment: world.environment)
        let recorder = StubTransport { request, _ in
            let name = request.url.lastPathComponent
            if name == "description.xml" { return HTTPResponse(statusCode: 200, body: Data(description.utf8)) }
            guard let type = Codes.epgFiles.first(where: { $0.value == name })?.key, let gives = files[type] else {
                return HTTPResponse(statusCode: 500)
            }
            if let asEachIsAsked { await asEachIsAsked(type, link) }
            guard gives else { throw TransportError.transport("timed out") }
            return HTTPResponse(statusCode: 200, body: guide)
        }
        world.devices[Stub.host] = recorder
        link.owner = world
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        world.problem = left
        links.append(link)
        return (world, driver, recorder)
    }

    /// A link as `playing` makes one, connected a moment ago to a recorder that says who it is and holds the
    /// first file of the guide asked of it (`HoldingAFile`), with a cache in hand that the connect has put that
    /// recorder down as the owner of, and an earlier failure's line left. `wakeable` has a MAC known for the
    /// recorder, so that a connect which finds it silent wakes it and then looks for it elsewhere. What the
    /// recorder still holds as the test is torn down is let go then.
    private func holdingAFile(wakeable: Bool = false) async throws
        -> (LinkWorld, RecorderDriver, DeviceLink, HoldingAFile) {
        let world = LinkWorld()
        let recorder = try HoldingAFile(udn: DeviceLinkTests.udn)
        world.devices[Stub.host] = recorder
        world.cache = try temporaryStore()
        let driver = RecorderDriver(wakingLimit: 0.05, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: wakeable ? DeviceLinkTests.mac : nil),
                              driver: driver, environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        expectEqual(try await world.cache?.owner(), DeviceLinkTests.udn, "the cache was meant to be this recorder's")
        world.problem = Self.left
        Self.links.append(link)
        // The guide's turn is the whole process's: a file, or an ask of who answers, left held by a test that
        // failed part-way would keep its refresh in the turn, and every later refresh waiting.
        addTeardownBlock {
            await recorder.letTheAskGo()
            await recorder.letGo(with: .success(HTTPResponse(statusCode: 500)))
        }
        return (world, driver, link, recorder)
    }

    /// A link as `playing` makes one, to a recorder that can be woken: a MAC is known for it, and a check that
    /// meets silence wakes it, asking every hundredth of a second and giving up after `limit` seconds. With a
    /// cache in hand and an earlier failure's line left; the recorder has put down nothing yet.
    private func wakeable(givingUpAfter limit: TimeInterval) async throws
        -> (LinkWorld, RecorderDriver, DeviceLink, PlayingRecorder) {
        let world = LinkWorld()
        let recorder = try PlayingRecorder([:], udn: DeviceLinkTests.udn)
        world.devices[Stub.host] = recorder
        world.cache = try temporaryStore()
        let driver = RecorderDriver(wakingLimit: limit, wakingInterval: .milliseconds(10), busyRetryDelay: 0...0)
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: DeviceLinkTests.mac), driver: driver,
                              environment: world.environment)
        link.owner = world
        await link.connect()
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        await recorder.forget()
        world.problem = Self.left
        Self.links.append(link)
        return (world, driver, link, recorder)
    }

    /// The guide's one turn, taken by a refresh of the test's own: on a client and into a cache of its own, its
    /// first file held at a recorder of its own (`HoldingAFile`) until the test gives the turn back
    /// (`TurnHeld.giveBack`). The turn is the whole process's, so the file is let go as the test is torn down
    /// as well: left held by a test that failed part-way, it would keep every later refresh waiting.
    private func holdingTheTurn() async throws -> TurnHeld {
        let recorder = try HoldingAFile(udn: DeviceLinkTests.udn)
        let client = RecorderClient(host: Stub.host, transport: recorder, streamPort: 60151, busyRetryDelay: 0...0)
        let store = try temporaryStore()
        addTeardownBlock { await recorder.letGo(with: .success(HTTPResponse(statusCode: 500))) }
        let refresh = Task { await GuideRefresh.run(client: client, store: store) }
        guard await eventually({ await recorder.isHolding }) else {
            XCTFail("the refresh that was to have the turn never asked for its first file")
            throw NothingHeld()
        }
        return TurnHeld(recorder: recorder, refresh: refresh)
    }

    /// Waits, a bounded while, for a refresh asked for on `world`'s link to have put its line up, which it
    /// does before it waits its turn: a counted loop of turns, and a failure, thrown on, when it has not by
    /// then.
    private static func whenWaitingUnderItsLine(_ world: LinkWorld) async throws {
        await eventually { world.line == RecorderDriver.guideLine }
        guard world.line == RecorderDriver.guideLine else {
            XCTFail("the refresh that was to wait its turn never put its line up")
            throw NothingHeld()
        }
    }

    /// The types whose guide `recorder` was asked for, in the order it was asked.
    private static func guideFiles(asked recorder: StubTransport) async -> [String] {
        await recorder.requests.compactMap { request in
            Codes.epgFiles.first { $0.value == request.url.lastPathComponent }?.key
        }
    }
}

/// The guide's one turn as a refresh of a test's own has it, its first file held at a recorder of its own
/// (`holdingTheTurn`).
private struct TurnHeld {
    let recorder: HoldingAFile
    let refresh: Task<GuideRefresh.Outcome, Never>

    /// Lets the file held go, answered as one not built, and waits for that refresh to end: the turn is then
    /// whoever's waited for it.
    func giveBack() async {
        await recorder.letGo(with: .success(HTTPResponse(statusCode: 500)))
        _ = await refresh.value
    }
}

/// A recorder that says who it is as the vectors' recorder does, and holds the first file of the guide it is
/// asked for until the test lets it go, with what that file then gets: an answer, or nothing at all. Every file
/// after it, and everything else it is asked, gets a 500, as from a recorder that has not built its files. It
/// puts down the guide's files it was asked for, by name, and counts how often it was asked who it is; it can
/// be told to be busy with somebody else when asked that, for so many asks or from then on, or to say nothing
/// to it from then on, as a recorder that is no longer at the address; and to hold the next ask of who it is
/// until that is let go, which then gets whatever it would get.
private actor HoldingAFile: HTTPTransport {
    private let description: String
    private var holds = true
    private var held: CheckedContinuation<Result<HTTPResponse, TransportError>, Never>?
    private(set) var files: [String] = []
    private(set) var asksOfWhoItIs = 0
    private var busyFor = 0
    private var saysWhoItIs = true
    private var holdsTheNextAsk = false
    private var heldAsk: CheckedContinuation<Void, Never>?

    init(udn: String) throws {
        description = try Vectors.descriptionXML(udn: udn)
    }

    /// Whether the file is being held now.
    var isHolding: Bool { held != nil }

    /// The file held gets `answer` now.
    func letGo(with answer: Result<HTTPResponse, TransportError>) {
        held?.resume(returning: answer)
        held = nil
    }

    /// Busy with somebody else to the next `times` asks of who it is, a 503 to each: from now on, unless told
    /// how many.
    func beBusyWhenAskedWhoItIs(times: Int = .max) {
        busyFor = times
    }

    /// Says nothing from now on when asked who it is. The file held stays held.
    func sayNothingOfWhoItIs() {
        saysWhoItIs = false
    }

    /// The next ask of who it is gets no answer until `letTheAskGo`.
    func holdTheNextAskOfWhoItIs() {
        holdsTheNextAsk = true
    }

    /// Whether an ask of who it is is being held now.
    var isHoldingAnAsk: Bool { heldAsk != nil }

    func letTheAskGo() {
        holdsTheNextAsk = false
        heldAsk?.resume()
        heldAsk = nil
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let name = request.url.lastPathComponent
        if name == "description.xml" {
            asksOfWhoItIs += 1
            if holdsTheNextAsk {
                holdsTheNextAsk = false
                await withCheckedContinuation { heldAsk = $0 }
            }
            guard saysWhoItIs else { throw TransportError.transport("timed out") }
            guard busyFor == 0 else {
                busyFor -= 1
                return HTTPResponse(statusCode: 503)
            }
            return HTTPResponse(statusCode: 200, body: Data(description.utf8))
        }
        guard Codes.epgFiles.values.contains(name) || Codes.logoFiles.values.contains(name) else {
            return HTTPResponse(statusCode: 500)
        }
        files.append(name)
        guard holds else { return HTTPResponse(statusCode: 500) }
        holds = false
        return try await withCheckedContinuation { held = $0 }.get()
    }
}
