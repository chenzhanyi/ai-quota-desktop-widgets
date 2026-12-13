import Foundation
import Security

/// Retain the running app's designated requirement across source-based updates.
/// No Keychain access is needed to inspect the public signature. An ad-hoc
/// build has a version-specific hash and may upgrade to a stable identity.
enum AppSigning: Equatable, Sendable {
    case adHoc, certificate(String), invalid

    static let running = inspect(Bundle.main.bundleURL)

    static func inspect(_ url: URL) -> Self {
        var code: SecStaticCode?
        var info: CFDictionary?
        let defaults = SecCSFlags(rawValue:0)
        guard SecStaticCodeCreateWithPath(url as CFURL,defaults,&code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code,SecCSFlags(rawValue:kSecCSSigningInformation),&info) == errSecSuccess,
              let fields = info as? [CFString:Any], let flags = fields[kSecCodeInfoFlags] as? UInt32 else { return .invalid }
        if flags & SecCodeSignatureFlags.adhoc.rawValue != 0 { return .adHoc }
        var requirement: SecRequirement?
        var expression: CFString?
        guard let certs = fields[kSecCodeInfoCertificates] as? [SecCertificate], !certs.isEmpty,
              SecCodeCopyDesignatedRequirement(code,defaults,&requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement,defaults,&expression) == errSecSuccess, let expression,
              !(expression as String).isEmpty else { return .invalid }
        return .certificate(expression as String)
    }

    var requirement: String? {
        if case .certificate(let text) = self { return text }
        return nil
    }
}
