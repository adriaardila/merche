#if !canImport(Security)
import CSecret
import Foundation

// Linux implementation of MercedesKeychain's storage, using the Secret Service
// (GNOME Keyring, KWallet) through libsecret. It mirrors the macOS Keychain items:
// `service` and `account` identify an item, `session` plays the role of
// kSecAttrGeneric, and `created` replaces kSecAttrCreationDate.
extension MercedesKeychain {
    func accounts() throws -> [String] {
        try SecretService.search(["service": service]).compactMap { item -> (String, Double)? in
            guard let id = item["account"] else { return nil }
            return (id, item["created"].flatMap(Double.init) ?? 0)
        }.sorted { ($0.1, $0.0) < ($1.1, $1.0) }.map(\.0)
    }

    private var query: [String: String] { ["service": service, "account": account] }

    func read() throws -> SavedSession? {
        guard let secret = try SecretService.lookup(query) else { return nil }
        guard let saved = try? JSONDecoder().decode(SavedSession.self, from: Data(secret.utf8)) else { throw IdentityError.keychain }
        return saved
    }

    func save(_ session: SavedSession) throws {
        let existing = try SecretService.search(query)
        var attributes = query
        attributes["session"] = session.sessionID.uuidString
        attributes["created"] = existing.compactMap { $0["created"] }.first ?? String(Date().timeIntervalSince1970)
        try SecretService.store(attributes, label: "Merche · \(account)", secret: try encode(session))
        // Store first, then remove items left from an earlier session.
        for item in existing where item["session"] != attributes["session"] {
            var old = query
            old["session"] = item["session"]
            try SecretService.clear(old)
        }
    }

    // An in-flight refresh can update only the session that started it.
    func update(_ session: SavedSession) throws {
        var attributes = query
        attributes["session"] = session.sessionID.uuidString
        guard let item = try SecretService.search(attributes).first else { throw CancellationError() }
        attributes["created"] = item["created"]
        try SecretService.store(attributes, label: "Merche · \(account)", secret: try encode(session))
    }

    func delete(sessionID: UUID? = nil) throws {
        var attributes = query
        if let sessionID { attributes["session"] = sessionID.uuidString }
        try SecretService.clear(attributes)
    }

    private func encode(_ session: SavedSession) throws -> String {
        String(decoding: try JSONEncoder().encode(session), as: UTF8.self)
    }
}

/// Thin wrapper over libsecret's synchronous password API.
private enum SecretService {
    nonisolated(unsafe) static let schema: UnsafeMutablePointer<SecretSchema> = {
        let types = g_hash_table_new(g_str_hash, g_str_equal)
        for name in ["service", "account", "session", "created"] {
            // SECRET_SCHEMA_ATTRIBUTE_STRING is 0, stored as a NULL pointer.
            g_hash_table_insert(types, UnsafeMutableRawPointer(g_strdup(name)), nil)
        }
        return secret_schema_newv("com.merche.oauth", SECRET_SCHEMA_NONE, types)
    }()

    private static func table(_ values: [String: String]) -> OpaquePointer {
        let table = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_free)!
        for (key, value) in values {
            g_hash_table_insert(table, UnsafeMutableRawPointer(g_strdup(key)), UnsafeMutableRawPointer(g_strdup(value)))
        }
        return table
    }

    private static func check(_ error: UnsafeMutablePointer<GError>?) throws {
        guard let error else { return }
        g_error_free(error)
        throw IdentityError.keychain
    }

    static func lookup(_ attributes: [String: String]) throws -> String? {
        let query = table(attributes)
        defer { g_hash_table_unref(query) }
        var error: UnsafeMutablePointer<GError>?
        let secret = secret_password_lookupv_sync(schema, query, nil, &error)
        try check(error)
        guard let secret else { return nil }
        defer { secret_password_free(secret) }
        return String(cString: secret)
    }

    static func store(_ attributes: [String: String], label: String, secret: String) throws {
        let values = table(attributes)
        defer { g_hash_table_unref(values) }
        var error: UnsafeMutablePointer<GError>?
        let stored = secret_password_storev_sync(schema, values, nil, label, secret, nil, &error)
        try check(error)
        guard stored != 0 else { throw IdentityError.keychain }
    }

    static func clear(_ attributes: [String: String]) throws {
        let query = table(attributes)
        defer { g_hash_table_unref(query) }
        var error: UnsafeMutablePointer<GError>?
        _ = secret_password_clearv_sync(schema, query, nil, &error)
        try check(error)
    }

    /// Returns the attributes of every matching item.
    static func search(_ attributes: [String: String]) throws -> [[String: String]] {
        let query = table(attributes)
        defer { g_hash_table_unref(query) }
        var error: UnsafeMutablePointer<GError>?
        let list = secret_password_searchv_sync(schema, query, SECRET_SEARCH_ALL, nil, &error)
        try check(error)
        defer { g_list_free_full(list, g_object_unref) }
        var items: [[String: String]] = []
        var node = list
        while let current = node {
            if let item = current.pointee.data, let found = secret_retrievable_get_attributes(OpaquePointer(item)) {
                var values: [String: String] = [:]
                for name in ["service", "account", "session", "created"] {
                    if let value = g_hash_table_lookup(found, name) {
                        values[name] = String(cString: value.assumingMemoryBound(to: CChar.self))
                    }
                }
                g_hash_table_unref(found)
                items.append(values)
            }
            node = current.pointee.next
        }
        return items
    }
}
#endif
