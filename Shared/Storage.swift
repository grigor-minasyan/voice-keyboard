import Foundation
import Security

struct AppIssue: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum Storage {
    static let group = Bundle.main.object(forInfoDictionaryKey: "SharedAppGroup") as! String
    static let defaults = UserDefaults(suiteName: group)!

    static var favorites: [String] {
        get { defaults.stringArray(forKey: "favorites") ?? [] }
        set {
            defaults.set(newValue, forKey: "favorites")
            if let selected = defaults.string(forKey: "selected"), !newValue.contains(selected) {
                defaults.removeObject(forKey: "selected")
            }
        }
    }

    static var selected: String? {
        get { defaults.string(forKey: "selected").flatMap { favorites.contains($0) ? $0 : nil } }
        set { defaults.set(newValue, forKey: "selected") }
    }

    static func languageName(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code) ?? code
    }
}

enum Credential {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "VoiceKeyboard.OpenAI",
         kSecAttrAccount as String: "personal",
         kSecAttrAccessGroup as String: Bundle.main.object(forInfoDictionaryKey: "SharedKeychainGroup") as! String]
    }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw AppIssue("Keychain returned \(status). Check that the phone is unlocked and both targets use the same signing team.")
        }
    }

    static func read() throws -> String? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(lookup as CFDictionary, &item)
        if result == errSecItemNotFound { return nil }
        try check(result)
        return (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func save(_ value: String) throws {
        let fields: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let result = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if result == errSecItemNotFound {
            try check(SecItemAdd(query.merging(fields) { _, new in new } as CFDictionary, nil))
        } else {
            try check(result)
        }
    }

    static func delete() throws {
        let result = SecItemDelete(query as CFDictionary)
        if result != errSecItemNotFound { try check(result) }
    }
}

struct Usage: Codable, Identifiable {
    let id: UUID
    let date: Date
    let model: String
    let seconds: Double
    let estimatedDuration: Bool
    let pricePerMinute: Double
    let tokens: Int?
    var dollars: Double { seconds * pricePerMinute / 60 }

    private static func directory() throws -> URL {
        guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Storage.group) else {
            throw AppIssue("The shared App Group is unavailable. Check signing for both targets.")
        }
        let directory = root.appendingPathComponent("Usage", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    func save() throws {
        let file = try Self.directory().appendingPathComponent(id.uuidString + ".json")
        try JSONEncoder().encode(self).write(to: file, options: [.atomic, .completeFileProtection])
    }

    static func all() throws -> [Usage] {
        let files = try FileManager.default.contentsOfDirectory(at: directory(), includingPropertiesForKeys: nil)
        return try files.filter { $0.pathExtension == "json" }.map {
            try JSONDecoder().decode(Usage.self, from: Data(contentsOf: $0))
        }
    }
}
