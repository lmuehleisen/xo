#!/usr/bin/env bash
# Checked gh entry point for Codex and OpenCode ship and scout workers.
#
# Those workers have no pre-tool hook path that runs the publish policy: Codex
# workers launch with hooks disabled (its hook-trust dialog cannot be answered
# unattended), and the generated OpenCode worker plugin carries no tool hook.
# bin/fm-spawn.sh therefore puts a per-task directory holding only a `gh` shim
# first on the worker's PATH. The shim runs this script, which evaluates the
# exact argv through the same transport every other worker uses
# (bin/fm-arm-pretool-check.sh --publish-only, which owns the policy and its
# AI-judge budget) and then execs the real gh only when the policy allows.
# Reads pass because the policy allows them; a refusal exits 1 without running
# gh, and a check that cannot run refuses too.
# Codex launches also pass -c allow_login_shell=false, because a login shell's
# profile (Homebrew shellenv, path_helper) re-prepends the real gh's directory
# ahead of this one.
# This is detection and friction against accidental unchecked publication,
# not a sandbox: a worker that calls the real gh by absolute path bypasses it.
#
# Usage:
#   fm-gh-worker-guard.sh install <guard-dir>
#       Create <guard-dir> holding one executable `gh` shim that runs
#       `fm-gh-worker-guard.sh run <guard-dir> "$@"` from this code root.
#   fm-gh-worker-guard.sh env-file <guard-dir> <out-file>
#       Write <out-file> as one plain export statement that puts <guard-dir>
#       first on the PATH this process inherited (dropping any earlier copy).
#       The launch runs it in the pane and sources the result, so the pane
#       shell (fish included) parses only a simple command and an export.
#   fm-gh-worker-guard.sh run <guard-dir> [gh-args...]
#       Check `gh <gh-args>` and exec the first gh on PATH outside
#       <guard-dir> when allowed. Exit 1 on a refusal, 127 when no real gh.
set -u
unset CDPATH

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || exit 1

usage() {
  cat >&2 <<'EOF'
Usage:
  fm-gh-worker-guard.sh install <guard-dir>
  fm-gh-worker-guard.sh env-file <guard-dir> <out-file>
  fm-gh-worker-guard.sh run <guard-dir> [gh-args...]
EOF
  exit 2
}

# Set SQ to $1 single-quoted for a POSIX or fish shell. Parameter expansion,
# not command substitution, so trailing newlines in an argument survive.
sq() {
  local q="'" r="'\\''"
  SQ="'${1//$q/$r}'"
}

# Split PATH on colons into ENTRIES without word splitting or globbing.
path_entries() {
  ENTRIES=()
  [ -n "${PATH:-}" ] || return 0
  IFS=: read -r -a ENTRIES <<<"$PATH"
}

resolve_dir() {
  (cd -- "$1" 2>/dev/null && pwd -P)
}

install_shim() {
  local dir=$1 tmp
  [ -n "$dir" ] || usage
  (umask 077 && mkdir -p -- "$dir") || return 1
  dir=$(resolve_dir "$dir") || return 1
  local self target
  sq "$SCRIPT_DIR/fm-gh-worker-guard.sh"
  self=$SQ
  sq "$dir"
  target=$SQ
  tmp=$(mktemp "$dir/.gh.XXXXXX") || return 1
  if ! printf '#!/bin/sh\nexec %s run %s "$@"\n' "$self" "$target" >"$tmp" ||
    ! chmod 700 "$tmp" || ! mv -f "$tmp" "$dir/gh"; then
    rm -f "$tmp"
    return 1
  fi
}

write_env_file() {
  local dir=$1 out=$2 entry real new='' tmp
  [ -n "$dir" ] && [ -n "$out" ] || usage
  dir=$(resolve_dir "$dir") || {
    echo "error: cannot resolve gh guard directory $1" >&2
    return 1
  }
  path_entries
  for entry in "${ENTRIES[@]+"${ENTRIES[@]}"}"; do
    [ -n "$entry" ] || continue
    real=$(resolve_dir "$entry") || real=$entry
    [ "$real" != "$dir" ] || continue
    new="$new:$entry"
  done
  sq "$dir$new"
  tmp=$(mktemp "$out.XXXXXX") || return 1
  if ! printf 'export PATH=%s\n' "$SQ" >"$tmp" || ! mv -f "$tmp" "$out"; then
    rm -f "$tmp"
    return 1
  fi
}

refuse() {
  printf 'fm-gh-worker-guard: REFUSED: %s\n' "$1" >&2
  exit 1
}

run_checked() {
  local dir=$1 guard cmd arg err rc reason entry real
  shift
  guard=$(resolve_dir "$dir") || guard=$dir
  cmd=gh
  for arg in "$@"; do
    sq "$arg"
    cmd="$cmd $SQ"
  done
  err=$("$SCRIPT_DIR/fm-arm-pretool-check.sh" --publish-only --claude --command "$cmd" 2>&1 >/dev/null </dev/null)
  rc=$?
  case "$rc" in
    0) ;;
    2)
      reason=$(printf '%s' "$err" | jq -r '.systemMessage // empty' 2>/dev/null) || reason=
      refuse "${reason:-${err:-denied by the publish policy}}"
      ;;
    *) refuse "the publish policy check could not run (exit $rc)" ;;
  esac
  path_entries
  for entry in "${ENTRIES[@]+"${ENTRIES[@]}"}"; do
    [ -n "$entry" ] || continue
    real=$(resolve_dir "$entry") || continue
    [ "$real" != "$guard" ] || continue
    if [ -f "$entry/gh" ] && [ -x "$entry/gh" ]; then
      exec "$entry/gh" "$@"
    fi
  done
  echo "fm-gh-worker-guard: no gh found on PATH outside $guard" >&2
  exit 127
}

case "${1:-}" in
  install)
    [ "$#" -eq 2 ] || usage
    install_shim "$2"
    ;;
  env-file)
    [ "$#" -eq 3 ] || usage
    write_env_file "$2" "$3"
    ;;
  run)
    [ "$#" -ge 2 ] || usage
    shift
    run_checked "$@"
    ;;
  -h | --help) usage ;;
  *) usage ;;
esac
