import AppIntents

/// A room, a zone or the whole home, as Siri and Shortcuts know it. A request may name one; without one it
/// means the current place, the one chosen in the app (spec/rooms.md, section 4).
struct PlaceEntity: AppEntity, Hashable, Sendable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Place",
        numericFormat: "\(placeholder: .int) places"
    )
    static let defaultQuery = PlaceEntityQuery()

    /// The place's id on the bridge.
    let id: String
    let name: String
    let lights: Int

    init(id: String, name: String, lights: Int) {
        self.id = id
        self.name = name
        self.lights = lights
    }

    init(_ group: HueGroup) {
        self.init(id: group.id, name: group.name, lights: group.lightIDs.count)
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(L10n.countLights(lights))",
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

/// Finds the places of the bridge for Siri and Shortcuts: by id, by a spoken or typed name, or all of them.
struct PlaceEntityQuery: EntityStringQuery {
    @Dependency private var model: AppModel

    /// A place that is gone still comes back as itself, under its id: a shortcut that names it is then
    /// refused when it runs. Were it left out, the shortcut would run as if it named no place, and play
    /// somewhere else.
    @MainActor
    func entities(for identifiers: [String]) async throws -> [PlaceEntity] {
        await model.bootstrap()
        return identifiers.map { id in
            model.groups.first { $0.id == id }.map(PlaceEntity.init) ?? PlaceEntity(id: id, name: id, lights: 0)
        }
    }

    @MainActor
    func entities(matching string: String) async throws -> [PlaceEntity] {
        await model.bootstrap()
        return PlaceEntityQuery.matching(string, in: model.groups).map(PlaceEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [PlaceEntity] {
        await model.bootstrap()
        return model.groups.map(PlaceEntity.init)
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
