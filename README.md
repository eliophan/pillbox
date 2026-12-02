# Pillbox

Pillbox shows your coding agents' live activity in the macOS menu bar. See which agents are working or need you. The pill hides when activity ends and reappears when new work starts.

![Pillbox showing three active sessions alongside other macOS menu bar activities](docs/verification/preview-pill.gif)

[Watch as MP4](docs/verification/preview-pill.mp4)

## Supported agents

**Claude Code · T3 Code · Codex CLI · OpenCode 2 (Desktop and CLI)**

The demo shows Claude Code, T3 Code, and Codex CLI in that order. The number is the total count of active sessions.

[See the agent roadmap](ROADMAP.md#priority-for-zero-setup-detection).

## Install

Requires macOS 15+ and Xcode with the macOS 26 SDK or later.

```sh
brew install eliophan/tap/pillbox
pillbox
```

Click the pill to see sessions. Right-click it for Settings, where you can opt into Agent Alerts or T3 pairing.

## Build and contribute

```sh
git clone https://github.com/eliophan/pillbox.git
cd pillbox
swift run Pillbox
```

[Contributing](CONTRIBUTING.md) · [Releases](https://github.com/eliophan/pillbox/releases) · [MIT License](LICENSE)
