import Foundation

/// The files every app's tests read are in the repository's `spec` folder. The Apple apps copy them into
/// their test bundle; here they are read where they are.
enum SpecFile {
    /// The repository, found from where this file is: linux/Tests/LightOfDotTests/SpecFile.swift.
    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func url(_ name: String) -> URL {
        repository.appendingPathComponent("spec").appendingPathComponent(name)
    }
}
