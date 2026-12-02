# Pillbox

Pillbox shows your coding agents' live activity in the macOS menu bar. See which agents are working or need you. The pill hides when activity ends and reappears when new work starts.

![Pillbox showing three active sessions alongside other macOS menu bar activities](docs/verification/preview-pill.gif)

[Watch as MP4](docs/verification/preview-pill.mp4)

## Supported agents

**Claude Code · T3 Code · Codex CLI · OpenCode 2 (Desktop and CLI)**

The demo shows Claude Code, T3 Code, and Codex CLI in that order. The number is the total count of active sessions.

[See the agent roadmap](ROADMAP.md#priority-for-zero-setup-detection).

## Install

Requires macOS 15+ on Apple silicon.

```sh
brew install --cask eliophan/tap/pillbox
```

Open Pillbox from Launchpad or Spotlight. No terminal needs to stay open.

Or download `Pillbox-<version>.zip` from [Releases](https://github.com/eliophan/pillbox/releases), unzip it, and move `Pillbox.app` to `/Applications`. Pillbox is ad hoc signed and not notarized, so macOS blocks the first launch. Open System Settings → Privacy & Security and choose Open Anyway, or run:

```sh
xattr -dr com.apple.quarantine /Applications/Pillbox.app
```

### Build from source

Requires Xcode with the macOS 26 SDK or later.

```sh
brew install eliophan/tap/pillbox
pillbox
```

This builds the formula and runs Pillbox in the terminal, so keep that terminal open. To build and install the released version without Homebrew, run:

```sh
installer="$(mktemp)"
curl -fsSLo "$installer" https://raw.githubusercontent.com/eliophan/pillbox/main/Scripts/install.sh &&
  bash "$installer"
rm -f "$installer"
```

Open `~/Applications/Pillbox.app` after installation. To update, use `brew upgrade eliophan/tap/pillbox` or rerun the source installer for your installation method.

Click the pill to see sessions. Right-click it for Settings, where you can enable Agent Alerts, pair T3 Code, or check for updates. Packaged builds check GitHub on launch and daily. macOS update notifications are opt-in.

## Build and contribute

```sh
git clone https://github.com/eliophan/pillbox.git
cd pillbox
swift run Pillbox
```

[Contributing](CONTRIBUTING.md) · [Releases](https://github.com/eliophan/pillbox/releases) · [MIT License](LICENSE)
