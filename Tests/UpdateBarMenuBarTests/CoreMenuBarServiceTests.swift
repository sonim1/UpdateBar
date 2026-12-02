import Foundation
import UpdateBarCore
import UpdateBarMenuBar
import UpdateBarTestSupport
import XCTest

final class CoreMenuBarServiceTests: XCTestCase {
    func testPartialConfigUpdateRetainsUnrelatedValuesAndRejectsInvalidBatch() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(homeDirectory: root)
        _ = try ConfigStore(paths: paths).update(["update.max_concurrent": "8"])
        let service: any MenuBarServicing = CoreMenuBarService(paths: paths)

        let result = try service.updateConfig(["refresh.interval": "30m"])

        XCTAssertEqual(result.update.maxConcurrent, 8)
        XCTAssertEqual(result.refresh.interval, Duration(minutes: 30))
        XCTAssertThrowsError(
            try service.updateConfig(["refresh.interval": "1h", "schedule.time": "25:00"]))
        XCTAssertEqual(try service.loadConfig(), result)
    }

    private let now = Date(timeIntervalSince1970: 1_800)

    func testScheduledModesCheckBeforeUpdatingAndRespectApprovals() throws {
        for mode in ScheduleMode.allCases {
            let root = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let paths = AppPaths(homeDirectory: root)
            var unapproved = recipe(
                id: "blocked", updateCommand: "blocked update", currentCommand: "blocked current")
            unapproved.trust.approvedCommands.removeValue(forKey: "update.cmd")
            try ManifestStore(paths: paths).save(
                manifest(items: [
                    recipe(
                        id: "tool", updateCommand: "tool update", currentCommand: "tool current"),
                    unapproved,
                ]))
            let commands = RecordingCommandRunner(results: [
                "tool current": CommandResult(exitCode: 0, stdout: "1.0.0", stderr: ""),
                "tool latest": CommandResult(exitCode: 0, stdout: "2.0.0", stderr: ""),
                "tool update": CommandResult(exitCode: 0, stdout: "updated", stderr: ""),
                "blocked current": CommandResult(exitCode: 0, stdout: "1.0.0", stderr: ""),
                "blocked latest": CommandResult(exitCode: 0, stdout: "2.0.0", stderr: ""),
            ])
            let service = CoreMenuBarService(paths: paths, commandRunner: commands)

            try service.performScheduledMaintenance(mode: mode)

            let executed = commands.commands.map(\.command)
            if mode == .off {
                XCTAssertTrue(executed.isEmpty)
            } else {
                XCTAssertEqual(Array(executed.prefix(2)), ["tool current", "tool latest"])
                XCTAssertEqual(executed.contains("tool update"), mode == .checkAndUpdate)
            }
            XCTAssertFalse(executed.contains("blocked update"))
            XCTAssertFalse(
                try service.approvals(id: "blocked").first { $0.field == "update.cmd" }!.approved)
        }
    }

    func testStoppedOrCancelledScheduleDoesNotStartUpdates() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(homeDirectory: root)
        try ManifestStore(paths: paths).save(
            manifest(items: [
                recipe(id: "tool", updateCommand: "tool update", currentCommand: "tool current")
            ]))
        let commands = RecordingCommandRunner(results: [
            "tool current": CommandResult(exitCode: 0, stdout: "1.0.0", stderr: ""),
            "tool latest": CommandResult(exitCode: 0, stdout: "2.0.0", stderr: ""),
        ])
        let service = CoreMenuBarService(paths: paths, commandRunner: commands)
        let stop = UpdateStopSignal()
        stop.requestStop()
        try service.performScheduledMaintenance(mode: .checkAndUpdate, stopSignal: stop)
        XCTAssertFalse(commands.commands.map(\.command).contains("tool update"))
        let count = commands.commands.count
        let cancellation = CancellationToken()
        cancellation.cancel()
        try service.performScheduledMaintenance(
            mode: .checkAndUpdate, cancellationToken: cancellation)
        XCTAssertEqual(commands.commands.count, count)
    }

    func testFailedFreshCheckCannotUpdateFromStaleOutdatedState() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(homeDirectory: root)
        try ManifestStore(paths: paths).save(
            manifest(items: [
                recipe(id: "tool", updateCommand: "tool update", currentCommand: "tool current")
            ]))
        try StateStore(paths: paths).save(
            State(
                schemaVersion: 1, generatedAt: now,
                items: [
                    "tool": ItemState(
                        current: "1.0.0", latest: "2.0.0", status: .outdated, lastChecked: now,
                        error: nil, backoffUntil: nil)
                ]))
        let commands = RecordingCommandRunner(results: [
            "tool current": CommandResult(exitCode: 1, stdout: "", stderr: "check failed")
        ])
        let service = CoreMenuBarService(paths: paths, commandRunner: commands)
        try service.performScheduledMaintenance(mode: .checkAndUpdate)
        XCTAssertFalse(commands.commands.map(\.command).contains("tool update"))
        XCTAssertEqual(try service.status().items.first?.status, .error)
    }

    func testCoreServiceScansTheUserHomeInsteadOfTheUpdateBarDataDirectory() throws {
        let root = try temporaryDirectory()
        let dataDirectory = root.appendingPathComponent("data", isDirectory: true)
        let userHome = root.appendingPathComponent("user", isDirectory: true)
        let skillDirectory =
            userHome
            .appendingPathComponent(".codex/skills/live-sync", isDirectory: true)
        try FileManager.default.createDirectory(
            at: skillDirectory,
            withIntermediateDirectories: true
        )
        try Data("# Live Sync\n".utf8).write(
            to: skillDirectory.appendingPathComponent("SKILL.md")
        )
        let testNow = now
        let service = CoreMenuBarService(
            paths: AppPaths(homeDirectory: dataDirectory),
            scanHomeDirectory: userHome,
            now: { testNow }
        )

        let report = try service.scan(category: "codex-skill")

        XCTAssertEqual(report.candidates.map(\.id), ["codex_skill.live-sync"])
        XCTAssertEqual(report.candidates.first?.sourceRef, "~/.codex/skills/live-sync")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dataDirectory.path))
    }

    func testCoreServiceScansRegistersSelectedCandidatesAndSavesConfig() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let commands = MockCommandExecutor(results: [
            ScanService.brewListCommand: CommandResult(
                exitCode: 0,
                stdout: "jq 1.7.1\n",
                stderr: ""
            ),
            ScanService.npmGlobalListCommand: CommandResult(
                exitCode: 0,
                stdout: #"{"dependencies":{}}"#,
                stderr: ""
            ),
            ScanService.knownToolsCommand: CommandResult(exitCode: 0, stdout: "", stderr: ""),
        ])
        let testNow = now
        let service = CoreMenuBarService(paths: paths, commandRunner: commands, now: { testNow })

        let report = try service.scan(category: "shell-utility")
        let summary = try service.registerScannedCandidates(
            report.candidates,
            selectedIDs: ["brew.jq"],
            replace: false
        )
        var config = try service.loadConfig()
        config.refresh.interval = Duration(minutes: 30)
        config.security.requireHTTPSSource = false
        try service.saveConfig(config)

        XCTAssertEqual(report.candidates.map(\.id), ["brew.jq"])
        XCTAssertEqual(summary.added, ["brew.jq"])
        let manifest = try ManifestStore(paths: paths).load()
        let recipe = try XCTUnwrap(manifest.item(id: "brew.jq"))
        XCTAssertTrue(recipe.enabled)
        XCTAssertEqual(recipe.trust.level, .untrusted)
        XCTAssertEqual(recipe.trust.approvedCommands, [:])
        let savedConfig = try ConfigStore(paths: paths).load()
        XCTAssertEqual(savedConfig.refresh.interval, Duration(minutes: 30))
        XCTAssertFalse(savedConfig.security.requireHTTPSSource)
    }

    func testPinControlsPreserveTrackingAndApprovalsAfterPinnedCheck() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(homeDirectory: root)
        let original = recipe(
            id: "tool", updateCommand: "tool update", currentCommand: "tool current")
        try ManifestStore(paths: paths).save(manifest(items: [original]))
        try StateStore(paths: paths).save(
            State(
                schemaVersion: 1, generatedAt: now,
                items: [
                    "tool": ItemState(
                        current: "1.0.0", latest: "1.1.0", status: .outdated,
                        lastChecked: now, error: nil, backoffUntil: nil
                    )
                ]
            )
        )
        let commands = RecordingCommandRunner(results: [:])
        let service = CoreMenuBarService(paths: paths, commandRunner: commands)

        try service.setPinned(id: "tool", pinned: true)
        XCTAssertTrue(try XCTUnwrap(service.status().items.first).pinned)
        try service.checkNow()
        try service.setPinned(id: "tool", pinned: false)
        let snapshot = try service.status()
        XCTAssertFalse(try XCTUnwrap(snapshot.items.first).pinned)
        XCTAssertEqual(snapshot.items.first?.status, .checking)
        try service.setPinned(id: "tool", pinned: true)
        try service.setEnabled(id: "tool", enabled: false)
        try service.setPinned(id: "tool", pinned: false)
        let restored = try XCTUnwrap(ManifestStore(paths: paths).load().item(id: "tool"))
        XCTAssertNil(restored.pin)
        XCTAssertFalse(restored.enabled)
        XCTAssertEqual(restored.trust, original.trust)
        XCTAssertEqual(try service.status().items.first?.status, .disabled)
        XCTAssertTrue(commands.commands.isEmpty)
    }

    func testCoreServiceReadsStatusApprovalsAndRunsUpdate() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        try ManifestStore(paths: paths).save(
            manifest(items: [
                recipe(id: "tool", updateCommand: "tool update", currentCommand: "tool current")
            ]))
        try StateStore(paths: paths).save(
            State(
                schemaVersion: 1, generatedAt: now,
                items: [
                    "tool": ItemState(
                        current: "1.0.0",
                        latest: "1.1.0",
                        status: .outdated,
                        lastChecked: now,
                        error: nil,
                        backoffUntil: nil
                    )
                ]))
        let commands = RecordingCommandRunner(results: [
            "tool update": CommandResult(exitCode: 0, stdout: "updated", stderr: ""),
            "tool current": CommandResult(exitCode: 0, stdout: "tool 1.1.0", stderr: ""),
            "tool latest": CommandResult(exitCode: 0, stdout: "tool 1.1.0", stderr: ""),
        ])
        let testNow = now
        let service = CoreMenuBarService(paths: paths, commandRunner: commands, now: { testNow })

        let status = try service.status(refresh: false)
        let approvals = try service.approvals(id: "tool")
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.configFile.path))
        try service.update(id: "tool")
        let state = try StateStore(paths: paths).load()

        XCTAssertEqual(status.summary.outdated, 1)
        XCTAssertEqual(approvals.map(\.field), ["check.cmd", "latest.cmd", "update.cmd"])
        XCTAssertTrue(approvals.allSatisfy(\.approved))
        XCTAssertEqual(
            commands.commands.map(\.command), ["tool update", "tool current", "tool latest"])
        XCTAssertEqual(state.items["tool"]?.status, .ok)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.configFile.path))
    }

    func testRefreshSnapshotReturnsAllStatusAndApprovalsWithoutRunningCommands() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(homeDirectory: root)
        let items = (0..<100).map {
            recipe(
                id: "tool-\($0)", updateCommand: "tool-\($0) update",
                currentCommand: "tool-\($0) current")
        }
        try ManifestStore(paths: paths).save(manifest(items: items))
        let commands = RecordingCommandRunner(results: [:])
        let testNow = now
        let service: any MenuBarServicing = CoreMenuBarService(
            paths: paths, commandRunner: commands, now: { testNow }
        )

        let snapshot = try service.refreshSnapshot(refresh: false)

        XCTAssertEqual(snapshot.status.summary.total, 100)
        XCTAssertEqual(Set(snapshot.approvalsByItemID.keys), Set(items.map(\.id)))
        XCTAssertTrue(
            snapshot.approvalsByItemID.values.allSatisfy {
                $0.count == 3 && $0.allSatisfy(\.approved)
            })
        XCTAssertTrue(commands.commands.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.stateFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.configFile.path))
    }

    func testRefreshSnapshotReflectsRevocationWithoutCachingPriorApprovals() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(homeDirectory: root)
        let item = recipe(id: "tool", updateCommand: "tool update", currentCommand: "tool current")
        try ManifestStore(paths: paths).save(manifest(items: [item]))
        let service = CoreMenuBarService(paths: paths)
        let first = try service.refreshSnapshot()

        try service.revoke(id: "tool", field: "update.cmd")
        let second = try service.refreshSnapshot()

        XCTAssertEqual(
            first.approvalsByItemID["tool"]?.first { $0.field == "update.cmd" }?.approved, true)
        XCTAssertEqual(
            second.approvalsByItemID["tool"]?.first { $0.field == "update.cmd" }?.approved, false)
        XCTAssertEqual(second.status.items.first?.status, .untrusted)
    }

    func testCoreServiceCancelsLongRunningUpdateCommand() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        try ManifestStore(paths: paths).save(
            manifest(items: [
                recipe(id: "slow", updateCommand: "sleep 5", currentCommand: "slow current")
            ]))
        try StateStore(paths: paths).save(
            State(
                schemaVersion: 1, generatedAt: now,
                items: [
                    "slow": ItemState(
                        current: "1.0.0",
                        latest: "1.1.0",
                        status: .outdated,
                        lastChecked: now,
                        error: nil,
                        backoffUntil: nil
                    )
                ]))
        let testNow = now
        let service = CoreMenuBarService(paths: paths, now: { testNow })
        let token = CancellationToken()

        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
            token.cancel()
        }

        try service.update(id: "slow", cancellationToken: token)
        let state = try StateStore(paths: paths).load()

        XCTAssertTrue(token.isCancelled)
        XCTAssertNotEqual(state.items["slow"]?.status, .ok)
    }

    func testCoreServiceKeepsInjectedCommandRunnerWhenCancellationTokenIsProvided() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        try ManifestStore(paths: paths).save(
            manifest(items: [
                recipe(id: "tool", updateCommand: "tool update", currentCommand: "tool current")
            ]))
        try StateStore(paths: paths).save(
            State(schemaVersion: 1, generatedAt: now, items: [:]))
        let commands = RecordingCommandRunner(results: [
            "tool current": CommandResult(exitCode: 0, stdout: "tool 1.0.0", stderr: ""),
            "tool latest": CommandResult(exitCode: 0, stdout: "tool 1.1.0", stderr: ""),
        ])
        let testNow = now
        let service = CoreMenuBarService(
            paths: paths,
            commandRunner: commands,
            now: { testNow })
        let token = CancellationToken()

        try service.checkNow(cancellationToken: token)
        let state = try StateStore(paths: paths).load()

        XCTAssertEqual(
            commands.commands.map(\.command),
            ["tool current", "tool latest"])
        XCTAssertEqual(state.items["tool"]?.status, .outdated)
    }

    func testCoreServicePreservesScannedItemAcrossDisableAndReenable() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let candidateRecipe = recipe(
            id: "tool", updateCommand: "tool update", currentCommand: "tool current")
        let candidate = ScanCandidate(
            id: candidateRecipe.id,
            name: candidateRecipe.name,
            detector: .known,
            category: candidateRecipe.category,
            capability: .full,
            confidence: .high,
            installedVersion: "1.0.0",
            sourceRef: candidateRecipe.source.ref,
            recipe: candidateRecipe
        )
        let testNow = now
        let service = CoreMenuBarService(paths: paths, now: { testNow })

        let summary = try service.registerScannedCandidates(
            [candidate], selectedIDs: [candidate.id], replace: false)
        let registered = try XCTUnwrap(ManifestStore(paths: paths).load().item(id: candidate.id))

        XCTAssertEqual(summary.added, [candidate.id])
        XCTAssertEqual(registered.trust.level, .untrusted)
        XCTAssertEqual(registered.trust.approvedCommands, [:])

        for field in ["check.cmd", "latest.cmd", "update.cmd"] {
            try service.approve(id: candidate.id, field: field)
        }
        try StateStore(paths: paths).save(
            State(
                schemaVersion: 1,
                generatedAt: now,
                items: [
                    candidate.id: ItemState(
                        current: "1.0.0",
                        latest: "1.1.0",
                        status: .outdated,
                        lastChecked: now,
                        error: nil,
                        backoffUntil: nil
                    )
                ]
            ))
        try HistoryStore(paths: paths).append(
            HistoryEvent(event: .checkFinished, outdated: 1, at: now))
        let approved = try XCTUnwrap(ManifestStore(paths: paths).load().item(id: candidate.id))
        let stateBeforeToggle = try StateStore(paths: paths).load()
        let historyBeforeToggle = try service.history(since: nil)
        let manifestCreatedAt = try ManifestStore(paths: paths).load().provenance.createdAt

        try service.setEnabled(id: candidate.id, enabled: false)
        let disabledManifest = try ManifestStore(paths: paths).load()
        let disabledRecipe = try XCTUnwrap(disabledManifest.item(id: candidate.id))
        var expectedDisabledRecipe = approved
        expectedDisabledRecipe.enabled = false
        let disabled = try service.status(refresh: false)

        XCTAssertEqual(disabledManifest.items.count, 1)
        XCTAssertEqual(disabledManifest.provenance.createdAt, manifestCreatedAt)
        XCTAssertEqual(disabledRecipe, expectedDisabledRecipe)
        XCTAssertEqual(disabledRecipe.trust, approved.trust)
        XCTAssertEqual(try StateStore(paths: paths).load(), stateBeforeToggle)
        XCTAssertEqual(try service.history(since: nil), historyBeforeToggle)
        XCTAssertEqual(disabled.items.first?.status, .disabled)

        try service.setEnabled(id: candidate.id, enabled: true)
        let reenabledManifest = try ManifestStore(paths: paths).load()
        let reenabledRecipe = try XCTUnwrap(reenabledManifest.item(id: candidate.id))
        let enabled = try service.status(refresh: false)

        XCTAssertEqual(reenabledManifest.items.map(\.id), [candidate.id])
        XCTAssertEqual(reenabledManifest.provenance.createdAt, manifestCreatedAt)
        XCTAssertEqual(reenabledRecipe, approved)
        XCTAssertEqual(try StateStore(paths: paths).load(), stateBeforeToggle)
        XCTAssertEqual(try service.history(since: nil), historyBeforeToggle)
        XCTAssertEqual(enabled.items.first?.status, .outdated)
    }

    func testUpdateAllApprovedForwardsProgressEvents() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        try ManifestStore(paths: paths).save(
            manifest(items: [
                recipe(id: "tool", updateCommand: "tool update", currentCommand: "tool current")
            ]))
        try StateStore(paths: paths).save(
            State(
                schemaVersion: 1, generatedAt: now,
                items: [
                    "tool": ItemState(
                        current: "1.0.0",
                        latest: "1.1.0",
                        status: .outdated,
                        lastChecked: now,
                        error: nil,
                        backoffUntil: nil
                    )
                ]))
        let commands = RecordingCommandRunner(results: [
            "tool update": CommandResult(exitCode: 0, stdout: "updated", stderr: ""),
            "tool current": CommandResult(exitCode: 0, stdout: "tool 1.1.0", stderr: ""),
            "tool latest": CommandResult(exitCode: 0, stdout: "tool 1.1.0", stderr: ""),
        ])
        let testNow = now
        let service = CoreMenuBarService(paths: paths, commandRunner: commands, now: { testNow })

        let eventRecorder = ProgressIDRecorder()
        try service.updateAllApproved(
            cancellationToken: nil,
            onEvent: { event in
                eventRecorder.record(event)
            },
            stopSignal: nil
        )

        XCTAssertEqual(eventRecorder.startedIDs, ["tool"])
        XCTAssertEqual(eventRecorder.finishedIDs, ["tool"])
    }

    func testUpdateSelectedForwardsOnlyExplicitIDs() throws {
        let root = try temporaryDirectory()
        let paths = AppPaths(homeDirectory: root)
        let ids = ["alpha", "beta", "ignored"]
        try ManifestStore(paths: paths).save(
            manifest(
                items: ids.map {
                    recipe(
                        id: $0,
                        updateCommand: "\($0) update",
                        currentCommand: "\($0) current"
                    )
                }))
        try StateStore(paths: paths).save(
            State(
                schemaVersion: 1,
                generatedAt: now,
                items: Dictionary(
                    uniqueKeysWithValues: ids.map {
                        (
                            $0,
                            ItemState(
                                current: "1.0.0",
                                latest: "1.1.0",
                                status: .outdated,
                                lastChecked: now,
                                error: nil,
                                backoffUntil: nil
                            )
                        )
                    })
            ))
        let commands = RecordingCommandRunner(results: [
            "alpha update": CommandResult(exitCode: 0, stdout: "updated", stderr: ""),
            "alpha current": CommandResult(exitCode: 0, stdout: "alpha 1.1.0", stderr: ""),
            "alpha latest": CommandResult(exitCode: 0, stdout: "alpha 1.1.0", stderr: ""),
            "beta update": CommandResult(exitCode: 0, stdout: "updated", stderr: ""),
            "beta current": CommandResult(exitCode: 0, stdout: "beta 1.1.0", stderr: ""),
            "beta latest": CommandResult(exitCode: 0, stdout: "beta 1.1.0", stderr: ""),
        ])
        let testNow = now
        let service = CoreMenuBarService(
            paths: paths,
            commandRunner: commands,
            now: { testNow }
        )
        let recorder = ProgressIDRecorder()

        try service.update(
            ids: ["beta", "alpha"],
            cancellationToken: nil,
            onEvent: { recorder.record($0) },
            stopSignal: nil
        )

        XCTAssertEqual(Set(recorder.startedIDs), Set(["alpha", "beta"]))
        XCTAssertFalse(recorder.startedIDs.contains("ignored"))
        XCTAssertEqual(Set(recorder.finishedIDs), Set(["alpha", "beta"]))
    }

    func testReviewedApprovalRejectsChangedCommandWithoutApprovingIt() throws {
        let paths = AppPaths(homeDirectory: try temporaryDirectory())
        let store = ManifestStore(paths: paths)
        var item = recipe(id: "tool", updateCommand: "tool update", currentCommand: "tool current")
        item.trust.approvedCommands.removeValue(forKey: "update.cmd")
        try store.save(manifest(items: [item]))
        let service = CoreMenuBarService(paths: paths)
        let reviewed = try XCTUnwrap(
            service.approvals(id: "tool").first { $0.field == "update.cmd" })
        item.update.cmd = "tool changed-update"
        try store.save(manifest(items: [item]))

        XCTAssertThrowsError(
            try service.setReviewedApproval(id: "tool", reviewed: reviewed, approving: true)
        ) { error in
            XCTAssertTrue(error is MenuBarCommandReviewError)
        }
        let current = try service.approvals(id: "tool").first { $0.field == "update.cmd" }
        XCTAssertEqual(current?.approved, false)
        XCTAssertEqual(current?.command, "tool changed-update")
    }

    func testReviewedApprovalApprovesOnlyDisplayedFieldWithoutRunningCommands() throws {
        let paths = AppPaths(homeDirectory: try temporaryDirectory())
        var item = recipe(id: "tool", updateCommand: "tool update", currentCommand: "tool current")
        item.trust.approvedCommands = [:]
        try ManifestStore(paths: paths).save(manifest(items: [item]))
        let commands = RecordingCommandRunner(results: [:])
        let service = CoreMenuBarService(paths: paths, commandRunner: commands)
        let reviewed = try XCTUnwrap(
            service.approvals(id: "tool").first { $0.field == "update.cmd" })

        try service.setReviewedApproval(id: "tool", reviewed: reviewed, approving: true)

        XCTAssertEqual(
            try service.approvals(id: "tool").filter(\.approved).map(\.field), ["update.cmd"])
        XCTAssertTrue(commands.commands.isEmpty)
    }

    func testRetryRechecksErrorStateAndUpdatesOnlyFailedIDs() throws {
        let paths = AppPaths(homeDirectory: try temporaryDirectory())
        try ManifestStore(paths: paths).save(
            manifest(items: [
                recipe(
                    id: "failed", updateCommand: "failed update", currentCommand: "failed current"),
                recipe(id: "other", updateCommand: "other update", currentCommand: "other current"),
            ]))
        try StateStore(paths: paths).save(
            State(
                schemaVersion: 1, generatedAt: now,
                items: [
                    "failed": ItemState(
                        current: "1.0.0", latest: "1.1.0", status: .error, lastChecked: now,
                        error: "Update failed", backoffUntil: nil),
                    "other": ItemState(
                        current: "1.0.0", latest: "1.1.0", status: .outdated, lastChecked: now,
                        error: nil, backoffUntil: nil),
                ]))
        let commands = RecordingCommandRunner(results: [
            "failed current": CommandResult(exitCode: 0, stdout: "1.0.0", stderr: ""),
            "failed latest": CommandResult(exitCode: 0, stdout: "1.1.0", stderr: ""),
            "failed update": CommandResult(exitCode: 0, stdout: "updated", stderr: ""),
            "other current": CommandResult(exitCode: 0, stdout: "1.0.0", stderr: ""),
            "other latest": CommandResult(exitCode: 0, stdout: "1.1.0", stderr: ""),
        ])
        let service = CoreMenuBarService(paths: paths, commandRunner: commands)

        try service.retryFailedUpdates(ids: ["failed"])

        let calls = commands.commands.map(\.command)
        XCTAssertEqual(calls.filter { $0 == "failed update" }.count, 1)
        XCTAssertFalse(calls.contains("other update"))
        let check = try XCTUnwrap(calls.firstIndex(of: "failed current"))
        let update = try XCTUnwrap(calls.firstIndex(of: "failed update"))
        XCTAssertLessThan(check, update)
    }

    func testRetryReportsUnsuccessfulPrecheckWithoutStartingAnUpdate() throws {
        let paths = AppPaths(homeDirectory: try temporaryDirectory())
        try ManifestStore(paths: paths).save(
            manifest(items: [
                recipe(
                    id: "failed", updateCommand: "failed update", currentCommand: "failed current")
            ]))
        let commands = RecordingCommandRunner(results: [
            "failed current": CommandResult(exitCode: 1, stdout: "", stderr: "Sample check error"),
            "failed latest": CommandResult(exitCode: 0, stdout: "1.1.0", stderr: ""),
            "failed update": CommandResult(exitCode: 0, stdout: "updated", stderr: ""),
        ])
        let service = CoreMenuBarService(paths: paths, commandRunner: commands)

        XCTAssertThrowsError(try service.retryFailedUpdates(ids: ["failed"])) { error in
            XCTAssertTrue(error is MenuBarRetryCheckError)
        }

        XCTAssertFalse(commands.commands.map(\.command).contains("failed update"))
        XCTAssertEqual(try service.status(refresh: false).items.first?.status, .error)
    }

    private func manifest(items: [Recipe]) -> Manifest {
        Manifest(
            schemaVersion: 1,
            items: items,
            provenance: Provenance(createdBy: "test", createdAt: now, updatedAt: now)
        )
    }

    private func recipe(id: String, updateCommand: String, currentCommand: String) -> Recipe {
        var item = Recipe(
            id: id,
            name: id,
            category: "cli",
            path: nil,
            source: Source(kind: .custom, ref: id, branch: nil),
            versionScheme: .semver,
            check: .command(currentCommand),
            latest: LatestSpec(strategy: .cmd, cmd: "\(id) latest", pattern: nil),
            versionParse: .regex("([0-9]+\\.[0-9]+\\.[0-9]+)"),
            update: UpdateSpec(cmd: updateCommand, cwd: nil),
            pin: nil,
            enabled: true,
            trust: Trust(level: .trusted, approvedCommands: [:])
        )
        TestApprovals.approveAllCommands(in: &item)
        return item
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("updatebar-core-menubar-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

private final class RecordingCommandRunner: CommandLaunching, @unchecked Sendable {
    private let lock = NSLock()
    private var storedResults: [String: CommandResult]
    private var recorded: [ShellCommand] = []

    init(results: [String: CommandResult]) {
        self.storedResults = results
    }

    var results: [String: CommandResult] {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedResults
        }
        set {
            lock.lock()
            storedResults = newValue
            lock.unlock()
        }
    }

    var commands: [ShellCommand] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func prepare(_ command: ShellCommand, policy: ExecutionPolicy) throws -> any PreparedCommand {
        RecordingPreparedCommand(runner: self, command: command, policy: policy)
    }

    func run(_ command: ShellCommand, policy: ExecutionPolicy) throws -> CommandResult {
        lock.lock()
        recorded.append(command)
        let result = storedResults[command.command]
        lock.unlock()

        guard let result else {
            throw MissingCommandError(command.command)
        }
        return result
    }
}

private struct RecordingPreparedCommand: PreparedCommand {
    let runner: RecordingCommandRunner
    let command: ShellCommand
    let policy: ExecutionPolicy

    func start() throws -> any RunningCommand {
        RecordedRunningCommand(result: try runner.run(command, policy: policy))
    }
}

private struct RecordedRunningCommand: RunningCommand {
    let result: CommandResult

    func wait() throws -> CommandResult { result }
}

private struct MissingCommandError: Error {
    var command: String

    init(_ command: String) {
        self.command = command
    }
}

private final class ProgressIDRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storedStartedIDs: [String] = []
    private var storedFinishedIDs: [String] = []

    var startedIDs: [String] { lock.withLock { storedStartedIDs } }
    var finishedIDs: [String] { lock.withLock { storedFinishedIDs } }

    func record(_ event: UpdateProgressEvent) {
        lock.withLock {
            switch event {
            case .planned: break
            case .itemStarted(let id, _): storedStartedIDs.append(id)
            case .itemFinished(let result): storedFinishedIDs.append(result.id)
            }
        }
    }
}
