import Foundation

/// What a show keeps about its sound, next to its speed and brightness (spec/show-sound.md, section 1).
struct ShowSound: Codable, Equatable, Sendable {
    static let volumeRange: ClosedRange<Double> = 0...1
    /// A larger file is refused.
    static let maxBytes = 100 * 1024 * 1024

    /// The name the file had when it was picked. Only for showing.
    var name: String
    /// The name of the copy in the app's own storage. It begins with the show's id.
    var file: String
    /// From 0 to 1.
    var volume = 1.0
    /// The copy's SHA-256, as 64 hexadecimal digits in lower case, and its size in bytes. By these the
    /// person's devices tell whether they have the same file (section 4). Nil for a copy from before
    /// they were kept, until the app has worked them out.
    var sum: String?
    var size: Int?

    var clamped: ShowSound {
        var result = self
        result.volume = min(max(volume.isFinite ? volume : 1, Self.volumeRange.lowerBound), Self.volumeRange.upperBound)
        return result
    }

    /// A SHA-256 as it is written wherever the apps write one: 64 hexadecimal digits in lower case.
    static func isSum(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

/// The copies of the audio files, and what the shows keep about them, in a folder of the app's own.
///
/// The folder is left out of every backup, and a show link does not know that a show has a sound. That
/// is also why what a show keeps about its sound is written here and not beside the shows' other
/// settings, which a backup takes along: after a restore on another device there is no sound, and nothing
/// on the device that says there should be one. On Apple devices the sounds travel another way, through
/// the person's own iCloud (`SoundSync`); what a device remembers for that is kept in this folder too, so
/// that it never speaks of files that are not here.
struct SoundLibrary: Sendable {
    enum Refusal: Error, Equatable {
        /// Larger than `ShowSound.maxBytes`.
        case tooLarge
        /// The file could not be read or copied.
        case unreadable
    }

    let directory: URL
    /// Asks the system to leave the folder out of backups. Whether a disk keeps what it is asked differs
    /// from machine to machine, so tests put a note-taker here to see that the app asks.
    private let leaveOutOfBackups: @Sendable (URL) -> Void

    init(
        directory: URL = SoundLibrary.standardDirectory,
        leavingOutOfBackups: @escaping @Sendable (URL) -> Void = { SoundLibrary.excludeFromBackups($0) }
    ) {
        self.directory = directory
        leaveOutOfBackups = leavingOutOfBackups
    }

    /// Marks a folder as one that no backup takes along: not a backup of an iPhone to iCloud or to a
    /// computer, and not Time Machine on a Mac. What goes to the person's other devices goes there by
    /// itself (spec/show-sound.md, section 4), never by way of a backup.
    static func excludeFromBackups(_ folder: URL) {
        #if canImport(Darwin)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = folder
        try? folder.setResourceValues(values)
        #endif
    }

    /// Beside the app's other data, in a folder with the app's name on it: where an app is not kept in a
    /// container of its own, the folder for such data is one that all apps share. An Apple TV lets an app
    /// keep files among its caches only, and may empty those when it needs the room; the sounds are
    /// fetched again then (spec/show-sound.md, section 4).
    static var standardDirectory: URL {
        #if os(tvOS)
        let place = FileManager.SearchPathDirectory.cachesDirectory
        #else
        let place = FileManager.SearchPathDirectory.applicationSupportDirectory
        #endif
        let base = FileManager.default.urls(for: place, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "lightofhuedot", isDirectory: true)
            .appendingPathComponent("Sounds", isDirectory: true)
    }

    private var index: URL { directory.appendingPathComponent("sounds.json") }
    /// What `SoundSync` remembers on this device.
    private var syncState: URL { directory.appendingPathComponent("sync.json") }
    /// The sounds of community shows that are still to be fetched (`CommunitySound`).
    private var offers: URL { directory.appendingPathComponent("offers.json") }

    /// What each show keeps about its sound, by the show's id. Anything unreadable counts as no sound.
    func load() -> [String: ShowSound] {
        guard let data = try? Data(contentsOf: index),
              let decoded = try? JSONDecoder().decode([String: ShowSound].self, from: data)
        else { return [:] }
        // A name that leads out of the folder is not one this app wrote.
        return decoded.filter { Self.isPlainName($0.value.file) }.mapValues(\.clamped)
    }

    func save(_ sounds: [String: ShowSound]) {
        if sounds.isEmpty, !FileManager.default.fileExists(atPath: directory.path) { return }
        guard prepare(), let data = try? JSONEncoder().encode(sounds) else { return }
        try? data.write(to: index, options: .atomic)
    }

    /// What the syncing of sounds remembers between launches; nil when there is nothing yet.
    func loadSyncState() -> Data? {
        try? Data(contentsOf: syncState)
    }

    func saveSyncState(_ state: Data) {
        guard prepare() else { return }
        try? state.write(to: syncState, options: .atomic)
    }

    /// The sounds that came with community shows and are not here yet, by the show's id. They are kept
    /// on this device only. Whatever is not as a link could have written it is dropped.
    func loadOffers() -> [String: CommunitySound] {
        guard let data = try? Data(contentsOf: offers),
              let decoded = try? JSONDecoder().decode([String: CommunitySound].self, from: data)
        else { return [:] }
        return decoded.compactMapValues { CommunitySound(file: $0.file, size: String($0.size), sum: $0.sum) }
    }

    func saveOffers(_ kept: [String: CommunitySound]) {
        if kept.isEmpty {
            try? FileManager.default.removeItem(at: offers)
            return
        }
        guard prepare(), let data = try? JSONEncoder().encode(kept) else { return }
        try? data.write(to: offers, options: .atomic)
    }

    func url(for sound: ShowSound) -> URL {
        directory.appendingPathComponent(sound.file)
    }

    /// Whether the copy is still there.
    func holds(_ sound: ShowSound) -> Bool {
        Self.isPlainName(sound.file) && FileManager.default.fileExists(atPath: url(for: sound).path)
    }

    /// Copies a file the person picked into the folder, under the show's id, and returns what the show
    /// keeps about it. The original can be moved or deleted afterwards. Nothing is kept of a file that
    /// is too large.
    func adopt(_ source: URL, for showID: String) throws -> ShowSound {
        let size = (try? FileManager.default.attributesOfItem(atPath: source.path)[.size] as? NSNumber)?.int64Value
        guard let size else { throw Refusal.unreadable }
        guard size <= Int64(ShowSound.maxBytes) else { throw Refusal.tooLarge }
        guard size > 0, prepare() else { throw Refusal.unreadable }
        var sound = ShowSound(
            name: source.lastPathComponent,
            file: Self.fileName(showID: showID, extension: source.pathExtension, token: UUID().uuidString)
        )
        do {
            try FileManager.default.copyItem(at: source, to: url(for: sound))
        } catch {
            throw Refusal.unreadable
        }
        // Of the copy, which is what the app plays and what goes to the person's other devices.
        sound.sum = SoundSum.of(url(for: sound))
        sound.size = Int(size)
        return sound
    }

    /// The same sound with the sum and size of its copy worked out, for a copy from before they were
    /// kept. Nil when the copy cannot be read.
    func measured(_ sound: ShowSound) -> ShowSound? {
        guard holds(sound), let sum = SoundSum.of(url(for: sound)),
              let size = (try? FileManager.default.attributesOfItem(atPath: url(for: sound).path)[.size] as? NSNumber)?.intValue
        else { return nil }
        var result = sound
        result.sum = sum
        result.size = size
        return result
    }

    /// Takes in a file that iCloud brought for a show: it is copied into the folder only if its SHA-256
    /// is the one the devices agreed on. `name` is the name the file had where it was picked; the copy
    /// gets its extension, by which the system knows the file's kind. Nil when the file is not that one,
    /// or cannot be read.
    func adopt(fetched source: URL, named name: String, sum: String, for showID: String) -> ShowSound? {
        guard SoundSum.of(source) == sum, prepare(),
              let size = (try? FileManager.default.attributesOfItem(atPath: source.path)[.size] as? NSNumber)?.intValue
        else { return nil }
        let kind = URL(fileURLWithPath: name).pathExtension
        let sound = ShowSound(
            name: name,
            file: Self.fileName(showID: showID, extension: kind, token: UUID().uuidString),
            sum: sum,
            size: size
        )
        guard (try? FileManager.default.copyItem(at: source, to: url(for: sound))) != nil else { return nil }
        return sound
    }

    /// Deletes the copy.
    func discard(_ sound: ShowSound) {
        guard Self.isPlainName(sound.file) else { return }
        try? FileManager.default.removeItem(at: url(for: sound))
    }

    /// Deletes every copy that no show keeps: what a removal that was cut short left behind.
    func discardAll(except sounds: [String: ShowSound]) {
        let kept = Set(sounds.values.map(\.file))
            .union([index, syncState, offers].map(\.lastPathComponent))
        let found = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in found where !kept.contains(name) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// The copy's name: the show's id, a few characters that tell one copy from the next (a copy that
    /// plays is never written over), and the extension the file had, by which the system knows its kind.
    static func fileName(showID: String, extension ext: String, token: String) -> String {
        func plain(_ text: String, limit: Int) -> String {
            String(text.unicodeScalars.filter { isPlain($0) }.prefix(limit).map(Character.init))
        }
        let id = plain(showID, limit: 80)
        let kind = plain(ext.lowercased(), limit: 8)
        let name = (id.isEmpty ? "show" : id) + "." + plain(token.lowercased(), limit: 8)
        return kind.isEmpty ? name : name + "." + kind
    }

    private static func isPlain(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z", "0"..."9", "-", "_": true
        default: false
        }
    }

    /// A file name of this folder: no path, nothing hidden.
    static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && name.count <= 120
            && name.unicodeScalars.allSatisfy { isPlain($0) || $0 == "." }
    }

    /// Makes the folder if it is not there, and keeps it out of backups.
    private func prepare() -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return false
        }
        leaveOutOfBackups(directory)
        return true
    }

    #if DEBUG
    /// A short, quiet tone as a WAV file, for trying the sound of a show without an audio file at hand
    /// (the start argument `-sound tone`) and for tests: two notes a fifth apart that fade in and out,
    /// so that the loop has no click. Mono, 16 bits, 22 050 samples a second.
    static func testTone(seconds: Double = 2) -> Data {
        let rate = 22_050
        let count = Int(Double(rate) * seconds)
        var samples = Data(capacity: count * 2)
        for index in 0..<count {
            let time = Double(index) / Double(rate)
            let edge = min(time, seconds - time, 0.25) / 0.25
            let value = (sin(2 * .pi * 220 * time) + sin(2 * .pi * 330 * time)) * 0.12 * edge
            let sample = Int16(max(-1, min(1, value)) * Double(Int16.max))
            samples.append(UInt8(truncatingIfNeeded: sample))
            samples.append(UInt8(truncatingIfNeeded: sample >> 8))
        }
        func bytes(_ value: Int, _ width: Int) -> [UInt8] {
            (0..<width).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        }
        var file = Data("RIFF".utf8)
        file.append(contentsOf: bytes(36 + samples.count, 4))
        file.append(Data("WAVEfmt ".utf8))
        file.append(contentsOf: bytes(16, 4) + bytes(1, 2) + bytes(1, 2) + bytes(rate, 4) + bytes(rate * 2, 4) + bytes(2, 2) + bytes(16, 2))
        file.append(Data("data".utf8))
        file.append(contentsOf: bytes(samples.count, 4))
        file.append(samples)
        return file
    }
    #endif
}

/// Decides which sound plays and says what the player has to do about it (spec/show-sound.md, section 2).
///
/// One sound at a time: that of the show started last among the playing shows that have one. When that
/// show stops, the sound of the one started before it comes back, from its beginning.
struct SoundDirector: Equatable, Sendable {
    /// A sound that can be heard: a copy of the person's file, or one that came with the app.
    struct Sound: Equatable, Sendable {
        var url: URL
        var volume = 1.0
    }

    /// A place that plays, as far as its sound goes.
    struct Candidate: Equatable, Sendable {
        var placeID: String
        /// The place's name, for the system's controls.
        var place: String
        var showID: String
        var showName: String
        var startedAt: Date
        /// The person holds this place's show. Its sound waits with it.
        var isPaused = false
        /// The show's sound, when it has one that is heard. A sound that is switched off, turned down to
        /// nothing or gone is none, and a show that listens never has one.
        var sound: Sound?
    }

    /// The sound that plays.
    struct Cue: Equatable, Sendable {
        var placeID: String
        var showID: String
        var startedAt: Date
        var url: URL
        /// The show's name and where it plays, as the system's controls show them.
        var title: String
        var place: String
        var volume: Double
        var isPaused: Bool

        /// The file's name.
        var file: String { url.lastPathComponent }

        /// The same show, started at the same moment in the same place, with the same file.
        func continues(_ other: Cue) -> Bool {
            placeID == other.placeID && showID == other.showID && startedAt == other.startedAt && url == other.url
        }
    }

    /// One thing for the player to do.
    enum Step: Equatable, Sendable {
        /// Play this sound from its beginning, in place of whatever plays.
        case play(Cue)
        case pause
        case resume
        case volume(Double)
        /// The show was renamed, or its place was.
        case describe(title: String, place: String)
        case stop
    }

    private(set) var cue: Cue?

    /// Takes in what plays now, in the order it was started, and returns what the player has to do.
    mutating func follow(_ candidates: [Candidate]) -> [Step] {
        let wanted: Cue? = candidates.last { $0.sound != nil }.flatMap { candidate in
            candidate.sound.map { sound in
                Cue(
                    placeID: candidate.placeID, showID: candidate.showID, startedAt: candidate.startedAt, url: sound.url,
                    title: candidate.showName, place: candidate.place, volume: sound.volume, isPaused: candidate.isPaused
                )
            }
        }
        defer { cue = wanted }
        guard let wanted else {
            return cue == nil ? [] : [.stop]
        }
        guard let cue, wanted.continues(cue) else {
            return wanted.isPaused ? [.play(wanted), .pause] : [.play(wanted)]
        }
        var steps: [Step] = []
        if wanted.title != cue.title || wanted.place != cue.place {
            steps.append(.describe(title: wanted.title, place: wanted.place))
        }
        if wanted.volume != cue.volume {
            steps.append(.volume(wanted.volume))
        }
        if wanted.isPaused != cue.isPaused {
            steps.append(wanted.isPaused ? .pause : .resume)
        }
        return steps
    }
}

/// What the player tells the app.
enum ShowSoundEvent: Equatable, Sendable {
    /// `isSounding` changed: the system took the sound away (a phone call, another app) or gave it back.
    case soundingChanged
    /// The file cannot be played: it is gone or damaged.
    case failed
    /// The system's controls (Control Centre, the Lock Screen, a headset) ask for this.
    case pauseAsked, playAsked, toggleAsked, stopAsked
}

/// Plays the sound of a show. Every app that has sounds puts its player here; tests put a stand-in.
@MainActor
protocol ShowSoundOutput: AnyObject {
    /// Whether this device can play the file.
    func canPlay(_ url: URL) async -> Bool
    /// Plays the file in a loop from its beginning, fading in, in place of whatever played. `title` and
    /// `place` are what the system's controls show.
    func play(_ url: URL, volume: Double, title: String, place: String)
    func pause()
    func resume()
    /// Acts at once.
    func setVolume(_ volume: Double)
    func describe(title: String, place: String)
    /// Fades out and ends.
    func stop()
    /// True while the sound is heard or about to be: it was asked to play, and neither a pause, the
    /// system nor a volume of nothing holds it. While it is true, iOS keeps the app running off screen.
    var isSounding: Bool { get }
    var onEvent: ((ShowSoundEvent) -> Void)? { get set }
}
