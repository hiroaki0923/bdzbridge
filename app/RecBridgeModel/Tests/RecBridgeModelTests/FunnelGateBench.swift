import Foundation
import RecorderKit
import RecorderKitTesting
import XCTest
@testable import RecBridgeModel

/// What the tests of the operations' funnel start from: the kinds of request the recorder's fake is asked for, by name,
/// and a flag a test's own task sets.
@MainActor
class FunnelGateBench: XCTestCase {
    /// What the recorder is asked, as its fake on the bench names a kind of request: a SOAP action, or a file by its
    /// name. Named once: a name misspelt in a test that looks for nothing having been asked would pass.
    enum Kind {
        static let reservations = "X_GetRecordScheduleList"
        static let recordings = "X_GetTitleList"
        static let conditions = "X_GetPrefRecSettingList"
        static let changeRecording = "X_UpdateTitle"
        static let deleteRecording = "X_DeleteTitle"
        static let playback = "X_PlayControlTitle"
        /// What playing asks while it waits for a recorder it has turned on.
        static let playStatus = "X_GetPlayStatus"
        static let power = "X_PowerControl"
        static let addCondition = "X_CreatePrefRecSetting"
        static let removeCondition = "X_DeletePrefRecSetting"
        static let freeSpace = "X_HDLnkGetRecordDestinationInfo"
        static let clashes = "X_GetConflictList"
        static let details = "X_GetTitleDetail"
        /// What a connect asks first, and the check before an operation.
        static let description = "description.xml"
        /// The guide's files in the order they are fetched: 地上デジタル, BS, CS, BS4K.
        static let guide = ["EPG_TRDEPG_FILE.dat", "EPG_BSEPG_FILE.dat", "EPG_CSEPG_FILE.dat", "EPG_ADVBSDEPG_FILE.dat"]
    }

    /// Whether what a test set going has come back, for a test that does not wait for it to.
    @MainActor
    final class Back {
        var came = false
    }
}
