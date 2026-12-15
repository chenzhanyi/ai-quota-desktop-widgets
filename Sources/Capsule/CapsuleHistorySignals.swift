import Foundation
import CoreServices

// Paths are local hints for the history reader. No filenames or contents reach the UI.
// A dropped or ambiguous batch must widen to a full reconciliation.
// All lifecycle calls and callbacks run on the main queue.
final class HistorySignals {
    private var stream: FSEventStreamRef?
    var changed: (Set<String>?) -> Void = { _ in }

    private func receive(_ count: Int, _ raw: UnsafeMutableRawPointer,
                         _ flags: UnsafePointer<FSEventStreamEventFlags>) {
        guard count > 0, count <= 256 else { changed(nil); return }
        let paths = raw.assumingMemoryBound(to: UnsafePointer<CChar>?.self)
        // FileEvents without UseCFTypes supplies a transient char **.
        let rescan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs |
            kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped |
            kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagRootChanged |
            kFSEventStreamEventFlagItemIsDir | kFSEventStreamEventFlagItemIsSymlink |
            kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemRemoved |
            kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount)
        var hints = Set<String>()
        for i in 0..<count {
            guard flags[i] & rescan == 0, let pointer = paths[i],
                  let path = String(validatingUTF8:pointer) else { changed(nil); return }
            hints.insert(path)
        }
        changed(hints)
    }

    func start(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        if stream != nil { return true }
        let roots = [".codex/sessions", ".claude/projects", ".dsh/sessions",
                     ".gemini/antigravity/conversations", ".gemini/antigravity-cli/conversations"]
            .map { home.appendingPathComponent($0).path }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        guard let source = FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
            guard let info else { return }
            Unmanaged<HistorySignals>.fromOpaque(info).takeUnretainedValue().receive(count, paths, flags)
        }, &context, roots as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.8, flags)
        else { return false }

        FSEventStreamSetDispatchQueue(source, .main)
        guard FSEventStreamStart(source) else {
            FSEventStreamInvalidate(source)
            FSEventStreamRelease(source)
            return false
        }
        stream = source
        return true
    }
    func stop() {
        if let source = stream {
            FSEventStreamStop(source)
            FSEventStreamInvalidate(source)
            FSEventStreamRelease(source)
            stream = nil
        }
    }
    deinit { stop() }
}
