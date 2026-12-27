import AppIntents
import CoreSpotlight

/// Ties the app to Siri, Shortcuts and Spotlight.
@MainActor
enum SiriSupport {
    /// Call once, when the app starts, before any request from Siri can arrive.
    static func connect(_ model: AppModel) {
        AppDependencyManager.shared.add(dependency: model)
        model.onShowsChanged = { publishShows() }
        model.onShowStarted = { donate($0) }
        publishShows()
    }

    /// Tells the system which shows exist. Siri needs their names to understand "Play Aurora in Light of Huedot",
    /// and Spotlight lists them.
    static func publishShows() {
        LightOfDotShortcuts.updateAppShortcutParameters()
        guard #available(iOS 18.0, macOS 15.0, *) else { return }
        let shows = ShowLibrary.configs().map(ShowEntity.init)
        Task.detached(priority: .utility) {
            let index = CSSearchableIndex.default()
            try? await index.deleteAppEntities(ofType: ShowEntity.self)
            try? await index.indexAppEntities(shows)
        }
    }

    /// Lets Siri learn which shows are started by hand, so it can suggest them at the times they are used.
    private static func donate(_ config: ShowConfig) {
        let intent = PlayShowIntent(show: ShowEntity(config))
        Task.detached(priority: .utility) {
            _ = try? await IntentDonationManager.shared.donate(intent: intent)
        }
    }
}
