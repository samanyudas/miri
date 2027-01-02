#!/usr/bin/env python3
"""Model-check Paneru state-machine TLA+ specs with TLC.

The steps and the meaning of each result are in .claude/skills/verify-paneru-invariants/SKILL.md.
Reuses the pinned Temurin 21 JRE and tla2tools 1.7.4 jar cached by
scripts/tlc_runner.py in ~/.cache/miri/verification.
"""
import argparse
import concurrent.futures
import os
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import tlc_runner  # noqa: E402

ROOT = tlc_runner.ROOT
DISTINCT_STATES_RE = tlc_runner.DISTINCT_STATES_RE
parse_shard = tlc_runner.parse_shard
short_trace = tlc_runner.short_trace
full_trace = tlc_runner.full_trace

# Isolate each code gap and the approved rival timeout so two paths breaking
# the same rule cannot mask each other. "none" still checks every rule.
DESKTOP_GAPS = {
    "hold_refuses_cmd_tab": "KeyboardIsWhereTheUserIs",
    "missed_departure": "EachDisplayShowsItsSlot",
    "confirmation_ends_hold": "KeyboardIsWhereTheUserIs",
    "park_after_last_look": "StoppedMeansEverythingIsBack",
    "rescue_runs_out_of_time": "StoppedMeansEverythingIsBack",
    "clash_exhausts_retries": "StoppedMeansEverythingIsBack",
    "rival_runs_out_of_time": "StoppedMeansEverythingIsBack",
    "rival_during_startup": "StoppedMeansEverythingIsBack",
    "surrounded_display": "TheScreenBecomesRight",
    "deferred_exit_space_destroyed_first": "EachDisplayShowsItsSlot",
    "mac_keeps_both_spaces": "EveryWindowIsOnItsDesktop",
}

OVERVIEW_GAPS = {
    "other_space_never_arrives": "TheOverviewCatchesUp",
    "space_switch_gives_up": "TheOverviewCatchesUp",
    "app_steals_keyboard": "OverviewStaysUntilYouLeave",
}

WRITER_GAPS = {
    "cancel_leaves_stale_frame": "QuiescentFrameMatchesOS",
    "cancel_skips_exit_restore": "SkippedRequestIsInPlace",
}

MODEL_GAPS = {
    "window-writer": WRITER_GAPS,
    "virtual-desktops": DESKTOP_GAPS,
    "overview": OVERVIEW_GAPS,
}

MODELS = {
    "focus-history": {
        "spec": ROOT / "verification" / "focus-history" / "FocusLifecycle.tla",
        "invariants": [
            "FocusSingletonValid",
            "VisitHistoryWellFormed",
            "BatchNotificationSuppressed",
            "SteppingNeverSwallowsClick",
            "HiddenAppNeverReactivated",
            "CloseFocusesVisibleSurvivor",
        ],
        "properties": [],
        "findings_on_none": set(),
        "mutants": [
            ("stale_stepping", "breaks:SteppingNeverSwallowsClick"),
            ("per_entity_hide", "breaks:HiddenAppNeverReactivated"),
            ("no_floating_survivor", "breaks:CloseFocusesVisibleSurvivor"),
            ("forget_keeps_intermediate_stepping", "breaks:SteppingNeverSwallowsClick"),
            ("non_step_keeps_stepping", "breaks:SteppingNeverSwallowsClick"),
        ],
    },
    "window-writer": {
        "spec": ROOT / "verification" / "window-writer" / "WindowWriter.tla",
        "invariants": [
            "NoLostWorkOnRetire",
            "FinishOncePerWriteBurst",
            "FlushImpliesQuiescent",
            "RetryPreservesAppliedFrom",
            "ExternalReadClearsSizeLimited",
            "QuiescentFrameMatchesOS",
            "SkippedRequestIsInPlace",
        ],
        "properties": [],
        "findings_on_none": set(),
        "mutants": [
            *((path, f"breaks:{rule}") for path, rule in WRITER_GAPS.items()),
            ("retire_without_lock", "breaks:NoLostWorkOnRetire"),
            ("finish_without_write", "breaks:FinishOncePerWriteBurst"),
            ("flush_ignores_questions", "breaks:FlushImpliesQuiescent"),
            ("stale_retry_from", "breaks:RetryPreservesAppliedFrom"),
            ("keep_size_limited", "breaks:ExternalReadClearsSizeLimited"),
            ("drop_retry_unanswered", "breaks:QuiescentFrameMatchesOS"),
            ("skip_rolled_back_frame", "breaks:SkippedRequestIsInPlace"),
            ("skip_after_stale_read", "breaks:SkippedRequestIsInPlace"),
            ("clear_unanswered_on_matching_read", "breaks:SkippedRequestIsInPlace"),
            ("clear_on_matching_fifo_read", "breaks:SkippedRequestIsInPlace"),
        ],
    },
    "capture-access": {
        "spec": ROOT / "verification" / "capture-access" / "CaptureAccess.tla",
        "invariants": [
            "NoSliceCaptureAfterRefusal",
            "NoCoverCaptureAfterRefusal",
            "NoOverviewCaptureAfterRefusal",
            "NoOverviewCaptureWithoutAccess",
            "OverviewClearsAllPanelsWithoutPreviews",
            "RefusalClearsSliceQueue",
            "RefusedStandsAcrossPreflightFlap",
            "StaleRefusalNeverPoisonsFreshEpoch",
            "OverviewStaleRefusalNeverPoisonsFreshEpoch",
        ],
        "properties": [
            "OverviewRevocationEventuallyClears",
        ],
        "findings_on_none": {
            "NoOverviewCaptureAfterRefusal",
            "OverviewStaleRefusalNeverPoisonsFreshEpoch",
        },
        "mutants": [
            ("fix_all", "all_hold"),
            ("renewal_ignores_refusal", "breaks:NoSliceCaptureAfterRefusal"),
            ("slice_preflight_flap", "breaks:RefusedStandsAcrossPreflightFlap"),
            ("cover_preflight_flap", "breaks:NoCoverCaptureAfterRefusal"),
            ("drop_delayed_slice_refusal", "breaks:NoSliceCaptureAfterRefusal"),
            ("drop_delayed_cover_refusal", "breaks:NoCoverCaptureAfterRefusal"),
            ("drop_slice_refusal_when_off", "breaks:NoSliceCaptureAfterRefusal"),
            ("drop_cover_refusal_when_off", "breaks:NoCoverCaptureAfterRefusal"),
            ("keep_reload_flag_on_refusal", "breaks:NoCoverCaptureAfterRefusal"),
            ("stale_refusal_poisons_epoch", "breaks:StaleRefusalNeverPoisonsFreshEpoch"),
            ("skip_recheck_before_capture", "breaks:NoOverviewCaptureWithoutAccess"),
            ("skip_recheck_on_scroll_settle", "breaks:NoOverviewCaptureWithoutAccess"),
            ("skip_recheck_on_desktop_switch", "breaks:NoOverviewCaptureWithoutAccess"),
            ("keep_beside_photos_on_drop", "breaks:OverviewClearsAllPanelsWithoutPreviews"),
            ("late_photo_installs_after_drop", "breaks:OverviewClearsAllPanelsWithoutPreviews"),
            ("skip_idle_revocation_recheck", "breaks:OverviewRevocationEventuallyClears"),
        ],
    },
    "cover-morph": {
        "spec": ROOT / "verification" / "cover-morph" / "CoverMorph.tla",
        "invariants": [
            "NeverUnveilWiderThanPresented",
            "StaleAskNeverInstalls",
            "NoPendingWithoutAccess",
            "RefusedMaximizeNeverMovesTowardRejectedWidth",
            "WaitingPicturesRest",
            "CoverOverlayMatchesStage",
        ],
        "properties": ["CoverEventuallyDrops"],
        "findings_on_none": set(),
        "mutants": [
            ("unveil_before_width_fits", "breaks:NeverUnveilWiderThanPresented"),
            ("stale_turn_generation_installs", "breaks:StaleAskNeverInstalls"),
            ("keep_pending_on_retitle", "breaks:StaleAskNeverInstalls"),
            ("keep_pending_on_turn", "breaks:StaleAskNeverInstalls"),
            ("keep_pending_on_refusal", "breaks:NoPendingWithoutAccess"),
            ("ignore_refusing_wait", "breaks:RefusedMaximizeNeverMovesTowardRejectedWidth"),
            ("turn_waiting_from_target", "breaks:RefusedMaximizeNeverMovesTowardRejectedWidth"),
            ("turn_maximize_without_waiting", "breaks:RefusedMaximizeNeverMovesTowardRejectedWidth"),
            ("unveil_while_waiting", "breaks:WaitingPicturesRest"),
            ("wedge_on_refused_wait", "breaks:CoverEventuallyDrops"),
            ("drop_landing_timeout", "breaks:CoverEventuallyDrops"),
            ("orphan_cover_on_abort", "breaks:CoverOverlayMatchesStage"),
        ],
    },
    "swipe-settle": {
        "spec": ROOT / "verification" / "swipe-settle" / "SwipeSettle.tla",
        "invariants": [
            "NoOvershootOrDriftOnCancel",
            "CancelRestoresAnchorAndFocus",
            "ScrollHasOneOwnerAndBalancedEnd",
            "HeldFingersNeverFlick",
        ],
        "properties": [
            "SettlingEventuallyIdle",
        ],
        # Each known path also runs alone. All other transitions must
        # satisfy these same rules together in the fix_all reference.
        "findings_on_none": {
            "CancelRestoresAnchorAndFocus",
            "ScrollHasOneOwnerAndBalancedEnd",
            "HeldFingersNeverFlick",
        },
        "mutants": [
            ("fix_all", "all_hold"),
            ("earlier_cancel_refocuses_new_strip", "breaks:CancelRestoresAnchorAndFocus"),
            ("drop_held_fingers_timeout", "breaks:SettlingEventuallyIdle"),
            ("wedge_settle_ease", "breaks:SettlingEventuallyIdle"),
            ("keep_manual_offset_on_swipe", "breaks:NoOvershootOrDriftOnCancel"),
            ("orphan_cover_swipe_on_cancel", "breaks:NoOvershootOrDriftOnCancel"),
            ("keep_scrolling_on_keyboard_reposition", "breaks:NoOvershootOrDriftOnCancel"),
            ("stale_anchor_on_cancel", "breaks:CancelRestoresAnchorAndFocus"),
            ("unclamped_anchor_on_cancel", "breaks:CancelRestoresAnchorAndFocus"),
            ("unclamped_land_on_space_switch", "breaks:CancelRestoresAnchorAndFocus"),
            ("dropped_lift_merges_next_swipe", "breaks:CancelRestoresAnchorAndFocus"),
            ("instant_settle_drops_cancel", "breaks:CancelRestoresAnchorAndFocus"),
            ("cancel_after_animated_land_dropped", "breaks:CancelRestoresAnchorAndFocus"),
            ("retouch_after_settle_resets_anchor", "breaks:CancelRestoresAnchorAndFocus"),
            ("cancel_hits_earlier_strip_after_vertical", "breaks:CancelRestoresAnchorAndFocus"),
            ("cancel_hits_other_strip", "breaks:CancelRestoresAnchorAndFocus"),
            ("other_strip_landing_clobbers_note", "breaks:CancelRestoresAnchorAndFocus"),
            ("outside_focus_drops_note", "breaks:CancelRestoresAnchorAndFocus"),
            ("reuse_landing_focus", "breaks:CancelRestoresAnchorAndFocus"),
            ("remember_unrequested_focus", "breaks:CancelRestoresAnchorAndFocus"),
            ("unrelated_command_drops_note", "breaks:CancelRestoresAnchorAndFocus"),
            ("reload_resumes_old_count", "breaks:CancelRestoresAnchorAndFocus"),
            ("replace_note_after_held_landing", "breaks:CancelRestoresAnchorAndFocus"),
            ("delayed_retouch_starts_new_swipe", "breaks:CancelRestoresAnchorAndFocus"),
            ("cancel_in_landing_focus_frame", "breaks:CancelRestoresAnchorAndFocus"),
            ("scroll_before_replacement_touches", "breaks:ScrollHasOneOwnerAndBalancedEnd"),
            ("lost_lift_keeps_held_velocity", "breaks:HeldFingersNeverFlick"),
            ("cancel_lands_like_lift", "breaks:CancelRestoresAnchorAndFocus"),
            ("cancel_ignores_earlier_focus", "breaks:CancelRestoresAnchorAndFocus"),
            ("same_batch_cancel_aborts_settle", "breaks:CancelRestoresAnchorAndFocus"),
            ("lift_and_cancel_in_batch_aborts_settle", "breaks:CancelRestoresAnchorAndFocus"),
            ("double_cancel_in_batch_aborts_settle", "breaks:CancelRestoresAnchorAndFocus"),
            ("lift_in_cancel_batch_drops_cancel", "breaks:CancelRestoresAnchorAndFocus"),
            ("cancel_never_settles", "breaks:SettlingEventuallyIdle"),
            ("all_lift_after_hold_flicks", "breaks:HeldFingersNeverFlick"),
            ("swallow_app_scroll_end", "breaks:ScrollHasOneOwnerAndBalancedEnd"),
            ("stale_claim_steals_app_momentum", "breaks:ScrollHasOneOwnerAndBalancedEnd"),
            ("persistent_palm_steals_two_finger_scroll", "breaks:ScrollHasOneOwnerAndBalancedEnd"),
        ],
    },
    "virtual-desktops": {
        "spec": ROOT / "verification" / "virtual-desktops" / "VirtualDesktops.tla",
        "invariants": [
            "EachDesktopKeepsItsFocus",
            "CommandsFollowTheKeyboard",
            "ParkedUntilSeen",
            "OnScreenQueryExcludesHidden",
            "NoHiddenWindowShows",
            "TheDesktopIsAsYouLeftIt",
            "KeyboardIsWhereTheUserIs",
            "EachDisplayShowsItsSlot",
            "FullScreenSlotsStayWhereYouPutThem",
            "DesktopsStayUntilClosed",
            "DesktopsKeepTheUsersOrder",
            "EveryWindowIsOnItsDesktop",
            "StoppedMeansEverythingIsBack",
            "RivalMovesOnlyParked",
            "StartupQuitKeepsSavedLayout",
        ],
        "properties": [
            "FloatingWindowComesBack",
            "TheScreenBecomesRight",
            "EveryWindowComesBack",
            "HiddenWindowsAreLeftAlone",
            "ChangesReachTheDisk",
        ],
        "findings_on_none": set(),
        "mutants": [
            *((path, f"breaks:{rule}") for path, rule in DESKTOP_GAPS.items()),
            ("forget_park_on_request", "breaks:ParkedUntilSeen"),
            ("return_loses_keyboard", "breaks:KeyboardIsWhereTheUserIs"),
            ("invisible_helper_takes_focus", "breaks:CommandsFollowTheKeyboard"),
            ("finder_answer_ignored", "breaks:KeyboardIsWhereTheUserIs"),
            # Preserve the eight regression paths from aaf55907 / Swift 2919ae63.
            ("close_stops_retry", "breaks:TheScreenBecomesRight"),
            ("incoming_focus_overwrites_source", "breaks:EachDesktopKeepsItsFocus"),
            ("follow_saves_centre", "breaks:KeyboardIsWhereTheUserIs"),
            ("hidden_close_keeps_old_view", "breaks:TheDesktopIsAsYouLeftIt"),
            ("empty_display_keeps_command_target", "breaks:CommandsFollowTheKeyboard"),
            ("same_display_keeps_other_space_target", "breaks:CommandsFollowTheKeyboard"),
            ("float_ignores_space", "breaks:CommandsFollowTheKeyboard"),
            ("float_ignores_display", "breaks:CommandsFollowTheKeyboard"),
            ("empty_strip_drops_visible_float", "breaks:CommandsFollowTheKeyboard"),
            ("float_loses_park", "breaks:FloatingWindowComesBack"),
            ("late_video_takes_keyboard", "breaks:KeyboardIsWhereTheUserIs"),
            ("closed_video_leaves_gap", "breaks:EveryWindowIsOnItsDesktop"),
            ("transient_display_takes_keyboard", "breaks:KeyboardIsWhereTheUserIs"),
            ("arrival_steals_keyboard", "breaks:KeyboardIsWhereTheUserIs"),
            ("retry_after_display_choice", "breaks:KeyboardIsWhereTheUserIs"),
            ("dock_return_during_hold", "breaks:EachDisplayShowsItsSlot"),
            ("rival_skips_cleanup", "breaks:StoppedMeansEverythingIsBack"),
            ("rival_moves_every_window", "breaks:RivalMovesOnlyParked"),
            ("minimized_exit_checks_selection", "breaks:StoppedMeansEverythingIsBack"),
            ("rescue_misses_frame", "breaks:StoppedMeansEverythingIsBack"),
            ("add_stays_behind", "breaks:EachDisplayShowsItsSlot"),
            ("empty_heir_resets_view", "breaks:TheDesktopIsAsYouLeftIt"),
            ("query_includes_parked", "breaks:OnScreenQueryExcludesHidden"),
            ("cancel_replays_parked_note", "breaks:TheScreenBecomesRight"),
            ("skip_side_parking", "breaks:TheScreenBecomesRight"),
            ("empty_desktop_skips_parking", "breaks:NoHiddenWindowShows"),
            ("no_shield", "breaks:NoHiddenWindowShows"),
            ("check_at_once", "breaks:NoHiddenWindowShows"),
            ("lift_at_the_check", "breaks:NoHiddenWindowShows"),
            ("background_exit_not_parked", "breaks:NoHiddenWindowShows"),
            ("sent_window_not_parked", "breaks:NoHiddenWindowShows"),
            ("recentre_on_return", "breaks:TheDesktopIsAsYouLeftIt"),
            ("adopt_focus_during_switch", "breaks:KeyboardIsWhereTheUserIs"),
            ("click_lost_in_switch", "breaks:KeyboardIsWhereTheUserIs"),
            ("empty_desktop_keeps_old_focus", "breaks:KeyboardIsWhereTheUserIs"),
            ("focus_takes_the_next_column", "breaks:KeyboardIsWhereTheUserIs"),
            ("leaving_full_screen_needs_a_window", "breaks:EachDisplayShowsItsSlot"),
            ("exit_stays_on_last_desktop", "breaks:EachDisplayShowsItsSlot"),
            ("switch_moves_every_display", "breaks:EachDisplayShowsItsSlot"),
            ("start_shows_first_desktop", "breaks:EachDisplayShowsItsSlot"),
            ("start_leaves_full_screen", "breaks:EachDisplayShowsItsSlot"),
            ("reorder_keeps_active_position", "breaks:EachDisplayShowsItsSlot"),
            ("full_screen_goes_to_the_end", "breaks:FullScreenSlotsStayWhereYouPutThem"),
            ("reorder_takes_full_screen_along", "breaks:FullScreenSlotsStayWhereYouPutThem"),
            ("full_screen_slot_cannot_be_dragged", "breaks:FullScreenSlotsStayWhereYouPutThem"),
            ("start_ignores_full_screen", "breaks:FullScreenSlotsStayWhereYouPutThem"),
            ("start_forgets_the_dragged_place", "breaks:FullScreenSlotsStayWhereYouPutThem"),
            ("unknown_full_screen_goes_to_the_end", "breaks:FullScreenSlotsStayWhereYouPutThem"),
            ("unknown_full_screen_goes_to_desktop_1", "breaks:FullScreenSlotsStayWhereYouPutThem"),
            ("reap_empty_on_leave", "breaks:DesktopsStayUntilClosed"),
            ("start_drops_empty_desktops", "breaks:DesktopsStayUntilClosed"),
            ("unplug_forgets_empty_desktops", "breaks:DesktopsStayUntilClosed"),
            ("unplugged_empty_desktop_is_hidden", "breaks:DesktopsStayUntilClosed"),
            ("single_unplug_keeps_desktop_2", "breaks:DesktopsStayUntilClosed"),
            ("several_unplug_joins", "breaks:DesktopsStayUntilClosed"),
            ("empty_space_stays_in_view", "breaks:EachDisplayShowsItsSlot"),
            ("replug_prefers_width_to_recency", "breaks:KeyboardIsWhereTheUserIs"),
            ("quit_saves_partial_restore", "breaks:StartupQuitKeepsSavedLayout"),
            ("one_desktop_display_loses_its_home", "breaks:DesktopsStayUntilClosed"),
            ("returning_display_keeps_folded_desktops", "breaks:DesktopsStayUntilClosed"),
            ("start_skips_placing_rows", "breaks:TheDesktopIsAsYouLeftIt"),
            ("deferred_return_never_happens", "breaks:DesktopsStayUntilClosed"),
            ("last_desktop_closes", "breaks:DesktopsStayUntilClosed"),
            ("start_sorts_desktops", "breaks:DesktopsKeepTheUsersOrder"),
            ("unplugged_desktops_go_first", "breaks:DesktopsKeepTheUsersOrder"),
            ("close_drops_windows", "breaks:EveryWindowIsOnItsDesktop"),
            ("close_sends_windows_right", "breaks:EveryWindowIsOnItsDesktop"),
            ("closed_windows_go_first", "breaks:EveryWindowIsOnItsDesktop"),
            ("sent_window_goes_first", "breaks:EveryWindowIsOnItsDesktop"),
            ("exit_goes_to_the_desktop_beside_its_slot", "breaks:EveryWindowIsOnItsDesktop"),
            ("reorder_keeps_home_position", "breaks:EveryWindowIsOnItsDesktop"),
            ("stop_forgets_hidden_desktops", "breaks:StoppedMeansEverythingIsBack"),
            ("rescue_trusts_the_screen", "breaks:StoppedMeansEverythingIsBack"),
            ("rescue_uses_the_main_display", "breaks:StoppedMeansEverythingIsBack"),
            ("no_second_look", "breaks:TheScreenBecomesRight"),
            ("second_look_forgets_the_scroll", "breaks:TheScreenBecomesRight"),
            ("shield_waits_for_every_app", "breaks:TheScreenBecomesRight"),
            ("shield_loses_its_clock", "breaks:TheScreenBecomesRight"),
            ("rescue_tries_once", "breaks:EveryWindowComesBack"),
            ("fight_the_corner", "breaks:HiddenWindowsAreLeftAlone"),
            ("save_only_on_quit", "breaks:ChangesReachTheDisk"),
        ],
    },
    "overview": {
        "spec": ROOT / "verification" / "overview" / "Overview.tla",
        "invariants": [
            "OverviewShowsWhereYouAre",
            "OverviewStaysUntilYouLeave",
            "YouAreWhereYouWentTo",
            "KeyboardIsOnYourWindow",
            "ADroppedCardLandsThere",
            "ACardInHandNeedsTheOverview",
            "NamesStayWithTheirDesktop",
            "BarIsTheUsersBar",
        ],
        "properties": [
            "TheOverviewCatchesUp",
        ],
        "findings_on_none": set(),
        "mutants": [
            *((path, f"breaks:{rule}") for path, rule in OVERVIEW_GAPS.items()),
            ("panel_stays_behind", "breaks:OverviewShowsWhereYouAre"),
            ("empty_desktop_keeps_old_cards", "breaks:OverviewShowsWhereYouAre"),
            ("cards_not_refreshed_after_drop", "breaks:OverviewShowsWhereYouAre"),
            ("full_screen_shows_no_bar", "breaks:OverviewShowsWhereYouAre"),
            ("full_screen_pill_is_not_drawn", "breaks:OverviewShowsWhereYouAre"),
            ("close_on_space_change", "breaks:OverviewStaysUntilYouLeave"),
            ("close_on_empty_desktop", "breaks:OverviewStaysUntilYouLeave"),
            ("full_screen_ignores_clicks", "breaks:YouAreWhereYouWentTo"),
            ("full_screen_ignores_swipes", "breaks:YouAreWhereYouWentTo"),
            ("follow_focus_while_open", "breaks:YouAreWhereYouWentTo"),
            ("pill_click_by_position", "breaks:YouAreWhereYouWentTo"),
            ("close_keeps_old_focus", "breaks:KeyboardIsOnYourWindow"),
            ("click_focuses_the_remembered_window", "breaks:KeyboardIsOnYourWindow"),
            ("drop_focuses_the_first_column", "breaks:KeyboardIsOnYourWindow"),
            ("drop_by_position", "breaks:ADroppedCardLandsThere"),
            ("drop_sends_the_focused_window", "breaks:ADroppedCardLandsThere"),
            ("close_keeps_the_card_in_hand", "breaks:ACardInHandNeedsTheOverview"),
            ("name_by_position", "breaks:NamesStayWithTheirDesktop"),
            ("add_goes_after_the_current_desktop", "breaks:BarIsTheUsersBar"),
            ("reorder_skips_full_screen_pills", "breaks:BarIsTheUsersBar"),
            ("full_screen_pill_cannot_be_dragged", "breaks:BarIsTheUsersBar"),
            ("reorder_takes_full_screen_along", "breaks:BarIsTheUsersBar"),
            ("never_asks_again", "breaks:TheOverviewCatchesUp"),
            ("click_old_cards_during_space_switch", "breaks:OverviewStaysUntilYouLeave"),
            ("other_display_click_leaves_keyboard", "breaks:KeyboardIsOnYourWindow"),
            ("app_report_moves_place_while_open", "breaks:YouAreWhereYouWentTo"),
            ("close_into_empty_loses_focus", "breaks:KeyboardIsOnYourWindow"),
            ("closing_hidden_origin_shows_heir", "breaks:YouAreWhereYouWentTo"),
            ("turn_back_keeps_origin_parked", "breaks:YouAreWhereYouWentTo"),
            ("third_space_keeps_old_display", "breaks:KeyboardIsOnYourWindow"),
            ("pending_pill_skips_sync", "breaks:KeyboardIsOnYourWindow"),
            ("timeout_forgets_handoff", "breaks:KeyboardIsOnYourWindow"),
            ("retry_steals_keyboard", "breaks:KeyboardIsOnYourWindow"),
            ("late_desktop_after_timeout_loses_keyboard", "breaks:KeyboardIsOnYourWindow"),
            ("new_window_is_ignored", "breaks:KeyboardIsOnYourWindow"),
            ("new_window_elsewhere_steals_selection", "breaks:YouAreWhereYouWentTo"),
            ("pending_selection_ignored", "breaks:YouAreWhereYouWentTo"),
            ("late_space_reclaims_card", "breaks:KeyboardIsOnYourWindow"),
            ("return_forgets_pending_pick", "breaks:KeyboardIsOnYourWindow"),
            ("in_view_pill_keeps_old_selection", "breaks:KeyboardIsOnYourWindow"),
            ("stray_focus_on_any_stop_steals_keyboard", "breaks:KeyboardIsOnYourWindow"),
            ("floating_card_on_other_display_loses_keyboard", "breaks:KeyboardIsOnYourWindow"),
            ("stale_request_hides_control_arrow", "breaks:YouAreWhereYouWentTo"),
            ("retry_after_window_click", "breaks:KeyboardIsOnYourWindow"),
            ("click_drops_goal", "breaks:KeyboardIsOnYourWindow"),
        ],
    },
    "gesture-arbitration": {
        "spec": ROOT / "verification" / "gesture-arbitration" / "GestureArbitration.tla",
        "invariants": [
            "FourFingersNeverMoveTheStrip",
            "ThreeFingersMoveTheStrip",
            "EachDisplayIsWhereYouSentIt",
            "FourFingersAreOffUntilYouTurnThemOn",
            "DesktopsFollowYourFingers",
            "SlidesFollowTheBar",
            "NoSlideWhenAnimationIsOff",
        ],
        "properties": [
            "OnlyFourFingersMoveTheDesktops",
            "ShortcutsSlide",
            "EveryMotionEnds",
            "TheClashIsNamed",
        ],
        "findings_on_none": {"FourFingersNeverMoveTheStrip", "ThreeFingersMoveTheStrip"},
        "mutants": [
            ("fix_all", "all_hold"),
            ("lose_all_as_fourth_lands", "breaks:FourFingersNeverMoveTheStrip"),
            ("promote_thumb_on_return", "breaks:ThreeFingersMoveTheStrip"),
            ("defer_first_return_delta", "breaks:ThreeFingersMoveTheStrip"),
            ("tail_becomes_a_strip_swipe", "breaks:FourFingersNeverMoveTheStrip"),
            ("flicker_starts_a_new_swipe", "breaks:FourFingersNeverMoveTheStrip"),
            ("late_finger_keeps_the_strip_pulled", "breaks:FourFingersNeverMoveTheStrip"),
            ("momentum_moves_the_strip", "breaks:FourFingersNeverMoveTheStrip"),
            ("edge_swipe_moves_the_strip", "breaks:FourFingersNeverMoveTheStrip"),
            ("three_fingers_wait_forever", "breaks:ThreeFingersMoveTheStrip"),
            ("swipe_uses_the_focused_display", "breaks:EachDisplayIsWhereYouSentIt"),
            ("shortcut_uses_the_pointer", "breaks:EachDisplayIsWhereYouSentIt"),
            ("edge_swipe_wraps_around", "breaks:EachDisplayIsWhereYouSentIt"),
            ("swipe_only_catches_a_slide", "breaks:EachDisplayIsWhereYouSentIt"),
            ("swipe_needs_the_animation", "breaks:EachDisplayIsWhereYouSentIt"),
            ("ignores_the_setting", "breaks:FourFingersAreOffUntilYouTurnThemOn"),
            ("on_by_default", "breaks:FourFingersAreOffUntilYouTurnThemOn"),
            ("fingers_drag_while_turned_off", "breaks:OnlyFourFingersMoveTheDesktops"),
            ("three_fingers_drag_the_desktop_too", "breaks:OnlyFourFingersMoveTheDesktops"),
            ("catch_starts_from_rest", "breaks:DesktopsFollowYourFingers"),
            ("edge_gives_no_resistance", "breaks:DesktopsFollowYourFingers"),
            ("edge_gives_way_backwards", "breaks:DesktopsFollowYourFingers"),
            ("slide_uses_the_macos_space_order", "breaks:SlidesFollowTheBar"),
            ("finger_reveals_the_wrong_side", "breaks:SlidesFollowTheBar"),
            ("shortcut_never_slides", "breaks:ShortcutsSlide"),
            ("ignores_the_animation_setting", "breaks:NoSlideWhenAnimationIsOff"),
            ("fingers_ignore_the_animation_setting", "breaks:NoSlideWhenAnimationIsOff"),
            ("waits_for_the_lift_report", "breaks:EveryMotionEnds"),
            ("edge_stays_pulled", "breaks:EveryMotionEnds"),
            ("clash_is_checked_once", "breaks:TheClashIsNamed"),
            ("palm_blocks_three_fingers", "breaks:ThreeFingersMoveTheStrip"),
            ("drifting_palm_cancels_strip", "breaks:ThreeFingersMoveTheStrip"),
            ("lost_lift_blocks_next_hand", "breaks:ThreeFingersMoveTheStrip"),
            ("late_finger_resets_most", "breaks:FourFingersNeverMoveTheStrip"),
            ("dropped_lift_merges_next_swipe", "breaks:FourFingersNeverMoveTheStrip"),
            ("instant_settle_drops_cancel", "breaks:FourFingersNeverMoveTheStrip"),
            ("three_moves_four_finger_strip", "breaks:ThreeFingersMoveTheStrip"),
            ("five_moves_four_finger_strip", "breaks:FourFingersNeverMoveTheStrip"),
            ("brushing_touch_blocks_three_fingers", "breaks:ThreeFingersMoveTheStrip"),
            ("stationary_extra_cancels_after_flicker", "breaks:ThreeFingersMoveTheStrip"),
            ("resting_blip_ends_swipe", "breaks:ThreeFingersMoveTheStrip"),
            ("persistent_palm_blocks_next_swipe", "breaks:ThreeFingersMoveTheStrip"),
        ],
    },
}

# Alternates between the 2 CI shards: the 1st, 3rd, 5th, and 7th model go to shard 1.
# virtual-desktops takes the most time, so its shard gets the three lightest models.
HEAVY_MODELS_ORDER = (
    "virtual-desktops",
    "gesture-arbitration",
    "capture-access",
    "overview",
    "focus-history",
    "cover-morph",
    "swipe-settle",
    "window-writer",
)


# Specs with a large state graph and a liveness property, and the most TLC workers each may use.
C2_SPEC_WORKERS = {
    "CoverMorph.tla": 4,
    "VirtualDesktops.tla": 2,
    "Overview.tla": 2,
    "GestureArbitration.tla": 2,
    "SwipeSettle.tla": 2,
}


def select_models(shard: tuple[int, int] | None) -> list[str]:
    names = list(MODELS.keys())
    if shard is None:
        return names
    rank = {name: i for i, name in enumerate(HEAVY_MODELS_ORDER)}
    ordered = sorted(names, key=lambda name: (rank.get(name, len(rank)), names.index(name)))
    picked = set(tlc_runner.select_shard(ordered, shard))
    return [name for name in names if name in picked]


def run_tlc(java: str, jar: str, spec: Path, rule: str, kind: str, mutant: str) -> tuple[str, str]:
    invariants = [rule] if kind == "INVARIANT" else []
    properties = [rule] if kind == "PROPERTY" else []
    return run_tlc_rules(java, jar, spec, invariants, properties, mutant)


def run_tlc_rules(
    java: str, jar: str, spec: Path, invariants: list[str], properties: list[str], mutant: str
) -> tuple[str, str]:
    # A liveness run can need the whole state graph, also for a mutant, and gains from C2 + ParallelGC.
    # A run with only invariants usually stops early.
    use_c2 = bool(properties) and spec.name in C2_SPEC_WORKERS
    jvm_flags = tlc_runner.C2_JVM_FLAGS if use_c2 else tlc_runner.JVM_FLAGS
    workers = max(1, min(C2_SPEC_WORKERS[spec.name], os.cpu_count() or 1)) if use_c2 else 1
    verdict, output = tlc_runner.run_tlc_rules(
        java,
        jar,
        spec,
        invariants,
        properties,
        mutant,
        check_deadlock=False,
        jvm_flags=jvm_flags,
        workers=workers,
    )
    # TLC has its own message for a property about single steps ([][...]_vars).
    if verdict == "error" and re.search(r"Action property \w+ is violated", output):
        return "breaks", output
    return verdict, output


def check_all_models(
    java: str,
    jar: str,
    runner=run_tlc_rules,
    single_runner=run_tlc,
    shard: tuple[int, int] | None = None,
):
    """Checks selected models in MODELS, batching Mutant=none rules per model into one TLC JVM."""
    single_jobs = []
    combined_specs = []
    for name in select_models(shard):
        cfg = MODELS[name]
        spec = cfg["spec"]
        rules = [(r, "INVARIANT") for r in cfg["invariants"]] + [
            (r, "PROPERTY") for r in cfg["properties"]
        ]
        # A known counterexample stops TLC. Check it separately so the
        # remaining rules can share one complete exploration.
        findings = cfg["findings_on_none"]
        for r, kind in rules:
            if r in findings:
                single_jobs.append((name, spec, r, kind, "none"))
        remaining = [(r, kind) for r, kind in rules if r not in findings]
        if remaining:
            invariants = [r for r in cfg["invariants"] if r not in findings]
            properties = [r for r in cfg["properties"] if r not in findings]
            combined_specs.append((name, spec, invariants, properties, remaining, "none"))
        for mutant, mode in cfg["mutants"]:
            if mode == "all_hold":
                combined_specs.append((name, spec, cfg["invariants"], cfg["properties"], rules, mutant))
            elif mode.startswith("breaks:"):
                target_rule = mode.split(":", 1)[1]
                kind = "PROPERTY" if target_rule in cfg["properties"] else "INVARIANT"
                single_jobs.append((name, spec, target_rule, kind, mutant))

    results = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
        combined_futures = [
            (
                name,
                spec,
                rules,
                mutant,
                pool.submit(runner, java, jar, spec, invariants, properties, mutant),
            )
            for name, spec, invariants, properties, rules, mutant in combined_specs
        ]
        single_futures = [
            (job, pool.submit(single_runner, java, jar, job[1], job[2], job[3], job[4]))
            for job in single_jobs
        ]

        fallback_entries = []
        for name, spec, rules, mutant, future in combined_futures:
            verdict, output = future.result()
            if verdict == "holds":
                fallback_entries.append(
                    ("ready", [(name, spec, rule, kind, mutant, "holds", output) for rule, kind in rules])
                )
            elif verdict == "error":
                first_rule, first_kind = rules[0]
                fallback_entries.append(
                    ("ready", [(name, spec, first_rule, first_kind, mutant, "error", output)])
                )
            else:
                jobs = [(name, spec, rule, kind, mutant) for rule, kind in rules]
                futs = [
                    (j, pool.submit(single_runner, java, jar, j[1], j[2], j[3], j[4]))
                    for j in jobs
                ]
                fallback_entries.append(("pending", futs))

        for entry_kind, payload in fallback_entries:
            if entry_kind == "ready":
                results.extend(payload)
            else:
                for j, f in payload:
                    results.append((*j, *f.result()))

        for job, future in single_futures:
            results.append((*job, *future.result()))
    return results


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--traces", action="store_true", help="print state values for every counterexample step")
    parser.add_argument("--summary-md", type=Path, help="append a Markdown verification summary table to this path")
    parser.add_argument("--shard", help="run only shard K/N of the models (for example 1/2)")
    args = parser.parse_args()

    try:
        shard = parse_shard(args.shard)
    except ValueError as error:
        parser.error(str(error))

    java, jar = tlc_runner.tools()
    selected_models = select_models(shard)
    results = check_all_models(java, jar, shard=shard)

    unexpected = False
    summary_rows: list[str] = []
    for model_name in selected_models:
        cfg = MODELS[model_name]
        print(f"\n=== {model_name} ({cfg['spec'].name}) ===")
        states_printed = False
        distinct_states = "?"
        rules_ok = 0
        findings_seen = 0
        rules_total = len(cfg["invariants"]) + len(cfg["properties"])
        mutants_ok = 0
        gaps = MODEL_GAPS.get(model_name, {})
        mutants_total = sum(1 for path, mode in cfg["mutants"] if mode != "all_hold" and path not in gaps)
        for name, _spec, rule, _kind, mutant, verdict, output in results:
            if name != model_name:
                continue
            if verdict == "error":
                print(f"ERROR      {rule} (Mutant={mutant}):\n{output}")
                return 2
            if mutant == "none":
                expected = "breaks" if rule in cfg["findings_on_none"] else "holds"
                tag = "finding" if verdict == "breaks" and expected == "breaks" else ("ok" if verdict == expected else "UNEXPECTED")
                if tag == "ok":
                    rules_ok += 1
                elif tag == "finding":
                    findings_seen += 1
            elif mutant in gaps:
                tag = "known gap" if verdict == "breaks" else "UNEXPECTED"
            elif mutant == "fix_all":
                expected = "holds"
                tag = "ok (fix)" if verdict == "holds" else "UNEXPECTED"
            else:
                expected = "breaks"
                tag = "ok (mut)" if verdict == "breaks" else "UNEXPECTED"
                if tag == "ok (mut)":
                    mutants_ok += 1
            if tag == "UNEXPECTED":
                unexpected = True
            label = rule if mutant == "none" else f"{rule} [Mutant={mutant}]"
            print(f"{tag:<12}{label:<44}{verdict}")
            if verdict == "breaks" and (mutant == "none" or tag in {"UNEXPECTED", "known gap"} or args.traces):
                if args.traces:
                    for line in full_trace(output):
                        print(f"            {line}")
                else:
                    print(f"            trace: {' -> '.join(short_trace(output))}")
            if not states_printed and verdict == "holds" and mutant == "none":
                m = DISTINCT_STATES_RE.search(output)
                if m:
                    distinct_states = m.group(1)
                    print(f"            state space (Mutant=none): {distinct_states} distinct states")
                    states_printed = True
        for name, _spec, rule, _kind, mutant, verdict, output in results:
            if name == model_name and mutant == "fix_all" and verdict == "holds":
                m = DISTINCT_STATES_RE.search(output)
                if m:
                    print(f"            state space (Mutant=fix_all): {m.group(1)} distinct states verified")
                    break
        rules_cell = (
            f"{rules_ok}/{rules_total} ({findings_seen} finding{'s' if findings_seen != 1 else ''})"
            if findings_seen
            else f"{rules_ok}/{rules_total}"
        )
        if gaps:
            rules_cell += f" reference ({len(gaps)} known code gaps)"
        summary_rows.append(
            f"| `{model_name}` (`{cfg['spec'].name}`) | {distinct_states} | {rules_cell} | {mutants_ok}/{mutants_total} |"
        )

    if args.summary_md:
        shard_suffix = f" (shard {shard[0]}/{shard[1]})" if shard else ""
        with args.summary_md.open("a", encoding="utf-8") as fh:
            fh.write(f"\n### Paneru TLA+ models{shard_suffix}\n\n")
            fh.write("| Model | Distinct states | Rules | Mutants caught |\n")
            fh.write("| --- | ---: | ---: | ---: |\n")
            for row in summary_rows:
                fh.write(row + "\n")

    return 1 if unexpected else 0


if __name__ == "__main__":
    sys.exit(main())
