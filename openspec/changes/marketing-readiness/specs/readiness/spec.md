# Marketing readiness corrections

## Requirements

- Empty native inventories SHALL state that no items are tracked and SHALL expose the existing Scan & Add action directly.
- Dashboard last-check information SHALL use recorded checks rather than the time a status snapshot was generated.
- Native Settings SHALL explain invalid cache durations before submission, disable unchanged/invalid saves, and save only explicitly edited values without overwriting concurrent unrelated settings.
- Concurrent config mutations SHALL retain both successful changes. Parsed numeric overflow SHALL return the established configuration error contract instead of terminating the process.
- Checks SHALL enforce persisted exact-command approval and recipe eligibility immediately before a command starts. Revoked or replaced command identities SHALL not be launched from a stale batch snapshot.
- External check work SHALL not hold the shared state lock. Result commits SHALL preserve unrelated concurrent state and SHALL not restore removed recipes from stale work.
- Native progress SHALL remain visible while file notifications are coalesced during active work; the completion refresh SHALL show authoritative state. A menu refresh SHALL reuse its loaded status/history for a visible Dashboard.
- TUI recipe prompts SHALL use supported CLI syntax, and the history entry SHALL describe the stored-history surface it opens.
- Primary website installation paths SHALL disclose supported macOS architecture and SHALL offer actionable install instructions for both audience routes.
- Existing approval semantics, security caveats, CLI JSON/JSONL shapes and supported platform requirements SHALL remain intact.

## Verification

Regression tests cover the concurrent mutations, overflow, stale check commands, short state transactions, empty native inventory, settings validation, refresh reuse and prompt commands. Actual CLI, native UI and responsive website evidence accompanies the final gate. Publication is successful only after signed assets, feed/tap metadata and the live site are verified.
