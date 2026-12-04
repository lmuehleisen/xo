#!/usr/bin/env bash
# Behavior tests for Grok-harness hook authentication, teardown cleanup, and session-lock holder detection.
set -u

# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixtures.sh"

TEARDOWN="$ROOT/bin/fm-teardown.sh"
TMP_ROOT=$(fm_test_tmproot fm-grok-harness)

make_spawn_case() {
  local name=$1 case_dir home proj wt fakebin grok_home id
  case_dir="$TMP_ROOT/$name"
  home="$case_dir/home"
  proj="$case_dir/project"
  wt="$case_dir/wt"
  fakebin=$(make_spawn_fakebin "$case_dir/fake" gh-axi gh)
  grok_home="$case_dir/grok"
  id="grok-$name-x1"
  mkdir -p "$grok_home"
  fm_test_spawn_home "$home"
  fm_test_spawn_brief "$home" "$id" brief
  fm_git_worktree "$proj" "$wt" "fm/$id"
  printf '%s\n' "$case_dir|$home|$proj|$wt|$fakebin|$grok_home|$id"
}

run_grok_spawn() {
  local home=$1 proj=$2 wt=$3 fakebin=$4 grok_home=$5 id=$6
  GROK_HOME="$grok_home" \
    fm_test_run_spawn "$home" "$wt" "$fakebin" \
    "$id" "$proj" grok --mode no-mistakes --yolo off
}

test_grok_hook_requires_registered_token() {
  local rec case_dir home proj wt fakebin grok_home id out status hook token target evil evil_target
  rec=$(make_spawn_case hook-auth)
  IFS='|' read -r case_dir home proj wt fakebin grok_home id <<EOF
$rec
EOF
  out=$(run_grok_spawn "$home" "$proj" "$wt" "$fakebin" "$grok_home" "$id")
  status=$?
  expect_code 0 "$status" "grok spawn should succeed"
  assert_contains "$out" "spawned $id harness=grok" "grok spawn did not report success"

  hook="$grok_home/hooks/fm-turn-end.sh"
  assert_present "$hook" "grok hook script was not installed"
  assert_grep 'token=' "$wt/.fm-grok-turnend" "grok pointer did not contain a token"
  target="$home/state/$id.turn-ended"
  assert_no_grep "$target" "$wt/.fm-grok-turnend" "grok pointer exposed the turn-end path"
  token=$(sed -n 's/^token=//p' "$wt/.fm-grok-turnend")
  assert_present "$grok_home/hooks/fm-turn-end.d/$token" "grok auth registry entry was not written"

  evil="$case_dir/evil"
  evil_target="$case_dir/evil-target.turn-ended"
  mkdir -p "$evil"
  printf '%s\n' "$evil_target" > "$evil/.fm-grok-turnend"
  GROK_WORKSPACE_ROOT="$evil" bash "$hook"
  assert_absent "$evil_target" "old-style grok pointer touched an arbitrary target"

  {
    printf '%s\n' 'ignored'
    printf 'token=%s\n' "$token"
  } > "$wt/.fm-grok-turnend"
  GROK_WORKSPACE_ROOT="$wt" bash "$hook"
  assert_absent "$target" "grok pointer accepted token outside the first line"

  printf 'token=%s\n' "$token" > "$wt/.fm-grok-turnend"
  GROK_WORKSPACE_ROOT="$wt" bash "$hook"
  assert_present "$target" "registered grok pointer did not touch the task turn-end file"
  pass "grok global hook requires a firstmate registry token"
}

test_grok_teardown_removes_pointer_and_token() {
  local rec case_dir home proj wt fakebin grok_home id out status token
  rec=$(make_spawn_case teardown)
  IFS='|' read -r case_dir home proj wt fakebin grok_home id <<EOF
$rec
EOF
  out=$(run_grok_spawn "$home" "$proj" "$wt" "$fakebin" "$grok_home" "$id")
  status=$?
  expect_code 0 "$status" "grok spawn should succeed before teardown"
  token=$(sed -n 's/^token=//p' "$wt/.fm-grok-turnend")

  FM_ROOT_OVERRIDE="$ROOT" FM_HOME="$home" FM_STATE_OVERRIDE="$home/state" \
    GROK_HOME="$grok_home" PATH="$fakebin:$PATH" \
    "$TEARDOWN" "$id" --force >/dev/null 2>&1 \
    || fail "grok teardown failed"

  assert_absent "$wt/.fm-grok-turnend" "grok pointer survived teardown"
  assert_absent "$grok_home/hooks/fm-turn-end.d/$token" "grok auth token survived teardown"
  assert_absent "$home/state/$id.grok-turnend-token" "grok state token survived teardown"
  pass "grok teardown removes pointer and token state"
}

# Grok loads project hooks only after a trust grant firstmate never makes, so a
# worker's gh writes are checked by a second guarded global hook. It runs the
# publish policy only for a workspace holding a live registry token.
grok_pretool() {  # <hook> <workspace> <command>
  jq -cn --arg c "$3" --arg cwd "$2" '{hookEventName:"pre_tool_use",cwd:$cwd,toolName:"run_terminal_command",toolInput:{command:$c}}' |
    GROK_WORKSPACE_ROOT="$2" bash "$1" 2>/dev/null
}

test_grok_publish_hook_checks_worker_gh_writes() {
  local rec case_dir home proj wt fakebin grok_home id out status hook other
  rec=$(make_spawn_case publish-hook)
  IFS='|' read -r case_dir home proj wt fakebin grok_home id <<EOF
$rec
EOF
  out=$(run_grok_spawn "$home" "$proj" "$wt" "$fakebin" "$grok_home" "$id")
  status=$?
  expect_code 0 "$status" "grok spawn should succeed"
  hook="$grok_home/hooks/fm-publish-check.sh"
  assert_present "$hook" "grok publish hook script was not installed"
  jq -e '.hooks.PreToolUse | length == 1 and .[0].matcher == "Bash" and .[0].hooks[0].timeout == 130' \
    "$grok_home/hooks/fm-publish-check.json" >/dev/null \
    || fail "grok publish hook must be a Bash PreToolUse hook with a 130s timeout: $(cat "$grok_home/hooks/fm-publish-check.json")"

  out=$(grok_pretool "$hook" "$wt" 'gh pr create --title t --body x')
  status=$?
  expect_code 2 "$status" "an unchecked gh publish in a worker must be denied: $out"
  [ "$(printf '%s' "$out" | jq -r .decision)" = deny ] || fail "grok must receive its deny object, got $out"
  assert_contains "$out" "gh-no-repo" "the deny carries the publish policy's reason"

  out=$(grok_pretool "$hook" "$wt" 'gh pr view 3')
  expect_code 0 $? "a gh read must pass: $out"
  out=$(grok_pretool "$hook" "$wt" 'ls -la')
  expect_code 0 $? "an ordinary command must pass: $out"

  # A check that outlives the hook's own deadline, or that cannot run,
  # refuses instead of reaching grok's fail-open hook timeout.
  local slow="$case_dir/slow-check.sh" broken="$case_dir/broken-check.sh" variant="$case_dir/variant-hook.sh"
  printf '#!/usr/bin/env bash\nsleep 5\nexit 0\n' >"$slow"
  printf '#!/usr/bin/env bash\nexit 1\n' >"$broken"
  chmod +x "$slow" "$broken"
  sed "s#$ROOT/bin/fm-arm-pretool-check.sh#$slow#" "$hook" >"$variant"
  out=$(FM_GROK_PUBLISH_CHECK_SECS=1 grok_pretool "$variant" "$wt" 'gh pr comment 3 --repo acme/widgets --body x')
  expect_code 2 $? "a check past the deadline must deny: $out"
  assert_contains "$out" "publish-check-timeout" "the timeout deny names its cause"
  sed "s#$ROOT/bin/fm-arm-pretool-check.sh#$broken#" "$hook" >"$variant"
  out=$(grok_pretool "$variant" "$wt" 'ls -la')
  expect_code 2 $? "a check that fails must deny: $out"
  assert_contains "$out" "publish-engine-unavailable" "the failure deny names its cause"

  other="$case_dir/other-workspace"
  mkdir -p "$other"
  out=$(grok_pretool "$hook" "$other" 'gh pr create --title t --body x')
  expect_code 0 $? "a grok session outside a firstmate worker must be untouched: $out"

  FM_ROOT_OVERRIDE="$ROOT" FM_HOME="$home" FM_STATE_OVERRIDE="$home/state" \
    GROK_HOME="$grok_home" PATH="$fakebin:$PATH" \
    "$TEARDOWN" "$id" --force >/dev/null 2>&1 || fail "grok teardown failed"
  mkdir -p "$wt"
  out=$(grok_pretool "$hook" "$wt" 'gh pr create --title t --body x')
  expect_code 0 $? "a retired task's workspace must no longer be checked: $out"
  pass "grok global publish hook denies a worker's unchecked gh write, a timed-out or failed check, and leaves reads, other sessions and retired tasks alone"
}

test_fm_lock_recognizes_grok_holder() {
  local home fakebin out
  home="$TMP_ROOT/lock-home"
  fakebin=$(fm_fakebin "$TMP_ROOT/lock-fake")
  mkdir -p "$home/state"
  printf '%s\n' "$$" > "$home/state/.lock"
  cat > "$fakebin/ps" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *"comm="*) printf '%s\n' '/usr/local/bin/grok'; exit 0 ;;
  *"args="*) printf '%s\n' 'grok'; exit 0 ;;
esac
exit 1
SH
  chmod +x "$fakebin/ps"
  out=$(FM_HOME="$home" PATH="$fakebin:$PATH" "$ROOT/bin/fm-lock.sh" status)
  assert_contains "$out" "lock: held by live harness pid" "fm-lock did not recognize grok as a live holder"
  pass "fm-lock recognizes grok harness processes"
}

test_grok_hook_requires_registered_token
test_grok_teardown_removes_pointer_and_token
test_grok_publish_hook_checks_worker_gh_writes
test_fm_lock_recognizes_grok_holder
