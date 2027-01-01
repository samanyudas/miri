---
status: accepted
---

# Keep virtual desktops inside one macOS Space

Users want to add, name, and reorder desktops, and move windows between them, from the keyboard and the window overview.
Miri cannot do this with the desktops of macOS.
Starting with macOS 27.3, `WindowManager` rejects the private calls that create a macOS Space or move a window to another one while SIP is on, and Miri keeps SIP on ([ADR 0002](0002-limit-system-access.md)).

Miri therefore builds its own desktops, as Sam decided on 29 December 2026 in [#852](https://github.com/samanyudas/miri/issues/852).
One macOS Space holds several desktops.
Each desktop is a strip with its own columns, focus, and scroll position.
This replaces Sam's decision of 1 November 2026 to leave desktops to macOS.
[Release scope](../../decisions/release-scope.md#virtual-desktops) owns the rules for users.

## How a desktop is hidden

macOS sees all windows of the Space at all times, so Miri has to hide the other desktops itself.
The engine moves each window of a hidden desktop into the bottom right corner of its display.
About 10 points stay in view there, because macOS gives a window with nothing in view to another display.
Minimizing would fill the Dock instead, and hiding acts on a whole app, also on its windows on the desktop in view.
When the desktop comes back, the engine moves its windows to the places that they had.

## What this costs

- **A stopped engine must not leave windows in the corner.**
  The engine brings them back when it stops, and `Miri.app` brings them back when the engine crashes, because it runs as its own process ([ADR 0009](0009-run-the-engine-as-a-helper-process.md)).
  Neither needs the other to be alive.
- **macOS and apps can move a hidden window.**
  Chromium browsers, for example, move their windows back into view after a full-screen Space closes.
  The engine looks again after such a change and hides them again.
- **Full-screen windows stay in their own macOS Space.**
  Miri shows each one as a stop beside the desktops, and asks macOS to change the Space.
- **Mission Control does not know these desktops.**
  It shows the windows of all of them as one macOS Space.
- **The state is large.**
  Desktops, full-screen windows, displays, and recovery can change at the same time.
  The TLA+ models in `verification/virtual-desktops/` check their combinations, and the agent that writes the code does not write these models.

## Alternatives

- **The desktops of macOS, with a click that opens Mission Control.**
  It needs no hidden windows.
  Miri could not add, name, or reorder a desktop, or move a window to one.
- **No desktops in Miri.**
  This was the decision of 1 November 2026.
  The overview then has no place to add a desktop or send a window to one.
- **The private calls with SIP off.**
  [ADR 0002](0002-limit-system-access.md) rules this out.

Reconsider this decision if macOS offers a supported way to create Spaces and move windows between them.
