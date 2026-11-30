# Pill

## Sub-features

- One product active: the product logo, the Working icon (`circle.dashed`, blue), and "N working".
- Several products active: overlapping logos of equal size with no ring, the Working icon, and the total count.
- Needs you: the session's logo, then the Approval (shield, amber) or Input (bubble, violet) icon and label, then "+N". It stays until the need is resolved.
- Done: the session's logo and the Done icon (green) for about 4 seconds, then the session leaves the pill and panel.
- Size: 24pt tall, the same as the system Live Activity capsule, with a translucent dark fill. Colour appears on icons only.

## How to get to it (user POV)

The pill appears when an agent is active and disappears when the last activity ends, after the Done flash if one is shown. Reopen Pillbox from Finder or Spotlight to open Settings while the pill is hidden.

## Driving it with pillbox-verify

1. Run `PILLBOX_RUN_ID=pill pillbox-verify launch`.
2. Run `pillbox-verify shot-pill pill-baseline`. With the default fixture, expect the logo stack and a working count.
3. To trigger a needs-you or done state, `append` the line that produces the event to the session's file under the copied root. Wait about 3 seconds, then `shot-pill pill-after`.
4. Run `pillbox-verify stop`.

## Gotchas

- The capture covers the right two thirds of the menu bar. Find the Pillbox capsule by its logos, not by its position.
- On a machine with a crowded menu bar, macOS can hide new status items. If no capsule is visible, check System Settings > Menu Bar before you report a failure.
- Prefer a live screenshot over a `snapshot` render, because a snapshot shows the views without the menu bar context.
