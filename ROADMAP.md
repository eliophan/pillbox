# Pillbox roadmap

| Milestone | Scope |
| --- | --- |
| **Public source preview** | Build from source on macOS, run CI, and cover Claude Code, Codex CLI, and T3 Code. Provide an ad hoc signed preview for testing and a Homebrew formula that builds locally. |
| **More local agents** | Start with OpenCode CLI and Desktop. Then investigate GitHub Copilot CLI, Gemini CLI, Qwen Code, Pi, and Goose. |
| **Mac distribution** | Ship a Developer ID-signed, notarized disk image when signing is available. Add a Homebrew cask and test Sparkle updates between signed versions. |
| **Further integrations** | Investigate Hermes, OpenClaw, Cursor, Windsurf, and other agents with local session signals. |

Pick an existing [issue](https://github.com/eliophan/pillbox/issues) or open one with the agent version, its local session source, and the states that source exposes. Start from the [contributor guide](CONTRIBUTING.md). Distribution work is tracked in [#12](https://github.com/eliophan/pillbox/issues/12).
