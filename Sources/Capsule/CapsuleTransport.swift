import Foundation
import Darwin

/// 任務膠囊執行期設定。正式版沿用建置 12 的通道資料夾，讓既有 Hook 與 MCP 片段可繼續使用；
/// 單一接收器鎖保證不會搶占仍在執行的舊版膠囊。開發驗收版使用獨立通道。
enum CapsuleRuntime {
    static let defaultChannel = "AIQuota-Island"
    static let developmentChannel = "AIQuota-Island-Dev"
    /// 測試可用 AIQUOTA_CAPSULE_CHANNEL 指定另一個資料夾名稱（僅限英數與連字號）。
    static var channel: String {
        if let name = ProcessInfo.processInfo.environment["AIQUOTA_CAPSULE_CHANNEL"],
           (1...48).contains(name.utf8.count),
           name.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 }) {
            return name
        }
        return AppVariant.isDevelopment ? developmentChannel : defaultChannel
    }
    static func socketPath(_ home: URL) -> String {
        home.appendingPathComponent("Library/Caches/\(channel)/events.sock").path
    }
}

// All descriptor state and lifecycle callbacks are confined to the main dispatch queue.
enum LocalSocket {
    static func folder(_ home: URL, create: Bool = false) throws -> String {
        let dir = home.appendingPathComponent("Library/Caches/\(CapsuleRuntime.channel)")
        if create {
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,
                                                    attributes:[.posixPermissions:0o700])
        }
        var s = stat()
        guard lstat(dir.path,&s) == 0, s.st_mode & S_IFMT == S_IFDIR, s.st_uid == getuid(),
              s.st_mode & 0o077 == 0 else { throw Wire.Failure.unavailable }
        return dir.path
    }
    static func create(_ path: String, server: Bool) throws -> Int32 {
        var address = sockaddr_un()
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue:address.sun_path) else { throw Wire.Failure.invalid }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of:&address.sun_path) { $0.copyBytes(from:bytes) }
        let fd = socket(AF_UNIX,SOCK_STREAM,0)
        guard fd >= 0 else { throw Wire.Failure.unavailable }
        let rc = withUnsafePointer(to:&address) { p in
            p.withMemoryRebound(to:sockaddr.self,capacity:1) { addr in
                let size = socklen_t(MemoryLayout<sockaddr_un>.size)
                return server ? bind(fd,addr,size) : connect(fd,addr,size)
            }
        }
        guard rc == 0 else { close(fd); throw Wire.Failure.unavailable }
        return fd
    }

    static func prepare(_ fd: Int32) throws {
        var opt: Int32 = 1
        guard fcntl(fd,F_SETFD,FD_CLOEXEC) == 0, fcntl(fd,F_SETFL,O_NONBLOCK) == 0,
              setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&opt,socklen_t(MemoryLayout.size(ofValue:opt))) == 0 else {
            throw Wire.Failure.unavailable
        }
        opt = 131072
        setsockopt(fd,SOL_SOCKET,SO_SNDBUF,&opt,socklen_t(MemoryLayout.size(ofValue:opt)))
    }
}

final class Listener {
    private var lock: Int32 = -1
    private var source: DispatchSourceRead?
    private var path: String?
    func start(_ home: URL, acceptPeer: @escaping (Peer)->Void) throws {
        guard lock == -1 else { throw Wire.Failure.invalid }
        let dir = try LocalSocket.folder(home,create:true)
        let socketPath = dir+"/events.sock"
        let handle = open(dir+"/instance",O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_EXLOCK | O_NONBLOCK,0o600)
        // Another capsule (for example the standalone build 12) already owns this channel.
        guard handle >= 0 else { throw errno == EWOULDBLOCK || errno == EAGAIN ? Wire.Failure.occupied : Wire.Failure.unavailable }
        lock = handle
        do {
            var s = stat()
            if lstat(socketPath,&s) == 0 {
                guard s.st_mode & S_IFMT == S_IFSOCK, s.st_uid == getuid(), unlink(socketPath) == 0 else {
                    throw Wire.Failure.unavailable
                }
            }
            // Publish only after setting the mode. A process-wide umask would affect other threads.
            let staging = dir + "/." + UUID().uuidString.prefix(8)
            let fd = try LocalSocket.create(staging,server:true)
            defer { if source == nil { close(fd); unlink(staging) } }
            try LocalSocket.prepare(fd)
            guard chmod(staging,0o600) == 0, listen(fd,64) == 0,
                  renamex_np(staging, socketPath, UInt32(RENAME_EXCL)) == 0 else { throw Wire.Failure.unavailable }
            path = socketPath
            let stream = DispatchSource.makeReadSource(fileDescriptor:fd,queue:.main)
            stream.setEventHandler { [weak self] in
                for _ in 0..<16 {
                    guard self?.source?.handle == UInt(fd) else { return }
                    let next = accept(fd,nil,nil)
                    if next < 0 { return }
                    if let peer = try? Peer(next) { acceptPeer(peer) }
                }
            }
            stream.setCancelHandler { close(fd) }
            source = stream
            stream.resume()
        } catch {
            stop()
            throw error
        }
    }
    func stop() {
        source?.cancel()
        source = nil
        if let path { unlink(path); self.path = nil }
        if lock >= 0 { close(lock); lock = -1 }
    }
    deinit { stop() }
}

final class Peer {
    private let fd: Int32
    private let source: DispatchSourceRead
    private var buffer = Data()
    private var deadline: DispatchSourceTimer?
    private(set) var closed = false
    var onLine: (Data,Packet)->Void = { _,_ in }
    var onClose: ()->Void = {}
    var onTimeout: ()->Void = {}

    init(_ fd: Int32) throws {
        var uid: uid_t = 0, gid: gid_t = 0
        do {
            guard getpeereid(fd,&uid,&gid) == 0, uid == getuid() else { throw Wire.Failure.unavailable }
            try LocalSocket.prepare(fd)
        } catch {
            close(fd)
            throw error
        }
        self.fd = fd
        source = DispatchSource.makeReadSource(fileDescriptor:fd,queue:.main)
        source.setEventHandler { [weak self] in self?.readReady() }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    func expire(after seconds: Double) {
        deadline?.cancel()
        let timer = DispatchSource.makeTimerSource(queue:.main)
        timer.setEventHandler { [weak self] in
            guard let self, !self.closed else { return }
            self.onTimeout()
            self.finish()
        }
        timer.schedule(deadline:.now()+max(0,seconds))
        deadline = timer
        timer.resume()
    }

    private func readReady() {
        guard !closed else { return }
        var bytes = [UInt8](repeating:0,count:8192)
        let n = Darwin.read(fd,&bytes,bytes.count)
        if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
        guard n > 0, n + buffer.count <= Wire.limit else { finish(); return }
        buffer.append(bytes,count:n)
        guard let end = buffer.firstIndex(of:10) else { return }
        // One call per connection. Only a later, separate acknowledgement may follow.
        guard end == buffer.endIndex-1 else { finish(); return }
        buffer.removeLast()
        let raw = buffer
        buffer = Data()
        guard let packet = try? Wire.packet(raw) else { finish(); return }
        onLine(raw,packet)
    }

    var awaitingReply: Bool {
        guard !closed, buffer.isEmpty else { return false }
        var byte: UInt8 = 0
        return recv(fd,&byte,1,MSG_PEEK | MSG_DONTWAIT) < 0 && errno == EAGAIN
    }

    func write(_ data: Data) throws {
        guard !closed, data.count < Wire.limit else { throw Wire.Failure.invalid }
        let frame = data + Data([10])
        let sent = frame.withUnsafeBytes { Darwin.write(fd,$0.baseAddress,frame.count) }
        // Never replay a short write. The receiving end will discard the unterminated line.
        guard sent == frame.count else { throw Wire.Failure.unavailable }
    }
    func finish() {
        guard !closed else { return }
        closed = true
        deadline?.cancel()
        source.cancel()
        shutdown(fd,SHUT_RDWR)
        onClose()
        onClose = {}
        onLine = { _,_ in }
        onTimeout = {}
    }
    deinit { deadline?.cancel(); source.cancel() }
}
