import Foundation
import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// What the tests of the television's driver start from: a link to the invented television, the credentials it knows
/// and does not, and the bench a test attaches on (`attached`).
@MainActor
class TVDriverBench: XCTestCase {
    /// A link to `television` at `Stub.host`, its driver keeping `credentials`, with the MAC `saved` at the last
    /// launch and the app in front unless `inFront` is false, and the television, once it has said it is active,
    /// taken to be so for `knownFor` before a key of its remote.
    func makeLink(_ television: DemoTV, _ credentials: any TVCredentialStore, saved: String? = nil,
                          inFront: Bool = true, knownFor: TimeInterval = LinkRules.powerKnownFor)
        -> (DeviceLink, TVDriver, LinkWorld) {
        let world = LinkWorld()
        world.devices[Stub.host] = television
        let driver = TVDriver(credentials: credentials, nickname: "RecBridge", inFront: { inFront },
                              powerKnownFor: knownFor)
        let link = DeviceLink(host: Stub.host, session: SessionState(device: saved), driver: driver,
                              environment: world.environment)
        link.owner = world
        return (link, driver, world)
    }

    /// Credentials the television knows, with a cookie received `daysAgo`.
    func registered(with television: DemoTV, daysAgo: Double = 1) async -> MemoryTVCredentials {
        await television.knows("BDBridge:test", cookie: "kept")
        return MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                 cookieReceived: Date().addingTimeInterval(-daysAgo * 86_400),
                                                 cookieMaxAge: 1_209_600))
    }

    /// A cookie the television never gave.
    nonisolated static let stale = TVCredentials(clientID: "BDBridge:test", cookie: "stale")

    static let read = "getScheduleList", delete = "deleteSchedule"

    /// What an attach reads the remote's keys with.
    static let keys = "getRemoteControllerInfo"

    /// What the check before an operation asks: which television answers.
    static let asksWhich = "getSystemSupportedFunction"

    static let left = "前の操作の失敗"

    /// A television holding the three, a link connected to it, and between them a gate for what a test has
    /// happen on the way.
    struct Bench: Sendable {
        let link: DeviceLink, driver: TVDriver, world: LinkWorld
        let television: DemoTV, gate: TVGate, credentials: any TVCredentialStore
    }

    /// Connected with the cookie the television knows, or with `credentials`; holding the three, or `holding`;
    /// taking the television as active for `knownFor` once it has said so.
    func attached(with credentials: (any TVCredentialStore)? = nil, holding: [DemoTV.Schedule]? = nil,
                          knownFor: TimeInterval = LinkRules.powerKnownFor) async -> Bench {
        let television = DemoTV()
        await television.put(holding ?? [Self.drama, Self.reminder, Self.weather])
        let known = await registered(with: television)
        let (link, driver, world) = makeLink(television, credentials ?? known, knownFor: knownFor)
        let gate = TVGate(television)
        world.devices[Stub.host] = gate
        await link.connect()
        return Bench(link: link, driver: driver, world: world, television: television, gate: gate,
                     credentials: credentials ?? known)
    }

    /// Nine in the evening in Japan on Sunday 23 October 2033, far ahead: a change's door reads the real clock.
    nonisolated static let start = Date(timeIntervalSince1970: 2_013_681_600)

    /// What the invented television holds here: a reservation that follows its programme, a reminder to watch
    /// that programme, and a newer reservation made by its times on another station.
    nonisolated static let drama = DemoTV.Schedule(id: "recording.41", title: "サンプル劇場", start: start,
                                                           eventId: 12345)

    nonisolated static let reminder = DemoTV.Schedule(id: "reminder.23", type: "reminder",
                                                              start: start.addingTimeInterval(-1), eventId: 12345)

    nonisolated static let weather = DemoTV.Schedule(id: "recording.42", serviceID: 1032,
                                                             station: "サンプル放送", title: "サンプル天気",
                                                             start: start.addingTimeInterval(3600))

    /// What `bench`'s television was asked since `before`, its keys by their names.
    func calls(of bench: Bench, since before: Int) async -> [String] {
        Array(await bench.television.calls.dropFirst(before))
    }
}
