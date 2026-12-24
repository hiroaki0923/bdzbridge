import Foundation
import Observation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// What the tests of what the app holds of each device start from: a home with a recorder and a television, both
/// connected to, and a row waiting for the television.
@MainActor
class HostRuleBench: XCTestCase {
    /// A reservation waiting for `device`, of the test's own making: half an hour on the demo's first channel, in
    /// DR and not repeated, starting so many minutes from now, with `problem` as its reason when one is given,
    /// for the hold `hold` names.
    func waiting(_ title: String, startingIn minutes: Double, programme: Int,
                         for device: DeviceSlot = .recorder, problem: String? = nil,
                         holding hold: PendingReservation.Hold? = nil) -> PendingReservation {
        let request = ReservationRequest(title: title, start: Date().addingTimeInterval(minutes * 60),
                                         durationSec: 1800, repeatCode: "1", broadcastingType: 2, serviceID: 1024,
                                         qualityCode: 100, eventID: programme)
        var row = PendingReservation(request: request, serviceName: "サンプルテレビ", problem: problem, hold: hold)
        row.target = device
        return row
    }

    /// At home with the first recorder at `Bench.host` and a television, both connected to and nothing under way:
    /// the guide cached, and each device's reservations read by its connect. The television receives the station
    /// the waiting rows of these tests are on, holds `rows`, and answers through a door a test can hold
    /// (`HeldTelevision`); `list`, when given, is what the recorder answers its connect's read of its list with.
    /// Whatever a test held of either is let go as the test ends, however it ends.
    func atHomeWithATelevision(holding rows: [DemoTV.Schedule] = [],
                                       answering list: NamedRecorder.Answer? = nil) async throws -> Home {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let recorder = NamedRecorder(1)
        if let list { await recorder.answer(Ask.reservations, with: list) }
        let television = DemoTV()
        await television.receives([DemoTV.Station()])
        await television.put(rows)
        let door = HeldTelevision(television, holding: false)
        addTeardownBlock {
            await door.letGo()
            await recorder.letGo()
        }
        let credentials = await registered(with: television)
        let model = bench.model(recorder: recorder, television: door, credentials: credentials)
        await model.start()
        try await untilConnected(model)
        try await untilTheTelevisionIsConnected(model)
        return Home(bench: bench, recorder: recorder, television: television, door: door, credentials: credentials,
                    model: model, host: try XCTUnwrap(model.tvHost), link: try XCTUnwrap(model.tv))
    }

    struct Home {
        let bench: Bench
        let recorder: NamedRecorder
        let television: DemoTV
        let door: HeldTelevision
        let credentials: MemoryTVCredentials
        let model: AppModel
        let host: TVHost
        let link: DeviceLink
    }

    // MARK: - what the tests start from
}
