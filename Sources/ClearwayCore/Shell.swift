import Foundation

public struct ShellResult: Sendable {
    public let status: Int32
    public let output: String
    public let error: String
    public var ok: Bool { status == 0 }
}

public enum Shell {
    /// Runs a program directly (no shell), returns stdout/stderr. Blocking; call from a background task.
    @discardableResult
    public static func run(_ launchPath: String, _ args: [String] = [], timeout: TimeInterval = 60, environment: [String: String]? = nil) -> ShellResult {
        let p = Process()
        if let environment { p.environment = environment }
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch {
            return ShellResult(status: -1, output: "", error: error.localizedDescription)
        }
        // Read before waiting so large outputs can't deadlock the pipe.
        var outData = Data(), errData = Data()
        let g = DispatchGroup()
        g.enter(); DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        g.enter(); DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        let deadline = DispatchTime.now() + timeout
        if g.wait(timeout: deadline) == .timedOut { p.terminate() }
        p.waitUntilExit()
        return ShellResult(status: p.terminationStatus,
                           output: String(decoding: outData, as: UTF8.self),
                           error: String(decoding: errData, as: UTF8.self))
    }

    /// Async wrapper.
    public static func runAsync(_ launchPath: String, _ args: [String] = [], timeout: TimeInterval = 60, environment: [String: String]? = nil) async -> ShellResult {
        await Task.detached { run(launchPath, args, timeout: timeout, environment: environment) }.value
    }

    /// Runs a shell command as root via the standard macOS password prompt.
    /// Returns false if the user cancels or the command fails.
    public static func runAsAdmin(_ command: String) async -> ShellResult {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        return await runAsync("/usr/bin/osascript", ["-e", script], timeout: 600)
    }

    /// Quotes a path or argument for /bin/sh.
    public static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
