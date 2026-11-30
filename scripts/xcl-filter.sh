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
# The guarantee covers top-level failures only. A failure inside a command
# substitution - `s="$(f)"` - fires this trap in the *subshell*, so
# emit_error's JSON lands in $s and its `exit 0` exits only that subshell.
# No such failure is reachable today (every substitution below calls a
# function that cannot fail for a target that target_exists already passed),
# and json_escape keeps the output valid JSON even if one leaked through.
trap 'emit_error "unexpected error on line $LINENO"' ERR

main() {
  local id label emoji running=0 present_all=0 archives_present=0 title subtitle \
        ids

  if xcode_is_running; then
    running=1
  fi

  # One walk of the table, reused by both loops below: target_ids is cheap
  # but the `$(target_ids)` heredoc around it is a fork, and a script filter
  # renders on every keystroke.
  ids="$(target_ids)"

  # Count the clean-everything targets before emitting, so the first row can
  # say how many there are.
  while IFS= read -r id; do
    if [ "$(target_field "$id" 4)" = "yes" ] && target_exists "$id"; then
      present_all=$((present_all + 1))
    fi
  done <<EOF
$ids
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
      # The consequence, not a bare "Quit Xcode": this asks Xcode politely
      # and cleans nothing at all if Xcode refuses (a modal save dialog, a
      # denied Automation prompt). Unlike `xq`, it never force-quits.
      subtitle="$present_all targets - asks Xcode to quit, cleans nothing if it won't"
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
    if [ "$(target_field "$id" 5)" = "children" ]; then
      # Selecting the children is the expensive part (a DerivedData walk):
      # do it once, for the count, and let a zero count hide the row,
      # instead of once in target_exists and again for the subtitle.
      subtitle="$(target_subtitle "$id")"
      case "$subtitle" in 0\ *) continue ;; esac
    else
      target_exists "$id" || continue
      subtitle="$(target_subtitle "$id")"
    fi
    label="$(target_field "$id" 2)"
    emoji="$(target_field "$id" 7)"
    if [ "$running" -eq 1 ] && { [ "$id" = "derived-data" ] || [ "$id" = "dd-caches" ]; }; then
      title="$emoji Quit Xcode & clean $label"
      subtitle="$subtitle - asks Xcode to quit, cleans nothing if it won't"
    else
      title="$emoji $label"
    fi
    json_add_item "$id" "$title" "$subtitle" "$id"
  done <<EOF
$ids
EOF

  # Archives last, and never swept into "Clean everything": these hold the
  # dSYMs for shipped builds and nothing regenerates them.
  #
  # The spec renders this row as "⚠︎ dSYMs · 8 archives · moves to Trash".
  # The glyphs are deliberately not used: "⚠︎" (U+26A0 U+FE0E) and "·" go
  # through json_escape, Alfred's JSON parser and a shell heredoc, and an
  # ASCII "-" plus the 🗄 emoji carry the same meaning with none of the
  # encoding risk. Same substitution in target_subtitle.
  if [ "$archives_present" -eq 1 ]; then
    json_add_item "archives" "$(target_field archives 7) Archives (dSYMs)" \
      "$(target_subtitle archives)" "archives"
  fi

  json_emit
}

main "$@"
