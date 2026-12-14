import CryptoKit
import Foundation
import Security

/// Stored remote pairing state. Private key & token stay in Keychain (or in-memory in test mode).
struct CapsuleRemoteConfig: Codable, Equatable, Sendable {
    var enabled: Bool = false
    var relayURL: String = ""
    var relaySecret: String = ""
    var pairId: String = ""
    var macPublicKey: String = ""
    var phonePublicKey: String = ""
    var phoneName: String = ""
    var allowLockedReplies: Bool = false
    var allowRemoteCommands: Bool = false

    init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, relayURL, relaySecret, pairId, macPublicKey, phonePublicKey, phoneName, allowLockedReplies, allowRemoteCommands
    }

    /// Tolerant: configs saved by older builds (missing keys) still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? false
        relayURL = (try? c.decode(String.self, forKey: .relayURL)) ?? ""
        relaySecret = (try? c.decode(String.self, forKey: .relaySecret)) ?? ""
        pairId = (try? c.decode(String.self, forKey: .pairId)) ?? ""
        macPublicKey = (try? c.decode(String.self, forKey: .macPublicKey)) ?? ""
        phonePublicKey = (try? c.decode(String.self, forKey: .phonePublicKey)) ?? ""
        phoneName = (try? c.decode(String.self, forKey: .phoneName)) ?? ""
        allowLockedReplies = (try? c.decode(Bool.self, forKey: .allowLockedReplies)) ?? false
        allowRemoteCommands = (try? c.decode(Bool.self, forKey: .allowRemoteCommands)) ?? false
    }

    var isPaired: Bool { !pairId.isEmpty && !phonePublicKey.isEmpty }
    var hasPendingPair: Bool { !pairId.isEmpty && phonePublicKey.isEmpty }
}

struct CapsuleRemotePairCode: Equatable, Sendable {
    let pairId: String
    let pairCode: String
    let relayURL: String
    let macPublicKey: String
    let expiresAt: Date

    /// Universal pairing URL that both the Android app (QR scan) and Mobile Web PWA can open directly.
    var universalURL: String {
        let base = relayURL.hasSuffix("/") ? String(relayURL.dropLast()) : relayURL
        var comps = URLComponents(string: base + "/app")
        comps?.queryItems = [
            URLQueryItem(name: "code", value: pairCode),
            URLQueryItem(name: "pair", value: pairId),
            URLQueryItem(name: "pub", value: macPublicKey),
        ]
        return comps?.url?.absoluteString ?? "\(base)/app?code=\(pairCode)"
    }
}

/// Manages the Mac-side outbound E2EE WebSocket connection to the user's self-hosted Ubuntu Relay.
/// Confined to the main queue (same queue as CapsuleController & LocalService).
final class CapsuleRemoteBridge: NSObject, @unchecked Sendable {
    enum ConnectionState: Equatable, Sendable {
        case disabled
        case unconfigured
        case connecting
        case waitingForPair
        case pairedOffline
        case connected
    }

    private let defaults: UserDefaults
    private let configKey: String
    private let keychainService: String
    private let ephemeral: Bool

    private var config: CapsuleRemoteConfig
    private var ephemeralPrivateKey: Data?
    private var ephemeralMacToken: String?

    private var session: URLSession!
    private var wsTask: URLSessionWebSocketTask?
    private var reconnectWorkItem: DispatchWorkItem?
    private var pingTimer: DispatchSourceTimer?
    private var reconnectDelay: TimeInterval = 2
    private var outboundSeq: Int = 1
    private var lastInboundSeq: Int = 0
    private var symmetricKey: SymmetricKey?
    private var currentPairCode: CapsuleRemotePairCode?
    private var currentState: ConnectionState = .disabled
    private var lastError: String?
    private var isShuttingDown = false

    var onStateChanged: ((ConnectionState, CapsuleRemoteConfig, CapsuleRemotePairCode?, String?) -> Void)?
    var onRemoteAction: ((RemoteIncomingAction) -> Void)?
    /// Supplies the `caps` message (given the current commandsEnabled flag); sent right after `hello` and on toggle.
    var capsProvider: ((Bool) -> RemoteOutboundMessage)?

    init(
        defaults: UserDefaults = .standard,
        configKey: String = "capsule.remote.config.v1",
        keychainService: String = "com.local.aiquota.remote",
        ephemeral: Bool = false
    ) {
        self.defaults = defaults
        self.configKey = configKey
        self.keychainService = keychainService
        self.ephemeral = ephemeral
        if !ephemeral, let data = defaults.data(forKey: configKey),
           let loaded = try? JSONDecoder().decode(CapsuleRemoteConfig.self, from: data) {
            self.config = loaded
        } else {
            self.config = CapsuleRemoteConfig()
        }
        super.init()
        let urlCfg = URLSessionConfiguration.ephemeral
        urlCfg.waitsForConnectivity = false
        urlCfg.timeoutIntervalForRequest = 15
        self.session = URLSession(configuration: urlCfg)
        rebuildSymmetricKey()
    }

    var currentConfig: CapsuleRemoteConfig { config }
    var state: ConnectionState { currentState }
    var activePairCode: CapsuleRemotePairCode? { currentPairCode }
    var errorMessage: String? { lastError }

    // MARK: - Lifecycle

    func startIfEnabled() {
        isShuttingDown = false
        guard config.enabled else {
            setState(.disabled)
            return
        }
        guard !config.relayURL.isEmpty, !config.pairId.isEmpty, loadMacToken() != nil else {
            setState(.unconfigured)
            return
        }
        rebuildSymmetricKey()
        connectWebSocket()
    }

    func stop() {
        isShuttingDown = true
        disconnectWebSocket()
        setState(config.enabled ? .pairedOffline : .disabled)
    }

    func setEnabled(_ enabled: Bool) {
        config.enabled = enabled
        saveConfig()
        lastError = nil
        if enabled {
            isShuttingDown = false
            startIfEnabled()
        } else {
            disconnectWebSocket()
            currentPairCode = nil
            setState(.disabled)
        }
    }

    func setAllowLockedReplies(_ allow: Bool) {
        config.allowLockedReplies = allow
        saveConfig()
        notifyState()
    }

    func setAllowRemoteCommands(_ allow: Bool) {
        config.allowRemoteCommands = allow
        saveConfig()
        notifyState()
        pushCaps()
    }

    func updateRelaySettings(url: String, secret: String) {
        let clean = normalizeRelayURL(url)
        config.relayURL = clean
        config.relaySecret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        saveConfig()
        notifyState()
    }

    // MARK: - Pairing

    func startPairing(relayURL rawURL: String, relaySecret: String = "", macName: String? = nil, completion: @escaping @Sendable (Result<CapsuleRemotePairCode, Error>) -> Void) {
        let cleanURL = normalizeRelayURL(rawURL)
        guard !cleanURL.isEmpty, let endpoint = URL(string: cleanURL + "/v1/pair/create") else {
            let err = NSError(domain: "CapsuleRemote", code: 1, userInfo: [NSLocalizedDescriptionKey: L("請輸入有效的伺服器網址（例如 https://relay.example.com）", "请输入有效的服务器地址（例如 https://relay.example.com）", "Enter a valid relay URL (e.g. https://relay.example.com)")])
            lastError = err.localizedDescription
            notifyState()
            completion(.failure(err))
            return
        }

        // Revoke previous pairing cleanly if one existed
        if !config.pairId.isEmpty, let oldToken = loadMacToken(), !config.relayURL.isEmpty {
            fireAndForgetRevoke(relayURL: config.relayURL, token: oldToken)
        }
        disconnectWebSocket()

        let kp = CapsuleRemoteKeypair.generate()
        let hostName = macName ?? (Host.current().localizedName ?? "Mac")
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let trimmedSecret = relaySecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSecret.isEmpty {
            req.setValue(trimmedSecret, forHTTPHeaderField: "X-Relay-Secret")
        }
        let body: [String: String] = ["mac_pub": kp.publicKeyBase64URL, "mac_name": hostName]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        lastError = nil
        session.dataTask(with: req) { [weak self] data, response, error in
            let strongSelf = self
            DispatchQueue.main.async {
                guard let self = strongSelf else { return }
                if let error {
                    self.lastError = error.localizedDescription
                    self.notifyState()
                    completion(.failure(error))
                    return
                }
                guard let http = response as? HTTPURLResponse,
                      (200...299).contains(http.statusCode),
                      let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let pairId = json["pair_id"] as? String,
                      let pairCode = json["pair_code"] as? String,
                      let macToken = json["mac_token"] as? String,
                      let expUnix = json["expires_at"] as? Double else {
                    let msg = self.extractServerError(data: data, response: response)
                    let err = NSError(domain: "CapsuleRemote", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
                    self.lastError = msg
                    self.notifyState()
                    completion(.failure(err))
                    return
                }

                self.savePrivateKey(kp.privateKeyRaw)
                self.saveMacToken(macToken)
                self.config.enabled = true
                self.config.relayURL = cleanURL
                self.config.relaySecret = trimmedSecret
                self.config.pairId = pairId
                self.config.macPublicKey = kp.publicKeyBase64URL
                self.config.phonePublicKey = ""
                self.config.phoneName = ""
                self.symmetricKey = nil
                self.outboundSeq = 1
                self.lastInboundSeq = 0
                self.saveConfig()

                let codeObj = CapsuleRemotePairCode(
                    pairId: pairId,
                    pairCode: pairCode,
                    relayURL: cleanURL,
                    macPublicKey: kp.publicKeyBase64URL,
                    expiresAt: Date(timeIntervalSince1970: expUnix)
                )
                self.currentPairCode = codeObj
                self.isShuttingDown = false
                self.setState(.waitingForPair)
                self.connectWebSocket()
                completion(.success(codeObj))
            }
        }.resume()
    }

    func revokePairing(completion: (@Sendable () -> Void)? = nil) {
        let oldURL = config.relayURL
        let oldToken = loadMacToken()
        disconnectWebSocket()
        clearSecrets()
        config.pairId = ""
        config.macPublicKey = ""
        config.phonePublicKey = ""
        config.phoneName = ""
        symmetricKey = nil
        currentPairCode = nil
        lastError = nil
        saveConfig()
        setState(config.enabled ? .unconfigured : .disabled)
        if !oldURL.isEmpty, let oldToken {
            fireAndForgetRevoke(relayURL: oldURL, token: oldToken, completion: completion)
        } else {
            completion?()
        }
    }

    // MARK: - Encrypted Outbound Events

    func pushSnapshot(cards: [TaskCard], macLocked: Bool) {
        let dtos = cards.map { RemoteTaskDTO(event: $0.event) }
        let msg = RemoteOutboundMessage(
            kind: "hello",
            macName: Host.current().localizedName ?? "Mac",
            macLocked: macLocked,
            allowLockedReplies: config.allowLockedReplies,
            pending: dtos
        )
        sendEncrypted(msg, expires: nil)
        pushCaps()
    }

    func pushCaps() {
        guard let msg = capsProvider?(config.allowRemoteCommands) else { return }
        sendEncrypted(msg, expires: Int(Date().timeIntervalSince1970) + 30)
    }

    /// Chat replies expire after 30 s so they never crowd out task alerts in the relay's offline queue.
    func pushChat(_ msg: RemoteOutboundMessage) {
        sendEncrypted(msg, expires: Int(Date().timeIntervalSince1970) + 30)
    }

    func pushEvent(_ event: IslandEvent) {
        let msg = RemoteOutboundMessage(kind: "show", task: RemoteTaskDTO(event: event))
        let exp = event.expires.map { Int($0) }
        sendEncrypted(msg, expires: exp)
    }

    func pushClose(taskId: String, state: String) {
        let msg = RemoteOutboundMessage(kind: "close", taskId: taskId, state: state)
        sendEncrypted(msg, expires: nil)
    }

    func pushLockState(locked: Bool) {
        let msg = RemoteOutboundMessage(kind: "lockState", macLocked: locked, allowLockedReplies: config.allowLockedReplies)
        sendEncrypted(msg, expires: nil)
    }

    private func sendEncrypted(_ msg: RemoteOutboundMessage, expires: Int?) {
        guard config.enabled, config.isPaired, let key = symmetricKey, let ws = wsTask else { return }
        do {
            let payload = try JSONEncoder().encode(msg)
            let seq = outboundSeq
            outboundSeq += 1
            let envelopeData = try CapsuleRemoteCrypto.encryptEnvelope(
                key: key,
                pairId: config.pairId,
                senderRole: "mac",
                seq: seq,
                payload: payload,
                expires: expires
            )
            guard let text = String(data: envelopeData, encoding: .utf8) else { return }
            ws.send(.string(text)) { _ in }
        } catch {
            // Never crash capsule on remote crypto/send errors
        }
    }

    // MARK: - WebSocket Transport

    private func connectWebSocket() {
        disconnectWebSocket()
        guard config.enabled, !isShuttingDown,
              !config.relayURL.isEmpty,
              let token = loadMacToken(),
              let wsURL = makeWebSocketURL(relayURL: config.relayURL, token: token) else {
            setState(config.enabled ? .unconfigured : .disabled)
            return
        }

        if config.isPaired {
            setState(.connecting)
        } else {
            setState(.waitingForPair)
        }

        let task = session.webSocketTask(with: wsURL)
        wsTask = task
        task.resume()
        startPingTimer()
        receiveNext(on: task)
    }

    private func disconnectWebSocket() {
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        pingTimer?.cancel()
        pingTimer = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
    }

    private func startPingTimer() {
        pingTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 25, repeating: 25)
        timer.setEventHandler { [weak self] in
            guard let self, let ws = self.wsTask else { return }
            ws.send(.string("{\"type\":\"ping\"}")) { _ in }
        }
        pingTimer = timer
        timer.resume()
    }

    private func receiveNext(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            let strongSelf = self
            DispatchQueue.main.async {
                guard let self = strongSelf, self.wsTask === task else { return }
                switch result {
                case .success(let message):
                    self.reconnectDelay = 2
                    switch message {
                    case .string(let text):
                        self.handleSocketText(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            self.handleSocketText(text)
                        }
                    @unknown default:
                        break
                    }
                    self.receiveNext(on: task)
                case .failure(let error):
                    self.wsTask = nil
                    self.pingTimer?.cancel()
                    self.pingTimer = nil
                    if !self.isShuttingDown && self.config.enabled {
                        let statusCode = (task.response as? HTTPURLResponse)?.statusCode
                        if statusCode == 401 || statusCode == 403 {
                            self.clearSecrets()
                            self.config.pairId = ""
                            self.config.phonePublicKey = ""
                            self.config.phoneName = ""
                            self.symmetricKey = nil
                            self.currentPairCode = nil
                            self.saveConfig()
                            self.lastError = L("中繼伺服器驗證失敗（HTTP \(statusCode ?? 401)），請確認伺服器資訊後重新配對。", "中继服务器验证失败（HTTP \(statusCode ?? 401)），请确认服务器信息后重新配对。", "Relay authentication failed (HTTP \(statusCode ?? 401)). Check server info and pair again.")
                            self.setState(.unconfigured)
                            return
                        }
                        self.lastError = error.localizedDescription
                        self.setState(self.config.isPaired ? .pairedOffline : .waitingForPair)
                        self.scheduleReconnect()
                    }
                }
            }
        }
    }

    private func scheduleReconnect() {
        reconnectWorkItem?.cancel()
        let delay = reconnectDelay
        reconnectDelay = min(15, reconnectDelay * 1.8)
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isShuttingDown, self.config.enabled else { return }
            self.connectWebSocket()
        }
        reconnectWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func handleSocketText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return }

        switch type {
        case "pong":
            return
        case "paired":
            if let phonePub = json["phone_pub"] as? String, !phonePub.isEmpty {
                config.phonePublicKey = phonePub
                config.phoneName = (json["phone_name"] as? String) ?? "Android"
                currentPairCode = nil
                lastError = nil
                saveConfig()
                rebuildSymmetricKey()
                setState(.pairedOffline)
            }
        case "presence":
            if let phonePub = json["phonePub"] as? String, !phonePub.isEmpty, config.phonePublicKey.isEmpty {
                config.phonePublicKey = phonePub
                config.phoneName = (json["phoneName"] as? String) ?? "Android"
                currentPairCode = nil
                saveConfig()
                rebuildSymmetricKey()
            }
            let peerOnline = (json["peerOnline"] as? Bool) ?? false
            lastError = nil
            if config.isPaired {
                setState(peerOnline ? .connected : .pairedOffline)
                if peerOnline {
                    onRemoteAction?(.sync)
                }
            } else {
                setState(.waitingForPair)
            }
        case "revoked":
            disconnectWebSocket()
            clearSecrets()
            config.pairId = ""
            config.phonePublicKey = ""
            config.phoneName = ""
            symmetricKey = nil
            currentPairCode = nil
            saveConfig()
            setState(config.enabled ? .unconfigured : .disabled)
        case "envelope":
            guard let key = symmetricKey, config.isPaired else { return }
            do {
                let decrypted = try CapsuleRemoteCrypto.decryptEnvelope(key: key, pairId: config.pairId, envelopeData: data)
                guard decrypted.from == "phone", decrypted.seq > lastInboundSeq else { return }
                lastInboundSeq = decrypted.seq
                let inbound = try JSONDecoder().decode(RemoteInboundMessage.self, from: decrypted.payload)
                switch inbound.kind {
                case "sync":
                    onRemoteAction?(.sync)
                case "submit":
                    if let taskId = inbound.taskId, let answers = inbound.answers {
                        onRemoteAction?(.submit(taskId: taskId, answers: answers))
                    }
                case "decline":
                    if let taskId = inbound.taskId {
                        onRemoteAction?(.decline(taskId: taskId))
                    }
                case "dismiss":
                    if let taskId = inbound.taskId {
                        onRemoteAction?(.dismiss(taskId: taskId))
                    }
                case "sessions.list":
                    if let reqId = inbound.reqId {
                        onRemoteAction?(.chat(.sessionsList(reqId: reqId, provider: inbound.provider, limit: inbound.limit)))
                    }
                case "session.open":
                    if let reqId = inbound.reqId, let p = inbound.provider, let sid = inbound.sessionId {
                        onRemoteAction?(.chat(.sessionOpen(reqId: reqId, provider: p, sessionId: sid,
                                                          before: inbound.before, limit: inbound.limit, knownTotal: inbound.knownTotal)))
                    }
                case "session.send":
                    if let reqId = inbound.reqId, let p = inbound.provider, let sid = inbound.sessionId, let text = inbound.text {
                        onRemoteAction?(.chat(.sessionSend(reqId: reqId, provider: p, sessionId: sid, text: text)))
                    }
                default:
                    // Any unknown or disallowed action (such as "allow") is strictly ignored
                    break
                }
            } catch {
                // Reject tampered or undecryptable envelopes silently
            }
        default:
            break
        }
    }

    // MARK: - Helpers & Secret Storage

    private func rebuildSymmetricKey() {
        guard config.isPaired,
              let priv = loadPrivateKey(),
              let peerPub = Base64URL.decode(config.phonePublicKey) else {
            symmetricKey = nil
            return
        }
        symmetricKey = try? CapsuleRemoteCrypto.deriveSharedKey(
            myPrivateRaw: priv,
            peerPublicRaw: peerPub,
            pairId: config.pairId
        )
    }

    private func setState(_ next: ConnectionState) {
        currentState = next
        notifyState()
    }

    private func notifyState() {
        onStateChanged?(currentState, config, currentPairCode, lastError)
    }

    private func saveConfig() {
        guard !ephemeral, let data = try? JSONEncoder().encode(config) else { return }
        defaults.set(data, forKey: configKey)
    }

    private func normalizeRelayURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.isEmpty && !s.hasPrefix("http://") && !s.hasPrefix("https://") {
            s = "https://" + s
        }
        return s
    }

    private func makeWebSocketURL(relayURL: String, token: String) -> URL? {
        var wsBase = relayURL
        if wsBase.hasPrefix("https://") {
            wsBase = "wss://" + wsBase.dropFirst("https://".count)
        } else if wsBase.hasPrefix("http://") {
            wsBase = "ws://" + wsBase.dropFirst("http://".count)
        }
        var comps = URLComponents(string: wsBase + "/v1/ws")
        comps?.queryItems = [URLQueryItem(name: "token", value: token)]
        return comps?.url
    }

    private func extractServerError(data: Data?, response: URLResponse?) -> String {
        if let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let code = obj["error"] as? String {
            return code
        }
        if let http = response as? HTTPURLResponse {
            return "HTTP \(http.statusCode)"
        }
        return L("無法連線至中繼伺服器", "无法连接至中继服务器", "Could not connect to relay server")
    }

    private func fireAndForgetRevoke(relayURL: String, token: String, completion: (@Sendable () -> Void)? = nil) {
        guard let url = URL(string: relayURL + "/v1/pair/revoke") else {
            completion?()
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        session.dataTask(with: req) { _, _, _ in
            DispatchQueue.main.async { completion?() }
        }.resume()
    }

    // Keychain storage for private key & device token
    private func savePrivateKey(_ data: Data) {
        if ephemeral { ephemeralPrivateKey = data; return }
        writeKeychain(account: "mac-x25519-priv", data: data)
    }
    private func loadPrivateKey() -> Data? {
        if ephemeral { return ephemeralPrivateKey }
        return readKeychain(account: "mac-x25519-priv")
    }
    private func saveMacToken(_ token: String) {
        if ephemeral { ephemeralMacToken = token; return }
        writeKeychain(account: "mac-relay-token", data: Data(token.utf8))
    }
    private func loadMacToken() -> String? {
        if ephemeral { return ephemeralMacToken }
        guard let d = readKeychain(account: "mac-relay-token") else { return nil }
        return String(data: d, encoding: .utf8)
    }
    private func clearSecrets() {
        ephemeralPrivateKey = nil
        ephemeralMacToken = nil
        guard !ephemeral else { return }
        deleteKeychain(account: "mac-x25519-priv")
        deleteKeychain(account: "mac-relay-token")
    }

    private func writeKeychain(account: String, data: Data) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(insert as CFDictionary, nil)
        }
    }

    private func readKeychain(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    private func deleteKeychain(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
