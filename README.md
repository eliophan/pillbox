# Pillbox

Pillbox shows your local coding agents in the macOS menu bar. The pill appears when agents are active, shows when a session needs you or finishes, and hides when the last activity ends. Pillbox keeps watching for new work in the background.

| Agent | Setup |
| --- | --- |
| Claude Code | Local detection. Enable Agent Alerts in Settings for hook-based alerts. |
| Codex CLI | Local detection. Enable Agent Alerts and approve the hooks in Codex with `/hooks` for hook-based alerts. |
| T3 Code | Local SQLite by default. A paired connection is optional. |

Right-click the pill for Settings. With the packaged app, reopen Pillbox from Finder to reach Settings while the pill is hidden.

## Install with Homebrew

The preview formula builds Pillbox locally. It requires Xcode with a macOS 26 SDK.

```sh
brew install eliophan/tap/pillbox
pillbox
```

## Build from source

Use macOS 15 or later and a Swift 6 toolchain with a macOS 26 SDK.

```sh
git clone https://github.com/eliophan/pillbox.git
cd pillbox
swift build
swift test
swift run Pillbox
```

To try Pillbox with synthetic sessions:

```sh
PILLBOX_DATA_ROOT="$PWD/Fixtures/home" swift run Pillbox --open-panel
```

The [contributor guide](CONTRIBUTING.md) covers building a local `.app` and adding agent integrations. [GitHub Releases](https://github.com/eliophan/pillbox/releases) hosts previews.

## Contribute

OpenCode is the first planned addition. Pick a task from the [roadmap](ROADMAP.md) or [GitHub Issues](https://github.com/eliophan/pillbox/issues), then follow the [contributor guide](CONTRIBUTING.md).

Pillbox reads agent state on your Mac. Hooks and T3 pairing are opt-in. See the [design](docs/DESIGN.md) for the app and engine architecture.

[MIT License](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)
