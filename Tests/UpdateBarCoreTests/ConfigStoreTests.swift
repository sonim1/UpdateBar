import UpdateBarCore
import XCTest

final class ConfigStoreTests: XCTestCase {
    func testConfigUpdateMergesOnlyChangedValuesAndRollsBackInvalidBatch() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ConfigStore(paths: AppPaths(homeDirectory: root))
        _ = try store.update(["update.max_concurrent": "8"])
        let result = try store.update(["refresh.interval": "30m", "schedule.time": "23:45"])
        XCTAssertEqual(result.update.maxConcurrent, 8)
        XCTAssertEqual(result.refresh.interval, Duration(minutes: 30))
        XCTAssertEqual(result.schedule.time, "23:45")

        XCTAssertThrowsError(
            try store.update(["refresh.interval": "1h", "schedule.time": "25:00"]))
        XCTAssertEqual(try store.load(), result)
    }

    func testDurationRejectsOverflowForEveryUnit() throws {
        for (unit, seconds) in [("m", 60), ("h", 3_600), ("d", 86_400)] {
            let largest = Int.max / seconds
            XCTAssertEqual(try Duration(parse: "\(largest)\(unit)").seconds, largest * seconds)
            let overflow = "\(largest + 1)\(unit)"
            XCTAssertThrowsError(try Duration(parse: overflow)) { error in
                XCTAssertEqual(
                    error as? ConfigError, .invalidValue(key: "duration", value: overflow))
            }
        }
    }

    func testDailyScheduleDefaultsAndRoundTrip() throws {
        XCTAssertEqual(Config.default.get("schedule.mode"), "check")
        XCTAssertEqual(Config.default.get("schedule.time"), "09:00")
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ConfigStore(paths: AppPaths(homeDirectory: root))
        var config = Config.default
        try config.set("schedule.mode", value: "check_and_update")
        try config.set("schedule.time", value: "23:45")
        try store.save(config)

        XCTAssertEqual(try store.load(), config)
        XCTAssertEqual(try store.load().get("schedule.time"), "23:45")
        for mode in ["off", "check", "check_and_update"] {
            try config.set("schedule.mode", value: mode)
            XCTAssertEqual(config.get("schedule.mode"), mode)
        }
    }

    func testScheduleRejectsInvalidModeAndTime() throws {
        var config = Config.default
        for time in ["24:00", "09:60", "9:00", "09:0", "-1:00", "12:30:00", "ab:cd"] {
            XCTAssertThrowsError(try config.set("schedule.time", value: time))
        }
        XCTAssertThrowsError(try config.set("schedule.mode", value: "update"))
    }

    func testDefaultConfigMatchesV1Decisions() {
        let config = Config.default

        XCTAssertEqual(config.refresh.interval, Duration(hours: 6))
        XCTAssertTrue(config.security.requireHTTPSSource)
        XCTAssertNil(config.get("notify.enabled"))
    }

    func testConfigStoreCreatesDefaultConfigFile() throws {
        let root = try temporaryDirectory()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        let store = ConfigStore(paths: AppPaths(homeDirectory: root))

        let config = try store.load()

        XCTAssertEqual(config, .default)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: root.appendingPathComponent("config.toml").path))
        let configAttributes = try FileManager.default.attributesOfItem(
            atPath: root.appendingPathComponent("config.toml").path
        )
        XCTAssertEqual((configAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let homeAttributes = try FileManager.default.attributesOfItem(atPath: root.path)
        XCTAssertEqual((homeAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    }

    func testReadsAndWritesKnownConfigKeys() throws {
        let root = try temporaryDirectory()
        let store = ConfigStore(paths: AppPaths(homeDirectory: root))
        var config = Config.default
        config.refresh.interval = Duration(minutes: 30)
        config.security.requireHTTPSSource = false

        try store.save(config)
        let loaded = try store.load()

        XCTAssertEqual(loaded.refresh.interval, Duration(minutes: 30))
        XCTAssertFalse(loaded.security.requireHTTPSSource)
    }

    func testLoadExistingOrDefaultRepairsExistingHomePermissions() throws {
        let root = try temporaryDirectory()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try Data(
            """
            [refresh]
            interval = "30m"

            [security]
            require_https_source = true
            """.utf8
        ).write(to: root.appendingPathComponent("config.toml"))
        let store = ConfigStore(paths: AppPaths(homeDirectory: root))

        _ = try store.loadExistingOrDefault()

        let homeAttributes = try FileManager.default.attributesOfItem(atPath: root.path)
        XCTAssertEqual((homeAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    }

    func testLoadExistingOrDefaultRepairsExistingHomePermissionsWhenConfigIsMissing() throws {
        let root = try temporaryDirectory()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        let store = ConfigStore(paths: AppPaths(homeDirectory: root))

        let config = try store.loadExistingOrDefault()

        XCTAssertEqual(config, .default)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: root.appendingPathComponent("config.toml").path))
        let homeAttributes = try FileManager.default.attributesOfItem(atPath: root.path)
        XCTAssertEqual((homeAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    }

    func testSetKnownKeyRejectsUnknownKey() throws {
        var config = Config.default
        try config.set("refresh.interval", value: "30m")

        XCTAssertEqual(config.get("refresh.interval"), "30m")
        XCTAssertNil(config.get("refresh.concurrency"))
        XCTAssertNil(config.get("provider.default"))
        XCTAssertNil(config.get("notify.enabled"))
        XCTAssertNil(config.get("security.allow_import_exec"))
        XCTAssertThrowsError(try config.set("provider.default", value: "openrouter"))
        XCTAssertThrowsError(try config.set("refresh.concurrency", value: "2"))
        XCTAssertThrowsError(try config.set("notify.enabled", value: "false"))
        XCTAssertThrowsError(try config.set("security.allow_import_exec", value: "true"))
        XCTAssertThrowsError(try config.set("unknown.key", value: "x"))
    }

    func testRenderedConfigOmitsRemovedConfigKeys() throws {
        let root = try temporaryDirectory()
        let store = ConfigStore(paths: AppPaths(homeDirectory: root))

        let text = store.renderForDisplay(.default)

        XCTAssertFalse(text.contains("allow_import_exec"))
        XCTAssertFalse(text.contains("concurrency"))
        XCTAssertFalse(text.contains("notify"))
        XCTAssertTrue(text.contains("interval"))
        XCTAssertTrue(text.contains("require_https_source"))
    }

    func testLoadsOldProviderConfigButDropsRemovedAIKeys() throws {
        let root = try temporaryDirectory()
        let configFile = root.appendingPathComponent("config.toml")
        try Data(
            """
            [provider]
            default = "openrouter"
            model = "google/gemini-3.5-flash"

            [refresh]
            interval = "30m"
            concurrency = 2

            [security]
            allow_import_exec = false
            require_https_source = true
            allow_plaintext_secret_file = true

            [notify]
            enabled = true
            """.utf8
        ).write(to: configFile)

        let config = try ConfigStore(paths: AppPaths(homeDirectory: root)).load()

        XCTAssertEqual(config.refresh.interval, Duration(minutes: 30))
        XCTAssertNil(config.get("refresh.concurrency"))
        XCTAssertNil(config.get("provider.default"))
        XCTAssertNil(config.get("notify.enabled"))
        XCTAssertNil(config.get("security.allow_plaintext_secret_file"))
    }

    func testInvalidConfigLineReportsLineNumber() throws {
        let root = try temporaryDirectory()
        let configFile = root.appendingPathComponent("config.toml")
        try Data(
            """
            [refresh]
            concurrency 2
            """.utf8
        ).write(to: configFile)

        XCTAssertThrowsError(try ConfigStore(paths: AppPaths(homeDirectory: root)).load()) {
            error in
            let message = String(describing: error)
            XCTAssertTrue(message.contains("line 2"))
            XCTAssertTrue(message.contains("invalid line concurrency 2"))
        }
    }

    func testInvalidConfigValueReportsLineNumber() throws {
        let root = try temporaryDirectory()
        let configFile = root.appendingPathComponent("config.toml")
        try Data(
            """
            [security]
            require_https_source = maybe
            """.utf8
        ).write(to: configFile)

        XCTAssertThrowsError(try ConfigStore(paths: AppPaths(homeDirectory: root)).load()) {
            error in
            let message = String(describing: error)
            XCTAssertTrue(message.contains("line 2"))
            XCTAssertTrue(message.contains("security.require_https_source: invalid value maybe"))
        }
    }

    func testInvalidRefreshIntervalReportsConfigKey() throws {
        let root = try temporaryDirectory()
        let configFile = root.appendingPathComponent("config.toml")
        try Data(
            """
            [refresh]
            interval = "never"
            """.utf8
        ).write(to: configFile)

        XCTAssertThrowsError(try ConfigStore(paths: AppPaths(homeDirectory: root)).load()) {
            error in
            let message = String(describing: error)
            XCTAssertTrue(message.contains("line 2"))
            XCTAssertTrue(message.contains("refresh.interval: invalid value never"))
            XCTAssertFalse(message.contains("duration: invalid value never"))
        }
    }

    func testInvalidConfigLineRedactsSecretLikeContent() throws {
        let root = try temporaryDirectory()
        let configFile = root.appendingPathComponent("config.toml")
        let secret = "sk-or-v1-secret-value"
        try Data(
            """
            [refresh]
            \(secret)
            """.utf8
        ).write(to: configFile)

        XCTAssertThrowsError(try ConfigStore(paths: AppPaths(homeDirectory: root)).load()) {
            error in
            let message = String(describing: error)
            XCTAssertTrue(message.contains("line 2"))
            XCTAssertTrue(message.contains("invalid line [REDACTED]"))
            XCTAssertFalse(message.contains(secret))
        }
    }

    func testInvalidConfigValueRedactsSecretLikeContent() throws {
        let root = try temporaryDirectory()
        let configFile = root.appendingPathComponent("config.toml")
        let secret = "sk-or-v1-secret-value"
        try Data(
            """
            [security]
            require_https_source = \(secret)
            """.utf8
        ).write(to: configFile)

        XCTAssertThrowsError(try ConfigStore(paths: AppPaths(homeDirectory: root)).load()) {
            error in
            let message = String(describing: error)
            XCTAssertTrue(message.contains("line 2"))
            XCTAssertTrue(
                message.contains("security.require_https_source: invalid value [REDACTED]"))
            XCTAssertFalse(message.contains(secret))
        }
    }

    func testSaveFailureRedactsSecretLikePathAndReason() throws {
        let root = try temporaryDirectory().appendingPathComponent("sk-or-v1-secret-value")
        try Data("not a directory".utf8).write(to: root)
        let store = ConfigStore(paths: AppPaths(homeDirectory: root))

        XCTAssertThrowsError(try store.save(.default)) { error in
            let message = String(describing: error)
            XCTAssertTrue(message.contains("config.toml: write failed"))
            XCTAssertFalse(message.contains("sk-or-v1-secret-value"))
        }
    }

    func testUpdateMaxConcurrentDefaultsToThree() {
        XCTAssertEqual(Config.default.update.maxConcurrent, 3)
        XCTAssertEqual(Config.default.get("update.max_concurrent"), "3")
        XCTAssertTrue(Config.knownKeys.contains("update.max_concurrent"))
    }

    func testUpdateMaxConcurrentSetAcceptsValidRange() throws {
        var config = Config.default
        try config.set("update.max_concurrent", value: "1")
        XCTAssertEqual(config.update.maxConcurrent, 1)
        try config.set("update.max_concurrent", value: "8")
        XCTAssertEqual(config.update.maxConcurrent, 8)
    }

    func testUpdateMaxConcurrentRejectsOutOfRangeAndNonInteger() {
        var config = Config.default
        for value in ["0", "9", "-1", "three", "", "3.5"] {
            XCTAssertThrowsError(try config.set("update.max_concurrent", value: value)) { error in
                XCTAssertEqual(
                    error as? ConfigError,
                    .invalidValue(key: "update.max_concurrent", value: value)
                )
            }
        }
        XCTAssertEqual(config.update.maxConcurrent, 3)
    }

    func testUpdateSectionRoundTripsThroughStore() throws {
        let root = try temporaryDirectory()
        let store = ConfigStore(paths: AppPaths(homeDirectory: root))
        var config = Config.default
        try config.set("update.max_concurrent", value: "5")

        try store.save(config)
        let reloaded = try store.load()

        XCTAssertEqual(reloaded.update.maxConcurrent, 5)
        XCTAssertTrue(store.renderForDisplay(config).contains("[update]"))
        XCTAssertTrue(store.renderForDisplay(config).contains("max_concurrent = 5"))
    }

    func testConfigWithoutUpdateSectionFallsBackToDefault() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try """
        [refresh]
        interval = "6h"

        [security]
        require_https_source = true

        """.write(to: paths.configFile, atomically: true, encoding: .utf8)

        let config = try ConfigStore(paths: paths).load()

        XCTAssertEqual(config.update.maxConcurrent, 3)
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("updatebar-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
