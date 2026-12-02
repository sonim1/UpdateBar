import UpdateBarTestSupport
import XCTest

@testable import UpdateBarCore

final class RegistryServiceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800)

    func testCheckUpdatesStateForOneSelectedItem() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        try stores.manifest.save(
            manifest(items: [
                recipe(
                    id: "tool-one", currentCommand: "tool-one current",
                    latestCommand: "tool-one latest"),
                recipe(
                    id: "tool-two", currentCommand: "tool-two current",
                    latestCommand: "tool-two latest"),
            ]))
        let commands = MockCommandExecutor(results: [
            "tool-one current": CommandResult(exitCode: 0, stdout: "tool 1.0.0", stderr: ""),
            "tool-one latest": CommandResult(exitCode: 0, stdout: "tool 1.1.0", stderr: ""),
            "tool-two current": CommandResult(exitCode: 0, stdout: "tool 2.0.0", stderr: ""),
            "tool-two latest": CommandResult(exitCode: 0, stdout: "tool 2.1.0", stderr: ""),
        ])
        let service = registryService(paths: paths, commands: commands)

        let results = try service.check(ids: ["tool-one"], force: false)
        let state = try stores.state.load()

        XCTAssertEqual(results.map(\.id), ["tool-one"])
        XCTAssertEqual(results.first?.status, .outdated)
        XCTAssertEqual(state.items["tool-one"]?.current, "1.0.0")
        XCTAssertEqual(state.items["tool-one"]?.latest, "1.1.0")
        XCTAssertNil(state.items["tool-two"])
        XCTAssertEqual(commands.commands.map(\.command), ["tool-one current", "tool-one latest"])
    }

    func testCheckUpdatesAllEnabledTrustedItems() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        try stores.manifest.save(
            manifest(items: [
                recipe(id: "alpha", currentCommand: "alpha current", latestCommand: "alpha latest"),
                recipe(id: "beta", currentCommand: "beta current", latestCommand: "beta latest"),
            ]))
        let commands = MockCommandExecutor(results: [
            "alpha current": CommandResult(exitCode: 0, stdout: "alpha 1.0.0", stderr: ""),
            "alpha latest": CommandResult(exitCode: 0, stdout: "alpha 1.0.0", stderr: ""),
            "beta current": CommandResult(exitCode: 0, stdout: "beta 1.0.0", stderr: ""),
            "beta latest": CommandResult(exitCode: 0, stdout: "beta 1.2.0", stderr: ""),
        ])
        let service = registryService(paths: paths, commands: commands)

        let results = try service.check()

        XCTAssertEqual(results.map(\.id), ["alpha", "beta"])
        XCTAssertEqual(results.map(\.status), [.ok, .outdated])
        XCTAssertEqual(commands.commands.count, 4)
    }

    func testCheckSkipsDisabledItemsWithoutRunningCommands() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        var disabled = recipe(
            id: "disabled", currentCommand: "disabled current", latestCommand: "disabled latest")
        disabled.enabled = false
        try stores.manifest.save(manifest(items: [disabled]))
        let commands = MockCommandExecutor(results: [:])
        let service = registryService(paths: paths, commands: commands)

        let results = try service.check()
        let state = try stores.state.load()

        XCTAssertEqual(results.first?.status, .disabled)
        XCTAssertEqual(state.items["disabled"]?.status, .disabled)
        XCTAssertTrue(commands.commands.isEmpty)
    }

    func testCheckMarksPinnedItemsWithoutRunningCommands() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        var pinned = recipe(
            id: "pinned", currentCommand: "pinned current", latestCommand: "pinned latest")
        pinned.pin = "1.0.0"
        try stores.manifest.save(manifest(items: [pinned]))
        let commands = MockCommandExecutor(results: [:])
        let service = registryService(paths: paths, commands: commands)

        let results = try service.check()
        let state = try stores.state.load()

        XCTAssertEqual(results.first?.status, .pinned)
        XCTAssertEqual(state.items["pinned"]?.status, .pinned)
        XCTAssertTrue(commands.commands.isEmpty)
    }

    func testCheckReturnsItemErrorWithoutFailingOtherItems() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        try stores.manifest.save(
            manifest(items: [
                recipe(
                    id: "broken", currentCommand: "broken current", latestCommand: "broken latest"),
                recipe(id: "good", currentCommand: "good current", latestCommand: "good latest"),
            ]))
        let githubToken = "ghp_1234567890abcdefghijklmnopqrstuvwxyz"
        let commands = MockCommandExecutor(results: [
            "broken current": CommandResult(
                exitCode: 7, stdout: "", stderr: "boom sk-or-v1-secret \(githubToken)"),
            "good current": CommandResult(exitCode: 0, stdout: "good 1.0.0", stderr: ""),
            "good latest": CommandResult(exitCode: 0, stdout: "good 1.0.0", stderr: ""),
        ])
        let service = registryService(paths: paths, commands: commands)

        let results = try service.check()
        let state = try stores.state.load()

        XCTAssertEqual(results.map(\.id), ["broken", "good"])
        XCTAssertEqual(results.map(\.status), [.error, .ok])
        XCTAssertEqual(state.items["broken"]?.status, .error)
        XCTAssertEqual(state.items["good"]?.status, .ok)
        XCTAssertFalse(results[0].error?.contains("sk-or-v1-secret") ?? true)
        XCTAssertFalse(results[0].error?.contains(githubToken) ?? true)
        XCTAssertFalse(state.items["broken"]?.error?.contains("sk-or-v1-secret") ?? true)
        XCTAssertFalse(state.items["broken"]?.error?.contains(githubToken) ?? true)
    }

    func testCheckReportsMissingCheckFileWithReadableError() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        var item = recipe(
            id: "file-tool", currentCommand: "unused", latestCommand: "file-tool latest")
        let missingPath = root.appendingPathComponent("missing-version.txt").path
        item.check = .file(path: missingPath)
        TestApprovals.approveAllCommands(in: &item)
        try stores.manifest.save(manifest(items: [item]))
        let commands = MockCommandExecutor(results: [
            "file-tool latest": CommandResult(exitCode: 0, stdout: "file-tool 1.1.0", stderr: "")
        ])
        let service = registryService(paths: paths, commands: commands)

        let results = try service.check()
        let state = try stores.state.load()
        let error = try XCTUnwrap(results.first?.error)

        XCTAssertEqual(results.first?.status, .error)
        XCTAssertEqual(state.items["file-tool"]?.status, .error)
        XCTAssertTrue(error.contains("check.file not readable"))
        XCTAssertTrue(error.contains(missingPath))
        XCTAssertFalse(error.contains("Error Domain"))
        XCTAssertFalse(error.contains("NSCocoaErrorDomain"))
    }

    func testCheckFileAcceptsRegularFileAtLimitAndRejectsLargerOrSpecialFiles() throws {
        let root = try temporaryDirectory()
        let path = root.appendingPathComponent("version")
        let size = 4 * 1024 * 1024
        try Data(repeating: 32, count: size).write(to: path)
        XCTAssertEqual(try VersionInput.readFile(at: path.path).count, size)
        try Data(repeating: 32, count: size + 1).write(to: path)
        XCTAssertThrowsError(try VersionInput.readFile(at: path.path)) { error in
            XCTAssertEqual(String(describing: error), "version input exceeds 4 MiB")
        }
        XCTAssertThrowsError(try VersionInput.readFile(at: "/dev/null")) { error in
            XCTAssertEqual(error as? RegistryError, .checkFileNotReadable("/dev/null"))
        }
    }

    func testFileCheckExpandsTildeUsingHomeEnvironment() throws {
        let userHome = try temporaryDirectory()

        let versionFile = userHome.appendingPathComponent(".tool-version")
        try "tool 1.2.3\n".write(to: versionFile, atomically: true, encoding: .utf8)

        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        var item = recipe(
            id: "tool", currentCommand: "unused current", latestCommand: "tool latest")
        item.check = .file(path: "~/.tool-version")
        TestApprovals.approveAllCommands(in: &item)
        try stores.manifest.save(manifest(items: [item]))
        let commands = MockCommandExecutor(results: [
            "tool latest": CommandResult(exitCode: 0, stdout: "tool 1.2.3", stderr: "")
        ])
        let service = registryService(
            paths: paths, commands: commands, environment: ["HOME": userHome.path])

        let results = try service.check()

        XCTAssertEqual(results.first?.current, "1.2.3")
        XCTAssertEqual(results.first?.status, .ok)
    }

    func testCheckReportsVersionParseFailureWithReadableError() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        try stores.manifest.save(
            manifest(items: [
                recipe(
                    id: "parse-tool", currentCommand: "parse-tool current",
                    latestCommand: "parse-tool latest")
            ]))
        let commands = MockCommandExecutor(results: [
            "parse-tool current": CommandResult(exitCode: 0, stdout: "no version here", stderr: "")
        ])
        let service = registryService(paths: paths, commands: commands)

        let results = try service.check()
        let error = try XCTUnwrap(results.first?.error)

        XCTAssertEqual(results.first?.status, .error)
        XCTAssertTrue(error.contains("version_parse.regex did not match"))
        XCTAssertFalse(error.contains("missingMatch"))
    }

    func testCheckKeepsObservedCurrentVersionWhenLatestFails() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        try stores.manifest.save(
            manifest(items: [
                recipe(
                    id: "partial-tool", currentCommand: "partial-tool current",
                    latestCommand: "partial-tool latest")
            ]))
        let commands = MockCommandExecutor(results: [
            "partial-tool current": CommandResult(
                exitCode: 0, stdout: "partial-tool 1.0.0", stderr: ""),
            "partial-tool latest": CommandResult(
                exitCode: 1, stdout: "", stderr: "latest unavailable"),
        ])
        let service = registryService(paths: paths, commands: commands)

        let results = try service.check()
        let state = try stores.state.load()
        let error = try XCTUnwrap(results.first?.error)

        XCTAssertEqual(results.first?.status, .error)
        XCTAssertEqual(results.first?.current, "1.0.0")
        XCTAssertTrue(error.contains("latest.cmd exited 1"))
        XCTAssertEqual(state.items["partial-tool"]?.current, "1.0.0")
    }

    func testCheckHonorsTTLUnlessForced() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        try stores.manifest.save(
            manifest(items: [
                recipe(
                    id: "cached", currentCommand: "cached current", latestCommand: "cached latest")
            ]))
        try stores.state.save(
            State(
                schemaVersion: 1, generatedAt: now,
                items: [
                    "cached": ItemState(
                        current: "1.0.0",
                        latest: "1.1.0",
                        status: .outdated,
                        lastChecked: now.addingTimeInterval(-60),
                        error: nil,
                        backoffUntil: nil
                    )
                ]))
        let commands = MockCommandExecutor(results: [
            "cached current": CommandResult(exitCode: 0, stdout: "cached 1.1.0", stderr: ""),
            "cached latest": CommandResult(exitCode: 0, stdout: "cached 1.1.0", stderr: ""),
        ])
        let service = registryService(paths: paths, commands: commands)

        let cached = try service.check(ids: ["cached"], force: false)
        XCTAssertEqual(cached.first?.status, .outdated)
        XCTAssertTrue(commands.commands.isEmpty)

        let forced = try service.check(ids: ["cached"], force: true)
        XCTAssertEqual(forced.first?.status, .ok)
        XCTAssertEqual(commands.commands.map(\.command), ["cached current", "cached latest"])
    }

    func testCheckRejectsFutureCacheTimesAndHonorsTTLBoundaries() throws {
        let ttl = TimeInterval(Config.default.refresh.interval.seconds)
        let cases: [(age: TimeInterval, cached: Bool)] = [
            (-60, false), (0, true), (ttl - 1, true), (ttl, false), (ttl + 1, false),
        ]
        for entry in cases {
            let root = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let paths = AppPaths(homeDirectory: root)
            try ManifestStore(paths: paths).save(
                manifest(items: [
                    recipe(
                        id: "cached", currentCommand: "cached current",
                        latestCommand: "cached latest")
                ]))
            try StateStore(paths: paths).save(
                State(
                    schemaVersion: 1, generatedAt: now,
                    items: [
                        "cached": ItemState(
                            current: "1.0.0", latest: "1.1.0", status: .outdated,
                            lastChecked: now.addingTimeInterval(-entry.age), error: nil,
                            backoffUntil: nil
                        )
                    ]
                ))
            let commands = MockCommandExecutor(results: [
                "cached current": CommandResult(exitCode: 0, stdout: "cached 1.1.0", stderr: ""),
                "cached latest": CommandResult(exitCode: 0, stdout: "cached 1.1.0", stderr: ""),
            ])

            let results = try registryService(paths: paths, commands: commands).check(force: false)

            XCTAssertEqual(
                results.first?.status, entry.cached ? .outdated : .ok, "age=\(entry.age)")
            XCTAssertEqual(commands.commands.count, entry.cached ? 0 : 2, "age=\(entry.age)")
        }
    }

    func testCheckMarksUnapprovedCommandRecipeAsUntrusted() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        var item = recipe(
            id: "unsafe", currentCommand: "unsafe current", latestCommand: "unsafe latest")
        item.trust.approvedCommands = [:]
        try stores.manifest.save(manifest(items: [item]))
        let commands = MockCommandExecutor(results: [:])
        let service = registryService(paths: paths, commands: commands)

        let results = try service.check()
        let state = try stores.state.load()

        XCTAssertEqual(results.first?.status, .untrusted)
        XCTAssertEqual(state.items["unsafe"]?.status, .untrusted)
        XCTAssertTrue(commands.commands.isEmpty)
    }

    func testCheckDoesNotLaunchRevokedCommandAfterEarlierCommandBlocks() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        try stores.manifest.save(
            manifest(items: [
                recipe(id: "alpha", currentCommand: "alpha current", latestCommand: "alpha latest"),
                recipe(id: "beta", currentCommand: "beta current", latestCommand: "beta latest"),
            ]))
        let commands = BlockingRegistryCommandLauncher(
            blockedCommand: "alpha current",
            results: registryCommandResults(ids: ["alpha", "beta"])
        )
        let finished = DispatchSemaphore(value: 0)
        let result = LockedCheckResult()
        let checker = SendableRegistryService(
            registryService(paths: paths, commands: commands))
        DispatchQueue.global().async {
            defer { finished.signal() }
            result.store(Result { try checker.value.check(force: true) })
        }

        XCTAssertEqual(commands.waitEntered.wait(timeout: .now() + 1), .success)
        _ = try registryService(paths: paths, commands: commands).revokeApproval(
            id: "beta", field: "check.cmd")
        commands.allowWait.signal()
        XCTAssertEqual(finished.wait(timeout: .now() + 1), .success)

        XCTAssertFalse(commands.startedCommands.contains("beta current"))
        XCTAssertEqual(try result.get().get().last?.status, .untrusted)
    }

    func testCheckDoesNotLaunchCommandDisabledOrPinnedWhileEarlierCommandBlocks() throws {
        for (expectedStatus, mutate) in [
            (
                ItemStatus.disabled,
                { (service: RegistryService) in
                    _ = try service.setEnabled(id: "beta", enabled: false)
                }
            ),
            (
                ItemStatus.pinned,
                { (service: RegistryService) in
                    _ = try service.pin(id: "beta", version: "1.0.0")
                }
            ),
        ] {
            let root = try temporaryDirectory()
            let paths = AppPaths(homeDirectory: root)
            let stores = Stores(paths: paths)
            try stores.manifest.save(
                manifest(items: [
                    recipe(
                        id: "alpha", currentCommand: "alpha current",
                        latestCommand: "alpha latest"),
                    recipe(
                        id: "beta", currentCommand: "beta current",
                        latestCommand: "beta latest"),
                ]))
            let commands = BlockingRegistryCommandLauncher(
                blockedCommand: "alpha current",
                results: registryCommandResults(ids: ["alpha", "beta"])
            )
            let finished = DispatchSemaphore(value: 0)
            let result = LockedCheckResult()
            let service = registryService(paths: paths, commands: commands)
            let checker = SendableRegistryService(service)
            DispatchQueue.global().async {
                defer { finished.signal() }
                result.store(Result { try checker.value.check(force: true) })
            }

            XCTAssertEqual(commands.waitEntered.wait(timeout: .now() + 1), .success)
            try mutate(service)
            commands.allowWait.signal()
            XCTAssertEqual(finished.wait(timeout: .now() + 1), .success)

            XCTAssertFalse(commands.startedCommands.contains("beta current"))
            XCTAssertEqual(try result.get().get().last?.status, expectedStatus)
        }
    }

    func testCheckDoesNotLaunchStaleLatestCommandAfterCurrentBlocks() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        try stores.manifest.save(
            manifest(items: [
                recipe(id: "tool", currentCommand: "tool current", latestCommand: "tool latest")
            ]))
        let commands = BlockingRegistryCommandLauncher(
            blockedCommand: "tool current",
            results: registryCommandResults(ids: ["tool"])
        )
        let finished = DispatchSemaphore(value: 0)
        let result = LockedCheckResult()
        let checker = SendableRegistryService(
            registryService(paths: paths, commands: commands))
        DispatchQueue.global().async {
            defer { finished.signal() }
            result.store(Result { try checker.value.check(force: true) })
        }

        XCTAssertEqual(commands.waitEntered.wait(timeout: .now() + 1), .success)
        _ = try registryService(paths: paths, commands: commands).revokeApproval(
            id: "tool", field: "latest.cmd")
        commands.allowWait.signal()
        XCTAssertEqual(finished.wait(timeout: .now() + 1), .success)

        XCTAssertFalse(commands.startedCommands.contains("tool latest"))
        XCTAssertEqual(try result.get().get().first?.status, .untrusted)
    }

    func testCheckHoldsManifestLockThroughStartButNotCommandWait() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        try stores.manifest.save(
            manifest(items: [
                recipe(id: "tool", currentCommand: "tool current", latestCommand: "tool latest")
            ]))
        let commands = StartBoundaryRegistryCommandLauncher()
        let checker = SendableRegistryService(
            registryService(paths: paths, commands: commands))
        let checkFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            defer { checkFinished.signal() }
            _ = try? checker.value.check(force: true)
        }

        XCTAssertEqual(commands.startEntered.wait(timeout: .now() + 1), .success)
        let revokeFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            defer { revokeFinished.signal() }
            _ = try? checker.value.revokeApproval(id: "tool", field: "check.cmd")
        }
        XCTAssertEqual(revokeFinished.wait(timeout: .now() + 0.1), .timedOut)

        commands.allowStart.signal()
        XCTAssertEqual(commands.waitEntered.wait(timeout: .now() + 1), .success)
        XCTAssertEqual(revokeFinished.wait(timeout: .now() + 1), .success)
        XCTAssertEqual(checkFinished.wait(timeout: .now() + 0.1), .timedOut)

        commands.allowWait.signal()
        XCTAssertEqual(checkFinished.wait(timeout: .now() + 1), .success)
    }

    func testCheckReleasesStateLockWhileCurrentWaitsAndPreservesConcurrentState() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        try stores.manifest.save(
            manifest(items: [
                recipe(id: "tool", currentCommand: "tool current", latestCommand: "tool latest")
            ]))
        let commands = BlockingRegistryCommandLauncher(
            blockedCommand: "tool current",
            results: registryCommandResults(ids: ["tool"])
        )
        let checkFinished = DispatchSemaphore(value: 0)
        let checker = SendableRegistryService(
            registryService(paths: paths, commands: commands))
        DispatchQueue.global().async {
            defer { checkFinished.signal() }
            _ = try? checker.value.check(force: true)
        }
        XCTAssertEqual(commands.waitEntered.wait(timeout: .now() + 1), .success)

        let stateWriteFinished = DispatchSemaphore(value: 0)
        let testRoot = root
        let testNow = now
        DispatchQueue.global().async {
            defer { stateWriteFinished.signal() }
            let stateStore = StateStore(paths: AppPaths(homeDirectory: testRoot))
            try? stateStore.withExclusiveLock {
                var state = try stateStore.loadExistingOrEmpty(now: testNow)
                state.items["unrelated"] = ItemState(
                    current: "2.0.0", latest: "2.0.0", status: .ok,
                    lastChecked: testNow, error: nil, backoffUntil: nil)
                state.items["tool"] = ItemState(
                    current: "9.0.0", latest: "9.0.0", status: .ok,
                    lastChecked: testNow, error: nil, backoffUntil: nil)
                try stateStore.save(state)
            }
        }
        XCTAssertEqual(stateWriteFinished.wait(timeout: .now() + 1), .success)
        commands.allowWait.signal()
        XCTAssertEqual(checkFinished.wait(timeout: .now() + 1), .success)

        let state = try stores.state.load()
        XCTAssertEqual(state.items["tool"]?.current, "9.0.0")
        XCTAssertEqual(state.items["unrelated"]?.current, "2.0.0")
    }

    func testCheckDoesNotResurrectRecipeRemovedWhileCommandWaits() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        try stores.manifest.save(
            manifest(items: [
                recipe(id: "tool", currentCommand: "tool current", latestCommand: "tool latest")
            ]))
        let commands = BlockingRegistryCommandLauncher(
            blockedCommand: "tool current",
            results: registryCommandResults(ids: ["tool"])
        )
        let finished = DispatchSemaphore(value: 0)
        let checker = SendableRegistryService(
            registryService(paths: paths, commands: commands))
        DispatchQueue.global().async {
            defer { finished.signal() }
            _ = try? checker.value.check(force: true)
        }
        XCTAssertEqual(commands.waitEntered.wait(timeout: .now() + 1), .success)

        try stores.manifest.withExclusiveLock {
            var current = try stores.manifest.loadExistingOrEmpty(now: now)
            current = current.removing(id: "tool")
            try stores.manifest.save(current)
        }
        commands.allowWait.signal()
        XCTAssertEqual(finished.wait(timeout: .now() + 1), .success)

        XCTAssertNil(try stores.state.loadExistingOrEmpty(now: now).items["tool"])
        XCTAssertFalse(commands.startedCommands.contains("tool latest"))
    }

    func testCheckDoesNotPersistOrLaunchCommandsForRecipeReplacedWhileCurrentWaits() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        try stores.manifest.save(
            manifest(items: [
                recipe(id: "tool", currentCommand: "tool current", latestCommand: "tool latest")
            ]))
        let commands = BlockingRegistryCommandLauncher(
            blockedCommand: "tool current",
            results: registryCommandResults(ids: ["tool"])
        )
        let finished = DispatchSemaphore(value: 0)
        let checker = SendableRegistryService(
            registryService(paths: paths, commands: commands))
        DispatchQueue.global().async {
            defer { finished.signal() }
            _ = try? checker.value.check(force: true)
        }
        XCTAssertEqual(commands.waitEntered.wait(timeout: .now() + 1), .success)

        let replacement = recipe(
            id: "tool", currentCommand: "replacement current",
            latestCommand: "replacement latest")
        _ = try registryService(paths: paths, commands: commands).addRecipe(
            replacement, replace: true)
        commands.allowWait.signal()
        XCTAssertEqual(finished.wait(timeout: .now() + 1), .success)

        XCTAssertNil(try stores.state.loadExistingOrEmpty(now: now).items["tool"])
        XCTAssertFalse(commands.startedCommands.contains("tool latest"))
        XCTAssertFalse(commands.startedCommands.contains("replacement latest"))
    }

    func testApprovalsReturnsSortedCommandApprovalStatuses() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        var item = recipe(id: "tool", currentCommand: "tool current", latestCommand: "tool latest")
        item.update.cwd = "/tmp/tool"
        item.trust.approvedCommands = [:]
        TestApprovals.approveAllCommands(in: &item)
        try stores.manifest.save(manifest(items: [item]))
        let service = registryService(paths: paths, commands: MockCommandExecutor(results: [:]))

        let approvals = try service.approvals(id: "tool")

        XCTAssertEqual(approvals.map(\.field), ["check.cmd", "latest.cmd", "update.cmd"])
        XCTAssertTrue(approvals.allSatisfy(\.approved))
        XCTAssertEqual(approvals.first { $0.field == "check.cmd" }?.command, "tool current")
        XCTAssertEqual(approvals.first { $0.field == "update.cmd" }?.cwd, "/tmp/tool")
    }

    func testApproveExpectedFingerprintRejectsChangedWorkingDirectoryWithoutSaving() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        var item = recipe(id: "tool", currentCommand: "tool current", latestCommand: "tool latest")
        item.trust = Trust(level: .untrusted, approvedCommands: [:])
        item.update.cwd = "/tmp/reviewed"
        try stores.manifest.save(manifest(items: [item]))
        let commands = MockCommandExecutor(results: [:])
        let service = registryService(paths: paths, commands: commands)
        let reviewed = try XCTUnwrap(
            service.approvals(id: item.id).first { $0.field == "update.cmd" })
        item.update.cwd = "/tmp/replacement"
        _ = try service.addRecipe(item, replace: true)
        let before = try Data(contentsOf: paths.manifestFile)

        XCTAssertThrowsError(
            try service.approve(
                id: item.id, field: reviewed.field, expectedFingerprint: reviewed.fingerprint)
        ) { error in
            guard case RegistryError.commandChanged("update.cmd") = error else {
                return XCTFail("expected command changed, got \(error)")
            }
        }

        XCTAssertEqual(try Data(contentsOf: paths.manifestFile), before)
        let stored = try XCTUnwrap(stores.manifest.load().item(id: item.id))
        XCTAssertFalse(TrustPolicy.isApproved(stored, field: "update.cmd"))
        XCTAssertTrue(commands.commands.isEmpty)
    }

    func testApproveRejectsInvalidManifestWithoutSavingApproval() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        var item = recipe(id: "tool", currentCommand: "tool current", latestCommand: "tool latest")
        item.update.cmd = "OPENROUTER_API_KEY=sk-or-v1-secret-value tool update"
        item.trust.approvedCommands = [:]
        try stores.manifest.save(manifest(items: [item]))
        let service = registryService(paths: paths, commands: MockCommandExecutor(results: [:]))

        XCTAssertThrowsError(try service.approve(id: "tool", field: "update.cmd")) { error in
            guard case RegistryError.invalidManifest(let errors) = error else {
                return XCTFail("expected invalid manifest, got \(error)")
            }
            XCTAssertTrue(errors.contains("items[0].update.cmd: must not contain literal secrets"))
        }
        let stored = try XCTUnwrap(stores.manifest.loadExistingOrEmpty().item(id: "tool"))
        XCTAssertNil(stored.trust.approvedCommands["update.cmd"])
    }

    func testRegistryErrorDescriptionsRedactSecretLikeValues() {
        let secret = "sk-or-v1-secret-value"
        let errors: [RegistryError] = [
            .itemNotFound(secret),
            .missingCurrentVersion(secret),
            .duplicateItem(secret),
            .invalidManifest(["bad value \(secret)"]),
            .commandFailed("stderr \(secret)"),
            .commandFieldNotFound(secret),
            .commandChanged(secret),
            .checkFileNotReadable("/tmp/\(secret)"),
        ]

        for error in errors {
            let message = String(describing: error)
            XCTAssertTrue(message.contains("[REDACTED]"), "\(error)")
            XCTAssertFalse(message.contains(secret), "\(error)")
        }
    }

    func testCheckEmitsProgressEventsFromCoreContract() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        try stores.manifest.save(
            manifest(items: [
                recipe(id: "tool", currentCommand: "tool current", latestCommand: "tool latest")
            ]))
        let commands = MockCommandExecutor(results: [
            "tool current": CommandResult(exitCode: 0, stdout: "tool 1.0.0", stderr: ""),
            "tool latest": CommandResult(exitCode: 0, stdout: "tool 1.1.0", stderr: ""),
        ])
        let service = registryService(paths: paths, commands: commands)
        var events: [CheckProgressEvent] = []

        let results = try service.check { event in
            events.append(event)
        }

        XCTAssertEqual(results.map(\.status), [.outdated])
        XCTAssertEqual(events.map(\.phase), [.itemStarted, .itemFinished])
        XCTAssertEqual(events.map(\.id), ["tool", "tool"])
        XCTAssertNil(events[0].result)
        XCTAssertEqual(events[1].result?.status, .outdated)
    }

    func testAddRecipeCreatesFreshManifestWithInjectedClock() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let service = registryService(paths: paths, commands: MockCommandExecutor(results: [:]))

        let outcome = try service.addRecipe(
            recipe(id: "tool", currentCommand: "tool current", latestCommand: "tool latest"),
            replace: false
        )
        let stored = try ManifestStore(paths: paths).load()

        XCTAssertEqual(outcome, .added)
        XCTAssertEqual(stored.provenance.createdAt, now)
        XCTAssertEqual(stored.provenance.updatedAt, now)
        XCTAssertEqual(stored.items.map(\.id), ["tool"])
    }

    func testAddRecipeValidatesExistingManifestBeforeDuplicateLookup() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        var existing = recipe(
            id: "tool", currentCommand: "tool current", latestCommand: "tool latest")
        existing.update.cmd = "OPENROUTER_API_KEY=sk-or-v1-secret-value tool update"
        try stores.manifest.save(manifest(items: [existing]))
        let service = registryService(paths: paths, commands: MockCommandExecutor(results: [:]))

        XCTAssertThrowsError(
            try service.addRecipe(
                recipe(id: "tool", currentCommand: "new current", latestCommand: "new latest"),
                replace: false
            )
        ) { error in
            guard case RegistryError.invalidManifest(let errors) = error else {
                return XCTFail("expected invalid manifest, got \(error)")
            }
            XCTAssertTrue(errors.contains("items[0].update.cmd: must not contain literal secrets"))
        }
    }

    func testImportManifestCreatesFreshManifestWithInjectedClock() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let service = registryService(paths: paths, commands: MockCommandExecutor(results: [:]))

        let summary = try service.importManifest(
            manifest(items: [
                recipe(id: "tool", currentCommand: "tool current", latestCommand: "tool latest")
            ]),
            replace: false
        )
        let stored = try ManifestStore(paths: paths).load()

        XCTAssertEqual(summary.added, ["tool"])
        XCTAssertEqual(stored.provenance.createdAt, now)
        XCTAssertEqual(stored.provenance.updatedAt, now)
        XCTAssertEqual(stored.items.map(\.id), ["tool"])
    }

    func testImportManifestValidatesExistingManifestBeforeDuplicateLookup() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let stores = Stores(paths: paths)
        var existing = recipe(
            id: "tool", currentCommand: "tool current", latestCommand: "tool latest")
        existing.update.cmd = "OPENROUTER_API_KEY=sk-or-v1-secret-value tool update"
        try stores.manifest.save(manifest(items: [existing]))
        let service = registryService(paths: paths, commands: MockCommandExecutor(results: [:]))

        XCTAssertThrowsError(
            try service.importManifest(
                manifest(items: [
                    recipe(id: "tool", currentCommand: "new current", latestCommand: "new latest")
                ]),
                replace: false
            )
        ) { error in
            guard case RegistryError.invalidManifest(let errors) = error else {
                return XCTFail("expected invalid manifest, got \(error)")
            }
            XCTAssertTrue(errors.contains("items[0].update.cmd: must not contain literal secrets"))
        }
    }

    private func registryService(
        paths: AppPaths,
        commands: any CommandLaunching,
        environment: [String: String] = [:]
    ) -> RegistryService {
        RegistryService(
            manifestStore: ManifestStore(paths: paths),
            stateStore: StateStore(paths: paths),
            config: Config.default,
            httpClient: MockHTTPClient(responses: [:]),
            commandRunner: commands,
            now: { self.now },
            environment: environment,
            historyStore: HistoryStore(paths: paths)
        )
    }

    private func registryCommandResults(ids: [String]) -> [String: CommandResult] {
        Dictionary(
            uniqueKeysWithValues: ids.flatMap { id in
                [
                    (
                        "\(id) current",
                        CommandResult(exitCode: 0, stdout: "\(id) 1.0.0", stderr: "")
                    ),
                    ("\(id) latest", CommandResult(exitCode: 0, stdout: "\(id) 1.0.0", stderr: "")),
                ]
            })
    }

    private func manifest(items: [Recipe]) -> Manifest {
        Manifest(
            schemaVersion: 1,
            items: items,
            provenance: Provenance(createdBy: "test", createdAt: now, updatedAt: now)
        )
    }

    private func recipe(id: String, currentCommand: String, latestCommand: String) -> Recipe {
        var item = Recipe(
            id: id,
            name: id,
            category: "cli",
            path: nil,
            source: Source(kind: .custom, ref: id, branch: nil),
            versionScheme: .semver,
            check: .command(currentCommand),
            latest: LatestSpec(strategy: .cmd, cmd: latestCommand, pattern: nil),
            versionParse: .regex("([0-9]+\\.[0-9]+\\.[0-9]+)"),
            update: UpdateSpec(cmd: "\(id) update", cwd: nil),
            pin: nil,
            enabled: true,
            trust: Trust(level: .trusted, approvedCommands: [:])
        )
        TestApprovals.approveAllCommands(in: &item)
        return item
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("updatebar-registry-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private struct Stores {
        var manifest: ManifestStore
        var state: StateStore

        init(paths: AppPaths) {
            manifest = ManifestStore(paths: paths)
            state = StateStore(paths: paths)
        }
    }
}

private final class BlockingRegistryCommandLauncher: CommandLaunching, @unchecked Sendable {
    let waitEntered = DispatchSemaphore(value: 0)
    let allowWait = DispatchSemaphore(value: 0)
    private let blockedCommand: String
    private let results: [String: CommandResult]
    private let lock = NSLock()
    private var started: [String] = []

    init(blockedCommand: String, results: [String: CommandResult]) {
        self.blockedCommand = blockedCommand
        self.results = results
    }

    var startedCommands: [String] {
        lock.withLock { started }
    }

    func prepare(_ command: ShellCommand, policy: ExecutionPolicy) throws -> any PreparedCommand {
        BlockingRegistryPreparedCommand(owner: self, command: command.command)
    }

    fileprivate func start(_ command: String) throws -> any RunningCommand {
        let result = try XCTUnwrap(results[command])
        lock.withLock { started.append(command) }
        return BlockingRegistryRunningCommand(
            owner: command == blockedCommand ? self : nil,
            result: result
        )
    }
}

private struct BlockingRegistryPreparedCommand: PreparedCommand {
    let owner: BlockingRegistryCommandLauncher
    let command: String

    func start() throws -> any RunningCommand {
        try owner.start(command)
    }
}

private struct BlockingRegistryRunningCommand: RunningCommand {
    let owner: BlockingRegistryCommandLauncher?
    let result: CommandResult

    func wait() throws -> CommandResult {
        if let owner {
            owner.waitEntered.signal()
            owner.allowWait.wait()
        }
        return result
    }
}

private final class LockedCheckResult: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Result<[CheckResult], Error>?

    func store(_ value: Result<[CheckResult], Error>) {
        lock.withLock { self.value = value }
    }

    func get() throws -> Result<[CheckResult], Error> {
        try XCTUnwrap(lock.withLock { value })
    }
}

private final class StartBoundaryRegistryCommandLauncher: CommandLaunching, @unchecked Sendable {
    let startEntered = DispatchSemaphore(value: 0)
    let allowStart = DispatchSemaphore(value: 0)
    let waitEntered = DispatchSemaphore(value: 0)
    let allowWait = DispatchSemaphore(value: 0)

    func prepare(_ command: ShellCommand, policy: ExecutionPolicy) throws -> any PreparedCommand {
        StartBoundaryRegistryPreparedCommand(owner: self, command: command.command)
    }
}

private struct StartBoundaryRegistryPreparedCommand: PreparedCommand {
    let owner: StartBoundaryRegistryCommandLauncher
    let command: String

    func start() throws -> any RunningCommand {
        if command == "tool current" {
            owner.startEntered.signal()
            owner.allowStart.wait()
            return StartBoundaryRegistryRunningCommand(owner: owner)
        }
        return BlockingRegistryRunningCommand(
            owner: nil,
            result: CommandResult(exitCode: 0, stdout: "tool 1.0.0", stderr: "")
        )
    }
}

private struct StartBoundaryRegistryRunningCommand: RunningCommand {
    let owner: StartBoundaryRegistryCommandLauncher

    func wait() throws -> CommandResult {
        owner.waitEntered.signal()
        owner.allowWait.wait()
        return CommandResult(exitCode: 0, stdout: "tool 1.0.0", stderr: "")
    }
}

private final class SendableRegistryService: @unchecked Sendable {
    let value: RegistryService

    init(_ value: RegistryService) {
        self.value = value
    }
}
