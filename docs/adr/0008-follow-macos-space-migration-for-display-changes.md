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
The engine can only move a window into a display's current Space, so windows from several Spaces of one display come back together in the Space that display shows.
macOS can also leave a display showing a Space that holds none of its windows, while it moves them into another Space of the same display itself.
A frame write cannot move a window between two Spaces of one display, so the engine focuses one of those windows, macOS then shows their Space, and the engine gives focus back ([#265](https://github.com/samanyudas/miri/issues/265)).
It does this only after a display change that moved that display's Spaces, and it stops when the person moves focus or when the windows sit in several Spaces.

The record is in memory only and needs no settings.
Sam later accepted a display layout policy and a separate transfer preference in [#584](https://github.com/samanyudas/miri/issues/584), as [Configuration](../../decisions/configuration.md#display-layout-policy) describes.
The default policy, `restore`, is this decision, and transfer is off by default, so the behavior in this decision does not change.
With transfer on, a layout that waits for its display can go to a different physical display that arrived in its place, and a display's own layout always wins.
This behavior must be verified on hardware, including the lid and sleep and wake.
Source: Paneru branch `miri/v0.5.2`, `src/ecs/display_homes.rs` and `src/ecs/display.rs`.
