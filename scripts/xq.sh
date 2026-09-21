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

if [ -z "${XQ_LIB_ONLY:-}" ]; then
  set -euo pipefail
fi

XQ_HELPERS="SourceKitService swift-frontend XCBBuildService IBAgent SKAgent XCPreviewAgent"

XQ_GRACEFUL_POLLS=20   # 20 x 0.25s = 5s
XQ_TERM_POLLS=8        #  8 x 0.25s = 2s

xq_pids() {
  pgrep -x "$1" 2>/dev/null || true
}

xq_applescript_quit() {
  osascript -e 'tell application "Xcode" to quit' >/dev/null 2>&1 || true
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
  local force=0 helper reaped=0

  if [ "${1:-}" = "--force" ]; then
    force=1
  fi

  if ! xq_alive Xcode; then
    printf "Xcode wasn't running\n"
    return 0
  fi

  if [ "$force" -eq 1 ]; then
    xq_signal KILL Xcode
  else
    xq_applescript_quit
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
