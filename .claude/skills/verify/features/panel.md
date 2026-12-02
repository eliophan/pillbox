# Panel

## Sub-features

- Product groups in this order: Claude, T3 Code, Codex. Each group has a small header (logo, uppercase name, "N active"), and a thin divider separates the groups.
- A row has two lines. The first line holds the project name, the host tag ("Terminal" or "App", none for T3), the status icon, and the label with the elapsed time. The second line holds the title, plus the provider logo on T3 rows.
- Needs-you rows sort first. Hover highlights a row in a neutral colour.
- There is no footer. Right-click the pill for the menu (Settings…, Quit Pillbox). Agent alerts live in Settings.
- A "Pair with T3" row appears when the T3 schema check fails.
- The panel never takes keyboard focus.

## How to get to it (user POV)

Click the pill in the menu bar.

## Driving it with pillbox-verify

1. Run `PILLBOX_RUN_ID=panel pillbox-verify launch Fixtures/home --open-panel`. The flag stands in for the click, because the status item's screen position is not exposed to the helper.
2. Run `pillbox-verify shot-panel panel-open`. Read the image and check the group order, the rows, and the dividers against the sub-features.
3. Run `pillbox-verify stop`.

## Gotchas

- `--open-panel` skips the real click. When a change touches click handling, also click the pill by hand or ask the user, and say which path you proved.
- `snapshot` renders the panel on a plain background. Judge glass and translucency only from a live `shot-panel`.
