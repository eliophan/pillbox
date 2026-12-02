# Pillbox roadmap

| Milestone | Scope |
| --- | --- |
| **Public source preview** | Build from source on macOS, run CI, and cover Claude Code, Codex CLI, and T3 Code. Provide an ad hoc signed preview for testing and a Homebrew formula that builds locally. |
| **More local agents** | Start with OpenCode CLI and Desktop, then work through the priority list below. |
| **Mac distribution** | Ship a Developer ID-signed, notarized disk image when signing is available. Add a Homebrew cask and test Sparkle updates between signed versions. |
| **Further integrations** | Validate live session signals for the CLI, desktop, and self-hosted candidates below. |

## Priority for zero-setup detection

These are planned integrations. The table lists candidate signals for each adapter. Validate them against a live session on macOS before claiming support.

| Product | Signals Pillbox could read |
| --- | --- |
| **OpenCode CLI / Desktop** | Local SQLite, running processes, and the event API when reachable. [API](https://opencode.ai/docs/api) |
| **GitHub Copilot CLI** | Local `session-state` directory. Optional hooks expose session lifecycle events. [Configuration directory](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-config-dir-reference) · [Hooks](https://docs.github.com/en/copilot/reference/hooks-reference) |
| **Gemini CLI** | Per-project session files under `~/.gemini/tmp/<project>/chats/`. [Session management](https://geminicli.com/docs/cli/session-management/) |
| **Qwen Code** | Per-project JSONL files. Daemon mode exposes an API and session updates. [Session storage](https://qwenlm.github.io/qwen-code-docs/en/users/features/headless/) · [Daemon](https://qwenlm.github.io/qwen-code-docs/en/users/qwen-serve/) |
| **Pi** | JSONL sessions organized by working directory. RPC mode streams live events. [Sessions](https://docs.pi.dev/latest/sessions) |
| **Goose CLI / Desktop** | Local SQLite session database, `sessions.db`. [Session management](https://github.com/aaif-goose/goose/blob/main/documentation/docs/guides/sessions/session-management.md) |
| **Hermes Agent** | SQLite session metadata for CLI and gateway in `~/.hermes/state.db`. [Session storage](https://hermes-agent.nousresearch.com/docs/developer-guide/session-storage) |
| **OpenClaw** | Session store and transcripts on the machine running the gateway. [Session management](https://docs.openclaw.ai/concepts/session) |

An adapter should show the pill when work starts and let it hide when activity ends. Process presence and saved history alone are insufficient. Show **Needs You** only when the source explicitly signals an approval or input request.

## Broader coverage

Local session data has been reported for the products below. Verify which signals actually track a running session and record the macOS and product versions tested.

| Group | Candidates |
| --- | --- |
| **CLI agents with session stores** | Factory Droid, Grok Build, Kimi Code, Mistral Vibe, Junie CLI, Kiro CLI, Kilo CLI, Cline CLI, Crush, Qoder CLI, Antigravity CLI, DeepSeek TUI, iFlow CLI, Codebuff, Freebuff, Command Code, Cortex Code, Forge, gptme, Augure Code, Muse Code, MimoCode, StepCode, Prime Agent, OpenCodeReview, Zencoder. [Local session store catalog](https://github.com/kenn-io/agentsview/blob/main/docs/commands.md) |
| **IDEs and desktop apps** | Cursor, Windsurf Cascade, Cline, Roo Code, Kilo Code, GitHub Copilot in VS Code, Zed Agent, Google Antigravity, Kiro IDE, TRAE, Warp, Qoder, CodeBuddy, Positron Assistant, Claude Cowork, Augure Desktop. [Local session store catalog](https://github.com/kenn-io/agentsview/blob/main/docs/commands.md) |
| **General-purpose or self-hosted agents** | OpenHands running locally, Open Interpreter, QClaw, QwenPaw, Kimi OpenClaw. [Local session store catalog](https://github.com/kenn-io/agentsview/blob/main/docs/commands.md) |

## Contribute

Pick an existing [issue](https://github.com/eliophan/pillbox/issues) or open one with the agent version, its local session source, and the states that source exposes. Start from the [contributor guide](CONTRIBUTING.md). Distribution work is tracked in [#12](https://github.com/eliophan/pillbox/issues/12).
