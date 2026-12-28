import CloudKit
import Foundation
#if os(macOS)
import Security
#elseif targetEnvironment(simulator)
import MachO
#endif

/// The sounds of shows in the person's private iCloud database (spec/show-sound.md, section 4).
///
/// One record of type `ShowSound` for each show that has a sound, in the default zone of the private
/// database of the container below. Its name is the show's id; it has `file`, the audio as an asset, and
/// `sum`, the file's SHA-256 as text. Records are fetched, saved and deleted by name and in no other way:
/// there are no queries, no zones of the app's own, no subscriptions and no push. What tells a device
/// that something changed is iCloud's key-value store (`SoundSync`).
@MainActor
final class CloudKitSounds: SoundCloud {
    static let container = "iCloud.com.xfreebird.lightofhuedot"
    static let recordType = "ShowSound"
    /// The record's two fields.
    static let fileField = "file"
    static let sumField = "sum"

    /// The app's database, in a build that may use CloudKit; nil in one that may not (`CloudEntitlement`).
    static var ifEntitled: CloudKitSounds? {
        CloudEntitlement.allowsCloudKit(container: container) ? CloudKitSounds() : nil
    }

    /// Made when a sound is first sent or fetched, and not before: an app that has no sounds asks
    /// CloudKit for nothing.
    private lazy var database = CKContainer(identifier: Self.container).privateCloudDatabase

    private var configuration: CKOperation.Configuration {
        let configuration = CKOperation.Configuration()
        // No answer in half a minute counts as no network; the file itself may take its time.
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 600
        return configuration
    }

    func sum(of name: String) async throws -> String? {
        let id = CKRecord.ID(recordName: name)
        do {
            let found = try await database.configuredWith(configuration: configuration) { database in
                try await database.records(for: [id], desiredKeys: [Self.sumField])
            }
            switch found[id] {
            case .success(let record): return record[Self.sumField] as? String
            case .failure(let error): return try Self.missing(error)
            case nil: return nil
            }
        } catch {
            return try Self.missing(error)
        }
    }

    func file(of name: String) async throws -> URL? {
        let id = CKRecord.ID(recordName: name)
        do {
            let record = try await database.configuredWith(configuration: configuration) { database in
                try await database.record(for: id)
            }
            return (record[Self.fileField] as? CKAsset)?.fileURL
        } catch {
            return try Self.missing(error)
        }
    }

    func save(_ file: URL, sum: String, as name: String) async throws {
        // A new record under a name that is taken, saved whole and without comparing versions, takes
        // the place of the one that was there.
        let record = CKRecord(recordType: Self.recordType, recordID: CKRecord.ID(recordName: name))
        record[Self.fileField] = CKAsset(fileURL: file)
        record[Self.sumField] = sum
        do {
            let done = try await database.configuredWith(configuration: configuration) { database in
                try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys, atomically: false)
            }
            if case .failure(let error)? = done.saveResults[record.recordID] {
                throw error
            }
        } catch {
            throw Self.translated(error)
        }
    }

    func delete(_ name: String) async throws {
        let id = CKRecord.ID(recordName: name)
        do {
            _ = try await database.configuredWith(configuration: configuration) { database in
                try await database.deleteRecord(withID: id)
            }
        } catch {
            let _: String? = try Self.missing(error)
        }
    }

    /// Nil when the error says that there is no such record; any other error is thrown on, in the
    /// app's own words.
    private static func missing<Value>(_ error: Error) throws -> Value? {
        if let error = error as? CKError {
            if error.code == .unknownItem { return nil }
            if error.code == .partialFailure,
               let inner = error.partialErrorsByItemID?.values.first as? CKError, inner.code == .unknownItem {
                return nil
            }
        }
        throw translated(error)
    }

    /// What went wrong, as far as the app does something different about it.
    static func translated(_ error: Error) -> SoundCloudError {
        if let known = error as? SoundCloudError { return known }
        guard let error = error as? CKError else { return .unavailable }
        return translated(error.code, inner: error.partialErrorsByItemID?.values.first)
    }

    static func translated(_ code: CKError.Code, inner: Error? = nil) -> SoundCloudError {
        switch code {
        case .quotaExceeded: .noRoom
        case .limitExceeded: .tooLarge
        case .notAuthenticated, .accountTemporarilyUnavailable: .noAccount
        // One record is asked for at a time, so what is inside says what happened to it.
        case .partialFailure: inner.map { translated($0) } ?? .unavailable
        default: .unavailable
        }
    }
}

/// What an app hands its model at launch for the sounds of shows and for iCloud.
struct AppCloud {
    /// iCloud's key-value store: which shows there are, and which of them have a sound.
    var store: CloudStore
    /// The database the audio files are in. Nil in a build that may not use CloudKit: there every sound
    /// stays on the device it was added on.
    var sounds: (any SoundCloud)?
    /// Where this device keeps the audio files.
    var library: SoundLibrary
    /// Whether this device is signed in to iCloud.
    var hasAccount: () -> Bool

    /// `store` is the app's key-value store in iCloud.
    @MainActor
    static func forApp(beside store: CloudStore) -> AppCloud {
        #if DEBUG
        // Asked for on the command line, in demo mode, to see the screens without an iCloud account.
        if let standIn = StandInSoundCloud.forThisRun() {
            return standIn
        }
        #endif
        return AppCloud(
            store: store, sounds: CloudKitSounds.ifEntitled, library: SoundLibrary(),
            hasAccount: { ICloudShowStore.isAccountAvailable }
        )
    }
}

/// Whether this build of the app may use CloudKit. It has to be known before the first CloudKit object
/// is made: CloudKit ends an app that asks for a container without being entitled to it.
///
/// - A Mac app is asked what it was signed with. A Debug build signed to run on this Mac only carries no
///   iCloud entitlement, because macOS does not start an app that has one and no provisioning profile.
/// - In a simulator the entitlements are a section of the app's executable, which is there when the build
///   was signed to run locally and missing when it was built unsigned.
/// - On a device the app cannot run unsigned. A build for development carries its provisioning profile,
///   which says what it may use; one that does not name this container (somebody else's team built the
///   app from the source) may not. A build from the App Store carries no profile, and has what the
///   entitlements in this repository say.
enum CloudEntitlement {
    static let services = "com.apple.developer.icloud-services"
    static let containers = "com.apple.developer.icloud-container-identifiers"

    static func allowsCloudKit(container: String) -> Bool {
        #if os(macOS)
        return allows(signed, container: container)
        #elseif targetEnvironment(simulator)
        return allows(simulated, container: container)
        #else
        guard let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: profile) else { return true }
        return allows(entitlements(inProfile: data), container: container)
        #endif
    }

    /// Whether these entitlements give CloudKit with this container. A profile may write "all of them"
    /// as "*".
    static func allows(_ entitlements: [String: Any], container: String) -> Bool {
        func list(_ key: String) -> [String] {
            if let one = entitlements[key] as? String { return [one] }
            return entitlements[key] as? [String] ?? []
        }
        let hasService = list(services).contains { $0 == "*" || $0 == "CloudKit" || $0 == "CloudKit-Anonymous" }
        let hasContainer = list(containers).contains { $0 == "*" || $0 == container }
        return hasService && hasContainer
    }

    /// The entitlements a provisioning profile grants. The profile is a signed envelope around a
    /// property list, which stands in it as plain text.
    static func entitlements(inProfile data: Data) -> [String: Any] {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let list = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil),
              let profile = list as? [String: Any]
        else { return [:] }
        return profile["Entitlements"] as? [String: Any] ?? [:]
    }

    #if os(macOS)
    private static var signed: [String: Any] {
        guard let task = SecTaskCreateFromSelf(nil) else { return [:] }
        var found: [String: Any] = [:]
        for key in [services, containers] {
            found[key] = SecTaskCopyValueForEntitlement(task, key as CFString, nil)
        }
        return found
    }
    #elseif targetEnvironment(simulator)
    private static var simulated: [String: Any] {
        for index in 0..<_dyld_image_count() {
            guard let header = _dyld_get_image_header(index), header.pointee.filetype == MH_EXECUTE else { continue }
            var size: UInt = 0
            let image = UnsafeRawPointer(header).assumingMemoryBound(to: mach_header_64.self)
            guard let bytes = getsectiondata(image, "__TEXT", "__entitlements", &size), size > 0 else { return [:] }
            let list = try? PropertyListSerialization.propertyList(from: Data(bytes: bytes, count: Int(size)), format: nil)
            return list as? [String: Any] ?? [:]
        }
        return [:]
    }
    #endif
}
