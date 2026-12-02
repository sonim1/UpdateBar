# Install

UpdateBar supports three install paths: a Homebrew app cask with the bundled
CLI, a standalone CLI, and a manual macOS app bundle. Use the cask for normal
macOS installs, the formula or GitHub release installer for CLI-only installs,
and the manual app bundle when installing without Homebrew.

Published Homebrew formula and cask assets currently target Apple Silicon
macOS (`arm64`). Intel Mac users should build from source until x86_64 or
universal macOS assets are published.

## After Any CLI Install

Verify the installed CLI without a checkout:

```bash
updatebar --version
updatebar doctor
updatebar scan
updatebar status --json --exit-zero-on-outdated >/dev/null
```

From a source checkout, run the same checks with one-command verification:

```bash
Scripts/cli-smoke-test.sh
```

The smoke test runs:

```bash
updatebar --version
updatebar doctor
updatebar scan
updatebar status --json --exit-zero-on-outdated
```

To verify a specific binary instead of `updatebar` on `PATH`:

```bash
UPDATEBAR_BIN=/full/path/to/updatebar Scripts/cli-smoke-test.sh
```

## Homebrew CLI Only

```bash
brew tap sonim1/tap
brew install sonim1/tap/updatebar
updatebar doctor
```

Use this path when you want the CLI without the menu bar app.

Upgrade:

```bash
brew update
brew upgrade sonim1/tap/updatebar
```

## GitHub Release CLI Binary

```bash
curl -fsSL https://raw.githubusercontent.com/sonim1/UpdateBar/main/Scripts/install-release.sh | bash
updatebar doctor
```

Install a specific version:

```bash
curl -fsSL https://raw.githubusercontent.com/sonim1/UpdateBar/main/Scripts/install-release.sh | bash -s -- vX.Y.Z
```

Replace `vX.Y.Z` with a published release tag.

Set `UPDATEBAR_INSTALL_PREFIX` when installing outside `~/.local/bin`.
The installer downloads with `curl`, checks the requested tag and platform,
and verifies the archive with `shasum` or `sha256sum` before extraction with `tar`. Signed CLI releases include a `.sha256.sig` file; OpenSSL
verifies it against the public key embedded in the installer. Version 0.6.37
uses the two pinned checksums from its [release verification](releases/0.6.37-verification.md).
Earlier unsigned versions can be built from source. Keep your installer source
trusted, since it contains the verification key.

Upgrade by rerunning the installer. The default installs the latest GitHub
Release:

```bash
curl -fsSL https://raw.githubusercontent.com/sonim1/UpdateBar/main/Scripts/install-release.sh | bash
```

## macOS App Bundle

The app bundle is optional and installs `UpdateBar.app`. It is a menu bar app,
so double-clicking it should show an `UB` menu bar item instead of a Dock window.

```bash
brew tap sonim1/tap
brew install --cask sonim1/tap/updatebar-app
```

The cask installs `UpdateBar.app` and links its bundled CLI as `updatebar` on
your Homebrew `PATH`:

```bash
updatebar --version
```

That link targets the installed app bundle, rather than a versioned Cask
directory. When the app updates itself through Sparkle, `updatebar` therefore
uses the CLI from the replacement app bundle too; no separate CLI upgrade is
needed.

If both the standalone formula and app cask were installed before this combined
package was available, switch the CLI link to the cask once:

```bash
brew uninstall --formula sonim1/tap/updatebar
brew reinstall --cask sonim1/tap/updatebar-app
hash -r
updatebar --version
```

The optional terminal UI is a separate formula. Launch it with `updatebar tui`:

```bash
brew install sonim1/tap/updatebar-tui
```

Upgrade:

```bash
brew update
brew upgrade --cask sonim1/tap/updatebar-app
```

Manual GitHub Release install:

```bash
VERSION=0.6.15
ARCH=arm64
curl -fL "https://github.com/sonim1/UpdateBar/releases/download/v${VERSION}/UpdateBar-${VERSION}-macos-${ARCH}.dmg" -o /tmp/UpdateBar.dmg
open /tmp/UpdateBar.dmg
```

Drag `UpdateBar.app` to the mounted DMG's `Applications` shortcut. Current DMGs
use the `UpdateBar-<version>-macos-arm64.dmg` name and are signed, notarized,
stapled, and verified with Gatekeeper before publication. The historical
`v0.6.1` release used a legacy `.app.tar.gz` asset instead.

Runtime logs are written to:

```
~/Library/Logs/UpdateBar/updatebar-menubar.log
```

## Uninstall

Remove the standalone formula CLI:

```bash
brew uninstall sonim1/tap/updatebar
```

Remove the app and its bundled CLI link:

```bash
brew uninstall --cask sonim1/tap/updatebar-app
```

If you installed with the GitHub Release installer, remove the installed binary
from your install prefix:

```bash
rm -f "${UPDATEBAR_INSTALL_PREFIX:-$HOME/.local/bin}/updatebar"
```

User data is not removed automatically. Delete it manually only when you no
longer need manifests, state, or logs:

```bash
rm -rf "${UPDATEBAR_HOME:-$HOME/.updatebar}"
rm -rf "$HOME/Library/Logs/UpdateBar"
```
