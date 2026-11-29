# Pillbox

A macOS menu bar pill that shows your local AI coding agents: which are working, which need you, and which just finished.

Supports Claude Code, Codex CLI, and T3 Code. Install it and it works, no setup required.

> Status: design phase. No code yet. See [docs/DESIGN.md](docs/DESIGN.md).

## Privacy

Pillbox reads agent state from `~/.claude`, `~/.codex`, and `~/.t3` on your Mac. Nothing leaves your machine. The only network request is the update check.

## License

MIT
