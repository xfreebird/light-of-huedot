import Foundation

/// Which places play which shows, and how their lights looked before any show (spec/rooms.md).
///
/// This is bookkeeping only: it starts no show and sends nothing. It says what has to happen when a show
/// starts or stops in a place, and the app does it.
struct PlaceBoard: Equatable, Sendable {
    /// One place that plays.
    struct Playing: Equatable, Identifiable, Sendable {
        /// The room, the zone or the whole home, with the lights the show drives there.
        var place: HueGroup
        var showID: String
        var startedAt: Date

        var id: String { place.id }
    }

    /// What starting a show in a place sets off.
    struct Start: Equatable, Sendable {
        /// The show that played in this place until now. It is replaced, and the lights are not put back
        /// in between.
        var replaced: Playing?
        /// The other places that shared a light with this one. Their shows stop first.
        var stopped: [Playing] = []
        /// Lights the new show does not drive and a stopped or replaced one did, as they were before any
        /// show. They are put back.
        var putBack: [HueLight] = []
        /// Lights of the place whose state before the show is not on record yet.
        var unrecorded: [String] = []
    }

    /// What stopping the show of a place sets off.
    struct Stop: Equatable, Sendable {
        var playing: Playing
        /// The place's lights as they were before any show, in the place's own order.
        var putBack: [HueLight]
    }

    /// The places that play, in the order their shows were started.
    private(set) var playing: [Playing] = []
    /// How a light looked before the first show drove it, by the light's id. A light is driven by one
    /// show at most, so its record belongs to the place that drives it now.
    private(set) var records: [String: HueLight] = [:]

    var isEmpty: Bool { playing.isEmpty }

    /// All the lights of all playing places. The bridge's budget of commands is shared between them.
    var lightCount: Int {
        playing.reduce(0) { $0 + $1.place.lightIDs.count }
    }

    func playing(in placeID: String) -> Playing? {
        playing.first { $0.place.id == placeID }
    }

    /// Notes that a show starts in `place`. A show that plays there is replaced; the shows of the other
    /// places that share a light with it stop. The record of a light the new place takes over stays, so
    /// that stopping there puts the light back to what it was before any show.
    mutating func start(showID: String, in place: HueGroup, at time: Date) -> Start {
        var result = Start()
        let taken = Set(place.lightIDs)
        var kept: [Playing] = []
        for entry in playing {
            let replaces = entry.place.id == place.id
            guard replaces || !taken.isDisjoint(with: entry.place.lightIDs) else {
                kept.append(entry)
                continue
            }
            if replaces {
                result.replaced = entry
            } else {
                result.stopped.append(entry)
            }
            for id in entry.place.lightIDs where !taken.contains(id) {
                if let record = records.removeValue(forKey: id) {
                    result.putBack.append(record)
                }
            }
        }
        kept.append(Playing(place: place, showID: showID, startedAt: time))
        playing = kept
        result.unrecorded = place.lightIDs.filter { records[$0] == nil }
        return result
    }

    /// Keeps how lights looked before the show. Only lights that a playing place drives and that have no
    /// record yet are taken: a record is made once, before the first show.
    mutating func record(_ lights: [HueLight]) {
        let driven = Set(playing.flatMap(\.place.lightIDs))
        for light in lights where driven.contains(light.id) && records[light.id] == nil {
            records[light.id] = light
        }
    }

    /// Notes that the show of one place stops. Nil when nothing plays there.
    mutating func stop(placeID: String) -> Stop? {
        guard let index = playing.firstIndex(where: { $0.place.id == placeID }) else { return nil }
        let entry = playing.remove(at: index)
        return Stop(playing: entry, putBack: entry.place.lightIDs.compactMap { records.removeValue(forKey: $0) })
    }

    /// Notes that every show stops, in the order they were started.
    mutating func stopAll() -> [Stop] {
        playing.map(\.place.id).compactMap { stop(placeID: $0) }
    }

    /// Forgets everything without putting a light back, for when the bridge is not listening.
    mutating func abandon() {
        playing = []
        records = [:]
    }
}

extension HueGroup {
    /// The targets a show in this place sends commands to, as `HueCommand.key` names them: each of its
    /// lights and its group.
    var commandKeys: Set<String> {
        var keys = Set(lightIDs.map { HueCommand(resource: .light, id: $0, update: LightUpdate()).key })
        if let groupedLightID {
            keys.insert(HueCommand(resource: .groupedLight, id: groupedLightID, update: LightUpdate()).key)
        }
        return keys
    }

    /// Whether a show here and a show in `other` would drive a light both.
    func sharesLights(with other: HueGroup) -> Bool {
        !Set(lightIDs).isDisjoint(with: other.lightIDs)
    }
}
