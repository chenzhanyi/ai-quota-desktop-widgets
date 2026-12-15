import CryptoKit
import Foundation
import Security

struct PhoneInvite: Equatable, Sendable {
    let relay: String
    let code: String
    fileprivate let pairID: String?
    fileprivate let macPublic: String?

    static func accepts(_ url: URLComponents) -> Bool {
        #if (DEBUG && targetEnvironment(simulator)) || PHONE_CORE_TEST
        if url.scheme == "http", url.host == "127.0.0.1", url.port != nil { return true }
        #endif
        return url.scheme?.lowercased() == "https"
    }

    static func parse(_ input: String, relay: String) throws -> PhoneInvite {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var host = relay.trimmingCharacters(in: .whitespacesAndNewlines)
        var rawCode = text
        var query: [String: String] = [:]
        if text.contains("://") {
            guard var url = URLComponents(string: text, encodingInvalidCharacters: false),
                  url.user == nil, url.password == nil, url.fragment == nil else { throw LinkError.invalidInvite }
            for item in url.queryItems ?? [] where ["relay", "pair", "pub", "code"].contains(item.name) {
                guard let value = item.value, !value.isEmpty, query[item.name] == nil else { throw LinkError.invalidInvite }
                query[item.name] = value
            }
            rawCode = query["code"] ?? ""
            if url.scheme?.lowercased() == "aiquota" {
                guard url.host == "pair", url.port == nil, url.path.isEmpty, let target = query["relay"] else {
                    throw LinkError.invalidInvite
                }
                host = target
            } else {
                guard accepts(url), url.percentEncodedPath.hasSuffix("/app"),
                      query["relay"] == nil else { throw LinkError.invalidInvite }
                url.query = nil
                url.percentEncodedPath.removeLast(4)
                host = url.string ?? ""
            }
        }
        if !host.contains("://") {
            guard !host.contains(":/") else { throw LinkError.invalidRelay }
            host = "https://" + host
        }
        guard let base = URLComponents(string: host, encodingInvalidCharacters: false),
              accepts(base), let domain = base.host, !domain.isEmpty,
              base.percentEncodedHost?.contains("%") == false, !host.hasSuffix(":"),
              !base.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              !host.contains("\\"), base.user == nil, base.password == nil, base.query == nil, base.fragment == nil,
              base.port.map({ (1...65535).contains($0) }) != false,
              var url = base.url?.absoluteString else { throw LinkError.invalidRelay }
        while url.hasSuffix("/") { url.removeLast() }
        let compact = rawCode.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard compact.range(of: #"^[A-HJ-NP-Z2-9]{8}$"#, options: .regularExpression) != nil else {
            throw LinkError.invalidCode
        }
        if let id = query["pair"], id.range(of: #"^[A-Za-z0-9_-]{1,128}\z"#, options: .regularExpression) == nil {
            throw LinkError.invalidInvite
        }
        if let pub = query["pub"], pub.range(of: #"^[A-Za-z0-9_-]{43}\z"#, options: .regularExpression) == nil {
            throw LinkError.invalidInvite
        }
        return Self(relay: url, code: "\(compact.prefix(4))-\(compact.suffix(4))",
                    pairID: query["pair"], macPublic: query["pub"])
    }
}

enum LinkError: LocalizedError {
    case invalidInvite, invalidRelay, invalidCode, expired, mismatch, storage, unavailable, offline
    var errorDescription: String? {
        switch self {
        case .invalidInvite: return "配對連結有誤，請重新掃描 Mac 的 QR Code。"
        case .invalidRelay: return "請輸入有效的 HTTPS 中繼網址。"
        case .invalidCode: return "請輸入 Mac 顯示的 8 碼配對碼。"
        case .expired: return "配對碼已失效，請在 Mac 上產生新碼。"
        case .mismatch: return "配對資料與連結不符，請重新確認 Mac 的 QR Code。"
        case .storage: return "無法存取鑰匙圈，請解鎖 iPhone 後重試。"
        case .unavailable: return "中繼無法完成要求，請核對網址並稍後再試。"
        case .offline: return "尚未連上 Mac，請稍後重試。"
        }
    }
}

// Keep both counters with the credentials. A stale backup must never outlive the key.
struct PhonePairing: Codable {
    let relay: String
    let id: String
    let macName: String
    let token: String
    let privateKey: Data
    let macPublic: Data
    var sent = 0
    var received = 0

    init(invite: PhoneInvite, privateKey: Data, response: Data) throws {
        struct Claim: Decodable {
            let pair_id, mac_name, phone_token, mac_pub: String
        }
        let claim = try JSONDecoder().decode(Claim.self, from: response)
        guard !claim.pair_id.isEmpty, !claim.phone_token.isEmpty,
              !claim.phone_token.contains(where: { $0.isWhitespace || $0.isNewline }),
              invite.pairID == nil || claim.pair_id == invite.pairID,
              invite.macPublic == nil || claim.mac_pub == invite.macPublic,
              let pub = Base64URL.decode(claim.mac_pub), pub.count == 32 else { throw LinkError.mismatch }
        relay = invite.relay
        id = claim.pair_id
        macName = claim.mac_name
        token = claim.phone_token
        macPublic = pub
        self.privateKey = privateKey
    }

    func sharedKey() throws -> SymmetricKey {
        try CapsuleRemoteCrypto.deriveSharedKey(myPrivateRaw: privateKey, peerPublicRaw: macPublic, pairId: id)
    }
}

struct PhoneVault {
    private let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.aiquota.remote.ios",
        kSecAttrAccount as String: "pair-v1"
    ]

    func load() throws -> PhonePairing? {
        var request = query
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw LinkError.storage }
        return try JSONDecoder().decode(PhonePairing.self, from: data)
    }

    func store(_ pair: PhonePairing?) throws {
        guard let pair else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw LinkError.storage }
            return
        }
        let value = [kSecValueData as String: try JSONEncoder().encode(pair)]
        var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = value[kSecValueData as String]
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw LinkError.storage }
    }
}
