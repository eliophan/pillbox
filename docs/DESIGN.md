# Pillbox design (v1)

Pillbox is an open source macOS menu bar app that shows which local AI coding agents are running, which ones need you, and which ones just finished. It must work the moment it is installed.

## Goals

1. **Done**: tell the user when an agent finishes.
2. **Overview**: show every running agent session at a glance.
3. **Needs you** tells the user when an agent waits for approval or input. Claude Code and Codex use optional hooks. T3 Code and OpenCode 2 report requests through local APIs or storage.

## Sources (v1)

Each source is an adapter conforming to one `AgentSource` interface that emits `AgentSession` values.

| Source | Default (passive, no config changes) | With hooks enabled |
|---|---|---|
| Claude Code | process scan, transcripts in `~/.claude/projects/*/*.jsonl` | `SessionStart`, `UserPromptSubmit`, `PermissionRequest`, `Notification`, `Stop`, `SessionEnd` |
| Codex CLI | process scan, rollouts in `~/.codex/sessions/**/rollout-*.jsonl` (`task_started`, `task_complete`) | `SessionStart`, `UserPromptSubmit`, `PermissionRequest`, `Stop` in `~/.codex/hooks.json` |
| T3 Code | read-only SQLite at `~/.t3/userdata/statev2.sqlite` (runs, pending `runtime_requests`) | n/a |
| OpenCode 2 Desktop and CLI | running processes, read-only `session_v2` in `~/.local/share/opencode/opencode.db`, and the registered loopback service for pending permissions and forms | n/a |

- If the T3 schema check fails, Pillbox stops reading SQLite and offers WebSocket pairing (`orchestration.subscribeShell`). Users can also opt into pairing up front.
- A session launched by T3 Code is shown once, as a T3 Code row with a provider badge (Claude, Codex). Detection: the agent process descends from the T3 app, the Codex rollout has `originator: "T3 Code"`, or the Claude `--session-id` matches.
- Pillbox lists the T3 threads that T3's own sidebar lists. Delegate, subagent, side-chat, settled, archived and snoozed threads are hidden, and so are threads already seen after they finished. The Claude or Codex transcript behind a hidden thread is hidden too. A hidden delegate or subagent counts toward the thread it belongs to (same `lineage.rootThreadId`). While one runs and the thread's own turn has finished, the thread shows Waiting (`circle-dot-dashed`, grey), as T3's sidebar does. Waiting counts as active but opens no card. The pill shows the Waiting icon only when every active session is waiting. If one asks for approval or input, that thread shows Approval or Input.
- Claude Code and Codex show Waiting when a session is blocked on its subagents. Claude Code: the turn's only open tool calls are foreground `Agent` calls, or the turn ended while a background `Agent` call (`run_in_background`) has not reported back with a `<task-notification>` naming its `<tool-use-id>` (launches older than two hours before the turn ended are ignored, so a lost notification cannot hold Waiting forever). Codex: the turn's only open calls are `wait_agent`. A Waiting transcript outranks a Stop or prompt hook, which cannot see subagents; an approval, input or session-end hook still wins. Subagent transcripts never show as rows: Claude's live under `<session>/subagents/`, and Codex marks its rollouts `thread_source: "subagent"`.
- The paired T3 shell stream does not expose the native provider session ID, so provider-file deduplication can be incomplete when pairing is used.
- OpenCode identifies CLI sessions by explicit session ID or working directory and uses the desktop process for app sessions. Its managed service registration defaults to `~/.local/state/opencode/service.json`. Standalone CLI reports Working and Done using SQLite. Support covers local OpenCode 2 sessions.
- Desktop apps: Claude Code inside Claude.app (transcript `entrypoint: claude-desktop`) shows as "Claude App". Codex inside the Codex desktop app (rollout `originator: Codex Desktop`) shows as "Codex App". The host is taken from these file markers first, and the process tree is a cross-check. Plain chats in Claude.app or ChatGPT.app live in the cloud and are out of scope.

## Hooks

- Off by default. One click in the popover ("Get alerted when Claude/Codex needs you") installs them after showing a preview of the change.
- User level only: `~/.claude/settings.json` and `~/.codex/hooks.json`. No `PreToolUse` or `PostToolUse`.
- Pillbox appends only its own marked entries, backs up the file before writing, never edits other entries, and never touches Codex `notify`. Uninstall removes only marked entries. After a Codex change, Pillbox tells the user to re-approve with `/hooks`.
- Every hook runs `pillbox-hook`, which sends the event to the app over a Unix socket and exits 0 within milliseconds, even when the app is not running. A hook must never block, slow, or fail an agent.
- The `pillbox-hook` event format is a public protocol, so other agents can report to Pillbox without app changes.

## UI

The visual design was settled by prototype. The reference build is on branch `prototype/menu-bar-ui` at `a8471bf`. Run it with `swift run --package-path Prototypes/MenuBarUI`.

- **Products.** Sessions group by product, not by host. The group order is Claude, T3 Code, Codex, and OpenCode. Desktop and terminal sessions of the same product share a group. Every T3 Code session is in the T3 Code group and shows a small provider logo (Claude or Codex).
- **Logos.** Logos are the icons of the installed apps, looked up by bundle id: `com.anthropic.claudefordesktop`, `com.t3tools.t3code`, `com.openai.codex`, and `ai.opencode.desktop`. When an app is not installed, a glyph is used instead. Logos are circles and stay the same size whether one or several show. No ring and no status dot on a logo.
- **Status vocabulary.** Colour lives on icons only, never on backgrounds, buttons, or rows. Icons are static Lucide icons, the set T3 Code uses, with no animation. They are drawn from Lucide's path data with its 2-unit round stroke (`Sources/PillboxApp/Lucide.swift`, ISC, see `THIRD_PARTY_NOTICES.md`).

  | Status | Lucide icon | Colour |
  |---|---|---|
  | Working | `circle-dashed` | blue |
  | Waiting | `circle-dot-dashed` | grey |
  | Approval | `shield-check` | amber |
  | Input | `message-circle-question-mark` | violet |
  | Done | `circle-check` | green |

  Needs-you splits into Approval (a permission prompt) and Input (a question or elicitation).
- **Pill.** An `NSStatusItem` whose button image is a capsule that matches the system Live Activity capsule: 24pt tall, black 70% fill (the Now Playing capsule's fill), a 1pt white 16% hairline border (so it stays visible on a black full-screen menu bar), 8pt horizontal insets, 16pt logos, 12pt semibold text. It is rendered to an image, not hosted as a subview: on an inactive display macOS redraws status items itself, dimming an image like every other item but dropping a subview's fill and clipping its border.
  - The pill shows icons and counts only, no status words. The status icon carries the meaning.
  - One product: logo, status icon, count ("3").
  - Several products: overlapping logos in the shadcn avatar-group style (up to 3, then "+N"), status icon, total count.
  - Needs you: the session's logo, then the Approval or Input icon, then "+N" when more than one waits. It stays until handled.
  - Done: the session's logo and the Done icon, for about 4 seconds.
  - With no activity to show, Pillbox hides the menu bar item and closes the panel. New activity brings the pill back.
- **List panel.** Clicking the pill opens a non-activating `NSPanel` about 340pt wide. It is a dark translucent card (Liquid Glass on macOS 26+) with a 16pt corner radius. Inside, a flat list:
  - Each product group has a small header (logo, uppercase name, "N active") and a thin divider before the next group.
  - Each row has two lines. Line one holds the project name, the host tag ("Terminal" or "App"; none for T3), the status icon, and the status label with elapsed time. Line two holds the session title, plus the provider logo for T3 rows.
  - Needs-you sessions sort first. Rows highlight neutrally on hover. Agent output is never shown.
  - No footer, like a Live Activity: the panel holds only the activities. Right-click (or Control-click) the pill for a menu with Settings… and Quit Pillbox.
  - Reopen Pillbox from Finder or Spotlight to open Settings while the pill is hidden. Settings holds Launch at login, Don't auto-expand, Agent alerts, T3 Connection, and Quit Pillbox.
- **Event card.** No system notifications. When a session needs you or finishes, the panel opens on its own and shows one compact card. The card holds the product logo (with the provider logo for T3), the status icon and phrase ("Approval needed", "Waiting for your input", "Finished"), the title, the project and host, the elapsed time, and two neutral buttons: "Review" or "Open", and "Later".
  - Needs you: about 8 seconds, then the pill keeps showing it.
  - Done: about 4 seconds.
  - Simultaneous events merge into one card.
  - It never takes focus. It does not open during Focus/Do Not Disturb or full screen apps; only the pill changes.
- **Lifetime: Live Activities, not a history.** The pill and panel show a session only while it is happening, as a macOS Live Activity or the Dynamic Island does (decided 2026-11-30):
  - Working, Waiting, Approval and Input sessions show.
  - A finished session flashes Done (card and pill, about 4 seconds), then leaves the panel. A session already done when Pillbox starts is not shown.
  - Closing the terminal (the agent process exits, crashes, or `/clear` starts a new session) removes the session at once.
  - Quitting the host app removes its sessions at once: T3 Code, Claude, Codex, or OpenCode.
  - Claude and Codex desktop sessions end after 30 minutes without file activity.
  - The engine still tracks done and ended sessions (`Snapshot.sessions`); ended ones are kept 10 minutes so a closed session cannot come back on a new process. The views draw `Snapshot.activities`.
  - The pill counts only working, waiting and needs-you sessions.
- Clicking a row jumps to the session: T3 via `t3code://threads/{environmentId}/{threadId}`, terminal sessions by activating the terminal app, desktop agent sessions by opening the corresponding app.
- First launch: sessions are available immediately in the list. There is no onboarding flow, and the panel does not open automatically. Alerts are offered in Settings, not in the panel.
- English UI using String Catalogs for later localization.

## Technical

- Swift and SwiftUI, macOS 15+.
- Rendering goes through a `Presenter` interface so a `LiveActivityPresenter` (ActivityKit, macOS 27.3+) can be added later without changing the core.
- Launch at login enabled on first run via `SMAppService`, can be turned off.
- No telemetry. The optional T3 pairing connection uses the local T3 server. Sparkle update checks are planned for a later release. Pillbox keeps data from local agent stores on the machine.

## Distribution

- Packaged builds query public GitHub release metadata on launch and daily. Settings offers manual checks and optional macOS notifications. Updates are installed through the original installation method.
- The source preview can be built with SwiftPM, the Homebrew formula, or the checksum-verified installer in `Scripts/install.sh`. The installer builds locally and places the app in `~/Applications`. The ad hoc signed preview DMG is for testing. Developer ID signing, notarization, Sparkle, and a Homebrew cask are planned.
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
