import Darwin
import Foundation
import os

/// 零死鎖子程序執行器：啟動前即並行消費 stdout / stderr，限制緩衝上限並於逾時時強制回收（解決大輸出管線阻塞）
enum SubprocessRunner {
    struct Output {
        var stdout: String
        var stderr: String
        var status: Int32
        var timedOut: Bool
    }

    private final class Capture: Sendable {
        private struct Buffer {
            var data = Data()
            var closed = false
        }

        private let buffer = OSAllocatedUnfairLock(initialState: Buffer())

        func listen(to handle: FileHandle, limit: Int, group: DispatchGroup) {
            group.enter()
            handle.readabilityHandler = { [self] handle in
                let chunk = handle.availableData
                let finished = buffer.withLock { state in
                    if chunk.isEmpty {
                        guard !state.closed else { return false }
                        state.closed = true
                        return true
                    }
                    let remaining = max(0, limit - state.data.count)
                    state.data.append(chunk.prefix(remaining))
                    return false
                }
                if finished {
                    handle.readabilityHandler = nil
                    group.leave()
                }
            }
        }

        var string: String { buffer.withLock { String(data: $0.data, encoding: .utf8) ?? "" } }
    }

    static func run(
        executable: String,
        args: [String],
        cwd: String? = nil,
        environment: [String: String]? = nil,
        timeout: Double = 15,
        captureStderr: Bool = true,
        maxBytes: Int = 512 * 1024
    ) -> Output {
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            return Output(stdout: "", stderr: "Executable not found: \(executable)", status: -1, timedOut: false)
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        if let cwd {
            proc.currentDirectoryURL = URL(fileURLWithPath: cwd)
        }
        if let environment {
            proc.environment = environment
        }
        proc.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        proc.standardOutput = outPipe

        let errPipe: Pipe? = captureStderr ? Pipe() : nil
        if let errPipe {
            proc.standardError = errPipe
        } else {
            proc.standardError = FileHandle.nullDevice
        }

        let pipeGroup = DispatchGroup()
        let stdout = Capture()
        let stderr = Capture()
        let outHandle = outPipe.fileHandleForReading
        let errHandle = errPipe?.fileHandleForReading
        stdout.listen(to: outHandle, limit: maxBytes, group: pipeGroup)
        if let errHandle { stderr.listen(to: errHandle, limit: maxBytes, group: pipeGroup) }

        let sema = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in
            sema.signal()
        }

        let deadline = Date().addingTimeInterval(max(0.2, timeout))
        do {
            try proc.run()
        } catch {
            outHandle.readabilityHandler = nil
            errHandle?.readabilityHandler = nil
            return Output(stdout: "", stderr: error.localizedDescription, status: -1, timedOut: false)
        }

        let remainingForProc = max(0.05, deadline.timeIntervalSinceNow)
        let waitResult = sema.wait(timeout: .now() + remainingForProc)
        var timedOut = false
        if waitResult == .timedOut {
            timedOut = true
            proc.terminate()
            if sema.wait(timeout: .now() + 0.5) == .timedOut {
                kill(proc.processIdentifier, SIGKILL)
                _ = sema.wait(timeout: .now() + 0.5)
            }
        } else {
            // 與主逾時共用同一截止時間等待管線 EOF（避免已退出的直接子程序留下的背景後代無限阻塞讀取）
            let remainingForPipes = max(0.02, min(0.25, deadline.timeIntervalSinceNow))
            _ = pipeGroup.wait(timeout: .now() + remainingForPipes)
        }

        outHandle.readabilityHandler = nil
        errHandle?.readabilityHandler = nil

        return Output(
            stdout: stdout.string,
            stderr: timedOut ? L("執行逾時", "执行超时", "Timed out") : stderr.string,
            status: timedOut ? -1 : proc.terminationStatus,
            timedOut: timedOut
        )
    }
}
