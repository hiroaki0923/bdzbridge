import Foundation

/// What went wrong with a television, read as the rules read a device's failures (`DeviceFailure`).
public enum ScalarError: Error, Equatable, Sendable {
    /// Nothing answered: no route, refused, timed out.
    case transport(String)
    /// The saved address is not one a URL can be built on, so nothing was sent.
    case badAddress(host: String)
    /// An HTTP status other than the 200 every answer comes with, errors included. 401 is the registration's
    /// call for a PIN, 403 a request that needs a registration and carried none that works. A 404 to a key, at
    /// both places a television takes one (`ScalarClient.keyPaths`), is a television that has no such place.
    case http(status: Int, method: String)
    /// The method's own error, `{"error": [code, message]}`, with the method and the version it came from:
    /// the same code means different things in different methods.
    case rpc(method: String, version: String, code: Int, message: String)
    /// An answer that is not the JSON the method gives.
    case unreadable(method: String)
    /// The device at the address says it is not a television.
    case notATelevision(host: String)
    /// Nothing is registered with the television, so nothing that needs a registration can be asked.
    case notRegistered
    /// A SOAP fault with a UPnP error code, from the one request that is no JSON-RPC: a key of the remote, sent as
    /// IRCC (`ScalarClient.sendKey`). The action, and the code the fault carried.
    case fault(action: String, code: Int)

    /// What it means for the rules. Only the codes seen from the methods this app calls are told apart:
    /// 40005 (the television is off where the method needs it on), 41222 (the same programme reserved a second
    /// time), 41200 (a reservation id the television no longer has) and 41001 (a recording's uri it does not
    /// list). Any other code is not taken for a refusal of the request: an unknown answer holds nothing back for
    /// good. What a create's own codes say of a reservation is read where one is sent (`TVDriver.refusals`): a
    /// code means that in that method alone.
    ///
    /// A UPnP fault is the other way round: whatever its code, the television turned the request down, as a
    /// recorder's fault with a code is read (`RecorderError.failure`). No television has been seen to answer a
    /// key so, and no code of it is told apart yet.
    public var failure: DeviceFailure {
        switch self {
        case .transport: .silent
        case .badAddress: .badAddress
        case .http(401, _), .http(403, _), .notRegistered: .needsPairing
        case .http(503, _): .busy
        // No place to take a key at, as error 12 is no method: every key would get the same answer.
        case .http(404, "X_SendIRCC"): .deviceCannot(reason: explanation)
        case .rpc(_, _, 40005, _): .needsPower
        case .rpc(_, _, 41222, _): .alreadyThere
        case .rpc(_, _, 41200, _), .rpc(_, _, 41001, _): .unknownItem
        // The method, in the version asked, is not one the television has: an older one. Every request would get
        // the same answer (`versionNotThere`).
        case .rpc(_, _, 12, _), .rpc(_, _, 14, _): .deviceCannot(reason: explanation)
        case .fault: .refused(reason: explanation)
        case .http, .rpc, .unreadable, .notATelevision: .unexpected(explanation)
        }
    }

    public var explanation: String {
        switch self {
        case .transport: "テレビに接続できませんでした。テレビの電源とネットワーク接続を確かめてください"
        case .badAddress(let host): "「\(host)」はテレビのアドレスとして使えません"
        case .http(401, _), .http(403, _), .notRegistered:
            "テレビへの登録が必要です。設定の「テレビ」から登録してください"
        case .http(404, "X_SendIRCC"):
            "このテレビは、RecBridge が使う方式での\(Self.feature(of: "X_SendIRCC", version: "1"))に対応していません"
        case .http(let status, let method): "テレビが HTTP \(status) を返しました (\(method))"
        case .rpc(_, _, 40005, _): "テレビの電源が入っていないため、操作できませんでした"
        case .rpc(_, _, 41020, _): "録画用の USB ハードディスクが見つかりません"
        case .rpc(let method, let version, 12, _), .rpc(let method, let version, 14, _):
            "このテレビは、RecBridge が使う方式での\(Self.feature(of: method, version: version))に対応していません"
        case .rpc(let method, _, let code, _), .fault(action: let method, let code):
            "テレビがエラーを返しました (\(code): \(method))"
        case .unreadable(let method): "テレビの応答を読み取れませんでした (\(method))"
        case .notATelevision(let host): "\(host) はテレビとして応答しませんでした"
        }
    }
}

extension ScalarError: DeviceError {}

extension ScalarError {
    /// Whether the television said that it has not the method in the version asked: error 12 (No Such Method),
    /// which it gives for a method it has in no version, and which a 2014 set was taken to give for any version it
    /// lacks, or 14 (Unsupported Version), which a 2015 set gave for a method it has in other versions
    /// (`getContentList` 1.5, where it lists 1.0 and 1.2). Either is an older television, to be asked in an older
    /// version where the app has one, and what it cannot do said in words (`failure`, `explanation`).
    var versionNotThere: Bool {
        if case .rpc(_, _, let code, _) = self { return code == 12 || code == 14 }
        return false
    }
}

extension ScalarError {
    /// What a method does, or the action that presses a key, in words for a sentence about a television that does
    /// not have it. One with no words of its own is named in brackets, with the space that goes between its letters
    /// and the kana after them.
    static func feature(of method: String, version: String) -> String {
        switch method {
        case "getScheduleList": "予約一覧の読み取り"
        case "addSchedule" where version == "1.2": "予約の変更"
        case "addSchedule": "予約"
        case "deleteSchedule": "予約の削除"
        case "getConflictScheduleList": "予約の重なりの確認"
        case "getContentList", "getContentCount": "録画一覧の読み取り"
        case "deleteContent": "録画の削除"
        case "setDeleteProtection": "録画の保護"
        case "setPlayContent": "録画の再生と局の切り替え"
        case "getRecordingStatus": "録画中かどうかの確認"
        case "getStorageList": "USB ハードディスクの確認"
        case "X_SendIRCC": "リモコンの操作"
        default: "操作 (\(method)) "
        }
    }
}
