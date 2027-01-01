import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// Fetching the guide a broadcasting type at a time, which the screens and the overnight run share.
final class GuideRefreshTests: XCTestCase {
    /// What is said of the types that failed: one line to a reason, the types it was named once, and none of
    /// them where it was all four, so that a recorder with no files to give says one thing and not four. The
    /// reasons in the order they were first met, and a file's name and its status in neither.
    func testTheTypesThatFailedAreSaidOnceForEachReason() {
        func failed(_ types: [String], _ reason: String) -> [GuideRefresh.Failure] {
            types.map { GuideRefresh.Failure(broadcasting: $0, reason: reason) }
        }
        let notBuilt = RecorderError.guideFileMissing(name: "EPG_TRDEPG_FILE.dat", status: 500).explanation
        XCTAssertEqual(notBuilt, "レコーダーの番組表ファイルがまだできていません。"
                                 + "ふつうは数時間から一晩で作り直され、取得できるようになります。")
        XCTAssertEqual(GuideRefresh.failureLines(failed(GuideRefresh.broadcastingTypes, notBuilt)), [notBuilt])
        XCTAssertEqual(GuideRefresh.failureLines(failed(["td"], notBuilt)), ["地上デジタルの番組表：\(notBuilt)"])
        XCTAssertEqual(GuideRefresh.failureLines(failed(["bs4k"], notBuilt)), ["BS4K の番組表：\(notBuilt)"])
        XCTAssertEqual(GuideRefresh.failureLines(failed(["td", "bs", "cs"], notBuilt)),
                       ["地上デジタル、BS、CS の番組表：\(notBuilt)"])
        XCTAssertEqual(GuideRefresh.failureLines(failed(["bs"], "読めない") + failed(["cs", "td"], notBuilt)
                                                  + failed(["bs4k"], "読めない")),
                       ["BS、BS4K の番組表：読めない", "CS、地上デジタルの番組表：\(notBuilt)"])
        XCTAssertEqual(GuideRefresh.failureLines([]), [])
    }

    private func file(_ vector: String) throws -> Data {
        let expected = try Vectors.load(vector)
        return try Data(contentsOf: Vectors.directory.appendingPathComponent(expected.string("file")))
    }

    /// A recorder serving the sample guide and logos for the types in `serving`, and for the rest what
    /// `otherwise` says. The port is given, so nothing goes looking for it.
    private func recorder(serving: Set<String>,
                          otherwise: @escaping @Sendable (String) throws -> HTTPResponse) throws
        -> (client: RecorderClient, transport: StubTransport) {
        let guide = try file("epg-sample.json")
        let logos = try file("logo-sample.json")
        let transport = StubTransport { request, _ in
            let url = request.url.absoluteString
            for broadcasting in serving {
                if let name = Codes.epgFiles[broadcasting], url.hasSuffix("/" + name) {
                    return HTTPResponse(statusCode: 200, body: guide)
                }
                if let name = Codes.logoFiles[broadcasting], url.hasSuffix("/" + name) {
                    return HTTPResponse(statusCode: 200, body: logos)
                }
            }
            return try otherwise(url)
        }
        return (RecorderClient(host: Stub.host, transport: transport, streamPort: 60151, busyRetryDelay: 0...0),
                transport)
    }

    /// A file the recorder has not built yet answers 500, and used to end the whole refresh there. It is
    /// passed over now, as is a file that cannot be read, and neither is marked as fetched; the types after
    /// them are fetched, and one the recorder has no file for is marked as answered.
    func testATypeThatFailsIsPassedOverAndTheRestAreFetched() async throws {
        let (client, _) = try recorder(serving: ["td"]) { url in
            if url.hasSuffix(Codes.epgFiles["bs"]!) { return HTTPResponse(statusCode: 500) }
            if url.hasSuffix(Codes.epgFiles["cs"]!) { return HTTPResponse(statusCode: 200, body: Data([1, 2, 3])) }
            return HTTPResponse(statusCode: 416)
        }
        let store = try GuideStore(path: ":memory:")
        let stored = Stored()

        let outcome = await GuideRefresh.run(client: client, store: store, onStored: { stored.add($0) })

        XCTAssertEqual(outcome.stored, 5)
        XCTAssertEqual(outcome.answered, ["td", "bs4k"])
        XCTAssertEqual(outcome.failed.map(\.broadcasting), ["bs", "cs"])
        XCTAssertEqual(outcome.failed[0].reason, RecorderError.guideFileMissing(name: "", status: 500).explanation)
        XCTAssertEqual(outcome.failed[1].reason, "レコーダーから受け取った番組表ファイルを読み取れませんでした")
        XCTAssertFalse(outcome.cancelled)
        XCTAssertEqual(stored.types, ["td"])

        let counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.programs, 4)
        let withLogos = try await store.channels(broadcasting: "td").filter { $0.logo != nil }
        XCTAssertFalse(withLogos.isEmpty, "the logos came with the programmes")
        XCTAssertNil(counts["bs"]?.lastAnswered, "a failed type is asked for again next time")
        XCTAssertNil(counts["cs"]?.lastAnswered)
        XCTAssertNotNil(counts["bs4k"]?.lastAnswered, "one with no file is not asked for again before the rebuild")
        XCTAssertNil(counts["bs4k"]?.refreshed)
    }

    /// What a refresh stores it stores as the device's its client asks (`GuideSource.slot`): the recorder's here,
    /// over rows the cache held as the television's.
    func testWhatARefreshStoresIsWrittenDownAsItsClientsDevice() async throws {
        let (client, _) = try recorder(serving: ["td"]) { _ in HTTPResponse(statusCode: 416) }
        let store = try GuideStore(path: ":memory:")
        try await store.replace([], broadcasting: "td", givenBy: .tv)
        try await store.replace([], broadcasting: "bs", givenBy: .tv)

        _ = await GuideRefresh.run(client: client, store: store, types: ["td"])

        let counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.programs, 4, "set up wrong: nothing was stored")
        XCTAssertEqual(counts["td"]?.givenBy, .recorder)
        XCTAssertEqual(counts["bs"]?.givenBy, .tv, "a type that was not fetched")
    }

    /// A type the recorder has no file of, which the cache holds as the television's, is emptied as the recorder
    /// says so, and is not behind after that: the recorder gives this home's guide, and a type it does not have
    /// is not left the television's under it. A type whose file is not built yet keeps the television's rows
    /// until the recorder's come, and is behind until then.
    func testATypeTheRecorderHasNoFileOfIsEmptiedOfTheTelevisionsRows() async throws {
        let (client, _) = try recorder(serving: ["td"]) { url in
            HTTPResponse(statusCode: url.hasSuffix(Codes.epgFiles["bs"]!) ? 500 : 416)
        }
        let store = try GuideStore(path: ":memory:")
        let services = try file("epg-sample.json")
        for type in ["td", "bs", "cs"] {
            try await store.replace(try Epg.decode(services), broadcasting: type, givenBy: .tv)
        }
        let before = Date()
        expectEqual(GuideRefresh.staleTypes(try await store.counts(), now: before), GuideRefresh.broadcastingTypes,
                    "the television's types, fetched a moment ago, are not behind to the recorder")

        let outcome = await GuideRefresh.run(client: client, store: store)

        XCTAssertEqual(outcome.answered, ["td", "cs", "bs4k"])
        XCTAssertEqual(outcome.failed.map(\.broadcasting), ["bs"])
        let counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.givenBy, .recorder)
        XCTAssertEqual(counts["cs"]?.channels, 0, "the television's CS was left under the recorder's guide")
        XCTAssertEqual(counts["cs"]?.programs, 0)
        XCTAssertEqual(counts["bs"]?.programs, 4, "a type not built yet lost the rows it had")
        XCTAssertEqual(counts["bs"]?.givenBy, .tv)
        XCTAssertEqual(GuideRefresh.staleTypes(counts, now: before), ["bs"])
    }

    /// A recorder that gives no guide answers that it has no file for every type. Over a cache that holds the
    /// television's guide it empties nothing: it has given no type of its own, and the television's guide is not
    /// taken away for a device that has shown none to put in its place. Each type is answered for, and noted.
    /// A recorder that gives one type has given it before it is asked for the next, and what the television gave
    /// of a type it has no file of then goes.
    func testARecorderThatGivesNoGuideEmptiesNothingOfTheTelevisions() async throws {
        let store = try GuideStore(path: ":memory:")
        let services = try Epg.decode(try file("epg-sample.json"))
        for type in ["td", "bs"] { try await store.replace(services, broadcasting: type, givenBy: .tv) }
        let (none, _) = try recorder(serving: []) { _ in HTTPResponse(statusCode: 416) }

        var outcome = await GuideRefresh.run(client: none, store: store)

        XCTAssertEqual(outcome.answered, GuideRefresh.broadcastingTypes)
        XCTAssertEqual(outcome.failed, [])
        var counts = try await store.counts()
        for type in ["td", "bs"] {
            XCTAssertEqual(counts[type]?.programs, 4, "\(type): the television's rows went for a recorder with no guide")
            XCTAssertEqual(counts[type]?.givenBy, .tv, type)
            XCTAssertNotNil(counts[type]?.checked, "\(type): the answer was not noted")
        }

        let (one, _) = try recorder(serving: ["td"]) { _ in HTTPResponse(statusCode: 416) }
        outcome = await GuideRefresh.run(client: one, store: store)
        XCTAssertEqual(outcome.answered, GuideRefresh.broadcastingTypes)
        counts = try await store.counts()
        XCTAssertEqual(counts["td"]?.givenBy, .recorder)
        XCTAssertEqual(counts["bs"]?.channels, 0, "set up wrong: a recorder that gave a type emptied nothing")
    }

    /// A recorder without 4K tuners, over a cache that holds the television's BS4K: the channels there are not
    /// ones this recorder gave, so its 500 is still taken for a type it does not have, once it has given the
    /// others. Nothing is said to have failed, the television's BS4K goes, the type is not offered, and it is not
    /// asked for again before the rebuild. While the recorder has given nothing itself -- every file refused --
    /// the television's channels of the other types do not make it a recorder that has given some: every type is
    /// said, and the television's rows stay.
    func testARecorderWithout4KEmptiesTheTelevisionsBS4KOnceItHasGivenAnotherType() async throws {
        let store = try GuideStore(path: ":memory:")
        let services = try Epg.decode(try file("epg-sample.json"))
        for type in GuideRefresh.broadcastingTypes {
            try await store.replace(services, broadcasting: type, givenBy: .tv)
        }
        let (nothingBuilt, _) = try recorder(serving: []) { _ in HTTPResponse(statusCode: 500) }
        var outcome = await GuideRefresh.run(client: nothingBuilt, store: store)
        XCTAssertEqual(outcome.failed.map(\.broadcasting), GuideRefresh.broadcastingTypes)
        var counts = try await store.counts()
        XCTAssertEqual(counts["bs4k"]?.programs, 4, "the television's rows went before any of the recorder's came")

        let (client, transport) = try recorder(serving: ["td", "bs", "cs"]) { _ in HTTPResponse(statusCode: 500) }
        let before = Date()
        outcome = await GuideRefresh.run(client: client, store: store)

        XCTAssertEqual(outcome.failed, [])
        XCTAssertEqual(outcome.answered, ["td", "bs", "cs"])
        counts = try await store.counts()
        XCTAssertEqual(counts["bs4k"]?.channels, 0)
        XCTAssertEqual(counts["bs4k"]?.programs, 0)
        XCTAssertEqual(GuideRefresh.offeredTypes(counts), ["td", "bs", "cs"])
        XCTAssertEqual(GuideRefresh.staleTypes(counts, now: before), [])

        // What is behind, asked again: nothing is, and the recorder is asked for no file.
        let asked = await transport.requests.count
        outcome = await GuideRefresh.run(asked: .notAnsweredSince(GuideRefresh.toTheSecond(before)), onTurn: {
            .fetch(client: client, store: store, from: nil)
        })
        XCTAssertEqual(outcome.failed, [])
        let since = await transport.requests.count
        XCTAssertEqual(since, asked, "a type the recorder does not have was asked for again")
    }

    /// A recorder without 4K tuners answers 500 for BS4K for good, and what it has given is all that tells that
    /// from a file not built yet. The type is said of nowhere, not offered, and not asked for again before the
    /// rebuild. It is not among what answered: a 500 is no answer, and with every file refused nothing has.
    func testA4KFileThatNeverCameIsNoFailureOnceAnotherTypeHasComeIn() async throws {
        let (client, _) = try recorder(serving: ["td", "bs", "cs"]) { _ in HTTPResponse(statusCode: 500) }
        let store = try GuideStore(path: ":memory:")
        // Looked at as of before the run, so that a run across 01:00, the rebuild, has no mark older than it.
        let before = Date()

        let outcome = await GuideRefresh.run(client: client, store: store)

        XCTAssertEqual(outcome.failed, [])
        XCTAssertEqual(outcome.answered, ["td", "bs", "cs"])
        let counts = try await store.counts()
        XCTAssertEqual(GuideRefresh.staleTypes(counts, now: before), [])
        XCTAssertEqual(GuideRefresh.offeredTypes(counts), ["td", "bs", "cs"])
    }

    /// Given once, the type is the recorder's, and its file gone missing is said as any other's is.
    func testA4KFileMissingIsSaidOnceTheTypeHasBeenRead() async throws {
        let store = try GuideStore(path: ":memory:")
        let (every, _) = try recorder(serving: Set(GuideRefresh.broadcastingTypes)) { _ in
            HTTPResponse(statusCode: 500)
        }
        _ = await GuideRefresh.run(client: every, store: store)
        let (rest, _) = try recorder(serving: ["td", "bs", "cs"]) { _ in HTTPResponse(statusCode: 500) }

        let outcome = await GuideRefresh.run(client: rest, store: store)

        XCTAssertEqual(outcome.failed.map(\.broadcasting), ["bs4k"])
        let counts = try await store.counts()
        XCTAssertEqual(GuideRefresh.offeredTypes(counts), GuideRefresh.broadcastingTypes)
    }

    /// With nothing read yet nothing says what kind of recorder this is, and every file not built is said.
    func testEveryFileMissingOnAnEmptyCacheIsSaid() async throws {
        let (client, _) = try recorder(serving: []) { _ in HTTPResponse(statusCode: 500) }
        let store = try GuideStore(path: ":memory:")

        let outcome = await GuideRefresh.run(client: client, store: store)

        XCTAssertEqual(outcome.failed.map(\.broadcasting), GuideRefresh.broadcastingTypes)
        XCTAssertEqual(outcome.answered, [])
    }

    /// Only a file not built is taken so. A 4K file that came and could not be read is said.
    func testA4KFileThatCannotBeReadIsSaid() async throws {
        let (client, _) = try recorder(serving: ["td"]) { url in
            url.hasSuffix(Codes.epgFiles["bs4k"]!) ? HTTPResponse(statusCode: 200, body: Data([1, 2, 3]))
                                                   : HTTPResponse(statusCode: 416)
        }
        let store = try GuideStore(path: ":memory:")

        let outcome = await GuideRefresh.run(client: client, store: store)

        XCTAssertEqual(outcome.failed.map(\.broadcasting), ["bs4k"])
    }

    /// The types on offer: the three every recorder has, and BS4K once a channel of it is in the cache.
    func testA4KTypeIsOfferedOnceAChannelOfItIsHeld() {
        func held(_ channels: [String: Int]) -> [String: GuideCounts] {
            channels.mapValues { GuideCounts(channels: $0, programs: 0, refreshed: nil, checked: nil) }
        }
        XCTAssertEqual(GuideRefresh.offeredTypes([:]), ["td", "bs", "cs"])
        XCTAssertEqual(GuideRefresh.offeredTypes(held(["td": 0, "bs4k": 0])), ["td", "bs", "cs"])
        XCTAssertEqual(GuideRefresh.offeredTypes(held(["bs4k": 12])), GuideRefresh.broadcastingTypes)
    }

    /// Only the types asked for are fetched.
    func testOnlyTheTypesAskedForAreFetched() async throws {
        let (client, transport) = try recorder(serving: ["td", "bs"]) { _ in HTTPResponse(statusCode: 416) }
        let store = try GuideStore(path: ":memory:")

        let outcome = await GuideRefresh.run(client: client, store: store, types: ["bs"])

        XCTAssertEqual(outcome.answered, ["bs"])
        let urls = await transport.requests.map(\.url.absoluteString)
        XCTAssertEqual(urls.count, 2, "the guide and the logos of BS, and nothing of the others")
        XCTAssertTrue(urls.allSatisfy { $0.contains("_BS") }, "\(urls)")
    }

    /// Silence ends it at once: a recorder that has stopped answering will not answer for the next type, and
    /// each file asked of it would cost a long timeout. It is handed back as what stopped the refresh, with
    /// what came before it: the type that was stored, and the one that failed.
    func testSilenceStopsTheRefreshThere() async throws {
        let (client, transport) = try recorder(serving: ["td"]) { url in
            if url.hasSuffix(Codes.epgFiles["bs"]!) { return HTTPResponse(statusCode: 500) }
            throw TransportError.transport("timed out")
        }
        let store = try GuideStore(path: ":memory:")
        let stored = Stored()

        let outcome = await GuideRefresh.run(client: client, store: store, onStored: { stored.add($0) })

        XCTAssertEqual(outcome.stopped, .silent, "silence was not handed back as what stopped it")
        XCTAssertEqual(outcome.stored, 5, "what was stored before the silence was not handed back")
        XCTAssertEqual(outcome.answered, ["td"])
        XCTAssertEqual(outcome.failed.map(\.broadcasting), ["bs"], "the type that failed before the silence")
        XCTAssertFalse(outcome.cancelled)
        XCTAssertEqual(stored.types, ["td"])
        let urls = await transport.requests.map(\.url.absoluteString)
        XCTAssertEqual(urls.last.map { $0.hasSuffix(Codes.epgFiles["cs"]!) }, true, "nothing asked after CS")
        expectEqual(try await store.counts()["td"]?.programs, 4, "the type fetched before it stays")
    }

    /// Silence while fetching a type's logos stops it too, though the logos alone are only looks. The type's
    /// programmes are in the cache by then: it is handed back as answered, with what was stored of it, and is
    /// not reported as stored, which is for a type whose logos are in as well.
    func testSilenceOverTheLogosStopsTheRefreshToo() async throws {
        let guide = try file("epg-sample.json")
        let transport = StubTransport { request, _ in
            guard request.url.absoluteString.hasSuffix(Codes.epgFiles["td"]!) else {
                throw TransportError.transport("timed out")
            }
            return HTTPResponse(statusCode: 200, body: guide)
        }
        let client = RecorderClient(host: Stub.host, transport: transport, streamPort: 60151)
        let store = try GuideStore(path: ":memory:")
        let stored = Stored()

        let outcome = await GuideRefresh.run(client: client, store: store, onStored: { stored.add($0) })

        XCTAssertEqual(outcome.stopped, .silent)
        XCTAssertEqual(outcome.answered, ["td"], "the type whose programmes are in was not handed back")
        XCTAssertEqual(outcome.stored, 5)
        XCTAssertEqual(outcome.failed, [])
        XCTAssertEqual(stored.types, [])
        expectEqual(await transport.requests.count, 2, "the guide and its logos, and then nothing")
    }

    /// One of two recorders, as each says who it is: Sony's OUI and the rest zeroed, with a last digit of its own.
    private func described(_ last: Int) -> RecorderDescription {
        RecorderDescription(host: Stub.host, port: 64220, friendlyName: "サンプルレコーダー \(last)", product: "BDZ",
                            model: "BDZ-SAMPLE", udn: "uuid:00000000-0000-0000-0000-f84e1700000\(last)",
                            epgCapable: true, location: "http://\(Stub.host):64220/description.xml", via: "manual")
    }

    /// A refresh says which recorder its guide is fetched from, and ends where the cache is another's by the
    /// time a file has come: the cache is made over when another recorder describes itself, and a file asked of
    /// the last one can be out then. Here the first type is stored, the cache is made over to another recorder
    /// as that is reported, and the second type's file comes with a guide: nothing of it is stored and nothing
    /// marked, the refresh ends there with what came before -- the first type answered, its programmes counted
    /// -- and nothing is asked for after that file, not its logos and not the next type.
    ///
    /// The logos alone are only looks, and a failure over them passes; but not this one. Made over between a
    /// type's programmes and its logos, the cache takes no logos and the refresh ends: the type is not reported
    /// as stored, and nothing more is asked for.
    func testARefreshEndsWhereTheCacheHasBeenMadeOverToAnotherRecorder() async throws {
        let (client, transport) = try recorder(serving: ["td", "bs", "cs"]) { _ in HTTPResponse(statusCode: 416) }
        let store = try temporaryStore()
        try await store.claim(for: described(1))
        let second = described(2)
        let stored = Stored()

        let outcome = await GuideRefresh.run(client: client, store: store, from: described(1), onStored: {
            stored.add($0)
            _ = try? await store.claim(for: second)
        })

        XCTAssertEqual(outcome.stopped, .letGo, "the refresh went on into a cache that is another recorder's")
        XCTAssertEqual(outcome.answered, ["td"])
        XCTAssertEqual(outcome.stored, 5, "what was stored before the cache was made over")
        XCTAssertEqual(outcome.failed, [], "a cache that is another's was taken for a type that failed")
        XCTAssertEqual(stored.types, ["td"])
        let urls = await transport.requests.map(\.url.lastPathComponent)
        XCTAssertEqual(urls, [Codes.epgFiles["td"]!, Codes.logoFiles["td"]!, Codes.epgFiles["bs"]!],
                       "something was asked for after the file the cache would not take")
        let counts = try await store.counts()
        for type in GuideRefresh.broadcastingTypes {
            XCTAssertEqual(counts[type]?.programs, 0, "\(type): the last recorder's programmes are in the cache")
            XCTAssertNil(counts[type]?.lastAnswered, "\(type) is marked as answered for")
        }
        expectEqual(try await store.owner(), second.udn)

        // Made over as the first type's logos are asked for.
        let guide = try file("epg-sample.json"), logos = try file("logo-sample.json")
        let other = try temporaryStore()
        try await other.claim(for: described(1))
        let atTheLogos = StubTransport { request, _ in
            guard request.url.lastPathComponent == Codes.logoFiles["td"] else {
                return HTTPResponse(statusCode: 200, body: guide)
            }
            _ = try? await other.claim(for: second)
            return HTTPResponse(statusCode: 200, body: logos)
        }
        let asking = RecorderClient(host: Stub.host, transport: atTheLogos, streamPort: 60151, busyRetryDelay: 0...0)
        let reported = Stored()
        let overTheLogos = await GuideRefresh.run(client: asking, store: other, from: described(1),
                                                  onStored: { reported.add($0) })
        XCTAssertEqual(overTheLogos.stopped, .letGo, "logos the cache would not take were passed over")
        XCTAssertEqual(overTheLogos.answered, ["td"])
        XCTAssertEqual(reported.types, [], "a type whose logos the cache would not take was reported stored")
        expectEqual(await atTheLogos.requests.count, 2, "the guide and its logos, and then nothing")
        expectEqual(try await other.channels(broadcasting: "td", includeHidden: true).count, 0)
    }

    /// Whoever asks for a refresh is asked before each type whether to go on, and a no ends it there, before
    /// that type's file is asked for: the screens say no once the recorder they began with has been let go of.
    /// What came before is handed back with it. With no recorder named and nobody to ask, a refresh asks
    /// neither: it fetches every type into the cache it was given.
    func testARefreshAsksBeforeEachTypeWhetherToGoOn() async throws {
        let (client, transport) = try recorder(serving: ["td", "bs"]) { _ in HTTPResponse(statusCode: 416) }
        let store = try temporaryStore()
        let asked = Stored()

        let outcome = await GuideRefresh.run(client: client, store: store, onType: { type in
            asked.add(type)
            return type != "bs"
        })

        XCTAssertEqual(outcome.stopped, .letGo)
        XCTAssertEqual(outcome.answered, ["td"])
        XCTAssertEqual(asked.types, ["td", "bs"], "each type was meant to be asked about as it came to it")
        expectEqual(await transport.requests.count, 2, "the first type's guide and logos, and nothing of the next")
        expectEqual(try await store.counts()["bs"]?.programs, 0)

        // A cache another recorder owns, and a refresh that names none: nothing is asked of whose it is.
        try await store.claim(for: described(2))
        let unasked = await GuideRefresh.run(client: client, store: store, types: ["bs"])
        XCTAssertNil(unasked.stopped)
        XCTAssertEqual(unasked.answered, ["bs"])
        expectEqual(try await store.counts()["bs"]?.programs, 4)
    }

    /// Cancelled, it stops before its next file rather than going through all four types: the overnight run's
    /// time is up by then, and the task has been completed.
    func testACancelledRefreshStopsBeforeTheNextType() async throws {
        let (client, transport) = try recorder(serving: ["td", "bs", "cs", "bs4k"]) { _ in
            HTTPResponse(statusCode: 416)
        }
        let store = try GuideStore(path: ":memory:")

        let refresh = Task {
            await GuideRefresh.run(client: client, store: store, onStored: { _ in
                // cancelled from inside, once the first type is in, so that nothing depends on timing
                withUnsafeCurrentTask { $0?.cancel() }
            })
        }
        let outcome = await refresh.value

        XCTAssertTrue(outcome.cancelled)
        XCTAssertEqual(outcome.answered, ["td"])
        expectEqual(await transport.requests.count, 2, "the first type's guide and logos")
    }

    /// Cancelled while a type's guide is out, it asks for no further file, and not for that type's logos
    /// either, which follow its guide: the overnight run's time is up by then. The request under way is waited
    /// for and what it brings is stored, so the type is among what was answered for, and is reported as
    /// stored, with the logos it had. Held at the recorder here: the first type's guide, which then comes.
    func testARefreshCancelledWhileATypesGuideIsOutAsksForNoLogosAndReportsTheTypeStored() async throws {
        let guide = try file("epg-sample.json")
        let held = Held()
        let transport = StubTransport { _, index in
            if index == 0 { await held.wait() }
            return HTTPResponse(statusCode: 200, body: guide)
        }
        addTeardownBlock { await held.letGo() }
        let client = RecorderClient(host: Stub.host, transport: transport, streamPort: 60151, busyRetryDelay: 0...0)
        let store = try GuideStore(path: ":memory:")
        let stored = Stored()

        let refresh = Task { await GuideRefresh.run(client: client, store: store, onStored: { stored.add($0) }) }
        try await whenHeld(held)
        refresh.cancel()
        await held.letGo()
        let outcome = await refresh.value

        XCTAssertTrue(outcome.cancelled, "the refresh did not say that its task was cancelled")
        XCTAssertNil(outcome.stopped)
        XCTAssertEqual(outcome.answered, ["td"])
        XCTAssertEqual(outcome.stored, 5)
        XCTAssertEqual(stored.types, ["td"], "the type whose guide was out was not reported as stored")
        expectEqual(await transport.requests.count, 1,
                    "the logos of the type that came, or a further type, were asked for once the task was cancelled")
        expectEqual(try await store.counts()["td"]?.programs, 4, "the type whose guide was out is not in the cache")
    }

    /// Two clients of one recorder, as the screens and the overnight run each have one, on one transport that
    /// holds the first request it is sent and answers every file as one the recorder has no channels for.
    private func twoClients() -> (first: RecorderClient, second: RecorderClient, transport: StubTransport, held: Held) {
        let held = Held()
        let transport = StubTransport { _, index in
            if index == 0 { await held.wait() }
            return HTTPResponse(statusCode: 416)
        }
        func client() -> RecorderClient {
            RecorderClient(host: Stub.host, transport: transport, streamPort: 60151, busyRetryDelay: 0...0)
        }
        return (client(), client(), transport, held)
    }

    /// Waits, as `eventually` waits, for the request the two clients' transport holds to have come.
    private func whenHeld(_ held: Held) async throws {
        guard await eventually({ await held.isHolding }) else {
            XCTFail("the first refresh was meant to have its first file out")
            throw NothingHeld()
        }
    }

    /// One refresh at a time, whichever client asks: a client's own queue keeps apart only what is asked of
    /// that client. With the first refresh's first file out, a second is asked on another client for the
    /// types not answered for since yesterday, which is every type as it is asked. It waits its turn, and
    /// judges once the turn is its own: the first has had every type answered by then, and the second asks
    /// for nothing. Four files in all, where there would be eight, and never two requests at the recorder
    /// at once.
    ///
    /// What is behind, which a connect asks for, is the same judged against the recorder's last rebuild: by
    /// marks a day ahead and two days back, which no hour of the day changes.
    func testARefreshAskedWhileAnotherIsOutWaitsItsTurnAndFetchesOnlyWhatIsStillBehind() async throws {
        let (first, second, transport, held) = twoClients()
        let store = try temporaryStore()
        let yesterday = Date().addingTimeInterval(-86_400)
        expectEqual(await GuideRefresh.types(.notAnsweredSince(yesterday), of: .recorder, by: store),
                    GuideRefresh.broadcastingTypes)

        let out = Task { await GuideRefresh.run(client: first, store: store) }
        try await whenHeld(held)
        let begun = Stored()
        let behind = Task {
            begun.add("begun")
            return await GuideRefresh.run(asked: .notAnsweredSince(yesterday),
                                          onTurn: { .fetch(client: second, store: store, from: nil) })
        }
        await eventually { !begun.types.isEmpty }
        XCTAssertEqual(begun.types, ["begun"], "the second refresh was meant to have been asked for")
        await held.letGo()
        let (one, other) = (await out.value, await behind.value)

        XCTAssertEqual(one.answered, GuideRefresh.broadcastingTypes)
        XCTAssertEqual(other.answered, [], "the second fetched what the first had fetched while it waited")
        XCTAssertNil(other.stopped)
        expectEqual(await transport.requests.count, 4, "each file was meant to be asked for once")
        expectEqual(await transport.maxConcurrent, 1, "two refreshes asked the recorder at the same time")

        let ahead = Date().addingTimeInterval(86_400), longAgo = Date().addingTimeInterval(-2 * 86_400)
        for type in GuideRefresh.broadcastingTypes {
            try await store.noteNoGuide(broadcasting: type, at: type == "cs" ? longAgo : ahead)
        }
        expectEqual(await GuideRefresh.types(.whatIsBehind, of: .recorder, by: store), ["cs"])
        expectEqual(await GuideRefresh.types(.all, of: .recorder, by: store), GuideRefresh.broadcastingTypes)
        expectEqual(await GuideRefresh.types(.only(["bs"]), of: .recorder, by: store), ["bs"])
    }

    /// A refresh runs in the task that asked for it, also once it has waited its turn: that task being
    /// cancelled while it waits -- the overnight run's, its time up -- the wait is not cut short, and the look
    /// before the first type, which comes after the wait, ends it with no file asked for.
    func testARefreshCancelledWhileItWaitsItsTurnAsksForNoFile() async throws {
        let (first, second, transport, held) = twoClients()
        let store = try temporaryStore()

        let out = Task { await GuideRefresh.run(client: first, store: store) }
        try await whenHeld(held)
        let begun = Stored()
        let waiting = Task {
            begun.add("begun")
            return await GuideRefresh.run(client: second, store: store)
        }
        await eventually { !begun.types.isEmpty }
        waiting.cancel()
        await held.letGo()
        let (one, cancelled) = (await out.value, await waiting.value)

        XCTAssertEqual(one.answered, GuideRefresh.broadcastingTypes, "the refresh that was out did not end as asked")
        XCTAssertTrue(cancelled.cancelled, "the refresh did not see that its task was cancelled while it waited")
        XCTAssertEqual(cancelled.answered, [])
        expectEqual(await transport.requests.count, 4, "a file was asked for by a refresh cancelled as it waited")
    }

    /// The overnight run looks at its task and at whose cache it is once the turn for its guide has come, as it
    /// did before the wait: the wait can be as long as a refresh of the screens' takes, and the screens can take
    /// another recorder up meanwhile. Here the turn is another refresh's, of the test's own, its first file
    /// held. A night is run beside it on a client and over a cache of its own: it asks who is there, for the
    /// USB slot and for the free space, the two refused, and its guide is next. Then the cache is made over to
    /// another recorder, as the screens make it over, and the file held is let go: the night asks for no file
    /// of the guide, hands over nothing of one, and hands back that nothing was stored. So it is where the
    /// night's task is cancelled in place of the make-over, as when its time runs out.
    ///
    /// Nothing says that the night has come to its wait for the turn. It is given turns to come to it, a
    /// counted number, once it has asked for the free space; whichever comes first, the wait or what happens
    /// beside it, the night asks for no file.
    func testANightsGuideIsNotAskedForOnceItsTurnComesOverACacheMadeOverOrATaskCancelledMeanwhile() async throws {
        for row in ["the cache made over", "the task cancelled"] {
            let held = Held()
            let inFront = StubTransport { _, index in
                if index == 0 { await held.wait() }
                return HTTPResponse(statusCode: 416)
            }
            addTeardownBlock { await held.letGo() }
            let screens = RecorderClient(host: Stub.host, transport: inFront, streamPort: 60151, busyRetryDelay: 0...0)
            let elsewhere = try temporaryStore()
            let out = Task { await GuideRefresh.run(client: screens, store: elsewhere) }
            try await whenHeld(held)

            let description = try Vectors.descriptionXML(udn: described(1).udn)
            let recorder = StubTransport { request, _ in
                guard request.url.lastPathComponent == "description.xml" else { return HTTPResponse(statusCode: 500) }
                return HTTPResponse(statusCode: 200, body: Data(description.utf8))
            }
            let client = RecorderClient(host: Stub.host, transport: recorder, streamPort: 60151, busyRetryDelay: 0...0)
            let store = try temporaryStore()
            try await store.claim(for: described(1))
            let told = Stored()
            let night = Task {
                await RecorderDriver.refreshWithNoScreen(client, store: store, givesTheGuide: true,
                                                         sendPacket: { false }, found: { found in
                                                             if case .fetched = found { told.add("fetched") }
                                                         })
            }
            func askedForTheFreeSpace() async -> Bool {
                await recorder.bodies.contains { $0.contains("X_HDLnkGetRecordDestinationInfo") }
            }
            guard await eventually({ await askedForTheFreeSpace() }) else {
                XCTFail("\(row): the night never asked for the free space")
                throw NothingHeld()
            }
            for _ in 0..<10_000 { await Task.yield() }
            let asked = await recorder.requests.count
            if row == "the cache made over" {
                expectEqual(try await store.claim(for: described(2)), .another, "the cache was meant to be made over")
            } else {
                night.cancel()
            }
            await held.letGo()
            let (fetched, stored) = (await out.value, await night.value)

            XCTAssertEqual(fetched.answered, GuideRefresh.broadcastingTypes, "\(row): the refresh in front did not end")
            XCTAssertFalse(stored, row)
            expectEqual(await recorder.requests.count, asked,
                        "\(row): the night asked for a file of the guide once its turn had come")
            XCTAssertEqual(told.types, [], "\(row): a guide was said to be fetched")
        }
    }

    /// A night told that the recorder does not give the home's guide keeps its order and leaves the guide out:
    /// the recorder is asked who it is, for its slot and for its free space, and for no file; what became of the
    /// queue and the free space are handed over, no guide is said to have been fetched, and nothing is handed
    /// back as stored. Told that it does, the same night goes on to ask for every type, and says a guide was
    /// fetched.
    func testANightAsksForNoGuideWhereTheRecorderDoesNotGiveTheHomesGuide() async throws {
        for givesTheGuide in [false, true] {
            let demo = DemoRecorder()
            let transport = StubTransport { request, _ in try await demo.send(request) }
            let client = RecorderClient(host: Stub.host, transport: transport, streamPort: 60151, busyRetryDelay: 0...0)
            let found = Stored()

            let stored = await RecorderDriver.refreshWithNoScreen(
                client, store: try temporaryStore(), givesTheGuide: givesTheGuide, sendPacket: { false },
                found: { what in
                    switch what {
                    case .queue: found.add("queue")
                    case .freeSpace: found.add("free space")
                    case .fetched: found.add("fetched")
                    default: found.add("something else")
                    }
                })

            XCTAssertFalse(stored, "the demo's recorder has no file to store")
            let files = await transport.requests.map(\.url.lastPathComponent).filter { $0.hasSuffix(".dat") }
            XCTAssertEqual(files, givesTheGuide ? GuideRefresh.broadcastingTypes.compactMap { Codes.epgFiles[$0] } : [])
            XCTAssertEqual(found.types, ["queue", "free space"] + (givesTheGuide ? ["fetched"] : []))
        }
    }
}

/// The types `onStored` was called for, from the main actor.
private final class Stored: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []

    func add(_ broadcasting: String) {
        lock.lock()
        list.append(broadcasting)
        lock.unlock()
    }

    var types: [String] {
        lock.lock()
        defer { lock.unlock() }
        return list
    }
}

/// Something a test holds one request at until it lets it go.
private actor Held {
    private var waiting: CheckedContinuation<Void, Never>?

    /// Whether something waits here now.
    var isHolding: Bool { waiting != nil }

    /// Waits here until `letGo`.
    func wait() async {
        await withCheckedContinuation { waiting = $0 }
    }

    func letGo() {
        waiting?.resume()
        waiting = nil
    }
}
