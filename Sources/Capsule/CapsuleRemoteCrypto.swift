import CryptoKit
import Foundation

// MARK: - Base64URL helpers

enum Base64URL {
    static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ string: String) -> Data? {
        var s = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = s.count % 4
        if rem > 0 {
            s.append(String(repeating: "=", count: 4 - rem))
        }
        return Data(base64Encoded: s)
    }
}

// MARK: - E2EE Crypto (X25519 + HKDF-SHA256 + AES-256-GCM)

enum CapsuleRemoteCryptoError: Error {
    case invalidKey
    case invalidEnvelope
    case authenticationFailed
}

struct CapsuleRemoteKeypair: Sendable {
    let privateKeyRaw: Data
    let publicKeyRaw: Data

    static func generate() -> CapsuleRemoteKeypair {
        let priv = Curve25519.KeyAgreement.PrivateKey()
        return CapsuleRemoteKeypair(
            privateKeyRaw: priv.rawRepresentation,
            publicKeyRaw: priv.publicKey.rawRepresentation
        )
    }

    var publicKeyBase64URL: String { Base64URL.encode(publicKeyRaw) }
}

enum CapsuleRemoteCrypto {
    static func fingerprint(pairID: String, mac: String, phone: String) -> String {
        let text = "AIQuota-verify-v1|\(pairID)|\(mac)|\(phone)"
        return SHA256.hash(data: Data(text.utf8)).prefix(10)
            .enumerated().map { ($0.offset > 0 && $0.offset % 2 == 0 ? " " : "") + String(format: "%02X", $0.element) }
            .joined()
    }

    /// Byte-for-byte compatible with Remote/server/crypto-e2ee.mjs and Android Kotlin client.
    static func deriveSharedKey(myPrivateRaw: Data, peerPublicRaw: Data, pairId: String) throws -> SymmetricKey {
        guard myPrivateRaw.count == 32, peerPublicRaw.count == 32 else {
            throw CapsuleRemoteCryptoError.invalidKey
        }
        let priv = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: myPrivateRaw)
        let pub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicRaw)
        let shared = try priv.sharedSecretFromKeyAgreement(with: pub)
        let salt = Data("AIQuota-Remote-v1:\(pairId)".utf8)
        let info = Data("capsule-e2ee-v1".utf8)
        return shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: info,
            outputByteCount: 32
        )
    }

    static func encryptEnvelope(
        key: SymmetricKey,
        pairId: String,
        senderRole: String,
        seq: Int,
        payload: Data,
        expires: Int? = nil
    ) throws -> Data {
        guard (1...Int(Int32.max)).contains(seq) else { throw CapsuleRemoteCryptoError.invalidEnvelope }
        let nonce = AES.GCM.Nonce()
        let aad = Data("\(pairId)|\(senderRole)|\(seq)".utf8)
        let sealed = try AES.GCM.seal(payload, using: key, nonce: nonce, authenticating: aad)
        let combined = sealed.ciphertext + sealed.tag
        let env = RemoteWireEnvelope(
            type: "envelope",
            id: UUID().uuidString.lowercased(),
            from: senderRole,
            seq: seq,
            expires: expires,
            nonce: Base64URL.encode(Data(nonce)),
            ct: Base64URL.encode(combined)
        )
        return try JSONEncoder().encode(env)
    }

    static func decryptEnvelope(
        key: SymmetricKey,
        pairId: String,
        envelopeData: Data
    ) throws -> (from: String, seq: Int, payload: Data) {
        let env = try JSONDecoder().decode(RemoteWireEnvelope.self, from: envelopeData)
        guard env.type == "envelope",
              (env.from == "mac" || env.from == "phone"),
              (1...Int(Int32.max)).contains(env.seq),
              let nonceData = Base64URL.decode(env.nonce), nonceData.count == 12,
              let combined = Base64URL.decode(env.ct), combined.count >= 16 else {
            throw CapsuleRemoteCryptoError.invalidEnvelope
        }
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let ctCount = combined.count - 16
        let ciphertext = combined.prefix(ctCount)
        let tag = combined.suffix(16)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
        let aad = Data("\(pairId)|\(env.from)|\(env.seq)".utf8)
        do {
            let plaintext = try AES.GCM.open(box, using: key, authenticating: aad)
            return (env.from, env.seq, plaintext)
        } catch {
            throw CapsuleRemoteCryptoError.authenticationFailed
        }
    }
}

// MARK: - Wire & Payload DTOs

struct RemoteWireEnvelope: Codable, Sendable {
    let type: String
    let id: String
    let from: String
    let seq: Int
    let expires: Int?
    let nonce: String
    let ct: String
}

struct RemoteChoiceDTO: Codable, Equatable, Sendable {
    let label: String
    let description: String
    let recommended: Bool
}

struct RemoteQuestionDTO: Codable, Equatable, Sendable {
    let id: String
    let header: String
    let question: String
    let mode: String
    let options: [RemoteChoiceDTO]
    let allowOther: Bool
}

struct RemoteTaskDTO: Codable, Equatable, Sendable {
    let id: String
    let provider: String
    let providerTitle: String
    let kind: String
    let source: String
    let session: String
    let detail: String
    let questions: [RemoteQuestionDTO]
    let expires: Double?
    let isNativeForm: Bool
    let canReplyWhileLocked: Bool

    #if os(macOS) && !PHONE_CORE_TEST
    init(event: IslandEvent) {
        self.id = event.id
        self.provider = event.provider.rawValue
        self.providerTitle = event.provider.title
        self.kind = event.kind.rawValue
        self.source = event.source
        self.session = event.session
        self.detail = event.detail
        self.questions = event.questions.map { q in
            RemoteQuestionDTO(
                id: q.id,
                header: q.header,
                question: q.question,
                mode: q.mode,
                options: q.options.map { RemoteChoiceDTO(label: $0.label, description: $0.description, recommended: $0.recommended) },
                allowOther: q.allowOther
            )
        }
        self.expires = event.expires
        self.isNativeForm = event.nativeForm || event.grokRoute != nil
        self.canReplyWhileLocked = event.supportsLockedReply || event.supportsLockedNativeReply
    }
    #endif
}

struct RemoteAnswerDTO: Codable, Sendable {
    let id: String
    let selected: [Int]
    let other: String

    init(id: String, selected: [Int], other: String) {
        self.id = id
        self.selected = selected
        self.other = other
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.selected = (try? c.decode([Int].self, forKey: .selected)) ?? []
        self.other = (try? c.decode(String.self, forKey: .other)) ?? ""
    }
}

struct RemoteChatItem: Codable, Equatable, Sendable {
    let i: Int
    let role: String
    let text: String
    let ts: Int?
}

struct RemoteProviderCap: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let canSend: Bool
}

struct RemoteSessionDTO: Codable, Equatable, Sendable {
    let provider: String
    let id: String
    let title: String
    let workspace: String
    let updatedAt: Int
    let running: Bool
    var readOnly = false
}

struct RemoteQuotaRow: Codable, Equatable, Sendable {
    let label: String
    let value: String
    var percent: Double? = nil
    var detail: String = ""
}

struct RemoteQuotaCard: Codable, Equatable, Sendable {
    let id: String
    let title: String
    var badge: String = ""
    var updatedAt: Int? = nil
    var status: String = ""
    var rows: [RemoteQuotaRow] = []
    var footnote: String = ""
    var trend: [Double] = []
    var stats: [RemoteQuotaRow]? = nil
    var models: [RemoteQuotaRow]? = nil
}

struct RemoteQuotaSnapshot: Codable, Equatable, Sendable {
    let updatedAt: Int
    let cards: [RemoteQuotaCard]
}

struct RemoteOutboundMessage: Codable, Sendable {
    let kind: String
    var macName: String? = nil
    var macLocked: Bool? = nil
    var allowLockedReplies: Bool? = nil
    var allowLockedNativeForms: Bool? = nil
    var pending: [RemoteTaskDTO]? = nil
    var task: RemoteTaskDTO? = nil
    var taskId: String? = nil
    var state: String? = nil
    var quota: RemoteQuotaSnapshot? = nil
    // Chat (see Remote/PROTOCOL-chat.md)
    var reqId: String? = nil
    var commandsEnabled: Bool? = nil
    var providers: [RemoteProviderCap]? = nil
    var icons: [String: String]? = nil
    var sessions: [RemoteSessionDTO]? = nil
    var provider: String? = nil
    var sessionId: String? = nil
    var title: String? = nil
    var items: [RemoteChatItem]? = nil
    var from: Int? = nil
    var total: Int? = nil
    var hasMore: Bool? = nil
    var unchanged: Bool? = nil
    var running: Bool? = nil
    var queued: Bool? = nil
    var error: String? = nil
}

/// Tolerant decoding: wrong-typed optional fields are treated as absent, never fail the whole message.
struct RemoteInboundMessage: Codable, Sendable {
    let kind: String
    let taskId: String?
    let answers: [RemoteAnswerDTO]?
    let reqId: String?
    let provider: String?
    let sessionId: String?
    let text: String?
    let before: Int?
    let limit: Int?
    let knownTotal: Int?

    private enum CodingKeys: String, CodingKey {
        case kind, taskId, answers, reqId, provider, sessionId, text, before, limit, knownTotal
    }

    init(kind: String, taskId: String? = nil, answers: [RemoteAnswerDTO]? = nil, reqId: String? = nil,
         provider: String? = nil, sessionId: String? = nil, text: String? = nil,
         before: Int? = nil, limit: Int? = nil, knownTotal: Int? = nil) {
        self.kind = kind; self.taskId = taskId; self.answers = answers; self.reqId = reqId
        self.provider = provider; self.sessionId = sessionId; self.text = text
        self.before = before; self.limit = limit; self.knownTotal = knownTotal
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try c.decode(String.self, forKey: .kind)
        self.taskId = try? c.decodeIfPresent(String.self, forKey: .taskId)
        self.answers = try? c.decodeIfPresent([RemoteAnswerDTO].self, forKey: .answers)
        self.reqId = try? c.decodeIfPresent(String.self, forKey: .reqId)
        self.provider = try? c.decodeIfPresent(String.self, forKey: .provider)
        self.sessionId = try? c.decodeIfPresent(String.self, forKey: .sessionId)
        self.text = try? c.decodeIfPresent(String.self, forKey: .text)
        self.before = try? c.decodeIfPresent(Int.self, forKey: .before)
        self.limit = try? c.decodeIfPresent(Int.self, forKey: .limit)
        self.knownTotal = try? c.decodeIfPresent(Int.self, forKey: .knownTotal)
    }
}

enum RemoteChatRequest: Sendable, Equatable {
    case sessionsList(reqId: String, provider: String?, limit: Int?)
    case sessionOpen(reqId: String, provider: String, sessionId: String, before: Int?, limit: Int?, knownTotal: Int?)
    case sessionSend(reqId: String, provider: String, sessionId: String, text: String)
}

enum RemoteIncomingAction: Sendable {
    case chat(RemoteChatRequest)
    case sync
    case submit(taskId: String, answers: [RemoteAnswerDTO])
    case decline(taskId: String)
    case dismiss(taskId: String)
}
