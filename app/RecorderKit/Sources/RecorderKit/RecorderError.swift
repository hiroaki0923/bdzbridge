import Foundation

public enum RecorderError: Error, Equatable, Sendable {
    /// The recorder rejected the request: HTTP status plus the UPnP `errorCode` from the SOAP fault.
    case soap(action: String, status: Int, code: String?, body: String)
    /// Something below HTTP went wrong: no route, refused connection, timeout.
    case transport(String)
    /// An answer that was not XML at all, usually a wrong path or a different device on that port.
    case badResponse(status: Int)
    /// A well-formed answer without what was asked for in it, or not in the shape the BDZ-FBT4100 gives it:
    /// most likely another model of the series, answering a call it shares in a way of its own.
    case unexpectedAnswer(action: String)
    /// The recorder answered, but not with the guide file asked for. A BDZ-FBT4100 answers 500 here while
    /// it has no file to give: after the box is restarted or its channels are re-scanned, the files are
    /// gone until it builds them again, which it does in the small hours. A BDZ-ZW1500, which has no 4K tuners,
    /// answers the same for the 4K files for good (`GuideRefresh`).
    case guideFileMissing(name: String, status: Int)
    /// The recorder gave the guide file asked for, or the logos', and it does not decode: what the decoder met.
    case guideFileUnreadable(GuideError)
    case notHTTP
    /// The recorder was reached but is not the one we expect.
    case notARecorder(host: String)
    /// The recorder answered 503 to the request and to both tries after it: it is busy with another one, from
    /// the official app or another phone, or from a second client in this app. `action` is the SOAP action, or
    /// the file asked for.
    case busy(action: String)
    /// The saved address is not something a URL can be built on, so nothing was sent. Not silence: the
    /// recorder was never asked, and waking it would not make the address any better.
    case badAddress(host: String)
    /// The recorder answered HTTP 403: it has not let this device in as one of its clients (［ホームサーバー設定］,
    /// docs/xsrs-api.md, クライアント機器の登録), and answers it nothing until the reader registers it there. `as`
    /// is the name the client gives itself, which the recorder's lists show it by (`Soap.clientInfo`); nil for
    /// none.
    case notRegistered(as: String?)

    /// What to put in front of the reader. Japanese, because this is the text the app shows; the code and
    /// the action stay in it so that a report of it can be looked up in docs/xsrs-api.md.
    public var explanation: String {
        switch self {
        case .soap(let action, let status, let code, _):
            switch code {
            case "402": "レコーダーがこの要求を受け付けませんでした (402: \(action))"
            case "804": "この予約はレコーダーにありません (804: \(action))"
            case "820": "この録画はレコーダーにありません (820: \(action))"
            // Seen on a BDZ-FBT4100 deleting a protected recording on a USB disk: the door's own sentence, for a row
            // read before the recording was protected on the recorder's screen.
            case "877" where action == "X_DeleteTitle": RecorderDriver.protectedCannotBeDeleted
            // Seen on a BDZ-FBT4100 creating a reservation that follows a programme on a pay channel the box
            // is not subscribed to; the same request without the programme's id is accepted. Recording it by
            // time would only capture a scrambled stream, so there is nothing to offer instead.
            case "831": "このチャンネルは受信できないため、番組を指定した予約はできません。"
                        + "契約状況やアンテナの設定を確かめてください (831: \(action))"
            case "880": "レコーダーがスタンバイ状態です。先に電源を入れてください (880: \(action))"
            case .some(let code): "レコーダーがエラーを返しました (\(code): \(action), HTTP \(status))"
            case nil: "レコーダーが HTTP \(status) を返しました (\(action))"
            }
        case .transport: "レコーダーに接続できませんでした。電源とネットワーク接続を確かめてください"
        case .badResponse(let status): "レコーダーから正しい応答がありませんでした (HTTP \(status))"
        case .unexpectedAnswer(let action): "レコーダーの応答を読み取れませんでした (\(action))"
        // Not a fault, and the reader has nothing to do: the same for every type, so said once for all of them
        // (`RecorderDriver.guideFailed`), with no file or status in it (`docs/epg-format.md`).
        case .guideFileMissing:
            "レコーダーの番組表ファイルがまだできていません。ふつうは数時間から一晩で作り直され、取得できるようになります。"
        case .guideFileUnreadable: "レコーダーから受け取った番組表ファイルを読み取れませんでした"
        case .notHTTP: "レコーダーの応答を解釈できませんでした"
        case .notARecorder(let host): "\(host) はソニー製レコーダーとして応答しませんでした"
        case .busy(let action):
            "レコーダーがほかの要求を処理していて、応答できませんでした。"
                + "しばらくしてから、もう一度お試しください (503: \(action))"
        case .badAddress(let host):
            "「\(host)」はレコーダーのアドレスとして使えません。"
                + "設定の「レコーダー」にある「IP アドレス」に、192.168.1.10 のような形で入力し直してください。"
        // Where it is registered, by the menus' own names, and by which name the device is listed there.
        case .notRegistered(let name):
            "レコーダーにこの端末が登録されていません。レコーダーの［設定］＞［通信設定］＞［ホームサーバー設定］＞"
                + "［未登録機器一覧］で\(name.map { "「\($0)」" } ?? "この端末")を登録してください"
        }
    }

}

public extension RecorderError {
    /// Runs a read the app can do without -- the firmware version, the free space and the disk in the USB slot,
    /// which are only shown, and the MAC, which is only kept for later -- and lets nothing out of it but silence.
    ///
    /// A BDZ-FBT4100 answers every call this package makes, but the rest of the series need not, or not in the
    /// same shape. A recorder that refuses such a read, or gives an answer that cannot be read, is there, and
    /// the value is merely not known: nil. Silence is still thrown, since it says the recorder is not there, and
    /// so is a retired client's refusal to send (`DeviceLetGo`): nothing was asked, and the value is not
    /// unknown but not this recorder's to know.
    ///
    /// The read runs on the caller's actor, as if it had been written out in place.
    static func silenceOnly<T>(isolation: isolated (any Actor)? = #isolation,
                               _ read: () async throws -> T) async throws -> T? {
        do {
            return try await read()
        } catch let error as any DeviceError where error.failure == .silent {
            throw error
        } catch let error as DeviceLetGo {
            throw error
        } catch {
            return nil
        }
    }
}
