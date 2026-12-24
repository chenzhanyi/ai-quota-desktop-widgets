import Foundation

/// Cross-language live E2EE test harness driven by Tests/Capsule/run-remote-e2e.mjs.
/// Usage: capsule-remote-e2e <relayURL>
@main
enum CapsuleRemoteE2E {
    private static func checkRestart() {
        let suite = "AIQuota-Remote-Test-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func counters(_ pair: String, new: Bool = false) -> CapsuleRemoteSequence {
            CapsuleRemoteSequence(defaults: defaults, configKey: "test", pairId: pair, newPair: new)
        }
        let phone = counters("one", new: true)
        precondition(phone.next() == 1 && phone.next() == 2)
        precondition(phone.accept(9) && !phone.accept(9) && !phone.accept(3))
        let restarted = counters("one")
        precondition(restarted.next()! > 2 && !restarted.accept(9) && restarted.accept(10))
        let other = counters("two", new: true)
        precondition(other.next() == 1 && other.accept(1))
        other.clear()
        precondition(counters("two", new: true).next() == 1)
        precondition(!counters("one").accept(10))
        precondition(counters("legacy").next()! > 1000)
        let old = Data(#"{"enabled":true,"relaySecret":"test-secret","pairId":"existing"}"#.utf8)
        let loaded = try! JSONDecoder().decode(CapsuleRemoteConfig.self, from: old)
        let encoded = String(decoding: try! JSONEncoder().encode(loaded), as: UTF8.self)
        precondition(loaded.enabled && loaded.pairId == "existing" && !encoded.contains("test-secret"))
    }

    static func main() {
        guard CommandLine.arguments.count >= 2 else {
            fputs("Usage: capsule-remote-e2e <relayURL>\n", stderr)
            exit(2)
        }
        checkRestart()
        let relayURL = CommandLine.arguments[1]
        let bridge = CapsuleRemoteBridge(ephemeral: true)
        bridge.setAllowLockedNativeForms(true)
        precondition(!bridge.currentConfig.allowLockedNativeForms)
        var sentAsk = false
        var gotSubmit = false
        var gotDecline = false

        let askEvent = IslandEvent(
            id: "task-ask-1",
            provider: .claude,
            kind: .ask,
            source: "MCP",
            session: "abcd1234",
            questions: [
                Question(
                    id: "q1",
                    header: "Target",
                    question: "Which phone?",
                    mode: "single",
                    options: [
                        Choice(label: "OPPO ColorOS 17"),
                        Choice(label: "vivo OriginOS 7", description: "Atomic Island", recommended: true),
                    ],
                    allowOther: false
                ),
                Question(
                    id: "q2",
                    header: "Parts",
                    question: "Include?",
                    mode: "multiple",
                    options: [Choice(label: "Summary"), Choice(label: "Charts")],
                    allowOther: false
                ),
                Question(
                    id: "q3",
                    header: "Note",
                    question: "Any note?",
                    mode: "text",
                    options: [],
                    allowOther: true
                ),
            ],
            detail: "",
            expires: Date().timeIntervalSince1970 + 300
        )

        let approvalEvent = IslandEvent(
            id: "task-deny-1",
            provider: .codex,
            kind: .approval,
            source: "Hook",
            session: "ef567890",
            questions: [],
            detail: "Bash · test123456",
            expires: Date().timeIntervalSince1970 + 55
        )

        bridge.onStateChanged = { st, cfg, _, _ in
            if let fingerprint = bridge.pendingFingerprint {
                precondition(!cfg.isPaired && !bridge.confirmPhone(fingerprint: "wrong"))
                FileHandle.standardOutput.write(Data("{\"event\":\"verify\",\"fingerprint\":\"\(fingerprint)\"}\n".utf8))
                guard let expected = readLine(), bridge.confirmPhone(fingerprint: expected) else { exit(1) }
                return
            }
            if st == .connected && !sentAsk {
                sentAsk = true
                var native = IslandEvent(id: "native-1", provider: .codex, kind: .notice, source: "唯讀",
                                         session: "sample", questions: [askEvent.questions[0]])
                native.codexThread = UUID()
                native.codexDesktopQuestion = true
                bridge.setAllowLockedNativeForms(true)
                bridge.pushSnapshot(cards: [TaskCard(native.forDisplay(hasAccess: true))], macLocked: true)
                bridge.pushEvent(askEvent)
                bridge.pushEvent(approvalEvent)
                let msg = "{\"event\":\"pushed\",\"phoneName\":\"\(cfg.phoneName)\"}\n"
                FileHandle.standardOutput.write(Data(msg.utf8))
                fflush(stdout)
            }
        }

        bridge.onRemoteAction = { action in
            switch action {
            case .sync:
                break
            case .submit(let taskId, let answers):
                if taskId == "native-1" {
                    precondition(answers.first?.id == "q1" && answers.first?.selected == [1])
                    bridge.pushSubmitError(taskId: taskId, error: "fixture mismatch")
                    return
                }
                guard taskId == "task-ask-1",
                      answers.count == 3,
                      answers[0].id == "q1", answers[0].selected == [1], answers[0].other.isEmpty,
                      answers[1].id == "q2", answers[1].selected == [0, 1], answers[1].other.isEmpty,
                      answers[2].id == "q3", answers[2].selected.isEmpty, answers[2].other == "OPPO+vivo" else {
                    fputs("FAIL unexpected submit payload\n", stderr)
                    exit(1)
                }
                gotSubmit = true
                bridge.pushClose(taskId: taskId, state: "accepted")
            case .decline(let taskId):
                guard taskId == "task-deny-1" else {
                    fputs("FAIL unexpected decline taskId\n", stderr)
                    exit(1)
                }
                gotDecline = true
                bridge.pushClose(taskId: taskId, state: "accepted")
                if gotSubmit && gotDecline {
                    let done = "{\"event\":\"verified_all\"}\n"
                    FileHandle.standardOutput.write(Data(done.utf8))
                    fflush(stdout)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        bridge.revokePairing {
                            precondition(!bridge.currentConfig.allowLockedNativeForms)
                            exit(0)
                        }
                    }
                }
            case .dismiss, .chat:
                break
            }
        }

        bridge.startPairing(relayURL: relayURL, relaySecret: "test-only", macName: "Test Mac") { res in
            switch res {
            case .success(let pair):
                let line = "{\"event\":\"pair_ready\",\"pairCode\":\"\(pair.pairCode)\",\"pairId\":\"\(pair.pairId)\",\"macPub\":\"\(pair.macPublicKey)\"}\n"
                FileHandle.standardOutput.write(Data(line.utf8))
                fflush(stdout)
            case .failure(let err):
                fputs("FAIL startPairing: \(err)\n", stderr)
                exit(1)
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
            fputs("FAIL timeout waiting for cross-language E2EE roundtrip\n", stderr)
            exit(1)
        }
        dispatchMain()
    }
}
