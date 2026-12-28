import CAdwaita
import Foundation

/// What the app was started with.
///
///     lightofhuedot [--demo] [--no-intro] [link …]
///
/// A link is a show link, `lightofhuedot://import/…` or the web address of a shared show; the desktop
/// starts the app with one when such a link is pressed.
///
/// Builds made for development also take, next to `--demo` and only then, the arguments the pictures of
/// the app are taken with: `--appearance light|dark|system`, `--screen home|show|editor|settings|import`,
/// `--show <id>|custom`, `--autoplay`, `--storeshots` (no words on the stage that say it is demo mode),
/// `--intro-at <seconds>` (the intro held still at one moment) and `--motion on|off` (things move, or do
/// not, whatever the desktop says: a desktop in a virtual machine turns animations off). The app people
/// get ignores them, so no argument can reach a light.
struct LaunchArguments: Equatable {
    /// Six lights on screen, no bridge, nothing remembered from this run.
    var demo = false
    var noIntro = false
    /// The intro stands still at this many seconds.
    var introAt: Double?
    /// Whether things move, when that is not left to the desktop.
    var motion: Bool?
    /// What the storage sees as the arguments of this run, under the names the Apple apps use.
    var storage: [String: String] = [:]
    var links: [String] = []

    /// Arguments that open one screen for a picture: the intro would only be in the way.
    var isForPictures: Bool {
        storage["screen"] != nil || storage["show"] != nil || storage["autoplay"] != nil || storage["storeshots"] != nil
    }

    /// - Parameter development: whether this is a build made for development.
    init(_ arguments: [String], development: Bool) {
        var picture: [String: String] = [:]
        var index = 0
        func value() -> String? {
            guard index + 1 < arguments.count else { return nil }
            index += 1
            return arguments[index]
        }
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--demo": demo = true
            case "--no-intro": noIntro = true
            case "--autoplay": picture["autoplay"] = "YES"
            case "--storeshots": picture["storeshots"] = "YES"
            case "--appearance", "--screen", "--show":
                if let given = value() {
                    picture[String(argument.dropFirst(2))] = given
                }
            case "--intro-at":
                if let given = value(), let seconds = Double(given), seconds.isFinite, seconds >= 0 {
                    introAt = seconds
                }
            case "--motion":
                if let given = value(), given == "on" || given == "off" {
                    motion = given == "on"
                }
            default:
                // Anything else that starts with a dash is not ours and is dropped; the rest are links.
                if !argument.hasPrefix("-") {
                    links.append(argument)
                }
            }
            index += 1
        }
        if development, demo {
            storage = picture
        } else {
            introAt = nil
            motion = nil
        }
        if demo {
            storage["demo"] = "YES"
        }
    }

    /// Whether the intro is shown when the window opens (spec/intro.md, section 3): once at the start, not in
    /// front of a show link, and not in front of a screen that was opened for a picture.
    func intro(opensWithLink: Bool) -> IntroChoice {
        if let introAt {
            return .held(introAt)
        }
        return opensWithLink || noIntro || isForPictures ? .none : .plays
    }

    static var isDevelopmentBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }
}

/// The running app: one window, opened once, to which every later start hands its link.
@MainActor
final class App {
    nonisolated static let identifier = "io.github.xfreebird.LightOfHuedot"

    private let arguments: LaunchArguments
    private let application: UnsafeMutablePointer<AdwApplication>
    private var model: AppModel?
    private var window: AppWindow?
    private var inhibitCookie: guint = 0
    private var ending = false

    init(arguments: LaunchArguments) {
        self.arguments = arguments
        // Links are handed over as things to open. In demo mode the app stands alone: it neither takes over
        // a running app nor is taken over, so a demo cannot end up in the window that drives real lights.
        // (Swift does not see the names of these flags: G_APPLICATION_HANDLES_OPEN and G_APPLICATION_NON_UNIQUE.)
        var flags: UInt32 = 1 << 2
        if arguments.demo {
            flags |= 1 << 5
        }
        application = adw_application_new(Self.identifier, GApplicationFlags(rawValue: flags))
        g_set_application_name("Light of Huedot")
        gtk_window_set_default_icon_name(Self.identifier)

        onSignal(application, "activate") { [weak self] in
            MainActor.assumeIsolated { self?.activate(links: []) }
        }
        onOpen(application) { [weak self] links in
            MainActor.assumeIsolated { self?.activate(links: links) }
        }
    }

    func run() -> Int32 {
        // Only the program's name and the links go to GTK; the other arguments were read above.
        var argv: [UnsafeMutablePointer<CChar>?] = ([CommandLine.arguments.first ?? "lightofhuedot"] + arguments.links).map { strdup($0) }
        defer { argv.forEach { free($0) } }
        let status = argv.withUnsafeMutableBufferPointer { buffer in
            g_application_run(application.cast(), Int32(buffer.count), buffer.baseAddress)
        }
        g_object_unref(application.raw)
        return status
    }

    /// The app was started, or started again while it runs: with links when a show link was pressed.
    private func activate(links: [String]) {
        let first = window == nil
        if first {
            open(withIntro: links.isEmpty)
        }
        guard let window, let model else { return }
        gtk_window_present(window.window.cast())
        guard let link = links.first else { return }
        // A show link is not kept waiting behind the intro.
        window.endIntro()
        Task { await model.receive(link: link) }
    }

    private func open(withIntro: Bool) {
        MainLoop.attachSwiftMainQueue()
        Theme.install()
        #if DEBUG
        // A build made for development is started from its build folder, where no icon is installed: it
        // takes the icons from the source folder (linux/data/icons).
        let icons = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("data/icons")
        gtk_icon_theme_add_search_path(gtk_icon_theme_get_for_display(gdk_display_get_default()), icons.path)
        #endif
        if let motion = arguments.motion {
            setAnimationsEnabled(motion)
        }

        let defaults: FileDefaults
        if arguments.demo {
            defaults = FileDefaults(settings: nil, shows: nil, arguments: arguments.storage)
        } else {
            let files = FileDefaults.standardFiles()
            defaults = FileDefaults(settings: files.settings, shows: files.shows)
        }
        let model = AppModel(storage: Storage(defaults: defaults))
        self.model = model

        Platform.applyAppearance = { Theme.apply($0) }
        Platform.playingChanged = { [weak self] playing, keepAwake in
            self?.keepAwake(playing && keepAwake)
        }
        Theme.apply(model.appearance)

        let window = AppWindow(application: application, model: model, intro: arguments.intro(opensWithLink: !withIntro))
        self.window = window
        window.onCloseRequest = { [weak self] in
            self?.end() ?? false
        }
        for signal in [SIGINT, SIGTERM] {
            onUnixSignal(signal) { [weak self] in
                MainActor.assumeIsolated {
                    if self?.end() != true {
                        self?.quit()
                    }
                }
            }
        }

        Task {
            await model.bootstrap()
            await PictureArguments.apply(to: model, defaults: defaults)
            window.firstScreenIsReady()
        }
    }

    /// The window is closing, or the session ends. A show that plays on real lights is stopped first and
    /// the lights are put back; the app leaves when that is done. Returns true when it stays for that.
    private func end() -> Bool {
        guard let model, let window, !ending, model.activeShowID != nil, !model.isDemo else { return false }
        ending = true
        gtk_widget_set_visible(window.window, 0)
        Task {
            _ = await model.stopAndSettle()
            self.quit()
        }
        return true
    }

    private func quit() {
        g_application_quit(application.cast())
    }

    /// Asks the desktop not to blank the screen or go to sleep while a show plays, if the person wants that.
    private func keepAwake(_ on: Bool) {
        if on, inhibitCookie == 0, let window {
            inhibitCookie = gtk_application_inhibit(
                application.cast(), window.window.cast(),
                GtkApplicationInhibitFlags(rawValue: GTK_APPLICATION_INHIBIT_IDLE.rawValue | GTK_APPLICATION_INHIBIT_SUSPEND.rawValue),
                L10n.homeNowPlaying
            )
        } else if !on, inhibitCookie != 0 {
            gtk_application_uninhibit(application.cast(), inhibitCookie)
            inhibitCookie = 0
        }
    }
}

/// Starts the app and returns when its window is closed. The value is the program's exit status.
public func runLightOfHuedot() -> Int32 {
    let arguments = LaunchArguments(Array(CommandLine.arguments.dropFirst()), development: LaunchArguments.isDevelopmentBuild)
    return MainActor.assumeIsolated {
        App(arguments: arguments).run()
    }
}
