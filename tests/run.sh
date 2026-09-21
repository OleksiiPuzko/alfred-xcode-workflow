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
rm -f "$_FAIL_MARKER"

printf '\n%s passed, %s failed\n' "$TESTS_PASSED" "$TESTS_FAILED"
[ "$TESTS_FAILED" -eq 0 ] && [ "$_marker_has_failures" -eq 0 ]
