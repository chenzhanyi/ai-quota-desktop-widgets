import Darwin
import Foundation

/// All access is serialized by LocalLogScanner. A non-terminated last line is visible if valid,
/// but its effects are only checkpointed once the writer appends a newline.
struct IncrementalJSONLog<State> {
    private struct Stamp: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: Int64
        let seconds: Int
        let nanos: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }

        var modified: Date {
            Date(timeIntervalSince1970: Double(seconds) + Double(nanos) / 1_000_000_000)
        }
    }

    private struct Entry {
        var stamp: Stamp
        var offset: Int64
        var boundary: Data
        var committed: State
        var preview: State?
        var visible: State { preview ?? committed }
    }

    private var entries: [String: Entry] = [:]

    mutating func retain(_ paths: Set<String>) {
        for path in entries.keys where !paths.contains(path) { entries.removeValue(forKey: path) }
    }

    private func boundary(fd: Int32, size: Int64) -> Data? {
        var result = Data()
        let length = Int(min(256, size))
        guard length > 0 else { return result }
        var bytes = [UInt8](repeating: 0, count: length)
        for offset in [Int64(0), size - Int64(length)] {
            guard pread(fd, &bytes, length, offset) == length else { return nil }
            result.append(contentsOf: bytes)
        }
        return result
    }

    mutating func read(_ path: String, initial: @autoclosure () -> State,
                       canResume: (State) -> Bool = { _ in true }, shouldContinue: () -> Bool = { true },
                       finish: (inout State) -> Void = { _ in },
                       consume: (inout State, [String: Any], Date) -> Void) -> State? {
        guard shouldContinue() else { return nil }
        var info = stat()
        guard stat(path, &info) == 0 else {
            if errno == ENOENT || errno == ENOTDIR { entries.removeValue(forKey: path) }
            return entries[path]?.visible
        }
        let old = entries[path]
        if old?.stamp == Stamp(info) { return old?.visible }
        guard let stream = fopen(path, "rb") else { return old?.visible }
        defer { fclose(stream) }
        let fd = fileno(stream)
        guard fstat(fd, &info) == 0 else { return old?.visible }
        let stamp = Stamp(info)
        var state = initial()
        var offset: Int64 = 0
        if let old, canResume(old.committed), old.stamp.device == stamp.device, old.stamp.inode == stamp.inode,
           stamp.size > old.stamp.size, boundary(fd: fd, size: old.stamp.size) == old.boundary {
            state = old.committed
            offset = old.offset
        }
        guard fseeko(stream, offset, SEEK_SET) == 0 else { return old?.visible }
        var preview: State?
        var buffer: UnsafeMutablePointer<CChar>?
        var capacity = 0
        var lastCheck = offset
        defer { free(buffer) }
        while offset < stamp.size {
            if offset - lastCheck >= 256 * 1024 {
                guard shouldContinue() else { return nil }
                lastCheck = offset
            }
            let count = getline(&buffer, &capacity, stream)
            guard count > 0, let buffer else { return old?.visible }
            let length = min(count, Int(stamp.size - offset))
            let terminated = buffer[length - 1] == 10
            autoreleasepool {
                let data = Data(bytes: buffer, count: length)
                guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
                if terminated {
                    consume(&state, object, stamp.modified)
                } else {
                    var last = state
                    consume(&last, object, stamp.modified)
                    preview = last
                }
            }
            if !terminated { break }
            offset += Int64(length)
        }
        guard shouldContinue(), fstat(fd, &info) == 0, info.st_size >= stamp.size,
              (info.st_size > stamp.size || Stamp(info) == stamp),
              let fence = boundary(fd: fd, size: stamp.size) else { return old?.visible }
        finish(&state)
        if var last = preview {
            finish(&last)
            preview = last
        }
        let entry = Entry(stamp: stamp, offset: offset, boundary: fence, committed: state, preview: preview)
        entries[path] = entry
        return entry.visible
    }
}
