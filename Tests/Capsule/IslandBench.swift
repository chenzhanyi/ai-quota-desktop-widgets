import AppKit
import Foundation
import Darwin

// Offscreen only. Both builds use the same hidden Presenter and render the same question card.
@main struct IslandBench {
    static func usage(_ pid: pid_t) -> rusage_info_v4 {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to:&info) { ptr in
            ptr.withMemoryRebound(to:rusage_info_t?.self,capacity:1) { proc_pid_rusage(pid,RUSAGE_INFO_V4,$0) }
        }
        precondition(result == 0)
        return info
    }
    static func run(_ seconds: Double) {
        let end = Date(timeIntervalSinceNow:seconds)
        while Date() < end { RunLoop.main.run(until:end) }
    }

    @MainActor static func menu(_ home: URL) -> [String:Double] {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let presenter = Presenter()
        let service = LocalService()
        var ready = false
        service.status = { ready = $0 }
        service.start(testHome:home)
        let end = Date(timeIntervalSinceNow:5)
        while !ready && Date()<end { run(0.02) }
        precondition(ready)
        var pids = [getpid()]
        func configure(_ enabled: Bool) {
            #if LEGACY
            precondition(service.send(["action":"monitor","enabled":enabled,"unlocked":true,"signals":true]))
            #else
            service.configure(enabled:enabled,unlocked:true,signals:true)
            #endif
        }
        #if LEGACY
        pids.append(service.worker!.processIdentifier)
        #endif
        var result = ["processes":Double(pids.count)]
        func sample(_ state: String) {
            let values = pids.map(usage)
            result[state+"_footprint"] = Double(values.reduce(0){ $0 + $1.ri_phys_footprint })/1048576
            result[state+"_rss"] = Double(values.reduce(0){ $0 + $1.ri_resident_size })/1048576
        }
        func ticks() -> UInt64 {
            pids.map(usage).reduce(0) { $0 + $1.ri_user_time + $1.ri_system_time }
        }
        configure(false)
        run(0.5)
        sample("off")
        configure(true)
        run(2.5)
        sample("on")
        let before = ticks()
        run(5)
        let delta = ticks()-before
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        result["idle_cpu_ms"] = Double(delta)*Double(tb.numer)/Double(tb.denom)/1e6
        autoreleasepool {
            let card = TaskCard(.sample(.ask))
            let size = Geometry.size(for:.expanded,card:card,available:CGSize(width:900,height:820))
            let view = hosting(card,.expanded,size) { _ in }
            precondition(imageOfView(view) != nil)
        }
        run(0.5)
        sample("warm")
        withExtendedLifetime(presenter) { service.stop() }
        run(0.2)
        return result
    }

    #if !LEGACY
    static func snapshot() -> (Double,Double) {
        var u = rusage()
        getrusage(RUSAGE_SELF,&u)
        let ms = Double(u.ru_utime.tv_sec+u.ru_stime.tv_sec)*1000 + Double(u.ru_utime.tv_usec+u.ru_stime.tv_usec)/1000
        return (ms,Double(u.ru_maxrss)/1048576)
    }
    static func watcher(_ home: URL, mode: String) throws -> [String:Double] {
        let w = HistoryReader(home:home)
        let path = home.appendingPathComponent(mode=="jsonl" ? ".codex/sessions/2026/12/13/rollout-abc.jsonl" :
                                               ".dsh/sessions/empty/id/session.v4.jsonl.zstd").path
        let batch = try Data(contentsOf:home.appendingPathComponent("batch"))
        let block = mode == "jsonl" ? try Data(contentsOf:home.appendingPathComponent("block")) : Data()
        precondition(w.poll().isEmpty)
        var result = [String:Double]()
        let start = snapshot()
        if mode=="scan" {
            for _ in 0..<10 { precondition(w.poll().isEmpty) }
        } else {
            try batch.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
                var offset = 0, n = 0
                while offset < buf.count {
                    let size = Int(UInt32(littleEndian:buf.loadUnaligned(fromByteOffset:offset,as:UInt32.self)))
                    offset += 4
                    precondition(offset+size <= buf.count)
                    let fd = open(path,O_WRONLY | O_APPEND | O_NOFOLLOW)
                    guard fd >= 0 else { throw Wire.Failure.unavailable }
                    if mode=="jsonl" {
                        block.withUnsafeBytes { bytes in
                            for _ in 0..<32 { precondition(write(fd,bytes.baseAddress!,bytes.count) == bytes.count) }
                        }
                    }
                    precondition(write(fd,buf.baseAddress!.advanced(by:offset),size)==size)
                    close(fd)
                    offset += size
                    let events = autoreleasepool { w.poll() }
                    guard events.count == 1, case .show(let e) = events[0], e.kind == .done else { throw Wire.Failure.invalid }
                    n += 1
                    if mode=="stress" && [256,4096,8192].contains(n) { result["peak_\(n)"] = snapshot().1 }
                }
                precondition(n == (mode=="stress" ? 8192 : (mode=="dsh" ? 16 : 1)))
            }
            precondition(w.poll().isEmpty)
        }
        let end = snapshot()
        result["cpu_ms"] = end.0-start.0
        result["peak_mib"] = end.1
        return result
    }
    #endif

    @MainActor static func main() throws {
        let home = URL(fileURLWithPath:ProcessInfo.processInfo.environment["HOME"]!).resolvingSymlinksInPath()
        precondition(["/tmp","/private/tmp"].contains(home.deletingLastPathComponent().path) && home.lastPathComponent.hasPrefix("aq-"))
        let mode = CommandLine.arguments[1]
        let result: [String:Double]
        #if LEGACY
        result = menu(home)
        #else
        if mode == "menu" { result = menu(home) }
        else { result = try watcher(home,mode:mode) }
        #endif
        print(String(decoding:try JSONSerialization.data(withJSONObject:result),as:UTF8.self))
    }
}
