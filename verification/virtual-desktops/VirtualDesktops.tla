--------------------------- MODULE VirtualDesktops ---------------------------
(***************************************************************************)
(* Virtual desktops: several numbered strips ("Desktop 1" to "Desktop N")  *)
(* within one native macOS Space, with full-screen windows as extra slots  *)
(* in the same bar.                                                        *)
(*                                                                         *)
(* This model is a specification.                                          *)
(* It was written from Sam's decisions (D1 to D16 in the skill) before     *)
(* the code existed, so its rules say what must hold, not what the code    *)
(* does.                                                                   *)
(*                                                                         *)
(* The state has four owners, and the rules compare them:                  *)
(*   - the user: `u...` fields, what the user last asked for               *)
(*   - macOS and the apps: where windows really are, which Space shows     *)
(*   - Miri: its memory and its unfinished work                            *)
(*   - the disk: the saved desktops                                        *)
(* No field records that something went wrong.                             *)
(* A user action reads what the user sees and wants, and a rule takes what *)
(* it expects from the `u...` fields, never from Miri's memory.            *)
(* Where a user action waits for Miri to finish, that only delays it, and  *)
(* TheScreenBecomesRight says that the wait ends.                          *)
(*                                                                         *)
(* A trace runs in one of these worlds, to keep the state space small:     *)
(*   - "switch":   one display, writes and Spaces take time, browsers move *)
(*                 their own windows, macOS reports stale focus            *)
(*   - "displays": two displays, writes take time, one display unplugs     *)
(*   - "edit":     one display, writes are instant, the user edits the bar,*)
(*                 the disk lags behind, windows are full screen at start  *)
(*   - ordinary Space slices: commands, focus, parking and exit (README)    *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets, TLC

CONSTANT Mutant
\* "none" checks every rule including the reference paths in the small
\* ordinary-Space worlds below. Each named replay enables just one code gap.
\* See README.md for the reverse map to 73da1e3b and Miri 1e16e477.

Mutants == {
  "none",
  "add_stays_behind",
  "empty_heir_resets_view",
  "query_includes_parked",
  "cancel_replays_parked_note",
  "skip_side_parking",
  "surrounded_display",
  "follow_saves_centre",
  "incoming_focus_overwrites_source",
  "hidden_close_keeps_old_view",
  "empty_display_keeps_command_target",
  "same_display_keeps_other_space_target",
  "float_ignores_space",
  "float_ignores_display",
  "empty_strip_drops_visible_float",
  "close_stops_retry",
  "float_loses_park",
  "minimized_exit_checks_selection",
  "hold_refuses_cmd_tab",
  "finder_answer_ignored",
  "invisible_helper_takes_focus",
  "forget_park_on_request",
  "return_loses_keyboard",
  "dock_return_during_hold",
  "missed_departure",
  "confirmation_ends_hold",
  "park_after_last_look",
  "rescue_runs_out_of_time",
  "rescue_misses_frame",
  "clash_exhausts_retries",
  "late_video_takes_keyboard",
  "closed_video_leaves_gap",
  "transient_display_takes_keyboard",
  "arrival_steals_keyboard",
  "retry_after_display_choice",
  "rival_during_startup",
  "rival_skips_cleanup",
  "rival_runs_out_of_time",
  "rival_moves_every_window",
  "empty_desktop_skips_parking",
  "no_shield",
  "check_at_once",
  "lift_at_the_check",
  "background_exit_not_parked",
  "sent_window_not_parked",
  "sent_window_goes_first",
  "recentre_on_return",
  "adopt_focus_during_switch",
  "click_lost_in_switch",
  "empty_desktop_keeps_old_focus",
  "focus_takes_the_next_column",
  "leaving_full_screen_needs_a_window",
  "exit_stays_on_last_desktop",
  "exit_goes_to_the_desktop_beside_its_slot",
  "switch_moves_every_display",
  "start_shows_first_desktop",
  "start_leaves_full_screen",
  "reorder_keeps_active_position",
  "full_screen_goes_to_the_end",
  "reorder_takes_full_screen_along",
  "full_screen_slot_cannot_be_dragged",
  "start_ignores_full_screen",
  "start_forgets_the_dragged_place",
  "unknown_full_screen_goes_to_the_end",
  "unknown_full_screen_goes_to_desktop_1",
  "reap_empty_on_leave",
  "start_drops_empty_desktops",
  "unplug_forgets_empty_desktops",
  "unplugged_empty_desktop_is_hidden",
  "unplugged_desktops_go_first",
  "last_desktop_closes",
  "start_sorts_desktops",
  "close_drops_windows",
  "close_sends_windows_right",
  "closed_windows_go_first",
  "reorder_keeps_home_position",
  "stop_forgets_hidden_desktops",
  "rescue_trusts_the_screen",
  "rescue_uses_the_main_display",
  "no_second_look",
  "second_look_forgets_the_scroll",
  "shield_waits_for_every_app",
  "shield_loses_its_clock",
  "rescue_tries_once",
  "fight_the_corner",
  "single_unplug_keeps_desktop_2",
  "several_unplug_joins",
  "empty_space_stays_in_view",
  "mac_keeps_both_spaces",
  "one_desktop_display_loses_its_home",
  "replug_prefers_width_to_recency",
  "quit_saves_partial_restore",
  "returning_display_keeps_folded_desktops",
  "start_skips_placing_rows",
  "deferred_return_never_happens",
  "deferred_exit_space_destroyed_first",
  "save_only_on_quit"
}
ASSUME Mutant \in Mutants

Displays == {"A", "B"}
Other(x) == IF x = "A" THEN "B" ELSE "A"
StayingDisplay(t) == IF "A" \in t.plugged THEN "A" ELSE "B"
DesktopList == <<"d1", "d2", "d3", "d4">>
Desktops == {"d1", "d2", "d3", "d4"}
WindowList == <<"w1", "w2", "w3">>
Windows == {"w1", "w2", "w3"}
Views == {"v0", "v1"}             \* Two scroll positions of a strip.
MaxEdits == 4                     \* User and accident steps per trace in the "edit" world.

\* Where a window's frame is:
\*   "v0", "v1"  in its strip, at that scroll position
\*   "loose"     visible on the display, but not in its strip
\*   "off"       parked in the corner, out of sight
\*   "lift"      parked, and macOS pushed it up a little; still out of sight
\*   "side"      parked past a side because another display is below
\*   "full"      in native full screen, on its own Space
OnScreen == {"v0", "v1", "loose"}
Hidden == {"off", "lift", "side"}

VARIABLE s
vars == <<s>>

(***************************************************************************)
(* Helpers                                                                 *)
(***************************************************************************)

Range(q) == {q[i] : i \in 1..Len(q)}
IndexIn(q, e) == CHOOSE i \in 1..Len(q) : q[i] = e
Without(q, E) == SelectSeq(q, LAMBDA e : e \notin E)
DesktopsOf(q) == SelectSeq(q, LAMBDA e : e \in Desktops)
FirstDesktop(q) == DesktopsOf(q)[1]
InsertAfter(q, e, new) ==
  LET i == IndexIn(q, e) IN SubSeq(q, 1, i) \o <<new>> \o SubSeq(q, i + 1, Len(q))
\* The list q after slot e was dragged to place j. The others keep their order.
Dragged(q, e, j) ==
  LET rest == Without(q, {e}) IN SubSeq(rest, 1, j - 1) \o <<e>> \o SubSeq(rest, j, Len(rest))

Running(t) == t.engine = "running"

\* The windows that exist in this trace. Fewer windows where three add nothing.
Open(t) == {w \in Windows : t.uHome[w] # "none"}
Instant(t) == t.world \in {"edit", "commands", "external", "departure", "displayFocus", "native", "visit", "positions"}
MaxFullScreen(t) == IF t.world = "edit" THEN 2 ELSE 1

\* The display whose bar holds desktop d.
DisplayOf(t, d) ==
  IF d \in Range(t.bar["B"]) THEN "B"
  ELSE IF d \in Range(t.bar["A"]) THEN "A"
  ELSE StayingDisplay(t)

\* The slot that the display really shows: a desktop, or a full-screen window.
Slot(t, x) == IF t.space[x] = "desk" THEN t.active[x] ELSE t.space[x]

\* The windows of the display's desktops that are not in full screen.
WindowsOn(t, x) == {w \in Open(t) \ t.fs : DisplayOf(t, t.home[w]) = x}

\* The first column of a strip that is not in full screen or gone.
FirstOf(strip, gone) ==
  LET left == Without(strip, gone) IN IF left = <<>> THEN "none" ELSE Head(left)

\* The nearest column on the left of w that is not gone, or else on the right.
Neighbour(strip, gone, w) ==
  LET i == IndexIn(strip, w)
      onLeft == Without(SubSeq(strip, 1, i - 1), gone)
      onRight == Without(SubSeq(strip, i + 1, Len(strip)), gone)
  IN IF onLeft # <<>> THEN onLeft[Len(onLeft)]
     ELSE IF onRight # <<>> THEN Head(onRight) ELSE "none"

\* The same choice by Miri. The mistake: it takes the column that slides into the free place.
MiriNeighbour(strip, gone, w) ==
  LET onRight == Without(SubSeq(strip, IndexIn(strip, w) + 1, Len(strip)), gone)
  IN IF Mutant = "focus_takes_the_next_column" /\ onRight # <<>>
     THEN Head(onRight) ELSE Neighbour(strip, gone, w)

\* The columns in W leave the strip of one desktop and join another, in the same order.
\* They join it at the right end. The mistake is the left end.
Rejoin(strips, from, to, W, first) ==
  LET moved == SelectSeq(strips[from], LAMBDA w : w \in W)
  IN [strips EXCEPT ![from] = Without(@, W), ![to] = IF first THEN moved \o @ ELSE @ \o moved]

\* Miri's plan for a window: in its strip on the active desktop, parked on any other.
PlannedPlace(t, w) ==
  IF t.home[w] = t.active[DisplayOf(t, t.home[w])] THEN t.view[t.home[w]]
  ELSE IF t.world = "parking" THEN "side" ELSE "off"

InPlace(t, w) ==
  /\ t.mon[w] = DisplayOf(t, t.home[w])
  /\ \/ t.at[w] = IF Mutant = "second_look_forgets_the_scroll" /\ PlannedPlace(t, w) # "off"
                    THEN "v0" ELSE PlannedPlace(t, w)
     \/ t.at[w] = "lift" /\ PlannedPlace(t, w) = "off" /\ Mutant # "fight_the_corner"

\* Miri asks the apps in W to move to their planned places.
\* A window with an older write still on its way is asked again, even if it looks right.
Ask(t, W) ==
  [t EXCEPT !.asked = [w \in Windows |->
     IF w \in W \cap Open(t) /\ w \notin t.fs /\ ~(t.asked[w] = "none" /\ InPlace(t, w))
     THEN PlannedPlace(t, w) ELSE t.asked[w]]]

\* The window that Miri gives the keyboard to.
KeyFor(t) ==
  LET x == t.lead IN
  IF t.space[x] # "desk" THEN t.space[x]
  ELSE IF t.focus[t.active[x]] = "none" /\ Mutant = "empty_desktop_keeps_old_focus" THEN t.key
  ELSE t.focus[t.active[x]]

\* The "edit" world counts the steps of the user and of accidents.
Spend(t) == IF t.world = "edit" THEN [t EXCEPT !.budget = @ - 1] ELSE t

\* In the "edit" world every app and every Space change answers at once.
Land(t) ==
  IF ~Instant(t) THEN t
  ELSE LET a == [t EXCEPT
             !.at = [w \in Windows |-> IF t.asked[w] = "none" THEN t.at[w] ELSE t.asked[w]],
             !.asked = [w \in Windows |-> "none"],
             !.space = [x \in Displays |-> IF t.goal[x] = "none" THEN t.space[x] ELSE t.goal[x]],
             !.goal = [x \in Displays |-> "none"],
             !.phase = [x \in Displays |-> "idle"],
             !.cover = [x \in Displays |-> FALSE]]
       IN [a EXCEPT !.key = KeyFor(a)]

\* Miri shows desktop d on display x.
\* From a full-screen Space it must first ask macOS for the desktop Space.
ShowDesktop(t, x, d) ==
  LET a == [t EXCEPT !.active[x] = d, !.lead = x]
      emptyD == a.focus[d] = "none"
      parked == IF Mutant = "empty_desktop_skips_parking" /\ emptyD THEN {} ELSE WindowsOn(a, x)
      b == Ask(a, parked)
      stuck == Mutant = "leaving_full_screen_needs_a_window" /\ emptyD
  IN IF t.space[x] = "desk"
     THEN [b EXCEPT !.goal[x] = "none",
                    \* If the shield is still up, because the user turned back towards the desktop
                    \* before the full-screen Space came, its clock starts again.
                    !.phase[x] = IF @ \in {"t0", "t1", "t2"} THEN @
                                 ELSE IF t.cover[x] /\ Mutant # "shield_loses_its_clock" THEN "t0"
                                 ELSE "move"]
     ELSE IF stuck THEN [b EXCEPT !.goal[x] = "none", !.phase[x] = "idle"]
     ELSE [b EXCEPT !.goal[x] = "desk", !.phase[x] = "asking"]

\* Miri asks macOS for the full-screen Space of window w.
ShowFullScreen(t, x, w) ==
  IF t.space[x] = w
  THEN [t EXCEPT !.lead = x, !.goal[x] = "none", !.phase[x] = "move"]
  ELSE [t EXCEPT !.lead = x, !.goal[x] = w, !.phase[x] = "asking"]

\* The display now shows its desktop Space again, coming from a full-screen Space.
\* Miri covers the display at once (assumption T1) and starts the clock at +0 ms.
DesktopSpaceArrives(t, x) ==
  [t EXCEPT !.space[x] = "desk", !.goal[x] = "none", !.phase[x] = "t0",
            !.cover[x] = (Mutant # "no_shield")]

\* For mutants: each desktop, then the full-screen windows that came from it.
RECURSIVE BarFrom(_, _)
BarFrom(t, order) ==
  IF order = <<>> THEN <<>>
  ELSE LET d == Head(order)
           mine == SelectSeq(WindowList, LAMBDA w : w \in t.fs /\ t.home[w] = d)
           old == SelectSeq(t.bar["A"] \o t.bar["B"], LAMBDA e : e \in Range(mine))
           new == Without(mine, Range(old))
       IN <<d>> \o old \o new \o BarFrom(t, Tail(order))

(***************************************************************************)
(* What the user expects                                                   *)
(***************************************************************************)

\* Each of the two displays has exactly one desktop (Sam's 1 January 2027 decision "A").
\* A full-screen window is not a desktop, and a single-display world is excluded.
SingleDesktopEach(t) ==
  /\ t.uBar["A"] # <<>> /\ t.uBar["B"] # <<>>
  /\ Len(DesktopsOf(t.uBar["A"])) = 1 /\ Len(DesktopsOf(t.uBar["B"])) = 1

\* Display B returned while showing a full-screen Space; its desktops wait on A
\* until the user leaves that full-screen window.
DeferredB(t) ==
  /\ t.world = "deferred"
  /\ "B" \in t.plugged /\ t.space["B"] \in Windows /\ ~t.uReturned

\* One desktop on each display, one display is away, and macOS merged the two Spaces.
SingleJoined(t) ==
  /\ SingleDesktopEach(t)
  /\ Cardinality(t.plugged) = 1
  /\ (t.world = "singleDisplays" => t.osMerge = "merged")

\* The bar that display x must show: the slots in the user's order.
\* While a display is gone:
\*   - if any display has 2+ desktops, its slots are at the end of the staying bar, also empty ones;
\*   - if each display has 1 desktop and macOS merged Spaces, there is no second desktop;
\*   - if each display has 1 desktop, macOS kept both Spaces, and one desktop is empty,
\*     the staying display shows the non-empty Space (`ShownSpaceCheck`).
ExpectedBar(t, x) ==
  IF DeferredB(t) THEN
    IF x = "A" THEN t.uBar["A"] \o DesktopsOf(t.uBar["B"])
    ELSE SelectSeq(t.uBar["B"], LAMBDA e : e \in Windows)
  ELSE IF t.plugged = Displays THEN t.uBar[x]
  ELSE LET stay == StayingDisplay(t)
           gone == Other(stay)
       IN IF x # stay THEN <<>>
          ELSE IF SingleJoined(t) THEN t.uBar[stay]
          ELSE IF t.world = "singleDisplays" /\ t.osMerge = "kept"
                  /\ t.uStrip[FirstDesktop(t.uBar[stay])] = <<>>
                  /\ t.uStrip[FirstDesktop(t.uBar[gone])] # <<>>
               THEN t.uBar[gone]
          ELSE IF t.world = "singleDisplays" /\ t.osMerge = "kept"
                  /\ t.uStrip[FirstDesktop(t.uBar[gone])] = <<>>
               THEN t.uBar[stay]
          ELSE t.uBar[stay] \o t.uBar[gone]

\* The desktop each window belongs to now. Under SingleJoined, windows of the gone
\* display join the single desktop in view on the staying display.
ExpectedHome(t, w) ==
  IF ~SingleJoined(t) THEN t.uHome[w]
  ELSE LET stay == StayingDisplay(t)
           dStay == FirstDesktop(t.uBar[stay])
           dGone == FirstDesktop(t.uBar[Other(stay)])
       IN IF t.uHome[w] = dGone THEN dStay ELSE t.uHome[w]

\* The strips of each desktop now. Under SingleJoined, the gone display's windows
\* go to the end of the staying display's strip, in their order.
ExpectedStrip(t) ==
  IF ~SingleJoined(t) THEN t.uStrip
  ELSE LET stay == StayingDisplay(t)
           dStay == FirstDesktop(t.uBar[stay])
           dGone == FirstDesktop(t.uBar[Other(stay)])
       IN [t.uStrip EXCEPT ![dStay] = t.uStrip[dStay] \o t.uStrip[dGone], ![dGone] = <<>>]

\* The user went to a slot of display x. `uDesk` stays the desktop that a full-screen window covers.
UserGoes(t, x, slot) ==
  [t EXCEPT !.uSlot[x] = slot, !.uDesk[x] = IF slot \in Desktops THEN slot ELSE @]

\* The window that should have the keyboard: the one the user last chose, where the user last acted.
ExpectedKey(t) ==
  LET sl == t.uSlot[t.uDisp]
  IN IF sl \in Windows THEN sl
     ELSE IF SingleJoined(t) /\ t.uFocus[sl] = "none"
          THEN t.uFocus[FirstDesktop(t.uBar[Other(t.uDisp)])]
     ELSE t.uFocus[sl]

\* Window w is leaving desktop d (sent away, or full screen), and is still in its strip.
\* If it had the focus there, the neighbour on the left gets it, or else the one on the right.
UserLoses(t, d, w) ==
  IF t.uFocus[d] = w
  THEN [t EXCEPT !.uFocus[d] = Neighbour(t.uStrip[d], t.fs \cup {w}, w)] ELSE t
MiriLoses(t, d, w) ==
  IF t.focus[d] = w
  THEN [t EXCEPT !.focus[d] = MiriNeighbour(t.strip[d], t.fs \cup {w}, w)] ELSE t

(***************************************************************************)
(* Layout, disk                                                            *)
(***************************************************************************)

Layout(t) == [bar |-> t.bar, home |-> t.home, strip |-> t.strip, active |-> t.active, focus |-> t.focus, away |-> t.away]

\* What a saved layout k means for the windows that exist now, and for those in full screen now.
\* A window that is not in k, because Miri has never seen it, belongs to the first desktop (D12).
SavedHome(k, t) ==
  LET first == FirstDesktop(IF k.bar["A"] # <<>> THEN k.bar["A"] ELSE k.bar["B"])
  IN [w \in Windows |-> IF w \in Open(t) /\ k.home[w] = "none" THEN first ELSE k.home[w]]
SavedStrip(k, t) ==
  LET unseen == SelectSeq(WindowList, LAMBDA w : w \in Open(t) /\ k.home[w] = "none")
      first == FirstDesktop(IF k.bar["A"] # <<>> THEN k.bar["A"] ELSE k.bar["B"])
  IN IF unseen = <<>> THEN k.strip ELSE [k.strip EXCEPT ![first] = @ \o unseen]

\* Each new full-screen window gets a slot directly right of its desktop.
RECURSIVE WithSlots(_, _, _)
WithSlots(bar, home, new) ==
  IF new = <<>> THEN bar
  ELSE WithSlots(InsertAfter(bar, home[Head(new)], Head(new)), home, Tail(new))

\* The saved bar of A. A slot that was saved keeps its place, one whose window left full screen is gone,
\* and a window that is newly in full screen gets a slot.
StillThere(q, fs) == SelectSeq(q, LAMBDA e : e \in Desktops \cup fs)
NewFullScreen(k, t) == SelectSeq(WindowList, LAMBDA w : w \in t.fs /\ w \notin Range(k.bar["A"]))
SavedBar(k, t) == WithSlots(StillThere(k.bar["A"], t.fs), SavedHome(k, t), NewFullScreen(k, t))

\* The focus of desktop d in a saved layout.
SavedFocus(k, t, d) ==
  LET w == k.focus[d] strip == SavedStrip(k, t)[d] IN
  IF w = "none" THEN FirstOf(strip, t.fs)
  ELSE IF w \in t.fs THEN Neighbour(strip, t.fs, w) ELSE w

NoAway == [bar |-> <<>>, active |-> "none"]

(***************************************************************************)
(* Initial states                                                          *)
(***************************************************************************)

Base(world, apps, fs, home, barA, barB, activeA, activeB) ==
  LET strip == [d \in Desktops |-> SelectSeq(WindowList, LAMBDA w : home[w] = d)]
      focus == [d \in Desktops |-> FirstOf(strip[d], fs)]
      fsw == IF fs = {} THEN "none" ELSE CHOOSE w \in fs : TRUE
      where(w) == IF w \in fs THEN "full"
                  ELSE IF home[w] \in {activeA, activeB} THEN "v0" ELSE "off"
  IN [
    world |-> world,
    apps |-> apps,               \* "prompt" keeps assumptions T2 and T3, "slow" breaks them.
    \* The user.
    uBar |-> [x \in Displays |-> IF x = "A" THEN barA ELSE barB],   \* The slots in the user's order.
    uHome |-> home,              \* The desktop each window was put on.
    uStrip |-> strip,            \* The columns of each desktop, from left to right.
                                 \* A window in full screen keeps its place.
    uSlot |-> [x \in Displays |-> IF x = "B" THEN activeB ELSE IF fsw = "none" THEN activeA ELSE fsw],
    uDesk |-> [x \in Displays |-> IF x = "B" THEN activeB ELSE activeA],   \* The last desktop there.
    uFocus |-> focus,            \* The column the user left focused on each desktop.
    uView |-> [d \in Desktops |-> "v0"],
    uDisp |-> "A",               \* The display the user last acted on.
    \* macOS and the apps.
    at |-> [w \in Windows |-> where(w)],
    mon |-> [w \in Windows |-> IF home[w] \in Range(barB) THEN "B" ELSE "A"],
    pushed |-> {},               \* Windows that lie on another display because theirs was gone.
    fs |-> fs,
    space |-> [x \in Displays |-> IF x = "B" \/ fsw = "none" THEN "desk" ELSE fsw],
    key |-> IF fsw = "none" THEN focus[activeA] ELSE fsw,
    plugged |-> IF barB = <<>> THEN {"A"} ELSE {"A", "B"},
    \* Miri.
    engine |-> "running",        \* "running", "stopping", "stopped", "killed"
    bar |-> [x \in Displays |-> IF x = "A" THEN barA ELSE barB],
    home |-> home,
    strip |-> strip,
    active |-> [x \in Displays |-> IF x = "A" THEN activeA ELSE activeB],
    focus |-> focus,
    view |-> [d \in Desktops |-> "v0"],
    lead |-> "A",
    away |-> [x \in Displays |-> NoAway],    \* The bar and the active desktop of each unplugged display.
    asked |-> [w \in Windows |-> "none"],     \* A frame write that the app has not answered.
    goal |-> [x \in Displays |-> "none"],     \* A Space that Miri asked macOS for.
    \* "idle", "asking" (for a Space), "move" (windows are moving), and after a Space change
    \* "t0" (0 to 48 ms), "t1" (48 to 80 ms), "t2" (80 to 110 ms), and "late" when the shield
    \* lifted although a slow app has not answered yet.
    phase |-> [x \in Displays |-> "idle"],
    cover |-> [x \in Displays |-> FALSE],     \* The shield that hides the display.
    \* The disk.
    disk |-> [bar |-> <<>>],
    \* The bounds of the model: no outside step after `calm`, and few in the "edit" world.
    calm |-> FALSE,
    budget |-> IF world = "edit" THEN MaxEdits ELSE 0
  ]

Homes(a, b, c) == [w \in Windows |-> CASE w = "w1" -> a [] w = "w2" -> b [] w = "w3" -> c]

PlanInit ==
  \/ \* Desktop 2 has a window, or is empty.
     \E c \in {"d2", "none"} :
       s = Base("switch", "prompt", {}, Homes("d1", "d1", c), <<"d1", "d2">>, <<>>, "d1", "none")
  \/ s = Base("switch", "slow", {}, Homes("d1", "none", "d2"), <<"d1", "d2">>, <<>>, "d1", "none")
  \/ s = Base("displays", "prompt", {}, Homes("d1", "none", "d3"),
              <<"d1", "d2">>, <<"d3", "d4">>, "d1", "d3")
  \/ \* A saved layout, and Miri is not running yet.
     LET t == Base("edit", "prompt", {}, Homes("d1", "d1", "d2"), <<"d1", "d2">>, <<>>, "d2", "none")
         \* Miri has never seen w1, which is already in full screen: it is in no saved strip and no saved bar.
         \* The user has put d2 first and was last on d1, so the first desktop is neither d1, nor the
         \* active one, nor the last one.
         n == Base("edit", "prompt", {"w1"}, Homes("none", "d1", "d2"), <<"d2", "d1">>, <<>>, "d1", "none")
         \* The user finds it right of the first desktop (D12), and it returns there.
         new == [n EXCEPT !.uHome["w1"] = "d2", !.uStrip["d2"] = <<"w3", "w1">>,
                          !.uBar["A"] = <<"d2", "w1", "d1">>]
     IN \E i \in {t, new} :
          s = [i EXCEPT !.engine = "stopped", !.disk = Layout(i),
                        !.at = [w \in Windows |-> IF w \in i.fs THEN "full" ELSE "loose"]]

(***************************************************************************)
(* Ordinary Spaces. In commands, w2 has just been confirmed, and the      *)
(* centre of w3 is closer to the display centre than that of w1.          *)
(* The empty heir has never been scrolled.                                *)
(***************************************************************************)
CommandInit ==
  LET t == Base("commands", "prompt", {}, Homes("d1", "d1", "d1"), <<"d1", "d2">>, <<>>, "d1", "none")
  IN s = [t EXCEPT !.focus["d1"] = "w2", !.uFocus["d1"] = "w2", !.key = "w2",
                   !.view["d1"] = "v1", !.uView["d1"] = "v1", !.at = [w \in Windows |-> "v1"]]

(***************************************************************************)
(* The user                                                                *)
(***************************************************************************)

\* A shortcut, a swipe, or a click on the bar shows a slot on display x (D1, D3, D13).
SwitchTo(x, slot) ==
  /\ Running(s)
  /\ slot \in Range(ExpectedBar(s, x))
  /\ slot # s.uSlot[x]
  /\ LET t == UserGoes([s EXCEPT !.uDisp = x], x, slot)
         left == Slot(s, x)
         v == IF Mutant = "recentre_on_return" /\ slot \in Desktops
              THEN [t EXCEPT !.view[slot] = "v0"] ELSE t
         r == IF slot \in Windows THEN ShowFullScreen(v, x, slot) ELSE ShowDesktop(v, x, slot)
         other == IF x = "A" THEN "B" ELSE "A"
         r2 == IF Mutant = "switch_moves_every_display" /\ slot \in Desktops /\ s.bar[other] # <<>>
               THEN [ShowDesktop(r, other, s.bar[other][1]) EXCEPT !.lead = x] ELSE r
         r3 == IF Mutant = "reap_empty_on_leave" /\ left \in Desktops /\ s.focus[left] = "none"
                  /\ \A w \in Windows : s.home[w] # left
               THEN [r2 EXCEPT !.bar[x] = Without(@, {left})] ELSE r2
     IN s' = Land(Spend(r3))

\* The user picks a window: a click, Command-Tab, the Dock, or Find a Window.
\* A click can land while a switch is still under way, and it wins.
PickWindow(w) ==
  /\ Running(s) /\ w \in Open(s)
  /\ s.world # "edit" /\ s.apps = "prompt"
  /\ w \notin s.fs
  /\ LET ud == s.uHome[w]
         ux == IF ud \in Range(ExpectedBar(s, "B")) THEN "B" ELSE "A"
         d == s.home[w]
         x == DisplayOf(s, d)
         visible == Slot(s, x) = d /\ s.space[x] = "desk" /\ ~s.cover[x] /\ s.at[w] \in OnScreen
         t == UserGoes([s EXCEPT !.uDisp = ux, !.uFocus[ud] = w], ux, ud)
         lost == Mutant = "click_lost_in_switch" /\ s.phase[x] # "idle"
         m == IF lost THEN [t EXCEPT !.lead = x] ELSE [t EXCEPT !.focus[d] = w, !.lead = x]
     IN /\ ExpectedKey(s) # w
        /\ ~s.cover[x]
        /\ s' = IF visible /\ s.goal[x] = "none"
                THEN [m EXCEPT !.key = w]
                ELSE ShowDesktop(m, x, d)

\* The user scrolls the strip of the current desktop.
Scroll(x, v) ==
  /\ Running(s)
  /\ s.world = "switch" /\ s.apps = "prompt"
  /\ s.phase[x] = "idle" /\ s.space[x] = "desk"
  /\ \A w \in WindowsOn(s, x) : s.asked[w] = "none" /\ InPlace(s, w)
  /\ s.uSlot[x] = "d1" /\ s.uFocus["d1"] # "none"
  /\ v # s.uView["d1"]
  /\ LET d == s.active[x] IN
     s' = [s EXCEPT !.uView["d1"] = v, !.view[d] = v,
                    !.at = [w \in Windows |-> IF w \notin s.fs /\ s.home[w] = d THEN v ELSE s.at[w]]]

\* The user sends a window to another desktop of its display, and goes along or stays (D9).
\* It arrives at the right end of that strip.
MoveWindow(w, d, follow) ==
  /\ Running(s) /\ Instant(s)
  /\ LET x == "A"
         from == s.uHome[w]
         mFrom == s.home[w]
         first == Mutant = "sent_window_goes_first"
     IN
     /\ w \notin s.fs
     /\ s.uSlot[x] = from /\ Slot(s, x) = from /\ s.space[x] = "desk" /\ ~s.cover[x] /\ s.goal[x] = "none"
     /\ d \in Range(DesktopsOf(s.uBar[x])) /\ d # from
     /\ LET u0 == UserLoses(s, from, w)
            u1 == [u0 EXCEPT !.uHome[w] = d, !.uStrip = Rejoin(@, from, d, {w}, FALSE)]
            u2 == IF follow \/ u1.uFocus[d] = "none" THEN [u1 EXCEPT !.uFocus[d] = w] ELSE u1
            u3 == UserGoes([u2 EXCEPT !.uDisp = x], x, IF follow THEN d ELSE from)
            \* DesktopFocus retains the neighbour. The regression recomputes
            \* from the centre when both old candidates have left the strip.
            remaining == Range(s.strip[mFrom]) \ {w}
            distance(v) == CASE v = "w1" -> 500 [] v = "w2" -> 200 [] OTHER -> 100
            closest == CHOOSE v \in remaining : \A z \in remaining : distance(v) <= distance(z)
            m0 == IF s.world = "commands" /\ follow /\ Mutant = "follow_saves_centre"
                     /\ s.key = w /\ s.focus[mFrom] = w /\ remaining # {}
                  THEN [u3 EXCEPT !.focus[mFrom] = closest] ELSE MiriLoses(u3, mFrom, w)
            m1 == [m0 EXCEPT !.home[w] = d, !.strip = Rejoin(@, mFrom, d, {w}, first)]
            m2 == IF follow \/ m1.focus[d] = "none" THEN [m1 EXCEPT !.focus[d] = w] ELSE m1
            m3 == IF follow THEN ShowDesktop(m2, x, d)
                  ELSE IF Mutant = "sent_window_not_parked"
                  THEN [m2 EXCEPT !.lead = x, !.phase[x] = "move"]
                  ELSE [Ask(m2, {w}) EXCEPT !.lead = x, !.phase[x] = "move"]
        IN s' = Land(Spend(m3))

\* VirtualAdd selects the new desktop (desktops.rs:317-337). The future
\* overview button adds without leaving the current slot (Overview.AddDesktop).
AddDesktop(select) ==
  /\ Running(s) /\ s.world = "edit"
  /\ ~select \/ s.space["A"] = "desk"
  /\ LET used == Range(s.uBar["A"])
         free == SelectSeq(<<"d1", "d2", "d3">>, LAMBDA d : d \notin used)
     IN /\ free # <<>>
        /\ LET d == Head(free)
               t == [s EXCEPT !.uBar["A"] = Append(@, d), !.uFocus[d] = "none", !.uView[d] = "v0",
                              !.bar["A"] = Append(@, d), !.focus[d] = "none", !.view[d] = "v0"]
               u == IF select THEN UserGoes(t, "A", d) ELSE t
           IN s' = Land(Spend(IF select /\ Mutant # "add_stays_behind" THEN ShowDesktop(u, "A", d) ELSE u))

\* The desktop that takes over from desktop d: the one on its left, or on its right for the first one.
Heir(order, d) == LET i == IndexIn(order, d) IN IF i > 1 THEN order[i - 1] ELSE order[2]

\* The user closes a desktop. Its windows join the end of the strip of its heir, in the same order.
\* A full-screen window that came from it belongs to the heir from now on.
\* The bar is one list that the user orders, so every other slot stays where it is.
CloseDesktop(d) ==
  /\ Running(s) /\ (Instant(s) \/ s.world = "release")
  /\ d \in Range(s.uBar["A"]) \cap Range(s.bar["A"])
  /\ Len(DesktopsOf(s.uBar["A"])) > 1 /\ Len(DesktopsOf(s.bar["A"])) > 1
  /\ LET now == DesktopsOf(s.bar["A"])
         i == IndexIn(now, d)
         uInto == Heir(DesktopsOf(s.uBar["A"]), d)
         into == IF Mutant = "close_sends_windows_right" /\ i < Len(now) THEN now[i + 1] ELSE Heir(now, d)
         folded(h, new) == [w \in Windows |-> IF h[w] = d THEN new ELSE h[w]]
         \* Closing beside an empty desktop keeps the visible strip and
         \* renumbers it as the heir. Entity identity is not a desktop name.
         u == [s EXCEPT !.uView[uInto] = IF s.uSlot["A"] = d /\ s.uStrip[uInto] = <<>> THEN s.uView[d] ELSE @,
                        !.uBar["A"] = Without(@, {d}), !.uHome = folded(@, uInto),
                        !.uStrip = Rejoin(@, d, uInto, Windows, FALSE),
                        !.uSlot["A"] = IF @ = d THEN uInto ELSE @,
                        !.uDesk["A"] = IF @ = d THEN uInto ELSE @,
                        !.uFocus[uInto] = IF @ = "none" THEN s.uFocus[d] ELSE @, !.uFocus[d] = "none"]
         m == [u EXCEPT !.view[into] = IF s.active["A"] = d /\ s.strip[into] = <<>> /\ Mutant # "empty_heir_resets_view"
                                         THEN s.view[d] ELSE @,
                        !.home = IF Mutant = "close_drops_windows" THEN @ ELSE folded(@, into),
                        !.strip = Rejoin(@, d, into, Windows, Mutant = "closed_windows_go_first"),
                        !.focus[into] = IF @ = "none" THEN s.focus[d] ELSE @, !.focus[d] = "none",
                        !.active["A"] = IF @ = d THEN into ELSE @]
         b == [m EXCEPT !.bar["A"] = Without(@, {d}), !.phase["A"] = "move"]
         asked == Ask(b, WindowsOn(b, "A"))
     IN s' = IF s.world = "release" /\ Mutant = "forget_park_on_request"
             THEN [asked EXCEPT !.marked = FALSE]
             ELSE Land(Spend(asked))

\* The user tries to close the only desktop. Miri refuses, so in the specification nothing changes.
CloseOnlyDesktop ==
  /\ Running(s) /\ s.world = "edit"
  /\ Len(DesktopsOf(s.uBar["A"])) = 1
  /\ s' = IF Mutant = "last_desktop_closes" THEN Spend([s EXCEPT !.bar["A"] = <<>>]) ELSE s

\* The user drags slot e, a desktop or a full-screen window, to place j of the bar (D7).
\* The bar is one list: only that slot moves. A desktop keeps its windows, also those in full screen.
DragSlot(e, j) ==
  /\ Running(s) /\ s.world = "edit"
  /\ e \in Range(s.uBar["A"]) /\ j <= Len(s.uBar["A"]) /\ s.uBar["A"][j] # e
  /\ s.bar["A"] = s.uBar["A"]
  /\ LET bar == Dragged(s.bar["A"], e, j)
         now == DesktopsOf(s.bar["A"])
         \* The desktop that takes the old position of d.
         inPlaceOf(d) == IF d \in Range(now) THEN DesktopsOf(bar)[IndexIn(now, d)] ELSE d
         t == [s EXCEPT !.uBar["A"] = Dragged(@, e, j)]
         m == [t EXCEPT
                !.bar["A"] = CASE Mutant = "reorder_takes_full_screen_along" -> BarFrom(s, DesktopsOf(bar))
                               [] Mutant = "full_screen_slot_cannot_be_dragged" /\ e \in Windows -> @
                               [] OTHER -> bar,
                !.active["A"] = IF Mutant = "reorder_keeps_active_position" THEN inPlaceOf(@) ELSE @,
                !.home = IF Mutant = "reorder_keeps_home_position"
                         THEN [w \in Windows |-> inPlaceOf(@[w])] ELSE @]
     IN s' = Land(Spend(Ask(m, WindowsOn(m, "A"))))

\* The user stops management or quits Miri.
\* Every window goes back on its display, also from hidden desktops (D15).
AskAllBack(t, W) ==
  [t EXCEPT !.engine = "stopping",
            !.asked = [w \in Windows |-> IF w \in (W \cap Open(t)) \ t.fs THEN "loose" ELSE t.asked[w]],
            !.cover = [x \in Displays |-> FALSE],
            !.phase = [x \in Displays |-> "idle"], !.goal = [x \in Displays |-> "none"]]

Stop ==
  /\ Running(s) /\ s.world # "displays"
  /\ LET W == IF Mutant = "stop_forgets_hidden_desktops"
              THEN {w \in Windows : PlannedPlace(s, w) # "off"} ELSE Windows
     IN s' = Land([AskAllBack(Spend(s), W) EXCEPT !.disk = IF s.world = "switch" THEN @ ELSE Layout(s)])

(***************************************************************************)
(* macOS, the apps, and accidents                                          *)
(***************************************************************************)

\* A window of the current desktop enters native full screen (D3).
\* Its slot opens directly right of its desktop. After that, only the user moves it.
EnterFullScreen(w) ==
  /\ Running(s) /\ s.world # "displays"
  /\ w \in Open(s) \ s.fs /\ Cardinality(s.fs) < MaxFullScreen(s)
  /\ s.space["A"] = "desk" /\ s.uHome[w] = s.uSlot["A"]
  /\ s.phase["A"] \in {"idle", "move", "late"}
  /\ LET d == s.home[w]
         u0 == [s EXCEPT !.fs = @ \cup {w}, !.at[w] = "full", !.asked[w] = "none",
                         !.space["A"] = w, !.key = w, !.uSlot["A"] = w,
                         !.uBar["A"] = InsertAfter(@, s.uHome[w], w)]
         m == MiriLoses(UserLoses(u0, s.uHome[w], w), d, w)
     IN s' = Land([Spend(m) EXCEPT !.phase["A"] = "move",
                    !.bar["A"] = IF Mutant = "full_screen_goes_to_the_end"
                                 THEN Append(@, w) ELSE InsertAfter(@, d, w)])

\* After the Space arrives, the original visit may still be live.
\* A newer choice wins even inside the one-second grace period.
Watched(t, w) ==
  IF t.world = "visit" THEN t.visit = w
  ELSE IF t.goal["A"] = "none" THEN t.space["A"] = w ELSE t.goal["A"] = w

\* Only the positions case materializes the stored insertion index.
\* The user's logical order retains full-screen windows throughout.
InsertReturning(t, w) ==
  IF t.world # "positions" THEN t
  ELSE LET rest == Without(t.strip["d1"], {w})
           i == t.savedIndex
       IN [t EXCEPT !.strip["d1"] = SubSeq(rest, 1, i) \o <<w>> \o SubSeq(rest, i+1, Len(rest))]

\* A full-screen window leaves full screen at any time, for example with Escape in a video.
\* macOS puts it back on the desktop Space, visible.
\* Its slot is gone, and it returns to the desktop it came from, wherever its slot was.
\* If the user was on it, the user sees that desktop with that window focused.
ExitFullScreen(w) ==
  /\ Running(s)
  /\ w \in s.fs
  /\ LET \* The mistake: the desktop on the left of its slot, or the first one.
         beside == LET left == DesktopsOf(SubSeq(s.bar["A"], 1, IndexIn(s.bar["A"], w)))
                   IN IF left = <<>> THEN FirstDesktop(s.bar["A"]) ELSE left[Len(left)]
         d == IF Mutant = "exit_goes_to_the_desktop_beside_its_slot" THEN beside ELSE s.home[w]
         \* Miri knows where it is going, or else which Space shows.
         watching == Watched(s, w)
         chosen == IF s.world = "visit" THEN s.choice = "none" ELSE s.uSlot["A"] = w
         u0 == [s EXCEPT !.fs = @ \ {w}, !.at[w] = "loose", !.mon[w] = "A",
                         !.uBar["A"] = Without(@, {w}), !.bar["A"] = Without(@, {w}), !.home[w] = d]
         u1 == IF chosen THEN UserGoes([u0 EXCEPT !.uFocus[s.uHome[w]] = w], "A", s.uHome[w])
               ELSE IF u0.uFocus[s.uHome[w]] = "none" THEN [u0 EXCEPT !.uFocus[s.uHome[w]] = w] ELSE u0
         m1 == IF s.world = "native" /\ Mutant = "return_loses_keyboard" THEN u1
               ELSE IF watching \/ u1.focus[d] = "none" THEN [u1 EXCEPT !.focus[d] = w] ELSE u1
         m2 == IF ~watching THEN m1
               ELSE IF Mutant = "exit_stays_on_last_desktop" THEN [m1 EXCEPT !.goal["A"] = "desk"]
               ELSE [m1 EXCEPT !.active["A"] = d, !.goal["A"] = "desk"]
         m3 == IF Mutant = "background_exit_not_parked" /\ ~watching THEN m2
               ELSE Ask(m2, WindowsOn(m2, "A"))
         \* macOS closes the Space that the display shows, or the exit happens on another Space.
         m4 == IF s.space["A"] = w
               THEN LET a == DesktopSpaceArrives(m3, "A")
                    IN IF ~watching /\ s.goal["A"] \in Windows
                       THEN [a EXCEPT !.goal["A"] = s.goal["A"], !.phase["A"] = "asking", !.cover["A"] = TRUE]
                       ELSE a
               ELSE IF m3.space["A"] = "desk"
               THEN [m3 EXCEPT !.goal["A"] = IF watching THEN "none" ELSE @,
                               !.phase["A"] = IF @ = "idle" \/ (watching /\ @ = "asking")
                                              THEN IF m3.cover["A"] THEN "t0" ELSE "move" ELSE @]
               ELSE [m3 EXCEPT !.phase["A"] = IF watching THEN "asking" ELSE @]
     IN s' = Land(Spend(InsertReturning(m4, w)))

\* A window enters full screen while Miri is not running (D12).
\* Its slot is at its saved place, if the disk has one, and otherwise directly right of its desktop.
EnterFullScreenWhileStopped(w) ==
  /\ s.engine = "stopped" /\ s.world = "edit"
  /\ s.fs = {} /\ s.space["A"] = "desk"
  /\ LET t == [Spend(s) EXCEPT !.fs = {w}, !.at[w] = "full", !.space["A"] = w, !.key = w, !.uSlot["A"] = w]
     IN s' = UserLoses([t EXCEPT !.uBar["A"] = SavedBar(s.disk, t)], s.uHome[w], w)

\* macOS shows the Space that Miri asked for. This can take any time.
SpaceArrives(x) ==
  /\ Running(s)
  /\ s.phase[x] = "asking" /\ s.goal[x] # "none"
  /\ s' = IF s.goal[x] = "desk" THEN DesktopSpaceArrives(s, x)
          ELSE [s EXCEPT !.space[x] = s.goal[x], !.goal[x] = "none", !.phase[x] = "move", !.cover[x] = FALSE,
                         !.lead = IF Mutant = "arrival_steals_keyboard" THEN x ELSE @]

\* An app moves its hidden window back on screen without being asked, and says nothing.
\* A prompt browser does this only within 48 ms of a Space change (assumption T2).
AppMovesItsWindow(w) ==
  /\ Running(s) /\ s.world = "switch"
  /\ w \in Open(s) \ s.fs /\ s.at[w] \in Hidden
  /\ s.home[w] # s.active["A"]
  /\ s.space["A"] = "desk"
  /\ s.apps = "prompt" => s.phase["A"] = "t0"
  /\ s' = [s EXCEPT !.at[w] = "loose"]

\* An app answers a frame write.
\* macOS can keep a parked window a little higher than asked, every time.
AppAnswers(w, place) ==
  /\ s.asked[w] # "none"
  /\ \/ place = s.asked[w]
     \/ place = "lift" /\ s.asked[w] = "off" /\ w = "w1" /\ s.apps = "slow" /\ s.world # "exit"
  /\ LET own == IF s.home[w] \in Range(s.away["A"].bar) THEN "A"
                ELSE IF s.home[w] \in Range(s.bar["B"] \o s.away["B"].bar) THEN "B"
                ELSE "A"
         gone == own \notin s.plugged
         stay == StayingDisplay(s)
         wrong == Mutant = "rescue_uses_the_main_display" /\ s.engine = "stopping"
         target == IF Running(s) THEN DisplayOf(s, s.home[w])
                   ELSE IF gone THEN stay
                   ELSE IF wrong THEN "A" ELSE own
         uOwn == IF s.uHome[w] \in Range(s.uBar["B"]) THEN "B" ELSE "A"
     IN s' = [s EXCEPT !.at[w] = place, !.asked[w] = "none",
                       !.mon[w] = target,
                       !.pushed = IF uOwn \notin s.plugged THEN @ \cup {w} ELSE @ \ {w}]

\* A slow app refuses a frame write.
AppRefuses(w) ==
  /\ s.apps = "slow" /\ s.asked[w] # "none"
  /\ s' = [s EXCEPT !.asked[w] = "none"]

\* While a switch is under way, macOS reports focus on another window by itself (assumption T4).
MacMovesTheKeyboard(w) ==
  /\ Running(s) /\ s.world = "switch" /\ s.apps = "prompt"
  /\ s.phase["A"] # "idle"
  /\ w \in Open(s) \ s.fs /\ w # s.key
  /\ s' = IF Mutant = "adopt_focus_during_switch" /\ s.home[w] = s.active["A"]
          THEN [s EXCEPT !.key = w, !.focus[s.home[w]] = w]
          ELSE [s EXCEPT !.key = w]

\* The engine dies at any moment, also in the middle of a switch.
\* macOS removes its shield (assumption T5), and a write that is on its way can still land.
\* After a crash the user gets the desktops that were saved last.
Kill ==
  /\ s.engine \in {"running", "stopping"}
  \* Not covered: a window that Miri has not saved yet and that is not in full screen now.
  /\ s.world = "edit" => \A w \in Open(s) \ s.fs : s.disk.home[w] # "none"
  /\ LET t == [s EXCEPT !.engine = "killed",
                        !.cover = [x \in Displays |-> FALSE],
                        !.phase = [x \in Displays |-> "idle"], !.goal = [x \in Displays |-> "none"],
                        \* Only the "edit" world has a disk that lags.
                        !.disk = IF s.world = "displays" /\ s.engine = "running" THEN Layout(s) ELSE @]
         k == t.disk
     IN s' = IF s.world # "edit" THEN t
             ELSE [Spend(t) EXCEPT !.uBar["A"] = SavedBar(k, s), !.uHome = SavedHome(k, s),
                            !.uStrip = SavedStrip(k, s),
                            !.uDesk["A"] = k.active["A"],
                            !.uSlot["A"] = IF s.space["A"] = "desk" THEN k.active["A"] ELSE s.space["A"],
                            !.uFocus = [d \in Desktops |-> SavedFocus(k, s, d)]]

\* What Miri does to a layout when display `gone` leaves, when `back` returns,
\* or when `gone` leaves at the same moment `back` returns (e.g. lid closed then
\* unplug external and open lid). A desktop belongs to one home only.
Fold(t, gone) ==
  LET stay == Other(gone)
      own == Without(t.bar[gone], Range(t.away[stay].bar))
      filled == SelectSeq(own, LAMBDA d : \E w \in Windows : t.home[w] = d)
      kept == IF Mutant = "unplug_forgets_empty_desktops" THEN filled ELSE own
      shown == IF Mutant = "unplugged_empty_desktop_is_hidden" THEN filled ELSE kept
      bar == IF Mutant = "unplugged_desktops_go_first" THEN shown \o t.bar[stay] ELSE t.bar[stay] \o shown
      act == IF t.active[gone] \in Range(own) THEN t.active[gone] ELSE FirstDesktop(own)
  IN [t EXCEPT !.away[gone] = [bar |-> kept, active |-> act],
               !.bar = [x \in Displays |-> IF x = stay THEN bar ELSE <<>>],
               !.active[gone] = "none", !.lead = stay]

Unfold(t, back) ==
  LET stay == Other(back)
      backBar == t.away[back].bar
      own == Without(t.bar[stay], Range(backBar))
      stayAct == IF own = <<>> THEN "none"
                 ELSE IF t.active[stay] \in Range(own) THEN t.active[stay] ELSE FirstDesktop(own)
      backAct == IF backBar = <<>> THEN "none"
                 ELSE IF t.away[back].active \in Range(backBar) THEN t.away[back].active ELSE FirstDesktop(backBar)
  IN [t EXCEPT !.bar = [x \in Displays |-> IF x = stay THEN own ELSE backBar],
               !.active = [x \in Displays |-> IF x = back THEN backAct ELSE stayAct],
               !.away[back] = NoAway]

\* Display `gone` leaves while `back` (which was away) returns in the same transition.
\* Mutant `returning_display_keeps_folded_desktops` copies `back`'s folded desktops into `gone`'s home.
SwapFold(t, gone, back) ==
  LET ownGone == IF Mutant = "returning_display_keeps_folded_desktops" THEN t.bar[gone]
                 ELSE Without(t.bar[gone], Range(t.away[back].bar))
      filled == SelectSeq(ownGone, LAMBDA d : \E w \in Windows : t.home[w] = d)
      keptGone == IF Mutant = "unplug_forgets_empty_desktops" THEN filled ELSE ownGone
      shownGone == IF Mutant = "unplugged_empty_desktop_is_hidden" THEN filled ELSE keptGone
      backBar == t.away[back].bar
      newBackBar == IF Mutant = "unplugged_desktops_go_first" THEN shownGone \o backBar ELSE backBar \o shownGone
      goneAct == IF t.active[gone] \in Range(ownGone) THEN t.active[gone] ELSE FirstDesktop(ownGone)
      backAct == IF t.away[back].active \in Range(backBar) THEN t.away[back].active ELSE FirstDesktop(backBar)
  IN [t EXCEPT !.away = [x \in Displays |-> IF x = gone THEN [bar |-> keptGone, active |-> goneAct] ELSE NoAway],
               !.bar = [x \in Displays |-> IF x = back THEN newBackBar ELSE <<>>],
               !.active = [x \in Displays |-> IF x = back THEN backAct ELSE "none"],
               !.lead = back]

\* When a display returns, the other display cannot keep showing one of its desktops.
UserUnfolds(t) ==
  LET a == IF t.plugged = Displays /\ t.uSlot["A"] \in Range(t.uBar["B"])
           THEN UserGoes(t, "A", FirstDesktop(t.uBar["A"])) ELSE t
      b == IF t.plugged = Displays /\ a.uSlot["B"] \in Range(a.uBar["A"])
           THEN UserGoes(a, "B", FirstDesktop(a.uBar["B"])) ELSE a
      c == IF t.plugged = {"A"} /\ b.uSlot["B"] \in Range(b.uBar["A"])
           THEN UserGoes(b, "B", FirstDesktop(b.uBar["B"])) ELSE b
      d == IF t.plugged = {"B"} /\ c.uSlot["A"] \in Range(c.uBar["B"])
           THEN UserGoes(c, "A", FirstDesktop(c.uBar["A"])) ELSE c
  IN d

\* Display x has work left: a window that belongs there, or that lies there, has a write to answer.
Busy(t, x) ==
  \E w \in Open(t) \ t.fs : t.asked[w] # "none" /\ (w \in WindowsOn(t, x) \/ t.mon[w] = x)

\* An ordinary switch, without a Space change, is still moving windows on display x.
Moving(t, x) == t.phase[x] = "move" \/ (t.phase[x] = "asking" /\ Busy(t, x))

IsSettled(t, x) ==
  /\ Running(t) /\ x \in t.plugged
  /\ t.phase[x] = "idle" /\ t.goal[x] = "none" /\ ~Busy(t, x)

\* Display B disconnects at any moment in "displays".
\* In "clamshell", either display (A or B) can disconnect, swap, or reconnect in any order.
Unplug(gone) ==
  /\ \/ (s.world = "displays" /\ gone = "B")
     \/ (s.world = "clamshell" /\ s.budget > 0 /\ (~Running(s) \/ \A x \in s.plugged : IsSettled(s, x)))
  /\ s.plugged = Displays
  /\ LET stay == Other(gone)
         moved == {w \in Windows : s.mon[w] = gone}
         t == [s EXCEPT !.plugged = {stay}, !.uDisp = stay,
                        !.budget = IF s.world = "clamshell" THEN @ - 1 ELSE @,
                        !.at = [w \in Windows |-> IF w \in moved THEN "loose" ELSE s.at[w]],
                        !.mon = [w \in Windows |-> stay], !.pushed = @ \cup moved]
         f == Fold(t, gone)
     IN s' = IF ~Running(s) THEN t
             ELSE [Ask(f, Windows) EXCEPT !.phase = [x \in Displays |-> IF x = stay THEN "move" ELSE "idle"]]

\* The gone display is back. Its desktops, also the empty ones, return with the one that was active (D15).
Replug(back) ==
  /\ \/ (s.world = "displays" /\ back = "B")
     \/ (s.world = "clamshell" /\ s.budget > 0 /\ (~Running(s) \/ \A x \in s.plugged : IsSettled(s, x)))
  /\ s.plugged = {Other(back)}
  /\ LET t == [s EXCEPT !.plugged = Displays,
                        !.budget = IF s.world = "clamshell" THEN @ - 1 ELSE @]
         b == Unfold(UserUnfolds(t), back)
     IN s' = IF ~Running(s) THEN t
             ELSE [Ask(b, Windows) EXCEPT !.phase = [x \in Displays |-> "move"]]

\* Clamshell handoff: the only plugged display (`gone`) leaves as the away display (`back`) returns.
SwapDisplays(gone) ==
  /\ s.world = "clamshell" /\ s.budget > 0 /\ s.plugged = {gone}
  /\ ~Running(s) \/ \A x \in s.plugged : IsSettled(s, x)
  /\ LET back == Other(gone)
         t == [s EXCEPT !.plugged = {back}, !.uDisp = back, !.budget = @ - 1,
                        !.at = [w \in Windows |-> IF w \in Open(s) \ s.fs THEN "loose" ELSE s.at[w]],
                        !.mon = [w \in Windows |-> back],
                        !.pushed = {w \in Open(s) \ s.fs : s.uHome[w] \in Range(s.uBar[gone])}]
         u == UserUnfolds(t)
         b == SwapFold(u, gone, back)
     IN s' = IF ~Running(s) THEN u
             ELSE [Ask(b, Windows) EXCEPT !.phase = [x \in Displays |-> IF x = back THEN "move" ELSE "idle"]]

\* Clean stop in "clamshell" so displays can change while no engine runs before Start.
ClamshellStop ==
  /\ s.world = "clamshell" /\ Running(s) /\ s.budget > 0
  /\ \A x \in s.plugged : IsSettled(s, x)
  /\ s' = [AskAllBack(s, Windows) EXCEPT !.disk = Layout(s), !.budget = @ - 1]

(***************************************************************************)
(* Miri finishes its work                                                  *)
(***************************************************************************)

\* The selected empty strip has siblings. The OS already decided who has
\* the key. show_active_workspace can only keep or drop the old marker.
EmptyStripTarget(t) ==
  LET here == t.mon["w2"] = "A"
      keep == IF Mutant = "same_display_keeps_other_space_target" THEN here
              ELSE ~t.tiled /\ (here \/ Mutant = "float_ignores_display")
                   /\ (t.listed \/ Mutant = "float_ignores_space")
                   /\ Mutant # "empty_strip_drops_visible_float"
  IN IF keep THEN t.commandTarget ELSE "none"

\* All windows of a switch have answered: the switch is over.
\* Miri gives the keyboard to the window that the user left there.
FinishMove(x) ==
  /\ Running(s) /\ s.phase[x] \in {"move", "late"} /\ ~Busy(s, x)
  /\ LET t == [s EXCEPT !.phase[x] = "idle"]
     IN s' = IF s.world = "spaceFocus"
             THEN [t EXCEPT !.commandTarget = EmptyStripTarget(t)]
             ELSE IF s.lead = x THEN [t EXCEPT !.key = KeyFor(t)] ELSE t

\* The clock after a Space change: +48 ms, then the check at +80 ms (D11).
\* The check looks at where each window really is.
ClockTicks(x) ==
  /\ Running(s)
  /\ \/ /\ s.phase[x] = "t0"
        /\ s' = [s EXCEPT !.phase[x] = "t1"]
     \/ /\ s.phase[x] = "t1"
        /\ LET t == [s EXCEPT !.phase[x] = "t2"]
           IN s' = IF Mutant = "check_at_once" THEN t   \* It looked at +0 ms, when all was still fine.
                   ELSE Ask(t, WindowsOn(t, x))

\* The shield lifts at +110 ms.
\* Prompt apps have answered by then (assumption T3). A slow app does not hold the shield.
LiftShield(x) ==
  /\ Running(s) /\ s.phase[x] = "t2"
  /\ (s.apps = "prompt" /\ Mutant # "lift_at_the_check") => ~Busy(s, x)
  /\ Mutant = "shield_waits_for_every_app" => \A w \in WindowsOn(s, x) : InPlace(s, w)
  /\ LET t == [s EXCEPT !.cover[x] = FALSE]
     IN s' = [t EXCEPT !.phase[x] = IF Busy(t, x) THEN "late" ELSE "idle",
                       !.key = IF s.lead = x THEN KeyFor(t) ELSE @]

\* Miri notices a window that is not in its place, at any later time, and asks again.
SecondLook(w) ==
  /\ IF s.world = "release" THEN s.marked ELSE TRUE
  /\ Mutant # "close_stops_retry" \/ Len(s.bar["A"]) > 1
  /\ Running(s) /\ Mutant # "no_second_look"
  /\ w \in Open(s) \ s.fs /\ s.asked[w] = "none" /\ ~InPlace(s, w)
  /\ s.phase[DisplayOf(s, s.home[w])] \in {"idle", "move", "late", "asking"}
  /\ s' = IF s.world = "parking" THEN [Ask(s, {w}) EXCEPT !.quick[w] = 0] ELSE Ask(s, {w})

\* Abstract D15 contract in the planning worlds. The exit slice below
\* expands this into SwiftLook, refusals, late writes and the deadline.
\* It asks every window, because a park write of the dead engine can still land.
Rescue ==
  /\ s.world # "exit"
  /\ s.engine = "killed"
  /\ s' = Land(AskAllBack(s, IF Mutant = "rescue_trusts_the_screen"
                             THEN {w \in Windows : s.at[w] \notin OnScreen} ELSE Windows))

\* A rescue write failed: ask again.
RescueAgain(w) ==
  /\ s.world # "exit"
  /\ s.engine = "stopping" /\ Mutant # "rescue_tries_once"
  /\ w \in Open(s) \ s.fs /\ s.asked[w] = "none" /\ s.at[w] \notin OnScreen
  /\ Mutant # "stop_forgets_hidden_desktops"
  /\ s' = [s EXCEPT !.asked[w] = "loose"]

Stopped ==
  /\ s.world # "exit"
  /\ s.engine = "stopping"
  /\ s.world # "release" \/ s.asked["w1"] = "none"
  /\ LET seen == \A w \in Open(s) \ s.fs : s.at[w] \in OnScreen
         answered == \A w \in Open(s) \ s.fs : s.asked[w] = "none"
     IN CASE Mutant = "rescue_trusts_the_screen" -> seen
          [] Mutant = "stop_forgets_hidden_desktops" -> answered
          [] OTHER -> seen /\ answered
  /\ s' = [s EXCEPT !.engine = "stopped"]

\* The desktops reach the disk while Miri runs, not only when it quits (D15).
Save ==
  /\ Running(s) /\ s.world = "edit" /\ Mutant # "save_only_on_quit"
  /\ s.disk # Layout(s)
  /\ s' = [s EXCEPT !.disk = Layout(s)]

\* Miri starts with the saved desktops and looks at which windows are in full screen now.
Start ==
  /\ s.engine = "stopped" /\ s.world # "switch"
  /\ LET k == s.disk
         lead0 == StayingDisplay(s)
         t0 == [s EXCEPT !.engine = "running", !.home = SavedHome(k, s), !.strip = SavedStrip(k, s),
                         !.away = k.away, !.bar = k.bar, !.active = k.active, !.lead = lead0]
         saved == SavedBar(k, s)
         unknown == SelectSeq(NewFullScreen(k, s), LAMBDA w : k.home[w] = "none")
         t1 == [t0 EXCEPT !.bar["A"] =
                  IF k.bar["A"] = <<>> THEN <<>>
                  ELSE CASE Mutant = "start_drops_empty_desktops" ->
                         SelectSeq(saved, LAMBDA e : e \in Windows \/ \E w \in Windows : k.home[w] = e)
                    [] Mutant = "start_sorts_desktops" ->
                         BarFrom(t0, SelectSeq(DesktopList, LAMBDA d : d \in Range(saved)))
                    [] Mutant = "start_ignores_full_screen" -> DesktopsOf(saved)
                    [] Mutant = "start_forgets_the_dragged_place" -> BarFrom(t0, DesktopsOf(saved))
                    [] Mutant = "unknown_full_screen_goes_to_the_end" ->
                         Without(saved, Range(unknown)) \o unknown
                    [] Mutant = "unknown_full_screen_goes_to_desktop_1" ->
                         WithSlots(StillThere(k.bar["A"], s.fs),
                                   [w \in Windows |-> IF w \in Range(unknown) THEN "d1" ELSE t0.home[w]],
                                   NewFullScreen(k, s))
                    [] OTHER -> saved]
         t2 == [t1 EXCEPT
                 !.active = [x \in Displays |->
                    IF t1.bar[x] = <<>> THEN "none"
                    ELSE IF Mutant = "start_shows_first_desktop" \/ k.active[x] \notin Range(t1.bar[x])
                    THEN FirstDesktop(t1.bar[x]) ELSE k.active[x]],
                 !.focus = [d \in Desktops |-> SavedFocus(k, s, d)]]
         \* The displays can have changed while Miri was away.
         t3 == IF s.plugged = {"A"} THEN
                 IF t2.away["A"].bar # <<>> THEN SwapFold(t2, "B", "A")
                 ELSE IF t2.bar["B"] # <<>> THEN Fold(t2, "B") ELSE t2
               ELSE IF s.plugged = {"B"} THEN
                 IF t2.away["B"].bar # <<>> THEN SwapFold(t2, "A", "B")
                 ELSE IF t2.bar["A"] # <<>> THEN Fold(t2, "A") ELSE t2
               ELSE IF t2.away["B"].bar # <<>> THEN Unfold(t2, "B")
               ELSE IF t2.away["A"].bar # <<>> THEN Unfold(t2, "A") ELSE t2
         t4 == IF Mutant = "start_leaves_full_screen" THEN [t3 EXCEPT !.goal["A"] = "desk"] ELSE t3
         t5 == UserUnfolds(t4)
         place == IF Mutant = "start_skips_placing_rows" /\ s.world \in {"displays", "clamshell"}
                  THEN {w \in Windows : s.mon[w] = DisplayOf(t5, t5.home[w])}
                  ELSE Windows
     IN s' = Land([Ask(t5, place) EXCEPT
                     !.uDisp = lead0,
                     !.phase = [x \in Displays |-> IF x \in s.plugged THEN "move" ELSE "idle"]])

(***************************************************************************)
(* Behaviour                                                               *)
(***************************************************************************)

\* The user, and everything that macOS, an app, or an accident does unasked.
OutsideStep ==
  \/ \E x \in Displays, slot \in Desktops \cup Windows : SwitchTo(x, slot)
  \/ \E w \in Windows : PickWindow(w)
  \/ \E v \in Views : Scroll("A", v)
  \/ \E w \in Windows, d \in Desktops, follow \in BOOLEAN : MoveWindow(w, d, follow)
  \/ \E select \in BOOLEAN : AddDesktop(select)
  \/ \E d \in Desktops : CloseDesktop(d)
  \/ CloseOnlyDesktop
  \/ \E e \in Desktops \cup Windows, j \in 1..5 : DragSlot(e, j)
  \/ Stop
  \/ \E w \in Windows : EnterFullScreen(w)
  \/ \E w \in Windows : ExitFullScreen(w)
  \/ \E w \in Windows : EnterFullScreenWhileStopped(w)
  \/ \E w \in Windows : AppMovesItsWindow(w)
  \/ \E w \in Windows : AppRefuses(w)
  \/ \E w \in Windows : MacMovesTheKeyboard(w)
  \/ Kill
  \/ \E x \in Displays : Unplug(x)
  \/ \E x \in Displays : Replug(x)
  \/ \E x \in Displays : SwapDisplays(x)

Outside ==
  /\ ~s.calm /\ s.world \in {"edit", "switch", "displays"}
  /\ ((s.world = "edit" => s.budget > 0) /\ OutsideStep) \/ Start

\* From this step on, only answers and Miri's own work happen.
\* It is left out when all work is done.
AllGoesCalm ==
  /\ ~s.calm
  /\ \/ s.engine \in {"killed", "stopping"}
     \/ /\ Running(s)
        /\ \/ \E x \in s.plugged : s.phase[x] # "idle" \/ s.goal[x] # "none" \/ s.cover[x] \/ Slot(s, x) # s.uSlot[x]
           \/ \E w \in Open(s) \ s.fs : s.asked[w] # "none" \/ ~InPlace(s, w)
           \/ s.world = "edit" /\ s.disk # Layout(s)
           \/ s.world = "release" /\ s.kind = "floating" /\ s.at["w1"] \notin OnScreen
  /\ s' = [s EXCEPT !.calm = TRUE]

\* Answers and Miri's own work. These must go on.
Progress ==
  \/ \E x \in Displays : SpaceArrives(x)
  \/ \E w \in Windows, place \in OnScreen \cup Hidden : AppAnswers(w, place)
  \/ \E x \in Displays : FinishMove(x)
  \/ \E x \in Displays : ClockTicks(x)
  \/ \E x \in Displays : LiftShield(x)
  \/ \E w \in Windows : SecondLook(w)
  \/ Rescue
  \/ \E w \in Windows : RescueAgain(w)
  \/ Stopped
  \/ Save

(***************************************************************************)
(* Ordinary Space slices. These use the same user, display, app and engine *)
(* fields and all the same rules. Only the available events differ.       *)
(***************************************************************************)

\* Commands get their own frame (systems.rs:1012-1030). After following
\* w2, return to the source. Also try closing into the empty neighbour.
FollowOrClose ==
  /\ s.world = "commands" /\ ~s.calm
  /\ s.uSlot["A"] = "d1" /\ s.uHome["w2"] = "d1"
  /\ MoveWindow("w2", "d2", TRUE) \/ CloseDesktop("d1")

ReturnToSource ==
  /\ s.world \in {"commands","external","departure"} /\ ~s.calm
  /\ s.world # "departure" \/ "w3" \notin Open(s)
  /\ SwitchTo("A", "d1")

\* return_from_fullscreen: A has the keyboard. The returning window w2
\* is already listed on the ordinary Space but d2 last showed there.
\* ExitFullScreen keeps the original index on d1. Land collapses the
\* space transition, so this slice assumes neither a shield nor a slot UI.
NativeInit ==
  s = Base("native", "prompt", {"w2"}, Homes("d1","d1","d3"),
           <<"d1","w2","d2">>, <<"d3">>, "d2", "d3")

\* macOS can show the ordinary Space before listing the returning video.
\* On d1 w1 is the heir. w3 is either there or on d2.
VisitInit ==
  \E home \in {"d1","d2"} :
    s = [visit |-> "w2", choice |-> "none"] @@
        Base("visit", "prompt", {"w2"}, Homes("d1","d1",home), <<"d1","w2","d2">>, <<>>, "d1","none")

DesktopsArriveFirst ==
  /\ s.world = "visit" /\ s.space["A"] = "w2"
  /\ s' = [s EXCEPT !.space["A"] = "desk", !.uSlot["A"] = "d1", !.key = "w1"]

\* Click on this strip, Command-Tab to another, or a desktop command.
PickBeforeReturn ==
  /\ s.world = "visit" /\ s.space["A"] = "desk" /\ "w2" \in s.fs
  /\ s.choice = "none"
  /\ LET d == s.uHome["w3"]
         u == UserGoes([s EXCEPT !.choice = "w3", !.uFocus[d] = "w3"], "A", d)
         m == [u EXCEPT !.focus[s.home["w3"]] = "w3",
                         !.visit = IF Mutant = "late_video_takes_keyboard" THEN @ ELSE "none"]
     IN s' = Land(ShowDesktop(m, "A", s.home["w3"]))

\* w1 and w2 left the same strip in that order. w3 stayed behind.
\* Closing w1 must close the hole before w2 returns, also on a single desktop.
PositionsInit ==
  LET t == Base("positions", "prompt", {"w1","w2"}, Homes("d1","d1","d1"),
                <<"d1","w2","w1">>, <<>>, "d1","none")
  IN s = [savedIndex |-> 1] @@ [t EXCEPT !.space["A"] = "w1", !.uSlot["A"] = "w1", !.key = "w1"]

CloseEarlierVideo ==
  /\ s.world = "positions" /\ "w1" \in s.fs
  /\ s' = [s EXCEPT !.uHome["w1"] = "none", !.home["w1"] = "none",
                    !.uStrip["d1"] = Without(@, {"w1"}), !.strip["d1"] = Without(@, {"w1"}),
                    !.uBar["A"] = Without(@, {"w1"}), !.bar["A"] = Without(@, {"w1"}),
                    !.fs = {"w2"}, !.space["A"] = "desk", !.uSlot["A"] = "d1", !.key = "w3",
                    !.savedIndex = IF Mutant = "closed_video_leaves_gap" THEN @ ELSE @ - 1]

\* A switch from one video to another. macOS can make B active
\* transiently, or the user can actually choose w3 there.
SpaceWaitInit ==
  LET t == Base("spaceWait", "prompt", {"w1","w2"}, Homes("d1","d1","d3"),
                <<"d1","w2","w1">>, <<"d3">>, "d1","d3")
  IN s = [t EXCEPT !.space["A"] = "w1", !.key = "w1", !.uSlot["A"] = "w2",
                   !.goal["A"] = "w2", !.phase["A"] = "asking"]

DisplayDuringWait ==
  /\ s.world = "spaceWait" /\ s.goal["A"] = "w2" /\ s.uDisp = "A" /\ ~s.calm
  /\ \/ s' = IF Mutant = "transient_display_takes_keyboard" THEN [s EXCEPT !.lead = "B"] ELSE s
     \/ s' = [s EXCEPT !.uDisp = "B", !.lead = "B", !.key = "w3"]

\* Outside the overview. A click or focus-display command gave w3 on
\* B the keyboard. Asking again after one second raises A's video, but
\* a retry is not a new user choice.
RetryAfterDisplayChoice ==
  /\ Mutant = "retry_after_display_choice"
  /\ s.world = "spaceWait" /\ s.goal["A"] = "w2" /\ s.lead = "B"
  /\ s.uDisp = "B" /\ s.key = "w3"
  /\ s' = [s EXCEPT !.key = s.goal["A"]]

\* After three seconds without an answer the original Space still shows.
\* A different Space chosen by the user instead ends the wait immediately.
EndSpaceWait ==
  /\ s.world = "spaceWait" /\ s.goal["A"] = "w2" /\ ~s.calm
  /\ \E shown \in {"w1","desk"} :
       LET u == UserGoes(s, "A", IF shown = "desk" THEN "d1" ELSE "w1")
       IN s' = [u EXCEPT !.goal["A"] = "none", !.space["A"] = shown, !.phase["A"] = "move"]

NativeStep ==
  /\ ~s.calm
  /\ \/ DesktopsArriveFirst
     \/ PickBeforeReturn
     \/ (s.world = "visit" /\ s.space["A"] = "desk" /\ ExitFullScreen("w2"))
     \/ CloseEarlierVideo
     \/ (s.world = "positions" /\ s.fs = {"w2"} /\ s.space["A"] = "desk" /\ SwitchTo("A","w2"))
     \/ (s.world = "positions" /\ s.space["A"] = "w2" /\ ExitFullScreen("w2"))
     \/ DisplayDuringWait
     \/ RetryAfterDisplayChoice
     \/ EndSpaceWait

\* Two windows of one app on d1. DesktopFocus keeps w1 even when
\* apply_window_focus records w3 on d2 before park_other_strips runs.
ExternalInit ==
  s = Base("external", "prompt", {}, Homes("d1","d1","d2"), <<"d1","d2">>, <<>>, "d1", "none")

ExternalFocusFirst ==
  /\ s.world = "external" /\ ~s.calm /\ s.uSlot["A"] = "d1"
  /\ LET u == UserGoes(s, "A", "d2")
         t == [u EXCEPT !.key = "w3"]
         parked == IF Mutant = "incoming_focus_overwrites_source"
                   THEN [t EXCEPT !.focus["d1"] = "w2"] ELSE t
     IN s' = Land(ShowDesktop(parked, "A", "d2"))

\* An automatic successor report is not a user choice. The old window
\* vanishes without a destroy event. If ordered-in cannot confirm that
\* it is gone, the successor can activate d2 before reconciliation.
LostWindow ==
  /\ s.world = "external" /\ ~s.calm /\ s.uSlot["A"] = "d1" /\ "w1" \in Open(s)
  /\ LET left == MiriLoses(UserLoses(s, "d1", "w1"), "d1", "w1")
         t == [left EXCEPT !.uHome["w1"] = "none", !.home["w1"] = "none",
                           !.uStrip["d1"] = <<"w2">>, !.strip["d1"] = <<"w2">>]
     IN s' = Land(IF Mutant = "missed_departure" THEN ShowDesktop(t, "A", "d2") ELSE t)

\* Two maximized columns. v1 exposes only w3. Once it closes off screen
\* the nearest survivor needs v0. Staying at v1 would expose neither.
DepartureInit ==
  LET t == Base("departure", "prompt", {}, Homes("d1","d1","d1"), <<"d1","d2">>, <<>>, "d2", "none")
  IN s = [t EXCEPT !.focus["d1"] = "w3", !.uFocus["d1"] = "w3",
                   !.view["d1"] = "v1", !.uView["d1"] = "v1"]

CloseHiddenWindow ==
  /\ s.world = "departure" /\ ~s.calm /\ "w3" \in Open(s)
  /\ LET t == MiriLoses(UserLoses(s, "d1", "w3"), "d1", "w3")
     IN s' = [t EXCEPT !.uHome["w3"] = "none", !.home["w3"] = "none",
                       !.uStrip["d1"] = Without(@, {"w3"}), !.strip["d1"] = Without(@, {"w3"}),
                       !.uView["d1"] = "v0",
                       !.view["d1"] = IF Mutant = "hidden_close_keeps_old_view" THEN @ ELSE "v0"]

\* The OS can focus the desktop while FocusedMarker still targets B.
DisplayFocusInit ==
  LET t == Base("displayFocus", "prompt", {}, Homes("d1","d3","none"),
                <<"d1","d2">>, <<"d3">>, "d2", "d3")
  IN s = [commandTarget |-> "none"] @@ t

FocusDisplay(x) ==
  /\ s.world = "displayFocus" /\ ~s.calm /\ x # s.uDisp
  /\ LET t == [s EXCEPT !.uDisp = x, !.lead = x]
     IN s' = [t EXCEPT !.key = KeyFor(t),
                       !.commandTarget = IF x = "A" /\ Mutant = "empty_display_keeps_command_target"
                                         THEN @ ELSE KeyFor(t)]

\* macOS reactivates empty d2. w2 is outside its strips. Only the
\* visible float still has the key. Keep the expected owner independent
\* of the engine's tests of strip membership, frame and Space listing.
SpaceFocusInit ==
  \E old \in {"otherSpaceTile","otherSpaceFloat","otherDisplayFloat","visibleFloat"} :
    LET other == old = "otherDisplayFloat"
        t == Base("spaceFocus", "prompt", {}, Homes("d1","none","none"),
                  <<"d1","d2">>, IF other THEN <<"d3">> ELSE <<>>, "d2", IF other THEN "d3" ELSE "none")
        owner == IF old = "visibleFloat" THEN "w2" ELSE "none"
    IN s = [commandTarget |-> "w2", tiled |-> old = "otherSpaceTile",
            listed |-> old \in {"otherDisplayFloat","visibleFloat"}] @@
           [t EXCEPT !.phase["A"] = "move", !.key = owner, !.uFocus["d2"] = owner,
                     !.mon["w2"] = IF other THEN "B" ELSE "A"]

\* An input helper opens unordered and is still unordered at its focus
\* report. With multiple desktops the marker must stay where it was.
InvisibleHelper ==
  /\ s.world = "displayFocus" /\ ~s.calm /\ s.uDisp = "A"
  /\ s' = IF Mutant = "invisible_helper_takes_focus"
          THEN [s EXCEPT !.commandTarget = "helper"] ELSE s

\* Once detached, w1 is outside the tiled domain Open. Keep its actual
\* frame and check it independently even when both strips are empty.
ReleaseInit ==
  s = [kind |-> "tiled", marked |-> TRUE] @@ Base("release", "slow", {}, Homes("d1","none","none"),
                                 <<"d1","d2">>, <<>>, "d2", "none")

CloseLastExtra ==
  /\ s.world = "release" /\ ~s.calm /\ s.kind = "tiled" /\ s.uSlot["A"] = "d2"
  /\ CloseDesktop("d2")

Detach(kind) ==
  /\ s.world = "release" /\ ~s.calm /\ s.kind = "tiled" /\ s.uSlot["A"] = "d2"
  /\ s' = [s EXCEPT !.kind = kind,
                    !.uHome["w1"] = "none", !.home["w1"] = "none",
                    !.uStrip["d1"] = <<>>, !.strip["d1"] = <<>>,
                    !.uFocus["d1"] = "none", !.focus["d1"] = "none"]

ShowFormerStrip ==
  /\ s.world = "release" /\ ~s.calm /\ s.kind # "tiled" /\ Running(s)
  /\ SwitchTo("A", "d1")

StopWithMinimizedWindow ==
  /\ s.world = "release" /\ ~s.calm /\ s.kind = "minimized" /\ Running(s)
  /\ LET skip == ~s.marked \/ (Mutant = "minimized_exit_checks_selection" /\ s.active["A"] = "d1")
     IN s' = [s EXCEPT !.engine = "stopping", !.asked["w1"] = IF skip THEN "none" ELSE "loose"]

ReturnFloatingWindow ==
  /\ s.world = "release" /\ s.marked /\ s.kind = "floating" /\ Mutant # "float_loses_park"
  /\ s.at["w1"] \in Hidden /\ s.asked["w1"] = "none"
  /\ s' = [s EXCEPT !.asked["w1"] = "loose"]

\* Only a real frame near the intended place releases Parked. A detached
\* float has a new, loose target. A minimized window has no visible frame.
ObserveReturn ==
  /\ s.world = "release" /\ s.marked /\ Running(s)
  /\ IF s.kind = "floating" THEN s.at["w1"] = "loose"
     ELSE s.kind = "tiled" /\ s.active["A"] = "d1" /\ InPlace(s, "w1")
  /\ s' = [s EXCEPT !.marked = FALSE]

\* A hung app restores w1 from the Dock just as d2 takes the keyboard.
\* The Dock chooses w1 on d1 even when the engine fails to show it.
DockReturn ==
  /\ s.world = "release" /\ s.kind = "minimized" /\ Running(s) /\ ~s.calm
  /\ s.active["A"] = "d2"
  /\ LET restored == [s EXCEPT !.kind = "tiled",
                    !.uHome["w1"] = "d1", !.home["w1"] = "d1",
                    !.uStrip["d1"] = <<"w1">>, !.strip["d1"] = <<"w1">>,
                    !.uFocus["d1"] = "w1", !.focus["d1"] = "w1",
                    !.key = "w1"]
         user == UserGoes(restored, "A", "d1")
     IN s' = IF Mutant = "dock_return_during_hold" THEN user ELSE ShowDesktop(user, "A", "d1")

\* FocusHold::begin, accepts, release, end_unanswered_hold. Start just after
\* the command. Focus and placement complete independently. The known windows
\* are distinct tab groups. Finder can confirm an empty desktop.
FocusInit ==
  \E target \in {"none", "d2"} :
    LET b == Base("focus", "prompt", {}, Homes("d1", target, target), <<"d1","d2">>, <<>>, "d1", "none")
        t == ShowDesktop(UserGoes(b, "A", "d2"), "A", "d2")
    IN s = [hold |-> "waiting"] @@ [t EXCEPT !.key = KeyFor(t)]

ConfirmFocus ==
  /\ s.world = "focus" /\ ~s.calm
  /\ s.hold = "waiting" /\ s.key # "none" /\ s.at[s.key] \in OnScreen
  /\ s' = [s EXCEPT !.hold = "confirmed"]

\* Finder is frontmost and reports no focused window. CannotComplete
\* leaves the question pending. ExpireHold covers silence or timeout.
FinderAnswers ==
  /\ s.world = "focus" /\ ~s.calm /\ s.hold = "waiting" /\ s.key = "none"
  /\ s' = [s EXCEPT !.hold = "finder"]

ExpireHold ==
  /\ s.world = "focus" /\ ~s.calm
  /\ s.hold = "waiting" /\ s.phase["A"] = "idle"
  /\ s' = [s EXCEPT !.hold = "released"]

\* A real choice updates user intent even when apply_window_focus refuses
\* the report and ask_again restores the held focus. MouseDown releases it.
ChooseWindow(w, click) ==
  /\ s.world = "focus" /\ ~s.calm
  /\ w \in Open(s) /\ w # ExpectedKey(s)
  /\ Mutant # "hold_refuses_cmd_tab" \/ (s.phase["A"] = "idle" /\ s.key = "none")
  /\ (s.at[w] \in OnScreen /\ s.home[w] = s.active["A"]) \/ ~click
  /\ LET d == s.home[w]
         u == UserGoes([s EXCEPT !.uFocus[s.uHome[w]] = w], "A", s.uHome[w])
         refused == ~click /\ s.phase["A"] = "idle" /\ s.key = "none"
                    /\ ((s.hold = "waiting" /\ Mutant = "hold_refuses_cmd_tab")
                     \/ (s.hold = "finder" /\ Mutant = "finder_answer_ignored"))
         m == [u EXCEPT !.key = w, !.hold = "released", !.focus[d] = w]
     IN s' = IF refused THEN [u EXCEPT !.key = KeyFor(s)]
             ELSE IF s.active["A"] = d THEN m ELSE ShowDesktop(m, "A", d)

\* T4 permits an unsolicited focus before the last frame lands. A matching
\* earlier report may already have ended the hold (triggers.rs:573-584).
FocusAfterConfirmation ==
  /\ s.world = "focus" /\ ~s.calm
  /\ s.hold = "confirmed" /\ s.key = "w2" /\ s.phase["A"] = "move" /\ Busy(s, "A")
  /\ s.at["w3"] \in OnScreen
  /\ s' = IF Mutant = "confirmation_ends_hold"
          THEN [s EXCEPT !.key = "w3", !.focus["d2"] = "w3"]
          ELSE [s EXCEPT !.key = KeyFor(s)]

FocusStep ==
  \/ ConfirmFocus \/ FinderAnswers \/ ExpireHold \/ FocusAfterConfirmation
  \/ \E w \in Windows, click \in BOOLEAN : ChooseWindow(w, click)

\* Display B below A fills both bottom corners. park_beside chooses
\* a free side. A pending write can still leave the old frame visible.
ParkingInit ==
  LET b == Base("parking", "slow", {}, Homes("d1","d2","none"), <<"d1","d2">>, <<"d3">>, "d1", "d3")
      t == [b EXCEPT !.view["d1"] = "v1", !.uView["d1"] = "v1", !.at["w1"] = "v1", !.at["w2"] = "side"]
  IN s = [quick |-> [w \in Windows |-> 0], note |-> "v0", returned |-> FALSE] @@ t

\* Removal of SelectedVirtualMarker drops LatestSwipe even on an
\* activation without a keyboard command. A later cancel cannot revive it.
ParkSwipedStrip ==
  /\ s.world = "parking" /\ ~s.calm
  /\ s.active["A"] = "d1" /\ ~s.returned
  /\ LET t == ShowDesktop(UserGoes(s, "A", "d2"), "A", "d2")
     IN s' = [t EXCEPT !.note = IF Mutant = "cancel_replays_parked_note" THEN @ ELSE "none"]

CancelAfterReturn ==
  /\ s.world = "parking" /\ ~s.calm
  /\ s.active["A"] = "d1" /\ s.phase["A"] = "idle"
  /\ s.returned /\ s.at["w1"] = "v1" /\ s.key = "w1"
  /\ s' = IF s.note = "none" THEN s
          ELSE [s EXCEPT !.note = "none", !.view["d1"] = s.note, !.at["w1"] = s.note]

\* A foreign move can arrive without a report, after the three quick
\* answers have run out, or during a drag. The timer can still correct it.
Stray(w, notified) ==
  /\ s.world = "parking" /\ ~s.calm
  /\ s.asked[w] = "none" /\ s.at[w] = "side" /\ s.home[w] # s.active["A"]
  /\ LET t == [s EXCEPT !.at[w] = "loose"]
     IN s' = IF notified /\ s.quick[w] < 3 THEN [Ask(t, {w}) EXCEPT !.quick[w] = @ + 1] ELSE t

ReturnToSwipedStrip ==
  /\ s.world = "parking" /\ ~s.calm /\ s.active["A"] = "d2"
  /\ s' = [ShowDesktop(UserGoes(s, "A", "d1"), "A", "d1") EXCEPT !.returned = TRUE]

ParkingStep ==
  \/ ParkSwipedStrip \/ ReturnToSwipedStrip \/ CancelAfterReturn
  \/ \E w \in Windows, notified \in BOOLEAN : Stray(w, notified)

\* A missing side fallback and the real unwrap_or(frame) when both
\* sides are occupied have the same effect. Only the lower display
\* receives the window, so the two lateral obstructions need no strips.
LandOnLowerDisplay(w) ==
  /\ Mutant \in {"skip_side_parking", "surrounded_display"} /\ s.asked[w] = "side"
  /\ s' = [s EXCEPT !.asked[w] = "none", !.mon[w] = "B", !.at[w] = "loose"]

(***************************************************************************)
(* Stop/Quit and exit 78 go through systems/exit.rs. Swift inspects frames *)
(* after a crash or normal stop. One window on B suffices to distinguish  *)
(* an old, still pending park from a later return to its own display.     *)
(***************************************************************************)
\* The rival appears with w1 and w3 parked on B. w2 is visible on A.
\* Only this stop assumes the apps answer within one second. Each answer
\* arrives independently. The deadline replay leaves w1 unanswered.
RivalInit ==
  s = [ready |-> Mutant # "rival_during_startup"] @@ Base("rival", "slow", {}, Homes("d3","d1","d3"), <<"d1">>, <<"d3","d4">>, "d1", "d4")

BeginRival ==
  /\ s.world = "rival" /\ Running(s)
  /\ LET parked == {w \in Open(s) : PlannedPlace(s, w) = "off"}
     IN s' = IF ~s.ready \/ Mutant = "rival_skips_cleanup" THEN [s EXCEPT !.engine = "stopped"]
             ELSE AskAllBack(s, IF Mutant = "rival_moves_every_window" THEN Open(s) ELSE parked)

RivalDeadline ==
  /\ Mutant = "rival_runs_out_of_time" /\ s.world = "rival"
  /\ s.engine = "stopping" /\ s.asked["w1"] = "loose" /\ s.asked["w3"] = "none"
  /\ s' = [s EXCEPT !.engine = "stopped", !.asked["w1"] = "none"]

ExitInit ==
  LET b == Base("exit", "slow", {}, Homes("d3","d1","none"), <<"d1">>, <<"d3","d4">>, "d1", "d3")
  IN s = [path |-> "live", round |-> 0] @@ ShowDesktop(UserGoes([b EXCEPT !.uDisp = "B"], "B", "d4"), "B", "d4")

\* Keep the earlier killed-engine path with Swift recovery under the name
\* "interrupted".
\* BeginRival above models the approved stop without any Swift recovery.
BeginExit(path) ==
  /\ s.world = "exit" /\ ~s.calm
  /\ Running(s)
  /\ CASE Mutant = "clash_exhausts_retries" -> path = "clash"
       [] Mutant \in {"park_after_last_look", "rescue_runs_out_of_time", "rescue_misses_frame"} -> path = "crash"
       [] OTHER -> TRUE
  /\ Mutant \notin {"clash_exhausts_retries","rescue_runs_out_of_time","rescue_misses_frame"}
     \/ s.at["w1"] = "off"
  /\ LET rust == path \in {"stop", "clash"}
         windows == IF path = "clash" THEN {w \in Open(s) : PlannedPlace(s, w) = "off"} ELSE Open(s)
         t == IF rust THEN AskAllBack(s, windows)
              ELSE [s EXCEPT !.engine = "killed"]
     IN s' = [t EXCEPT !.path = path]

\* The engine checks after 60 ms, up to five times and within one second.
\* An unreadable frame is dropped immediately. Stop has Swift as a fallback.
EngineCheck ==
  /\ s.world = "exit"
  /\ s.engine = "stopping" /\ s.path \in {"stop","clash"}
  /\ \A w \in Open(s) : s.asked[w] = "none"
  /\ LET pending == {w \in Open(s) : s.at[w] \notin OnScreen}
         exhausted == s.round = 5
     IN s' = IF s.path = "stop" /\ (pending = {} \/ exhausted)
             THEN [s EXCEPT !.engine = "killed", !.round = 0]
             ELSE IF pending = {} \/ (exhausted /\ Mutant = "clash_exhausts_retries")
             THEN [s EXCEPT !.engine = "stopped"]
             ELSE [AskAllBack(s, pending) EXCEPT !.round = IF exhausted THEN @ ELSE @ + 1]

\* WindowRestorer.recover -> WindowRecovery.rescue. A look sees a frame,
\* not the dead writer's queue. The second clean observation can be the last.
SwiftLook(readable) ==
  /\ s.world = "exit" /\ (readable \/ ~s.calm)
  /\ s.engine = "killed"
  /\ Mutant # "rescue_runs_out_of_time" \/ (s.asked["w1"] = "none" /\ readable /\ s.round <= 10)
  /\ Mutant # "park_after_last_look" \/ readable
  /\ LET missing == ~readable /\ Mutant = "rescue_misses_frame"
         visible == s.at["w1"] \in OnScreen
         done == ((readable /\ visible) \/ missing) /\ s.round > 0
         limit == IF Mutant = "rescue_runs_out_of_time" THEN 11 ELSE 10
         sure == s.asked["w1"] = "none" \/ Mutant = "park_after_last_look"
     IN s' = IF done /\ sure
             THEN [s EXCEPT !.engine = "stopped"]
             ELSE [s EXCEPT !.round = IF @ < limit THEN @ + 1 ELSE @,
                            !.asked["w1"] = IF readable /\ ~visible THEN "loose" ELSE @]

\* wait() checks the deadline after the last move attempt, even on refusal.
PatienceEnds ==
  /\ Mutant = "rescue_runs_out_of_time" /\ s.world = "exit"
  /\ s.engine = "killed" /\ s.round = 11 /\ s.asked["w1"] = "none"
  /\ s' = [s EXCEPT !.engine = "stopped"]

RefuseMove(w) ==
  /\ ~s.calm
  /\ s.world = "parking" \/ (s.world = "release" /\ Running(s)) \/ (s.world = "exit" /\ w = "w1" /\ s.asked[w] = "loose")
  /\ AppRefuses(w)

SingleDisplaysInit ==
  \E b \in {
    \* Both displays have one desktop and windows; B has two windows with w3 focused.
    [Base("singleDisplays", "prompt", {}, Homes("d1", "d3", "d3"), <<"d1">>, <<"d3">>, "d1", "d3")
      EXCEPT !.uFocus["d3"] = "w3", !.focus["d3"] = "w3"],
    \* One desktop on each display, with one of them empty.
    Base("singleDisplays", "prompt", {}, Homes("none", "none", "d3"), <<"d1">>, <<"d3">>, "d1", "d3"),
    Base("singleDisplays", "prompt", {}, Homes("d1", "none", "none"), <<"d1">>, <<"d3">>, "d1", "d3"),
    \* Mixed: one display has two desktops and the other has one (both directions).
    Base("singleDisplays", "prompt", {}, Homes("d1", "none", "d3"), <<"d1", "d2">>, <<"d3">>, "d1", "d3"),
    Base("singleDisplays", "prompt", {}, Homes("d1", "none", "d3"), <<"d1">>, <<"d3", "d4">>, "d1", "d3")
  } :
    s = [osMerge |-> "merged", returned |-> "none",
         savedSingle |-> [x \in Displays |-> [strip |-> <<>>, focus |-> "none"]]] @@ b

SingleUnplug(gone, merge) ==
  /\ s.world = "singleDisplays" /\ ~s.calm /\ s.plugged = Displays /\ s.returned = "none"
  /\ merge \in (IF ~SingleDesktopEach(s) THEN {"merged"}
                ELSE IF Mutant = "mac_keeps_both_spaces" THEN {"kept"}
                ELSE IF s.uStrip[FirstDesktop(s.uBar["A"])] = <<>> \/ s.uStrip[FirstDesktop(s.uBar["B"])] = <<>>
                     THEN {"merged", "kept"}
                     ELSE {"merged"})
  /\ LET stay == Other(gone)
         dStay == FirstDesktop(s.uBar[stay])
         dGone == FirstDesktop(s.uBar[gone])
         moved == {w \in Open(s) : s.mon[w] = gone}
         t0 == [s EXCEPT !.plugged = {stay}, !.uDisp = stay, !.osMerge = merge,
                         !.mon = [w \in Windows |-> stay], !.pushed = moved,
                         !.savedSingle[gone] = [strip |-> s.strip[dGone], focus |-> s.focus[dGone]]]
     IN IF SingleDesktopEach(s) THEN
          IF merge = "merged" THEN
            IF Mutant = "single_unplug_keeps_desktop_2" THEN
              LET f == Fold([t0 EXCEPT !.at = [w \in Windows |-> IF w \in moved THEN "loose" ELSE s.at[w]]], gone)
              IN s' = [Ask(f, Windows) EXCEPT !.phase = [x \in Displays |-> IF x = stay THEN "move" ELSE "idle"]]
            ELSE
              LET joinedFocus == IF t0.focus[dStay] = "none" THEN t0.focus[dGone] ELSE t0.focus[dStay]
                  m == [t0 EXCEPT !.at = [w \in Windows |-> IF w \in moved THEN "loose" ELSE s.at[w]],
                                  !.bar = [x \in Displays |-> IF x = stay THEN <<dStay>> ELSE <<>>],
                                  !.active = [x \in Displays |-> IF x = stay THEN dStay ELSE "none"],
                                  !.home = [w \in Windows |-> IF s.home[w] = dGone THEN dStay ELSE s.home[w]],
                                  !.strip = [s.strip EXCEPT ![dStay] = s.strip[dStay] \o s.strip[dGone], ![dGone] = <<>>],
                                  !.focus = [s.focus EXCEPT ![dStay] = joinedFocus, ![dGone] = "none"],
                                  !.lead = stay]
              IN s' = [Ask(m, Windows) EXCEPT !.phase = [x \in Displays |-> IF x = stay THEN "move" ELSE "idle"]]
          ELSE \* merge = "kept" (software display-off; never seen on a cable unplug)
            IF s.uStrip[dStay] = <<>> /\ s.uStrip[dGone] # <<>> THEN
              LET u0 == UserGoes(t0, stay, dGone)
              IN IF Mutant = "empty_space_stays_in_view" THEN
                   s' = [u0 EXCEPT !.at = [w \in Windows |-> IF w \in moved THEN "off" ELSE s.at[w]],
                                   !.bar = [x \in Displays |-> IF x = stay THEN <<dStay>> ELSE <<>>],
                                   !.active = [x \in Displays |-> IF x = stay THEN dStay ELSE "none"],
                                   !.lead = stay, !.key = "none"]
                 ELSE
                   LET m == [u0 EXCEPT !.at = [w \in Windows |-> IF w \in moved THEN "loose" ELSE s.at[w]],
                                       !.bar = [x \in Displays |-> IF x = stay THEN <<dGone>> ELSE <<>>],
                                       !.active = [x \in Displays |-> IF x = stay THEN dGone ELSE "none"],
                                       !.lead = stay]
                   IN s' = [Ask(m, Windows) EXCEPT !.phase = [x \in Displays |-> IF x = stay THEN "move" ELSE "idle"]]
            ELSE
              LET m == [t0 EXCEPT !.at = [w \in Windows |-> IF w \in moved THEN "off" ELSE s.at[w]],
                                  !.bar = [x \in Displays |-> IF x = stay THEN <<dStay>> ELSE <<>>],
                                  !.active = [x \in Displays |-> IF x = stay THEN dStay ELSE "none"],
                                  !.lead = stay]
              IN s' = [m EXCEPT !.key = KeyFor(m)]
        ELSE \* One display has 2+ desktops: fold normally unless mutant joins.
          LET t1 == [t0 EXCEPT !.at = [w \in Windows |-> IF w \in moved THEN "loose" ELSE s.at[w]]]
          IN IF Mutant = "several_unplug_joins" THEN
               LET m == [t1 EXCEPT !.bar = [x \in Displays |-> IF x = stay THEN s.bar[stay] ELSE <<>>],
                                   !.active = [x \in Displays |-> IF x = stay THEN s.active[stay] ELSE "none"],
                                   !.home = [w \in Windows |-> IF s.home[w] \in Range(s.bar[gone]) THEN s.active[stay] ELSE s.home[w]],
                                   !.strip = Rejoin(s.strip, dGone, s.active[stay], Windows, FALSE),
                                   !.lead = stay]
               IN s' = [Ask(m, Windows) EXCEPT !.phase = [x \in Displays |-> IF x = stay THEN "move" ELSE "idle"]]
             ELSE
               LET f == Fold(t1, gone)
               IN s' = [Ask(f, Windows) EXCEPT !.phase = [x \in Displays |-> IF x = stay THEN "move" ELSE "idle"]]

\* While the gone display is away under SingleJoined, the user can close or move one of its windows;
\* on replug it stays as the user left it.
SingleCloseWhileAway ==
  /\ s.world = "singleDisplays" /\ ~s.calm /\ SingleJoined(s) /\ IsSettled(s, StayingDisplay(s))
  /\ LET stay == StayingDisplay(s)
         gone == Other(stay)
         dStay == FirstDesktop(s.uBar[stay])
         dGone == FirstDesktop(s.uBar[gone])
     IN /\ "w2" \in Open(s) /\ s.uHome["w2"] = dGone
        /\ LET u0 == UserLoses(s, dGone, "w2")
               u1 == [u0 EXCEPT !.uHome["w2"] = "none", !.uStrip[dGone] = Without(@, {"w2"})]
               m0 == MiriLoses(u1, dStay, "w2")
               newSavedStrip == Without(s.savedSingle[gone].strip, {"w2"})
               newSavedFocus == IF s.savedSingle[gone].focus = "w2"
                                THEN Neighbour(s.savedSingle[gone].strip, {"w2"}, "w2")
                                ELSE s.savedSingle[gone].focus
               m1 == [m0 EXCEPT !.home["w2"] = "none", !.strip[dStay] = Without(@, {"w2"}),
                                !.savedSingle[gone] = [strip |-> newSavedStrip, focus |-> newSavedFocus]]
           IN s' = [m1 EXCEPT !.key = KeyFor(m1)]

SingleMoveWhileAway ==
  /\ s.world = "singleDisplays" /\ ~s.calm /\ SingleJoined(s) /\ IsSettled(s, StayingDisplay(s))
  /\ LET stay == StayingDisplay(s)
         gone == Other(stay)
         dStay == FirstDesktop(s.uBar[stay])
         dGone == FirstDesktop(s.uBar[gone])
     IN /\ "w2" \in Open(s) /\ s.uHome["w2"] = dGone /\ s.uStrip[dStay] # <<>>
        /\ LET u0 == UserLoses(s, dGone, "w2")
               u1 == [u0 EXCEPT !.uHome["w2"] = dStay,
                                !.uStrip = Rejoin(@, dGone, dStay, {"w2"}, FALSE)]
               newSavedStrip == Without(s.savedSingle[gone].strip, {"w2"})
               newSavedFocus == IF s.savedSingle[gone].focus = "w2"
                                THEN Neighbour(s.savedSingle[gone].strip, {"w2"}, "w2")
                                ELSE s.savedSingle[gone].focus
           IN s' = [u1 EXCEPT !.savedSingle[gone] = [strip |-> newSavedStrip, focus |-> newSavedFocus]]

SingleReplug ==
  /\ s.world = "singleDisplays" /\ ~s.calm /\ Cardinality(s.plugged) = 1
  /\ LET stay == StayingDisplay(s)
         back == Other(stay)
         dStay == FirstDesktop(s.uBar[stay])
         dBack == FirstDesktop(s.uBar[back])
     IN /\ IsSettled(s, stay)
        /\ LET t0 == [s EXCEPT !.plugged = Displays, !.returned = back, !.osMerge = "merged"]
           IN IF SingleDesktopEach(s) THEN
                LET rem == s.savedSingle[back].strip
                    remSet == Range(rem)
                    stayStrip == Without(s.strip[dStay], remSet)
                    stayFocus == IF s.focus[dStay] \in remSet THEN FirstOf(stayStrip, {}) ELSE s.focus[dStay]
                    u0 == UserGoes(UserGoes(t0, stay, dStay), back, dBack)
                    m == [u0 EXCEPT !.bar = [x \in Displays |-> IF x = stay THEN <<dStay>> ELSE <<dBack>>],
                                    !.active = [x \in Displays |-> IF x = stay THEN dStay ELSE dBack],
                                    !.home = [w \in Windows |-> IF w \in remSet THEN dBack ELSE s.home[w]],
                                    !.strip = [s.strip EXCEPT ![dStay] = stayStrip, ![dBack] = rem],
                                    !.focus = [s.focus EXCEPT ![dStay] = stayFocus, ![dBack] = s.savedSingle[back].focus],
                                    !.savedSingle[back] = [strip |-> <<>>, focus |-> "none"]]
                IN s' = [Ask(m, Windows) EXCEPT !.phase = [x \in Displays |-> "move"]]
              ELSE
                LET b == Unfold(UserUnfolds(t0), back)
                IN s' = [Ask(b, Windows) EXCEPT !.phase = [x \in Displays |-> "move"]]

\* Focus the other display after a merge and replug. Both columns fit.
\* The new Space has no last_managed. The saved choice represents global
\* recency here. In the old width-only fallback the first column was wider.
FocusAfterReplug ==
  /\ s.world = "singleDisplays" /\ ~s.calm /\ s.returned = Other(s.uDisp) /\ SingleDesktopEach(s)
  /\ \A x \in Displays : IsSettled(s, x)
  /\ LET x == Other(s.uDisp)
         d == s.active[x]
         choice == IF Mutant = "replug_prefers_width_to_recency"
                   THEN FirstOf(s.strip[d], {}) ELSE s.focus[d]
     IN s' = [s EXCEPT !.uDisp = x, !.lead = x, !.key = choice]

SingleDisplayStep ==
  \/ \E gone \in Displays, merge \in {"merged", "kept"} : SingleUnplug(gone, merge)
  \/ SingleCloseWhileAway
  \/ SingleMoveWhileAway
  \/ SingleReplug
  \/ FocusAfterReplug

\* Display B has a full-screen window w2 from d3. B unplugs, replugs showing w2
\* (with or without the keyboard), and the user then leaves w2 by swiping to
\* desktops or exiting full screen.
DeferredInit ==
  LET b == Base("deferred", "prompt", {"w2"}, Homes("d1", "d3", "d3"),
                <<"d1", "d2">>, <<"d3", "w2", "d4">>, "d1", "d3")
  IN s = [uReturned |-> FALSE, repluggedFS |-> FALSE] @@
         [b EXCEPT !.space = [x \in Displays |-> "desk"],
                   !.uSlot = [x \in Displays |-> IF x = "A" THEN "d1" ELSE "d3"],
                   !.uDesk = [x \in Displays |-> IF x = "A" THEN "d1" ELSE "d3"],
                   !.key = "w1",
                   !.mon["w2"] = "B"]

DeferredUnplugB ==
  /\ s.world = "deferred" /\ ~s.calm /\ s.plugged = Displays /\ ~s.repluggedFS
  /\ LET t == [s EXCEPT !.plugged = {"A"}, !.uDisp = "A",
                        !.at["w3"] = "loose", !.mon["w3"] = "A", !.mon["w2"] = "A",
                        !.pushed = {"w3"}]
         f == Fold(t, "B")
     IN s' = [Ask(f, Windows) EXCEPT !.phase = [x \in Displays |-> IF x = "A" THEN "move" ELSE "idle"]]

DeferredReplugBInFS(getsKey) ==
  /\ s.world = "deferred" /\ ~s.calm /\ s.plugged = {"A"} /\ ~s.repluggedFS /\ IsSettled(s, "A")
  /\ s' = [s EXCEPT !.plugged = Displays, !.repluggedFS = TRUE, !.uReturned = FALSE,
                    !.space["B"] = "w2", !.mon["w2"] = "B",
                    !.uSlot["B"] = "w2", !.uDesk["B"] = "d3",
                    !.uDisp = IF getsKey THEN "B" ELSE "A",
                    !.lead = IF getsKey THEN "B" ELSE "A",
                    !.key = IF getsKey THEN "w2" ELSE "w1",
                    !.bar["A"] = <<"d1", "d2", "d3", "d4">>,
                    !.bar["B"] = <<"w2">>,
                    !.away["B"] = [bar |-> <<"d3", "d4">>, active |-> "d3"]]

DeferredLeaveFS ==
  /\ s.world = "deferred" /\ ~s.calm /\ s.repluggedFS /\ ~s.uReturned /\ s.space["B"] = "w2"
  /\ Mutant # "deferred_exit_space_destroyed_first"
  /\ LET u == UserGoes([s EXCEPT !.uReturned = TRUE, !.space["B"] = "desk"], "B", "d3")
     IN IF Mutant = "deferred_return_never_happens" THEN s' = u
        ELSE LET m == [u EXCEPT !.bar["A"] = <<"d1", "d2">>,
                                !.bar["B"] = <<"d3", "w2", "d4">>,
                                !.active["B"] = "d3",
                                !.away["B"] = NoAway]
             IN s' = [Ask(m, Windows) EXCEPT !.phase["B"] = "move"]

\* Rare known limit from review-2c-1/delta.rs: SpaceDestroyed arrives before SpaceChanged
\* while B's desktops are still deferred on A, so restore_exited_fullscreen activates d3 on A.
DeferredExitFS ==
  /\ s.world = "deferred" /\ ~s.calm /\ s.repluggedFS /\ ~s.uReturned /\ s.space["B"] = "w2"
  /\ LET u0 == [s EXCEPT !.uReturned = TRUE, !.fs = {}, !.space["B"] = "desk",
                         !.at["w2"] = "loose", !.mon["w2"] = "B",
                         !.uBar["B"] = <<"d3", "d4">>, !.uFocus["d3"] = "w2"]
         u == UserGoes(u0, "B", "d3")
     IN IF Mutant = "deferred_exit_space_destroyed_first" THEN
          s' = [u EXCEPT !.bar["B"] = <<>>, !.active["A"] = "d3", !.focus["d3"] = "w2"]
        ELSE IF Mutant = "deferred_return_never_happens" THEN
          s' = [u EXCEPT !.bar["B"] = <<>>, !.focus["d3"] = "w2"]
        ELSE LET m == [u EXCEPT !.bar["A"] = <<"d1", "d2">>,
                                !.bar["B"] = <<"d3", "d4">>,
                                !.active["B"] = "d3",
                                !.focus["d3"] = "w2",
                                !.away["B"] = NoAway]
             IN s' = [Ask(m, Windows) EXCEPT !.phase["B"] = "move"]

DeferredStep ==
  \/ DeferredUnplugB
  \/ \E getsKey \in BOOLEAN : DeferredReplugBInFS(getsKey)
  \/ DeferredLeaveFS
  \/ DeferredExitFS

ClamshellInit ==
  s = [Base("clamshell", "prompt", {}, Homes("d1", "none", "d3"),
            <<"d1", "d2">>, <<"d3", "d4">>, "d1", "d3") EXCEPT !.budget = 4]

ClamshellStep ==
  /\ s.world = "clamshell" /\ ~s.calm
  /\ \/ \E x \in Displays : Unplug(x)
     \/ \E x \in Displays : Replug(x)
     \/ \E x \in Displays : SwapDisplays(x)
     \/ ClamshellStop
     \/ Start

\* Start with display B away where A has two desktops and B has one desktop whose
\* app opens late, then B replugs (in either order with the late app).
\* Mutant `one_desktop_display_loses_its_home` models `restore/desktops.rs:256`
\* checking per-Space `numbers.len() > 1` instead of session-wide `has_several()`.
LateAwayLayout ==
  Layout(Base("lateAway", "prompt", {}, Homes("d1", "none", "d3"),
              <<"d1", "d2">>, <<"d3">>, "d1", "d3"))

LateAwayInit ==
  LET b == Base("lateAway", "prompt", {}, Homes("d1", "none", "none"),
              <<"d1", "d2">>, <<"d3">>, "d1", "d3")
  IN s = [lateOpen |-> FALSE] @@
         [b EXCEPT !.engine = "stopped",
                   !.plugged = {"A"},
                   !.uDisp = "A",
                   !.disk = LateAwayLayout,
                   !.at = [w \in Windows |-> IF w = "w1" THEN "loose" ELSE "off"],
                   !.mon = [w \in Windows |-> "A"],
                   !.bar = [x \in Displays |-> IF x = "A" THEN <<"d1", "d2">> ELSE <<>>],
                   !.active = [x \in Displays |-> IF x = "A" THEN "d1" ELSE "none"]]

LateAwayStart ==
  /\ s.world = "lateAway" /\ s.engine = "stopped" /\ ~s.calm
  /\ LET lost == Mutant = "one_desktop_display_loses_its_home"
         m == [s EXCEPT !.engine = "running",
                        !.bar["A"] = IF lost THEN <<"d1", "d2">> ELSE <<"d1", "d2", "d3">>,
                        !.bar["B"] = <<>>,
                        !.active = [x \in Displays |-> IF x = "A" THEN "d1" ELSE "none"],
                        !.away["B"] = IF lost THEN NoAway ELSE [bar |-> <<"d3">>, active |-> "d3"],
                        !.lead = "A"]
     IN s' = [Ask(m, Windows) EXCEPT !.phase = [x \in Displays |-> IF x = "A" THEN "move" ELSE "idle"]]

LateAppOpens ==
  /\ s.world = "lateAway" /\ Running(s) /\ ~s.calm /\ ~s.lateOpen
  /\ \A x \in s.plugged : IsSettled(s, x)
  /\ LET lost == Mutant = "one_desktop_display_loses_its_home"
         u == [s EXCEPT !.lateOpen = TRUE,
                        !.uHome["w3"] = "d3", !.uStrip["d3"] = <<"w3">>, !.uFocus["d3"] = "w3"]
         \* In `one_desktop_display_loses_its_home`, pass 2 creates d3 on A with no folded home for B.
         barA == IF lost /\ "d3" \notin Range(s.bar["A"]) /\ "d3" \notin Range(s.bar["B"])
                 THEN Append(s.bar["A"], "d3") ELSE s.bar["A"]
         on == IF "d3" \in Range(s.bar["B"]) THEN "B" ELSE "A"
         m == [u EXCEPT !.bar["A"] = barA,
                        !.home["w3"] = "d3", !.strip["d3"] = <<"w3">>, !.focus["d3"] = "w3",
                        !.at["w3"] = "loose", !.mon["w3"] = on,
                        !.pushed = IF "B" \notin s.plugged THEN {"w3"} ELSE {}]
     IN s' = [Ask(m, {"w3"}) EXCEPT !.phase[on] = "move"]

LateAwayReplug ==
  /\ s.world = "lateAway" /\ Running(s) /\ ~s.calm /\ s.plugged = {"A"} /\ IsSettled(s, "A")
  /\ LET t0 == [s EXCEPT !.plugged = Displays]
         b == IF s.away["B"].bar = <<>> THEN t0 ELSE Unfold(UserUnfolds(t0), "B")
     IN s' = [Ask(b, Windows) EXCEPT !.phase = [x \in Displays |-> "move"]]

\* A clean quit in the startup grace period, before the missing app opens.
\* Only w1 is running, on screen on A. No cleanup writes are outstanding.
QuitDuringRestore ==
  /\ s.world = "lateAway" /\ Running(s) /\ ~s.calm /\ ~s.lateOpen
  /\ s.plugged = {"A"} /\ IsSettled(s, "A")
  /\ s' = [s EXCEPT !.engine = "stopped",
                    !.disk = IF Mutant = "quit_saves_partial_restore" THEN Layout(s) ELSE @]

LateAwayStep ==
  \/ LateAwayStart
  \/ QuitDuringRestore
  \/ LateAppOpens
  \/ LateAwayReplug

\* Explore all worlds together in the reference and every original mutant.
\* Replay each new fault only where its source branch runs.
Init ==
  CASE Mutant \in {"single_unplug_keeps_desktop_2", "several_unplug_joins",
                   "empty_space_stays_in_view", "mac_keeps_both_spaces",
                   "replug_prefers_width_to_recency"} -> SingleDisplaysInit
    [] Mutant \in {"one_desktop_display_loses_its_home", "quit_saves_partial_restore"} -> LateAwayInit
    [] Mutant \in {"returning_display_keeps_folded_desktops", "start_skips_placing_rows"} -> ClamshellInit
    [] Mutant \in {"deferred_return_never_happens", "deferred_exit_space_destroyed_first"} -> DeferredInit
    [] Mutant \in {"follow_saves_centre", "empty_heir_resets_view"} -> CommandInit
    [] Mutant \in {"incoming_focus_overwrites_source","missed_departure"} -> ExternalInit
    [] Mutant = "return_loses_keyboard" -> NativeInit
    [] Mutant = "late_video_takes_keyboard" -> VisitInit
    [] Mutant = "closed_video_leaves_gap" -> PositionsInit
    [] Mutant \in {"transient_display_takes_keyboard","arrival_steals_keyboard","retry_after_display_choice"} -> SpaceWaitInit
    [] Mutant \in {"same_display_keeps_other_space_target","float_ignores_space",
                   "float_ignores_display","empty_strip_drops_visible_float"} -> SpaceFocusInit
    [] Mutant = "hidden_close_keeps_old_view" -> DepartureInit
    [] Mutant \in {"empty_display_keeps_command_target","invisible_helper_takes_focus"} -> DisplayFocusInit
    [] Mutant \in {"close_stops_retry", "float_loses_park", "minimized_exit_checks_selection",
                   "forget_park_on_request", "dock_return_during_hold"} -> ReleaseInit
    [] Mutant \in {"hold_refuses_cmd_tab", "finder_answer_ignored", "confirmation_ends_hold"} -> FocusInit
    [] Mutant \in {"query_includes_parked", "cancel_replays_parked_note", "skip_side_parking", "surrounded_display"} -> ParkingInit
    [] Mutant \in {"rival_runs_out_of_time", "rival_moves_every_window", "rival_skips_cleanup", "rival_during_startup"} -> RivalInit
    [] Mutant \in {"park_after_last_look", "rescue_runs_out_of_time", "rescue_misses_frame",
                   "clash_exhausts_retries"} -> ExitInit
    [] OTHER -> PlanInit \/ SingleDisplaysInit \/ DeferredInit \/ ClamshellInit \/ LateAwayInit
                \/ CommandInit \/ FocusInit \/ ParkingInit \/ ExitInit \/ RivalInit
                \/ ExternalInit \/ DepartureInit \/ DisplayFocusInit \/ SpaceFocusInit \/ ReleaseInit \/ NativeInit
                \/ VisitInit \/ PositionsInit \/ SpaceWaitInit

Work ==
  \/ Progress
  \/ \E w \in Windows : LandOnLowerDisplay(w)
  \/ ReturnFloatingWindow
  \/ ObserveReturn
  \/ EngineCheck
  \/ RivalDeadline
  \/ PatienceEnds
  \/ SwiftLook(TRUE)

Next ==
  \/ Outside
  \/ AllGoesCalm
  \/ Work
  \/ SingleDisplayStep
  \/ DeferredStep
  \/ ClamshellStep
  \/ LateAwayStep
  \/ BeginRival
  \/ NativeStep
  \/ FollowOrClose
  \/ ExternalFocusFirst
  \/ LostWindow
  \/ InvisibleHelper
  \/ DockReturn
  \/ (s.world = "native" /\ ~s.calm /\ ExitFullScreen("w2"))
  \/ CloseHiddenWindow
  \/ \E x \in Displays : FocusDisplay(x)
  \/ CloseLastExtra
  \/ \E kind \in {"floating","minimized"} : Detach(kind)
  \/ ShowFormerStrip
  \/ StopWithMinimizedWindow
  \/ ReturnToSource
  \/ FocusStep
  \/ ParkingStep
  \/ \E path \in {"stop","clash","crash","interrupted"} : BeginExit(path)
  \/ \E w \in Windows : RefuseMove(w)
  \/ SwiftLook(FALSE)

Spec == Init /\ [][Next]_vars /\ WF_vars(s.calm /\ Work)

(***************************************************************************)
(* Rules                                                                   *)
(***************************************************************************)

\* A display is settled when Miri has no unfinished work on it.
Settled(x) ==
  /\ Running(s) /\ x \in s.plugged
  /\ s.phase[x] = "idle" /\ s.goal[x] = "none" /\ ~Busy(s, x)

\* The desktop windows that the user can see on display x.
Seen(x) ==
  IF s.space[x] # "desk" \/ s.cover[x] THEN {}
  ELSE {w \in Open(s) \ s.fs : s.mon[w] = x /\ s.at[w] \in OnScreen}

\* QueryStateParams and build_query_window_state mask unselected strips
\* even before the park lands. Seen is physical and never reads this mask.
OnScreenQueryExcludesHidden ==
  (Running(s) /\ s.world = "parking") =>
    \A w \in Open(s) :
      (s.at[w] \in OnScreen /\ (Mutant = "query_includes_parked" \/ s.home[w] = s.active["A"]))
        => s.uHome[w] = s.uDesk["A"]

\* D5, D11: nothing of a hidden desktop shows.
\* This holds at every moment, except while an ordinary switch is still moving windows.
NoHiddenWindowShows ==
  (Running(s) /\ s.apps = "prompt") =>
    \A x \in s.plugged : ~Moving(s, x) =>
      \A w \in Seen(x) : ExpectedHome(s, w) = s.uDesk[x]

\* D1, D9: the current desktop shows all its windows, at the scroll position the user left.
TheDesktopIsAsYouLeftIt ==
  s.apps = "prompt" => \A x \in Displays : (Settled(x) /\ s.uSlot[x] \in Desktops) =>
    \A w \in Open(s) \ s.fs : ExpectedHome(s, w) = s.uSlot[x] =>
      s.at[w] = s.uView[s.uSlot[x]] /\ s.mon[w] = x

\* D1, D3, D5: the keyboard is on the column the user left there, on the full-screen window
\* the user went to, or on nothing when the desktop is empty. Never on a hidden window.
\* When the focused column left the desktop, it is on the neighbour on the left, or else on the right.
KeyboardIsWhereTheUserIs ==
  (Running(s) /\ \A x \in s.plugged : Settled(x)) => s.key = ExpectedKey(s)

\* Check the saved choice even before the return. An incoming focus in
\* the same Space must not change the source desktop's next focus.
EachDesktopKeepsItsFocus ==
  s.world \in {"external","commands","departure"} =>
    \A d \in Range(s.uBar["A"]) : s.focus[d] = s.uFocus[d]

\* The flag has a real consumer even if the last hidden strip is gone.
\* Losing it while the window is still in the corner prevents a retry.
ParkedUntilSeen ==
  (s.world = "release" /\ Running(s) /\ s.at["w1"] \in Hidden) => s.marked

CommandsFollowTheKeyboard ==
  /\ s.world = "displayFocus" => s.commandTarget = ExpectedKey(s)
  /\ (s.world = "spaceFocus" /\ Settled("A")) => s.commandTarget = ExpectedKey(s)

\* D1, D3, D13, D15: each display shows the slot that the user last went to on that display.
EachDisplayShowsItsSlot ==
  \A x \in Displays : Settled(x) => Slot(s, x) = s.uSlot[x]

\* D3, D7, D12, D15: the bar is one list that the user orders, with one slot for each desktop and for each
\* full-screen window. That slot opens directly right of its desktop, and one that Miri has never seen
\* opens right of the first desktop. After that it moves only when the user drags it, also over a restart.
FullScreenSlotsStayWhereYouPutThem ==
  Running(s) =>
    /\ UNION {{e \in Range(s.bar[x]) : e \in Windows} : x \in Displays} = s.fs
    /\ \A x \in Displays : s.bar[x] = ExpectedBar(s, x)

\* D12, D15: a desktop exists until the user closes it, also when it is empty,
\* and also in the bar of the other display while its own is gone.
DesktopsStayUntilClosed ==
  Running(s) => \A x \in Displays : Range(DesktopsOf(s.bar[x])) = Range(DesktopsOf(ExpectedBar(s, x)))

\* D7, D15: the desktops are in the order the user gave them.
\* While a display is gone, its desktops come after those of the other display.
DesktopsKeepTheUsersOrder ==
  Running(s) => \A x \in Displays :
    LET kept == SelectSeq(ExpectedBar(s, x), LAMBDA d : d \in Desktops \cap Range(s.bar[x]))
    IN SelectSeq(s.bar[x], LAMBDA e : e \in Range(kept)) = kept

\* D7, D9, D15: every window is on the desktop the user put it on, and the user can reach that desktop.
\* The windows of a closed desktop are at the end of the strip on its left, or on its right for the first.
\* A window that the user sent is at the right end of the strip it went to.
\* A window that left full screen is on the desktop it came from, wherever its slot was.
EveryWindowIsOnItsDesktop ==
  Running(s) =>
    /\ \A w \in Open(s) :
         /\ s.home[w] = ExpectedHome(s, w)
         /\ \E x \in s.plugged : s.home[w] \in Range(s.bar[x])
    /\ s.strip = ExpectedStrip(s)

\* Check even a request to move w2, before the app can answer it.
RivalMovesOnlyParked ==
  s.world = "rival" => (s.asked["w2"] = "none" /\ s.at["w2"] = "v0" /\ s.mon["w2"] = "A")

\* D15: once Miri has stopped, for any reason, every window is on screen on its display.
StoppedMeansEverythingIsBack ==
  s.engine = "stopped" =>
    /\ \A w \in Open(s) \ s.fs : s.at[w] \in OnScreen
    /\ \A w \in Open(s) \ s.fs : s.mon[w] \in s.plugged
    /\ \A w \in Open(s) \ (s.fs \cup s.pushed) : s.mon[w] = "B" <=> s.uHome[w] \in Range(s.uBar["B"])
    /\ \A x \in Displays : ~s.cover[x]
    /\ s.world = "release" => s.at["w1"] \in OnScreen /\ s.mon["w1"] = "A"

\* The rules below say what must become true, and stay true, once the user, the apps,
\* and macOS stop doing things on their own. That can happen in any state.
\* `calm` never becomes false again, so <>[](s.calm => P) says: if they stop, P becomes and stays true.

\* D5, D11, D15: also with slow apps and refused writes, the display ends up uncovered,
\* on the right slot, with the right windows, and nothing of a hidden desktop.
TheScreenIsRight ==
  Running(s) => \A x \in s.plugged :
    /\ Settled(x) /\ ~s.cover[x] /\ Slot(s, x) = s.uSlot[x]
    /\ \A w \in Seen(x) : ExpectedHome(s, w) = s.uDesk[x]
    /\ s.uSlot[x] \in Desktops => \A w \in Open(s) \ s.fs : ExpectedHome(s, w) = s.uSlot[x] =>
         w \in Seen(x) /\ s.at[w] = s.uView[s.uSlot[x]]
TheScreenBecomesRight == <>[](s.calm => TheScreenIsRight)

\* A float by ID removes the window from the strip. Its frame still
\* has to return to its display after the apps start answering again.
FloatingWindowComesBack ==
  <>[]((s.calm /\ s.world = "release" /\ s.kind = "floating") =>
         s.at["w1"] \in OnScreen /\ s.mon["w1"] = "A")

\* D15: after a crash or a stop, the rescue always finishes.
EveryWindowComesBack == <>[](s.calm => s.engine \in {"running", "stopped"})

\* D5, D16: a hidden window that macOS holds a little higher is still hidden.
\* Miri leaves it alone, and does not write to it again and again.
HiddenWindowsAreLeftAlone == <>[](s.calm => \A w \in Open(s) : s.asked[w] = "none")

\* D15: quitting while the startup layout is incomplete preserves the last good file.
StartupQuitKeepsSavedLayout ==
  (s.world = "lateAway" /\ s.engine = "stopped") => s.disk = LateAwayLayout

\* D15: a change to the desktops is saved while Miri runs, so a crash loses at most the last one.
ChangesReachTheDisk == <>[]((s.calm /\ Running(s) /\ s.world = "edit") => s.disk = Layout(s))

=============================================================================
