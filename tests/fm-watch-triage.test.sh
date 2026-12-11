#!/usr/bin/env bash
# fm-watch-triage behavior cases with shared fixtures.
# shellcheck source=tests/watch-triage-helpers.sh
. "$(dirname "${BASH_SOURCE[0]}")/watch-triage-helpers.sh"

abort_absorb_case() {  # <name> <run-status> <run-error> <busy-state> <busy-ts> <flag:on|off> [crew-state-line] [harness] [busy-source]
  local dir state wt harness=${8:-claude} source=${9:-claude-hook}
  dir=$(make_case "$1"); state="$dir/state"; wt="$dir/wt"
  mkdir -p "$wt" "$dir/nm" "$dir/config"
  python3 -I -c '
import sqlite3, sys
db = sqlite3.connect(sys.argv[1] + "/state.sqlite")
db.execute("CREATE TABLE runs (id TEXT PRIMARY KEY, status TEXT, error TEXT, updated_at INTEGER)")
db.execute("INSERT INTO runs VALUES (?, ?, ?, ?)", ("01ABORT", sys.argv[2], sys.argv[3], 1000))
db.commit()
' "$dir/nm" "$2" "$3"
  printf 'worktree=%s\nkind=ship\nharness=%s\nwindow=%%1\n' "$wt" "$harness" > "$state/abort.meta"
  printf 'gen1\n' > "$state/abort.busy-gen"
  printf 'v1 gen=gen1 seq=1 state=%s source=%s event=prompt ts=%s\n' "$4" "$source" "$5" > "$state/abort.busy-state"
  [ "$6" = on ] && : > "$dir/config/turnend-abort-absorb"
  export NM_HOME="$dir/nm" STATE="$state" CONFIG="$dir/config"
  export FM_CREW_STATE_BIN="$dir/fakebin/fm-crew-state.sh"
  export FM_FAKE_CREW_STATE_abort="${7:-state: failed · source: run-step · run failed · run: 01ABORT}"
}

abort_absorb_cleanup() {
  unset NM_HOME STATE CONFIG FM_FAKE_CREW_STATE_abort
}

test_aborted_run_superseded_by_busy_verdict() {
  abort_absorb_case abort-off cancelled 'cancelled: aborted by user' busy 2000 off
  ! signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag off: an aborted run's turn-end was absorbed"
  abort_absorb_case abort-on cancelled 'cancelled: aborted by user' busy 2000 on
  signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: aborted run with a newer busy verdict was not absorbed"
  abort_absorb_case abort-relative cancelled 'cancelled: aborted by user' busy 2000 on
  printf 'worktree=wt\nkind=ship\nharness=claude\nwindow=%%1\n' > "$STATE/abort.meta"
  (cd "${STATE%/state}" && NM_HOME=../nm signal_crew_provably_working "$STATE/abort.turn-ended") \
    || fail "flag on: a relative run-store path could not be read"
  abort_absorb_case abort-gate-abort failed 'step review: aborted by user' busy 2000 on
  signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: a run failed by a gate abort without a reason was not absorbed"
  abort_absorb_case abort-gate-abort-reason failed 'step test: aborted by user: wrong approach' busy 2000 on
  signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: a run failed by a gate abort with a reason was not absorbed"
  abort_absorb_case abort-failed-cancel-text failed 'cancelled: aborted by user' busy 2000 on
  ! signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: a failed run carrying the cancel error text was absorbed"
  abort_absorb_case abort-failed-substring failed 'step review failed: aborted by user' busy 2000 on
  ! signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: an abort phrase that is not the whole error was absorbed"
  abort_absorb_case abort-superseded cancelled 'cancelled: superseded by new push' busy 2000 on
  ! signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: a run cancelled by a new push was absorbed"
  abort_absorb_case abort-older cancelled 'cancelled: aborted by user' busy 900 on
  ! signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: a busy verdict older than the abort was absorbed"
  abort_absorb_case abort-equal cancelled 'cancelled: aborted by user' busy 1000 on
  ! signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: a busy verdict at the abort instant was absorbed"
  abort_absorb_case abort-idle cancelled 'cancelled: aborted by user' idle 2000 on
  ! signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: an idle verdict was absorbed"
  abort_absorb_case abort-unknown cancelled 'cancelled: aborted by user' unknown 2000 on
  ! signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: an unknown verdict was absorbed"
  abort_absorb_case abort-genuine failed 'step review failed' busy 2000 on
  ! signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: a genuinely failed run was absorbed"
  abort_absorb_case abort-stale-gen cancelled 'cancelled: aborted by user' busy 2000 on
  printf 'other\n' > "$STATE/abort.busy-gen"
  ! signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: a busy record from another incarnation was absorbed"
  abort_absorb_case abort-no-run-id cancelled 'cancelled: aborted by user' busy 2000 on \
    'state: failed · source: run-step · run failed'
  ! signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: a verdict naming no run was absorbed"
  abort_absorb_case abort-respawn-seed cancelled 'cancelled: aborted by user' busy 2000 on '' grok fm-spawn
  ! signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: a respawn-seeded fm-spawn busy record the classifier does not trust was absorbed"
  abort_absorb_case abort-respawn-seed-trusted cancelled 'cancelled: aborted by user' busy 2000 on '' claude fm-spawn
  signal_crew_provably_working "$STATE/abort.turn-ended" \
    || fail "flag on: a trusted fm-spawn busy verdict newer than the abort was not absorbed"
  abort_absorb_cleanup
  pass "an aborted run is superseded by a newer busy verdict only under the opt-in flag"
}

test_signal_paths_checkpoint_between_workers() {
  local dir state count_file
  dir=$(make_case signal-checkpoints); state="$dir/state"; count_file="$dir/checkpoints"
  : > "$count_file"
  printf 'window=sb:fm-a\nkind=ship\n' > "$state/a.meta"
  printf 'window=sb:fm-b\nkind=ship\n' > "$state/b.meta"
  : > "$state/a.status"; : > "$state/b.status"
  (
    # shellcheck source=/dev/null
    . "$ROOT/bin/fm-watch.sh"
    STATE="$state"; CONFIG="$dir/config"; mkdir -p "$CONFIG"
    : > "$CONFIG/turnend-churn-absorb"
    # shellcheck disable=SC2034 # Read by the sourced watcher.
    TURNEND_CHURN_ABSORB_SECS=60
    # shellcheck disable=SC2329 # Runtime override called by the sourced watcher.
    watcher_checkpoint() { printf 'x\n' >> "$count_file"; }
    # shellcheck disable=SC2329 # Runtime override called by the sourced watcher.
    crew_is_provably_working() { return 0; }
    signal_crew_provably_working "$state/a.status" "$state/b.status" \
      || fail "the signal classifier rejected provably working workers"
    : > "$state/a.turn-ended"; : > "$state/b.turn-ended"
    printf '%s' '00000000000000000000000000000000' > "$state/.hash-$(window_key sb:fm-a)"
    printf '%s' '11111111111111111111111111111111' > "$state/.hash-$(window_key sb:fm-b)"
    # shellcheck disable=SC2034,SC2329 # Runtime override called by the sourced watcher, which reads WATCHER_CAPTURE.
    watcher_capture() { WATCHER_CAPTURE='new pane'; }
    # shellcheck disable=SC2329 # Runtime override called by the sourced watcher.
    wedge_episode_end() { return 0; }
    # shellcheck disable=SC2329 # Runtime override called by the sourced watcher.
    crew_is_provably_working() { return 1; }
    signal_turnend_panes_churned "$state/a.turn-ended" "$state/b.turn-ended" \
      || fail "the churn classifier rejected churning workers"
  ) || fail "signal checkpoint regression setup failed"
  [ "$(wc -l < "$count_file" | tr -d ' ')" = 3 ] \
    || fail "expected checkpoints between workers in each signal phase"
  pass "signal paths checkpoint between workers"
}

gate_wake_case() {  # <name> <status-content> <armed|unarmed> [<kind>] -> case dir
  local dir
  dir=$(make_case "$1")
  fm_write_meta "$dir/state/gate-task.meta" "window=test:fm-gate-task" "kind=${4:-ship}"
  printf '%s\n' "$2" > "$dir/state/gate-task.status"
  prime_status_seen "$dir/state" "$dir/state/gate-task.status"
  mkdir -p "$dir/config"
  [ "$3" != armed ] || : > "$dir/config/parked-gate-wake"
  printf '%s\n' "$dir"
}

gate_wake_round() {  # <dir> <verdict> -> woke|quiet
  local dir=$1 verdict=$2 pid
  local state="$dir/state" out="$dir/watch.out"
  ack_stopped_cycle "$state" >/dev/null 2>&1 || true
  : > "$out"
  FM_FAKE_CREW_STATE="$verdict" FM_CONFIG_OVERRIDE="$dir/config" \
    watch_bg "$state" "$dir/fakebin" "$out"
  pid=$!
  if wait_poll_cycle "$state" "$pid"; then
    reap "$pid"
    echo quiet
  else
    wait "$pid" 2>/dev/null || true
    echo woke
  fi
}

gate_verdict() {  # <run> <step> <checksum>
  printf 'state: parked · source: run-step · parked at %s: 1 finding(s) · ask-user: authority decision · ask-user findings checksum: %s · run: %s\n' "$2" "$3" "$1"
}

test_parked_gate_budget_defers_ships_to_next_cycle() {
  local dir
  dir=$(gate_wake_case gate-wake-budget 'paused: waiting' armed)
  fm_write_meta "$dir/state/z-later.meta" 'kind=ship'
  cat > "$dir/fakebin/slow-crew-state" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = gate-task ]; then
  sleep 30
  exit 1
fi
printf '%s\n' 'state: parked · source: run-step · parked at ci: 1 finding(s) · ask-user: authority decision · ask-user findings checksum: abc123 · run: 01LATER'
EOF
  chmod +x "$dir/fakebin/slow-crew-state"
  FM_STATE_OVERRIDE="$dir/state" FM_CONFIG_OVERRIDE="$dir/config" \
    FM_CREW_STATE_BIN="$dir/fakebin/slow-crew-state" bash -c '
      . "$1"
      wake() { :; }
      PARKED_GATE_NEXT=0
      started=$SECONDS
      parked_gate_tick
      [ "$((SECONDS - started))" -lt 9 ] || exit 11
      [ ! -e "$STATE/.parked-gate-wake-z-later" ] || exit 12
      parked_gate_tick
      [ "$(cat "$STATE/.parked-gate-wake-z-later")" = "01LATER|ci|abc123" ] || exit 13
      awk -F "\t" '\''$3 == "check" && $4 == "parked-gate-z-later-01LATER-ci-abc123" { n++ } END { exit n != 1 }'\'' "$STATE/.wake-queue"
    ' _ "$WATCH" || fail "shared gate-read budget did not defer and resume the later ship"
  pass "parked-gate reads share a bounded cycle and resume at deferred ships"
}

test_parked_gate_first_read_is_not_retried_after_a_clock_tick() {
  local dir
  dir=$(gate_wake_case gate-wake-tick 'paused: waiting' armed)
  fm_write_meta "$dir/state/z-later.meta" 'kind=ship'
  cat > "$dir/fakebin/slow-crew-state" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = gate-task ]; then
  sleep 30
  exit 1
fi
printf '%s\n' 'state: parked · source: run-step · parked at ci: 1 finding(s) · ask-user: authority decision · ask-user findings checksum: abc123 · run: 01LATER'
EOF
  chmod +x "$dir/fakebin/slow-crew-state"
  FM_STATE_OVERRIDE="$dir/state" FM_CONFIG_OVERRIDE="$dir/config" \
    FM_CREW_STATE_BIN="$dir/fakebin/slow-crew-state" bash -c '
      . "$1"
      wake() { :; }
      eval "real_$(declare -f fm_meta_get)"
      ticked=0
      fm_meta_get() {
        if [ "$ticked" -eq 0 ]; then
          ticked=1
          tick=$SECONDS
          while [ "$SECONDS" -eq "$tick" ]; do sleep 0.05; done
        fi
        real_fm_meta_get "$@"
      }
      PARKED_GATE_NEXT=0
      parked_gate_tick
      [ ! -e "$STATE/.parked-gate-wake-z-later" ] || exit 12
      parked_gate_tick
      [ "$(cat "$STATE/.parked-gate-wake-z-later")" = "01LATER|ci|abc123" ] || exit 13
    ' _ "$WATCH" || fail "a clock tick during the scan made the hung first ship lead again"
  pass "a hung first read that had the full budget is not retried ahead of the later ship"
}

test_parked_gate_partial_budget_is_fair_across_cycles_and_restarts() {
  local dir
  dir=$(gate_wake_case gate-wake-partial-cycle 'paused: waiting' armed)
    fm_write_meta "$dir/state/z-later.meta" 'kind=ship'
    cat > "$dir/fakebin/slow-crew-state" <<'EOF'
#!/usr/bin/env bash
sleep 3
printf 'state: parked · source: run-step · parked at ci: 1 finding(s) · ask-user: authority decision · ask-user findings checksum: abc123 · run: %s\n' "$1"
EOF
    chmod +x "$dir/fakebin/slow-crew-state"
    FM_STATE_OVERRIDE="$dir/state" FM_CONFIG_OVERRIDE="$dir/config" FM_POLL=15 \
      FM_CREW_STATE_BIN="$dir/fakebin/slow-crew-state" bash -c '
        . "$1"
        wake() { :; }
        PARKED_GATE_NEXT=0
        parked_gate_tick
        [ "$(cat "$STATE/.parked-gate-wake-gate-task")" = "gate-task|ci|abc123" ] || exit 11
        [ ! -e "$STATE/.parked-gate-wake-z-later" ] || exit 12
        parked_gate_tick
      ' _ "$WATCH" || fail "partial-budget cycle did not complete"
    [ "$(cat "$dir/state/.parked-gate-wake-z-later")" = 'z-later|ci|abc123' ] \
      || fail "partial-budget cycle starved the later ship"
    awk -F '\t' '$3 == "check" && $4 == "parked-gate-z-later-z-later-ci-abc123" { n++ } END { exit n != 1 }' \
      "$dir/state/.wake-queue" || fail "partial-budget cycle lost or duplicated the later notice"

  dir=$(gate_wake_case gate-wake-random-restarts 'paused: waiting' armed)
  fm_write_meta "$dir/state/z-later.meta" 'kind=ship'
  cat > "$dir/fakebin/leading-crew-state" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$1" >> "$FM_GATE_LEAD_LOG"
printf 'state: parked · source: run-step · parked at ci: 1 finding(s) · ask-user: authority decision · ask-user findings checksum: abc123 · run: %s\n' "$1"
EOF
  chmod +x "$dir/fakebin/leading-crew-state"
  FM_STATE_OVERRIDE="$dir/state" FM_CONFIG_OVERRIDE="$dir/config" FM_POLL=15 \
    FM_GATE_LEAD_LOG="$dir/leaders" FM_CREW_STATE_BIN="$dir/fakebin/leading-crew-state" \
    bash -c '
      for ((attempt=0; attempt<64; attempt++)); do
        bash -c '\''
          . "$1"
          date() { if [ "$1" = +%s ]; then echo 0; else command date "$@"; fi; }
          wake() { exit 0; }
          parked_gate_tick
        '\'' _ "$1" || exit 11
        rm -f "$FM_STATE_OVERRIDE"/.parked-gate-wake-*
      done
    ' _ "$WATCH" || fail "fresh watcher rotations did not complete"
  [ "$(wc -l < "$dir/leaders" | tr -d ' ')" -eq 64 ] \
    || fail "a fresh watcher read more than its leading ship before waking"
  grep -Fx gate-task "$dir/leaders" >/dev/null || fail "gate-task never led a fresh watcher"
  grep -Fx z-later "$dir/leaders" >/dev/null || fail "z-later never led a fresh watcher"
  pass "partial-budget ships resume first and random restart leaders cover both ships"
}

test_parked_gate_wake_is_off_without_its_flag() {
  local dir r
  dir=$(gate_wake_case gate-wake-unarmed 'paused [at=1]: waiting on CI' unarmed)
  r=$(gate_wake_round "$dir" "$(gate_verdict 01RUNA ci aaa111)")
  [ "$r" = quiet ] || fail "an unarmed home woke on a parked gate: $(cat "$dir/watch.out")"
  [ ! -e "$dir/state/.parked-gate-wake-gate-task" ] \
    || fail "an unarmed home wrote a parked-gate marker"
  pass "with config/parked-gate-wake absent a parked human-owed gate wakes nothing"
}

test_parked_human_gate_wakes_once_per_gate() {
  local dir state r
  dir=$(gate_wake_case gate-wake-once 'paused [at=1]: waiting on CI' armed); state="$dir/state"

  # A stale paused: line does not suppress the wake, and the wake names the gate.
  r=$(gate_wake_round "$dir" "$(gate_verdict 01RUNA ci aaa111)")
  [ "$r" = woke ] || fail "a parked human-owed gate behind a paused: line did not wake: $(cat "$dir/watch.out")"
  grep -F 'check: ask-user gate parked: task=gate-task run=01RUNA step=ci' "$dir/watch.out" >/dev/null \
    || fail "the gate wake did not name task, run and step: $(cat "$dir/watch.out")"
  grep -F 'aaa111' "$dir/watch.out" >/dev/null \
    && fail "the wake reason exposed the findings checksum: $(cat "$dir/watch.out")"
  ack_stopped_cycle "$state" || fail "could not acknowledge the first gate wake"

  # The same checksum on the next cycle must not wake twice.
  r=$(gate_wake_round "$dir" "$(gate_verdict 01RUNA ci aaa111)")
  [ "$r" = quiet ] || fail "the same parked gate woke a second time: $(cat "$dir/watch.out")"

  # A changed findings table at the same step wakes again.
  r=$(gate_wake_round "$dir" "$(gate_verdict 01RUNA ci bbb222)")
  [ "$r" = woke ] || fail "a changed findings table did not wake"
  ack_stopped_cycle "$state" || fail "could not acknowledge the changed-gate wake"

  # So does a new step, and a new run.
  r=$(gate_wake_round "$dir" "$(gate_verdict 01RUNA review bbb222)")
  [ "$r" = woke ] || fail "the same table at a new step did not wake"
  ack_stopped_cycle "$state" || fail "could not acknowledge the new-step wake"
  r=$(gate_wake_round "$dir" "$(gate_verdict 01RUNB review bbb222)")
  [ "$r" = woke ] || fail "the same gate on a new run did not wake"
  pass "a parked human-owed gate wakes once per run, step and findings checksum, past a paused: line"
}

test_parked_gate_wake_keeps_a_durable_row_when_delivery_is_lost() {
  local dir state r key wakes
  dir=$(gate_wake_case gate-wake-durable 'paused [at=1]: waiting on CI' armed); state="$dir/state"
  r=$(gate_wake_round "$dir" "$(gate_verdict 01RUNA ci aaa111)")
  [ "$r" = woke ] || fail "a parked gate did not produce its initial wake"
  key='parked-gate-gate-task-01RUNA-ci-aaa111'
  wakes=$(awk -F '\t' -v k="$key" '$3 == "check" && $4 == k { n++ } END { print n + 0 }' \
    "$state/.wake-queue" 2>/dev/null || echo 0)
  [ "$wakes" -eq 1 ] || fail "a delivered parked-gate wake left $wakes durable rows: $(cat "$state/.wake-queue" 2>/dev/null)"
  awk -F '\t' -v k="$key" '$3 == "check" && $4 == k && $5 == "check: ask-user gate parked: task=gate-task run=01RUNA step=ci" { found = 1 } END { exit !found }' \
    "$state/.wake-queue" || fail "the durable parked-gate row had the wrong payload: $(cat "$state/.wake-queue")"
  [ "$(cat "$state/.parked-gate-wake-gate-task" 2>/dev/null)" = '01RUNA|ci|aaa111' ] \
    || fail "the parked-gate marker was not committed after its durable row"
  pass "a parked-gate wake remains queued when delivery is not acknowledged"
}

test_parked_gate_wake_without_a_status_log_still_wakes() {
  local dir r
  dir=$(gate_wake_case gate-wake-no-status 'working [at=1]: placeholder' armed)
  rm -f "$dir/state/gate-task.status"
  r=$(gate_wake_round "$dir" "$(gate_verdict 01RUNA ci aaa111)")
  [ "$r" = woke ] || fail "a parked human-owed gate on a ship with no status log did not wake"
  grep -F 'check: ask-user gate parked: task=gate-task run=01RUNA step=ci' "$dir/watch.out" >/dev/null \
    || fail "the no-status-log wake did not name task, run and step: $(cat "$dir/watch.out")"
  pass "a parked human-owed gate on a ship with no status log still wakes"
}

test_parked_gate_wake_skips_an_existing_symlinked_status() {
  local dir state r status_file target
  dir=$(gate_wake_case gate-wake-symlink-status 'paused [at=1]: waiting on CI' armed); state="$dir/state"
  status_file="$state/gate-task.status"; target="$dir/status-target"
  printf 'paused [at=1]: waiting on CI\n' > "$target"
  rm -f "$status_file"
  ln -s "$target" "$status_file"
  prime_status_seen "$state" "$status_file"
  r=$(gate_wake_round "$dir" "$(gate_verdict 01RUNA ci aaa111)")
  [ "$r" = quiet ] || fail "an existing symlinked status woke a parked gate: $(cat "$dir/watch.out")"
  [ ! -e "$state/.parked-gate-wake-gate-task" ] \
    || fail "an existing symlinked status wrote a parked-gate marker"

  rm -f "$status_file"
  printf 'paused [at=1]: waiting on CI\n' > "$status_file"
  prime_status_seen "$state" "$status_file"
  r=$(gate_wake_round "$dir" "$(gate_verdict 01RUNA ci aaa111)")
  [ "$r" = woke ] || fail "a readable regular status did not wake the parked gate"
  pass "an existing symlinked status stays indeterminate until a readable regular record exists"
}

test_parked_human_gate_with_a_decision_record_does_not_wake() {
  local dir r
  local gate
  gate=$(gate_verdict 01RUNA ci aaa111)
  # Answered: the closing line fm-send --resolve-key writes at answer time.
  dir=$(gate_wake_case gate-wake-answered 'needs-decision [at=1] [key=nm-01RUNA-ci]: ask-user findings=ci-1
resolved [at=2] [key=nm-01RUNA-ci]: answered' armed)
  r=$(gate_wake_round "$dir" "$gate")
  [ "$r" = quiet ] || fail "an answered gate woke: $(cat "$dir/watch.out")"
  # Escalated by the worker under the exact key and still open.
  dir=$(gate_wake_case gate-wake-escalated 'needs-decision [at=1] [key=nm-01RUNA-ci]: ask-user findings=ci-1
working [at=2]: still parked' armed)
  r=$(gate_wake_round "$dir" "$gate")
  [ "$r" = quiet ] || fail "a gate the worker escalated and left open woke: $(cat "$dir/watch.out")"
  # Escalated under the worker's own spelling of this run's step.
  dir=$(gate_wake_case gate-wake-escalated-other-step 'needs-decision [at=1] [key=nm-01RUNA-ci-gate]: ask-user findings=ci-1' armed)
  r=$(gate_wake_round "$dir" "$gate")
  [ "$r" = quiet ] || fail "an open decision for this run under another step spelling woke: $(cat "$dir/watch.out")"
  [ ! -e "$dir/state/.parked-gate-wake-gate-task" ] \
    || fail "a gate with a decision record wrote a marker"
  # An open decision for a DIFFERENT run is not a record of this gate.
  dir=$(gate_wake_case gate-wake-other-run 'needs-decision [at=1] [key=nm-01RUNZ-ci]: ask-user findings=ci-1' armed)
  r=$(gate_wake_round "$dir" "$gate")
  [ "$r" = woke ] || fail "an open decision for another run suppressed this run's gate"
  pass "a parked gate with a decision record for its run stays quiet, while another run's record does not"
}

test_parked_gate_wake_skips_running_crewmate_owed_and_scout() {
  local dir r
  dir=$(gate_wake_case gate-wake-running 'paused [at=1]: waiting on CI' armed)
  r=$(gate_wake_round "$dir" 'state: working · source: run-step · ci running · run: 01RUNA')
  [ "$r" = quiet ] || fail "a running step woke as a parked gate: $(cat "$dir/watch.out")"
  r=$(gate_wake_round "$dir" 'state: parked · source: run-step · parked at review: 1 finding(s) · run: 01RUNA')
  [ "$r" = quiet ] || fail "a gate owed the crewmate itself woke as a human-owed gate: $(cat "$dir/watch.out")"
  r=$(gate_wake_round "$dir" 'state: parked · source: run-step · parked at review: 1 finding(s) · ask-user: authority decision · run: 01RUNA')
  [ "$r" = quiet ] || fail "a human-owed gate with no findings checksum woke: $(cat "$dir/watch.out")"
  dir=$(gate_wake_case gate-wake-scout 'working [at=1]: investigating' armed scout)
  r=$(gate_wake_round "$dir" "$(gate_verdict 01RUNA ci aaa111)")
  [ "$r" = quiet ] || fail "a scout woke as a parked ship gate: $(cat "$dir/watch.out")"
  pass "a running step, a crewmate-owed gate, an unkeyable verdict and a scout do not wake"
}

if [ -n "${FM_TEST_STOCK_BASH:-}" ]; then
  fm_test_run test_turn_ended_churn_existing_marker_absorbed
  exit 0
fi

if [ -n "${FM_TEST_ONLY:-}" ]; then
  "$FM_TEST_ONLY"
  exit 0
fi

fm_test_run \
  test_colliding_endpoints_keep_independent_stale_history \
  test_long_endpoint_keeps_stale_history \
  test_window_keys_encode_supported_endpoint_bytes \
  test_pi_stream_silence_uses_inspection_timer \
  test_pi_model_progress_and_legacy_fallback \
  test_pi_stream_publication_lock_revalidation \
  test_pi_stream_uninterrupted_publication \
  test_pi_stream_terminal_publication \
  test_pi_stream_counter_write_failures \
  test_pi_stream_resume_restarts_capped_episode \
  test_status_span_actionable_classifier \
  test_status_span_survives_a_later_routine_append \
  test_status_span_respects_decision_closure \
  test_status_span_closure_from_an_offset \
  test_malformed_seen_signature_reads_the_whole_log \
  test_stale_is_terminal_classifier \
  test_classifier_primitives \
  test_unrecognized_status_prefix_is_visible \
  test_crew_is_provably_working_classifier \
  test_status_is_paused_classifier \
  test_crew_absorb_class_classifier \
  test_crew_worktree_written_since_classifier \
  test_empty_write_prune_widens_the_probe \
  test_empty_write_prune_from_the_environment_widens_the_probe \
  test_worktree_write_probe_is_wall_clock_bounded \
  test_signal_crew_provably_working_classifier \
  test_signal_paths_checkpoint_between_workers \
  test_aborted_run_superseded_by_busy_verdict \
  test_secondmate_status_routine_absorbed_routed_surfaced_classifier \
  test_provably_working_signal_absorbed \
  test_turn_ended_provably_working_absorbed \
  test_turn_ended_not_working_surfaced \
  test_turn_ended_churning_pane_absorbed \
  test_turn_ended_churn_resets_prior_stale_classification \
  test_turn_ended_churn_resets_wedge_state_before_stale_poll \
  test_turn_ended_churn_existing_marker_absorbed \
  test_turn_ended_still_pane_surfaced \
  test_turn_ended_malformed_prior_hash_surfaced \
  test_unknown_alive_stale_is_bounded_after_its_first_alarm \
  test_unknown_alive_stale_without_progress_keeps_surfacing \
  test_turn_ended_trailing_newline_prior_hash_surfaced \
  test_secondmate_turn_ended_churning_pane_surfaced \
  test_turn_ended_colliding_window_key_surfaced \
  test_turn_ended_duplicate_endpoint_records_surfaced \
  test_turn_ended_mixed_positive_evidence_batch_absorbed \
  test_turn_ended_mixed_positive_evidence_batch_default_off \
  test_status_and_turn_end_batch_never_uses_churn_evidence \
  test_turn_ended_churn_absorb_off_by_default \
  test_turn_ended_churn_absorb_bounded \
  test_turn_ended_churn_timer_write_failure_surfaced \
  test_turn_ended_invalid_churn_bound_surfaced \
  test_turn_ended_oversized_churn_bound_surfaced \
  test_turn_ended_invalid_churn_deadline_surfaced \
  test_turn_ended_surfaced_batch_opens_no_partial_deadline \
  test_working_note_not_working_surfaced \
  test_secondmate_status_note_surfaced_despite_busy_agent \
  test_secondmate_routine_progress_absorbed_then_note_surfaced \
  test_secondmate_buried_block_wakes_despite_busy_agent \
  test_self_announced_close_does_not_rewake_but_next_note_does \
  test_self_announced_close_after_open_decisions_fold_does_not_rewake \
  test_folded_worker_decision_without_home_append_still_wakes \
  test_separate_self_announced_answers_after_fold_wake_once \
  test_self_announced_close_after_fold_still_surfaces_folded_worker_failure \
  test_self_announced_close_after_fold_still_surfaces_folded_secondmate_lines \
  test_actionable_signal_surfaced \
  test_needs_decision_signal_payload_marked_for_branch_exclusion \
  test_needs_decision_reconciliation_required_still_marked \
  test_captain_held_signal_payload_marked_for_branch_exclusion \
  test_pending_reply_escalation_signal_payload_marked_for_branch_exclusion \
  test_ordinary_blocked_signal_payload_remains_branch_eligible \
  test_routine_signal_payload_not_marked_needs_decision \
  test_actionable_signal_survives_a_later_routine_append \
  test_keyed_decision_signal_reads_only_the_new_span \
  test_release_completion_survives_a_later_routine_append \
  test_routine_appends_after_a_classified_event_stay_absorbed \
  test_unreadable_status_reports_once_per_file_state \
  test_permission_recovery_surfaces_preserved_status \
  test_terminal_stale_surfaced \
  test_finished_parked_redraw_absorbed \
  test_finished_parked_is_off_without_the_switch \
  test_finished_parked_wedges_still_alarm \
  test_finished_parked_refusals_name_their_signal \
  test_stale_terminal_status_overridden_by_active_run \
  test_nonterminal_stale_provably_working_absorbed_then_escalated \
  test_wedge_escalation_marks_demand_deep_inspection_after_threshold \
  test_wedge_escalation_resets_when_pane_becomes_active \
  test_gone_endpoint_reports_once_instead_of_escalating_forever \
  test_live_and_unproven_endpoints_still_wedge_escalate \
  test_wedge_guards_absent_config_keeps_the_unchanged_ladder \
  test_wedge_guard_critical_defers_one_window_at_a_time_up_to_the_cap \
  test_wedge_guard_failures_fail_open \
  test_wedge_guard_never_defers_a_gone_endpoint \
  test_gone_report_rearms_when_the_endpoint_comes_back \
  test_second_death_after_a_same_window_relaunch_reports_in_full \
  test_identical_dead_display_of_a_successor_still_reports \
  test_parked_gate_budget_defers_ships_to_next_cycle \
  test_parked_gate_first_read_is_not_retried_after_a_clock_tick \
  test_parked_gate_partial_budget_is_fair_across_cycles_and_restarts \
  test_parked_gate_wake_is_off_without_its_flag \
  test_parked_human_gate_wakes_once_per_gate \
  test_parked_gate_wake_keeps_a_durable_row_when_delivery_is_lost \
  test_parked_gate_wake_without_a_status_log_still_wakes \
  test_parked_gate_wake_skips_an_existing_symlinked_status \
  test_parked_human_gate_with_a_decision_record_does_not_wake \
  test_parked_gate_wake_skips_running_crewmate_owed_and_scout \
  test_agy_silent_stall_declined_wakes_once \
  test_agy_silent_stall_paused_worker_stays_quiet \
  test_agy_pending_prompt_stays_on_needs_decision_path \
  test_agy_silent_stall_probe_keeps_prior_interval \
  test_agy_silent_stall_mid_scan_write_stays_visible
