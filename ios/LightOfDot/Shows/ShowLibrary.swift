import Foundation

/// The shows as they are stored, for code that runs outside the app's screens (Siri, Shortcuts, Spotlight)
/// and may run before any screen exists.
enum ShowLibrary {
    /// The built-in shows followed by the ones made in the editor.
    static func configs(storage: Storage = Storage()) -> [ShowConfig] {
        ShowCatalog.all + storage.customShows.map(\.config)
    }

    static func config(id: String, storage: Storage = Storage()) -> ShowConfig? {
        configs(storage: storage).first { $0.id == id }
    }

    /// The shows a spoken or typed name can mean, best match first: the exact name, then names that start
    /// with the text, then names with a word that starts with it, then names that contain it.
    static func matching(_ text: String, in shows: [ShowConfig]) -> [ShowConfig] {
        let wanted = normalized(text)
        guard !wanted.isEmpty else { return [] }
        let ranked: [(rank: Int, show: ShowConfig)] = shows.compactMap { show in
            let name = normalized(show.name)
            if name == wanted { return (0, show) }
            if name.hasPrefix(wanted) { return (1, show) }
            if name.split(separator: " ").contains(where: { $0.hasPrefix(wanted) }) { return (2, show) }
            if name.contains(wanted) { return (3, show) }
            return nil
        }
        // Sorting by rank and then by place keeps shows of equal rank in the order of the list.
        return ranked.enumerated()
            .sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
            .map(\.element.show)
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
