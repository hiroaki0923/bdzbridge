import Foundation
import XCTest
@testable import RecBridgeModel
@testable import RecorderKit

/// The question or report up on a screen as one value (`AppModel.Asked`), and the words the questions and reports of
/// the sheets and the lists share, written once (`SheetWords`).
@MainActor
final class AskedTests: XCTestCase {
    /// What a state's own functions say goes into the value each where it belongs: the button that does something
    /// keeps its word, its role and its hold, none of them swapped for another, and the button that closes keeps its
    /// own word; with no button that does something, there is none, whatever hold was given.
    func testAnActionKeepsItsRoleAndItsHoldAndTheCloseItsWord() {
        let question = AppModel.Asked("subject", key: "k", title: "t", message: "m", action: ("a", true), held: true,
                                      closing: "c")
        XCTAssertEqual(question.subject, "subject")
        XCTAssertEqual(question.key, "k")
        XCTAssertEqual(question.title, "t")
        XCTAssertEqual(question.message, "m")
        XCTAssertEqual(question.action, .init(label: "a", destructive: true, held: true))
        XCTAssertEqual(question.closing, "c")

        let plain = AppModel.Asked("subject", key: "k", title: "t", message: "m", action: ("a", false), closing: "c")
        XCTAssertEqual(plain.action, .init(label: "a", destructive: false, held: false), "held without being given")

        let report = AppModel.Asked("subject", key: "k", title: "t", message: "m", action: nil, held: true,
                                    closing: "c")
        XCTAssertNil(report.action)
        XCTAssertEqual(report.closing, "c")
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
