# Pillbox

A macOS menu bar pill that shows your local AI coding agents: which are working, which need you, and which just finished.

Supports Claude Code, Codex CLI, and T3 Code. Install it and it works, no setup required.

The pill appears with agent activity and disappears when the last activity ends. Pillbox keeps watching for new activity in the background. To access Settings while the pill is hidden, reopen Pillbox from Finder or Spotlight.

> Status: early development. The app skeleton, the passive Codex source, and the T3 Code source exist. See [docs/DESIGN.md](docs/DESIGN.md).

## Develop

Requires macOS 15+ and a Swift 6 toolchain (Xcode).

```sh
# Build
swift build

# Test (headless; asserts on engine output only)
swift test

# Run against your real agent data
swift run Pillbox

# Run against the checked-in fixture tree, with the list panel open
PILLBOX_DATA_ROOT="$PWD/Fixtures/home" swift run Pillbox --open-panel
```

`PILLBOX_DATA_ROOT` replaces the home directory as the root for agent data (`<root>/.codex/sessions`, and so on). A root that holds `pillbox-fixture.json` also pins the clock and the process list, so the fixture works whenever you run it. See `Sources/PillboxEngine/FixtureTree.swift`. `Fixtures/home` has a working terminal Codex session (`atlas`), a done one (`ledger`), and a working Codex Desktop session (`notes`).

`Fixtures/home/.t3` holds a small T3 Code database with one thread per state. The working Claude and approval Codex threads each have a matching provider file. The T3 Claude thread shares `harbor` with a separate terminal Claude session. Rebuild the database with `Scripts/make-t3-fixture.sh`, which loads `Fixtures/t3/schema.sql` and `seed.sql`.

Verification hooks: the pill button has accessibility identifier `pillbox.pill`, and the panel window has `pillbox.panel`.

### Layout

- `Sources/PillboxEngine`: UI-free core. `AgentSource`, `AgentSession`, `Engine`, `Presenter`, `CodexSource`, `T3Source` (read-only SQLite).
- `Sources/PillboxApp`: the menu bar app. `StatusItemPresenter` is the AppKit `Presenter`.
- `Tests/PillboxEngineTests`: `Harness` builds a fake data root, process list, and clock from real-shaped rollout lines.
- `Sources/PillboxHook`: hook adapter; see [the hook protocol](docs/hook-protocol.md).

## Privacy

Pillbox reads agent state from `~/.claude`, `~/.codex`, and `~/.t3` on your Mac. Optional T3 pairing connects to the local T3 server using a read-only grant stored in Keychain. The app also checks for updates.

## License

MIT
