------------------------------- MODULE Overview -------------------------------
(***************************************************************************)
(* The window overview with its desktop bar, on one display.               *)
(*                                                                         *)
(* This model is a specification.                                          *)
(* It was written from Sam's decisions (D1 to D16 in the skill) before     *)
(* the code existed, so its rules say what must hold, not what the code    *)
(* does.                                                                   *)
(*                                                                         *)
(* It takes the windows on the desktops as given (VirtualDesktops checks   *)
(* parking) and checks what the user sees and touches in the overview: the *)
(* cards, the pills of the desktop bar, clicks, swipes, drags, and names,  *)
(* also on the Space of a full-screen window.                              *)
(*                                                                         *)
(* The `u...` fields say what the user last asked for.                     *)
(* All other fields are real state of macOS, of Miri, or of the overview.  *)
(* No field records that something went wrong.                             *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANT Mutant  \* "none" is the specification; every other value is one plausible coding mistake.

Mutants == {
  "none",
  "panel_stays_behind",
  "empty_desktop_keeps_old_cards",
  "cards_not_refreshed_after_drop",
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
  "reorder_counts_full_screen_pills",
  "never_asks_again"
}
ASSUME Mutant \in Mutants

Desktops == {"d1", "d2", "d3"}
WindowList == <<"w1", "w2", "w3">>
Windows == {"w1", "w2", "w3"}
Video == "w3"                     \* The only window that goes in and out of full screen.
MaxEdits == 2                     \* Drops, additions, reorders, and renames per trace.

VARIABLE s
vars == <<s>>

Range(q) == {q[i] : i \in 1..Len(q)}
IndexIn(q, e) == CHOOSE i \in 1..Len(q) : q[i] = e
Without(q, E) == SelectSeq(q, LAMBDA e : e \notin E)
DesktopsOf(q) == SelectSeq(q, LAMBDA e : e \in Desktops)
InsertAfter(q, e, new) ==
  LET i == IndexIn(q, e) IN SubSeq(q, 1, i) \o <<new>> \o SubSeq(q, i + 1, Len(q))

\* The slot that the display really shows.
Slot(t) == IF t.space = "desk" THEN t.active ELSE t.space

\* The windows of desktop d that are not in full screen.
On(home, fs, d) == {w \in Windows \ fs : home[w] = d}

\* The cards for a slot. On a full-screen window: its own card, and those of the desktop it came from.
CardsOf(home, fs, slot) ==
  IF slot \in Windows THEN {slot} \cup On(home, fs, home[slot]) ELSE On(home, fs, slot)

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

\* Bar order for a list of desktops: each desktop, then its full-screen window.
RECURSIVE BarFrom(_, _, _)
BarFrom(home, fs, order) ==
  IF order = <<>> THEN <<>>
  ELSE <<Head(order)>> \o (IF fs # {} /\ home[Video] = Head(order) THEN <<Video>> ELSE <<>>)
       \o BarFrom(home, fs, Tail(order))

Init ==
  \E fs \in {{}, {Video}} :
    LET home == [w \in Windows |-> "d1"]
        focus == [d \in Desktops |-> FirstOf(home, fs, d)]
        bar == BarFrom(home, fs, <<"d1", "d2">>)
    IN s = [
      \* The user.
      uOpen |-> FALSE,
      uSlot |-> "d1",
      uFocus |-> focus,
      uHome |-> home,
      uOrder |-> <<"d1", "d2">>,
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
      calm |-> FALSE
    ]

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

OpenOverview ==
  /\ ~s.uOpen /\ ~s.busy
  /\ s' = [s EXCEPT !.uOpen = TRUE, !.open = TRUE, !.panel = s.space, !.busy = TRUE,
                    !.cards = CardsOf(s.home, s.fs, Slot(s)), !.pills = s.bar]

\* Escape, or the shortcut again: the user stays on the desktop that the overview shows now.
CloseOverview ==
  /\ s.open
  /\ s' = Close([s EXCEPT !.uOpen = FALSE])

\* A four-finger swipe or a shortcut, with the overview open or closed.
\* The overview stays open (D10), and it works on a full-screen Space (D4).
SwipeTo(slot) ==
  /\ slot \in Range(s.bar) /\ slot # s.uSlot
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
  /\ LET meant == IF slot \in Range(s.bar) THEN slot ELSE s.uHome[slot]
         taken == IF Mutant = "pill_click_by_position" THEN PillAt(slot) ELSE meant
     IN /\ meant # s.uSlot
        /\ s' = GoTo([s EXCEPT !.uSlot = meant], taken)

\* A click on a card: the overview closes and that window is in front, with the keyboard (D4).
ClickCard(w) ==
  /\ s.open /\ s.panel = s.space /\ s.held = "none" /\ s.field = "none"
  /\ w \in s.cards
  /\ LET u1 == IF w \in s.fs THEN [s EXCEPT !.uOpen = FALSE, !.uSlot = w]
               ELSE [s EXCEPT !.uOpen = FALSE, !.uSlot = s.uHome[w], !.uFocus[s.uHome[w]] = w]
         m == IF w \in s.fs \/ Mutant = "click_focuses_the_remembered_window" THEN u1
              ELSE [u1 EXCEPT !.focus[s.home[w]] = w]
         ignored == Mutant = "full_screen_ignores_clicks" /\ s.space # "desk"
     IN s' = IF ignored THEN Close(u1)
             ELSE GoTo(Close(m), IF w \in s.fs THEN w ELSE s.home[w])

\* The user picks up a card, and drops it on the pill of a desktop (D9).
PickUp(w) ==
  /\ s.open /\ s.panel = s.space /\ s.held = "none" /\ s.field = "none" /\ s.edits > 0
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
  /\ "d3" \notin Range(s.uOrder)
  /\ s' = Edited([s EXCEPT !.uOrder = Append(@, "d3"),
                    !.bar = IF Mutant = "add_goes_after_the_current_desktop"
                            THEN InsertAfter(@, s.active, "d3") ELSE Append(@, "d3")])

\* The user drags the pill of desktop d to the place of desktop e (D7).
\* A full-screen pill between them goes along with its desktop.
DragPill(d, e) ==
  /\ s.open /\ s.panel = s.space /\ s.held = "none" /\ s.field = "none" /\ s.edits > 0
  /\ s.pills = s.bar /\ d # e /\ {d, e} \subseteq Range(s.uOrder)
  /\ LET Moved(q, i, j) ==
           LET rest == Without(q, {q[i]}) IN SubSeq(rest, 1, j - 1) \o <<q[i]>> \o SubSeq(rest, j, Len(rest))
         order == Moved(s.uOrder, IndexIn(s.uOrder, d), IndexIn(s.uOrder, e))
         \* The mistake: a position in the bar, which counts full-screen pills, used as a desktop number.
         j == IndexIn(s.bar, e)
         counted == Moved(s.uOrder, IndexIn(s.uOrder, d), IF j > Len(s.uOrder) THEN Len(s.uOrder) ELSE j)
     IN s' = Edited([s EXCEPT !.uOrder = order,
               !.bar = BarFrom(s.home, s.fs,
                         IF Mutant = "reorder_counts_full_screen_pills" THEN counted ELSE order)])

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

\* The video enters full screen, right of its desktop. Only with the overview closed.
EnterFullScreen ==
  /\ ~s.open /\ ~s.busy /\ s.fs = {}
  /\ s.space = "desk" /\ s.home[Video] = s.active
  /\ LET d == s.active IN
     s' = [s EXCEPT !.fs = {Video}, !.space = Video, !.key = Video, !.uSlot = Video, !.want = Video,
                    !.bar = InsertAfter(@, d, Video),
                    !.uFocus[d] = IF @ = Video THEN Neighbour(s.uHome, {Video}, d, Video) ELSE @,
                    !.focus[d] = IF @ = Video THEN Neighbour(s.home, {Video}, d, Video) ELSE @]

\* The video leaves full screen by itself, at any time: during a drag, while the user types a name,
\* or while Miri is on its way to it.
\* Its pill goes away, and if the user was on it, the user is on its desktop now.
ExitFullScreen ==
  /\ s.fs # {}
  /\ LET d == s.uHome[Video]
         watching == s.uSlot = Video
         t == [s EXCEPT !.fs = {}, !.bar = Without(@, {Video}), !.busy = TRUE,
                        !.space = IF @ = Video THEN "desk" ELSE @,
                        !.goal = IF @ = Video \/ s.space = Video THEN "none" ELSE @,
                        !.uSlot = IF watching THEN d ELSE @,
                        !.uFocus[d] = IF watching \/ @ = "none" THEN Video ELSE @,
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

SpaceOf(slot) == IF slot \in Windows THEN slot ELSE "desk"

\* The request was lost: ask macOS again.
AskAgain ==
  /\ Mutant # "never_asks_again"
  /\ s.busy /\ s.goal = "none" /\ s.space # SpaceOf(s.want)
  /\ s' = [s EXCEPT !.goal = SpaceOf(s.want)]

PanelFollows ==
  /\ Mutant # "panel_stays_behind"
  /\ s.open /\ s.panel # s.space
  /\ s' = [s EXCEPT !.panel = s.space]

\* The overview draws the cards of the slot Miri is going to, without waiting for macOS.
FreshCards ==
  LET now == CardsOf(s.home, s.fs, s.want)
  IN IF Mutant = "empty_desktop_keeps_old_cards" /\ now = {} THEN s.cards
     ELSE IF Mutant = "cards_not_refreshed_after_drop" /\ s.edits < MaxEdits THEN s.cards
     ELSE now
Redraw ==
  /\ s.open
  /\ s.cards # FreshCards \/ s.pills # s.bar
  /\ s' = [s EXCEPT !.cards = FreshCards, !.pills = s.bar]

Finish ==
  /\ s.busy /\ s.goal = "none" /\ s.space = SpaceOf(s.want)
  /\ s.open => /\ s.panel = s.space \/ Mutant = "panel_stays_behind"
               /\ s.cards = FreshCards /\ s.pills = s.bar
  /\ s' = [s EXCEPT !.busy = FALSE,
                    !.key = IF s.open \/ Mutant = "close_keeps_old_focus" THEN @ ELSE KeyFor(s)]

(***************************************************************************)
(* Behaviour                                                               *)
(***************************************************************************)

Outside ==
  /\ ~s.calm
  /\ \/ OpenOverview
     \/ CloseOverview
     \/ \E slot \in Desktops \cup Windows : SwipeTo(slot)
     \/ \E slot \in Desktops \cup Windows : ClickPill(slot)
     \/ \E w \in Windows : ClickCard(w)
     \/ \E w \in Windows : PickUp(w)
     \/ \E d \in Desktops : DropOn(d)
     \/ LetGo
     \/ AddDesktop
     \/ \E d, e \in Desktops : DragPill(d, e)
     \/ \E d \in Desktops : StartName(d)
     \/ KeepName
     \/ EnterFullScreen
     \/ ExitFullScreen
     \/ SpaceRequestIsLost
     \/ \E w \in Windows : MacMovesTheKeyboard(w)

\* From this step on, only answers and Miri's own work happen.
AllGoesCalm == ~s.calm /\ s.busy /\ s' = [s EXCEPT !.calm = TRUE]

Progress ==
  \/ SpaceArrives
  \/ AskAgain
  \/ PanelFollows
  \/ Redraw
  \/ Finish

Next == Outside \/ AllGoesCalm \/ Progress
Spec == Init /\ [][Next]_vars /\ WF_vars(s.calm /\ Progress)

(***************************************************************************)
(* Rules                                                                   *)
(***************************************************************************)

\* Miri has no unfinished work.
Settled == ~s.busy

\* D4, D5, D10: the open overview is where the user is, and it shows the windows of that desktop.
\* On an empty desktop it shows no window. On a full-screen Space it is drawn too.
OverviewShowsWhereYouAre ==
  (Settled /\ s.open) =>
    /\ s.panel = s.space
    /\ s.cards = CardsOf(s.uHome, s.fs, s.uSlot)

\* D10: only the user closes the overview. A desktop change, an empty desktop, or macOS does not.
OverviewStaysUntilYouLeave == s.open = s.uOpen

\* D1, D4, D10: every swipe and every click arrives, also on a full-screen Space.
\* Nothing but the user changes the desktop.
YouAreWhereYouWentTo == Settled => Slot(s) = s.uSlot

\* D4, D1: after the overview closes, the keyboard is on the window the user clicked,
\* or on the one they left on that desktop. It is never on a hidden window.
\* When they dropped that one on another desktop, it is on its neighbour on the left, or else on the right.
KeyboardIsOnYourWindow ==
  (Settled /\ ~s.open) =>
    s.key = IF s.uSlot \in Windows THEN s.uSlot ELSE s.uFocus[s.uSlot]

\* D9: a card that the user drops on a desktop is that window, on that desktop. Nothing else moves.
ADroppedCardLandsThere == s.home = s.uHome

\* D9: there is no card in hand without the overview.
ACardInHandNeedsTheOverview == s.held # "none" => s.open

\* D8: each desktop keeps the name the user gave it, wherever its pill goes.
NamesStayWithTheirDesktop == s.names = s.uNames

\* D3, D7, D9: the bar has the user's desktops in the user's order,
\* and a full-screen window directly after its desktop.
BarIsTheUsersBar == s.bar = BarFrom(s.uHome, s.fs, s.uOrder)

\* D4, D10: once the user and macOS stop, the overview and the desktop agree with the user.
\* `calm` never becomes false again, so <>[](s.calm => P) says: if they stop, P becomes and stays true.
TheOverviewCatchesUp == <>[](s.calm => Settled /\ Slot(s) = s.uSlot)

=============================================================================
