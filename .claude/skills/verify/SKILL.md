---
name: verify
description: Drive the real Pillbox macOS menu bar app against a fixture data root and capture proof (menu bar screenshots, panel screenshots, headless snapshot renders). Use before declaring any Pillbox UI or source change done, for /verify, or to check what the pill and panel show for a given agent state.
---

# Verify Pillbox

Pillbox is a menu bar app (SwiftPM product `Pillbox`). Its user surface is a capsule pill in the menu bar and a panel that opens under the pill. The helper `scripts/pillbox-verify` does every step. Run it from the repo root as `.claude/skills/verify/scripts/pillbox-verify <command>`. Set `PILLBOX_RUN_ID=<name>` to keep separate state and evidence per run in `/tmp/pillbox-verify/<run-id>/`.

## Launch

1. `pillbox-verify build` builds the `Pillbox` product. It records the git revision and the binary path.
2. `pillbox-verify launch [fixture-dir] [app args...]` copies the fixture tree, `Fixtures/home` by default, to `/tmp/pillbox-verify/<run-id>/root`. It then starts the app with `PILLBOX_DATA_ROOT` pointing at that copy. The run is ready when the command prints `ready pid <pid>`. Because the checked-in fixture is a copy, runtime edits never touch it.
3. A fixture root that holds `pillbox-fixture.json` pins the clock and the process list. Any other root reads live processes.
4. Useful app args:
   - `--open-panel` opens the list panel half a second after launch, pinned as a pill click pins it. While it is pinned, no event card opens. To verify a card, launch without this flag.
   - `--snapshot-dir=<dir>` renders the pill and panel to PNGs headlessly.

## Doctor

Run `pillbox-verify doctor` first whenever anything looks off. It prints:
- whether the process is up,
- the built revision against `HEAD` (rebuild when they differ),
- the data root,
- whether the screen is locked.

A locked screen makes `screencapture` return black. In that case use `snapshot` and report live proof as pending. Never pass a black image off as proof.

## Drive

- **Pill.** Run `launch`, then `shot-pill [name]`. This captures the right two thirds of the menu bar.
- **Panel.** Run `launch <fixture> --open-panel`, then `shot-panel [name]`. This captures the top 640pt of the right two thirds of the screen.
- **Headless render.** `snapshot [fixture] [app args...]` relaunches with `--snapshot-dir` and lists the PNGs. Use `snapshot Fixtures/home --open-panel` to render the list when the screen is locked.
- **Runtime event.** `append <path-under-root> '<jsonl line>'` appends a line to a file in the copied root, such as a Codex rollout or a Claude transcript. The engine polls every 2 seconds. Shoot again after about 3 seconds to see the state change.

The pill's status item window belongs to the system, not to the app's process. So the shots use fixed screen regions, not the window bounds. The pill button has the accessibility identifier `pillbox.pill`, and the panel window has `pillbox.panel`.

Only one Pillbox should be visible while you shoot. Other instances (another agent's run, or the user's own copy) show up in the same menu bar region. Before you shoot, run `pgrep -fl 'Products/Debug/Pillbox'`. If an instance you did not start is running, say so in the report. Do not kill it.

## Evidence

- Proof is the image plus the action that produced it. Name every shot after the feature and the step, for example `t3-approval-pill.png`. Read each image yourself before you claim what it shows.
- Prove the state change, not only the end state. Shoot before and after `append` when you verify a transition.
- Evidence lives in `/tmp/pillbox-verify/<run-id>/evidence/`, and `stop` never deletes it. Copy the shots you cite into the PR or ticket comment.

## Cleanup

`pillbox-verify stop` kills only the pid this run started and keeps the evidence. Never kill Pillbox by name.

## Features

Read `features/README.md` for the map. Each feature file is a recipe: how to reach the feature, how to drive it with this helper, and the end state that proves it.
