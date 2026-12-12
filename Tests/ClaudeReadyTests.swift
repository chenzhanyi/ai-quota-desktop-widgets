import Foundation

// From the repository root:
// CLANG_MODULE_CACHE_PATH=/tmp/aiquota-swift-module-cache swiftc -parse-as-library -module-cache-path /tmp/aiquota-swift-module-cache -framework Network Sources/Models/*.swift Sources/Services/{ClaudeReadyService,SubprocessRunner,Formatters,Localization}.swift Tests/ClaudeReadyTests.swift -o /tmp/check-claudeready && /tmp/check-claudeready
@main
enum ClaudeReadyTests {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_797_100_000)

        // 1. Clean US residential ISP -> Ready (>= 95)
        let baseline = ClaudeReadyEgressRecord(
            timestamp: now.addingTimeInterval(-3600),
            ip: "73.162.48.109",
            countryCode: "US",
            colo: "SJC",
            asn: "AS7922",
            orgName: "Comcast Cable Communications",
            category: .residentialISP
        )
        var clean = ClaudeReadyProbeInput()
        clean.egressIP = "73.162.48.109"
        clean.countryCode = "US"
        clean.colo = "SJC"
        clean.claudeLatencyMs = 78
        clean.claudeHTTPStatus = 200
        clean.apiReachable = true
        clean.apiLatencyMs = 70
        clean.generalEgressIP = "73.162.48.109"
        clean.generalCountryCode = "US"
        clean.asn = "AS7922"
        clean.orgName = "Comcast Cable Communications"
        clean.tunActive = true
        clean.systemTimeZone = TimeZone(identifier: "America/Los_Angeles")!
        clean.anthropicStatusIndicator = "none"

        let cleanSnap = ClaudeReadyEvaluator.evaluate(input: clean, history: [baseline], pinnedBaseline: baseline, now: now)
        precondition(cleanSnap.grade == .ready, "Expected ready grade, got \(cleanSnap.grade)")
        precondition(cleanSnap.score == 100, "Expected score 100, got \(cleanSnap.score)")
        precondition(cleanSnap.ipCategory == .residentialISP)
        precondition(!cleanSnap.driftDetected)

        // 2. Restricted country (HK) -> hard blocked veto
        var hk = clean
        hk.countryCode = "HK"
        hk.colo = "HKG"
        let hkSnap = ClaudeReadyEvaluator.evaluate(input: hk, history: [baseline], pinnedBaseline: baseline, now: now)
        precondition(hkSnap.grade == .blocked, "HK must trigger blocked veto")
        precondition(hkSnap.score <= 45)
        precondition(hkSnap.driftDetected)

        // 3. Cloudflare challenge -> hard blocked veto even on US ISP
        var shield = clean
        shield.claudeHTTPStatus = 403
        shield.cfChallenged = true
        let shieldSnap = ClaudeReadyEvaluator.evaluate(input: shield, history: [baseline], pinnedBaseline: baseline, now: now)
        precondition(shieldSnap.grade == .blocked, "CF challenge must trigger blocked veto")
        precondition(shieldSnap.checks.first(where: { $0.id == "cfShield" })?.status == .fail)

        // 4. Datacenter VPS (DigitalOcean AS14061) -> Caution
        var vps = clean
        vps.asn = "AS14061"
        vps.orgName = "DigitalOcean, LLC"
        let vpsSnap = ClaudeReadyEvaluator.evaluate(input: vps, history: [], pinnedBaseline: nil, now: now)
        precondition(vpsSnap.ipCategory == .datacenter)
        precondition(vpsSnap.grade == .caution, "Datacenter IP should downgrade to caution")

        // 5. Split-tunnel routing mismatch -> Caution
        var split = clean
        split.generalEgressIP = "198.51.100.77"
        split.generalCountryCode = "JP"
        let splitSnap = ClaudeReadyEvaluator.evaluate(input: split, history: [baseline], pinnedBaseline: baseline, now: now)
        precondition(!splitSnap.routingConsistent)
        precondition(splitSnap.grade == .caution)

        // 5b. Review #11: Missing generalEgressIP must NOT report routingConsistent == true or pass
        var missingGen = clean
        missingGen.generalEgressIP = nil
        let missingGenSnap = ClaudeReadyEvaluator.evaluate(input: missingGen, history: [baseline], pinnedBaseline: baseline, now: now)
        precondition(!missingGenSnap.routingConsistent, "Nil generalEgressIP must not claim routing consistent")
        precondition(missingGenSnap.checks.first(where: { $0.id == "routing" })?.status == .info)

        // 5c. Review #12: Failed check (empty egressIP) must set hasFailedCheck == true & isAvailable == false
        var failedInp = ClaudeReadyProbeInput()
        failedInp.claudeTraceError = "The request timed out."
        let failedSnap = ClaudeReadyEvaluator.evaluate(input: failedInp, history: [], pinnedBaseline: nil, now: now)
        precondition(!failedSnap.isAvailable && failedSnap.hasFailedCheck && failedSnap.grade == .blocked)
        precondition(failedSnap.errorMessage == "The request timed out.")

        // 6. Spamhaus public resolver error code 127.255.255.254 & PBL 127.0.0.11 must be ignored; SBL 127.0.0.2 must hit
        precondition(!ClaudeReadyKnowledgeBase.isValidDNSBLHit(ipAnswer: "127.255.255.254", zone: "zen.spamhaus.org"))
        precondition(!ClaudeReadyKnowledgeBase.isValidDNSBLHit(ipAnswer: "127.255.255.255", zone: "zen.spamhaus.org"))
        precondition(!ClaudeReadyKnowledgeBase.isValidDNSBLHit(ipAnswer: "127.0.0.11", zone: "zen.spamhaus.org"))
        precondition(ClaudeReadyKnowledgeBase.isValidDNSBLHit(ipAnswer: "127.0.0.2", zone: "zen.spamhaus.org"))

        // 7. Reverse IPv4 & IPv6 Cymru host generation + Org parsing & carrier classification
        precondition(ClaudeReadyService.reverseIPv4("73.162.48.109") == "109.48.162.73")
        precondition(ClaudeReadyService.cymruOriginQueryHost(for: "8.8.8.8") == "8.8.8.8.origin.asn.cymru.com")
        precondition(ClaudeReadyService.cymruOriginQueryHost(for: "2001:4860:4860::8888")?.hasSuffix(".origin6.asn.cymru.com") == true)
        let parsedOrg = ClaudeReadyService.parseCymruOrgName(from: "\"58453 | HK | apnic | 2011-11-15 | CMI-INT-HK - China Mobile International Limited, HK\"")
        precondition(parsedOrg == "China Mobile International Limited", "Unexpected parsed org: \(parsedOrg ?? "nil")")
        precondition(ClaudeReadyKnowledgeBase.classifyIP(asn: "AS58453", orgName: parsedOrg, isWarp: false) == .businessOrEdu)
        precondition(ClaudeReadyKnowledgeBase.classifyIP(asn: nil, orgName: nil, isWarp: false) == .unknown)

        // 8. History store persistence (isolated temp file)
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("claude-ready-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let store = ClaudeReadyHistoryStore(fileURL: tempURL)
        _ = store.appendRecord(baseline)
        _ = store.pinBaseline(baseline)
        let loaded = store.load()
        precondition(loaded.records.count == 1 && loaded.pinnedBaseline?.ip == "73.162.48.109")

        // 9. Live 3-language summary rendering
        L10n.apply(.en)
        precondition(cleanSnap.grade.badgeLabel == "Ready")
        precondition(cleanSnap.checks.first(where: { $0.id == "region" })?.shortTitle == "Region")
        L10n.apply(.zhHans)
        precondition(cleanSnap.grade.fullLabel == "环境安全")
        precondition(cleanSnap.checks.first(where: { $0.id == "region" })?.shortTitle == "地区合规")
        L10n.apply(.zhHant)
        precondition(cleanSnap.grade.fullLabel == "環境安全")

        print("ClaudeReadyTests PASSED")
    }
}
