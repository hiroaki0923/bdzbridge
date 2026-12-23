import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// What the tests of the recorder's USB disk in the model start from: a recorder connected with the slot answering as
/// the test says, a keyword condition to a disk, and the sentence for a disk that cannot be had.
@MainActor
class USBDiskBench: XCTestCase {
    /// A keyword condition with a word of the test's own, to `destination`.
    static func condition(to destination: String) -> RecorderRuleRequest {
        RecorderRuleRequest(keywords: ["ためしの言葉"], qualityCode: 240, destination: destination)
    }

    /// A model started and connected to a recorder whose slot answers `slot` the first `times` it is asked, and
    /// as the demo's does after that, which is none. `readAgainAfter` is how long an attach that finds none
    /// while a disk is known waits before reading the slot again. The slot is waited for, before something that
    /// names it is sent while the disk is kept, as the app waits for it in seconds, in milliseconds: six reads.
    /// With `sent`, each client the model makes reaches the recorder by a way of its own, which puts down there
    /// what it sent (`ThroughClient`). `connectFor` is how long that wait waits for a connect under way, the app's
    /// unless given, and `every` how often it reads the slot again and looks again for a connect or a check, five
    /// milliseconds unless given; `wakeable` saves the MAC the recorder's UDN carries, which the model sends
    /// nothing to.
    func connected(answering slot: String = USBSlot.answer(), times: Int = 1000,
                           readAgainAfter: Duration = RecorderDriver.slotReadAgainAfter,
                           numbering sent: SentByClient? = nil, wakeable: Bool = false,
                           every interval: Duration = .milliseconds(5),
                           connectFor: Duration = SlotSettling.aConnect) async throws
        -> (bench: Bench, recorder: NamedRecorder, model: AppModel) {
        let bench = try aBench()
        try await bench.cacheAGuide()
        if wakeable { bench.keep(mac: WhichRecorderTests.firstsMAC) }
        bench.slotReadAgainAfter = readAgainAfter
        bench.slotSettling = SlotSettling(every: interval, for: .milliseconds(25), connectFor: connectFor)
        let recorder = NamedRecorder(1)
        await recorder.answer("X_GetMediaInfo", with: .result(slot), times: times)
        let model = if let sent {
            bench.model(clientByClient: { ThroughClient(client: $0, recorder: recorder, sent: sent) })
        } else {
            bench.model(recorders: [Bench.host: recorder])
        }
        await model.start()
        try await untilConnected(model)
        return (bench, recorder, model)
    }

    /// What the model says of the USB disk when it cannot be had and the sheet has another destination.
    static let diskNotHad = "録画用ディスクはいま使えません。別の録画先を選んでください。"
}
