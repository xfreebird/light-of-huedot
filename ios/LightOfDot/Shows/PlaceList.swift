import Foundation

/// One paired bridge and the places it has now. A bridge that cannot be reached has none.
struct BridgePlaces: Equatable, Sendable {
    var id: String
    /// The name the bridge gives itself.
    var name: String
    var places: [HueGroup]
}

/// The places of every paired bridge as one list, and what each of them is called (spec/bridges.md,
/// sections 1 and 2).
///
/// With one bridge nothing names the bridge, and its places are called what they always were. With several,
/// the places are listed bridge by bridge under the bridges' names, the place for all the lights of a
/// bridge is named after the bridge, and a place that is named by itself has its bridge's name with it only
/// when another bridge has a place of that name.
struct PlaceList: Equatable, Sendable {
    /// A bridge as it is listed: its name as it is written, and its places as they are called.
    struct Section: Equatable, Identifiable, Sendable {
        var id: String
        var name: String
        var places: [HueGroup]
    }

    /// What a name that was said or typed stands for, in a request from outside the app's screens.
    enum Named: Equatable {
        case one(HueGroup)
        /// Several bridges have a place of that name, and the current place is on none of them.
        case onSeveralBridges
        case none
    }

    /// The bridges in the order they were paired.
    let sections: [Section]

    /// Whether there is more than one bridge, which is when a bridge is named at all.
    var several: Bool { sections.count > 1 }

    /// Every place, bridge by bridge.
    var all: [HueGroup] { sections.flatMap(\.places) }

    init(_ bridges: [BridgePlaces]) {
        let names = Self.names(of: bridges.map { ($0.id, $0.name) })
        let several = bridges.count > 1
        sections = zip(bridges, names).map { bridge, name in
            Section(id: bridge.id, name: name, places: bridge.places.map { place in
                var called = place
                // No one bridge of several is the whole home.
                if several, place.kind == .home {
                    called.name = name
                }
                return called
            })
        }
    }

    /// What each bridge is called. Few people rename a bridge, so two often have the same name: each of
    /// those is written with the last six characters of its id after it, in capitals.
    static func names(of bridges: [(id: String, name: String)]) -> [String] {
        func plain(_ name: String) -> String { name.trimmingCharacters(in: .whitespaces) }
        return bridges.map { bridge in
            let isShared = bridges.filter { plain($0.name).lowercased() == plain(bridge.name).lowercased() }.count > 1
            return isShared ? L10n.commonTwoParts(first: plain(bridge.name), second: bridge.id.suffix(6).uppercased()) : bridge.name
        }
    }

    /// The name of a bridge as it is written; nil with one bridge, which nothing names.
    func bridgeName(_ bridgeID: String) -> String? {
        several ? sections.first { $0.id == bridgeID }?.name : nil
    }

    func place(_ id: String?) -> HueGroup? {
        guard let id else { return nil }
        return sections.lazy.flatMap(\.places).first { $0.id == id }
    }

    /// What a place is called where it stands by itself: on the home screen, in what plays, on the Lock
    /// Screen, in an answer.
    func nameAlone(_ place: HueGroup) -> String {
        // As it is called now: a show may have started when there were more bridges, or fewer. And one can
        // still play in a place whose bridge has stopped answering and lists none.
        let listed = self.place(place.id)?.name
        guard let bridge = bridgeName(place.bridgeID) else { return listed ?? place.name }
        let name = listed ?? (place.kind == .home ? bridge : place.name)
        let elsewhere = sections.contains { section in
            section.id != place.bridgeID && section.places.contains { $0.name.lowercased() == name.lowercased() }
        }
        return elsewhere ? L10n.placeOnBridge(place: name, bridge: bridge) : name
    }

    /// The place the screens act on: the one that was chosen, or, when no bridge has that one now, the
    /// first place of the first bridge that has any.
    func current(_ chosen: String?) -> HueGroup? {
        place(chosen) ?? first
    }

    /// The first place of the first bridge that has one. A room comes before all the lights of the bridge,
    /// as it does when a bridge has just been paired: nobody should light everything by pressing Play in a
    /// place they did not choose.
    var first: HueGroup? {
        guard let places = sections.first(where: { !$0.places.isEmpty })?.places else { return nil }
        return places.first { $0.kind == .room } ?? places.first
    }

    /// The place a request means that names one (spec/bridges.md, section 5): the place of that name, if
    /// one bridge has it; if several have it, the one on the bridge of the current place, when that bridge
    /// has it. It never means another place instead.
    func named(_ text: String, currentBridge: String?) -> Named {
        func plain(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let wanted = plain(text)
        guard !wanted.isEmpty else { return .none }
        // A name with its bridge's says which one is meant.
        if let exact = all.first(where: { plain(nameAlone($0)) == wanted }) { return .one(exact) }
        let found = all.filter { plain($0.name) == wanted }
        guard let first = found.first else { return .none }
        guard Set(found.map(\.bridgeID)).count > 1 else { return .one(first) }
        return found.first { $0.bridgeID == currentBridge }.map(Named.one) ?? .onSeveralBridges
    }
}
