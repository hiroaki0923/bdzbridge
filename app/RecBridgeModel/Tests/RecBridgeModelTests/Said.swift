import Foundation
@testable import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

// MARK: - what the recorder is asked

/// What the recorder is asked, as its fake on the bench names a kind of request: a SOAP action, or a file by its
/// name. Named once, for the bench's own helpers and for the tests that keep no list of their own: a name
/// misspelt in a test that looks for nothing having been asked would pass.
enum Ask {
    /// What a connect asks first, and the check before an operation.
    static let description = "description.xml"
    /// The first call a connect makes after the description, which a recorder that has not let the device in
    /// refuses.
    static let firmware = "X_GetFirmwareVersion"
    static let reservations = "X_GetRecordScheduleList"
    static let create = "X_CreateRecordSchedule"
    static let recordings = "X_GetTitleList"
    /// What is asked of one recording before it is deleted, and the text a scan for duplicates reads.
    static let details = "X_GetTitleDetail"
    static let deleteRecording = "X_DeleteTitle"
    static let changeRecording = "X_UpdateTitle"
    static let freeSpace = "X_HDLnkGetRecordDestinationInfo"
    /// The USB slot.
    static let slot = "X_GetMediaInfo"
    /// The internal disk's own size, asked by the same action beside its free space (`RecorderDriver.internalSize`).
    static let ownDisk = "X_GetMediaInfo HDD"
    /// What a client asks, once, to find the port of the guide's files before its first.
    static let portOfTheGuide = "Browse"
    /// The guide's files in the order they are fetched: 地上デジタル, BS, CS, BS4K.
    static let guide = ["EPG_TRDEPG_FILE.dat", "EPG_BSEPG_FILE.dat", "EPG_CSEPG_FILE.dat", "EPG_ADVBSDEPG_FILE.dat"]
    /// The stations' logos, each asked for after its type's guide was stored, in the same order.
    static let logos = ["EPG_TRDLOGO_FILE.dat", "EPG_BSLOGO_FILE.dat", "EPG_CSLOGO_FILE.dat",
                        "EPG_ADVBSDLOGO_FILE.dat"]
}

// MARK: - what the app says

/// What the app says about the recorder, in the words the reader sees: literals, so that a sentence moved from
/// one type to another is still the same sentence, and one changed by a character is caught.
enum Said {
    static let notConnected = "レコーダーに接続していません。「再接続」を押してから、もう一度お試しください。"
    static let mayHaveArrived = "送信の途中でレコーダーの応答がなくなりました。届いている場合もあるため、"
        + "送り直していません。再接続してから一覧で確かめてください。"
    /// What silence on playback, a pause, a stop or the power says: something was sent, and it may have arrived.
    static let instructionMayHaveArrived = "指示の途中でレコーダーの応答がなくなりました。"
        + "届いている場合もあるため、送り直していません。テレビの画面で確かめてください。"
    /// What a keyword condition's delete says of one not in the list read before it as the screen showed it.
    static let conditionNotInList = "この条件はレコーダーのおまかせ・まる録の一覧に見つかりませんでした。"
        + "レコーダーで変更された場合も含みます。一覧を更新しました。"
    static let anotherAnswered = "別のレコーダーが応答したため、この操作は行っていません。"
        + "一覧を読み直しますので、確かめてからもう一度お試しください。"
    static let cacheNotMadeOver = "この端末内のデータベースに書き込めなかったため、接続を中断しました。"
        + "少し待ってから、もう一度お試しください。"
    /// What the strip says while another recorder has taken the last one's place and the app is connected.
    static let anotherTookOver = "別のレコーダーが応答したため、一覧を読み直しました。"
        + "操作の途中だった場合は、確かめてからやり直してください。"
    /// Written on the rows of the phone's queue, beside the hold it says (`.forAnotherRecorder`), by which they
    /// are counted.
    static let heldForAnotherRecorder = "別のレコーダーに切り替わったため、送らずに残しています。"
        + "「もう一度送る」を選ぶと、いまのレコーダーに送ります。"
    /// Written on a row of the phone's queue whose create met silence, which holds it for the reader.
    static let heldAfterSilence = "予約の登録中にレコーダーの応答がなくなりました。届いている場合もあるため、"
        + "自動では送り直しません。予約一覧で確かめ、届いていなければ「もう一度送る」を選んでください。"
    static func heldBack(_ count: Int) -> String {
        "別のレコーダーに切り替わったため、送信待ちの予約 \(count) 件は送らずに残しています。予約タブから送り直せます"
    }
    static let anotherAnsweredWithNoScreen = "これまでとは別のレコーダーが応答したため、"
        + "送信待ちの予約はそのまま残しています。アプリを開いて確かめてください。"
    /// Said of a reservation kept on the phone because the recorder was not there.
    static let keptForTheRecorder = "レコーダーに送れなかったため、予約をこの端末に保存しました。"
        + "次にレコーダーにつながったときに送ります。予約タブで削除できます。"
    static let gone = "この予約はレコーダーの予約一覧に見つかりませんでした。一覧を更新しました。"
    static let couldNotBeConfirmed = "予約できたか確かめられませんでした。予約タブで確かめてください。"
    static let foundThere = "レコーダーにはこの番組の予約がすでにありました。"
    static let notKnownThere = "レコーダーの予約が多いため、この予約が届いているか一覧で確かめられませんでした。送っていません。"
        + "レコーダー本体の予約一覧で確かめ、届いていなければ、この送信待ちの予約を削除してから番組表で予約し直してください。"
    static let notKnownThereUnread = "レコーダーの予約一覧を読めなかったため、この予約が届いているか確かめられませんでした。"
        + "送っていません。少し待ってから、もう一度送ってください。"
    static let renumbered = "レコーダー側で予約が変更されていました。一覧を更新したので、もう一度お試しください。"
    static let stillRecording = "録画中のため削除できません。番組が終わるまでお待ちください。"
    static let protectedCannotBeDeleted = "保護されているため削除できません。先に保護を解除してください。"
    static let notInTheTables = "この録画モードと毎回録画の組み合わせは、レコーダーに送れません。"
    static let slotWaitGivenUp = "録画先のディスクの確認を中断したため、送っていません。"
    static let changeRecording = "録画中の予約は変更できません。"
    static let changeEnded = "放送が終わった予約は変更できません。"
    static let changeNotReflected = "変更がレコーダーの予約一覧に反映されていません。一覧を更新しました。"
    static let goneAfterAChange = "レコーダーは変更を受け付けたと答えましたが、この予約が一覧に見つかりません。"
        + "レコーダー本体の予約一覧で確かめてください。"

    // What became of the queue (`PendingQueue.Outcome.summary`), a sentence for each way a reservation went:
    // about the first by its title, and how many more went that way. Here, and not in the tests that look at
    // them, so that a rewording is one edit. `naming` is the device's word, for a home with a television saved
    // beside the recorder, where each sentence says which device it is about (`says(naming:)`); with none the
    // sentence is the one a home with a recorder alone reads.
    static func sent(_ title: String, andOthers others: Int = 0, naming device: String? = nil) -> String {
        device.map { "送信待ちだった\(naming(title, others))を\($0)に予約しました" }
            ?? "送信待ちだった\(naming(title, others))を予約しました"
    }
    static func alreadyThere(_ title: String, andOthers others: Int = 0, naming device: String? = nil) -> String {
        device.map { "\(naming(title, others))は\($0)にすでに予約がありました" }
            ?? "\(naming(title, others))はすでに予約されていました"
    }
    static func expired(_ title: String, andOthers others: Int = 0, naming device: String? = nil) -> String {
        device.map { "\($0)宛の\(naming(title, others))は放送が終わっていたため、送らずに削除しました" }
            ?? "\(naming(title, others))は放送が終わっていたため、送らずに削除しました"
    }
    static func refused(_ title: String, andOthers others: Int = 0, naming device: String? = nil) -> String {
        device.map { "\(naming(title, others))は\($0)に予約できませんでした。理由は予約タブにあります" }
            ?? "\(naming(title, others))はレコーダーに予約できませんでした。理由は予約タブにあります"
    }
    static func deferred(_ title: String, andOthers others: Int = 0, naming device: String? = nil) -> String {
        device.map { "\(naming(title, others))は\($0)に送れなかったため、次の機会にもう一度送ります" }
            ?? "\(naming(title, others))は送れなかったため、次の機会にもう一度送ります"
    }
    /// What a delete of a waiting row says when a sending made the reservation first: on the recorder, which
    /// is named whether or not a television is saved, or on the device named.
    static func madeBeforeItsDelete(_ title: String, on device: String = "レコーダー") -> String {
        "「\(title)」は、削除する前に\(device)に予約されていました。取り消すときは、\(device)の予約を削除してください。"
    }
    private static func naming(_ title: String, _ others: Int) -> String {
        others == 0 ? "「\(title)」" : "「\(title)」ほか \(others) 件"
    }

    // The package's own, which do not move: by what they are called there.
    static let noAnswer = RecorderError.transport("").explanation
    static func fault(_ code: Int, _ action: String) -> String {
        RecorderError.soap(action: action, status: 500, code: "\(code)", body: "").explanation
    }
    static func busy(_ action: String) -> String { RecorderError.busy(action: action).explanation }
}
