# Pillbox design (v1)

Pillbox is an open source macOS menu bar app that shows which local AI coding agents are running, which ones need you, and which ones just finished. It must work the moment it is installed.

## Goals

1. **Done**: tell the user when an agent finishes.
2. **Overview**: show every running agent session at a glance.
3. **Needs you**: tell the user when an agent waits for approval or input. This needs the optional hooks for Claude Code and Codex; T3 Code reports it without hooks.

## Sources (v1)

Each source is an adapter conforming to one `AgentSource` interface that emits `AgentSession` values.

| Source | Default (passive, no config changes) | With hooks enabled |
|---|---|---|
| Claude Code | process scan, transcripts in `~/.claude/projects/*/*.jsonl` | `SessionStart`, `UserPromptSubmit`, `PermissionRequest`, `Notification`, `Stop`, `SessionEnd` |
| Codex CLI | process scan, rollouts in `~/.codex/sessions/**/rollout-*.jsonl` (`task_started`, `task_complete`) | `SessionStart`, `UserPromptSubmit`, `PermissionRequest`, `Stop` in `~/.codex/hooks.json` |
| T3 Code | read-only SQLite at `~/.t3/userdata/statev2.sqlite` (runs, pending `runtime_requests`) | n/a |

- If the T3 schema check fails, Pillbox stops reading SQLite and offers WebSocket pairing (`orchestration.subscribeShell`). Users can also opt into pairing up front.
- A session launched by T3 Code is shown once, as a T3 Code row with a provider badge (Claude, Codex). Detection: the agent process descends from the T3 app, the Codex rollout has `originator: "T3 Code"`, or the Claude `--session-id` matches.
- A session launched directly in a terminal shows as Claude or Codex.
- Desktop apps: Claude Code inside Claude.app (transcript `entrypoint: claude-desktop`) shows as "Claude App". Codex inside the Codex desktop app (rollout `originator: Codex Desktop`) shows as "Codex App". The host is taken from these file markers first, and the process tree is a cross-check. Plain chats in Claude.app or ChatGPT.app live in the cloud and are out of scope.

## Hooks

- Off by default. One click in the popover ("Get alerted when Claude/Codex needs you") installs them after showing a preview of the change.
- User level only: `~/.claude/settings.json` and `~/.codex/hooks.json`. No `PreToolUse` or `PostToolUse`.
- Pillbox appends only its own marked entries, backs up the file before writing, never edits other entries, and never touches Codex `notify`. Uninstall removes only marked entries. After a Codex change, Pillbox tells the user to re-approve with `/hooks`.
- Every hook runs `pillbox-hook`, which sends the event to the app over a Unix socket and exits 0 within milliseconds, even when the app is not running. A hook must never block, slow, or fail an agent.
- The `pillbox-hook` event format is a public protocol, so other agents can report to Pillbox without app changes.

## UI

- A pill in the menu bar (`NSStatusItem`). Clicking it opens a non-activating panel (`NSPanel`). Native macOS look: SF Symbols, system materials, Liquid Glass on macOS 26+.
- Pill states:
  - Normal: icon and count of active sessions, for example "⚡ 3".
  - Needs you: orange, stays orange until handled.
  - Done: "✓ Done" for about 4 seconds.
- No system notifications. Instead the panel opens on its own:
  - Needs you: about 8 seconds, then the pill stays orange.
  - Done: about 4 seconds.
  - Simultaneous events are merged into one panel.
  - It never takes focus. It does not open during Focus/Do Not Disturb or full screen apps; only the pill changes.
- Each row: host icon with provider badge, project name, session title (T3 thread title, or first prompt), state, elapsed time. No agent output text.
- Done sessions stay until clicked or the session ends. A session ends when its process exits. A desktop-app session has no process of its own, so it ends after 30 minutes without file activity. Ended sessions hide after 10 minutes. The pill counts only working and needs-you sessions.
- Clicking a row jumps to the session: T3 via `t3code://threads/{environmentId}/{threadId}`, terminal sessions by activating the terminal app, Claude App and Codex App sessions by activating that app (or a deep link if one exists).
- First launch: the list appears immediately, with a single hint row to enable alerts. No onboarding flow.
- English UI using String Catalogs for later localization.

## Technical

- Swift and SwiftUI, macOS 15+.
- Rendering goes through a `Presenter` interface so a `LiveActivityPresenter` (ActivityKit, macOS 27.3+) can be added later without changing the core.
- Launch at login enabled on first run via `SMAppService`, can be turned off.
- No telemetry. The only network access is Sparkle update checks. Data read from `~/.claude`, `~/.codex`, and `~/.t3` stays on the machine.

## Distribution

- Developer ID signed and notarized DMG, Sparkle updates, Homebrew cask in a personal tap.
- Not on the Mac App Store: the sandbox blocks reading agent state and installing hooks.

## Later

- Select the exact terminal tab (iTerm2, Terminal via AppleScript).
- Allow/Deny from the panel.
- Cost and usage stats.
- Live Activities via ActivityKit.
- Adapters for Gemini CLI, opencode, Cursor.

## Decisions on record

- **Self-drawn UI over ActivityKit for v1.** Mac ActivityKit exists only from macOS 27.3 (beta as of 2026-11), the installed Xcode 27.2 SDK marks it unavailable, auto-expand on Mac is unverified, and activities are limited to 8 hours.
- **Passive by default, hooks opt-in.** Install-and-go matters more than the needs-you signal on day one.
