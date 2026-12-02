import Foundation
import UpdateBarCore

public struct CommandCall: Equatable, Sendable {
    public var executablePath: String
    public var arguments: [String]

    public init(executablePath: String, arguments: [String]) {
        self.executablePath = executablePath
        self.arguments = arguments
    }
}

public struct CommandApprovalStatus: Decodable, Equatable, Sendable {
    public var field: String
    public var approved: Bool
    public var fingerprint: String
    public var command: String
    public var cwd: String?

    public init(field: String, approved: Bool, fingerprint: String, command: String, cwd: String?) {
        self.field = field
        self.approved = approved
        self.fingerprint = fingerprint
        self.command = command
        self.cwd = cwd
    }
}

public protocol UpdateBarProcessRunning: AnyObject, Sendable {
    func run(executablePath: String, arguments: [String]) throws -> CommandResult
    func run(
        executablePath: String,
        arguments: [String],
        cancellationToken: CancellationToken?
    ) throws -> CommandResult
    func run(
        executablePath: String,
        arguments: [String],
        cancellationToken: CancellationToken?,
        policy: UpdateBarProcessPolicy
    ) throws -> CommandResult
}

extension UpdateBarProcessRunning {
    public func run(
        executablePath: String,
        arguments: [String],
        cancellationToken: CancellationToken?
    ) throws -> CommandResult {
        try run(executablePath: executablePath, arguments: arguments)
    }

    public func run(
        executablePath: String,
        arguments: [String],
        cancellationToken: CancellationToken?,
        policy: UpdateBarProcessPolicy
    ) throws -> CommandResult {
        try run(
            executablePath: executablePath,
            arguments: arguments,
            cancellationToken: cancellationToken
        )
    }
}

public enum UpdateBarProcessPolicy: Equatable, Sendable {
    case query
    case longRunning
}

public struct UpdateBarCLIClient: Sendable {
    private let executablePath: String
    private let runner: any UpdateBarProcessRunning

    public init(executablePath: String, runner: any UpdateBarProcessRunning = ProcessRunner()) {
        self.executablePath = executablePath
        self.runner = runner
    }

    public func status(refresh: Bool = false) throws -> StatusSnapshot {
        var arguments = ["status", "--json", "--exit-zero-on-outdated"]
        if refresh {
            arguments.append("--refresh")
        }
        let result = try run(arguments: arguments)
        try ensureSuccess(result, allowedExitCodes: [0, 10])
        return try JSONDecoder.updateBar.decode(StatusSnapshot.self, from: Data(result.stdout.utf8))
    }

    public func scan(category: String? = nil) throws -> ScanReport {
        var arguments = ["scan", "--json"]
        if let category, !category.isEmpty {
            arguments += ["--category", category]
        }
        let result = try run(arguments: arguments)
        try ensureSuccess(result, allowedExitCodes: [0])
        return try JSONDecoder.updateBar.decode(ScanReport.self, from: Data(result.stdout.utf8))
    }

    public func registerScannedCandidates(
        _ candidates: [ScanCandidate],
        selectedIDs: [String],
        replace: Bool
    ) throws -> InitSummary {
        guard !selectedIDs.isEmpty else {
            return InitSummary(added: [], replaced: [], skipped: [])
        }
        var arguments = ["init", "--select", selectedIDs.joined(separator: ","), "--json"]
        if replace {
            arguments.append("--replace")
        }
        let result = try run(arguments: arguments)
        try ensureSuccess(result, allowedExitCodes: [0])
        let payload = try JSONDecoder.updateBar.decode(
            InitResultPayload.self,
            from: Data(result.stdout.utf8)
        )
        return InitSummary(
            added: payload.added, replaced: payload.replaced, skipped: payload.skipped)
    }

    public func loadConfig() throws -> Config {
        try loadConfigWithScheduleSupport().config
    }

    public func updateConfig(_ changes: [String: String]) throws -> Config {
        let current = try loadConfigWithScheduleSupport()
        var config = current.config
        for (key, value) in changes { try config.set(key, value: value) }
        if !current.scheduleSupported, config.schedule != current.config.schedule {
            throw UpdateBarCLIClientError.unsupportedScheduleConfiguration
        }
        for (key, value) in changes.sorted(by: { $0.key < $1.key })
        where current.config.get(key) != value {
            let result = try run(arguments: ["config", "set", key, value, "--json"])
            try ensureSuccess(result, allowedExitCodes: [0])
        }
        return config
    }

    public func saveConfig(_ config: Config) throws {
        let current = try loadConfigWithScheduleSupport()
        if !current.scheduleSupported, config.schedule != current.config.schedule {
            throw UpdateBarCLIClientError.unsupportedScheduleConfiguration
        }
        var values = [
            ("refresh.interval", config.refresh.interval.description),
            ("security.require_https_source", String(config.security.requireHTTPSSource)),
            ("update.max_concurrent", String(config.update.maxConcurrent)),
        ]
        if current.scheduleSupported {
            values += [
                ("schedule.mode", config.schedule.mode.rawValue),
                ("schedule.time", config.schedule.time),
            ]
        }
        for (key, value) in values.filter({ current.config.get($0.0) != $0.1 }) {
            let result = try run(arguments: ["config", "set", key, value, "--json"])
            try ensureSuccess(result, allowedExitCodes: [0])
        }
    }

    private func loadConfigWithScheduleSupport() throws -> (
        config: Config, scheduleSupported: Bool
    ) {
        let result = try run(arguments: ["config", "get", "--json"])
        try ensureSuccess(result, allowedExitCodes: [0])
        let payload = try JSONDecoder.updateBar.decode(
            ConfigDumpPayload.self,
            from: Data(result.stdout.utf8)
        )
        var config = Config.default
        try config.set("refresh.interval", value: payload.refresh.interval)
        try config.set(
            "security.require_https_source",
            value: String(payload.security.requireHTTPSSource)
        )
        if let update = payload.update {
            try config.set("update.max_concurrent", value: String(update.maxConcurrent))
        }
        let modeResult = try run(arguments: ["config", "get", "schedule.mode", "--json"])
        if Self.isUnknownConfigKey(modeResult, key: "schedule.mode") {
            try config.set("schedule.mode", value: "off")
            return (config, false)
        }
        try ensureSuccess(modeResult, allowedExitCodes: [0])
        let mode = try JSONDecoder.updateBar.decode(
            ConfigValuePayload.self,
            from: Data(modeResult.stdout.utf8)
        )
        let timeResult = try run(arguments: ["config", "get", "schedule.time", "--json"])
        try ensureSuccess(timeResult, allowedExitCodes: [0])
        let time = try JSONDecoder.updateBar.decode(
            ConfigValuePayload.self,
            from: Data(timeResult.stdout.utf8)
        )
        try config.set("schedule.mode", value: mode.value)
        try config.set("schedule.time", value: time.value)
        return (config, true)
    }

    public func checkNow(cancellationToken: CancellationToken? = nil) throws {
        let result = try run(
            arguments: ["check", "--json", "--force", "--exit-zero-on-outdated"],
            cancellationToken: cancellationToken,
            policy: .longRunning
        )
        try ensureSuccess(result, allowedExitCodes: [0, 10])
    }

    /// The subprocess adapter has no progress channel; `onEvent` and
    /// `stopSignal` are accepted for protocol conformance and ignored. This
    /// adapter is opt-in via UPDATEBAR_MENUBAR_ADAPTER=cli.
    public func update(
        ids: [String],
        cancellationToken: CancellationToken? = nil,
        onEvent: UpdateProgressHandler? = nil,
        stopSignal: UpdateStopSignal? = nil
    ) throws {
        let result = try run(
            arguments: ["update"] + ids + ["--yes", "--json"],
            cancellationToken: cancellationToken,
            policy: .longRunning
        )
        try ensureSuccess(result, allowedExitCodes: [0, 2, 3])
    }

    /// The subprocess adapter has no progress channel; `onEvent` and
    /// `stopSignal` are accepted for protocol conformance and ignored. This
    /// adapter is opt-in via UPDATEBAR_MENUBAR_ADAPTER=cli.
    public func updateAllApproved(
        cancellationToken: CancellationToken? = nil,
        onEvent: UpdateProgressHandler? = nil,
        stopSignal: UpdateStopSignal? = nil
    ) throws {
        let result = try run(
            arguments: ["update", "--yes", "--json"],
            cancellationToken: cancellationToken,
            policy: .longRunning
        )
        try ensureSuccess(result, allowedExitCodes: [0, 2, 3])
    }

    public func approvals(id: String) throws -> [CommandApprovalStatus] {
        let result = try run(arguments: ["approvals", id, "--json"])
        try ensureSuccess(result, allowedExitCodes: [0])
        return try JSONDecoder.updateBar.decode(
            [CommandApprovalStatus].self, from: Data(result.stdout.utf8))
    }

    public func approve(
        id: String, field: String, expectedFingerprint: String? = nil,
        cancellationToken: CancellationToken? = nil
    ) throws {
        var arguments = ["approve", id, "--field", field, "--json"]
        if let expectedFingerprint {
            arguments += ["--expected-fingerprint", expectedFingerprint]
        }
        let result = try run(
            arguments: arguments,
            cancellationToken: cancellationToken
        )
        try ensureSuccess(result, allowedExitCodes: [0])
    }

    public func revoke(id: String, field: String, cancellationToken: CancellationToken? = nil)
        throws
    {
        let result = try run(
            arguments: ["revoke", id, "--field", field, "--json"],
            cancellationToken: cancellationToken
        )
        try ensureSuccess(result, allowedExitCodes: [0])
    }

    public func setEnabled(id: String, enabled: Bool) throws {
        let result = try run(
            arguments: [enabled ? "enable" : "disable", id, "--json"],
            cancellationToken: nil
        )
        try ensureSuccess(result, allowedExitCodes: [0])
    }

    public func setPinned(id: String, pinned: Bool) throws {
        let result = try run(arguments: [pinned ? "pin" : "unpin", id, "--json"])
        try ensureSuccess(result, allowedExitCodes: [0])
    }

    public func history(since: Date?) throws -> [HistoryEvent] {
        var arguments = ["history", "--json"]
        if let since {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            arguments += ["--since", formatter.string(from: since)]
        }
        let result = try run(
            arguments: arguments,
            cancellationToken: nil
        )
        try ensureSuccess(result, allowedExitCodes: [0])
        return try JSONDecoder.updateBar.decode(
            [HistoryEvent].self, from: Data(result.stdout.utf8))
    }

    private func ensureSuccess(_ result: CommandResult, allowedExitCodes: Set<Int32>) throws {
        guard allowedExitCodes.contains(result.exitCode) else {
            let detail = Self.errorDetail(from: result)
            throw UpdateBarCLIClientError.failed(exitCode: result.exitCode, stderr: detail)
        }
    }

    private func run(
        arguments: [String],
        cancellationToken: CancellationToken? = nil,
        policy: UpdateBarProcessPolicy? = nil
    ) throws -> CommandResult {
        try runner.run(
            executablePath: executablePath,
            arguments: arguments,
            cancellationToken: cancellationToken,
            policy: policy ?? .query
        )
    }

    private static func errorDetail(from result: CommandResult) -> String {
        if let detail = jsonErrorDetail(from: result.stdout) {
            return SecretRedactor.redact(detail)
        }
        let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stderr.isEmpty {
            return SecretRedactor.redact(stderr)
        }
        return ""
    }

    private static func jsonErrorDetail(from stdout: String) -> String? {
        struct ErrorPayload: Decodable {
            var errors: [String]?
            var error: String?
        }

        guard let data = stdout.data(using: .utf8),
            let payload = try? JSONDecoder.updateBar.decode(ErrorPayload.self, from: data)
        else {
            return nil
        }
        if let errors = payload.errors?.filter({ !$0.isEmpty }), !errors.isEmpty {
            return errors.joined(separator: "\n")
        }
        if let error = payload.error, !error.isEmpty {
            return error
        }
        return nil
    }

    private static func isUnknownConfigKey(_ result: CommandResult, key: String) -> Bool {
        struct ConfigErrorPayload: Decodable {
            var code: String
            var errors: [String]
        }

        guard result.exitCode != 0,
            let payload = try? JSONDecoder.updateBar.decode(
                ConfigErrorPayload.self,
                from: Data(result.stdout.utf8)
            )
        else {
            return false
        }
        return payload.code == "config_error"
            && payload.errors.contains("\(key): unknown config key")
    }

    private struct InitResultPayload: Decodable {
        var added: [String]
        var replaced: [String]
        var skipped: [String]
    }

    private struct ConfigValuePayload: Decodable {
        var key: String
        var value: String
    }

    private struct ConfigDumpPayload: Decodable {
        var refresh: Refresh
        var security: Security
        var update: Update?

        struct Refresh: Decodable {
            var interval: String
        }

        struct Security: Decodable {
            var requireHTTPSSource: Bool

            enum CodingKeys: String, CodingKey {
                case requireHTTPSSource = "require_https_source"
            }
        }

        struct Update: Decodable {
            var maxConcurrent: Int

            enum CodingKeys: String, CodingKey {
                case maxConcurrent = "max_concurrent"
            }
        }
    }
}

public enum UpdateBarCLIClientError: Error, CustomStringConvertible, Equatable, Sendable {
    case failed(exitCode: Int32, stderr: String)
    case unsupportedScheduleConfiguration
    case timedOut
    case cancelled

    public var description: String {
        switch self {
        case .failed(let exitCode, let stderr):
            let detail = SecretRedactor.redact(
                stderr.trimmingCharacters(in: .whitespacesAndNewlines))
            return detail.isEmpty
                ? "updatebar exited \(exitCode)" : "updatebar exited \(exitCode): \(detail)"
        case .unsupportedScheduleConfiguration:
            return "installed updatebar CLI does not support scheduled maintenance configuration"
        case .timedOut:
            return "updatebar timed out"
        case .cancelled:
            return "updatebar cancelled"
        }
    }
}

public final class ProcessRunner: UpdateBarProcessRunning, @unchecked Sendable {
    private let timeout: TimeInterval
    private let maxOutputBytes: Int

    public init(timeout: TimeInterval = 30, maxOutputBytes: Int = 1_048_576) {
        self.timeout = timeout
        self.maxOutputBytes = maxOutputBytes
    }

    public func run(executablePath: String, arguments: [String]) throws -> CommandResult {
        try run(executablePath: executablePath, arguments: arguments, cancellationToken: nil)
    }

    public func run(
        executablePath: String,
        arguments: [String],
        cancellationToken: CancellationToken?
    ) throws -> CommandResult {
        try run(
            executablePath: executablePath,
            arguments: arguments,
            cancellationToken: cancellationToken,
            policy: .query
        )
    }

    public func run(
        executablePath: String,
        arguments: [String],
        cancellationToken: CancellationToken?,
        policy: UpdateBarProcessPolicy
    ) throws -> CommandResult {
        do {
            return try SubprocessLifecycle.prepare(
                executableURL: URL(fileURLWithPath: executablePath),
                arguments: arguments,
                environment: scrubbedEnvironment(),
                timeout: policy == .query ? timeout : nil,
                maxOutputBytes: maxOutputBytes,
                cancellationToken: cancellationToken,
                commandDescription: ([executablePath] + arguments).joined(separator: " ")
            ).start().wait()
        } catch let error as ExecutionError {
            switch error {
            case .timedOut:
                throw UpdateBarCLIClientError.timedOut
            case .cancelled:
                throw UpdateBarCLIClientError.cancelled
            case .invalidWorkingDirectory, .launchFailed:
                throw error
            }
        }
    }

    private func scrubbedEnvironment() -> [String: String] {
        SubprocessEnvironment.presentation(from: ProcessInfo.processInfo.environment)
    }

}
