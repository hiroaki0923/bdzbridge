import Foundation

/// What the app asks of a television's JSON API: a case for each use the app has of a method, with the service it is
/// sent to, the method, and the versions it is sent in. The one place these are written: the client takes every request
/// from here (`ScalarClient`), and the report of what a television speaks looks for the same (`TVCapabilities`). Only
/// what that report asks of every service, `getVersions` and `getMethodTypes`, is not here, being no use of one.
///
/// A use and not a method, since one method serves several, each in versions of its own: the stations and the
/// recordings are both `getContentList`, and a reservation made, one made by its times and one changed are all
/// `addSchedule`.
///
/// Which of the versions a television has is learned by asking, from the newest on, and by its answer alone: the next
/// older is asked once one is answered as not there (`ScalarError.versionNotThere`). It is not read from the
/// television's own list of its methods (`getMethodTypes`): a television was seen to list a version of a method and
/// answer it with an error, so what it answers is what counts, and a connect would have one more thing to ask.
enum TVCall: Hashable, CaseIterable, Sendable {
    /// The services the app sends to, by the name in their address.
    enum Service: String, CaseIterable, Sendable {
        case system, recording, avContent, accessControl
    }

    // What needs no registration, and the registration itself.
    case power, interface, supportedFunctions, recordingStatus, remoteKeys, register
    /// The USB disk.
    case disk
    /// The list of what the television is set to record.
    case reservations
    /// The question a reservation is checked with before it is made.
    case clash
    /// A reservation made: of a programme, by its id, and by its times alone.
    case create, createByTimes
    /// The repeat of a reservation changed in place.
    case change
    case deleteReservation
    /// The stations of one kind of broadcast.
    case stations
    /// The recordings on the USB disk.
    case recordings
    /// How many recordings there are: asked by the tests of a real television alone.
    case recordingsCount
    case protectRecording, deleteRecording
    /// A recording played, or a station switched to.
    case play

    var service: Service {
        switch self {
        case .power, .interface, .supportedFunctions, .remoteKeys, .disk: .system
        case .recordingStatus, .reservations, .clash, .create, .createByTimes, .change, .deleteReservation: .recording
        case .stations, .recordings, .recordingsCount, .protectRecording, .deleteRecording, .play: .avContent
        case .register: .accessControl
        }
    }

    var method: String {
        switch self {
        case .power: "getPowerStatus"
        case .interface: "getInterfaceInformation"
        case .supportedFunctions: "getSystemSupportedFunction"
        case .recordingStatus: "getRecordingStatus"
        case .remoteKeys: "getRemoteControllerInfo"
        case .register: "actRegister"
        case .disk: "getStorageList"
        case .reservations: "getScheduleList"
        case .clash: "getConflictScheduleList"
        case .create, .createByTimes, .change: "addSchedule"
        case .deleteReservation: "deleteSchedule"
        case .stations, .recordings: "getContentList"
        case .recordingsCount: "getContentCount"
        case .protectRecording: "setDeleteProtection"
        case .deleteRecording: "deleteContent"
        case .play: "setPlayContent"
        }
    }

    /// The versions the app sends it in, newest first: never empty.
    var versions: [String] {
        switch self {
        case .disk, .create: ["1.1"]
        case .change: ["1.2"]
        case .reservations, .deleteReservation, .recordingsCount: ["1.1", "1.0"]
        case .recordings: ["1.5", "1.2", "1.0"]
        case .power, .interface, .supportedFunctions, .recordingStatus, .remoteKeys, .register, .clash, .createByTimes,
             .stations, .protectRecording, .deleteRecording, .play: ["1.0"]
        }
    }

    /// The version it is asked in first, and the only one of most.
    var newest: String { versions[0] }

    /// The version asked in after `version` is answered as not there, nil where the app has none older.
    func older(than version: String) -> String? {
        versions.firstIndex(of: version).flatMap { versions.dropFirst($0 + 1).first }
    }

    /// Whether a television that lists its reservations in `version` lists and takes them by their times: 1.0, whose
    /// rows carry no programme id (`TVScheduleRow.listedByTimes`), and beside which a reservation is made by its times
    /// (`createByTimes`).
    static func reservesByTimes(listingIn version: String) -> Bool { version == "1.0" }

    /// Its answer is not what the method gives.
    var unreadable: ScalarError { .unreadable(method: method) }
}
