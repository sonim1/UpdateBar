# Changelog

## Unreleased

## 0.6.40 - 2026-12-13

### Changed

- Fit more tools in the Mac dashboard, make search easier to clear, and show one summary when an update finishes.
- Simplify Overview and Settings, and distinguish loading from an empty list or a search with no matches.
- Show selected tools before confirming a terminal update. Keep the cursor, results, and shortcuts readable in narrow terminals.
- Update the terminal development tools and the GitHub Actions used for Node setup and Homebrew publication.

## 0.6.39 - 2026-12-02

### Changed

- Update the terminal UI to Ink 8 and React 19.3.
- Update the GitHub Actions used for Node setup, build artifacts, and Homebrew tap authentication.
- Verify the Swiftly signature and the Swift 6.0.3 compiler used for Linux release builds.

## 0.6.38 - 2026-12-02

### Security

- Preserve command text during CLI approval review and bind suggested approvals to the reviewed fingerprint.
- Keep recipe editor files private and resolve runtime executables from trusted paths.
- Enforce the configured transport policy during version checks, and bound input size and processing time.
- Verify signed CLI checksums before installation and require Sparkle verification before extracting future Mac updates.
- Isolate release credentials, protect version tags and run pull request version checks with read-only permissions.
- Update terminal UI and release tooling dependencies for published security advisories.

## 0.6.37 - 2026-12-02

### Added

- Ship daily maintenance at a chosen local time, with a check-only default at
  09:00, optional updates of approved items, and an Off setting.

### Fixed

- Preserve concurrent configuration changes and reject overflowing cache durations
  with the normal configuration error response instead of crashing.
- Recheck exact command approval and recipe eligibility immediately before checks
  start, and prevent stale results from restoring removed or replaced recipes.
- Keep independent checks responsive while another command is running, and retain
  concurrent state changes when saving results.
- Show honest empty-inventory and last-check states, expose Scan & Add directly
  in the empty menu, and explain invalid settings before saving.
- Restore standard text editing shortcuts in native input fields, including
  Select All, Cut, Copy, and Paste.
- Correct generated TUI recipe validation commands and label stored history clearly.

### Changed

- Save only edited settings under one configuration transaction and disable
  unchanged or invalid saves.
- Coalesce file-triggered refreshes during active work and reuse loaded status and
  history when refreshing a visible Dashboard.
- Clarify Apple Silicon app requirements, default daily checks, and CLI installation
  paths on the website.

## 0.6.36 - 2026-11-13

### Added

- Schedule daily recipe maintenance at a chosen local time, with check-only as
  the default at 09:00, optional updates of approved items, and an Off option.
- Catch up missed scheduled runs after sleep or an active task, and retain the
  daily run limit across menu bar app restarts.

### Changed

- Replace the half-filled command approval icon with a warning icon and an
  explicit pending approval count.
- Separate scheduled maintenance from status cache freshness and UpdateBar app
  updates, and keep Save and Reload visible in compact settings windows.

## 0.6.35 - 2026-10-29

### Fixed

- Refresh the native menu while it stays open, including saved state changes and
  live update progress.
- Keep recipe order and primary controls stable during updates, retain completed
  rows until the batch finishes, and expose additional updates and errors through
  native submenus.
- Omit empty progress counters and offer Stop After Current only for supported
  update operations.

### Changed

- Add native icons for menu commands and distinct queued, updating, successful,
  failed, stopped, and skipped states.

## 0.6.34 - 2026-10-17

### Fixed

- Align TUI Node requirements with the locked dependencies and check strict
  installs, tests, lint, builds, and packaging on Node 22.13, 22, 24, and 26.
- Generate Homebrew version parsers that skip the complete formula name, including
  names containing digits such as `node@22` and `python@3.13`.

### Changed

- Exercise first-use registration, exact-command approval, updates, history,
  relaunch persistence, repeated scans, and unchanged-version failures through
  the packaged macOS app with isolated XCUITest fixtures in the required macOS
  CI job before release.

## 0.6.33 - 2026-10-15

### Fixed

- Wait for the exact deployed website source marker to reach the production
  domain, with bounded retries for missing, stale or unreachable responses.

## 0.6.32 - 2026-10-14

### Fixed

- Verify the freshly installed version reaches the planned update target before
  reporting success, and retain command exit codes and redacted failure reasons.
- Separate observed and target versions in update history and preserve legacy
  history records in the CLI, Dashboard and TUI.
- Run read-only CI checks for dependency and fork pull requests without granting
  permission to change release versions.
- Keep long failure diagnostics within a scrollable Logs detail pane and retain
  terminal menu/quit shortcuts while browsing stored history.
- Keep terminal history rows distinct when a tool has multiple attempts in the
  same second.

### Changed

- Add search and tool, outcome and time filters to Dashboard Logs, with selectable
  failure details and a copy action.
- Link the empty Items view to Scan & Add and distinguish scan guidance before
  scanning from a completed scan with no results.
- Read stored history in the TUI, distinguish session output, show check freshness
  and present cancellation as a neutral notice.
- Remove the unused legacy popover and move shared item actions into their own file.
- Add a main-branch landing deployment workflow with source revision verification,
  and a GitHub release download report that distinguishes transfers from users.
- Update the compatible TUI development dependency releases.

## 0.6.31 - 2026-10-13

### Fixed

- Loaded saved settings when entering Preferences from the Dashboard sidebar and
  reloaded external changes on re-entry while preserving unsaved input.
- Kept `m` and `q` as literal characters in TUI prompt input, with Escape to return
  to the menu.
- Preserved the Dashboard window position when reopening it.

### Changed

- Added visible names to Dashboard metrics and scan counts, named the scan result
  table for accessibility, improved essential-label contrast, and added keyboard
  skip links to all landing routes.
- Updated Items state without constructing an unused legacy popover.
- Documented the native, terminal, CLI and web E2E audit and improvement priorities.

## 0.6.30 - 2026-10-10

### Fixed

- Bound Menu Bar command approvals to the command and working directory shown
  for review, rejecting changes made while confirmation is open or before saving.
- Updated Sparkle to 2.10.0, including upstream installer and symlink security fixes.

## 0.6.29 - 2026-10-04

### Fixed

- Preserved saved update concurrency and settings changed through the CLI when
  saving unrelated edits in Preferences.
- Showed resumed recipes as needing a check instead of retaining cached pinned
  or disabled status.

### Changed

- Added bounded update concurrency in Preferences and pin/unpin controls in
  Items details, with a separate Check Now action after resuming checks.

## 0.6.28 - 2026-10-03

### Fixed

- Rechecked command approval, enabled state, pins and command identity immediately
  before starting a queued update, while allowing registry edits during execution.
- Stopped descendants in verified owned process groups after timeout or
  cancellation, including cancellation through the CLI adapter.
- Kept healthy long-running checks and updates alive beyond the CLI query timeout,
  while retaining query deadlines and bounded subprocess output capture.
- Rejected HTTP error bodies as latest versions and future timestamps as fresh
  cached checks.
- Preserved distinct npm package IDs and existing saved package registrations.
- Restored update parallelism after serial barriers and ignored superseded TUI
  status responses.

### Changed

- Loaded native menu bar status and command approvals together for each refresh,
  avoiding repeated full-manifest processing without caching stale approvals.

## 0.6.27 - 2026-09-17

### Fixed

- Fixed blank Templates prompt previews by keeping the text view sized to its viewport.
- Kept long template inputs on one scrollable line instead of clipping wrapped text.

### Changed

- Made Templates a full-width task list with one expandable editor, clearer copy
  buttons and feedback, preserved inputs, and predictable category scrolling.

## 0.6.26 - 2026-09-14

### Fixed

- Restored the native macOS menu for primary menu bar clicks, matching right-click
  behavior while keeping the categorized Items interface in Dashboard.

## 0.6.25 - 2026-09-14

### Fixed

- Excluded the landing-page-only contract script from app release classification,
  alongside landing assets and documentation, while retaining releases for mixed
  app or packaging changes.

## 0.6.24 - 2026-09-14

### Added

- Added a copyable AI installation prompt to the landing page and README,
  with official installation guidance and configuration-preserving checks.

## 0.6.23 - 2026-09-12

### Changed

- Replaced Dashboard Items table with status sections and selectable update cards,
  sharing the menu bar’s approved targets and real update progress.
- Added all, selected and search-visible update actions, separate command review
  and attention groups, and collapsed current/paused inventory.
- Kept command approval, graceful stopping, failed-update retry and tracking
  controls available from Items without changing command trust rules.

### Fixed

- Sized the sidebar update-summary button background to contain both text lines.
- Kept the Dashboard window size stable when opening Templates, with long content
  scrolling inside the panel.
- Prevented an Items layout loop after filtering or completing updates, and
  stopped showing an in-progress stop message after a batch had finished.

## 0.6.22 - 2026-09-09

### Changed

- Added dedicated macOS and CLI guides, structured metadata, discovery files,
  and a custom 404 page while retaining the current landing page design.
- Updated TUI development dependencies and pinned GitHub Actions, with workflow
  contract checks aligned to the reviewed action revisions.
- Enforced landing metadata, navigation, and demo checks in the macOS quality gate.

## 0.6.21 - 2026-09-09

### Changed

- Replaced the primary menu bar menu with a native popover that preserves item
  selection and scroll position, with fixed status and action areas.
- Added inline command and working-directory review, retained update results,
  graceful stopping, and rechecking before retrying failed items only.
- Kept Dashboard and the secondary menu available, with clear first-run,
  current, error, and CLI-adapter states.

## 0.6.20 - 2026-08-26

### Changed

- Refined the landing page hierarchy, product framing, and installation path
  while preserving its static, responsive, and reduced-motion behavior.

## 0.6.19 - 2026-08-24

### Fixed

- Restored the standard Command-W shortcut for closing Dashboard and other titled
  windows while keeping the menu bar app running.

## 0.6.18 - 2026-08-23

### Added

- Added a native Dashboard Templates page with six categorized English prompts,
  task-specific fields, selectable previews, and icon-only clipboard actions.

### Fixed

- Kept template cards aligned at the top of the scroll view and refreshed prompt
  previews while users type so Copy always uses the visible field values.

## 0.6.17 - 2026-08-21

### Added

- Added row-level and multi-select updates to Dashboard Items, limited to eligible
  outdated libraries and sharing the menu bar's running and stop state.

### Changed

- Replaced the Dashboard sidebar's per-library update list with one compact summary
  that opens Items without starting an update.

### Fixed

- Kept the sidebar update summary inside its 150–190 point bounds and populated it
  when Dashboard opens for the first time.

## 0.6.16 - 2026-08-15

### Changed

- Reorganized the README and documentation index around installation, usage,
  development, architecture, security, and release workflows.

### Fixed

- Preserved the application icon aspect ratio in About and Settings across
  different window and screen sizes.

## 0.6.15 - 2026-08-12

### Changed

- Replaced the menu bar's Installed section with a compact 30-day update
  history chart and added the same history view to the Dashboard overview.
- Grouped secondary menu-bar navigation under a More submenu while keeping
  Dashboard, Check for Updates, and Quit immediately accessible.

### Fixed

- Restored the app version and build labels in the About screen.

## 0.6.14 - 2026-08-11

### Changed

- Verified that the Homebrew cask-linked `updatebar` command follows Sparkle app
  replacements, so an in-app update also uses the new bundled CLI.

## 0.6.13 - 2026-08-05

### Fixed

- Declared the locked history store sendable and removed a non-sendable test
  capture so Linux Swift 6 release verification compiles successfully.

## 0.6.12 - 2026-08-04

### Added

- Added a Dashboard Logs section that shows persisted update and check history,
  including Update All results and version transitions.

### Changed

- Update All now schedules eligible services independently and shows queued,
  updating, and completed state on each affected menu row.
- Hid TUI from the menu bar; the `updatebar tui` CLI command remains available.
- Rebuilt the macOS app icon with a transparent outer canvas so macOS can apply
  its normal icon treatment without a black border.

## 0.6.11 - 2026-08-04

### Changed

- Refreshed the macOS app icon with a generated layered-glass design inspired by SwitchTab while preserving UpdateBar's update arrow and progress bar.

## 0.6.10 - 2026-08-03

### Fixed

- Avoided priming Cloudflare's negative cache before publishing immutable update artifacts.

## 0.6.9 - 2026-08-03

### Fixed

- Retried transient R2 custom-domain propagation before failing release publication.

## 0.6.8 - 2026-08-03

### Fixed

- Published UpdateBar releases to the canonical `updatebar` R2 bucket.

## 0.6.7 - 2026-08-02

### Fixed

- Accepted Sparkle 2.9.4 element-based version metadata when publishing updates to R2.

## 0.6.6 - 2026-08-02

### Fixed

- Removed a stale optional test-helper argument that failed ShellCheck 0.9 on Linux CI.
- Accepted Sparkle 2.9.4 element-based version metadata during final release publication.

## 0.6.5 - 2026-08-02

### Fixed

- Made permission-related release preparation tests portable to privileged Linux CI runners.
- Accepted Sparkle 2.9.4 element-based version metadata when validating generated appcasts.

## 0.6.4 - 2026-08-02

### Added

- Installing the UpdateBar Homebrew cask now includes the CLI, so one installation
  provides both the menu bar app and command-line tool.
- Added automatic release planning and publishing after changes land on `main`.

### Changed

- Moved appcast and release downloads to `updates.updatebar.royjen.com`.
- Tightened version preparation, release provenance, and artifact validation.

## 0.6.3 - 2026-07-23

### Added

- Added the TUI Prompts helper screen for reusable update-bar update templates.

### Fixed

- Synchronized CLI `--version` output and release checks by aligning generated version
  sources with `version.env`.

## 0.6.1 - 2026-07-22

### Changed

- Individual menu bar updates and Update All now start immediately without a modal
  confirmation while approval and revocation actions retain their confirmation step.
- Renamed the bulk action to Update All and kept navigation and cancellation available
  while updates run asynchronously.

### Fixed

- Refreshed the menu bar automatically after CLI-owned manifest, state, config, or history
  files change.
- Aligned menu bar scans with the CLI by scanning the real user home instead of the
  UpdateBar data directory.
- Added common Homebrew and Node version-manager paths to Finder-launched app commands so
  tools such as `npm` are available without shell startup files.

## 0.6.0 - 2026-07-22

### Added

- Added a branded UpdateBar app icon to the macOS bundle and release archive.
- Added branded menu bar status icons with compact state badges for updates, approvals,
  activity, and errors.
- Added agent-safe command-field editing for `check.cmd`, `latest.cmd`, and `update.cmd`,
  including editor, file, stdin, and JSON workflows plus actionable CLI suggestions.

### Changed

- Integrated Scan & Add into the Dashboard sidebar so discovery and tracking share the
  main management window.
- Compacted command approval actions into focused menus while keeping approval state and
  next-step guidance visible.

### Fixed

- Kept the menu bar status icon compact across state overlays and macOS rendering modes.
- Preserved concurrent approval and recipe changes during edits, and rejected stale
  whole-recipe editor saves instead of overwriting newer state.
- Prevented overlapping dashboard scans after the window closes and kept newer registered
  item snapshots from being replaced by older scan results.
- Updated Homebrew formula tests for Homebrew 6 compatibility.

## 0.5.0 - 2026-07-20

### Added

- Local scans now recognize OpenClaw and Hermes alongside the existing AI-agent tools.
- Added contributor-facing operating guidance, release/verification skills, ownership rules,
  and issue-reporting templates for safer maintenance.

### Changed

- Unified Dashboard and Manage Items into one native tabbed window. Dashboard opens
  Overview, Manage Items opens Items, and the app appears in the Dock and Cmd-Tab only
  while a titled window is visible.
- Kept the status item on the native macOS menu while tightening loading, active-action,
  recovery, confirmation, focus, hit-target, and chart-accessibility behavior.
- Updated supported Ink TUI dependencies while keeping TypeScript on the newest compiler
  line supported by the current `typescript-eslint` release.

### Fixed

- Ignored stale refresh completions, preserved active menu state across callbacks, and
  refreshed state after cancellation so outdated actions cannot reappear.
- Kept item toggles disabled until a post-mutation snapshot confirms the requested state,
  preventing concurrent refreshes from restoring stale rows.
- Deduplicated the `hermes` command when the globally installed `hermes-agent` npm package
  already owns it.
- Kept test history writes inside each isolated test home directory.

### Security

- Protected `main` with required macOS/Linux CI checks, pull-request and CODEOWNERS review,
  stale-review dismissal, conversation resolution, and force-push/deletion prevention.

## 0.4.0 - 2026-07-10

### Added

- `Overview` menu entry: a dashboard panel with pending-update and
  awaiting-approval tiles, last check/update times, and a four-week bar chart
  of successful updates.
- `Manage Items...` menu entry: a panel listing every registered item grouped
  by category with per-item enable/disable toggles.
- Update/check history recorded to `~/.updatebar/history.jsonl` and exposed
  via the new `updatebar history [--json] [--since <iso8601>]` subcommand.

### Changed

- The Scan & Add panel no longer scans on open; scanning starts from the Scan
  button, and already-registered candidates are marked and cannot be
  re-imported.

## 0.3.2 - 2026-07-10

### Changed

- Merged the terminal picker into `Open TUI`: with multiple supported
  terminals installed the item expands into a submenu of terminals (with app
  icons) and picking one opens the TUI there directly, instead of a separate
  `TUI Terminal` selection submenu.

## 0.3.1 - 2026-07-10

### Fixed

- Fixed arrow keys echoing as escape sequences in `updatebar tui`: the CLI
  now replaces itself with the TUI via exec instead of spawning it in a new
  process group, so the terminal raw mode request is honored.

## 0.3.0 - 2026-07-09

### Changed

- Simplified the menu bar `Open TUI` action to run a single `updatebar tui`
  command in Terminal; TUI discovery and install guidance now live in the CLI.
- Added a `TUI Terminal` picker submenu with app icons for choosing which
  terminal (Terminal, iTerm, Ghostty, kitty, Alacritty, WezTerm, Warp, Rio)
  opens the TUI; the app now launches it via a `.command` file instead of
  AppleScript, removing the Terminal automation permission prompt. Warp is
  driven through a generated launch configuration and its `warp://launch/`
  URI since it has no exec flag.
- Pointed the missing-TUI CLI error at the new `updatebar-tui` Homebrew
  formula, keeping source-build guidance for contributors.
- Added a `updatebar-tui` Homebrew formula so end users can install the
  terminal UI with `brew install sonim1/tap/updatebar-tui`.
- Signed and notarized macOS app archives in the release workflow when
  signing secrets are configured; unsigned builds remain the fallback.
- Linked libcurl explicitly for statically linked Linux release binaries and
  installed its dev package in the release workflow, fixing undefined curl
  symbol link failures.
- Relaxed strict release metadata verification to skip committed formula/cask
  SHA equality (`UPDATEBAR_VERIFY_SKIP_SHA_EQUALITY=1`): notarization stapling
  and toolchain drift make rebuilt archives differ from published assets.
  Structural checks and archive checksum integrity remain strict.
- Removed the hidden prompt-based `updatebar add` wizard; use `updatebar add --from <file>` or `updatebar add --from -` for explicit recipe input.
- Clarified CLI help for required recipe input, headless JSON confirmations,
  hidden automation exit behavior, and background install confirmation.
- Clarified install, upgrade, uninstall, Apple Silicon support, and unsigned
  macOS launch guidance.
- Added release workflow dry runs, Swift test gating, and CHANGELOG-backed
  GitHub Release notes.

### Fixed

- Ran the Ink TUI in the alternate screen buffer so arrow keys work in Warp
  (its block editor was capturing input for primary-screen programs) and
  scrollback stays clean everywhere.
- Made macOS app archives reproducible enough for pre-tag Homebrew cask SHA
  verification by normalizing mtimes, tar metadata, and gzip headers.
- Statically linked the Swift standard library into Linux release binaries.
- Improved release installer errors for failed GitHub metadata, archive,
  checksum downloads, and release archive extraction failures.
- Improved local installer output with copyable PATH guidance.
- Strengthened app archive smoke checks to verify the bundle remains a menu bar
  app.
- Guarded release installer, menu bar launch, app archive, and quality gate
  checks against accidental removal from the local release gate.
- Hardened TUI subprocess cancellation by refusing already-aborted launches and
  cleaning abort listeners after command exit.
- Kept JSON and JSONL failure modes machine-readable by avoiding duplicate
  human stderr after structured error payloads or failed events.
- Enforced explicit-any linting in the TUI TypeScript source.

### Security

- Added private vulnerability reporting guidance and Dependabot monitoring for
  GitHub Actions, npm, and Swift package dependencies.

## 0.2.0 - 2026-07-01

### Breaking

- Removed built-in AI recipe generation (`add --ai`) and the OpenRouter provider.
- Removed `auth` commands, provider credential stores, and the plaintext secret fallback.
- UpdateBar no longer generates recipes or commands itself. External agents author
  recipe JSON; UpdateBar validates, gates, and executes approved commands only.

### Added

- macOS menu bar app with native status item, check/update actions, approval controls,
  config/log shortcuts, and local app bundle packaging.
- Ink/React TUI for terminal status, check, update, logs, and keyboard-driven selection.
- `scan` and selective `init` flows for discovering locally installed tools and adding
  selected candidates as untrusted recipes.
- `guide agent` and recipe `template` commands for external-agent workflows.
- `validate` for manifest or single-recipe JSON.
- Per-command `approve` / `approvals` / `revoke`.
- `--exit-zero-on-outdated` on `check` and `status`.
- `manifest.lock` / `state.lock` cross-process file locks.
- Stable JSON/JSONL status, check, and update contracts for automation and presentation
  layers.
- GitHub Actions release workflow now builds CLI archives for macOS/Linux and an
  unsigned macOS app archive.

### Fixed

- Menu bar status no longer reports `Up to date` when errors or unapproved commands
  need attention.
- Menu bar long-running actions can be cancelled and overlapping actions are blocked.
- Menu bar CLI fallback now surfaces structured JSON error messages.
- Menu bar error state now exposes `Open TUI` and `View Logs` recovery actions.

### Security

- Recipe child processes now receive an allowlisted environment
  (`PATH`, `HOME`, `LANG`, `LC_ALL`, `LC_CTYPE`, `TMPDIR`, `USER`) instead of a denylist.
- Recipe commands run via `/bin/sh -c` with no login shell; shell startup files
  cannot re-inject secrets.

## 0.1.0

- Initial CLI: manifest validation, config, check/status/list/update,
  item management, import/export, explicit add, edit.
- Smoke tests and release packaging scripts.
