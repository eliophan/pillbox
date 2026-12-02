# Pillbox verification map

This map is the maintained source for verifying what a Pillbox user sees. Read it before you drive the app, then use the matching feature file.

## Baseline preconditions

- Build at the revision under test with `pillbox-verify build`. `doctor` must show the build revision equal to `HEAD`.
- Use the checked-in fixture tree `Fixtures/home`, copied per run by `launch`. It pins the clock and the process list.
- The screen must be unlocked for live shots. When it is locked, use `snapshot` and mark live proof as pending.

## Features

- [pill.md](pill.md). The menu bar capsule: logo or logo stack, status icon, count, and the needs-you and done states.
- [panel.md](panel.md). The list panel: product groups, rows, dividers; the pill's right-click menu.
- [sources.md](sources.md). Which agent sessions appear (Codex, Claude, T3 Code) and how each host is labelled.

## Proof and skip reporting

- Record the feature file and the step with every artifact.
- Report an unreachable path with the command you ran and the unmet precondition. Never weaken a journey to make it pass.
