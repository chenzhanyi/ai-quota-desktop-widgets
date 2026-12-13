// Compiled only for tests, never included in the signed menu app. No UI or real history roots.
import Foundation

@main struct IslandHarness {
    static func packet(_ item: Delivery) throws -> Packet {
        switch item {
        case .show(let e): return ["event":try JSONSerialization.jsonObject(with:JSONEncoder().encode(e))]
        case .close(let key,let state): return ["receipt":key,"state":state]
        }
    }

    static func main() throws {
        signal(SIGPIPE,SIG_IGN)
        let home = Connect.home.resolvingSymlinksInPath()
        guard ["/private/tmp","/tmp"].contains(home.deletingLastPathComponent().path), home.lastPathComponent.hasPrefix("aq-")
        else { exit(2) }
        switch CommandLine.arguments.last {
        case "reader":
            let reader = HistoryReader(home:home)
            while let command = readLine() {
                try autoreleasepool {
                    let hint = command.hasPrefix("/") ? Set([command]) : nil
                    let events = try reader.poll(changedPaths:hint).map(packet)
                    let summary: Packet = ["events":events,"decoders":reader.cursors,"settling":reader.unsettled,
                                           "pending":reader.pendingCount,"seen":reader.seenCount]
                    try FileHandle.standardOutput.write(contentsOf:Wire.json(summary)+Data([10]))
                }
            }
        case "receiver":
            let hub = LocalService()
            hub.message = { item in try! Connect.write(packet(item)) }
            hub.start(testHome:home)
            guard hub.online else { exit(3) }
            hub.configure(enabled:false,unlocked:true,signals:false)
            try Connect.write(["ready":true])
            DispatchQueue.global().async {
                while let line = readLine(), let packet = try? Wire.packet(Data(line.utf8)) {
                    DispatchQueue.main.sync {
                        switch packet["action"] as? String {
                        case "monitor":
                            hub.configure(enabled:packet["enabled"] as? Bool == true,
                                          unlocked:packet["unlocked"] as? Bool == true,signals:true)
                            if packet["sync"] as? Bool == true { try! Connect.write(["synced":true]) }
                        case "changed": hub.changed()
                        case "resolved":
                            if let key = packet["receipt"] as? String { hub.notify(.close(key,"resolved")) }
                        default: hub.send(packet)
                        }
                    }
                }
                DispatchQueue.main.sync { hub.stop() }
                exit(0)
            }
            dispatchMain()
        default: exit(2)
        }
    }
}
