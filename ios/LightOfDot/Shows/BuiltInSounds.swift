import Foundation

/// A sound that comes with the app (spec/show-sound.md, section 5): the one made for a built-in show.
struct BuiltInSound: Equatable, Sendable {
    let showID: String

    var file: String { showID + ".mp3" }

    /// Where it is inside the app. Nil only in an app that was built without it.
    var url: URL? { BuiltInSounds.urls[showID] }
}

/// The sounds the built-in shows come with, one for each show but Live Sound, which listens and would
/// hear itself. The files are in the repository once, in `sounds/builtin`; the Xcode project puts that
/// folder into the app as it is, and the Linux packages put the files beside the program. The list is
/// `sounds/builtin/sounds.json`, and a test holds the two and the files in the built app together.
enum BuiltInSounds {
    /// The folder of the app's resources the files are in.
    static let folder = "builtin"

    static let all: [BuiltInSound] = [
        "aurora", "sunset", "ocean", "rainbow", "campfire", "thunder", "running-dot", "disco",
        "starlight", "fireworks", "lava", "zen", "yoga", "meditation", "rock", "gratitude",
    ].map(BuiltInSound.init(showID:))

    private static let byShow = Dictionary(uniqueKeysWithValues: all.map { ($0.showID, $0) })

    fileprivate static let urls: [String: URL] = byShow.compactMapValues { sound in
        #if os(Linux)
        InstalledFiles.sound(sound.file)
        #else
        Bundle.main.url(forResource: sound.showID, withExtension: "mp3", subdirectory: folder)
        #endif
    }

    /// The sound a show came with; nil for a show of the person's own and for Live Sound.
    static func of(_ showID: String) -> BuiltInSound? { byShow[showID] }
}

/// What the person changed about the sound a built-in show came with. Kept with the show's other settings.
struct BuiltInSoundSetting: Codable, Equatable, Sendable {
    /// The show's sound is switched off, whichever it has. That goes to the person's other devices.
    var isOff = false
    /// How loud the sound that came with the app plays, on this device. A file of the person's own has
    /// a volume of its own.
    var volume = 1.0

    var clamped: BuiltInSoundSetting {
        var result = self
        result.volume = min(max(volume.isFinite ? volume : 1, ShowSound.volumeRange.lowerBound), ShowSound.volumeRange.upperBound)
        return result
    }
}

/// What a show has for a sound and how it is set (spec/show-sound.md, sections 1 and 5). A built-in show
/// comes with a sound; the person may put a file of their own in its place, and may switch the show's
/// sound off. A show of the person's own has the file they gave it, or none.
struct SoundSetting: Equatable, Sendable {
    /// The file the person picked, or that was fetched for the show.
    var own: ShowSound?
    /// The sound the show came with; nil for a show of the person's own and for Live Sound.
    var cameWithApp: BuiltInSound?
    var isOff = false
    var cameWithAppVolume = 1.0

    /// Whether the show has a sound at all, heard or not.
    var hasSound: Bool { own != nil || cameWithApp != nil }

    var volume: Double { own?.volume ?? cameWithAppVolume }

    /// Whether the sound is really heard while its show plays: sounds are switched on in Settings, this
    /// show's is, and it is not turned down to nothing. Only then does the show count as one with a
    /// sound, wherever that makes a difference: for the app running off screen, the system's controls,
    /// the audio session, and whether the Hue Bridge carries the show on.
    func isHeard(playsSounds: Bool) -> Bool {
        playsSounds && hasSound && !isOff && volume > 0
    }
}
