import XCTest
@testable import RecorderKit
import RecorderKitTesting

/// What became of the queue, in words: the sentences a home with one device has always read, and the same
/// with the device named, for a home with two.
final class QueueSentenceTests: XCTestCase {
    private let one = [pending("朝の番組", eventID: 1)]
    private let three = [pending("昼の番組", eventID: 2), pending("夕方の番組", eventID: 3),
                         pending("夜の番組", eventID: 4)]

    /// Each way a row can go has its sentence, about the first row by its title and the others by their
    /// number. With no device named it is the sentence as it has always read, and `summary` is that form;
    /// named, the device's word is in every one of them. The device going silent is said only after another
    /// sentence, and no other stop is said at all. What was held before, and nothing at all, say nothing.
    func testEachSentenceWithNoDeviceNamedAndWithOne() {
        let silent = SendingStop.silent(afterSending: true)
        var watching = pending("夜の番組", eventID: 4, target: .tv)
        watching.kind = .viewing
        let watched = [watching]
        let sentences: [(name: String, outcome: PendingQueue.Outcome, unnamed: String?, named: String?)] = [
            ("sent", PendingQueue.Outcome(slot: .tv, sent: one),
             "送信待ちだった「朝の番組」を予約しました", "送信待ちだった「朝の番組」をテレビに予約しました"),
            ("three sent", PendingQueue.Outcome(slot: .tv, sent: three),
             "送信待ちだった「昼の番組」ほか 2 件を予約しました",
             "送信待ちだった「昼の番組」ほか 2 件をテレビに予約しました"),
            ("found there already", PendingQueue.Outcome(slot: .tv, alreadyThere: one),
             "「朝の番組」はすでに予約されていました", "「朝の番組」はテレビにすでに予約がありました"),
            ("over", PendingQueue.Outcome(slot: .tv, expired: one),
             "「朝の番組」は放送が終わっていたため、送らずに削除しました",
             "テレビ宛の「朝の番組」は放送が終わっていたため、送らずに削除しました"),
            ("a viewing reservation begun, beside one over", PendingQueue.Outcome(slot: .tv, expired: watched + one),
             "「朝の番組」は放送が終わっていたため、送らずに削除しました。"
                + "視聴予約「夜の番組」は放送が始まっていたため、送らずに削除しました",
             "テレビ宛の「朝の番組」は放送が終わっていたため、送らずに削除しました。"
                + "テレビ宛の視聴予約「夜の番組」は放送が始まっていたため、送らずに削除しました"),
            ("refused now", PendingQueue.Outcome(slot: .tv, refused: one),
             "「朝の番組」はレコーダーに予約できませんでした。理由は予約タブにあります",
             "「朝の番組」はテレビに予約できませんでした。理由は予約タブにあります"),
            ("passed over", PendingQueue.Outcome(slot: .tv, deferred: one),
             "「朝の番組」は送れなかったため、次の機会にもう一度送ります",
             "「朝の番組」はテレビに送れなかったため、次の機会にもう一度送ります"),
            ("sent, then silence", PendingQueue.Outcome(slot: .tv, sent: one, stopped: silent),
             "送信待ちだった「朝の番組」を予約しました。"
                + "途中でレコーダーの応答がなくなったため、残りは次につながったときに送ります",
             "送信待ちだった「朝の番組」をテレビに予約しました。"
                + "途中でテレビの応答がなくなったため、残りは次につながったときに送ります"),
            ("silence alone", PendingQueue.Outcome(slot: .tv, stopped: silent), nil, nil),
            ("sent, then the registration wanted", PendingQueue.Outcome(slot: .tv, sent: one, stopped: .needsPairing),
             "送信待ちだった「朝の番組」を予約しました", "送信待ちだった「朝の番組」をテレビに予約しました"),
            ("sent, then nothing said of two rows", PendingQueue.Outcome(slot: .tv, sent: one, stopped: .saysNothing),
             "送信待ちだった「朝の番組」を予約しました", "送信待ちだった「朝の番組」をテレビに予約しました"),
            ("nowhere to record to",
             PendingQueue.Outcome(slot: .tv, stopped: .cannotRecord(reason: "録画先がありません")), nil, nil),
            ("only what was held before", PendingQueue.Outcome(slot: .tv, held: one), nil, nil),
            ("nothing", PendingQueue.Outcome(slot: .tv), nil, nil),
        ]
        for sentence in sentences {
            XCTAssertEqual(sentence.outcome.says(naming: nil), sentence.unnamed, sentence.name)
            XCTAssertEqual(sentence.outcome.summary, sentence.unnamed, sentence.name)
            XCTAssertEqual(sentence.outcome.says(naming: "テレビ"), sentence.named, sentence.name)
        }
    }

    /// What the device said of the rows it made comes straight after the sentence for what was sent and before
    /// every other, each as the device worded it and in the order made, joined as the rest are. So it is with
    /// no device named and with one: the device's word is not put into a sentence that is the device's own.
    func testWhatTheDeviceSaidOfTheRowsItMadeComesAfterTheSentenceForWhatWasSent() {
        let marked = "「朝の番組」はほかの予約と重なっていて、録画されないことがあります"
        let cost = "「夜の番組」を予約したため、視聴予約「サンプル音楽館」（11/1 21:00）がほかの予約と重なりました"
        let outcome = PendingQueue.Outcome(slot: .tv, sent: one + three, remarks: [marked, cost],
                                           expired: [pending("終わった番組", eventID: 5)],
                                           alreadyThere: [pending("すでにある番組", eventID: 8)],
                                           stopped: .silent(afterSending: true))

        XCTAssertEqual(outcome.summary, [
            "送信待ちだった「朝の番組」ほか 3 件を予約しました", marked, cost,
            "「すでにある番組」はすでに予約されていました",
            "「終わった番組」は放送が終わっていたため、送らずに削除しました",
            "途中でレコーダーの応答がなくなったため、残りは次につながったときに送ります",
        ].joined(separator: "。"))
        XCTAssertEqual(outcome.says(naming: "テレビ"), [
            "送信待ちだった「朝の番組」ほか 3 件をテレビに予約しました", marked, cost,
            "「すでにある番組」はテレビにすでに予約がありました",
            "テレビ宛の「終わった番組」は放送が終わっていたため、送らずに削除しました",
            "途中でテレビの応答がなくなったため、残りは次につながったときに送ります",
        ].joined(separator: "。"))
        XCTAssertEqual(PendingQueue.Outcome(slot: .tv, sent: one, remarks: [marked]).says(naming: "テレビ"),
                       "送信待ちだった「朝の番組」をテレビに予約しました。" + marked)
    }

    /// The sentences come in one order whatever the rows' own -- sent, found there already, over, refused
    /// now, passed over, and the silence last -- and are joined with a full stop. The word is whatever is
    /// handed in: a recorder's round is named as a television's is.
    func testTheSentencesComeInOneOrderJoinedWithAFullStop() {
        let outcome = PendingQueue.Outcome(slot: .recorder, sent: one, expired: [pending("終わった番組", eventID: 5)],
                                           refused: [pending("断られた番組", eventID: 6)],
                                           deferred: [pending("見送った番組", eventID: 7)], held: three,
                                           alreadyThere: [pending("すでにある番組", eventID: 8)],
                                           stopped: .silent(afterSending: false))

        XCTAssertEqual(outcome.summary, [
            "送信待ちだった「朝の番組」を予約しました",
            "「すでにある番組」はすでに予約されていました",
            "「終わった番組」は放送が終わっていたため、送らずに削除しました",
            "「断られた番組」はレコーダーに予約できませんでした。理由は予約タブにあります",
            "「見送った番組」は送れなかったため、次の機会にもう一度送ります",
            "途中でレコーダーの応答がなくなったため、残りは次につながったときに送ります",
        ].joined(separator: "。"))
        XCTAssertEqual(outcome.says(naming: "レコーダー"), [
            "送信待ちだった「朝の番組」をレコーダーに予約しました",
            "「すでにある番組」はレコーダーにすでに予約がありました",
            "レコーダー宛の「終わった番組」は放送が終わっていたため、送らずに削除しました",
            "「断られた番組」はレコーダーに予約できませんでした。理由は予約タブにあります",
            "「見送った番組」はレコーダーに送れなかったため、次の機会にもう一度送ります",
            "途中でレコーダーの応答がなくなったため、残りは次につながったときに送ります",
        ].joined(separator: "。"))
    }
}
