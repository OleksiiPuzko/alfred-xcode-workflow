# Quit escalation, with the process primitives stubbed out.
#
# The body runs inside a function with XQ_LIB_ONLY `local` to it, per this
# project's established case-file shape (see targets.sh for the full
# rationale for that shape over a `( ... )` subshell or a bare top-level
# export): a subshell forks a new process, so `_pass`/`_fail` (from
# tests/run.sh) would mutate TESTS_PASSED/TESTS_FAILED in that forked
# child, and the mutation would be lost when the subshell exits - letting
# a failing suite report success with exit 0.
#
# Stub state lives in files, not variables: xq_alive calls xq_pids inside
# a command substitution `$(...)`, which is itself a subshell. A stub that
# decremented a counter held in a shell variable would have that
# decrement discarded every time (the parent never sees a subshell's
# variable writes), so "is Xcode gone yet?" would answer "still alive"
# forever and the polite-quit test would never reach its assertion.
# XQ_LOG_FILE similarly accumulates what the stubs were asked to do, and
# _log reads it back.

_xq_cases() {
  local XQ_LIB_ONLY=1
  . "$REPO_ROOT/scripts/xq.sh"

  local XQ_ALIVE_FILE XQ_LOG_FILE XQ_HELPERS_ALIVE _state _out

  _state="$(mktemp -d "${TMPDIR:-/tmp}/xcodeclean-xq.XXXXXX")"
  XQ_ALIVE_FILE="$_state/alive"
  XQ_LOG_FILE="$_state/log"
  XQ_HELPERS_ALIVE=""

  # Resets the stubs. $1 = how many polls Xcode survives, $2 = live helpers.
  _scenario() {
    printf '%s' "$1" > "$XQ_ALIVE_FILE"
    : > "$XQ_LOG_FILE"
    XQ_HELPERS_ALIVE="${2:-}"
  }

  _log() {
    cat "$XQ_LOG_FILE"
  }

  xq_pids() {
    local n
    case "$1" in
      Xcode)
        n="$(cat "$XQ_ALIVE_FILE")"
        if [ "$n" -gt 0 ]; then
          printf '%s' "$((n - 1))" > "$XQ_ALIVE_FILE"
          printf '111\n'
        fi
        ;;
      *)
        case " $XQ_HELPERS_ALIVE " in
          *" $1 "*) printf '222\n' ;;
        esac
        ;;
    esac
  }
  xq_applescript_quit() { printf ' applescript' >> "$XQ_LOG_FILE"; }
  xq_signal() { printf ' signal:%s:%s' "$1" "$2" >> "$XQ_LOG_FILE"; }
  xq_sleep() { :; }

  it "reports when Xcode was not running"
  _scenario 0 ""
  assert_contains "$(main)" "Xcode wasn't running"

  it "does not send AppleScript when Xcode is absent"
  assert_not_contains "$(_log)" "applescript"

  it "asks politely first when Xcode is running"
  _scenario 1 ""
  main >/dev/null
  assert_contains "$(_log)" "applescript"

  it "does not escalate when the polite quit works"
  assert_not_contains "$(_log)" "signal:TERM"

  it "escalates to TERM when Xcode ignores the polite quit"
  _scenario 40 ""
  main >/dev/null
  assert_contains "$(_log)" "signal:TERM:Xcode"

  it "escalates to KILL when TERM is also ignored"
  assert_contains "$(_log)" "signal:KILL:Xcode"

  it "--force skips straight to KILL"
  _scenario 40 ""
  main --force >/dev/null
  assert_contains "$(_log)" "signal:KILL:Xcode"

  it "--force sends no AppleScript"
  assert_not_contains "$(_log)" "applescript"

  it "reaps the helper processes that were alive"
  _scenario 1 "SourceKitService XCBBuildService"
  _out="$(main)"
  assert_contains "$(_log)" "signal:KILL:SourceKitService"

  it "does not signal helpers that were not running"
  assert_not_contains "$(_log)" "signal:KILL:IBAgent"

  it "reports the helper count"
  assert_contains "$_out" "2 helpers"

  it "reports Xcode itself in the summary"
  assert_contains "$_out" "Quit Xcode"

  it "leaves xcodebuild alone"
  assert_not_contains "$XQ_HELPERS" "xcodebuild"

  it "leaves Simulator alone"
  assert_not_contains "$XQ_HELPERS" "Simulator"

  rm -rf "$_state"

  # These names are entirely private to this case file (no other case file
  # or library defines xq_pids/xq_signal/etc.), but unset them anyway so a
  # future case file sourcing xq.sh fresh is never shadowed by these stubs.
  unset -f _scenario _log xq_pids xq_applescript_quit xq_signal xq_sleep \
    xq_alive xq_wait_for_exit main
}
_xq_cases
