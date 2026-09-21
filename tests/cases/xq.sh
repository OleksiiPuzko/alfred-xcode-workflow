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

  local XQ_ALIVE_FILE XQ_LOG_FILE XQ_HELPERS_ALIVE _state _out _rc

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
  # Stands in for a denied/unanswered Automation (TCC) prompt or an
  # unscriptable Xcode: osascript exits non-zero and Xcode stays alive.
  _applescript_fails() {
    xq_applescript_quit() {
      printf ' applescript-failed' >> "$XQ_LOG_FILE"
      return 1
    }
  }
  _applescript_succeeds() {
    xq_applescript_quit() { printf ' applescript' >> "$XQ_LOG_FILE"; }
  }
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

  # --- --graceful-only: the mode xcl-run.sh uses -------------------------
  #
  # The escalation ladder above is right for someone who typed `xq`. It is
  # wrong for someone who picked "Quit Xcode & clean everything" off a
  # cache-cleaning list: the AppleScript quit itself raises the modal "Do
  # you want to save the changes?" sheet, and seven seconds later the
  # ladder SIGKILLs a perfectly healthy Xcode with the unsaved buffers
  # still in it. These cases pin that --graceful-only never escalates.

  it "--graceful-only asks politely"
  _scenario 1 ""
  main --graceful-only >/dev/null
  assert_contains "$(_log)" "applescript"

  it "--graceful-only reports success when Xcode goes away"
  _scenario 1 ""
  assert_ok main --graceful-only

  it "--graceful-only still reaps helpers once Xcode is gone"
  _scenario 1 "SourceKitService"
  _out="$(main --graceful-only)"
  assert_contains "$(_log)" "signal:KILL:SourceKitService"

  it "--graceful-only reports the quit like the standalone path does"
  assert_contains "$_out" "Quit Xcode"

  # Xcode survives far more polls than XQ_GRACEFUL_POLLS: the "modal save
  # dialog is open" scenario.
  _scenario 40 "SourceKitService"
  _rc=0
  _out="$(main --graceful-only)" || _rc=$?

  it "--graceful-only does not escalate to TERM when Xcode stays alive"
  assert_not_contains "$(_log)" "signal:TERM"

  it "--graceful-only does not escalate to KILL when Xcode stays alive"
  assert_not_contains "$(_log)" "signal:KILL:Xcode"

  it "--graceful-only does not reap helpers of an Xcode that is still running"
  assert_not_contains "$(_log)" "signal:KILL:SourceKitService"

  it "--graceful-only reports the refusal"
  assert_contains "$_out" "wouldn't quit"

  it "--graceful-only exits non-zero when Xcode stays alive"
  assert_eq "$_rc" "1"

  # The case the ledger flagged as missing: the AppleScript quit itself
  # fails (Automation denied) and Xcode stays alive. Before the fix,
  # xq_applescript_quit swallowed its own exit status with `|| true`, so a
  # denial was indistinguishable from a successful quit request and the
  # ladder ran on to SIGKILL.
  _applescript_fails
  _scenario 40 "SourceKitService"
  _rc=0
  _out="$(main --graceful-only)" || _rc=$?

  it "--graceful-only records that the AppleScript quit failed"
  assert_contains "$(_log)" "applescript-failed"

  it "--graceful-only does not escalate when the AppleScript quit fails"
  assert_not_contains "$(_log)" "signal:"

  it "--graceful-only reports the refusal when the AppleScript quit fails"
  assert_contains "$_out" "wouldn't quit"

  it "--graceful-only exits non-zero when the AppleScript quit fails"
  assert_eq "$_rc" "1"

  # Standalone `xq` keeps the full ladder even when AppleScript fails -
  # someone who typed a force-quit command chose that.
  _scenario 40 ""
  main >/dev/null

  it "standalone xq still escalates to KILL when the AppleScript quit fails"
  assert_contains "$(_log)" "signal:KILL:Xcode"

  _applescript_succeeds

  it "--graceful-only on an absent Xcode reports it and succeeds"
  _scenario 0 ""
  assert_contains "$(main --graceful-only)" "Xcode wasn't running"

  it "--graceful-only sends no AppleScript when Xcode is absent"
  assert_not_contains "$(_log)" "applescript"

  it "an unknown flag is rejected"
  _scenario 1 ""
  assert_fails main --wat

  rm -rf "$_state"

  # These names are entirely private to this case file (no other case file
  # or library defines xq_pids/xq_signal/etc.), but unset them anyway so a
  # future case file sourcing xq.sh fresh is never shadowed by these stubs.
  unset -f _scenario _log _applescript_fails _applescript_succeeds \
    xq_pids xq_applescript_quit xq_signal xq_sleep \
    xq_alive xq_wait_for_exit main
}
_xq_cases
