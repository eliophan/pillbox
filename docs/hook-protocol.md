# Hook protocol v1

Pillbox listens for one JSON object per Unix datagram at `/tmp/pillbox-<uid>.sock`, restricted to the current user. `PILLBOX_HOOK_SOCKET` overrides the path for isolated testing. Send UTF-8 JSON:

```json
{"version":1,"event":"approval","sessionId":"session-id","cwd":"/path/to/project","source":"claude","title":"Optional title"}
```

`version`, `event`, `sessionId`, `cwd`, and `source` are required; `title` is optional. Events are `working`, `approval`, `input`, `done`, and `ended`. Sources currently supported by the engine are `claude` and `codex`. Unknown versions, events and sources are ignored. Session IDs must match the agent's own ID. Hooks do not install themselves.

The adapter accepts Claude Code and Codex hook JSON on standard input: `pillbox-hook claude` or `pillbox-hook codex`. It exits successfully if no listener exists. Unsupported hook events are ignored.
