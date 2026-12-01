import AppKit
import Darwin
import Foundation

// MARK: - ANSI Stripper

public enum ANSIStripper {
    private static let ansiPattern = #"\x1B(?:[@-Z\\-_]|\[[0-9;?]*[ -/]*[@-~])"#

    public static func strip(_ input: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: ansiPattern, options: []) else {
            return input
        }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        let withoutAnsi = regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: "")
        // Also normalize carriage returns used by terminal spinners
        return withoutAnsi.replacingOccurrences(of: "\r", with: "\n")
    }
}

// MARK: - Byte Parsing & Formatting

public enum ByteSizeParser {
    public static func parseToBytes(_ text: String) -> Int64 {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned != "--", !cleaned.localizedCaseInsensitiveContains("unknown") else {
            return 0
        }

        let pattern = #"([0-9]+(?:\.[0-9]+)?)\s*(TB|TiB|GB|GiB|MB|MiB|KB|KiB|B)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: cleaned, options: [], range: NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)),
              let numberRange = Range(match.range(at: 1), in: cleaned),
              let unitRange = Range(match.range(at: 2), in: cleaned),
              let value = Double(cleaned[numberRange]) else {
            return 0
        }

        let unit = cleaned[unitRange].uppercased()
        let multiplier: Double
        switch unit {
        case "B": multiplier = 1
        case "KB": multiplier = 1_000
        case "KIB": multiplier = 1_024
        case "MB": multiplier = 1_000_000
        case "MIB": multiplier = 1_048_576
        case "GB": multiplier = 1_000_000_000
        case "GIB": multiplier = 1_073_741_824
        case "TB": multiplier = 1_000_000_000_000
        case "TIB": multiplier = 1_099_511_627_776
        default: multiplier = 1
        }
        return Int64((value * multiplier).rounded())
    }
}

public enum ByteFormatter {
    public static func format(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: bytes)
    }

    public static func formatMemory(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: bytes)
    }

    public static func formatCompactRate(_ bytesPerSecond: Double) -> String {
        if bytesPerSecond < 1024 {
            return String(format: "%.0f B/s", max(0, bytesPerSecond))
        } else if bytesPerSecond < 1_000_000 {
            return String(format: "%.1f KB/s", bytesPerSecond / 1000.0)
        } else if bytesPerSecond < 1_000_000_000 {
            return String(format: "%.2f MB/s", bytesPerSecond / 1_000_000.0)
        } else {
            return String(format: "%.2f GB/s", bytesPerSecond / 1_000_000_000.0)
        }
    }

    public static func formatMenuBarRate(_ bytesPerSecond: Double) -> String {
        let rate = max(0, bytesPerSecond)
        if rate < 9_950 {
            return String(format: "%.1fK", rate / 1_000.0)
        } else if rate < 99_500 {
            return String(format: "%.0fK", rate / 1_000.0)
        } else if rate < 9_950_000 {
            return String(format: "%.1fM", rate / 1_000_000.0)
        } else if rate < 99_500_000 {
            return String(format: "%.0fM", rate / 1_000_000.0)
        } else {
            return String(format: "%.1fG", rate / 1_000_000_000.0)
        }
    }

    public static func formatUptime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        if days > 0 {
            return "\(days)天 \(hours)小时 \(minutes)分"
        } else if hours > 0 {
            return "\(hours)小时 \(minutes)分"
        } else {
            return "\(minutes)分"
        }
    }
}

// MARK: - CLI Error & Result

public enum MoleCLIError: LocalizedError, Sendable {
    case binaryNotFound
    case launchFailed(String)
    case nonZeroExit(code: Int32, output: String)
    case ptyCreationFailed
    case requiresInteractiveAuth

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "未检测到 Mole CLI（mo）。请先通过 `brew install mole` 安装，或在设置中指定路径。"
        case .launchFailed(let reason):
            return "启动 Mole CLI 失败：\(reason)"
        case .nonZeroExit(let code, let output):
            let tail = output.split(separator: "\n").suffix(4).joined(separator: "\n")
            return "Mole 退出状态码为 \(code)\(tail.isEmpty ? "" : "：\(tail)")"
        case .ptyCreationFailed:
            return "无法创建用于交互确认的伪终端（PTY）。"
        case .requiresInteractiveAuth:
            return "该操作需要管理员权限验证，请在终端中完成确认。"
        }
    }
}

public struct CLIExecutionResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public var combinedOutput: String {
        if stderr.isEmpty { return stdout }
        if stdout.isEmpty { return stderr }
        return stdout + "\n" + stderr
    }
}

// MARK: - Mole CLI Runner

public actor MoleCLIRunner {
    public static let shared = MoleCLIRunner()
    public static let customPathDefaultsKey = "mole_cli_custom_path"

    private let candidatePaths = [
        "/opt/homebrew/bin/mo",
        "/usr/local/bin/mo",
        "/opt/homebrew/bin/mole",
        "/usr/local/bin/mole"
    ]

    public init() {}

    public func resolveExecutableURL() -> URL? {
        let fm = FileManager.default
        if let custom = UserDefaults.standard.string(forKey: Self.customPathDefaultsKey),
           !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           fm.isExecutableFile(atPath: custom) {
            return URL(fileURLWithPath: custom)
        }
        for path in candidatePaths where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    public func buildEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["HOME"] = home
        env["LC_ALL"] = "C"
        env["LANG"] = "C"
        env["TERM"] = "xterm-256color"
        let basePath = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let existing = env["PATH"], !existing.isEmpty {
            env["PATH"] = "\(basePath):\(existing)"
        } else {
            env["PATH"] = basePath
        }
        return env
    }

    public func detectVersion() async -> (version: String, path: String)? {
        guard let url = resolveExecutableURL() else { return nil }
        do {
            let result = try await run(arguments: ["--version"])
            let clean = ANSIStripper.strip(result.stdout)
            let line = clean
                .split(separator: "\n")
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .first { $0.localizedCaseInsensitiveContains("mole version") }
            if let line {
                let version = line
                    .replacingOccurrences(of: "Mole version", with: "", options: .caseInsensitive)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return (version.isEmpty ? "Installed" : version, url.path)
            }
            return ("Installed", url.path)
        } catch {
            return nil
        }
    }

    public func checkTouchIDEnabled() async -> Bool {
        if let sudoLocal = try? String(contentsOfFile: "/etc/pam.d/sudo_local", encoding: .utf8),
           sudoLocal.split(separator: "\n").contains(where: { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") && $0.contains("pam_tid.so") }) {
            return true
        }
        if let sudoPam = try? String(contentsOfFile: "/etc/pam.d/sudo", encoding: .utf8),
           sudoPam.split(separator: "\n").contains(where: { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") && $0.contains("pam_tid.so") }) {
            return true
        }
        return false
    }

    private final class ProcessBox: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var finished = false
        private var cancelled = false
        private var authRequired = false

        func setProcess(_ proc: Process) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if cancelled { return false }
            self.process = proc
            return true
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let proc = process
            lock.unlock()
            if let proc, proc.isRunning {
                proc.terminate()
            }
        }

        func triggerAuthRequired() -> Bool {
            lock.lock()
            if authRequired || finished {
                lock.unlock()
                return false
            }
            authRequired = true
            let proc = process
            lock.unlock()
            if let proc, proc.isRunning {
                proc.terminate()
            }
            return true
        }

        func markFinished() -> (shouldResume: Bool, wasCancelled: Bool, wasAuthRequired: Bool) {
            lock.lock()
            defer { lock.unlock() }
            if finished {
                return (false, cancelled, authRequired)
            }
            finished = true
            return (true, cancelled, authRequired)
        }
    }

    public func run(
        arguments: [String],
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> CLIExecutionResult {
        guard let executableURL = resolveExecutableURL() else {
            throw MoleCLIError.binaryNotFound
        }

        let box = ProcessBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }

                let process = Process()
                process.executableURL = executableURL
                process.arguments = arguments
                process.environment = buildEnvironment()

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                process.standardInput = FileHandle.nullDevice

                final class PipeBuffers: @unchecked Sendable {
                    private let lock = NSLock()
                    private var stdoutData = Data()
                    private var stderrData = Data()

                    func appendStdout(_ data: Data) {
                        lock.lock()
                        stdoutData.append(data)
                        lock.unlock()
                    }

                    func appendStderr(_ data: Data) {
                        lock.lock()
                        stderrData.append(data)
                        lock.unlock()
                    }

                    func finalize(remainingOut: Data, remainingErr: Data) -> (String, String) {
                        lock.lock()
                        if !remainingOut.isEmpty { stdoutData.append(remainingOut) }
                        if !remainingErr.isEmpty { stderrData.append(remainingErr) }
                        let outStr = String(data: stdoutData, encoding: .utf8) ?? ""
                        let errStr = String(data: stderrData, encoding: .utf8) ?? ""
                        lock.unlock()
                        return (outStr, errStr)
                    }
                }

                let buffers = PipeBuffers()

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty else { return }
                    buffers.appendStdout(data)
                    if let chunk = String(data: data, encoding: .utf8) {
                        onOutput?(ANSIStripper.strip(chunk))
                    }
                }

                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty else { return }
                    buffers.appendStderr(data)
                    if let chunk = String(data: data, encoding: .utf8) {
                        onOutput?(ANSIStripper.strip(chunk))
                    }
                }

                process.terminationHandler = { proc in
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil

                    let remainingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    let (outStr, errStr) = buffers.finalize(remainingOut: remainingOut, remainingErr: remainingErr)

                    let state = box.markFinished()
                    guard state.shouldResume else { return }
                    if state.wasCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(returning: CLIExecutionResult(
                            exitCode: proc.terminationStatus,
                            stdout: outStr,
                            stderr: errStr
                        ))
                    }
                }

                guard box.setProcess(process) else {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    if box.markFinished().shouldResume {
                        continuation.resume(throwing: CancellationError())
                    }
                    return
                }

                do {
                    try process.run()
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    if box.markFinished().shouldResume {
                        continuation.resume(throwing: MoleCLIError.launchFailed(error.localizedDescription))
                    }
                }
            }
        } onCancel: {
            box.cancel()
        }
    }

    /// Runs a command inside a real PTY so commands requiring `-t 0` (like `mo uninstall <app>`
    /// after explicit user confirmation in the UI) receive a valid TTY and confirmation keypress.
    public func runInPTY(
        arguments: [String],
        autoConfirmSubstring: String? = "Enter confirm",
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> CLIExecutionResult {
        guard let executableURL = resolveExecutableURL() else {
            throw MoleCLIError.binaryNotFound
        }

        let box = ProcessBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }

                var masterFD: Int32 = -1
                var slaveFD: Int32 = -1
                var winSize = winsize(ws_row: 36, ws_col: 120, ws_xpixel: 0, ws_ypixel: 0)
                guard openpty(&masterFD, &slaveFD, nil, nil, &winSize) == 0 else {
                    continuation.resume(throwing: MoleCLIError.ptyCreationFailed)
                    return
                }

                let masterHandle = FileHandle(fileDescriptor: masterFD, closeOnDealloc: true)
                let slaveHandle = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: true)

                let process = Process()
                process.executableURL = executableURL
                process.arguments = arguments
                process.environment = buildEnvironment()
                process.standardInput = slaveHandle
                process.standardOutput = slaveHandle
                process.standardError = slaveHandle

                final class PTYBuffer: @unchecked Sendable {
                    private let lock = NSLock()
                    private var captured = Data()
                    private var sentConfirm = false

                    func inspect(_ data: Data, substring: String?) -> (shouldConfirm: Bool, needsAuth: Bool) {
                        lock.lock()
                        captured.append(data)
                        let currentText = ANSIStripper.strip(String(data: captured, encoding: .utf8) ?? "")
                        let shouldConfirm = !sentConfirm && substring != nil && currentText.contains(substring!)
                        if shouldConfirm { sentConfirm = true }
                        let needsAuth = currentText.contains("Enter your credentials") ||
                            currentText.contains("Password:") ||
                            currentText.contains("Admin required")
                        lock.unlock()
                        return (shouldConfirm, needsAuth)
                    }

                    func outputString() -> String {
                        lock.lock()
                        let out = ANSIStripper.strip(String(data: captured, encoding: .utf8) ?? "")
                        lock.unlock()
                        return out
                    }
                }

                let ptyBuffer = PTYBuffer()

                masterHandle.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty else { return }
                    let check = ptyBuffer.inspect(data, substring: autoConfirmSubstring)

                    if let chunk = String(data: data, encoding: .utf8) {
                        onOutput?(ANSIStripper.strip(chunk))
                    }

                    if check.needsAuth {
                        _ = box.triggerAuthRequired()
                        return
                    }

                    if check.shouldConfirm {
                        // Delay slightly so Mole's `drain_pending_input` finishes before Enter arrives.
                        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.35) {
                            try? masterHandle.write(contentsOf: Data("\r".utf8))
                        }
                    }
                }

                process.terminationHandler = { proc in
                    masterHandle.readabilityHandler = nil
                    try? slaveHandle.close()

                    let state = box.markFinished()
                    guard state.shouldResume else { return }
                    if state.wasCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else if state.wasAuthRequired {
                        continuation.resume(throwing: MoleCLIError.requiresInteractiveAuth)
                    } else {
                        continuation.resume(returning: CLIExecutionResult(
                            exitCode: proc.terminationStatus,
                            stdout: ptyBuffer.outputString(),
                            stderr: ""
                        ))
                    }
                }

                guard box.setProcess(process) else {
                    masterHandle.readabilityHandler = nil
                    try? slaveHandle.close()
                    if box.markFinished().shouldResume {
                        continuation.resume(throwing: CancellationError())
                    }
                    return
                }

                do {
                    try process.run()
                    try? slaveHandle.close()
                } catch {
                    masterHandle.readabilityHandler = nil
                    try? slaveHandle.close()
                    if box.markFinished().shouldResume {
                        continuation.resume(throwing: MoleCLIError.launchFailed(error.localizedDescription))
                    }
                }
            }
        } onCancel: {
            box.cancel()
        }
    }

    @MainActor
    public static func openInTerminal(command: String) {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Terminal"
            activate
            do script "\(escaped)"
        end tell
        """
        var errorDict: NSDictionary?
        if let appleScript = NSAppleScript(source: script) {
            appleScript.executeAndReturnError(&errorDict)
        }
    }
}
