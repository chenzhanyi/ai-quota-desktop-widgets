import Foundation

private struct Stamp: Equatable {
    let inode: ino_t
    let size: Int
    let seconds: Int
    let nanos: Int

    init?(_ path: String) {
        var s = stat()
        guard lstat(path,&s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_size >= 0 else { return nil }
        inode = s.st_ino
        size = Int(s.st_size)
        seconds = s.st_mtimespec.tv_sec
        nanos = s.st_mtimespec.tv_nsec
    }
}

private struct Snapshot: Equatable {
    let main: Stamp
    let wal: Stamp?
    init?(_ path: String, database: Bool) {
        guard let stamp = Stamp(path) else { return nil }
        main = stamp
        wal = database ? Stamp(path+"-wal") : nil
    }
}

private struct Cursor {
    let stamp: Snapshot
    var offset: Int?
    var fingerprint: String?
    var codexMain: Bool?
}

private struct HistorySource {
    let service: Service
    let root: String
    let depth: Int
    func session(_ path: String, name: String) -> String? {
        switch service {
        case .codex:
            guard name.hasPrefix("rollout-"), name.hasSuffix(".jsonl") else { return nil }
            return String(name.dropLast(6).suffix(36))
        case .claude: return name.hasSuffix(".jsonl") ? String(name.dropLast(6)) : nil
        case .deepseek: return name == "session.v4.jsonl.zstd" ? path.split(separator:"/").last.map(String.init) : nil
        case .grok: return nil  // Grok has no supported local history format.
        case .antigravity: return name.hasSuffix(".db") ? String(name.dropLast(3)) : nil
        }
    }
}

private let antigravityCLI = ".gemini/antigravity-cli/conversations"
private let histories = [
    HistorySource(service:.codex,root:".codex/sessions",depth:3),
    HistorySource(service:.claude,root:".claude/projects",depth:1),
    HistorySource(service:.deepseek,root:".dsh/sessions",depth:2),
    HistorySource(service:.antigravity,root:".gemini/antigravity/conversations",depth:0),
    HistorySource(service:.antigravity,root:antigravityCLI,depth:0)
]

final class HistoryReader {
    private let home: String
    private var index = [String:Cursor]()
    private var waiting = [String:Snapshot]()
    private var decoders = [String:HarnessDecoder]()
    private var order = [String]()
    private var pending = [(id:String,path:String,key:String)]()
    private var seen = Set<String>()
    private var ring = [String]()
    private var oldest = 0
    private var started = false
    private let lock = NSLock()
    private var stopped = false
    private var cancelled: Bool { lock.withLock { stopped } }
    var settling: Bool { !waiting.isEmpty }
    #if ISLAND_TESTING
    var cursors: [String:Int] { decoders.mapValues { ObjectIdentifier($0).hashValue } }
    var unsettled: [String] { Array(waiting.keys) }
    var decoderCount: Int { decoders.count }
    var seenCount: Int { seen.count }
    var pendingCount: Int { pending.count }
    #endif
    init(home: URL) { self.home = home.resolvingSymlinksInPath().path }
    func stop() { lock.withLock { stopped = true } }

    private static func valid(_ id: String) -> Bool {
        (1...128).contains(id.utf8.count) && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    private func remember(_ id: String) -> Bool {
        guard seen.insert(id).inserted else { return false }
        if ring.count == 4096 {
            seen.remove(ring[oldest])
            ring[oldest] = id
            oldest = (oldest+1) % ring.count
        } else { ring.append(id) }
        return true
    }

    private func clear(_ path: String, key: String? = nil, state: String = "cancelled", into out: inout [Delivery]) {
        pending.removeAll { entry in
            guard entry.path == path, key == nil || key == entry.key else { return false }
            out.append(.close(entry.id,state))
            return true
        }
    }

    private func emit(_ row: HistoryRecord, _ provider: Service, _ sid: String, _ path: String, into out: inout [Delivery]) {
        let key: String, questions: [Question]
        let done: Bool
        if case .done = row { done = true } else { done = false }
        switch row {
        case .clear: clear(path,into:&out); return
        case .resolved(let id): clear(path,key:id,state:"resolved",into:&out); return
        case .codexReply(let id,let proof):
            clear(path,key:id,state:"codex-reply-"+proof,into:&out)
            return
        case .codexChildEnd:
            // A nested step must not dismiss a question in the main conversation.
            if index[path]?.codexMain == false { clear(path,into:&out) }
            return
        case .done(let id):
            clear(path,state:"resolved",into:&out)
            guard index[path]?.codexMain != false else { return }
            key = id
            questions = []
        case .ask(let id,let qs): key = id; questions = qs
        case .attention(let id): key = id; questions = []
        }
        guard Self.valid(key) else { return }
        let uid = Wire.digest(provider.rawValue,sid,done ? "done" : "ask",key)
        guard remember(uid) else { return }
        if !done {
            if pending.count == 128 { out.append(.close(pending.removeFirst().id,"cancelled")) }
            pending.append((uid,path,key))
        }
        let detail = questions.isEmpty
            ? "原程式有待處理的請求。請核對原會話與操作內容，再決定如何處理。"
            : "原程式持有這份問卷。請核對會話後，在原程式作答。"
        var event = IslandEvent(id:uid,provider:provider,kind:done ? .done : .notice,source:"唯讀",
                                session:String(Wire.digest(provider.rawValue,sid).prefix(8)),questions:questions,
                                detail:done ? "" : detail)
        // The local ID never becomes an action URL or leaves this process.
        if provider == .codex {
            event.codexThread = UUID(uuidString:sid)
            event.codexDesktopQuestion = !questions.isEmpty && !key.hasPrefix("sync-")
        }
        if [.deepseek,.antigravity].contains(provider), !done, !questions.isEmpty, NativeAnswer.validCall(key) { event.formKey = key }
        out.append(.show(event))
    }

    private func discardDecoder(_ path: String) {
        decoders.removeValue(forKey:path)
        order.removeAll { $0 == path }
    }

    private func update(_ path: String, _ sig: Snapshot, _ provider: Service, _ sid: String, into out: inout [Delivery]) throws {
        let prev = index[path]
        if prev?.stamp == sig { waiting.removeValue(forKey:path); return }
        let replaced = prev.map { $0.stamp.main.inode != sig.main.inode || $0.stamp.main.size > sig.main.size } ?? false
        let first = !started || replaced
        if replaced { clear(path,into:&out) }
        if provider == .antigravity {
            // Let the CLI finish appending tool steps before interpreting a planner response.
            // Large desktop conversations also wait to avoid repeated copies.
            let cli = path.hasPrefix(home + "/" + antigravityCLI + "/")
            let small = sig.main.size + (sig.wal?.size ?? 0) <= 16<<20
            if !first && (cli || !small) && waiting[path] != sig { waiting[path] = sig; return }
            waiting.removeValue(forKey:path)
            let row = try Trajectory.tail(path,session:sid,cli:cli)
            guard Snapshot(path,database:true) == sig else { waiting[path] = sig; return }
            let fingerprint = Wire.sha(try JSONEncoder().encode(row))
            index[path] = Cursor(stamp:sig,fingerprint:fingerprint)
            if !first, let row, fingerprint != prev?.fingerprint {
                // A new tail supersedes a previous WAITING step. A payload refinement on the
                // same step must never close its own reminder or duplicate it.
                switch row {
                case .ask(let id,_), .attention(let id):
                    if pending.contains(where: { $0.path == path && $0.key == id }) { return }
                    clear(path,state:"cleared",into:&out)
                case .resolved:
                    clear(path,state:"resolved",into:&out)
                default: break
                }
                emit(row,provider,sid,path,into:&out)
            }
            return
        }
        let size = sig.main.size
        if first || prev?.stamp.main.size == size {
            discardDecoder(path)
            index[path] = Cursor(stamp:sig,offset:provider == .deepseek ? nil : size)
            return
        }
        let fd = open(path,O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw Wire.Failure.unavailable }
        defer { close(fd) }
        var current = stat()
        guard fstat(fd,&current) == 0, current.st_ino == sig.main.inode,
              current.st_size >= size, current.st_mode & S_IFMT == S_IFREG else { throw Wire.Failure.invalid }
        let result: (Int,[HistoryRecord])
        if provider == .deepseek {
            let decoder = try decoders[path] ?? HarnessDecoder(resume:prev?.offset)
            discardDecoder(path)
            result = try decoder.append(fd,size:size,baseline:prev?.stamp.main.size ?? 0,cancelled:{ self.cancelled })
            if order.count == 4 { decoders.removeValue(forKey:order.removeFirst()) }
            order.append(path)
            decoders[path] = decoder
        } else {
            result = try readPlain(fd,provider,size:size,offset:prev?.offset ?? 0,cancelled:{ self.cancelled })
        }
        var cursor = Cursor(stamp:sig,offset:result.0,codexMain:prev?.codexMain)
        if provider == .codex, cursor.codexMain == nil, !result.1.isEmpty {
            cursor.codexMain = try codexMainThread(fd,size:size)
        }
        index[path] = cursor
        for row in result.1 { emit(row,provider,sid,path,into:&out) }
    }

    // Hints never authorize a read. Match the same roots, depth, session names,
    // type and non-symlink ancestors as the full walk, even for newly created files.
    private func incremental(_ paths: Set<String>) -> [Delivery]? {
        var batch = [String:(HistorySource,String,Snapshot)]()
        for hint in paths.union(waiting.keys) {
            // Foundation abbreviates /private/tmp and /private/var when resolving URLs.
            // FSEvents supplies physical paths. Limit the alias to these system roots.
            var path = hint.hasSuffix(".db-wal") ? String(hint.dropLast(4)) : hint
            if (home.hasPrefix("/tmp/") || home.hasPrefix("/var/")) && path.hasPrefix("/private"+home+"/") {
                path = String(path.dropFirst(8))
            }
            guard let source = histories.first(where: { path.hasPrefix(home+"/"+$0.root+"/") }) else { return nil }
            let parts = path.dropFirst(home.count+1).split(separator:"/",omittingEmptySubsequences:false)
            guard parts.count == source.root.split(separator:"/").count + source.depth + 1,
                  parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  let leaf = parts.last else { return nil }
            var dir = home
            for part in parts.dropLast() {
                dir += "/" + part
                var st = stat()
                guard lstat(dir,&st) == 0, st.st_mode & S_IFMT == S_IFDIR else { return nil }
            }
            guard let sid = source.session(dir,name:String(leaf)), Self.valid(sid) else { continue }
            guard let snap = Snapshot(path,database:source.service == .antigravity) else { return nil }
            batch[path] = (source,sid,snap)
        }
        var events = [Delivery]()
        for (path,(source,sid,snap)) in batch {
            if cancelled { return [] }
            try? update(path,snap,source.service,sid,into:&events)
        }
        return Self.visible(events)
    }

    func poll(changedPaths: Set<String>? = nil) -> [Delivery] {
        if started, let paths = changedPaths, paths.count <= 256,
           let events = incremental(paths) { return events }
        var out = [Delivery]()
        var existing = Set<String>()
        existing.reserveCapacity(index.count)
        func directory(_ path: String) -> Bool {
            var s = stat()
            return lstat(path,&s) == 0 && s.st_mode & S_IFMT == S_IFDIR
        }
        func visit(_ source: HistorySource, _ dir: String, depth: Int) {
            // Stream names, never materialize an entire directory of Foundation URLs.
            let fd = open(dir,O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
            guard fd >= 0 else { return }
            guard let entries = fdopendir(fd) else { close(fd); return }
            defer { closedir(entries) }
            while let entry = readdir(entries) {
                if cancelled { return }
                let type = Int32(entry.pointee.d_type)
                guard type == DT_UNKNOWN || type == (depth > 0 ? DT_DIR : DT_REG) else { continue }
                let length = Int(entry.pointee.d_namlen)
                let name = withUnsafeBytes(of:&entry.pointee.d_name) { String(decoding:$0.prefix(length),as:UTF8.self) }
                guard name != ".", name != ".." else { continue }
                let path = dir+"/"+name
                if depth > 0 {
                    visit(source,path,depth:depth-1)
                    continue
                }
                guard let sig = Snapshot(path,database:source.service == .antigravity) else { continue }
                if let cursor = index[path], cursor.stamp == sig {
                    existing.insert(path)
                    waiting.removeValue(forKey:path)
                    continue
                }
                guard let sid = source.session(dir,name:name), Self.valid(sid) else { continue }
                existing.insert(path)
                // Isolate partial writes or a malformed ledger from all other sessions.
                try? update(path,sig,source.service,sid,into:&out)
            }
        }
        for source in histories {
            var dir = home
            let present = source.root.split(separator:"/").allSatisfy { part in
                dir += "/" + part
                return directory(dir)
            }
            if present { visit(source,dir,depth:source.depth) }
            if cancelled { return [] }
        }
        for path in index.keys where !existing.contains(path) {
            clear(path,into:&out)
            index.removeValue(forKey:path)
            discardDecoder(path)
        }
        for path in waiting.keys where !existing.contains(path) { waiting.removeValue(forKey:path) }
        started = true
        return Self.visible(out)
    }

    private static func visible(_ out: [Delivery]) -> [Delivery] {
        // A question already resolved in the same batch should never flash on screen.
        let closed = Set(out.compactMap { item -> String? in
            if case .close(let id,_) = item { return id }
            return nil
        })
        return out.filter { if case .show(let e) = $0 { return !closed.contains(e.id) }; return true }
    }
}

final class HistoryMonitor {
    private let queue = DispatchQueue(label:"local.aiquota.history",qos:.utility,autoreleaseFrequency:.workItem)
    private var reader: HistoryReader?
    var running: Bool { reader != nil }
    private var timer: DispatchSourceTimer?
    private var deliver: ([Delivery])->Void = { _ in }
    private var settlement: DispatchWorkItem?
    private var busy = false
    private var fullScanDue = false
    private var queued = Set<String>()

    func start(home: URL, signals: Bool, deliver: @escaping ([Delivery])->Void) {
        self.deliver = deliver
        guard reader == nil else { return }
        reader = HistoryReader(home:home)
        let timer = DispatchSource.makeTimerSource(queue:.main)
        self.timer = timer
        timer.setEventHandler { [weak self] in self?.changed() }
        // New events must never postpone the periodic lost-event recovery.
        let interval: DispatchTimeInterval = signals ? .seconds(30) : .seconds(2)
        timer.schedule(deadline:.now()+interval,repeating:interval,leeway:.milliseconds(100))
        timer.resume()
        changed()
    }

    func stop() {
        reader?.stop()
        reader = nil
        timer?.cancel()
        timer = nil
        settlement?.cancel()
        settlement = nil
        fullScanDue = false
        queued.removeAll()
        busy = false
    }

    func changed(paths: Set<String>? = nil) {
        guard let reader else { return }
        if busy {
            if let paths, !fullScanDue, queued.count + paths.count <= 256 { queued.formUnion(paths) }
            else { fullScanDue = true; queued.removeAll() }
            return
        }
        busy = true
        queue.async { [weak self] in
            let rows = reader.poll(changedPaths:paths)
            let settling = reader.settling
            DispatchQueue.main.async { [weak self] in
                guard let self, self.reader === reader else { return }
                self.deliver(rows)
                guard self.reader === reader else { return }
                self.busy = false
                if settling && self.settlement == nil {
                    let check = DispatchWorkItem { [weak self, weak reader] in
                        guard let self, let reader, self.reader === reader else { return }
                        self.settlement = nil
                        // Even an empty hint set visits pending WAL snapshots.
                        if !self.busy { self.changed(paths:[]) }
                        else { self.fullScanDue = true }
                    }
                    self.settlement = check
                    DispatchQueue.main.asyncAfter(deadline:.now()+1,execute:check)
                } else if !settling {
                    self.settlement?.cancel()
                    self.settlement = nil
                }
                if self.fullScanDue || !self.queued.isEmpty {
                    let next = self.fullScanDue ? nil : self.queued
                    self.fullScanDue = false
                    self.queued.removeAll()
                    self.changed(paths:next)
                }
            }
        }
    }
}
