import Foundation

private final class Session {
    let peer: Peer
    let ticket = Wire.id()
    var request: OwnerRequest?
    var token = ""
    var awaitingAck = false
    var deferred = false
    var state = "cancelled"
    init(_ peer: Peer) { self.peer = peer }
}

// Listener and user decisions run on the same queue. Only the file reader runs off-main.
final class LocalService {
    private let listener = Listener()
    private let monitor = HistoryMonitor()
    private var home = FileManager.default.homeDirectoryForCurrentUser
    private var clients = [String:Session]()
    private var claimed = [String:Double]()
    private var nextPrune = 0.0
    private var hooks = [String:String]()
    private var notices = Set<String>()
    private var recent = [String:(Double,String)]()
    private var acceptingRequests = false
    private(set) var online = false
    /// 上次啟動失敗是否因為通道已被另一個膠囊持有。
    private(set) var occupied = false
    var available: ()->Bool = { true }
    var historyAvailable: ()->Bool = { true }
    var message: (Delivery)->Void = { _ in }
    var status: (Bool)->Void = { _ in }

    func start(testHome: URL? = nil) {
        guard !online else { return }
        if let testHome { home = testHome.resolvingSymlinksInPath() }
        do {
            try listener.start(home) { [weak self] peer in self?.opened(peer) }
            online = true
            occupied = false
        } catch {
            online = false
            occupied = (error as? Wire.Failure) == .occupied
        }
        status(online)
    }

    func configure(enabled: Bool, unlocked: Bool, signals: Bool, allowLockedReplies: Bool = false) {
        acceptingRequests = online && (unlocked || allowLockedReplies)
        // A paired phone can receive file-backed questions without opening the reply socket.
        if online && enabled {
            monitor.start(home:home,signals:signals) { [weak self] events in
                guard let self, self.historyAvailable() else { return }
                for event in events { self.notify(event) }
            }
        } else {
            monitor.stop()
            let old = notices
            notices.removeAll()
            for id in old { message(.close(id,"cancelled")) }
        }
    }

    func changed(paths: Set<String>? = nil) { monitor.changed(paths:paths) }

    func stop() {
        online = false
        configure(enabled:false,unlocked:false,signals:false)
        listener.stop()
        for entry in Array(clients.values) { entry.peer.finish() }
    }

    private func claim(_ req: OwnerRequest) throws {
        let now = Wire.now
        if now >= nextPrune {
            claimed = claimed.filter { $0.value > now }
            nextPrune = now + 5
        }
        guard let expires = req.event.expires, expires > now,
              claimed[req.claim,default:0] <= now, claimed.count < 4096 else { throw Wire.Failure.invalid }
        claimed[req.claim] = expires
    }

    func notify(_ item: Delivery) {
        switch item {
        case .show(let e) where e.kind == .done:
            // Stop can precede the final record. Acknowledge the hook in receive(),
            // but let the rollout decide whether this Codex turn actually finished.
            if monitor.running && e.provider == .codex && e.source == "Hook" { return }
            let key = e.provider.rawValue + "/" + e.session
            let now = ProcessInfo.processInfo.systemUptime
            if let (last,source) = recent[key], source != e.source && now-last < 5 { return }
            if recent.count >= 512, let oldest = recent.min(by: { $0.value.0 < $1.value.0 }) {
                recent.removeValue(forKey:oldest.key)
            }
            recent[key] = (now,e.source)
        case .show(let e) where e.kind == .notice:
            guard hooks[e.id] == nil else { return }
            notices.insert(e.id)
        case .close(let id,_):
            notices.remove(id)
            if let ticket = hooks.removeValue(forKey:id) { clients[ticket]?.peer.finish() }
        default: break
        }
        message(item)
    }

    private func opened(_ peer: Peer) {
        guard clients.count < 64, acceptingRequests, available() else { peer.finish(); return }
        let s = Session(peer)
        clients[s.ticket] = s
        peer.onClose = { [weak self, weak s] in
            guard let self, let s else { return }
            self.clients.removeValue(forKey:s.ticket)
            if let link = s.request?.watchID, self.hooks[link] == s.ticket { self.hooks.removeValue(forKey:link) }
            if s.request?.event.isInteractive == true { self.message(.close(s.ticket,s.state)) }
        }
        peer.onTimeout = { [weak s] in
            if let s, !s.awaitingAck { s.state = "expired" }
        }
        peer.onLine = { [weak self, weak s] raw, data in
            guard let self, let s else { return }
            do { try self.receive(s,raw,data) }
            catch { s.peer.finish() }
        }
        peer.expire(after:3)
    }

    private func receive(_ s: Session, _ raw: Data, _ data: Packet) throws {
        if let req = s.request {
            if s.awaitingAck, data.count == 1, data["ack"] as? String == s.token, !req.event.expired {
                s.state = s.deferred ? "deferred" : "accepted"
            }
            s.peer.finish()
            return
        }
        guard acceptingRequests, available() else { throw Wire.Failure.unavailable }
        let req = try OwnerRequest(data,ticket:s.ticket)
        try claim(req)
        if let link = req.watchID {
            guard hooks[link] == nil else { throw Wire.Failure.invalid }
            hooks[link] = s.ticket
            if notices.remove(link) != nil { message(.close(link,"cancelled")) }
        }
        s.token = Wire.token(raw)
        s.request = req
        s.peer.expire(after:(req.event.expires ?? 0)-Wire.now)
        notify(.show(req.event))
        if req.event.kind == .done {
            try s.peer.write(Wire.json(["digest":s.token,"action":"received"]))
            s.peer.finish()
        }
    }

    @discardableResult func send(_ input: Packet) -> Bool {
        guard let id = input["id"] as? String, let s = clients[id], let req = s.request,
              req.event.isInteractive, !s.awaitingAck else { return false }
        var reply = input
        reply.removeValue(forKey:"id")
        do {
            try req.validate(reply)
            reply["digest"] = s.token
            let data = try Wire.json(reply)
            guard acceptingRequests, available(), !req.event.expired, s.peer.awaitingReply,
                  req.watchID.map({ hooks[$0] == id }) ?? true else { throw Wire.Failure.unavailable }
            s.deferred = reply["action"] as? String == "defer"
            s.awaitingAck = true
            s.state = "uncertain"
            try s.peer.write(data)
            s.peer.expire(after:min(15,(req.event.expires ?? 0)-Wire.now))
            return true
        } catch {
            s.peer.finish()
            return false
        }
    }

    static func check() -> Bool {
        let home = URL(fileURLWithPath:"/tmp/aq-"+Wire.id().prefix(12))
        let fm = FileManager.default
        do { try fm.createDirectory(at:home,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700]) }
        catch { return false }
        defer { try? fm.removeItem(at:home) }
        let probe = LocalService()
        probe.start(testHome:home)
        guard probe.online else { return false }
        probe.configure(enabled:false,unlocked:true,signals:false)
        var received = false, confirmed = false
        probe.message = { if case .show(let event) = $0 { received = event.kind == .done } }
        let request: Packet = ["kind":"done","source":"MCP","provider":"codex","device":"test",
                               "thread":"test","turn":"1","item":"done","request":"a","expires":Int(Wire.now)+10]
        let peer = try? OwnerConnection(request,home:home) { reply in
            confirmed = reply["action"] as? String == "received"
            return confirmed
        }
        let limit = Date(timeIntervalSinceNow:3)
        while peer != nil && !confirmed && Date() < limit { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.02)) }
        withExtendedLifetime(peer) { probe.stop() }
        return received && confirmed && !fm.fileExists(atPath:CapsuleRuntime.socketPath(home))
    }
}
