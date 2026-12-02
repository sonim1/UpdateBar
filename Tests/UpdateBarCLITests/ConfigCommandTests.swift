import Foundation
import XCTest

@testable import UpdateBarCore

final class ConfigCommandTests: XCTestCase {
    func testConcurrentSettersWaitForConfigTransactionAndPreserveBothKeys() throws {
        let home = try makeTemporaryHome(prefix: "updatebar-cli-config-lock-tests")
        defer { try? FileManager.default.removeItem(at: home) }
        let binary =
            ProcessInfo.processInfo.environment["UPDATEBAR_TEST_BIN"]
            ?? FileManager.default.currentDirectoryPath + "/.build/debug/updatebar"
        let finished = DispatchGroup()
        var processes: [Process] = []
        defer { for process in processes where process.isRunning { process.terminate() } }

        try FileLock(url: home.appendingPathComponent("config.lock")).withExclusiveLock {
            for (key, value) in [("refresh.interval", "30m"), ("schedule.time", "23:45")] {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: binary)
                process.arguments = ["config", "set", key, value, "--json"]
                var environment = ProcessInfo.processInfo.environment
                environment["UPDATEBAR_HOME"] = home.path
                environment["HOME"] = home.path
                process.environment = environment
                process.standardOutput = Pipe()
                process.standardError = Pipe()
                finished.enter()
                process.terminationHandler = { _ in finished.leave() }
                try process.run()
                processes.append(process)
            }
            XCTAssertEqual(finished.wait(timeout: .now() + 0.3), .timedOut)
            XCTAssertFalse(
                FileManager.default.fileExists(
                    atPath: home.appendingPathComponent("config.toml").path))
        }

        guard finished.wait(timeout: .now() + 5) == .success else {
            return XCTFail("Config setters did not finish after releasing the transaction lock")
        }
        XCTAssertTrue(processes.allSatisfy { $0.terminationStatus == 0 })
        let config = try ConfigStore(paths: AppPaths(homeDirectory: home)).loadExistingOrDefault()
        XCTAssertEqual(config.get("refresh.interval"), "30m")
        XCTAssertEqual(config.get("schedule.time"), "23:45")
    }

    func testOverflowingIntervalsReturnConfigurationJSONError() throws {
        let home = try makeTemporaryHome(prefix: "updatebar-cli-duration-overflow-tests")
        defer { try? FileManager.default.removeItem(at: home) }
        for unit in ["m", "h", "d"] {
            let value = "\(Int.max)\(unit)"
            let result = try CLIProcess.run(
                ["config", "set", "refresh.interval", value, "--json"], home: home)
            XCTAssertEqual(result.exitCode, 1)
            XCTAssertEqual(result.stderr, "")
            let payload = try JSONDecoder().decode(
                ErrorEnvelope.self, from: Data(result.stdout.utf8))
            XCTAssertEqual(payload.code, "config_error")
            XCTAssertTrue(payload.errors.contains("refresh.interval: invalid value \(value)"))
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: home.appendingPathComponent("config.toml").path))
    }

    func testConfigJSONPreservesLegacyPayloadShapeWhenScheduleIsPersisted() throws {
        let home = try makeTemporaryHome(prefix: "updatebar-cli-config-tests")
        var config = Config.default
        try config.set("schedule.mode", value: "check_and_update")
        try config.set("schedule.time", value: "23:45")
        try ConfigStore(paths: AppPaths(homeDirectory: home)).save(config)
        let result = try CLIProcess.run(["config", "get", "--json"], home: home)
        XCTAssertEqual(result.exitCode, 0)
        let payload = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(Set(payload.keys), ["refresh", "security", "update"])
        XCTAssertNil(payload["schedule"])
    }

    func testConfigGetDoesNotCreateDefaultConfigFile() throws {
        let home = try makeTemporaryHome(prefix: "updatebar-cli-config-tests")
        let paths = AppPaths(homeDirectory: home)

        let result = try CLIProcess.run(
            ["config", "get", "security.require_https_source"], home: home)

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "true")
        XCTAssertEqual(result.stderr, "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.configFile.path))
    }

    func testConfigSetSupportsJSONOutput() throws {
        let home = try makeTemporaryHome(prefix: "updatebar-cli-config-tests")

        let result = try CLIProcess.run(
            ["config", "set", "security.require_https_source", "false", "--json"], home: home)

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.stdout.contains(#""ok":true"#))
        XCTAssertTrue(result.stdout.contains(#""key":"security.require_https_source""#))
        XCTAssertTrue(result.stdout.contains(#""value":"false""#))
    }

    func testConfigGetUnknownKeyJSONReturnsConfigError() throws {
        let home = try makeTemporaryHome(prefix: "updatebar-cli-config-tests")

        let result = try CLIProcess.run(["config", "get", "missing.key", "--json"], home: home)
        let payload = try JSONDecoder().decode(ErrorEnvelope.self, from: Data(result.stdout.utf8))

        XCTAssertEqual(result.exitCode, 1)
        XCTAssertEqual(result.stderr, "")
        XCTAssertEqual(payload.code, "config_error")
        XCTAssertTrue(payload.errors.contains("missing.key: unknown config key"))
        XCTAssertTrue(
            payload.errors.contains {
                $0.contains("Known config keys: refresh.interval, security.require_https_source")
            })
    }

    func testConfigSetRejectsRemovedNotifyKey() throws {
        let home = try makeTemporaryHome(prefix: "updatebar-cli-config-tests")
        let knownKeys =
            "Known config keys: refresh.interval, "
            + "security.require_https_source"

        let result = try CLIProcess.run(
            ["config", "set", "notify.enabled", "false", "--json"], home: home)

        XCTAssertEqual(result.exitCode, 1)
        XCTAssertTrue(result.stdout.contains(#""ok":false"#))
        XCTAssertTrue(result.stdout.contains("unknown config key"))
        XCTAssertTrue(result.stdout.contains(knownKeys))
    }

    func testConfigGetUnknownKeyHumanListsKnownKeys() throws {
        let home = try makeTemporaryHome(prefix: "updatebar-cli-config-tests")
        let knownKeys =
            "Known config keys: refresh.interval, "
            + "security.require_https_source"

        let result = try CLIProcess.run(["config", "get", "missing.key"], home: home)

        XCTAssertEqual(result.exitCode, 1)
        XCTAssertEqual(result.stdout, "")
        XCTAssertTrue(result.stderr.contains("missing.key: unknown config key"))
        XCTAssertTrue(result.stderr.contains(knownKeys))
    }

    func testConfigSetInvalidIntervalJSONReportsConfigKey() throws {
        let home = try makeTemporaryHome(prefix: "updatebar-cli-config-tests")

        let result = try CLIProcess.run(
            ["config", "set", "refresh.interval", "never", "--json"], home: home)
        let payload = try JSONDecoder().decode(ErrorEnvelope.self, from: Data(result.stdout.utf8))

        XCTAssertEqual(result.exitCode, 1)
        XCTAssertEqual(payload.code, "config_error")
        XCTAssertTrue(payload.errors.contains("refresh.interval: invalid value never"))
        XCTAssertFalse(payload.errors.contains("duration: invalid value never"))
    }

    func testConfigSetInvalidKeyDoesNotCreateConfigFile() throws {
        let home = try makeTemporaryHome(prefix: "updatebar-cli-config-tests")
        let paths = AppPaths(homeDirectory: home)

        let result = try CLIProcess.run(
            ["config", "set", "missing.key", "value", "--json"], home: home)

        XCTAssertEqual(result.exitCode, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.configFile.path))
    }

    func testConfigJSONOmitsRemovedConfigKeys() throws {
        let home = try makeTemporaryHome(prefix: "updatebar-cli-config-tests")

        let result = try CLIProcess.run(["config", "get", "--json"], home: home)

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertFalse(result.stdout.contains("allow_import_exec"))
        XCTAssertFalse(result.stdout.contains("concurrency"))
        XCTAssertFalse(result.stdout.contains("notify"))
        XCTAssertTrue(result.stdout.contains("interval"))
        XCTAssertTrue(result.stdout.contains("require_https_source"))
    }

    private struct ErrorEnvelope: Decodable {
        var code: String
        var errors: [String]
    }
}
