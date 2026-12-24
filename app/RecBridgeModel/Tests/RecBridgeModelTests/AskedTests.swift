import Foundation
import XCTest
@testable import RecBridgeModel
@testable import RecorderKit

/// The question or report up on a screen as one value (`AppModel.Asked`), and the words the questions and reports of
/// the sheets and the lists share, written once (`SheetWords`).
@MainActor
final class AskedTests: XCTestCase {
    /// What a state's own functions say goes into the value each where it belongs: the button that does something
    /// keeps its word, its role and its hold, none of them swapped for another, and the button that closes says
    /// キャンセル beside it; with no button that does something, there is none, whatever hold was given, and the button
    /// that closes says OK.
    func testAnActionKeepsItsRoleAndItsHoldAndTheCloseSaysCancelBesideItOrOKAlone() {
        let question = AppModel.Asked("subject", key: "k", title: "t", message: "m", action: ("a", true), held: true)
        XCTAssertEqual(question.subject, "subject")
        XCTAssertEqual(question.key, "k")
        XCTAssertEqual(question.title, "t")
        XCTAssertEqual(question.message, "m")
        XCTAssertEqual(question.action, .init(label: "a", destructive: true, held: true))
        XCTAssertEqual(question.closing, SheetWords.cancelLabel)

        let plain = AppModel.Asked("subject", key: "k", title: "t", message: "m", action: ("a", false))
        XCTAssertEqual(plain.action, .init(label: "a", destructive: false, held: false), "held without being given")
        XCTAssertEqual(plain.closing, SheetWords.cancelLabel)

        let report = AppModel.Asked("subject", key: "k", title: "t", message: "m", action: nil, held: true)
        XCTAssertNil(report.action)
        XCTAssertEqual(report.closing, "OK")
    }

    /// The questions before a delete and the title of a report of what went wrong say what they always said, byte for
    /// byte; the keyword conditions' report says the same word, not another typed the same; and the question before a
    /// reservation is deleted is a viewing reservation's own or a recording reservation's, by its kind.
    func testTheWordsTheQuestionsAndReportsShareAreWrittenOnce() {
        XCTAssertEqual(SheetWords.deleteReservationQuestion, "この予約を削除しますか？")
        XCTAssertEqual(SheetWords.deleteRecordingQuestion, "この録画を削除しますか？")
        XCTAssertEqual(SheetWords.deletePendingQuestion, "送信待ちの予約を削除しますか？")
        XCTAssertEqual(SheetWords.failureTitle, "エラー")
        XCTAssertEqual(RecorderRulesState.failureTitle, SheetWords.failureTitle)

        var reservation = Reservation(id: "0x0001", title: "番組", start: Date(), durationSec: 1800, repeatCode: "1",
                                      broadcastingType: 2, serviceID: 1024, eventID: nil, qualityCode: 100,
                                      recording: false, conflict: false, destination: RecorderDisk.internalID,
                                      creator: "2200")
        XCTAssertEqual(SheetWords.deleteQuestion(of: reservation), "この予約を削除しますか？")
        reservation.kind = .viewing
        XCTAssertEqual(SheetWords.deleteQuestion(of: reservation), "この視聴予約を削除しますか？")
    }
}
