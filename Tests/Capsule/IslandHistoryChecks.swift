import Foundation

// Exercise the actual macOS change source against temporary fixtures, without a GUI.
@main struct HistoryChecks {
    static func main() throws {
        let fm=FileManager.default
        let root=fm.temporaryDirectory.appendingPathComponent("aq-logs-"+UUID().uuidString).resolvingSymlinksInPath()
        let folders=[".codex/sessions/2026/12/13", ".claude/projects/demo", ".dsh/sessions/test/id",
                     ".gemini/antigravity/conversations"].map { root.appendingPathComponent($0) }
        for folder in folders { try fm.createDirectory(at:folder,withIntermediateDirectories:true) }
        defer { try? fm.removeItem(at:root) }
        let watcher=HistorySignals()
        var count=0
        watcher.changed={ count+=1 }
        precondition(watcher.start(home:root))
        for (i,dir) in folders.enumerated() {
            let before=count
            try Data("sample".utf8).write(to:dir.appendingPathComponent("new"))
            let end=Date(timeIntervalSinceNow:4)
            while count==before && Date()<end { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05)) }
            guard count>before else { print("FAIL event",i); exit(1) }
            print("PASS local change source",i+1)
        }
        let before=count
        watcher.stop()
        try Data("after stop".utf8).write(to:folders[0].appendingPathComponent("new"))
        RunLoop.main.run(until:Date(timeIntervalSinceNow:1.25))
        precondition(count==before)
        print("PASS no notifications after stop")
    }
}
