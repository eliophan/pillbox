# PROTOTYPE: menu bar pill and panel (throwaway)

This prototype answers one question: what should the Pillbox pill and panel look like? It runs a real `NSStatusItem` in the menu bar and a non-activating panel, using fake sessions.

```sh
swift run --package-path Prototypes/MenuBarUI
```

v3 is a single design for coding agents. It combines the capsule pill from variant A with the list panel from variant B. Sessions are grouped by product (Claude, Codex, T3 Code), and the states use T3 Code Bar's vocabulary: Working (spinning dashed ring), Approval (shield), Input (bubble), and Done (check).

The pill has four states:
- One product: logo + "3 working".
- Several products: stacked logos in the shadcn avatar-group style, plus the total count.
- Needs you: logo + an orange "Needs you".
- Done: logo + "✓ Done".

When an event arrives, a single Live Activity card opens on its own. Clicking the pill opens the grouped list.

The control bar has these buttons:
- Scenario: Mixed, or Claude only.
- Needs you, Done, Approve.
- + Session.
- Focus.

This code is not production code: it has no tests and no persistence. Only the winning decision moves into the real app.
