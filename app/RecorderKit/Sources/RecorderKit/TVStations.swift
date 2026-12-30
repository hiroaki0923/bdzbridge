import Foundation

/// A station of the television's own list as a screen offers it: its service id, and what the television calls it.
/// Not its uri, which the round that sends a reservation reads afresh (`ScalarClient.send`): what is kept on the
/// phone may be old, and a uri is sent only as the television gives it then.
public struct TVListedStation: Sendable, Equatable, Codable {
    public var serviceID: Int
    public var name: String

    public init(serviceID: Int, name: String) {
        self.serviceID = serviceID
        self.name = name
    }
}

/// The television's stations read for the screen that reserves by time, which offers for the television its own
/// stations and never the guide's: the guide can be the recorder's, of another tuner and another subscription.
extension TVDriver {
    /// The broadcasting types a television's stations are listed by, by their names in `Codes.broadcasting` and in
    /// the order the app says them: those its uris have a scheme for (`TVScheduleRow.schemes`).
    public nonisolated static let broadcastingTypes = ["td", "bs", "cs", "bs4k", "cs4k"].filter {
        TVScheduleRow.schemes.values.contains($0)
    }

    /// The stations the television lists of one broadcasting type, in its order, read whole; nil where they were not
    /// read. A station whose uri has no name is left out, there being nothing to offer it by, and so is a second one
    /// under a service id: a reservation is sent to the first (`ScalarClient.send`).
    ///
    /// Read as the disk is for a screen that shows it (`readTheDisk`), and by its rules: nothing is sent, and nothing
    /// said, where the television cannot be asked or is known to be away; it is made sure of first, the read carrying
    /// the registration's cookie; and the line of what went wrong is left, the screen saying in its own words what it
    /// has no stations for. Silence is said and loses the television, as any read's does, and a refusal of the cookie
    /// is kept as the want of a registration. A television in standby answers it. What comes back from one let go of
    /// meanwhile is not handed back.
    public func stations(of broadcasting: String) async -> [TVListedStation]? {
        guard let link, !link.offline, canBeAsked(on: link), let type = Codes.broadcasting[broadcasting] else {
            return nil
        }
        let came = await asked(nil, .aRead, on: link, since: link.generation,
                               leavingTheLine: true) { _, client -> [TVStation]? in
            guard self.canBeAsked(on: link) else { return nil }
            return try await client.stations(of: type)
        }
        switch came {
        case .went(let read):
            return read.map(Self.offered)
        case .failed(let failure):
            note(failure)
            return nil
        case .notSent:
            return nil
        }
    }

    private nonisolated static func offered(_ stations: [TVStation]) -> [TVListedStation] {
        var taken: Set<Int> = []
        return stations.compactMap { station in
            guard let name = TVScheduleRow.stationName(of: station.uri),
                  taken.insert(station.serviceID).inserted else { return nil }
            return TVListedStation(serviceID: station.serviceID, name: name)
        }
    }
}
