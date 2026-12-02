# Release

## Automatic release contract

The normal graph is:

```text
trusted same-repo PR
  -> locally prepared version and read-only CI validation
  -> strict, up-to-date merge to current main
  -> exact annotated tag
  -> explicit release.yml dispatch
  -> verify (macOS/Linux) -> package -> publish -> notify
  -> GitHub Release + R2/Sparkle + Homebrew tap
```

Commit the code changes and a nonempty entry under the canonical
`## Unreleased` heading. With the branch up to date with `origin/main`,
generate the default patch candidate:

```bash
bash Scripts/prepare-pr-version.sh origin/main HEAD patch
```

Review and commit the changes to `version.env`,
`Sources/UpdateBarCLI/UpdateBarVersion.swift`, and `CHANGELOG.md`. The
helper moves the release notes to the versioned section and leaves an empty
`## Unreleased`. For `release:minor` or `release:major`, pass `minor` or
`major` to the same command. Rerun it when the release kind or base version
changes. Changes limited to root Markdown, `docs/`, `openspec/`, and
`Scripts/landing-contract-test.sh` need no app version bump.

On maintainer-owned PRs, CI runs the helper from the exact base commit against
the submitted head and checks that the three files already match. A mismatched
candidate fails the required CI lanes. Fork and Dependabot PRs still run
read-only platform and TUI checks; prepare release-relevant changes on a
maintainer branch before merging them.

### Required repository setup

- Create the `release:minor` and `release:major` labels.
- Protect `main` with strict, up-to-date `macos` and `linux` checks.
- Restrict the `release-tagging` environment to the `main` branch. Store the
  private half of the repository's dedicated writable tag deploy key there.
  Allow the DeployKey actor to create `v*` tags and block updates and deletions
  for every actor. GitHub applies the creation bypass to all writable deploy keys,
  so keep this repository’s tagging key as its only writable deploy key. Store its
  private half only as `RELEASE_TAG_DEPLOY_KEY` in this environment.
- Configure the `release` environment with a **tag** deployment rule for
  `v*`. The tagging workflow dispatches the release workflow on the verified
  version tag. Apple signing, Sparkle, R2 and Homebrew credentials belong in
  this environment.
- Configure the Homebrew App credentials as described in the
  [README](../README.md#release-maintainer-setup). During migration, remove the
  obsolete repository secret `VERSION_GITHUB_APP_PRIVATE_KEY` and variable
  `VERSION_GITHUB_APP_ID` once local version preparation and read-only PR
  validation are in use.

Run `Scripts/setup-release-secrets.sh` for the other `release` environment
values. It reads exported variables or the git-ignored `.env.release.local`.
In that file, PEM values support escaped newlines or a complete quoted
multiline block. Keep private keys out of logs and version control.

The checked-in Homebrew formula/cask metadata is a coherent packaging snapshot;
it may differ from both the candidate version in `version.env` and the latest
public GitHub Release. The release workflow notifies the public tap after the
GitHub Release becomes public. That notification can fail or lag independently,
so verify the tap and rerun its dispatch when necessary.

Release checklist:

```bash
bash Scripts/quality-gate.sh
rm -f dist/*.tar.gz dist/*.dmg dist/*.sha256 dist/*.sha256.sig
Scripts/build-release.sh
APP_DMG="$( \
  SPARKLE_PUBLIC_ED_KEY="$UPDATEBAR_RELEASE_SPARKLE_PUBLIC_KEY" \
  DEVELOPER_ID_APPLICATION="$UPDATEBAR_RELEASE_SIGNING_IDENTITY" \
  NOTARYTOOL_KEYCHAIN_PROFILE="$UPDATEBAR_RELEASE_NOTARY_PROFILE" \
  Scripts/build-app-dmg.sh \
)"
bash Scripts/app-dmg-smoke-test.sh "$APP_DMG"
bash Scripts/install-release.sh --help
UPDATEBAR_VERIFY_STATIC_ONLY=1 bash Scripts/verify-homebrew-metadata.sh
```

The automatic workflow creates the annotated tag after the protected `main`
merge and explicitly dispatches `release.yml` with that exact tag. Manual
dispatch is publication-capable, not a dry run; use it only for recovery after
verifying an existing tag.

### Recover a tag when dispatch fails

If the automatic workflow created the tag but failed before dispatch, verify the
remote tag is annotated and on current `main`, then dispatch that exact tag:

```bash
release_tag=vX.Y.Z
git fetch --prune --no-tags origin \
  '+refs/heads/main:refs/remotes/origin/main' \
  "+refs/tags/$release_tag:refs/tags/$release_tag"
git show-ref --verify --quiet "refs/tags/$release_tag"
test "$(git cat-file -t "refs/tags/$release_tag")" = tag
git merge-base --is-ancestor "refs/tags/$release_tag^{commit}" "refs/remotes/origin/main^{commit}"
gh workflow run release.yml --ref "$release_tag" -f tag="$release_tag"
```

Do not move or recreate the tag. Recovery executes the workflow definition from
that exact tag, not from movable `main`. See the recovery checklist in
[release-workflow.md](release-workflow.md) before manually dispatching a tag.

The `release` environment also holds `CLI_CHECKSUM_PRIVATE_KEY`, a PEM
RSA private key, provisioned separately from the Apple and Sparkle keys.
The package job signs each platform's canonical `.sha256` sidecar with RSA
and SHA-256, verifies it against the public key embedded in
`Scripts/install-release.sh`, and stages the resulting `.sha256.sig` files in
the immutable release bundle. The publisher checks both signatures before
publishing, including retries. GitHub environment secrets cannot be exported.
If the signing key is lost, provision a replacement in the protected environment,
review and publish its public key in the installer, and announce the key change.
Previously signed archives still require their corresponding trusted public key.
To inspect the current public key, run
`bash Scripts/install-release.sh --print-checksum-key`.

The standalone installer downloads with `curl` and authenticates the checksum
for the selected version and platform before extracting it with `tar`. Only the two verified 0.6.37
archive hashes are pinned for the transition. The installer requires OpenSSL
for signature verification and either `shasum` or `sha256sum` for archive
integrity. A user requesting `latest` relies on GitHub to select the latest tag.

On macOS, `Scripts/quality-gate.sh` prefers `/Applications/Xcode.app` when it is
available so `swift test` can find `XCTest`. Before running Swift tests, the
gate checks that the selected developer directory contains `XCTest.framework`;
if it prints `Swift XCTest not found`, set `DEVELOPER_DIR` explicitly or follow
the recovery steps in `docs/troubleshooting.md`.
The quality gate also builds the debug `updatebar` executable before Swift
tests and sets `UPDATEBAR_TEST_BIN` so CLI integration tests run the freshly
built binary instead of an older `.build/debug/updatebar`. When running Swift
tests manually after CLI changes, use:

```bash
swift build --product updatebar
UPDATEBAR_TEST_BIN=$PWD/.build/debug/updatebar swift test
```

The quality gate runs Homebrew metadata verification with
`UPDATEBAR_VERIFY_STATIC_ONLY=1`, which checks formula/cask metadata without
comparing local `dist` checksums. Use strict verification before publishing.

Build a local release archive:

```bash
Scripts/build-release.sh
```

`Scripts/build-release.sh` regenerates `Sources/UpdateBarCLI/UpdateBarVersion.swift`
from `version.env` before compiling. If `version.env` changes during development, run
`Scripts/generate-version-source.sh` before tests.

Linux release archives pass `--static-swift-stdlib` to SwiftPM so the published
binary does not require a Swift toolchain on user machines.

The CLI archive is intentionally unsigned. `Scripts/build-release.sh`
normalizes archive metadata and uses `gzip -n`; the final SHA is still the SHA
of the exact binary built by that runner and toolchain. By default, the binary
is kept unstripped to preserve runtime compatibility; if you need stripping in
a known-good toolchain, run with `UPDATEBAR_STRIP_BINARY=1`. Set
`UPDATEBAR_AD_HOC_CODESIGN=1` only for local experiments. The macOS app
distribution path requires Developer ID signing, notarization, stapling, and
Gatekeeper assessment before publishing.

The Swift CLI release archive is intentionally independent from Node and Ink.
`Scripts/build-release.sh`, `Scripts/archive-smoke-test.sh`, and the Homebrew
formula install only `updatebar`.

Archive smoke test:

```bash
bash Scripts/archive-smoke-test.sh
```

Edge-case CLI checks:

```bash
Scripts/e2e-edgecases.sh
```

This runs an intentionally strict import/add/validate/remove/check flow against a temp home
directory and asserts expected success/failure exit codes for risky paths (including
`config` unknown key handling, duplicate prevention, and missing-item removal failures).
Use a prebuilt binary if needed:

```bash
UPDATEBAR_BIN=.build/debug/updatebar Scripts/e2e-edgecases.sh
```

Local app bundle for development:

```bash
SPARKLE_PUBLIC_ED_KEY="$UPDATEBAR_RELEASE_SPARKLE_PUBLIC_KEY" Scripts/package-app.sh
open dist/UpdateBar.app
```

The app packaging script creates `dist/UpdateBar.app` with the menu bar executable
in `Contents/MacOS/UpdateBar` and the CLI in `Contents/Resources/updatebar`.
The public `v0.6.1` app release remains available as the legacy asset
`UpdateBar-0.6.1-macos-arm64.app.tar.gz`. Documentation for that release called
the DMG the "next published app release". Current tagged macOS releases upload
the canonical Apple Silicon asset `UpdateBar-<version>-macos-arm64.dmg` and its
`.sha256` checksum.
`Scripts/build-app-dmg.sh` verifies the selected Developer ID identity and
notary profile before packaging, then signs the app and DMG, notarizes, staples,
performs Gatekeeper assessments, and publishes the checksum first and the DMG
last as the commit marker under a same-release lock. Any interrupted publish
removes only outputs created by that invocation.
`Scripts/app-dmg-smoke-test.sh` mounts the DMG read-only and verifies its app,
Applications shortcut, Sparkle framework, feed URL, public key, and checksum.
Because notarization stapling and toolchain drift change rebuilt DMG contents,
the release workflow's temporary pre-release metadata check uses
`UPDATEBAR_VERIFY_STATIC_ONLY=1`. It validates the committed formula and cask
structure without comparing their SHAs to the fresh build. After the assets are
public, release manifest/tap automation performs the authoritative
post-publication SHA and DMG cask update from those published assets.
The checked-in `0.6.3` Homebrew snapshot is not authoritative. Tap automation
uses each published release's canonical manifest and assets, but the public tap
can temporarily lag if its notification or update workflow fails.
Signing/notarization are not part of the CLI release.

The DMG builder requires these environment values on Apple Silicon macOS:

- `SPARKLE_PUBLIC_ED_KEY`: canonical 32-byte Sparkle public key in Base64
- `DEVELOPER_ID_APPLICATION`: exact Developer ID Application identity string
- `NOTARYTOOL_KEYCHAIN_PROFILE`: keychain profile name for `xcrun notarytool`
- optional `NOTARYTOOL_KEYCHAIN`: keychain file path holding the
  notary profile (used by CI, which stores credentials in a temporary keychain)
- optional `UPDATEBAR_SIGN_ENTITLEMENTS_FILE`: entitlements file path for `codesign`

`Scripts/build-app-dmg.sh` passes the signing inputs to `package-app.sh`, which
signs inside-out. The builder refuses to start packaging if the identity or
notary profile cannot be verified.

### Signed releases in CI

The release workflow fails closed unless the `release` Environment contains the
current signing/notary inputs. It never publishes an unsigned or unnotarized app
fallback.

Environment variables:

- `DEVELOPER_ID_APPLICATION`: exact Developer ID Application identity string
- `SPARKLE_PUBLIC_ED_KEY`: canonical Sparkle public key

Environment secrets:

- `APPLE_CERTIFICATE_P12_BASE64`: base64-encoded PKCS#12 export of the
  Developer ID Application certificate (with private key)
- `APPLE_CERTIFICATE_PASSWORD`: password protecting the `.p12`
- `APPLE_NOTARY_KEY_P8_BASE64`: base64-encoded App Store Connect API key
- `APPLE_NOTARY_KEY_ID`: App Store Connect API key ID
- `APPLE_NOTARY_ISSUER_ID`: App Store Connect issuer ID
- `SPARKLE_PRIVATE_ED_KEY`: UpdateBar's Sparkle Ed25519 private key

Configure these values through protected GitHub settings; never put private
certificate material, API keys, or notary credentials in the repository.

Local signed + notarized DMG, after its notary profile already exists in the
selected keychain:

```bash
SPARKLE_PUBLIC_ED_KEY="$UPDATEBAR_RELEASE_SPARKLE_PUBLIC_KEY" \
DEVELOPER_ID_APPLICATION="$UPDATEBAR_RELEASE_SIGNING_IDENTITY" \
NOTARYTOOL_KEYCHAIN_PROFILE="$UPDATEBAR_RELEASE_NOTARY_PROFILE" \
Scripts/build-app-dmg.sh
```

The printed path is the notarized, stapled DMG. Verify it with
`Scripts/app-dmg-smoke-test.sh <printed-path>` before release.

The app bundle does not currently include the Ink TUI. Run `updatebar tui` to
launch it: the command first honors an executable `UPDATEBAR_TUI` override,
then prefers the bundled CLI, and finally falls back to `updatebar-tui` from
the user's `PATH`.

Ink TUI packaging:

```bash
Scripts/tui-smoke-test.sh
```

Release identity:

- GitHub repo slug: `sonim1/UpdateBar`.
- Public latest release: use the repository's GitHub Releases page.
- Repository candidate: use the canonical value in `version.env`.
- Coherent checked-in Homebrew packaging snapshot: `0.6.3` (it may differ from
  both the public tap and an in-flight candidate).
- Published prebuilt CLI archives cover Apple Silicon macOS and Linux x86_64.
  Current tags publish `UpdateBar-<version>-macos-arm64.dmg`. The workflow fails
  if signing, notarization, or Sparkle public-key inputs are unavailable.
- Homebrew tap target: `sonim1/homebrew-tap`.
- Formula source lives in `Packaging/homebrew/updatebar.rb`; copy it to the tap as
  `Formula/updatebar.rb` when publishing a Homebrew release. The formula SHA must
  come from the final uploaded release asset's `.sha256`, not from a later local
  rebuild.
- App cask source lives in `Packaging/homebrew/Casks/updatebar-app.rb`; copy it to
  the tap as `Casks/updatebar-app.rb`. The cask installs `UpdateBar.app` and links
  its bundled CLI as `updatebar`. The `updatebar` formula remains available for
  CLI-only installations.
- Ink TUI formula source lives in `Packaging/homebrew/updatebar-tui.rb`; copy it
  to the tap as `Formula/updatebar-tui.rb` when publishing a TUI formula update.
  For source checkouts, build the Ink TUI with npm:

```bash
npm --prefix tui run build
```

Before automatic release:

- `CHANGELOG.md` has an entry matching `version.env`.
- The exact candidate section for `version.env` is present and nonempty;
  `Scripts/extract-changelog-section.sh v<version>` can print it for inspection.
  `plan-release.sh` validates the section, while `publish-release.sh` creates
  the GitHub Release with GitHub-generated notes (`--generate-notes`).
- Git remote and formula URLs match `sonim1/UpdateBar`.
- Smoke test passes from a clean `UPDATEBAR_HOME`.
- TUI smoke test passes and verifies the npm package contents.
- Archive-install smoke passes: unpack the archive, run `updatebar --version`,
  `updatebar guide agent`, and `updatebar template recipe --kind npm`.
- `UPDATEBAR_VERIFY_STATIC_ONLY=1 Scripts/verify-homebrew-metadata.sh` passes for
  the coherent checked-in formula/cask snapshot; it does not require the files
  to equal the repository candidate/tag or fresh local hashes.
- After publication, tap automation updates the authoritative formula/cask/TUI
  versions and hashes from the public release assets.
- `bash Scripts/homebrew-packaging-test.sh` passes.
- `updatebar status --json` remains compatible with the documented menu bar contract.
- Recipe command errors and child environments do not expose common provider or GitHub tokens.

## Rollback or Yank

Prefer a fixed patch release over rewriting a published tag. If a release must
be pulled back, keep the public trail clear:

1. Confirm the bad version, affected assets, and whether Homebrew tap metadata
   has already been updated.
2. Mark the GitHub Release notes as yanked or superseded, including the fixed
   version users should install.
3. Revert or update the tap formula/cask to a known-good version; do not leave
   Homebrew metadata pointing at missing assets.
4. Cut a patch release with a matching `version.env`, `CHANGELOG.md` entry,
   archives, checksums, formula, and cask metadata.
5. Avoid force-pushing or deleting tags unless the release was never consumed
   and every downstream reference has been checked.
