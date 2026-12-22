import Foundation

/// The words the Shortcuts action answers with that are the app's own (`BackgroundWork.saying`): in the demo, in a home
/// with no recorder, and with nothing to say of either device. What a sending came to is said in the drivers' sentences
/// (`RecorderDriver.says`, `TVDriver.says`). The action's name and description are the app's, which the system reads
/// from there.
enum ActionWords {
    static let inTheDemo = "サンプルデータの表示中は送りません。"
    static let noRecorder = "レコーダーが設定されていません。"
    static let nothingWaiting = "送信待ちの予約はありません。"
}
