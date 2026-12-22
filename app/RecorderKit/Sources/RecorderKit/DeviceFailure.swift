import Foundation

/// What went wrong, in the terms the rules care about, whichever device said it -- a recorder with a SOAP
/// fault, a television with a JSON error code. The sending of a waiting reservation (`QueueTarget.sentByCreating`),
/// the waking loop and the guide refresh read an error
/// only for what to do about it: wake the device, try again later, hold the request back, tell the reader. So
/// each device's own error says which of these it is (`DeviceError.failure`), and the rules read only that.
public enum DeviceFailure: Sendable, Equatable {
    /// Nothing answered at all. The one failure worth waking a device for, and the one that makes the app give
    /// up on it until the network changes or the reader asks.
    case silent
    /// The device is there and busy with somebody else's request. It said nothing about this one: ask later.
    case busy
    /// The device turned this request down for a reason of its own: asking again gets the same answer.
    case refused(reason: String)
    /// The device cannot do it as it stands -- nowhere to record to, no room for another reservation -- which
    /// is about the device rather than the request: every request would get the same answer.
    case deviceCannot(reason: String)
    /// The device wants the app registered with it first. It is there and answering, so not `silent`.
    case needsPairing
    /// The device has to be switched on before this will work.
    case needsPower
    /// The device has no such reservation or recording: the list the app holds is stale.
    case unknownItem
    /// The device already holds what it was asked to make.
    case alreadyThere
    /// The saved address is not something a request can be sent to, so nothing was.
    case badAddress
    /// An answer, but not one that says anything about the request: no code in it, the wrong shape, a file
    /// the device has not built. Passing, as far as anybody can tell.
    case unexpected(String)

    /// True when the device answered about the request itself and the answer will not change by asking again.
    /// What a waiting reservation is held back for (`QueueTarget.sentByCreating`), with the reason written on it.
    public var turnsTheRequestDown: Bool {
        switch self {
        case .refused, .unknownItem: true
        default: false
        }
    }
}

/// An error from a device, of whichever kind, that can say which `DeviceFailure` it is.
public protocol DeviceError: Error, Sendable {
    var failure: DeviceFailure { get }
    /// What to put in front of the reader.
    var explanation: String { get }
}

extension DeviceFailure {
    /// What to put in front of the reader of any error: a device's own sentence (`DeviceError.explanation`), and any
    /// other error as Swift describes it. The cache's needs no case of its own: `SqliteError` describes itself by
    /// its explanation.
    static func explanation(of error: any Error) -> String {
        (error as? any DeviceError)?.explanation ?? String(describing: error)
    }
}

extension RecorderError: DeviceError {
    /// Nothing answered when the request could not reach the recorder or the answer was not HTTP. A fault
    /// with a UPnP code is the recorder turning the request down -- 402 for a request it will not take, 831 for
    /// a channel it cannot receive -- except 880, which is standby rather than anything about the request, and
    /// 804 and 820, which say the reservation or the recording has gone, a stale list rather than a refusal.
    /// A fault with no code says nothing about the request.
    ///
    /// A fault with a 503 on it is busy whatever code came with it. The client never hands one over
    /// (`RecorderClient.send(_:asking:)` turns every 503 into `busy` first), so that case is only here to keep
    /// the reading whole.
    public var failure: DeviceFailure {
        switch self {
        case .transport, .notHTTP: .silent
        case .busy: .busy
        case .badAddress: .badAddress
        case .notRegistered: .needsPairing
        case .soap(_, _, "880", _): .needsPower
        case .soap(_, 503, _, _): .busy
        case .soap(_, _, "804", _), .soap(_, _, "820", _): .unknownItem
        case .soap(_, _, .some, _): .refused(reason: explanation)
        case .soap, .badResponse, .unexpectedAnswer, .guideFileMissing, .guideFileUnreadable, .notARecorder:
            .unexpected(explanation)
        }
    }
}
