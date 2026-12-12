import Darwin
import Foundation

/// 零死鎖子程序執行器：啟動前即並行消費 stdout / stderr，限制緩衝上限並於逾時時強制回收（解決大輸出管線阻塞）
enum SubprocessRunner {
    struct Output {
        var stdout: String
        var stderr: String
        var status: Int32
        var timedOut: Bool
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

        let lock = NSLock()
        var outData = Data()
        var errData = Data()

        func appendBounded(_ storage: inout Data, chunk: Data) {
            guard !chunk.isEmpty else { return }
            if storage.count < maxBytes {
                let remaining = maxBytes - storage.count
                if chunk.count <= remaining {
                    storage.append(chunk)
                } else {
                    storage.append(chunk.prefix(remaining))
                }
            }
        }

        let outHandle = outPipe.fileHandleForReading
        outHandle.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            lock.lock()
            appendBounded(&outData, chunk: chunk)
            lock.unlock()
        }

        let errHandle = errPipe?.fileHandleForReading
        errHandle?.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            lock.lock()
            appendBounded(&errData, chunk: chunk)
            lock.unlock()
        }

        let sema = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in
            sema.signal()
        }

        do {
            try proc.run()
        } catch {
            outHandle.readabilityHandler = nil
            errHandle?.readabilityHandler = nil
            return Output(stdout: "", stderr: error.localizedDescription, status: -1, timedOut: false)
        }

        let waitResult = sema.wait(timeout: .now() + max(0.2, timeout))
        var timedOut = false
        if waitResult == .timedOut {
            timedOut = true
            proc.terminate()
            if sema.wait(timeout: .now() + 0.5) == .timedOut {
                kill(proc.processIdentifier, SIGKILL)
                _ = sema.wait(timeout: .now() + 0.5)
            }
        }

        outHandle.readabilityHandler = nil
        errHandle?.readabilityHandler = nil

        if !timedOut {
            let tailOut = outHandle.readDataToEndOfFile()
            let tailErr = errHandle?.readDataToEndOfFile() ?? Data()
            lock.lock()
            appendBounded(&outData, chunk: tailOut)
            appendBounded(&errData, chunk: tailErr)
            lock.unlock()
        }

        lock.lock()
        let outStr = String(data: outData, encoding: .utf8) ?? ""
        let errStr = String(data: errData, encoding: .utf8) ?? ""
        lock.unlock()

        return Output(
            stdout: outStr,
            stderr: timedOut ? L("執行逾時", "执行超时", "Timed out") : errStr,
            status: timedOut ? -1 : proc.terminationStatus,
            timedOut: timedOut
        )
    }
}
