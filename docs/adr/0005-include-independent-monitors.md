---
status: accepted
---

# Include independent monitors

Miri supports multiple physical monitors from its first supported release instead of postponing display support.
Each physical monitor uses the same horizontal scrolling layout as the main display.
Its window order, focus, and scroll position remain independent of other displays.
Display ownership is therefore part of the initial layout model.
The earlier description of "vertically arranged" sets was accidental and does not add a virtual workspace system.
Virtual desktops came later, as their own decision in [ADR 0011](0011-keep-virtual-desktops-inside-one-macos-space.md), and each display has its own.

Miri supports horizontal, vertical, and mixed monitor arrangements that Sam can verify on real hardware.
Grid arrangements and the maximum display count are postponed, because Sam cannot verify them without the hardware.
Physical monitor positions determine navigation between displays.
Strip scrolling stays within the current display, and dedicated monitor navigation commands cross between displays.
[#104](https://github.com/samanyudas/miri/issues/104) extends navigation to plain horizontal focus and move at a strip end.
Only a fresh key press crosses a touching horizontal display, and a moved column lands at the destination edge it crossed.
Vertical focus and move stay within the current display.
Scrolling must keep off-screen windows on their assigned displays across all supported arrangements.
Reliable horizontal multi-monitor scrolling blocks a release until verified.
Monitor disconnection and reconnection behavior is recorded in [ADR 0008](0008-follow-macos-space-migration-for-display-changes.md).
