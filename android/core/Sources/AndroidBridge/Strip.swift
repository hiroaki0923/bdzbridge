import Foundation
import RecBridgeModel
import RecorderKit

/// Which line the strip says (`AppModel.Strip`), for its icon.
public enum StripKind: String, Sendable {
    case busy, anotherTookOver, report, demo, blocked, recorderGaveUp, tvNeedsPairing, tvGaveUp, tvDiskAway
}

/// What the strip's button does: of the model's buttons (`AppModel.Offer`), those a strip offers (`Strip.offer`).
public enum StripAction: String, Sendable {
    /// The line stays until it is closed.
    case close
    case leaveDemo
    case reconnect
    /// The sheet that registers with the television again (`RecBridgeApp.registerTVAgain`).
    case registerTV
    case reconnectTV
}

/// The strip at the top of every screen: what the app is doing with a device, or what the reader is to know of
/// now, one thing at a time, chosen and worded by the model with its button (`AppModel.strip`, `Strip.says`,
/// `Strip.offer`), as the iOS strip draws it (`RecorderActivityBar`). The way to the switch that the iOS strip has
/// beside the local network's line is the system's there: Android's way to the permission comes with the permission
/// itself.
public struct StripLine: Sendable {
    /// Which line it is, for its icon; `nil` when the strip has nothing to say.
    public var kind: StripKind?
    public var text: String
    /// Said whole, not cut at three lines: what a sending to a television says can end with what it did to the
    /// other device, the last thing a cut would leave.
    public var inFull: Bool
    /// What its button does, `nil` with none; its word, and whether it may be pressed now (`AppModel.holds`).
    public var action: StripAction?
    public var actionLabel: String
    public var actionEnabled: Bool
}

/// `inSheet` is a sheet's own strip, which leaves out the demo's line, as `recorderActivity(inSheet:)` does on iOS.
public final class StripWindow: Sendable {
    let model: AppModel
    private let inSheet: Bool
    private let shown: Watched<StripLine>

    init(_ model: AppModel, inSheet: Bool = false) {
        self.model = model
        self.inSheet = inSheet
        shown = Watched { StripWindow.line(model, inSheet: inSheet) }
    }

    public func read() async -> StripLine { await shown.read() }
    public func observe(_ listener: some ScreenListener) { shown.watch(listener) }

    /// 閉じる: takes down the line this strip shows, when it is one that stays until it is closed (`AppModel.close`).
    public func close() async {
        await MainActor.run {
            if let line = model.strip(inSheet: inSheet) { model.close(line) }
        }
    }

    /// The line's button in words, 終了 or 再接続 to either device, as the model answers it (`AppModel.act(on:)`).
    /// `action` is the one the screen showed, by its raw value (`StripAction`): nothing is done once the line offers
    /// another, nor while it is held, as the iOS button is pressed only while it is there and not held. 登録 is a sheet
    /// of Kotlin's.
    public func press(_ action: String) async {
        let model = self.model
        let inSheet = self.inSheet
        await MainActor.run { () -> Task<Void, Never>? in
            guard let offer = model.strip(inSheet: inSheet)?.offer, StripAction(offer)?.rawValue == action else {
                return nil
            }
            return pressed(!model.holds(offer)) { await model.act(on: offer) }
        }?.value
    }

    @MainActor
    private static func line(_ model: AppModel, inSheet: Bool) -> StripLine {
        guard let chosen = model.strip(inSheet: inSheet) else {
            return StripLine(kind: nil, text: "", inFull: false, action: nil, actionLabel: "", actionEnabled: true)
        }
        let offer = chosen.offer
        return StripLine(kind: StripKind(chosen), text: chosen.says, inFull: inFull(chosen),
                         action: offer.flatMap(StripAction.init), actionLabel: offer?.label ?? "",
                         actionEnabled: offer.map { !model.holds($0) } ?? true)
    }

    private static func inFull(_ line: AppModel.Strip) -> Bool {
        if case .report(_, let inFull) = line { return inFull }
        return false
    }
}

extension StripKind {
    init(_ line: AppModel.Strip) {
        self = switch line {
        case .busy: .busy
        case .anotherTookOver: .anotherTookOver
        case .report: .report
        case .demo: .demo
        case .blocked: .blocked
        case .recorderGaveUp: .recorderGaveUp
        case .tvNeedsPairing: .tvNeedsPairing
        case .tvGaveUp: .tvGaveUp
        case .tvDiskAway: .tvDiskAway
        }
    }
}

extension StripAction {
    /// The strip's button, by the model's name for it; nil for one a strip never offers.
    init?(_ offer: AppModel.Offer) {
        switch offer {
        case .close: self = .close
        case .leaveDemo: self = .leaveDemo
        case .reconnect: self = .reconnect
        case .registerTV: self = .registerTV
        case .reconnectTV: self = .reconnectTV
        // The tutorial's search and an empty guide's two (`GuideOffer`): never a strip's (`Strip.offer`).
        case .search, .arrangeStations, .everyStation: return nil
        // A reservation by time: offered on the reservations' screen and by an empty guide, never by a strip.
        case .reserveByTime: return nil
        }
    }
}
