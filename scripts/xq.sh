#!/bin/bash
# `xq` - quit Xcode and reap the helper processes it leaves behind.
#
# Reaping the helpers is the actual fix when Xcode is idle but eating a core.
# xcodebuild and Simulator.app are deliberately untouched: a running xcodebuild
# may be someone's build or a CI job, not a stray.
#
# Deliberately standalone: does not source common.sh. Task 7's executor
# invokes this as a subprocess before cleaning DerivedData, and deleting
# DerivedData underneath a running Xcode corrupts its index.
#
# Three modes:
#   (no flag)         AppleScript quit -> SIGTERM -> SIGKILL. Typing `xq`
#                     is choosing a force-quit command.
#   --force           straight to SIGKILL.
#   --graceful-only   AppleScript quit, then give up. Used by xcl-run.sh,
#                     which aborts the whole clean if Xcode stays alive.

if [ -z "${XQ_LIB_ONLY:-}" ]; then
  set -euo pipefail
fi

XQ_HELPERS="SourceKitService swift-frontend XCBBuildService IBAgent SKAgent XCPreviewAgent"

XQ_GRACEFUL_POLLS=20   # 20 x 0.25s = 5s
XQ_TERM_POLLS=8        #  8 x 0.25s = 2s

xq_pids() {
  pgrep -x "$1" 2>/dev/null || true
}

# The exit status matters and must not be discarded. A denied (or simply
# unanswered) Automation/TCC prompt - "Alfred wants to control Xcode" - fails
# here, and is otherwise indistinguishable from a successful quit request. The
# standalone ladder still escalates afterwards, but at least says why; the
# --graceful-only path treats a failure here as "Xcode did not quit".
xq_applescript_quit() {
  if osascript -e 'tell application "Xcode" to quit' >/dev/null 2>&1; then
    return 0
  fi
  printf 'xq: could not ask Xcode to quit (Automation permission denied, or Xcode is not scriptable)\n' >&2
  return 1
}

xq_signal() {
  pkill -"$1" -x "$2" >/dev/null 2>&1 || true
}

xq_sleep() {
  sleep "$1"
}

xq_alive() {
  [ -n "$(xq_pids "$1")" ]
}

# Polls up to $2 times, returning 0 as soon as the process is gone.
xq_wait_for_exit() {
  local name="$1" polls="$2" i=0
  while [ "$i" -lt "$polls" ]; do
    if ! xq_alive "$name"; then
      return 0
    fi
    xq_sleep 0.25
    i=$((i + 1))
  done
  ! xq_alive "$name"
}

main() {
  local force=0 graceful_only=0 helper reaped=0

  case "${1:-}" in
    --force) force=1 ;;
    # Asks politely and gives up rather than escalating. This is the mode
    # `xcl` uses: someone who typed `xq` chose a force-quit command, but
    # someone who picked "Quit Xcode & clean everything" off a cache-cleaning
    # list did not - and a modal "save the changes?" sheet, which the
    # AppleScript quit itself raises, looks exactly like a hang to the
    # escalation ladder. SIGTERM does not run a Cocoa app's
    # applicationShouldTerminate, so neither signal is graceful; escalating
    # here would destroy the one non-regenerable thing this workflow can
    # touch. Refusing to clean is the correct outcome instead.
    --graceful-only) graceful_only=1 ;;
    "") ;;
    *)
      printf 'usage: xq.sh [--force|--graceful-only]\n' >&2
      return 2
      ;;
  esac

  if ! xq_alive Xcode; then
    printf "Xcode wasn't running\n"
    return 0
  fi

  if [ "$graceful_only" -eq 1 ]; then
    if ! xq_applescript_quit || ! xq_wait_for_exit Xcode "$XQ_GRACEFUL_POLLS"; then
      # Xcode is still there, so its helpers are still in use: reap nothing.
      printf "Xcode wouldn't quit\n"
      return 1
    fi
  elif [ "$force" -eq 1 ]; then
    xq_signal KILL Xcode
  else
    xq_applescript_quit || true
    if ! xq_wait_for_exit Xcode "$XQ_GRACEFUL_POLLS"; then
      xq_signal TERM Xcode
      if ! xq_wait_for_exit Xcode "$XQ_TERM_POLLS"; then
        xq_signal KILL Xcode
      fi
    fi
  fi

  for helper in $XQ_HELPERS; do
    if xq_alive "$helper"; then
      xq_signal KILL "$helper"
      reaped=$((reaped + 1))
    fi
  done

  if [ "$reaped" -gt 0 ]; then
    printf 'Quit Xcode + %s helpers\n' "$reaped"
  else
    printf 'Quit Xcode\n'
  fi
}

if [ -z "${XQ_LIB_ONLY:-}" ]; then
  main "$@"
fi
