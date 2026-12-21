import Foundation
import RecorderKit

public extension BulkJob {
    /// What the bar says of a job under way: `削除中 3 / 12`.
    var progressLine: String { "\(verb)中 \(Format.count(done)) / \(Format.count(total))" }
    /// Beside it, once 中止 was pressed and the recording in hand is being finished.
    static let stopping = "中止します…"
    /// The bar's button that stops a job under way, and what the one that closes the bar once it is over is called
    /// for a screen reader.
    static let stopLabel = "中止"
    static let closeLabel = SheetWords.close
    /// Under a job under way, since nothing can say it once the reader has gone: the job finishes the recording it
    /// is on and waits there.
    static let pausesAway = "アプリを離れると一時停止し、戻ると再開します"

    /// Why the device stopped the run, or kept it from beginning, in the sentence the driver handed back with the
    /// stop, once the job is over. Silence has none: what the job's outcome says says it.
    var whyItStopped: String? { finished ? stopped?.said?.asABody : nil }

    /// The first few recordings a finished job passed over, each with why (`Skip.said`).
    var passedOver: [Skip] { finished ? Array(skipped.prefix(3)) : [] }
}

public extension BulkJob.Skip {
    /// Why the job passed the recording over, as a line of the bar.
    var said: String { "・" + reason.asABody }
}
