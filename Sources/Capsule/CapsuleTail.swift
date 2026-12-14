import Foundation
import CZstd

private let chunkSize = 64 << 10
private let lineLimit = 2 << 20

private final class Lines {
    let provider: Service
    var position = 0
    var discard = false
    var resume = 0
    var baseline = false
    var records = [HistoryRecord]()
    private var partial = Data()
    var committed: Int { position - partial.count }

    init(_ provider: Service) { self.provider = provider }

    private func record(_ p: UnsafeRawPointer, length: Int) {
        // Search for the distinguishing byte first. Most rows are unrelated;
        // they never need to become a Data object or pass through a JSON parser.
        func contains(_ marker: StaticString, at offset: Int) -> Bool {
            let n = marker.utf8CodeUnitCount
            let byte = Int32(marker.utf8Start[offset])
            var start = 0
            while start <= length-n {
                guard let hit = memchr(p+start+offset,byte,length-n-start+1) else { return false }
                let pos = UnsafeRawPointer(hit)-p-offset
                if memcmp(p+pos,marker.utf8Start,n) == 0 { return true }
                start = pos+1
            }
            return false
        }
        let candidate: Bool
        switch provider {
        case .codex: candidate = contains("task_complete",at:4) || contains("turn_aborted",at:4) || contains("request_user_input",at:7) || contains("function_call_output",at:13)
        case .claude: candidate = contains("end_turn",at:3) || contains("AskUserQuestion",at:7) || contains("tool_result",at:4)
        case .deepseek: candidate = contains("turn/end",at:4) || contains("tool/call",at:4) || contains("tool/result",at:4) || contains("approval/",at:8)
        case .antigravity, .grok: return
        }
        guard candidate else { return }
        autoreleasepool { records.append(contentsOf:HistoryRecord.parse(Data(bytes:p,count:length),provider:provider)) }
    }

    func consume(_ block: UnsafeRawBufferPointer) {
        guard let base = block.baseAddress else { return }
        var start = baseline ? block.count : min(block.count, max(0,resume-position))
        position += block.count
        if start > 0 { discard = block[start-1] != 10 }
        while start < block.count {
            let line = base.advanced(by:start)
            let lf = memchr(line,10,block.count-start)
            let count = lf.map { UnsafeRawPointer($0) - line } ?? (block.count-start)
            if partial.count + count > lineLimit {
                discard = true
                partial = Data()
            }
            if !discard {
                if lf != nil && partial.isEmpty { record(line,length:count) }
                else {
                    partial.append(line.assumingMemoryBound(to:UInt8.self),count:count)
                    if lf != nil {
                        partial.withUnsafeBytes { if let p = $0.baseAddress { record(p,length:$0.count) } }
                        partial = Data()
                    }
                }
            }
            if lf == nil { break }
            discard = false
            start += count+1
        }
    }
}

// A child can inherit the parent's session_meta and completed turns. Only its own
// first row identifies the rollout, even if monitoring began halfway through it.
func codexMainThread(_ fd: Int32, size: Int) throws -> Bool {
    var header = Data()
    let limit = min(size,lineLimit+1)
    while header.count < limit {
        var block = Data(count:min(chunkSize,limit-header.count))
        let n = block.withUnsafeMutableBytes { pread(fd,$0.baseAddress,$0.count,off_t(header.count)) }
        if n < 0 && errno == EINTR { continue }
        guard n > 0 else { throw Wire.Failure.invalid }
        let bytes = block.prefix(n)
        if let end = bytes.firstIndex(of:10) {
            header.append(bytes[..<end])
            guard let row = try? JSONSerialization.jsonObject(with:header) as? Packet else { return false }
            guard row["type"] as? String == "session_meta" else { return true } // Older, headerless rollouts.
            guard let meta = row["payload"] as? Packet else { return false }
            return CodexCompletion.isMainThread(meta)
        }
        header.append(bytes)
    }
    return false
}

private func feed(_ fd: Int32, count: Int, cancelled: ()->Bool,
                  consume: (UnsafeRawBufferPointer)throws->Void) throws {
    guard count >= 0 else { throw Wire.Failure.invalid }
    let block = UnsafeMutableRawBufferPointer.allocate(byteCount:chunkSize,alignment:16)
    defer { block.deallocate() }
    var remaining = count
    while remaining > 0 {
        guard !cancelled() else { throw Wire.Failure.unavailable }
        let n = read(fd,block.baseAddress,min(block.count,remaining))
        if n < 0 && errno == EINTR { continue }
        guard n > 0 else { throw Wire.Failure.invalid }
        try consume(UnsafeRawBufferPointer(start:block.baseAddress,count:n))
        remaining -= n
    }
}

func readPlain(_ fd: Int32, _ provider: Service, size: Int, offset: Int,
               cancelled: ()->Bool) throws -> (Int,[HistoryRecord]) {
    let lines = Lines(provider)
    lines.position = offset
    if offset > 0 {
        var previous: UInt8 = 0
        guard lseek(fd,off_t(offset-1),SEEK_SET) != -1, read(fd,&previous,1) == 1 else { throw Wire.Failure.invalid }
        lines.discard = previous != 10
    }
    try feed(fd,count:size-offset,cancelled:cancelled,consume:lines.consume)
    return (lines.committed,lines.records)
}

// The decoder retains only its bounded window and one partial row. File descriptors are per scan.
final class HarnessDecoder {
    private let lines = Lines(.deepseek)
    private let stream: OpaquePointer
    private var compressed = 0

    init(resume: Int?) throws {
        guard let d = ZSTD_createDStream() else { throw Wire.Failure.unavailable }
        guard ZSTD_isError(ZSTD_DCtx_setParameter(d,ZSTD_d_windowLogMax,23)) == 0 else {
            ZSTD_freeDStream(d)
            throw Wire.Failure.invalid
        }
        stream = d
        lines.resume = resume ?? 0
        lines.baseline = resume == nil
    }
    deinit { ZSTD_freeDStream(stream) }

    func append(_ fd: Int32, size: Int, baseline: Int, cancelled: ()->Bool) throws -> (Int,[HistoryRecord]) {
        let output = UnsafeMutableRawBufferPointer.allocate(byteCount:chunkSize,alignment:16)
        defer { output.deallocate() }
        func decode(_ block: UnsafeRawBufferPointer) throws {
            var input = ZSTD_inBuffer(src:block.baseAddress,size:block.count,pos:0)
            while true {
                guard !cancelled() else { throw Wire.Failure.unavailable }
                var out = ZSTD_outBuffer(dst:output.baseAddress,size:output.count,pos:0)
                let before = input.pos
                let rc = ZSTD_decompressStream(stream,&out,&input)
                guard ZSTD_isError(rc) == 0 else { throw Wire.Failure.invalid }
                if out.pos > 0 { lines.consume(UnsafeRawBufferPointer(start:output.baseAddress,count:out.pos)) }
                if input.pos == input.size && (rc == 0 || out.pos < out.size) { break }
                guard before != input.pos || out.pos > 0 else { throw Wire.Failure.invalid }
            }
        }
        guard lseek(fd,off_t(compressed),SEEK_SET) != -1 else { throw Wire.Failure.invalid }
        if lines.baseline {
            try feed(fd,count:baseline,cancelled:cancelled,consume:decode)
            compressed = baseline
            lines.baseline = false
        }
        try feed(fd,count:size-compressed,cancelled:cancelled,consume:decode)
        compressed = size
        let rows = lines.records
        lines.records = []
        return (lines.committed,rows)
    }
}
