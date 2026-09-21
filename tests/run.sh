#!/bin/bash
# Plain-bash test runner. No bats, no Homebrew: anyone who clones can run it.
# Deliberately does NOT use `set -e` — assertions must be able to fail without
# taking the runner down with them.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_ROOT

TESTS_PASSED=0
TESTS_FAILED=0
CURRENT_CASE="(unnamed)"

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

printf '\n%s passed, %s failed\n' "$TESTS_PASSED" "$TESTS_FAILED"
[ "$TESTS_FAILED" -eq 0 ]
