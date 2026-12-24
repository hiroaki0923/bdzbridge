import Foundation
@testable import RecorderKit
import XCTest
@testable import RecBridgeModel

/// The bench's own words (`Said`) against the sentences the app says: what the model's tests say a sentence is, and
/// what the package says, letter for letter. A sentence reworded in one of the two alone fails here by its name.
@MainActor
final class SaidTests: XCTestCase {
    func testEverySentenceOfTheBenchIsTheAppsOwn() {
        let sentences: [(said: String, own: String)] = [
            (Said.notConnected, RecorderDriver.notConnected),
            (Said.mayHaveArrived, RecorderDriver.mayHaveArrived),
            (Said.instructionMayHaveArrived, RecorderDriver.instructionMayHaveArrived),
            (Said.conditionNotInList, RecorderDriver.conditionNotInList),
            (Said.anotherAnswered, RecorderDriver.anotherAnswered),
            (Said.cacheNotMadeOver, RecorderDriver.cacheNotMadeOver),
            (Said.anotherTookOver, RecorderDriver.tookOverLine),
            (Said.heldForAnotherRecorder, RecorderDriver.heldForAnotherRecorder),
            (Said.heldAfterSilence, RecorderDriver.heldAfterSilence),
            (Said.anotherAnsweredWithNoScreen, RecorderDriver.anotherAnsweredWithNoScreen),
            (Said.keptForTheRecorder, RecorderDriver.keptUnsent),
            (Said.gone, RecorderDriver.notInList),
            (Said.couldNotBeConfirmed, RecorderDriver.couldNotBeConfirmed),
            (Said.foundThere, RecorderDriver.foundThere),
            (Said.notKnownThere, RecorderDriver.notKnownThere),
            (Said.notKnownThereUnread, RecorderDriver.notKnownThereUnread),
            (Said.renumbered, RecorderDriver.renumbered),
            (Said.stillRecording, RecorderDriver.stillRecording),
            (Said.protectedCannotBeDeleted, RecorderDriver.protectedCannotBeDeleted),
            (Said.notInTheTables, RecorderDriver.notInTheTables),
            (Said.slotWaitGivenUp, RecorderDriver.slotWaitGivenUp),
            (Said.changeRecording, RecorderDriver.changeRecording),
            (Said.changeEnded, RecorderDriver.changeEnded),
            (Said.changeNotReflected, RecorderDriver.changeNotReflected),
            (Said.goneAfterAChange, RecorderDriver.goneAfterAChange),
        ]
        for (said, own) in sentences { XCTAssertEqual(said, own) }
    }

    /// The ones with a count or a title in them: what waits held for another recorder, a row a sending made before
    /// its delete, and what became of the queue -- one row and three, with no device named and with one.
    func testEverySentenceOfTheBenchWithACountOrATitleIsTheAppsOwn() {
        let held = ["朝の番組", "昼の番組"].map {
            Self.waiting($0, reason: Said.heldForAnotherRecorder, holding: .forAnotherRecorder)
        }
        XCTAssertEqual(Said.heldBack(2), RecorderDriver.heldBack(in: held))
        let row = Self.waiting("朝の番組")
        XCTAssertEqual(Said.madeBeforeItsDelete("朝の番組"), RecorderDriver.madeBeforeItsDelete(row, naming: nil))
        XCTAssertEqual(Said.madeBeforeItsDelete("朝の番組", on: "テレビ"),
                       TVDriver.madeBeforeItsDelete(row, naming: "テレビ"))

        for rows in [[row], [row, Self.waiting("昼の番組"), Self.waiting("夜の番組")]] {
            let others = rows.count - 1
            for device in [nil, "テレビ"] {
                func says(_ outcome: PendingQueue.Outcome) -> String? { outcome.says(naming: device) }
                XCTAssertEqual(Said.sent("朝の番組", andOthers: others, naming: device),
                               says(.init(slot: .recorder, sent: rows)))
                XCTAssertEqual(Said.alreadyThere("朝の番組", andOthers: others, naming: device),
                               says(.init(slot: .recorder, alreadyThere: rows)))
                XCTAssertEqual(Said.expired("朝の番組", andOthers: others, naming: device),
                               says(.init(slot: .recorder, expired: rows)))
                XCTAssertEqual(Said.refused("朝の番組", andOthers: others, naming: device),
                               says(.init(slot: .recorder, refused: rows)))
                XCTAssertEqual(Said.deferred("朝の番組", andOthers: others, naming: device),
                               says(.init(slot: .recorder, deferred: rows)))
            }
        }
    }

    private static func waiting(_ title: String, reason: String? = nil,
                                holding hold: PendingReservation.Hold? = nil) -> PendingReservation {
        PendingReservation(request: ReservationRequest(title: title, start: Date(timeIntervalSince1970: 1_790_000_000),
                                                       durationSec: 3600, repeatCode: "1", broadcastingType: 2,
                                                       serviceID: 0x428, qualityCode: 240, eventID: 1),
                           serviceName: "サンプルテレビ", problem: reason, hold: hold)
    }
}
