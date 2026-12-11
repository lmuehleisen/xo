#!/usr/bin/env bash
# fm-supervise-daemon.sh — presence-gated sub-supervisor (closes #27's P2).
#
# Wraps bin/fm-watch.sh: runs it as a child, presents and classifies every
# durable wake after an actionable close, acknowledges only after routing, and
# either SELF-HANDLES the routine majority in bash (no firstmate turn) or
# ESCALATES a batched, distilled digest to the supervisor endpoint on
# captain-relevant events plus bounded declared-wait rechecks. This is the
# token-efficient replacement for the prior always-inject daemon: routine
# signal/stale/heartbeat wakes cost zero firstmate context; routing is owned by
# .agents/skills/afk/SKILL.md (Classification policy).
# Escalated events reach the LLM as one pre-read digest per
# batch window. A typed digest too long to send safely is written to a
# state/.subsuper-digests/ file holding every buffered event verbatim, and only a
# short pointer line naming it is typed (see escalate_flush). Record-backed
# primaries receive the complete digest directly in their operational record.
#
# PRESENCE-GATING (the /afk contract). The daemon is the away-mode engine: it
# injects ONLY when the durable away-mode flag state/.afk is present. Invoking
# the /afk skill sets that flag and starts this daemon; any real user message
# clears it and firstmate resumes full responsiveness.
# When afk is off, normal fm-watch.sh always-on triage is the active mechanism.
# Any buffered daemon escalations that remain while afk is off survive in
# state/.subsuper-escalations and are flushed on the next "while you were out"
# catch-up or when afk is re-entered.
#
# IN-BAND OPERATIONAL INPUT. bin/fm-operational-input.sh constructs every
# current daemon injection as the away-supervisor kind after the stable
# FM_OPERATIONAL_PREFIX. A human cannot type its leading U+2063 from a normal
# keyboard at the start of a message, and Herdr transports it as text.
# Claude Code 2.1.277 and later remove it on submit, so the owner also parses
# the same header without it (bin/fm-operational-input.sh).
# A primary harness that strips invisible characters from submitted prompts
# (fm_operational_harness_needs_record, Claude Code) instead receives the
# owner's record-backed doorbell: the envelope is written to this home's
# state/operational-inbox and only a plain doorbell line naming it is typed.
# Firstmate's contract: a message that starts with the current prefix or its
# exact mark-less current header, a legacy bare-marker daemon escalation, or a
# doorbell whose record this home holds (a verbatim pasted copy of a live
# doorbell included) is internal (stay afk); any other message means the
# captain is back (exit afk, flush catch-up, resume per-wake responsiveness).
# The prefix and busy-guard solve the same problem - the daemon and the human
# share one input channel - so they live together under /afk.
#
# Reliability model (see the /afk skill):
#   - Nothing is lost in away mode: while state/.afk exists, the watcher reverts
#     to daemon-owned one-shot behavior and enqueues every wake to
#     state/.wake-queue BEFORE advancing its suppression markers, so a
#     crash/restart/missed injection is recovered on the next fm-wake-drain.sh.
#     After a watcher cycle, the daemon handles every durable row through that
#     drain and acknowledges it only after routing completes.
#   - Fail-safe-to-escalate: any wake the classifier cannot confidently mark
#     routine is escalated.
#   - Bounded wedge latency: ordinary pane staleness without a declared wait escalates
#     only after it has been idle for STALE_ESCALATE_SECS
#     (configurable), rechecked once. A wedged crewmate is therefore detected
#     within STALE_ESCALATE_SECS + a tick, never lost. A declared wait - either a
#     paused: external wait or a verified captain-held transfer, per
#     fm-classify-lib.sh's combined predicate - instead gets its own longer
#     PAUSE_RESURFACE_SECS recheck, never a wedge escalation, whether its pane
#     reads idle or busy; only a status append that stops declaring the wait
#     ends that routing. A captain-held transfer is not rechecked at all while
#     an away record (state/.afk-contract, never quiet mode's) exists: nobody
#     is there to answer it, and the return brief lists it.
#     Crewmates are autonomous, so a delayed stale response does not stall a
#     healthy crewmate's own progress.
#     Buffered escalation delivery also has a max-defer alarm: if a digest stays
#     undelivered past FM_MAX_DEFER_SECS, the daemon retries a normal flush and
#     writes state/.subsuper-inject-wedged and attempts a configurable active
#     alert if submit still cannot be confirmed.
#   - Cheap heartbeat catch-all: every HEARTBEAT_SCAN_SECS the daemon greps the
#     state dir's task status logs for a captain-relevant line the per-wake
#     classifier might have missed (e.g. a status verb outside CAPTAIN_RE) and
#     escalates it.
#
# The robustness shell from the prior always-inject version is preserved:
# single-instance lock (portable helper, no flock dependency), crash-loop
# backoff, endpoint-gone guard, and a signal-trapped shutdown that flushes buffered
# escalations before exit.
#
# Usage: fm-supervise-daemon.sh
#          Long-lived background loop. Normally started by the /afk skill, which
#          sets state/.afk first. Env knobs:
#          FM_SUPERVISOR_TARGET     supervisor endpoint target (override; otherwise
#                                   auto-discovered per backend - $TMUX_PANE
#                                   under tmux, "<session>:<pane-id>" from
#                                   $HERDR_PANE_ID under herdr,
#                                   "<session-uuid>:<block-uuid>" from
#                                   $REX_BLOCK and its resolved session under rex, or the
#                                   home's one live T3 thread - then firstmate:0
#                                   fallback). Accepts a tmux target, a herdr
#                                   "<session>:<pane-id>", a rex target, or a T3
#                                   thread id; which one it's read as is decided
#                                   by FM_SUPERVISOR_BACKEND (below),
#                                   independently.
#          FM_SUPERVISOR_BACKEND    supervisor endpoint BACKEND (tmux|herdr|rex|t3code;
#                                   override; otherwise resolved by
#                                   bin/fm-supervisor-target-lib.sh - $TMUX_PANE
#                                   selects tmux, $HERDR_ENV=1 selects herdr,
#                                   TERM_PROGRAM=rex selects rex, then T3
#                                   discovery behind its explicit-selection gate
#                                   - falling back to tmux).
#                                   zellij, orca, cmux, paseo, and tern are not yet
#                                   supported as supervisor backends; the daemon
#                                   refuses loudly at startup rather than trying
#                                   tmux primitives against an unsupported endpoint.
#          FM_INJECT_SKIP           |-prefixes force-self-handle bypassing
#                                   classification (default "heartbeat"); empty
#                                   disables. Use sparingly: it overrides the
#                                   captain-relevant escalation for matching
#                                   kinds.
#          FM_STALE_ESCALATE_SECS   idle seconds before a stale pane escalates
#                                   as a possible wedge (default 240)
#          FM_PAUSE_RESURFACE_SECS  seconds a declared wait stays declared,
#                                   idle or busy, before it re-surfaces as a
#                                   recheck (default 14400, four hours); an
#                                   `until` time cannot extend this bound, and a
#                                   captain-held transfer is never rechecked
#                                   while an away record exists
#          FM_ESCALATE_BATCH_SECS   buffer window for batched escalation
#                                   digests; 0 = flush immediately (default 90)
#          FM_HEARTBEAT_SCAN_SECS   cadence for the catch-all status scan
#                                   (default 300)
#          FM_HOUSEKEEPING_TICK     seconds between housekeeping passes while
#                                   the watcher is mid-cycle (default 15)
#          FM_BUSY_REGEX            optional rendered busy-signature override
#                                   for delivery guards and Grok's fallback
#          FM_COMPOSER_IDLE_RE      optional shared classifier override; see
#                                   docs/configuration.md for its safety gates
#          FM_MAX_DEFER_SECS        max seconds a buffered escalation may sit
#                                   undelivered before one normal flush attempt;
#                                   if that cannot confirm a submit, a wedge
#                                   alarm fires (default 300; 0 disables)
#          FM_WEDGE_ALARM_CHANNEL   override config/wedge-alarm with a single
#                                   active-alert directive for that wedge alarm
#                                   (off|auto|osascript|herdr|rex|command:<cmd>). An
#                                   absent file/var means auto: on macOS that is
#                                   an OS-level notification, so the alarm is
#                                   never silent. See wedge_alarm_notify below
#                                   and docs/configuration.md.
#          FM_WEDGE_ALARM_EXEC      notifier seam: when set, every notifier
#                                   channel routes through this command as
#                                   `<cmd> <channel> <summary>` instead of
#                                   invoking its real notifier; "discard" fires
#                                   nothing. Unset in production. When SOURCED the
#                                   daemon defaults this to "discard" so no test
#                                   can post a real notification (wedge_alarm_emit
#                                   and the library-mode guard at the foot).
#          FM_WEDGE_ALARM_TIMEOUT_SECS seconds allowed for each notifier before
#                                   its watchdog terminates it and continues to the
#                                   next channel (default 10; invalid/zero uses the
#                                   default).
#          FM_INJECT_CONFIRM_RETRIES Enter-retry attempts on a swallowed Enter
#                                   (default 3); the digest is typed once, only
#                                   Enter is retried. Composer-empty detection is
#                                   structural and style-aware (bin/fm-tmux-lib.sh):
#                                   it drops dim/faint ghost text and strips the
#                                   harness's box borders before deciding, so a
#                                   ghost-only or bordered-but-empty composer is
#                                   not misread as pending input.
#          FM_INJECT_CONFIRM_SLEEP  seconds between daemon submit checks
#                                   (default 0.5)
#          FM_INJECT_SHOW_POLLS / FM_INJECT_QUIET_GAP / FM_INJECT_PROOF_POLLS
#                                   tmux delivery proof: reads of the typed
#                                   digest before Enter (default 10), seconds
#                                   between them (default 0.3, above Claude
#                                   Code's paste window), and turn-start reads
#                                   after Enter (default 20)
#          FM_INJECT_INLINE_MAX     longest typed digest envelope in characters;
#                                   a longer digest is written under
#                                   state/.subsuper-digests/ and only a short
#                                   pointer line naming that file is typed
#                                   (default 480); a pointer that cannot fit
#                                   is not typed and the buffer is kept.
#                                   Record-backed primaries do not use this cap.
#          FM_LOG_MAX_BYTES / FM_LOG_KEEP_LINES / FM_CRASH_*  log + crash guards
#          FM_STATE_OVERRIDE        alternate state dir (testing)
#          Logs each wake and each delivered digest to state/.supervise-daemon.log
#          (size-capped). Single
#          instance via portable lock on state/.supervise-daemon.lock. Trapped
#          SIGTERM/SIGINT shut down within ~1s, flush escalations, clear the
#          daemon's own unsent digest from the primary's composer, release the
#          lock. A crashing fm-watch.sh is logged and restarted, never killing
#          the daemon; a tight crash-restart spin is detected and backed off.
#          Shutdown also applies submit-failure capture retention.
#        fm-supervise-daemon.sh clear-owned-input
#          One-shot: clear the digest the daemon typed but could not prove
#          delivered from the primary's composer (clear_owned_input_at_exit).
#          bin/fm-afk-return.sh runs it at return. Exits 1, naming the target,
#          when daemon text may still be there.
#        fm-supervise-daemon.sh prune-submit-failures
#          One-shot: apply submit-failure capture retention
#          (prune_submit_failure_captures) and exit 0. Fresh away entry and
#          away return run it so a capture ages out without another failure.
set -u

FM_DAEMON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$FM_DAEMON_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"

# Shared tmux pane primitives for supervisor injection (busy/composer detection
# + verify-retry submit). Sourced at top level so BOTH the executed daemon and
# the unit tests (which source this file for its pure functions) get the
# corrected composer detection. Stale task rechecks use fm-backend.sh below.
# shellcheck source=bin/fm-tmux-lib.sh
. "$FM_DAEMON_DIR/fm-tmux-lib.sh"

# shellcheck source=bin/fm-backend.sh
. "$FM_DAEMON_DIR/fm-backend.sh"
# shellcheck source=bin/fm-watch-key-lib.sh
. "$FM_DAEMON_DIR/fm-watch-key-lib.sh"

# Canonical construction and parsing for every Firstmate operational input.
# shellcheck source=bin/fm-operational-input.sh
. "$FM_DAEMON_DIR/fm-operational-input.sh"

# Shared wake classifier (last_status_line, status_is_captain_relevant,
# window_to_task, and the status-span reader). The SAME library backs the
# always-on watcher's triage, so the captain-relevant verb set and the
# classification predicates have exactly one definition.
# shellcheck source=bin/fm-classify-lib.sh
. "$FM_DAEMON_DIR/fm-classify-lib.sh"
# The away-posture record owner: while state/.afk-contract exists an item held
# for the captain is never rechecked (the watcher applies the same rule).
# shellcheck source=bin/fm-afk-contract.sh
. "$FM_DAEMON_DIR/fm-afk-contract.sh"

# Supervisor-pane discovery (FM_SUPERVISOR_TARGET_DEFAULT,
# FM_SUPERVISOR_BACKEND_DEFAULT, discover_supervisor_target,
# discover_supervisor_backend). Shared with the script-owned away launcher
# (bin/fm-afk-launch.sh) so the captain-pane resolution has exactly one owner.
# shellcheck source=bin/fm-supervisor-target-lib.sh
. "$FM_DAEMON_DIR/fm-supervisor-target-lib.sh"

# The single owner of semantic busy state for recorded tasks
# (fm_busy_classify).
# shellcheck source=bin/fm-busy-lib.sh
. "$FM_DAEMON_DIR/fm-busy-lib.sh"

# --- tunables ---------------------------------------------------------------
# Supervisor backends this daemon knows how to inject into today. rex goes
# through the same dispatcher primitives as herdr (bin/backends/rex.sh). zellij,
# orca, cmux, paseo, and tern are real backends elsewhere in firstmate
# (bin/fm-backend.sh) but this daemon has no verified composer/busy primitives
# wired up for them yet - see docs/herdr-backend.md and AGENTS.md section 4's
# harness-verification discipline. Selecting one refuses loudly at startup
# instead of silently running tmux primitives against a pane that is not a tmux
# pane. t3code injects through the adapter's t3_thread_send, with its
# thread status table as the busy verdict. The supervisor capability
# (fm_backend_capability) answers which backends those are; this list, in
# FM_BACKEND_KNOWN order, is what the startup refusal prints.
FM_SUPERVISOR_SUPPORTED_BACKENDS=
for _fm_supervisor_backend in $FM_BACKEND_KNOWN; do
  if fm_backend_capable "$_fm_supervisor_backend" supervisor; then
    FM_SUPERVISOR_SUPPORTED_BACKENDS="${FM_SUPERVISOR_SUPPORTED_BACKENDS:+$FM_SUPERVISOR_SUPPORTED_BACKENDS }$_fm_supervisor_backend"
  fi
done
unset _fm_supervisor_backend
INJECT_SKIP_DEFAULT="heartbeat"
STALE_ESCALATE_SECS_DEFAULT=240
ESCALATE_BATCH_SECS_DEFAULT=90
HEARTBEAT_SCAN_SECS_DEFAULT=300
HOUSEKEEPING_TICK_DEFAULT=15
# Max time a buffered escalation may sit undelivered before the daemon retries
# the normal flush path and, if that cannot confirm a submit, raises a loud wedge
# alarm. The escape hatch makes a guard false-positive visible instead of silent.
MAX_DEFER_SECS_DEFAULT=300
WEDGE_ALARM_TIMEOUT_SECS_DEFAULT=10
WEDGE_ALARM_LAST_EPOCH=0
WEDGE_ALARM_NOTIFIER_PID=
WEDGE_ALARM_CHANNEL_FAILURES=
WEDGE_ALARM_CHANNEL_ERROR=
# Why the latest delivery attempt did not land; the wedge alarm reports it.
INJECT_LAST_FAILURE=
# 1 once the latest delivery attempt reached the submit primitive.
INJECT_SUBMIT_ATTEMPTED=0
# The latest submit's verdict and the exact text it submitted.
INJECT_LAST_VERDICT=
INJECT_SENT_MSG=
# The captain-relevant verb set and the status classifiers (last_status_line,
# status_is_captain_relevant, window_to_task, and the status-span reader) now
# live in bin/fm-classify-lib.sh, shared with the always-on watcher.
# Composer-empty detection, submit acknowledgement, and the harness-scoped
# supervisor-pane busy guard live in bin/fm-tmux-lib.sh.
# FM_BUSY_REGEX also overrides Grok's isolated task-state fallback.
INJECT_FAIL_SLEEP_DEFAULT=30
INJECT_CONFIRM_RETRIES_DEFAULT=3
INJECT_CONFIRM_SLEEP_DEFAULT=0.5
# The positive-proof tmux submit (fm_tmux_proven_submit): up to
# INJECT_SHOW_POLLS reads INJECT_QUIET_GAP seconds apart for the typed digest to
# show unchanged in the composer before Enter, then up to INJECT_PROOF_POLLS
# reads INJECT_CONFIRM_SLEEP seconds apart for a proven turn start.
INJECT_SHOW_POLLS_DEFAULT=10
INJECT_QUIET_GAP_DEFAULT=0.3
INJECT_PROOF_POLLS_DEFAULT=20
# Longest typed envelope, in characters, before escalate_flush types a pointer to
# a digest file instead. Record-backed primaries already type only a doorbell,
# so the cap applies only to the typed-envelope carrier.
# Digest files older than DIGEST_RETAIN_DAYS are pruned at the next long flush.
INJECT_INLINE_MAX_DEFAULT=480
DIGEST_RETAIN_DAYS=7
# Pane captures under SUBMIT_FAILURES_DIR_NAME. prune_submit_failure_captures
# owns their retention.
INJECT_OWNED_NAME=.subsuper-inject-owned
SUBMIT_FAILURES_DIR_NAME=.subsuper-submit-failures
SUBMIT_FAILURES_KEEP=50
CRASH_THRESHOLD_DEFAULT=10
CRASH_WINDOW_DEFAULT=60
CRASH_BACKOFF_DEFAULT=60
CRASH_NORMAL_SLEEP_DEFAULT=5
LOG_MAX_BYTES_DEFAULT=1048576
LOG_KEEP_LINES_DEFAULT=2000

# --- presence-gating --------------------------------------------------------
# bin/fm-operational-input.sh owns the U+2063 FIRSTMATE_OP bytes, typed
# away-supervisor construction, and the parse of the current header with or
# without its mark, which the away-exit predicate delegates to it. The predicate
# also retains its landed leading-U+2063 compatibility behavior.
AFK_FLAG_NAME=".afk"

# Resolve the effective state dir. FM_STATE_OVERRIDE wins (testing); otherwise
# $FM_HOME/state. Kept as a function so the pure
# classifiers can take an explicit state arg without depending on globals.
_state_root() { printf '%s' "${FM_STATE_OVERRIDE:-$FM_HOME/state}"; }

# --- portable stat (same trap as fm-watch.sh: no `stat -f || stat -c`) -------
if [ "$(uname)" = Darwin ]; then
  _stat_file_mtime() { /usr/bin/stat -f %m "$1" 2>/dev/null; }
else
  _stat_file_mtime() { stat -c %Y "$1" 2>/dev/null; }
fi
_now() { date +%s; }
_file_age() {  # seconds since mtime; very large if missing
  local f=$1 m
  m=$(_stat_file_mtime "$f") || { echo 999999; return; }
  echo $(( $(_now) - m ))
}

_hash_text() {
  if command -v md5 >/dev/null 2>&1; then printf '%s' "$1" | md5 -q
  else printf '%s' "$1" | md5sum | cut -d ' ' -f1; fi
}

# --- presence-gating helpers (PURE-ish: side-effect-free reads of state) -----
# afk_active: 0 if the durable away-mode flag exists, 1 otherwise.
afk_active() {  # <state>
  [ -e "$1/$AFK_FLAG_NAME" ]
}

# afk_enter / afk_exit: write/clear the away-mode flag. Called by the /afk
# skill (enter) and by firstmate on user return (exit). Durable: a plain file,
# so recovery (§5) re-enters afk if it is present after a restart.
afk_enter() {  # <state>
  mkdir -p "$1"
  date '+%s' > "$1/$AFK_FLAG_NAME"
}

afk_exit() {  # <state>
  rm -f "$1/$AFK_FLAG_NAME"
}

# should_exit_afk: encodes firstmate's afk-exit contract as a testable function.
#   away posture inactive   -> 1 (nothing to exit; the posture is the record
#                              bin/fm-afk-contract.sh owns, or the legacy flag)
#   operational input, or a doorbell for a record in this home
#                           -> 1 (internal escalation; stay afk)
#   message is /afk command -> 1 (re-entering/extending afk; stay afk)
#   anything else           -> 0 (captain is back; exit afk)
# Bias toward exit: only operational input, a doorbell this home's record backs,
# and an explicit /afk invocation keep afk alive. A false exit is
# self-correcting (the captain re-runs /afk).
should_exit_afk() {  # <state> <message-text>
  local state=$1 msg=$2
  afk_active "$state" || fm_afk_contract_present "$state" || return 1
  message_is_injection "$msg" "$state" && return 1
  case "$msg" in
    /afk*) return 1 ;;
  esac
  return 0
}

# message_is_injection: 0 if the given message text starts with the sentinel
# marker, is a current generic operational envelope as its owner parses it (which
# includes the mark-less header Claude Code delivers after removing U+2063), or
# is a record-backed doorbell whose record sits in <state>'s own operational
# inbox (a daemon escalation), 1 otherwise (a real user message). Firstmate's
# afk-exit contract uses this: operational input or a backed doorbell stays afk;
# other messages return the captain. Bias ambiguous cases toward exit (a false
# exit is self-correcting).
message_is_injection() {  # <message-text> [state]
  # The record resolver writes its validated kind through this output variable.
  # shellcheck disable=SC2034
  local msg=$1 state=${2:-$(_state_root)} kind record_kind
  [ -n "$msg" ] || return 1
  case "$msg" in
    "$FM_INJECT_MARK"*) return 0 ;;
  esac
  fm_operational_generic_kind "$msg" kind && return 0
  fm_operational_doorbell_kind "$msg" "$state" record_kind
}

# strip_injection_marker: remove a current typed away envelope, the landed
# untyped FIRSTMATE_OP prefix, or the legacy bare sentinel. Current grammar is
# delegated to its owner rather than reimplemented here.
strip_injection_marker() {  # <message-text>
  local msg=$1 body
  if fm_operational_input_body "$msg" body; then
    printf '%s' "$body"
    return
  fi
  case "$msg" in
    "$FM_OPERATIONAL_PREFIX"*) msg=${msg#"$FM_OPERATIONAL_PREFIX"} ;;
    "$FM_INJECT_MARK"*) msg=${msg#"$FM_INJECT_MARK"} ;;
  esac
  printf '%s' "$msg"
}

# Collapse all newlines to a literal " - " separator so the injected digest is
# a single line. Submission via send-keys + Enter is then unambiguous regardless
# of how the target TUI handles embedded newlines in its composer.
_collapse_newlines() {  # <text>
  local s=$1
  s=${s//$'\n'/ - }
  printf '%s' "$s"
}

# discover_supervisor_target / discover_supervisor_backend are owned by
# bin/fm-supervisor-target-lib.sh (sourced above). fm_super_main below calls
# them exactly as before; the away launcher reuses the identical resolution to
# pass the captain pane in as FM_SUPERVISOR_TARGET.

# --- classification helpers (PURE: no side effects, testable) ---------------
# last_status_line, status_is_captain_relevant, window_to_task, and the
# status-span reader come from bin/fm-classify-lib.sh (sourced above),
# the single classifier shared with bin/fm-watch.sh. The decision-string wrappers
# and dedup state below layer the daemon's escalation-digest concerns on top.
#
# Decision protocol: every classifier prints exactly one line on stdout of the
# form "<action>|<distilled>" where action is "self" or "escalate". The distilled
# field for "self" is informational (logged); for "escalate" it is the pre-read
# summary firstmate would otherwise have to re-read.

classify_signal() {  # <reason-after-colon> <state>
  local reason=$1 state=$2 f last event record rest endpoint ident rc distilled="" rel="" seen_rel="" task sig marker
  for f in $reason; do
    case "$f" in *.status) ;; *) continue ;; esac
    [ -e "$f" ] || [ -L "$f" ] || continue
    task=$(basename "$f"); task="${task%.status}"
    reconcile_overdue_pause "$state" "$task" || true
    record=$(status_span_first_actionable_record "$f" \
      "$(status_seen_offset "$state" "$task")" '' '' \
      "$(overdue_delivered_key "$state" "$task")")
    rc=$?
    [ "$rc" -eq 1 ] && [ -z "$record" ] && continue
    if [ "$rc" -eq 2 ]; then
      sig=$(status_observed_signature "$f")
      marker=$(_seen_status_path "$state" "$task")
      status_presentation_marker_reported_matches "$marker" "$sig" && continue
      distilled="${distilled}$(basename "$f"): unreadable status span | "
      [ -n "${FM_STATUS_SPAN_ENDPOINT_FILE:-}" ] \
        && printf 'ERROR\t%s\t%s\n' "$task" "$sig" >> "$FM_STATUS_SPAN_ENDPOINT_FILE"
      rel=1
      continue
    fi
    endpoint=${record%%$'\t'*}
    rest=${record#*$'\t'}; ident=${rest%%$'\t'*}
    [ -n "${FM_STATUS_SPAN_ENDPOINT_FILE:-}" ] \
      && printf '%s\t%s\t%s\n' "$task" "$endpoint" "$ident" >> "$FM_STATUS_SPAN_ENDPOINT_FILE"
    if [ "$rc" -eq 0 ]; then
      event=${rest#*$'\t'}
      distilled="${distilled}$(basename "$f"): ${event} | "
      rel=1
      continue
    fi
    last=$(last_status_line "$f")
    [ -n "$last" ] || continue
    distilled="${distilled}$(basename "$f"): ${last} | "
    # Nothing captain-relevant is left ahead of the recorded offset. When the log
    # nonetheless ends on a captain-relevant line, this signal is a re-notification
    # of something already escalated, not a routine one; position is the whole
    # dedupe, so no separate seen-marker comparison is needed.
    status_is_captain_relevant "$last" && seen_rel=1
  done
  # strip a trailing " | " separator so the distilled line is clean
  distilled="${distilled% | }"
  if [ -n "$rel" ]; then
    printf 'escalate|%s' "$distilled"
  elif [ -n "$seen_rel" ]; then
    # Already escalated by the per-wake path or the catch-all scan; self-handle
    # to avoid a duplicate entry in the digest.
    printf 'self|signal already escalated (catch-all scan): %s' "$distilled"
  else
    printf 'self|routine signal: %s' "$distilled"
  fi
}

# classify_stale decides the WAKE itself (one-shot per distinct hash). On a
# first sight of a non-terminal stale it returns "self" and the caller records a
# timestamp marker; persistence is escalated by housekeeping's recheck, not here.
classify_stale() {  # <window> <state> [<span-record> <span-status>]
  local win=$1 state=$2 record=${3-} rc=${4-} task last declared event rest
  task=$(window_to_task "$win" "$state")
  if [ -z "$rc" ]; then
    reconcile_overdue_pause "$state" "$task" || true
    record=$(status_span_first_actionable_record "$state/$task.status" \
      "$(status_seen_offset "$state" "$task")" '' '' \
      "$(overdue_delivered_key "$state" "$task")")
    rc=$?
  fi
  last=$(last_status_line "$state/$task.status")
  if [ "$rc" -eq 2 ]; then
    printf 'escalate|unreadable status span for %s' "$task"
    return
  fi
  if [ "$rc" -eq 0 ]; then
    rest=${record#*$'\t'}
    event=${rest#*$'\t'}
    printf 'escalate|stale + actionable status: %s' "$event"
    return
  fi
  declared=$(status_declared_wait_line "$state/$task.status")
  if [ -n "$declared" ] && status_is_paused_or_captain_held "$declared"; then
    # A DECLARED external-wait pause or a verified captain-held transfer
    # (fm-classify-lib.sh owns which declarations qualify): an idle pane is
    # EXPECTED, so this is not a wedge. The caller records a pause marker (long
    # re-surface cadence in housekeeping) rather than a wedge stale marker. Cheap:
    # a status-file read, no fm-crew-state.sh call, mirroring the
    # daemon's existing status-log classification.
    printf 'pause|paused (awaiting external), rechecked on a long cadence: %s' "$declared"
    return
  fi
  if [ -n "$last" ] && status_is_captain_relevant "$last"; then
    # Independent of free-text captain-relevant matching: a nonterminal progress
    # verb (working:) must never take the terminal stale path. Seen-status dedupe
    # must not permanently suppress or clear possible-wedge aging merely because
    # prose once looked captain-relevant. Real terminal verbs and legacy free-text
    # captain lines without those verbs keep the terminal escalate/dedupe path.
    if ! status_is_terminal_verb "$last"; then
      case "$(status_line_verb "$last")" in
        working|resolved|captain-held)
          printf 'self|transient stale (%s): %s' "$win" "$last"
          return
          ;;
      esac
    fi
    printf 'self|stale + terminal (already escalated by signal): %s' "$last"
    return
  fi
  # Non-terminal (or no status): defer to the persistence recheck. The caller
  # records/refreshes the stale marker so housekeeping can age it.
  printf 'self|transient stale (%s): %s' "$win" "${last:-no status}"
}

classify_check() {  # <full reason>  — check scripts print only when firstmate should wake
  case "$1" in
    # The Stop hook's own pre-timeout close (FM_WATCH_DEADLINE in bin/fm-watch-arm.sh).
    'check: autoarm-deadline'*) printf 'self|Stop hook watcher cycle closed before its timeout' ;;
    *) printf 'escalate|%s' "$1" ;;
  esac
}

classify_heartbeat() {
  # The wake itself is routine; the catch-all scan runs separately in
  # housekeeping on the HEARTBEAT_SCAN_SECS cadence.
  printf 'self|heartbeat (catch-all scan runs in housekeeping)'
}

# Anything unrecognized is escalated (fail-safe). A delivered unknown wake is
# acknowledged by its exact distilled line in state/.subsuper-unknown-acked, so
# that same identity does not escalate again in this away session; the away
# entry and return paths clear that file. An identity still only buffered,
# or never successfully flushed, is not acknowledged and still escalates.
classify_unknown() {  # <reason>
  printf 'escalate|unknown wake: %s' "$1"
}

# Exact distilled line of an unknown-wake escalation, or nothing.
unknown_wake_line() {  # <item>
  case "$1" in
    "unknown wake: "*) printf '%s' "$1"; return 0 ;;
  esac
  return 1
}

unknown_wake_acknowledged() {  # <state> <line>
  local ack="$1/.subsuper-unknown-acked"
  [ -f "$ack" ] || return 1
  grep -Fxq -- "$2" "$ack"
}

# Record every unknown-wake line from a flush that already reached the supervisor.
# Ordinary escalation lines are left alone.
unknown_wake_acknowledge_flushed() {  # <state> <buffer>
  local state=$1 buf=$2 line
  while IFS= read -r line || [ -n "$line" ]; do
    unknown_wake_line "$line" >/dev/null || continue
    unknown_wake_acknowledged "$state" "$line" && continue
    printf '%s\n' "$line" >> "$state/.subsuper-unknown-acked" || return 1
  done < "$buf"
}

# --- stale marker + escalation buffer (stateful, but via explicit state dir) -
# Marker:   state/.subsuper-stale-<key>   contains the epoch first seen idle.
# Reported: state/.subsuper-reported-stale-<key> records an unknown-state alert.
# Dialog:   state/.subsuper-dialog-<key>   the blocking-dialog name copied off a
#           self-handled stale wake, so the persistence line can still say it.
#           A terminal status still clears the stale marker, and this file goes
#           with it. The watcher also removes it when the pane no longer shows
#           the dialog.
# Buffer:   state/.subsuper-escalations    one distilled line per escalation.
# Seen:     state/.subsuper-seen-status-<task>  last reported file signature and
#           classified byte offset, so failures and events do not re-fire while
#           unread bytes remain recoverable.

_stale_key() { printf '%s' "$1" | tr ':/.' '___'; }

stale_marker_record() {  # <window> <state>  — create if absent
  local win=$1 state=$2 key marker
  key=$(_stale_key "$(window_to_task "$win" "$state")")
  marker="$state/.subsuper-stale-$key"
  if [ ! -e "$marker" ]; then
    rm -f "$state/.subsuper-reported-stale-$key"
    _now > "$marker"
  fi
}

stale_marker_remove() {  # <window> <state>
  stale_marker_remove_key "$(_stale_key "$(window_to_task "$1" "$2")")" "$2"
}

stale_marker_remove_key() {  # <key> <state>
  rm -f "$2/.subsuper-stale-$1" "$2/.subsuper-dialog-$1" "$2/.subsuper-reported-stale-$1"
}

# The name a stale detail carried after "blocked-on-prompt: ". The trailing
# parenthesis from the reason's one parenthetical is not part of the name.
stale_dialog_name() {  # <stale-detail>
  local detail=$1 name
  case "$detail" in
    *'blocked-on-prompt: '*) ;;
    *) return 1 ;;
  esac
  name=${detail##*blocked-on-prompt: }
  name=${name%)}
  [ -n "$name" ] || return 1
  printf '%s' "$name"
}

# Pause marker: state/.subsuper-paused-<key> holds the epoch a declared wait (a
# paused: external wait or a verified captain-held transfer) was first observed
# declared, whether its pane read idle or busy. Housekeeping ages it against
# PAUSE_RESURFACE_SECS (much longer than a wedge) and re-surfaces the wait once
# per window. Recording is create-if-absent so the timestamp is stable across a
# churny pane (many distinct stale hashes map to one marker), keeping the cadence
# hash-immune.
pause_marker_record() {  # <window> <state> - create if absent
  local win=$1 state=$2 key marker
  key=$(_stale_key "$(window_to_task "$win" "$state")")
  marker="$state/.subsuper-paused-$key"
  [ -e "$marker" ] || _now > "$marker"
}

pause_marker_remove() {  # <window> <state>
  local win=$1 state=$2 key
  key=$(_stale_key "$(window_to_task "$win" "$state")")
  rm -f "$state/.subsuper-paused-$key" "$state/.subsuper-pause-until-due-$key"
}

clear_pause_tracking() {  # <window> <state>
  local win=$1 state=$2 task key watcher_key
  task=$(window_to_task "$win" "$state")
  key=$(_stale_key "$task")
  watcher_key=$(window_key "$win")
  # This list mirrors the watcher's own per-window markers, cap markers included:
  # releasing a window's wedge timer and escalation count releases them with it,
  # which is what bin/fm-watch.sh's wedge_episode_end does on the routes that
  # end an episode there. A marker missing from either list outlives a release
  # the other already made, and a cap marker that does outlives its window for
  # the whole horizon.
  rm -f "$state/.subsuper-paused-$key" "$state/.subsuper-pause-until-due-$key" "$state/.subsuper-stale-$key" \
    "$state/.subsuper-dialog-$key" \
    "$state/.subsuper-reported-stale-$key" \
    "$state/.paused-$watcher_key" "$state/.paused-rechecked-$watcher_key" "$state/.paused-resurfaced-$watcher_key" \
    "$state/.stale-$watcher_key" "$state/.stale-since-$watcher_key" "$state/.wedge-escalations-$watcher_key" \
    "$state/.wedge-permanent-$watcher_key" \
    "$state/.wedge-terminal-queued-$watcher_key" \
    "$state/.wedge-rollback-failed-$watcher_key" \
    "$state/.writing-since-$watcher_key" "$state/.writing-resurfaced-$watcher_key" \
    "$state/.validating-since-$watcher_key" "$state/.validating-resurfaced-$watcher_key" \
    "$state/.waiting-resurfaced-$watcher_key" "$state/.guard-deferrals-$watcher_key"
}

reconcile_pause_tracking() {  # <window> <state> <last-status-line>
  local win=$1 state=$2 last=$3 task key marker watcher_key
  task=$(window_to_task "$win" "$state")
  key=$(_stale_key "$task")
  marker="$state/.subsuper-paused-$key"
  watcher_key=$(window_key "$win")
  if status_is_paused_or_captain_held "$last"; then
    stale_marker_remove "$win" "$state"
    pause_marker_record "$win" "$state"
  elif [ -e "$marker" ] || [ -e "$state/.paused-$watcher_key" ]; then
    clear_pause_tracking "$win" "$state"
  fi
}

migrate_watcher_pause_markers() {  # <state>
  local state=$1 meta win task key last watcher_key
  for meta in "$state"/*.meta; do
    [ -e "$meta" ] || continue
    win=$(fm_backend_target_of_meta "$meta")
    [ -n "$win" ] || continue
    task=$(basename "$meta"); task=${task%.meta}
    key=$(_stale_key "$task")
    watcher_key=$(window_key "$win")
    last=$(status_declared_wait_line "$state/$task.status")
    if status_is_paused_or_captain_held "$last" || [ -e "$state/.subsuper-paused-$key" ] || [ -e "$state/.paused-$watcher_key" ]; then
      reconcile_pause_tracking "$win" "$state" "$last"
    fi
  done
}

sync_pause_markers_from_signal() {  # <state> <signal files>
  local state=$1 paths=$2 f last task win
  local -a files
  read -r -a files <<<"$paths"
  for f in "${files[@]}"; do
    case "$f" in *.status) ;; *) continue ;; esac
    [ -e "$f" ] || continue
    last=$(status_declared_wait_line "$f")
    task=$(basename "$f"); task=${task%.status}
    win=$(window_for_task "$task" "$state" 2>/dev/null || true)
    [ -n "$win" ] || continue
    reconcile_pause_tracking "$win" "$state" "$last"
  done
}

_seen_status_path() {  # <state> <task>
  status_daemon_seen_marker_path "$1" "$2"
}

# The byte offset in <task>'s status log through which this daemon has
# successfully classified content, or 0 when it has no usable position.
# A position rather than an event line prevents both a later routine append from
# hiding earlier events and repeated event text from suppressing a new occurrence.
# An absent, malformed, identity-mismatched, or legacy marker reads 0, so the
# whole log is classified and uncertainty prefers a duplicate over event loss.
status_seen_offset() {  # <state> <task>
  status_presentation_marker_offset "$(_seen_status_path "$1" "$2")" "$1/$2.status"
}

# Commit <task>'s successfully classified endpoint, so the heartbeat catch-all
# scan does not re-read events already handled by the per-wake or scan path.
mark_status_seen() {  # <state> <task> <captured-end-offset> <captured-identity>
  status_presentation_marker_commit "$(_seen_status_path "$1" "$2")" \
    "$1/$2.status" "$3" "$4"
}

# Advance the offset for every task a per-wake classification escalated, so the
# catch-all scan does not re-escalate the same events within HEARTBEAT_SCAN_SECS.
# An ERROR row names a task whose log could not be classified and carries the
# observed file signature.
# Recording that signature bounds the report while leaving its classification
# position unchanged, so readable recovery resumes from the last proven byte.
mark_escalated_seen() {  # <state> <captured-endpoint-file>
  local state=$1 capture=$2 task endpoint ident rc=0
  [ -f "$capture" ] || return 1
  while IFS=$(printf '\t') read -r task endpoint ident; do
    [ -n "$task" ] || continue
    if [ "$task" = ERROR ]; then
      status_presentation_marker_report "$(_seen_status_path "$state" "$endpoint")" "$ident" || rc=1
      continue
    fi
    mark_status_seen "$state" "$task" "$endpoint" "$ident" || rc=1
  done < "$capture"
  return "$rc"
}

# Busy and composer-empty detection form the injection boundary.
# These thin wrappers keep the daemon's call sites and unit tests stable.
#
# pane_input_pending returns 0 unless the composer is positively proven empty.
# This includes real unsubmitted text, ambiguous structure, unreadable state,
# blank or otherwise unidentified rows (the strict container-proof rule owned
# by bin/fm-composer-lib.sh), and future verdicts. The detector drops
# dim/faint ghost text and strips the harness's composer box borders, so an
# aligned ghost-only or idle bordered claude composer ("│ > … │") is correctly
# proven empty while a modal dialog or dead shell never is.
# pane_is_busy / pane_input_pending: BACKEND-AWARE (dispatch goes through
# bin/fm-backend.sh's generic per-backend primitives rather than a hand-rolled
# case statement here). <backend> defaults to tmux when omitted, so every
# existing caller/test that passes only <target> is unaffected.
#
# This rendered reader applies only to a supervisor pane during away-mode
# injection. It never classifies a recorded worker task. The detected primary
# harness selects exactly one signature, so output from another harness cannot
# make the primary read busy.
#
# A daemon launched in its own terminal (bin/fm-afk-launch.sh) is outside the
# captain's process tree, so the launcher names the captain's harness in
# FM_DAEMON_PRIMARY_HARNESS; detection covers a harness-native daemon.
# Resolved lazily and memoized: harness detection walks process ancestry, which
# is too heavy to pay on every source of this library (the unit tests and the
# launcher source it purely for its pure functions).
fm_daemon_primary_harness() {
  if [ -z "${FM_DAEMON_PRIMARY_HARNESS:-}" ]; then
    FM_DAEMON_PRIMARY_HARNESS=$("$FM_DAEMON_DIR/fm-harness.sh" 2>/dev/null || printf 'unknown')
    [ -n "$FM_DAEMON_PRIMARY_HARNESS" ] || FM_DAEMON_PRIMARY_HARNESS=unknown
  fi
  printf '%s' "$FM_DAEMON_PRIMARY_HARNESS"
}

pane_is_busy() {  # <target> [backend]
  local target=$1 backend=${2:-tmux} native tail40 harness
  # T3 has no rendered busy fallback, so require positive proof that the
  # thread is settled and not waiting on a pending request, which the busy
  # table reads as idle.
  if [ "$backend" = t3code ]; then
    fm_backend_source t3code || return 0
    case "$(fm_backend_t3code_probe "$target")" in
      idle|ready|interrupted) return 1 ;;
    esac
    return 0
  fi
  harness=$(fm_daemon_primary_harness)
  native=$(fm_backend_busy_state "$backend" "$target" 2>/dev/null)
  case "$native" in
    busy) return 0 ;;
  esac
  tail40=$(fm_backend_capture "$backend" "$target" 40 2>/dev/null) || return 1
  printf '%s' "$tail40" | grep -v '^[[:space:]]*$' | tail -12 \
    | fm_busy_lines_match "$harness"
}

# pane_input_pending dispatches through fm_backend_composer_state and treats
# every verdict except exact empty as unsafe. inject_msg reads the full verdict
# directly and applies the same positive-proof boundary.
pane_input_pending() {  # <target> [backend]
  local target=$1 backend=${2:-tmux}
  [ "$(fm_backend_composer_state "$backend" "$target" 2>/dev/null)" != empty ]
}

task_window_backend() {  # <window> <state>
  local win=$1 state=$2 task meta
  task=$(window_to_task "$win" "$state")
  meta="$state/$task.meta"
  fm_backend_of_meta "$meta"
}

task_window_harness() {  # <window> <state>
  local win=$1 state=$2 task meta
  task=$(window_to_task "$win" "$state")
  meta="$state/$task.meta"
  grep '^harness=' "$meta" 2>/dev/null | cut -d= -f2- || true
}

# stale_window_is_busy: 0 when the semantic busy-state contract
# (bin/fm-busy-lib.sh) reports busy, 2 when the endpoint is gone, 3 for T3
# native uncertainty, and 1 otherwise. Uncertainty cannot prove work resumed.
# A T3 thread is gone only when the adapter reads it missing (archived or 404);
# its verdict is native, so a failed transcript read is uncertainty, not removal.
# Other backends treat a failed capture as gone.
stale_window_is_busy() {  # <window> <state>
  local win=$1 state=$2 backend harness label task tail40='' verdict
  backend=$(task_window_backend "$win" "$state")
  harness=$(task_window_harness "$win" "$state")
  task=$(window_to_task "$win" "$state")
  label="fm-$task"
  if [ "$backend" = t3code ]; then
    [ "$(fm_backend_agent_state "$backend" "$win" 2>/dev/null)" != missing ] || return 2
  else
    tail40=$(fm_backend_capture "$backend" "$win" 40 "$label" 2>/dev/null) || return 2
  fi
  verdict=$(fm_busy_classify "$backend" "$win" "$harness" "$task" "$state" "$tail40")
  case "$verdict" in
    busy\ *) return 0 ;;
    unknown\ t3code-native) return 3 ;;
    *) return 1 ;;
  esac
}

escalate_add() {  # <state> <distilled-item>
  local state=$1 item=$2 buf line
  if line=$(unknown_wake_line "$item"); then
    unknown_wake_acknowledged "$state" "$line" && return 0
  fi
  buf="$state/.subsuper-escalations"
  [ -s "$buf" ] || _now > "${buf}.since"
  [ ! -f "$buf.frozen" ] || [ -e "$buf.next-since" ] || _now > "$buf.next-since"
  printf '%s\n' "$item" >> "$buf"
}

# _utf8_prefix: the longest prefix of <text> that fits in <max-bytes> bytes
# without splitting a UTF-8 sequence, stored in the named variable.
_utf8_prefix() {  # <text> <max-bytes> <out-var>
  local LC_ALL=C s=$1 max=$2 i k=0 need
  if [ "${#s}" -gt "$max" ]; then
    s=${s:0:$max}
    i=${#s}
    while [ "$k" -lt 3 ] && [ "$i" -gt 0 ]; do
      case "${s:$((i - 1)):1}" in
        [$'\x80'-$'\xbf']) i=$((i - 1)); k=$((k + 1)) ;;
        *) break ;;
      esac
    done
    if [ "$i" -gt 0 ]; then
      case "${s:$((i - 1)):1}" in
        [$'\xc0'-$'\xdf']) need=1 ;;
        [$'\xe0'-$'\xef']) need=2 ;;
        [$'\xf0'-$'\xf7']) need=3 ;;
        *) need=$k ;;
      esac
      [ "$k" -ge "$need" ] || s=${s:0:$((i - 1))}
    fi
  fi
  printf -v "$3" '%s' "$s"
}

# A digest whose delivery came back unconfirmed (only T3 Code reports it: the
# message may have landed) may already be in the supervisor's transcript. Its
# generation is frozen: <buf>.frozen-msg keeps the exact submitted text and
# <buf>.frozen records the buffer's since-stamp, the client request id the
# daemon minted for that digest, and the items it covered. Every retry sends
# the same text under that id, with no expiry, until T3 accepts it or refuses
# it, which unfreezes it for a rebuild. Items appended later form the next
# generation and are flushed only after the frozen one, so no event is lost or
# delivered twice; <buf>.next-since records when the first of them arrived,
# which becomes the buffer's since-stamp once the frozen generation is gone.
escalate_freeze() {  # <buf> <submitted-message> <request-id>
  local buf=$1
  rm -f "$buf.next-since"
  if ! printf '%s' "$2" > "$buf.frozen-msg" \
    || ! { printf 'since=%s\nid=%s\n' "$(cat "$buf.since" 2>/dev/null)" "$3"; cat "$buf"; } > "$buf.frozen.tmp" \
    || ! mv -f "$buf.frozen.tmp" "$buf.frozen"; then
    rm -f "$buf.frozen.tmp" "$buf.frozen" "$buf.frozen-msg"
    log "digest freeze could not be recorded; the next flush rebuilds it"
  fi
}

# escalate_flush_frozen: retry a frozen generation verbatim. Returns 0 once
# none is pending (confirmed, or a freeze that no longer matches the buffer,
# such as one left behind by a cleared buffer), 1 while it is still pending
# or was just refused (unfrozen, so the next flush rebuilds every item).
escalate_flush_frozen() {  # <state> <buf>
  local state=$1 buf=$2 n id items
  n=$(( $(wc -l < "$buf.frozen") - 2 ))
  id=$(sed -n '2s/^id=//p' "$buf.frozen")
  items=$(mktemp "$state/.subsuper-frozen.XXXXXX" 2>/dev/null) || return 1
  tail -n +3 "$buf.frozen" > "$items"
  if [ "$(head -n 1 "$buf.frozen")" != "since=$(cat "$buf.since" 2>/dev/null)" ] || [ -z "$id" ] \
    || [ ! -f "$buf.frozen-msg" ] || ! head -n "$n" "$buf" | cmp -s - "$items"; then
    rm -f "$items" "$buf.frozen" "$buf.frozen-msg" "$buf.next-since"
    return 0
  fi
  if inject_msg "$(cat "$buf.frozen-msg")" "$state" "$n" "" exact "$id"; then
    unknown_wake_acknowledge_flushed "$state" "$items" \
      || log "unknown-wake acknowledgement write failed; a delivered unknown wake may escalate again"
    tail -n +"$((n + 1))" "$buf" > "$items" && mv -f "$items" "$buf"
    if [ -s "$buf" ]; then mv -f "$buf.next-since" "$buf.since" 2>/dev/null || _now > "$buf.since"; else rm -f "$buf.since"; fi
    rm -f "$items" "$buf.frozen" "$buf.frozen-msg" "$buf.next-since" "$state/.subsuper-inject-wedged"
    return 0
  fi
  rm -f "$items"
  [ "$INJECT_LAST_VERDICT" != send-failed ] || rm -f "$buf.frozen" "$buf.frozen-msg" "$buf.next-since"
  return 1
}

# Flush the escalation buffer as ONE batched, single-line digest to the
# supervisor pane. Returns 0 on successful inject (or empty buffer), non-zero on
# inject failure (buffer preserved for retry / catch-up).
#
# A digest whose typed envelope would exceed FM_INJECT_INLINE_MAX is written to
# a durable file under state/.subsuper-digests/ and only a short pointer line is
# typed. A record-backed primary already receives only a doorbell, so its full
# digest goes directly into the operational record without this extra file.
escalate_flush() {  # <state>
  local state=$1 buf n msg dir file max encoded rc=0 sum id=''
  buf="$state/.subsuper-escalations"
  [ -s "$buf" ] || return 0
  if [ ! -f "$buf" ] || [ ! -r "$buf" ]; then
    INJECT_LAST_FAILURE="escalation buffer $buf is not a readable file"
    log "inject skipped: $INJECT_LAST_FAILURE"
    return 1
  fi
  if [ -f "$buf.frozen" ]; then
    escalate_flush_frozen "$state" "$buf" || return 1
    [ -s "$buf" ] || return 0
  fi
  # A digest an earlier failed submit left in the composer is resolved first:
  # nothing new is typed while it may still be there.
  recover_owned_input "$state" || rc=$?
  case "$rc" in
    0) ;;
    3)
      unknown_wake_acknowledge_flushed "$state" <(head -n "$OWNED_LINES" "$buf") \
        || log "unknown-wake acknowledgement write failed; a delivered unknown wake may escalate again"
      _buffer_drop_head "$state" "$OWNED_LINES" "$OWNED_EPOCH"
      [ -s "$buf" ] || return 0
      ;;
    *) return 1 ;;
  esac
  n=$(wc -l < "$buf" 2>/dev/null || echo 0)
  n=$((n + 0))
  sum=$(cksum < "$buf" | cut -d' ' -f1)
  # Join buffered items with the literal " | " separator into one digest line.
  msg=$(awk 'NR>1{printf " | "} {printf "%s",$0} END{print ""}' "$buf" 2>/dev/null)
  # Single-line wrapper: no embedded newlines (inject_msg also collapses as a
  # safety net, but keeping the source single-line makes the intent explicit).
  msg=$(printf 'Supervisor escalate (%s event(s)): %s (pre-read; re-arm not needed — watcher daemon-managed)' "$n" "$msg")
  max=${FM_INJECT_INLINE_MAX:-$INJECT_INLINE_MAX_DEFAULT}
  case "$max" in ''|*[!0-9]*) max=$INJECT_INLINE_MAX_DEFAULT ;; esac
  fm_operational_input_encode away-supervisor "$(_collapse_newlines "$msg")" encoded || return 1
  if ! fm_operational_harness_needs_record "$(fm_daemon_primary_harness)" \
    && [ "${#encoded}" -gt "$max" ]; then
    # Content-addressed, so a deferred flush retried with the same buffer
    # rewrites the same file instead of leaving a duplicate behind.
    dir="$state/.subsuper-digests"
    if ! mkdir -p "$dir"; then
      INJECT_LAST_FAILURE="digest full text could not be saved under $dir"
      log "inject skipped: $INJECT_LAST_FAILURE; buffer preserved"
      return 1
    fi
    find "$dir" -type f -name '*.txt' -mtime +"$DIGEST_RETAIN_DAYS" -exec rm -f {} + 2>/dev/null || true
    file="$dir/$(cat "${buf}.since" 2>/dev/null || _now)-$(cksum < "$buf" | cut -d' ' -f1).txt"
    if ! {
      printf 'Supervisor escalate (%s event(s)), buffered since %s:\n' "$n" "$(cat "${buf}.since" 2>/dev/null || _now)"
      sed 's/^/- /' "$buf"
      printf '(pre-read; re-arm not needed — watcher daemon-managed)\n'
    } > "$file"; then
      INJECT_LAST_FAILURE="digest full text could not be saved under $dir"
      log "inject skipped: $INJECT_LAST_FAILURE; buffer preserved"
      return 1
    fi
    msg=$(printf 'Supervisor escalate (%s event(s)): the digest is %s characters, too long to type safely, so read it from %s (pre-read; re-arm not needed — watcher daemon-managed)' "$n" "${#msg}" "$file")
    # The pointer is bounded too: a low max or a long FM_HOME path falls back to
    # the bare locator, and a pointer that still does not fit is never typed.
    fm_operational_input_encode away-supervisor "$msg" encoded || return 1
    if [ "${#encoded}" -gt "$max" ]; then
      msg=$(printf 'Supervisor escalate (%s event(s)): read it from %s' "$n" "$file")
      fm_operational_input_encode away-supervisor "$msg" encoded || return 1
      if [ "${#encoded}" -gt "$max" ]; then
        INJECT_LAST_FAILURE="pointer line of ${#encoded} characters exceeds FM_INJECT_INLINE_MAX=$max"
        log "escalate: $INJECT_LAST_FAILURE; not typed, buffer kept"
        return 1
      fi
    fi
  fi
  [ "${FM_SUPERVISOR_BACKEND:-tmux}" != t3code ] || id="fm-digest-$(_now)-$$-$RANDOM$RANDOM"
  if inject_msg "$msg" "$state" "$n" "$sum" "" "$id"; then
    unknown_wake_acknowledge_flushed "$state" "$buf" \
      || log "unknown-wake acknowledgement write failed; a delivered unknown wake may escalate again"
    : > "$buf"; rm -f "${buf}.since" "$state/.subsuper-inject-wedged"
    return 0
  fi
  if [ "$INJECT_SUBMIT_ATTEMPTED" = 1 ] && [ "$INJECT_LAST_VERDICT" = unconfirmed ]; then
    escalate_freeze "$buf" "$INJECT_SENT_MSG" "$id"
  fi
  return 1
}

# --- backend-independent active wedge alert ---------------------------------
# The tmux status-line flash in inject_wedge_alarm below is a cosmetic,
# client-side OSD with no cross-backend equivalent, so a wedged non-tmux primary
# (the 2026-07-10 overnight incident: a claude-on-herdr primary) got NO active
# signal - only the passive state/.subsuper-inject-wedged marker, which nothing
# surfaces until the next fleet action (that night, 20 escalations sat buffered
# for 8.5h). These helpers add a configurable active alert that does not depend
# on any pane or its backend status-line: an OS-level macOS notification, a
# herdr notification, or a captain-supplied command (push to a phone, etc.).
# Every channel is best-effort - a missing or failing channel logs and is
# skipped, never crashing the daemon loop - and the durable marker plus the tmux
# flash stay exactly as before.
#
# Config: config/wedge-alarm (local, gitignored), one channel directive per
# non-empty, non-comment line. FM_WEDGE_ALARM_CHANNEL overrides the file with a
# single directive. Directives:
#   off              disable the active alert entirely, regardless of position
#                    (marker + flash remain)
#   auto | default   platform default: macOS -> osascript; otherwise none
#   osascript        macOS Notification Center banner (backend-independent)
#   sound:off        silence macOS banners (default sound otherwise)
#   herdr            herdr UI notification (herdr notification show)
#   command:<cmd>    run <cmd> via `sh -c`, summary on $1 and on stdin
# An absent config means auto, i.e. default-ON on macOS: the alarm's whole
# purpose is to remain visible, so the reachable OS channel fires unless
# explicitly disabled; sound:off keeps the banner without sound.

# Print the configured channel directives, one per line. FM_WEDGE_ALARM_CHANNEL
# wins (a single directive); else each non-empty, non-comment line of
# config/wedge-alarm; "auto" follows when only sound:off (or nothing) was set.
wedge_alarm_configured_channels() {
  local cfg line found=
  if [ -n "${FM_WEDGE_ALARM_CHANNEL:-}" ]; then
    printf '%s\n' "$FM_WEDGE_ALARM_CHANNEL"
    [ "$FM_WEDGE_ALARM_CHANNEL" = sound:off ] && printf 'auto\n'
    return 0
  fi
  cfg="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}/wedge-alarm"
  if [ -f "$cfg" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line#"${line%%[![:space:]]*}"}"
      line="${line%"${line##*[![:space:]]}"}"
      [ -n "$line" ] || continue
      case "$line" in '#'*) continue ;; esac
      printf '%s\n' "$line"
      [ "$line" = sound:off ] || found=1
    done < "$cfg"
  fi
  [ -n "$found" ] || printf 'auto\n'
}

# Resolve the platform's default OS-level channel for `auto`. macOS reaches the
# captain via an osascript Notification Center banner; other platforms have no
# built-in OS channel (the captain wires a command: directive), so this prints
# nothing and wedge_alarm_notify logs that the marker is the only signal.
wedge_alarm_platform_default() {
  case "$(uname)" in
    Darwin) command -v osascript >/dev/null 2>&1 && printf 'osascript' ;;
    *) : ;;
  esac
}

wedge_alarm_run_bounded() {
  local channel=$1 timeout monitor_was_on=0 pid start elapsed rc
  shift
  timeout=${FM_WEDGE_ALARM_TIMEOUT_SECS:-$WEDGE_ALARM_TIMEOUT_SECS_DEFAULT}
  case "$timeout" in
    ''|*[!0-9]*) timeout=$WEDGE_ALARM_TIMEOUT_SECS_DEFAULT ;;
    *) [ "$timeout" -gt 0 ] 2>/dev/null || timeout=$WEDGE_ALARM_TIMEOUT_SECS_DEFAULT ;;
  esac
  case $- in *m*) monitor_was_on=1 ;; esac
  set -m 2>/dev/null || true
  case $- in
    *m*) ;;
    *) log "wedge alarm: ${channel} notifier skipped because its watchdog could not start"; return 125 ;;
  esac
  "$@" &
  pid=$!
  WEDGE_ALARM_NOTIFIER_PID=$pid
  start=$SECONDS
  while kill -0 "-$pid" 2>/dev/null; do
    elapsed=$((SECONDS - start))
    if [ "$elapsed" -ge "$timeout" ]; then
      wedge_alarm_stop_active_notifier
      [ "$monitor_was_on" -eq 1 ] || set +m 2>/dev/null || true
      log "wedge alarm: ${channel} notifier timed out after ${elapsed}s (limit ${timeout}s)"
      return 124
    fi
    sleep 0.1
  done
  if wait "$pid"; then rc=0; else rc=$?; fi
  WEDGE_ALARM_NOTIFIER_PID=
  [ "$monitor_was_on" -eq 1 ] || set +m 2>/dev/null || true
  return "$rc"
}

wedge_alarm_stop_active_notifier() {
  local pid=${WEDGE_ALARM_NOTIFIER_PID:-}
  [ -n "$pid" ] || return 0
  WEDGE_ALARM_NOTIFIER_PID=
  kill -TERM "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
  sleep 0.2
  kill -KILL "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}

# The single execution seam for every configured notifier channel.
# FM_WEDGE_ALARM_EXEC, when set, REPLACES the real notifier: the resolved channel
# name and summary are handed to that command instead of ever invoking osascript
# or herdr or a captain-supplied command. This is the one injection point the test harness forces to a recorder
# so no test can post a real desktop notification - the library-mode guard at the
# foot of this file defaults it to "discard" whenever the daemon is SOURCED
# rather than executed, which is the only way a test reaches these functions. The
# special value "discard" fires nothing; unset means production (the executed
# daemon), so the real channels fire.
wedge_alarm_os_notifier_override() {  # <channel> <summary>
  local channel=$1 summary=$2 rc exec_override=${FM_WEDGE_ALARM_EXEC:-}
  case "$exec_override" in
    '') return 2 ;;
    discard) return 0 ;;
    *)
      wedge_alarm_run_bounded "$channel" "$exec_override" "$channel" "$summary" >/dev/null 2>&1
      rc=$?
      [ "$rc" -eq 0 ] && return 0
      log "wedge alarm: notifier override exited $rc for channel '$channel'"
      return 1 ;;
  esac
}

# Post a macOS Notification Center banner. `display notification` is OS-level,
# independent of any terminal pane or multiplexer status-line. The summary is
# passed as an argv item (never interpolated into the AppleScript source) so its
# text can never break the script. sound:off omits the `sound name` clause
# entirely, because macOS still treats an empty `sound name ""` as a sounding
# notification. Best-effort: logs and returns 1 on failure.
wedge_alarm_via_osascript() {  # <summary>
  local summary=$1 rc sound=${WEDGE_ALARM_SOUND:-Basso}
  local script='display notification (item 1 of argv) with title "firstmate: away-mode escalations WEDGED"'
  local -a args=("$summary")
  if [ "$sound" != off ]; then
    script="$script sound name (item 2 of argv)"
    args+=("$sound")
  fi
  wedge_alarm_os_notifier_override osascript "$summary"
  rc=$?
  case "$rc" in
    0) return 0 ;;
    1) return 1 ;;
  esac
  command -v osascript >/dev/null 2>&1 || {
    log "wedge alarm: osascript not found; cannot post a macOS notification"; return 1; }
  wedge_alarm_run_bounded osascript osascript -e 'on run argv' \
    -e "$script" \
    -e 'end run' "${args[@]}" >/dev/null 2>&1 && return 0
  log "wedge alarm: osascript notification failed"
  return 1
}

# Post a herdr UI notification - herdr's own surface, separate from the pane and
# its status-line. Best-effort: logs and returns 1 on failure.
wedge_alarm_via_herdr() {  # <summary>
  local summary=$1 rc
  wedge_alarm_os_notifier_override herdr "$summary"
  rc=$?
  case "$rc" in
    0) return 0 ;;
    1) return 1 ;;
  esac
  command -v herdr >/dev/null 2>&1 || {
    log "wedge alarm: herdr not found; cannot post a herdr notification"; return 1; }
  wedge_alarm_run_bounded herdr herdr notification show "firstmate: away-mode escalations WEDGED" \
    --body "$summary" --sound request >/dev/null 2>&1 && return 0
  log "wedge alarm: herdr notification failed"
  return 1
}

# Raise Firstmate's own Rex alert on the supervisor pane: a blocked program-status
# record (id=fm-wedge) plus an OSC 777 desktop notification, which badges that tab
# and returns the captain to the pane (bin/backends/rex.sh fm_backend_rex_alert).
# Used only when config/wedge-alarm names `rex`; `auto` never adds it. Needs the
# supervisor backend to be rex. Best-effort: logs and returns 1 on failure.
WEDGE_ALARM_REX_RAISED=0
wedge_alarm_via_rex() {  # <summary>
  local summary=$1 rc backend target
  wedge_alarm_os_notifier_override rex "$summary"
  rc=$?
  case "$rc" in
    0) return 0 ;;
    1) return 1 ;;
  esac
  backend="${FM_SUPERVISOR_BACKEND:-$FM_SUPERVISOR_BACKEND_DEFAULT}"
  target="${FM_SUPERVISOR_TARGET:-$FM_SUPERVISOR_TARGET_DEFAULT}"
  [ "$backend" = rex ] || {
    log "wedge alarm: rex channel needs a Rex supervisor pane (supervisor backend is ${backend:-unset})"; return 1; }
  fm_backend_source rex >/dev/null 2>&1 || {
    log "wedge alarm: the rex adapter could not be loaded"; return 1; }
  if wedge_alarm_run_bounded rex fm_backend_rex_alert "$target" "firstmate: away-mode escalations WEDGED" "$summary" >/dev/null 2>&1; then
    WEDGE_ALARM_REX_RAISED=1
    return 0
  fi
  log "wedge alarm: rex alert could not be written to the supervisor pane"
  return 1
}

# Remove a raised Rex alert once a digest is delivered. Best-effort.
wedge_alarm_rex_clear() {
  [ "$WEDGE_ALARM_REX_RAISED" = 1 ] || return 0
  WEDGE_ALARM_REX_RAISED=0
  fm_backend_source rex >/dev/null 2>&1 || return 0
  fm_backend_rex_alert_clear "${FM_SUPERVISOR_TARGET:-$FM_SUPERVISOR_TARGET_DEFAULT}" >/dev/null 2>&1 || true
}

# Run a captain-supplied command with the summary on $1 and on stdin, so an
# alert can reach a phone/pager (ntfy, Slack, SMS) even when the captain is away
# from the machine entirely. Best-effort: logs and returns 1 on failure. A
# failure names the command's last stderr line, so a misconfigured channel
# (a missing handle, a bad token) says why; the configured command itself stays
# redacted, and URL query strings are cut from that line because they can carry
# a token. WEDGE_ALARM_CHANNEL_ERROR carries the reason to wedge_alarm_notify.
wedge_alarm_via_command() {  # <cmd> <summary>
  local cmd=$1 summary=$2 rc errf reason=''
  if [ "${WEDGE_ALARM_EMIT_ACTIVE:-}" != 1 ]; then
    wedge_alarm_emit command "$summary" "$cmd"
    return $?
  fi
  [ -n "$cmd" ] || { WEDGE_ALARM_CHANNEL_ERROR="empty command"; log "wedge alarm: empty command: channel; nothing to run"; return 1; }
  errf=$(mktemp "${TMPDIR:-/tmp}/fm-wedge-alarm-err.XXXXXX" 2>/dev/null) || errf=
  wedge_alarm_run_bounded command sh -c "$cmd" fm-wedge-alarm "$summary" \
    <<< "$summary" >/dev/null 2>"${errf:-/dev/null}"
  rc=$?
  if [ -n "$errf" ]; then
    reason=$(grep -v '^[[:space:]]*$' "$errf" 2>/dev/null | tail -n 1 | sed 's/?[^[:space:]]*/?.../g')
    rm -f "$errf"
    _utf8_prefix "$reason" 160 reason
  fi
  [ "$rc" -eq 0 ] && return 0
  WEDGE_ALARM_CHANNEL_ERROR="exited $rc${reason:+: $reason}"
  log "wedge alarm: command channel exited $rc${reason:+: $reason} (command redacted)"
  return 1
}

wedge_alarm_emit() {  # <channel> <summary>
  local channel=$1 summary=$2 cmd=${3:-} rc exec_override=${FM_WEDGE_ALARM_EXEC:-} WEDGE_ALARM_EMIT_ACTIVE=1
  case "$exec_override" in
    '') ;;
    discard) return 0 ;;
    *)
      wedge_alarm_run_bounded "$channel" "$exec_override" "$channel" "$summary" >/dev/null 2>&1
      rc=$?
      [ "$rc" -eq 0 ] && return 0
      log "wedge alarm: notifier override exited $rc for channel '$channel'"
      return 1 ;;
  esac
  case "$channel" in
    osascript) wedge_alarm_via_osascript "$summary" ;;
    herdr) wedge_alarm_via_herdr "$summary" ;;
    rex) wedge_alarm_via_rex "$summary" ;;
    command) wedge_alarm_via_command "$cmd" "$summary" ;;
  esac
}

# Fire every configured active-alert channel, best-effort. Always returns 0: a
# channel failure can never abort inject_wedge_alarm or the daemon loop. Any
# `off` directive disables the alert, regardless of position; an unresolvable
# `auto` (no OS channel on this platform) logs that the durable marker is the
# only signal. Every notifier routes through the test-forced recorder seam.
# Each failed channel is named in WEDGE_ALARM_CHANNEL_FAILURES, which
# inject_wedge_alarm puts on the marker's first line so the return summary
# shows a misconfigured channel. When every configured channel failed, the
# platform's OS channel fires as a fallback if it was not already tried, so a
# broken command channel alone never leaves the alarm silent.
wedge_alarm_notify() {  # <summary> <marker>
  local summary=$1 marker=$2 ch fired=0 tried_os='' fallback WEDGE_ALARM_SOUND=Basso
  local -a channels=()
  WEDGE_ALARM_CHANNEL_FAILURES=
  while IFS= read -r ch; do
    [ -n "$ch" ] || continue
    channels+=("$ch")
  done < <(wedge_alarm_configured_channels)
  for ch in "${channels[@]}"; do
    [ "$ch" = off ] && return 0
    [ "$ch" = sound:off ] && WEDGE_ALARM_SOUND=off
  done
  for ch in "${channels[@]}"; do
    case "$ch" in auto|default) ch=$(wedge_alarm_platform_default) ;; esac
    case "$ch" in
      sound:off) ;;
      '') log "wedge alarm: no OS-level alert channel on $(uname); durable marker $marker is the only signal - set config/wedge-alarm (e.g. a command: directive)" ;;
      osascript|herdr|rex)
        [ "$ch" != osascript ] || tried_os=1
        _wedge_alarm_try "$ch" "$summary" && fired=1 ;;
      command:*) _wedge_alarm_try command "$summary" "${ch#command:}" && fired=1 ;;
      *) _wedge_alarm_channel_failed "unrecognized directive"
         log "wedge alarm: unrecognized active-alert channel directive (redacted); marker still written" ;;
    esac
  done
  if [ "$fired" = 0 ] && [ -n "$WEDGE_ALARM_CHANNEL_FAILURES" ] && [ -z "$tried_os" ]; then
    fallback=$(wedge_alarm_platform_default)
    if [ -n "$fallback" ]; then
      log "wedge alarm: every configured channel failed; falling back to $fallback"
      wedge_alarm_emit "$fallback" "$summary (alarm channel failed: $WEDGE_ALARM_CHANNEL_FAILURES)" || true
    fi
  fi
  return 0
}

# _wedge_alarm_channel_failed: add one failure to WEDGE_ALARM_CHANNEL_FAILURES.
_wedge_alarm_channel_failed() {  # <description>
  WEDGE_ALARM_CHANNEL_FAILURES="${WEDGE_ALARM_CHANNEL_FAILURES:+$WEDGE_ALARM_CHANNEL_FAILURES; }$1"
}

# _wedge_alarm_try: emit one channel, recording its failure with the reason
# the notifier left in WEDGE_ALARM_CHANNEL_ERROR.
_wedge_alarm_try() {  # <channel> <summary> [cmd]
  WEDGE_ALARM_CHANNEL_ERROR=''
  wedge_alarm_emit "$@" && return 0
  _wedge_alarm_channel_failed "$1${WEDGE_ALARM_CHANNEL_ERROR:+ $WEDGE_ALARM_CHANNEL_ERROR}"
  return 1
}

# Raise a loud, rate-limited alarm when escalations cannot be delivered after
# max-defer (the supervisor endpoint is genuinely busy/wedged, the initial send
# fails, or the submit's Enter is swallowed). The daemon must NEVER silently
# wedge: this logs an ERROR naming the last delivery failure, drops a durable
# marker firstmate/recovery can surface, flashes the tmux supervisor client's
# status line when applicable, and attempts a
# configurable backend-independent active alert (wedge_alarm_notify). Nothing
# is lost - the buffer and the
# wake-queue both survive - but the stall stops being invisible.
inject_wedge_alarm() {  # <state> <age-seconds>
  local state=$1 age=$2 marker target backend max_defer now notify=1
  marker="$state/.subsuper-inject-wedged"
  max_defer="${FM_MAX_DEFER_SECS:-$MAX_DEFER_SECS_DEFAULT}"
  # Re-alarm at most once per max-defer window so a long wedge does not spam.
  if [ "$(_file_age "$marker")" -lt "$max_defer" ]; then
    return 0
  fi
  now=$(_now)
  if [ "$WEDGE_ALARM_LAST_EPOCH" -gt 0 ] && [ $((now - WEDGE_ALARM_LAST_EPOCH)) -lt "$max_defer" ]; then
    notify=0
  else
    WEDGE_ALARM_LAST_EPOCH=$now
    log "ERROR: away-mode escalation undelivered ${age}s; last delivery failure: ${INJECT_LAST_FAILURE:-not recorded}. Buffer + wake-queue preserved; alarm marker written."
  fi
  _wedge_alarm_marker_write "$state" "$age"
  target="${FM_SUPERVISOR_TARGET:-$FM_SUPERVISOR_TARGET_DEFAULT}"
  backend="${FM_SUPERVISOR_BACKEND:-$FM_SUPERVISOR_BACKEND_DEFAULT}"
  # Best-effort status-line flash. tmux's display-message is a client-side OSD
  # with no herdr equivalent; the log line + durable marker above are already
  # the primary, backend-independent signal, so a non-tmux backend just skips
  # this cosmetic extra rather than attempting an unsupported call.
  if [ "$backend" = tmux ]; then
    tmux display-message -t "$target" "fm: away-mode escalations WEDGED ${age}s — see $marker" 2>/dev/null || true
  fi
  # Backend-independent active alert. Unlike the tmux flash above (skipped on
  # every non-tmux backend), this can reach the captain even when every endpoint and
  # its backend status-line is unreadable - the gap the 2026-07-10 overnight
  # incident fell through. Configurable and best-effort; the marker above stays
  # the durable record whether or not any channel fires.
  if [ "$notify" -eq 1 ]; then
    wedge_alarm_notify "away-mode escalations WEDGED ${age}s undelivered - see $marker" "$marker"
    # A channel that failed is named on the marker's first line, which the
    # return summary shows; a throttled re-alarm keeps the last result.
    [ -z "${WEDGE_ALARM_CHANNEL_FAILURES:-}" ] || _wedge_alarm_marker_write "$state" "$age"
  fi
}

# _wedge_alarm_marker_write: the durable wedge marker. Its first line is what
# bin/fm-afk-return.sh surfaces, so it carries a failed alarm channel too.
_wedge_alarm_marker_write() {  # <state> <age-seconds>
  {
    printf 'fm away-mode inject WEDGED: %ss undelivered as of %s%s\n' "$2" "$(date '+%Y-%m-%dT%H:%M:%S%z')" \
      "${WEDGE_ALARM_CHANNEL_FAILURES:+; alarm channel failed: $WEDGE_ALARM_CHANNEL_FAILURES}"
    printf 'Last delivery failure: %s\n' "${INJECT_LAST_FAILURE:-not recorded}"
    printf 'The supervisor pane could not accept an escalation. Buffered items:\n'
    cat "$1/.subsuper-escalations" 2>/dev/null
  } 2>/dev/null > "$1/.subsuper-inject-wedged" || true
}

_oldest_line_age() {  # <buf> -> seconds since the oldest buffered item first arrived (sidecar epoch)
  local f=$1 since
  [ -s "$f" ] || { echo 999999; return; }
  since="${f}.since"
  if [ -r "$since" ]; then
    echo $(( $(_now) - $(cat "$since" 2>/dev/null || echo 0) ))
  else
    echo 999999
  fi
}

# --- housekeeping (runs every tick while the watcher is mid-cycle) ----------
# Cheap jobs, each guarded so an empty/quiet fleet costs near zero:
#  1) batch flush: if the escalation buffer's oldest content is older than
#     ESCALATE_BATCH_SECS (or batching is disabled), inject one digest.
#  1b) max-defer escape: if the buffer is STILL undelivered past MAX_DEFER_SECS,
#     attempt one normal delivery; if it cannot confirm, raise the wedge alarm.
#     Never silently defer forever.
#  2) stale recheck: for each pending stale marker past STALE_ESCALATE_SECS,
#     re-peek the pane; still idle -> escalate (wedge); resumed -> clear marker;
#     T3 unknown -> escalate while retaining the pending recheck.
#  2b) pause re-surface: for each declared-wait marker past PAUSE_RESURFACE_SECS,
#     re-peek; gone -> clear; still declaring the wait, on an idle OR a busy pane
#     -> escalate a recheck digest naming which human the wait is on, and reset
#     the window (repeating bounded re-surface, never a wedge).
#  3) heartbeat scan: every HEARTBEAT_SCAN_SECS, run the catch-all status scan in
#     the block below and escalate what it finds; that block owns its file set.
reconcile_overdue_pause() {  # <state> <task> -> reconcile worker events after overdue decision
  local state=$1 task=$2 statusf="$1/$2.status" marker="$1/.paused-overdue-$2" identity marker_identity offset size added line verb key resume=0 rc prior_pause new_pause pause_verb=${FM_CLASSIFY_PAUSED_VERB:-$FM_CLASSIFY_PAUSED_VERB_DEFAULT} resolve_verb=${FM_CLASSIFY_RESOLVE_VERB:-$FM_CLASSIFY_RESOLVE_VERB_DEFAULT} legacy_re="^[[:space:]]*(${FM_CAPTAIN_RE:-$FM_CLASSIFY_CAPTAIN_RE_DEFAULT})"
  fm_pause_ceiling_enabled || return 1
  [ -f "$marker" ] || return 1
  [ -f "$statusf" ] || return 2
  if [ "$(uname)" = Darwin ]; then
    identity=$(/usr/bin/stat -f '%d %i' "$statusf" 2>/dev/null) || return 2
  else
    identity=$(stat -c '%d %i' "$statusf" 2>/dev/null) || return 2
  fi
  IFS=: read -r marker_identity offset < "$marker" || [ -n "$offset" ] || { rm -f "$marker"; return 1; }
  size=$(_fm_status_file_size "$statusf") || return 2
  case "$offset:$size" in *[!0-9:]*) rm -f "$marker"; return 1 ;; esac
  if [ "$identity" != "$marker_identity" ] || [ "$size" -lt "$offset" ]; then
    rm -f "$marker"; return 1
  fi
  [ "$size" -gt "$offset" ] || return 0
  added=$(_fm_status_read_span "$statusf" "$offset" "$((size - offset))") || return 2
  pause_line=$(_fm_status_read_span "$statusf" 0 "$offset" | grep -E "^$pause_verb([[:space:]]|:)" | tail -n 1)
  _fm_status_unstamped "$pause_line" prior_pause
  while IFS= read -r line || [ -n "$line" ]; do
    verb=$(status_line_verb "$line")
    _fm_status_line_is_event "$line" "$legacy_re" || continue
    case "$verb" in
      blocked) ;;
      "$resolve_verb")
        key=$(_fm_decision_key "$line" '') || key=
        [ "$key" = "paused-overdue-$task" ] && { rm -f "$marker"; return 1; }
        ;;
      "$pause_verb")
        _fm_status_unstamped "$line" new_pause
        [ "$new_pause" = "$prior_pause" ] || resume=1
        ;;
      *) resume=1 ;;
    esac
  done <<EOF
$added
EOF
  [ "$resume" -eq 1 ] || return 0
  fm_wake_status_append_self_announced "$state" "$statusf" "$resolve_verb [key=paused-overdue-$task]: worker pause changed"
  rc=$?
  [ "$rc" -eq 0 ] || [ "$rc" -eq 1 ] || return 2
  rm -f "$marker"
  return 1
}

# The overdue marker's second line records that the daemon queued the alert. Only
# that hides the blocker from wake classification: a marker without it is the
# watcher's, or an enqueue that failed, and either way the supervisor heard nothing.
overdue_delivered_key() {  # <state> <task>
  fm_pause_ceiling_enabled || return 0
  [ -z "$(sed -n 2p "$1/.paused-overdue-$2" 2>/dev/null)" ] || printf 'paused-overdue-%s' "$2"
}

#  4) submit-failure capture retention: prune_submit_failure_captures, so a
#     pane capture ages out without another failure being recorded.
housekeeping() {  # <state>
  local state=$1 now due f key task win marker age last max_defer oldest pause_secs marker_epoch until bounded_until pause_reason dialog_name persisted append_rc size seen_identity overdue_marker overdue_task pause_identity pause_size record
  now=$(_now)
  for overdue_marker in "$state"/.paused-overdue-*; do
    [ -f "$overdue_marker" ] || continue
    overdue_task=${overdue_marker##*/}; overdue_task=${overdue_task#.paused-overdue-}
    reconcile_overdue_pause "$state" "$overdue_task" || true
  done
  migrate_watcher_pause_markers "$state"

  # (1) batch flush
  if [ "${FM_ESCALATE_BATCH_SECS:-$ESCALATE_BATCH_SECS_DEFAULT}" -le 0 ]; then
    escalate_flush "$state" || true
  else
    due=$(_oldest_line_age "$state/.subsuper-escalations")
    if [ "$due" -ge "${FM_ESCALATE_BATCH_SECS:-$ESCALATE_BATCH_SECS_DEFAULT}" ]; then
      escalate_flush "$state" || true
    fi
  fi

  # (1b) max-defer escape. If anything is still buffered past MAX_DEFER_SECS,
  # retry the normal delivery path. If that still cannot confirm, raise a loud
  # wedge alarm while preserving the buffer.
  max_defer=${FM_MAX_DEFER_SECS:-$MAX_DEFER_SECS_DEFAULT}
  if afk_active "$state" && [ "$max_defer" -gt 0 ] && [ -s "$state/.subsuper-escalations" ]; then
    oldest=$(_oldest_line_age "$state/.subsuper-escalations")
    # Throttle the alarm to once per max-defer window (the wedge marker doubles
    # as the throttle). A successful flush clears the buffer; a failed one alarms
    # and waits.
    if [ "$oldest" -ge "$max_defer" ] \
       && [ "$(_file_age "$state/.subsuper-inject-wedged")" -ge "$max_defer" ]; then
      if escalate_flush "$state"; then
        log "inject recovered: max-defer flush succeeded after ${oldest}s undelivered"
        rm -f "$state/.subsuper-inject-wedged"
      else
        inject_wedge_alarm "$state" "$oldest"
      fi
    fi
  fi

  # (2) stale persistence recheck
  for marker in "$state"/.subsuper-stale-*; do
    [ -e "$marker" ] || continue
    key="${marker##*.subsuper-stale-}"
    # Reconstruct the backend target from metadata, with the live tmux list as the
    # legacy fallback for old markers that predate meta lookup.
    win=$(window_for_task "$key" "$state" 2>/dev/null || true)
    if [ -z "$win" ]; then
      # Window gone (task torn down): drop the marker, nothing to escalate.
      stale_marker_remove_key "$key" "$state"; continue
    fi
    task=$(window_to_task "$win" "$state")
    last=$(status_declared_wait_line "$state/$task.status")
    if [ -n "$last" ] && status_is_paused_or_captain_held "$last"; then
      reconcile_pause_tracking "$win" "$state" "$last"
      continue
    fi
    age=$(( now - $(cat "$marker" 2>/dev/null || echo "$now") ))
    [ "$age" -ge "${FM_STALE_ESCALATE_SECS:-$STALE_ESCALATE_SECS_DEFAULT}" ] || continue
    stale_window_is_busy "$win" "$state"
    case "$?" in
      0|2) stale_marker_remove_key "$key" "$state" ;;
      3) if [ ! -e "$state/.subsuper-reported-stale-$key" ] \
           && escalate_add "$state" "stale persisted ${age}s (possible wedge): $win"; then
           _now > "$state/.subsuper-reported-stale-$key"
         fi ;;
      *)
        if [ -e "$state/.subsuper-reported-stale-$key" ]; then
          stale_marker_remove_key "$key" "$state"
          continue
        fi
        dialog_name=$(cat "$state/.subsuper-dialog-$key" 2>/dev/null || true)
        if [ -n "$dialog_name" ]; then
          persisted="stale persisted ${age}s (possible wedge, blocked-on-prompt: $dialog_name): $win"
        else
          persisted="stale persisted ${age}s (possible wedge): $win"
        fi
        if escalate_add "$state" "$persisted"; then
          stale_marker_remove_key "$key" "$state"
        fi
        ;;
    esac
  done

  # (2b) pause re-surface recheck. A declared wait is waiting, not wedged (fm-classify-lib.sh's
  # status_is_paused_or_captain_held owns which declarations qualify), so it is
  # rechecked on a much longer cadence than a wedge (PAUSE_RESURFACE_SECS) and never
  # escalated as one - but it MUST re-surface, so neither a forgotten pause nor a
  # forgotten captain hold can rot invisibly. Past the window: gone -> drop; still
  # declaring the wait -> escalate a recheck digest and reset the marker so the window
  # repeats. The digest names WHICH human the wait is on, because the captain is the
  # one reading it: an external dependency for a paused: declaration, and the captain
  # themself for a verified hold transfer.
  # Pane busy state does NOT end the wait. A declared wait can legitimately hold a
  # pane busy - a worker parked on a long foreground call it keeps live for as long
  # as the wait lasts - so reading busy as "the crew resumed" retires the window of
  # exactly the declaration that needs it. The crew's own latest status line is the
  # authority, and the loop head above already drops the marker the moment that line
  # stops declaring the wait.
  pause_secs=${FM_PAUSE_RESURFACE_SECS:-$FM_PAUSE_RESURFACE_SECS_DEFAULT}
  for marker in "$state"/.subsuper-paused-*; do
    [ -e "$marker" ] || continue
    key="${marker##*.subsuper-paused-}"
    win=$(window_for_task "$key" "$state" 2>/dev/null || true)
    if [ -z "$win" ]; then
      rm -f "$marker"; continue
    fi
    task=$(window_to_task "$win" "$state")
    if fm_pause_ceiling_enabled; then
      if [ "$(uname)" = Darwin ]; then
        pause_identity=$(/usr/bin/stat -f '%d %i' "$state/$task.status" 2>/dev/null) || continue
      else
        pause_identity=$(stat -c '%d %i' "$state/$task.status" 2>/dev/null) || continue
      fi
      pause_size=$(_fm_status_file_size "$state/$task.status") || continue
    fi
    last=$(status_declared_wait_line "$state/$task.status")
    if [ -z "$last" ] || ! status_is_paused_or_captain_held "$last"; then
      reconcile_pause_tracking "$win" "$state" "$last"
      continue
    fi
    marker_epoch=$(cat "$marker" 2>/dev/null || echo "$now")
    case "$marker_epoch" in ''|*[!0-9]*) marker_epoch=$now ;; esac
    age=$(( now - marker_epoch ))
    due="$state/.subsuper-pause-until-due-$key"
    until=
    bounded_until=0
    if status_is_captain_held "$last" && fm_afk_contract_away_present "$state"; then
      continue
    fi
    status_mtime=$(_stat_file_mtime "$state/$task.status" 2>/dev/null || echo "$now")
    status_age=$(status_pause_age "$last" "$(( now - status_mtime ))" "$now")
    if fm_afk_contract_present "$state" && status_is_paused "$last" && status_pause_is_overdue "$last" "$status_age" "$now"; then
      overdue_marker="$state/.paused-overdue-$task"
      if [ ! -e "$overdue_marker" ] && ! status_open_decisions "$state/$task.status" | grep -Fq "paused-overdue-$task"; then
        blocked_line="blocked [key=paused-overdue-$task]: paused ${status_age}s, wait overdue - decide or release"
        fm_wake_status_append_self_announced "$state" "$state/$task.status" "$blocked_line"; append_rc=$?
        [ "$append_rc" -eq 0 ] || [ "$append_rc" -eq 1 ] || continue
        size=$(LC_ALL=C awk -v prefix="blocked [key=paused-overdue-$task]" '
          { end = offset + length($0) + 1; if (index($0, prefix) == 1) found = end; offset = end }
          END { if (found) print found; else exit 1 }
        ' "$state/$task.status") || continue
        printf '%s:%s\n' "$pause_identity" "$pause_size" > "$overdue_marker" || continue
        reconcile_overdue_pause "$state" "$task" || continue
        # A failed enqueue leaves the decision open for the next scan to raise.
        if escalate_add "$state" "stale: $win (paused ${status_age}s, wait overdue - decide or release)"; then
          printf 'delivered\n' >> "$overdue_marker"
          record=$(status_span_first_actionable_record "$state/$task.status" \
            "$(status_seen_offset "$state" "$task")" '' '' "paused-overdue-$task")
          if [ "$?" -eq 1 ]; then
            seen_identity=$(_fm_open_decisions_file_ident "$state/$task.status") || seen_identity=
            [ -n "$seen_identity" ] && mark_status_seen "$state" "$task" "$size" "$seen_identity" || true
          fi
        fi
        _now > "$marker"
      fi
      continue
    fi
    if until=$(status_paused_until "$last"); then
      if [ "$now" -lt "$until" ] && [ "$age" -lt "$pause_secs" ]; then
        continue
      elif [ "$now" -lt "$until" ]; then
        bounded_until=1
      elif [ "$(cat "$due" 2>/dev/null || true)" = "$until" ]; then
        [ "$age" -ge "$pause_secs" ] || continue
      fi
    else
      [ "$age" -ge "$pause_secs" ] || continue
    fi
    # Removal probe only: stale_window_is_busy owns when exit code 2 means gone.
    # T3 native uncertainty keeps the recheck pending. The busy/idle verdict is
    # deliberately discarded here. Do NOT reinstate a `0)` arm dropping the marker
    # on busy: migrate_watcher_pause_markers recreates it with a fresh timestamp on
    # the very next tick while the declaration still stands, so the window would
    # restart forever and the wait would never mature into its one recheck.
    stale_window_is_busy "$win" "$state"
    case "$?" in
      2) rm -f "$marker" ;;
      *)
        last=$(status_declared_wait_line "$state/$task.status")
        if [ -n "$last" ] && status_is_captain_held "$last"; then
          if escalate_add "$state" "captain-held ${age}s (awaiting the captain, answer the held decision or release the hold): $win"; then
            _now > "$marker"
          fi
        elif [ -n "$last" ] && status_is_paused "$last"; then
          if [ "$bounded_until" -eq 1 ]; then
            pause_reason="paused ${age}s (awaiting external, the declared time is beyond the recheck cadence; confirm the wait still holds): $win"
          else
            pause_reason="paused ${age}s (awaiting external, recheck whether the wait still holds): $win"
          fi
          if escalate_add "$state" "$pause_reason"; then
            _now > "$marker"
            if [ -n "$until" ] && [ "$now" -ge "$until" ]; then
              printf '%s\n' "$until" > "$due"
            fi
          fi
        else
          rm -f "$marker"
        fi
        ;;
    esac
  done

  # (3) heartbeat scan (catch-all for a captain-relevant status the per-wake
  #     classifier may have missed). Cheap: status files only, no tmux. It walks
  #     every log rather than only those whose LAST line looks captain-relevant,
  #     because the event this backstop most needs to catch is precisely one a
  #     later routine append has already moved past; fm-classify-lib.sh's span
  #     read decides relevance, and the classified-through offset is the dedup.
  #     A remote mate's own parent channel is not a self-home task status log,
  #     so it is excluded here exactly as in the watcher's twin backstop
  #     (fm-watch.sh heartbeat_scan_finds_actionable); the home-shape-aware
  #     resolution lives in status_scan_parent_channel_exclude.
  if [ "$(_file_age "$state/.subsuper-last-scan")" -ge "${FM_HEARTBEAT_SCAN_SECS:-$HEARTBEAT_SCAN_SECS_DEFAULT}" ]; then
    _now > "$state/.subsuper-last-scan"
    local event record rest endpoint ident rc exclude
    exclude=$(status_scan_parent_channel_exclude "$state")
    for f in "$state"/*.status; do
      [ -e "$f" ] || [ -L "$f" ] || continue
      [ "$f" = "$exclude" ] && continue
      task=$(basename "$f"); task="${task%.status}"
      record=$(status_span_first_actionable_record "$f" \
        "$(status_seen_offset "$state" "$task")" '' '' \
        "$(overdue_delivered_key "$state" "$task")")
      rc=$?
      if [ "$rc" -eq 2 ]; then
        ident=$(status_observed_signature "$f")
        status_presentation_marker_reported_matches "$(_seen_status_path "$state" "$task")" "$ident" \
          && continue
        if escalate_add "$state" "$(basename "$f"): unreadable status span (catch-all scan)"; then
          status_presentation_marker_report "$(_seen_status_path "$state" "$task")" "$ident" || true
        fi
        continue
      fi
      [ "$rc" -eq 1 ] && [ -z "$record" ] && continue
      endpoint=${record%%$'\t'*}
      rest=${record#*$'\t'}; ident=${rest%%$'\t'*}
      if [ "$rc" -eq 0 ]; then
        event=${rest#*$'\t'}
        if escalate_add "$state" "$(basename "$f"): $event (catch-all scan)"; then
          mark_status_seen "$state" "$task" "$endpoint" "$ident" || true
        fi
      elif ! mark_status_seen "$state" "$task" "$endpoint" "$ident"; then
        escalate_add "$state" "$(basename "$f"): status position commit failed (catch-all scan)"
      fi
    done
  fi

  # (4) submit-failure capture retention. Independent of whether this tick
  # recorded a failure; an empty capture directory returns immediately.
  prune_submit_failure_captures "$state"
}

# Find a recorded or live window target whose task id matches the marker key.
window_for_task() {  # <task-key> [state]
  local key=$1 state=${2:-$(_state_root)} meta task w t
  for meta in "$state"/*.meta; do
    [ -e "$meta" ] || continue
    task=$(basename "$meta"); task=${task%.meta}
    [ "$(_stale_key "$task")" = "$key" ] || continue
    w=$(fm_backend_target_of_meta "$meta")
    [ -n "$w" ] && { printf '%s' "$w"; return 0; }
  done
  for w in $(tmux list-windows -a -F '#{session_name}:#{window_name}' 2>/dev/null | grep ':fm-' || true); do
    t=$(window_to_task "$w" "$state")
    [ "$(_stale_key "$t")" = "$key" ] && { printf '%s' "$w"; return 0; }
  done
  return 1
}

# --- owned-input recovery ---------------------------------------------------
# A failed submit, whether its verdict was unknown or it only looked delivered,
# can leave the digest the daemon typed sitting in the primary's composer, and
# every later flush then defers on a composer that is not empty, so away mode
# stalls indefinitely (tests/fm-afk-owned-digest-recovery.test.sh owns the
# regression; tests/fm-afk-inject-titled-composer.test.sh covers a named
# Claude composer on tmux and herdr). So on tmux and herdr inject_msg records
# the exact digest in
# state/.subsuper-inject-owned BEFORE typing it, bound to the head of the
# escalation buffer that digest carried, and removes the record only once
# delivery is proven; every failed submit also saves a pane capture under
# state/.subsuper-submit-failures/ (prune_submit_failure_captures owns
# retention). Every later
# flush first runs recover_owned_input, which acts only on an idle pane whose
# composer the backend's ownership read (fm_tmux_composer_owned_input,
# fm_backend_herdr_composer_owned_input) proves holds exactly that digest:
#   - while the buffer still begins with the digest's events, Enter is retried
#     through the shared owner (fm_composer_owned_submit_enter); a confirmed submit
#     drops those events, and an exhausted one clears the owned digest so the
#     next flush types a fresh one;
#   - once the buffer no longer begins with them (a return or a new away window
#     reset it), the stale digest is cleared, never submitted.
# Text the daemon cannot prove it owns - a draft, added text, an unknown or
# unreadable composer - is never submitted or cleared: the flush keeps
# deferring, one capture records that state, the cause becomes the wedge
# alarm's last delivery failure, and that alarm stays the backstop. A composer that is empty again drops the record, and the digest's
# events stay buffered for a fresh digest, unless the operational record its
# doorbell named was opened meanwhile, which proves a late delivery. Herdr's
# submit already withholds Enter from an unproven Claude payload and clears it,
# but an Enter it sent and the primary never took leaves the text behind, which
# is why herdr records too. The same record lets clear_owned_input_at_exit remove the
# daemon's own unsent text when away mode ends.

# prune_submit_failure_captures: drop pane captures that have outlived the
# retention bound. Idempotent, and a no-op when the capture directory is
# absent. Removes *.txt files whose mtime is older than DIGEST_RETAIN_DAYS,
# then keeps only the newest SUBMIT_FAILURES_KEEP by filename order, the same
# order record_submit_failure uses when it names a capture. While the
# owned-digest record exists, the single newest capture is kept even past the
# age bound: that file is the pane snapshot owned-input recovery recorded, and
# a later pass removes it once the record is gone. Nothing else in the
# directory is touched.
prune_submit_failure_captures() {  # <state>
  local state=$1 dir newest='' path base old
  dir="$state/$SUBMIT_FAILURES_DIR_NAME"
  [ -d "$dir" ] || return 0
  if [ -e "$state/$INJECT_OWNED_NAME" ]; then
    newest=$(find "$dir" -type f -name '*.txt' -exec basename {} \; 2>/dev/null | sort -r | head -n 1)
  fi
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    base=${path##*/}
    [ -n "$newest" ] && [ "$base" = "$newest" ] && continue
    rm -f -- "$path" || true
  done < <(find "$dir" -type f -name '*.txt' -mtime +"$DIGEST_RETAIN_DAYS" -print 2>/dev/null)
  while IFS= read -r old; do
    [ -n "$old" ] || continue
    rm -f -- "${dir:?}/${old:?}" || true
  done < <(find "$dir" -type f -name '*.txt' -exec basename {} \; 2>/dev/null \
    | sort -r | tail -n +$((SUBMIT_FAILURES_KEEP + 1)))
  return 0
}

# record_submit_failure: save a plain capture of the supervisor pane with what
# failed, apply capture retention, and print the capture's path.
record_submit_failure() {  # <state> <backend> <target> <what>
  local state=$1 backend=$2 target=$3 what=$4 dir file
  dir="$state/$SUBMIT_FAILURES_DIR_NAME"
  mkdir -p "$dir" || return 1
  file="$dir/$(date '+%Y%m%dT%H%M%S')-$$-$RANDOM.txt"
  (
    umask 077
    {
      printf 'when: %s\nwhat: %s\nbackend: %s\ntarget: %s\ncomposer: %s\n\n' \
        "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$what" "$backend" "$target" \
        "$(fm_backend_composer_state "$backend" "$target" 2>/dev/null)"
      fm_backend_capture "$backend" "$target" 60 2>/dev/null
    } > "$file"
  ) || return 1
  prune_submit_failure_captures "$state"
  printf '%s' "$file"
}

# The owned-digest record: the typed bytes, the buffered events they carry, the
# operational record a doorbell names (empty for a typed envelope), and whether
# a turn was seen starting after its Enter (turn=1) while the composer could
# not yet confirm the text gone.
_owned_record_write() {  # <state> <target> <backend> <typed-text> <buffered-lines> <buffered-cksum> [op-record] [turn]
  local rec="$1/$INJECT_OWNED_NAME" rc=1
  if (
    umask 077
    printf 'epoch=%s\ntarget=%s\nbackend=%s\nlines=%s\nsum=%s\nrecord=%s\nturn=%s\ntext=%s\n' \
      "$(_now)" "$2" "$3" "$5" "$6" "${7:-}" "${8:-}" "$4" > "$rec.tmp"
  ); then
    mv -f "$rec.tmp" "$rec" && rc=0
  fi
  rm -f "$rec.noted" "$rec.tmp"
  return "$rc"
}

# _owned_record_read: load the record into OWNED_* globals; 1 when unusable.
_owned_record_read() {  # <record>
  local line
  OWNED_EPOCH='' OWNED_TARGET='' OWNED_BACKEND='' OWNED_LINES='' OWNED_SUM='' OWNED_TEXT='' OWNED_OPREC=''
  OWNED_TURN=''
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      epoch=*) OWNED_EPOCH=${line#epoch=} ;;
      record=*) OWNED_OPREC=${line#record=} ;;
      turn=*) OWNED_TURN=${line#turn=} ;;
      target=*) OWNED_TARGET=${line#target=} ;;
      backend=*) OWNED_BACKEND=${line#backend=} ;;
      lines=*) OWNED_LINES=${line#lines=} ;;
      sum=*) OWNED_SUM=${line#sum=} ;;
      text=*) OWNED_TEXT=${line#text=} ;;
    esac
  done < "$1" || return 1
  case "$OWNED_LINES" in ''|*[!0-9]*) OWNED_LINES=0 ;; esac
  case "$OWNED_EPOCH" in ''|*[!0-9]*) OWNED_EPOCH=$(_now) ;; esac
  [ -n "$OWNED_TEXT" ] && [ -n "$OWNED_TARGET" ] && [ -n "$OWNED_BACKEND" ]
}

# _buffer_head_matches: 0 when the buffer still begins with the <lines> events
# whose cksum was <sum> when the owned digest was typed.
_buffer_head_matches() {  # <state> <lines> <sum>
  local buf="$1/.subsuper-escalations"
  [ "$2" -gt 0 ] && [ -n "$3" ] || return 1
  [ "$(wc -l < "$buf" 2>/dev/null || echo 0)" -ge "$2" ] || return 1
  [ "$(head -n "$2" "$buf" | cksum | cut -d' ' -f1)" = "$3" ]
}

# _buffer_drop_head: remove the <lines> delivered events. Later events keep
# waiting, aged from when the delivered digest was typed.
_buffer_drop_head() {  # <state> <lines> <typed-epoch>
  local state=$1 buf="$1/.subsuper-escalations"
  tail -n +$(($2 + 1)) "$buf" > "$buf.tmp" 2>/dev/null && mv -f "$buf.tmp" "$buf"
  if [ -s "$buf" ]; then
    printf '%s\n' "$3" > "${buf}.since"
  else
    : > "$buf"
    rm -f "${buf}.since" "$state/.subsuper-inject-wedged"
  fi
}

# _owned_note_once: log and capture a composer the daemon may not touch, once
# per record, so a long run of deferrals does not fill the capture directory.
# The cause also becomes INJECT_LAST_FAILURE on every call, so each wedge alarm
# names why the owned digest is stuck rather than an older typing failure.
_owned_note_once() {  # <state> <backend> <target> <why>
  local rec="$1/$INJECT_OWNED_NAME" capture
  INJECT_LAST_FAILURE="recovery: $4"
  [ -e "$rec.noted" ] && return 0
  : > "$rec.noted"
  capture=$(record_submit_failure "$1" "$2" "$3" "owned digest not recoverable: $4") || capture='(pane capture failed)'
  log "inject recovery waiting: $4; pane capture: $capture"
}

# _owned_backend: 0 when <backend> can prove and resolve an owned digest, with
# its ownership read and key sender in OWNED_INPUT_FN and OWNED_KEY_FN, the
# callbacks fm_composer_owned_submit_enter and fm_composer_clear_owned_input
# take. tmux and herdr can; no other backend records one.
_owned_backend() {  # <backend>
  case "$1" in
    tmux) OWNED_INPUT_FN=fm_tmux_composer_owned_input; OWNED_KEY_FN=_fm_tmux_owned_key ;;
    herdr) OWNED_INPUT_FN=fm_backend_herdr_composer_owned_input; OWNED_KEY_FN=fm_backend_herdr_send_key ;;
    *) return 1 ;;
  esac
  fm_backend_source "$1"
}

# _inject_pane_busy: the busy read that proves a turn started. It reads the
# visible viewport only, so a footer left in scrollback cannot count, with the
# primary harness's own signature, or the generic one when the harness is
# unknown; a backend with native agent state (herdr) also counts its busy
# verdict. inject_msg defers while it reads busy, so a busy read after Enter
# is a transition from idle.
_inject_pane_busy() {  # <target> [backend]
  local backend=${2:-tmux} harness screen
  if [ "$backend" != tmux ] && [ "$(fm_backend_busy_state "$backend" "$1" 2>/dev/null)" = busy ]; then
    return 0
  fi
  harness=$(fm_daemon_primary_harness)
  [ "$harness" != unknown ] || harness=
  screen=$(fm_backend_visible_capture "$backend" "$1" 2>/dev/null) || return 1
  printf '%s' "$screen" | grep -v '^[[:space:]]*$' | tail -12 | fm_busy_lines_match "$harness"
}

# _inject_turn_started: the turn-started half of a delivery proof. The
# operational record the doorbell named was opened, or the pane went busy from
# an idle baseline. Prints the evidence word.
_inject_turn_started() {  # <target> <baseline-idle 0|1> [op-record] [backend]
  if [ -n "${3:-}" ] && fm_operational_record_opened "$3"; then
    printf 'record-opened'
    return 0
  fi
  if [ "$2" != 1 ] || ! _inject_pane_busy "$1" "${4:-tmux}"; then
    return 1
  fi
  printf 'busy'
}

# The owned digest was delivered: a readable composer no longer holds it, and
# a turn provably started. On herdr a composer that reads empty again is that
# proof too, as in its normal submit (fm_backend_herdr_send_text_submit): Claude
# can take a turn while native agent state stays idle throughout.
# _owned_backend has set OWNED_INPUT_FN.
_owned_submit_landed() {  # <backend> <target> <baseline-idle 0|1> <op-record>
  local rc=0
  "$OWNED_INPUT_FN" "$2" "$OWNED_TEXT" || rc=$?
  [ "$rc" = 1 ] || return 1
  _inject_turn_started "$2" "$3" "$4" "$1" >/dev/null && return 0
  [ "$1" = herdr ] && [ "$(fm_backend_composer_state herdr "$2")" = empty ]
}

# _owned_clear_presses: Ctrl+U presses that remove the digest a wrapped row at
# a time, bounded by the rows it can occupy. Herdr sizes them with its own
# payload bound, since it reports no pane width here.
_owned_clear_presses() {  # <backend> <target> <text>
  local width
  if [ "$1" = herdr ]; then
    fm_backend_herdr_proof_lines "$3"
    return 0
  fi
  width=$(tmux display-message -p -t "$2" '#{pane_width}' 2>/dev/null) || width=
  case "$width" in ''|*[!0-9]*) width=80 ;; esac
  [ "$width" -gt 8 ] || width=8
  printf '%s' $(( ${#3} / (width - 4) + 2 ))
}

# recover_owned_input: resolve an owned digest before a flush types anything.
# Returns 0 to proceed with a normal flush, 1 to defer, and 3 when the owned
# digest was submitted, so its OWNED_LINES events are delivered.
recover_owned_input() {  # <state>
  local state=$1 rec target backend rc presses err capture composer
  rec="$state/$INJECT_OWNED_NAME"
  [ -e "$rec" ] || return 0
  afk_active "$state" || { log "inject deferred: afk inactive"; return 1; }
  if ! _owned_record_read "$rec"; then
    log "inject recovery: the owned-digest record is unreadable; dropped it without touching the composer"
    rm -f "$rec" "$rec.noted"
    return 0
  fi
  target="${FM_SUPERVISOR_TARGET:-$FM_SUPERVISOR_TARGET_DEFAULT}"
  backend="${FM_SUPERVISOR_BACKEND:-tmux}"
  if [ "$OWNED_BACKEND" != "$backend" ] || [ "$OWNED_TARGET" != "$target" ] || ! _owned_backend "$backend"; then
    log "inject recovery: the owned digest was typed into $OWNED_BACKEND:$OWNED_TARGET, not $backend:$target; dropped the record without touching either"
    rm -f "$rec" "$rec.noted"
    return 0
  fi
  fm_backend_target_exists "$backend" "$target" || return 1
  if pane_is_busy "$target" "$backend" || _inject_pane_busy "$target" "$backend"; then
    INJECT_LAST_FAILURE="deferred: supervisor pane busy (agent mid-turn) with the daemon's unproven digest recorded"
    log "inject deferred: supervisor pane busy (agent mid-turn)"
    return 1
  fi
  rc=0
  "$OWNED_INPUT_FN" "$target" "$OWNED_TEXT" || rc=$?
  case "$rc" in
    0) ;;
    1)
      if [ "$(fm_backend_composer_state "$backend" "$target")" = empty ]; then
        if _buffer_head_matches "$state" "$OWNED_LINES" "$OWNED_SUM"; then
          if [ -n "$OWNED_OPREC" ] && fm_operational_record_opened "$OWNED_OPREC"; then
            log "inject delivered late: the primary opened the owned digest's record ($OWNED_LINES event(s))"
            rm -f "$rec" "$rec.noted"
            return 3
          fi
          if [ "$OWNED_TURN" = 1 ]; then
            log "inject delivered late: a turn started after its Enter and the composer is now empty ($OWNED_LINES event(s))"
            rm -f "$rec" "$rec.noted"
            return 3
          fi
        fi
        log "inject recovery: the owned digest is no longer in the composer; its events stay buffered for a fresh digest"
        rm -f "$rec" "$rec.noted"
        return 0
      fi
      _owned_note_once "$state" "$backend" "$target" "the composer holds text the daemon cannot prove it typed, so it is left untouched"
      return 1
      ;;
    *)
      # A composer the verdict identifies as holding input whose rows still
      # cannot be read is a reader gap, not a human draft: name it, so the
      # wedge alarm says the daemon's own digest is stuck.
      composer=$(fm_backend_composer_state "$backend" "$target" 2>/dev/null)
      case "$composer" in
        pending|pending-unproven)
          _owned_note_once "$state" "$backend" "$target" "the daemon's own digest may be stuck: the composer reads $composer but its rows cannot be read, so it is left untouched" ;;
        *)
          _owned_note_once "$state" "$backend" "$target" "the composer is unreadable or not identified (state=${composer:-unknown}), so the owned digest is left untouched" ;;
      esac
      return 1
      ;;
  esac
  presses=$(_owned_clear_presses "$backend" "$target" "$OWNED_TEXT")
  if ! _buffer_head_matches "$state" "$OWNED_LINES" "$OWNED_SUM"; then
    if fm_composer_clear_owned_input "$OWNED_KEY_FN" "$target" "$OWNED_TEXT" "$OWNED_INPUT_FN" "$presses"; then
      log "inject recovery: cleared a stale owned digest whose events are no longer buffered"
      rm -f "$rec" "$rec.noted"
      return 0
    fi
    INJECT_LAST_FAILURE="recovery: could not confirm clearing a stale owned digest"
    capture=$(record_submit_failure "$state" "$backend" "$target" "stale owned digest cleanup unconfirmed") || capture='(pane capture failed)'
    log "inject recovery: could not confirm clearing a stale owned digest; pane capture: $capture"
    return 1
  fi
  # The busy guard above read idle, so a busy read after Enter is a turn start.
  rc=0
  err=$(fm_composer_owned_submit_enter "$OWNED_KEY_FN" "$target" "$OWNED_TEXT" "$OWNED_INPUT_FN" "$presses" \
    'away-mode digest' _owned_submit_landed "$backend" "$target" 1 "$OWNED_OPREC" 2>&1 >/dev/null) || rc=$?
  case "$rc" in
    0)
      log "inject recovered: submitted the owned digest left in the composer ($OWNED_LINES event(s))"
      rm -f "$rec" "$rec.noted"
      return 3
      ;;
    1)
      rm -f "$rec" "$rec.noted"
      capture=$(record_submit_failure "$state" "$backend" "$target" "owned digest resubmit exhausted; cleared") || capture='(pane capture failed)'
      log "inject recovery gave up: ${err#error: }; its events stay buffered for a fresh digest; pane capture: $capture"
      ;;
    *)
      INJECT_LAST_FAILURE="recovery: ${err#error: }"
      capture=$(record_submit_failure "$state" "$backend" "$target" "owned digest resubmit unconfirmed") || capture='(pane capture failed)'
      log "inject recovery failed: ${err#error: }; pane capture: $capture"
      ;;
  esac
  return 1
}

# clear_owned_input_at_exit: when away mode ends, remove the digest the daemon
# typed but never proved delivered, so a stray Enter cannot submit a stale
# escalation after away mode has ended
# (tests/fm-afk-inject-delivery-proof.test.sh owns the regression). Only the
# exact owned text is cleared, never a draft or text added to it; an empty
# composer or a gone pane just drops the record. Returns 1 when daemon text may
# remain, with the record kept for the next away window's recovery.
clear_owned_input_at_exit() {  # <state>
  local state=$1 rec rc=0 presses
  rec="$state/$INJECT_OWNED_NAME"
  [ -e "$rec" ] || return 0
  if ! _owned_record_read "$rec" || ! _owned_backend "$OWNED_BACKEND" \
    || ! fm_backend_target_exists "$OWNED_BACKEND" "$OWNED_TARGET"; then
    rm -f "$rec" "$rec.noted"
    return 0
  fi
  "$OWNED_INPUT_FN" "$OWNED_TARGET" "$OWNED_TEXT" || rc=$?
  case "$rc" in
    0)
      presses=$(_owned_clear_presses "$OWNED_BACKEND" "$OWNED_TARGET" "$OWNED_TEXT")
      if fm_composer_clear_owned_input "$OWNED_KEY_FN" "$OWNED_TARGET" "$OWNED_TEXT" "$OWNED_INPUT_FN" "$presses"; then
        log "away mode ended: cleared the daemon's unsent digest from the composer"
        rm -f "$rec" "$rec.noted"
        return 0
      fi
      log "away mode ended: could not confirm clearing the daemon's unsent digest from the composer"
      ;;
    1)
      if [ "$(fm_backend_composer_state "$OWNED_BACKEND" "$OWNED_TARGET")" = empty ]; then
        rm -f "$rec" "$rec.noted"
        return 0
      fi
      log "away mode ended: the composer holds text the daemon cannot prove it typed, so it is left untouched"
      ;;
    *) log "away mode ended: the composer is unreadable, so the daemon's unsent digest may still be there" ;;
  esac
  return 1
}

# --- injection --------------------------------------------------------------
# inject_msg: send one escalation digest to the supervisor endpoint.
# Returns 0 on successful inject (or empty buffer), non-zero if the endpoint is
# gone, the supervisor is busy, afk is inactive, or the verified submit cannot
# be confirmed after bounded retries. On non-zero the caller preserves
# the buffer so the escalation survives for the next cycle or the catch-up flush.
#
# Submit model:
#   - TYPE ONCE, then submit with Enter. Never retype the digest: a swallowed
#     Enter leaves our text in the composer, and retyping would concatenate two
#     sentinel-prefixed digests into one corrupted turn.
#   - SUBMIT ACK needs positive proof. For tmux, fm_tmux_proven_submit must
#     see the digest shown unchanged in the composer before Enter, then see it
#     gone together with a turn start: the pane went busy from an idle
#     baseline, or the primary opened the operational record its doorbell
#     named. A composer that merely reads empty is not proof: a stale frame
#     reads the same. For herdr's normal idle-baseline path the ack means
#     native agent-state observed a real turn start. Every other outcome is
#     undelivered, saves a pane capture, and on tmux keeps the owned-digest
#     record (written before typing) that recover_owned_input resolves before
#     the next flush types anything. A delivery is logged with its evidence.
#   - COMPOSER GUARD before typing: if the cursor line already has real content
#     after dim/faint ghost text and borders are ignored (a human's half-typed
#     line, or a previous injection's unsent text), defer entirely - injecting
#     would merge with the human's text.
inject_msg() {  # <message> [state] [buffered-lines buffered-cksum]
  local msg=$1 state target backend retries sleep_s verdict composer reason encoded bytes errf err='' body capture
  local events oprec exact=${5:-} request_id=${6:-}
  state="${2:-$(_state_root)}"
  # (1) Presence-gate: inject ONLY when afk is active. When afk is off, the
  # daemon self-handles and stays quiet; firstmate drives the normal always-on
  # watcher triage. Escalations buffer and survive for the next catch-up flush.
  INJECT_LAST_FAILURE=
  INJECT_LAST_VERDICT=
  INJECT_SENT_MSG=
  INJECT_SUBMIT_ATTEMPTED=0
  afk_active "$state" || { INJECT_LAST_FAILURE="deferred: afk inactive"; log "inject $INJECT_LAST_FAILURE"; return 1; }
  # (2) Single-line digest: collapse any embedded newlines so submission via
  # send-keys + Enter is unambiguous regardless of how the TUI composer treats
  # them. Then use the canonical typed envelope so downstream consumers retain
  # the exact away-supervisor kind without interpreting this payload's prose.
  # An `exact` message is a frozen digest's submitted text, sent verbatim. A
  # request id is the T3 client request id the digest's delivery owns.
  if [ "$exact" != exact ]; then
    msg=$(_collapse_newlines "$msg")
    fm_operational_input_encode away-supervisor "$msg" encoded \
      || { INJECT_LAST_FAILURE="the digest could not be encoded"; log "inject failed: $INJECT_LAST_FAILURE"; return 1; }
    body=$msg
    msg=$encoded
  fi
  target="${FM_SUPERVISOR_TARGET:-$FM_SUPERVISOR_TARGET_DEFAULT}"
  # Dispatch through bin/fm-backend.sh so each supervisor pane or T3 thread is checked by
  # its backend. Falls back to tmux when unset (sourced/test contexts that never
  # ran fm_super_main's startup discovery), matching this function's default.
  backend="${FM_SUPERVISOR_BACKEND:-tmux}"
  fm_backend_target_exists "$backend" "$target" \
    || { INJECT_LAST_FAILURE="supervisor target $target not found on $backend"; return 1; }
  # (3) Busy-guard: never inject into an in-use supervisor endpoint.
  if pane_is_busy "$target" "$backend"; then
    INJECT_LAST_FAILURE="deferred: supervisor pane busy (agent mid-turn)"
    log "inject $INJECT_LAST_FAILURE"
    return 1
  fi
  #    On tmux a turn already showing on screen would also make the delivery
  #    proof's busy read vacuous, so a digest typed now could never be proven.
  if [ "$backend" = tmux ] && _inject_pane_busy "$target"; then
    INJECT_LAST_FAILURE="deferred: supervisor pane shows a turn in progress"
    log "inject $INJECT_LAST_FAILURE"
    return 1
  fi
  #   b) Composer-guard: inject ONLY into a confirmed-empty GENUINE agent
  #      composer. The shared classifier (fm_backend_composer_state ->
  #      fm_composer_classify_content, bin/fm-composer-lib.sh) reports 'pending'
  #      for real unsubmitted text (a human's half-typed line, or a swallowed
  #      prior injection) and 'unknown' when it could not prove the composer
  #      empty or pending: a bare dead-shell prompt (the agent exited to its
  #      login shell), an unreadable pane, a harness screen the classifier
  #      does not know, or a recognized composer whose harness is not idle.
  #      Neither is a safe target - typing the escalation into a
  #      shell could execute it - so defer on anything that is not
  #      affirmatively 'empty', and name which of the two it was so a wedge
  #      that never clears points at the right owner. A deferred escalation
  #      stays buffered for the next cycle or the catch-up flush. T3 Code has
  #      no composer, so its adapter reports empty and the native turn path can
  #      proceed.
  composer=$(fm_backend_composer_state "$backend" "$target" 2>/dev/null)
  if [ "$composer" != empty ]; then
    case "$composer" in
      pending|pending-unproven) reason='unsubmitted text in the composer' ;;
      *) reason='composer not proven empty or pending (unrecognized screen, or harness not idle)' ;;
    esac
    INJECT_LAST_FAILURE="deferred: supervisor composer not confirmed-empty (state=${composer:-unknown}: $reason)"
    log "inject $INJECT_LAST_FAILURE"
    return 1
  fi
  #   c) A primary that strips invisible characters from submitted prompts gets
  #      the owner's record-backed doorbell instead of the typed envelope, so
  #      the away-mode return check can still tell this escalation from the
  #      captain. The record is written only once every guard has passed.
  if [ "$exact" != exact ] && fm_operational_harness_needs_record "$(fm_daemon_primary_harness)"; then
    if ! fm_operational_record_write "$state" away-supervisor "$body" msg; then
      INJECT_LAST_FAILURE="could not publish the away-supervisor record under $state"
      log "inject failed: $INJECT_LAST_FAILURE"
      return 1
    fi
  fi
  # (4) Type the digest ONCE, then submit with Enter (retry Enter only, never
  # retype). An unconfirmed or unknown submit does NOT count as delivered, so
  # the buffer is preserved (strict) rather than cleared.
  # On tmux and herdr the owned-digest record is written before a key is sent
  # and removed only on proven delivery, so recover_owned_input can always
  # resolve text this daemon left behind. tmux proves it with
  # fm_tmux_proven_submit (the digest shown unchanged before Enter, then gone
  # with a proven turn start). Herdr dispatches through
  # fm_backend_send_text_submit (bin/fm-backend.sh), whose normal idle-baseline
  # path confirms a real turn start through native agent state.
  # The transport's stderr is kept so a failure names its cause. send-failed
  # means the text was never confirmed typed, or (herdr) it was typed but no
  # Enter could be sent, so no confirmation retry ran.
  retries=${FM_INJECT_CONFIRM_RETRIES:-$INJECT_CONFIRM_RETRIES_DEFAULT}
  sleep_s=${FM_INJECT_CONFIRM_SLEEP:-$INJECT_CONFIRM_SLEEP_DEFAULT}
  bytes=$(LC_ALL=C; printf '%s' "${#msg}")
  events=${3:-0}
  errf=$(mktemp "$state/.subsuper-inject-err.XXXXXX" 2>/dev/null) || errf=
  oprec=
  if _owned_backend "$backend"; then
    fm_operational_doorbell_path "$msg" oprec || oprec=
    if ! _owned_record_write "$state" "$target" "$backend" "$msg" "$events" "${4:-}" "$oprec"; then
      [ -z "$errf" ] || rm -f "$errf"
      INJECT_LAST_FAILURE="could not record the owned digest under $state before typing it"
      log "inject failed: $INJECT_LAST_FAILURE"
      return 1
    fi
  fi
  INJECT_SUBMIT_ATTEMPTED=1
  INJECT_SENT_MSG=$msg
  if [ "$backend" = tmux ]; then
    verdict=$(fm_tmux_proven_submit "$target" "$msg" \
      "${FM_INJECT_SHOW_POLLS:-$INJECT_SHOW_POLLS_DEFAULT}" "${FM_INJECT_QUIET_GAP:-$INJECT_QUIET_GAP_DEFAULT}" \
      "$retries" "${FM_INJECT_PROOF_POLLS:-$INJECT_PROOF_POLLS_DEFAULT}" "$sleep_s" \
      _inject_turn_started "$target" 1 "$oprec" 2>"${errf:-/dev/null}")
  else
    verdict=$(FM_T3CODE_CLIENT_REQUEST_ID=$request_id fm_backend_send_text_submit "$backend" "$target" "$msg" "$retries" "$sleep_s" "$sleep_s" 2>"${errf:-/dev/null}")
    [ "$verdict" != empty ] || verdict="delivered backend=$backend confirmed a turn start"
  fi
  INJECT_LAST_VERDICT=$verdict
  if [ -n "$errf" ]; then
    err=$(cat "$errf" 2>/dev/null)
    rm -f "$errf"
  fi
  case "$verdict" in
    delivered*)
      wedge_alarm_rex_clear
      rm -f "$state/$INJECT_OWNED_NAME" "$state/$INJECT_OWNED_NAME.noted"
      log "inject delivered ($events event(s), $bytes bytes, ${verdict#delivered })"
      return 0
      ;;
    turn-started*)
      # Half the proof: the next flush counts it once the composer reads empty.
      _owned_record_write "$state" "$target" "$backend" "$msg" "$events" "${4:-}" "$oprec" 1 \
        || log "inject: could not record the turn seen after the owned digest's Enter"
      ;;
  esac
  err=$(_collapse_newlines "$err")
  _utf8_prefix "$err" 512 err
  case "$verdict" in
    send-failed)
      # A refused tmux literal send typed nothing, so there is nothing to own.
      # Herdr's send-failed can follow a typed payload whose Enter never went
      # out, so its record stays for recovery, which drops it once the
      # composer reads empty.
      [ "$backend" != tmux ] || rm -f "$state/$INJECT_OWNED_NAME"
      INJECT_LAST_FAILURE="initial send or Enter delivery (verdict=send-failed, bytes=$bytes; text may be in composer on backends that typed before Enter failed): ${err:-no transport error output}"
      ;;
    unshown)
      INJECT_LAST_FAILURE="typing: the digest never showed unchanged in the composer, so no Enter was sent (verdict=unshown, bytes=$bytes, text may be in composer)${err:+: $err}"
      ;;
    *)
      INJECT_LAST_FAILURE="Enter confirmation: delivery unproven after $retries Enter attempt(s) (verdict=${verdict:-none}, bytes=$bytes, text may be in composer)${err:+: $err}"
      ;;
  esac
  capture=$(record_submit_failure "$state" "$backend" "$target" "submit unconfirmed (verdict=$verdict)") || capture='(pane capture failed)'
  log "inject failed at $INJECT_LAST_FAILURE; pane capture: $capture"
  return 1
}

# --- INJECT_SKIP prefix match (literal prefixes, no regex) ------------------
should_force_self() {  # <reason>
  local reason=$1 skip="${FM_INJECT_SKIP:-$INJECT_SKIP_DEFAULT}" prefix
  [ -n "$skip" ] || return 1
  local -a prefixes
  IFS='|' read -ra prefixes <<<"$skip"
  for prefix in "${prefixes[@]}"; do
    [ -n "$prefix" ] || continue
    [ "$reason" != "${reason#"$prefix"}" ] && return 0
  done
  return 1
}

# A real watcher WAKE reason starts with one of these prefixes. Anything else on
# the watcher child's stdout (e.g. "watcher: already running" on a singleton-lock
# collision, reachable if the daemon was SIGKILL'd and its orphaned watcher child
# still holds the #29 singleton lock) is a STATUS line, not a wake: handling it
# as an unknown wake would flood the escalation buffer and restart the child with
# no crash backoff. The main loop treats a non-wake line as idle (log + sleep +
# continue), so a singleton collision cannot hot-loop escalations.
is_wake_reason() {  # <reason>
  local reason=$1
  case "$reason" in
    signal:*|stale:*|check:*|heartbeat|heartbeat:*) return 0 ;;
  esac
  return 1
}

# --- dispatch one wake reason to self-handle or escalate --------------------
# Side effects: logging, marker records, escalation buffer appends.
# A decision-owned queued row arrives as needs-decision:<files> rather than
# signal:<files> (bin/fm-watch.sh). Classify it as a signal so the capture file
# is populated, suppression markers commit, and the digest names the decision
# instead of "unknown wake:".
handle_wake() {  # <reason> <state>
  local reason=$1 state=$2 decision action distilled task last stale_detail dialog_name=''
  local capture="$state/.subsuper-classified-end.$$" span_record='' span_rc='' endpoint ident rest sig marker
  local kind="" arg="" classification_failed=0 span_failure_repeat=0
  : > "$capture" || return 1
  if should_force_self "$reason"; then
    log "wake force-self (FM_INJECT_SKIP): $reason"
    rm -f "$capture"
    return
  fi
  case "$reason" in
    signal:*|needs-decision:*)
              kind=signal
              case "$reason" in
                needs-decision:*) arg="${reason#needs-decision: }" ;;
                *) arg="${reason#signal: }" ;;
              esac
              decision=$(FM_STATUS_SPAN_ENDPOINT_FILE="$capture" classify_signal "$arg" "$state") ;;
    stale:*" (unread firstmate instruction: stuck-busy "*|stale:*" (steering-inbox busy bookkeeping unwritable: "*)
              decision="escalate|${reason#stale: }" ;;
    stale:*)  kind=stale; arg="${reason#stale: }"; stale_detail="${arg#"$arg"}"
              case "$arg" in *" ("*) stale_detail="${arg#*" ("}"; arg="${arg%% \(*}" ;; esac
              dialog_name=$(stale_dialog_name "$stale_detail") || dialog_name=''
              task=$(window_to_task "$arg" "$state")
              if [ -n "$task" ]; then
                reconcile_overdue_pause "$state" "$task" || true
                span_record=$(status_span_first_actionable_record "$state/$task.status" \
                  "$(status_seen_offset "$state" "$task")" '' '' \
                  "$(overdue_delivered_key "$state" "$task")")
                span_rc=$?
                case "$span_rc" in
                  0|1)
                    if [ -n "$span_record" ]; then endpoint=${span_record%%$'\t'*}; rest=${span_record#*$'\t'}; ident=${rest%%$'\t'*}; printf '%s\t%s\t%s\n' "$task" "$endpoint" "$ident" > "$capture"; fi
                    ;;
                  *)
                    sig=$(status_observed_signature "$state/$task.status")
                    marker=$(_seen_status_path "$state" "$task")
                    if status_presentation_marker_reported_matches "$marker" "$sig"; then
                      span_failure_repeat=1
                    else
                      printf 'ERROR\t%s\t%s\n' "$task" "$sig" > "$capture"
                    fi
                    ;;
                esac
              else
                span_rc=2
                printf 'ERROR\t%s\n' "$arg" > "$capture"
              fi
              if [ "$span_failure_repeat" -eq 1 ]; then
                decision="self|unreadable status span already reported for $task"
              else
                decision=$(classify_stale "$arg" "$state" "$span_record" "$span_rc")
              fi
              # An enriched wedge reason carries the watcher's own escalation count
              # and its "do not re-absorb on the run-step/pane state alone" demand,
              # so it outranks this daemon's cheaper status-log absorption - EXCEPT
              # under a current declared wait. A `pause` verdict is not run-step or
              # pane state at all: it is the crew's own declaration that this pane
              # waits by design, which is the one question the wedge timer cannot
              # answer for itself. Overriding it escalated healthy declared waits
              # once per STALE_ESCALATE_SECS for as long as the wait lasted.
              # Housekeeping (2b) then owns the re-surface, so the wait is still
              # bounded - by one recheck per PAUSE_RESURFACE_SECS instead.
              # Where config/wedge-defer-worker-wait arms it, the worker's own
              # still-open newest blocked: or needs-decision: line is the same
              # kind of declaration, and that line's own signal already escalated it.
              case "${decision%%|*}" in
                pause) : ;;
                *) case "$stale_detail" in
                     idle\ *s,\ possible\ wedge,\ escalation\ *)
                       last=$(status_declared_wait_line "$state/$task.status")
                       status_is_paused_or_captain_held "$last" \
                         || { [ -e "${FM_CONFIG_OVERRIDE:-$FM_HOME/config}/wedge-defer-worker-wait" ] \
                                && status_worker_wait_verb "$state/$task.status" >/dev/null; } \
                         || decision="escalate|${reason#stale: }"
                       ;;
                   esac ;;
              esac ;;
    check:*)  decision=$(classify_check "$reason") ;;
    heartbeat|heartbeat:*) decision=$(classify_heartbeat) ;;
    *)        decision=$(classify_unknown "$reason") ;;
  esac
  action=${decision%%|*}
  distilled=${decision#*|}
  # A status escalation is built from the status log, which does not carry
  # the parenthetical, so the name is added to that line here. A self-handled
  # stale copies the name only when it keeps the persistence marker, below.
  if [ "$kind" = stale ] && [ "$action" = escalate ] && [ -n "$dialog_name" ]; then
    case "$distilled" in
      *"blocked-on-prompt: $dialog_name"*) ;;
      *) distilled="$distilled (blocked-on-prompt: $dialog_name)" ;;
    esac
  fi
  [ "$kind" = signal ] && sync_pause_markers_from_signal "$state" "$arg"
  if [ "$kind" = stale ] && [ "$action" = escalate ]; then
    task=$(window_to_task "$arg" "$state")
    last=$(status_declared_wait_line "$state/$task.status")
    reconcile_pause_tracking "$arg" "$state" "$last"
  fi
  case "$action" in
    escalate)
      log "escalate: $reason -> $distilled"
      if escalate_add "$state" "$distilled"; then
        # A terminal-stale escalate must not leave a persistence marker behind, or
        # housekeeping re-escalates the same pane as a false wedge later.
        [ "$kind" = "stale" ] && stale_marker_remove "$arg" "$state"
        mark_escalated_seen "$state" "$capture" || classification_failed=1
        [ "${FM_ESCALATE_BATCH_SECS:-$ESCALATE_BATCH_SECS_DEFAULT}" -le 0 ] && { escalate_flush "$state" || true; }
      else
        classification_failed=1
      fi
      ;;
    pause)
      # Declared wait, an external-wait pause or a verified captain-held transfer:
      # record a pause marker (long re-surface cadence in housekeeping) and drop any
      # wedge stale marker, so a pane that transitioned working->declared-wait is not
      # still wedge-aged. Only stale produces this action.
      if [ "$kind" = "stale" ]; then
        stale_marker_remove "$arg" "$state"
        pause_marker_record "$arg" "$state"
      fi
      log "self-handle (paused): $reason -> $distilled"
      ;;
    *)
      # Transient (non-terminal) stale: record/refresh the wedge marker so
      # housekeeping can age it, and drop any pause marker (a crew that left its
      # pause reverts to normal wedge aging). The persistence recheck, not this
      # wake, escalates a wedge.
      if [ "$kind" = "stale" ]; then
        task=$(window_to_task "$arg" "$state")
        last=$(last_status_line "$state/$task.status")
        # Clear wedge aging only for terminal (or legacy free-text) captain lines.
        # Nonterminal progress verbs keep possible-wedge markers even if free text
        # once looked captain-relevant or was written into a seen marker.
        _clear_wedge=0
        if [ -n "$last" ] && status_is_captain_relevant "$last"; then
          if status_is_terminal_verb "$last"; then
            _clear_wedge=1
          else
            case "$(status_line_verb "$last")" in
              working|resolved|captain-held) _clear_wedge=0 ;;
              *) _clear_wedge=1 ;;
            esac
          fi
        fi
        if [ "$_clear_wedge" = 1 ]; then
          stale_marker_remove "$arg" "$state"
        else
          pause_marker_remove "$arg" "$state"
          stale_marker_record "$arg" "$state"
          # The distilled line drops the parenthetical. Housekeeping builds the
          # persistence line from this file, not from the wake it just absorbed.
          if [ -n "$dialog_name" ]; then
            printf '%s' "$dialog_name" > "$state/.subsuper-dialog-$(_stale_key "$task")" || return 1
          fi
        fi
      fi
      log "self-handle: $reason -> $distilled"
      ;;
  esac
  if [ "$action" = self ] && { [ "$kind" = signal ] || [ "$kind" = stale ]; }; then
    mark_escalated_seen "$state" "$capture" || classification_failed=1
  fi
  rm -f "$capture"
  [ "$classification_failed" -eq 0 ]
}

handle_durable_wakes() {  # <watcher-reason> <state>
  local fallback_reason=$1 state=$2 out err tab epoch sequence kind key payload rest
  local handled=0 failed=0 ack_through ack_generation
  out=$(mktemp "$state/.subsuper-wake-drain.XXXXXX") || return 1
  err=$(mktemp "$state/.subsuper-wake-drain.XXXXXX") || { rm -f "$out"; return 1; }
  if ! "$FM_DAEMON_DIR/fm-wake-drain.sh" > "$out" 2> "$err"; then
    cat "$err" >&2
    rm -f "$out" "$err"
    return 1
  fi

  tab=$(printf '\t')
  while IFS="$tab" read -r epoch sequence kind key payload rest; do
    case "$epoch" in ''|*[!0-9]*) continue ;; esac
    case "$sequence" in ''|*[!0-9]*) continue ;; esac
    case "$kind" in signal|stale|check|heartbeat) ;; *) continue ;; esac
    handle_wake "$payload" "$state" || failed=1
    handled=$((handled + 1))
  done < "$out"
  if [ "$handled" -eq 0 ]; then handle_wake "$fallback_reason" "$state" || failed=1; fi

  ack_through=$(sed -n 's/^WAKE_ACK_REQUIRED:.*--ack-through \([0-9][0-9]*\) --recovery-generation [A-Za-z0-9._-][A-Za-z0-9._-]*$/\1/p' "$err" | tail -1)
  ack_generation=$(sed -n 's/^WAKE_ACK_REQUIRED:.*--ack-through [0-9][0-9]* --recovery-generation \([A-Za-z0-9._-][A-Za-z0-9._-]*\)$/\1/p' "$err" | tail -1)
  grep -v '^WAKE_ACK_REQUIRED:' "$err" >&2 || true
  rm -f "$out" "$err"
  if [ "$failed" -ne 0 ]; then
    log "wake classification failed; retaining durable wakes"
    return 1
  fi
  if [ -z "$ack_through" ] || [ -z "$ack_generation" ]; then
    log "wake drain omitted its generation-bound acknowledgement; retaining durable wakes"
    return 1
  fi
  "$FM_DAEMON_DIR/fm-wake-drain.sh" --ack-through "$ack_through" \
    --recovery-generation "$ack_generation"
}

# --- log --------------------------------------------------------------------
# Uses LOG set by fm_super_main; harmless no-op-ish if unset (tests source fns
# directly and pass state explicitly, so they do not call log).
log() { [ -n "${LOG:-}" ] && printf '[%s] %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$*" >> "$LOG"; }

trim_log() {
  local sz tmp
  [ -n "${LOG:-}" ] || return 0
  sz=$(wc -c < "$LOG" 2>/dev/null) || return 0
  [ "$sz" -ge "${FM_LOG_MAX_BYTES:-$LOG_MAX_BYTES_DEFAULT}" ] || return 0
  tmp=$(mktemp "${TMPDIR:-/tmp}/fm-daemon-log.XXXXXX") || return 0
  tail -n "${FM_LOG_KEEP_LINES:-$LOG_KEEP_LINES_DEFAULT}" "$LOG" >"$tmp" 2>/dev/null && mv -f "$tmp" "$LOG"
}

# ============================================================================
# Everything below runs only when the script is EXECUTED, not sourced. The pure
# classifiers above are sourceable for unit tests (tests/fm-daemon.test.sh).
# ============================================================================

fm_super_main() {
  local STATE
  STATE="$(_state_root)"
  mkdir -p "$STATE"

  # Source the portable lock helpers (works on macOS where flock is absent).
  # Export FM_STATE_OVERRIDE so the lib resolves the same state dir.
  # shellcheck source=bin/fm-wake-lib.sh
  FM_STATE_OVERRIDE="$STATE" . "$FM_DAEMON_DIR/fm-wake-lib.sh"

  local WATCH="$FM_DAEMON_DIR/fm-watch.sh"
  local LOG="$STATE/.supervise-daemon.log"
  local WATCH_ERR="$STATE/.supervise-daemon.watcher.err"
  local LOCK="$STATE/.supervise-daemon.lock"
  local PIDFILE="$STATE/.supervise-daemon.pid"
  local INJECT_FAIL_SLEEP=${FM_INJECT_FAIL_SLEEP:-$INJECT_FAIL_SLEEP_DEFAULT}
  local CRASH_THRESHOLD=${FM_CRASH_THRESHOLD:-$CRASH_THRESHOLD_DEFAULT}
  local CRASH_WINDOW=${FM_CRASH_WINDOW:-$CRASH_WINDOW_DEFAULT}
  local CRASH_BACKOFF=${FM_CRASH_BACKOFF:-$CRASH_BACKOFF_DEFAULT}
  local CRASH_NORMAL_SLEEP=${FM_CRASH_NORMAL_SLEEP:-$CRASH_NORMAL_SLEEP_DEFAULT}

  [ -x "$WATCH" ] || { echo "error: watcher not found or not executable: $WATCH" >&2; exit 1; }

  # --- single instance (portable lock, no flock dependency) ------------------
  if ! fm_lock_try_acquire "$LOCK"; then
    if [ -n "${FM_LOCK_HELD_PID:-}" ]; then
      echo "error: another fm-supervise-daemon is already running (pid $FM_LOCK_HELD_PID, lock $LOCK held)" >&2
    else
      echo "error: another fm-supervise-daemon is already running (lock $LOCK held)" >&2
    fi
    exit 1
  fi
  echo "$$" > "$PIDFILE"
  # The recorded identity is what proves this daemon still owns supervision after
  # its watcher child exits (fm_afk_daemon_owns_supervision, read by the turn-end
  # guard). Startup continues without it - a supervising daemon must not refuse to
  # run because ps was unreadable - but say so, because the guard then keeps
  # treating away-mode turn boundaries as unsupervised.
  if ! fm_pid_identity "${BASHPID:-$$}" > "$LOCK/pid-identity" 2>/dev/null; then
    rm -f "$LOCK/pid-identity" 2>/dev/null || true
    log "warn: could not record this daemon's process identity; the turn-end guard cannot recognize away-mode supervision"
  fi

  # --- auto-discover the supervisor BACKEND (tmux, herdr, or t3code) first --
  # Priority: FM_SUPERVISOR_BACKEND override > $TMUX_PANE (tmux) > $HERDR_ENV=1
  # (herdr) > TERM_PROGRAM=rex (rex) > a live T3 thread in this home (t3code) >
  # tmux fallback. Resolved before the target below, since target discovery
  # composes a herdr "<session>:<pane-id>" string using the same
  # $HERDR_PANE_ID/$HERDR_SESSION markers this checks. Exporting the result
  # into FM_SUPERVISOR_BACKEND makes inject_msg/pane_is_busy/pane_input_pending
  # (which read that env var) dispatch through the right backend without an
  # extra global thread-through.
  local discovered_backend backend_source
  discovered_backend=$(discover_supervisor_backend) || true
  backend_source="FM_SUPERVISOR_BACKEND"
  if [ -z "${FM_SUPERVISOR_BACKEND:-}" ]; then
    if [ -n "${TMUX_PANE:-}" ]; then
      backend_source="TMUX_PANE"
    elif [ "${HERDR_ENV:-}" = "1" ] && [ -n "${HERDR_PANE_ID:-}" ]; then
      backend_source="HERDR_ENV"
    elif fm_supervisor_in_rex; then
      backend_source="TERM_PROGRAM"
    elif [ "$discovered_backend" = t3code ]; then
      backend_source="T3_THREAD"
    else
      backend_source="FALLBACK($FM_SUPERVISOR_BACKEND_DEFAULT)"
    fi
  fi
  FM_SUPERVISOR_BACKEND="$discovered_backend"
  local BACKEND="$FM_SUPERVISOR_BACKEND"

  # --- refuse an unsupported supervisor backend loudly, before ever trying a
  # tmux/herdr-specific call against it (zellij, orca, cmux, paseo, and tern
  # have no verified composer/busy primitives wired up for this daemon yet -
  # AGENTS.md section 4 harness-verification discipline). This is the clear
  # refusal the task calls for, instead of a confusing "does not resolve to a
  # tmux pane" error.
  if ! fm_backend_capable "$BACKEND" supervisor; then
    echo "error: away-mode daemon does not support supervisor backend '$BACKEND' yet (supported: $FM_SUPERVISOR_SUPPORTED_BACKENDS); set FM_SUPERVISOR_BACKEND=tmux|herdr|rex|t3code and FM_SUPERVISOR_TARGET to run firstmate's own pane under a supported backend" >&2
    log "startup failed: unsupported supervisor backend '$BACKEND' (source=$backend_source)"
    fm_lock_release "$LOCK" 2>/dev/null || true
    rm -f "$PIDFILE" 2>/dev/null || true
    exit 1
  fi

  # --- auto-discover the supervisor target (the endpoint running firstmate) ---
  # Priority: FM_SUPERVISOR_TARGET override > $TMUX_PANE (tmux; inherited from
  # the pane that launched the daemon, normally firstmate's own) >
  # $HERDR_PANE_ID (herdr, composed into "<session>:<pane-id>") >
  # $REX_BLOCK (rex, with its server-resolved session, composed into "<session-uuid>:<block-uuid>") >
  # the live T3 thread in this home (t3code) > firstmate:0 fallback. Exporting
  # the result into FM_SUPERVISOR_TARGET makes inject_msg (which reads that env
  # var) use the discovered endpoint without an extra global.
  local discovered target_source resolved=1
  discovered=$(discover_supervisor_target) || resolved=0
  target_source="FM_SUPERVISOR_TARGET"
  if [ -z "${FM_SUPERVISOR_TARGET:-}" ]; then
    if [ -n "${TMUX_PANE:-}" ]; then
      target_source="TMUX_PANE"
    elif [ "${HERDR_ENV:-}" = "1" ] && [ -n "${HERDR_PANE_ID:-}" ]; then
      target_source="HERDR_ENV(HERDR_PANE_ID)"
    elif fm_supervisor_in_rex; then
      target_source="TERM_PROGRAM(REX_BLOCK)"
    elif [ "$resolved" = 1 ]; then
      target_source="T3_THREAD"
    else
      target_source="FALLBACK(firstmate:0)"
    fi
  fi
  if [ "$resolved" != 1 ]; then
    echo "warn: could not auto-discover supervisor pane (no FM_SUPERVISOR_TARGET, TMUX_PANE, HERDR_ENV/HERDR_PANE_ID, Rex block, or single live T3 thread in this home); falling back to '$discovered' - verify this is firstmate's pane" >&2
  fi
  FM_SUPERVISOR_TARGET="$discovered"
  local TARGET="$FM_SUPERVISOR_TARGET"

  # --- validate supervisor target at startup (a missing target is a typo) ---
  # Dispatch through bin/fm-backend.sh so each supervisor pane or T3 thread is checked by
  # its backend.
  if ! fm_backend_target_exists "$BACKEND" "$TARGET"; then
    echo "error: supervisor target '$TARGET' does not resolve to a $BACKEND pane; set FM_SUPERVISOR_TARGET" >&2
    log "startup failed: target '$TARGET' not found (backend=$BACKEND)"
    fm_lock_release "$LOCK" 2>/dev/null || true
    rm -f "$PIDFILE" 2>/dev/null || true
    exit 1
  fi

  local afk_status="off"
  afk_active "$STATE" && afk_status="on"
  log "daemon starting (pid $$); target=$TARGET; target_source=$target_source; backend=$BACKEND; backend_source=$backend_source; afk=$afk_status; inject_skip='${FM_INJECT_SKIP:-$INJECT_SKIP_DEFAULT}'; stale_escalate=${FM_STALE_ESCALATE_SECS:-$STALE_ESCALATE_SECS_DEFAULT}s; batch=${FM_ESCALATE_BATCH_SECS:-$ESCALATE_BATCH_SECS_DEFAULT}s"
  migrate_watcher_pause_markers "$STATE"
  prune_submit_failure_captures "$STATE"

  # --- shutdown: flush buffered escalations, reap child, release lock -------
  local WATCHER_PID="" CUR_TMP=""
  cleanup() {
    trap - TERM INT
    wedge_alarm_stop_active_notifier
    # Bounded so a delivery proof cannot outlast fm-afk-launch.sh stop's wait.
    FM_INJECT_PROOF_POLLS=${FM_INJECT_PROOF_POLLS:-6} escalate_flush "$STATE" 2>/dev/null || true
    clear_owned_input_at_exit "$STATE" 2>/dev/null || true
    # After the owned record is cleared or kept, retention can drop a snapshot
    # that recovery no longer needs.
    prune_submit_failure_captures "$STATE" 2>/dev/null || true
    if [ -n "${WATCHER_PID:-}" ]; then
      kill "$WATCHER_PID" 2>/dev/null || true
      wait "$WATCHER_PID" 2>/dev/null || true
    fi
    if [ -n "${CUR_TMP:-}" ]; then
      rm -f "$CUR_TMP" 2>/dev/null || true
    fi
    fm_lock_release "$LOCK" 2>/dev/null || true
    rm -f "$PIDFILE" 2>/dev/null || true
    log "daemon shutting down"
    exit 0
  }
  trap cleanup TERM INT

  # --- crash-loop guard -----------------------------------------------------
  local crash_times=() backoff_secs=$CRASH_NORMAL_SLEEP
  record_crash() {
    local now t
    now=$(_now)
    local -a keep=()
    for t in "${crash_times[@]:-}"; do
      [ -n "$t" ] && [ $((now - t)) -lt "$CRASH_WINDOW" ] && keep+=("$t")
    done
    keep+=("$now")
    crash_times=("${keep[@]}")
    if [ "${#crash_times[@]}" -gt "$CRASH_THRESHOLD" ]; then
      log "ERROR: watcher crashed ${#crash_times[@]} times within ${CRASH_WINDOW}s; backing off ${CRASH_BACKOFF}s"
      crash_times=()
      backoff_secs=$CRASH_BACKOFF
    else
      backoff_secs=$CRASH_NORMAL_SLEEP
    fi
  }

  start_watcher() {
    CUR_TMP=$(mktemp "${TMPDIR:-/tmp}/fm-watch.XXXXXX") || { log "error: mktemp failed; retrying in 5s"; sleep 5; return 1; }
    "$WATCH" >"$CUR_TMP" 2>>"$WATCH_ERR" &
    WATCHER_PID=$!
  }

  local rc reason
  while true; do
    # --- pane-gone guard (preserved) ---------------------------------------
    # With the #29 watcher's enqueue-before-suppress, a wake is no longer
    # swallowed by running the watcher with no injection target. We still back
    # off while the pane is gone: self-handling needs no pane, but escalation
    # has nowhere to go, and firstmate itself is the consumer of escalations.
    # Catch-up signals persist in state/*.status and flow on the next run, so
    # this delays rather than loses work.
    if ! fm_backend_target_exists "$BACKEND" "$TARGET"; then
      log "warn: supervisor target '$TARGET' gone; backing off ${INJECT_FAIL_SLEEP}s, will retry"
      # Flush is pointless with no pane; preserve any buffered escalations.
      sleep "$INJECT_FAIL_SLEEP"
      continue
    fi

    # --- (re)start watcher if it has exited --------------------------------
    if [ -z "${WATCHER_PID:-}" ] || ! kill -0 "${WATCHER_PID:-}" 2>/dev/null; then
      if [ -n "${WATCHER_PID:-}" ]; then
        # child exited: reap + classify its wake reason
        if wait "${WATCHER_PID}"; then rc=0; else rc=$?; fi
        reason=""
        if [ -n "${CUR_TMP:-}" ] && [ -e "${CUR_TMP:-}" ]; then
          reason=$(<"${CUR_TMP}")
        fi
        if [ -n "${CUR_TMP:-}" ]; then
          rm -f "${CUR_TMP}" 2>/dev/null || true
        fi
        CUR_TMP=""
        if [ "$rc" -ne 0 ] || [ -z "$reason" ]; then
          record_crash
          log "watcher exited rc=$rc reason='$reason'; restarting after ${backoff_secs}s"
          WATCHER_PID=""
          sleep "$backoff_secs"
          continue
        fi
        # Non-wake stdout (e.g. a watcher singleton-collision "already running"
        # status line) is NOT a wake: idling here prevents an escalation flood
        # and a backoff-less child restart. record_crash is intentionally
        # skipped (rc=0, this is normal idle, not a crash).
        if ! is_wake_reason "$reason"; then
          log "watcher non-wake stdout, idling: $reason"
          WATCHER_PID=""
          sleep "${HOUSEKEEPING_TICK:-$HOUSEKEEPING_TICK_DEFAULT}"
          continue
        fi
        log "wake: $reason"
        if ! handle_durable_wakes "$reason" "$STATE"; then
          log "durable wake handling was not acknowledged; restarting for recovery"
        fi
        trim_log
      fi
      start_watcher || continue
    fi

    # --- one housekeeping tick (gated to HOUSEKEEPING_TICK), then poll -------
    # The watcher child runs on its own FM_POLL cadence internally; we only need
    # to detect its exit (the kill -0 above) promptly and run housekeeping often
    # enough that batch flushes, stale rechecks, and the catch-all scan fire on
    # cadence. Gating keeps a large fleet cheap between ticks.
    sleep 1
    if [ "$(_file_age "$STATE/.subsuper-last-housekeep")" -ge "${FM_HOUSEKEEPING_TICK:-$HOUSEKEEPING_TICK_DEFAULT}" ]; then
      _now > "$STATE/.subsuper-last-housekeep"
      housekeeping "$STATE"
    fi
  done
}

# Run only when executed, not when sourced (tests source the classifiers).
if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  if [ "${1:-}" = clear-owned-input ]; then
    LOG="$(_state_root)/.supervise-daemon.log"
    clear_owned_input_at_exit "$(_state_root)" && exit 0
    echo "fm-supervise-daemon: an unsent away-mode digest may still be in the input box of $OWNED_TARGET; check it before pressing Enter there" >&2
    exit 1
  fi
  if [ "${1:-}" = prune-submit-failures ]; then
    prune_submit_failure_captures "$(_state_root)"
    exit 0
  fi
  fm_super_main "$@"
else
  # Library mode: these functions were SOURCED (only tests do this - production
  # execs the daemon, see bin/fm-afk-start.sh). Make it structurally impossible
  # for a sourced context to fire a real desktop notification from the wedge
  # alarm: default the FM_WEDGE_ALARM_EXEC notifier seam to "discard" unless the
  # embedder already wired one (e.g. a recorder in tests/wake-helpers.sh). It is
  # exported so a real daemon a test later spawns inherits the safe default too.
  # The executed branch above never runs this, so production is untouched.
  : "${FM_WEDGE_ALARM_EXEC:=discard}"
  export FM_WEDGE_ALARM_EXEC
fi
