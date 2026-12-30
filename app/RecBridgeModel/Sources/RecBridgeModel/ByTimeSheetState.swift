import Foundation
import Observation
import RecorderKit

/// The sheet that reserves a station by time, with no programme of the guide behind it (時刻を指定して予約), as the
/// reader works it: where the reservation goes, the station, the start and the end, the repeat, the recorder's mode
/// and disk, the one question or answer up at a time (`Ask`), and the request of its own that is out. The screen lays
/// it out and hands this the reader's presses.
///
/// What a device takes is its driver's: the times it turns away (`ReservationTimes.whyNot`), the repeats
/// (`RecorderDriver.repeats(byTimeAt:)`, `TVDriver.repeats(byTimeAt:)`), and the question whether to make one over
/// recordings it overlaps on its station (`Reserved.asks`). The stations offered are the device's own: for
/// the recorder the guide's, which holds what a recorder's tuners receive, and for the television the ones it lists
/// itself, never the guide's, which can be the recorder's of another subscription. What a television last listed is
/// kept on the phone (`AppModel.savedTVStations`), shown at once and read again. Those the reader hid are offered for
/// neither.
///
/// What a device that goes takes with it is told by the state itself, with nothing for a screen to follow: the disk
/// picked of a recorder let go of, and a question about a device whose lists were let go of since it was put up.
@MainActor
@Observable
public final class ByTimeSheetState {
    @ObservationIgnored private let model: AppModel

    /// Starts at the mode chosen in the settings, and choosing another here is for this reservation only.
    public var quality: String
    /// The repeat picked, by its name. A start that is not offered it puts it back on none.
    public var repeating = "none"
    /// The first second of the minute it starts in (`choose(start:)`).
    public private(set) var start: Date
    /// The end as a time of day, in seconds from midnight in Japan: which day it is on follows from the start.
    private var endsAt: Int
    private var chosenDevice: DeviceSlot?
    private var chosenBroadcasting: String
    private var chosenStation: Int?
    /// The recorder's disk picked, and how many times the recorder's lists had been let go of by then.
    private var pickedDisk: (id: String, letGo: Int)?

    /// A station offered: its service id, and what the device's own list or the guide calls it.
    public struct Station: Equatable, Sendable, Identifiable {
        public var serviceID: Int
        public var name: String
        public var id: Int { serviceID }
    }

    /// The device and the broadcasting type stations are of.
    private struct Place: Equatable {
        var device: DeviceSlot
        var broadcasting: String
    }

    /// The stations read last, for the place they were read for, and why there are none where there are none.
    private struct Listed {
        var place: Place
        var stations: [Station]
        var none: String?
    }
    private var listed: Listed?

    /// What the one question or answer is for.
    public enum Ask {
        /// 予約する: the device and the times as they stood at the press, and the recorder's disk as picked, nil where
        /// there was none to pick.
        case reserve(DeviceSlot, ReservationTimes, disk: String?)
        /// It overlaps others on its station, or making it would stop others from recording, which the row's
        /// reason says: whether to make it all the same.
        case asks(PendingReservation)
        /// The reservation is waiting instead of made, and the sentence for why.
        case kept(String)
        /// Made, and what its device had to say of it.
        case said(String, DeviceSlot)
        case failed(String)
    }

    /// What is up, with how many times the lists of the device it is about had been let go of as it was put up.
    private var up: (ask: Ask, device: DeviceSlot, letGo: Int)?
    /// The line of the request while it is out, under which nothing can be pressed and the sheet cannot be closed:
    /// what it came to is said here.
    public private(set) var requestLine: String?
    /// Set once the sheet is to close: the screen closes it.
    public private(set) var done = false

    /// Opens on the next full hour for an hour, on the guide's broadcasting type and its first station.
    public init(model: AppModel, now: Date = Date()) {
        self.model = model
        quality = model.defaultQuality
        chosenBroadcasting = model.broadcasting
        let hour = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600 + 3600)
        start = hour
        endsAt = Self.timeOfDay(hour + 3600)
    }

    // MARK: - where it goes

    /// The device the reservation goes to: the one picked while there is one to pick, and otherwise the first. Nil
    /// where there is none: no recorder with a guide to name its stations, and no television.
    public var device: DeviceSlot? {
        let devices = model.byTimeDestinations
        return chosenDevice.flatMap { devices.contains($0) ? $0 : nil } ?? devices.first
    }

    /// The two devices, where there is a choice.
    public var destinationChoices: [DeviceSlot]? {
        let devices = model.byTimeDestinations
        return devices.count > 1 ? devices : nil
    }

    /// The one device, said as a value, where there is none.
    public var destinationAlone: String? { destinationChoices == nil ? device?.label : nil }

    /// Said in place of the form where the recorder is the only device and the guide has no station to offer for it.
    public var needsTheGuide: String? {
        device == nil && model.offersByTime ? ByTimeWords.needsTheGuide : nil
    }

    /// The reader picked another device. A repeat it does not offer goes back to none.
    public func choose(_ device: DeviceSlot) {
        chosenDevice = device
        dropTheRepeatNotOffered()
    }

    // MARK: - the station

    /// The broadcasting types to pick from: for the recorder the ones the guide offers, for the television the ones a
    /// television's stations are listed by.
    public var types: [String] {
        guard let device else { return [] }
        return device == .tv ? TVDriver.broadcastingTypes : GuideRefresh.offeredTypes(model.counts)
    }

    /// The type picked, or the first where the device does not have it.
    public var broadcasting: String {
        types.contains(chosenBroadcasting) ? chosenBroadcasting : types.first ?? chosenBroadcasting
    }

    public func choose(broadcasting: String) {
        guard broadcasting != self.broadcasting else { return }
        chosenBroadcasting = broadcasting
        chosenStation = nil
    }

    private var place: Place? { device.map { Place(device: $0, broadcasting: broadcasting) } }

    /// The stations of the type, in the device's order or the reader's: none until they are read (`load`).
    public var stations: [Station] {
        guard let listed, listed.place == place else { return [] }
        return listed.stations
    }

    /// The station picked, or the first where it is not among them.
    public var station: Station? { stations.first { $0.serviceID == chosenStation } ?? stations.first }

    public func choose(station serviceID: Int) { chosenStation = serviceID }

    /// Why there is no station to pick, in the station's place: that they are being read, or what the reading came to.
    public var stationsSay: String? {
        guard device != nil, stations.isEmpty else { return nil }
        guard let listed, listed.place == place, let none = listed.none else { return ByTimeWords.readingStations }
        return none
    }

    /// Under the station for every type but 地上デジタル. Neither device says which stations the home is subscribed to
    /// before a reservation is made. It says what holds on either device: the recorder was seen to take one by time on
    /// a station the home is not subscribed to, and a television has not been asked for one.
    public var subscriptionNote: String? {
        device != nil && broadcasting != "td" ? ByTimeWords.subscriptionNote : nil
    }

    /// What the stations are read again for: another device or type, the cache or the demo changing under the sheet,
    /// and the television attached again, which could not be asked before.
    public struct Source: Equatable, Sendable {
        var device: DeviceSlot?
        var broadcasting: String
        var counts: GuideCounts?
        var demo: Bool
        var televisionAttached: Int
    }

    public var source: Source {
        Source(device: device, broadcasting: broadcasting, counts: model.counts[broadcasting], demo: model.demo,
               televisionAttached: device == .tv ? model.tv?.session.timesAttached ?? 0 : 0)
    }

    /// Reads the stations of the type picked: for the screen to run as the source changes (`source`). A television's
    /// are shown as they are kept, and then as the television lists them now. What comes back once the reader has moved
    /// on is of another place, and is not shown.
    public func load() async {
        guard let place else { return }
        let guides = await model.stationsForByTime(broadcasting: place.broadcasting)
        guard place == self.place else { return }
        guard place.device == .tv else {
            list(guides.stations, at: place, none: ByTimeWords.noStationInTheGuide(place.broadcasting),
                 hidden: guides.hidden)
            return
        }
        if let kept = model.savedTVStations[place.broadcasting], !kept.isEmpty {
            list(kept.map(Station.init), at: place, none: ByTimeWords.noStationOnTheTelevision(place.broadcasting),
                 hidden: guides.hidden)
        }
        await model.readTVStations(of: place.broadcasting)
        guard place == self.place else { return }
        let kept = model.savedTVStations[place.broadcasting]
        list((kept ?? []).map(Station.init), at: place,
             none: kept == nil ? ByTimeWords.stationsNotRead : ByTimeWords.noStationOnTheTelevision(place.broadcasting),
             hidden: guides.hidden)
    }

    /// Shows `stations` but the hidden, with why there are none where none is left.
    private func list(_ stations: [Station], at place: Place, none: String, hidden: Set<Int>) {
        let shown = stations.filter { !hidden.contains($0.serviceID) }
        let why = stations.isEmpty ? none : ByTimeWords.allHidden(place.broadcasting)
        listed = Listed(place: place, stations: shown, none: shown.isEmpty ? why : nil)
    }

    // MARK: - the times

    /// The first minute still ahead: the earliest start there is to pick.
    public static func earliestStart(now: Date = Date()) -> Date { ReservationTimes.wholeMinute(now) + 60 }

    /// The reader picked a start: its whole minute, and never one that is not ahead. The end keeps its time of day. A
    /// repeat not offered for the new start, another weekday's for one, goes back to none.
    public func choose(start picked: Date, now: Date = Date()) {
        start = max(ReservationTimes.wholeMinute(picked), Self.earliestStart(now: now))
        dropTheRepeatNotOffered()
    }

    /// The end: on the start's day where its time of day is after the start's, and otherwise on the next.
    public var end: Date { start + TimeInterval(durationSec) }

    /// The reader picked an end. Its time of day is what is read of it, in Japan.
    public func choose(end picked: Date) { endsAt = Self.timeOfDay(ReservationTimes.wholeMinute(picked)) }

    /// From the start to the end; 0 where they are the same time of day, which is no length.
    var durationSec: Int { (endsAt - Self.timeOfDay(start) + Self.day) % Self.day }

    private static let day = 24 * 3600

    private static func timeOfDay(_ date: Date) -> Int {
        let seconds = Int(date.timeIntervalSince1970.rounded(.down)) + RecorderTime.timeZone.secondsFromGMT(for: date)
        return ((seconds % day) + day) % day
    }

    private var times: ReservationTimes? {
        guard let station else { return nil }
        return ReservationTimes(broadcasting: broadcasting, serviceID: station.serviceID, stationName: station.name,
                                start: start, durationSec: durationSec)
    }

    /// The line under the times: the length in minutes, with an end on the next day said, or why they cannot be
    /// reserved, as a warning. A start that passed while the sheet was open is one.
    public struct TimesLine: Equatable, Sendable {
        public var says: String
        public var warning: Bool
    }

    public func timesLine(now: Date = Date()) -> TimesLine {
        if durationSec == 0 { return TimesLine(says: ReservationTimes.noLength, warning: true) }
        if start <= now { return TimesLine(says: ByTimeWords.startHasPassed, warning: true) }
        return TimesLine(says: ByTimeWords.length(durationSec, endsTheNextDay: endsTheNextDay), warning: false)
    }

    private var endsTheNextDay: Bool { Self.timeOfDay(start) + durationSec >= Self.day }

    // MARK: - how it records

    /// What the reservation can be given, as the device's driver offers it for the start: never the repeat by the
    /// programme's name.
    public var repeatOptions: [String] {
        device == .tv ? TVDriver.repeats(byTimeAt: start) : RecorderDriver.repeats(byTimeAt: start)
    }

    private func dropTheRepeatNotOffered() {
        if !repeatOptions.contains(repeating) { repeating = "none" }
    }

    /// The modes a picker offers; on a television none, and its one mode is `qualityAlone`.
    public var qualities: [String] { device == .recorder ? RecorderDriver.recordsIn : [] }
    public var qualityAlone: String? { device == .tv ? ProgramSheetState.televisionsQuality : nil }

    /// 録画先 as the programme's sheet says it (`AppModel.newDiskRow`); nil on a television.
    public var disk: AppModel.DiskRow? { device == .recorder ? model.newDiskRow(chosen: chosenDisk) : nil }

    /// The disk picked, kept as picked though it is no longer offered, as the programme's sheet keeps it
    /// (`ProgramSheetState.chosenDisk`), and gone with the recorder it was picked of.
    public var chosenDisk: String? {
        get { pickedDisk.flatMap { $0.letGo == model.timesLetGo(of: .recorder) ? $0.id : nil } }
        set { pickedDisk = newValue.map { ($0, model.timesLetGo(of: .recorder)) } }
    }

    // MARK: - 予約する

    /// Whether 予約する is held, and drawn faint: with no station, with times that cannot be reserved, while the
    /// device works -- but for a recorder being woken, as on the programme's sheet -- and while the request is out.
    public func holdsReserving(now: Date = Date()) -> Bool {
        guard let device, station != nil else { return true }
        return timesLine(now: now).warning || requestLine != nil
            || (device == .tv ? model.isBusy(for: .tv) : model.working)
    }

    public var holdsTheSheet: Bool { requestLine != nil }

    /// 予約する: asked first. With a disk picked and let go of since, what the yes would do is done at once, the
    /// question promising what the driver is about to refuse. A press that comes in after the start has passed, before
    /// the button is drawn held, is said why.
    public func reserve(now: Date = Date()) {
        guard let device, let times, requestLine == nil else { return }
        guard !holdsReserving(now: now) else {
            if start <= now { put(.failed(ByTimeWords.startHasPassed), about: device) }
            return
        }
        if device == .recorder, let gone = chosenDisk, !RecorderDisk.offers(gone, with: model.usbDisk) {
            send(times, to: device, disk: gone)
            return
        }
        let named = device == .tv ? nil : chosenDisk ?? (model.diskChoices.isEmpty ? nil : RecorderDisk.internalID)
        put(.reserve(device, times, disk: named), about: device)
    }

    // MARK: - the question or the answer

    private func put(_ ask: Ask, about device: DeviceSlot) { up = (ask, device, model.timesLetGo(of: device)) }

    /// What is up. A question about a device whose lists were let go of since goes with them, and so does the one that
    /// names a disk no longer offered; what a request came to stays until it is read.
    var ask: Ask? {
        guard let up else { return nil }
        let letGo = up.letGo != model.timesLetGo(of: up.device)
        switch up.ask {
        case .reserve(_, _, let disk): return letGo || disk.map { !offers($0) } ?? false ? nil : up.ask
        case .asks: return letGo ? nil : up.ask
        case .kept, .said, .failed: return up.ask
        }
    }

    private func offers(_ disk: String) -> Bool { RecorderDisk.offers(disk, with: model.usbDisk) }

    /// The question or the answer up, as the screens draw it.
    public var asked: AppModel.Asked<Ask>? {
        ask.map { asked in
            let action: String? = switch asked {
            case .reserve: ByTimeWords.reserveLabel
            case .asks: SheetWords.allTheSameLabel
            case .kept, .said, .failed: nil
            }
            return AppModel.Asked(asked, key: String(describing: asked), title: title(for: asked),
                                  message: message(for: asked), action: action.map { ($0, false) })
        }
    }

    private func title(for asked: Ask) -> String {
        switch asked {
        case .reserve(.recorder, _, _) where model.offline: ByTimeWords.keepingQuestion
        case .reserve: ByTimeWords.question
        case .asks: SheetWords.allTheSameQuestion
        case .kept: SheetWords.keptTitle
        case .said(_, let device): SheetWords.saidTitle(device)
        case .failed: SheetWords.failureTitle
        }
    }

    private func message(for asked: Ask) -> String {
        switch asked {
        case .reserve(let device, let times, let named):
            let mode = device == .tv ? TVDriver.recordsIn : quality
            let disk = named.map { " · " + model.diskLabel($0) } ?? ""
            let confirming = device == .tv ? TVDriver.confirming : RecorderDriver.confirming(away: model.offline)
            let how = "\(SheetWords.qualityLabel(mode)) · \(SheetWords.repeatLabel(repeating))" + disk
            return [Self.named(times), how, confirming].joined(separator: "\n")
        case .asks(let held): return held.question ?? held.problem ?? ""
        case .kept(let why): return why.asABody
        case .said(let said, _), .failed(let said): return said.asABody
        }
    }

    /// The station, and from when until when with the length.
    private static func named(_ times: ReservationTimes) -> String {
        let end = times.start + TimeInterval(times.durationSec)
        let tomorrow = timeOfDay(times.start) + times.durationSec >= day
        return "\(times.stationName)\n\(Format.dateTime.string(from: times.start)) 〜 "
            + (tomorrow ? ByTimeWords.nextDay : "") + Format.time.string(from: end)
            + "（\(Format.duration(times.durationSec))）"
    }

    /// The reader pressed the button that does something (the action of `asked`).
    public func act(on asked: Ask) {
        switch asked {
        case .reserve(let device, let times, let named): send(times, to: device, disk: named)
        case .asks(let held):
            let device = held.target
            request(under: line(TVDriver.sendingLine, or: RecorderDriver.sendingLine, on: device), on: device) {
                await self.model.consent(to: held, askedForJustNow: true)
            }
        case .kept, .said, .failed: break
        }
    }

    /// The reader pressed the button that closes (the closing of `asked`). A no to making it all the same takes the row
    /// off the phone, and leaves the form as it was.
    public func close(_ asked: Ask) {
        switch asked {
        case .kept, .said: done = true
        case .asks(let held): Task { await model.decline(held, askedForJustNow: true) }
        case .reserve, .failed: break
        }
    }

    /// The question or the answer has gone from the screen, after whichever button was pressed.
    public func askClosed() { up = nil }

    // MARK: - the request

    /// The reservation, sent with the disk the question named, or the internal disk where it named none. The mode and
    /// the repeat are read now, as the question showed them. After a disk that cannot be had the sheet goes back to the
    /// internal disk, named, as the programme's does.
    private func send(_ times: ReservationTimes, to device: DeviceSlot, disk named: String?) {
        let (quality, repeating) = (quality, repeating)
        let sent = named ?? RecorderDisk.internalID
        request(under: line(TVDriver.reservingLine, or: RecorderDriver.reservingLine, on: device), on: device) {
            let came = await self.model.reserve(at: times, on: device, quality: quality, repeating: repeating,
                                                disk: sent)
            if device == .recorder, self.model.diskCannotBeHad(sent) { self.chosenDisk = RecorderDisk.internalID }
            return came
        }
    }

    private func line(_ television: String, or recorder: String, on device: DeviceSlot) -> String {
        device == .tv ? television : RecorderDriver.line(recorder, withATelevisionSaved: model.tv != nil)
    }

    private func request(under line: String, on device: DeviceSlot,
                         _ work: @escaping @MainActor () async -> Reserved?) {
        requestLine = line
        Task {
            let came = await work()
            requestLine = nil
            say(came, on: device)
        }
    }

    /// What it came to: a case of the result to a case of the question or answer. Made closes the sheet, after what
    /// there is to say of it, and so does kept, the row then being on the reservations' tab.
    private func say(_ came: Reserved?, on device: DeviceSlot) {
        switch came {
        case nil: break
        case .made(nil)?: done = true
        case .made(let more?)?: put(.said(more, device), about: device)
        case .asks(let held)?: put(.asks(held), about: device)
        case .waiting(_, let why)?: put(.kept(why), about: device)
        case .notDone(let why)?: put(.failed(why), about: device)
        }
    }
}

extension ByTimeSheetState: Identifiable {}

private extension ByTimeSheetState.Station {
    init(_ station: TVListedStation) { self.init(serviceID: station.serviceID, name: station.name) }
}

/// The words of the sheet that reserves by time, and of the ways to it. What it says as the other sheets do -- 予約先, the
/// mode, the disk, the repeat -- is `SheetWords`' and `ProgramSheetState`'s, and what a device turns away its driver's.
public enum ByTimeWords {
    /// The sheet's title, and what every way to it is called (`AppModel.Offer.reserveByTime`).
    public static let title = "時刻を指定して予約"
    @MainActor public static let destination = ProgramSheetState.destination
    /// 放送 is the kind of broadcast here, as on the keyword condition's form.
    @MainActor public static let broadcasting = RecorderRuleSheetState.scopeLabel
    public static let station = "局"
    public static let starts = SheetWords.starts
    public static let ends = "終了"
    public static let reserveLabel = "予約する"

    static let question = "この時刻で録画予約しますか？"
    static let keepingQuestion = "この予約を送信待ちにしますか？"
    static let nextDay = "翌日 "

    static let startHasPassed = "開始時刻を過ぎています。これからの時刻を選んでください。"
    static func length(_ seconds: Int, endsTheNextDay: Bool) -> String {
        Format.duration(seconds) + (endsTheNextDay ? "（終了は翌日）" : "")
    }

    static let subscriptionNote = "契約していない局は、予約できても、視聴できる録画にはなりません。"
    static let readingStations = "局の一覧を読み込んでいます"
    static let stationsNotRead = "テレビから局の一覧を読み取れませんでした。テレビの電源と接続を確かめて、もう一度開いてください。"
    static func noStationOnTheTelevision(_ broadcasting: String) -> String {
        "テレビに\(Codes.broadcastingInSentence(broadcasting))の局がありません。"
    }
    static func noStationInTheGuide(_ broadcasting: String) -> String {
        "番組表に\(Codes.broadcastingInSentence(broadcasting))の局がありません。"
    }
    static func allHidden(_ broadcasting: String) -> String {
        "\(Codes.broadcastingInSentence(broadcasting))の局をすべて非表示にしています。"
    }
    static let needsTheGuide = "レコーダーに時刻を指定して予約するには、番組表が必要です。番組表を取得してから、もう一度開いてください。"
}
