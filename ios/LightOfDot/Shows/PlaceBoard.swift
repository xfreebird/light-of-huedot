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
    /// How a light looked before the first show drove it, by the light's id and its bridge's (`key`). A
    /// light is driven by one show at most, so its record belongs to the place that drives it now.
    private(set) var records: [String: HueLight] = [:]

    var isEmpty: Bool { playing.isEmpty }

    /// All the lights of all playing places of one bridge. That bridge's budget of commands is shared
    /// between them, and the bridges share none (spec/bridges.md, section 3).
    func lightCount(on bridgeID: String) -> Int {
        playing.reduce(0) { $0 + ($1.place.bridgeID == bridgeID ? $1.place.lightIDs.count : 0) }
    }

    /// What a light's record is kept under: two bridges may name a light alike.
    private static func key(_ lightID: String, in place: HueGroup) -> String {
        place.bridgeID.isEmpty ? lightID : place.bridgeID + "/" + lightID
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
            guard replaces || place.sharesLights(with: entry.place) else {
                kept.append(entry)
                continue
            }
            if replaces {
                result.replaced = entry
            } else {
                result.stopped.append(entry)
            }
            for id in entry.place.lightIDs where !taken.contains(id) {
                if let record = records.removeValue(forKey: Self.key(id, in: place)) {
                    result.putBack.append(record)
                }
            }
        }
        kept.append(Playing(place: place, showID: showID, startedAt: time))
        playing = kept
        result.unrecorded = place.lightIDs.filter { records[Self.key($0, in: place)] == nil }
        return result
    }

    /// Keeps how lights looked before the show. Only lights that a playing place drives and that have no
    /// record yet are taken: a record is made once, before the first show. `bridgeID` says whose lights
    /// they are.
    mutating func record(_ lights: [HueLight], on bridgeID: String = "") {
        for light in lights {
            guard let entry = playing.first(where: { $0.place.bridgeID == bridgeID && $0.place.lightIDs.contains(light.id) }) else { continue }
            let key = Self.key(light.id, in: entry.place)
            if records[key] == nil {
                records[key] = light
            }
        }
    }

    /// Notes that the show of one place stops. Nil when nothing plays there.
    mutating func stop(placeID: String) -> Stop? {
        guard let index = playing.firstIndex(where: { $0.place.id == placeID }) else { return nil }
        let entry = playing.remove(at: index)
        return Stop(playing: entry, putBack: entry.place.lightIDs.compactMap { records.removeValue(forKey: Self.key($0, in: entry.place)) })
    }

    /// Notes that every show stops, in the order they were started.
    mutating func stopAll() -> [Stop] {
        playing.map(\.place.id).compactMap { stop(placeID: $0) }
    }

    /// Forgets everything without putting a light back, for when the bridge is not listening. The
    /// places in `keeping` stay, with the records of their lights: the bridge carries their shows on
    /// by itself, and they are asked about again later (spec/on-the-bridge.md, section 5).
    mutating func abandon(keeping kept: Set<String> = []) {
        playing = playing.filter { kept.contains($0.place.id) }
        let lights = Set(playing.flatMap { entry in entry.place.lightIDs.map { Self.key($0, in: entry.place) } })
        records = records.filter { lights.contains($0.key) }
    }

    /// How the lights of a place looked before any show, in the place's own order, as far as there is
    /// a record. Nothing changes.
    func records(of place: HueGroup) -> [HueLight] {
        place.lightIDs.compactMap { records[Self.key($0, in: place)] }
    }

    /// Puts a place back on the board that the bridge carried on while the app was away, with its show,
    /// the time the show was started and the records of its lights. A place that plays already, or that
    /// shares a light with one that does, is left out: what plays now comes first.
    @discardableResult
    mutating func resume(_ entry: Playing, records remembered: [HueLight]) -> Bool {
        guard !playing.contains(where: { $0.place.id == entry.place.id || $0.place.sharesLights(with: entry.place) }) else { return false }
        // In the order the shows were started.
        let index = playing.firstIndex { $0.startedAt > entry.startedAt } ?? playing.endIndex
        playing.insert(entry, at: index)
        let own = Set(entry.place.lightIDs)
        for light in remembered where own.contains(light.id) {
            let key = Self.key(light.id, in: entry.place)
            if records[key] == nil {
                records[key] = light
            }
        }
        return true
    }

    /// Forgets the show of one place without putting a light back: someone has used the lights since,
    /// and they are now what that person chose. Returns the records the place had, in its own order.
    @discardableResult
    mutating func forget(placeID: String) -> [HueLight] {
        stop(placeID: placeID)?.putBack ?? []
    }

    /// A place that is all the lights of a bridge becomes its rooms: each room is a place of its own
    /// from now on that plays the same show, started when that one was, with the records of its own
    /// lights (spec/on-the-bridge.md, section 4). Returns the records of the lights that are in none
    /// of the rooms: nothing would carry those, so they are put back. Nil when nothing plays there.
    mutating func split(placeID: String, into rooms: [HueGroup]) -> [HueLight]? {
        guard let index = playing.firstIndex(where: { $0.place.id == placeID }) else { return nil }
        let whole = playing.remove(at: index)
        let parts = rooms.map { Playing(place: $0, showID: whole.showID, startedAt: whole.startedAt) }
        playing.insert(contentsOf: parts, at: index)
        let covered = Set(rooms.flatMap(\.lightIDs))
        return whole.place.lightIDs.filter { !covered.contains($0) }.compactMap { records.removeValue(forKey: Self.key($0, in: whole.place)) }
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

    /// Whether a show here and a show in `other` would drive a light both. Places of different bridges
    /// share none.
    func sharesLights(with other: HueGroup) -> Bool {
        bridgeID == other.bridgeID && !Set(lightIDs).isDisjoint(with: other.lightIDs)
    }
}
