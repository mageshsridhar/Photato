import Foundation
import PhotatoCore
import Security

/// Device-local Apple Keychain persistence for Instagram and Backblaze B2 credentials.
/// Never writes secrets to UserDefaults, iCloud Drive, or source control.
nonisolated enum KeychainCredentialsStore {
    private static let service = "com.mageshsridhar.photato.credentials"
    private static let instagramAccount = "instagram-account-v1"
    private static let b2Account = "backblaze-b2-v1"
    private static let schedulerAccount = "cloudflare-scheduler-v1"

    static func loadInstagram() -> InstagramCredentials? {
        load(account: instagramAccount, as: InstagramCredentials.self)
    }

    static func saveInstagram(_ credentials: InstagramCredentials) {
        save(credentials, account: instagramAccount)
    }

    static func deleteInstagram() {
        delete(account: instagramAccount)
    }

    static func loadB2() -> BackblazeB2Credentials? {
        load(account: b2Account, as: BackblazeB2Credentials.self)
    }

    static func saveB2(_ credentials: BackblazeB2Credentials) {
        save(credentials, account: b2Account)
    }

    static func deleteB2() {
        delete(account: b2Account)
    }

    static func loadScheduler() -> SchedulerCredentials? {
        load(account: schedulerAccount, as: SchedulerCredentials.self)
    }

    static func saveScheduler(_ credentials: SchedulerCredentials) {
        save(credentials, account: schedulerAccount)
    }

    static func deleteScheduler() {
        delete(account: schedulerAccount)
    }

    private static func load<T: Decodable>(account: String, as type: T.Type) -> T? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func save<T: Encodable>(_ value: T, account: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }

        let baseQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
        SecItemDelete(baseQuery as CFDictionary)

        var addQuery = baseQuery
        addQuery[kSecValueData] = data
        addQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    private static func delete(account: String) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
