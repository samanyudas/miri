---
status: accepted
---

# Follow macOS Space migration, then send windows back to their display

When a display disconnects, macOS moves Spaces between displays, and Paneru re-attaches each strip to its Space's new display.
macOS does not keep every Space.
On Sam's Mac with macOS 27, unplugging the external display moved its two Spaces to the built-in display, destroyed the built-in display's only Space, and merged that Space's windows into one of the two ([#142](https://github.com/samanyudas/miri/issues/142), 28 October 2026).
Every window stays reachable while the display is gone.
If re-attachment fails within Paneru's timeout, the strip's windows become floating and stay reachable.
When the display returns, macOS does not put the windows back where they were.
On Sam's Mac it hands the returning main display every Space that existed before, including the built-in display's own Space, and gives the built-in display a new empty Space.

Miri therefore restores the layout from before the change, as Sam decided in [#142](https://github.com/samanyudas/miri/issues/142) on 28 October 2026.
The engine records each display's columns and stacks when a display change starts, before macOS moves or destroys any Space.
After the change settles, it moves each window that macOS put on another display back to its own display, in its old column order and stack.
Windows that never left their display keep their place, including any reordering done meanwhile.
A window opened while a display was gone stays on the display it was opened on.
A window closed meanwhile is forgotten.
The engine can only move a window into a display's current Space, so windows from several Spaces of one display come back to the Space that display shows.
With one desktop in each Space, they come back together on one desktop.
With [several desktops](0011-keep-virtual-desktops-inside-one-macos-space.md), each desktop comes back as a separate one.
macOS can also leave a display showing a Space that holds none of its windows, while it moves them into another Space of the same display itself.
A frame write cannot move a window between two Spaces of one display, so the engine focuses one of those windows, macOS then shows their Space, and the engine gives focus back ([#265](https://github.com/samanyudas/miri/issues/265)).
It does this only after a display change that moved that display's Spaces or gave it a Space of a display that went away, never while the display shows a full-screen window, and it stops when the person moves focus or when the windows sit in several Spaces.

## Desktops of a display that goes away

Sam decided this on 1 January 2027 in [#852](https://github.com/samanyudas/miri/issues/852).

- **One desktop on each display:** the windows join the desktop in view, because that is closest to what macOS does.
  A full-screen window does not count as a desktop.
- **Several desktops on any display:** each desktop of the display that goes away stays a separate desktop, at the end of the row of a display that stays.
  Empty desktops stay too, and all of them go back with their order when the display returns.
  A desktop belongs to one display, also when the lid closes first and the external display goes away after that.
  A display that returns in full screen gets its desktops once it shows a desktop.

macOS does the joining: it destroys one of the two Spaces and moves its windows into the other.
On Sam's Mac with macOS 27, it did this when Sam pulled the cable of the external display on 28 October 2026 ([#142](https://github.com/samanyudas/miri/issues/142)) and on 2 November 2026, when all 13 windows were in one Space afterwards ([#265](https://github.com/samanyudas/miri/issues/265)).
No recorded cable unplug has kept both Spaces.
macOS kept both on 28 October 2026 when a test turned the external display off in software ([engine PR #75](https://github.com/samanyudas/paneru/pull/75)).
The engine does not join the windows of two Spaces itself, because a frame write cannot move a window between two Spaces of one display.
If macOS keeps both Spaces and shows an empty one, the engine brings the other windows into view with the focus step described above.
If both Spaces hold windows, they stay where they are, and the windows of one are out of view until the display returns or the user goes to that Space.

## What the engine remembers

The record of columns and stacks is in memory only.
Desktops are also saved to disk, with their order and their display.
With several desktops, the next start therefore handles a display that changed while Miri was off.
With one desktop on each display, a restart while a display is away loses the record, so the windows do not go back to that display by themselves.

## Settings and checks

The record needs no settings.
Sam later accepted a display layout policy and a separate transfer preference in [#584](https://github.com/samanyudas/miri/issues/584), as [Configuration](../../decisions/configuration.md#display-layout-policy) describes.
The default policy, `restore`, is this decision, and transfer is off by default, so the behavior in this decision does not change.
With transfer on, a layout that waits for its display can go to a different physical display that arrived in its place, and a display's own layout always wins.
This behavior must be verified on hardware, including the lid and sleep and wake.
Source: Paneru fork branch `miri/v0.6.1`, in `crates/paneru-engine/src/ecs/`: `display.rs`, `display_homes.rs`, `display_homes/rows.rs`, and `restore/rows.rs`.
