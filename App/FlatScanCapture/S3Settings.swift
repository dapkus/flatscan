// Where the S3 upload settings live, on this phone only: bucket, region and
// access key ID in UserDefaults, the secret access key in the Keychain. None
// of it is written to a capture, a zip or a log.

import Foundation
import Security

struct S3Settings: Equatable {
    static let defaultRegion = "us-east-1"

    var enabled = false
    var bucket = ""
    var region = S3Settings.defaultRegion
    var accessKeyId = ""

    #if DEBUG
    /// Stands in for every place a key is kept: the settings typed in on the phone, the
    /// Keychain and the build. Set by the unit tests' host and by each test, so that
    /// no test reads or changes a real key. Never set by the app.
    struct PretendKeys {
        var typed = S3Settings()
        var secretKey: String?
        var builtIn: S3Config?
    }
    static var pretendKeys: PretendKeys?
    #endif

    private static let enabledKey = "s3UploadEnabled"
    private static let bucketKey = "s3Bucket"
    private static let regionKey = "s3Region"
    private static let accessKeyIdKey = "s3AccessKeyId"

    static func load() -> S3Settings {
        #if DEBUG
        if let pretendKeys { return pretendKeys.typed }
        #endif
        let defaults = UserDefaults.standard
        var settings = S3Settings()
        settings.enabled = defaults.bool(forKey: enabledKey)
        settings.bucket = defaults.string(forKey: bucketKey) ?? ""
        settings.region = defaults.string(forKey: regionKey) ?? defaultRegion
        settings.accessKeyId = defaults.string(forKey: accessKeyIdKey) ?? ""
        return settings
    }

    func save() {
        #if DEBUG
        if S3Settings.pretendKeys != nil {
            S3Settings.pretendKeys?.typed = self
            return
        }
        #endif
        let defaults = UserDefaults.standard
        defaults.set(enabled, forKey: S3Settings.enabledKey)
        defaults.set(bucket, forKey: S3Settings.bucketKey)
        defaults.set(region, forKey: S3Settings.regionKey)
        defaults.set(accessKeyId, forKey: S3Settings.accessKeyIdKey)
    }

    static func clear() {
        #if DEBUG
        if pretendKeys != nil {
            pretendKeys?.typed = S3Settings()
            pretendKeys?.secretKey = nil
            return
        }
        #endif
        let defaults = UserDefaults.standard
        for key in [enabledKey, bucketKey, regionKey, accessKeyIdKey] {
            defaults.removeObject(forKey: key)
        }
        S3Keychain.clear()
    }

    /// The same settings without stray spaces; bucket and region in lower case.
    var tidied: S3Settings {
        var copy = self
        copy.bucket = bucket.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        copy.region = region.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if copy.region.isEmpty {
            copy.region = S3Settings.defaultRegion
        }
        copy.accessKeyId = accessKeyId.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    /// All four values as one line of text, so that they can be copied on a Mac and
    /// pasted on the phone in one go:
    ///
    ///     flatscan-s3:<bucket>:<region>:<access key ID>:<secret access key>
    ///
    /// Returns nil if the text is not such a line.
    static func parseOneLine(_ text: String) -> (settings: S3Settings, secretKey: String)? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5, parts[0] == "flatscan-s3",
              parts[1...].allSatisfy({ !$0.isEmpty && !$0.contains(" ") }) else { return nil }
        var settings = S3Settings()
        settings.enabled = true
        settings.bucket = parts[1]
        settings.region = parts[2]
        settings.accessKeyId = parts[3]
        return (settings.tidied, parts[4])
    }

    /// Settings put into the app when it was built (the TestFlight workflow fills them
    /// in from the repository's secrets), or nil if the build has none. With these the
    /// app uploads with nothing to set up on the phone.
    static func builtIn() -> S3Config? {
        #if DEBUG
        if let pretendKeys { return pretendKeys.builtIn }
        #endif
        func value(_ key: String) -> String {
            ((Bundle.main.object(forInfoDictionaryKey: key) as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let bucket = value("FlatScanS3Bucket"), keyId = value("FlatScanS3AccessKeyID")
        let secret = value("FlatScanS3SecretAccessKey")
        var region = value("FlatScanS3Region")
        if region.isEmpty { region = defaultRegion }
        guard !bucket.isEmpty, !keyId.isEmpty, !secret.isEmpty else { return nil }
        return S3Config(bucket: bucket, region: region, accessKeyId: keyId, secretKey: secret)
    }

    /// What an upload needs, or nil if a field or the secret key is missing.
    /// Does not look at `enabled`.
    func config() -> S3Config? {
        guard !bucket.isEmpty, !region.isEmpty, !accessKeyId.isEmpty,
              let secretKey = S3Keychain.load(), !secretKey.isEmpty else {
            return nil
        }
        return S3Config(bucket: bucket, region: region, accessKeyId: accessKeyId, secretKey: secretKey)
    }
}

/// The secret access key: one generic password, readable after the first
/// unlock, never copied to another device or a backup of one.
enum S3Keychain {
    private static let service = "flatscan.capture.s3"
    private static let account = "secretAccessKey"

    private static var itemQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    /// Replaces the stored key. Returns false if the Keychain refused.
    static func save(_ secretKey: String) -> Bool {
        #if DEBUG
        if S3Settings.pretendKeys != nil {
            S3Settings.pretendKeys?.secretKey = secretKey
            return true
        }
        #endif
        clear()
        var query = itemQuery
        query[kSecValueData as String] = Data(secretKey.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func load() -> String? {
        #if DEBUG
        if let pretend = S3Settings.pretendKeys { return pretend.secretKey }
        #endif
        var query = itemQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static var hasSecretKey: Bool {
        load() != nil
    }

    static func clear() {
        #if DEBUG
        if S3Settings.pretendKeys != nil {
            S3Settings.pretendKeys?.secretKey = nil
            return
        }
        #endif
        SecItemDelete(itemQuery as CFDictionary)
    }
}
