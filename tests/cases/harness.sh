# Tests for the test harness itself.

it "assert_eq passes on equal strings"
assert_eq "abc" "abc"

it "assert_contains finds a substring"
assert_contains "hello world" "lo wo"

it "assert_not_contains rejects a missing substring"
assert_not_contains "hello world" "zzz"

it "assert_ok accepts a succeeding command"
assert_ok true

it "assert_fails accepts a failing command"
assert_fails false

it "make_fixture_home creates a directory that exists"
_h="$(make_fixture_home)"
assert_exists "$_h"

it "make_fixture_home seeds a DerivedData folder"
assert_exists "$_h/Library/Developer/Xcode/DerivedData"

it "make_fixture_home returns a different path each call"
_h2="$(make_fixture_home)"
assert_not_contains "$_h" "$_h2"

it "assert_missing accepts a path that is not there"
assert_missing "$_h/nope/not/here"

it "REPO_ROOT points at a directory containing tests"
assert_exists "$REPO_ROOT/tests/run.sh"

# The failure-marker hardening in tests/run.sh: a failure recorded inside a
# subshell mutates TESTS_FAILED in a forked child process, a mutation that is
# lost when the subshell exits - so the runner's exit status must not rely on
# TESTS_FAILED alone. Proven here by actually running a sandboxed copy of
# tests/run.sh (not by inspecting its source) against fixture case files, so
# these assertions fail if the hardening is ever removed or weakened.

# Builds a throwaway REPO_ROOT-shaped tree containing a copy of the real
# tests/run.sh, so it self-locates REPO_ROOT to the sandbox and only sources
# whatever case files this helper drops into it.
_runner_sandbox() {
  local sandbox
  sandbox="$(mktemp -d "${TMPDIR:-/tmp}/xcodeclean-runner-sandbox.XXXXXX")"
  mkdir -p "$sandbox/tests/cases"
  cp "$REPO_ROOT/tests/run.sh" "$sandbox/tests/run.sh"
  printf '%s\n' "$sandbox"
}

_marker_glob_count() {
  ls "${TMPDIR:-/tmp}"/xcodeclean-test-failures.* 2>/dev/null | wc -l | tr -d ' '
}

_sandbox="$(_runner_sandbox)"
cat > "$_sandbox/tests/cases/swallowed.sh" <<'CASE'
(
  it "a failure inside a subshell"
  assert_eq "a" "b"
)
CASE

it "a subshell-swallowed failure still fails the sandboxed run"
_sandbox_out="$(bash "$_sandbox/tests/run.sh" 2>&1)"
assert_eq "$?" "1"

it "the swallowed failure is invisible to the sandboxed run's own tally"
assert_contains "$_sandbox_out" "0 passed, 0 failed"

rm -rf "$_sandbox"

_sandbox="$(_runner_sandbox)"
cat > "$_sandbox/tests/cases/passing.sh" <<'CASE'
it "a passing case"
assert_eq "a" "a"
CASE

it "a sandboxed run with only passing cases still exits zero"
bash "$_sandbox/tests/run.sh" >/dev/null 2>&1
assert_eq "$?" "0"

it "a sandboxed run's marker file does not survive it"
_markers_before="$(_marker_glob_count)"
bash "$_sandbox/tests/run.sh" >/dev/null 2>&1
assert_eq "$(_marker_glob_count)" "$_markers_before"

rm -rf "$_sandbox"

# The EXIT trap in tests/run.sh sweeps the fixture homes make_fixture_home
# handed out - roughly fifteen mktemp directories per run were otherwise left
# in TMPDIR forever. Proven by running the sandboxed copy and counting, so
# these fail if the trap is removed. The trap must also not touch the
# runner's exit status, which is what gates CI: bash preserves it across an
# EXIT trap only as long as the trap does not `exit` itself, so both the
# passing and the failing case are pinned below.

_fixture_glob_count() {
  ls -d "${TMPDIR:-/tmp}"/xcodeclean-fixture.* 2>/dev/null | wc -l | tr -d ' '
}

_sandbox="$(_runner_sandbox)"
cat > "$_sandbox/tests/cases/leaky.sh" <<'CASE'
_leaky_fixture="$(make_fixture_home)"
it "the sandboxed case built a fixture home"
assert_exists "$_leaky_fixture"
CASE

it "a sandboxed run that allocates a fixture home still exits zero"
_fixtures_before="$(_fixture_glob_count)"
bash "$_sandbox/tests/run.sh" >/dev/null 2>&1
assert_eq "$?" "0"

it "the sandboxed run leaves no fixture home behind"
assert_eq "$(_fixture_glob_count)" "$_fixtures_before"

_fixture_list_glob_count() {
  ls -d "${TMPDIR:-/tmp}"/xcodeclean-fixture-list.* 2>/dev/null | wc -l | tr -d ' '
}

it "a sandboxed run's fixture list file does not survive it either"
_lists_before="$(_fixture_list_glob_count)"
bash "$_sandbox/tests/run.sh" >/dev/null 2>&1
assert_eq "$(_fixture_list_glob_count)" "$_lists_before"

rm -rf "$_sandbox"

# Same again with a genuinely failing case: the cleanup trap must not mask
# the non-zero status.
_sandbox="$(_runner_sandbox)"
cat > "$_sandbox/tests/cases/leaky_fail.sh" <<'CASE'
_leaky_fixture="$(make_fixture_home)"
it "a failing case alongside a fixture home"
assert_eq "a" "b"
CASE

it "the cleanup trap does not mask a failing run's exit status"
_fixtures_before="$(_fixture_glob_count)"
bash "$_sandbox/tests/run.sh" >/dev/null 2>&1
assert_eq "$?" "1"

it "a failing sandboxed run still cleans up its fixture home"
assert_eq "$(_fixture_glob_count)" "$_fixtures_before"

rm -rf "$_sandbox"
