#!/bin/bash
# Alfred script filter for the `xcl` keyword. Emits the list of cleanable
# Xcode caches present on this machine. Deletes nothing.

# -E matters: without errtrace the ERR trap below is not inherited by
# functions, and a failure inside main() would reach Alfred as empty output
# instead of an error row.
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

# Any failure still has to leave Alfred with parseable JSON.
emit_error() {
  printf '{"items":[{"uid":"error","title":"Xcode Cleanup failed","subtitle":"%s","arg":"","valid":false}]}\n' \
    "$(json_escape "$1")"
  exit 0
}
trap 'emit_error "unexpected error on line $LINENO"' ERR

main() {
  local id label emoji running=0 present_all=0 archives_present=0 title subtitle

  if xcode_is_running; then
    running=1
  fi

  # Count the clean-everything targets before emitting, so the first row can
  # say how many there are.
  while IFS= read -r id; do
    if [ "$(target_field "$id" 4)" = "yes" ] && target_exists "$id"; then
      present_all=$((present_all + 1))
    fi
  done <<EOF
$(target_ids)
EOF

  if target_exists archives; then
    archives_present=1
  fi

  json_reset

  if [ "$present_all" -eq 0 ] && [ "$archives_present" -eq 0 ]; then
    json_add_item "empty" "Nothing to clean" "No Xcode caches found on this Mac" "" "false"
    json_emit
    return 0
  fi

  if [ "$present_all" -gt 0 ]; then
    if [ "$running" -eq 1 ]; then
      title="🧹 Quit Xcode & clean everything"
      subtitle="$present_all targets - Xcode is running"
    else
      title="🧹 Clean everything"
      subtitle="$present_all targets"
    fi
    json_add_item "all" "$title" "$subtitle" "all"
  fi

  while IFS= read -r id; do
    # `if ... then continue; fi`, not `[ ... ] && continue`: the && form
    # returns 1 when false, which `set -e` would treat as a fatal error.
    if [ "$id" = "archives" ]; then continue; fi
    target_exists "$id" || continue
    label="$(target_field "$id" 2)"
    emoji="$(target_field "$id" 7)"
    subtitle="$(target_subtitle "$id")"
    if [ "$running" -eq 1 ] && [ "$id" = "derived-data" ]; then
      title="$emoji Quit Xcode & clean $label"
      subtitle="$subtitle - Xcode is running"
    else
      title="$emoji $label"
    fi
    json_add_item "$id" "$title" "$subtitle" "$id"
  done <<EOF
$(target_ids)
EOF

  # Archives last, and never swept into "Clean everything": these hold the
  # dSYMs for shipped builds and nothing regenerates them.
  if [ "$archives_present" -eq 1 ]; then
    json_add_item "archives" "$(target_field archives 7) Archives (dSYMs)" \
      "$(target_subtitle archives)" "archives"
  fi

  json_emit
}

main "$@"
