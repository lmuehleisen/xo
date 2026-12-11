#!/usr/bin/env bash
# fm-spawn.sh on the Herdr backend: a fresh task copy is leased durably and the
# pane's TOP-LEVEL shell is moved into it.
#
# Herdr restores a pane from the cwd of its top-level shell, and the pane's
# `cwd` field does not follow a nested shell (only `foreground_cwd` does). The
# interactive `treehouse get` runs a subshell, so the later `cd` landed inside
# it and a host restart reopened every worker in the primary clone. These cases
# pin the replacement: `treehouse get --lease`, then a cd the stub applies to
# the top-level shell, never the interactive form.
#
# Canned/stateful fakes only - never a real herdr session or a real pool.
set -u

# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixtures.sh"

SPAWN="$ROOT/bin/fm-spawn.sh"
TMP_ROOT=$(fm_test_tmproot fm-spawn-herdr-lease)
mkdir -p "$TMP_ROOT"
TMP_ROOT=$(cd "$TMP_ROOT" && pwd)

# make_lease_case <name>: a home, a project, and the leased task copy.
# The fake herdr models the two cwd fields: `cd` sent to the pane moves the
# restorable top-level cwd ($D/cwd) and, unless a nested shell is running,
# the foreground cwd with it. The fake treehouse opens that nested shell for
# the interactive form, which is exactly what must not be used.
make_lease_case() {
  local name=$1 harness=${2:-codex} dir home proj wt fb d
  dir="$TMP_ROOT/$name"
  home="$dir/home"
  proj="$dir/project"
  wt="$dir/slot"
  d="$dir/fake"
  fb="$dir/fakebin"
  mkdir -p "$d" "$fb" "$dir/user-home/.config/polytoken"
  printf 'version: 4\nproviders:\n  zai: {}\n' > "$dir/user-home/.config/polytoken/config.yaml"
  fm_test_spawn_home "$home" "$harness"
  printf 'off\n' > "$home/config/herdr-presentation-spaces"
  fm_git_worktree "$proj" "$wt" "slot-$name"
  fm_test_spawn_brief "$home" "$name" "Exercise the Herdr task-copy lease for $name."
  printf '%s' "$proj" > "$d/cwd"
  printf '%s' "$proj" > "$d/fg"
  : > "$d/treehouse-log"
  : > "$d/herdr-log"
  : > "$d/prelaunch-cds"
  : > "$d/pane-exports"
  cat > "$fb/treehouse" <<'SH'
#!/usr/bin/env bash
set -u
D=$FM_FAKE_DIR
printf '%s\n' "$*" >> "$D/treehouse-log"
case "$*" in
  'get --lease '*) [ ! -f "$D/lease-fails" ] || { echo 'lease failed' >&2; exit 1; }
    printf '%s\n' "$FM_FAKE_SLOT" ;;
  'get') printf '%s' "$FM_FAKE_SLOT" > "$D/fg" ;;
  'return --force '*) : > "$D/returned" ;;
esac
exit 0
SH
  cat > "$fb/herdr" <<'SH'
#!/usr/bin/env bash
set -u
D=$FM_FAKE_DIR
if [ -f "$D/model.json" ]; then
  exec python3 "$FM_PROJECTION_FAKE" "$@"
fi
printf '%s\n' "$*" >> "$D/herdr-log"
if [ "${1:-}" = status ] && [ "${2:-}" = --json ]; then
  if [ -f "$D/old-protocol" ]; then
    printf '{"client":{"version":"0.9.0","protocol":1},"server":{"running":true}}\n'
  else
    printf '{"client":{"version":"0.9.0","protocol":22},"server":{"running":true}}\n'
  fi
  exit 0
fi
[ "${1:-}" != server ] || exit 0
cwd_arg() {
  prev=
  for arg in "$@"; do
    if [ "$prev" = --cwd ]; then printf '%s\n' "$arg"; return 0; fi
    prev=$arg
  done
  return 1
}
case "${1:-} ${2:-}" in
  'session list')
    [ ! -f "$D/session-lockable" ] || printf '{"sessions":[{"name":"default","running":true,"socket_path":"%s/herdr.sock"}]}\n' "$D"
    exit 0 ;;
  'pane close') : > "$D/pane-gone"; exit 0 ;;
  'pane get')
    [ ! -f "$D/pane-gone" ] || { printf '{"error":{"code":"pane_not_found"}}\n'; exit 0; }
    printf '{"result":{"pane":{"pane_id":"%s","cwd":"%s","foreground_cwd":"%s"}}}\n' \
      "${3:-}" "$(cat "$D/cwd")" "$(cat "$D/fg")"
    exit 0 ;;
  'pane run' | 'pane send-text')
    payload=${4:-}
    is_staged_launch=0
    case "$payload" in
      ". '"*"'") staged=${payload#". '"}; staged=${staged%"'"}; is_staged_launch=1; [ ! -f "$staged" ] || payload=$(cat "$staged") ;;
    esac
    case "$payload" in
      'cd -- '*)
        cd_cmd=${payload%%' && '*}
        if [ "$payload" = "$cd_cmd" ]; then
          printf '%s\n' "$cd_cmd" >> "$D/prelaunch-cds"
        fi
        path=${cd_cmd#cd -- }; path=${path#\'}; path=${path%\'}
        printf '%s' "$path" > "$D/cwd"; printf '%s' "$path" > "$D/fg" ;;
      *'encode launch-brief'* | *'Firstmate operational input waiting: read'* | *'opencode --standalone'*)
        [ ! -f "$D/launch-send-fails" ] || exit 1
        printf '%s\n' "$payload" > "$D/launched-command"
        if [ -f "$D/worker-commits" ]; then
          echo worker >> "$FM_FAKE_SLOT/README.md"
          git -C "$FM_FAKE_SLOT" add README.md || exit 1
          git -C "$FM_FAKE_SLOT" -c user.name=Test -c user.email=test@example.com commit -m worker >/dev/null || exit 1
        fi
        if [ -f "$D/worker-ignored" ]; then
          echo ignored-worker-output > "$FM_FAKE_SLOT/worker.log"
        fi
        [ -f "$D/agent-never-live" ] || : > "$D/herdr-agent-live" ;;
      'export '*)
        [ "$is_staged_launch" = 0 ] && printf '%s\n' "$payload" >> "$D/pane-exports" ;;
    esac
    exit 0 ;;
  'agent get')
    if [ -f "$D/herdr-agent-live" ]; then
      printf '{"result":{"agent":{"agent_status":"idle"}}}\n'
    else
      printf '{"error":{"code":"agent_not_found"}}\n'
    fi
    exit 0 ;;
  'workspace list') printf '{"result":{"workspaces":[]}}\n'; exit 0 ;;
  'workspace create')
    if created_cwd=$(cwd_arg "$@"); then printf '%s' "$created_cwd" > "$D/cwd"; printf '%s' "$created_cwd" > "$D/fg"; fi
    printf '{"result":{"workspace":{"workspace_id":"wsnew"},"tab":{"tab_id":"seedtab"},"root_pane":{"pane_id":"%%1"}}}\n'
    exit 0 ;;
  'tab list') printf '{"result":{"tabs":[]}}\n'; exit 0 ;;
  'tab create')
    [ ! -f "$D/tab-create-fails" ] || exit 1
    if created_cwd=$(cwd_arg "$@"); then
      printf '%s' "$created_cwd" > "$D/cwd"
      printf '%s' "$created_cwd" > "$D/fg"
      printf '%s' "$created_cwd" > "$D/restored-cwd"
    fi
    printf '{"result":{"tab":{"tab_id":"tabnew"},"root_pane":{"pane_id":"%%9"}}}\n'
    exit 0 ;;
esac
exit 0
SH
  cat > "$fb/polytoken" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *"print models"*) printf 'zai/glm-5.3-flash\nzai/glm-5.3-flash(low)\n' ;;
esac
exit 0
SH
  cat > "$fb/opencode" <<'SH'
#!/usr/bin/env bash
[ "${1:-}" = --version ] && printf 'opencode v2.0.18\n'
exit 0
SH
  chmod +x "$fb/treehouse" "$fb/herdr" "$fb/polytoken" "$fb/opencode"
  fm_test_fake_sleep_noop "$fb"
  printf '%s\n' "$dir"
}

run_lease_spawn() {  # <case-dir> <id> [extra spawn args...]
  local dir=$1 id=$2
  shift 2
  env -u HERDR_ENV -u HERDR_PANE_ID -u HERDR_SESSION -u HERDR_SOCKET_PATH \
    -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID \
    PATH="$dir/fakebin:$PATH" FM_HOME="$dir/home" FM_FAKE_DIR="$dir/fake" \
    FM_FAKE_SLOT="$dir/slot" HOME="$dir/user-home" \
    XDG_CONFIG_HOME="$dir/user-home/.config" CLAUDE_CONFIG_DIR='' \
    FM_POLYTOKEN_READY_POLLS=2 FM_POLYTOKEN_POLL_INTERVAL=0.01 \
    FM_OPENCODE_READY_POLLS=2 FM_OPENCODE_POLL_INTERVAL=0.01 \
    FM_SPAWN_NO_GUARD=1 FM_PROJECTION_FAKE="$ROOT/tests/fixtures/herdr-projection-fake.py" \
    "$SPAWN" "$id" "$dir/project" --backend herdr --mode no-mistakes --yolo off "$@" 2>&1
}

test_fresh_spawn_leases_and_moves_the_top_level_shell() {
  local id=lease-top-level dir out status
  dir=$(make_lease_case "$id")
  out=$(run_lease_spawn "$dir" "$id")
  status=$?
  expect_code 0 "$status" "spawn should succeed"$'\n'"$out"
  grep -Eq "get --lease --lease-holder .+:$id\$" "$dir/fake/treehouse-log" \
    || fail "the task copy was not leased durably under the task id"
  ! grep -qx 'get' "$dir/fake/treehouse-log" \
    || fail "the interactive treehouse get opened a nested shell the restore cannot see"
  assert_grep "--cwd $dir/slot" "$dir/fake/herdr-log" \
    "the task pane was not created in its leased copy"
  [ "$(cat "$dir/fake/restored-cwd")" = "$dir/slot" ] \
    || fail "a restart would restore '$(cat "$dir/fake/restored-cwd")', not the task copy"
  [ "$(cat "$dir/fake/cwd")" = "$dir/slot" ] \
    || fail "the pane's restorable top-level cwd is '$(cat "$dir/fake/cwd")', not the task copy"
  # The earlier lease entry also exports TREEHOUSE_DIR. Count only the
  # standalone pre-launch cd so this checks that readiness needs no retry.
  assert_equals "cd -- '$dir/slot'" "$(cat "$dir/fake/prelaunch-cds")" \
    "an immediately ready pane should need one standalone pre-launch cd"
  grep -Fqx -- "export FM_HOME='$dir/home'" "$dir/fake/pane-exports" \
    || fail "the herdr pane did not receive an explicit FM_HOME export before launch: $(cat "$dir/fake/pane-exports")"
  local pane_seen
  pane_seen=$(env -i HOME="$dir/user-home" PATH="$dir/fakebin:$PATH" TERM=xterm \
    FM_HOME="$TMP_ROOT/foreign-main-home" \
    /bin/sh -c "$(cat "$dir/fake/pane-exports")
printf '%s\n' \"\${FM_HOME-unset}\"") \
    || fail "replaying herdr pane pre-launch exports failed"
  assert_equals "$dir/home" "$pane_seen" \
    "the herdr pane pre-launch exports must override an inherited foreign FM_HOME"
  assert_grep "worktree=$dir/slot" "$dir/home/state/$id.meta" "meta did not record the leased copy"
  pass "a fresh herdr spawn leases the copy, exports FM_HOME into the pane, and moves the pane's top-level shell into it"
}

test_failed_lease_refuses_without_a_record() {
  local id=lease-refused dir out status
  dir=$(make_lease_case "$id")
  : > "$dir/fake/lease-fails"
  out=$(run_lease_spawn "$dir" "$id")
  status=$?
  [ "$status" -ne 0 ] || fail "spawn went on without a leased copy"$'\n'"$out"
  assert_contains "$out" "Treehouse lease acquisition failed" "the refusal did not name the failed lease"
  [ ! -e "$dir/home/state/$id.meta" ] || fail "refused spawn published task metadata"
  ! grep -qx 'get' "$dir/fake/treehouse-log" || fail "a refused lease fell back to the interactive form"
  pass "a failed lease refuses the spawn and falls back to nothing"
}

test_aborted_spawn_names_the_lease_it_keeps() {
  local id=lease-aborted dir out status
  dir=$(make_lease_case "$id")
  echo dirty >> "$dir/slot/README.md"
  out=$(run_lease_spawn "$dir" "$id")
  status=$?
  [ "$status" -ne 0 ] || fail "spawn launched into a dirty leased copy"$'\n'"$out"
  [ ! -e "$dir/home/state/$id.meta" ] || fail "refused spawn published task metadata"
  assert_contains "$out" "stays leased to $id" "an abort did not name the lease that outlives the pane"
  assert_contains "$out" "treehouse return --force $dir/slot" "an abort did not name the command that releases it"
  [ ! -e "$dir/fake/returned" ] || fail "an abort with the endpoint still open returned a slot the operator may want to inspect"
  pass "an aborted spawn keeps the lease and names the command that releases it"
}

test_rolled_back_spawn_after_launch_names_the_lease_it_keeps() {
  local id=lease-after-launch dir out status
  dir=$(make_lease_case "$id")
  : > "$dir/fake/launch-send-fails"
  out=$(run_lease_spawn "$dir" "$id")
  status=$?
  [ "$status" -ne 0 ] || fail "spawn succeeded although its launch was not delivered"$'\n'"$out"
  [ ! -e "$dir/home/state/$id.meta" ] || fail "the failed spawn kept its task record"
  assert_contains "$out" "stays leased to $id" "a rolled-back spawn after its launch left the lease unnamed"
  assert_contains "$out" "treehouse return --force $dir/slot" "a rolled-back spawn after its launch did not name the command that releases it"
  [ ! -e "$dir/fake/returned" ] || fail "an abort with the endpoint still open returned a slot the operator may want to inspect"
  pass "a spawn rolled back after its launch keeps the lease and names the command that releases it"
}

# abort_polytoken_spawn <id> <dirty|launch-fails> [session-lockable]: a
# polytoken spawn aborts, either before its launch into a dirty copy or after a
# launch that was not delivered into a clean copy, and asks Herdr to close its
# own pane. Herdr closes it only when the session's presentation lock can be
# taken, which needs the session's socket; without it the kill refuses and the
# pane stays.
abort_polytoken_spawn() {
  local id=$1 dir
  dir=$(make_lease_case "$id" polytoken)
  case "$2" in
    dirty) echo dirty >> "$dir/slot/README.md" ;;
    launch-fails) : > "$dir/fake/agent-never-live" ;;
  esac
  [ -z "${3:-}" ] || : > "$dir/fake/session-lockable"
  LEASE_OUT=$(run_lease_spawn "$dir" "$id" --model zai/glm-5.3-flash --effort low)
  LEASE_STATUS=$?
  LEASE_DIR=$dir
}

test_ambiguous_task_create_keeps_the_lease() {
  local id=lease-create-fails dir out status
  dir=$(make_lease_case "$id")
  : > "$dir/fake/tab-create-fails"
  out=$(run_lease_spawn "$dir" "$id")
  status=$?
  [ "$status" -ne 0 ] || fail "spawn succeeded although its task pane was not created"$'\n'"$out"
  [ ! -e "$dir/home/state/$id.meta" ] || fail "the failed spawn kept its task record"
  [ ! -e "$dir/fake/returned" ] || fail "an ambiguous task-create failure returned a lease whose pane may exist"
  assert_contains "$out" "because its endpoint may still be open" "the ambiguous create failure did not explain why the lease stayed"
  pass "an ambiguous task-create failure keeps the lease"
}

test_pre_create_refusal_returns_a_clean_lease() {
  local id=lease-pre-create-fails dir out status
  dir=$(make_lease_case "$id")
  : > "$dir/fake/old-protocol"
  out=$(run_lease_spawn "$dir" "$id")
  status=$?
  [ "$status" -ne 0 ] || fail "spawn succeeded with an unsupported herdr protocol"$'\n'"$out"
  [ ! -e "$dir/home/state/$id.meta" ] || fail "the failed spawn kept its task record"
  [ -e "$dir/fake/returned" ] || fail "a refusal before task creation kept the clean lease"$'\n'"$out"
  pass "a refusal before task creation returns a clean lease"
}

test_abort_returns_a_clean_lease_once_the_pane_is_gone() {
  local id=lease-pane-gone
  abort_polytoken_spawn "$id" launch-fails session-lockable
  [ "$LEASE_STATUS" -ne 0 ] || fail "spawn succeeded although its launch was not delivered"$'\n'"$LEASE_OUT"
  [ ! -e "$LEASE_DIR/home/state/$id.meta" ] || fail "the failed spawn kept its task record"
  assert_grep 'pane close' "$LEASE_DIR/fake/herdr-log" "the abort did not close its pane"$'\n'"$LEASE_OUT"
  [ -e "$LEASE_DIR/fake/returned" ] || fail "the abort kept a clean lease although its pane is gone"$'\n'"$LEASE_OUT"
  pass "an abort whose pane Herdr reports gone returns a clean lease"
}

test_abort_keeps_a_lease_with_a_worker_commit() {
  local id=lease-worker-commit head_after dir
  dir=$(make_lease_case "$id" polytoken)
  : > "$dir/fake/agent-never-live"
  : > "$dir/fake/worker-commits"
  : > "$dir/fake/session-lockable"
  LEASE_OUT=$(run_lease_spawn "$dir" "$id" --model zai/glm-5.3-flash --effort low)
  LEASE_STATUS=$?
  LEASE_DIR=$dir
  [ "$LEASE_STATUS" -ne 0 ] || fail "spawn succeeded although its launch was not delivered"$'\n'"$LEASE_OUT"
  [ ! -e "$LEASE_DIR/home/state/$id.meta" ] || fail "the failed spawn kept its task record"
  [ ! -e "$LEASE_DIR/fake/returned" ] || fail "the abort returned a copy holding a worker commit"
  assert_contains "$LEASE_OUT" "stays leased to $id" "an abort that kept a committed copy did not name the lease it keeps"
  head_after=$(git -C "$LEASE_DIR/slot" log -1 --format=%s 2>/dev/null || true)
  [ "$head_after" = worker ] || fail "the worker commit itself was lost or rewritten (head '$head_after')"
  pass "an abort whose copy holds a worker commit keeps the lease"
}

test_abort_keeps_a_lease_with_ignored_worker_output() {
  local id=lease-worker-ignored dir gitdir
  dir=$(make_lease_case "$id" polytoken)
  gitdir=$(git -C "$dir/slot" rev-parse --path-format=absolute --git-common-dir) || fail "could not locate the leased copy's common git dir"
  mkdir -p "$gitdir/info"
  printf '%s\n' worker.log >> "$gitdir/info/exclude"
  git -C "$dir/slot" check-ignore -q worker.log || fail "the test did not make worker.log ignored in the leased copy"
  : > "$dir/fake/agent-never-live"
  : > "$dir/fake/worker-ignored"
  : > "$dir/fake/session-lockable"
  LEASE_OUT=$(run_lease_spawn "$dir" "$id" --model zai/glm-5.3-flash --effort low)
  LEASE_STATUS=$?
  LEASE_DIR=$dir
  [ "$LEASE_STATUS" -ne 0 ] || fail "spawn succeeded although its launch was not delivered"$'\n'"$LEASE_OUT"
  [ ! -e "$LEASE_DIR/home/state/$id.meta" ] || fail "the failed spawn kept its task record"
  [ ! -e "$LEASE_DIR/fake/returned" ] || fail "the abort returned a copy holding ignored worker output"
  [ -f "$LEASE_DIR/slot/worker.log" ] || fail "the ignored worker output itself was lost"
  assert_contains "$LEASE_OUT" "stays leased to $id" "an abort that kept ignored worker output did not name the lease it keeps"
  pass "an abort whose copy holds ignored worker output keeps the lease"
}

test_abort_keeps_a_dirty_lease_once_the_pane_is_gone() {
  local id=lease-pane-gone-dirty
  abort_polytoken_spawn "$id" dirty session-lockable
  [ "$LEASE_STATUS" -ne 0 ] || fail "spawn launched into a dirty leased copy"$'\n'"$LEASE_OUT"
  assert_grep 'pane close' "$LEASE_DIR/fake/herdr-log" "the abort did not close its pane"$'\n'"$LEASE_OUT"
  [ ! -e "$LEASE_DIR/fake/returned" ] || fail "the abort returned a copy holding uncommitted work"
  assert_grep dirty "$LEASE_DIR/slot/README.md" "the abort discarded the copy's uncommitted work"
  assert_contains "$LEASE_OUT" "stays leased to $id" "an abort that kept a dirty copy did not name the lease it keeps"
  pass "an abort whose pane Herdr reports gone keeps a copy with uncommitted work leased"
}

test_abort_keeps_the_lease_while_the_pane_is_present() {
  local id=lease-close-refused
  abort_polytoken_spawn "$id" dirty
  [ "$LEASE_STATUS" -ne 0 ] || fail "spawn launched into a dirty leased copy"$'\n'"$LEASE_OUT"
  ! grep -q 'pane close' "$LEASE_DIR/fake/herdr-log" || fail "the kill closed the pane without its presentation lock"
  [ ! -e "$LEASE_DIR/fake/returned" ] || fail "the abort returned the lease while its pane is still present"
  assert_contains "$LEASE_OUT" "stays leased to $id" "an abort with its pane still present did not name the lease it keeps"
  pass "an abort whose pane is still present keeps the lease and names it"
}

test_opencode_launch_failure_keeps_a_lease_with_a_worker_commit() {
  local id=lease-opencode-commit dir head_after
  dir=$(make_lease_case "$id" opencode)
  : > "$dir/fake/agent-never-live"
  : > "$dir/fake/worker-commits"
  : > "$dir/fake/session-lockable"
  LEASE_OUT=$(run_lease_spawn "$dir" "$id")
  LEASE_STATUS=$?
  LEASE_DIR=$dir
  [ "$LEASE_STATUS" -ne 0 ] || fail "OpenCode unexpectedly became ready in the fake pane"$'\n'"$LEASE_OUT"
  [ ! -e "$LEASE_DIR/home/state/$id.meta" ] || fail "the failed OpenCode spawn kept its task record"
  assert_grep 'pane close' "$LEASE_DIR/fake/herdr-log" "the OpenCode launch failure did not close its pane"$'\n'"$LEASE_OUT"
  [ ! -e "$LEASE_DIR/fake/returned" ] || fail "the OpenCode launch failure returned a copy holding a worker commit"$'\n'"$LEASE_OUT"
  head_after=$(git -C "$LEASE_DIR/slot" log -1 --format=%s 2>/dev/null || true)
  [ "$head_after" = worker ] || fail "the worker commit itself was lost or rewritten (head '$head_after')"
  assert_contains "$LEASE_OUT" "stays leased to $id" "the OpenCode launch failure did not name the lease it keeps"
  pass "an OpenCode launch failure after delivery keeps a lease with a worker commit"
}

test_fresh_spawn_leases_and_moves_the_top_level_shell
test_failed_lease_refuses_without_a_record
test_aborted_spawn_names_the_lease_it_keeps
test_rolled_back_spawn_after_launch_names_the_lease_it_keeps
test_ambiguous_task_create_keeps_the_lease
test_pre_create_refusal_returns_a_clean_lease
test_abort_returns_a_clean_lease_once_the_pane_is_gone
test_abort_keeps_a_lease_with_a_worker_commit
test_abort_keeps_a_lease_with_ignored_worker_output
test_abort_keeps_a_dirty_lease_once_the_pane_is_gone
test_abort_keeps_the_lease_while_the_pane_is_present
test_opencode_launch_failure_keeps_a_lease_with_a_worker_commit

echo "# all fm-spawn-herdr-lease tests passed"
