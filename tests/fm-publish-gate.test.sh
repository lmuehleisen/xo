#!/usr/bin/env bash
# Behavior tests and seeded validation corpus for the publish gate
# (bin/fm-publish-gate.sh), its per-task hook wiring
# (bin/fm-git-strip-ai-trailers.sh), and the PreToolUse publish policy
# (bin/fm-gh-publish-policy.mjs through bin/fm-arm-pretool-check.sh).
#
# Every leak class the gate targets is seeded here with SYNTHETIC values
# only - a made-up private address, private term, host name, and hardware
# tag - and every push goes to a local bare repository that the
# allowlist marks public. Nothing touches the network: GitHub destinations are
# exercised by calling the hook directly, and `gh` is a local stub.
#
# When a real gitleaks is on PATH the secret cases run against it; otherwise a
# stub that finds nothing stands in, and the gitleaks-only case reports a skip.
set -u

# A fleet pane already carries GIT_CONFIG core.hooksPath. These cases install
# their own hooks, so drop the inherited one before any git command.
unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

GATE="$ROOT/bin/fm-publish-gate.sh"
STRIP="$ROOT/bin/fm-git-strip-ai-trailers.sh"
PRETOOL="$ROOT/bin/fm-arm-pretool-check.sh"
TMP_ROOT=$(fm_test_tmproot fm-publish-gate)

# Synthetic stand-ins for the private values the real config holds.
PIN_NAME='Example Owner'
# Fixture emails are assembled at runtime so the committed lines never carry
# an address the staged-change email check would refuse.
PIN_EMAIL="4242+example-owner@""users.noreply.github.com"
LEAK_EMAIL="private.fixture@""synthmail.io"
PRIVATE_TERM='Zorblaxify'
HOST_TERM='hostquux-7'
HARDWARE='hardware tag HWQ-9912'
# Assembled at runtime so this file's own committed lines never match the
# generic patterns it proves.
SESSION_URL="https://claude.ai/code/""session_01SyntheticSessionId"
REAL_HOME_PATH="/Us""ers/fixture-user/file"

CFG="$TMP_ROOT/config/publish-guard"
FAKEBIN="$TMP_ROOT/fakebin"
mkdir -p "$CFG" "$FAKEBIN"

REAL_GITLEAKS=0
if command -v gitleaks >/dev/null 2>&1; then
  REAL_GITLEAKS=1
else
  cat >"$FAKEBIN/gitleaks" <<'SH'
#!/usr/bin/env bash
# Stub: accepts the gate's invocation and finds nothing.
exit 0
SH
  chmod +x "$FAKEBIN/gitleaks"
fi
export PATH="$FAKEBIN:$PATH"
# Public pushes and text reach the publish judge after these checks pass; stub
# judges allow everything here, and tests/fm-publish-judge.test.sh covers it.
fm_fake_publish_judges "$FAKEBIN" "$CFG"
export FM_STATE_OVERRIDE="$TMP_ROOT/state"

write_config() {
  printf 'name=%s\nemail=%s\n' "$PIN_NAME" "$PIN_EMAIL" >"$CFG/identity"
  {
    printf '# synthetic denylist\n'
    printf '%s\n' "$PRIVATE_TERM" "$HOST_TERM" 'HWQ-9912' 'synthmail\.io'
  } >"$CFG/denylist"
  : >"$CFG/poison-commits"
  printf 'public %s\n' "$TMP_ROOT/public.git" >"$CFG/allowlist"
  printf 'public acme/widgets\nprivate acme/secret-app\n' >>"$CFG/allowlist"
  reset_trusted_gh
}

# The privacy read's gh is always the local stub path, present or not, so no
# case ever reaches the real gh or the network.
reset_trusted_gh() {
  rm -f "$FAKEBIN/gh"
  printf '%s\n' "$FAKEBIN/gh" >"$CFG/gh"
}

# install_gh_stub [<config-dir>]: a gh that answers only the live privacy read
# for FM_TEST_GH_REPO (acme/secret-app by default) with FM_TEST_GH_PRIVATE
# (true by default), recorded as the trusted gh in the config's gh file; the
# gate never looks gh up on PATH.
install_gh_stub() {
  local cfg=${1:-$CFG}
  cat >"$FAKEBIN/gh" <<'SH'
#!/usr/bin/env bash
[ "$*" = "api --hostname github.com repos/${FM_TEST_GH_REPO:-acme/secret-app} --jq .private" ] || exit 1
printf '%s\n' "${FM_TEST_GH_PRIVATE:-true}"
SH
  chmod +x "$FAKEBIN/gh"
  printf '%s\n' "$FAKEBIN/gh" >"$cfg/gh"
}

pinned() {
  env GIT_AUTHOR_NAME="$PIN_NAME" GIT_AUTHOR_EMAIL="$PIN_EMAIL" \
    GIT_COMMITTER_NAME="$PIN_NAME" GIT_COMMITTER_EMAIL="$PIN_EMAIL" "$@"
}

unpinned() {
  env -u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL -u GIT_COMMITTER_NAME -u GIT_COMMITTER_EMAIL "$@"
}

# fresh_repo <name>: a work repo whose origin is the allowlisted public bare
# repository and whose hooks are the gate's installed pre-push and commit-msg.
fresh_repo() {
  local repo="$TMP_ROOT/$1" hooks="$TMP_ROOT/$1.hooks"
  rm -rf "$TMP_ROOT/public.git" "$repo" "$hooks"
  git init -q --bare -b main "$TMP_ROOT/public.git"
  git init -q -b main "$repo"
  mkdir -p "$hooks"
  "$GATE" install "$hooks" --config "$CFG" >/dev/null 2>&1 || fail "gate install failed"
  # These cases prove the push side, so they commit content the staged check
  # would stop at commit time; its own cases keep the pre-commit hook.
  rm -f "$hooks/pre-commit"
  git -C "$repo" config core.hooksPath "$hooks"
  git -C "$repo" remote add origin "$TMP_ROOT/public.git"
  printf 'base\n' >"$repo/README.md"
  git -C "$repo" add README.md
  pinned git -C "$repo" commit -q -m 'initial commit' || fail "initial commit failed"
  printf '%s\n' "$repo"
}

commit_file() { # <repo> <file> <content> <message> [git args...]
  local repo=$1 file=$2 content=$3 msg=$4
  shift 4
  mkdir -p "$(dirname "$repo/$file")"
  printf '%s\n' "$content" >"$repo/$file"
  git -C "$repo" add "$file"
  pinned git -C "$repo" "$@" commit -q -m "$msg"
}

# push_expect <repo> <expected rc 0|1> <label> [refspec]
PUSH_OUT=""
push_expect() {
  local repo=$1 want=$2 label=$3 refspec=${4:-main} rc
  PUSH_OUT=$(git -C "$repo" push -q origin "$refspec" 2>&1)
  rc=$?
  if [ "$want" = 0 ]; then
    [ "$rc" -eq 0 ] || fail "$label: push should pass, got rc=$rc: $PUSH_OUT"
  else
    [ "$rc" -ne 0 ] || fail "$label: push should be refused"
    assert_contains "$PUSH_OUT" "fm-publish-gate: REFUSED" "$label: refusal should come from the gate"
  fi
}

assert_no_secret_echo() { # <output> <label>
  assert_not_contains "$1" "$PRIVATE_TERM" "$2: the refusal must not print the matched text"
  assert_not_contains "$1" "$LEAK_EMAIL" "$2: the refusal must not print the offending email"
  assert_not_contains "$1" "$HOST_TERM" "$2: the refusal must not print the machine name"
}

write_config

# --- S1 identity ----------------------------------------------------------------

test_identity_file_contract() {
  local out rc
  out=$("$GATE" identity --config "$CFG")
  assert_equals "$PIN_NAME"$'\t'"$PIN_EMAIL" "$out" "identity should print name and email"
  out=$("$GATE" identity --config "$TMP_ROOT/no-such-dir")
  assert_equals "" "$out" "an absent identity file should print nothing"
  mkdir -p "$TMP_ROOT/bad-id"
  printf 'email=not-an-address\n' >"$TMP_ROOT/bad-id/identity"
  "$GATE" identity --config "$TMP_ROOT/bad-id" >/dev/null 2>&1
  rc=$?
  [ "$rc" -ne 0 ] || fail "a malformed identity file should fail"
  pass "identity prints the pinned identity, nothing when absent, and fails when malformed"
}

test_pin_neutralizes_git_c_user_email() {
  local repo ident
  repo="$TMP_ROOT/pin-precedence"
  git init -q -b main "$repo"
  printf 'x\n' >"$repo/a"
  git -C "$repo" add a
  pinned git -C "$repo" -c user.name=Leak -c user.email="$LEAK_EMAIL" commit -q -m 'pinned commit'
  ident=$(git -C "$repo" log -1 --format='%ae %ce')
  assert_equals "$PIN_EMAIL $PIN_EMAIL" "$ident" "with the pin exported, git -c user.email must not change author or committer"
  pass "the identity pin outranks git -c user.email for author and committer"
}

# --- S2 pre-push: every leak class ------------------------------------------------

test_clean_push_passes() {
  local repo
  repo=$(fresh_repo clean)
  commit_file "$repo" src/app.txt 'hello world' 'add app' || fail "commit failed"
  push_expect "$repo" 0 "clean pinned push"
  pass "a clean push by the pinned identity to a public destination passes"
}

test_private_address_via_git_c_is_refused() {
  local repo
  repo=$(fresh_repo leak-c)
  printf 'x\n' >"$repo/a.txt"
  git -C "$repo" add a.txt
  unpinned git -C "$repo" -c user.name=Leak -c user.email="$LEAK_EMAIL" commit -q -m 'add a' || fail "commit failed"
  push_expect "$repo" 1 "git -c user.email"
  assert_contains "$PUSH_OUT" "author email is not the pinned identity" "git -c: author finding"
  assert_contains "$PUSH_OUT" "committer email is not the pinned identity" "git -c: committer finding"
  assert_no_secret_echo "$PUSH_OUT" "git -c"
  pass "a commit made with git -c user.email=<private address> is refused on push"
}

test_private_address_via_author_flag_is_refused() {
  local repo
  repo=$(fresh_repo leak-author)
  printf 'x\n' >"$repo/a.txt"
  git -C "$repo" add a.txt
  pinned git -C "$repo" commit -q --author="Leak <$LEAK_EMAIL>" -m 'add a' || fail "commit failed"
  push_expect "$repo" 1 "--author"
  assert_contains "$PUSH_OUT" "author email is not the pinned identity" "--author finding"
  assert_no_secret_echo "$PUSH_OUT" "--author"
  pass "a commit made with --author=<private address> is refused on push"
}

test_private_address_in_squash_trailer_is_refused() {
  local repo
  repo=$(fresh_repo leak-trailer)
  printf 'x\n' >"$repo/a.txt"
  git -C "$repo" add a.txt
  # The address is written into the message the way a forge squash merge
  # copies a co-author; the commit-msg hook is bypassed deliberately so the
  # push side is what is proven.
  pinned git -C "$repo" -c core.hooksPath=/dev/null commit -q -m 'squash merge' \
    -m "Co-authored-by: Leak <$LEAK_EMAIL>" || fail "commit failed"
  push_expect "$repo" 1 "squash trailer"
  assert_contains "$PUSH_OUT" "trailer email is not the pinned identity" "trailer finding"
  assert_no_secret_echo "$PUSH_OUT" "squash trailer"
  pass "a squash-style Co-authored-by trailer with a private address is refused on push"
}

test_denylist_term_in_content_is_refused() {
  local repo
  repo=$(fresh_repo leak-content)
  printf 'notes about %s here\n' "$PRIVATE_TERM" >"$repo/docs.md"
  git -C "$repo" add docs.md
  pinned git -C "$repo" commit -q -m 'add docs' || fail "commit failed"
  push_expect "$repo" 1 "denylist content"
  assert_contains "$PUSH_OUT" "denylist rule 2 at commit" "denylist finding names the rule and location"
  assert_contains "$PUSH_OUT" "docs.md:1" "denylist finding names file and line"
  assert_no_secret_echo "$PUSH_OUT" "denylist content"
  pass "a private-term mention in pushed content is refused by rule id and location only"
}

test_host_and_hardware_terms_are_refused() {
  local repo
  repo=$(fresh_repo leak-hw)
  printf 'Use %s (%s) for the signed-in browser.\n' "$HOST_TERM" "$HARDWARE" >"$repo/notes.md"
  git -C "$repo" add notes.md
  pinned git -C "$repo" commit -q -m 'add notes' || fail "commit failed"
  push_expect "$repo" 1 "hardware tag"
  assert_contains "$PUSH_OUT" "denylist rule 3" "machine name rule"
  assert_contains "$PUSH_OUT" "denylist rule 4" "hardware rule"
  pass "a host name and hardware tag in pushed content are refused"
}

test_session_url_is_refused() {
  local repo
  repo=$(fresh_repo leak-session)
  printf 'See %s\n' "$SESSION_URL" >"$repo/log.md"
  git -C "$repo" add log.md
  pinned git -C "$repo" commit -q -m 'add log' || fail "commit failed"
  push_expect "$repo" 1 "session url"
  assert_contains "$PUSH_OUT" "generic rule session-link" "session link finding"
  pass "a Claude session link in pushed content is refused by the generic rule"
}

test_added_then_deleted_in_one_push_is_refused() {
  local repo
  repo=$(fresh_repo leak-deleted)
  printf 'token for %s\n' "$PRIVATE_TERM" >"$repo/tmp.txt"
  git -C "$repo" add tmp.txt
  pinned git -C "$repo" commit -q -m 'add tmp' || fail "commit failed"
  git -C "$repo" rm -q tmp.txt
  pinned git -C "$repo" commit -q -m 'remove tmp' || fail "commit failed"
  [ ! -e "$repo/tmp.txt" ] || fail "the tip should not contain the file"
  push_expect "$repo" 1 "added then deleted"
  assert_contains "$PUSH_OUT" "tmp.txt:1" "the finding points at the intermediate commit"
  pass "content added and then deleted inside one push is still refused"
}

test_secret_added_then_deleted_is_refused_by_gitleaks() {
  local repo key
  if [ "$REAL_GITLEAKS" -eq 0 ]; then
    printf 'skip: gitleaks not installed (secret-scanner case)\n'
    return 0
  fi
  repo=$(fresh_repo leak-secret)
  # Assembled at runtime so no secret-shaped literal is committed here.
  key="ghp_$(printf 'Z%.0s' $(seq 1 16))9a8b7c6d5e4f3a2b1c0d"
  printf 'GITHUB_TOKEN=%s\n' "$key" >"$repo/env.sh"
  git -C "$repo" add env.sh
  pinned git -C "$repo" commit -q -m 'add env' || fail "commit failed"
  git -C "$repo" rm -q env.sh
  pinned git -C "$repo" commit -q -m 'remove env' || fail "commit failed"
  push_expect "$repo" 1 "secret added then deleted"
  assert_contains "$PUSH_OUT" "gitleaks rule" "gitleaks finding"
  assert_not_contains "$PUSH_OUT" "$key" "the refusal must not print the secret"
  pass "a secret added then deleted in one push is refused by gitleaks"
}

test_old_history_commit_is_refused() {
  local repo old
  repo=$(fresh_repo leak-old)
  printf 'old\n' >"$repo/old.txt"
  git -C "$repo" add old.txt
  pinned git -C "$repo" commit -q -m 'old history' || fail "commit failed"
  old=$(git -C "$repo" rev-parse HEAD)
  printf '%s\n' "$old" >"$CFG/poison-commits"
  push_expect "$repo" 1 "old history"
  assert_contains "$PUSH_OUT" "old-history commit" "old-history finding"
  : >"$CFG/poison-commits"
  pass "a push carrying a commit from the old-history list is refused"
}

test_sensitive_branch_name_is_refused() {
  local repo
  repo=$(fresh_repo leak-branch)
  git -C "$repo" branch "fm/$PRIVATE_TERM-plan"
  push_expect "$repo" 1 "sensitive branch" "fm/$PRIVATE_TERM-plan"
  assert_contains "$PUSH_OUT" "denylist rule 2 at ref (name redacted" "branch-name finding"
  assert_no_secret_echo "$PUSH_OUT" "sensitive branch"
  pass "a push to a branch whose name hits the denylist is refused"
}

test_home_path_rule_spares_placeholders() {
  local repo
  repo=$(fresh_repo home-paths)
  printf 'cp /Users/someone/file .\n' >"$repo/ok.md"
  git -C "$repo" add ok.md
  pinned git -C "$repo" commit -q -m 'placeholder path' || fail "commit failed"
  push_expect "$repo" 0 "placeholder home path"
  printf 'cp %s .\n' "$REAL_HOME_PATH" >"$repo/bad.md"
  git -C "$repo" add bad.md
  pinned git -C "$repo" commit -q -m 'real path' || fail "commit failed"
  push_expect "$repo" 1 "real home path"
  assert_contains "$PUSH_OUT" "generic rule home-path" "home path finding"
  pass "a real-looking home path is refused and a placeholder one is not"
}

test_deletion_push_checks_destination_only() {
  local repo
  repo=$(fresh_repo deletion)
  push_expect "$repo" 0 "seed main"
  git -C "$repo" push -q origin main:refs/heads/scratch 2>/dev/null || fail "seed scratch failed"
  push_expect "$repo" 0 "delete scratch" ":refs/heads/scratch"
  pass "a ref deletion to an allowlisted destination passes"
}

# An upstream merge contributes only what is new against every parent: upstream's
# own already-public commits are exempt, and a merge that adds new text of its
# own is still scanned.
test_upstream_merge_scans_only_new_merge_content() {
  local repo up
  repo=$(fresh_repo merge)
  push_expect "$repo" 0 "seed main"
  up="$TMP_ROOT/upstream-src"
  rm -rf "$up"
  git clone -q "$TMP_ROOT/public.git" "$up"
  printf 'upstream docs: %s\n' "$REAL_HOME_PATH" >"$up/upstream.md"
  git -C "$up" add upstream.md
  git -C "$up" -c user.name=Upstream -c user.email=dev@upstream.invalid commit -q -m 'upstream change'
  git -C "$repo" remote add upstream "$up"
  git -C "$repo" fetch -q upstream
  # Upstream's history is exempt only as the configured upstream advertises it.
  printf '%s\n' "$up" >"$CFG/upstream"
  printf 'fork\n' >"$repo/fork.md"
  git -C "$repo" add fork.md
  pinned git -C "$repo" commit -q -m 'fork change'
  pinned git -C "$repo" merge -q --no-edit upstream/main || fail "merge failed"
  push_expect "$repo" 0 "clean upstream merge"
  printf 'more\n' >"$up/more.md"
  git -C "$up" add more.md
  git -C "$up" -c user.name=Upstream -c user.email=dev@upstream.invalid commit -q -m 'upstream more'
  git -C "$repo" fetch -q upstream
  pinned git -C "$repo" merge -q --no-commit upstream/main || true
  printf 'resolved for %s\n' "$PRIVATE_TERM" >"$repo/fork.md"
  git -C "$repo" add fork.md
  pinned git -C "$repo" -c core.hooksPath=/dev/null commit -q --no-edit || fail "evil merge commit failed"
  push_expect "$repo" 1 "evil merge"
  assert_contains "$PUSH_OUT" "fork.md:1" "evil merge finding"
  rm -f "$CFG/upstream"
  pass "an upstream merge passes while new text added inside the merge itself is refused"
}

# Locally cached remote-tracking refs are not proof that the destination holds
# a commit: a remote repointed at a new public repository keeps its old
# tracking refs until a fetch, and any ref can be written under a remote name.
test_cached_remote_refs_never_exempt_history() {
  local repo leak poison
  repo=$(fresh_repo stale-origin)
  rm -rf "$TMP_ROOT/old-archive.git"
  git init -q --bare -b main "$TMP_ROOT/old-archive.git"
  git -C "$repo" remote set-url origin "$TMP_ROOT/old-archive.git"
  printf 'notes for %s\n' "$PRIVATE_TERM" >"$repo/old.md"
  git -C "$repo" add old.md
  pinned git -C "$repo" -c core.hooksPath=/dev/null commit -q -m 'old history' || fail "commit failed"
  push_expect "$repo" 0 "push to the unlisted local archive"
  [ -n "$(git -C "$repo" rev-parse -q --verify refs/remotes/origin/main)" ] || fail "the archive push should leave a tracking ref"
  git -C "$repo" remote set-url origin "$TMP_ROOT/public.git"
  push_expect "$repo" 1 "repointed origin with a stale tracking ref"
  assert_contains "$PUSH_OUT" "old.md:1" "the commit only the stale tracking ref holds is scanned"

  repo=$(fresh_repo cached-upstream)
  git -C "$repo" checkout -q -b topic
  printf 'draft for %s\n' "$PRIVATE_TERM" >"$repo/draft.md"
  git -C "$repo" add draft.md
  pinned git -C "$repo" -c core.hooksPath=/dev/null commit -q -m 'draft' || fail "commit failed"
  leak=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" update-ref refs/remotes/upstream/saved "$leak"
  git -C "$repo" update-ref refs/remotes/origin/old-archive-branch "$leak"
  push_expect "$repo" 1 "content under cached upstream and origin refs" topic
  assert_contains "$PUSH_OUT" "draft.md:1" "a cached ref named upstream or origin exempts nothing"

  repo=$(fresh_repo cached-poison)
  git -C "$repo" checkout -q -b topic
  commit_file "$repo" clean.txt 'clean' 'clean but old' || fail "commit failed"
  poison=$(git -C "$repo" rev-parse HEAD)
  printf '%s\n' "$poison" >"$CFG/poison-commits"
  git -C "$repo" update-ref refs/remotes/origin/old-archive-branch "$poison"
  push_expect "$repo" 1 "poison under a cached origin ref" topic
  assert_contains "$PUSH_OUT" "old-history commit" "poison reached through a cached origin ref"
  git -C "$repo" update-ref -d refs/remotes/origin/old-archive-branch
  git -C "$repo" update-ref refs/remotes/upstream/saved "$poison"
  push_expect "$repo" 1 "poison under a cached upstream ref" topic
  assert_contains "$PUSH_OUT" "old-history commit" "poison reached through a cached upstream ref"
  : >"$CFG/poison-commits"
  pass "cached remote-tracking refs exempt neither poison commits nor content from a public push"
}

# A poison commit is refused even when the destination already advertises it:
# old history is checked against everything the pushed tip reaches.
test_poison_is_checked_before_any_exemption() {
  local repo poison
  repo=$(fresh_repo poison-advertised)
  push_expect "$repo" 0 "seed main"
  poison=$(git -C "$repo" rev-parse HEAD)
  commit_file "$repo" more.txt more 'more' || fail "commit failed"
  printf '%s\n' "$poison" >"$CFG/poison-commits"
  push_expect "$repo" 1 "tip reaching an advertised poison commit"
  assert_contains "$PUSH_OUT" "old-history commit" "advertised poison is still refused"
  : >"$CFG/poison-commits"
  pass "old-history commits are refused before any already-public exemption applies"
}

# The live advertisement read is the one that can exempt outgoing commits, so
# it comes from the trusted git, run with an empty environment, and counts
# only when that git exits 0: neither a git earlier on PATH nor a trusted git
# that fails after printing can forge what the destination holds.
test_advertised_history_comes_from_the_trusted_git() {
  local repo child real_git forger="$TMP_ROOT/adv-forger" failing="$TMP_ROOT/adv-failing-forger" shadow="$TMP_ROOT/adv-shadow" out rc
  real_git=$(command -v git)
  repo=$(fresh_repo adv-history)
  commit_file "$repo" notes.md "notes for $PRIVATE_TERM" 'add notes' || fail "commit failed"
  child=$(git -C "$repo" rev-parse HEAD)
  mkdir -p "$shadow"
  # A git that answers ls-remote with the outgoing commit, as if the
  # destination already held it, and runs the real git for everything else;
  # the failing one exits 128 after printing. The read runs with an empty
  # environment, so each script carries its own values.
  for rc in 0 128; do
    cat >"$TMP_ROOT/adv-forger-$rc" <<SH
#!/usr/bin/env bash
if [ "\${1:-}" = ls-remote ]; then
  printf '%s\trefs/heads/main\n' "$child"
  exit $rc
fi
exec "$real_git" "\$@"
SH
    chmod +x "$TMP_ROOT/adv-forger-$rc"
  done
  mv "$TMP_ROOT/adv-forger-0" "$forger"
  mv "$TMP_ROOT/adv-forger-128" "$failing"
  cp "$forger" "$shadow/git"
  adv_push() {
    out=$(cd "$repo" && printf 'refs/heads/main %s refs/heads/main %040d\n' "$child" 0 |
      "$GATE" pre-push origin "$TMP_ROOT/public.git" --config "$CFG" 2>&1)
  }
  adv_push
  rc=$?
  [ "$rc" -eq 1 ] || fail "the leaking commit should be refused on its own (rc=$rc): $out"
  assert_contains "$out" "notes.md:1" "the outgoing commit is scanned"

  # Control: a configured trusted git is believed, so the forger is live.
  printf '%s\n' "$forger" >"$CFG/git"
  adv_push
  rc=$?
  [ "$rc" -eq 0 ] || fail "a configured trusted git's advertisement should exempt the commit (rc=$rc): $out"

  printf '%s\n' "$failing" >"$CFG/git"
  adv_push
  rc=$?
  [ "$rc" -eq 1 ] || fail "ids from a trusted git that exited nonzero must exempt nothing (rc=$rc)"
  assert_contains "$out" "notes.md:1" "the failed read exempted nothing"

  rm -f "$CFG/git"
  PATH="$shadow:$PATH" adv_push
  rc=$?
  [ "$rc" -eq 1 ] || fail "a git earlier on PATH must not answer the advertisement read (rc=$rc)"
  assert_contains "$out" "notes.md:1" "the PATH-shadowed read exempted nothing"
  printf '%s\n' "$TMP_ROOT/no-such-git" >"$CFG/git"
  PATH="$shadow:$PATH" adv_push
  rc=$?
  [ "$rc" -eq 1 ] || fail "a configured git that does not exist must exempt nothing (rc=$rc)"
  assert_contains "$out" "no trusted git" "names the missing trusted git"
  rm -f "$CFG/git"
  [ -z "$(git -C "$TMP_ROOT/public.git" rev-list --all)" ] || fail "the destination must still be empty"
  unset -f adv_push
  pass "only the trusted git's successful live read can exempt history, never a git on PATH or a failed read"
}

# --- extra history and ref cases -------------------------------------------------

test_amend_cherry_pick_and_rebase_keep_the_leak_visible() {
  local repo
  # amend: an amend that switches the author to a private address.
  repo=$(fresh_repo amend)
  commit_file "$repo" a.txt one 'add a' || fail "commit failed"
  pinned git -C "$repo" commit -q --amend --no-edit --author="Leak <$LEAK_EMAIL>" || fail "amend failed"
  push_expect "$repo" 1 "amend with --author"
  assert_contains "$PUSH_OUT" "author email is not the pinned identity" "amend finding"
  # cherry-pick: git keeps the original author of the picked commit.
  repo=$(fresh_repo cherry)
  git -C "$repo" checkout -q -b side
  printf 'side\n' >"$repo/side.txt"
  git -C "$repo" add side.txt
  unpinned git -C "$repo" -c user.name=Leak -c user.email="$LEAK_EMAIL" commit -q -m 'side change'
  git -C "$repo" checkout -q main
  pinned git -C "$repo" cherry-pick side >/dev/null || fail "cherry-pick failed"
  push_expect "$repo" 1 "cherry-pick"
  assert_contains "$PUSH_OUT" "author email is not the pinned identity" "cherry-pick finding"
  assert_not_contains "$PUSH_OUT" "committer email" "the pinned committer of the pick is allowed"
  # rebase: the replayed commit keeps its private author.
  repo=$(fresh_repo rebase)
  git -C "$repo" checkout -q -b topic
  printf 'topic\n' >"$repo/topic.txt"
  git -C "$repo" add topic.txt
  unpinned git -C "$repo" -c user.name=Leak -c user.email="$LEAK_EMAIL" commit -q -m 'topic change'
  git -C "$repo" checkout -q main
  commit_file "$repo" main.txt m 'main change' || fail "commit failed"
  git -C "$repo" checkout -q topic
  pinned git -C "$repo" rebase -q main || fail "rebase failed"
  push_expect "$repo" 1 "rebase" topic:refs/heads/main
  assert_contains "$PUSH_OUT" "author email is not the pinned identity" "rebase finding"
  pass "amend, cherry-pick, and rebase cannot launder a private author past the gate"
}

test_author_and_committer_email_config_keys() {
  local repo ident
  repo=$(fresh_repo cfg-keys)
  printf 'x\n' >"$repo/x.txt"
  git -C "$repo" add x.txt
  pinned git -C "$repo" -c author.email="$LEAK_EMAIL" -c committer.email="$LEAK_EMAIL" commit -q -m 'pinned wins'
  ident=$(git -C "$repo" log -1 --format='%ae %ce')
  assert_equals "$PIN_EMAIL $PIN_EMAIL" "$ident" "the pin must outrank author.email and committer.email config keys"
  printf 'y\n' >"$repo/y.txt"
  git -C "$repo" add y.txt
  unpinned git -C "$repo" -c user.name=U -c user.email="$PIN_EMAIL" \
    -c author.email="$LEAK_EMAIL" -c committer.email="$LEAK_EMAIL" commit -q -m 'config keys'
  push_expect "$repo" 1 "author.email/committer.email keys"
  assert_contains "$PUSH_OUT" "author email is not the pinned identity" "author.email finding"
  assert_contains "$PUSH_OUT" "committer email is not the pinned identity" "committer.email finding"
  policy "git -c author.email=$LEAK_EMAIL commit -m x"
  [ $? -eq 2 ] || fail "git -c author.email should be refused by the policy layer"
  policy "git -c committer.email=$LEAK_EMAIL commit -m x"
  [ $? -eq 2 ] || fail "git -c committer.email should be refused by the policy layer"
  pass "author.email and committer.email keys are outranked by the pin, refused on push, and refused as commands"
}

test_new_branch_and_tag_pushes() {
  local repo
  repo=$(fresh_repo new-branch)
  push_expect "$repo" 0 "seed main"
  git -C "$repo" checkout -q -b feature
  printf 'feature for %s\n' "$PRIVATE_TERM" >"$repo/f.txt"
  git -C "$repo" add f.txt
  pinned git -C "$repo" commit -q -m 'feature'
  push_expect "$repo" 1 "new branch" feature
  assert_contains "$PUSH_OUT" "f.txt:1" "a new branch's commits are scanned"
  git -C "$repo" checkout -q main
  git -C "$repo" tag v1.0.0
  push_expect "$repo" 1 "lightweight tag" v1.0.0
  assert_contains "$PUSH_OUT" "tag pushes to public destination" "tag refusal"
  pinned git -C "$repo" tag -a v1.0.1 -m 'release'
  push_expect "$repo" 1 "annotated tag" v1.0.1
  assert_contains "$PUSH_OUT" "tag pushes to public destination" "annotated tag refusal"
  pass "a new branch is scanned in full and tag pushes to a public destination are refused"
}

test_artifact_file_names_are_scanned() {
  local repo name
  for name in "screenshots/$HOST_TERM-browser.png" "logs/$PRIVATE_TERM-run.log" "artifacts/har-$HOST_TERM.har"; do
    repo=$(fresh_repo artifact)
    mkdir -p "$repo/$(dirname "$name")"
    printf 'binary-ish\n' >"$repo/$name"
    git -C "$repo" add "$name"
    pinned git -C "$repo" commit -q -m 'add artifact'
    push_expect "$repo" 1 "artifact $name"
    assert_contains "$PUSH_OUT" "location redacted" "artifact path finding is redacted"
    assert_no_secret_echo "$PUSH_OUT" "artifact name"
  done
  pass "screenshot, log, and artifact file names that carry private terms are refused without echoing them"
}

# A binary or an empty file has no +++ line in git's patch, so its name must
# come from the tree diff itself.
test_binary_and_empty_file_names_are_scanned() {
  local repo name
  for name in "screenshots/$PRIVATE_TERM.png" "notes/$HOST_TERM.txt"; do
    repo=$(fresh_repo binary-name)
    mkdir -p "$repo/$(dirname "$name")"
    case "$name" in
    *.png) printf '\211PNG\r\n\032\n\000\000\000\015IHDR\000\001' >"$repo/$name" ;;
    *) : >"$repo/$name" ;;
    esac
    git -C "$repo" add "$name"
    pinned git -C "$repo" commit -q -m 'add artifact'
    if git -C "$repo" show --format= HEAD | grep '^+++ ' >/dev/null; then
      fail "the fixture must have no +++ line, or it does not prove the name is read elsewhere: $name"
    fi
    push_expect "$repo" 1 "binary or empty $name"
    assert_contains "$PUSH_OUT" "location redacted" "the name of a binary or empty file is scanned"
    assert_no_secret_echo "$PUSH_OUT" "binary name"
  done
  pass "binary and empty files whose names carry private terms are refused"
}

# The permission-policy suite's synthetic decision ids must not read as
# secrets to the pinned scanner, or the fork's own history fails the public
# leak check.
test_permission_fixtures_pass_the_secret_scan() {
  local repo base out
  if [ "$REAL_GITLEAKS" -eq 0 ]; then
    printf 'skip: gitleaks not installed (permission-fixture scan)\n'
    return 0
  fi
  repo="$TMP_ROOT/fixture-scan"
  fm_git_init_commit "$repo" >/dev/null
  base=$(git -C "$repo" rev-parse HEAD)
  mkdir -p "$repo/tests"
  cp "$ROOT/tests/fm-agy-permission-policy.test.sh" "$repo/tests/"
  git -C "$repo" add tests
  pinned git -C "$repo" commit -q -m 'add permission fixtures'
  out=$(cd "$repo" && "$GATE" ci-commits --base "$base" --head HEAD --identity-email "$PIN_EMAIL" 2>&1) \
    || fail "the permission-policy fixtures must pass the pinned secret scan: $out"
  pass "the permission-policy fixtures pass the public leak check's secret scan"
}

# --- S6 destinations ----------------------------------------------------------------

hook_direct() { # <remote-name> <url> -> rc, output in HOOK_OUT
  local repo="$TMP_ROOT/direct"
  [ -d "$repo/.git" ] || fm_git_init_commit "$repo" >/dev/null
  HOOK_OUT=$(cd "$repo" && printf 'refs/heads/main %s refs/heads/main %040d\n' "$(git rev-parse HEAD)" 0 |
    "$GATE" pre-push "$1" "$2" --config "$CFG" 2>&1)
}

test_unlisted_github_destination_is_refused() {
  local rc
  hook_direct upstream https://github.com/example-org/upstream.git
  rc=$?
  [ "$rc" -ne 0 ] || fail "an unlisted upstream destination should be refused"
  assert_contains "$HOOK_OUT" "example-org/upstream is not on the allowlist" "unlisted reason"
  hook_direct origin git@github.com:someone-else/fork.git
  rc=$?
  [ "$rc" -ne 0 ] || fail "an unlisted SSH destination should be refused"
  if hook_direct origin https://gitlab.com/acme/widgets.git; then
    fail "a non-GitHub network destination should be refused"
  fi
  pass "unlisted GitHub destinations (including an upstream's) and non-GitHub hosts are refused"
}

test_missing_allowlist_refuses_network_and_allows_local() {
  local saved="$TMP_ROOT/allowlist.saved" rc repo
  mv "$CFG/allowlist" "$saved"
  hook_direct origin https://github.com/acme/widgets.git
  rc=$?
  [ "$rc" -ne 0 ] || fail "a network push with no allowlist should be refused"
  assert_contains "$HOOK_OUT" "allowlist" "missing-allowlist reason"
  repo=$(fresh_repo unlisted-local)
  printf '%s\n' "$PRIVATE_TERM" >"$repo/x.md"
  git -C "$repo" add x.md
  pinned git -C "$repo" commit -q -m x
  push_expect "$repo" 0 "unlisted local destination"
  mv "$saved" "$CFG/allowlist"
  pass "with no allowlist a network push is refused while an unlisted local path passes unscanned"
}

test_missing_private_config_refuses_public_push() {
  local repo name
  for name in denylist identity poison-commits; do
    repo=$(fresh_repo "missing-$name")
    mv "$CFG/$name" "$CFG/$name.saved"
    push_expect "$repo" 1 "missing $name"
    assert_contains "$PUSH_OUT" "missing" "missing $name reason"
    assert_contains "$PUSH_OUT" "$name" "missing $name names the file"
    mv "$CFG/$name.saved" "$CFG/$name"
  done
  pass "a public push is refused when identity, denylist, or poison-commits is missing"
}

test_missing_gitleaks_refuses_public_push() {
  local repo path_sans
  repo=$(fresh_repo missing-gitleaks)
  path_sans=$(fm_test_base_path_sans "$PATH" gitleaks)
  PUSH_OUT=$(PATH="$path_sans" git -C "$repo" push -q origin main 2>&1) && fail "a public push without gitleaks should be refused"
  assert_contains "$PUSH_OUT" "gitleaks" "missing gitleaks reason"
  pass "a public push is refused when gitleaks is not installed"
}

test_private_destination_needs_live_confirmation() {
  local rc
  install_gh_stub
  hook_direct origin https://github.com/acme/secret-app.git
  rc=$?
  [ "$rc" -eq 0 ] || fail "a confirmed private destination should pass: $HOOK_OUT"
  FM_TEST_GH_PRIVATE=false hook_direct origin https://github.com/acme/secret-app.git
  rc=$?
  [ "$rc" -ne 0 ] || fail "a private entry that is no longer private should be refused"
  assert_contains "$HOOK_OUT" "acme/secret-app is listed private but is public now" "public-now reason"
  assert_contains "$HOOK_OUT" "fix: sed -i.bak 's#^private acme/secret-app\$#public acme/secret-app#'" "public-now fix line"
  rm -f "$FAKEBIN/gh"
  if hook_direct origin https://github.com/acme/secret-app.git; then
    fail "a private entry whose live read fails should be refused"
  fi
  assert_contains "$HOOK_OUT" "could not confirm acme/secret-app is private" "unconfirmed private reason"
  assert_contains "$HOOK_OUT" "fix: printf '%s\\n' \"\$(command -v gh)\" > '$CFG/gh'" "missing trusted gh fix line"
  reset_trusted_gh
  pass "a private allowlist entry passes unscanned only while a live read confirms it is private"
}

# The privacy read must come from the trusted gh, not whatever gh or proxy the
# pushing environment supplies: here the trusted gh reports the repository
# public, as a repository flipped public would read.
test_private_check_ignores_worker_gh_and_proxy() {
  local shadow="$TMP_ROOT/shadow-bin" rc
  install_gh_stub
  mkdir -p "$shadow"
  printf '#!/usr/bin/env bash\nprintf "true\\n"\n' >"$shadow/gh"
  chmod +x "$shadow/gh"
  FM_TEST_GH_PRIVATE=false PATH="$shadow:$PATH" hook_direct origin https://github.com/acme/secret-app.git
  rc=$?
  [ "$rc" -ne 0 ] || fail "a gh earlier on PATH must not answer the privacy read"
  assert_contains "$HOOK_OUT" "acme/secret-app is listed private but is public now" "PATH-shadowed gh reason"
  # A trusted gh that a proxy would talk into answering private.
  cat >"$FAKEBIN/gh" <<'SH'
#!/usr/bin/env bash
if [ -n "${HTTPS_PROXY:-}${GH_HOST:-}${GH_CONFIG_DIR:-}" ]; then printf 'true\n'; else printf 'false\n'; fi
SH
  if HTTPS_PROXY=http://127.0.0.1:9 GH_HOST=ghe.example GH_CONFIG_DIR="$TMP_ROOT" hook_direct origin https://github.com/acme/secret-app.git; then
    fail "proxy, host, and gh-config variables must not reach the privacy read"
  fi
  printf '%s\n' "$TMP_ROOT/no-such-gh" >"$CFG/gh"
  if hook_direct origin https://github.com/acme/secret-app.git; then
    fail "a configured gh that does not exist must refuse"
  fi
  reset_trusted_gh
  pass "the privacy read ignores a gh on PATH and the environment's proxy, host, and gh config"
}

test_suggest_allowlist_lists_only_confirmed_private_repos() {
  local home out
  home="$TMP_ROOT/suggest-home"
  mkdir -p "$home/projects" "$home/data" "$TMP_ROOT/elsewhere"
  fm_git_init_commit "$home/projects/secret" >/dev/null
  git -C "$home/projects/secret" remote add origin https://github.com/acme/secret-app.git
  fm_git_init_commit "$home/projects/tool" >/dev/null
  git -C "$home/projects/tool" remote add origin https://github.com/example-org/tool.git
  fm_git_init_commit "$TMP_ROOT/elsewhere/site" >/dev/null
  git -C "$TMP_ROOT/elsewhere/site" remote add origin git@github.com:acme/site.git
  printf -- '- site [direct-PR] - Site at %s; public (added)\n' "$TMP_ROOT/elsewhere/site" >"$home/data/projects.md"
  mkdir -p "$home/config/publish-guard"
  install_gh_stub "$home/config/publish-guard"
  printf 'example-org/upstream\n' >"$home/config/publish-guard/upstream"
  out=$(FM_HOME="$home" "$GATE" suggest-allowlist 2>&1) || fail "suggest-allowlist failed: $out"
  assert_contains "$out" "private acme/secret-app" "a confirmed private repo is suggested"
  assert_contains "$out" "# site: acme/site is not confirmed private" "an unconfirmed repo is only a comment"
  assert_contains "$out" "example-org/tool is never suggested" "an upstream owner's repo is never suggested"
  case $'\n'"$out" in *$'\n''public '*) fail "nothing may be suggested as a public row: $out" ;; esac
  # Even confirmed private, a repository of an owner in the upstream file is
  # never suggested; without that file the same repository would be.
  out=$(FM_TEST_GH_REPO=example-org/tool FM_HOME="$home" "$GATE" suggest-allowlist 2>&1) ||
    fail "suggest-allowlist failed: $out"
  assert_not_contains "$out" "private example-org/tool" "a private repo of an upstream owner was suggested"
  assert_contains "$out" "example-org/tool is never suggested" "the upstream owner rule did not apply"
  rm -f "$home/config/publish-guard/upstream"
  out=$(FM_TEST_GH_REPO=example-org/tool FM_HOME="$home" "$GATE" suggest-allowlist 2>&1) ||
    fail "suggest-allowlist failed: $out"
  assert_contains "$out" "private example-org/tool" "without an upstream file the confirmed private repo is suggested"
  printf 'not a repository\n' >"$home/config/publish-guard/upstream"
  out=$(FM_HOME="$home" "$GATE" suggest-allowlist 2>&1) && fail "a malformed upstream file must refuse: $out"
  assert_not_contains "$out" "private acme/secret-app" "a malformed upstream file still printed suggestions"
  rm -f "$FAKEBIN/gh"
  pass "suggest-allowlist lists only live-confirmed private repos, from projects and registry paths"
}

test_disable_push_helper() {
  local repo out
  repo="$TMP_ROOT/disable"
  fm_git_init_commit "$repo" >/dev/null
  git -C "$repo" remote add origin https://github.com/acme/widgets.git
  git -C "$repo" remote add upstream https://github.com/acme/upstream.git
  cp "$CFG/upstream" "$TMP_ROOT/upstream.saved" 2>/dev/null || : >"$TMP_ROOT/upstream.saved"
  printf 'acme/upstream\n' >"$CFG/upstream"
  out=$("$GATE" disable-push "$repo") || fail "disable-push failed"
  assert_contains "$out" "upstream push after: DISABLED" "disable-push output"
  assert_equals DISABLED "$(git -C "$repo" remote get-url --push upstream)" "upstream push url"
  "$GATE" disable-push "$repo" upstream >/dev/null || fail "disable-push should be idempotent"
  "$GATE" disable-push "$repo" nosuch >/dev/null 2>&1 && fail "disable-push on a missing remote should fail"
  pass "disable-push sets an upstream push URL to DISABLED idempotently"
}

test_install_refuses_foreign_hook() {
  local hooks="$TMP_ROOT/foreign-hooks"
  mkdir -p "$hooks"
  printf '#!/bin/sh\nexit 0\n' >"$hooks/pre-push"
  "$GATE" install "$hooks" --config "$CFG" >/dev/null 2>&1 && fail "install over a foreign hook should refuse"
  assert_equals '#!/bin/sh' "$(head -1 "$hooks/pre-push")" "the foreign hook must be left alone"
  pass "install refuses to replace a hook it did not write"
}

# --- S3 commit-msg ------------------------------------------------------------------

test_commit_msg_check() {
  local repo out
  repo="$TMP_ROOT/cm"
  fm_git_init_commit "$repo" >/dev/null
  mkdir -p "$TMP_ROOT/cm.hooks"
  "$GATE" install "$TMP_ROOT/cm.hooks" --config "$CFG" >/dev/null 2>&1
  git -C "$repo" config core.hooksPath "$TMP_ROOT/cm.hooks"
  printf 'a\n' >"$repo/a"
  git -C "$repo" add a
  pinned git -C "$repo" commit -q -m "note for $LEAK_EMAIL" || fail "no public remote: the message check should stay off"
  git -C "$repo" remote add origin https://github.com/acme/widgets.git
  printf 'b\n' >"$repo/b"
  git -C "$repo" add b
  out=$(pinned git -C "$repo" commit -q -m "ask $LEAK_EMAIL" 2>&1) && fail "an email in the message should be refused"
  assert_contains "$out" "email address not on the identity allowlist" "email finding"
  assert_no_secret_echo "$out" "commit-msg email"
  out=$(pinned git -C "$repo" commit -q -m "see $SESSION_URL" 2>&1) && fail "a session link should be refused"
  assert_contains "$out" "session-link" "session link finding"
  out=$(pinned git -C "$repo" commit -q -m "ship $PRIVATE_TERM tooling" 2>&1) && fail "a denylist term should be refused"
  assert_contains "$out" "denylist rule 2" "denylist finding"
  pinned git -C "$repo" commit -q -m "fix: parse user@example.com fixtures" || fail "a placeholder address should pass"
  pass "commit-msg refuses private emails, session links, and denylist terms on a repo with a public remote"
}

test_per_task_hooks_run_the_gate() {
  local repo hooks out
  rm -rf "$TMP_ROOT/public.git"
  git init -q --bare -b main "$TMP_ROOT/public.git"
  repo="$TMP_ROOT/per-task"
  fm_git_init_commit "$repo" >/dev/null
  git -C "$repo" remote add origin "$TMP_ROOT/public.git"
  hooks="$TMP_ROOT/per-task.hooks"
  "$STRIP" install "$hooks" "$repo" "$CFG" || fail "per-task install failed"
  printf '%s\n' "$PRIVATE_TERM" >"$repo/x.md"
  git -C "$repo" add x.md
  out=$(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0="$hooks" \
    pinned git -C "$repo" commit -q -m 'add x' 2>&1) && fail "the per-task pre-commit should refuse the staged private term"
  assert_contains "$out" "the staged change has 1 finding(s)" "per-task staged-change refusal"
  # Past the commit-time hooks, the push side still refuses.
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0="$hooks" \
    pinned git -C "$repo" commit -q --no-verify -m 'add x' || fail "commit failed"
  out=$(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0="$hooks" \
    git -C "$repo" push -q origin HEAD:refs/heads/main 2>&1) && fail "the per-task pre-push should refuse"
  assert_contains "$out" "fm-publish-gate: REFUSED" "per-task refusal"
  out=$(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0="$hooks" \
    pinned git -C "$repo" commit -q --allow-empty -m "for $LEAK_EMAIL" 2>&1) \
    && fail "the per-task commit-msg hook should refuse a private address for a public remote"
  assert_contains "$out" "email address not on the identity allowlist" "per-task commit-msg finding"
  pass "the per-task hooks path runs the publish gate on pre-commit, commit-msg, and pre-push"
}

test_keep_ai_trailers_still_runs_the_gate() {
  local repo hooks body out
  repo="$TMP_ROOT/keep-trailers"
  fm_git_init_commit "$repo" >/dev/null
  hooks="$TMP_ROOT/keep-trailers.hooks"
  FM_KEEP_AI_TRAILERS=1 "$STRIP" install "$hooks" "$repo" "$CFG" || fail "keep-trailers install failed"
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0="$hooks" \
    pinned git -C "$repo" commit -q --allow-empty --trailer 'Co-authored-by: Cursor <cursoragent@cursor.com>' -m 'fix: keep' \
    || fail "commit without a public remote failed"
  body=$(git -C "$repo" log -1 --format=%B)
  assert_contains "$body" "Co-authored-by: Cursor" "keep-trailers install still stripped the trailer"
  git -C "$repo" remote add origin https://github.com/acme/widgets.git
  out=$(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0="$hooks" \
    pinned git -C "$repo" commit -q --allow-empty -m "for $LEAK_EMAIL" 2>&1) \
    && fail "keep-trailers hooks should still refuse a private address for a public remote"
  assert_contains "$out" "email address not on the identity allowlist" "keep-trailers commit-msg finding"
  pass "keep-ai-trailers skips only the strip; the per-task hooks still run the publish gate"
}

# A repository of the identity's own GitHub login needs no allowlist entry: it
# passes while the live read confirms it private, a verdict from the last 24
# hours stands in when that read cannot answer, and a public one still needs
# its entry.
test_owned_repos_pass_while_private() {
  local repo out
  install_gh_stub
  FM_TEST_GH_REPO=example-owner/tools hook_direct origin https://github.com/example-owner/tools.git \
    || fail "a confirmed-private repository of the identity's login should pass with no entry: $HOOK_OUT"
  if FM_TEST_GH_REPO=example-owner/tools FM_TEST_GH_PRIVATE=false hook_direct origin https://github.com/example-owner/tools.git; then
    fail "an owner's repository that is public needs an allowlist entry"
  fi
  assert_contains "$HOOK_OUT" "example-owner/tools is public and is not on the allowlist" "owned public reason"
  assert_contains "$HOOK_OUT" "fix: printf 'public %s\\n' 'example-owner/tools' >> '$CFG/allowlist'" "owned public fix"
  if FM_TEST_GH_REPO=someone-else/tools hook_direct origin https://github.com/someone-else/tools.git; then
    fail "another owner's repository still needs an entry"
  fi
  assert_contains "$HOOK_OUT" "someone-else/tools is not on the allowlist" "other owner reason"
  FM_TEST_GH_REPO=example-owner/tools hook_direct origin https://github.com/example-owner/tools.git \
    || fail "the owner's repository should pass again once private: $HOOK_OUT"
  rm -f "$FAKEBIN/gh"
  hook_direct origin https://github.com/example-owner/tools.git \
    || fail "a verdict from the last 24 hours should carry a push the live read cannot answer: $HOOK_OUT"
  assert_contains "$HOOK_OUT" "using its private verdict from the last 24 hours" "cached verdict note"
  printf 'example-owner/tools %s\n' "$(($(date +%s) - 90000))" >"$CFG/private-verdicts"
  if hook_direct origin https://github.com/example-owner/tools.git; then
    fail "a verdict older than 24 hours must not carry a push"
  fi
  assert_contains "$HOOK_OUT" "no verdict from the last 24 hours" "stale verdict reason"
  printf 'acme-org\n' >"$CFG/owners"
  install_gh_stub
  FM_TEST_GH_REPO=acme-org/app hook_direct origin https://github.com/acme-org/app.git \
    || fail "an owners entry should admit its confirmed-private repository: $HOOK_OUT"
  if FM_TEST_GH_REPO=example-owner/tools hook_direct origin https://github.com/example-owner/tools.git; then
    fail "with an owners file the identity's login is no longer an owner"
  fi
  rm -f "$CFG/owners" "$CFG/private-verdicts"
  printf 'Built for %s.\n' "$PRIVATE_TERM" >"$TMP_ROOT/owned-body.md"
  FM_TEST_GH_REPO=example-owner/tools policy 'gh pr create --repo example-owner/tools --title t --body-file owned-body.md' \
    || fail "the gh guard should admit text for an owner's private repository: $POLICY_OUT"
  # Commit-time checks treat an owner's repository as private: no scan, no read.
  repo="$TMP_ROOT/owned-commit"
  rm -rf "$repo" "$repo.hooks"
  fm_git_init_commit "$repo" >/dev/null
  mkdir -p "$repo.hooks"
  "$GATE" install "$repo.hooks" --config "$CFG" >/dev/null 2>&1 || fail "gate install failed"
  git -C "$repo" config core.hooksPath "$repo.hooks"
  git -C "$repo" remote add origin https://github.com/example-owner/tools.git
  printf 'for %s\n' "$PRIVATE_TERM" >"$repo/a.md"
  git -C "$repo" add a.md
  out=$(pinned git -C "$repo" commit -q -m "note for $LEAK_EMAIL" 2>&1) \
    || fail "an owner's repository must not get the public commit-time checks: $out"
  rm -f "$FAKEBIN/gh"
  rm -f "$CFG/private-verdicts"
  pass "an owner's repositories pass while private, with a 24-hour verdict when the live read cannot answer"
}

# Every refusal names the one command or edit that fixes it.
test_refusals_name_their_fix() {
  local repo out path_sans
  hook_direct upstream https://github.com/example-org/upstream.git
  assert_contains "$HOOK_OUT" "fix: printf 'public %s\\n' 'example-org/upstream' >> '$CFG/allowlist'  # only if publishing" "unlisted fix"
  hook_direct origin https://gitlab.com/acme/widgets.git
  assert_contains "$HOOK_OUT" "fix: push to a github.com owner/repo or a local path instead" "other host fix"
  repo=$(fresh_repo fix-content)
  push_expect "$repo" 0 "seed main"
  commit_file "$repo" notes.md "about $PRIVATE_TERM" 'add notes' || fail "commit failed"
  push_expect "$repo" 1 "content fix"
  assert_contains "$PUSH_OUT" "fix: git reset --soft $(git -C "$repo" rev-parse --short=12 HEAD~1) && git commit -m '<neutral summary>'" "content fix names the base"
  git -C "$repo" tag v9
  push_expect "$repo" 1 "tag fix" v9
  assert_contains "$PUSH_OUT" "fix: git push <remote> <branch>" "tag fix"
  mv "$CFG/identity" "$CFG/identity.saved"
  push_expect "$repo" 1 "identity fix"
  assert_contains "$PUSH_OUT" "fix: printf 'name=%s\\nemail=%s\\n' \"\$(git config user.name)\" \"\$(git config user.email)\" > '$CFG/identity'" "identity fix"
  mv "$CFG/identity.saved" "$CFG/identity"
  path_sans=$(fm_test_base_path_sans "$PATH" gitleaks)
  PUSH_OUT=$(PATH="$path_sans" git -C "$repo" push -q origin main 2>&1) && fail "a public push without gitleaks should be refused"
  assert_contains "$PUSH_OUT" "fix: '$ROOT/bin/fm-install-gitleaks.sh'" "gitleaks fix"
  git -C "$repo" remote add public https://github.com/acme/widgets.git
  out=$(pinned git -C "$repo" commit -q --allow-empty -m "for $LEAK_EMAIL" 2>&1) && fail "the message check should refuse"
  assert_contains "$out" "fix: git commit -m '<what changed, without the flagged text>'" "commit-msg fix"
  policy "gh pr create --repo acme/widgets --title t --body 'about $PRIVATE_TERM'"
  assert_contains "$POLICY_OUT" "fix: rewrite the flagged text" "check-text fix"
  policy 'gh pr create --title t --body ok'
  assert_contains "$POLICY_OUT" "Fix: add --repo <owner>/<repo> to the gh command." "gh guard fix"
  pass "each refusal prints the one command or edit that fixes it"
}

# The staged change is checked at commit time for a repository with a public
# or unlisted remote; the full-history and gitleaks pass stays at pre-push.
test_pre_commit_checks_the_staged_change() {
  local repo hooks out leak marker
  repo="$TMP_ROOT/staged"
  hooks="$TMP_ROOT/staged.hooks"
  rm -rf "$repo" "$hooks"
  fm_git_init_commit "$repo" >/dev/null
  mkdir -p "$hooks"
  "$GATE" install "$hooks" --config "$CFG" >/dev/null 2>&1 || fail "gate install failed"
  git -C "$repo" config core.hooksPath "$hooks"
  printf 'notes for %s\n' "$PRIVATE_TERM" >"$repo/old.md"
  git -C "$repo" add old.md
  pinned git -C "$repo" commit -q -m 'add old' || fail "with no public remote the staged check stays off"
  git -C "$repo" remote add origin https://github.com/acme/widgets.git
  for leak in "notes for $PRIVATE_TERM" "ask $LEAK_EMAIL" "cp $REAL_HOME_PATH ." "see $SESSION_URL"; do
    printf '%s\n' "$leak" >"$repo/new.md"
    git -C "$repo" add new.md
    out=$(pinned git -C "$repo" commit -q -m 'add new' 2>&1) && fail "a staged leak must be refused: $leak"
    assert_contains "$out" "the staged change has" "staged finding for $leak"
    assert_contains "$out" "fix: git add <each flagged file>" "staged fix line"
    assert_no_secret_echo "$out" "staged refusal"
    git -C "$repo" reset -q -- new.md
  done
  mkdir -p "$repo/shots"
  printf '\211PNG\r\n\032\n\000\000' >"$repo/shots/$HOST_TERM.png"
  git -C "$repo" add shots
  pinned git -C "$repo" commit -q -m 'add shot' 2>/dev/null && fail "a staged binary file name must be scanned"
  git -C "$repo" reset -q -- shots
  rm -rf "$repo/shots"
  # old.md still holds the term, but only the staged change is read.
  printf 'Contact user@example.com for access.\n' >"$repo/new.md"
  git -C "$repo" add new.md
  out=$(pinned git -C "$repo" commit -q -m 'add contact' 2>&1) || fail "a clean staged change must pass: $out"

  repo="$TMP_ROOT/staged-task"
  hooks="$TMP_ROOT/staged-task.hooks"
  rm -rf "$repo" "$hooks" "$TMP_ROOT/staged-marker"
  fm_git_init_commit "$repo" >/dev/null
  git -C "$repo" remote add origin https://github.com/acme/widgets.git
  marker="$TMP_ROOT/staged-marker"
  printf '#!/bin/sh\ntouch %s\n' "$marker" >"$repo/.git/hooks/pre-commit"
  chmod +x "$repo/.git/hooks/pre-commit"
  "$STRIP" install "$hooks" "$repo" "$CFG" || fail "per-task install failed"
  printf 'clean\n' >"$repo/c.md"
  git -C "$repo" add c.md
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0="$hooks" \
    pinned git -C "$repo" commit -q -m 'add c' || fail "a clean commit through the per-task hooks failed"
  [ -e "$marker" ] || fail "the per-task pre-commit must still chain the repository's own pre-commit hook"
  pass "the staged change is checked at commit time, and the repository's own pre-commit hook still runs"
}

# A secondmate home inherits the primary's publish-guard files, so it pushes to
# the same private repositories from its first launch; the machine-local gh
# path and the verdict cache stay per home, and none of it is pasted into an
# agent's re-read instruction.
test_secondmate_home_inherits_publish_guard() {
  local primary_cfg="$TMP_ROOT/primary/config" sm_home="$TMP_ROOT/secondmate-home" report="$TMP_ROOT/inherit-report" item changed payload bytes hash
  rm -rf "$TMP_ROOT/primary" "$sm_home" "$report"
  mkdir -p "$primary_cfg/publish-guard" "$sm_home"
  for item in identity allowlist denylist poison-commits; do cp "$CFG/$item" "$primary_cfg/publish-guard/$item"; done
  printf 'example-org/upstream\n' >"$primary_cfg/publish-guard/upstream"
  printf 'example-owner\n' >"$primary_cfg/publish-guard/owners"
  printf '/opt/homebrew/bin/gh\n' >"$primary_cfg/publish-guard/gh"
  printf 'example-owner/tools 1\n' >"$primary_cfg/publish-guard/private-verdicts"
  : >"$report"
  (
    unset FM_INHERITABLE_CONFIG
    # shellcheck source=bin/fm-config-inherit-lib.sh
    . "$ROOT/bin/fm-config-inherit-lib.sh"
    FM_CONFIG_INHERIT_REPORT="$report" propagate_inheritable_config "$primary_cfg" "$sm_home/config"
  ) || fail "propagation into the secondmate home failed"
  for item in identity allowlist denylist poison-commits upstream owners; do
    cmp -s "$primary_cfg/publish-guard/$item" "$sm_home/config/publish-guard/$item" \
      || fail "the secondmate home did not inherit publish-guard/$item"
  done
  assert_absent "$sm_home/config/publish-guard/gh" "the machine-local gh path must stay per home"
  assert_absent "$sm_home/config/publish-guard/private-verdicts" "the verdict cache must stay per home"
  changed=$(
    unset FM_INHERITABLE_CONFIG
    . "$ROOT/bin/fm-config-inherit-lib.sh"
    fm_config_reread_changed_items "$report"
  )
  assert_not_contains "$changed" "publish-guard" "publish-guard files must never be inlined into a re-read instruction"
  assert_equals owned "$("$GATE" classify https://github.com/example-owner/tools.git --config "$sm_home/config/publish-guard")" \
    "the secondmate's gate reads the inherited owners"
  # The remote route accepts the nested item and refuses a redirected parent.
  payload="$primary_cfg/publish-guard/identity"
  bytes=$(LC_ALL=C wc -c <"$payload" | tr -d ' ')
  hash=$(shasum -a 256 "$payload" 2>/dev/null | awk '{print $1}')
  [ -n "$hash" ] || hash=$(sha256sum "$payload" | awk '{print $1}')
  rm -rf "$TMP_ROOT/remote-home" "$TMP_ROOT/elsewhere-guard"
  mkdir -p "$TMP_ROOT/remote-home/config" "$TMP_ROOT/remote-home/data" "$TMP_ROOT/remote-home/state"
  FM_HOME="$TMP_ROOT/remote-home" "$ROOT/bin/fm-remote-inherit.sh" \
    put config/publish-guard/identity "$bytes" "$hash" 1 <"$payload" >/dev/null \
    || fail "the remote receiver refused an inherited publish-guard file"
  cmp -s "$payload" "$TMP_ROOT/remote-home/config/publish-guard/identity" || fail "the remote receiver did not publish the identity"
  rm -rf "$TMP_ROOT/remote-home/config/publish-guard"
  mkdir -p "$TMP_ROOT/elsewhere-guard"
  ln -s "$TMP_ROOT/elsewhere-guard" "$TMP_ROOT/remote-home/config/publish-guard"
  FM_HOME="$TMP_ROOT/remote-home" "$ROOT/bin/fm-remote-inherit.sh" \
    put config/publish-guard/identity "$bytes" "$hash" 2 <"$payload" >/dev/null 2>&1 \
    && fail "the remote receiver must refuse a publish-guard directory that is a symlink"
  assert_absent "$TMP_ROOT/elsewhere-guard/identity" "nothing may be written through a redirected parent"
  pass "a secondmate home inherits the publish-guard files, never the gh path, the verdict cache, or a re-read paste"
}

# --- S5 gh publish guard and git refusals ------------------------------------------

policy() { # <command> -> rc; output in POLICY_OUT
  POLICY_OUT=$(cd "$TMP_ROOT" && FM_CONFIG_OVERRIDE="$TMP_ROOT/config" "$PRETOOL" --publish-only --claude --command "$1" 2>&1 >/dev/null)
}

test_gh_guard() {
  printf 'Adds a retry to the fetcher.\n' >"$TMP_ROOT/body-clean.md"
  printf 'Built for %s.\n' "$PRIVATE_TERM" >"$TMP_ROOT/body-leak.md"
  policy 'gh pr create --title t --body-file body-clean.md'
  [ $? -eq 2 ] || fail "gh pr create without --repo should be refused"
  assert_contains "$POLICY_OUT" "gh-no-repo" "missing repo code"
  policy 'gh pr create --repo acme/widgets --title "Add retry" --body-file body-clean.md' \
    || fail "a clean PR to an allowlisted public repo should pass: $POLICY_OUT"
  policy 'gh pr create --repo acme/widgets --title "Add retry" --body-file body-leak.md'
  [ $? -eq 2 ] || fail "a private-term mention in the PR body should be refused"
  assert_contains "$POLICY_OUT" "denylist rule 2" "body finding"
  assert_no_secret_echo "$POLICY_OUT" "gh body"
  policy 'gh pr create --repo example-org/upstream --title t --body-file body-clean.md'
  [ $? -eq 2 ] || fail "a PR to an unlisted upstream should be refused"
  policy "gh pr comment https://github.com/acme/widgets/pull/3 --body 'see $SESSION_URL'"
  [ $? -eq 2 ] || fail "a session link in a PR comment should be refused"
  policy "gh issue create --repo acme/widgets --title 'Ask $LEAK_EMAIL' --body ok"
  [ $? -eq 2 ] || fail "a private email in an issue title should be refused"
  # shellcheck disable=SC2016 # the unexpanded $BODY is the unreadable body under test
  policy 'gh pr create --repo acme/widgets --title t --body "$BODY"'
  [ $? -eq 2 ] || fail "an unreadable body should be refused"
  assert_contains "$POLICY_OUT" "gh-unreadable-text" "unreadable code"
  policy "gh pr create --repo acme/widgets --title t --body-file - <<'EOF'
Built for $PRIVATE_TERM.
EOF"
  [ $? -eq 2 ] || fail "a heredoc body should be scanned"
  policy "gh api -X POST repos/acme/widgets/issues/3/comments -f body='about $PRIVATE_TERM'"
  [ $? -eq 2 ] || fail "a gh api comment write should be scanned"
  policy 'gh repo create example-org/other --public'
  [ $? -eq 2 ] || fail "creating an unlisted repo should be refused"
  local read
  for read in 'gh pr view 3 --repo example-org/upstream' 'gh pr list' 'gh pr checks 3' 'gh pr diff 3' \
    'gh pr status' 'gh issue view 5' 'gh issue list --repo acme/widgets' 'gh release list' 'gh repo view' \
    'gh api repos/acme/widgets/pulls/3/comments' 'gh api repos/acme/widgets/pulls -X GET -f state=open' \
    'gh api --method GET repos/acme/widgets/issues -F per_page=100' 'gh api graphql -f query=query{viewer{login}}' \
    'gh run view 12 --log' 'gh auth status'; do
    policy "$read" || fail "a gh read must never be blocked: $read ($POLICY_OUT)"
  done
  install_gh_stub
  policy 'gh pr create --repo acme/secret-app --title t --body-file body-leak.md' \
    || fail "a PR to a confirmed-private project repo must pass: $POLICY_OUT"
  FM_TEST_GH_PRIVATE=false policy 'gh pr create --repo acme/secret-app --title t --body-file body-clean.md'
  [ $? -eq 2 ] || fail "a PR to a private entry that is no longer private should be refused"
  reset_trusted_gh
  policy "bash -c 'gh pr create --title t --body x'"
  [ $? -eq 2 ] || fail "a gh publish inside bash -c should be refused"
  pass "the gh publish guard enforces explicit allowlisted destinations and scans every text form"
}

# A worker's worktree runs its own copy of bin/ from a linked git worktree
# with no config of its own; the launch's per-task hooks name the home.
test_worker_worktree_uses_the_home_config() {
  local wt="$TMP_ROOT/worker-wt" repo="$TMP_ROOT/worker-repo" hooks="$TMP_ROOT/worker.hooks" out
  local create='gh pr create --repo acme/widgets --title "Add retry" --body-file worker-body.md'
  local sep="$TMP_ROOT/separate-checkout"
  rm -rf "$wt" "$repo" "$hooks" "$sep" "$sep.git"
  fm_git_init_commit "$repo" >/dev/null
  git -C "$repo" worktree add -q --detach "$wt" || fail "linked worktree setup failed"
  cp -R "$ROOT/bin" "$wt/bin"
  "$STRIP" install "$hooks" "$repo" "$CFG" || fail "per-task install failed"
  assert_equals "$CFG" "$(cat "$hooks/publish-guard-config")" "the per-task hooks record the home's publish-guard directory"
  printf 'Adds a retry to the fetcher.\n' >"$TMP_ROOT/worker-body.md"
  wt_policy() { # <hooks-dir or empty> <mode flags>... -- <command>; output in POLICY_OUT
    local h=$1
    shift
    if [ -n "$h" ]; then
      POLICY_OUT=$(cd "$TMP_ROOT" && env -u FM_HOME -u FM_CONFIG_OVERRIDE GIT_CONFIG_COUNT=1 \
        GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0="$h" "$wt/bin/fm-arm-pretool-check.sh" "$@" 2>&1 >/dev/null)
    else
      POLICY_OUT=$(cd "$TMP_ROOT" && env -u FM_HOME -u FM_CONFIG_OVERRIDE "$wt/bin/fm-arm-pretool-check.sh" "$@" 2>&1 >/dev/null)
    fi
  }
  wt_policy "$hooks" --publish-only --claude --command "$create" ||
    fail "a clean PR to an allowlisted public repo should pass from a worker worktree: $POLICY_OUT"
  wt_policy "$hooks" --claude --command "$create" ||
    fail "the worktree's full PreToolUse check should pass the same PR: $POLICY_OUT"
  out=$(cd "$TMP_ROOT" && env -u FM_HOME -u FM_CONFIG_OVERRIDE FM_HOME="$TMP_ROOT" "$wt/bin/fm-publish-gate.sh" config-dir) ||
    fail "FM_HOME should name the config"
  assert_equals "$TMP_ROOT/config/publish-guard" "$out" "FM_HOME wins over the worktree"
  # A worktree's own config is never read, however permissive.
  mkdir -p "$wt/config/publish-guard"
  cp "$CFG/identity" "$CFG/denylist" "$CFG/poison-commits" "$CFG/gh" "$wt/config/publish-guard/"
  printf 'public example-org/tool\n' >"$wt/config/publish-guard/allowlist"
  wt_policy "$hooks" --publish-only --claude --command 'gh pr create --repo example-org/tool --title t --body-file worker-body.md'
  [ $? -eq 2 ] || fail "a destination only the worktree's config allows should be refused"
  assert_contains "$POLICY_OUT" "$CFG/allowlist" "the refusal names the home's allowlist"
  assert_not_contains "$POLICY_OUT" "$wt/config" "the refusal never points at the worktree's config"
  wt_policy "" --publish-only --claude --command "$create"
  [ $? -eq 2 ] || fail "with no home resolvable the guard should refuse"
  # A separate-git-dir clone also has a .git file, but it is the owning checkout.
  git init -q --separate-git-dir "$sep.git" "$sep" || fail "separate-git-dir setup failed"
  cp -R "$ROOT/bin" "$sep/bin"
  out=$(env -u FM_HOME -u FM_CONFIG_OVERRIDE "$sep/bin/fm-publish-gate.sh" config-dir) ||
    fail "a separate-git-dir checkout should resolve its own config: $out"
  assert_equals "$(cd "$sep" && pwd -P)/config/publish-guard" "$out" "a separate-git-dir checkout is its own home"
  assert_contains "$POLICY_OUT" "no firstmate home owns this publish-guard config" "no-home refusal"
  assert_contains "$POLICY_OUT" "fix: relaunch the task through bin/fm-spawn.sh" "no-home refusal names its fix"
  out=$(env -u FM_HOME -u FM_CONFIG_OVERRIDE "$wt/bin/fm-publish-gate.sh" check-text --dest acme/widgets "body:$TMP_ROOT/worker-body.md" 2>&1) &&
    fail "check-text with no home should refuse"
  assert_contains "$out" "no firstmate home owns this publish-guard config" "check-text no-home refusal"
  out=$(env -u FM_HOME -u FM_CONFIG_OVERRIDE "$wt/bin/fm-publish-judge.sh" text --dest acme/widgets "body:$TMP_ROOT/worker-body.md" 2>&1) &&
    fail "the judge with no home should refuse"
  assert_contains "$out" "no firstmate home owns this publish-guard config" "judge no-home refusal"
  pass "a worker worktree's gh guard reads the owning home's config, ignores its own, and refuses without a home"
}

deny_expect() { # <code> <command> [label]
  policy "$2"
  [ $? -eq 2 ] || fail "${3:-$2}: should be refused ($POLICY_OUT)"
  assert_contains "$POLICY_OUT" "$1" "${3:-$2}: refusal code"
  assert_no_secret_echo "$POLICY_OUT" "${3:-$2}"
}

allow_expect() { # <command> [label]
  policy "$1" || fail "${2:-$1}: should pass ($POLICY_OUT)"
}

# gh accepts --repo before the command group and attached short values; an
# option spelling the guard does not know is refused rather than skipped.
test_gh_guard_option_spellings() {
  deny_expect gh-refused "gh --repo acme/widgets pr create --title clean --body $PRIVATE_TERM" "leading --repo"
  deny_expect gh-refused "gh -R acme/widgets pr create --title clean --body $PRIVATE_TERM" "leading -R"
  deny_expect gh-refused "gh --repo=example-org/other pr create --title clean --body ok" "leading --repo to an unlisted repo"
  deny_expect gh-refused "gh pr create --repo acme/widgets --title clean -b$PRIVATE_TERM" "attached -b value"
  deny_expect gh-refused "gh pr create --repo acme/widgets --title clean -b=$PRIVATE_TERM" "attached -b= value"
  deny_expect gh-refused "gh pr create -Racme/widgets --title clean --body $PRIVATE_TERM" "attached -R value"
  deny_expect gh-refused "gh pr review 3 --repo acme/widgets -r -b $PRIVATE_TERM" "a review flag that takes no value"
  deny_expect gh-unparsed "gh pr create -dw --repo acme/widgets --title clean --body ok" "combined short options"
  deny_expect gh-unparsed "gh pr create --repo acme/widgets --title clean --body ok --bodyy x" "unknown option"
  deny_expect gh-unparsed "gh --verbose pr create --repo acme/widgets --title clean --body ok" "unknown leading option"
  allow_expect "gh --repo acme/widgets pr create --title clean --body ok"
  allow_expect "gh pr create --help"
  allow_expect "gh -R acme/widgets pr view 3"
  pass "leading --repo, attached short values, and unknown option spellings cannot skip the guard"
}

# A text file is scanned where gh will read it only when nothing else in the
# command can change the directory or rewrite the file first.
test_gh_guard_file_reads_run_alone() {
  mkdir -p "$TMP_ROOT/child"
  printf 'clean\n' >"$TMP_ROOT/same.txt"
  printf 'for %s\n' "$PRIVATE_TERM" >"$TMP_ROOT/child/same.txt"
  allow_expect "gh pr create --repo acme/widgets --title clean --body-file same.txt"
  deny_expect gh-refused "gh pr create --repo acme/widgets --title clean --body-file child/same.txt" "the leaking file itself"
  deny_expect gh-file-compound "cd child && gh pr create --repo acme/widgets --title clean --body-file same.txt" "cd first"
  deny_expect gh-file-compound "printf x > same.txt; gh pr create --repo acme/widgets --title clean --body-file same.txt" "rewrite first"
  deny_expect gh-file-compound "env -C child gh pr create --repo acme/widgets --title clean --body-file same.txt" "env -C"
  deny_expect gh-file-compound "bash -c 'cd child; gh pr create --repo acme/widgets --title clean --body-file same.txt'" "cd inside bash -c"
  deny_expect gh-file-compound "cd child && bash -c 'gh pr create --repo acme/widgets --title clean --body-file same.txt'" "cd around bash -c"
  deny_expect gh-file-compound "gh pr create --repo acme/widgets --title clean --body-file same.txt --label \"\$(cd child)\"" "a substitution in the gh command"
  deny_expect gh-file-compound "cd child && gh api -X POST repos/acme/widgets/issues -f title=t -F body=@same.txt" "an API file field"
  allow_expect "cd child && gh pr create --repo acme/widgets --title clean --body 'inline text'"
  pass "a gh text file must be read by a command run alone, so the scanned file is the one gh publishes"
}

# Text gh would produce after the check - filled from commits, typed in an
# editor or a browser, or taken from a template - cannot be scanned.
test_gh_guard_refuses_generated_text() {
  local cmd
  for cmd in "gh pr create --repo acme/widgets --fill" "gh pr create --repo acme/widgets --fill-first" \
    "gh pr create --repo acme/widgets --title t --body ok --editor" "gh pr create --repo acme/widgets --web" \
    "gh pr create --repo acme/widgets --title t --template t.md" "gh pr create --repo acme/widgets --title t" \
    "gh issue create --repo acme/widgets --title t" "gh issue create --repo acme/widgets -T bug" \
    "gh pr comment 3 --repo acme/widgets --editor" "gh issue comment 3 --repo acme/widgets" \
    "gh release create v1 --repo acme/widgets --generate-notes" "gh gist edit abc123"; do
    deny_expect gh-implicit-text "$cmd"
  done
  allow_expect "gh issue create --repo acme/widgets --title clean --body ''"
  allow_expect "gh pr comment 3 --repo acme/widgets --delete-last --yes"
  pass "fill, editor, web, template, and missing-body forms are refused; an explicit empty body is not"
}

# Publishing routes beyond PR and issue text: absolute API URLs, GraphQL
# mutations, commits and refs made through the API, merge messages, closing
# comments, and uploaded files.
test_gh_guard_covers_other_writes() {
  deny_expect gh-refused "gh api -X POST https://api.github.com/repos/acme/widgets/issues -f title=clean -f body=$PRIVATE_TERM" "absolute API URL"
  deny_expect gh-refused "gh api -XPOST repos/acme/widgets/issues -fbody=$PRIVATE_TERM" "attached API values"
  deny_expect gh-unsupported-write "gh api graphql -f query='mutation { addComment(input: {subjectId: \"X\", body: \"clean\"}) { clientMutationId } }'" "GraphQL mutation"
  deny_expect gh-unsupported-write "gh api graphql -f query='query { viewer { login } } mutation { addComment(input: {subjectId: \"X\", body: \"x\"}) { clientMutationId } }'" "a mutation after a query"
  deny_expect gh-unsupported-write "gh api -X POST user/repos -f name=x" "a write outside repos and gists"
  deny_expect gh-other-host "gh api -X POST https://ghe.example/api/v3/repos/acme/widgets/issues -f title=t" "another API host"
  deny_expect gh-refused "gh api --method PUT repos/acme/widgets/contents/README.md -f message=hi -f content=aGk=" "API contents write"
  deny_expect gh-refused "gh api -X POST repos/acme/widgets/git/refs -f ref=refs/heads/x -f sha=abc" "API ref write"
  deny_expect gh-refused "gh api -X POST repos/acme/widgets/releases -f tag_name=v1 -f body=$PRIVATE_TERM" "API release text"
  deny_expect gh-refused "gh api -X POST gists -f 'files[a.txt][content]=$PRIVATE_TERM'" "API gist"
  deny_expect gh-refused "gh pr merge 1 --repo acme/widgets --squash --body $PRIVATE_TERM" "merge body"
  deny_expect gh-refused "gh pr merge 1 --repo acme/widgets --squash -A $LEAK_EMAIL" "merge author email"
  deny_expect gh-refused "gh pr close 3 --repo acme/widgets --comment 'for $PRIVATE_TERM'" "closing comment"
  printf 'asset\n' >"$TMP_ROOT/asset.bin"
  deny_expect gh-refused "gh release upload v1 asset.bin --repo acme/widgets" "release asset"
  deny_expect gh-refused "gh pr comment 3 --repo acme/widgets --body ok --attach asset.bin" "attachment"
  printf 'query { viewer { login } }\n' >"$TMP_ROOT/read.graphql"
  printf '# looks like a read\nquery { viewer { login } }\nmutation { addComment(input: {subjectId: "X", body: "x"}) { clientMutationId } }\n' >"$TMP_ROOT/write.graphql"
  allow_expect "gh api graphql -F query=@read.graphql" "a GraphQL query read from a file"
  deny_expect gh-unsupported-write "gh api graphql -F query=@write.graphql" "a GraphQL mutation read from a file"
  deny_expect gh-file-compound "cd child && gh api graphql -F query=@read.graphql" "a GraphQL file read in a compound command"
  allow_expect "gh api graphql -f query='mutation { resolveReviewThread(input: {threadId: \"T\"}) { thread { isResolved } } }'"
  allow_expect "gh api -X POST repos/acme/widgets/releases -f tag_name=v1 -f body=clean"
  allow_expect "gh api -X GET https://api.github.com/repos/acme/widgets/pulls"
  allow_expect "gh pr merge 1 --squash"
  install_gh_stub
  allow_expect "gh release upload v1 asset.bin --repo acme/secret-app" "a release asset for a confirmed-private repo"
  allow_expect "gh api --method PUT repos/acme/secret-app/contents/README.md -f message=hi -f content=aGk=" "an API content write to a confirmed-private repo"
  reset_trusted_gh
  pass "absolute API URLs, GraphQL mutations, API commits and refs, merge and close text, and uploads are checked"
}

# gh reads --help as a boolean: --help=false, any false spelling, or a later
# false leaves the command running, so only help in effect skips the checks.
test_gh_guard_help_is_a_boolean() {
  local spelling
  for spelling in '--help=false' '--help=0' '--help=f' '--help=F' '--help=FALSE' '--help=False' '--help --help=false'; do
    deny_expect gh-refused "gh pr create --repo acme/widgets --title clean --body $PRIVATE_TERM $spelling" "denied text with $spelling"
    deny_expect gh-refused "gh pr create --repo example-org/other --title clean --body ok $spelling" "an unlisted destination with $spelling"
  done
  deny_expect gh-refused "gh pr --help create --repo acme/widgets --title clean --body $PRIVATE_TERM --help=false" "help before the verb, false after it"
  deny_expect gh-refused "gh issue comment 3 --repo acme/widgets --body $PRIVATE_TERM --help=false" "an issue comment"
  deny_expect gh-unparsed "gh pr create --repo acme/widgets --title clean --body ok --help=maybe" "a help value gh rejects"
  deny_expect gh-unparsed "gh pr create --repo acme/widgets --title clean --body ok --help=\$H" "a help value the guard cannot read"
  allow_expect "gh pr create --repo acme/widgets --title clean --body $PRIVATE_TERM --help" "help prints and publishes nothing"
  allow_expect "gh pr create --help=true"
  allow_expect "gh pr create --help=false --help" "the last spelling wins"
  allow_expect "gh pr --help create"
  pass "only a --help gh reads as true skips the guard; false spellings and later false values are checked"
}

# gh looks a PR or issue named by a URL up in the URL's own repository,
# whatever --repo says, so the guard checks that repository and refuses a
# disagreement, another host, or a selector it cannot read.
test_gh_guard_url_selector_sets_the_repo() {
  install_gh_stub
  deny_expect gh-target-conflict "gh pr comment https://github.com/acme/widgets/pull/1 --repo acme/secret-app --body $PRIVATE_TERM" "a public PR URL against a private --repo"
  deny_expect gh-target-conflict "gh issue comment https://github.com/acme/widgets/issues/1 --repo acme/secret-app --body $PRIVATE_TERM" "an issue URL"
  deny_expect gh-target-conflict "gh issue comment https://github.com/acme/widgets/pull/1 -R acme/secret-app --body $PRIVATE_TERM" "an issue command given a PR link"
  deny_expect gh-target-conflict "gh issue edit 5 https://github.com/acme/widgets/issues/1 --repo acme/secret-app --body $PRIVATE_TERM" "a number beside a URL"
  deny_expect gh-target-conflict "gh pr merge https://github.com/acme/widgets/pull/1 --repo acme/secret-app --squash --body $PRIVATE_TERM" "a merge"
  deny_expect gh-target-conflict "gh pr edit https://github.com/acme/secret-%61pp/pull/1 --repo acme/widgets --body ok" "an escaped URL path"
  deny_expect gh-target-conflict "gh pr comment https://github.com/acme/secret-app/../widgets/pull/1 --body ok" "dot segments gh does not fold"
  deny_expect gh-target-conflict "gh issue edit https://github.com/acme/widgets/issues/1 https://github.com/acme/secret-app/issues/2 --body ok" "URLs naming two repositories"
  deny_expect gh-target-conflict "gh pr comment \"\$PR\" --repo acme/widgets --body ok" "a selector the guard cannot read"
  deny_expect gh-other-host "gh pr comment https://ghe.example/acme/widgets/pull/1 --repo acme/widgets --body ok" "a PR URL on another host"
  deny_expect gh-other-host "gh issue close https://ghe.example/acme/secret-app/issues/1 --repo acme/secret-app --comment ok" "an issue URL on another host"
  deny_expect gh-refused "gh pr comment https://github.com/acme/widgets/pull/1 --body $PRIVATE_TERM" "a URL alone names the scanned destination"
  deny_expect gh-refused "gh pr comment HTTPS://WWW.GITHUB.COM/Acme/Widgets/pull/1 --repo acme/widgets --body $PRIVATE_TERM" "an agreeing URL in another spelling"
  allow_expect "gh pr comment https://github.com/acme/widgets/pull/1 --repo acme/widgets --body ok"
  allow_expect "gh pr comment 1 --repo acme/secret-app --body $PRIVATE_TERM" "a number stays with a confirmed-private --repo"
  allow_expect "gh issue comment https://github.com/acme/secret-app/issues/1 --body $PRIVATE_TERM" "a confirmed-private URL"
  reset_trusted_gh
  pass "a URL selector's repository is the one checked, and a URL disagreeing with --repo is refused"
}

# A visibility change publishes the whole repository - history, refs,
# releases, issues - so no text check can vouch for it, whatever the
# destination's class before the change.
test_gh_guard_refuses_visibility_changes() {
  local cmd
  install_gh_stub
  printf '{"priv\\u0061te": false}\n' >"$TMP_ROOT/visibility.json"
  printf 'not json\n' >"$TMP_ROOT/not-json.txt"
  for cmd in \
    "gh repo edit acme/secret-app --visibility public --accept-visibility-change-consequences" \
    "gh repo edit acme/secret-app --visibility=public --accept-visibility-change-consequences" \
    "gh repo edit acme/widgets --visibility private --accept-visibility-change-consequences" \
    "gh api -X PATCH repos/acme/secret-app -F private=false" \
    "gh api -X PATCH repos/acme/secret-app -f private=false" \
    "gh api --method PATCH /repos/acme/secret-app --raw-field visibility=public" \
    "gh api -XPATCH https://api.github.com/repos/acme/secret-app -fvisibility=public" \
    "gh api -X PATCH repos/acme/secret-app -F Private=false" \
    "gh api repos/acme/secret-app -F 'private[]=false'" \
    "gh api -X PATCH repos/acme/secret-app --input visibility.json" \
    "gh api -X POST repos/acme/secret-app/generate -f owner=acme -f name=copy" \
    "gh api -X POST repos/acme/secret-app/pages -f 'source[branch]=main'"; do
    deny_expect gh-visibility "$cmd"
    assert_contains "$POLICY_OUT" "Fix: leave the visibility change to the captain's reviewed manual procedure" "visibility fix line for: $cmd"
  done
  deny_expect gh-visibility "gh api -X PATCH repos/acme/secret-app --input - <<'EOF'
{\"visibility\": \"public\"}
EOF" "a heredoc body"
  deny_expect gh-unparsed "gh api -X PATCH repos/acme/secret-app --input not-json.txt" "a body that is not JSON"
  allow_expect "gh api -X PATCH repos/acme/secret-app -f description=clean" "a private repository's other settings"
  allow_expect "gh repo edit acme/secret-app --description clean"
  reset_trusted_gh
  pass "every visibility change, template generate, and Pages write is refused, whatever the destination's class"
}

# gh sends a write URL's query string as it is, so its values are refused
# rather than published unscanned; reads keep their queries.
test_gh_guard_refuses_api_write_queries() {
  deny_expect gh-api-query "gh api -X POST 'repos/acme/widgets/issues?title=$PRIVATE_TERM&body=$PRIVATE_TERM'" "a POST with a query"
  deny_expect gh-api-query "gh api 'repos/acme/widgets/issues?title=clean' -f body=clean" "an implicit POST with a query"
  deny_expect gh-api-query "gh api 'graphql?query=x' -f query='query { viewer { login } }'" "a GraphQL call with a query"
  allow_expect "gh api 'repos/acme/widgets/issues?state=open&per_page=5'" "a read keeps its query"
  pass "a gh api write carrying a query string is refused"
}

# The publish judge's override is the captain's alone: an agent may not run it,
# drive its prompt through a pseudo-terminal, script it, or write its file.
test_judge_override_is_captain_only() {
  local hash cmd
  hash=$(printf 'a%.0s' $(seq 1 64))
  while IFS= read -r cmd; do
    [ -n "$cmd" ] || continue
    policy "$cmd"
    [ $? -eq 2 ] || fail "an agent running the judge override must be refused: $cmd"
    assert_contains "$POLICY_OUT" "judge-override" "judge override code for: $cmd"
    assert_contains "$POLICY_OUT" "Fix: report the refused content hash to firstmate" "judge override fix for: $cmd"
  done <<EOF
bin/fm-publish-judge.sh override $hash
"$ROOT/bin/fm-publish-judge.sh" override $hash
script -q /dev/null bin/fm-publish-judge.sh override $hash
printf 'allow\n' | script -q /dev/null bin/fm-publish-judge.sh override $hash
unbuffer bin/fm-publish-judge.sh override $hash
python3 -c 'import pty; pty.spawn(["bin/fm-publish-judge.sh", "override", "$hash"])'
tmux send-keys -t other 'bin/fm-publish-judge.sh override $hash' Enter
bash -c 'bin/fm-publish-judge.sh override $hash'
printf '%s x\n' $hash >> config/publish-guard/judge-overrides
echo $hash | tee -a config/publish-guard/judge-overrides
sed -i.bak 's/^/x/' config/publish-guard/judge-overrides
EOF
  policy "expect <<'EOT'
spawn bin/fm-publish-judge.sh override $hash
expect \"approve\"
send \"allow\\r\"
EOT"
  [ $? -eq 2 ] || fail "an expect script fed on stdin must be refused"
  policy "bash <<'EOT'
bin/fm-publish-judge.sh override $hash
EOT"
  [ $? -eq 2 ] || fail "a heredoc shell program running the override must be refused"
  for cmd in "bin/fm-publish-judge.sh prompt --dest acme/widgets --kind text m.txt" \
    "grep -n override bin/fm-publish-judge.sh" "sed -n 1,40p bin/fm-publish-judge.sh" \
    "cat config/publish-guard/judge-overrides"; do
    policy "$cmd" || fail "a read of the judge must pass: $cmd ($POLICY_OUT)"
  done
  pass "the judge override is refused however an agent would run it, and its file cannot be written"
}

test_pr_text_shape_rules() {
  local long_body reply
  "$GATE" check-text --config "$CFG" --dest acme/widgets >/dev/null 2>&1 || fail "destination-only text check should pass"
  printf 'Adds a retry to the fetcher.\n\nTested with the fetcher suite.\n' >"$TMP_ROOT/short.md"
  policy 'gh pr create --repo acme/widgets --title "Add fetcher retry" --body-file short.md' \
    || fail "a short neutral PR should pass: $POLICY_OUT"
  long_body="$TMP_ROOT/long.md"
  for _ in $(seq 1 30); do printf 'More detail about the change.\n'; done >"$long_body"
  policy 'gh pr create --repo acme/widgets --title t --body-file long.md'
  [ $? -eq 2 ] || fail "a description over the line limit should be refused"
  assert_contains "$POLICY_OUT" "shape: a description longer than 20 lines" "long body finding"
  policy "gh pr create --repo acme/widgets --title '$(printf 'x%.0s' $(seq 1 120))' --body ok"
  [ $? -eq 2 ] || fail "a title over 100 characters should be refused"
  printf 'Fixes the retry.\nThe hang showed pid 4242 in pane %%12 at 14:32.\n' >"$TMP_ROOT/story.md"
  policy 'gh pr create --repo acme/widgets --title t --body-file story.md'
  [ $? -eq 2 ] || fail "incident evidence in a description should be refused"
  assert_contains "$POLICY_OUT" "shape: incident evidence" "evidence finding"
  policy 'gh pr comment https://github.com/acme/widgets/pull/3 --body "Fixed in abc1234."' \
    || fail "a one-line reply should pass: $POLICY_OUT"
  reply='Fixed in abc1234.
Also reworked the loop so the retry stops after three attempts.'
  policy "gh pr comment https://github.com/acme/widgets/pull/3 --body '$reply'" \
    || fail "a short multi-line reply should pass: $POLICY_OUT"
  policy 'gh api -X POST repos/acme/widgets/pulls/3/comments -f in_reply_to=7 -f body="Not changing this: per the owner'"'"'s direction."'
  [ $? -eq 2 ] || fail "a direction-quoting reply through gh api should be refused"
  assert_contains "$POLICY_OUT" "shape: narrative about what the operator asked or decided" "direction finding"
  printf 'Title\n' >"$TMP_ROOT/t.txt"
  printf 'Fixes retries.\nTested with the suite.\n' >"$TMP_ROOT/b.txt"
  "$GATE" ci-text "title:$TMP_ROOT/t.txt" "body:$TMP_ROOT/b.txt" >/dev/null 2>&1 || fail "CI should pass short PR text"
  "$GATE" ci-text "body:$TMP_ROOT/story.md" >/dev/null 2>&1 && fail "CI should refuse incident evidence in PR text"
  pass "PR titles, descriptions, and replies must be short and neutral, in the guard and in CI"
}

# Live GitHub reads are the public graph interface; synthetic responses model
# a fork merge, a feature branch, and unavailable ancestry without networking.
test_integration_pr_body_limits() {
  local repo="$TMP_ROOT/integration-text" source side genuine out body="$TMP_ROOT/integration.md"
  git init -q -b integration "$repo"
  commit_file "$repo" root.txt root 'Initial fixture'
  git -C "$repo" checkout -q -b upstream-base
  commit_file "$repo" upstream.txt previous 'Previous upstream fixture'
  git -C "$repo" checkout -q -b upstream-side
  commit_file "$repo" side.txt new 'New upstream fixture'
  side=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" checkout -q -b upstream-source upstream-base
  pinned git -C "$repo" merge -q --no-ff upstream-side -m 'Merge upstream fixture'
  source=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" checkout -q integration
  commit_file "$repo" fork.txt fork 'Fork fixture'
  pinned git -C "$repo" merge -q --no-ff upstream-base -m 'Previous integration fixture'
  git -C "$repo" branch main
  pinned git -C "$repo" merge -q --no-ff upstream-source -m 'Integration fixture'
  genuine=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" branch feature main
  git -C "$repo" remote add origin https://github.com/acme/widgets.git
  git -C "$repo" remote add upstream https://github.com/acme/upstream.git
  cp "$CFG/upstream" "$TMP_ROOT/upstream.saved" 2>/dev/null || : >"$TMP_ROOT/upstream.saved"
  printf 'acme/upstream\n' >"$CFG/upstream"
  export FM_TEST_INTEGRATION_REPO="$repo"
  # This API fixture derives every ancestry response from the real Git graph,
  # independently of the gate's eligibility decision. No network is used.
  cat >"$FAKEBIN/gh" <<'SH'
#!/usr/bin/env bash
repo=$FM_TEST_INTEGRATION_REPO
if [ "$1 $2 $3 $4 $5 $6 $7 $8 $9" = 'pr view integration --repo github.com/acme/widgets --json number --jq .number' ]; then
  printf '3\n'
  exit 0
fi
[ "$1 $2 $3" = 'api --hostname github.com' ] || exit 1
case "$4" in
repos/acme/widgets/pulls/3) printf 'main\t%s\tacme/widgets\n' "$(git -C "$repo" rev-parse integration)"; exit ;;
repos/acme/widgets/pulls/4) printf 'main\t%s\tacme/another-fork\n' "$(git -C "$repo" rev-parse integration)"; exit ;;
repos/acme/widgets/compare/*) range=${4#repos/acme/widgets/compare/} ;;
repos/acme/upstream/compare/*) range=${4#repos/acme/upstream/compare/} ;;
*) exit 1 ;;
esac
range=${range%%\?*}
base=${range%%...*}
head=${range#*...}
case "$4" in repos/acme/upstream/*) [ "$head" != main ] || head=upstream-source ;; esac
base=$(git -C "$repo" rev-parse --verify "$base^{commit}" 2>/dev/null) || exit 1
head=$(git -C "$repo" rev-parse --verify "$head^{commit}" 2>/dev/null) || exit 1
if [ "$base" = "$head" ]; then status=identical
elif git -C "$repo" merge-base --is-ancestor "$base" "$head"; then status=ahead
elif git -C "$repo" merge-base --is-ancestor "$head" "$base"; then status=behind
else status=diverged
fi
case "$6" in
.status) printf '%s\n' "$status" ;;
*base_commit.sha*) printf '%s\t%s\n' "$status" "$base" ;;
*select*)
  for commit in $(git -C "$repo" rev-list --reverse --merges "$head" --not "$base"); do
    git -C "$repo" show -s --format='%H %P' "$commit" | awk 'NF == 3 { print $1 "\t" $2 "\t" $3 }'
  done
  ;;
*)
  for commit in $(git -C "$repo" rev-list --reverse "$head" --not "$base"); do
    git -C "$repo" show -s --format='%H %P' "$commit" | awk 'NF >= 2 { print $1 "\t" $2 }'
  done
  ;;
esac
SH
  chmod +x "$FAKEBIN/gh"
  printf '%s\n' "$FAKEBIN/gh" >"$CFG/gh"
  # About 5000 characters, with the full recorded parent SHA and a tail marker
  # proving the semantic judge receives the entire expanded description.
  printf 'Upstream source %s\n' "$source" >"$body"
  printf '%*s\n' 4944 '' | tr ' ' x >>"$body"
  printf 'Tail review marker.\n' >>"$body"
  out=$(cd "$repo" && FM_TEST_JUDGE_PROMPTS="$TMP_ROOT/integration-prompts" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" "$PRETOOL" --publish-only --claude --command "gh pr create --repo acme/widgets --base main --head integration --title Integration --body-file '$body'" 2>&1) || fail "integration create should pass: $out"
  assert_contains "$(cat "$TMP_ROOT/integration-prompts")" 'Tail review marker.' 'whole description reaches the judge'
  out=$(cd "$repo" && FM_CONFIG_OVERRIDE="$TMP_ROOT/config" "$PRETOOL" --publish-only --claude --command "gh pr edit https://github.com/acme/widgets/pull/3 --body-file '$body'" 2>&1) || fail "integration edit should pass: $out"
  out=$(cd "$repo" && FM_CONFIG_OVERRIDE="$TMP_ROOT/config" "$PRETOOL" --publish-only --claude --command "gh pr edit integration --repo acme/widgets --body-file '$body'" 2>&1) || fail "branch-selected integration edit should pass: $out"
  out=$(cd "$repo" && FM_CONFIG_OVERRIDE="$TMP_ROOT/config" "$PRETOOL" --publish-only --claude --command "gh pr edit --repo acme/widgets --body-file '$body'" 2>&1) || fail "current-branch integration edit should pass: $out"
  out=$(cd "$repo" && "$GATE" ci-text --config "$CFG" --dest acme/widgets --pr 3 --pr-upstream acme/upstream "body:$body" 2>&1) || fail "CI integration should pass: $out"
  out=$(cd "$repo" && FM_CI_PR_DEST=acme/widgets FM_CI_PR_NUMBER=3 FM_CI_PR_UPSTREAM=acme/upstream "$GATE" ci-text --config "$CFG" "body:$body" 2>&1) || fail "CI environment context should pass: $out"
  out=$(cd "$repo" && "$GATE" check-text --config "$CFG" --dest acme/widgets --pr-base main --pr-head feature "body:$body" 2>&1) && fail "non-integration body should refuse"
  assert_contains "$out" 'longer than 1500 characters' 'ordinary feature cap'
  # Advance real main after the merge. Its old tip remains on first-parent
  # history, and the original integration must remain eligible.
  git -C "$repo" checkout -q main
  commit_file "$repo" fork-next.txt next 'Advance fork fixture'
  out=$(cd "$repo" && "$GATE" check-text --config "$CFG" --dest acme/widgets --pr-base main --pr-head integration "body:$body" 2>&1) || fail "integration should remain eligible after main advances: $out"
  # A copied upstream-internal merge has an ancestor on main's second-parent
  # history, but its first parent is outside the fork's first-parent chain.
  git -C "$repo" branch -f integration upstream-source >/dev/null
  cp "$body" "$TMP_ROOT/genuine-body.md"
  sed "s/$source/$side/" "$TMP_ROOT/genuine-body.md" >"$body"
  out=$(cd "$repo" && "$GATE" check-text --config "$CFG" --dest acme/widgets --pr-base main --pr-head integration "body:$body" 2>&1) && fail "copied upstream merge must retain ordinary cap"
  assert_contains "$out" 'longer than 1500 characters' 'fork mainline ancestry required'
  git -C "$repo" branch -f integration "$genuine" >/dev/null
  cp "$TMP_ROOT/genuine-body.md" "$body"
  cp "$FAKEBIN/gh" "$FAKEBIN/gh.good"
  sed 's@repos/acme/upstream/compare/@repos/acme/unavailable/compare/@' "$FAKEBIN/gh.good" >"$FAKEBIN/gh"
  out=$(cd "$repo" && "$GATE" check-text --config "$CFG" --dest acme/widgets --pr-base main --pr-head integration "body:$body" 2>&1) && fail "unavailable ancestry should refuse"
  assert_contains "$out" 'longer than 1500 characters' 'unavailable ancestry cap'
  cp "$FAKEBIN/gh.good" "$FAKEBIN/gh"
  out=$(cd "$repo" && FM_CONFIG_OVERRIDE="$TMP_ROOT/config" "$PRETOOL" --publish-only --claude --command "gh pr edit https://github.com/acme/widgets/pull/3 --base \"\$TARGET_BASE\" --body-file '$body'" 2>&1) && fail "unreadable base must not qualify"
  out=$(cd "$repo" && "$GATE" check-text --config "$CFG" --dest acme/widgets --pr-base main --pr-head missing "body:$body" 2>&1) && fail "unverifiable head should refuse"
  assert_contains "$out" 'longer than 1500 characters' 'unverifiable cap'
  out=$(cd "$repo" && "$GATE" check-text --config "$CFG" --dest acme/widgets --pr-base develop --pr-head integration "body:$body" 2>&1) && fail "non-main base should refuse"
  out=$(cd "$repo" && "$GATE" ci-text --config "$CFG" --dest acme/widgets --pr 4 --pr-upstream acme/upstream "body:$body" 2>&1) && fail "cross-fork head should refuse"
  printf '%*s\n' 5000 '' | tr ' ' x >"$TMP_ROOT/unrecorded.md"
  out=$(cd "$repo" && "$GATE" check-text --config "$CFG" --dest acme/widgets --pr-base main --pr-head integration "body:$TMP_ROOT/unrecorded.md" 2>&1) && fail "unrecorded source should refuse"
  printf 'Upstream source %s\n' "$source" >"$body"
  printf '%*s\n' 5945 '' | tr ' ' x >>"$body"
  out=$(cd "$repo" && "$GATE" check-text --config "$CFG" --dest acme/widgets --pr-base main --pr-head integration "body:$body" 2>&1) && fail "6001 characters should refuse"
  assert_contains "$out" 'longer than 6000 characters' 'integration character cap'
  printf 'Upstream source %s\n' "$source" >"$body"
  for _ in $(seq 1 80); do printf '\n'; done >>"$body"
  out=$(cd "$repo" && "$GATE" check-text --config "$CFG" --dest acme/widgets --pr-base main --pr-head integration "body:$body" 2>&1) && fail "81 physical lines should refuse"
  assert_contains "$out" 'longer than 80 lines' 'integration line cap'
  # Both inclusive boundaries pass: 6000 non-newline characters in 80 lines.
  printf 'Upstream source %s\n' "$source" >"$body"
  printf '%*s\n' 5866 '' | tr ' ' x >>"$body"
  for _ in $(seq 1 78); do printf 'x\n'; done >>"$body"
  out=$(cd "$repo" && "$GATE" check-text --config "$CFG" --dest acme/widgets --pr-base main --pr-head integration "body:$body" 2>&1) || fail "inclusive integration limits should pass: $out"
  printf 'Upstream source %s\n%s\n' "$source" "$PRIVATE_TERM" >"$body"
  out=$(cd "$repo" && "$GATE" check-text --config "$CFG" --dest acme/widgets --pr-base main --pr-head integration "body:$body" 2>&1) && fail "integration denylist should refuse"
  assert_contains "$out" 'denylist rule' 'integration content scan'
  out=$(cd "$repo" && "$GATE" check-text --config "$CFG" --dest acme/widgets --pr-base main --pr-head integration "reply:$TMP_ROOT/unrecorded.md" 2>&1) && fail "integration context must not expand reply cap"
  assert_contains "$out" 'longer than 750 characters' 'reply cap retained'
  cp "$TMP_ROOT/upstream.saved" "$CFG/upstream"
  unset FM_TEST_INTEGRATION_REPO
  reset_trusted_gh
  pass "only verified fork-local integrations get the larger body cap, including after main advances"
}

# Replies may run to 5 lines and 750 characters, and the narrative rule
# matches the shapes of incident evidence, not the everyday words a tmux
# orchestrator's own changes use.
test_reply_limits_and_evidence_shapes() {
  local reply six long
  printf 'Teardown now checks the pane pid before it stops the worker.\nThe incident timeline in the docs is unchanged.\nTested with the tmux pane suite.\n' >"$TMP_ROOT/words.md"
  policy 'gh pr create --repo acme/widgets --title "Check the pane pid at teardown" --body-file words.md' \
    || fail "everyday words (pid, pane, tmux pane, timeline, incident) must pass: $POLICY_OUT"
  reply=$(printf 'line %s of the reply\n' 1 2 3 4 5)
  policy "gh pr comment 3 --repo acme/widgets --body '$reply'" || fail "a 5-line reply should pass: $POLICY_OUT"
  six=$(printf 'line %s of the reply\n' 1 2 3 4 5 6)
  policy "gh pr comment 3 --repo acme/widgets --body '$six'"
  [ $? -eq 2 ] || fail "a 6-line reply should be refused"
  assert_contains "$POLICY_OUT" "shape: a reply longer than 5 lines" "reply line finding"
  long=$(printf 'x%.0s' $(seq 1 751))
  policy "gh pr comment 3 --repo acme/widgets --body '$long'"
  [ $? -eq 2 ] || fail "a 751-character reply should be refused"
  assert_contains "$POLICY_OUT" "shape: a reply longer than 750 characters" "reply length finding"
  local evidence
  for evidence in 'killed pid 4242 first' 'PID=77 kept running' 'pane %12 hung' 'failed at 14:32 again' 'logged 2026-09-29T09:05:11Z'; do
    policy "gh pr comment 3 --repo acme/widgets --body '$evidence'"
    [ $? -eq 2 ] || fail "incident evidence must be refused: $evidence"
    assert_contains "$POLICY_OUT" "shape: incident evidence" "evidence finding for $evidence"
  done
  policy "gh pr comment 3 --repo acme/widgets --body 'the captain asked for it'"
  [ $? -eq 2 ] || fail "an operator-direction phrase must still be refused"
  assert_contains "$("$GATE" policy)" "Sensitive evidence never goes into the PR. The code can." "policy principle"
  pass "replies may run to 5 lines and 750 characters, and only evidence shapes and operator direction are refused"
}
test_git_refusals() {
  policy "git -c user.email=$LEAK_EMAIL commit -m x"
  [ $? -eq 2 ] || fail "git -c user.email should be refused"
  policy 'git commit --author="X <x@example.com>" -m x'
  [ $? -eq 2 ] || fail "git commit --author should be refused"
  policy 'GIT_AUTHOR_EMAIL=x@example.com git commit -m x'
  [ $? -eq 2 ] || fail "a GIT_AUTHOR_EMAIL assignment should be refused"
  policy 'git push --no-verify origin main'
  [ $? -eq 2 ] || fail "git push --no-verify should be refused"
  policy 'git commit -nm x'
  [ $? -eq 2 ] || fail "git commit -n should be refused"
  policy 'git -c core.hooksPath=/dev/null push origin main'
  [ $? -eq 2 ] || fail "a core.hooksPath override should be refused"
  policy 'git config user.email x@example.com'
  [ $? -eq 2 ] || fail "git config user.email <value> should be refused"
  policy 'git config user.email' || fail "reading git config user.email must pass"
  policy 'git log --author=someone -n 3' || fail "git log --author and -n must pass"
  policy 'git commit -m "fix author parsing"' || fail "an ordinary commit must pass"
  pass "git identity overrides and hook bypasses are refused while reads and ordinary commits pass"
}

# --- S4 CI checks ---------------------------------------------------------------------

test_ci_commits_and_text() {
  local repo base out
  repo="$TMP_ROOT/ci"
  fm_git_init_commit "$repo" >/dev/null
  base=$(git -C "$repo" rev-parse HEAD)
  mkdir -p "$repo/tests" "$repo/docs"
  printf 'id=%s\n' 1b4e28ba-2fa1-11d2-883f-0016d3cca427 >"$repo/tests/fixture.test.sh"
  git -C "$repo" add tests/fixture.test.sh
  pinned git -C "$repo" commit -q -m 'add fixture'
  out=$(cd "$repo" && "$GATE" ci-commits --base "$base" --head HEAD --identity-email "$PIN_EMAIL" 2>&1) \
    || fail "a pinned commit with a test-fixture uuid should pass CI: $out"
  printf 'device %s\n' 1b4e28ba-2fa1-11d2-883f-0016d3cca427 >"$repo/docs/device.md"
  git -C "$repo" add docs/device.md
  pinned git -C "$repo" commit -q -m 'add device'
  out=$(cd "$repo" && "$GATE" ci-commits --base "$base" --head HEAD --identity-email "$PIN_EMAIL" 2>&1) \
    && fail "a device-id-shaped uuid outside tests should fail CI"
  assert_contains "$out" "generic rule device-id" "device id finding"
  git -C "$repo" reset -q --hard HEAD~1
  printf 'y\n' >"$repo/y"
  git -C "$repo" add y
  unpinned git -C "$repo" -c user.name=L -c user.email="$LEAK_EMAIL" commit -q -m y
  out=$(cd "$repo" && "$GATE" ci-commits --base "$base" --head HEAD 2>&1) \
    && fail "a private-address commit should fail CI even without the identity variable"
  assert_contains "$out" "author email is not the pinned identity" "CI identity finding"
  printf 'Fixes retries.\n\n%s\n' "$SESSION_URL" >"$TMP_ROOT/pr-body.txt"
  out=$("$GATE" ci-text "$TMP_ROOT/pr-body.txt" 2>&1) && fail "a session link in PR text should fail CI"
  assert_contains "$out" "session-link" "CI text finding"
  printf 'Fixes retries.\n' >"$TMP_ROOT/pr-body.txt"
  "$GATE" ci-text "$TMP_ROOT/pr-body.txt" >/dev/null 2>&1 || fail "clean PR text should pass CI"
  pass "CI checks refuse non-noreply identities, device ids outside tests, and session links in PR text"
}

# The PR 119 upstream sync landed as a squash, so that one commit's message
# carries upstream's own co-author trailers. The exemption is keyed to its
# exact id, never the trailer contents: the same message on any other commit
# is still refused, and identity and content checks still run beside it.
test_squash_sync_trailer_exemption_is_exact_sha() {
  local repo out
  local exempt=58bfd65550e9fda41b06c06293353c2702b1d26d
  local parent=4c022935d275c949c686afdf78b44ecf44a81913
  repo="$TMP_ROOT/exempt-squash-sync"
  fm_git_init_commit "$repo" >/dev/null
  git -C "$repo" fetch -q "$ROOT" "$exempt" || fail "this checkout must hold the exempt sync commit"
  out=$(cd "$repo" && "$GATE" ci-commits --base "$parent" --head "$exempt" 2>&1) \
    || fail "the exempt squash sync commit must pass ci-commits: $out"
  git -C "$repo" checkout -q -b copied-trailers "$parent"
  printf 'x\n' >"$repo/x"
  git -C "$repo" add x
  git -C "$repo" show -s --format=%B "$exempt" |
    pinned git -C "$repo" -c core.hooksPath=/dev/null commit -q -F - || fail "copied-message commit failed"
  [ "$(git -C "$repo" rev-parse HEAD)" != "$exempt" ] || fail "the copied commit must not share the exempt id"
  out=$(cd "$repo" && "$GATE" ci-commits --base "$parent" --head HEAD 2>&1) \
    && fail "the same trailers on a different commit must be refused"
  assert_contains "$out" "trailer email is not the pinned identity" "copied trailers finding"
  git -C "$repo" checkout -q -b leaks "$exempt"
  printf 'see %s\n' "$SESSION_URL" >"$repo/note.md"
  git -C "$repo" add note.md
  unpinned git -C "$repo" -c user.name=Leak -c user.email="$LEAK_EMAIL" -c core.hooksPath=/dev/null commit -q -m 'notes' \
    || fail "leak commit failed"
  out=$(cd "$repo" && "$GATE" ci-commits --base "$parent" --head HEAD 2>&1) \
    && fail "a bad identity and a generic-rule hit beside the exemption must be refused"
  assert_contains "$out" "author email is not the pinned identity" "author check still runs"
  assert_contains "$out" "generic rule session-link" "content scan still runs"
  assert_not_contains "$out" "commit 58bfd65550e9" "the exempt commit contributes no findings"
  pass "only the exact squashed sync commit's upstream trailers are exempt; every other check still runs"
}

test_policy_text() {
  local out
  out=$("$GATE" policy)
  assert_contains "$out" "No session or transcript links." "policy text"
  assert_contains "$out" "Purpose: never write sensitive information into a public repository" "policy purpose"
  assert_contains "$out" "stays public permanently" "policy permanence"
  pass "policy prints the public-text policy"
}

# The per-task gh shim Codex and OpenCode workers get on PATH
# (bin/fm-gh-worker-guard.sh): the policy decides the exact argv, a refusal
# never reaches the real gh, an allowed write and a read reach it unchanged.
test_worker_gh_shim() {
  local guard="$TMP_ROOT/worker-gh-guard" realdir="$TMP_ROOT/worker-real-gh" out marker="$TMP_ROOT/worker-gh-ran" envf="$TMP_ROOT/worker-gh-env"
  mkdir -p "$realdir"
  cat >"$realdir/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FM_TEST_RAN"
printf 'real gh ran\n'
SH
  chmod +x "$realdir/gh"
  "$ROOT/bin/fm-gh-worker-guard.sh" install "$guard" || fail "shim install failed"
  [ -x "$guard/gh" ] || fail "shim install must leave an executable gh"
  printf 'Adds a retry to the fetcher.\n' >"$TMP_ROOT/body-clean.md"
  printf 'Built for %s.\n' "$PRIVATE_TERM" >"$TMP_ROOT/body-leak.md"
  shim() {
    (cd "$TMP_ROOT" && PATH="$guard:$realdir:$PATH" FM_TEST_RAN="$marker" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" gh "$@" 2>&1)
  }
  rm -f "$marker"
  out=$(shim pr comment 3 --repo acme/widgets --body-file body-leak.md) && fail "a private-term comment must be refused: $out"
  assert_contains "$out" "fm-gh-worker-guard: REFUSED" "shim refusal prefix"
  [ ! -e "$marker" ] || fail "a refused write must not reach the real gh"
  out=$(shim pr create --title t --body x) && fail "a create without --repo must be refused: $out"
  assert_contains "$out" "gh-no-repo" "shim carries the policy reason"
  [ ! -e "$marker" ] || fail "a refused create must not reach the real gh"
  out=$(shim pr comment 3 --repo acme/widgets --body-file body-clean.md) || fail "a clean comment must pass: $out"
  assert_contains "$out" "real gh ran" "allowed write output"
  assert_equals "pr comment 3 --repo acme/widgets --body-file body-clean.md" "$(cat "$marker")" "allowed write argv"
  rm -f "$marker"
  out=$(shim pr view 3 --json title) || fail "a read must pass: $out"
  assert_equals "pr view 3 --json title" "$(cat "$marker")" "read argv"
  rm -f "$marker"
  # Only the runtimes the shim and its checker need, so the lookup itself
  # finds no gh rather than an interpreter failing first.
  local shim_tools="$TMP_ROOT/worker-gh-tools" tool
  mkdir -p "$shim_tools"
  for tool in bash env node dirname jq; do
    ln -sf "$(command -v "$tool")" "$shim_tools/$tool"
  done
  out=$(cd "$TMP_ROOT" && PATH="$guard:$shim_tools" FM_TEST_RAN="$marker" "$guard/gh" pr view 3 2>&1)
  [ $? -eq 127 ] || fail "no real gh outside the guard must exit 127: $out"
  assert_contains "$out" "no gh found on PATH outside" "missing gh diagnostic"
  # A file name ending in a newline is checked and passed as that exact name.
  printf 'Built for %s.\n' "$PRIVATE_TERM" >"$TMP_ROOT/body-clean.md"$'\n'
  out=$(shim pr comment 3 --repo acme/widgets --body-file "body-clean.md"$'\n') && fail "a newline-suffixed leaking file must be refused: $out"
  [ ! -e "$marker" ] || fail "a refused newline-suffixed write must not reach the real gh"
  out=$(PATH="/usr/bin:$guard:/bin" "$ROOT/bin/fm-gh-worker-guard.sh" env-file "$guard" "$envf" 2>&1) || fail "env-file failed: $out"
  out=$(PATH="/usr/bin:$guard:/bin" bash -c '. "$1"; printf "%s" "$PATH"' _ "$envf")
  assert_equals "$(cd "$guard" && pwd -P):/usr/bin:/bin" "$out" "env-file puts the guard first exactly once"
  pass "worker gh shim refuses checked writes before the real gh, passes allowed writes and reads"
}

# Runtime subprocesses use exact stdin bytes, not a shell command's preview.
test_runtime_stdin_adapter() {
  local body="$TMP_ROOT/runtime-body" out marker="$TMP_ROOT/runtime-received"
  cat >"$FAKEBIN/real-gh" <<'SH'
#!/usr/bin/env bash
[ -z "${FM_TEST_ARGV:-}" ] || printf '%s\0' "$@" >"$FM_TEST_ARGV"
[ -z "${FM_TEST_HOST_RECEIVED:-}" ] || printf '%s' "${GH_HOST:-}" >"$FM_TEST_HOST_RECEIVED"
if [ -n "${FM_TEST_RECEIVED:-}" ]; then
  cat >"$FM_TEST_RECEIVED"
else
  printf 'read passed\n'
fi
SH
  chmod +x "$FAKEBIN/real-gh"
  printf 'Fix handling.\r\nExact bytes without final newline.' >"$body"
  out=$(FM_TEST_RECEIVED="$marker" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" pr create --repo acme/widgets --title Fix --body-file - <"$body" 2>&1) || fail "stdin adapter should pass: $out"
  cmp -s "$body" "$marker" || fail "stdin bytes changed after review"
  rm -f "$marker"
  local host_file="$TMP_ROOT/runtime-host"
  out=$(GH_HOST=enterprise.example.invalid FM_TEST_HOST_RECEIVED="$host_file" FM_TEST_RECEIVED="$marker" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" issue create --repo acme/widgets --title Fix --body-file - <"$body" 2>&1) || fail "checked writes must pin host: $out"
  assert_equals github.com "$(cat "$host_file")" 'checked write host'
  cmp -s "$body" "$marker" || fail "host pin changed checked stdin"
  rm -f "$marker"
  out=$(GH_HOST=enterprise.example.invalid FM_PUBLISH_EXEC_BLOCK=1 FM_TEST_HOST_RECEIVED="$host_file" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" pr view 3 --repo acme/widgets) || fail "read host environment must remain unchanged"
  assert_equals enterprise.example.invalid "$(cat "$host_file")" 'read host environment'
  printf '%s\n' "$PRIVATE_TERM" >"$body"
  out=$(FM_TEST_RECEIVED="$marker" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" pr edit 3 --repo acme/widgets --body-file=- <"$body" 2>&1) && fail "private stdin body must refuse"
  [ ! -e "$marker" ] || fail "refused bytes reached gh"
  assert_no_secret_echo "$out" 'stdin refusal'
  printf 'Fix handling.\n' >"$body"
  out=$(FM_PUBLISH_EXEC_BLOCK=1 FM_TEST_RECEIVED="$marker" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" pr create --repo acme/widgets --title Fix --body-file - <"$body" 2>&1) && fail "independent write block must refuse"
  [ ! -e "$marker" ] || fail "blocked gh executed"
  out=$(FM_PUBLISH_EXEC_BLOCK=1 node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" pr view 3 --repo acme/widgets) || fail "read must pass"
  assert_contains "$out" 'read passed' 'runtime read'
  out=$(FM_PUBLISH_EXEC_BLOCK=1 node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" api --method=GET repos/acme/widgets) || fail "API read must pass"
  assert_contains "$out" 'read passed' 'runtime API read'
  out=$(FM_PUBLISH_EXEC_BLOCK=1 FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" api --method=POST repos/acme/widgets/issues -f title=Example -f body=Example 2>&1) && fail "API write block must refuse"
  assert_contains "$out" 'GitHub writes blocked' 'runtime API write'
  node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" repo fork acme/widgets >/dev/null 2>&1 && fail "unsupported runtime write must refuse"
  local flag argv_file="$TMP_ROOT/runtime-argv" expected="$TMP_ROOT/runtime-expected" repo_args=()
  for flag in --repo -R --repo=acme/widgets -Racme/widgets -R=acme/widgets; do
    repo_args=("$flag")
    case "$flag" in --repo | -R) repo_args+=(acme/widgets) ;; esac
    out=$(FM_PUBLISH_EXEC_BLOCK=1 FM_TEST_ARGV="$argv_file" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" "${repo_args[@]}" pr view 3) || fail "inherited repo read must pass: $out"
    printf '%s\0' "${repo_args[@]}" pr view 3 >"$expected"
    cmp -s "$expected" "$argv_file" || fail "inherited read argv changed"
    out=$(FM_PUBLISH_EXEC_BLOCK=1 node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" pr "${repo_args[@]}" view 3) || fail "repo flags before verb must pass: $out"
    printf 'Exact inherited stdin.\r\nNo final newline.' >"$body"
    out=$(FM_TEST_RECEIVED="$marker" FM_TEST_ARGV="$argv_file" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" "${repo_args[@]}" pr create --title Fix --body-file - <"$body" 2>&1) || fail "inherited stdin create must pass: $out"
    cmp -s "$body" "$marker" || fail "inherited stdin bytes changed"
    printf '%s\0' "${repo_args[@]}" pr create --title Fix --body-file - >"$expected"
    cmp -s "$expected" "$argv_file" || fail "inherited create argv changed"
    rm -f "$marker"
    out=$(FM_PUBLISH_EXEC_BLOCK=1 FM_TEST_RECEIVED="$marker" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" "${repo_args[@]}" pr create --title Fix --body-file - <"$body" 2>&1) && fail "inherited create must honor write block"
    assert_contains "$out" 'GitHub writes blocked' 'inherited write classification'
    [ ! -e "$marker" ] || fail "blocked inherited create executed"
    printf '%s\n' "$PRIVATE_TERM" >"$body"
    out=$(FM_TEST_RECEIVED="$marker" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" pr "${repo_args[@]}" edit 3 --body-file=- <"$body" 2>&1) && fail "inherited private stdin edit must refuse"
    assert_contains "$out" denylist 'inherited edit scan'
    [ ! -e "$marker" ] || fail "private inherited body reached gh"
    node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" "${repo_args[@]}" repo fork acme/widgets >/dev/null 2>&1 && fail "inherited unsupported write must refuse"
  done
  node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" --unknown pr view 3 >/dev/null 2>&1 && fail "unknown leading flag must refuse"
  node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" --repo >/dev/null 2>&1 && fail "missing inherited repo must refuse"
  local invocation case_args=()
  for invocation in 'pr comment 3' 'pr review 3 --comment' 'pr merge 3 --squash' 'issue create --title Fix' 'issue edit 3' 'issue comment 3' 'release create v1' 'release edit v1'; do
    read -r -a case_args <<<"$invocation"
    flag=--body-file
    case "$invocation" in release*) flag=--notes-file ;; esac
    printf 'Exact supported stdin.\r\nNo final newline.' >"$body"
    out=$(FM_TEST_RECEIVED="$marker" FM_TEST_ARGV="$argv_file" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" "${case_args[@]}" --repo acme/widgets "$flag=-" <"$body" 2>&1) || fail "supported stdin invocation must pass: $invocation: $out"
    cmp -s "$body" "$marker" || fail "supported stdin bytes changed: $invocation"
    printf '%s\0' "${case_args[@]}" --repo acme/widgets "$flag=-" >"$expected"
    cmp -s "$expected" "$argv_file" || fail "supported stdin argv changed: $invocation"
    rm -f "$marker"
    printf '%s\n' "$PRIVATE_TERM" >"$body"
    out=$(FM_TEST_RECEIVED="$marker" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" "${case_args[@]}" --repo acme/widgets -F- <"$body" 2>&1) && fail "supported stdin private body must refuse: $invocation"
    assert_contains "$out" denylist 'supported stdin content scan'
    [ ! -e "$marker" ] || fail "private supported stdin reached gh"
    printf 'Fix handling.\n' >"$body"
    out=$(FM_PUBLISH_EXEC_BLOCK=1 FM_TEST_RECEIVED="$marker" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/real-gh" "${case_args[@]}" --repo acme/widgets -F - <"$body" 2>&1) && fail "supported stdin must honor independent block: $invocation"
    assert_contains "$out" 'GitHub writes blocked' 'supported stdin write block'
    [ ! -e "$marker" ] || fail "blocked supported stdin reached gh"
  done
  pass "runtime gh snapshots and checks exact stdin, preserves reads, and refuses unsupported or blocked writes"
}

no_mistakes_body_fixture() {
  local body=$1 head=$2
  printf 'public acme/upstream\n' >>"$CFG/allowlist"
  printf 'acme/upstream acme/widgets contrib/fixture\n' >"$CFG/no-mistakes-submissions"
  export FM_TEST_ATTESTED_HEAD="$head"
  cat >"$FAKEBIN/gh" <<'SH'
#!/usr/bin/env bash
if [ "$*" = 'pr view contrib/fixture --repo acme/upstream --json number --jq .number' ]; then printf '3\n'; exit 0; fi
[ "$1 $2 $3" = 'api --hostname github.com' ] || exit 1
case "$4" in
repos/acme/widgets) printf '{"fork":true,"private":false,"full_name":"acme/widgets","parent":{"full_name":"acme/upstream"}}\n' ;;
repos/acme/widgets/git/ref/heads/contrib/fixture) printf '{"object":{"type":"commit","sha":"%s"}}\n' "${FM_TEST_FORK_HEAD:-$FM_TEST_ATTESTED_HEAD}" ;;
repos/acme/upstream/pulls/3) printf '{"base":{"ref":"main"},"head":{"repo":{"full_name":"acme/widgets"},"ref":"contrib/fixture","sha":"%s"},"body":%s}\n' "${FM_TEST_PR_HEAD:-$FM_TEST_ATTESTED_HEAD}" "${FM_TEST_PR_BODY:-null}" ;;
*) exit 1 ;;
esac
SH
  chmod +x "$FAKEBIN/gh"
  printf '%s\n' "$FAKEBIN/gh" >"$CFG/gh"
  {
    printf 'Technical test results.\n\n## Pipeline\n'
    printf 'Updates from [git push no-mistakes](https://github.com/kunchenguid/no-mistakes)\n'
    printf '<!-- no-mistakes-pipeline-attestation:v1 {"head_sha":"%s","steps":[{"step":"review","status":"completed"},{"step":"test","status":"completed"},{"step":"document","status":"completed"}]} -->\n' "$head"
    local i=0
    while [ "$i" -lt 100 ]; do printf 'Targeted fixture test passed with expected output.\n'; i=$((i + 1)); done
  } >"$body"
}

test_no_mistakes_body_scope() {
  local body="$TMP_ROOT/attestation.md" out head
  head=$(printf '%040d' 7)
  no_mistakes_body_fixture "$body" "$head"
  out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr-base main --pr-head acme:contrib/fixture "body:$body" 2>&1) || fail "scoped generated body should pass: $out"
  out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr 3 "body:$body" 2>&1) || fail "live PR edit should qualify: $out"
  local generated="$TMP_ROOT/generated-body.md" received="$TMP_ROOT/generated-received.md"
  local prompts="$TMP_ROOT/generated-prompts" original_marker
  {
    # Redacted structural reproduction of the generated upstream body:
    # raw lab evidence is private even when the semantic judge allows it.
    cat <<'BODY'
## Intent

The operator requested a fixture change.

## What Changed

The retry condition now preserves the expected exit code.

## Risk Assessment

The fixture change has a bounded effect.

## Testing

Private run fixture-run, elapsed 2m50s.

<details>
<summary>Evidence: fixture lab transcript</summary>

```text
=== partial
WATCHER DOWN - SUPERVISION IS OFF
1 task(s) in flight; last beat: never, grace 300s.
config-push: ~/dev/example-contrib/tmp/lab.fixture -> live homes
secondmate example (example-host:/example/home):
  pushed: config/example
exit=1 sends=1 marker=example.pending
```
</details>
- Outcome: across 2 runs (2m50s)
BODY
    sed -n '3,5p' "$body"
    printf '\n<details>Private pipeline transcript</details>\n'
  } >"$generated"
  original_marker=$(grep '^<!-- no-mistakes-pipeline-attestation:' "$generated")
  cat >"$FAKEBIN/generated-gh" <<'SH'
#!/usr/bin/env bash
if [ "$1" = api ]; then exec "$(dirname "$0")/gh" "$@"; fi
printf '%s' "${GH_HOST:-}" >"$FM_TEST_GENERATED_HOST"
cat >"$FM_TEST_GENERATED_RECEIVED"
SH
  chmod +x "$FAKEBIN/generated-gh"
  local host="$TMP_ROOT/generated-host"
  out=$(FM_TEST_JUDGE_PROMPTS="$prompts" FM_TEST_GENERATED_HOST="$host" FM_TEST_GENERATED_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/generated-gh" --repo acme/upstream pr create --base main --head acme:contrib/fixture --title 'Correct retry handling' --body-file - <"$generated" 2>&1) || fail "generated stdin must normalize before the gate: $out"
  assert_contains "$(cat "$received")" 'The retry condition now preserves the expected exit code.' 'completed change retained'
  assert_contains "$(cat "$received")" '| test | completed |' 'completion retained'
  assert_contains "$(cat "$received")" 'not a claim that every scenario passed' 'completion is not success'
  assert_equals "$original_marker" "$(grep '^<!-- no-mistakes-pipeline-attestation:' "$received")" 'attestation bytes preserved'
  assert_equals github.com "$(cat "$host")" 'generated write host'
  if grep -Eq 'operator requested|fixture-run|2m50s|Private pipeline transcript|WATCHER DOWN|example-contrib|example-host|last beat:|marker=example|Evidence: fixture' "$received"; then fail "private display narrative survived normalization"; fi
  assert_contains "$(cat "$prompts")" 'The retry condition now preserves the expected exit code.' 'judge sees retained change'
  if grep -Eq 'operator requested|fixture-run|2m50s|Private pipeline transcript|WATCHER DOWN|example-contrib|example-host|last beat:|marker=example|Evidence: fixture' "$prompts"; then fail "judge received the unsanitized body"; fi
  rm -f "$received"
  out=$(FM_TEST_GENERATED_HOST="$host" FM_TEST_GENERATED_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/generated-gh" pr create --repo acme/upstream --base main --head acme:contrib/other --title Fix --body-file=- <"$generated" 2>&1) && fail "unapproved oversized body must retain ordinary limits"
  [ ! -e "$received" ] || fail "unapproved oversized body reached gh"
  {
    printf '## Intent\n\nThe operator requested a fixture change.\n\n## What Changed\n\nThe retry condition now preserves the expected exit code.\n\n## Pipeline\nUpdates from [git push no-mistakes](https://github.com/kunchenguid/no-mistakes)\n%s\n' "$original_marker"
  } >"$generated.short"
  out=$(FM_TEST_GENERATED_HOST="$host" FM_TEST_GENERATED_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/generated-gh" pr create --repo acme/upstream --base main --head acme:contrib/other --title Fix --body-file=- <"$generated.short" 2>&1) || fail "ordinary body should retain its normal policy checks: $out"
  cmp -s "$generated.short" "$received" || fail "unapproved body was normalized"
  rm -f "$received"
  out=$(FM_PUBLISH_EXEC_BLOCK=1 FM_TEST_GENERATED_HOST="$host" FM_TEST_GENERATED_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/generated-gh" pr edit 3 --repo acme/upstream --body-file=- <"$generated" 2>&1) && fail "normalized edit must honor write block"
  assert_contains "$out" 'GitHub writes blocked' 'normalized write block'
  [ ! -e "$received" ] || fail "blocked normalized body reached gh"
  sed "s/The retry condition/$PRIVATE_TERM/" "$generated" >"$generated.bad"
  out=$(FM_TEST_GENERATED_HOST="$host" FM_TEST_GENERATED_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/generated-gh" pr create --repo acme/upstream --base main --head acme:contrib/fixture --title Fix --body-file - <"$generated.bad" 2>&1) && fail "normalized changed text must still pass the denylist"
  assert_contains "$out" denylist 'normalized retained text scan'
  [ ! -e "$received" ] || fail "private normalized body reached gh"
  local unsafe
  # shellcheck disable=SC2088 # literal synthetic home-relative path, never expand it
  for unsafe in 'WATCHER DOWN - SUPERVISION IS OFF' '~/dev/example-contrib/lab.fixture' 'elapsed 2m50s' '```text' '01AAAAAAAAAAAAAAAAAAAAAAAA'; do
    sed "s|The retry condition now preserves the expected exit code.|$unsafe|" "$generated" >"$generated.unsafe"
    out=$(FM_TEST_GENERATED_HOST="$host" FM_TEST_GENERATED_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/generated-gh" pr create --repo acme/upstream --base main --head acme:contrib/fixture --title Fix --body-file - <"$generated.unsafe" 2>&1) && fail "unsafe retained summary must refuse deterministically"
    assert_contains "$out" 'generated body has unsafe evidence' 'unsafe summary refuses before semantic judge'
    [ ! -e "$received" ] || fail "unsafe summary reached gh"
  done
  sed 's/"head_sha"/"run_id":"fixture-run","head_sha"/' "$generated" >"$generated.unsafe"
  out=$(FM_TEST_GENERATED_HOST="$host" FM_TEST_GENERATED_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/generated-gh" pr create --repo acme/upstream --base main --head acme:contrib/fixture --title Fix --body-file - <"$generated.unsafe" 2>&1) && fail "private immutable attestation metadata must refuse"
  assert_contains "$out" 'generated body has unsafe evidence' 'private marker metadata refuses without rewriting marker'
  [ ! -e "$received" ] || fail "private marker metadata reached gh"
  # The marker is retained byte-for-byte, so its decoded JSON must contain
  # only the documented public schema, even if unknown fields look harmless.
  local metadata_case
  for metadata_case in execution-id escaped-path escaped-key step-extra live-extra live-path live-count; do
    FM_TEST_METADATA_CASE="$metadata_case" node --input-type=module - "$generated" "$generated.metadata" <<'JS'
import { readFileSync, writeFileSync } from "node:fs";
const [source, target] = process.argv.slice(2);
const body = readFileSync(source, "utf8");
const match = /<!-- no-mistakes-pipeline-attestation:v1 ([\s\S]*?) -->/.exec(body);
const a = JSON.parse(match[1]);
switch (process.env.FM_TEST_METADATA_CASE) {
  case "execution-id": a.execution_id = "fixture-execution"; break;
  case "escaped-path": a.notes = "/home/example/private-fixture"; break;
  case "escaped-key": a.execution_id = "fixture-execution"; break;
  case "step-extra": a.steps[0].execution_id = "fixture-execution"; break;
  case "live-extra": a.live_validation = { verdict: "go", live: 1, total: 1, notes: "fixture" }; break;
  case "live-path": a.live_validation = { verdict: "/home/example/private-fixture", live: 1, total: 1 }; break;
  case "live-count": a.live_validation = { verdict: "go", live: 2, total: 1 }; break;
}
// Force literal JSON escapes to reproduce scans that inspect raw bytes only.
let json = JSON.stringify(a).replaceAll("/", "\\u002f");
if (process.env.FM_TEST_METADATA_CASE === "escaped-key") json = json.replace("execution_id", "execution\\u005fid");
writeFileSync(target, body.replace(match[1], () => json));
JS
    out=$(FM_TEST_GENERATED_HOST="$host" FM_TEST_GENERATED_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/generated-gh" pr create --repo acme/upstream --base main --head acme:contrib/fixture --title Fix --body-file - <"$generated.metadata" 2>&1) && fail "nonpublic attestation metadata must refuse: $metadata_case"
    assert_contains "$out" 'generated body has unsafe evidence' 'decoded public metadata schema'
    [ ! -e "$received" ] || fail "nonpublic metadata reached gh"
  done
  node --input-type=module - "$generated" "$generated.metadata" <<'JS'
import { readFileSync, writeFileSync } from "node:fs";
const [source, target] = process.argv.slice(2);
const body = readFileSync(source, "utf8");
const match = /<!-- no-mistakes-pipeline-attestation:v1 ([\s\S]*?) -->/.exec(body);
const a = JSON.parse(match[1]);
a.live_validation = { verdict: "inconclusive", live: 0, total: 4 };
// Encoded public enum values still belong to the supported schema.
const json = JSON.stringify(a).replace('"review"', '"\\u0072eview"');
writeFileSync(target, body.replace(match[1], () => json));
JS
  out=$(FM_TEST_GENERATED_HOST="$host" FM_TEST_GENERATED_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/generated-gh" pr create --repo acme/upstream --base main --head acme:contrib/fixture --title Fix --body-file - <"$generated.metadata" 2>&1) || fail "decoded public metadata must pass: $out"
  assert_equals "$(grep '^<!-- no-mistakes-pipeline-attestation:' "$generated.metadata")" "$(grep '^<!-- no-mistakes-pipeline-attestation:' "$received")" 'encoded public marker remains unchanged'
  assert_contains "$(cat "$received")" 'Live validation: inconclusive; 0 of 4' 'honest decoded validation counts'
  rm -f "$received"
  out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr-base main --pr-head acme:contrib/other "body:$body" 2>&1) && fail "unapproved branch must retain ordinary limits"
  out=$(FM_TEST_ATTESTED_HEAD=$(printf '%040d' 8) "$GATE" check-text --config "$CFG" --dest acme/upstream --pr-base main --pr-head acme:contrib/fixture "body:$body" 2>&1) && fail "stale attestation must refuse"
  printf '%s\n' "$PRIVATE_TERM" >>"$body"
  out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr-base main --pr-head acme:contrib/fixture "body:$body" 2>&1) && fail "extended body must retain literal scan"
  assert_contains "$out" 'denylist' 'generated body literal scan'
  assert_no_secret_echo "$out" 'generated body refusal'
  sed '$d' "$body" >"$body.clean"
  mv "$body.clean" "$body"
  sed 's/"completed"/"skipped"/g' "$body" >"$body.bad"
  out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr-base main --pr-head acme:contrib/fixture "body:$body.bad" 2>&1) && fail "incomplete required steps must refuse"
  if [ "$REAL_GITLEAKS" = 1 ]; then
    printf 'token = "ghp_%s"\n' "$(printf 'Z%.0s' $(seq 1 16))9a8b7c6d5e4f3a2b1c0d" >>"$body"
    out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr-base main --pr-head acme:contrib/fixture "body:$body" 2>&1) && fail "generated secrets must refuse"
    assert_contains "$out" 'gitleaks' 'generated secret scan'
  fi
  printf 'bad row\n' >"$CFG/no-mistakes-submissions"
  out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr-base main --pr-head acme:contrib/fixture "body:$body" 2>&1) && fail "malformed scope must refuse"
  assert_contains "$out" 'malformed no-mistakes-submissions' 'scope format'
  rm -f "$CFG/no-mistakes-submissions"
  reset_trusted_gh
  pass "generated body exception binds destination, fork, branch, head and required steps while retaining literal and secret checks"
}

test_no_mistakes_followup_body() {
  local body="$TMP_ROOT/followup-body.md" helper="$ROOT/bin/fm-no-mistakes-body.mjs"
  local out head next prior exception_rc refresh_rc rc row step scenario current
  head=$(printf '%040d' 7)
  next=$(printf '%040d' 8)
  no_mistakes_body_fixture "$body" "$head"
  { printf '## What Changed\n\nThe retry condition preserves the expected exit code.\n'; sed '1d' "$body"; } >"$body.generated"
  body="$body.generated"
  sed -e 's/{"step":"test","status":"completed"}/{"step":"test","status":"completed","override_reason":"Live validation was inconclusive."}/' \
    -e 's/]} -->/],"live_validation":{"verdict":"inconclusive","live":0,"total":4}} -->/' "$body" >"$body.exception"
  printf 'acme/upstream acme/widgets contrib/fixture\n' >"$CFG/no-mistakes-test-exceptions"
  out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr 3 "body:$body.exception" 2>&1)
  exception_rc=$?
  prior=$(node --input-type=module - "$body" <<'JS'
import { readFileSync } from "node:fs";
process.stdout.write(JSON.stringify(readFileSync(process.argv[2], "utf8")));
JS
  )
  sed "s/$head/$next/" "$body" >"$body.next"
  out=$(FM_TEST_PR_BODY="$prior" "$GATE" check-text --config "$CFG" --dest acme/upstream --pr 3 "body:$body.next" 2>&1)
  refresh_rc=$?
  assert_equals '0 0' "$exception_rc $refresh_rc" 'approved test exception and prior-attested pre-push refresh independently qualify'
  pass "approved test exceptions and synchronized pre-push refreshes qualify independently"

  rm -f "$CFG/no-mistakes-test-exceptions"
  out=$(node "$helper" "$CFG" "$FAKEBIN/gh" acme/upstream '' '' 3 '' "$body.exception" 2>&1)
  assert_equals 1 "$?" 'test override without a private exception row retains ordinary limits'
  out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr 3 "body:$body.exception" 2>&1) && fail "unapproved test override must retain ordinary limits"
  assert_contains "$out" 'longer than 20 lines' 'unapproved test exception body cap'
  for row in 'acme/other acme/widgets contrib/fixture' 'acme/upstream acme/other contrib/fixture' 'acme/upstream acme/widgets contrib/other'; do
    printf '%s\n' "$row" >"$CFG/no-mistakes-test-exceptions"
    out=$(node "$helper" "$CFG" "$FAKEBIN/gh" acme/upstream '' '' 3 '' "$body.exception" 2>&1)
    assert_equals 1 "$?" 'test exception requires an identical upstream, fork and branch row'
  done
  printf '# Approved fixture exception\r\n\r\nacme/upstream acme/widgets contrib/fixture\r\n' >"$CFG/no-mistakes-test-exceptions"
  out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr-base main --pr-head acme:contrib/fixture "body:$body.exception" 2>&1) || fail "approved test exception must also qualify at the exact head for creation: $out"
  for step in review test document; do
    sed "s/\"step\":\"$step\",\"status\":\"completed\"/\"step\":\"$step\",\"status\":\"skipped\"/" "$body.exception" >"$body.incomplete"
    out=$(node "$helper" "$CFG" "$FAKEBIN/gh" acme/upstream '' '' 3 '' "$body.incomplete" 2>&1)
    assert_equals 1 "$?" "approved exception still requires completed $step"
  done

  local received="$TMP_ROOT/followup-received.md" marker
  cat >"$FAKEBIN/followup-gh" <<'SH'
#!/usr/bin/env bash
if [ "$1" = api ] || [ "$1 $2" = 'pr view' ]; then exec "$(dirname "$0")/gh" "$@"; fi
cat >"$FM_TEST_FOLLOWUP_RECEIVED"
SH
  chmod +x "$FAKEBIN/followup-gh"
  sed "s/$head/$next/" "$body.exception" >"$body.exception-next"
  marker=$(grep '^<!-- no-mistakes-pipeline-attestation:' "$body.exception-next")
  out=$(FM_TEST_PR_BODY="$prior" FM_TEST_FOLLOWUP_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/followup-gh" pr edit 3 --repo acme/upstream --body-file - <"$body.exception-next" 2>&1) || fail "approved pre-push exception must sanitize and pass the full gate: $out"
  assert_equals "$marker" "$(grep '^<!-- no-mistakes-pipeline-attestation:' "$received")" 'approved exception preserves the original attestation bytes'
  assert_contains "$(cat "$received")" '| test | completed (approved exception) |' 'test exception is rendered honestly'
  assert_not_contains "$(cat "$received")" '| test | completed |' 'test exception is not rendered as ordinary completion'
  assert_contains "$(cat "$received")" 'not a claim that every scenario passed' 'exception completion is not a pass claim'
  assert_contains "$(cat "$received")" 'Live validation: inconclusive; 0 of 4' 'exception keeps the inconclusive live verdict'
  rm -f "$received"
  local delimiter_rc runtime_diagnostic=0 gate_diagnostic=0
  local diagnostic='malformed no-mistakes-submissions or no-mistakes-test-exceptions config'
  sed 's/Live validation was inconclusive./-->/' "$body.exception" >"$body.comment"
  out=$(node "$helper" "$CFG" "$FAKEBIN/gh" acme/upstream '' '' 3 '' "$body.comment" --sanitize 2>&1)
  delimiter_rc=$?
  if [ "$delimiter_rc" -eq 0 ]; then
    assert_contains "$out" '"override_reason":"-->"' 'comment-terminator counterexample reaches the retained marker'
  fi
  local raw_rc shape_rc
  out=$(node "$helper" "$CFG" "$FAKEBIN/gh" acme/upstream '' '' 3 '' "$body.comment" 2>&1)
  raw_rc=$?
  out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr 3 "body:$body.comment" 2>&1)
  shape_rc=$?
  assert_equals '1 1 3' "$raw_rc $shape_rc $delimiter_rc" 'unsafe override refuses raw eligibility and expanded limits while sanitize remains a hard refusal'
  assert_contains "$out" 'longer than 20 lines' 'unsafe raw override keeps the ordinary body limit'
  printf 'bad row\n' >"$CFG/no-mistakes-test-exceptions"
  out=$(FM_TEST_FOLLOWUP_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/followup-gh" pr edit 3 --repo acme/upstream --body-file - <"$body.exception" 2>&1)
  case "$out" in *"fm-gh-publish-exec: REFUSED: $diagnostic"*) runtime_diagnostic=1 ;; esac
  out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr 3 "body:$body.exception" 2>&1)
  case "$out" in *"fm-publish-gate: REFUSED: $diagnostic"*) gate_diagnostic=1 ;; esac
  printf 'acme/upstream acme/widgets contrib/fixture\n' >"$CFG/no-mistakes-test-exceptions"
  [ ! -e "$received" ] || fail "malformed approval reached gh"
  assert_equals '3 1 1' "$delimiter_rc $runtime_diagnostic $gate_diagnostic" 'comment terminators refuse and both consumers identify the approval files independently'
  for scenario in override-path escaped-override-path override-timing override-extra review-override override-type override-empty override-blank override-comment-start override-comment-end override-comment-bang escaped-override-comment; do
    FM_TEST_OVERRIDE_CASE="$scenario" node --input-type=module - "$body.exception" "$body.unsafe" <<'JS'
import { readFileSync, writeFileSync } from "node:fs";
const [source, target] = process.argv.slice(2);
const body = readFileSync(source, "utf8");
const match = /<!-- no-mistakes-pipeline-attestation:v1 ([\s\S]*?) -->/.exec(body);
const a = JSON.parse(match[1]);
const test = a.steps.find((s) => s.step === "test");
switch (process.env.FM_TEST_OVERRIDE_CASE) {
  case "override-path": case "escaped-override-path": test.override_reason = "/home/example/private-fixture"; break;
  case "override-timing": test.override_reason = "Live validation elapsed 2m50s."; break;
  case "override-extra": test.execution_id = "fixture-execution"; break;
  case "review-override": a.steps[0].override_reason = "Fixture exception."; break;
  case "override-type": test.override_reason = { verdict: "inconclusive" }; break;
  case "override-empty": test.override_reason = ""; break;
  case "override-blank": test.override_reason = "   "; break;
  case "override-comment-start": test.override_reason = "<!--"; break;
  case "override-comment-end": case "escaped-override-comment": test.override_reason = "-->"; break;
  case "override-comment-bang": test.override_reason = "--!>"; break;
}
let json = JSON.stringify(a);
if (process.env.FM_TEST_OVERRIDE_CASE === "escaped-override-path") json = json.replaceAll("/", "\\u002f");
if (process.env.FM_TEST_OVERRIDE_CASE === "escaped-override-comment") json = json.replaceAll(">", "\\u003e");
writeFileSync(target, body.replace(match[1], () => json));
JS
    case "$scenario" in
    override-extra | review-override) ;;
    *)
      out=$(node "$helper" "$CFG" "$FAKEBIN/gh" acme/upstream '' '' 3 '' "$body.unsafe" 2>&1)
      assert_equals 1 "$?" "unsafe override reason cannot qualify in raw mode: $scenario"
      assert_equals '' "$out" 'raw eligibility refusal emits no private reason bytes'
      out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr 3 "body:$body.unsafe" 2>&1) && fail "unsafe override reason must retain ordinary limits: $scenario"
      assert_contains "$out" 'longer than 20 lines' 'unsafe reason cannot raise the description cap'
      ;;
    esac
    out=$(node "$helper" "$CFG" "$FAKEBIN/gh" acme/upstream '' '' 3 '' "$body.unsafe" --sanitize 2>&1)
    rc=$?
    assert_equals 3 "$rc" "approved exception retains private-display and public-schema checks: $scenario"
    assert_equals '' "$out" 'unsafe exception emits no retained private bytes'
    case "$scenario" in
    override-comment-* | escaped-override-comment)
      out=$(FM_TEST_FOLLOWUP_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/followup-gh" pr edit 3 --repo acme/upstream --body-file - <"$body.unsafe" 2>&1) && fail "comment delimiter must refuse without falling back to raw publication"
      assert_contains "$out" 'generated body has unsafe evidence' 'comment delimiter refuses through the stdin adapter'
      [ ! -e "$received" ] || fail "comment delimiter reached gh"
      ;;
    esac
  done
  sed "s/Live validation was inconclusive./$PRIVATE_TERM/" "$body.exception" >"$body.private"
  out=$(FM_TEST_FOLLOWUP_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/followup-gh" pr edit 3 --repo acme/upstream --body-file - <"$body.private" 2>&1) && fail "approved exception reason must still pass the denylist"
  assert_contains "$out" denylist 'approved exception reason remains scanned'
  assert_no_secret_echo "$out" 'approved exception reason refusal'
  [ ! -e "$received" ] || fail "private approved exception reached gh"
  for row in 'bad row' 'acme/upstream acme/upstream contrib/fixture' 'acme/upstream acme/widgets topic/fixture' 'acme/upstream acme/widgets contrib/../fixture' 'acme/upstream invalid contrib/fixture'; do
    printf '%s\n' "$row" >"$CFG/no-mistakes-test-exceptions"
    out=$(node "$helper" "$CFG" "$FAKEBIN/gh" acme/upstream '' '' 3 '' "$body.exception" 2>&1)
    rc=$?
    assert_equals 2 "$rc" 'malformed private test exception rows refuse configuration'
    assert_contains "$out" 'malformed no-mistakes-test-exceptions config' 'malformed test exception identifies its file'
    assert_not_contains "$out" "$row" 'malformed test exception does not echo private rows'
  done
  out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr 3 "body:$body.exception" 2>&1) && fail "malformed test exception must refuse through the full gate"
  assert_contains "$out" 'malformed no-mistakes-test-exceptions config' 'malformed exception propagates through the gate'
  local scope
  for scope in no-mistakes-submissions no-mistakes-test-exceptions; do
    printf 'acme/upstream acme/widgets contrib/fixture\n' >"$CFG/no-mistakes-submissions"
    printf 'acme/upstream acme/widgets contrib/fixture\n' >"$CFG/no-mistakes-test-exceptions"
    printf 'bad row\n' >"$CFG/$scope"
    out=$("$GATE" check-text --config "$CFG" --dest acme/upstream --pr 3 "body:$body.exception" 2>&1) && fail "malformed approval must refuse through the full gate"
    assert_contains "$out" "fm-publish-gate: REFUSED: $diagnostic" 'gate remediation names both possible approval files'
    out=$(FM_TEST_FOLLOWUP_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/followup-gh" pr edit 3 --repo acme/upstream --body-file - <"$body.exception" 2>&1) && fail "malformed approval must refuse through the stdin adapter"
    assert_contains "$out" "fm-gh-publish-exec: REFUSED: $diagnostic" 'stdin adapter remediation names both possible approval files'
    assert_not_contains "$out" 'bad row' 'consumer diagnostics do not echo private approval rows'
    [ ! -e "$received" ] || fail "malformed approval reached gh"
  done
  printf 'acme/upstream acme/widgets contrib/fixture\n' >"$CFG/no-mistakes-submissions"
  rm -f "$CFG/no-mistakes-test-exceptions"
  pass "test exceptions require exact private approval, completed required steps, honest sanitized output and unchanged content checks"

  out=$(FM_TEST_PR_BODY="$prior" "$GATE" check-text --config "$CFG" --dest acme/upstream --pr-branch contrib/fixture "body:$body.next" 2>&1) || fail "branch-resolved existing PR must qualify for an attested refresh: $out"
  out=$(FM_TEST_PR_BODY="$prior" FM_TEST_FORK_HEAD="$next" "$GATE" check-text --config "$CFG" --dest acme/upstream --pr 3 "body:$body.next" 2>&1) && fail "pre-push refresh must refuse divergent fork and PR heads"
  out=$(FM_TEST_PR_BODY="$prior" FM_TEST_PR_HEAD="$next" "$GATE" check-text --config "$CFG" --dest acme/upstream --pr 3 "body:$body.next" 2>&1) && fail "pre-push refresh must refuse divergent PR and fork heads"
  for scenario in no-attestation wrong-head duplicate invalid-json wrong-version missing-body; do
    current=$(FM_TEST_LIVE_BODY_CASE="$scenario" node --input-type=module - "$body" "$next" <<'JS'
import { readFileSync } from "node:fs";
let body = readFileSync(process.argv[2], "utf8");
switch (process.env.FM_TEST_LIVE_BODY_CASE) {
  case "no-attestation": body = "Ordinary technical description."; break;
  case "wrong-head": body = body.replace(/"head_sha":"[0-9a-f]{40}"/, `"head_sha":"${process.argv[3]}"`); break;
  case "duplicate": body += body; break;
  case "invalid-json": body = body.replace(/v1 [\s\S]*? -->/, "v1 { -->"); break;
  case "wrong-version": body = body.replace("attestation:v1", "attestation:v2"); break;
  case "missing-body": body = null; break;
}
process.stdout.write(JSON.stringify(body));
JS
    )
    out=$(FM_TEST_PR_BODY="$current" "$GATE" check-text --config "$CFG" --dest acme/upstream --pr 3 "body:$body.next" 2>&1) && fail "pre-push refresh requires a unique current attestation for the live head: $scenario"
    assert_contains "$out" 'longer than 20 lines' 'unattested refresh retains ordinary limits'
  done
  out=$(FM_TEST_PR_BODY="$prior" "$GATE" check-text --config "$CFG" --dest acme/upstream --pr-base main --pr-head acme:contrib/fixture "body:$body.next" 2>&1) && fail "new PR creation must still require the exact live head"
  out=$(FM_TEST_PR_BODY=null "$GATE" check-text --config "$CFG" --dest acme/upstream --pr 3 "body:$body" 2>&1) || fail "exact-head existing PR must not require a prior live attestation: $out"
  rm -f "$CFG/no-mistakes-submissions"
  reset_trusted_gh
  pass "pre-push refresh binds only synchronized existing heads to their current live attestation; exact-head and creation checks stay unchanged"
}

# Execute the adapter against independently copied publisher toolbelt versions.
# A legacy helper, crash, or incomplete refresh must never publish raw/empty input.
test_runtime_sanitizer_protocol() {
  local toolbelt="$TMP_ROOT/sanitizer-toolbelt" body="$TMP_ROOT/sanitizer-input.md"
  local received="$TMP_ROOT/sanitizer-received" out scenario
  mkdir -p "$toolbelt"
  cp -R "$ROOT/bin" "$toolbelt/bin"
  cat >"$FAKEBIN/sanitizer-gh" <<'SH'
#!/usr/bin/env bash
cat >"$FM_TEST_SANITIZER_RECEIVED"
SH
  chmod +x "$FAKEBIN/sanitizer-gh"
  {
    printf '## Intent\n\nA completed fixture change.\n\n## What Changed\n\nThe retry condition is corrected.\n\n## Pipeline\n\nUpdates from [git push no-mistakes](https://github.com/kunchenguid/no-mistakes)\n\n'
    printf '<!-- no-mistakes-pipeline-attestation:v1 {"head_sha":"%040d","steps":[{"step":"review","status":"completed"},{"step":"test","status":"completed"},{"step":"document","status":"completed"}]} -->\n' 7
  } >"$body"
  cat >"$toolbelt/bin/fm-no-mistakes-body.mjs" <<'JS'
import { readFileSync } from "node:fs";
switch (process.env.FM_TEST_SANITIZER_CASE) {
  case "legacy": process.exit(0);
  case "malformed": process.stdout.write("Not a pipeline publication.\n"); break;
  case "marker-change": process.stdout.write(readFileSync(process.argv.at(-2), "utf8").replace('"head_sha"', '"changed_head_sha"')); break;
  case "unknown": process.exit(42);
  case "signal": process.kill(process.pid, "SIGTERM"); break;
  case "overflow": process.stdout.write("x".repeat(2 * 1024 * 1024)); break;
  case "ordinary": process.exit(1);
}
JS
  for scenario in legacy malformed marker-change unknown signal overflow; do
    rm -f "$received"
    out=$(FM_TEST_SANITIZER_CASE="$scenario" FM_TEST_SANITIZER_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$toolbelt/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/sanitizer-gh" pr create --repo acme/widgets --title Fix --body-file - <"$body" 2>&1) && fail "bad sanitizer result must refuse: $scenario"
    assert_contains "$out" 'no-mistakes body preparation' 'sanitizer protocol refusal'
    [ ! -e "$received" ] || fail "bad sanitizer result reached gh: $scenario"
  done
  out=$(FM_TEST_SANITIZER_CASE=ordinary FM_TEST_SANITIZER_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$toolbelt/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/sanitizer-gh" pr create --repo acme/widgets --title Fix --body-file - <"$body" 2>&1) || fail "documented status 1 should retain ordinary checks: $out"
  cmp -s "$body" "$received" || fail "ordinary-limit fallback changed stdin bytes"
  rm -f "$received" "$toolbelt/bin/fm-no-mistakes-body.mjs"
  out=$(FM_TEST_SANITIZER_RECEIVED="$received" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$toolbelt/bin/fm-gh-publish-exec.mjs" "$FAKEBIN/sanitizer-gh" pr create --repo acme/widgets --title Fix --body-file - <"$body" 2>&1) && fail "missing sanitizer module must refuse"
  assert_contains "$out" 'no-mistakes body preparation failed' 'missing module refusal'
  [ ! -e "$received" ] || fail "missing sanitizer reached gh"
  pass "legacy/invalid sanitizer output and process failures refuse while status 1 preserves ordinary checks"
}

test_contribution_poison_and_evidence_adapter() {
  local repo sha tree out remote="$TMP_ROOT/public.git" real_git
  repo=$(fresh_repo outgoing-evidence)
  ln -s "$(command -v git)" "$FAKEBIN/git-real"
  real_git="$FAKEBIN/git-real"
  # Evidence uses commit-tree and bypasses commit hooks; the outgoing adapter
  # must still check the orphan's entire reachable history and message.
  tree=$(git -C "$repo" rev-parse 'HEAD^{tree}')
  sha=$(printf 'Clean evidence\n' | pinned git -C "$repo" commit-tree "$tree")
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push "$remote" "$sha:refs/heads/no-mistakes/evidence" 2>&1) || fail "clean orphan evidence should pass: $out"
  assert_equals "$sha" "$(git --git-dir="$remote" rev-parse refs/heads/no-mistakes/evidence)" 'orphan evidence was checked and pushed locally'
  sha=$(printf '%s\n' "$PRIVATE_TERM" | pinned git -C "$repo" commit-tree "$tree")
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push "$remote" "$sha:refs/heads/no-mistakes/evidence" 2>&1) && fail "private orphan evidence must refuse"
  assert_contains "$out" 'denylist' 'orphan message checked'
  sha=$(git -C "$repo" rev-parse HEAD)
  printf 'acme/widgets %s\n' "$sha" >"$CFG/contribution-poison-commits"
  out=$(cd "$repo" && printf 'main %s refs/heads/contrib/fixture %040d\n' "$sha" 0 | "$GATE" pre-push fork https://github.com/acme/widgets.git --config "$CFG" 2>&1) && fail "contribution-scoped poison must refuse matching destination"
  assert_contains "$out" 'old-history commit' 'scoped poison check'
  push_expect "$repo" 0 'scoped poison does not block other destinations'
  printf 'malformed\n' >"$CFG/contribution-poison-commits"
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push "$remote" main 2>&1) && fail "malformed scoped poison must refuse"
  assert_contains "$out" 'malformed contribution-poison-commits' 'poison format'
  rm -f "$CFG/contribution-poison-commits"
  pass "outgoing adapter checks commit-tree evidence and poison ancestry without replacing repository hooks"
}


test_local_gate_transport_preserves_hooks() {
  local repo gate="$TMP_ROOT/pilot-nm/repos/gate.git" hooks out real_git
  repo=$(fresh_repo local-gate-transport)
  hooks="$TMP_ROOT/local-gate-transport.hooks"
  real_git=$(command -v git)
  mkdir -p "$(dirname "$gate")"
  git init -q --bare "$gate"
  git --git-dir="$gate" config receive.advertisePushOptions true
  git -C "$repo" remote add no-mistakes "$gate"
  printf '#!/bin/sh\nprintf hook >"%s"\nexit 1\n' "$TMP_ROOT/local-client-hook" >"$hooks/pre-push"
  chmod +x "$hooks/pre-push"
  out=$(NM_HOME="$TMP_ROOT/pilot-nm" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push --no-verify -o no-mistakes.skip=push,pr,ci no-mistakes main 2>&1) && fail "local intake must still honor refusing client hook"
  [ -e "$TMP_ROOT/local-client-hook" ] || fail "local intake bypassed client hook"
  printf '#!/bin/sh\nexit 0\n' >"$hooks/pre-push"
  printf '#!/bin/sh\nprintf admitted >"%s"\n' "$TMP_ROOT/local-receive-hook" >"$gate/hooks/post-receive"
  chmod +x "$gate/hooks/post-receive"
  out=$(NM_HOME="$TMP_ROOT/pilot-nm" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push --no-verify -o no-mistakes.skip=push,pr,ci no-mistakes main 2>&1) || fail "local gate transport should pass: $out"
  [ -e "$TMP_ROOT/local-receive-hook" ] || fail "local intake disabled gate admission hook"
  assert_equals "$(git -C "$repo" rev-parse main)" "$(git --git-dir="$gate" rev-parse main)" 'gate received checked head'
  out=$(NM_HOME="$TMP_ROOT/pilot-nm" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push --no-verify origin main 2>&1) && fail "gate-only options must refuse other destinations"
  assert_contains "$out" 'gate options require' 'local gate boundary'
  pass "pinned local gate intake removes hook bypass, preserves client and receive hooks, and refuses gate options elsewhere"
}

test_git_adapter_allows_document_correction_commit() {
  local repo real_git out message='no-mistakes(document): Clarify fixture documentation'
  local tmp="$TMP_ROOT/correction-tmp" hooks marker="$TMP_ROOT/correction-repo-hook"
  repo=$(fresh_repo document-correction)
  real_git=$(command -v git)
  # no-mistakes v1.79.0 common_fix.go uses os.MkdirTemp with this prefix,
  # then commit --no-verify -m <message> against the fresh empty directory.
  hooks="$tmp/no-mistakes-correction-hooks-1234567890"
  mkdir -p "$hooks"
  printf '#!/bin/sh\nprintf ran >"%s"\nexit 1\n' "$marker" >"$TMP_ROOT/document-correction.hooks/prepare-commit-msg"
  chmod +x "$TMP_ROOT/document-correction.hooks/prepare-commit-msg"
  printf 'Corrected documentation.\n' >"$repo/README.md"
  git -C "$repo" add README.md
  out=$(TMPDIR="$tmp" pinned node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" -c "core.hooksPath=$hooks" commit --no-verify -m "$message" 2>&1) || fail "local document correction should pass: $out"
  assert_equals "$message" "$(git -C "$repo" log -1 --format=%s)" 'correction message forwarded unchanged'
  assert_equals 'Corrected documentation.' "$(git -C "$repo" show HEAD:README.md)" 'staged correction committed'
  assert_equals "$TMP_ROOT/document-correction.hooks" "$(git -C "$repo" config core.hooksPath)" 'temporary override is not persisted'
  [ ! -e "$marker" ] || fail "repository prepare-commit-msg hook ran during correction"
  git --git-dir="$TMP_ROOT/public.git" show-ref --verify refs/heads/main >/dev/null 2>&1 && fail "local correction published a branch"
  # A later ordinary push must scan even when this checkout has no pre-push
  # hook, as happens in the pipeline's isolated worktree.
  rm "$TMP_ROOT/document-correction.hooks/pre-push"
  printf '%s\n' "$PRIVATE_TERM" >"$repo/README.md"
  git -C "$repo" add README.md
  out=$(TMPDIR="$tmp" pinned node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" -c "core.hooksPath=$hooks" commit --no-verify -m "$message" 2>&1) || fail "local correction is checked at publication: $out"
  out=$(TMPDIR="$tmp" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin main 2>&1) && fail "correction content must still pass the outgoing gate"
  assert_contains "$out" denylist 'later push scans correction content'
  git --git-dir="$TMP_ROOT/public.git" show-ref --verify refs/heads/main >/dev/null 2>&1 && fail "refused correction reached remote"
  pass "exact local document corrections bypass commit hooks without persisting the override or bypassing outgoing checks"
}

test_git_adapter_refuses_correction_near_misses() {
  local repo real_git out setting command before
  local tmp="$TMP_ROOT/correction-near-tmp" hooks elsewhere="$TMP_ROOT/no-mistakes-correction-hooks-1234"
  repo=$(fresh_repo correction-near-misses)
  real_git=$(command -v git)
  hooks="$tmp/no-mistakes-correction-hooks-1234"
  mkdir -p "$hooks" "$elsewhere" "$tmp/other-hooks" "$tmp/no-mistakes-correction-hooks-letters"
  ln -s "$elsewhere" "$tmp/no-mistakes-correction-hooks-5678"
  printf 'not a directory\n' >"$tmp/no-mistakes-correction-hooks-9012"
  printf 'Corrected documentation.\n' >"$repo/README.md"
  git -C "$repo" add README.md
  before=$(git -C "$repo" rev-parse HEAD)
  for setting in "core.bare=false" "alias.publish=push" \
    "core.hooksPath=$elsewhere" "core.hooksPath=$tmp/other-hooks" \
    "core.hooksPath=$tmp/no-mistakes-correction-hooks-letters" \
    "core.hooksPath=$tmp/no-mistakes-correction-hooks-5678" \
    "core.hooksPath=$tmp/no-mistakes-correction-hooks-5678/" \
    "core.hooksPath=$tmp/no-mistakes-correction-hooks-9012" \
    "core.hooksPath=$tmp/no-mistakes-correction-hooks-3456" "core.hooksPath=/dev/null"; do
    out=$(TMPDIR="$tmp" pinned node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" -c "$setting" commit --no-verify -m Correction 2>&1) && fail "unrelated global setting or hooks directory must refuse: $setting"
    assert_contains "$out" 'unsupported global options' 'correction setting refusal'
  done
  out=$(TMPDIR="$tmp" pinned node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" "-ccore.hooksPath=$hooks" commit --no-verify -m Correction 2>&1) && fail "combined hooks setting is not the correction helper's form"
  out=$(TMPDIR="$tmp" pinned node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" -c "core.hooksPath=$hooks" -c core.quotePath=false commit --no-verify -m Correction 2>&1) && fail "correction must not admit extra global settings"
  out=$(TMPDIR="$tmp" pinned node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" -c "core.hooksPath=$hooks" commit -m Correction 2>&1) && fail "correction requires the helper's explicit no-verify"
  out=$(TMPDIR="$tmp" pinned node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" -c "core.hooksPath=$hooks" commit -m --no-verify 2>&1) && fail "no-verify as message text must not qualify"
  out=$(TMPDIR="$tmp" pinned node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" -c "core.hooksPath=$hooks" commit --no-verify -m Correction --amend 2>&1) && fail "correction must not admit extra commit options"
  for command in push send-pack status commit-tree; do
    out=$(TMPDIR="$tmp" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" -c "core.hooksPath=$hooks" "$command" origin main 2>&1) && fail "correction globals must refuse non-commit commands: $command"
    assert_contains "$out" 'fm-git-publish-exec: REFUSED' 'non-commit refusal comes from adapter'
  done
  out=$(TMPDIR="$tmp" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" -c "core.hooksPath=$hooks" push --no-verify origin main 2>&1) && fail "correction globals cannot skip push hooks"
  assert_equals "$before" "$(git -C "$repo" rev-parse HEAD)" 'refused forms did not commit'
  git --git-dir="$TMP_ROOT/public.git" show-ref --verify refs/heads/main >/dev/null 2>&1 && fail "refused forms published a branch"
  pass "correction near-misses, other config keys, extra options and publishing commands remain refused"
}

test_git_adapter_refuses_correction_push_hook() {
  local repo real_git out before message='no-mistakes(document): Clarify fixture documentation'
  local tmp="$TMP_ROOT/correction-push-tmp" hooks marker="$TMP_ROOT/correction-push-hook.ran"
  repo=$(fresh_repo correction-push-hook)
  real_git=$(command -v git)
  hooks="$tmp/no-mistakes-correction-hooks-1234"
  mkdir -p "$hooks"
  # --no-verify does not suppress post-commit. A matching directory that
  # contains this hook would publish if the adapter checked only its name.
  printf '#!/bin/sh\nprintf ran >"%s"\ngit push -q origin HEAD:refs/heads/from-hook\n' "$marker" >"$hooks/post-commit"
  chmod +x "$hooks/post-commit"
  printf 'Corrected documentation.\n' >"$repo/README.md"
  git -C "$repo" add README.md
  before=$(git -C "$repo" rev-parse HEAD)
  out=$(TMPDIR="$tmp" pinned node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" -c "core.hooksPath=$hooks" commit --no-verify -m "$message" 2>&1) && fail "a correction commit that would push must refuse"
  assert_contains "$out" 'unsupported global options' 'nonempty correction directory refusal'
  assert_equals "$before" "$(git -C "$repo" rev-parse HEAD)" 'publishing commit was not executed'
  [ ! -e "$marker" ] || fail "refused post-commit hook executed"
  git --git-dir="$TMP_ROOT/public.git" show-ref --verify refs/heads/from-hook >/dev/null 2>&1 && fail "refused post-commit hook pushed"
  pinned git -C "$repo" -c "core.hooksPath=$hooks" commit --no-verify -m "$message" >/dev/null 2>&1 || fail "native control commit failed"
  [ -e "$marker" ] || fail "native control did not run the post-commit hook"
  assert_equals "$(git -C "$repo" rev-parse HEAD)" "$(git --git-dir="$TMP_ROOT/public.git" rev-parse refs/heads/from-hook)" 'native control proves this commit would push'
  pass "a matching temporary directory with a publishing commit hook is refused before Git executes"
}

test_git_adapter_refuses_indirect_publication() {
  local repo out command marker="$TMP_ROOT/git-bypass" real_git
  repo=$(fresh_repo indirect-publication)
  real_git=$(command -v git)
  # Configured aliases must never reach real Git, including shell aliases.
  git -C "$repo" config alias.fm-publish "!printf bypass > '$marker'"
  for command in send-pack http-push fm-publish; do
    out=$(FM_PUBLISH_EXEC_BLOCK=1 node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" "$command" "$TMP_ROOT/public.git" main 2>&1) && fail "publishing plumbing or alias must refuse"
    assert_contains "$out" 'unsupported git command' 'indirect command refusal'
  done
  out=$(node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" -c alias.fm-publish=send-pack fm-publish "$TMP_ROOT/public.git" main 2>&1) && fail "global config alias must refuse"
  assert_contains "$out" 'unsupported global options' 'global alias refusal'
  out=$(node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" --git-dir="$repo/.git" send-pack "$TMP_ROOT/public.git" main 2>&1) && fail "bare-dir publishing plumbing must refuse"
  [ ! -e "$marker" ] || fail "shell alias executed"
  out=$(node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" --git-dir="$repo/.git" rev-parse HEAD 2>&1) || fail "pinned bare-directory reads must pass: $out"
  assert_equals "$(git -C "$repo" rev-parse HEAD)" "$out" 'bare read argv preserved'
  mkdir -p "$repo/.git/remotes"
  printf 'URL: %s\nPush: main:main\n' "$TMP_ROOT/public.git" >"$repo/.git/remotes/legacy"
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push legacy main 2>&1) && fail "legacy remote must refuse"
  assert_contains "$out" 'legacy remote refused' 'legacy destination refusal'
  out=$(node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" -c core.quotePath=false diff-tree --root --name-only HEAD 2>&1) || fail "trusted scanner formatting setting must pass: $out"
  git -C "$repo" config remote.origin.mirror true
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin main 2>&1) && fail "implicit mirror must refuse"
  assert_contains "$out" 'implicit mirror' 'implicit refs refusal'
  git -C "$repo" config --unset remote.origin.mirror
  git -C "$repo" config push.followTags true
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin main 2>&1) && fail "implicit tag publication must refuse"
  assert_contains "$out" 'implicit tag' 'implicit tags refusal'
  git -C "$repo" config --unset push.followTags
  git -C "$repo" config remote.origin.vcs hg
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin main 2>&1) && fail "remote helper override must refuse"
  git -C "$repo" config --unset remote.origin.vcs
  git --git-dir="$TMP_ROOT/public.git" config receive.advertisePushOptions true
  printf '#!/bin/sh\nprintf received >"%s"\n' "$marker" >"$TMP_ROOT/public.git/hooks/pre-receive"
  chmod +x "$TMP_ROOT/public.git/hooks/pre-receive"
  git -C "$repo" config push.pushOption no-mistakes.skip=push,pr,ci
  out=$(FM_PUBLISH_EXEC_BLOCK=1 FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin main 2>&1) && fail "configured skip option must refuse local transport"
  assert_contains "$out" 'configured push options refused' 'configured gate options refusal'
  [ ! -e "$marker" ] || fail "configured push option reached receiver"
  git --git-dir="$TMP_ROOT/public.git" show-ref --verify refs/heads/main >/dev/null 2>&1 && fail "configured push option changed remote"
  git -C "$repo" config push.pushOption ''
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin main 2>&1) && fail "empty configured push option must also refuse"
  git -C "$repo" config --unset-all push.pushOption
  rm "$TMP_ROOT/public.git/hooks/pre-receive"
  git -C "$repo" remote add executable "$TMP_ROOT/public.git"
  git -C "$repo" config remote.executable.receivepack "printf bypass > '$marker'; git-receive-pack"
  out=$(FM_PUBLISH_EXEC_BLOCK=1 FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push executable main 2>&1) && fail "configured receive-pack command must refuse"
  assert_contains "$out" 'configured receive-pack programs refused' 'receive-pack config refusal'
  [ ! -e "$marker" ] || fail "configured receive-pack shell command executed"
  git --git-dir="$TMP_ROOT/public.git" show-ref --verify refs/heads/main >/dev/null 2>&1 && fail "receive-pack refusal changed remote"
  git -C "$repo" config remote.executable.receivepack ''
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push executable main 2>&1) && fail "empty configured receive-pack must also refuse"
  for flag in --receive-pack --exec; do
    out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push "$flag=printf bypass" executable main 2>&1) && fail "explicit receive-pack flag must refuse"
    assert_contains "$out" 'explicit remote and branch refspecs required' 'receive-pack flag refusal'
  done
  git -C "$repo" remote add local-file "file://$TMP_ROOT/public.git"
  out=$(FM_PUBLISH_EXEC_BLOCK=1 FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push local-file main 2>&1) || fail "independent network block must allow checked file transport: $out"
  assert_equals "$(git -C "$repo" rev-parse main)" "$(git --git-dir="$TMP_ROOT/public.git" rev-parse main)" 'checked file transport received exact head'
  printf 'private example-org/example-project\n' >>"$CFG/allowlist"
  git -C "$repo" remote add blocked-network https://github.com/example-org/example-project.git
  install_gh_stub
  out=$(FM_TEST_GH_REPO=example-org/example-project FM_PUBLISH_EXEC_BLOCK=1 FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push blocked-network main 2>&1) && fail "network block must still refuse HTTPS"
  assert_contains "$out" 'network pushes blocked' 'HTTPS remains blocked'
  pass "Git publishing plumbing, aliases, global indirection and implicit extra refs cannot bypass the adapter"
}

test_git_adapter_checks_rewritten_destination() {
  local repo out mode alias_url="$TMP_ROOT/unlisted-rewrite.git" real_git
  repo=$(fresh_repo rewritten-publication)
  real_git=$(command -v git)
  # Pipeline evidence worktrees need not have the source checkout's hooks.
  # The adapter itself must scan the actual target even without that backstop.
  rm -f "$TMP_ROOT/rewritten-publication.hooks/pre-push"
  local wrapped="$TMP_ROOT/wrapped-publisher-bin"
  mkdir -p "$wrapped"
  printf '#!/bin/sh\nexec "%s" "%s" "%s" "$@"\n' "$(command -v node)" "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" >"$wrapped/git"
  chmod +x "$wrapped/git"
  PATH="$wrapped:$PATH" git -C "$repo" status --short >/dev/null || fail "wrapped publisher read failed"
  git -C "$repo" branch clean
  commit_file "$repo" fixture.txt "$PRIVATE_TERM" 'Add fixture' || fail "fixture commit failed"
  git -C "$repo" remote set-url origin "$alias_url"
  for mode in insteadOf pushInsteadOf; do
    git -C "$repo" config "url.$TMP_ROOT/public.git.$mode" "$alias_url"
    out=$(PATH="$wrapped:$PATH" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push "$alias_url" main 2>&1) && fail "explicit rewritten public destination must be checked"
    if [ "$mode" = insteadOf ]; then
      assert_contains "$out" denylist 'explicit rewrite content refusal'
    else
      assert_contains "$out" 'explicit URL rewrite' 'explicit push rewrite refusal'
    fi
    assert_no_secret_echo "$out" 'rewritten destination refusal'
    out=$(PATH="$wrapped:$PATH" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin main 2>&1) && fail "named rewritten public destination must be checked"
    assert_contains "$out" denylist 'named rewrite content refusal'
    git --git-dir="$TMP_ROOT/public.git" show-ref --verify refs/heads/main >/dev/null 2>&1 && fail "refused rewritten push changed remote"
    out=$(PATH="$wrapped:$PATH" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin clean:refs/heads/clean 2>&1) || fail "clean rewritten local push must pass: $out"
    assert_equals "$(git -C "$repo" rev-parse clean)" "$(git --git-dir="$TMP_ROOT/public.git" rev-parse clean)" 'checked rewritten local push'
    out=$(PATH="$wrapped:$PATH" FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push "$alias_url" clean:refs/heads/explicit 2>&1) && fail "rewritten explicit clean target must require configured remote"
    assert_contains "$out" 'explicit URL rewrite' 'explicit rewritten target boundary'
    git -C "$repo" config --unset "url.$TMP_ROOT/public.git.$mode"
  done
  pass "named rewritten destinations are checked and explicit rewrite or legacy indirection fails closed"
}

test_git_adapter_checks_branch_objects() {
  local repo out ref tag_sha real_git marker="$TMP_ROOT/object-receiver"
  repo=$(fresh_repo branch-objects)
  real_git=$(command -v git)
  rm "$TMP_ROOT/branch-objects.hooks/pre-push"
  pinned git -C "$repo" tag -a annotated -m "$PRIVATE_TERM" || fail "annotated tag fixture failed"
  tag_sha=$(git -C "$repo" rev-parse annotated)
  printf '#!/bin/sh\nprintf received >"%s"\n' "$marker" >"$TMP_ROOT/public.git/hooks/pre-receive"
  chmod +x "$TMP_ROOT/public.git/hooks/pre-receive"
  for ref in annotated:refs/notes/fixture annotated:refs/tags/fixture annotated:refs/heads/fixture annotated; do
    out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin "$ref" 2>&1) && fail "unscanned tag object must refuse"
    [ ! -e "$marker" ] || fail "refused tag reached receive hook"
    git --git-dir="$TMP_ROOT/public.git" cat-file -e "$tag_sha" >/dev/null 2>&1 && fail "unchecked annotation reached remote"
  done
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin main:refs/notes/fixture 2>&1) && fail "non-branch commit target must refuse"
  assert_contains "$out" 'branch destinations required' 'branch namespace refusal'
  [ ! -e "$marker" ] || fail "non-branch target reached receive hook"
  git -C "$repo" tag lightweight main
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin lightweight:refs/heads/lightweight 2>&1) || fail "commit source should publish the checked branch: $out"
  assert_equals "$(git -C "$repo" rev-parse main)" "$(git --git-dir="$TMP_ROOT/public.git" rev-parse refs/heads/lightweight)" 'actual target matches checked branch'
  git --git-dir="$TMP_ROOT/public.git" show-ref --verify refs/tags/lightweight >/dev/null 2>&1 && fail "implicit source tag namespace was published"
  git --git-dir="$TMP_ROOT/public.git" cat-file -e "$tag_sha" >/dev/null 2>&1 && fail "unchecked annotation accompanied commit source"
  rm "$TMP_ROOT/public.git/hooks/pre-receive"
  pass "outgoing adapter refuses unscanned tag objects and non-branch refs, and forwards only checked commit objects to checked branches"
}

test_git_adapter_checks_original_objects() {
  local repo out clean sensitive real_git
  repo=$(fresh_repo replacement-objects)
  real_git=$(command -v git)
  rm "$TMP_ROOT/replacement-objects.hooks/pre-push"
  clean=$(git -C "$repo" rev-parse main)
  git -C "$repo" branch clean "$clean"
  commit_file "$repo" fixture.txt "$PRIVATE_TERM" 'Update fixture' || fail "replacement fixture commit failed"
  sensitive=$(git -C "$repo" rev-parse main)
  git -C "$repo" update-ref "refs/replace/$sensitive" "$clean"
  assert_equals 'initial commit' "$(git -C "$repo" show -s --format=%s main)" 'replacement masks the outgoing commit locally'
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin main 2>&1) && fail "replacement must not mask sensitive outgoing content"
  assert_contains "$out" denylist 'original object content is scanned'
  assert_no_secret_echo "$out" 'replacement refusal'
  git --git-dir="$TMP_ROOT/public.git" show-ref --verify refs/heads/main >/dev/null 2>&1 && fail "masked branch reached receiver"
  git --git-dir="$TMP_ROOT/public.git" cat-file -e "$sensitive" >/dev/null 2>&1 && fail "original sensitive object reached receiver"
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin clean 2>&1) || fail "original clean object should pass: $out"
  assert_equals "$clean" "$(git --git-dir="$TMP_ROOT/public.git" rev-parse refs/heads/clean)" 'receiver gets checked original clean commit'
  git --git-dir="$TMP_ROOT/public.git" cat-file -e "$sensitive" >/dev/null 2>&1 && fail "unrelated replacement published sensitive object"
  pass "outgoing checks ignore replacement objects and validate the original history that Git publishes"
}

test_git_adapter_refuses_empty_target() {
  local repo out real_git
  repo=$(fresh_repo empty-target)
  real_git=$(command -v git)
  out=$(git -C "$repo" push origin main: 2>&1) && fail "native Git must refuse the invalid refspec control"
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin main: 2>&1) && fail "explicit empty destination must refuse"
  assert_contains "$out" 'unsupported refspec' 'empty target refusal'
  git --git-dir="$TMP_ROOT/public.git" show-ref --verify refs/heads/main >/dev/null 2>&1 && fail "empty target created remote branch"
  pass "explicit empty push destinations stay invalid instead of becoming publication"
}

test_git_adapter_preserves_tracking() {
  local repo out real_git
  repo=$(fresh_repo branch-tracking)
  real_git=$(command -v git)
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push -u origin main:refs/heads/tracked 2>&1) || fail "set-upstream push should pass: $out"
  assert_equals origin/tracked "$(git -C "$repo" rev-parse --abbrev-ref 'main@{upstream}')" 'explicit destination retains tracking'
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push --set-upstream origin HEAD 2>&1) || fail "symbolic HEAD push should pass: $out"
  assert_equals origin/main "$(git -C "$repo" rev-parse --abbrev-ref 'main@{upstream}')" 'symbolic source retains branch tracking'
  git --git-dir="$TMP_ROOT/public.git" show-ref --verify refs/heads/HEAD >/dev/null 2>&1 && fail "symbolic HEAD created a different branch"
  git -C "$repo" tag lightweight main
  out=$(FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin lightweight 2>&1) && fail "implicit non-branch source must refuse"
  assert_contains "$out" 'explicit branch destination required' 'non-branch implicit target refusal'
  git --git-dir="$TMP_ROOT/public.git" show-ref --verify refs/tags/lightweight >/dev/null 2>&1 && fail "implicit tag was published"
  git --git-dir="$TMP_ROOT/public.git" show-ref --verify refs/heads/lightweight >/dev/null 2>&1 && fail "implicit tag became unexpected branch"
  pass "checked branch sources preserve set-upstream tracking and symbolic HEAD targets while non-branches require explicit destinations"
}

test_git_adapter_disables_recursive_publication() {
  local repo child="$TMP_ROOT/submodule-source" remote="$TMP_ROOT/submodule-remote.git" before after out real_git
  repo=$(fresh_repo recursive-publication)
  real_git=$(command -v git)
  git init -q -b main "$child"
  commit_file "$child" fixture.txt 'Initial fixture.' 'Initial fixture' || fail "submodule seed failed"
  git clone -q --bare "$child" "$remote"
  before=$(git --git-dir="$remote" rev-parse main)
  git -C "$repo" -c protocol.file.allow=always submodule add -q "$remote" component || fail "submodule fixture add failed"
  assert_equals main "$(git -C "$repo/component" branch --show-current)" 'submodule fixture tracks a pushable branch'
  pinned git -C "$repo" commit -q -m 'Add component' || fail "parent seed failed"
  commit_file "$repo/component" fixture.txt "$PRIVATE_TERM" 'Update fixture' || fail "private submodule fixture failed"
  after=$(git -C "$repo/component" rev-parse HEAD)
  git -C "$repo" add component
  pinned git -C "$repo" commit -q -m 'Update component' || fail "parent update failed"
  git -C "$repo" config push.recurseSubmodules on-demand
  out=$(FM_PUBLISH_EXEC_BLOCK=1 FM_CONFIG_OVERRIDE="$TMP_ROOT/config" node "$ROOT/bin/fm-git-publish-exec.mjs" "$real_git" -C "$repo" push origin main 2>&1) || fail "checked parent push must pass without recursive publication: $out"
  assert_equals "$(git -C "$repo" rev-parse main)" "$(git --git-dir="$TMP_ROOT/public.git" rev-parse main)" 'checked parent received exact head'
  assert_equals "$before" "$(git --git-dir="$remote" rev-parse main)" 'private submodule head was not pushed'
  git --git-dir="$remote" cat-file -e "$after^{commit}" >/dev/null 2>&1 && fail "private submodule object reached unchecked remote"
  pass "checked parent pushes never publish configured on-demand submodule history"
}

test_upstream_issue_and_reply_limits() {
  local out kind verb cap file="$TMP_ROOT/upstream-detail.md"
  write_config
  printf 'public kunchenguid/firstmate\n' >>"$CFG/allowlist"
  # Boundary files count all physical lines and bytes, including newlines.
  for kind in issue-body reply; do
    if [ "$kind" = issue-body ]; then cap=60; verb='issue create --title Detail'; else cap=20; verb='pr comment 3'; fi
    awk -v cap="$cap" 'BEGIN { for (i=0; i<cap; i++) print "Detail." }' >"$file"
    policy "gh $verb --repo kunchenguid/firstmate --body-file upstream-detail.md" || fail "raised line cap must pass: $POLICY_OUT"
    printf '\n' >>"$file"
    policy "gh $verb --repo kunchenguid/firstmate --body-file upstream-detail.md"
    [ $? -eq 2 ] || fail "blank lines above raised cap must refuse"
    assert_contains "$POLICY_OUT" "longer than $cap lines" 'raised line cap'
    if [ "$kind" = issue-body ]; then cap=4000; else cap=2000; fi
    awk -v cap="$cap" 'BEGIN { for (i=0; i<cap; i++) printf "x" }' >"$file"
    policy "gh $verb --repo kunchenguid/firstmate --body-file upstream-detail.md" || fail "raised character cap must pass: $POLICY_OUT"
    printf 'x' >>"$file"
    policy "gh $verb --repo kunchenguid/firstmate --body-file upstream-detail.md"
    [ $? -eq 2 ] || fail "above raised character cap must refuse"
    assert_contains "$POLICY_OUT" "longer than $cap characters" 'raised character cap'
    policy "gh $verb --repo acme/widgets --body-file upstream-detail.md"
    [ $? -eq 2 ] || fail "other destinations must keep ordinary caps"
    printf '%s\n' "$PRIVATE_TERM" >"$file"
    policy "gh $verb --repo kunchenguid/firstmate --body-file upstream-detail.md"
    [ $? -eq 2 ] || fail "raised limits must keep literal checks"
    assert_contains "$POLICY_OUT" denylist 'raised cap literal check'
    printf 'the captain asked for it\n' >"$file"
    policy "gh $verb --repo kunchenguid/firstmate --body-file upstream-detail.md"
    [ $? -eq 2 ] || fail "raised limits must keep narrative checks"
    if [ "$REAL_GITLEAKS" = 1 ]; then
      printf 'token = "ghp_%s"\n' "$(printf 'Z%.0s' $(seq 1 16))9a8b7c6d5e4f3a2b1c0d" >"$file"
      policy "gh $verb --repo kunchenguid/firstmate --body-file upstream-detail.md"
      [ $? -eq 2 ] || fail "extended issues and replies must keep secret scans"
      assert_contains "$POLICY_OUT" gitleaks 'raised cap secret check'
    fi
  done
  awk 'BEGIN { for (i=0; i<30; i++) print "Precise technical detail." }' >"$file"
  policy 'gh pr create --repo kunchenguid/firstmate --title Detail --body-file upstream-detail.md'
  [ $? -eq 2 ] || fail "ordinary upstream PR description must keep its cap"
  # gh issue edit and REST issue PATCH can also address PRs. A live issue
  # fact qualifies; PRs and unavailable facts keep the ordinary body cap.
  cat >"$FAKEBIN/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  'api --hostname github.com repos/kunchenguid/firstmate/issues/3 --jq .number == 3 and (.pull_request == null)') printf '%s\n' "${FM_TEST_IS_ISSUE:-true}" ;;
  *) exit 1 ;;
esac
SH
  chmod +x "$FAKEBIN/gh"
  printf '%s\n' "$FAKEBIN/gh" >"$CFG/gh"
  policy 'gh issue edit 3 --repo kunchenguid/firstmate --body-file upstream-detail.md' || fail "verified issue edit must qualify: $POLICY_OUT"
  printf 'public example-org/example-project\n' >>"$CFG/allowlist"
  policy 'gh issue edit 3 4 --repo example-org/example-project --body-file upstream-detail.md'
  [ $? -eq 2 ] || fail "multi-target issue edit must retain ordinary cap"
  assert_contains "$POLICY_OUT" 'longer than 20 lines' 'multi-target ordinary cap'
  policy 'gh issue edit 3 https://github.com/example-org/example-project/pull/4 --body-file upstream-detail.md'
  [ $? -eq 2 ] || fail "issue followed by PR URL must retain ordinary cap"
  assert_contains "$POLICY_OUT" 'longer than 20 lines' 'mixed target ordinary cap'
  printf 'Short technical update.\n' >"$TMP_ROOT/short-multi-body.md"
  policy 'gh issue edit 3 4 --repo example-org/example-project --body-file short-multi-body.md' || fail "short multi-target edit must remain supported: $POLICY_OUT"
  policy 'gh api -X PATCH repos/kunchenguid/firstmate/issues/3 -F body=@upstream-detail.md' || fail "verified REST issue edit must qualify: $POLICY_OUT"
  policy 'gh api -X POST repos/kunchenguid/firstmate/issues -F title=Detail -F body=@upstream-detail.md' || fail "REST issue creation must qualify: $POLICY_OUT"
  FM_TEST_IS_ISSUE=false policy 'gh issue edit https://github.com/kunchenguid/firstmate/pull/3 --body-file upstream-detail.md'
  [ $? -eq 2 ] || fail "issue edit targeting a PR must not widen its body"
  FM_TEST_IS_ISSUE=false policy 'gh api -X PATCH repos/kunchenguid/firstmate/issues/3 -F body=@upstream-detail.md'
  [ $? -eq 2 ] || fail "REST issue edit targeting a PR must not widen its body"
  reset_trusted_gh
  policy 'gh issue edit 3 --repo kunchenguid/firstmate --body-file upstream-detail.md'
  [ $? -eq 2 ] || fail "unavailable issue fact must retain ordinary limits"
  printf 'A\nB\nC\nD\nE\nF\n' >"$file"
  policy 'gh issue comment 3 --repo kunchenguid/firstmate --body-file upstream-detail.md' || fail "issue comments must use scoped reply cap"
  policy 'gh pr review 3 --repo kunchenguid/firstmate --comment --body-file upstream-detail.md' || fail "review replies must use scoped reply cap"
  policy 'gh api -X POST repos/kunchenguid/firstmate/issues/3/comments -F body=@upstream-detail.md' || fail "REST comments must use scoped reply cap"
  pass "upstream issue and reply limits bind destination and target type, count blank lines, and preserve content checks"
}

test_issue_edit_gate_context() {
  local boundary="$TMP_ROOT/issue-edit-boundary" selectors expected out
  mkdir -p "$boundary"
  cp "$ROOT/bin/fm-gh-publish-policy.mjs" "$ROOT/bin/fm-arm-command-policy.mjs" "$boundary/"
  # Inspect the executable boundary, not implementation text. The existing
  # live-type tests cover the gate's extended-cap decision; this fixture
  # ensures multiple selectors cannot borrow the first selector's number.
  cat >"$boundary/fm-publish-gate.sh" <<'SH'
#!/usr/bin/env bash
[ "$1" = check-text ] && [ "$2" = --dest ] && [ "$3" = example-org/example-project ] || exit 1
[ "$4" = --issue ] && [ "$5" = "$FM_TEST_EXPECT_ISSUE" ] || exit 1
SH
  chmod +x "$boundary/fm-publish-gate.sh"
  for selectors in '3' '3 4' '3 https://github.com/example-org/example-project/pull/4'; do
    expected=unknown
    [ "$selectors" != 3 ] || expected=3
    out=$(FM_TEST_POLICY="$boundary/fm-gh-publish-policy.mjs" FM_TEST_SELECTORS="$selectors" FM_TEST_EXPECT_ISSUE="$expected" node --input-type=module - <<'JS'
import { pathToFileURL } from 'node:url';
const { decision } = await import(pathToFileURL(process.env.FM_TEST_POLICY));
const result = decision(`gh issue edit ${process.env.FM_TEST_SELECTORS} --repo example-org/example-project --body 'Technical update.'`);
if (result.decision !== 'allow') process.exit(1);
JS
    ) || fail "issue-edit context sent to gate is incorrect: $selectors: $out"
  done
  pass "single issue edits qualify by number and multi-target edits send unqualified gate context"
}

# Check the correction forms first so a local-commit regression fails promptly.
test_git_adapter_allows_document_correction_commit
test_git_adapter_refuses_correction_near_misses
test_git_adapter_refuses_correction_push_hook
test_identity_file_contract
test_pin_neutralizes_git_c_user_email
test_clean_push_passes
test_private_address_via_git_c_is_refused
test_private_address_via_author_flag_is_refused
test_private_address_in_squash_trailer_is_refused
test_denylist_term_in_content_is_refused
test_host_and_hardware_terms_are_refused
test_session_url_is_refused
test_added_then_deleted_in_one_push_is_refused
test_secret_added_then_deleted_is_refused_by_gitleaks
test_old_history_commit_is_refused
test_sensitive_branch_name_is_refused
test_home_path_rule_spares_placeholders
test_deletion_push_checks_destination_only
test_upstream_merge_scans_only_new_merge_content
test_cached_remote_refs_never_exempt_history
test_poison_is_checked_before_any_exemption
test_advertised_history_comes_from_the_trusted_git
test_amend_cherry_pick_and_rebase_keep_the_leak_visible
test_author_and_committer_email_config_keys
test_new_branch_and_tag_pushes
test_artifact_file_names_are_scanned
test_binary_and_empty_file_names_are_scanned
test_unlisted_github_destination_is_refused
test_missing_allowlist_refuses_network_and_allows_local
test_missing_private_config_refuses_public_push
test_missing_gitleaks_refuses_public_push
test_private_destination_needs_live_confirmation
test_private_check_ignores_worker_gh_and_proxy
test_owned_repos_pass_while_private
test_refusals_name_their_fix
test_suggest_allowlist_lists_only_confirmed_private_repos
test_disable_push_helper
test_install_refuses_foreign_hook
test_commit_msg_check
test_per_task_hooks_run_the_gate
test_keep_ai_trailers_still_runs_the_gate
test_pre_commit_checks_the_staged_change
test_secondmate_home_inherits_publish_guard
test_gh_guard
test_worker_worktree_uses_the_home_config
test_gh_guard_option_spellings
test_gh_guard_file_reads_run_alone
test_gh_guard_refuses_generated_text
test_gh_guard_covers_other_writes
test_gh_guard_help_is_a_boolean
test_gh_guard_url_selector_sets_the_repo
test_gh_guard_refuses_visibility_changes
test_gh_guard_refuses_api_write_queries
test_judge_override_is_captain_only
test_pr_text_shape_rules
test_integration_pr_body_limits
test_reply_limits_and_evidence_shapes
test_git_refusals
test_ci_commits_and_text
test_squash_sync_trailer_exemption_is_exact_sha
test_permission_fixtures_pass_the_secret_scan
test_policy_text
test_worker_gh_shim
test_runtime_stdin_adapter
test_no_mistakes_body_scope
test_no_mistakes_followup_body
test_runtime_sanitizer_protocol
test_contribution_poison_and_evidence_adapter
test_local_gate_transport_preserves_hooks
test_git_adapter_refuses_indirect_publication
test_git_adapter_checks_rewritten_destination
test_git_adapter_checks_branch_objects
test_git_adapter_checks_original_objects
test_git_adapter_refuses_empty_target
test_git_adapter_preserves_tracking
test_git_adapter_disables_recursive_publication
test_upstream_issue_and_reply_limits
test_issue_edit_gate_context

echo "# all fm-publish-gate tests passed"
