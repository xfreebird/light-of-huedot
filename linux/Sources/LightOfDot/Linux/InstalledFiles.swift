import Foundation

/// The files that are installed with the program: the sounds the built-in shows come with. They are where
/// the packages put them, seen from the program itself: `../share/lightofhuedot` beside the folder it is in,
/// so an app unpacked anywhere finds its own.
enum InstalledFiles {
    /// The audio file of a built-in show, or nil when it is not there.
    static func sound(_ file: String) -> URL? {
        folders.lazy
            .map { $0.appendingPathComponent(file) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static let folders: [URL] = {
        var found: [URL] = []
        if let program = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe") {
            found.append(sounds(besideProgram: URL(fileURLWithPath: program)))
        }
        #if DEBUG
        // A build made for development is started from its build folder, with nothing installed.
        found.append(
            URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("sounds/builtin", isDirectory: true)
        )
        #endif
        return found
    }()

    static func sounds(besideProgram program: URL) -> URL {
        program.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("share/lightofhuedot/sounds", isDirectory: true)
    }
}
