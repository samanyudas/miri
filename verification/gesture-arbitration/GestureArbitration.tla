-------------------------- MODULE GestureArbitration --------------------------
(***************************************************************************)
(* Which swipe or shortcut moves what, and how the desktops slide.         *)
(* Two displays, each with its own bar of desktops and its own strip.      *)
(*                                                                         *)
(* Strip routing follows Gestures::step and Swipe::sample. The desktop    *)
(* actions still specify future behavior. See README.md for the mapping. *)
(*                                                                         *)
(* SwipeSettle checks how one strip swipe tracks, coasts, and settles.     *)
(* This model checks what SwipeSettle does not have: three against four    *)
(* fingers, the bar of desktops with its two ends, the                     *)
(* setting, and the direction of a slide.                                  *)
(*                                                                         *)
(* The hand and the trackpad reports are two things.                       *)
(* Four fingers never land or lift at the same instant, so macOS reports   *)
(* three for a while, and it can report "all gone" in the middle.          *)
(*                                                                         *)
(* What the user did is taken from the fingers (`travel`, `push`) and from  *)
(* what the user saw on the display, never from what Miri made of it.      *)
(* Where a user action waits for Miri to finish, that only delays it, and  *)
(* EveryMotionEnds says that the wait ends.                                *)
(*                                                                         *)
(* A displacement above 0 means: the current desktop is pushed to the      *)
(* right, and the slot to its left in the bar comes into view.             *)
(***************************************************************************)
EXTENDS Integers, Sequences

CONSTANT Mutant
\* "none" follows the engine on strip paths. "fix_all" keeps the owner
\* on replacement and corrects both flicker paths. Each negative run starts there.

Mutants == {
  "none",
  "fix_all",
  "lose_all_as_fourth_lands",
  "promote_thumb_on_return",
  "defer_first_return_delta",
  "tail_becomes_a_strip_swipe",
  "flicker_starts_a_new_swipe",
  "late_finger_keeps_the_strip_pulled",
  "momentum_moves_the_strip",
  "edge_swipe_moves_the_strip",
  "three_fingers_wait_forever",
  "swipe_uses_the_focused_display",
  "shortcut_uses_the_pointer",
  "edge_swipe_wraps_around",
  "ignores_the_setting",
  "swipe_only_catches_a_slide",
  "swipe_needs_the_animation",
  "on_by_default",
  "fingers_drag_while_turned_off",
  "three_fingers_drag_the_desktop_too",
  "catch_starts_from_rest",
  "edge_gives_no_resistance",
  "edge_gives_way_backwards",
  "slide_uses_the_macos_space_order",
  "finger_reveals_the_wrong_side",
  "ignores_the_animation_setting",
  "shortcut_never_slides",
  "fingers_ignore_the_animation_setting",
  "waits_for_the_lift_report",
  "edge_stays_pulled",
  "clash_is_checked_once",
  "palm_blocks_three_fingers",
  "drifting_palm_cancels_strip",
  "lost_lift_blocks_next_hand",
  "late_finger_resets_most",
  "dropped_lift_merges_next_swipe",
  "instant_settle_drops_cancel",
  "three_moves_four_finger_strip",
  "five_moves_four_finger_strip",
  "brushing_touch_blocks_three_fingers",
  "stationary_extra_cancels_after_flicker",
  "resting_blip_ends_swipe",
  "persistent_palm_blocks_next_swipe"
}
ASSUME Mutant \in Mutants

Displays == {"A", "B"}
\* The bar of each display. "video" is a full-screen window that came from Desktop 1 (D3).
Bar == [x \in Displays |-> IF x = "A" THEN <<"d1", "video", "d2">> ELSE <<"d3", "d4">>]
Slots == {"d1", "video", "d2", "d3", "d4"}
Full == 2                         \* One whole desktop width, in half widths.
StripEnd == 1                     \* Strip positions are 0 and 1.

VARIABLE s
vars == <<s>>

Sign(n) == IF n > 0 THEN 1 ELSE IF n < 0 THEN -1 ELSE 0
Abs(n) == IF n < 0 THEN -n ELSE n
Clamp(n, lo, hi) == IF n < lo THEN lo ELSE IF n > hi THEN hi ELSE n
IndexIn(x, slot) == CHOOSE i \in 1..Len(Bar[x]) : Bar[x][i] = slot

\* The slot that comes into view when `slot` is pushed in direction g. "none" at the ends of the bar.
Beside(x, slot, g) ==
  LET i == IndexIn(x, slot) - g IN IF g # 0 /\ i \in 1..Len(Bar[x]) THEN Bar[x][i] ELSE "none"

\* How far fingers must pull `slot` from its place to bring it to displacement off.
\* At the ends of the bar the desktops give way one half width less than the fingers move.
PullFor(x, slot, off) ==
  IF off # 0 /\ Beside(x, slot, Sign(off)) = "none" THEN off + Sign(off) ELSE off

Init ==
  \E world \in {"swipes", "settings", "strip4"}, animate, macFour \in BOOLEAN :
    /\ world = "swipes" => ~macFour
    /\ world = "settings" => ~animate
    /\ world = "strip4" => ~animate /\ ~macFour
    /\ s = [
      \* "settings" checks only the two gesture settings, "strip4" checks a four-finger
      \* strip swipe (desktop swipe off, 3 and 5 never move the strip), and "swipes"
      \* checks everything else (three-finger strip with desktop swipes).
      world |-> world,
      \* The user.
      uSlot |-> [x \in Displays |-> Bar[x][1]],
      uStrip |-> [x \in Displays |-> 0],
      uFour |-> FALSE,           \* The user turned the four-finger swipe on (D14: off at first).
      animate |-> animate,       \* Desktop animation is on, Reduce Motion is off, and macOS allows Screen Recording (D7).
      hand |-> 0,                \* Fingers that are really on the trackpad: 0, 3, 4 (or 5 in "strip4").
      travel |-> 0,              \* How far the hand has moved since it came down.
      push |-> 0,                \* How far four fingers have pulled the desktops, with the swipe turned on.
                                 \* It starts from what the display showed when macOS first reported four.
      go |-> FALSE,              \* The hand lifted past the halfway point, or with a quick flick.
      pointer |-> "A",           \* The display under the pointer.
      focused |-> "A",           \* The display with the keyboard.
      \* macOS.
      most |-> 0,                \* The most moving fingers macOS reported since the hand came down (Sam's decision A, 31 Dec 2026).
      returnCount |-> 0,         \* Contacts on return, until movement identifies the fingers.
      gone |-> FALSE,            \* A lift report interrupted or ended the swipe.
      macFour |-> macFour,       \* The macOS gesture "Swipe between full-screen applications" uses four fingers.
      \* Miri.
      four |-> (Mutant = "on_by_default"),
      warning |-> FALSE,         \* Settings > Gestures names the clash.
      route |-> "none",          \* What this swipe moves: "none", "strip", "desktops", "nothing".
      on |-> "A",                \* The display that this swipe moves.
      drag |-> 0,                \* How far this swipe has pulled the desktops, as Miri counts it.
      strip |-> [x \in Displays |-> 0],
      pull |-> 0,                \* How far three fingers pull the strip right now.
      \* What the display shows: the current slot, its displacement, and the other slot in view.
      slot |-> [x \in Displays |-> Bar[x][1]],
      off |-> [x \in Displays |-> 0],
      other |-> [x \in Displays |-> "none"],
      calm |-> FALSE
       ]

(***************************************************************************)
(* The user                                                                *)
(***************************************************************************)

\* The model lets only one display at a time be out of its rest position.
OtherAtRest(x) == \A y \in Displays \ {x} : s.off[y] = 0

\* Fingers that move the strip in the current world (3 in "swipes", 4 in "strip4").
StripFingers == IF s.world = "strip4" THEN 4 ELSE 3
OverFingers == StripFingers + 1

\* Three or four fingers come down (or five in "strip4"). The swipe belongs to the display under the pointer (D13).
\* A person's next swipe begins after the pause that ends the last one (assumption G2),
\* which can also happen after macOS dropped the previous hand's lift report (`~s.gone`).
\* A lost lift report never blocks the next hand, and never merges the next hand into the old one.
HandDown(n) ==
  /\ s.world \in {"swipes", "strip4"} /\ s.hand = 0
  /\ (s.route = "none" \/ ~s.gone)
  /\ OtherAtRest(s.pointer)
  /\ LET x == s.on
         g == Sign(s.drag)
         beside == Beside(x, s.slot[x], g)
         merges == s.route = "strip" /\ Mutant = "dropped_lift_merges_next_swipe"
         blocks == s.route \in {"nothing", "desktops"} /\ n = StripFingers /\ Mutant = "lost_lift_blocks_next_hand"
         persistentPalm == ~s.gone /\ s.route = "strip" /\ n = StripFingers /\ Mutant = "persistent_palm_blocks_next_swipe"
         finished ==
           IF s.route = "none" \/ merges \/ blocks THEN s
           ELSE LET t == [s EXCEPT !.route = "none", !.push = 0, !.pull = 0, !.drag = 0, !.go = FALSE]
                    rest == IF s.animate \/ s.off[x] = 0 THEN t ELSE [t EXCEPT !.off[x] = 0, !.other[x] = "none"]
                IN CASE s.route = "strip" -> [rest EXCEPT !.strip[x] = Clamp(@ - Sign(s.pull), 0, StripEnd)]
                     [] s.route = "desktops" /\ s.go /\ beside # "none" ->
                          LET off == s.off[x] - g * Full IN
                          [t EXCEPT !.slot[x] = beside,
                                    !.off[x] = IF s.animate THEN off ELSE 0,
                                    !.other[x] = IF s.animate /\ off # 0 THEN s.slot[x] ELSE "none"]
                     [] OTHER -> rest
     IN s' = [finished EXCEPT !.hand = n, !.travel = 0, !.push = 0, !.go = FALSE, !.most = 0, !.gone = FALSE,
                              !.route = IF merges THEN s.route ELSE IF blocks \/ persistentPalm THEN "nothing" ELSE "none",
                              !.pull = IF merges THEN s.pull ELSE 0,
                              !.drag = 0,
                              !.on = IF Mutant = "swipe_uses_the_focused_display" /\ s.world = "swipes" /\ n = 4
                                     THEN s.focused ELSE s.pointer]

\* The hand is lifted. macOS can forget to report it.
\* Strip fingers (3 in "swipes", 4 in "strip4") that moved take the strip one column on.
\* Four fingers in "swipes", when the desktop swipe is turned on, take the display to the slot beside it,
\* if there is one, with the animation on and off.
\* Assumption G1: macOS reported all fingers of the hand at least once.
HandUp(go, reported) ==
  /\ s.hand # 0 /\ s.most = s.hand
  /\ go => s.push # 0
  /\ LET x == s.pointer
         beside == Beside(x, s.uSlot[x], Sign(s.push))
         goes == s.world = "swipes" /\ s.hand = 4 /\ s.uFour /\ go /\ beside # "none"
     IN s' = [s EXCEPT !.hand = 0, !.returnCount = 0, !.travel = 0, !.go = go, !.gone = reported,
                       !.uSlot[x] = IF goes THEN beside ELSE @,
                       !.uStrip[x] = IF s.hand = StripFingers THEN Clamp(@ - Sign(s.travel), 0, StripEnd) ELSE @]

PointerMoves ==
  /\ s.world \in {"swipes", "strip4"} /\ s.hand = 0 /\ s.route = "none"
  /\ s' = [s EXCEPT !.pointer = IF @ = "A" THEN "B" ELSE "A"]

\* The user turns the four-finger swipe on. Miri checks for a clash with macOS (D14).
TurnOn ==
  /\ s.world # "strip4" /\ ~s.uFour /\ s.hand = 0 /\ s.route = "none"
  /\ s' = [s EXCEPT !.uFour = TRUE, !.four = TRUE, !.warning = s.macFour]

\* The user turns it off, also in the middle of a swipe.
TurnOff ==
  /\ s.uFour /\ (s.hand # 0 \/ s.route = "none")
  /\ s' = [s EXCEPT !.uFour = FALSE, !.four = FALSE, !.warning = FALSE, !.go = FALSE, !.push = 0,
                    !.route = IF @ = "desktops" THEN "nothing" ELSE @]

\* Miri shows `to` on display x without fingers. It slides in from the side where the bar has it (D6).
SlideTo(t, x, to) ==
  LET from == t.slot[x]
      right == IF Mutant = "slide_uses_the_macos_space_order"
               THEN to = "video" \/ (from # "video" /\ IndexIn(x, to) > IndexIn(x, from))
               ELSE IndexIn(x, to) > IndexIn(x, from)
      moves == (t.animate /\ Mutant # "shortcut_never_slides") \/ Mutant = "ignores_the_animation_setting"
  IN [t EXCEPT !.slot[x] = to,
               !.off[x] = IF moves THEN IF right THEN Full ELSE -Full ELSE 0,
               !.other[x] = IF moves THEN from ELSE "none"]

\* A shortcut goes to a slot of the focused display (D13), also while a slide is still running.
Shortcut(to) ==
  /\ LET x == s.focused
         y == IF Mutant = "shortcut_uses_the_pointer" THEN s.pointer ELSE x
     IN /\ to \in {Bar[x][i] : i \in 1..Len(Bar[x])} /\ to # s.uSlot[x]
        /\ s.world = "swipes" /\ (s.route = "none" \/ (s.on # x /\ ~s.animate))
        /\ OtherAtRest(x) \/ ~s.animate
        /\ LET u == [s EXCEPT !.uSlot[x] = to]
           IN s' = IF y = x THEN SlideTo(u, x, to)
                   ELSE IF s.slot[y] = Bar[y][1] THEN SlideTo(u, y, Bar[y][2]) ELSE SlideTo(u, y, Bar[y][1])

(***************************************************************************)
(* macOS                                                                   *)
(***************************************************************************)

\* The desktops of display t.on, moved by the fingers.
\* At the first and the last desktop there is nothing beside, so they give way less than the fingers move.
\* With the animation off they stay at rest, and the switch comes when the hand lifts.
Dragged(t) ==
  LET x == t.on
      want == Clamp(t.drag, -Full, Full)
      beside == Beside(x, t.slot[x], Sign(want))
      seen == IF Mutant = "finger_reveals_the_wrong_side" THEN Beside(x, t.slot[x], -Sign(want)) ELSE beside
      off == IF beside # "none" \/ Mutant = "edge_gives_no_resistance" THEN want
             ELSE IF Mutant = "edge_gives_way_backwards" THEN Sign(want) - want ELSE want - Sign(want)
  IN IF ~t.animate /\ Mutant # "fingers_ignore_the_animation_setting" THEN t
     ELSE [t EXCEPT !.off[x] = off, !.other[x] = IF off = 0 THEN "none" ELSE seen]

\* With movement, n counts contacts that went along. With m = 0 it also
\* includes an undecided contact. A report of StripFingers moving can thus
\* include a stationary contact that stayed behind (Swipe::commit or go_on).
\* A matching count after Flicker holds the strip at once. One extra
\* contact makes Swipe::commit wait for movement. returnCount records
\* which path the first movement after a zero report can take.
\* Ordinary Report includes delivery of the delta. EndAfterReturn
\* separates a thumb in a missing finger's place and a lift before delivery.
\* The recognition distance restarts, not the user's displacement (travel).
Report(n, m) ==
  /\ s.hand # 0
  /\ \/ n = s.hand
     \/ (n = StripFingers /\ s.hand = OverFingers)
     \/ (n = OverFingers /\ s.hand = StripFingers /\ m = 0)
  /\ LET overMoves == n = OverFingers /\ m # 0
         becomesOver == s.most # OverFingers /\ overMoves
     IN /\ (becomesOver \/ Abs(s.travel + m) <= 2)
        /\ LET fresh == Mutant = "flicker_starts_a_new_swipe" /\ s.gone
               nextMost == IF s.most = OverFingers \/ overMoves THEN OverFingers
                           ELSE IF n = OverFingers THEN s.most
                           ELSE IF n > s.most THEN n ELSE s.most
               t == [s EXCEPT !.travel = IF becomesOver THEN 0 ELSE @ + m,
                              !.push = IF s.world # "swipes" \/ ~s.uFour \/ s.hand # 4 THEN @
                                       ELSE IF s.most = 4 THEN @ + m
                                       ELSE IF becomesOver THEN PullFor(s.pointer, s.slot[s.pointer], s.off[s.pointer])
                                       ELSE @,
                              !.returnCount = IF m # 0 \/ n < StripFingers THEN 0
                                             ELSE IF s.route = "strip" /\ s.gone THEN n ELSE @,
                              !.gone = FALSE, !.most = nextMost,
                              !.route = IF fresh THEN "none" ELSE @]
               takes == CASE s.world = "strip4" -> FALSE
                          [] Mutant = "ignores_the_setting" -> TRUE
                          [] Mutant = "swipe_only_catches_a_slide" -> s.four /\ s.off[s.on] # 0
                          [] Mutant = "swipe_needs_the_animation" -> s.four /\ s.animate
                          [] OTHER -> s.four
           IN s' = CASE t.route \in {"desktops", "nothing"} /\ n = StripFingers /\ Mutant = "tail_becomes_a_strip_swipe" ->
                          [t EXCEPT !.route = "strip", !.pull = m]
                     [] s.gone /\ s.route = "strip" /\ n = OverFingers /\ m = 0
                        /\ Mutant = "stationary_extra_cancels_after_flicker" ->
                          [t EXCEPT !.route = "nothing", !.pull = 0]
                     [] n = OverFingers /\ m = 0 /\ s.most # OverFingers /\ Mutant = "brushing_touch_blocks_three_fingers" ->
                          [t EXCEPT !.route = "nothing", !.pull = 0]
                     [] s.route = "strip" /\ overMoves /\ Mutant = "late_finger_resets_most" ->
                          [t EXCEPT !.route = "strip", !.pull = s.pull]
                     [] t.route = "desktops" -> Dragged([t EXCEPT !.drag = @ + m])
                     [] t.route = "nothing" /\ Mutant = "fingers_drag_while_turned_off" -> Dragged([t EXCEPT !.drag = @ + m])
                     [] t.route = "nothing" -> t
                     [] s.world = "strip4" /\ overMoves /\ Mutant = "five_moves_four_finger_strip" ->
                          [t EXCEPT !.route = "strip", !.pull = m]
                     [] s.world = "strip4" /\ n = 3 /\ Mutant = "three_moves_four_finger_strip" /\ (t.travel # 0 \/ t.route = "strip") ->
                          [t EXCEPT !.route = "strip", !.pull = t.travel]
                     [] overMoves /\ takes ->
                          [t EXCEPT !.route = "desktops",
                                    !.drag = IF Mutant = "catch_starts_from_rest" THEN 0
                                             ELSE PullFor(s.on, s.slot[s.on], s.off[s.on]),
                                    !.off[s.on] = IF Mutant = "catch_starts_from_rest" THEN 0 ELSE @,
                                    !.pull = IF Mutant = "late_finger_keeps_the_strip_pulled" THEN @ ELSE 0]
                     [] overMoves /\ ~takes -> [t EXCEPT !.route = "nothing", !.pull = 0]
                     [] n = StripFingers /\ (t.travel # 0 \/ t.route = "strip") /\ Mutant # "three_fingers_wait_forever" ->
                          LET strip == [t EXCEPT !.route = "strip", !.pull = t.travel]
                          IN IF Mutant = "three_fingers_drag_the_desktop_too" /\ s.world = "swipes" /\ s.four /\ s.route = "strip"
                             THEN Dragged([strip EXCEPT !.drag = @ + m]) ELSE strip
                     [] OTHER -> t

\* A palm beside strip fingers is briefly counted as an extra contact before
\* macOS marks it resting (`isResting()`). It never moved with the hand, so
\* the strip fingers must still move the strip.
PalmTurnsResting ==
  /\ s.hand = StripFingers /\ s.most = 0 /\ s.route = "none"
  /\ s' = IF Mutant = "palm_blocks_three_fingers"
          THEN [s EXCEPT !.route = "nothing"]
          ELSE s

\* A resting or passively drifting palm sits beside an active strip swipe.
\* It is not an extra finger of the hand, so it must never take the strip back.
DriftingPalm ==
  /\ s.hand = StripFingers /\ s.route = "strip" /\ s.pull # 0
  /\ s' = IF Mutant = "drifting_palm_cancels_strip"
          THEN [s EXCEPT !.route = "nothing", !.pull = 0]
          ELSE s

\* macOS marks a real finger of a strip swipe as resting (`isResting()`) for a
\* single frame. It stays a finger, and the swipe goes on.
FingerRestsOneFrame ==
  /\ s.hand = StripFingers /\ s.route \in {"none", "strip"}
  /\ s' = IF Mutant = "resting_blip_ends_swipe"
          THEN [s EXCEPT !.route = "nothing", !.pull = 0,
                         !.strip[s.on] = IF s.route = "strip" THEN Clamp(@ - Sign(s.pull), 0, StripEnd) ELSE @]
          ELSE s

\* macOS loses one or all fingers, although the hand is still there.
\* It reports the hand again before Miri's pause is over (assumption G2).
\* Mutant "instant_settle_drops_cancel" models unset strip `animation_speed`
\* (independent of desktop `animate`): instant settle forgets the landed swipe
\* before a returning `SwipeCancel` arrives.
Flicker ==
  /\ s.hand # 0 /\ ~s.gone
  /\ IF Mutant = "instant_settle_drops_cancel" /\ s.route = "strip" /\ s.pull # 0
     THEN s' = [s EXCEPT !.gone = TRUE, !.route = "none", !.pull = 0,
                         !.strip[s.on] = Clamp(@ - Sign(s.pull), 0, StripEnd)]
     ELSE s' = [s EXCEPT !.gone = TRUE, !.returnCount = 0]

\* Two final input sequences after a loss. The hand moves by m and
\* lifts. SwipeEnds still checks the actual pull against the user's travel.
\* R1: the matching count included a thumb. activate made it a Finger,
\* so the missing finger's movement outnumbers the swipe.
\* R3: the extra contact stayed still. commit emitted Resumed without a
\* delta. The lift prevents go_on from sending it on the next report.
EndAfterReturn(m) ==
  /\ s.hand = StripFingers /\ s.route = "strip" /\ s.returnCount # 0
  /\ Abs(s.travel + m) <= 2
  /\ LET thumb == s.returnCount = StripFingers /\ Mutant \in {"none", "promote_thumb_on_return"}
         deferred == s.returnCount = OverFingers /\ Mutant \in {"none", "defer_first_return_delta"}
         travel == s.travel + m
     IN s' = [s EXCEPT !.hand = 0, !.gone = TRUE, !.calm = TRUE,
                       !.travel = 0, !.returnCount = 0,
                       !.uStrip[s.pointer] = Clamp(@ - Sign(travel), 0, StripEnd),
                       !.route = IF thumb THEN "nothing" ELSE "strip",
                       !.pull = IF thumb THEN 0 ELSE IF deferred THEN @ ELSE travel]

\* After >40 ms without reports a fourth contact lands while all three
\* disappear. They return, all four move and lift. TouchpadLost lets the
\* first pull land. Without Owner::Strip there is no SwipeCancel.
\* A surviving Finger keeps the owner, including after an exact return.
LossWithExtra(left) ==
  /\ s.world = "swipes" /\ ~s.uFour /\ s.hand = 4
  /\ s.route = "strip" /\ ~s.gone /\ s.pull # 0 /\ s.returnCount # OverFingers
  /\ LET lost == left = 0 /\ Mutant \in {"none", "lose_all_as_fourth_lands"}
     IN s' = [s EXCEPT !.hand = 0, !.gone = TRUE, !.calm = TRUE,
                       !.route = "nothing", !.most = 4, !.travel = 0,
                       !.returnCount = 0, !.pull = 0,
                       !.strip[s.on] = IF lost THEN Clamp(@ - Sign(s.pull), 0, StripEnd) ELSE @]

\* macOS also sends scroll events for an outnumbered swipe, during it and after it.
\* Under G3, Nobody swallows them and NotMiri passes them without strip routing.
MacSendsScroll(m) ==
  /\ s.most = OverFingers
  /\ s' = IF Mutant = "momentum_moves_the_strip"
          THEN [s EXCEPT !.strip[s.on] = Clamp(@ + m, 0, StripEnd)] ELSE s

\* An app takes the keyboard to the other display, at any time.
FocusMoves == s.world = "swipes" /\ s' = [s EXCEPT !.focused = IF @ = "A" THEN "B" ELSE "A"]

\* Someone changes the macOS gesture in System Settings.
MacSettingChanges == s.world = "settings" /\ s' = [s EXCEPT !.macFour = ~@]

(***************************************************************************)
(* Miri finishes its work                                                  *)
(***************************************************************************)

\* No report for a short while: the hand has lifted, also when macOS did not say so.
\* The strip or the desktops go to where the user sent them, or back.
SwipeEnds ==
  /\ s.hand = 0 /\ s.route # "none"
  /\ Mutant = "waits_for_the_lift_report" => s.gone
  /\ LET x == s.on
         \* With the animation off nothing is displaced, so Miri goes by the fingers.
         g == Sign(s.drag)
         beside == Beside(x, s.slot[x], g)
         last == Bar[x][Len(Bar[x])]
         \* `push` is forgotten here only to keep the model small: the next hand sets it again.
         t == [s EXCEPT !.route = "none", !.push = 0, !.pull = 0, !.drag = 0, !.go = FALSE]
         rest == IF s.animate \/ s.off[x] = 0 THEN t ELSE [t EXCEPT !.off[x] = 0, !.other[x] = "none"]
     IN s' = CASE s.route = "strip" -> [rest EXCEPT !.strip[x] = Clamp(@ - Sign(s.pull), 0, StripEnd)]
               [] s.route = "desktops" /\ s.go /\ beside # "none" ->
                    LET off == s.off[x] - g * Full IN
                    [t EXCEPT !.slot[x] = beside,
                              !.off[x] = IF s.animate THEN off ELSE 0,
                              !.other[x] = IF s.animate /\ off # 0 THEN s.slot[x] ELSE "none"]
               [] s.route = "desktops" /\ s.go /\ beside = "none" /\ Mutant = "edge_swipe_moves_the_strip" ->
                    [rest EXCEPT !.strip[x] = 1 - @]
               [] s.route = "desktops" /\ s.go /\ beside = "none" /\ Mutant = "edge_swipe_wraps_around" ->
                    [rest EXCEPT !.slot[x] = IF g > 0 THEN last ELSE Bar[x][1]]
               [] OTHER -> rest

\* A slide, or the way back after a swipe, moves on until the desktop is at rest.
SlideMoves(x) ==
  /\ s.off[x] # 0 /\ ~(s.route = "desktops" /\ s.on = x)
  /\ ~(Mutant = "edge_stays_pulled" /\ s.other[x] = "none")
  /\ LET off == s.off[x] - Sign(s.off[x])
     IN s' = [s EXCEPT !.off[x] = off, !.other[x] = IF off = 0 THEN "none" ELSE @]

\* Miri reads the macOS setting again.
CheckTheClash ==
  /\ Mutant # "clash_is_checked_once"
  /\ s.warning # (s.four /\ s.macFour)
  /\ s' = [s EXCEPT !.warning = s.four /\ s.macFour]

(***************************************************************************)
(* Behaviour                                                               *)
(***************************************************************************)

Outside ==
  /\ ~s.calm
  /\ \/ \E n \in (IF s.world = "strip4" THEN {3, 4, 5} ELSE {3, 4}) : HandDown(n)
     \/ \E go, reported \in BOOLEAN : HandUp(go, reported)
     \/ PointerMoves
     \/ TurnOn
     \/ TurnOff
     \/ \E to \in Slots : Shortcut(to)
     \/ \E n \in (IF s.world = "strip4" THEN {3, 4, 5} ELSE {3, 4}), m \in {-1, 0, 1} : Report(n, m)
     \/ PalmTurnsResting
     \/ DriftingPalm
     \/ FingerRestsOneFrame
     \/ Flicker
     \/ \E m \in {-1, 1} : EndAfterReturn(m)
     \/ \E left \in 0..3 : LossWithExtra(left)
     \/ \E m \in {-1, 1} : MacSendsScroll(m)
     \/ FocusMoves
     \/ MacSettingChanges

\* The hand is off the trackpad and stays off, and nothing else happens.
\* Left out where there is nothing left to do.
AllGoesCalm ==
  /\ ~s.calm /\ s.hand = 0
  /\ s.route # "none" \/ s.warning # (s.four /\ s.macFour) \/ \E x \in Displays : s.off[x] # 0
  /\ s' = [s EXCEPT !.calm = TRUE]

Progress ==
  \/ SwipeEnds
  \/ \E x \in Displays : SlideMoves(x)
  \/ CheckTheClash

Next == Outside \/ AllGoesCalm \/ Progress
Spec == Init /\ [][Next]_vars /\ WF_vars(s.calm /\ Progress)

(***************************************************************************)
(* Rules                                                                   *)
(***************************************************************************)

\* No swipe is under way.
Resting == s.hand = 0 /\ s.route = "none"

\* D2 + Sam's decision A (31 Dec 2026): once more fingers than the strip takes
\* (4 on a three-finger strip, 5 on a four-finger strip) have moved with the hand,
\* the strip is where the strip swipe last left it.
\* A stationary extra contact that never moved is no finger.
\* Once the extra finger has moved, this holds for the rest of the hand, across a
\* lost moment, for the last fingers to lift, for momentum, at both ends of the
\* bar, and with the swipe turned off.
FourFingersNeverMoveTheStrip ==
  s.most = OverFingers => s.strip = s.uStrip /\ s.pull = 0

\* D2 + Sam's decision A (31 Dec 2026): configured strip fingers (3 in "swipes",
\* 4 in "strip4") move the strip of the display under the pointer, including after
\* a stationary extra contact touched and left (with or without a lost moment in
\* between), after a 1-frame resting blip, and with a palm staying from an earlier
\* hand after a lost lift report.
ThreeFingersMoveTheStrip == Resting => s.strip = s.uStrip

\* D2, D3, D13, D14: a four-finger swipe moves the display under the pointer by one slot of the bar,
\* a shortcut moves the focused display, and every other display stays where it is.
\* At the first and the last desktop, and with the swipe turned off, nothing changes.
EachDisplayIsWhereYouSentIt ==
  \A x \in Displays : (s.route # "desktops" \/ s.on # x) => s.slot[x] = s.uSlot[x]

\* D14: four fingers do nothing until the user turns them on.
FourFingersAreOffUntilYouTurnThemOn ==
  /\ s.four = s.uFour
  /\ s.route = "desktops" => s.uFour

\* D2, D14: while the user has the swipe turned off, fingers never displace a desktop on the display.
\* While it is on, only four fingers do, from the first report of four.
\* This looks at each step: while such a hand moves, every desktop stays exactly where it is.
\* A slide that a shortcut started, or that was running when the swipe was turned off, still ends:
\* it goes to its resting place, one step at a time.
OnlyFourFingersMoveTheDesktops ==
  [][(~s.uFour \/ (s.hand # 0 /\ s.most # 4)) => \A x \in Displays : s'.uSlot[x] = s.uSlot[x] =>
       /\ s'.off[x] \in {s.off[x], s.off[x] - Sign(s.off[x])}
       /\ s'.travel # s.travel => s'.off[x] = s.off[x]]_vars

\* D2 and release scope: the desktops move as far as the fingers.
\* Past the first and the last desktop they move less than the fingers, and never the other way.
\* With the animation off there is no slide (NoSlideWhenAnimationIsOff), and the swipe still switches
\* (EachDisplayIsWhereYouSentIt).
FourFingersDrive == s.uFour /\ s.hand = 4 /\ s.most = 4
DesktopsFollowYourFingers ==
  (s.animate /\ (FourFingersDrive \/ s.route = "desktops")) =>
    LET x == s.pointer
        want == Clamp(s.push, -Full, Full)
        off == s.off[x]
    IN IF want = 0 \/ Beside(x, s.slot[x], Sign(want)) # "none" THEN off = want
       ELSE Abs(off) < Abs(want) /\ Sign(off) \in {0, Sign(want)}

\* D6: whatever moves the desktops, the two slots in view lie side by side as in the bar.
SlidesFollowTheBar ==
  \A x \in Displays : (s.off[x] # 0 /\ s.other[x] # "none") =>
    (s.off[x] > 0 <=> IndexIn(x, s.other[x]) < IndexIn(x, s.slot[x]))

\* D6, D7: with the animation on, a shortcut slides to its desktop and does not jump.
\* SlidesFollowTheBar gives the direction. A step in which the hand lifts is a swipe, not a shortcut.
ShortcutsSlide ==
  [][(s.animate /\ s'.hand = s.hand) =>
       \A x \in Displays : s'.uSlot[x] # s.uSlot[x] => s'.off[x] # 0]_vars

\* D7: with the animation turned off, Reduce Motion on, or Screen Recording denied,
\* a desktop never leaves its place, also not under the fingers.
NoSlideWhenAnimationIsOff == ~s.animate => \A x \in Displays : s.off[x] = 0

\* D2: every swipe and every slide ends, with each desktop at rest and never halfway.
\* `calm` never becomes false again, so <>[](s.calm => P) says: if they stop, P becomes and stays true.
EveryMotionEnds == <>[](s.calm => Resting /\ \A x \in Displays : s.off[x] = 0)

\* D14: while four fingers are on in Miri and in macOS, the settings page names the clash.
TheClashIsNamed == <>[](s.calm => s.warning = (s.uFour /\ s.macFour))

=============================================================================
