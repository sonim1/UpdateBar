import Foundation
import UpdateBarCore
import UpdateBarMenuBar
import XCTest

final class UpdateBarCLIClientTests: XCTestCase {
    func testStatusTreatsOutdatedExitCodeAsSuccessAndDecodesSnapshot() throws {
        let runner = RecordingRunner(
            result: CommandResult(
                exitCode: 10,
                stdout: """
                    {"generated_at":"2026-06-10T00:00:00Z","items":[],"summary":{"errors":0,"outdated":0,"total":0}}
                    """,
                stderr: ""
            )
        )
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        let snapshot = try client.status(refresh: true)

        XCTAssertEqual(snapshot.summary.total, 0)
        XCTAssertEqual(
            runner.calls,
            [
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["status", "--json", "--exit-zero-on-outdated", "--refresh"])
            ])
    }

    func testStatusThrowsForHardFailure() {
        let runner = RecordingRunner(
            result: CommandResult(exitCode: 1, stdout: "", stderr: "bad config")
        )
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        XCTAssertThrowsError(try client.status(refresh: false)) { error in
            XCTAssertEqual(String(describing: error), "updatebar exited 1: bad config")
        }
    }

    func testStatusThrowsJSONErrorPayloadForHardFailure() {
        let runner = RecordingRunner(
            result: CommandResult(
                exitCode: 1,
                stdout: #"{"ok":false,"errors":["bad config from json"]}"#,
                stderr: ""
            )
        )
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        XCTAssertThrowsError(try client.status(refresh: false)) { error in
            XCTAssertEqual(String(describing: error), "updatebar exited 1: bad config from json")
        }
    }

    func testPrefersStructuredJSONErrorOverStderrFallback() {
        let runner = RecordingRunner(
            result: CommandResult(
                exitCode: 1,
                stdout: #"{"ok":false,"code":"usage_error","errors":["structured failure"]}"#,
                stderr: "human fallback"
            )
        )
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        XCTAssertThrowsError(try client.approve(id: "tool", field: "update.cmd")) { error in
            XCTAssertEqual(
                String(describing: error),
                "updatebar exited 1: structured failure"
            )
        }
    }

    func testRedactsStructuredJSONErrorDetails() {
        let runner = RecordingRunner(
            result: CommandResult(
                exitCode: 1,
                stdout: #"{"ok":false,"errors":["failed sk-or-v1-secret-value"]}"#,
                stderr: ""
            )
        )
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        XCTAssertThrowsError(try client.status(refresh: false)) { error in
            let message = String(describing: error)
            XCTAssertFalse(message.contains("sk-or-v1-secret-value"))
            XCTAssertTrue(message.contains("[REDACTED]"))
        }
    }

    func testRedactsStderrFallbackErrorDetails() {
        let runner = RecordingRunner(
            result: CommandResult(exitCode: 1, stdout: "", stderr: "failed sk-or-v1-secret-value")
        )
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        XCTAssertThrowsError(try client.status(refresh: false)) { error in
            let message = String(describing: error)
            XCTAssertFalse(message.contains("sk-or-v1-secret-value"))
            XCTAssertTrue(message.contains("[REDACTED]"))
        }
    }

    func testClientErrorDescriptionRedactsSecretLikeValues() {
        let secret = "sk-or-v1-secret-value"
        let error = UpdateBarCLIClientError.failed(exitCode: 1, stderr: "failed \(secret)")

        let message = String(describing: error)

        XCTAssertTrue(message.contains("[REDACTED]"))
        XCTAssertFalse(message.contains(secret))
    }

    func testUpdateActionsUseHeadlessJSONFlags() throws {
        let runner = RecordingRunner(result: CommandResult(exitCode: 0, stdout: "[]", stderr: ""))
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        try client.checkNow()
        try client.update(id: "tool")
        try client.updateAllApproved()

        XCTAssertEqual(
            runner.calls,
            [
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["check", "--json", "--force", "--exit-zero-on-outdated"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["update", "tool", "--yes", "--json"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["update", "--yes", "--json"]),
            ])
    }

    func testClientUsesOperationSpecificProcessPolicies() throws {
        let runner = RecordingRunner(result: CommandResult(exitCode: 0, stdout: "[]", stderr: ""))
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        try client.checkNow()
        try client.update(id: "tool")
        try client.updateAllApproved()
        _ = try client.approvals(id: "tool")

        XCTAssertEqual(
            runner.policies,
            [.longRunning, .longRunning, .longRunning, .query]
        )
    }

    func testLongUpdateOutlivesQueryDeadlineAndSucceeds() throws {
        let home = try temporaryDirectory(prefix: "updatebar-menubar-client-tests")
        let executable = home.appendingPathComponent("delayed-updatebar")
        try writeExecutable(executable, body: "sleep 0.15\nprintf '[]\\n'")
        let client = UpdateBarCLIClient(
            executablePath: executable.path,
            runner: ProcessRunner(timeout: 0.05, maxOutputBytes: 17)
        )

        try client.update(id: "tool")
    }

    func testQueryStillTimesOutAtShortDeadline() throws {
        let home = try temporaryDirectory(prefix: "updatebar-menubar-client-tests")
        let executable = home.appendingPathComponent("delayed-updatebar")
        try writeExecutable(
            executable,
            body:
                "sleep 0.15\n"
                + "printf '{\"generated_at\":\"2026-06-10T00:00:00Z\","
                + "\"items\":[],\"summary\":{\"errors\":0,\"outdated\":0,\"total\":0}}\\n'"
        )
        let client = UpdateBarCLIClient(
            executablePath: executable.path,
            runner: ProcessRunner(timeout: 0.05, maxOutputBytes: 17)
        )

        XCTAssertThrowsError(try client.status()) { error in
            XCTAssertEqual(error as? UpdateBarCLIClientError, .timedOut)
        }
    }

    func testLongRunningPolicyPreservesConfiguredOutputCap() throws {
        let runner = ProcessRunner(timeout: 0.05, maxOutputBytes: 17)

        let result = try runner.run(
            executablePath: "/bin/sh",
            arguments: ["-c", "sleep 0.1; printf '123456789012345678901234567890'"],
            cancellationToken: nil,
            policy: .longRunning
        )

        XCTAssertEqual(result.stdout, "12345678901234567")
    }

    func testUpdateSelectedPassesEveryExplicitID() throws {
        let runner = RecordingRunner(
            result: CommandResult(exitCode: 0, stdout: "[]", stderr: "")
        )
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        try client.update(ids: ["alpha", "beta"])

        XCTAssertEqual(
            runner.calls,
            [
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["update", "alpha", "beta", "--yes", "--json"])
            ]
        )
    }

    func testUpdateActionsAllowPartialFailureExitCode() throws {
        let runner = RecordingRunner(result: CommandResult(exitCode: 2, stdout: "[]", stderr: ""))
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        try client.update(id: "tool")
        try client.updateAllApproved()

        XCTAssertEqual(
            runner.calls,
            [
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["update", "tool", "--yes", "--json"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["update", "--yes", "--json"]),
            ])
    }

    func testUpdateActionsAllowApprovalBlockedExitCode() throws {
        let runner = RecordingRunner(result: CommandResult(exitCode: 3, stdout: "[]", stderr: ""))
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        try client.update(id: "tool")
        try client.updateAllApproved()

        XCTAssertEqual(
            runner.calls,
            [
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["update", "tool", "--yes", "--json"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["update", "--yes", "--json"]),
            ])
    }

    func testApprovalActionsUseJSONContract() throws {
        let runner = RecordingRunner(
            result: CommandResult(
                exitCode: 0,
                stdout: """
                    [
                      {"approved":false,"field":"latest.cmd","fingerprint":"abc","command":"tool latest"},
                      {"approved":true,"field":"update.cmd","fingerprint":"def","command":"tool update","cwd":"/tmp/tool"}
                    ]
                    """,
                stderr: ""
            )
        )
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        let approvals = try client.approvals(id: "tool")
        try client.approve(id: "tool", field: "update.cmd")
        try client.revoke(id: "tool", field: "update.cmd")

        XCTAssertEqual(approvals.map(\.field), ["latest.cmd", "update.cmd"])
        XCTAssertEqual(approvals.map(\.approved), [false, true])
        XCTAssertEqual(approvals.map(\.command), ["tool latest", "tool update"])
        XCTAssertEqual(approvals.map(\.cwd), [nil, "/tmp/tool"])
        XCTAssertEqual(
            runner.calls,
            [
                CommandCall(
                    executablePath: "/tmp/updatebar", arguments: ["approvals", "tool", "--json"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["approve", "tool", "--field", "update.cmd", "--json"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["revoke", "tool", "--field", "update.cmd", "--json"]),
            ])
    }

    func testSetEnabledUsesEnableAndDisableSubcommands() throws {
        let runner = RecordingRunner(
            result: CommandResult(exitCode: 0, stdout: "{}", stderr: "")
        )
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        try client.setEnabled(id: "tool", enabled: true)
        try client.setEnabled(id: "tool", enabled: false)

        XCTAssertEqual(
            runner.calls,
            [
                CommandCall(
                    executablePath: "/tmp/updatebar", arguments: ["enable", "tool", "--json"]),
                CommandCall(
                    executablePath: "/tmp/updatebar", arguments: ["disable", "tool", "--json"]),
            ])
    }

    func testLoadConfigReadsStoredConcurrency() throws {
        let runner = SequencedRecordingRunner(results: [
            CommandResult(
                exitCode: 0,
                stdout:
                    #"{"refresh":{"interval":"6h"},"security":{"require_https_source":true},"update":{"max_concurrent":8}}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 0,
                stdout: #"{"key":"schedule.mode","value":"check"}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 0,
                stdout: #"{"key":"schedule.time","value":"18:30"}"#,
                stderr: ""
            ),
        ])
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        let config = try client.loadConfig()

        XCTAssertEqual(config.update.maxConcurrent, 8)
        XCTAssertEqual(config.schedule.mode, .check)
        XCTAssertEqual(config.schedule.time, "18:30")
        XCTAssertEqual(
            runner.calls.map(\.arguments),
            [
                ["config", "get", "--json"],
                ["config", "get", "schedule.mode", "--json"],
                ["config", "get", "schedule.time", "--json"],
            ])
    }

    func testScheduleConfigRoundTripsThroughCLIAdapter() throws {
        let payload =
            #"{"refresh":{"interval":"6h"},"security":{"require_https_source":true},"update":{"max_concurrent":3}}"#
        let runner = SequencedRecordingRunner(results: [
            CommandResult(exitCode: 0, stdout: payload, stderr: ""),
            CommandResult(
                exitCode: 0,
                stdout: #"{"key":"schedule.mode","value":"off"}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 0,
                stdout: #"{"key":"schedule.time","value":"18:30"}"#,
                stderr: ""
            ),
            CommandResult(exitCode: 0, stdout: payload, stderr: ""),
            CommandResult(
                exitCode: 0,
                stdout: #"{"key":"schedule.mode","value":"off"}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 0,
                stdout: #"{"key":"schedule.time","value":"18:30"}"#,
                stderr: ""
            ),
            CommandResult(exitCode: 0, stdout: "{}", stderr: ""),
            CommandResult(exitCode: 0, stdout: "{}", stderr: ""),
        ])
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)
        var config = try client.loadConfig()
        XCTAssertEqual(config.schedule.mode, .off)
        XCTAssertEqual(config.schedule.time, "18:30")
        config.schedule.mode = .checkAndUpdate
        config.schedule.time = "23:45"
        try client.saveConfig(config)
        XCTAssertEqual(
            runner.calls.map(\.arguments),
            [
                ["config", "get", "--json"],
                ["config", "get", "schedule.mode", "--json"],
                ["config", "get", "schedule.time", "--json"],
                ["config", "get", "--json"],
                ["config", "get", "schedule.mode", "--json"],
                ["config", "get", "schedule.time", "--json"],
                ["config", "set", "schedule.mode", "check_and_update", "--json"],
                ["config", "set", "schedule.time", "23:45", "--json"],
            ])
    }

    func testPartialConfigUpdateWritesOnlyRequestedKey() throws {
        let runner = SequencedRecordingRunner(results: [
            CommandResult(
                exitCode: 0,
                stdout:
                    #"{"refresh":{"interval":"6h"},"security":{"require_https_source":true},"update":{"max_concurrent":8}}"#,
                stderr: ""),
            CommandResult(
                exitCode: 0, stdout: #"{"key":"schedule.mode","value":"off"}"#, stderr: ""),
            CommandResult(
                exitCode: 0, stdout: #"{"key":"schedule.time","value":"09:00"}"#, stderr: ""),
            CommandResult(exitCode: 0, stdout: "{}", stderr: ""),
        ])
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        let config = try client.updateConfig(["refresh.interval": "30m"])

        XCTAssertEqual(config.update.maxConcurrent, 8)
        XCTAssertEqual(config.refresh.interval, Duration(minutes: 30))
        XCTAssertEqual(
            runner.calls.last?.arguments, ["config", "set", "refresh.interval", "30m", "--json"])
        XCTAssertEqual(runner.calls.count, 4)
    }

    func testSaveConfigUpdatesOnlyChangedConcurrency() throws {
        let runner = SequencedRecordingRunner(results: [
            CommandResult(
                exitCode: 0,
                stdout:
                    #"{"refresh":{"interval":"6h"},"security":{"require_https_source":true},"update":{"max_concurrent":3}}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 0,
                stdout: #"{"key":"schedule.mode","value":"off"}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 0,
                stdout: #"{"key":"schedule.time","value":"09:00"}"#,
                stderr: ""
            ),
            CommandResult(exitCode: 0, stdout: "{}", stderr: ""),
        ])
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)
        var config = Config.default
        config.update.maxConcurrent = 8
        config.schedule.mode = .off

        try client.saveConfig(config)

        XCTAssertEqual(
            runner.calls.map(\.arguments),
            [
                ["config", "get", "--json"],
                ["config", "get", "schedule.mode", "--json"],
                ["config", "get", "schedule.time", "--json"],
                ["config", "set", "update.max_concurrent", "8", "--json"],
            ])
    }

    func testLoadConfigFallsBackToDisabledScheduleForOlderCLI() throws {
        let runner = SequencedRecordingRunner(results: [
            CommandResult(
                exitCode: 0,
                stdout:
                    #"{"refresh":{"interval":"6h"},"security":{"require_https_source":false},"update":{"max_concurrent":8}}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 1,
                stdout:
                    #"{"ok":false,"code":"config_error","errors":["schedule.mode: unknown config key"]}"#,
                stderr: ""
            ),
        ])
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        let config = try client.loadConfig()

        XCTAssertEqual(config.refresh.interval, Duration(hours: 6))
        XCTAssertFalse(config.security.requireHTTPSSource)
        XCTAssertEqual(config.update.maxConcurrent, 8)
        XCTAssertEqual(config.schedule.mode, .off)
        XCTAssertEqual(config.schedule.time, "09:00")
        XCTAssertEqual(
            runner.calls.map(\.arguments),
            [
                ["config", "get", "--json"],
                ["config", "get", "schedule.mode", "--json"],
            ])
    }

    func testSaveConfigRejectsScheduleChangeForOlderCLI() throws {
        let runner = SequencedRecordingRunner(results: [
            CommandResult(
                exitCode: 0,
                stdout:
                    #"{"refresh":{"interval":"6h"},"security":{"require_https_source":true},"update":{"max_concurrent":3}}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 1,
                stdout:
                    #"{"ok":false,"code":"config_error","errors":["schedule.mode: unknown config key"]}"#,
                stderr: ""
            ),
        ])
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)
        var config = Config.default
        config.schedule.mode = .check

        XCTAssertThrowsError(try client.saveConfig(config)) { error in
            XCTAssertEqual(
                String(describing: error),
                "installed updatebar CLI does not support scheduled maintenance configuration"
            )
        }
    }

    func testLoadConfigPropagatesScheduleQueryFailure() throws {
        let runner = SequencedRecordingRunner(results: [
            CommandResult(
                exitCode: 0,
                stdout:
                    #"{"refresh":{"interval":"6h"},"security":{"require_https_source":true},"update":{"max_concurrent":3}}"#,
                stderr: ""
            ),
            CommandResult(exitCode: 1, stdout: "", stderr: "corrupt config"),
        ])
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        XCTAssertThrowsError(try client.loadConfig()) { error in
            XCTAssertEqual(String(describing: error), "updatebar exited 1: corrupt config")
        }
    }

    func testSetPinnedUsesExistingPinAndUnpinCommands() throws {
        let runner = RecordingRunner(result: CommandResult(exitCode: 0, stdout: "{}", stderr: ""))
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        try client.setPinned(id: "tool", pinned: true)
        try client.setPinned(id: "tool", pinned: false)

        XCTAssertEqual(
            runner.calls.map(\.arguments),
            [
                ["pin", "tool", "--json"], ["unpin", "tool", "--json"],
            ])
    }

    func testScanRegisterAndConfigActionsUseJSONContracts() throws {
        let runner = SequencedRecordingRunner(results: [
            CommandResult(exitCode: 0, stdout: #"{"candidates":[],"errors":[]}"#, stderr: ""),
            CommandResult(
                exitCode: 0,
                stdout: #"{"ok":true,"added":["brew.jq"],"replaced":[],"skipped":[],"errors":[]}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 0,
                stdout: #"{"refresh":{"interval":"6h"},"security":{"require_https_source":true}}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 0,
                stdout: #"{"key":"schedule.mode","value":"off"}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 0,
                stdout: #"{"key":"schedule.time","value":"09:00"}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 0,
                stdout: #"{"refresh":{"interval":"6h"},"security":{"require_https_source":true}}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 0,
                stdout: #"{"key":"schedule.mode","value":"off"}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 0,
                stdout: #"{"key":"schedule.time","value":"09:00"}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 0,
                stdout: #"{"ok":true,"key":"refresh.interval","value":"30m"}"#,
                stderr: ""
            ),
            CommandResult(
                exitCode: 0,
                stdout: #"{"ok":true,"key":"security.require_https_source","value":"false"}"#,
                stderr: ""
            ),
        ])
        let client = UpdateBarCLIClient(executablePath: "/tmp/updatebar", runner: runner)

        let report = try client.scan(category: "shell-utility")
        let summary = try client.registerScannedCandidates(
            [],
            selectedIDs: ["brew.jq"],
            replace: false
        )
        var config = try client.loadConfig()
        XCTAssertEqual(config.update.maxConcurrent, 3)
        config.refresh.interval = Duration(minutes: 30)
        config.security.requireHTTPSSource = false
        try client.saveConfig(config)

        XCTAssertEqual(report.candidates, [])
        XCTAssertEqual(summary.added, ["brew.jq"])
        XCTAssertEqual(
            runner.calls,
            [
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["scan", "--json", "--category", "shell-utility"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["init", "--select", "brew.jq", "--json"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["config", "get", "--json"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["config", "get", "schedule.mode", "--json"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["config", "get", "schedule.time", "--json"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["config", "get", "--json"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["config", "get", "schedule.mode", "--json"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["config", "get", "schedule.time", "--json"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: ["config", "set", "refresh.interval", "30m", "--json"]),
                CommandCall(
                    executablePath: "/tmp/updatebar",
                    arguments: [
                        "config", "set", "security.require_https_source", "false", "--json",
                    ]),
            ])
    }

    func testProcessRunnerCapsLargeOutput() throws {
        let runner = ProcessRunner(timeout: 5, maxOutputBytes: 8)

        let result = try runner.run(
            executablePath: "/bin/sh",
            arguments: ["-c", "printf '1234567890abcdef'; printf 'fedcba0987654321' >&2"]
        )

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.stdout, "12345678")
        XCTAssertEqual(result.stderr, "fedcba09")
    }

    func testProcessRunnerDoesNotWaitForOutputPipesInheritedByBackgroundChildren() throws {
        #if os(Linux)
            throw XCTSkip("Linux /bin/sh keeps background jobs attached under Foundation Process")
        #endif

        let runner = ProcessRunner(timeout: 5)
        let started = Date()

        let result = try runner.run(
            executablePath: "/bin/sh",
            arguments: ["-c", "sleep 2 & printf done; printf warning >&2"]
        )

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.stdout, "done")
        XCTAssertEqual(result.stderr, "warning")
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testProcessRunnerScrubsInheritedEnvironment() throws {
        let home = try temporaryDirectory(prefix: "updatebar-menubar-client-tests")
        let bin = home.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try withProcessEnvironment([
            "OPENROUTER_API_KEY": "sk-or-v1-secret-value",
            "CUSTOM_SECRET": "custom-secret",
            "GITHUB_TOKEN": "ghp_release_check_token",
            "GH_TOKEN": "gh_release_check_token",
            "UPDATEBAR_HOME": "/tmp/updatebar-home",
            "PATH": ".:\(bin.path)",
        ]) {
            let runner = ProcessRunner(timeout: 5)

            let result = try runner.run(
                executablePath: "/bin/sh",
                arguments: [
                    "-c",
                    """
                    printf '%s:%s:%s:%s:%s' \
                    "${OPENROUTER_API_KEY:-missing}" \
                    "${CUSTOM_SECRET:-missing}" \
                    "${GITHUB_TOKEN:-missing}" \
                    "${GH_TOKEN:-missing}" \
                    "${UPDATEBAR_HOME:-missing}"
                    printf '\npath=%s' "${PATH:-missing}"
                    """,
                ]
            )

            XCTAssertTrue(
                result.stdout.contains(
                    "missing:missing:ghp_release_check_token:gh_release_check_token:/tmp/updatebar-home"
                ))
            XCTAssertTrue(result.stdout.contains("path=\(bin.path)"))
            XCTAssertFalse(result.stdout.contains("path=.:"))
        }
    }

    func testProcessRunnerCancelsRunningProcess() throws {
        let runner = ProcessRunner(timeout: 5)
        let token = CancellationToken()

        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
            token.cancel()
        }

        XCTAssertThrowsError(
            try runner.run(
                executablePath: "/bin/sh",
                arguments: ["-c", "sleep 5"],
                cancellationToken: token
            )
        ) { error in
            XCTAssertEqual(error as? UpdateBarCLIClientError, .cancelled)
        }
    }

    func testProcessRunnerDoesNotLaunchWhenTokenIsAlreadyCancelled() throws {
        let home = try temporaryDirectory(prefix: "updatebar-menubar-client-tests")
        let marker = home.appendingPathComponent("started")
        let runner = ProcessRunner(timeout: 5)
        let token = CancellationToken()
        token.cancel()

        XCTAssertThrowsError(
            try runner.run(
                executablePath: "/bin/sh",
                arguments: ["-c", "touch \(ShellQuote.single(marker.path))"],
                cancellationToken: token
            )
        ) { error in
            XCTAssertEqual(error as? UpdateBarCLIClientError, .cancelled)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testProcessRunnerTimesOut() throws {
        let runner = ProcessRunner(timeout: 0.2)

        XCTAssertThrowsError(
            try runner.run(
                executablePath: "/bin/sh",
                arguments: ["-c", "sleep 5"]
            )
        ) { error in
            XCTAssertEqual(error as? UpdateBarCLIClientError, .timedOut)
        }
    }

    func testProcessRunnerTimeoutStopsFiniteDescendantBeforeItWrites() throws {
        let home = try temporaryDirectory(prefix: "updatebar-menubar-client-tests")
        let marker = home.appendingPathComponent("timeout-descendant")
        let runner = ProcessRunner(timeout: 0.05)
        let started = Date()

        XCTAssertThrowsError(
            try runner.run(
                executablePath: "/bin/sh",
                arguments: [
                    "-c",
                    "(trap '' INT TERM; sleep 2; printf written > \(ShellQuote.single(marker.path))) "
                        + "</dev/null >/dev/null 2>&1 & wait",
                ]
            )
        ) { error in
            XCTAssertEqual(error as? UpdateBarCLIClientError, .timedOut)
        }

        Thread.sleep(forTimeInterval: max(0, 2.3 - Date().timeIntervalSince(started)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testProcessRunnerCancellationStopsFiniteDescendantBeforeItWrites() throws {
        let home = try temporaryDirectory(prefix: "updatebar-menubar-client-tests")
        let marker = home.appendingPathComponent("cancelled-descendant")
        let runner = ProcessRunner(timeout: 5)
        let token = CancellationToken()
        let started = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            token.cancel()
        }

        XCTAssertThrowsError(
            try runner.run(
                executablePath: "/bin/sh",
                arguments: [
                    "-c",
                    "(trap '' INT TERM; sleep 2; printf written > \(ShellQuote.single(marker.path))) "
                        + "</dev/null >/dev/null 2>&1 & wait",
                ],
                cancellationToken: token
            )
        ) { error in
            XCTAssertEqual(error as? UpdateBarCLIClientError, .cancelled)
        }

        Thread.sleep(forTimeInterval: max(0, 2.3 - Date().timeIntervalSince(started)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testLongUpdateCancellationStopsDescendantGroup() throws {
        let home = try temporaryDirectory(prefix: "updatebar-menubar-client-tests")
        let marker = home.appendingPathComponent("long-update-descendant")
        let executable = home.appendingPathComponent("slow-updatebar")
        try writeExecutable(
            executable,
            body:
                "(trap '' INT TERM; sleep 2; printf written > \(ShellQuote.single(marker.path))) "
                + "</dev/null >/dev/null 2>&1 & wait"
        )
        let token = CancellationToken()
        let client = UpdateBarCLIClient(executablePath: executable.path)
        let started = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            token.cancel()
        }

        XCTAssertThrowsError(try client.update(ids: ["tool"], cancellationToken: token)) {
            error in
            XCTAssertEqual(error as? UpdateBarCLIClientError, .cancelled)
        }

        Thread.sleep(forTimeInterval: max(0, 2.3 - Date().timeIntervalSince(started)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testReviewedApprovalRejectsCommandReplacedAfterCLIRead() throws {
        let executablePath =
            ProcessInfo.processInfo.environment["UPDATEBAR_TEST_BIN"]
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/debug/updatebar").path
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            XCTFail("build updatebar before running the actual CLI adapter regression")
            return
        }
        let home = try temporaryDirectory(prefix: "updatebar-approval-race")
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = AppPaths(homeDirectory: home)
        let recipe = Recipe(
            id: "tool",
            name: "Tool",
            category: "cli",
            path: nil,
            source: Source(kind: .custom, ref: "tool", branch: nil),
            versionScheme: .semver,
            check: .command("printf '1.0.0\\n'"),
            latest: LatestSpec(strategy: .cmd, cmd: "printf '2.0.0\\n'", pattern: nil),
            versionParse: .regex("([0-9]+\\.[0-9]+\\.[0-9]+)"),
            update: UpdateSpec(cmd: "printf reviewed", cwd: nil),
            pin: nil,
            enabled: true,
            trust: Trust(level: .untrusted, approvedCommands: [:])
        )
        let registry = RegistryService(
            manifestStore: ManifestStore(paths: paths),
            stateStore: StateStore(paths: paths),
            environment: ["HOME": home.path, "UPDATEBAR_HOME": home.path]
        )
        _ = try registry.addRecipe(recipe, replace: false)
        let reviewed = try XCTUnwrap(
            CoreMenuBarService(paths: paths).approvals(id: recipe.id)
                .first { $0.field == "update.cmd" }
        )
        var replacement = recipe
        replacement.update.cmd = "printf replacement"
        let replacementRecipe = replacement
        let runner = ApprovalRaceRunner {
            let service = RegistryService(
                manifestStore: ManifestStore(paths: paths),
                stateStore: StateStore(paths: paths),
                environment: ["HOME": home.path, "UPDATEBAR_HOME": home.path]
            )
            _ = try service.addRecipe(replacementRecipe, replace: true)
        }

        try withProcessEnvironment(["HOME": home.path, "UPDATEBAR_HOME": home.path]) {
            let client = UpdateBarCLIClient(executablePath: executablePath, runner: runner)
            XCTAssertThrowsError(
                try client.setReviewedApproval(id: recipe.id, reviewed: reviewed, approving: true)
            ) { error in
                XCTAssertTrue(String(describing: error).contains("command changed"))
            }
        }
        let stored = try XCTUnwrap(ManifestStore(paths: paths).load().item(id: recipe.id))
        XCTAssertEqual(stored.update.cmd, replacementRecipe.update.cmd)
        XCTAssertFalse(TrustPolicy.isApproved(stored, field: "update.cmd"))
        XCTAssertEqual(runner.approvalReads, 1)
    }

    func testActualCLIAdapterCancellationStopsRecipeDescendant() throws {
        let executablePath =
            ProcessInfo.processInfo.environment["UPDATEBAR_TEST_BIN"]
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/debug/updatebar").path
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            XCTFail("build updatebar before running the actual CLI adapter regression")
            return
        }
        let home = try temporaryDirectory(prefix: "updatebar-actual-cli-cancellation")
        let paths = AppPaths(homeDirectory: home)
        let ready = home.appendingPathComponent("ready")
        let marker = home.appendingPathComponent("descendant")
        var recipe = Recipe(
            id: "actual-cli-cancel",
            name: "Actual CLI cancellation",
            category: "cli",
            path: nil,
            source: Source(kind: .custom, ref: "actual-cli-cancel", branch: nil),
            versionScheme: .semver,
            check: .command("printf '1.0.0\\n'"),
            latest: LatestSpec(
                strategy: .cmd,
                cmd: "printf '2.0.0\\n'",
                pattern: nil
            ),
            versionParse: .regex("([0-9]+\\.[0-9]+\\.[0-9]+)"),
            update: UpdateSpec(
                cmd:
                    "printf ready > \(ShellQuote.single(ready.path)); "
                    + "(trap '' INT TERM; /bin/sleep 2; printf survived > "
                    + "\(ShellQuote.single(marker.path))) & wait",
                cwd: nil
            ),
            pin: nil,
            enabled: true,
            trust: Trust(level: .trusted, approvedCommands: [:])
        )
        recipe.trust.approvedCommands = recipe.commandFingerprints()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try ManifestStore(paths: paths).save(
            Manifest(
                schemaVersion: 1,
                items: [recipe],
                provenance: Provenance(createdBy: "test", createdAt: now, updatedAt: now)
            )
        )
        try StateStore(paths: paths).save(
            State(
                schemaVersion: 1,
                generatedAt: now,
                items: [
                    recipe.id: ItemState(
                        current: "1.0.0",
                        latest: "2.0.0",
                        status: .outdated,
                        lastChecked: now,
                        error: nil,
                        backoffUntil: nil
                    )
                ]
            )
        )
        try ConfigStore(paths: paths).save(.default)
        let token = CancellationToken()
        let started = Date()
        DispatchQueue.global().async {
            let deadline = Date().addingTimeInterval(2)
            while !FileManager.default.fileExists(atPath: ready.path), Date() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            token.cancel()
        }

        try withProcessEnvironment(["HOME": home.path, "UPDATEBAR_HOME": home.path]) {
            let client = UpdateBarCLIClient(executablePath: executablePath)
            XCTAssertThrowsError(
                try client.update(ids: [recipe.id], cancellationToken: token)
            ) { error in
                XCTAssertEqual(error as? UpdateBarCLIClientError, .cancelled)
            }
        }
        Thread.sleep(forTimeInterval: max(0, 2.5 - Date().timeIntervalSince(started)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: ready.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    private func withProcessEnvironment(
        _ values: [String: String],
        run body: () throws -> Void
    ) rethrows {
        let previous = values.keys.reduce(into: [String: String?]()) { result, key in
            result[key] = ProcessInfo.processInfo.environment[key]
        }
        for (key, value) in values {
            setenv(key, value, 1)
        }
        defer {
            for (key, value) in previous {
                if let value {
                    setenv(key, value, 1)
                } else {
                    unsetenv(key)
                }
            }
        }
        try body()
    }

    private func temporaryDirectory(prefix: String) throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func writeExecutable(_ url: URL, body: String) throws {
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: Int16(0o755))],
            ofItemAtPath: url.path
        )
    }
}

private final class ApprovalRaceRunner: UpdateBarProcessRunning, @unchecked Sendable {
    private let afterApprovals: () throws -> Void
    private(set) var approvalReads = 0

    init(afterApprovals: @escaping () throws -> Void) {
        self.afterApprovals = afterApprovals
    }

    func run(executablePath: String, arguments: [String]) throws -> CommandResult {
        let result = try ProcessRunner().run(executablePath: executablePath, arguments: arguments)
        if arguments.first == "approvals" {
            approvalReads += 1
            try afterApprovals()
        }
        return result
    }
}

private final class RecordingRunner: UpdateBarProcessRunning, @unchecked Sendable {
    private let result: CommandResult
    private(set) var calls: [CommandCall] = []
    private(set) var policies: [UpdateBarProcessPolicy] = []

    init(result: CommandResult) {
        self.result = result
    }

    func run(executablePath: String, arguments: [String]) throws -> CommandResult {
        calls.append(CommandCall(executablePath: executablePath, arguments: arguments))
        return result
    }

    func run(
        executablePath: String,
        arguments: [String],
        cancellationToken: CancellationToken?,
        policy: UpdateBarProcessPolicy
    ) throws -> CommandResult {
        policies.append(policy)
        return try run(executablePath: executablePath, arguments: arguments)
    }
}

private final class SequencedRecordingRunner: UpdateBarProcessRunning, @unchecked Sendable {
    private var results: [CommandResult]
    private(set) var calls: [CommandCall] = []

    init(results: [CommandResult]) {
        self.results = results
    }

    func run(executablePath: String, arguments: [String]) throws -> CommandResult {
        calls.append(CommandCall(executablePath: executablePath, arguments: arguments))
        if results.isEmpty {
            return CommandResult(exitCode: 1, stdout: "", stderr: "missing result")
        }
        return results.removeFirst()
    }
}
