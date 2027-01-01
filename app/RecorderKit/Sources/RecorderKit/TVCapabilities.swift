import Foundation

/// What a television says it speaks, for the services the app sends to: the versions of each, and its methods with
/// their versions. A television the app does not work with as it is -- an older one answers error 12 or 14 to a
/// version it does not have -- is understood from this, which the reader can copy from the settings and send on. Asked
/// with no registration, and nothing is changed: `getInterfaceInformation`, `getPowerStatus`, `getRecordingStatus`,
/// `getSystemSupportedFunction`, and `getVersions` and `getMethodTypes` of each service.
///
/// A list of methods does not say whether a version answers, nor what its rows are made of -- a television was seen
/// to list `getScheduleList` 1.0 and answer it with error 7 -- and support for a model is built on both. So where
/// the app holds a registration for the television, the reads the app makes are tried with it too, in each version
/// the app may send them in (`Trial`). Reads alone: nothing is made, changed or lit, and nothing of what the rows
/// say is in the report, only what they are made of.
///
/// What it comes to for the reader is said first, a line for each thing the app does with a television
/// (`summary`), decided from what was read alone; the rest is the detail under it in the copied text (`report`).
///
/// Where its keys go is read as well, with no registration: what its description names, and what a GET of each
/// place a key is sent to is answered with (`keysGo`, `keyPlaces`). A television takes them at one of two
/// spellings, and which one is learned only by pressing a key (`ScalarClient.keyPaths`).
public struct TVCapabilities: Sendable, Equatable {
    public struct Method: Sendable, Equatable {
        public var name: String
        public var version: String
        /// The parameters' and the results' types, as the television writes them.
        public var parameters: [String]
        public var results: [String]
    }

    public struct Service: Sendable, Equatable {
        public var name: String
        public var versions: [String]
        public var methods: [Method]
        /// Why the service could not be read, nil when it was.
        public var failure: String?
    }

    /// One read the app makes, tried in one version, and what came of it, by kinds and counts alone: no title, no
    /// station, no uri, no time, nothing of what is recorded or reserved.
    public struct Trial: Sendable, Equatable {
        public var label: String
        /// Which of the app's reads it is, and the version it was sent in: nil and empty for the note that the rest
        /// were not tried.
        public var read: Read?
        public var version = ""
        /// Whether it was sent: not the question, where no station was read to ask it of.
        public var asked = true
        /// Why nothing was read, nil when something was.
        public var failure: String?
        /// The same said briefly, for the summary: `エラー 12`, `HTTP 403`, `応答なし`.
        public var cause: String?
        /// The code of the method's own error, where that was the failure: 12 or 14 is a version the television
        /// has not, after which the app asks in the next (`ScalarError.versionNotThere`).
        public var code: Int?
        /// The rows the answer held, and how many of them the app's own reader takes.
        public var rows = 0
        public var taken = 0
        /// Each field of the rows with the type its value came as, nested ones by their path (`TVCapabilities.fields`).
        public var fields: [String] = []
        /// The forms of the start and of the uri, and the values of the fields that take only a few.
        public var forms: [String] = []
    }

    /// The reads the app makes of a television with the registration, each tried in the versions it may be sent in.
    public enum Read: Sendable, Equatable {
        /// The USB disk.
        case disk
        case reservations
        /// The recordings on the USB disk.
        case recordings
        /// The stations of one kind of broadcast, by its code (`Codes.broadcasting`): `td`, `bs` or `cs`.
        case stations(String)
        /// The question a reservation is checked with before it is made.
        case clash

        /// What the app sends for it: its service, its method and the versions it is tried in.
        var call: TVCall {
            switch self {
            case .disk: .disk
            case .reservations: .reservations
            case .recordings: .recordings
            case .stations: .stations
            case .clash: .clash
            }
        }

        public var method: String { call.method }

        /// What a trial of it in `version` is called in the report.
        func label(in version: String) -> String {
            switch self {
            case .disk, .reservations: "\(method) \(version)"
            case .recordings: "\(method) \(version)（録画）"
            case .stations(let code): "\(method) \(version)（\(Codes.broadcastingLabel[code] ?? code)の局）"
            case .clash: "\(method) \(version)（アプリが送る予約の形で）"
            }
        }
    }

    /// What a GET of one place a key is sent to was answered with (`keyPlaces`).
    public struct KeyPlace: Sendable, Equatable {
        public var path: String
        /// The status it was answered with, nil where none came.
        public var status: Int?
        /// What came back, as the report says it: the status, `応答なし`, or why nothing came.
        public var answer: String

        /// As the report has it: `/sony/ircc → 405`.
        public var said: String { "\(path) → \(answer)" }
    }

    public var model: String?
    public var interfaceVersion: String?
    /// What `getPowerStatus` and `getRecordingStatus` said, or why they could not be read.
    public var power: String?
    public var recordingStatus: String?
    /// Whether `getSystemSupportedFunction` gives a MAC to wake it by, which the app also knows it again by: said
    /// as there or not, never the MAC.
    public var wakeOnLAN: String?
    /// Where the television's description (`descriptionPath`) says a key of its remote goes: the path of its IRCC
    /// service's `controlURL`, and nothing else of the description; or why that could not be read.
    public var keysGo: String?
    /// What a GET of each place a key is sent to (`ScalarClient.keyPaths`) was answered with, by its status alone.
    public var keyPlaces: [KeyPlace] = []
    public var services: [Service]
    /// The reads tried with the registration, nil where none was: `untried` says why.
    public var trials: [Trial]?
    /// Why no read was tried, where `trials` is nil.
    public var untried = Untried.notRegistered

    /// Why the app's reads were not tried. They carry the registration, which goes to the television saved alone.
    public enum Untried: Sendable, Equatable {
        /// The app holds no registration for the television.
        case notRegistered
        /// Another television answers at the address, by its MAC.
        case another
        /// What answers there did not say which television it is.
        case unheard

        /// As a line of the summary has it, in its note.
        var note: String {
            switch self {
            case .notRegistered: "テレビの登録がないため"
            case .another: "別の機器が応答したため"
            case .unheard: "追加したテレビか確かめられなかったため"
            }
        }

        /// As the copied text has it.
        var said: String {
            switch self {
            case .notRegistered: "このテレビの登録が無いため、していません"
            case .another: "追加したテレビとは別の機器が応答したため、していません"
            case .unheard: "追加したテレビか確かめられなかったため、していません"
            }
        }
    }

    /// Where a television serves its description, which lists its IRCC service among others.
    public static let descriptionPath = "/sony/webapi/ssdp/dd.xml"

    /// The services asked of: those the app sends to.
    public static let servicesAsked = TVCall.Service.allCases.map(\.rawValue)

    /// The methods the app sends, whose types the report spells out; the others are listed by name and version.
    public static let methodsSent = Set(TVCall.allCases.map(\.method))

    /// The fields whose values are said, distinct, in a trial: those that take only a few words.
    static let fieldsOfFewValues = ["type", "repeatType", "overlapStatus", "recordingStatus", "quality", "mounted"]

    /// The whole of it as text, to be copied: the app's version first (`app`), what the television is (`about`) and
    /// what it can do (`summary`), and under a line that says what follows is the detail, all the rest of what was
    /// read -- the recording status, the MAC, where the keys go, each service with its versions, the methods the app
    /// sends with their types and the rest by name and version, and last the reads tried.
    public func report(app: String) -> String {
        var lines = ["RecBridge \(app)"] + about.map(\.said) + [""] + summary.map(\.said)
        lines += ["", Self.detailsDivider,
                  "録画の状態: \(recordingStatus ?? "読めませんでした")",
                  "Wake-on-LAN の MAC: \(wakeOnLAN ?? "読めませんでした")",
                  "リモコンの送り先（機器の説明）: \(keysGo ?? "読めませんでした")",
                  "リモコンの送り先の応答: "
                      + (keyPlaces.isEmpty ? "読めませんでした" : keyPlaces.map(\.said).joined(separator: "、"))]
        for service in services {
            lines.append("")
            if let failure = service.failure {
                lines.append("\(service.name): \(failure)")
                continue
            }
            lines.append("\(service.name) \(service.versions.joined(separator: " "))")
            let sent = service.methods.filter { Self.methodsSent.contains($0.name) }
            for method in sent {
                lines.append("  \(method.name) \(method.version) (\(method.parameters.joined(separator: ", ")))"
                             + " → (\(method.results.joined(separator: ", ")))")
            }
            let others = service.methods.filter { !Self.methodsSent.contains($0.name) }
                .map { "\($0.name) \($0.version)" }
            if !others.isEmpty { lines.append("  ほか: " + others.joined(separator: ", ")) }
        }
        lines.append("")
        guard let trials else {
            lines.append("読み取りの試し: \(untried.said)")
            return lines.joined(separator: "\n")
        }
        lines.append("読み取りの試し（登録を使い、読むだけです。番組名や局名は含みません）")
        for trial in trials {
            if let failure = trial.failure {
                lines.append("\(trial.label): \(failure)")
                continue
            }
            lines.append("\(trial.label): \(trial.rows) 行、アプリが読めたのは \(trial.taken) 行")
            if !trial.fields.isEmpty { lines.append("  項目: " + trial.fields.joined(separator: ", ")) }
            lines += trial.forms.map { "  " + $0 }
        }
        return lines.joined(separator: "\n")
    }

    /// The line in the copied text between the summary and the detail under it.
    static let detailsDivider = "―― 以下は、お問い合わせ用の詳細です ――"
}

// MARK: - the summary: what the television can do, by what was read

extension TVCapabilities {
    /// One line of the summary: what it is about, what is said of it, and what that goes by (`note`): the method and
    /// the version, the cause, or the reason.
    public struct Line: Sendable, Equatable, Hashable {
        public var label: String
        public var value: String
        public var note: String?

        public init(label: String, value: String, note: String? = nil) {
            self.label = label
            self.value = value
            self.note = note
        }

        /// As the copied text has it: `label: value（note）`, or `label: value` with no note.
        public var said: String { "\(label): \(value)" + (note.map { "（\($0)）" } ?? "") }
    }

    /// What the television is: its model, with the version of its interface, and its power, as it said them.
    public var about: [Line] {
        [Line(label: "機種", value: (model ?? "読めませんでした") + (interfaceVersion.map { "（\($0)）" } ?? "")),
         Line(label: "電源", value: power ?? "読めませんでした")]
    }

    /// Each thing the app does with a television, and whether it does it with this one, decided from what was read
    /// and nothing else, by the rules the app sends by. The value is one of a few words, and the note says what it
    /// goes by: the method and the version, and why where it is not done.
    ///
    /// A read tried with the registration (`trials`) is said as read or not (`読めます`, `一部だけ読めます` where
    /// the app's reader took only some of the rows, `読めません`), in the version the app would end on: it asks in
    /// the next of its versions only after 12 or 14 (`ScalarError.versionNotThere`), as `ScalarClient.schedules()`
    /// and `recordings()` do. With none tried such a line says that it was not looked at (`調べていません`) and why
    /// (`untried`), and so where the trials stopped before it. What the app only sends and never tries --
    /// a reservation made, changed or deleted, a recording protected or deleted -- is said by whether the
    /// television lists the method in the version the app sends (`機能があります`, `機能が見当たりません`): a
    /// television was seen to list a method and answer it with an error, so that is not proof, and is worded so.
    /// A service whose methods could not be read leaves that `分かりません`. A write the app makes only after a read
    /// or a question that cannot be made cannot be made either (`できません`): the question a reservation is checked
    /// with is no line of its own, and is said only where it stops a reservation.
    public var summary: [Line] {
        [Self.line("予約の一覧", reservationsSaid),
         Self.line("予約の追加", reservingSaid),
         Self.line("予約の変更", changingSaid),
         Self.line("予約の削除", deletingSaid),
         Self.line("局の一覧", stationsSaid),
         Self.line("USB ハードディスク", diskSaid),
         Self.line("録画の一覧", recordingsSaid),
         Self.line("録画の保護", recordingsWrite(.protectRecording)),
         Self.line("録画の削除", recordingsWrite(.deleteRecording)),
         Self.line("リモコン", remoteSaid)]
    }

    /// What the summary says of one thing: the value, and what it goes by.
    typealias Verdict = (value: String, note: String?)

    static func line(_ label: String, _ verdict: Verdict) -> Line {
        Line(label: label, value: verdict.value, note: verdict.note)
    }

    /// What one of the app's reads came to, in the version the app would end on.
    enum Outcome {
        /// Answered, with the rows it held and how many the app's reader takes.
        case answered(Trial)
        case failed(Trial)
        /// Not tried, and why: the note of `調べていません`.
        case notTried(String)
    }

    static let stoppedAnswering = "テレビが答えなくなったため"

    /// The trial of `read` the app would go by, of those in the versions it asks in (`TVCall.versions`): the first
    /// that answered, or that failed otherwise than with 12 or 14, or the last.
    func outcome(of read: Read) -> Outcome {
        guard let trials else { return .notTried(untried.note) }
        let versions = read.call.versions
        for version in versions {
            guard let trial = trials.first(where: { $0.read == read && $0.version == version }) else {
                return .notTried(Self.stoppedAnswering)
            }
            guard trial.failure != nil else { return .answered(trial) }
            if let code = trial.code, [12, 14].contains(code), version != versions.last { continue }
            return .failed(trial)
        }
        return .notTried(Self.stoppedAnswering)
    }

    /// Whether what a read came to is that it cannot be read: it failed, or none of its rows could be taken; or,
    /// for a read the app needs a row of (`needsARow`), none came.
    static func unreadable(_ outcome: Outcome, needsARow: Bool = false) -> Bool {
        switch outcome {
        case .failed: true
        case .answered(let trial): trial.taken == 0 && (trial.rows > 0 || needsARow)
        case .notTried: false
        }
    }

    /// A read as the summary says it: whether it was read, with the method and the version in the note, and the
    /// rows where not all of them were taken.
    static func said(_ outcome: Outcome, needsARow: Bool = false) -> Verdict {
        switch outcome {
        case .notTried(let why):
            return ("調べていません", why)
        case .failed(let trial):
            return ("読めません", "\(trial.evidence)、\(trial.cause ?? trial.failure ?? "")")
        case .answered(let trial) where unreadable(outcome, needsARow: needsARow):
            return ("読めません", "\(trial.evidence)、" + (trial.rows == 0 ? "0 件" : "\(trial.rows) 件中 0 件"))
        case .answered(let trial) where trial.taken < trial.rows:
            return ("一部だけ読めます", "\(trial.evidence)、\(trial.rows) 件中 \(trial.taken) 件")
        case .answered(let trial):
            return ("読めます", trial.evidence)
        }
    }

    /// Whether a television lists a method in a version the app sends it in.
    enum Listed {
        /// In this version, the first of those the app sends it in that is listed.
        case listed(String)
        case notListed
        /// The service's methods could not be read.
        case unread
    }

    /// Whether the service of `use` lists its method in one of its versions.
    func listed(_ use: TVCall) -> Listed {
        guard let service = services.first(where: { $0.name == use.service.rawValue }), service.failure == nil else {
            return .unread
        }
        let version = use.versions.first { version in
            service.methods.contains { $0.name == use.method && $0.version == version }
        }
        return version.map { .listed($0) } ?? .notListed
    }

    /// The same as the summary says it, with the method and the version, or the versions looked for.
    func listing(_ use: TVCall) -> Verdict {
        switch listed(use) {
        case .listed(let version): ("機能があります", "\(use.method) \(version)")
        case .notListed: ("機能が見当たりません", "\(use.method) \(use.versions.joined(separator: "、"))")
        case .unread: ("分かりません", "\(use.service.rawValue) を読めなかったため")
        }
    }

    /// The version the reservations' list is read in: as it was read where it answered (`tried`), otherwise the
    /// first of its versions the television lists. Nil where neither says.
    var reservationsVersion: (version: String, tried: Bool)? {
        if case .answered(let trial) = outcome(of: .reservations) {
            return (trial.version, true)
        }
        guard case .listed(let version) = listed(.reservations) else { return nil }
        return (version, false)
    }

    /// Whether the disk, read first by a round that sends reservations and by a read of the recordings, stops them:
    /// a failure but 12 or 14, after which the app goes on with the disk not known
    /// (`ScalarClient.storage()`), or an answer with no disk to take.
    var diskStops: Bool {
        let disk = outcome(of: .disk)
        if case .failed(let trial) = disk, let code = trial.code, [12, 14].contains(code) { return false }
        return Self.unreadable(disk, needsARow: true)
    }

    static let diskUnreadable = "USB ハードディスクを読めないため"
    static let listUnreadable = "予約の一覧を読めないため"

    /// The reservations, read in 1.1 and in 1.0 where 1.1 is not there (`ScalarClient.schedules()`).
    var reservationsSaid: Verdict { Self.said(outcome(of: .reservations)) }

    /// A reservation is made in a round, which reads the disk and the list first, and asks the question of each
    /// reservation before it is sent (`ScalarClient.openRound`, `send`): a question that fails stops it, and one
    /// not asked, where no station was read to ask it of, says nothing. It is sent in 1.1, or in 1.0 by its times
    /// where the list is read in 1.0.
    var reservingSaid: Verdict {
        if diskStops { return ("できません", Self.diskUnreadable) }
        if Self.unreadable(outcome(of: .reservations)) {
            return ("できません", Self.listUnreadable)
        }
        if case .failed(let trial) = outcome(of: .clash), trial.asked {
            return ("できません", "予約の重なりの確認ができないため")
        }
        let byTimes = reservationsVersion.map { TVCall.reservesByTimes(listingIn: $0.version) } ?? false
        return listing(byTimes ? .createByTimes : .create)
    }

    /// A change reads the list first, and is sent in 1.2 (`TVDriver.update`). A reservation listed in 1.0 is sent no
    /// change (`TVDriver.whyNot(changing:)`), whatever the television lists of 1.2.
    var changingSaid: Verdict {
        if Self.unreadable(outcome(of: .reservations)) {
            return ("できません", Self.listUnreadable)
        }
        if let read = reservationsVersion, read.tried, TVCall.reservesByTimes(listingIn: read.version) {
            return ("できません", "予約の一覧を getScheduleList \(read.version) で読むテレビには、変更を送らないため")
        }
        return listing(.change)
    }

    /// A delete reads the list first, and is sent in 1.1, or in 1.0 where 1.1 is not there
    /// (`ScalarClient.deleteSchedule`).
    var deletingSaid: Verdict {
        if Self.unreadable(outcome(of: .reservations)) {
            return ("できません", Self.listUnreadable)
        }
        return listing(.deleteReservation)
    }

    /// The stations of each kind of broadcast, in 1.0, a page of them: read where every kind was read whole, in
    /// part where some kind was not, and not where none was. The note says how many there are of each, more where
    /// the page was full (`ScalarClient.stationsToAPage`), and of how many rows where the app took only some.
    var stationsSaid: Verdict {
        guard let trials else { return ("調べていません", untried.note) }
        let kinds = ["td", "bs", "cs"]
        let tried = kinds.map { code in trials.first { $0.read == .stations(code) } }
        guard tried.contains(where: { $0 != nil }) else { return ("調べていません", Self.stoppedAnswering) }
        let unread = { (trial: Trial) in trial.failure != nil || (trial.rows > 0 && trial.taken == 0) }
        let said = zip(kinds, tried).map { code, trial -> String in
            let name = Codes.broadcastingLabel[code] ?? code
            guard let trial else { return "\(name) 調べていません" }
            if unread(trial) { return "\(name) 読めません" }
            if trial.taken < trial.rows { return "\(name) \(trial.rows) 局中 \(trial.taken) 局" }
            return "\(name) \(trial.taken) 局" + (trial.rows >= ScalarClient.stationsToAPage ? "以上" : "")
        }
        let read = tried.compactMap { $0 }.filter { !unread($0) }
        let value = if read.isEmpty {
            "読めません"
        } else if read.count == kinds.count, read.allSatisfy({ $0.taken == $0.rows }) {
            "読めます"
        } else {
            "一部だけ読めます"
        }
        return (value, (said + ["\(TVCall.stations.method) \(TVCall.stations.newest)"]).joined(separator: "、"))
    }

    /// The disk, in 1.1 alone; a television that has not that says nothing of its disk.
    var diskSaid: Verdict { Self.said(outcome(of: .disk), needsARow: true) }

    /// The recordings, read after the disk, in 1.5, 1.2 or 1.0 (`ScalarClient.recordings()`).
    var recordingsOutcome: Outcome { outcome(of: .recordings) }

    var recordingsSaid: Verdict {
        if diskStops { return ("読めません", Self.diskUnreadable) }
        return Self.said(recordingsOutcome)
    }

    /// A recording is protected or deleted in 1.0, once the list has been read to find it (`TVDriver`).
    func recordingsWrite(_ use: TVCall) -> Verdict {
        if diskStops || Self.unreadable(recordingsOutcome) { return ("できません", "録画の一覧を読めないため") }
        return listing(use)
    }

    /// Where a key is pressed, by the GETs of `keyPlaces`.
    enum KeysGo: Equatable {
        case to(String)
        /// A 404 at every place: no place to take a key at.
        case nowhere
        /// A place that did not answer before one that did.
        case unknown
    }

    /// The first of `ScalarClient.keyPaths` a GET found anything but 404 at, as the app keeps the first that answers
    /// a key so (`ScalarClient.ircc`): a 404 at both is a television that takes no key so (`ScalarError.failure`),
    /// and a place that did not answer leaves where unknown, as the app sends nothing on after silence.
    var keysGoTo: KeysGo {
        for answered in keyPlaces {
            guard let status = answered.status else { return .unknown }
            if status != 404 { return .to(answered.path) }
        }
        return keyPlaces.isEmpty ? .unknown : .nowhere
    }

    /// The remote: the keys, read with `getRemoteControllerInfo` 1.0 at a connect, and where they are pressed.
    var remoteSaid: Verdict {
        let keysGo = keysGoTo
        if keysGo == .nowhere { return ("機能が見当たりません", "キーの送り先がありません") }
        guard case .listed(let version) = listed(.remoteKeys) else {
            return listing(.remoteKeys)
        }
        let goes = if case .to(let path) = keysGo { "送り先 \(path)" } else { "送り先は分かりません" }
        return ("機能があります", "\(TVCall.remoteKeys.method) \(version)、\(goes)")
    }
}

extension TVCapabilities.Trial {
    /// A trial of `read` in `version`, labelled as the report says it.
    init(_ read: TVCapabilities.Read, _ version: String) {
        self.init(label: read.label(in: version), read: read, version: version)
    }

    /// The method and the version it was sent in, as the summary says them.
    var evidence: String { "\(read?.method ?? label) \(version)" }

    /// That it failed with `error`: why, as the report and as the summary say it, and the method's own code.
    mutating func failed(_ error: any Error) {
        failure = TVCapabilities.failure(error)
        cause = TVCapabilities.cause(error)
        if case ScalarError.rpc(_, _, let code, _) = error { self.code = code }
    }
}

// MARK: - what the rows are made of, and nothing of what they say

extension TVCapabilities {
    /// A value of a field that takes only a few, as it came where it is a short word, `…` otherwise: so that
    /// nothing a person wrote is ever in the report.
    static func word(_ value: String) -> String {
        guard !value.isEmpty else { return "(空)" }
        let plain = value.count <= 24 && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_-.".contains($0)) }
        return plain ? value : "…"
    }

    /// An error's own message where it is a short phrase of plain letters, as `Illegal State` is; `…` otherwise.
    static func phrase(_ message: String) -> String {
        let plain = message.count <= 40 && message.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || " _-.:".contains($0)) }
        return plain ? message : "…"
    }

    /// The form of a time as it was written, each digit a 9: `2026-11-01T21:00:00+0900` is
    /// `9999-99-99T99:99:99+9999`.
    static func timeForm(_ text: String) -> String {
        hidden(String(text.prefix(40).map { $0.isNumber ? "9" : ($0.isASCII ? $0 : "…") }))
    }

    /// Each run of what was not to be shown as one `…`.
    private static func hidden(_ text: String) -> String {
        text.replacingOccurrences(of: "…+", with: "…", options: .regularExpression)
    }

    /// The form of a uri, with nothing of what it names: the scheme, the path with each digit a 9, and the names
    /// of its parameters without their values -- a station's is `tv:isdbt?trip&srvName`, never the station.
    static func uriForm(_ uri: String) -> String {
        let parts = uri.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let head = String(parts.first ?? "").prefix(40).map { character -> Character in
            if character.isNumber { return "9" }
            return character.isASCII && (character.isLetter || ":/._-".contains(character)) ? character : "…"
        }
        guard parts.count == 2 else { return hidden(String(head)) }
        let names = parts[1].split(separator: "&").map { word(String($0.split(separator: "=").first ?? "")) }
        return hidden(String(head)) + "?" + names.joined(separator: "&")
    }

    /// Each field of `rows` with the type its value came as, nested ones by their path -- `duration.durationSec:int`,
    /// `broadcastGenreInfo[].genreId:string` -- in the order of their names. A field not every row has says how many
    /// do, and one that came as more than one type says each.
    static func fields(of rows: [[String: ScalarValue]]) -> [String] {
        var seen: [String: (types: Set<String>, rows: Int)] = [:]
        for row in rows {
            var inRow: [String: Set<String>] = [:]
            collect(row, under: "", into: &inRow)
            for (path, types) in inRow {
                seen[path, default: ([], 0)].types.formUnion(types)
                seen[path, default: ([], 0)].rows += 1
            }
        }
        return seen.keys.sorted().compactMap { path in
            guard let (types, count) = seen[path] else { return nil }
            return "\(path):\(types.sorted().joined(separator: "|"))" + (count < rows.count ? " (\(count)/\(rows.count))" : "")
        }
    }

    private static func collect(_ object: [String: ScalarValue], under prefix: String,
                                into paths: inout [String: Set<String>]) {
        for (key, value) in object {
            let path = prefix + word(key)
            switch value {
            case .object(let inner) where inner.isEmpty:
                paths[path, default: []].insert("{}")
            case .object(let inner):
                collect(inner, under: path + ".", into: &paths)
            case .list(let items) where items.isEmpty:
                paths[path, default: []].insert("[]")
            case .list(let items):
                for item in items {
                    if case .object(let inner) = item {
                        collect(inner, under: path + "[].", into: &paths)
                    } else {
                        paths[path + "[]", default: []].insert(typeName(of: item))
                    }
                }
            default:
                paths[path, default: []].insert(typeName(of: value))
            }
        }
    }

    private static func typeName(of value: ScalarValue) -> String {
        switch value {
        case .string: "string"
        case .int: "int"
        case .double: "double"
        case .bool: "bool"
        case .list: "list"
        case .object: "object"
        case .null: "null"
        }
    }

    /// What else is said of `rows`: each form of their start, with whether the app reads it, each form of their
    /// uri, and the values of the fields that take only a few (`fieldsOfFewValues`). Five of each at most.
    static func forms(of rows: [[String: ScalarValue]]) -> [String] {
        func distinct(_ values: [String]) -> [String] { Array(Set(values)).sorted().prefix(5).map { $0 } }
        let starts = rows.compactMap { $0["startDateTime"]?.text }
        var forms = distinct(starts.map { start in
            timeForm(start) + (RecorderTime.parse(start) == nil ? "（アプリが読めない）" : "（アプリが読める）")
        }).map { "startDateTime: " + $0 }
        let uris = distinct(rows.compactMap { $0["uri"]?.text }.map(uriForm))
        if !uris.isEmpty { forms.append("uri: " + uris.joined(separator: ", ")) }
        for field in fieldsOfFewValues {
            let values = distinct(rows.compactMap { $0[field]?.text }.map(word))
            if !values.isEmpty { forms.append("\(field): " + values.joined(separator: ", ")) }
        }
        return forms
    }

    /// A failure said by its kind, the television's own message where it is a plain phrase.
    static func failure(_ error: any Error) -> String {
        switch error {
        case ScalarError.rpc(_, _, let code, let message):
            "エラー \(code)" + (message.isEmpty ? "" : "（\(phrase(message))）")
        case ScalarError.http(let status, _): "HTTP \(status)"
        case ScalarError.unreadable: "応答を読み取れませんでした"
        case ScalarError.notRegistered: "登録がありません"
        default: DeviceFailure.explanation(of: error)
        }
    }

    /// The same said briefly, for the summary: the code alone, the status, or `応答なし` for silence.
    static func cause(_ error: any Error) -> String {
        switch error {
        case ScalarError.rpc(_, _, let code, _): "エラー \(code)"
        case let error as any DeviceError where error.failure == .silent: "応答なし"
        default: failure(error)
        }
    }

    /// What a description says of where a key goes (`keysGo`): the path of the `controlURL` of its IRCC service
    /// (`ScalarClient.irccService`), and nothing else of it -- no host, no id, no name. Or why it says none: the
    /// status it came with, an answer that is no XML, or a description that lists no such service.
    static func keyPlace(in response: HTTPResponse) -> String {
        guard response.statusCode == 200 else { return "読めませんでした（HTTP \(response.statusCode)）" }
        guard let root = try? XmlNode.parse(response.body) else { return "読めませんでした（XML ではありません）" }
        let ircc = root.descendants("service").first {
            $0.childText("serviceType").trimmingCharacters(in: .whitespacesAndNewlines) == ScalarClient.irccService
        }
        guard let ircc else { return "IRCC のサービスが載っていません" }
        return path(of: ircc.childText("controlURL"))
    }

    /// The path of a URL as a description writes one, with nothing of a host and no query:
    /// `http://<host>:80/sony/ircc` and `/sony/ircc` are both `/sony/ircc`. Taken apart by hand, not by `URL`, so
    /// that what it makes of letters a URL does not take is the same on every platform. What is not a plain letter,
    /// a digit or one of `/._-` is `…`, as in a uri's form (`uriForm`).
    static func path(of url: String) -> String {
        var text = Substring(url.trimmingCharacters(in: .whitespacesAndNewlines))
        if let scheme = text.range(of: "://") {
            let rest = text[scheme.upperBound...]
            text = rest.firstIndex(of: "/").map { rest[$0...] } ?? ""
        }
        let path = text.prefix { $0 != "?" && $0 != "#" }.prefix(60)
        guard !path.isEmpty else { return "(空)" }
        return hidden(String(path.map { character -> Character in
            let plain = character.isASCII && (character.isLetter || character.isNumber || "/._-".contains(character))
            return plain ? character : "…"
        }))
    }

    /// The shape of an answer that is not a list of rows, by types and names alone.
    static func shape(of value: ScalarValue) -> String {
        switch value {
        case .list(let items): "[" + (items.first.map(shape) ?? "") + "]"
        case .object(let fields): "{" + fields.keys.sorted().map(word).joined(separator: ",") + "}"
        default: typeName(of: value)
        }
    }
}

extension ScalarClient {
    /// What the television says it speaks (`TVCapabilities`), each service read on its own: one that cannot be
    /// read says why, and the rest are still read. Then where its keys go (`whereTheKeysGo`). Where the app holds a
    /// registration for it, the reads the app makes are tried as well (`trials`).
    ///
    /// Those carry the cookie, so none is sent before the device at this address has said that it is the
    /// television saved: the MAC it wakes on is asked for last of what needs no registration, and held against
    /// `mac`, the MAC saved with the television, by the rule an attach holds it by (`SessionState.recognition`):
    /// no MAC saved, or none given, is not another. Another television, or no answer that says which it is, is
    /// sent none of them, and the report says so (`TVCapabilities.untried`).
    public func capabilities(knownAs mac: String?) async -> TVCapabilities {
        let interface = try? await interface()
        let power: String
        do { power = TVCapabilities.word(try await powerStatus()) } catch { power = Self.said(error) }
        let recording: String
        do { recording = TVCapabilities.word(try await recordingStatus()) } catch { recording = Self.said(error) }
        var services: [TVCapabilities.Service] = []
        for name in TVCapabilities.servicesAsked {
            do {
                let versions = try await whole(name, "getVersions", version: "1.0")["result"]
                    .flatMap { ($0 as? [Any])?.first as? [String] } ?? []
                let listed = try await whole(name, "getMethodTypes", version: "1.0", params: [""])
                let rows = (listed["results"] ?? listed["result"]) as? [Any] ?? []
                let methods = rows.compactMap { row -> TVCapabilities.Method? in
                    guard let fields = row as? [Any], fields.count >= 4, let name = fields[0] as? String,
                          let version = fields[3] as? String else { return nil }
                    return TVCapabilities.Method(name: name, version: version,
                                                 parameters: fields[1] as? [String] ?? [],
                                                 results: fields[2] as? [String] ?? [])
                }
                services.append(TVCapabilities.Service(name: name, versions: versions, methods: methods))
            } catch {
                services.append(TVCapabilities.Service(name: name, versions: [], methods: [],
                                                       failure: Self.said(error)))
            }
        }
        let keys = await whereTheKeysGo()
        let wake: String
        var untried: TVCapabilities.Untried?
        do {
            let given = try await wakeOnLANAddress()
            wake = given == nil ? "なし" : "あり"
            let identity = given.flatMap(WakeOnLan.normalise) ?? ""
            if SessionState.recognition(of: identity, knownAs: mac) == .another { untried = .another }
        } catch {
            wake = Self.said(error)
            untried = .unheard
        }
        if !holdsARegistration { untried = .notRegistered }
        return TVCapabilities(model: interface?.modelName, interfaceVersion: interface?.interfaceVersion,
                              power: power, recordingStatus: recording, wakeOnLAN: wake, keysGo: keys.described,
                              keyPlaces: keys.answered, services: services,
                              trials: untried == nil ? await trials() : nil, untried: untried ?? .notRegistered)
    }

    /// Where the television's keys go, by reads alone, with no cookie: what its description says
    /// (`TVCapabilities.keyPlace`), and what a GET of each place a key is sent to is answered with, by its status
    /// alone, or `応答なし` for silence. Nothing is posted, so no key is pressed.
    func whereTheKeysGo() async -> (described: String, answered: [TVCapabilities.KeyPlace]) {
        let described: String
        do {
            described = TVCapabilities.keyPlace(in: try await get(TVCapabilities.descriptionPath))
        } catch {
            described = Self.said(error)
        }
        var answered: [TVCapabilities.KeyPlace] = []
        for path in Self.keyPaths {
            do {
                let status = try await get(path).statusCode
                answered.append(TVCapabilities.KeyPlace(path: path, status: status, answer: String(status)))
            } catch {
                let silent = (error as? any DeviceError)?.failure == .silent
                answered.append(TVCapabilities.KeyPlace(path: path, status: nil,
                                                        answer: silent ? "応答なし" : TVCapabilities.failure(error)))
            }
        }
        return (described, answered)
    }

    /// The reads the app makes, each in every version it may send it in, with the registration, the first page of
    /// each: the disk; the reservations in 1.1 and 1.0; the recordings in 1.5, 1.2 and 1.0; the stations of
    /// terrestrial broadcasting, BS and CS; and the question a reservation is checked with before it is made, asked
    /// of a reservation as the app writes one -- on the first station read, tomorrow at this hour -- which says
    /// whether the television takes what the app sends without anything being made. A read the television does not
    /// answer at all ends them: the rest would only wait as long again.
    func trials() async -> [TVCapabilities.Trial] {
        let disk = ScalarClient.recordingsSource
        var trials: [TVCapabilities.Trial] = []
        guard await tried(.disk, TVCall.disk.newest, ["uri": disk], into: &trials,
                          takes: { $0["mounted"] is String }) != nil else { return trials }
        for version in TVCall.reservations.versions {
            guard await tried(.reservations, version, ["stIdx": 0, "cnt": 130], into: &trials,
                              takes: { TVScheduleRow($0) != nil }) != nil else { return trials }
        }
        for version in TVCall.recordings.versions {
            guard await tried(.recordings, version,
                              [version == "1.5" ? "uri" : "source": disk, "stIdx": 0, "cnt": Self.recordingsToAPage],
                              into: &trials, takes: { row in
                                  guard case .object(let fields)? = ScalarValue(json: row) else { return false }
                                  return RecordedTitle(televisionRow: fields, of: slot) != nil
                              }) != nil else { return trials }
        }
        var station: TVStation?
        for code in ["td", "bs", "cs"] {
            guard let type = Codes.broadcasting[code], let source = TVStation.source(of: type) else { continue }
            guard let rows = await tried(.stations(code), TVCall.stations.newest,
                                         ["source": source, "stIdx": 0, "cnt": Self.stationsToAPage],
                                         into: &trials, takes: { TVStation($0, broadcastingType: type) != nil }) else { return trials }
            station = station ?? rows.lazy.compactMap { TVStation($0, broadcastingType: type) }.first
        }
        var trial = TVCapabilities.Trial(.clash, TVCall.clash.newest)
        let hour = (Date().timeIntervalSince1970 / 3600).rounded(.down) * 3600
        guard let station,
              let body = TVReservationBody(ReservationRequest(title: "RecBridge", start: Date(timeIntervalSince1970: hour + 86_400),
                                                              durationSec: 1800, repeatCode: "1",
                                                              broadcastingType: station.broadcastingType,
                                                              serviceID: station.serviceID, qualityCode: 0,
                                                              // Not in the question: a body is made with one.
                                                              eventID: 0),
                                           on: station) else {
            trial.asked = false
            trial.failure = "局が読めなかったため、していません"
            trials.append(trial)
            return trials
        }
        do {
            let named = try await wouldPushOut(body)
            (trial.rows, trial.taken) = (named.count, named.count)
        } catch {
            trial.failed(error)
        }
        trials.append(trial)
        return trials
    }

    /// A trial put in `trials`, and a note that the rest were not tried where the television did not answer at all:
    /// the rows, empty where there were none, or nil for that silence.
    private func tried(_ read: TVCapabilities.Read, _ version: String, _ params: [String: Any],
                       into trials: inout [TVCapabilities.Trial],
                       takes: ([String: Any]) -> Bool) async -> [[String: Any]]? {
        let (trial, rows, answered) = await self.trial(read, version, params, takes: takes)
        trials.append(trial)
        if !answered {
            trials.append(TVCapabilities.Trial(label: "ここで止めました", failure: "テレビが答えないため"))
        }
        return answered ? rows ?? [] : nil
    }

    /// One read with the registration, and what of its rows goes in the report; with the rows, for whoever reads
    /// on from them, and whether the television answered at all.
    private func trial(_ read: TVCapabilities.Read, _ version: String, _ params: [String: Any],
                       takes: ([String: Any]) -> Bool) async -> (TVCapabilities.Trial, [[String: Any]]?, Bool) {
        var trial = TVCapabilities.Trial(read, version)
        let result: Any
        do {
            result = try await registeredResult(read.call, version: version, params: [params])
        } catch {
            trial.failed(error)
            return (trial, nil, (error as? any DeviceError)?.failure != .silent)
        }
        guard let rows = (result as? [Any])?.first as? [Any] else {
            trial.failure = "行の一覧ではない応答でした: " + (ScalarValue(json: result).map(TVCapabilities.shape) ?? "読めない値")
            trial.cause = "行の一覧ではない応答でした"
            return (trial, nil, true)
        }
        let objects = rows.compactMap { $0 as? [String: Any] }
        let values = objects.compactMap { row -> [String: ScalarValue]? in
            guard case .object(let fields)? = ScalarValue(json: row) else { return nil }
            return fields
        }
        trial.rows = rows.count
        trial.taken = objects.filter(takes).count
        trial.fields = TVCapabilities.fields(of: values)
        trial.forms = TVCapabilities.forms(of: values)
        return (trial, objects, true)
    }

    private static func said(_ error: any Error) -> String {
        switch error {
        case ScalarError.http(let status, _): "読めませんでした（HTTP \(status)）"
        case ScalarError.rpc(_, _, let code, _): "読めませんでした（エラー \(code)）"
        default: DeviceFailure.explanation(of: error)
        }
    }
}
