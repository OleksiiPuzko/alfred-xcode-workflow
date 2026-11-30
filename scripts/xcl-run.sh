#!/bin/bash
# Performs one cleanup action for the `xcl` keyword. Argument is a target id
# from the table, or `all`.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

QUIT_CMD="${XCODE_CLEAN_QUIT_CMD:-$SCRIPT_DIR/xq.sh}"
SIMCTL_CMD="${XCODE_CLEAN_SIMCTL_CMD:-}"

# Set to 1 by quit_xcode_if_needed only when it actually invoked $QUIT_CMD,
# so the summary line can truthfully say so.
QUIT_PERFORMED=0

# Returns non-zero when Xcode was running and would not go away. Nobody who
# asked to delete regenerable caches also asked to lose unsaved source, so
# --graceful-only is used here and a refusal aborts the run rather than
# escalating to SIGTERM/SIGKILL the way a bare `xq` does. DerivedData will
# still be there next time.
quit_xcode_if_needed() {
  if xcode_is_running; then
    # DRY_RUN must never touch the real Xcode process. Without this guard,
    # `DRY_RUN=1 xcl-run.sh all` with Xcode running would still shell out to
    # xq.sh, which asks Xcode to quit for real - the opposite of "inert".
    if [ "$DRY_RUN" = "1" ]; then
      printf 'DRY_RUN: quit Xcode\n' >&2
      return 0
    fi
    # stdout is swallowed (xq.sh prints its own summary line, and this
    # script's stdout carries exactly one line of its own); stderr is let
    # through so a denied Automation prompt is visible in Alfred's debugger.
    if ! "$QUIT_CMD" --graceful-only >/dev/null; then
      return 1
    fi
    QUIT_PERFORMED=1
  fi
}

clean_one() {
  local id="$1" method path
  method="$(target_field "$id" 5)" || return 1

  case "$method" in
    simctl)
      if [ "$DRY_RUN" = "1" ]; then
        printf 'DRY_RUN: simctl delete unavailable\n' >&2
        return 0
      fi
      if [ -n "$SIMCTL_CMD" ]; then
        # Deliberately unquoted: XCODE_CLEAN_SIMCTL_CMD is a test seam that
        # may be a multi-word override (command plus arguments), and
        # quoting it would pass the whole string as a single argument
        # instead.
        # shellcheck disable=SC2086
        $SIMCTL_CMD >/dev/null 2>&1 || true
      else
        xcrun simctl delete unavailable >/dev/null 2>&1 || true
      fi
      ;;
    trash)
      path="$(target_path "$id")"
      trash_path "$path"
      ;;
    rm)
      path="$(target_path "$id")"
      safe_rm "$path"
      ;;
    children)
      # One refused child (a symlink, say) fails the row but must not stop
      # the others: the point of the row is the space the rest gives back.
      local root child refused=0
      while IFS=$'\t' read -r root child; do
        if [ -z "$child" ]; then continue; fi
        if ! safe_rm_child "$root" "$child"; then refused=1; fi
      done <<EOF
$(target_children "$id")
EOF
      [ "$refused" -eq 0 ]
      ;;
    *)
      printf 'unknown method for target %s\n' "$id" >&2
      return 1
      ;;
  esac
}

main() {
  local arg="${1:-}" id ids cleaned=0 failed=0 prefix="" suffix=""

  if [ -z "$arg" ]; then
    printf 'usage: xcl-run.sh <target-id|all>\n' >&2
    return 1
  fi

  if [ "$DRY_RUN" = "1" ]; then
    prefix="DRY_RUN: "
  fi

  if [ "$arg" = "all" ]; then
    if ! quit_xcode_if_needed; then
      printf "%sXcode wouldn't quit - nothing cleaned\n" "$prefix"
      return 1
    fi
    if [ "$QUIT_PERFORMED" = "1" ]; then
      suffix=" (Xcode quit)"
    fi
    ids="$(target_ids)"
    while IFS= read -r id; do
      [ "$(target_field "$id" 4)" = "yes" ] || continue
      target_exists "$id" || continue
      # A single failing target (e.g. one whose path resolves outside home,
      # which validate_target_path refuses) must not abort the rest of the
      # run under `set -e` - the `if` form keeps that failure local.
      if clean_one "$id" >/dev/null; then
        cleaned=$((cleaned + 1))
      else
        failed=$((failed + 1))
      fi
    done <<EOF
$ids
EOF
    if [ "$failed" -gt 0 ]; then
      printf '%sCleaned %s targets, %s failed%s\n' "$prefix" "$cleaned" "$failed" "$suffix"
      return 1
    fi
    printf '%sCleaned %s targets%s\n' "$prefix" "$cleaned" "$suffix"
    return 0
  fi

  target_field "$arg" 1 >/dev/null || return 1

  # Both delete what a running Xcode has open: its project index, or the
  # caches its compiler is writing.
  if [ "$arg" = "derived-data" ] || [ "$arg" = "dd-caches" ]; then
    if ! quit_xcode_if_needed; then
      printf "%sXcode wouldn't quit - nothing cleaned\n" "$prefix"
      return 1
    fi
    if [ "$QUIT_PERFORMED" = "1" ]; then
      suffix=" (Xcode quit)"
    fi
  fi

  # Same defect class as the `all` loop, on the more commonly used path: a
  # bare `clean_one` call under `set -e` would abort with no summary line
  # and no accounting when the target's path resolves outside home (e.g. a
  # symlinked DerivedData). The `if` form keeps that failure reportable.
  if clean_one "$arg" >/dev/null; then
    if [ "$(target_field "$arg" 5)" = "trash" ]; then
      printf '%s%s moved to the Trash%s\n' "$prefix" "$(target_field "$arg" 2)" "$suffix"
    else
      printf '%sCleaned %s%s\n' "$prefix" "$(target_field "$arg" 2)" "$suffix"
    fi
    return 0
  fi

  printf '%sFailed to clean %s%s\n' "$prefix" "$(target_field "$arg" 2)" "$suffix"
  return 1
}

main "$@"
