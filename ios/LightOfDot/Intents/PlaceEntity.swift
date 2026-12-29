import AppIntents

/// A room, a zone or the whole home, as Siri and Shortcuts know it. A request may name one; without one it
/// means the current place, the one chosen in the app (spec/rooms.md, section 4).
struct PlaceEntity: AppEntity, Hashable, Sendable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Place",
        numericFormat: "\(placeholder: .int) places"
    )
    static let defaultQuery = PlaceEntityQuery()

    /// The bridge's id and the place's id on that bridge (`PlaceID`). A shortcut that was made while the
    /// app knew one bridge has the latter alone, and goes on meaning the same place.
    let id: String
    let name: String
    let lights: Int
    /// The name of the bridge the place is on, when several are paired.
    let bridge: String?

    init(id: String, name: String, lights: Int, bridge: String? = nil) {
        self.id = id
        self.name = name
        self.lights = lights
        self.bridge = bridge
    }

    /// `id` is the identifier the place was asked for with, when it is not the one it has now.
    init(_ group: HueGroup, id: String? = nil, in list: PlaceList) {
        self.init(id: id ?? group.id, name: group.name, lights: group.lightIDs.count, bridge: list.bridgeName(group.bridgeID))
    }

    /// What stands under the name: how many lights the place has, and its bridge when there are several.
    private var detail: String {
        let count = L10n.countLights(lights)
        return bridge.map { L10n.commonTwoParts(first: $0, second: count) } ?? count
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            // With several bridges each place is offered with its bridge's name (spec/bridges.md, section 5).
            subtitle: "\(detail)",
            image: .init(systemName: "lightbulb.fill")
        )
    }

    /// Two entities are the same place when their ids are; a renamed room is still that room.
    static func == (lhs: PlaceEntity, rhs: PlaceEntity) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// Finds the places of the bridges for Siri and Shortcuts: by id, by a spoken or typed name, or all of them.
struct PlaceEntityQuery: EntityStringQuery {
    @Dependency private var model: AppModel

    /// A place that is gone still comes back as itself, under its id: a shortcut that names it is then
    /// refused when it runs. Were it left out, the shortcut would run as if it named no place, and play
    /// somewhere else.
    @MainActor
    func entities(for identifiers: [String]) async throws -> [PlaceEntity] {
        await model.bootstrap()
        return identifiers.map { id in
            model.place(withID: id).map { PlaceEntity($0, id: id, in: model.placeList) } ?? PlaceEntity(id: id, name: id, lights: 0)
        }
    }

    @MainActor
    func entities(matching string: String) async throws -> [PlaceEntity] {
        await model.bootstrap()
        let list = model.placeList
        return PlaceEntityQuery.matching(string, in: list, currentBridge: model.selectedGroup?.bridgeID).map { PlaceEntity($0, in: list) }
    }

    @MainActor
    func suggestedEntities() async throws -> [PlaceEntity] {
        await model.bootstrap()
        let list = model.placeList
        return list.all.map { PlaceEntity($0, in: list) }
    }

    /// The places a spoken or typed name can mean among those of several bridges (spec/bridges.md,
    /// section 5). Of places on several bridges that have this very name it is the one on the bridge of the
    /// current place. When that bridge has none they are all handed back, each with its bridge's name, and
    /// the system asks which one is meant: it can ask, so nothing has to be refused.
    static func matching(_ text: String, in list: PlaceList, currentBridge: String?) -> [HueGroup] {
        let found = matching(text, in: list.all)
        switch list.named(text, currentBridge: currentBridge) {
        case .one(let place):
            return [place] + found.filter { $0.id != place.id && $0.name.lowercased() != place.name.lowercased() }
        case .onSeveralBridges, .none:
            return found
        }
    }

    /// The places a spoken or typed name can mean, best match first: the exact name, then names that start
    /// with the text, then names that contain it.
    static func matching(_ text: String, in groups: [HueGroup]) -> [HueGroup] {
        func plain(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let wanted = plain(text)
        guard !wanted.isEmpty else { return [] }
        let ranked: [(rank: Int, group: HueGroup)] = groups.compactMap { group in
            let name = plain(group.name)
            if name == wanted { return (0, group) }
            if name.hasPrefix(wanted) { return (1, group) }
            if name.contains(wanted) { return (2, group) }
            return nil
        }
        return ranked.enumerated()
            .sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
            .map(\.element.group)
    }
}
