import Foundation
import CryptoKit
import Darwin

/// The only mutable client paths are the relative, fixed names in CapsuleClient.
/// Reading status never creates files, runs a client, requests AX or changes trust.
struct CapsuleSetup: Sendable {
    typealias Failure = CapsuleConfigPatch.Failure
    enum Status: String, Codable, Sendable { case available, installed, existing, native, conflict, recovery }
    struct Row: Identifiable, Equatable, Sendable {
        let client: CapsuleClient
        let status: Status
        let reason: Failure?
        let revision: String
        var id: CapsuleClient { client }
        var canUndo: Bool { status == .installed || status == .recovery }
        init(_ client: CapsuleClient, _ status: Status, _ reason: Failure? = nil, revision: String = "") {
            self.client = client
            self.status = status
            self.reason = reason
            self.revision = revision
        }
    }
    private struct Cut: Codable { let offset: Int, count: Int, emptyList: Bool }
    private struct Record: Codable {
        let before: String?
        let after: String
        let cuts: [Cut]

        func restore(_ bytes: Data?) throws -> Data? {
            if bytes.map(digest) == before { return bytes } // interrupted before this write
            guard var old = bytes, digest(old) == after else { throw Failure.changed }
            for cut in cuts {
                guard cut.offset >= 0, cut.count > 0, cut.count <= old.count, cut.offset <= old.count - cut.count
                else { throw Failure.interrupted }
                old.replaceSubrange(cut.offset..<(cut.offset + cut.count),with:cut.emptyList ? Data("[]".utf8) : Data())
            }
            if let before {
                guard digest(old) == before else { throw Failure.interrupted }
                return old
            }
            guard old.isEmpty else { throw Failure.interrupted }
            return nil
        }
    }
    private struct Change {
        let file: String, from: Data?, to: Data?
    }
    private struct Plan {
        let row: Row, changes: [Change]
    }
    let home: URL
    let executable: String
    private let custom: Set<CapsuleClient>
    private static let directory = "Library/Application Support/AIQuota/capsule-setup"
    private static let limit = 2 * 1024 * 1024

    init(home: URL, executable: String, environment: [String:String] = [:]) {
        self.home = home.standardizedFileURL
        self.executable = executable
        var custom = Set<CapsuleClient>()
        let variables: [CapsuleClient:String] = [.codex:"CODEX_HOME",.claude:"CLAUDE_CONFIG_DIR",.deepseek:"DSH_HOME"]
        for (client,key) in variables {
            if let value = environment[key], !value.isEmpty, let config = client.files.first,
               URL(fileURLWithPath:value).standardizedFileURL.path != home.appendingPathComponent(config).deletingLastPathComponent().standardizedFileURL.path {
                custom.insert(client)
            }
        }
        self.custom = custom
    }

    static var current: Self {
        Self(home:FileManager.default.homeDirectoryForCurrentUser,
             executable:Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? "",
             environment:ProcessInfo.processInfo.environment)
    }

    func inspect(_ client: CapsuleClient) -> Row {
        do { return try plan(client).row }
        catch { return Row(client,.conflict,error as? Failure ?? .format) }
    }

    /// One transaction per platform. Never take a path or command from a receipt.
    func apply(_ preview: Row, undo: Bool) throws -> Row {
        guard !AppVariant.isDevelopment, !preview.client.files.isEmpty else { throw Failure.unavailable }
        let directory = try parent(of:Self.directory + "/lock",create:true)
        guard let directory else { throw Failure.write }
        let lock = open(directory.path,O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
        guard lock >= 0 else { throw Failure.protectedFile }
        defer { close(lock) }
        guard flock(lock,LOCK_EX | LOCK_NB) == 0 else { throw Failure.busy }
        let current = try plan(preview.client)
        guard current.row == preview else { throw Failure.changed }
        if !undo && (preview.status == .installed || preview.status == .existing) { return preview }
        guard undo ? preview.canUndo : preview.status == .available else { throw Failure.conflict }
        var completed = [Change]()
        do {
            for change in current.changes {
                try replace(change)
                completed.append(change)
            }
            let updated = try plan(preview.client).row
            guard undo ? !updated.canUndo : updated.status == .installed else { throw Failure.interrupted }
            return updated
        } catch {
            for change in completed.reversed() {
                // If an external writer changed a file, retain the recovery record.
                do { try replace(Change(file:change.file,from:change.to,to:change.from)) }
                catch { throw Failure.interrupted }
            }
            throw error
        }
    }

    private func plan(_ client: CapsuleClient) throws -> Plan {
        guard client != .grok else { return Plan(row:Row(client,.native),changes:[]) }
        guard !custom.contains(client), executable.first == "/",
              executable.rangeOfCharacter(from:.controlCharacters) == nil else { throw Failure.unavailable }
        let patch = CapsuleConfigPatch(fragments:CapsuleFragments(executable:executable),client:client)
        let receipt = Self.directory + "/" + client.rawValue + ".json"
        let previous = try read(receipt)
        var versions = [previous.map(digest) ?? "-"]
        var records = [String:Record]()
        var changes = [Change]()
        if let previous {
            guard let loaded = try? JSONDecoder().decode([String:Record].self,from:previous),
                  !loaded.isEmpty, Set(loaded.keys).isSubset(of:client.files) else { throw Failure.interrupted }
            records = loaded
        }
        var recovered = false, modified = false
        for file in client.files {
            let old = try read(file)
            versions.append(old.map(digest) ?? "-")
            if let record = records[file] {
                if old.map(digest) != record.after && old.map(digest) != record.before {
                    // Preserve unrelated edits, e.g. Codex updating a trust digest.
                    guard try patch.plan(file,old).isEmpty else { throw Failure.changed }
                    modified = true
                    continue
                }
                let restored = try record.restore(old)
                if restored != old {
                    changes.append(Change(file:file,from:old,to:restored))
                    // An app may have been moved after installation. Keep undo available,
                    // but never present a stale executable path as a working connection.
                    if (try? patch.plan(file,old).isEmpty) != true { recovered = true }
                } else { recovered = true }
                continue
            }
            let insertions = try patch.plan(file,old).sorted { $0.offset < $1.offset }
            if insertions.isEmpty { continue }
            if previous != nil { recovered = true; continue }
            var bytes = old ?? Data()
            for item in insertions.reversed() {
                let end = item.offset + (item.replacesEmptyList ? 2 : 0)
                bytes.replaceSubrange(item.offset..<end,with:item.data)
            }
            guard bytes.count <= Self.limit, try patch.plan(file,bytes).isEmpty else { throw Failure.format }
            let cuts = insertions.map { Cut(offset:$0.offset,count:$0.data.count,emptyList:$0.replacesEmptyList) }
            records[file] = Record(before:old.map(digest),after:digest(bytes),cuts:cuts)
            changes.append(Change(file:file,from:old,to:bytes))
        }
        let revision = digest(Data(versions.joined(separator:"/").utf8))
        if let previous {
            if modified { return Plan(row:Row(client,.existing,.changed,revision:revision),changes:[]) }
            changes.append(Change(file:receipt,from:previous,to:nil))
            return Plan(row:Row(client,recovered ? .recovery : .installed,nil,revision:revision),changes:changes)
        }
        if changes.isEmpty { return Plan(row:Row(client,.existing),changes:[]) }
        changes.insert(Change(file:receipt,from:nil,to:try JSONEncoder().encode(records)),at:0)
        return Plan(row:Row(client,.available,nil,revision:revision),changes:changes)
    }

    private func parent(of relative: String, create: Bool) throws -> URL? {
        var url = home
        for component in relative.split(separator:"/").dropLast() {
            url.appendPathComponent(String(component),isDirectory:true)
            var st = stat()
            if lstat(url.path,&st) != 0 {
                guard errno == ENOENT else { throw Failure.protectedFile }
                if !create { return nil }
                guard mkdir(url.path,0o700) == 0 || errno == EEXIST,
                      lstat(url.path,&st) == 0 else { throw Failure.write }
            }
            guard (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == getuid(), st.st_mode & 0o002 == 0 else {
                throw Failure.protectedFile
            }
        }
        return url
    }

    private func read(_ file: String) throws -> Data? {
        guard try parent(of:file,create:false) != nil else { return nil }
        let path = home.appendingPathComponent(file).path
        let fd = open(path,O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT { return nil }
            throw Failure.protectedFile
        }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd,&st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1,
              st.st_uid == getuid(), st.st_mode & 0o200 != 0, st.st_size <= Self.limit else { throw Failure.protectedFile }
        let bytes = try FileHandle(fileDescriptor:fd,closeOnDealloc:false).read(upToCount:Self.limit+1) ?? Data()
        guard bytes.count == st.st_size else { throw Failure.changed }
        return bytes
    }

    private func replace(_ change: Change) throws {
        guard let folder = try parent(of:change.file,create:true) else { throw Failure.write }
        let url = home.appendingPathComponent(change.file)
        if let next = change.to {
            let temp = folder.appendingPathComponent(".aiquota-" + UUID().uuidString)
            let fd = open(temp.path,O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,0o600)
            guard fd >= 0 else { throw Failure.write }
            var removeTemp = true
            defer { close(fd); if removeTemp { unlink(temp.path) } }
            let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:false)
            try handle.write(contentsOf:next)
            try handle.synchronize()
            guard try read(change.file) == change.from else { throw Failure.changed }
            let flags = change.from == nil ? UInt32(RENAME_EXCL) : UInt32(RENAME_SWAP)
            guard renamex_np(temp.path,url.path,flags) == 0 else { throw Failure.write }
            if let old = change.from {
                let swapped = change.file.split(separator:"/").dropLast().joined(separator:"/") + "/" + temp.lastPathComponent
                guard (try? read(swapped)) == old else {
                    if renamex_np(temp.path,url.path,UInt32(RENAME_SWAP)) != 0 {
                        removeTemp = false
                        throw Failure.interrupted
                    }
                    throw Failure.changed
                }
            }
        } else {
            guard try read(change.file) == change.from else { throw Failure.changed }
            // Move first, then verify the exact content we are about to remove.
            let temp = folder.appendingPathComponent(".aiquota-" + UUID().uuidString)
            guard renamex_np(url.path,temp.path,UInt32(RENAME_EXCL)) == 0 else { throw Failure.write }
            let moved = change.file.split(separator:"/").dropLast().joined(separator:"/") + "/" + temp.lastPathComponent
            guard (try? read(moved)) == change.from, unlink(temp.path) == 0 else {
                guard renamex_np(temp.path,url.path,UInt32(RENAME_EXCL)) == 0 else { throw Failure.interrupted }
                throw Failure.changed
            }
        }
    }
}

private func digest(_ data: Data) -> String {
    SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
}
