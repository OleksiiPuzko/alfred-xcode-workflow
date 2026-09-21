#!/bin/bash
# Plain-bash test runner. No bats, no Homebrew: anyone who clones can run it.
# Deliberately does NOT use `set -e` — assertions must be able to fail without
# taking the runner down with them.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_ROOT

TESTS_PASSED=0
TESTS_FAILED=0
CURRENT_CASE="(unnamed)"

# A failure recorded inside a subshell (e.g. a case file that wraps its body
# in `( ... )`) mutates TESTS_FAILED in a forked child process, and that
# mutation is lost when the subshell exits - the parent's TESTS_FAILED never
# sees it, and the run can report success despite a real failure. A marker
# file is not scoped to a process the way a shell variable is: any subshell
# that inherits it can still append to it, and the write survives after the
# subshell exits. Created fresh per run, removed at the end, and checked
# alongside TESTS_FAILED for the final exit status.
_FAIL_MARKER="$(mktemp "${TMPDIR:-/tmp}/xcodeclean-test-failures.XXXXXX")"

# Every fixture home make_fixture_home hands out is recorded here and removed
# on exit. Case files cannot reliably remove their own: several are still
# being read by assertions that run long after the file that created them,
# and a run that dies mid-suite would skip any per-file cleanup anyway. Left
# unswept, this leaked around 15 directories per run into TMPDIR forever.
#
# The trap deliberately does NOT call `exit`: bash preserves the script's
# original exit status across an EXIT trap unless the trap exits itself, and
# that status is what gates CI. Nothing in here may change it.
_FIXTURE_LIST="$(mktemp "${TMPDIR:-/tmp}/xcodeclean-fixture-list.XXXXXX")"

_cleanup() {
  local dir
  if [ -f "$_FIXTURE_LIST" ]; then
    while IFS= read -r dir; do
      # Belt and braces: only ever remove a directory whose name is one
      # mktemp produced from make_fixture_home's own template.
      case "${dir##*/}" in
        xcodeclean-fixture.??????)
          if [ -d "$dir" ]; then rm -rf "$dir"; fi
          ;;
      esac
    done < "$_FIXTURE_LIST"
  fi
  rm -f "$_FIXTURE_LIST" "$_FAIL_MARKER"
}
trap _cleanup EXIT

it() {
  CURRENT_CASE="$1"
}

_pass() {
  printf '  ok   %s\n' "$CURRENT_CASE"
  TESTS_PASSED=$((TESTS_PASSED + 1))
}

_fail() {
  printf '  FAIL %s\n       %s\n' "$CURRENT_CASE" "$1"
  TESTS_FAILED=$((TESTS_FAILED + 1))
  printf '%s\n' "$CURRENT_CASE" >> "$_FAIL_MARKER"
}

assert_eq() {
  if [ "$1" = "$2" ]; then _pass; else _fail "expected [$2], got [$1]"; fi
}

assert_contains() {
  case "$1" in
    *"$2"*) _pass ;;
    *) _fail "expected [$1] to contain [$2]" ;;
  esac
}

assert_not_contains() {
  case "$1" in
    *"$2"*) _fail "expected [$1] NOT to contain [$2]" ;;
    *) _pass ;;
  esac
}

assert_ok() {
  if "$@" >/dev/null 2>&1; then _pass; else _fail "expected success: $*"; fi
}

assert_fails() {
  if "$@" >/dev/null 2>&1; then _fail "expected failure: $*"; else _pass; fi
}

assert_exists() {
  if [ -e "$1" ]; then _pass; else _fail "expected path to exist: $1"; fi
}

assert_missing() {
  if [ -e "$1" ]; then _fail "expected path to be gone: $1"; else _pass; fi
}

# Builds a throwaway home tree with the directories the workflow knows about.
make_fixture_home() {
  local h
  h="$(mktemp -d "${TMPDIR:-/tmp}/xcodeclean-fixture.XXXXXX")"
  printf '%s\n' "$h" >> "$_FIXTURE_LIST"
  mkdir -p "$h/Library/Developer/Xcode/DerivedData"
  mkdir -p "$h/.Trash"
  printf '%s' "$h"
}

for _case_file in "$REPO_ROOT"/tests/cases/*.sh; do
  [ -e "$_case_file" ] || continue
  printf '%s\n' "$(basename "$_case_file")"
  # shellcheck disable=SC1090
  . "$_case_file"
done

_marker_has_failures=1
[ -s "$_FAIL_MARKER" ] || _marker_has_failures=0
# The marker file itself is removed by the EXIT trap, alongside the fixtures.

printf '\n%s passed, %s failed\n' "$TESTS_PASSED" "$TESTS_FAILED"
[ "$TESTS_FAILED" -eq 0 ] && [ "$_marker_has_failures" -eq 0 ]
