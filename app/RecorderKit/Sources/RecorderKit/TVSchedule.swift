import Foundation

/// One row of a television's `recording.getScheduleList` 1.1, as read: a reservation to record, or a reminder
/// to watch (`type` is `reminder`), which the television lists among them.
///
/// The values are kept as the television wrote them and not as the app would: a delete sends six of them back,
/// and the television has only been seen to take them as they came -- the start with its offset written `+0900`,
/// the title in the form the television rewrote it to. They are also what the row is found again by.
public struct TVScheduleRow: Sendable, Equatable {
    /// `recording.<n>` or `reminder.<n>`, numbered by the television.
    public var id: String
    /// `recording` or `reminder`.
    public var type: String
    /// The channel: `tv:<scheme>?trip=<onid>.<tsid>.<sid>&srvName=<station name>`.
    public var uri: String
    /// The start as the television wrote it. The one reminder seen had it a second before its programme's.
    public var startDateTime: String
    public var durationSec: Int
    public var title: String?
    public var channelName: String?
    /// Read on rows: `1` for once, and every repeat a create was sent with, each read back as it was sent
    /// -- `title` for every programme of the name, `d`, `w15`, `w16`, and a weekly code on its programme's
    /// own weekday: `w1` on a Monday's programme, `w4` on a Thursday's and `w7` on a Sunday's. What a row
    /// is held to fall short of (`fallsShort`) stands on that: a repeat that was made is listed as the
    /// repeat that was asked for.
    public var repeatType: String?
    /// `notOverlapped`; `fullyOverlapped` for the recording that loses to others at its time, also when they
    /// share only a part of it; and `partlyOverlapped`, seen on a reminder to watch once recordings stood at
    /// a part of its time, and gone again when they were deleted.
    public var overlapStatus: String?
    /// Only `notStarted` has been seen.
    public var recordingStatus: String?
    /// A recording mode by its name, `DR`. The one reminder seen had none.
    public var quality: String?
    /// The programme's id, in decimal. A reservation made by its times has none: the field is not there.
    public var eventId: String?
    /// Whether it was listed by an older television, in `getScheduleList` 1.0, whose rows carry no programme
    /// id at all: what is the request's is known by its times then (`holding`).
    public var listedByTimes = false

    public init(id: String, type: String, uri: String, startDateTime: String, durationSec: Int, title: String? = nil,
                channelName: String? = nil, repeatType: String? = nil, overlapStatus: String? = nil,
                recordingStatus: String? = nil, quality: String? = nil, eventId: String? = nil) {
        self.id = id
        self.type = type
        self.uri = uri
        self.startDateTime = startDateTime
        self.durationSec = durationSec
        self.title = title
        self.channelName = channelName
        self.repeatType = repeatType
        self.overlapStatus = overlapStatus
        self.recordingStatus = recordingStatus
        self.quality = quality
        self.eventId = eventId
    }

    /// A row of the answer. Nil without what a delete has to send back and a list has to show -- the id, the
    /// type, the channel, a start that reads as a time, the length -- so that such a row is left out, as a
    /// recorder's reservation with no start is, rather than the whole list refused for it.
    init?(_ fields: [String: Any]) {
        guard let id = fields["id"] as? String, let type = fields["type"] as? String,
              let uri = fields["uri"] as? String, let startDateTime = fields["startDateTime"] as? String,
              RecorderTime.parse(startDateTime) != nil, let durationSec = fields["durationSec"] as? Int else {
            return nil
        }
        self.init(id: id, type: type, uri: uri, startDateTime: startDateTime, durationSec: durationSec,
                  title: fields["title"] as? String, channelName: fields["channelName"] as? String,
                  repeatType: fields["repeatType"] as? String, overlapStatus: fields["overlapStatus"] as? String,
                  recordingStatus: fields["recordingStatus"] as? String, quality: fields["quality"] as? String,
                  eventId: fields["eventId"] as? String)
    }

    /// What `deleteSchedule` is sent for this row: these six, each as it was read. The start is the string
    /// kept and not one written from a date, and the title is the television's own form of it; a row that came
    /// with no title sends an empty one, the field being one the method is always given.
    var deletion: [String: Any] {
        ["id": id, "startDateTime": startDateTime, "title": title ?? "", "durationSec": durationSec,
         "type": type, "uri": uri]
    }

    /// What `addSchedule` 1.2 is sent to change this reservation's repeat to `repeatType`, the television's
    /// spelling of one, and its times where they are given: the row's own id and every value it was read with, each
    /// as it was read, but those. A television sent a create's values with the id beside them changed the repeat in
    /// place, and these are the same values as the list gave them -- the start as the string kept, the title in the
    /// television's own form, an empty one for a row that came with none -- for the reason a delete sends them so.
    /// The programme id goes only on a row that was read with one: a reservation made by its times has none, and an
    /// empty one is not what it was read with. Nothing the list alone gives is sent (the station's name, the two
    /// statuses, the mode), nor anything else the method takes: none of it was ever sent to a television.
    ///
    /// `startDateTime`, in the television's own spelling (`TVReservationBody.start(_:)`), and `durationSec` go in
    /// place of the row's own where they are given: for a reservation made by its times alone, whose row a television
    /// was seen to change in place for another start and for another length, one at a time.
    func changing(to repeatType: String, startDateTime: String? = nil, durationSec: Int? = nil) -> [String: Any] {
        var fields: [String: Any] = ["id": id, "type": type, "uri": uri, "title": title ?? "",
                                     "startDateTime": startDateTime ?? self.startDateTime,
                                     "durationSec": durationSec ?? self.durationSec, "repeatType": repeatType]
        if let eventId { fields["eventId"] = eventId }
        return fields
    }

    /// Whether the television marks the row as sharing its time with others: any status but `notOverlapped`,
    /// one it has never been seen to say included. A row that says nothing is taken for one that is not
    /// marked.
    var overlaps: Bool { overlapStatus.map { $0 != "notOverlapped" } == true }

    /// The broadcasting type behind each scheme of a television's uri, by the name `Codes.broadcasting` has
    /// for it.
    static let schemes = ["isdbt": "td", "isdbbs": "bs", "isdbcs": "cs", "isdbs3bs": "bs4k", "isdbs3cs": "cs4k"]

    /// The broadcasting type and the service id a uri names, or nil for one that is not in the form above:
    /// both or neither, half a channel being none. Cut as a string and not as a URL: the station name is in it
    /// as the television has it, unescaped, and may hold anything. So the three numbers run from the first
    /// `?trip=` to the first `&` after it, or to the end when nothing follows them, and what the station is
    /// called is not looked at. The numbers are read as `serviceID(ofTriplet:)` reads them.
    static func channel(of uri: String) -> (broadcastingType: Int, serviceID: Int)? {
        guard uri.hasPrefix("tv:"), let trip = uri.range(of: "?trip=", options: .literal) else { return nil }
        let scheme = String(uri[..<trip.lowerBound].dropFirst("tv:".count))
        let rest = uri[trip.upperBound...]
        let triplet = rest[..<(rest.range(of: "&", options: .literal)?.lowerBound ?? rest.endIndex)]
        guard let type = schemes[scheme].flatMap({ Codes.broadcasting[$0] }),
              let serviceID = serviceID(ofTriplet: triplet) else { return nil }
        return (type, serviceID)
    }

    /// What the television calls the station a uri names: the text after the first `&srvName=`, to the end
    /// of the uri, as the television has it. Cut as a string, as the channel is, and for the same reason: the
    /// name is unescaped and may hold anything, an `&` or another `srvName=` included, and nothing in it is
    /// taken for its end. Nil for a uri with no name, and for one whose name is empty. It is for saying
    /// which station is meant, and nothing is found by it: a channel is its numbers.
    static func stationName(of uri: String) -> String? {
        guard let marker = uri.range(of: "&srvName=", options: .literal) else { return nil }
        let name = uri[marker.upperBound...]
        return name.isEmpty ? nil : String(name)
    }

    /// The service id in `<onid>.<tsid>.<sid>`, as a uri writes a channel and as a station's own row does: the
    /// last of three numbers. Each of the three is digits and nothing else -- `Int` by itself would take a
    /// sign -- and the service id is one its sixteen bits can hold. Nil for anything else.
    static func serviceID(ofTriplet triplet: some StringProtocol) -> Int? {
        let numbers = triplet.split(separator: ".", omittingEmptySubsequences: false)
        guard numbers.count == 3,
              numbers.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy { ("0"..."9").contains($0) } }),
              let serviceID = Int(numbers[2]), serviceID <= 0xFFFF else { return nil }
        return serviceID
    }

    /// The reservation in the terms the screens read, the recorder's: a recording, or a reminder to watch as a
    /// viewing reservation (`Reservation.Kind.viewing`), which records nothing and has no mode. Nil for a row of
    /// any other type, which no television has listed, and for a start that is no time, which no row that was
    /// read has. A reminder is read at the whole minute nearest the start the television lists it at, which is
    /// a second or two before its programme's, so that the screens show the programme's start; a recording is
    /// read at its listed start to the second. The reservation keeps the row as the television wrote it
    /// (`tvRow`), which is what a delete sends back.
    ///
    /// A uri that cannot be read leaves the channel at type 0 and service 0: the row is still listed, under
    /// the television's own name for the station, and can still be deleted, which goes by the row. A
    /// reservation for every programme of a name is the recorder's `S001`; the other repeats are spelled as the
    /// recorder spells them.
    ///
    /// It is recording only inside its own times: no status but `notStarted` has been seen, so any other is
    /// taken for a recording under way, and the times are what keep a row the television leaves in its list
    /// from reading as one for ever. That is as of `now`, the moment the row is read into a reservation:
    /// nothing turns it over afterwards, until the list is read again.
    ///
    /// Every row seen said both of its statuses. One that says neither is taken for a reservation that is not
    /// recording and that loses to no other: that is a choice made here, not something a television showed.
    /// A viewing reservation never reads as one that loses (`Reservation.conflict`), whatever it is marked: the
    /// mark it was seen with, `partlyOverlapped`, says that a recording shares its time, it has no recording to
    /// lose, and what a television does at its time beside a recording has not been seen. What making one says
    /// of the mark is the round's (`TVDriver.remark`).
    public func reservation(on slot: DeviceSlot, now: Date = Date()) -> Reservation? {
        guard let kind = Self.kinds[type], let listed = RecorderTime.parse(startDateTime) else { return nil }
        let start = kind == .viewing ? Self.nearestMinute(listed) : listed
        let channel = Self.channel(of: uri)
        let underWay = start <= now && now < start.addingTimeInterval(TimeInterval(durationSec))
        return Reservation(
            id: id,
            title: title ?? "",
            start: start,
            durationSec: durationSec,
            repeatCode: repeatType.map { $0 == "title" ? "S001" : $0 } ?? "1",
            broadcastingType: channel?.broadcastingType ?? 0,
            serviceID: channel?.serviceID ?? 0,
            eventID: eventId.flatMap { Int($0) },
            qualityCode: quality.flatMap { Codes.quality[$0] } ?? 0,
            recording: kind == .recording && underWay && recordingStatus.map { $0 != "notStarted" } == true,
            conflict: kind == .recording && overlaps,
            destination: "",
            sizeMB: nil,
            creator: nil,
            genreCode: nil,
            device: slot,
            tvRow: self,
            kind: kind
        )
    }

    /// The whole minute nearest a time. A television lists a reminder a second or two before its programme's
    /// start, and what the screens read is the programme's start; the row itself keeps what the television
    /// wrote, which is what a delete sends back. Whole minutes are the same in every time zone the app meets.
    static func nearestMinute(_ date: Date) -> Date {
        Date(timeIntervalSince1970: ((date.timeIntervalSince1970 + 30) / 60).rounded(.down) * 60)
    }

    /// The kind of reservation behind each type a television lists, and the type it is sent as.
    static let kinds: [String: Reservation.Kind] = ["recording": .recording, "reminder": .viewing]

    /// The type a television lists, and is sent, a reservation of `kind` as.
    static func type(of kind: Reservation.Kind) -> String {
        kind == .viewing ? "reminder" : "recording"
    }

    /// Whether `other`, read later under the same id, is still this reservation: the same type, channel and
    /// programme, by the television's own values. A reservation that follows a programme is that programme's
    /// wherever its start has moved to; one made by its times is its start. One that has gained a programme id
    /// since, or lost the one it had, is not what was held, whatever its start, and a reminder to watch is
    /// never the recording of the same programme, nor the other way round.
    ///
    /// `whateverItsStart` leaves the start of one made by its times out of it: once a change of the row was
    /// answered, what its start is now is what the list is read to find out.
    func isStill(_ other: TVScheduleRow, whateverItsStart: Bool = false) -> Bool {
        guard type == other.type, uri == other.uri, eventId == other.eventId else { return false }
        return eventId != nil || whateverItsStart || startDateTime == other.startDateTime
    }

    /// Whether the row records its programme once: a repeat of `1`, or none said.
    var recordsOnce: Bool { (repeatType ?? "1") == "1" }

    /// Whether this row, the recording the television holds for `request` (`holding`), is less than the
    /// request asks for, where the request asks for a repeat: by the rule on the two repeat codes
    /// (`Codes.repeating(_:fallsShortOf:)`), the row's with none said being once, as its list writes it.
    /// Taken for the request's own, such a row would leave the other days unreserved -- every later
    /// programme, for one recorded once -- with nothing said.
    ///
    /// What the request asks is its own code, whether or not a television is sent that repeat for the
    /// programme (`TVReservationBody.repeatType`): a repeat that is not sent is a repeat asked for all the
    /// same.
    func fallsShort(of request: ReservationRequest) -> Bool {
        Codes.repeating(repeatType ?? "1", fallsShortOf: request.repeatCode)
    }
}

extension Array where Element == TVScheduleRow {
    /// The reservation of `kind` the television holds for what `request` asks, when this list of its rows has
    /// one: a row of that kind's type -- to record, or a reminder to watch -- on the request's channel
    /// (`TVScheduleRow.channel(of:)`), for the request's programme id as a create writes one. What says that a
    /// reservation need not be sent, or that one sent was made.
    ///
    /// Nothing else is held against the request. Not the title: a television lists a reservation under a
    /// title of its own and not under the one it was sent. Not the start: a reservation that follows its
    /// programme is that programme's wherever its start has moved to. Not the name in the uri, which is
    /// the television's own for the station. And not the repeat: whether the row found is all that the
    /// request asks for is another question (`TVScheduleRow.fallsShort`), for whoever reads the answer as
    /// a reservation that need not be sent.
    ///
    /// A row of another kind is no match: a reminder to watch the programme records nothing, and a recording
    /// of it switches the television to nothing (`kind`). A request with no programme id matches nothing,
    /// whatever stands at its time: its channel alone does not say which row is its own.
    ///
    /// A row an older television listed, in `getScheduleList` 1.0 (`listedByTimes`), has no programme id to go by:
    /// it is the request's when it records the request's times on its channel -- the same start and length --
    /// which is how such a television is sent one (`ScalarClient.addSchedule(byTime:quality:)`). Not for a
    /// request with no programme id there either: two made by their times can stand side by side, so a row at the
    /// request's times is not known to be its own. Never a reminder, which such a television is not sent: a
    /// television lists one a second or two before its programme, so its times are not the programme's.
    func holding(_ request: ReservationRequest, kind: Reservation.Kind = .recording) -> TVScheduleRow? {
        guard let programme = request.eventID.map({ String($0) }) else { return nil }
        let type = TVScheduleRow.type(of: kind)
        return first { row in
            guard row.type == type, let channel = TVScheduleRow.channel(of: row.uri),
                  channel.broadcastingType == request.broadcastingType,
                  channel.serviceID == request.serviceID else { return false }
            if row.listedByTimes {
                return kind == .recording && RecorderTime.parse(row.startDateTime) == request.start
                    && row.durationSec == request.durationSec
            }
            return row.eventId == programme
        }
    }

    /// The row the television holds for a row that waits, of the row's own kind (`holding(_:kind:)`).
    func holding(_ waiting: PendingReservation) -> TVScheduleRow? {
        holding(waiting.request, kind: waiting.kind)
    }
}

/// What has become of a television's reservation the app holds, in the list just read from the television.
enum TVTarget: Equatable, Sendable {
    /// It is there as it was held. The row is the one just read, which is the one to send.
    case found(Reservation)
    /// The television lists nothing under its id.
    case gone
    /// The id is there, and not as it was held: on another programme, or on more than one row.
    case changed
}

extension Array where Element == Reservation {
    /// A television's reservation as the television holds it now, in this list just read from it: the row
    /// with its id, when that row is still the same programme on the same channel (`TVScheduleRow.isStill`).
    ///
    /// Not the recorder's rule (`current`), which goes on to look for the programme when the id has gone. A
    /// television's ids were seen to hold through two days of standby and use, and a row picked by its
    /// programme alone can be another reservation of it -- the weekly one beside the single one -- which nobody
    /// asked to have deleted. So without the id there is nothing to write to; and with it the programme is
    /// checked as well, against an id the television has since given to another reservation. Two rows under
    /// one id have not been seen: which of them a delete would take is not known, so neither is written to.
    /// Nor is anything for a reservation held without its row, which has nothing to be checked by.
    ///
    /// `whateverItsStart` is for the list read after a change of `wanted` (`TVScheduleRow.isStill`).
    func tvTarget(of wanted: Reservation, whateverItsStart: Bool = false) -> TVTarget {
        let sameID = filter { $0.id == wanted.id }
        guard let row = sameID.first else { return .gone }
        guard sameID.count == 1, let held = wanted.tvRow, let now = row.tvRow,
              held.isStill(now, whateverItsStart: whateverItsStart) else { return .changed }
        return .found(row)
    }
}
