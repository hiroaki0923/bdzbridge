import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// The guide's refresh at the funnel: what a guide asked for by hand hands back for its screen to say, which files it
/// asks for and of which client, and that a connect's refresh waits its turn behind another refresh and is made sure
/// of once the turn has come.
@MainActor
final class GuideRefreshGateTests: FunnelGateBench {
    /// A guide asked for by hand passes over a type the recorder has no file for -- it answers 500 until it has
    /// built its files again -- fetches the rest, keeps the recorder and says a line for the types that failed,
    /// on the line of what went wrong and in what it hands back for its screen to say.
    /// The task that asked being cancelled does not stop it before a file: the guide is the app's rather than a
    /// screen's, and a pull-down's task goes with its screen. Silence stops it there, loses the recorder and
    /// says the read's sentence alone on the line; what it hands back says the type that failed before the
    /// silence and then the silence. The count of downloads comes back to nought either way.
    ///
    /// Whatever comes to fetch the guide's types in turn has to say so by name if it lets the cancellation
    /// through.
    func testAGuideAskedForByHandPassesOverWhatFailsAndStopsAtSilence() async throws {
        let (_, recorder, model) = try await connectedHome(guide: false)
        func missing(_ file: String) -> String { RecorderError.guideFileMissing(name: file, status: 500).explanation }

        var before = await recorder.asked
        await recorder.answer(Kind.guide[0], with: .status(500))
        await recorder.answer(Kind.guide[1], with: .status(500))
        await recorder.hold(only: Kind.guide[0])
        addTeardownBlock { await recorder.letGo() }
        let asking = Task { await refreshTheGuideByHand(model) }
        try await until("the guide was never asked for") { await recorder.asked(Kind.guide[0], since: before) == 1 }
        XCTAssertEqual(model.guideDownloads, 1)
        asking.cancel()
        await recorder.letGo()
        expectTrue(await asking.value, "a refresh that passed two types over was said not to have gone through")
        for file in Kind.guide { expectEqual(await recorder.asked(file, since: before), 1, file) }
        XCTAssertEqual(model.problem(for: .recorder), "地上デジタル、BS の番組表：\(missing(Kind.guide[0]))")
        XCTAssertEqual(whyNotJustNow(model), model.problem(for: .recorder),
                       "what was handed back does not say what the line says")
        XCTAssertTrue(model.connected, "a file the recorder has not built was taken for the recorder going")
        XCTAssertEqual(model.guideDownloads, 0)
        XCTAssertNil(model.busy)

        before = await recorder.asked
        await recorder.answer(Kind.guide[0], with: .status(500))
        await recorder.goQuiet(on: Kind.guide[2])
        expectFalse(await refreshTheGuideByHand(model), "a refresh that silence stopped was said to have gone through")
        for file in Kind.guide.prefix(3) { expectEqual(await recorder.asked(file, since: before), 1, file) }
        expectEqual(await recorder.asked(Kind.guide[3], since: before), 0, "a silent recorder was asked for more")
        XCTAssertTrue(model.gaveUp)
        XCTAssertEqual(model.problem(for: .recorder), Said.noAnswer, "the type that failed was said over the silence")
        XCTAssertEqual(whyNotJustNow(model), "地上デジタルの番組表：\(missing(Kind.guide[0]))\n\(Said.noAnswer)",
                       "what was handed back does not say the type that failed before the silence, and the silence")
        XCTAssertEqual(model.guideDownloads, 0)
    }

    /// BS4K left chosen on a cache with none of it, as a recorder without 4K tuners has: nothing offers the way
    /// back, so the guide goes back to terrestrial as it is next read. A type on offer stays chosen.
    func testA4KTypeLeftChosenOnACacheWithNoneOfItGoesBackToTerrestrial() async throws {
        let (_, _, model) = try await connectedHome()
        model.broadcasting = "bs"
        await model.reloadFromCache()
        XCTAssertEqual(model.broadcasting, "bs")

        model.broadcasting = "bs4k"
        await model.reloadFromCache()
        XCTAssertEqual(model.broadcasting, "td")
    }

    /// What 番組表を更新 came to is handed back to the screen it was pressed on, which says it in an alert. The
    /// guide's tab shows the line of what went wrong only where it has no guide to show: over a guide, a type
    /// that failed was said where nobody reads it, and the press seemed to do nothing.
    ///
    /// Over a guide on screen, with two types the recorder has not built: the refresh went through, and what it
    /// hands back to say is one line for the two, what the line of what went wrong holds; the guide on screen
    /// stays. Pressed again with every type answered for, it went through and has nothing to say.
    ///
    /// Pressed while the recorder is being made sure of, by a check that then meets silence: nothing is asked
    /// for, it did not go through, and what it hands back to say is what that check left on the line, that the
    /// recorder did not answer. What is said after a check's no is whatever stands on that line once the check
    /// has ended, and that the app is not connected where nothing does: the rest of that is held in the package
    /// (`RecorderGuideDriverTests`), the bench's recorder having no other way to end a check than this one.
    func testWhatAGuideAskedForByHandCameToIsHandedBackForItsScreenToSay() async throws {
        let (_, recorder, model) = try await connectedHome()
        func missing(_ file: String) -> String { RecorderError.guideFileMissing(name: file, status: 500).explanation }
        let shown = model.counts[model.broadcasting]?.programs ?? 0
        XCTAssertGreaterThan(shown, 0, "a guide was meant to be on screen")

        let before = await recorder.asked
        await recorder.answer(Kind.guide[0], with: .status(500))
        await recorder.answer(Kind.guide[1], with: .status(500))
        expectTrue(await refreshTheGuideByHand(model), "a refresh that passed two types over did not go through")
        let lines = "地上デジタル、BS の番組表：\(missing(Kind.guide[0]))"
        XCTAssertEqual(whyNotJustNow(model), lines, "what was handed back does not say the two types that failed")
        XCTAssertEqual(model.problem(for: .recorder), lines)
        for file in Kind.guide { expectEqual(await recorder.asked(file, since: before), 1, file) }
        XCTAssertEqual(model.counts[model.broadcasting]?.programs, shown,
                       "the guide on screen went with a type that failed")

        expectTrue(await refreshTheGuideByHand(model))
        XCTAssertNil(whyNotJustNow(model), "a refresh that went through with nothing failed had something to say")
        XCTAssertNil(model.problem(for: .recorder))

        leaveALine(on: model)
        let count = await recorder.heard.count
        let (there, went) = try await duringACheck(by: model, of: recorder, endingIn: .silence, "the guide",
                                                   waitingFor: { model.busy == RecorderDriver.guideLine }) {
            await refreshTheGuideByHand(model)
        }
        XCTAssertFalse(there)
        XCTAssertFalse(went, "a refresh turned away by its check was said to have gone through")
        expectEqual(await recorder.heard(since: count), [Kind.description], "a file was asked for")
        XCTAssertEqual(model.problem(for: .recorder), Said.noAnswer)
        XCTAssertEqual(whyNotJustNow(model), Said.noAnswer, "what was handed back does not say what the check left")
    }

    /// A reconnect the recorder answered busy with somebody else leaves the app connected from the attach before,
    /// beside a client that has not heard which recorder answers it: nothing can be written to the recorder, the
    /// guide's buttons are live, and no 再接続 is offered. 番組表を更新 pressed then is the reader asking for it
    /// to be tried again, as a list pulled down is. It connects first, on a client of its own that asks once who
    /// answers, and the guide is fetched from a recorder that has said which it is, into the cache that is
    /// its own, and is on screen. A recording's and a condition's writes are turned away there and connect for
    /// nothing (`testAWriteIsNotSentOnAClientThatHasNotHeardWhichRecorderAnswersIt`).
    ///
    /// Each file is asked for once, whoever asks for it. A connect that goes through starts the refresh of what
    /// the cache says is behind as it hands back, and the press asks only for the types not answered for since
    /// it began: the two wait their turns, and whichever comes second goes by the cache's marks then. With
    /// every type's mark two days old, whichever comes first fetches all four and the other none. With the
    /// marks fresh and older than the press -- at the recorder's last rebuild, to the second -- the connect
    /// starts no refresh and the press fetches all four. Either way the eight files, each type's guide and its
    /// logos, are asked for once each.
    ///
    /// A type the recorder could not give has no mark, and is asked for once more by whichever comes second:
    /// with none of the four files built, each is asked for twice, the press went through, and what it says is
    /// one line for the four, what the line of what went wrong holds.
    ///
    /// With the recorder busy still as the press connects, the connect comes to no recorder that can be asked:
    /// nothing is fetched, the app stays connected from the attach before, and the press says what the connect
    /// heard, which the line of what went wrong holds, as after a check that said no. It does not say that the
    /// app is not connected, with no 再接続 on offer.
    ///
    /// And where another recorder answers the press's connect, it is taken up, and its guide is fetched by the
    /// refresh that connect starts, as any that takes a recorder up does, each file once. The press fetches
    /// nothing after it, and says that another recorder answered.
    ///
    /// The marks are the test's own. Those at the last rebuild are read as fresh unless the recorder's hour of
    /// rebuilding passes between their writing and the press.
    func testAGuideAskedForByHandConnectsFirstWhereTheRecorderHasNotSaidWhichItIsAndAsksForEachFileOnce()
        async throws {
        let guide = try Vectors.data("epg-sample.dat")
        /// At home, every type marked as answered for at `marks`, and then a reconnect the recorder answers busy.
        func afterABusyReconnect(marks: Date) async throws -> (bench: Bench, recorder: NamedRecorder, model: AppModel) {
            let (bench, recorder, model) = try await connectedHome(guide: false)
            let cache = try GuideStore(path: bench.guidePath)
            for type in GuideRefresh.broadcastingTypes { try await cache.noteNoGuide(broadcasting: type, at: marks) }
            await recorder.busyAtTheDoor()
            let made = bench.clientsMade
            await model.connect()
            XCTAssertEqual(bench.clientsMade, made + 1, "the reconnect was meant to make a client of its own")
            XCTAssertTrue(model.connected, "the attach before was meant to stand")
            return (bench, recorder, model)
        }
        func files(_ recorder: NamedRecorder, since count: Int) async -> [String] {
            await recorder.heard(since: count).filter { (Kind.guide + Ask.logos).contains($0) }
        }

        let behind = Date().addingTimeInterval(-2 * 86_400)
        for row in [(marks: behind, name: "marks two days old"),
                    (marks: GuideRefresh.lastRebuild(), name: "marks of the last rebuild")] {
            let (bench, recorder, model) = try await afterABusyReconnect(marks: row.marks)
            await recorder.comeFree()
            for file in Kind.guide { await recorder.answer(file, with: .body(guide)) }
            let made = bench.clientsMade
            let before = await recorder.asked
            let count = await recorder.heard.count

            expectTrue(await refreshTheGuideByHand(model), "\(row.name): \(whyNotJustNow(model) ?? "nothing said")")
            try await until("\(row.name): the refresh the press's connect started never ended") {
                !isConnecting(model) && model.guideDownloads == 0
            }

            XCTAssertNil(whyNotJustNow(model), row.name)
            XCTAssertNil(model.problem(for: .recorder), row.name)
            XCTAssertEqual(bench.clientsMade, made + 1, "\(row.name): the press was meant to connect, once")
            expectEqual(await recorder.asked(Kind.description, since: before), 1,
                        "\(row.name): who answers was meant to be asked once, by the press's connect")
            for file in Kind.guide + Ask.logos {
                expectEqual(await recorder.asked(file, since: before), 1, "\(file), \(row.name)")
            }
            expectEqual(await recorder.heard(since: count).first, Kind.description,
                        "\(row.name): something was asked before the recorder had said which it is")
            let cache = try GuideStore(path: bench.guidePath)
            expectEqual(try await cache.owner(), NamedRecorder.udn(1))
            for type in GuideRefresh.broadcastingTypes {
                expectTrue(try await cache.counts()[type]?.programs ?? 0 > 0,
                           "\(type) is not in the cache, \(row.name)")
            }
            XCTAssertGreaterThan(model.counts["td"]?.programs ?? 0, 0, "what was fetched is not on screen")
            XCTAssertFalse(model.guideIsStale, row.name)
            XCTAssertEqual(model.guideDownloads, 0, row.name)
            XCTAssertNil(model.busy, row.name)
        }

        // None of the four files built, for the press's connect or for the press.
        let (_, unbuilt, home) = try await afterABusyReconnect(marks: behind)
        await unbuilt.comeFree()
        for file in Kind.guide { await unbuilt.answer(file, with: .status(500), times: 2) }
        let asked = await unbuilt.asked
        expectTrue(await refreshTheGuideByHand(home), "a press that passed every type over did not go through")
        try await until("the refresh the press's connect started never ended") {
            !isConnecting(home) && home.guideDownloads == 0
        }
        for file in Kind.guide {
            expectEqual(await unbuilt.asked(file, since: asked), 2,
                        "\(file): once by the press and once by the refresh its connect started")
        }
        let lines = RecorderError.guideFileMissing(name: Kind.guide[0], status: 500).explanation
        XCTAssertEqual(whyNotJustNow(home), lines, "the press does not say the types its connect could not fetch")
        XCTAssertEqual(home.problem(for: .recorder), lines)
        XCTAssertEqual(home.guideDownloads, 0)

        // Busy with somebody else still as the press connects.
        let (bench, recorder, model) = try await afterABusyReconnect(marks: behind)
        var made = bench.clientsMade
        var count = await recorder.heard.count
        expectFalse(await refreshTheGuideByHand(model), "a press whose connect was answered busy went through")
        XCTAssertEqual(bench.clientsMade, made + 1, "the press was meant to connect")
        expectEqual(await files(recorder, since: count), [],
                    "a file was asked of a recorder that has not said which it is")
        XCTAssertEqual(whyNotJustNow(model), Said.busy(Kind.description),
                       "the press does not say what its connect left on the line")
        XCTAssertEqual(model.problem(for: .recorder), Said.busy(Kind.description))
        XCTAssertTrue(model.connected, "the attach before was meant to stand")
        XCTAssertEqual(model.guideDownloads, 0)
        XCTAssertNil(model.busy)

        // And another recorder at the address by the time the press connects.
        await recorder.become(2)
        await recorder.comeFree()
        made = bench.clientsMade
        count = await recorder.heard.count
        expectFalse(await refreshTheGuideByHand(model), "a press that took another recorder up went through")
        try await until("the newcomer's refresh never ended") { !isConnecting(model) && model.guideDownloads == 0 }
        XCTAssertEqual(model.info?.udn, NamedRecorder.udn(2), model.problem(for: .recorder) ?? "no reason given")
        XCTAssertEqual(whyNotJustNow(model), Said.anotherAnswered)
        XCTAssertEqual(bench.clientsMade, made + 1, "the press was meant to connect, once")
        expectEqual(await files(recorder, since: count), Kind.guide,
                    "the newcomer's guide was meant to be fetched once, by the refresh its connect started")
        XCTAssertEqual(model.guideDownloads, 0)
        XCTAssertNil(model.busy)
    }

    /// What a refresh puts on the screens, and when. A type is on screen as soon as it is stored, before the next
    /// type has answered: the first run does not wait for BS, CS and BS4K behind the terrestrial programmes it
    /// opens on. And a type stored before the recorder fell silent over its logos, which nothing reports as
    /// stored, is on screen once the refresh has ended, by the read of the cache that ends every refresh however
    /// it went.
    func testATypeOfTheGuideIsOnScreenAsSoonAsItIsStoredAndOneStoredBeforeSilenceOnceTheRefreshEnds() async throws {
        let (_, recorder, model) = try await connectedHome(guide: false)
        let guide = try Vectors.data("epg-sample.dat")
        XCTAssertEqual(model.counts["td"]?.programs, 0, "the cache was meant to hold no programme")
        XCTAssertTrue(model.channels.isEmpty, "the cache was meant to hold no station")

        let before = await recorder.asked
        await recorder.answer(Kind.guide[0], with: .body(guide))
        await recorder.hold(only: Kind.guide[1])
        addTeardownBlock { await recorder.letGo() }
        let asking = Task { await refreshTheGuideByHand(model) }
        try await until("the second type was never asked for") {
            await recorder.asked(Kind.guide[1], since: before) == 1
        }
        XCTAssertGreaterThan(model.counts["td"]?.programs ?? 0, 0,
                             "the first type was stored and is not on screen while the second is out")
        XCTAssertFalse(model.channels.isEmpty, "the stations of the type on screen are not shown")
        XCTAssertEqual(model.counts["bs"]?.programs, 0)

        // The second type comes with a guide, and the recorder says nothing when asked for its logos.
        await recorder.answer(Kind.guide[1], with: .body(guide))
        await recorder.goQuiet(on: Ask.logos[1])
        await recorder.letGo()
        _ = await asking.value
        XCTAssertTrue(model.gaveUp, "the recorder was meant to have fallen silent over the logos")
        XCTAssertEqual(model.problem(for: .recorder), Said.noAnswer)
        expectEqual(await recorder.asked(Kind.guide[2], since: before), 0, "a silent recorder was asked for more")
        XCTAssertGreaterThan(model.counts["bs"]?.programs ?? 0, 0,
                             "a type stored before the silence is not on screen once the refresh has ended")
        XCTAssertEqual(model.guideDownloads, 0)
    }

    /// Which types a connect fetches is judged by what the cache holds as the connect asks, not by what the model
    /// read from it last: the overnight run writes the cache through a connection of its own, in this very
    /// process when the app was kept alive behind it. A type marked there as answered for, after the model read
    /// its marks, is not fetched, and its mark is on screen; a type whose mark there is behind the recorder's
    /// last rebuild, though the model holds a newer one, is fetched, and alone.
    ///
    /// The marks are the test's own, a day ahead of now and two days back: the hour the recorder rebuilds its
    /// files at cannot fall between a mark and the look at it.
    func testAConnectFetchesTheTypesTheCacheSaysAreBehindAndNoOther() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let cache = try GuideStore(path: bench.guidePath)
        let ahead = Date().addingTimeInterval(86_400), behind = Date().addingTimeInterval(-2 * 86_400)
        for type in GuideRefresh.broadcastingTypes {
            try await cache.noteNoGuide(broadcasting: type, at: type == "cs" ? behind : ahead)
        }
        let recorder = NamedRecorder(1)
        // The one type behind is asked for at the first connect and not had, so the model goes on holding it
        // as behind.
        await recorder.answer(Kind.guide[2], with: .status(500))
        let model = bench.model(recorders: [Bench.host: recorder])
        await model.start()
        try await untilConnected(model)
        func files(since count: Int) async -> [String] {
            await recorder.heard(since: count).filter { Kind.guide.contains($0) }
        }
        expectEqual(await files(since: 0), [Kind.guide[2]], "the first connect was meant to ask for the one type")
        XCTAssertEqual(model.staleBroadcastingTypes, ["cs"], "the model was meant to hold the type as behind")

        // Marked through another connection as answered for, as the overnight run marks it.
        try await cache.noteNoGuide(broadcasting: "cs", at: ahead)
        var count = await recorder.heard.count
        await reconnect(model)
        expectEqual(await files(since: count), [], "a type the cache says was answered for was fetched")
        XCTAssertEqual(model.counts["cs"]?.checked, RecorderTime.format(ahead),
                       "what another connection wrote to the cache is not on screen")
        XCTAssertFalse(model.guideIsStale)

        // And one behind in the cache alone: the model read a mark a day ahead for it at the connect before.
        try await cache.noteNoGuide(broadcasting: "bs", at: behind)
        count = await recorder.heard.count
        await reconnect(model)
        expectEqual(await files(since: count), [Kind.guide[1]],
                    "the one type the cache says is behind was to be fetched, and no other")
    }

    /// One refresh of the guide at a time, whoever asks. The screens and the overnight run each have a client
    /// and a connection to the cache of their own, and a client's queue keeps apart only what is asked of that
    /// client: asked together, the two would ask the recorder for the same files at once. Here every type is
    /// behind, by marks two days old, and a refresh as the night makes one is out, its first file held, when a
    /// connect is made. The connect reads its lists and comes back: the guide is on its way meanwhile, as the
    /// guide's tab says on a first run, and the refresh it starts is counted as out and waits its turn under its
    /// line, asking for no file beside the one that is out. A second connect asked for meanwhile asks nothing.
    /// Let go, the night's refresh fetches its four types; and the connect's, its turn come, fetches what is
    /// still behind by the cache's marks then, which is nothing. Each file was asked for once, where each would
    /// have been asked for twice. Then the second connect, held off while the refresh was out, is made (in the
    /// first row only).
    ///
    /// A refresh that has asked the recorder for nothing leaves the line of what went wrong as it stands. In
    /// the second row the connect's read of the reservations, which comes before its guide, is answered busy
    /// with somebody else through its tries, and has said so on the line; the connect's refresh then waits its
    /// turn and finds nothing left to fetch, and the line is as the read left it, over reservations that were
    /// not read.
    ///
    /// The night's marks are of this moment. They are read as fresh unless the recorder's hour of rebuilding
    /// passes between their writing and the connect's look at them.
    func testAConnectMadeWhileAnotherRefreshIsOutWaitsItsTurnAndFetchesOnlyWhatIsStillBehind() async throws {
        for readIsAnsweredBusy in [false, true] {
            let row = readIsAnsweredBusy ? "the connect's read answered busy" : "the connect's read answered"
            let (bench, recorder, model) = try await connectedHome(guide: false)
            let cache = try GuideStore(path: bench.guidePath)
            let behind = Date().addingTimeInterval(-2 * 86_400)
            for type in GuideRefresh.broadcastingTypes { try await cache.noteNoGuide(broadcasting: type, at: behind) }
            // On screen too, as a launch reads them, so that the guide is behind before the connect looks.
            await model.reloadFromCache()
            XCTAssertTrue(model.guideIsStale, "the cache was meant to say that every type is behind")
            let night = aClient(of: recorder)
            let before = await recorder.asked
            await recorder.holdTheNext(Kind.guide[0])
            addTeardownBlock { await recorder.letGo() }
            let out = Task { await GuideRefresh.run(client: night, store: cache) }
            try await until("the night's guide was never asked for") {
                await recorder.asked(Kind.guide[0], since: before) == 1
            }

            if readIsAnsweredBusy {
                await recorder.beBusy(with: Kind.reservations)
            } else {
                await recorder.hold(only: Kind.reservations)
            }
            // What stands as the connect ends, before the refresh it started has had a turn of its own.
            let connecting = Task { () -> (connecting: Bool, onItsWay: Bool, run: Bool, choice: Bool) in
                await model.connect()
                return (model.connecting, model.guideOnItsWay, model.canStartARun, model.canChangeRecorder)
            }
            if !readIsAnsweredBusy {
                try await until("the connect never read the reservations") {
                    await recorder.asked(Kind.reservations, since: before) == 1
                }
                XCTAssertTrue(model.guideOnItsWay, "the guide is not said to be on its way while the connect reads")
                XCTAssertEqual(model.guideDownloads, 0)
                await recorder.letTheFirstGo(of: Kind.reservations)
            }
            let back = try await within(20, "\(row): the connect waited for its refresh") { await connecting.value }
            XCTAssertFalse(back.connecting, row)
            XCTAssertTrue(back.onItsWay, "\(row): the guide is not said to be on its way as the connect ends")
            XCTAssertFalse(back.run, "\(row): a run could be started as the connect ended")
            XCTAssertFalse(back.choice, "\(row): the recorder could be changed as the connect ended")
            XCTAssertTrue(model.guideIsStale, "the cache was meant to say that every type is behind")
            try await until("\(row): the connect's refresh was never asked for") {
                model.guideDownloads == 1 && model.busy == RecorderDriver.guideLine
            }
            XCTAssertTrue(model.guideOnItsWay, row)
            // A second connect meanwhile asks nothing, and is made once the refresh has ended. Not in the row
            // whose read was answered busy: made, it would read the reservations again and clear the line, which
            // is what that row looks at.
            let asked = await recorder.asked(Kind.description, since: before)
            if !readIsAnsweredBusy {
                try await within(10, "\(row): a second connect waited for the refresh") { await model.connect() }
                expectEqual(await recorder.asked(Kind.description, since: before), asked,
                            "\(row): a second connect was made beside the connect's refresh")
            }

            await recorder.letGo()
            let fetched = try await within(10, "the night's refresh never ended") { await out.value }
            try await until("\(row): the connect's refresh never ended") {
                model.guideDownloads == 0 && !model.recorderHost.refreshesTheGuideAfterAConnect
            }
            try await until("\(row): the connect held off was never made once the refresh had ended") {
                await recorder.asked(Kind.description, since: before) == asked + (readIsAnsweredBusy ? 0 : 1)
                    && !isConnecting(model) && model.busy == nil
            }

            XCTAssertEqual(fetched.answered, GuideRefresh.broadcastingTypes, "the night's refresh did not end as asked")
            for file in Kind.guide {
                expectEqual(await recorder.asked(file, since: before), 1,
                            "\(row): \(file) was asked for by the connect as well, or beside the refresh that was out")
            }
            XCTAssertFalse(model.guideIsStale, "what the night fetched is not on screen")
            XCTAssertEqual(model.problem(for: .recorder), readIsAnsweredBusy ? Said.busy(Kind.reservations) : nil,
                           "\(row): a refresh that asked for nothing wrote on the line, or cleared it")
            XCTAssertEqual(model.guideDownloads, 0)
            XCTAssertNil(model.busy)
        }
    }

    /// The refresh a connect started is made sure of once its turn has come, as any refresh is, and not as part
    /// of the connect, whose checks pass without asking: here a check made while the refresh waits its turn hears
    /// the recorder busy with somebody else, and once the recorder is free and the night's refresh is let go,
    /// the connect's refresh asks who answers before it asks for the one type the night could not fetch.
    func testAConnectsRefreshIsMadeSureOfOnceItsTurnHasComeAsAnyRefreshIs() async throws {
        let (bench, recorder, model) = try await connectedHome(guide: false)
        let cache = try GuideStore(path: bench.guidePath)
        // Behind whatever the hour: marks from years ago.
        let behind = Date(timeIntervalSince1970: 1_700_000_000)
        for type in GuideRefresh.broadcastingTypes { try await cache.noteNoGuide(broadcasting: type, at: behind) }
        let night = aClient(of: recorder)
        let before = await recorder.asked
        await recorder.answer(Kind.guide[1], with: .status(500))
        await recorder.holdTheNext(Kind.guide[0])
        addTeardownBlock { await recorder.letGo() }
        let out = Task { await GuideRefresh.run(client: night, store: cache) }
        try await until("the night's guide was never asked for") {
            await recorder.asked(Kind.guide[0], since: before) == 1
        }
        let connecting = Task { await model.connect() }
        try await until("the connect's refresh was never asked for") { model.guideDownloads == 1 }

        await recorder.busyAtTheDoor()
        expectTrue(await makeSure(model), "a recorder that answered busy was taken for gone")
        await recorder.comeFree()
        let heard = await recorder.heard.count
        await recorder.letGo()
        let fetched = try await within(10, "the night's refresh never ended") { await out.value }
        XCTAssertFalse(fetched.answered.contains("bs"), "the night was meant to be turned away for one type")
        try await within(10, "the connect never ended") { await connecting.value }
        try await until("the connect's refresh never ended") { !isConnecting(model) && model.busy == nil }

        let since = await recorder.heard(since: heard).filter { $0 == Kind.description || Kind.guide.contains($0) }
        // The night's ask for that type, answered with a fault after `heard` was noted, and the connect's after it.
        XCTAssertEqual(since.filter { $0 == Kind.guide[1] }.count, 2,
                       "the connect's refresh did not fetch the type the night could not: \(since)")
        let fileOfTheConnect = since.lastIndex(of: Kind.guide[1])
        XCTAssertTrue(since.prefix(upTo: fileOfTheConnect ?? 0).contains(Kind.description),
                      "the connect's refresh asked for its file without asking who answers first: \(since)")
        XCTAssertFalse(model.guideIsStale, model.problem(for: .recorder) ?? "no reason given")
    }

    /// A connect's refresh holds a second connect off only while the recorder it was for is in play. Here it
    /// waits its turn behind the night's refresh when a check hears another recorder at the address: the connect
    /// that takes the newcomer up is made at once, and not kept waiting behind a refresh of the recorder let go
    /// of, which is still waiting its turn.
    func testAConnectsRefreshDoesNotHoldOffTheConnectThatTakesANewcomerUp() async throws {
        let (bench, recorder, model) = try await connectedHome(guide: false)
        let cache = try GuideStore(path: bench.guidePath)
        // Behind whatever the hour: marks from years ago.
        let behind = Date(timeIntervalSince1970: 1_700_000_000)
        for type in GuideRefresh.broadcastingTypes { try await cache.noteNoGuide(broadcasting: type, at: behind) }
        let night = aClient(of: recorder)
        let before = await recorder.asked
        await recorder.holdTheNext(Kind.guide[0])
        addTeardownBlock { await recorder.letGo() }
        let out = Task { await GuideRefresh.run(client: night, store: cache) }
        try await until("the night's guide was never asked for") {
            await recorder.asked(Kind.guide[0], since: before) == 1
        }
        try await within(20, "the connect waited for its refresh") { await model.connect() }
        try await until("the connect's refresh was never asked for") { model.guideDownloads == 1 }

        await recorder.become(2)
        expectFalse(await makeSure(model), "the check was meant to hear another recorder")
        XCTAssertEqual(model.problem(for: .recorder), Said.anotherAnswered)
        try await until("the newcomer was not taken up while the refresh of the last recorder was out") {
            model.info?.udn == NamedRecorder.udn(2)
        }
        expectEqual(await recorder.asked(Kind.guide[0], since: before), 1,
                    "the night's file was meant to be held still")

        await recorder.letGo()
        _ = try await within(10, "the night's refresh never ended") { await out.value }
        try await until("the newcomer's connect never ended", within: 20) { !isConnecting(model) && model.busy == nil }
    }

    /// Only the refresh a connect started last takes its hold on a second connect down as it ends. The turn is
    /// another refresh's, on a recorder and into a cache of the test's own, its first file held, when a connect's
    /// refresh starts and waits behind it, and then a check hears another recorder: the newcomer is taken up, and
    /// its own refresh waits behind the one for the recorder let go of. A connect asked for then is held off. Once
    /// the other refresh is let go, the refresh for the recorder let go of ends first, fetching nothing; the
    /// newcomer's, its first file held, still holds that connect off, which is made once the newcomer's refresh
    /// has ended.
    func testARefreshForARecorderLetGoOfEndingFirstLeavesTheNewcomersHoldInPlace() async throws {
        let (bench, recorder, model) = try await connectedHome(guide: false)
        let cache = try GuideStore(path: bench.guidePath)
        // Behind whatever the hour: marks from years ago.
        let behind = Date(timeIntervalSince1970: 1_700_000_000)
        for type in GuideRefresh.broadcastingTypes { try await cache.noteNoGuide(broadcasting: type, at: behind) }
        let other = NamedRecorder(1)
        let elsewhere = try GuideStore(path: bench.folder.appendingPathComponent("another.sqlite3").path)
        await other.holdTheNext(Kind.guide[0])
        addTeardownBlock { await other.letGo() }
        addTeardownBlock { await recorder.letGo() }
        let out = Task { await GuideRefresh.run(client: aClient(of: other), store: elsewhere) }
        try await until("the other refresh was never asked for") { await other.asked(Kind.guide[0]) == 1 }
        let before = await recorder.asked
        try await within(20, "the connect waited for its refresh") { await model.connect() }
        try await until("the connect's refresh was never asked for") { model.guideDownloads == 1 }

        await recorder.become(2)
        expectFalse(await makeSure(model), "the check was meant to hear another recorder")
        try await until("the newcomer's refresh was never asked for", within: 20) {
            model.info?.udn == NamedRecorder.udn(2) && !model.connecting && model.guideDownloads == 2
        }
        let asked = await recorder.asked(Kind.description, since: before)
        try await within(10, "a second connect waited for the newcomer's refresh") { await model.connect() }
        expectEqual(await recorder.asked(Kind.description, since: before), asked,
                    "a second connect was made beside the newcomer's refresh")

        // The other refresh goes, and the newcomer's own first file is held as it is asked for.
        await recorder.holdTheNext(Kind.guide[0])
        await other.letGo()
        _ = try await within(10, "the other refresh never ended") { await out.value }
        try await until("the refresh for the recorder let go of never ended", within: 20) {
            await recorder.asked(Kind.guide[0], since: before) == 1 && model.guideDownloads == 1
        }
        XCTAssertTrue(model.recorderHost.refreshesTheGuideAfterAConnect,
                      "the refresh for the recorder let go of took the newcomer's hold down as it ended")
        expectEqual(await recorder.asked(Kind.description, since: before), asked,
                    "the connect held off was made beside the newcomer's refresh")

        await recorder.letGo()
        try await until("the connect held off was never made once the newcomer's refresh had ended", within: 20) {
            await recorder.asked(Kind.description, since: before) == asked + 1 && !isConnecting(model)
                && model.busy == nil
        }
        XCTAssertFalse(model.guideIsStale, model.problem(for: .recorder) ?? "no reason given")
    }

    /// A connect whose reads lost the recorder starts no refresh of the guide: the guide is behind, but there is
    /// nothing to fetch it from. Here the connect's read of the reservations meets silence. As the connect ends,
    /// no refresh is out, the guide is not said to be on its way, and nothing of the guide is asked.
    func testAConnectWhoseReadsLostTheRecorderStartsNoRefreshOfTheGuide() async throws {
        let (bench, recorder, model) = try await connectedHome(guide: false)
        let cache = try GuideStore(path: bench.guidePath)
        // Behind whatever the hour: marks from years ago.
        let behind = Date(timeIntervalSince1970: 1_700_000_000)
        for type in GuideRefresh.broadcastingTypes { try await cache.noteNoGuide(broadcasting: type, at: behind) }
        await model.reloadFromCache()
        XCTAssertTrue(model.guideIsStale, "the cache was meant to say that every type is behind")
        let before = await recorder.asked
        await recorder.goQuiet(on: Kind.reservations)
        // What stands as the connect ends, before anything it might have started has had a turn of its own.
        let connecting = Task { () -> (out: Bool, onItsWay: Bool) in
            await model.connect()
            return (model.recorderHost.refreshesTheGuideAfterAConnect, model.guideOnItsWay)
        }
        let back = try await within(20, "the connect never came back") { await connecting.value }
        XCTAssertFalse(model.connected, "the read was meant to lose the recorder")
        XCTAssertFalse(back.out, "a refresh of the guide was started for a recorder lost")
        XCTAssertFalse(back.onItsWay, "the guide was said to be on its way from a recorder lost")
        try await untilIdle(model)
        for file in Kind.guide {
            expectEqual(await recorder.asked(file, since: before), 0, "\(file) was asked of a recorder lost")
        }
    }

    /// The recorder is made sure of once a refresh has its turn, and not before the wait for it, which can be as
    /// long as the refresh in front. Here the turn is another refresh's, on a recorder and into a cache of the
    /// test's own, its first file held. 番組表を更新 is pressed: its line goes up and it waits its turn. Then
    /// something else makes sure of the recorder, and the other refresh is let go, so that the press has its
    /// turn.
    ///
    /// That check hears the recorder busy with somebody else, and the recorder is busy still: the press asks
    /// again who answers, through its tries, and for nothing of the guide, neither the port of its files nor a
    /// file. It did not go through, and says what it heard, on the line and in what it hands back, as a press
    /// made after such a check does. With the recorder free again by the time the turn comes, the press asks
    /// once who answers, hears it, and fetches each file, on a client that looked for their port at the connect.
    ///
    /// That check meets silence, with nothing to wake the recorder with: the recorder is known to be away by
    /// the time the turn comes, and nothing at all is asked of it. The press did not go through, the line is as
    /// that check left it, and the press says what stands there.
    func testAGuideThatWaitedItsTurnIsFetchedOnlyFromARecorderMadeSureOfOnceTheTurnHasCome() async throws {
        for row in ["busy", "busy, and free again", "silent"] {
            let (bench, recorder, model) = try await connectedHome(guide: false)
            let other = NamedRecorder(1)
            let elsewhere = try GuideStore(path: bench.folder.appendingPathComponent("another.sqlite3").path)
            await other.holdTheNext(Kind.guide[0])
            addTeardownBlock { await other.letGo() }
            let out = Task { await GuideRefresh.run(client: aClient(of: other), store: elsewhere) }
            try await until("the other refresh was never asked for") { await other.asked(Kind.guide[0]) == 1 }

            let count = await recorder.heard.count
            let back = Back()
            let pressing = Task {
                let went = await refreshTheGuideByHand(model)
                back.came = true
                return went
            }
            try await until("the press never put its line up") { model.busy == RecorderDriver.guideLine || back.came }
            XCTAssertFalse(back.came, "\(row): the press did not wait for the refresh that was out")
            XCTAssertEqual(model.guideDownloads, 1, row)

            leaveALine(on: model)
            if row == "silent" {
                await recorder.goQuiet(on: Kind.description)
                expectFalse(await makeSure(model), "a recorder that said nothing was taken for one to ask")
            } else {
                await recorder.busyAtTheDoor()
                expectTrue(await makeSure(model), "a recorder that answered busy was taken for gone")
                XCTAssertEqual(model.problem(for: .recorder), lineLeft, "the check that heard busy wrote on the line")
            }
            if row == "busy, and free again" { await recorder.comeFree() }
            XCTAssertFalse(back.came, "\(row): the press did not wait for the refresh that was out")
            await other.letGo()
            _ = await out.value
            let went = await pressing.value

            let heard = await recorder.heard(since: count)
            switch row {
            case "busy":
                XCTAssertFalse(went, "a guide that waited its turn went through after a check that heard busy")
                XCTAssertEqual(heard, Array(repeating: Kind.description, count: 6),
                               "the press was meant to ask again who answers, through its tries, and for no file")
                XCTAssertEqual(model.problem(for: .recorder), Said.busy(Kind.description))
                XCTAssertEqual(whyNotJustNow(model), Said.busy(Kind.description))
                XCTAssertTrue(model.connected, "a recorder that answered busy was given up on")
                await recorder.comeFree()
            case "silent":
                XCTAssertFalse(went, "a guide that waited its turn went through for a recorder known to be away")
                XCTAssertEqual(heard, [Kind.description], "a recorder known to be away was asked once the turn came")
                XCTAssertEqual(model.problem(for: .recorder), Said.noAnswer, "the line is not as the check left it")
                XCTAssertEqual(whyNotJustNow(model), Said.noAnswer, "the press does not say what the check said")
                XCTAssertTrue(model.gaveUp)
            default:
                XCTAssertTrue(went, whyNotJustNow(model) ?? "nothing said")
                XCTAssertEqual(heard, Array(repeating: Kind.description, count: 4) + Kind.guide,
                               "who answers was meant to be asked once more, and then each file once")
                XCTAssertNil(model.problem(for: .recorder), "the guide went through and left the line up")
            }
            XCTAssertEqual(model.guideDownloads, 0, row)
            XCTAssertNil(model.busy, row)
        }
    }

    /// A connect asks for the guide only where the cache says a type is behind. Over marks that are fresh it
    /// asks for none: no line goes up and no refresh is counted as out -- every connect would otherwise flash
    /// 番組表を取得中, and wait for whatever refresh is out. Here one is out, on a recorder and into a cache of
    /// the test's own, its first file held, so that a refresh asked for by the connect would be waiting its
    /// turn, counted and under its line; and the connect ends with none.
    ///
    /// The marks are the test's own, a day ahead of now.
    func testAConnectOverFreshMarksAsksForNoGuideWhateverRefreshIsOut() async throws {
        let (bench, recorder, model) = try await connectedHome()
        let cache = try GuideStore(path: bench.guidePath)
        let ahead = Date().addingTimeInterval(86_400)
        for type in GuideRefresh.broadcastingTypes { try await cache.noteNoGuide(broadcasting: type, at: ahead) }
        let other = NamedRecorder(1)
        let elsewhere = try GuideStore(path: bench.folder.appendingPathComponent("another.sqlite3").path)
        await other.holdTheNext(Kind.guide[0])
        addTeardownBlock { await other.letGo() }
        let out = Task { await GuideRefresh.run(client: aClient(of: other), store: elsewhere) }
        try await until("the other refresh was never asked for") { await other.asked(Kind.guide[0]) == 1 }

        let count = await recorder.heard.count
        let back = Back()
        let connecting = Task {
            await model.connect()
            back.came = true
        }
        try await until("the connect neither ended nor asked for a refresh") { back.came || model.guideDownloads > 0 }
        XCTAssertTrue(back.came, "the connect waits, for a refresh it had no reason to ask for")
        XCTAssertEqual(model.guideDownloads, 0, "a refresh was counted as out over a cache with nothing behind")
        XCTAssertNil(model.busy, "a line is up over a cache with nothing behind")
        XCTAssertTrue(model.connected)
        expectEqual(await recorder.heard(since: count).filter { ([Ask.portOfTheGuide] + Kind.guide).contains($0) }, [],
                    "a file was asked for over a cache with nothing behind")

        await other.letGo()
        _ = await out.value
        await connecting.value
    }
}
