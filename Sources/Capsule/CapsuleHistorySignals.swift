import Foundation
import CoreServices

// A change is only a wake-up signal. No filenames or contents are sent to the UI.
// All lifecycle calls and callbacks run on the main queue.
final class HistorySignals {
    private var stream: FSEventStreamRef?
    var changed: () -> Void = {}

    func start(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        if stream != nil { return true }
        let roots = [".codex/sessions", ".claude/projects", ".dsh/sessions",
                     ".gemini/antigravity/conversations"].map { home.appendingPathComponent($0).path }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        guard let source = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<HistorySignals>.fromOpaque(info).takeUnretainedValue().changed()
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
