# PROTOTYPE: menu bar pill and panel (throwaway)

This prototype answers one question: what should the Pillbox pill and panel look like? It runs a real `NSStatusItem` in the menu bar and a non-activating panel, using fake sessions.

```sh
swift run --package-path Prototypes/MenuBarUI
```

Use the floating control bar to switch variants (← →) and to simulate agent events:
- "Needs you"
- "Done"
- "Approve"
- "+ Session"
- "Focus"

The three variants:
- A · Island: a black Live Activity capsule. When an event fires, it opens a hero card for that event.
- B · Native list: a status icon that blends into the menu bar, with one dot per session. The panel looks like Control Center and is grouped by host.
- C · Ticker + feed: the pill rotates through sessions as text. The panel shows a strip of session chips above an activity feed.

This code is not production code: it has no tests and no persistence. Only the winning decision moves into the real app.
