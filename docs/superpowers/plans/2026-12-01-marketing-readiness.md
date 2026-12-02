# Marketing Readiness Implementation Plan

> **For agentic workers:** Use the established parallel-agent workflow for the independent ownership groups below. Run regression tests before production fixes, inspect every diff, then execute the full quality gate and one final gate review. The user delegated investigation, UI improvements, fixes, review, and deployment on 2026-12-01.

**Goal:** Remove demonstrated reliability and onboarding defects, reduce redundant native refresh work, and publish a verified UpdateBar release.

**Architecture:** Keep UpdateBarCore as the execution and storage boundary. Keep CLI JSON/JSONL shapes, exact command approval semantics, and the native visual language unchanged. Add transaction boundaries and reuse existing snapshots rather than introducing new services or dependencies.

**Tech Stack:** Swift 6 / SwiftPM / XCTest, AppKit and SwiftUI, React / Ink / Vitest, static HTML/CSS/JavaScript, existing GitHub release workflows.

## Scope and evidence

Baseline: `7acbaa43da46f49dbc3d00fee5d228424bea2cc8`, identical tree to the retained `daily-maintenance-release` branch. Work takes place in its existing isolated worktree on `improve/marketing-readiness-20261201`. Baseline `Scripts/quality-gate.sh` passed without skips: 1,014 Swift tests, 152 TUI tests, script checks, release app packaging, and native launch smoke.

Read-only audit reports and runtime evidence live in `/tmp/updatebar-marketing-readiness-20261201/`. The audit directly reproduced lost concurrent config changes and an arithmetic-trap CLI failure. Native source traces demonstrate duplicated status/history reads and the incorrect empty-menu summary. TUI prompt commands were checked against the built CLI. All three website routes have desktop/mobile before screenshots.

Three approaches were considered: bug fixes only; a wholesale redesign; or a bounded readiness pass combining the confirmed bugs with existing-flow UI corrections. Use the bounded pass. A redesign would add risk without evidence that the current visual system is the obstacle.

## Task 1: Config consistency and duration parsing

Ownership: `ConfigStore.swift`, `Duration.swift`, `AppPaths.swift` if needed, `CLIConfigCommand.swift`, menu service config methods, and their direct tests.

- [x] Add failing tests proving distinct config mutations survive one transaction boundary and overflowing `m`, `h`, and `d` inputs throw `ConfigError.invalidValue`.
- [x] Add a config file lock and a read/mutate/save API. CLI setters and native partial edits must mutate the latest persisted config under that lock. Default creation must not overwrite a concurrent setter.
- [x] Expose `MenuBarServicing.updateConfig(_ changes: [String: String]) throws -> Config`; direct Core uses the transaction and the CLI adapter writes only requested keys after validating the complete change set. Keep aggregate CLI JSON unchanged.
- [x] Replace unchecked parsed-unit multiplication with `multipliedReportingOverflow` and return the existing error type on overflow.
- [x] Verify real isolated CLI concurrent setters and JSON invalid-input behavior, plus relevant Core/CLI/menu service tests.

## Task 2: Check command identity and responsive state persistence

Ownership: `RegistryService.swift`, its direct tests and existing command preparation interfaces where strictly needed.

- [x] Write deterministic failing tests: block recipe A, revoke/edit/disable/remove recipe B, then prove B's stale command cannot launch. Check `latest.cmd` separately after current-version work.
- [x] Enforce the existing approved command identity at launch, using the same prepared-start boundary already used by updates. Hold `manifest.lock` only across final identity verification and process start, never across waiting for process output.
- [x] Write a failing concurrency test proving an unrelated state operation can finish while a provider is blocked.
- [x] Move external work outside `state.lock`; reload and merge completed results under short state transactions. Preserve unrelated newer results and prevent removed/replaced recipes from being recreated by stale work.
- [x] Exercise real CLI revocation and slow/independent checks with synthetic recipes in isolated homes. Retain output contracts, exit codes, cancellation and error redaction.

## Task 3: Native first use and settings feedback

Ownership: `MenuBarStatusFormatter.swift`, `MenuBarMenuModel.swift`, `SettingsView.swift`, `SettingsViewController.swift`, direct tests and packaged app scenarios.

- [x] Assert an empty snapshot reads `No tracked items`, not `Up to date`, and exposes the existing `Scan & Add` action directly without duplicating it in More.
- [x] Change the existing summary/menu builder only for the empty state, preserving busy-state restrictions and established menu identifiers.
- [x] Add controller/view-model tests for unchanged, invalid and valid pending settings. Unchanged saves perform no I/O or refresh callback; invalid cache durations show an inline explanation and disable Save; valid edits call the config transaction API.
- [x] Keep compact-window Save/Reload visibility, keyboard access, sidebar unsaved-edit behavior and explicit Settings-menu reload semantics.
- [x] Restore standard Edit menu responder actions after packaged UI evidence reproduced Command-A appending input instead of selecting the existing value. Keep the failing packaged scenario and assert the exact replacement text.
- [x] Verify actual production controllers in an isolated native QA host, and require the packaged app UI suite in macOS CI.

## Task 4: Native refresh work

Ownership: `UpdateBarMenuBarApp.swift`, `DashboardPanelController.swift`, refresh policy/state-monitor models if needed, and their direct tests.

- [x] Add failing tests/counting-service evidence for coalescing file changes during an active action and reusing one refresh snapshot/history read for a visible Dashboard.
- [x] Retain live progress event rendering and the authoritative refresh on every success/cancellation/failure completion. Do not hide external approval changes indefinitely or suppress the final state.
- [x] Apply already loaded snapshot/events to Overview, Logs and registered Scan state; keep standalone reloads for opening the Dashboard.
- [x] Record the before/after service call counts. Wall-time speed claims require a matched benchmark; do not infer them from unit-test duration.

## Task 5: TUI prompts and installation journey

Ownership: `tui/src/App.tsx`, its direct tests, the three landing HTML pages, relevant landing test twin, and install documentation when necessary.

- [x] Reproduce all three invalid generated `validate --from` commands; fix them to the documented positional-file syntax and check a real generated command against a valid temporary recipe.
- [x] Rename the TUI history entry to match the existing Stored history screen; do not add a log viewer.
- [x] Make Apple Silicon eligibility visible beside the macOS install actions, route CLI installation links to instructions rather than formula source, and add an install entry point to the CLI audience page.
- [x] Reuse existing layout/typography and preserve reduced motion, keyboard focus, image loading and all trust caveats.
- [x] Verify all landing routes at 390 and 1440 px with screenshots, no horizontal overflow/broken images, keyboard navigation, disclosure and installation controls.

## Task 6: Review and deployment

- [x] Inspect each worker diff and regression evidence; keep changes restricted to accepted findings and remove only newly orphaned code.
- [x] Run `Scripts/quality-gate.sh` without skips, actual CLI workflows in disposable profiles, native UI checks and website checks. Record exact evidence paths and the tested commit.
- [x] Obtain one independent final gate review covering all changes and fresh QA artifacts; fix concrete blockers and recheck affected cases.
- [x] Prepare `CHANGELOG.md` and a new version through the repository's version/release workflow. The failed immutable `v0.6.36` tag is retained; do not move tags.
- [x] Push the reviewed branch, create a PR, wait for required macOS/Linux/TUI checks, then merge through the established workflow. User explicitly authorized final deployment.
- [x] Verify published signed/notarized assets, checksums, Sparkle feed, Homebrew metadata and live website source revision. Record published asset SHAs per `docs/release.md`.

The prior v0.6.36 package job failed at Apple credential validation with HTTP 403 because a required agreement was missing/expired. The account owner was asked to check the current agreement. Legal acceptance is not performed by the agent. The owner accepted the agreement. The v0.6.37 release subsequently passed Apple credential validation, notarization, stapling and Gatekeeper assessment; published checksums and distribution checks are recorded in `docs/releases/0.6.37-verification.md`.

## Excluded from this pass

No dependency major upgrades, launch-at-login feature, automatic retry policy, new telemetry, new recipe approval semantics, or wholesale visual redesign. Last scheduled-run outcome display remains a useful follow-up, but the reproducible defects above take priority.
