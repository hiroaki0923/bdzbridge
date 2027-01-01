import Foundation
import RecorderKit

/// Reserving a station by time (時刻を指定して予約): where such a reservation can go, whether the way to its sheet is
/// offered, the stations it is offered (`ByTimeSheetState`), and the television's own, as they are kept.
extension AppModel {
    /// Whether the way to the sheet is offered on the reservations' screen: there is a device to reserve on, a recorder
    /// or a television saved. A recorder with no guide to name its stations counts: the sheet says what is missing.
    public var offersByTime: Bool { !host.isEmpty || tv != nil }

    /// Whether an empty guide offers it, beside what it offers of its own (`GuideEmpty.offer`): the cache has no
    /// programme of the type on screen, so there is none to pick. Only with a device the sheet can go to
    /// (`byTimeDestinations`), and not in the demo, whose guide says what it covers.
    public var emptyGuideOffer: Offer? {
        !demo && !byTimeDestinations.isEmpty && (counts[broadcasting]?.programs ?? 0) == 0 ? .reserveByTime : nil
    }

    /// Where a reservation by time can go: `destinations` with no programme to look for on them, less a recorder whose
    /// stations nothing names, there being none in the guide.
    var byTimeDestinations: [DeviceSlot] {
        let guideHasAStation = counts.values.contains { $0.channels > 0 }
        return (host.isEmpty || !guideHasAStation ? [] : [recorderSlot]) + (tv == nil ? [] : [televisionSlot])
    }

    /// The guide's stations of a broadcasting type, in the reader's order, and which of them the reader hid: the
    /// television's own are held against the same choice.
    func stationsForByTime(broadcasting: String) async -> (stations: [ByTimeSheetState.Station], hidden: Set<Int>) {
        await start()
        let channels = (try? await store?.channels(broadcasting: broadcasting, includeHidden: true)) ?? []
        return (channels.map { .init(serviceID: $0.serviceID, name: $0.name) },
                Set(channels.filter(\.hidden).map(\.serviceID)))
    }

    /// Reads the television's stations of a type and keeps them (`TVHost.readStations`); where they are not read, what
    /// was kept stays.
    func readTVStations(of broadcasting: String) async { await tvHost?.readStations(of: broadcasting) }

    /// Keeps the stations of a type as the television in play listed them, or with nil forgets every type's: on the
    /// phone, or in the demo in the demo's memory, and in the model's copy. Forgotten as a television is registered or
    /// taken away, as the way it turned a viewing reservation down is (`keep(viewingRefused:)`).
    func keep(tvStations: [String: [TVListedStation]]?) {
        savedTVStations = tvStations ?? [:]
        if let tvStations, let data = try? JSONEncoder().encode(tvStations) {
            televisionKept.keep(String(decoding: data, as: UTF8.self), as: DefaultsKey.tvStations)
        } else {
            televisionKept.forget(DefaultsKey.tvStations)
        }
    }

    /// What is kept in `memory`, none where nothing is or it does not read.
    static func tvStations(in memory: MemoryOfDevice) -> [String: [TVListedStation]] {
        memory.text(DefaultsKey.tvStations).flatMap {
            try? JSONDecoder().decode([String: [TVListedStation]].self, from: Data($0.utf8))
        } ?? [:]
    }
}
