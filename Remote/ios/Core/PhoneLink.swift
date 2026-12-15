import CryptoKit
import Foundation

enum LinkStatus: Equatable { case unpaired, connecting, offline, waiting, online }

private final class StopRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class PhoneLink {
    var onStatus: ((LinkStatus) -> Void)?
    var onMessage: ((Data) -> Void)?
    var macName: String { pairing?.macName ?? "" }
    var relayURL: String { pairing?.relay ?? "" }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration, delegate: StopRedirects(), delegateQueue: nil)
    }()
    #if PHONE_LINK_TEST && os(macOS)
    private let vault = TestVault()
    #else
    private let vault = PhoneVault()
    #endif
    private var pairing: PhonePairing?
    private var key: SymmetricKey?
    private var socket: URLSessionWebSocketTask?
    private var retry: Task<Void, Never>?
    private var delay = 1
    private var active = true
    private var changingPair = false
    private(set) var status: LinkStatus = .unpaired {
        didSet { if oldValue != status { onStatus?(status) } }
    }

    private func request(_ base: String, _ path: String, token: String? = nil) throws -> URLRequest {
        guard var components = URLComponents(string: base + path), PhoneInvite.accepts(components) else {
            throw LinkError.invalidRelay
        }
        if path == "/v1/ws" { components.scheme = components.scheme == "http" ? "ws" : "wss" }
        guard let url = components.url else { throw LinkError.invalidRelay }
        var request = URLRequest(url: url)
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        return request
    }

    func pair(invite: PhoneInvite, name: String) async throws {
        guard !changingPair, pairing == nil, try vault.load() == nil else { throw LinkError.unavailable }
        changingPair = true
        defer { changingPair = false }
        let keys = CapsuleRemoteKeypair.generate()
        var req = try request(invite.relay, "/v1/pair/claim")
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let label = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        req.httpBody = try JSONEncoder().encode(["pair_code": invite.code, "phone_pub": keys.publicKeyBase64URL,
                                                 "phone_name": label.isEmpty ? "iPhone" : label])
        let (body, response) = try await Self.session.data(for: req)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 404, 409: throw LinkError.expired
        default: throw LinkError.unavailable
        }
        let profile = try PhonePairing(invite: invite, privateKey: keys.privateKeyRaw, response: body)
        do {
            let shared = try profile.sharedKey()
            try vault.store(profile)
            pairing = profile
            key = shared
        } catch {
            try? await revoke(profile)
            throw error
        }
        if active { connect() } else { status = .offline }
    }

    private func revoke(_ profile: PhonePairing) async throws {
        var req = try request(profile.relay, "/v1/pair/revoke", token: profile.token)
        req.httpMethod = "POST"
        let (_, response) = try await Self.session.data(for: req)
        guard let http = response as? HTTPURLResponse, [200, 401].contains(http.statusCode) else {
            throw LinkError.unavailable
        }
    }

    func unpair() async throws {
        guard !changingPair else { throw LinkError.unavailable }
        changingPair = true
        defer { changingPair = false }
        if let profile = try pairing ?? vault.load() { try await revoke(profile) }
        try forget()
    }

    private func forget() throws {
        try vault.store(nil)
        pairing = nil
        key = nil
        stopSocket()
        status = .unpaired
    }

    func connect() {
        active = true
        guard socket == nil else { return }
        retry?.cancel()
        do {
            if pairing == nil { pairing = try vault.load() }
            guard let profile = pairing else {
                if status == .unpaired { onStatus?(.unpaired) }
                status = .unpaired
                return
            }
            if key == nil { key = try profile.sharedKey() }
            let req = try request(profile.relay, "/v1/ws", token: profile.token)
            let ws = Self.session.webSocketTask(with: req)
            ws.maximumMessageSize = 128 * 1024
            socket = ws
            status = .connecting
            ws.resume()
            Task { [weak self] in
                do {
                    while self?.socket === ws {
                        let message = try await ws.receive()
                        guard self?.socket === ws else { return }
                        switch message {
                        case .string(let text): try self?.receive(Data(text.utf8))
                        case .data(let data): try self?.receive(data)
                        @unknown default: continue
                        }
                    }
                } catch {
                    guard let self, self.socket === ws else { return }
                    if ws.closeCode.rawValue == 4001 || (ws.response as? HTTPURLResponse)?.statusCode == 401 {
                        do { try self.forget(); return } catch {}
                    }
                    self.scheduleRetry()
                }
            }
        } catch { scheduleRetry() }
    }

    func disconnect() {
        active = false
        stopSocket()
        status = pairing == nil ? .unpaired : .offline
    }

    private func stopSocket() {
        retry?.cancel()
        retry = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    private func scheduleRetry() {
        stopSocket()
        guard active else { return }
        status = .offline
        retry = Task { [weak self, delay] in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { self?.connect() }
        }
        delay = min(delay * 2, 15)
    }

    private func receive(_ bytes: Data) throws {
        struct Frame: Decodable { let type: String; let peerOnline: Bool?; let expires: Int? }
        guard let frame = try? JSONDecoder().decode(Frame.self, from: bytes) else { return }
        switch frame.type {
        case "revoked": try forget()
        case "presence":
            delay = 1
            status = frame.peerOnline == true ? .online : .waiting
        case "envelope":
            guard var profile = pairing, let key,
                  let msg = try? CapsuleRemoteCrypto.decryptEnvelope(key: key, pairId: profile.id, envelopeData: bytes),
                  msg.from == "mac", msg.seq > profile.received else { return }
            profile.received = msg.seq
            try vault.store(profile)
            pairing = profile
            if let expires = frame.expires, expires <= Int(Date().timeIntervalSince1970) { return }
            onMessage?(msg.payload)
        default: break
        }
    }

    func send(_ data: Data) async throws {
        guard var profile = pairing, let key, let ws = socket, status == .online,
              profile.sent < Int(Int32.max), !changingPair else { throw LinkError.offline }
        profile.sent += 1
        let envelope = try CapsuleRemoteCrypto.encryptEnvelope(key: key, pairId: profile.id, senderRole: "phone",
            seq: profile.sent, payload: data, expires: Int(Date().timeIntervalSince1970) + 15)
        guard envelope.count <= 128 * 1024 else { throw LinkError.unavailable }
        // Persist before queuing the frame. A failed write may leave a gap but cannot reuse a sequence.
        try vault.store(profile)
        pairing = profile
        try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
            ws.send(.string(String(decoding: envelope, as: UTF8.self))) { error in
                if let error { result.resume(throwing: error) } else { result.resume() }
            }
        }
    }

    deinit { retry?.cancel(); socket?.cancel() }
}
