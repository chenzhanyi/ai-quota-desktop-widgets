#if PHONE_LINK_TEST && os(macOS)
import Foundation

// Keep the synthetic profile across PhoneLink instances without touching a user's Keychain.
@MainActor
struct TestVault {
    static var bytes: Data?
    func store(_ pair: PhonePairing?) throws { Self.bytes = try pair.map(JSONEncoder().encode) }
    func load() throws -> PhonePairing? {
        try Self.bytes.map { try JSONDecoder().decode(PhonePairing.self, from: $0) }
    }
}

@main
@MainActor
enum LinkChecks {
    static func wait(_ link: PhoneLink, _ label: String, until ready: () -> Bool) async throws {
        for _ in 0..<150 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(60))
        }
        fatalError("\(label): timeout, status \(link.status)")
    }

    static func main() async throws {
        let code = "ABCD-2345"
        let host = "https://relay.example"
        let direct = try PhoneInvite.parse(" abcd 2345 ", relay: "relay.example/")
        precondition(direct.code == code && direct.relay == host)
        let scheme = try PhoneInvite.parse("aiquota://pair?relay=https%3A%2F%2Frelay.example&code=abcd2345", relay: "")
        precondition(scheme == direct)
        let full = try PhoneInvite.parse(host + "/sub/app?code=ABCD-2345", relay: "ignored")
        precondition(full.relay == host + "/sub")
        for invalid in ["http:/example.org", "https:/example.org", "http://relay.example:8777",
                        "https://relay.example%2Fevil.com", "https://relay.example/%2e%2e", "https://user@relay.example"] {
            precondition((try? PhoneInvite.parse(code, relay: invalid)) == nil)
        }
        for url in ["http://public.example/app?code=ABCD-2345", "https://user@relay.example/app?code=ABCD-2345",
                    host + "/app?code=ABCD-2345&pub=short", host + "/app?code=ABCD-2345&code=EFGH-6789",
                    host + "/app?code=ABCD-2345#fragment", host + "/app?code=ABCD-2345&pair=bad%2Fpath",
                    "aiquota://other?relay=https%3A%2F%2Frelay.example&code=abcd2345", "I0OI-1234"] {
            precondition((try? PhoneInvite.parse(url, relay: host)) == nil)
        }
        let invites = try CommandLine.arguments.dropFirst().map { try PhoneInvite.parse($0, relay: "") }
        let falseClaim = try JSONEncoder().encode(["mac_pub": CapsuleRemoteKeypair.generate().publicKeyBase64URL,
            "pair_id": "not-the-mac", "phone_token": "test", "mac_name": "Mac"])
        precondition((try? PhonePairing(invite: invites[0], privateKey: Data(), response: falseClaim)) == nil)
        var link = PhoneLink()
        var messages = [String]()
        var states = [LinkStatus]()
        let listen: (Data) -> Void = { messages.append(String(decoding: $0, as: UTF8.self)) }
        link.onMessage = listen
        link.connect()
        precondition(link.status == .unpaired)
        let sync = try JSONEncoder().encode(RemoteInboundMessage(kind: "sync"))
        do {
            try await link.pair(invite: invites[2], name: "iPhone QA")
            fatalError("Pairing followed a redirect")
        } catch LinkError.unavailable {}
        precondition(TestVault.bytes == nil)
        try await link.pair(invite: invites[0], name: "iPhone QA")
        try await wait(link, "first pair") { link.status == .online }
        precondition(link.macName == "Mac QA")
        try await link.send(sync)
        try await wait(link, "decrypt") { messages.count >= 2 }
        precondition(messages == [#"{"kind":"hello"}"#, #"{"kind":"caps"}"#])
        link.disconnect()
        precondition(link.status == .offline)
        link = PhoneLink()
        link.onMessage = listen
        link.onStatus = { states.append($0) }
        link.connect()
        try await wait(link, "restored pairing") { link.status == .online }
        try await link.send(sync)
        try await wait(link, "socket reconnect") { states.contains(.offline) && link.status == .online }
        precondition(messages.count == 2)
        try await link.send(sync)
        try await wait(link, "remote revoke") { link.status == .unpaired }
        precondition(TestVault.bytes == nil && link.relayURL.isEmpty)
        try await link.pair(invite: invites[1], name: "")
        try await wait(link, "Mac offline") { link.status == .waiting }
        let stale = TestVault.bytes
        try await link.unpair()
        precondition(TestVault.bytes == nil && link.status == .unpaired)
        // Relaunch after the other endpoint removed the pair while this phone was offline.
        TestVault.bytes = stale
        link = PhoneLink()
        link.connect()
        try await wait(link, "offline revocation") { link.status == .unpaired && TestVault.bytes == nil }
        print("iOS link checks passed")
    }
}
#endif
