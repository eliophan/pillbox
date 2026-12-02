# Hook protocol v1

Pillbox listens for one JSON object per Unix datagram at `/tmp/pillbox-<uid>.sock`, restricted to the current user. `PILLBOX_HOOK_SOCKET` overrides the path for isolated testing. Send UTF-8 JSON:

```json
{"version":1,"event":"approval","sessionId":"session-id","cwd":"/path/to/project","source":"claude","title":"Optional title"}
```

`version`, `event`, `sessionId`, `cwd`, and `source` are required; `title` and `pid` are optional. Events are `working`, `approval`, `input`, `done`, and `ended`. The Claude adapter also sends `permissionNotification` for the delayed notification and includes `agentID` when Claude identifies a subagent. Any nonempty source name is accepted; unknown sources appear under their own name with a generic icon after Codex. Unknown versions and events are ignored. Session IDs must match the agent's own ID. Hooks do not install themselves.

The adapter accepts Claude Code and Codex hook JSON on standard input: `pillbox-hook claude` or `pillbox-hook codex`. It exits successfully if no listener exists. Unsupported hook events are ignored.

Claude Code `Notification` hooks map by `notification_type`:

| `notification_type` | Event |
| --- | --- |
| `permission_prompt` | `permissionNotification` |
| `elicitation_dialog`, `agent_needs_input` | `input` |
| `idle_prompt` and any other value | ignored |

`idle_prompt` arrives about 60 seconds after a turn ends, so it never means the agent is waiting on the user. `Stop` already marks the session done.

Pillbox shows a standalone permission notification as Approval. When a recent PermissionRequest for the same session and agent has already been resolved, Pillbox suppresses its delayed notification. A subagent approval clears when the requesting subagent’s transcript shows a completed tool batch or the parent turn ends.
