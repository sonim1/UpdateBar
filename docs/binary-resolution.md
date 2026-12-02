# Binary Resolution

UpdateBar presentation layers that need to launch the Swift CLI should resolve
the `updatebar` binary in this order:

1. `UPDATEBAR_BIN` environment override.
2. Configured binary path, when a presentation layer exposes one.
3. Bundled `updatebar` next to the macOS app resources.
4. `updatebar` on `PATH`, including `/opt/homebrew/bin` and `/usr/local/bin`
   for Finder-launched macOS apps with a sparse environment.

Explicit override paths must be executable. Bundled and `PATH`
candidates are used only when executable. Relative `PATH` entries such
as `.` are ignored for presentation-layer subprocess resolution. To run a SwiftPM
development build, set `UPDATEBAR_BIN` to the executable you built.

The Swift Menu Bar layer uses `UpdateBarBinaryResolver`. The Ink TUI package
uses its Node `resolveUpdateBarBinary` implementation with the same order and
prefers `UPDATEBAR_BIN` when it spawns the Swift CLI.
