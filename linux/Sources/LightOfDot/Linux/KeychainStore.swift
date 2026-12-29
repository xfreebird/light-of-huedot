import CLibSecret
import Foundation

/// Keeps the app key of each bridge in the Secret Service (GNOME Keyring, KWallet, KeePassXC), one item per
/// bridge id. The key is never written into the app's own files.
///
/// Every call waits for the service to answer. That is a moment, unless the keyring is locked and asks for
/// its password first. The app asks only when it starts with bridges remembered, when it pairs and when
/// it lets a bridge go; demo mode never does.
enum KeychainStore {
    private static let schemaName = "io.github.xfreebird.LightOfHuedot.BridgeKey"
    private static let attribute = "bridge"

    /// What the keyring's own window (Passwords and Keys) calls the item.
    static func label(account: String) -> String {
        "Light of Huedot: Hue Bridge \(account)"
    }

    @discardableResult
    static func set(_ value: String, account: String) -> Bool {
        var error: UnsafeMutablePointer<GError>?
        let stored = withQuery(account) { schema, attributes in
            // A nil collection is the default keyring ("Login" on GNOME).
            secret_password_storev_sync(schema, attributes, nil, label(account: account), value, nil, &error)
        }
        discard(error)
        return stored != 0
    }

    static func get(account: String) -> String? {
        var error: UnsafeMutablePointer<GError>?
        let secret = withQuery(account) { schema, attributes in
            secret_password_lookupv_sync(schema, attributes, nil, &error)
        }
        discard(error)
        guard let secret else { return nil }
        defer { secret_password_free(secret) }
        return String(cString: secret)
    }

    static func delete(account: String) {
        var error: UnsafeMutablePointer<GError>?
        _ = withQuery(account) { schema, attributes in
            secret_password_clearv_sync(schema, attributes, nil, &error)
        }
        discard(error)
    }

    private static func withQuery<T>(_ account: String, _ body: (UnsafeMutablePointer<SecretSchema>?, OpaquePointer?) -> T) -> T {
        // secret_schema_new() is variadic; the table of attribute types says the same.
        let types = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, nil)
        // SECRET_SCHEMA_ATTRIBUTE_STRING is 0, so the value stored for it is a null pointer.
        g_hash_table_insert(types, g_strdup(attribute), nil)
        let schema = secret_schema_newv(schemaName, SECRET_SCHEMA_NONE, types)
        g_hash_table_unref(types)
        defer { secret_schema_unref(schema) }

        let attributes = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_free)
        g_hash_table_insert(attributes, g_strdup(attribute), g_strdup(account))
        defer { g_hash_table_unref(attributes) }
        return body(schema, attributes)
    }

    /// No Secret Service, or it said no: the caller sees that in what it got back.
    private static func discard(_ error: UnsafeMutablePointer<GError>?) {
        if let error {
            g_error_free(error)
        }
    }
}
