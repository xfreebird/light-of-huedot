import AppIntents
import CoreTransferable

/// A show as Siri, Shortcuts and Spotlight know it: a built-in one, or one made in the editor.
struct ShowEntity: AppEntity, Hashable, Sendable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Light Show",
        numericFormat: "\(placeholder: .int) light shows"
    )
    static let defaultQuery = ShowEntityQuery()

    let id: String
    /// The properties a shortcut can read, filter and sort by ("Find Light Shows where Name contains…").
    @Property(title: "Name")
    var name: String
    @Property(title: "Tagline")
    var tagline: String
    @Property(title: "Made in the Editor")
    var isCustom: Bool
    /// What the show looks like, in a sentence or two. Handed on when a show is shared as text.
    let about: String

    init(_ config: ShowConfig) {
        id = config.id
        about = config.description
        name = config.name
        tagline = config.tagline
        isCustom = config.isCustom
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(tagline)",
            image: .init(systemName: isCustom ? "slider.horizontal.3" : "lightbulb.led.fill")
        )
    }

    /// Two entities are the same show when their ids are; a renamed show is still that show.
    static func == (lhs: ShowEntity, rhs: ShowEntity) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// A show can be passed on as text, so a shortcut can put it in a note, a message or a prompt.
extension ShowEntity: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.asText)
    }

    var asText: String {
        L10n.intentEntityAsText(name: name, tagline: tagline, about: about)
    }
}

/// Finds shows for Siri and Shortcuts: by id, by a spoken or typed name, or all of them to choose from.
struct ShowEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [ShowEntity] {
        let shows = ShowLibrary.configs()
        return identifiers.compactMap { id in shows.first { $0.id == id } }.map(ShowEntity.init)
    }

    func entities(matching string: String) async throws -> [ShowEntity] {
        ShowLibrary.matching(string, in: ShowLibrary.configs()).map(ShowEntity.init)
    }

    func suggestedEntities() async throws -> [ShowEntity] {
        ShowLibrary.configs().map(ShowEntity.init)
    }
}

/// Gives Shortcuts its "Find Light Shows" action, with filters and sorting.
extension ShowEntityQuery: EntityPropertyQuery {
    /// A filter, as a test a show passes or fails.
    typealias ComparatorMappingType = ShowFilter

    static let properties = QueryProperties {
        Property(\ShowEntity.$name) {
            EqualToComparator { wanted in ShowFilter { $0.name.compare(wanted, options: ShowFilter.loose) == .orderedSame } }
            ContainsComparator { wanted in ShowFilter { $0.name.range(of: wanted, options: ShowFilter.loose) != nil } }
        }
        Property(\ShowEntity.$tagline) {
            ContainsComparator { wanted in ShowFilter { $0.tagline.range(of: wanted, options: ShowFilter.loose) != nil } }
        }
        Property(\ShowEntity.$isCustom) {
            EqualToComparator { wanted in ShowFilter { $0.isCustom == wanted } }
        }
    }

    static let sortingOptions = SortingOptions {
        SortableBy(\ShowEntity.$name)
    }

    func entities(
        matching comparators: [ShowFilter],
        mode: ComparatorMode,
        sortedBy: [Sort<ShowEntity>],
        limit: Int?
    ) async throws -> [ShowEntity] {
        let shows = ShowLibrary.configs().map(ShowEntity.init)
        var found = ShowFilter.apply(comparators, matchingAll: mode == .and, to: shows)
        if let sort = sortedBy.first {
            let ascending = sort.order == .ascending
            found.sort { first, second in
                let order = first.name.localizedCaseInsensitiveCompare(second.name)
                return ascending ? order == .orderedAscending : order == .orderedDescending
            }
        }
        return limit.map { Array(found.prefix(max($0, 0))) } ?? found
    }
}

/// One condition of a "Find Light Shows" action.
struct ShowFilter: Sendable {
    static let loose: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    let passes: @Sendable (ShowEntity) -> Bool

    init(_ passes: @escaping @Sendable (ShowEntity) -> Bool) {
        self.passes = passes
    }

    /// The shows that pass every filter, or any of them. No filters lets every show through.
    static func apply(_ filters: [ShowFilter], matchingAll: Bool, to shows: [ShowEntity]) -> [ShowEntity] {
        guard !filters.isEmpty else { return shows }
        return shows.filter { show in
            matchingAll ? filters.allSatisfy { $0.passes(show) } : filters.contains { $0.passes(show) }
        }
    }
}

/// Lets Spotlight list the shows, so a search for "Aurora" finds it and a tap opens it.
@available(iOS 18.0, macOS 15.0, *)
extension ShowEntity: IndexedEntity {}

enum EntityIdentifierFactory {
    /// How the system refers to one show, for telling it what is on screen.
    @available(iOS 18.2, macOS 15.2, *)
    static func show(id: String) -> EntityIdentifier {
        EntityIdentifier(for: ShowEntity.self, identifier: id)
    }
}
