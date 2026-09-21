#!/bin/bash
# Performs one cleanup action for the `xcl` keyword. Argument is a target id
# from the table, or `all`.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

QUIT_CMD="${XCODE_CLEAN_QUIT_CMD:-$SCRIPT_DIR/xq.sh}"
SIMCTL_CMD="${XCODE_CLEAN_SIMCTL_CMD:-}"

quit_xcode_if_needed() {
  if xcode_is_running; then
    "$QUIT_CMD" >/dev/null 2>&1 || true
  fi
}

clean_one() {
  local id="$1" method path
  method="$(target_field "$id" 5)" || return 1

  case "$method" in
    simctl)
      if [ "$DRY_RUN" = "1" ]; then
        printf 'DRY_RUN: simctl delete unavailable\n'
        return 0
      fi
      if [ -n "$SIMCTL_CMD" ]; then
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
    *)
      printf 'unknown method for target %s\n' "$id" >&2
      return 1
      ;;
  esac
}

main() {
  local arg="${1:-}" id cleaned=0

  if [ -z "$arg" ]; then
    printf 'usage: xcl-run.sh <target-id|all>\n' >&2
    return 1
  fi

  if [ "$arg" = "all" ]; then
    quit_xcode_if_needed
    while IFS= read -r id; do
      [ "$(target_field "$id" 4)" = "yes" ] || continue
      target_exists "$id" || continue
      clean_one "$id" >/dev/null
      cleaned=$((cleaned + 1))
    done <<EOF
$(target_ids)
EOF
    printf 'Cleaned %s targets\n' "$cleaned"
    return 0
  fi

  target_field "$arg" 1 >/dev/null || return 1

  if [ "$arg" = "derived-data" ]; then
    quit_xcode_if_needed
  fi

  clean_one "$arg" >/dev/null

  if [ "$(target_field "$arg" 5)" = "trash" ]; then
    printf '%s moved to the Trash\n' "$(target_field "$arg" 2)"
  else
    printf 'Cleaned %s\n' "$(target_field "$arg" 2)"
  fi
}

main "$@"
