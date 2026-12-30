import Foundation
import RecorderKit

/// The words the sheets of a programme, a reservation and a recording say alike, for each sheet to lay out: the labels
/// of their rows, the headings of what is said of the programme, the line while a reservation is being recorded and the
/// button that deletes one, a viewing reservation's name and its delete, the questions before a delete and the title of
/// a report of what went wrong, the buttons of the question before a delete and of a report, and how a mode, a repeat
/// and a reservation's repeat are worded. What only one sheet says is that sheet's state's. OK and キャンセル are also
/// those of the screens' alerts and questions that have none of their own, and 削除する that of the question before one
/// delete on the lists, on a programme's page and on the keyword conditions' list; 録画先 and ジャンル also head the
/// recordings' menu that narrows (`RecordingsState`), and the form for a new keyword condition
/// (`RecorderRuleSheetState`) says 録画モード, 録画先, ジャンル and キャンセル as well.
public enum SheetWords {
    public static let station = "放送"
    public static let starts = "開始"
    public static let length = "長さ"
    public static let genre = "ジャンル"
    public static let quality = "録画モード"
    public static let repeating = "毎回録画"
    public static let disk = "録画先"

    /// The button that closes a sheet, a line, or the bar of a finished job, and what it is called for a screen reader.
    public static let close = "閉じる"

    /// The headings of the programme's summary and of the rest that is said of it.
    public static let summaryHeading = "番組内容"
    public static let detailsHeading = "詳細"

    /// Said in red while the reservation is being recorded.
    public static let recordingLine = "録画中です"
    public static let deleteReservationLabel = "予約を削除"

    /// A viewing reservation (視聴予約) by its name, and its delete with the question before it: the programme's sheet
    /// and the reservation's say it alike, and never 予約を削除, which deletes a recording.
    public static let viewingName = "視聴予約"
    public static let deleteViewingLabel = "視聴予約を削除"
    public static let deleteViewingQuestion = "この視聴予約を削除しますか？"

    /// The buttons of the question before a delete, 削除する and キャンセル, and the one of a report, OK.
    public static let confirmDeleteLabel = "削除する"
    public static let cancelLabel = "キャンセル"
    public static let okLabel = "OK"

    /// The questions before a recording reservation, a recording and a waiting row are deleted, and the title of the
    /// report of what went wrong: the sheets, the reservations' and the recordings' lists and a programme's page say
    /// them alike, and the keyword conditions' list and form say エラー too (`RecorderRulesState.failureTitle`).
    static let deleteReservationQuestion = "この予約を削除しますか？"
    static let deleteRecordingQuestion = "この録画を削除しますか？"
    static let deletePendingQuestion = "送信待ちの予約を削除しますか？"
    static let failureTitle = "エラー"

    /// The question a device's own answer puts before a reservation is made all the same (`Reserved.asks`), with its
    /// yes, and the titles of what a reservation came to where it waits and where its device had more to say of one
    /// made: the programme's sheet and the one that reserves by time say them alike.
    static let allTheSameQuestion = "それでも予約しますか？"
    static let allTheSameLabel = "それでも予約"
    static let keptTitle = "送信待ちにしました"
    static func saidTitle(_ device: DeviceSlot) -> String { "\(device.label)の予約" }

    /// The question before `reservation` is deleted: a viewing reservation's own, or a recording reservation's.
    static func deleteQuestion(of reservation: Reservation) -> String {
        reservation.kind == .viewing ? deleteViewingQuestion : deleteReservationQuestion
    }

    /// What the question before a delete says under its title: when and what, then what the delete does, in the
    /// list's words when it is asked from the list (`fromTheList`).
    @MainActor
    static func deleteMessage(of reservation: Reservation, fromTheList: Bool) -> String {
        "\(Format.dateTime.string(from: reservation.start)) \(reservation.title)\n"
            + reservation.whatDeletingDoes(fromTheList: fromTheList)
    }

    /// The same of a waiting row: when and what, then what deleting it does.
    static func deleteMessage(of waiting: PendingReservation) -> String {
        "\(Format.dateTime.string(from: waiting.request.start)) \(waiting.request.title)\n" + waiting.whatDeletingDoes
    }

    /// A mode in the words a picker offers it in (`Codes.qualityLabel`), or its name where the table has none: the
    /// sheets' pickers, and the settings' 既定の録画モード.
    public static func qualityLabel(_ name: String) -> String { Codes.qualityLabel[name] ?? name }

    /// A repeat in the words a picker offers it in (`Codes.repeatLabel`), or its name where the table has none.
    public static func repeatLabel(_ name: String) -> String { Codes.repeatLabel[name] ?? name }

    /// A reservation's repeat as its row says it: しない where its code is none the tables know.
    public static func repeatShown(_ reservation: Reservation) -> String {
        Codes.repeatLabel[reservation.repeatName ?? ""] ?? "しない"
    }
}
