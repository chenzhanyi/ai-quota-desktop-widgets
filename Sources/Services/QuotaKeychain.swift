import Foundation
import LocalAuthentication
import Security

enum QuotaKeychain {
    enum ReadError: Error { case missing, needsPermission, failure(OSStatus) }
    private static let access = NSLock()

    // The caller owning the button may restore its original window immediately
    // after the system dialog. No credentials, results or account IDs cross to UI.
    @TaskLocal static var didFinishInteraction: (@MainActor @Sendable () -> Void)?

    static func withInteraction<T>(_ read: () throws -> T) rethrows -> T {
        defer { if let resume = didFinishInteraction { DispatchQueue.main.async(execute:resume) } }
        return try read()
    }

    // All keychain operations in this app share the same short critical section.
    // A user-initiated save must not wait on the main thread for another prompt.
    static func write(_ operation: () -> OSStatus) -> OSStatus {
        guard access.try() else { return errSecInteractionNotAllowed }
        defer { access.unlock() }
        return operation()
    }

    static func read(service: String, account: String? = nil, interactive: Bool = false) throws -> Data {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        if let account { query[kSecAttrAccount as String] = account }
        if !interactive {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
        }
        if Thread.isMainThread {
            guard access.try() else { throw ReadError.needsPermission }
        } else {
            access.lock()
        }
        defer { access.unlock() }
        var result: AnyObject?
        let status: OSStatus
        if interactive {
            status = withInteraction { SecItemCopyMatching(query as CFDictionary, &result) }
        } else {
            var raw: Unmanaged<CFTypeRef>?
            status = AQCopyWithoutInteraction(query as CFDictionary, &raw)
            result = raw?.takeRetainedValue()
        }
        switch status {
        case errSecItemNotFound: throw ReadError.missing
        case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled:
            throw ReadError.needsPermission
        case errSecSuccess:
            guard let data = result as? Data else { throw ReadError.failure(errSecDecode) }
            return data
        default: throw ReadError.failure(status)
        }
    }
}
