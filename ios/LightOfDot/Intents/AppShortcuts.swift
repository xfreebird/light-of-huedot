import AppIntents

/// The things people can say to Siri, find in Spotlight or put on the Action button without setting anything
/// up. Every phrase has to name the app; the show names are filled in from the shows that exist.
struct LightOfDotShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .tangerine

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlayShowIntent(),
            phrases: [
                "Play \(\.$show) in \(.applicationName)",
                "Start \(\.$show) in \(.applicationName)",
                "Play a \(.applicationName) show",
                "Start a light show in \(.applicationName)",
            ],
            shortTitle: "Play Show",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: StopShowIntent(),
            phrases: [
                "Stop \(.applicationName)",
                "Stop the \(.applicationName) show",
                "Stop the light show in \(.applicationName)",
            ],
            shortTitle: "Stop Show",
            systemImageName: "stop.fill"
        )
        AppShortcut(
            intent: SetShowBrightnessIntent(),
            phrases: [
                "Set \(.applicationName) brightness",
                "Change the brightness in \(.applicationName)",
            ],
            shortTitle: "Brightness",
            systemImageName: "sun.max.fill"
        )
        AppShortcut(
            intent: AskAssistantIntent(),
            phrases: [
                "Ask \(.applicationName)",
                "Ask \(.applicationName) for a light show",
                "Make a light show with \(.applicationName)",
            ],
            shortTitle: "Ask for a Show",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: GetPlayingShowIntent(),
            phrases: [
                "What is playing in \(.applicationName)",
                "Which \(.applicationName) show is playing",
            ],
            shortTitle: "What's Playing",
            systemImageName: "questionmark.circle"
        )
        AppShortcut(
            intent: OpenShowIntent(),
            phrases: [
                "Open \(\.$target) in \(.applicationName)",
                "Show \(\.$target) in \(.applicationName)",
            ],
            shortTitle: "Open Show",
            systemImageName: "rectangle.portrait.and.arrow.forward"
        )
    }
}
