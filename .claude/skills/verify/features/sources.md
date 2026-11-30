# Sources

## Sub-features

- **Codex.** Read from rollouts under `<root>/.codex/sessions`. A terminal Codex session is tagged "Terminal". A Codex Desktop session (originator `Codex Desktop`) is tagged "App". `task_started` means working and `task_complete` means done.
- **Claude Code.** Read from transcripts under `<root>/.claude/projects`. Entrypoint `claude-desktop` is tagged "App", and other entrypoints are tagged "Terminal".
- **T3 Code.** Read from the read-only SQLite file at `<root>/.t3/userdata/statev2.sqlite`. A pending request means Approval or Input. Each row carries the provider logo and the deep link `t3code://threads/{environmentId}/{threadId}`.
- A session owned by T3 appears once, under T3 Code.

## How to get to it (user POV)

The sessions appear in the panel and are counted on the pill as soon as the agent runs, with no setup.

## Driving it with pillbox-verify

1. Run `PILLBOX_RUN_ID=sources pillbox-verify launch Fixtures/home --open-panel`.
2. Run `pillbox-verify shot-panel sources-before`.
3. Append a `task_complete` event to a working Codex rollout in the copied root. Copy the line shape from the fixture rollout itself. For example, run `pillbox-verify append .codex/sessions/<y>/<m>/<d>/<rollout>.jsonl '<line>'`.
4. Wait about 2 seconds, then run `pillbox-verify shot-panel sources-after` at once. The session must show Done. Done is a flash of about 4 seconds, like a Live Activity: shoot again after 6 seconds and the row must be gone.
5. Run `pillbox-verify stop`.

## Gotchas

- Rollouts older than 24 hours are ignored, and the fixture clock is pinned in `pillbox-fixture.json`. A line you append needs a timestamp near the pinned clock.
- The fixture clock starts at the manifest `now` when the app launches, then runs forward in real time. A hook is stamped with that clock when it arrives. A transcript record that should count as after the hook needs a timestamp of manifest `now` plus the seconds since launch, plus a margin.
- Claude groups consecutive assistant records into one tool batch until a user record ends it. The harbor transcript ends in an open batch (`toolu_02`). Anything you append right after it joins that batch. Every tool call id must be unique, as in real transcripts.
- To check the real data read-only, launch without a fixture by running `swift run Pillbox`. Never write into `~/.codex`, `~/.claude`, or `~/.t3`.
