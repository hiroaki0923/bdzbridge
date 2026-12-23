import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// What the tests of the rules about being connected start from: a bench with a recorder answering as the test says.
@MainActor
class SessionRuleBench: XCTestCase {
    /// A model with a guide in its cache, started, and its first connect over.
    func started(_ bench: Bench, recorder: any HTTPTransport) async throws -> AppModel {
        try await bench.cacheAGuide()
        let model = bench.model(recorder: recorder)
        await model.start()
        try await until("the first connect never ended", within: 20) {
            !isConnecting(model) && (model.connected || model.gaveUp || model.problem(for: .recorder) != nil)
        }
        return model
    }
}
