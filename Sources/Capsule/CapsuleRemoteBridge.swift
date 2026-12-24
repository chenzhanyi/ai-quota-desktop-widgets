import CryptoKit
import Foundation
import Security

/// Administration is independent of the encrypted pairing and its saved settings.
struct CapsuleRelayAdmin: Decodable {
    let relayURL: String
    private let secret: String

    static func load(_ file: URL) -> Self? {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
              info.st_mode & 0o7777 == 0o600, info.st_nlink == 1, (1...16384).contains(info.st_size),
              let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: 16384),
              let admin = try? JSONDecoder().decode(Self.self, from: data),
              admin.relayURL.hasPrefix("https://"), let base = normalize(admin.relayURL),
              URLComponents(string: base)?.path.isEmpty == true, validSecret(admin.secret) else { return nil }
        return Self(relayURL: base, secret: admin.secret)
    }

    static func normalize(_ raw: String, loopback: Bool = false) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains("\\"), !s.contains(where: { $0.isWhitespace }) else { return nil }
        if !s.contains("://") { s = "https://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard var parts = URLComponents(string: s, encodingInvalidCharacters: false),
              let host = parts.host?.lowercased(), !host.isEmpty,
              let scheme = parts.scheme?.lowercased(), parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, parts.port.map({ (1...65535).contains($0) }) != false,
              scheme == "https" || (loopback && scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)) else { return nil }
        parts.scheme = scheme
        return parts.url?.absoluteString
    }

    private static func validSecret(_ text: String) -> Bool {
        !text.allSatisfy(\.isWhitespace) && text.utf8.allSatisfy { (32...126).contains($0) }
    }

    enum Endpoint: String { case pair = "/v1/pair/create", password = "/v1/web/password" }

    static func request(_ endpoint: Endpoint, base: String, manual: String, admin: Self?) -> URLRequest? {
        guard let url = URL(string: base + endpoint.rawValue) else { return nil }
        let entered = manual.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = entered.isEmpty && admin?.relayURL == base ? admin?.secret ?? "" : entered
        guard key.isEmpty ? endpoint == .pair : validSecret(key) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !key.isEmpty { req.setValue(key, forHTTPHeaderField: "X-Relay-Secret") }
        return req
    }

    static func passwordError(_ password: String, confirmation: String) -> String? {
        guard password.utf8.count <= 256, password.unicodeScalars.count >= 12,
              !password.allSatisfy(\.isWhitespace) else {
            return L("請輸入至少 12 個字元，最多 256 個 UTF-8 位元組，不可全為空白。", "请输入至少 12 个字符，最多 256 个 UTF-8 字节，不可全为空白。", "Use at least 12 characters, up to 256 UTF-8 bytes, with some non-space text.")
        }
        guard password.utf8.elementsEqual(confirmation.utf8) else {
            return L("兩次輸入的密碼不一致。", "两次输入的密码不一致。", "Passwords do not match.")
        }
        return nil
    }

    static func responseError(status: Int?, data: Data?) -> String? {
        struct Reply: Decodable { let ok: Bool }
        switch status {
        case 200 where (try? JSONDecoder().decode(Reply.self, from: data ?? Data()))?.ok == true: return nil
        case 400: return L("密碼格式不符，請檢查長度。", "密码格式不符，请检查长度。", "Check the password length.")
        case 403: return L("管理密鑰不正確。", "管理密钥不正确。", "Incorrect administrator secret.")
        case 503: return L("中繼暫時無法更新密碼。", "中继暂时无法更新密码。", "Password updates are temporarily unavailable.")
        default: return L("未能確認儲存結果，請檢查中繼網址及連線。", "未能确认保存结果，请检查中继地址和连接。", "Could not confirm the update. Check the relay URL and connection.")
        }
    }
}

/// Never forward a secret header or a password body, even on a same-origin redirect.
final class CapsuleRelayNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Stored remote pairing state. Private key & token stay in Keychain (or in-memory in test mode).
struct CapsuleRemoteConfig: Codable, Equatable, Sendable {
    var enabled: Bool = false
    var relayURL: String = ""
    var pairId: String = ""
    var macPublicKey: String = ""
    var phonePublicKey: String = ""
    var phoneName: String = ""
    var allowLockedReplies: Bool = false
    var allowLockedNativeForms: Bool = false
    var allowRemoteCommands: Bool = false

    init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, relayURL, pairId, macPublicKey, phonePublicKey, phoneName, allowLockedReplies, allowLockedNativeForms, allowRemoteCommands
    }

    /// Tolerant: configs saved by older builds (missing keys) still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? false
        relayURL = (try? c.decode(String.self, forKey: .relayURL)) ?? ""
        pairId = (try? c.decode(String.self, forKey: .pairId)) ?? ""
        macPublicKey = (try? c.decode(String.self, forKey: .macPublicKey)) ?? ""
        phonePublicKey = (try? c.decode(String.self, forKey: .phonePublicKey)) ?? ""
        phoneName = (try? c.decode(String.self, forKey: .phoneName)) ?? ""
        allowLockedReplies = (try? c.decode(Bool.self, forKey: .allowLockedReplies)) ?? false
        allowLockedNativeForms = (try? c.decode(Bool.self, forKey: .allowLockedNativeForms)) ?? false
        allowRemoteCommands = (try? c.decode(Bool.self, forKey: .allowRemoteCommands)) ?? false
    }

    var isPaired: Bool { !pairId.isEmpty && !phonePublicKey.isEmpty }
    var hasPendingPair: Bool { !pairId.isEmpty && phonePublicKey.isEmpty }
}

/// v1 accepts gaps, but never a repeated or decreasing sequence. Reserve outbound numbers
/// in blocks and remember the last authenticated inbound message even across app restarts.
/// Defaults contain only counters and a hash of the pair ID. Tests can use an isolated suite.
final class CapsuleRemoteSequence {
    private let defaults: UserDefaults?
    private let key: String
    private var issued: Int
    private var reservedThrough: Int
    private var lastReceived: Int

    init(defaults: UserDefaults?, configKey: String, pairId: String, newPair: Bool = false) {
        self.defaults = defaults
        key = configKey + ".sequence." + Base64URL.encode(Data(SHA256.hash(data: Data(pairId.utf8))))
        let state = defaults?.dictionary(forKey: key)
        // Upgrade from an older build without resetting the peer's replay filter.
        reservedThrough = state?["reserved"] as? Int ?? (newPair ? 0 : 1 << 28)
        issued = reservedThrough
        lastReceived = state?["received"] as? Int ?? 0
    }

    func next() -> Int? {
        guard issued < Int(Int32.max) else { return nil } // Android v1 uses a signed Int.
        if issued == reservedThrough {
            reservedThrough = min(issued + 256, Int(Int32.max))
            persist()
        }
        issued += 1
        return issued
    }

    func accept(_ incoming: Int) -> Bool {
        guard incoming > lastReceived else { return false }
        lastReceived = incoming
        persist()
        return true
    }

    private func persist() {
        defaults?.set(["reserved": reservedThrough, "received": lastReceived], forKey: key)
    }

    func clear() { defaults?.removeObject(forKey: key) }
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
    private struct Credentials: Codable {
        let privateKey: Data
        let token: String
    }
    private var ephemeralCredentials: Credentials?

    private var session: URLSession!
    private var wsTask: URLSessionWebSocketTask?
    private var reconnectWorkItem: DispatchWorkItem?
    private var pingTimer: DispatchSourceTimer?
    private var reconnectDelay: TimeInterval = 2
    private var sequences: CapsuleRemoteSequence?
    private var pairingRequest: UUID?
    private var lastMacLocked: Bool?
    private var symmetricKey: SymmetricKey?
    private var currentPairCode: CapsuleRemotePairCode? {
        didSet { candidate = nil }
    }
    private struct Candidate {
        let publicKey: String
        let name: String
        let fingerprint: String
    }
    private var candidate: Candidate?
    var pendingFingerprint: String? { candidate?.fingerprint }
    var isRequestingPair: Bool { pairingRequest != nil }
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
        keychainService: String = AppVariant.isDevelopment ? "com.local.aiquota.dev.remote" : "com.local.aiquota.remote",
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
        urlCfg.urlCache = nil
        urlCfg.urlCredentialStorage = nil
        urlCfg.httpShouldSetCookies = false
        self.session = URLSession(configuration: urlCfg, delegate: CapsuleRelayNoRedirect(), delegateQueue: nil)
        if !config.pairId.isEmpty {
            sequences = CapsuleRemoteSequence(defaults: defaults, configKey: configKey, pairId: config.pairId)
        }
    }

    deinit { session?.invalidateAndCancel() }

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
        guard !config.relayURL.isEmpty, !config.pairId.isEmpty else {
            setState(.unconfigured)
            return
        }
        rebuildSymmetricKey()
        guard loadMacToken() != nil, !config.isPaired || symmetricKey != nil else {
            lastError = L("無法讀取配對憑證。請檢查鑰匙圈或重新配對。", "无法读取配对凭据。请检查钥匙串或重新配对。", "Unable to load pairing credentials. Check Keychain or pair again.")
            setState(.unconfigured)
            return
        }
        connectWebSocket()
    }

    func stop() {
        pairingRequest = nil
        isShuttingDown = true
        currentPairCode = nil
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
            pairingRequest = nil
            disconnectWebSocket()
            currentPairCode = nil
            setState(.disabled)
        }
    }

    func setAllowLockedReplies(_ allow: Bool) {
        config.allowLockedReplies = allow
        saveConfig()
        notifyState()
        if let locked = lastMacLocked { pushLockState(locked: locked) }
    }

    func setAllowLockedNativeForms(_ allow: Bool) {
        config.allowLockedNativeForms = allow && config.isPaired
        saveConfig()
        notifyState()
        if let locked = lastMacLocked { pushLockState(locked: locked) }
    }

    func setAllowRemoteCommands(_ allow: Bool) {
        config.allowRemoteCommands = allow
        saveConfig()
        notifyState()
        pushCaps()
    }

    // MARK: - Relay administration and pairing

    private var relayAdmin: CapsuleRelayAdmin? {
        ephemeral ? nil : CapsuleRelayAdmin.load(AppVariant.supportDirectory.appendingPathComponent("relay-admin.json"))
    }
    var configuredAdminURL: String? { relayAdmin?.relayURL }

    @MainActor func updateWebPassword(relayURL: String, relaySecret: String, password: String, confirmation: String,
                                      completion: @escaping @MainActor @Sendable (String?) -> Void) {
        if let error = CapsuleRelayAdmin.passwordError(password, confirmation: confirmation) {
            completion(error)
            return
        }
        guard let base = CapsuleRelayAdmin.normalize(relayURL, loopback: ephemeral || AppVariant.isDevelopment),
              var req = CapsuleRelayAdmin.request(.password, base: base, manual: relaySecret, admin: relayAdmin) else {
            completion(L("請確認 HTTPS 中繼網址及管理密鑰。", "请确认 HTTPS 中继地址和管理密钥。", "Check the HTTPS relay URL and administrator secret."))
            return
        }
        req.httpBody = try? JSONEncoder().encode(["password": password])
        session.dataTask(with: req) { data, response, error in
            let status = error == nil ? (response as? HTTPURLResponse)?.statusCode : nil
            DispatchQueue.main.async { completion(CapsuleRelayAdmin.responseError(status: status, data: data)) }
        }.resume()
    }

    func startPairing(relayURL rawURL: String, relaySecret: String = "", macName: String? = nil, completion: @escaping @Sendable (Result<CapsuleRemotePairCode, Error>) -> Void) {
        guard let cleanURL = CapsuleRelayAdmin.normalize(rawURL, loopback: ephemeral || AppVariant.isDevelopment),
              var req = CapsuleRelayAdmin.request(.pair, base: cleanURL, manual: relaySecret, admin: relayAdmin) else {
            let err = NSError(domain: "CapsuleRemote", code: 1, userInfo: [NSLocalizedDescriptionKey: L("請輸入有效的伺服器網址（例如 https://relay.example.com）", "请输入有效的服务器地址（例如 https://relay.example.com）", "Enter a valid relay URL (e.g. https://relay.example.com)")])
            lastError = err.localizedDescription
            notifyState()
            completion(.failure(err))
            return
        }

        // Keep the current pairing working until the replacement is safely in Keychain.
        let requestID = UUID()
        pairingRequest = requestID
        let kp = CapsuleRemoteKeypair.generate()
        let hostName = macName ?? (Host.current().localizedName ?? "Mac")
        let body: [String: String] = ["mac_pub": kp.publicKeyBase64URL, "mac_name": hostName]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        lastError = nil
        session.dataTask(with: req) { [weak self] data, response, error in
            let strongSelf = self
            DispatchQueue.main.async {
                guard let self = strongSelf else { return }
                guard self.pairingRequest == requestID else {
                    if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let token = json["mac_token"] as? String, !token.isEmpty {
                        self.fireAndForgetRevoke(relayURL: cleanURL, token: token)
                    }
                    completion(.failure(URLError(.cancelled)))
                    return
                }
                self.pairingRequest = nil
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
                      let pairId = json["pair_id"] as? String, UUID(uuidString: pairId) != nil,
                      let pairCode = json["pair_code"] as? String, !pairCode.isEmpty,
                      let macToken = json["mac_token"] as? String, !macToken.isEmpty,
                      let expUnix = json["expires_at"] as? Double, expUnix.isFinite else {
                    let msg = self.extractServerError(data: data, response: response)
                    let err = NSError(domain: "CapsuleRemote", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
                    self.lastError = msg
                    self.notifyState()
                    completion(.failure(err))
                    return
                }

                let oldURL = self.config.relayURL
                let oldToken = self.loadMacToken()
                let oldPairId = self.config.pairId
                guard self.saveCredentials(Credentials(privateKey: kp.privateKeyRaw, token: macToken), for: pairId) else {
                    self.fireAndForgetRevoke(relayURL: cleanURL, token: macToken)
                    let message = L("鑰匙圈無法儲存配對憑證。請檢查存取權後再試。", "钥匙串无法保存配对凭据。请检查访问权限后重试。", "Unable to save pairing credentials in Keychain. Check access and try again.")
                    self.lastError = message
                    self.notifyState()
                    completion(.failure(NSError(domain: "CapsuleRemote", code: 3, userInfo: [NSLocalizedDescriptionKey: message])))
                    return
                }
                self.disconnectWebSocket()
                self.sequences?.clear()
                self.sequences = CapsuleRemoteSequence(defaults: self.ephemeral ? nil : self.defaults, configKey: self.configKey, pairId: pairId, newPair: true)
                self.config.enabled = true
                self.config.relayURL = cleanURL
                self.config.pairId = pairId
                self.config.allowLockedNativeForms = false
                self.config.macPublicKey = kp.publicKeyBase64URL
                self.config.phonePublicKey = ""
                self.config.phoneName = ""
                self.symmetricKey = nil
                self.saveConfig()
                if !oldPairId.isEmpty, oldPairId != pairId {
                    self.deleteCredentials(for: oldPairId)
                    if let oldToken, !oldURL.isEmpty {
                        self.fireAndForgetRevoke(relayURL: oldURL, token: oldToken)
                    }
                }

                let codeObj = CapsuleRemotePairCode(
                    pairId: pairId,
                    pairCode: pairCode,
                    relayURL: cleanURL,
                    macPublicKey: kp.publicKeyBase64URL,
                    expiresAt: min(Date(timeIntervalSince1970: expUnix), Date().addingTimeInterval(120))
                )
                self.currentPairCode = codeObj
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, codeObj.expiresAt.timeIntervalSinceNow)) { [weak self] in
                    guard let self, self.currentPairCode == codeObj, self.config.hasPendingPair,
                          !self.isRequestingPair else { return }
                    self.revokePairing()
                    self.lastError = L("配對已逾時，請產生新碼。", "配对已超时，请生成新码。", "Pairing expired. Generate a new code.")
                    self.notifyState()
                }
                self.isShuttingDown = false
                self.setState(.waitingForPair)
                self.connectWebSocket()
                completion(.success(codeObj))
            }
        }.resume()
    }

    func revokePairing(completion: (@Sendable () -> Void)? = nil) {
        pairingRequest = nil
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
        lastMacLocked = macLocked
        let dtos = cards.map { RemoteTaskDTO(event: $0.event) }
        let msg = RemoteOutboundMessage(
            kind: "hello",
            macName: Host.current().localizedName ?? "Mac",
            macLocked: macLocked,
            allowLockedReplies: config.allowLockedReplies,
            allowLockedNativeForms: config.allowLockedNativeForms,
            pending: dtos
        )
        sendEncrypted(msg, expires: nil)
        pushCaps()
    }

    func pushCaps() {
        guard let msg = capsProvider?(config.allowRemoteCommands) else { return }
        sendEncrypted(msg, expires: Int(Date().timeIntervalSince1970) + 30)
    }

    func pushQuota(_ snapshot: RemoteQuotaSnapshot) {
        guard state == .connected else { return }
        sendEncrypted(RemoteOutboundMessage(kind: "quota", quota: snapshot), expires: snapshot.updatedAt + 30)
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
        lastMacLocked = locked
        let msg = RemoteOutboundMessage(kind: "lockState", macLocked: locked, allowLockedReplies: config.allowLockedReplies,
                                        allowLockedNativeForms: config.allowLockedNativeForms)
        sendEncrypted(msg, expires: nil)
    }

    func pushSubmitError(taskId: String, error: String) {
        sendEncrypted(RemoteOutboundMessage(kind: "submitError", taskId: taskId, error: error),
                      expires: Int(Date().timeIntervalSince1970) + 30)
    }

    private func sendEncrypted(_ msg: RemoteOutboundMessage, expires: Int?) {
        guard config.enabled, config.isPaired, let key = symmetricKey, let ws = wsTask else { return }
        do {
            let payload = try JSONEncoder().encode(msg)
            guard let seq = sequences?.next() else { return }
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
              let wsURL = makeWebSocketURL(relayURL: config.relayURL) else {
            setState(config.enabled ? .unconfigured : .disabled)
            return
        }

        if config.isPaired {
            setState(.connecting)
        } else {
            setState(.waitingForPair)
        }

        var request = URLRequest(url: wsURL)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let task = session.webSocketTask(with: request)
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
                    if self.wsTask === task { self.receiveNext(on: task) }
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

    // A relay can announce a key, but only the local user can pin it.
    private func offerPhone(_ json: [String: Any], key: String, name: String) {
        guard config.hasPendingPair, config.enabled, !isShuttingDown,
              let code = currentPairCode, code.expiresAt > Date(), code.pairId == config.pairId,
              json["pair_id"] as? String == config.pairId,
              let phone = json[key] as? String, let raw = Base64URL.decode(phone), raw.count == 32,
              Base64URL.encode(raw) == phone, candidate == nil else { return }
        candidate = Candidate(publicKey: phone, name: String(((json[name] as? String) ?? "Phone").prefix(64)),
                              fingerprint: CapsuleRemoteCrypto.fingerprint(pairID: code.pairId, mac: code.macPublicKey, phone: phone))
        setState(.waitingForPair)
    }

    @discardableResult
    func confirmPhone(fingerprint: String) -> Bool {
        guard let phone = candidate, phone.fingerprint == fingerprint, !isRequestingPair,
              config.enabled, !isShuttingDown, config.hasPendingPair,
              let code = currentPairCode, code.pairId == config.pairId, code.expiresAt > Date(),
              let priv = loadPrivateKey(), let pub = Base64URL.decode(phone.publicKey),
              let key = try? CapsuleRemoteCrypto.deriveSharedKey(myPrivateRaw: priv, peerPublicRaw: pub, pairId: code.pairId) else {
            return false
        }
        symmetricKey = key
        config.phonePublicKey = phone.publicKey
        config.phoneName = phone.name
        currentPairCode = nil
        lastError = nil
        saveConfig()
        connectWebSocket()
        return true
    }

    private func handleSocketText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return }

        switch type {
        case "pong":
            return
        case "paired":
            offerPhone(json, key: "phone_pub", name: "phone_name")
        case "presence":
            if config.hasPendingPair {
                offerPhone(json, key: "phonePub", name: "phoneName")
                return
            }
            if let id = json["pair_id"] as? String, id != config.pairId { return }
            let peerOnline = (json["peerOnline"] as? Bool) ?? false
            lastError = nil
            if config.isPaired && symmetricKey == nil {
                lastError = L("無法建立加密連線，請重新配對。", "无法建立加密连接，请重新配对。", "Could not establish encryption. Please pair again.")
                setState(.pairedOffline)
            } else if config.isPaired {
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
                guard decrypted.from == "phone", sequences?.accept(decrypted.seq) == true else { return }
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

    private func makeWebSocketURL(relayURL: String) -> URL? {
        guard let base = CapsuleRelayAdmin.normalize(relayURL, loopback: ephemeral || AppVariant.isDevelopment),
              var components = URLComponents(string: base + "/v1/ws"),
              let scheme = components.scheme, ["https", "http"].contains(scheme) else { return nil }
        components.scheme = scheme == "https" ? "wss" : "ws"
        return components.url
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
        guard let base = CapsuleRelayAdmin.normalize(relayURL, loopback: ephemeral || AppVariant.isDevelopment),
              let url = URL(string: base + "/v1/pair/revoke") else {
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

    // One Keychain item per pair. If a replacement cannot be saved, the previous
    // key/token are still usable. Older installations used two separate accounts.
    private func saveCredentials(_ credentials: Credentials, for pairId: String) -> Bool {
        if ephemeral { ephemeralCredentials = credentials; return true }
        guard let data = try? JSONEncoder().encode(credentials) else { return false }
        return writeKeychain(account: "pair-" + pairId, data: data)
    }

    private func loadCredentials() -> Credentials? {
        guard !config.pairId.isEmpty else { return nil }
        if ephemeral { return ephemeralCredentials }
        if let data = readKeychain(account: "pair-" + config.pairId) {
            return try? JSONDecoder().decode(Credentials.self, from: data)
        }
        guard let privateKey = readKeychain(account: "mac-x25519-priv"),
              let data = readKeychain(account: "mac-relay-token"),
              let token = String(data: data, encoding: .utf8) else { return nil }
        return Credentials(privateKey: privateKey, token: token)
    }

    private func loadPrivateKey() -> Data? { loadCredentials()?.privateKey }
    private func loadMacToken() -> String? { loadCredentials()?.token }

    private func clearSecrets() {
        config.allowLockedNativeForms = false
        sequences?.clear()
        sequences = nil
        ephemeralCredentials = nil
        deleteCredentials(for: config.pairId)
    }

    private func deleteCredentials(for pairId: String) {
        guard !ephemeral, !pairId.isEmpty else { return }
        deleteKeychain(account: "pair-" + pairId)
        deleteKeychain(account: "mac-x25519-priv")
        deleteKeychain(account: "mac-relay-token")
    }

    private func writeKeychain(account: String, data: Data) -> Bool {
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
            return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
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
