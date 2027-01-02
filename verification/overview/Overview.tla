------------------------------- MODULE Overview -------------------------------
(***************************************************************************)
(* The window overview with its desktop bar.                               *)
(*                                                                         *)
(* This model is a specification.                                          *)
(* It was written from Sam's decisions (D1 to D16 in the skill) before     *)
(* the code existed, so its rules say what must hold, not what the code    *)
(* does.                                                                   *)
(*                                                                         *)
(* A trace runs in one of two worlds, to keep the state space small:       *)
(*   - "single":      one display, full-screen Space switches (where the   *)
(*                    bar marks the target at once while cards stay until  *)
(*                    macOS shows the Space and old-card clicks do         *)
(*                    nothing), plus 3b card drags, pill reorders, names   *)
(*   - "twoDisplays": two displays with their own rows, keyboard transfer  *)
(*                    on bar or empty-desktop clicks, closing a desktop    *)
(*                    (`x`) into empty or non-empty heirs, stray app       *)
(*                    focus reports, new windows, retries and timeouts     *)
(*                                                                         *)
(* The `u...` fields say what the user last asked for.                     *)
(* All other fields are real state of macOS, of Miri, or of the overview.  *)
(* No field records that something went wrong.                             *)
(* What the user did is taken from what they pointed at on the display,    *)
(* and never from what Miri made of it.                                    *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets, TLC

CONSTANT Mutant  \* "none" is the specification; other values are regression mutants or isolated known code gaps.

Mutants == {
  "none",
  "panel_stays_behind",
  "empty_desktop_keeps_old_cards",
  "cards_not_refreshed_after_drop",
  "full_screen_shows_no_bar",
  "full_screen_pill_is_not_drawn",
  "close_on_space_change",
  "close_on_empty_desktop",
  "full_screen_ignores_clicks",
  "full_screen_ignores_swipes",
  "follow_focus_while_open",
  "pill_click_by_position",
  "close_keeps_old_focus",
  "click_focuses_the_remembered_window",
  "drop_by_position",
  "drop_sends_the_focused_window",
  "drop_focuses_the_first_column",
  "close_keeps_the_card_in_hand",
  "name_by_position",
  "add_goes_after_the_current_desktop",
  "reorder_skips_full_screen_pills",
  "full_screen_pill_cannot_be_dragged",
  "reorder_takes_full_screen_along",
  "never_asks_again",
  "click_old_cards_during_space_switch",
  "other_display_click_leaves_keyboard",
  "app_report_moves_place_while_open",
  "close_into_empty_loses_focus",
  \* Regression mutants for the three "one owner" faults (fix-3a-one-place.md).
  "in_view_pill_keeps_old_selection",
  "stray_focus_on_any_stop_steals_keyboard",
  "floating_card_on_other_display_loses_keyboard",
  "late_space_reclaims_card",
  "return_forgets_pending_pick",
  "pending_selection_ignored",
  "closing_hidden_origin_shows_heir",
  "turn_back_keeps_origin_parked",
  "third_space_keeps_old_display",
  "stale_request_hides_control_arrow",
  "retry_after_window_click",
  "click_drops_goal",
  "pending_pill_skips_sync",
  "retry_steals_keyboard",
  "timeout_forgets_handoff",
  "late_desktop_after_timeout_loses_keyboard",
  "new_window_is_ignored",
  "new_window_elsewhere_steals_selection",
  \* Isolated platform/timeout limits.
  "other_space_never_arrives",
  "space_switch_gives_up",
  "app_steals_keyboard"
}
ASSUME Mutant \in Mutants

Desktops == {"d1", "d2", "d3"}
Displays == {"A", "B"}
TwoDesktops == {"d1", "d2", "d3", "b1", "b2"}
TwoStops == {"d1", "d2", "d3", "fA", "b1", "b2"}
TwoAllWins == {"new", "w1", "w2", "w3", "fA", "wfA", "wfB"}
DispOfStop(e) == IF e \in {"d1", "d2", "d3", "fA", "otherVideo"} THEN "A" ELSE "B"
SpaceOfTwo(e) == IF e \in {"fA", "otherVideo"} THEN e ELSE "desk"
WindowList == <<"w1", "w2", "w3">>
Windows == {"w1", "w2", "w3"}
Video == "w3"                     \* The only window that goes in and out of full screen.
MaxEdits == 2                     \* Drops, additions, reorders, and renames per trace.
TwoEdits == 2                     \* Mid-session actions per trace in the two-display world.

VARIABLE s
vars == <<s>>

Range(q) == {q[i] : i \in 1..Len(q)}
IndexIn(q, e) == CHOOSE i \in 1..Len(q) : q[i] = e
Without(q, E) == SelectSeq(q, LAMBDA e : e \notin E)
DesktopsOf(q) == SelectSeq(q, LAMBDA e : e \in Desktops)
InsertAfter(q, e, new) ==
  LET i == IndexIn(q, e) IN SubSeq(q, 1, i) \o <<new>> \o SubSeq(q, i + 1, Len(q))

\* The slot that the display really shows (single-display world).
Slot(t) == IF t.space = "desk" THEN t.active ELSE t.space

SpaceOf(slot) == IF slot \in Windows THEN slot ELSE "desk"

\* The windows of desktop d that are not in full screen.
On(home, fs, d) == {w \in Windows \ fs : home[w] = d}

\* The cards for a slot. On a full-screen window: only its own card.
\* From there the user reaches everything else through the desktop bar and with swipes (D4).
CardsOf(home, fs, slot) == IF slot \in Windows THEN {slot} ELSE On(home, fs, slot)

FirstOf(home, gone, d) ==
  LET left == SelectSeq(WindowList, LAMBDA w : w \notin gone /\ home[w] = d)
  IN IF left = <<>> THEN "none" ELSE Head(left)

\* Window w is leaving desktop d: the neighbour on its left, or else on its right.
\* The columns of a desktop are always in the order of WindowList here.
\* VirtualDesktops checks the order of the columns.
Neighbour(home, gone, d, w) ==
  LET strip == SelectSeq(WindowList, LAMBDA o : o = w \/ (o \notin gone /\ home[o] = d))
      i == IndexIn(strip, w)
  IN IF i > 1 THEN strip[i - 1] ELSE IF Len(strip) > 1 THEN strip[2] ELSE "none"

KeyFor(t) == IF t.space # "desk" THEN t.space ELSE t.focus[t.active]

\* The bar q after slot e was dragged to place j. The others keep their order.
Dragged(q, e, j) ==
  LET rest == Without(q, {e}) IN SubSeq(rest, 1, j - 1) \o <<e>> \o SubSeq(rest, j, Len(rest))

\* For a mutant: each desktop, then its full-screen window.
RECURSIVE BarFrom(_, _, _)
BarFrom(home, fs, order) ==
  IF order = <<>> THEN <<>>
  ELSE <<Head(order)>> \o (IF fs # {} /\ home[Video] = Head(order) THEN <<Video>> ELSE <<>>)
       \o BarFrom(home, fs, Tail(order))

\* Heir desktop when closing desktop d in bar q (neighbour on the left, or on the right if first).
HeirOf(q, d) ==
  LET i == IndexIn(q, d)
  IN IF i > 1 THEN q[i - 1] ELSE q[2]

SingleInit ==
  \E fs \in {{}, {Video}} :
    LET home == [w \in Windows |-> "d1"]
        focus == [d \in Desktops |-> FirstOf(home, fs, d)]
        bar == BarFrom(home, fs, <<"d1", "d2">>)
    IN s = [
      world |-> "single",
      \* The user.
      uOpen |-> FALSE,
      uSlot |-> "d1",
      uFocus |-> focus,
      uHome |-> home,
      uBar |-> bar,              \* The slots of the bar, in the user's order.
      uNames |-> [d \in Desktops |-> ""],
      \* macOS.
      space |-> "desk",
      fs |-> fs,
      key |-> focus["d1"],
      \* Miri: the desktops.
      active |-> "d1",
      home |-> home,
      focus |-> focus,
      bar |-> bar,
      names |-> [d \in Desktops |-> ""],
      want |-> "d1",             \* The slot Miri is going to.
      goal |-> "none",           \* A Space that Miri asked macOS for: "desk" or a window.
      busy |-> FALSE,            \* Miri has unfinished work.
      \* Miri: the overview on screen.
      open |-> FALSE,
      panel |-> "desk",          \* The Space on which the overview is drawn.
      cards |-> {},              \* The window cards it shows.
      pills |-> bar,             \* The desktop bar it shows.
      held |-> "none",           \* The card in the user's hand.
      field |-> "none",          \* The pill whose name the user is typing.
      \* The bounds of the model.
      edits |-> MaxEdits,
      calm |-> FALSE,
      \* Unused in single-display world.
      two |-> "none"
    ]

TwoDisplaysInit ==
  \/ (\E d2HasW2 \in BOOLEAN, bEmpty \in BOOLEAN, three \in BOOLEAN :
       LET home == [w \in Windows |->
                      IF w = "w1" THEN "d1"
                      ELSE IF w = "w2" THEN (IF d2HasW2 THEN "d2" ELSE "d1")
                      ELSE IF bEmpty THEN "d1" ELSE "b1"]
           focus == [d \in TwoDesktops |-> FirstOf(home, {}, d)]
           row == IF three THEN <<"d1", "d2", "d3">> ELSE <<"d1", "d2">>
           bar == [x \in Displays |-> IF x = "A" THEN row ELSE <<"b1", "b2">>]
           slot == [x \in Displays |-> IF x = "A" THEN "d1" ELSE "b1"]
       IN s = [
         world |-> "twoDisplays",
         uOpen |-> FALSE,
         uSlot |-> slot,
         uFocus |-> focus,
         uHome |-> home,
         uBar |-> bar,
         uNames |-> [d \in TwoDesktops |-> ""],
         space |-> "desk",
         fs |-> {},
         key |-> focus["d1"],
         active |-> slot,
         home |-> home,
         focus |-> focus,
         bar |-> bar,
         names |-> [d \in TwoDesktops |-> ""],
         want |-> "d1",
         goal |-> "none",
         busy |-> FALSE,
         open |-> FALSE,
         panel |-> "desk",
         cards |-> [x \in Displays |-> {}],
         pills |-> bar,
         held |-> "none",
         field |-> "none",
         edits |-> TwoEdits,
         calm |-> FALSE,
         two |-> [
           wins |-> Windows,
           floats |-> {},
           uDisp |-> "A",         \* Display that has the user's keyboard.
           origin |-> "d1",       \* Marker at open, independent of Place.
           parkedReturn |-> "none", \* Still off screen during a turn back.
           disp |-> "A",          \* Logical keyboard destination, then display at delivery.
           selDisp |-> "A",       \* Place.display, used by Return and shortcuts.
           selected |-> "none",   \* Place.window.
           uSelected |-> "none",  \* User's highlight. Escape does not pick it.
           awaitsA |-> FALSE,    \* Place or the goal awaits a Space on A.
           goalWindow |-> "none",     \* Card named by the goal waiting on A.
           request |-> "first",   \* Phase of the request on A.
           delivered |-> FALSE,   \* The handoff is still effective.
           opened |-> FALSE,      \* Each two-display trace opens the overview once.
           missedFocus |-> FALSE
         ]
       ])
  \/ (\E startOnFs \in BOOLEAN, initial \in Displays, extra \in BOOLEAN :
       LET video == extra /\ initial = "B"
           fs == IF video THEN {"fA", "otherVideo"} ELSE {"fA"}
           wins == {"w1", "w2", "wfA", "wfB"} \cup fs
           home == [w \in wins |->
                      CASE w = "w1" -> "d1"
                        [] w = "wfA" -> "d1"
                        [] w \in fs -> w
                        [] w = "w2" -> "b1"
                        [] OTHER -> "b1"]
           focus == [d \in TwoDesktops |->
                       CASE d = "d1" -> "w1"
                         [] d = "b1" -> "w2"
                         [] OTHER -> "none"]
           row == IF ~extra THEN <<"d1", "fA">>
                  ELSE IF video THEN <<"d1", "fA", "otherVideo">> ELSE <<"d1", "fA", "d2">>
           bar == [x \in Displays |-> IF x = "A" THEN row ELSE <<"b1">>]
           uSlot == [x \in Displays |-> IF x = "A" THEN (IF startOnFs THEN "fA" ELSE "d1") ELSE "b1"]
           active == [x \in Displays |-> IF x = "A" THEN "d1" ELSE "b1"]
       IN s = [
         world |-> "twoDisplays",
         uOpen |-> FALSE,
         uSlot |-> uSlot,
         uFocus |-> focus,
         uHome |-> home,
         uBar |-> bar,
         uNames |-> [d \in TwoDesktops |-> ""],
         space |-> IF startOnFs THEN "fA" ELSE "desk",
         fs |-> fs,
         key |-> IF initial = "B" THEN "w2" ELSE IF startOnFs THEN "fA" ELSE "w1",
         active |-> active,
         home |-> home,
         focus |-> focus,
         bar |-> bar,
         names |-> [d \in TwoDesktops |-> ""],
         want |-> uSlot["A"],
         goal |-> "none",
         busy |-> FALSE,
         open |-> FALSE,
         panel |-> IF startOnFs THEN "fA" ELSE "desk",
         cards |-> [x \in Displays |-> {}],
         pills |-> bar,
         held |-> "none",
         field |-> "none",
         edits |-> TwoEdits,
         calm |-> FALSE,
         two |-> [
           wins |-> wins,
           floats |-> {"wfA", "wfB"},
           uDisp |-> initial,
           origin |-> uSlot[initial],
           parkedReturn |-> "none",
           disp |-> initial,
           selDisp |-> initial,
           selected |-> "none",
           uSelected |-> "none",
           awaitsA |-> FALSE,
           goalWindow |-> "none",
           request |-> "first",   \* Phase of the request on A.
           delivered |-> FALSE,   \* The handoff is still effective.
           opened |-> FALSE,
           missedFocus |-> FALSE
         ]
       ])

Init ==
  IF Mutant \in {"closing_hidden_origin_shows_heir", "turn_back_keeps_origin_parked", "third_space_keeps_old_display",
                 "stale_request_hides_control_arrow", "retry_after_window_click",
                 "click_drops_goal", "pending_pill_skips_sync", "retry_steals_keyboard", "timeout_forgets_handoff",
                 "late_desktop_after_timeout_loses_keyboard", "other_space_never_arrives",
                 "new_window_is_ignored", "new_window_elsewhere_steals_selection",
                 "pending_selection_ignored", "late_space_reclaims_card",
                 "return_forgets_pending_pick"}
  THEN TwoDisplaysInit
  ELSE SingleInit \/ TwoDisplaysInit

(***************************************************************************)
(* Miri's reactions                                                        *)
(***************************************************************************)

\* Miri goes to a slot. Between a desktop and a full-screen window it needs macOS.
GoTo(t, slot) ==
  LET space == IF slot \in Windows THEN slot ELSE "desk"
  IN [t EXCEPT !.want = slot, !.busy = TRUE,
               !.active = IF slot \in Desktops THEN slot ELSE @,
               !.goal = IF t.space = space THEN "none" ELSE space]

\* The overview goes away, and with it the card in hand and the name field.
Close(t) ==
  [t EXCEPT !.open = FALSE, !.busy = TRUE, !.cards = {}, !.field = "none",
            !.held = IF Mutant = "close_keeps_the_card_in_hand" THEN @ ELSE "none"]

\* The bar changed while the overview shows it.
Edited(t) == [t EXCEPT !.busy = TRUE, !.edits = @ - 1]

\* The slot that Miri takes for a pill the user pointed at.
\* The mistake: it counts pills, and the bar can have changed since it was drawn.
PillAt(slot) ==
  LET i == IndexIn(s.pills, slot)
  IN IF i <= Len(s.bar) THEN s.bar[i] ELSE s.bar[Len(s.bar)]

(***************************************************************************)
(* The user                                                                *)
(***************************************************************************)

\* The pills that the overview draws: the whole bar, also on a full-screen window.
FreshPills ==
  IF Mutant = "full_screen_shows_no_bar" /\ s.space # "desk" THEN <<>>
  ELSE IF Mutant = "full_screen_pill_is_not_drawn" THEN DesktopsOf(s.bar)
  ELSE s.bar

OpenOverview ==
  /\ ~s.uOpen /\ ~s.busy
  /\ s' = [s EXCEPT !.uOpen = TRUE, !.open = TRUE, !.panel = s.space, !.busy = TRUE,
                    !.cards = CardsOf(s.home, s.fs, Slot(s)), !.pills = FreshPills]

\* Escape, or the shortcut again: the user stays on the desktop that the overview shows now.
CloseOverview ==
  /\ s.open
  /\ s' = Close([s EXCEPT !.uOpen = FALSE])

\* A four-finger swipe or a shortcut, with the overview open or closed.
\* The overview stays open (D10), and it works on a full-screen Space (D4).
SwipeTo(slot) ==
  /\ slot \in Range(s.uBar) /\ slot # s.uSlot
  /\ s.field = "none"
  /\ LET u == [s EXCEPT !.uSlot = slot]
         ignored == Mutant = "full_screen_ignores_swipes" /\ s.open /\ s.space # "desk"
         m == IF ignored THEN u ELSE GoTo(u, slot)
     IN s' = IF Mutant = "close_on_empty_desktop" /\ s.open /\ CardsOf(s.home, s.fs, slot) = {}
             THEN Close(m) ELSE m

\* A click on a pill that the overview shows.
\* The bar can have changed since it was drawn; a full-screen window that just left full screen
\* is on its desktop now.
ClickPill(slot) ==
  /\ s.open /\ s.panel = s.space /\ s.held = "none" /\ s.field = "none"
  /\ slot \in Range(s.pills)
  /\ LET meant == IF slot \in s.fs \cup Desktops THEN slot ELSE s.uHome[slot]
         ignored == Mutant = "full_screen_ignores_clicks" /\ s.space # "desk"
         taken == IF Mutant = "pill_click_by_position" THEN PillAt(slot) ELSE meant
     IN /\ meant # s.uSlot
        /\ LET u == [s EXCEPT !.uSlot = meant] IN s' = IF ignored THEN u ELSE GoTo(u, taken)

\* A click on a card: the overview closes and that window is in front, with the keyboard (D4).
\* While waiting for macOS to show another Space, clicks on the old cards do nothing (`shows_old_cards_at`).
ClickCard(w) ==
  /\ s.open /\ s.panel = s.space /\ s.held = "none" /\ s.field = "none"
  /\ s.space = SpaceOf(s.want)
  /\ w \in s.cards
  /\ LET u1 == IF w \in s.fs THEN [s EXCEPT !.uOpen = FALSE, !.uSlot = w]
               ELSE [s EXCEPT !.uOpen = FALSE, !.uSlot = s.uHome[w], !.uFocus[s.uHome[w]] = w]
         m == IF w \in s.fs \/ Mutant = "click_focuses_the_remembered_window" THEN u1
              ELSE [u1 EXCEPT !.focus[s.home[w]] = w]
         ignored == Mutant = "full_screen_ignores_clicks" /\ s.space # "desk"
     IN s' = IF ignored THEN Close(u1)
             ELSE GoTo(Close(m), IF w \in s.fs THEN w ELSE s.home[w])

\* Mutant: clicking old cards while macOS still slides to another Space closes onto the old card
\* instead of doing nothing (`Overview::take` / `Session::shows_old_cards_at`).
ClickOldCardDuringWait(w) ==
  /\ Mutant = "click_old_cards_during_space_switch"
  /\ s.open /\ s.panel = s.space /\ s.held = "none" /\ s.field = "none"
  /\ s.space # SpaceOf(s.want)
  /\ w \in s.cards
  /\ s' = GoTo(Close(s), IF w \in s.fs THEN w ELSE s.home[w])

\* The user picks up a card, and drops it on the pill of a desktop (D9).
PickUp(w) ==
  /\ s.open /\ s.panel = s.space /\ s.held = "none" /\ s.field = "none" /\ s.edits > 0
  /\ s.space = SpaceOf(s.want)
  /\ w \in s.cards \ s.fs
  /\ s' = [s EXCEPT !.held = w]

DropOn(d) ==
  /\ s.open /\ s.panel = s.space /\ s.held # "none" /\ s.edits > 0
  /\ d \in Range(s.pills) \cap Desktops
  /\ LET w == s.held
         from == s.uHome[w]
         moved == IF Mutant = "drop_sends_the_focused_window" /\ s.focus[s.home[w]] # "none"
                  THEN s.focus[s.home[w]] ELSE w
         taken == IF Mutant = "drop_by_position"
                  THEN LET e == PillAt(d) IN IF e \in Windows THEN s.home[e] ELSE e
                  ELSE d
         \* The focus on desktop x, when `home` becomes `new`.
         After(focus, home, new, x) ==
           IF focus[x] = "none" THEN FirstOf(new, s.fs, x)
           ELSE IF new[focus[x]] = x THEN focus[x] ELSE Neighbour(home, s.fs, x, focus[x])
         MiriAfter(home, new, x) ==
           IF Mutant = "drop_focuses_the_first_column" /\ s.focus[x] # "none" /\ new[s.focus[x]] # x
           THEN FirstOf(new, s.fs, x) ELSE After(s.focus, home, new, x)
         uh == [s.uHome EXCEPT ![w] = d]
         h == [s.home EXCEPT ![moved] = taken]
     IN IF d = from THEN s' = [s EXCEPT !.held = "none"]
        ELSE s' = Edited([s EXCEPT
               !.held = "none", !.uHome = uh, !.home = h,
               !.uFocus = [x \in Desktops |-> After(s.uFocus, s.uHome, uh, x)],
               !.focus = [x \in Desktops |-> MiriAfter(s.home, h, x)],
               !.busy = TRUE])

LetGo ==
  /\ s.held # "none"
  /\ s' = [s EXCEPT !.held = "none"]

\* The user adds a desktop. It goes to the end of the bar, and the user stays where they are.
AddDesktop ==
  /\ s.open /\ s.panel = s.space /\ s.held = "none" /\ s.edits > 0
  /\ "d3" \notin Range(s.uBar)
  /\ s' = Edited([s EXCEPT !.uBar = Append(@, "d3"),
                    !.bar = IF Mutant = "add_goes_after_the_current_desktop"
                            THEN InsertAfter(@, s.active, "d3") ELSE Append(@, "d3")])

\* The user drags the pill of slot e, a desktop or a full-screen window, to the place of slot f (D7).
\* Only that slot moves.
DragPill(e, f) ==
  /\ s.open /\ s.panel = s.space /\ s.held = "none" /\ s.field = "none" /\ s.edits > 0
  /\ s.pills = s.bar /\ e # f /\ {e, f} \subseteq Range(s.pills)
  /\ LET \* The mistake: a desktop number used as a place in the bar, which also has full-screen pills.
         j == IF Mutant = "reorder_skips_full_screen_pills" /\ f \in Desktops
              THEN IndexIn(DesktopsOf(s.bar), f) ELSE IndexIn(s.bar, f)
         bar == Dragged(s.bar, e, j)
     IN s' = Edited([s EXCEPT !.uBar = Dragged(@, e, IndexIn(@, f)),
               !.bar = CASE Mutant = "reorder_takes_full_screen_along" -> BarFrom(s.home, s.fs, DesktopsOf(bar))
                         [] Mutant = "full_screen_pill_cannot_be_dragged" /\ e \in Windows -> @
                         [] OTHER -> bar])

\* A double-click on a pill opens its name field; Return keeps the name (D8).
StartName(d) ==
  /\ s.open /\ s.panel = s.space /\ s.held = "none" /\ s.field = "none" /\ s.edits > 0
  /\ d \in Range(s.pills) \cap Desktops
  /\ s' = [s EXCEPT !.field = d]

KeepName ==
  /\ s.open /\ s.field # "none" /\ s.edits > 0
  /\ LET taken == IF Mutant # "name_by_position" THEN s.field
                  ELSE LET e == PillAt(s.field) IN IF e \in Windows THEN s.home[e] ELSE e
     IN s' = Edited([s EXCEPT !.uNames[s.field] = "Mail", !.names[taken] = "Mail", !.field = "none"])

(***************************************************************************)
(* macOS and the apps                                                      *)
(***************************************************************************)

\* The video enters full screen. Its slot opens directly right of its desktop (D3).
\* Only with the overview closed.
EnterFullScreen ==
  /\ ~s.open /\ ~s.busy /\ s.fs = {}
  /\ s.space = "desk" /\ s.home[Video] = s.active
  /\ LET u == s.uHome[Video]
         d == s.home[Video]
     IN
     s' = [s EXCEPT !.fs = {Video}, !.space = Video, !.key = Video, !.uSlot = Video, !.want = Video,
                    !.uBar = InsertAfter(@, u, Video),
                    !.bar = InsertAfter(@, d, Video),
                    !.uFocus[u] = IF @ = Video THEN Neighbour(s.uHome, {Video}, u, Video) ELSE @,
                    !.focus[d] = IF @ = Video THEN Neighbour(s.home, {Video}, d, Video) ELSE @]

\* The video leaves full screen by itself, at any time: during a drag, while the user types a name,
\* or while Miri is on its way to it.
\* Its pill goes away, and if the user was on it, the user is on the desktop it came from now,
\* wherever its pill was.
ExitFullScreen ==
  /\ s.fs # {}
  /\ LET u == s.uHome[Video]
         d == s.home[Video]
         watching == s.uSlot = Video
         t == [s EXCEPT !.fs = {}, !.uBar = Without(@, {Video}), !.bar = Without(@, {Video}), !.busy = TRUE,
                        !.space = IF @ = Video THEN "desk" ELSE @,
                        !.goal = IF @ = Video \/ s.space = Video THEN "none" ELSE @,
                        !.uSlot = IF watching THEN u ELSE @,
                        !.uFocus[u] = IF watching \/ @ = "none" THEN Video ELSE @,
                        !.focus[d] = IF s.want = Video \/ @ = "none" THEN Video ELSE @]
     IN s' = IF s.want = Video THEN GoTo(t, d) ELSE t

\* macOS shows the Space that Miri asked for, at any time. A panel does not come along by itself.
SpaceArrives ==
  /\ s.goal # "none"
  /\ LET t == [s EXCEPT !.space = s.goal, !.goal = "none"]
     IN s' = IF Mutant = "close_on_space_change" /\ s.open THEN Close(t) ELSE t

\* macOS drops the request without a word.
SpaceRequestIsLost ==
  /\ s.goal # "none"
  /\ s' = [s EXCEPT !.goal = "none"]

\* While the overview is open, or a switch is under way, macOS gives the keyboard to some window,
\* also to one on a hidden desktop. The user did not ask for that.
MacMovesTheKeyboard(w) ==
  /\ s.open \/ s.busy
  /\ w \notin s.fs /\ w # s.key
  /\ LET t == [s EXCEPT !.key = w]
     IN s' = IF Mutant = "follow_focus_while_open" /\ s.open THEN GoTo(t, s.home[w]) ELSE t

(***************************************************************************)
(* Miri finishes its work                                                  *)
(***************************************************************************)

\* The request was lost: ask macOS again.
AskAgain ==
  /\ Mutant # "never_asks_again"
  /\ s.busy /\ s.goal = "none" /\ s.space # SpaceOf(s.want)
  /\ s' = [s EXCEPT !.goal = SpaceOf(s.want)]

\* Known code gap (finish_space_switch): after WAIT = 3 s without the requested Space,
\* SpaceSwitch gives up and keeps the Space macOS shows.
SpaceSwitchGivesUp ==
  /\ Mutant = "space_switch_gives_up"
  /\ s.busy /\ s.goal = "none" /\ s.space # SpaceOf(s.want)
  /\ s' = [s EXCEPT !.want = Slot(s), !.busy = FALSE]

PanelFollows ==
  /\ Mutant # "panel_stays_behind"
  /\ s.open /\ s.panel # s.space
  /\ s' = [s EXCEPT !.panel = s.space]

\* The overview draws the cards of the Space macOS shows now (so during a Space switch to or from
\* full screen, the bar updates at once while the old cards stay until macOS shows the Space).
FreshCards ==
  LET now == CardsOf(s.home, s.fs, Slot(s))
  IN IF Mutant = "empty_desktop_keeps_old_cards" /\ now = {} THEN s.cards
     ELSE IF Mutant = "cards_not_refreshed_after_drop" /\ s.edits < MaxEdits THEN s.cards
     ELSE now
Redraw ==
  /\ s.open
  /\ s.cards # FreshCards \/ s.pills # FreshPills
  /\ s' = [s EXCEPT !.cards = FreshCards, !.pills = FreshPills]

Finish ==
  /\ s.busy /\ s.goal = "none" /\ s.space = SpaceOf(s.want)
  /\ s.open => /\ s.panel = s.space \/ Mutant = "panel_stays_behind"
               /\ s.cards = FreshCards /\ s.pills = FreshPills
  /\ s' = [s EXCEPT !.busy = FALSE,
                    !.key = IF s.open \/ Mutant = "close_keeps_old_focus" THEN @ ELSE KeyFor(s)]

(***************************************************************************)
(* Two-display world: rows on A and B, full-screen + floats, `x`, focus    *)
(***************************************************************************)

TwoSlot(t, x) == IF x = "A" /\ t.space # "desk" THEN t.space ELSE t.active[x]

TwoCardsOf(t, home, active, sp) ==
  [x \in Displays |->
    LET sl == IF x = "A" /\ sp # "desk" THEN sp ELSE active[x]
    IN IF sl \in t.fs THEN {sl} ELSE {w \in t.two.wins \ t.fs : home[w] = sl}]

TwoExpected(t, x) ==
  IF t.uSlot[x] \in t.fs THEN t.uSlot[x] ELSE t.uFocus[t.uSlot[x]]

TwoMiriFocus(t, x) ==
  LET sl == TwoSlot(t, x)
  IN IF sl \in t.fs THEN sl ELSE t.focus[sl]

TwoOpen ==
  /\ ~s.uOpen /\ ~s.two.opened /\ ~s.busy
  /\ LET d == s.two.disp
         sel == TwoMiriFocus(s, d)
     IN s' = [s EXCEPT !.uOpen = TRUE, !.open = TRUE, !.busy = TRUE,
                       !.cards = TwoCardsOf(s, s.home, s.active, s.space), !.pills = s.bar,
                       !.two.selDisp = d, !.two.selected = sel,
                       !.two.uSelected = TwoExpected(s, s.two.uDisp),
                       !.two.opened = TRUE, !.two.missedFocus = FALSE]

\* Escape: stay on the active display and desktop; hand_over restores focus without picking the highlight.
TwoClose ==
  /\ s.open
  /\ LET x == s.two.selDisp
         waiting == s.goal # "none" /\ x = "A"
     IN s' = [s EXCEPT !.uOpen = FALSE, !.open = FALSE, !.busy = TRUE,
                       !.cards = [y \in Displays |-> {}],
                       !.two.disp = IF waiting THEN @ ELSE x, !.two.awaitsA = waiting]

\* Step, scroll or select a card. The logical rows contain the destination's
\* cards even while the outgoing panel still shows its old ones.
TwoSelect(x, w) ==
  /\ s.open /\ s.edits > 0
  /\ w \in s.two.wins /\ s.uHome[w] = s.uSlot[x] /\ w # s.two.uSelected
  /\ LET row == DispOfStop(s.home[w])
         waiting == s.goal # "none" /\ row = "A"
     IN s' = [s EXCEPT !.two.uDisp = x, !.two.uSelected = w,
                       !.two.selDisp = row,
                       !.two.selected = IF waiting /\ Mutant = "pending_selection_ignored" THEN @ ELSE w,
                       !.two.awaitsA = waiting, !.two.disp = IF waiting THEN @ ELSE row,
                       !.edits = @ - 1, !.busy = TRUE]

\* Return picks the highlighted card. KeyboardGoal remembers the pick
\* separately from the stop's usual focus until delivery.
TwoPick ==
  /\ s.open
  /\ LET x == s.two.selDisp
         waiting == s.goal # "none" /\ x = "A"
         pickStop == TwoSlot(s, x)
         userStop == s.uSlot[s.two.uDisp]
         pick == s.two.selected
     IN s' = [s EXCEPT !.uOpen = FALSE, !.open = FALSE, !.busy = TRUE,
                       !.cards = [y \in Displays |-> {}],
                       !.uFocus = IF userStop \in TwoDesktops
                                  THEN [@ EXCEPT ![userStop] = s.two.uSelected] ELSE @,
                       !.two.disp = IF waiting THEN @ ELSE x,
                       !.two.awaitsA = waiting,
                       !.two.goalWindow = IF waiting /\ Mutant # "return_forgets_pending_pick"
                                      THEN pick ELSE "none",
                       !.focus = IF ~waiting /\ pick # "none" /\ pickStop \in TwoDesktops
                                 THEN [@ EXCEPT ![pickStop] = pick] ELSE @]

\* Click a pill on display `x` (including the already in-view pill on the other display,
\* or a full-screen / desktop stop across Spaces on Display A).
TwoClickPill(x, stop) ==
  /\ s.open /\ s.edits > 0 /\ (x = "A" => s.goal = "none")
  /\ stop \in Range(s.pills[x])
  /\ (x # s.two.uDisp \/ stop # s.uSlot[x])
  /\ LET needsSpace == (x = "A") /\ (SpaceOfTwo(stop) # s.space)
         sameStop == (stop = TwoSlot(s, x))
         leavesKey == Mutant = "other_display_click_leaves_keyboard" /\ x # s.two.disp
         \* The old marker check skipped a click on B while A was pending.
         staleSel == sameStop /\
           \/ Mutant = "in_view_pill_keeps_old_selection" /\ x # s.two.disp
           \/ Mutant = "pending_pill_skips_sync" /\ s.two.awaitsA /\ x = s.two.disp
         highlight == IF stop \in s.fs THEN stop ELSE s.uFocus[stop]
         nextActive == IF stop \in TwoDesktops THEN [s.active EXCEPT ![x] = stop] ELSE s.active
         nextSel == IF stop \in s.fs THEN stop ELSE s.focus[stop]
     IN IF needsSpace
        THEN s' = [s EXCEPT !.uSlot["A"] = stop, !.active = nextActive,
                            !.want = stop, !.goal = SpaceOfTwo(stop), !.two.request = "first",
                            !.busy = TRUE, !.edits = @ - 1,
                            !.two.uDisp = "A", !.two.uSelected = highlight, !.two.awaitsA = TRUE,
                            !.two.selDisp = IF leavesKey THEN @ ELSE "A",
                            !.two.selected = IF leavesKey THEN @ ELSE nextSel]
        ELSE LET nextDisp == IF leavesKey THEN s.two.disp ELSE x
                 nextSelDisp == IF leavesKey \/ staleSel THEN s.two.selDisp ELSE x
                 sel == IF leavesKey \/ staleSel THEN s.two.selected ELSE nextSel
             IN s' = [s EXCEPT !.uSlot[x] = stop, !.active = nextActive,
                               !.want = IF x = "A" THEN stop ELSE @,
                               !.cards = TwoCardsOf(s, s.home, nextActive, s.space),
                               !.busy = TRUE, !.edits = @ - 1,
                               !.two.uDisp = x, !.two.uSelected = highlight,
                               !.two.disp = nextDisp, !.two.awaitsA = FALSE,
                               !.two.selDisp = nextSelDisp, !.two.selected = sel]

\* D1 was active at open. Showing D2 parked D1 without moving that
\* marker. Cancel the pending video by choosing D1 as a third input.
\* Its Space is still in view but its own windows have not returned yet.
TwoTurnBack ==
  /\ s.open /\ s.two.origin = "d1" /\ s.active["A"] = "d2"
  /\ s.space = "desk" /\ s.goal = "fA"
  /\ s' = [s EXCEPT !.uSlot["A"] = "d1", !.two.uDisp = "A",
                    !.two.uSelected = s.uFocus["d1"],
                    !.want = "d1", !.goal = "desk", !.two.request = "first",
                    !.two.parkedReturn = "d1", !.two.awaitsA = TRUE,
                    !.two.selDisp = "A", !.two.selected = s.focus["d1"]]

\* Click the empty-desktop box on display `x`: closes overview and moves keyboard to `x`.
TwoClickEmpty(x) ==
  /\ s.open /\ s.cards[x] = {} /\ (x = "A" => s.goal = "none")
  /\ LET leavesKey == Mutant = "other_display_click_leaves_keyboard" /\ x # s.two.disp
         nextDisp == IF leavesKey THEN s.two.disp ELSE x
     IN s' = [s EXCEPT !.uOpen = FALSE, !.open = FALSE, !.busy = TRUE,
                       !.cards = [y \in Displays |-> {}],
                       !.two.uDisp = x, !.two.disp = nextDisp,
                       !.two.awaitsA = IF leavesKey THEN @ ELSE FALSE]

\* Click a window card (tiled, floating, or full-screen) on display `x`.
\* While Display A still slides to another Space, clicks on B still work and win focus
\* (the goal on B survives until the switch on A finishes).
TwoClickCard(x, w) ==
  /\ s.open /\ w \in s.cards[x] /\ (x = "A" => s.goal = "none")
  /\ LET missedFloat ==
           Mutant = "floating_card_on_other_display_loses_keyboard"
             /\ x # s.two.disp /\ w \in s.two.floats
         nextDisp == IF missedFloat THEN s.two.disp ELSE x
         uStop == s.uSlot[x]
         mStop == TwoSlot(s, x)
     IN s' = [s EXCEPT !.uOpen = FALSE, !.open = FALSE, !.busy = TRUE,
                       !.cards = [y \in Displays |-> {}],
                       !.uFocus = IF uStop \in TwoDesktops THEN [@ EXCEPT ![uStop] = w] ELSE @,
                       !.focus = IF mStop \in TwoDesktops /\ ~missedFloat
                                 THEN [@ EXCEPT ![mStop] = w] ELSE @,
                       !.two.uDisp = x, !.two.disp = nextDisp,
                       !.key = w, !.two.delivered = s.goal # "none",
                       !.two.awaitsA = s.two.awaitsA /\
                         (missedFloat \/ (Mutant = "late_space_reclaims_card" /\ x = s.two.disp))]

\* Desktop shortcut (`Input::Desktop`): moves the user's keyboard display (`uDisp`),
\* which Miri reads from `Overview::at()` (`Place.display` = `selDisp`).
TwoShortcut(stop) ==
  /\ s.open /\ s.edits > 0 /\ s.goal = "none"
  /\ stop \in Range(s.uBar[s.two.uDisp]) /\ stop # s.uSlot[s.two.uDisp]
  /\ SpaceOfTwo(stop) = "desk" /\ (s.two.uDisp = "A" => s.space = "desk")
  /\ LET tx == s.two.selDisp
         td == IF tx = s.two.uDisp THEN stop
               ELSE LET other == Without(s.bar[tx], {TwoSlot(s, tx)})
                    IN IF other = <<>> THEN TwoSlot(s, tx) ELSE Head(other)
         nextActive == IF td \in TwoDesktops THEN [s.active EXCEPT ![tx] = td] ELSE s.active
     IN s' = [s EXCEPT !.uSlot[s.two.uDisp] = stop, !.active = nextActive,
                       !.cards = TwoCardsOf(s, s.home, nextActive, s.space),
                       !.busy = TRUE, !.edits = @ - 1,
                       !.two.uSelected = s.uFocus[stop],
                       !.two.disp = tx, !.two.selected = IF td \in s.fs THEN td ELSE s.focus[td]]

\* Click `x` on desktop `d` of display `x` (when `x` has at least two desktops).
TwoCloseDesktop(x, d) ==
  /\ s.open /\ s.edits > 0 /\ s.goal = "none"
  /\ d \in TwoDesktops /\ d \in Range(s.uBar[x])
  /\ Len(SelectSeq(s.uBar[x], LAMBDA e : e \in TwoDesktops)) > 1
  /\ LET desks == SelectSeq(s.uBar[x], LAMBDA e : e \in TwoDesktops)
         heir == HeirOf(desks, d)
         uh == [w \in s.two.wins |-> IF s.uHome[w] = d THEN heir ELSE s.uHome[w]]
         h == [w \in s.two.wins |-> IF s.home[w] = d THEN heir ELSE s.home[w]]
         uFHeir == IF s.uFocus[heir] = "none" THEN s.uFocus[d] ELSE s.uFocus[heir]
         mFHeir == IF s.focus[heir] = "none"
                   THEN (IF Mutant = "close_into_empty_loses_focus" THEN "none" ELSE s.focus[d])
                   ELSE s.focus[heir]
         nextUFocus == [s.uFocus EXCEPT ![heir] = uFHeir]
         nextFocus == [s.focus EXCEPT ![heir] = mFHeir]
         nextUSlot == [s.uSlot EXCEPT ![x] = IF @ = d THEN heir ELSE @]
         \* Moving the pre-overview marker to the heir can select that
         \* strip even when a third desktop is in view.
         wrongHeir == Mutant = "closing_hidden_origin_shows_heir"
                      /\ d = s.two.origin /\ s.active[x] \notin {d, heir}
         nextActive == [s.active EXCEPT ![x] = IF @ = d \/ wrongHeir THEN heir ELSE @]
         nextUBar == [s.uBar EXCEPT ![x] = Without(@, {d})]
         nextBar == [s.bar EXCEPT ![x] = Without(@, {d})]
         nextSel == IF x = s.two.selDisp /\ (d = TwoSlot(s, x) \/ s.two.selected = "none")
                    THEN nextFocus[nextActive[x]] ELSE s.two.selected
         highlight == IF x = s.two.uDisp /\ (d = s.uSlot[x] \/ s.two.uSelected = "none")
                      THEN nextUFocus[nextUSlot[x]] ELSE s.two.uSelected
     IN s' = [s EXCEPT !.uHome = uh, !.home = h,
                       !.uFocus = nextUFocus, !.focus = nextFocus,
                       !.uSlot = nextUSlot, !.active = nextActive,
                       !.uBar = nextUBar, !.bar = nextBar, !.pills = nextBar,
                       !.cards = TwoCardsOf(s, h, nextActive, s.space),
                       !.busy = TRUE, !.edits = @ - 1,
                       !.two.selected = nextSel, !.two.uSelected = highlight]

\* One new window may join an ordinary desktop. Its creation and its focus
\* report are distinct from a report about a window that already existed.
TwoNewWindow(d) ==
  /\ s.open /\ s.edits > 0 /\ "new" \notin s.two.wins
  /\ d \in TwoDesktops /\ d \in Range(s.uBar[DispOfStop(d)])
  /\ s.goal = "none" \/ DispOfStop(d) = "B"
  /\ LET x == DispOfStop(d)
         here == d = s.uSlot[s.two.uDisp]
         select == IF d = TwoSlot(s, s.two.selDisp) THEN Mutant # "new_window_is_ignored"
                   ELSE Mutant = "new_window_elsewhere_steals_selection"
         home == ("new" :> d) @@ s.home
         t == [s EXCEPT !.two.wins = @ \cup {"new"}, !.home = home,
                        !.uHome = ("new" :> d) @@ @,
                        !.uFocus[d] = IF here \/ @ = "none" THEN "new" ELSE @,
                        !.two.uSelected = IF here THEN "new" ELSE @,
                        !.focus[d] = IF select \/ @ = "none" THEN "new" ELSE @,
                        !.two.selected = IF select THEN "new" ELSE @,
                        !.key = IF d = TwoSlot(s, x) THEN "new" ELSE @,
                        !.edits = @ - 1, !.busy = TRUE]
     IN s' = [t EXCEPT !.cards = TwoCardsOf(t, home, t.active, t.space)]

\* Stray macOS / app focus report on ANY stop (hidden desktop, other display, Desktop 1
\* while full-screen is in view, full-screen while Desktop 1 is in view, floating window,
\* or another window on the same desktop) while the overview stays open.
TwoAppReport(w) ==
  /\ s.open /\ s.edits > 0 /\ w \in s.two.wins /\ w # s.key
  /\ LET wStop == s.home[w]
         wx == DispOfStop(wStop)
         curStop == TwoSlot(s, s.two.disp)
         otherDispOrHidden == (wx # s.two.disp) \/ (wStop \in TwoDesktops /\ wStop # s.active[wx])
         sameDispOtherOrFloat ==
           /\ ~otherDispOrHidden
           /\ \/ wStop # curStop
              \/ w \in s.two.floats
              \/ (wStop \in TwoDesktops /\ w # s.focus[wStop])
     IN IF Mutant = "app_report_moves_place_while_open" /\ otherDispOrHidden /\ s.goal = "none"
        THEN LET nextActive == IF wStop \in TwoDesktops THEN [s.active EXCEPT ![wx] = wStop] ELSE s.active
             IN s' = [s EXCEPT !.key = w, !.active = nextActive,
                               !.focus = IF wStop \in TwoDesktops THEN [@ EXCEPT ![wStop] = w] ELSE @,
                               !.cards = TwoCardsOf(s, s.home, nextActive, s.space),
                               !.busy = TRUE, !.edits = @ - 1,
                               !.two.disp = wx, !.two.selDisp = wx, !.two.selected = w]
        ELSE IF Mutant = "stray_focus_on_any_stop_steals_keyboard" /\ sameDispOtherOrFloat /\ s.goal = "none"
        THEN LET nextSpace == IF wx = "A" THEN SpaceOfTwo(wStop) ELSE s.space
                 nextActive == IF wStop \in TwoDesktops THEN [s.active EXCEPT ![wx] = wStop] ELSE s.active
             IN s' = [s EXCEPT !.key = w, !.space = nextSpace, !.active = nextActive,
                               !.focus = IF wStop \in TwoDesktops THEN [@ EXCEPT ![wStop] = w] ELSE @,
                               !.edits = @ - 1]
        ELSE s' = [s EXCEPT !.key = w, !.edits = @ - 1, !.two.missedFocus = TRUE]

\* User intentionally leaves the overview for another app (Cmd-Tab / Spotlight):
\* KeyPanel resigns key -> Left::ForAnotherApp -> follow_macos.
TwoUserSwitchesApp(w) ==
  /\ s.open /\ s.edits > 0 /\ s.goal = "none" /\ w \in s.two.wins
  /\ LET wStop == s.uHome[w]
         wx == DispOfStop(wStop)
         nextSpace == IF wx = "A" THEN SpaceOfTwo(wStop) ELSE s.space
         nextActive == IF wStop \in TwoDesktops THEN [s.active EXCEPT ![wx] = wStop] ELSE s.active
     IN s' = [s EXCEPT !.uOpen = FALSE, !.open = FALSE, !.busy = TRUE,
                       !.cards = [x \in Displays |-> {}],
                       !.space = nextSpace,
                       !.uSlot[wx] = wStop, !.active = nextActive,
                       !.uFocus = IF wStop \in TwoDesktops THEN [@ EXCEPT ![wStop] = w] ELSE @,
                       !.focus = IF wStop \in TwoDesktops THEN [@ EXCEPT ![wStop] = w] ELSE @,
                       !.key = w, !.edits = @ - 1,
                       !.two.uDisp = wx, !.two.disp = wx]

\* Known platform gap (KeyPanel::resign_key, Overview::keeps_keyboard):
\* an unprompted app takes KeyPanel past UNKEYED = 250 ms; AppKit gives no cause, so
\* keeps_keyboard closes the overview without the user asking.
TwoAppStealsKeyboard(w) ==
  /\ Mutant = "app_steals_keyboard"
  /\ s.open /\ s.edits > 0 /\ s.goal = "none" /\ w \in s.two.wins
  /\ s' = [s EXCEPT !.open = FALSE, !.busy = TRUE,
                    !.cards = [x \in Displays |-> {}],
                    !.key = w, !.edits = @ - 1]

\* After closing on A, the user activates another full-screen window on
\* A, outside the requested route. Follow the new choice, including the
\* display marker. A bare report cannot change the requested destination.
TwoChooseThirdSpace ==
  /\ ~s.open /\ s.two.awaitsA /\ s.goal = "fA" /\ s.space = "desk"
  /\ s.two.origin = "b1" /\ "otherVideo" \in s.fs
  /\ s' = [s EXCEPT !.space = "otherVideo", !.goal = "none",
                    !.uSlot["A"] = "otherVideo", !.key = "otherVideo",
                    !.two.disp = IF Mutant = "third_space_keeps_old_display" THEN "B" ELSE "A",
                    !.two.awaitsA = FALSE, !.two.goalWindow = "none", !.two.delivered = TRUE]

\* After A reaches the desktop, select B and use Control-Arrow on A.
\* The destination was already in the row when A arrived. Its request
\* must have been consumed even though only the Space changed then.
TwoControlArrow ==
  /\ s.open /\ s.goal = "none" /\ s.space = "desk" /\ "fA" \in s.fs
  /\ s.two.uDisp = "B" /\ s.two.origin \in {"d1", "fA"} /\ s.active["A"] = "d1"
  /\ LET stale == Mutant = "stale_request_hides_control_arrow" /\ s.two.request = "arrived"
     IN s' = [s EXCEPT !.space = "fA", !.want = "fA", !.busy = TRUE,
                       !.uSlot["A"] = "fA", !.two.uDisp = "A", !.two.uSelected = "fA",
                       !.cards = TwoCardsOf(s, s.home, s.active, "fA"),
                       !.two.disp = IF stale THEN @ ELSE "A",
                       !.two.selDisp = IF stale THEN @ ELSE "A",
                       !.two.selected = IF stale THEN @ ELSE "fA",
                       !.two.request = "first"]

\* Clicking the actual window after picking its card is still the user's
\* choice. KeyboardGoal::adopt_clicked makes that window the goal on B.
TwoClickWindow ==
  /\ ~s.open /\ s.goal = "fA" /\ s.two.request = "first"
  /\ s.two.delivered /\ s.two.uDisp = "B" /\ s.two.disp = "B" /\ ~s.two.awaitsA
  /\ s' = [s EXCEPT !.two.request = "clicked"]

\* At one second, keep waiting without raising a video after the user
\* left A. Still exercise a late focus effect from the original ask
\* while a handoff to B is owed, also after a click on B's window.
TwoAskAgain ==
  /\ s.goal # "none" /\ s.goal # s.space /\ s.two.request \in {"first", "clicked"}
  /\ LET clicked == s.two.request = "clicked"
         skip == ~s.open /\ s.goal = "fA" /\ ~s.two.awaitsA
         repeats == (clicked /\ Mutant = "retry_after_window_click")
                    \/ (~clicked /\ Mutant = "retry_steals_keyboard")
         dropped == clicked /\ Mutant = "click_drops_goal"
     IN \/ /\ skip /\ ~repeats
           /\ s' = [s EXCEPT !.two.request = "skipped"]
        \/ /\ ~skip \/ repeats \/ s.two.delivered
           /\ s' = [s EXCEPT !.two.request = IF skip /\ ~repeats THEN "lateRaise" ELSE "retry",
                             !.key = IF s.goal = "fA" THEN "fA" ELSE @,
                             !.two.delivered = @ /\ (s.goal # "fA" \/ repeats \/ dropped)]

\* B has the final choice. At three seconds the wait ends. Even if A never
\* moves, Miri must give B the keyboard. A delayed answer can still arrive.
TwoTimeout ==
  /\ s.goal # "none" /\ s.two.request \in {"retry", "skipped", "lateRaise"}
  /\ ~s.open /\ ~s.two.awaitsA /\ s.two.disp = "B"
  /\ s' = [s EXCEPT !.two.request = "expired", !.two.delivered = TRUE,
                    !.key = IF Mutant = "timeout_forgets_handoff" THEN @ ELSE TwoMiriFocus(s, "B")]

\* Isolate permanent refusal. B keeps the keyboard but A cannot show the
\* requested stop. Do not change uSlot to excuse the lost destination.
TwoNeverArrives ==
  /\ Mutant = "other_space_never_arrives"
  /\ s.goal # "none" /\ s.two.request = "expired"
  /\ s' = [s EXCEPT !.goal = "none"]

\* The answer may precede or follow the user's next action. A late answer
\* after timeout can move the physical keyboard again.
TwoSpaceArrives ==
  /\ s.goal # "none"
  /\ LET nextSpace == s.goal
         picked == s.two.goalWindow
         returning == s.two.parkedReturn # "none"
         active == IF returning THEN [s.active EXCEPT !["A"] = s.want] ELSE s.active
         skipped == Mutant = "turn_back_keeps_origin_parked" /\ returning
                    /\ ~s.open /\ picked # "none" /\ s.want = s.two.origin
         late == s.two.request = "expired"
         lost == Mutant = "late_desktop_after_timeout_loses_keyboard" /\ nextSpace = "desk"
     IN s' = [s EXCEPT !.space = nextSpace, !.goal = "none",
                       !.active = active,
                       !.two.request = IF s.open /\ s.two.origin = "fA" /\ s.two.uDisp = "A"
                                          /\ nextSpace = "desk" THEN "arrived" ELSE @,
                       !.two.parkedReturn = IF skipped THEN @ ELSE "none",
                       !.cards = IF s.open THEN TwoCardsOf(s, s.home, active, nextSpace) ELSE @,
                       !.two.disp = IF s.two.awaitsA THEN "A" ELSE @,
                       !.focus = IF s.two.awaitsA /\ picked # "none" /\ nextSpace = "desk"
                                 THEN [@ EXCEPT ![active["A"]] = picked] ELSE @,
                       !.key = IF late THEN (IF nextSpace = "desk" THEN "none" ELSE nextSpace) ELSE @,
                       !.two.delivered = @ /\ (~late \/ lost),
                       !.two.awaitsA = FALSE, !.two.goalWindow = "none"]

TwoFinish ==
  /\ s.busy /\ s.goal = "none"
  /\ s' = [s EXCEPT !.busy = FALSE,
                    !.key = IF s.open \/ s.two.delivered THEN @ ELSE TwoMiriFocus(s, s.two.disp)]

(***************************************************************************)
(* Behaviour                                                               *)
(***************************************************************************)

SingleOutside ==
  /\ s.world = "single"
  /\ ~s.calm
  /\ \/ OpenOverview
     \/ CloseOverview
     \/ \E slot \in Desktops \cup Windows : SwipeTo(slot)
     \/ \E slot \in Desktops \cup Windows : ClickPill(slot)
     \/ \E w \in Windows : ClickCard(w)
     \/ \E w \in Windows : ClickOldCardDuringWait(w)
     \/ \E w \in Windows : PickUp(w)
     \/ \E d \in Desktops : DropOn(d)
     \/ LetGo
     \/ AddDesktop
     \/ \E e, f \in Desktops \cup Windows : DragPill(e, f)
     \/ \E d \in Desktops : StartName(d)
     \/ KeepName
     \/ EnterFullScreen
     \/ ExitFullScreen
     \/ SpaceRequestIsLost
     \/ \E w \in Windows : MacMovesTheKeyboard(w)

TwoOutside ==
  /\ s.world = "twoDisplays"
  /\ ~s.calm
  /\ \/ TwoOpen
     \/ TwoClose
     \/ TwoTurnBack
     \/ TwoChooseThirdSpace
     \/ TwoControlArrow
     \/ TwoClickWindow
     \/ TwoPick
     \/ \E x \in Displays, w \in TwoAllWins : TwoSelect(x, w)
     \/ \E x \in Displays, stop \in TwoStops : TwoClickPill(x, stop)
     \/ \E x \in Displays : TwoClickEmpty(x)
     \/ \E x \in Displays, w \in TwoAllWins : TwoClickCard(x, w)
     \/ \E stop \in TwoStops : TwoShortcut(stop)
     \/ \E x \in Displays, d \in TwoDesktops : TwoCloseDesktop(x, d)
     \/ \E d \in TwoDesktops : TwoNewWindow(d)
     \/ \E w \in TwoAllWins : TwoAppReport(w)
     \/ \E w \in TwoAllWins : TwoUserSwitchesApp(w)
     \/ \E w \in TwoAllWins : TwoAppStealsKeyboard(w)

Outside == SingleOutside \/ TwoOutside

\* From this step on, only answers and Miri's own work happen.
AllGoesCalm == ~s.calm /\ s.busy /\ s' = [s EXCEPT !.calm = TRUE]

SingleProgress ==
  /\ s.world = "single"
  /\ \/ SpaceArrives
     \/ AskAgain
     \/ SpaceSwitchGivesUp
     \/ PanelFollows
     \/ Redraw
     \/ Finish

TwoProgress ==
  /\ s.world = "twoDisplays"
  /\ \/ TwoAskAgain
     \/ TwoTimeout
     \/ TwoNeverArrives
     \/ TwoSpaceArrives
     \/ TwoFinish

Progress == SingleProgress \/ TwoProgress

Next == Outside \/ AllGoesCalm \/ Progress
Spec == Init /\ [][Next]_vars /\ WF_vars(s.calm /\ Progress)

(***************************************************************************)
(* Rules                                                                   *)
(***************************************************************************)

\* Miri has no unfinished work.
Settled == ~s.busy

\* D4, D5, D10: the open overview is where the user is, and it shows the windows of that desktop.
\* On an empty desktop it shows no window. On a full-screen Space it is drawn too, and shows that window.
\* Everywhere it draws the whole bar, with a pill for each desktop and for the full-screen window.
OverviewShowsWhereYouAre ==
  (Settled /\ s.open) =>
    IF s.world = "single" THEN
      /\ s.panel = s.space
      /\ s.cards = CardsOf(s.uHome, s.fs, s.uSlot)
      /\ s.pills = s.uBar
    ELSE
      \A x \in Displays :
        /\ s.cards[x] = IF s.uSlot[x] \in s.fs THEN {s.uSlot[x]}
                        ELSE {w \in s.two.wins \ s.fs : s.uHome[w] = s.uSlot[x]}
        /\ s.pills[x] = s.uBar[x]

\* D10: only the user closes the overview. A desktop change, an empty desktop, or macOS does not.
OverviewStaysUntilYouLeave == s.open = s.uOpen

\* D1, D4, D10: every swipe and every click arrives, also on a full-screen Space.
\* Nothing but the user changes the desktop.
\* While open, the display, stop and highlight follow the user's choice.
\* A new window on that stop is selected. A focus report alone changes nothing.
YouAreWhereYouWentTo ==
  /\ Settled =>
       IF s.world = "single" THEN Slot(s) = s.uSlot
       ELSE /\ \A x \in Displays : TwoSlot(s, x) = s.uSlot[x]
            /\ s.two.disp = s.two.uDisp
            /\ s.two.parkedReturn = "none"
  /\ (s.world = "twoDisplays" /\ s.open) =>
       /\ s.two.selDisp = s.two.uDisp
       /\ s.two.selected = s.two.uSelected
       /\ (IF s.two.awaitsA THEN "A" ELSE s.two.disp) = s.two.uDisp
       /\ \A x \in Displays :
            (IF x = "A" /\ s.goal # "none" THEN s.want ELSE TwoSlot(s, x)) = s.uSlot[x]

\* D4, D1: after the overview closes (including when the wait on A expires
\* before any late response), the keyboard is on the display and window the user clicked
\* (tiled, floating, or full-screen), or on the one they left on that desktop (or none if empty).
\* It is never on a hidden window or another display.
\* When they dropped that one on another desktop, it is on its neighbour on the left, or else on the right.
KeyboardIsOnYourWindow ==
  (~s.open /\ (Settled \/ (s.world = "twoDisplays" /\ s.two.request = "expired" /\ s.goal # "none"))) =>
    IF s.world = "single" THEN
      s.key = IF s.uSlot \in Windows THEN s.uSlot ELSE s.uFocus[s.uSlot]
    ELSE
      /\ s.two.disp = s.two.uDisp
      /\ TwoMiriFocus(s, s.two.disp) = TwoExpected(s, s.two.uDisp)
      /\ s.key = TwoExpected(s, s.two.uDisp)

\* D9: a card that the user drops on a desktop is that window, on that desktop. Nothing else moves.
ADroppedCardLandsThere == s.home = s.uHome

\* D9: there is no card in hand without the overview.
ACardInHandNeedsTheOverview == s.held # "none" => s.open

\* D8: each desktop keeps the name the user gave it, wherever its pill goes.
NamesStayWithTheirDesktop == s.names = s.uNames

\* D3, D7, D9: the bar is one list that the user orders, with a slot for each desktop and for the
\* full-screen window. That slot opens directly right of its desktop, and moves only when the user drags it.
BarIsTheUsersBar == s.bar = s.uBar

\* D4, D10: once the user and macOS stop, the overview and the desktop agree with the user.
\* `calm` never becomes false again, so <>[](s.calm => P) says: if they stop, P becomes and stays true.
TheOverviewCatchesUp ==
  <>[](s.calm =>
    Settled /\ (IF s.world = "single" THEN Slot(s) = s.uSlot
                ELSE \A x \in Displays : TwoSlot(s, x) = s.uSlot[x]))

=============================================================================
