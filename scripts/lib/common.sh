#!/bin/bash
# Shared library for the Alfred Xcode workflow.
#
# This file is SOURCED, so it deliberately does not call `set`. Flipping shell
# options on whoever sources us would break the test runner. Functions here
# report failure with `return 1` and a message on stderr; they never `exit`.
#
# Every path is built from XCODE_CLEAN_HOME so the test suite can point the
# whole workflow at a disposable fixture tree.

: "${XCODE_CLEAN_HOME:=$HOME}"
: "${DRY_RUN:=0}"

# id|label|relpath|in_all|method|count_style|emoji
#
# relpath "-" means the target has no filesystem path (handled by simctl).
# Archives is the one target that is not regenerable - it holds the dSYMs for
# shipped builds - so it is out of `all` and goes to the Trash.
target_table() {
  cat <<'TARGET_TABLE'
derived-data|DerivedData|Library/Developer/Xcode/DerivedData|yes|rm|projects|📦
previews|Previews cache|Library/Developer/Xcode/UserData/Previews|yes|rm|entries|🖼
xcode-caches|Xcode app caches|Library/Caches/com.apple.dt.Xcode|yes|rm|entries|🧰
ios-devicesupport|iOS DeviceSupport|Library/Developer/Xcode/iOS DeviceSupport|yes|rm|builds|📱
watchos-devicesupport|watchOS DeviceSupport|Library/Developer/Xcode/watchOS DeviceSupport|yes|rm|builds|⌚
tvos-devicesupport|tvOS DeviceSupport|Library/Developer/Xcode/tvOS DeviceSupport|yes|rm|builds|📺
spm-cache|SPM cache|Library/Caches/org.swift.swiftpm|yes|rm|entries|📚
spm-home-cache|SPM local cache|.swiftpm/cache|yes|rm|entries|📚
cocoapods|CocoaPods cache|Library/Caches/CocoaPods|yes|rm|entries|🍫
carthage|Carthage cache|Library/Caches/org.carthage.CarthageKit|yes|rm|entries|🚋
simulator-caches|Simulator caches|Library/Developer/CoreSimulator/Caches|yes|rm|entries|🎛
simulator-unavailable|Unavailable simulators|-|yes|simctl|none|🗑
archives|Archives|Library/Developer/Xcode/Archives|no|trash|archives|🗄
TARGET_TABLE
}

target_ids() {
  target_table | while IFS='|' read -r id _rest; do
    printf '%s\n' "$id"
  done
}

target_row() {
  local want="$1" line id
  while IFS= read -r line; do
    id="${line%%|*}"
    if [ "$id" = "$want" ]; then
      printf '%s\n' "$line"
      return 0
    fi
  done <<EOF
$(target_table)
EOF
  printf 'unknown target: %s\n' "$want" >&2
  return 1
}

target_field() {
  local row
  row="$(target_row "$1")" || return 1
  printf '%s\n' "$row" | cut -d'|' -f"$2"
}

target_path() {
  local rel
  rel="$(target_field "$1" 3)" || return 1
  if [ "$rel" = "-" ]; then
    printf ''
    return 0
  fi
  printf '%s/%s' "$XCODE_CLEAN_HOME" "$rel"
}

target_exists() {
  local id="$1" path
  if [ "$id" = "simulator-unavailable" ]; then
    # XCODE_CLEAN_SIMCTL_AVAILABLE is a test seam: 1 forces available,
    # 0 forces absent, unset asks PATH.
    if [ -n "${XCODE_CLEAN_SIMCTL_AVAILABLE:-}" ]; then
      [ "$XCODE_CLEAN_SIMCTL_AVAILABLE" = "1" ]
      return $?
    fi
    command -v xcrun >/dev/null 2>&1
    return $?
  fi
  path="$(target_path "$id")" || return 1
  [ -n "$path" ] && [ -d "$path" ]
}

# Fully resolves symlinks, including in the final component. macOS's stock
# readlink has no -f, so this walks with `cd -P` instead.
resolve_path() {
  local p="$1" dir base
  if [ -d "$p" ]; then
    (cd "$p" 2>/dev/null && pwd -P)
    return 0
  fi
  dir="$(dirname "$p")"
  base="$(basename "$p")"
  if [ -d "$dir" ]; then
    printf '%s/%s' "$(cd "$dir" && pwd -P)" "$base"
  else
    printf '%s' "$p"
  fi
}

# --- Destructive operations -------------------------------------------------
#
# This program runs `rm -rf` on paths assembled from variables, so there is
# exactly one gate and everything destructive passes through it.

validate_target_path() {
  local path="${1:-}" resolved home_resolved allowed rel \
        _id _label _in_all _method _count _emoji

  if [ -z "$path" ]; then
    printf 'refusing to delete an empty path\n' >&2
    return 1
  fi
  if [ "$path" = "/" ]; then
    printf 'refusing to delete /\n' >&2
    return 1
  fi
  if [ ! -e "$path" ]; then
    return 0
  fi

  resolved="$(resolve_path "$path")"
  home_resolved="$(resolve_path "$XCODE_CLEAN_HOME")"

  # resolve_path returns an empty string when it cannot `cd` into a
  # directory (e.g. permission denied on XCODE_CLEAN_HOME itself). Left
  # unchecked, an empty home_resolved turns the containment pattern below
  # into the degenerate glob "/*", which matches almost any absolute path -
  # the containment guard would silently stop containing anything. Fail
  # closed instead.
  if [ -z "$resolved" ] || [ -z "$home_resolved" ]; then
    printf 'refusing to delete: path resolution failed\n' >&2
    return 1
  fi

  case "$resolved" in
    "$home_resolved"/*) ;;
    *)
      printf 'refusing to delete outside home: %s\n' "$resolved" >&2
      return 1
      ;;
  esac

  if [ "$resolved" = "$home_resolved" ] ||
     [ "$resolved" = "$home_resolved/Library" ] ||
     [ "$resolved" = "$home_resolved/Library/Developer" ]; then
    printf 'refusing to delete a protected directory: %s\n' "$resolved" >&2
    return 1
  fi

  # The allowlist: only paths named in the target table may be destroyed.
  #
  # Note the `if ... then continue; fi` rather than `[ ... ] && continue`: the
  # && form returns 1 when the test is false, which under the `set -e` of a
  # calling entry-point script would kill the whole run.
  while IFS='|' read -r _id _label rel _in_all _method _count _emoji; do
    if [ "$rel" = "-" ]; then continue; fi
    allowed="$(resolve_path "$home_resolved/$rel")"
    if [ "$resolved" = "$allowed" ]; then
      return 0
    fi
  done <<EOF
$(target_table)
EOF

  printf 'refusing to delete a path that is not a known target: %s\n' "$resolved" >&2
  return 1
}

safe_rm() {
  local path="${1:-}"
  validate_target_path "$path" || return 1
  [ -e "$path" ] || return 0
  if [ "$DRY_RUN" = "1" ]; then
    printf 'DRY_RUN: rm -rf %s\n' "$path" >&2
    return 0
  fi
  rm -rf "$path"
}

trash_path() {
  local path="${1:-}" trash base dest
  validate_target_path "$path" || return 1
  [ -e "$path" ] || return 0

  trash="$XCODE_CLEAN_HOME/.Trash"
  base="$(basename "$path")"
  dest="$trash/$base"
  if [ -e "$dest" ]; then
    dest="$trash/$base $(date '+%Y-%m-%d %H.%M.%S')"
  fi

  if [ "$DRY_RUN" = "1" ]; then
    printf 'DRY_RUN: mv %s -> %s\n' "$path" "$dest" >&2
    return 0
  fi
  mkdir -p "$trash"
  mv "$path" "$dest"
}

# --- Counting ---------------------------------------------------------------
#
# Single-level listings only. Never `du`: a 63 GB DerivedData tree takes many
# seconds to walk, and a script filter has to render instantly.

count_dir_entries() {
  local dir="$1" exclude="${2:-}" name count=0
  if [ ! -d "$dir" ]; then
    printf '0'
    return 0
  fi
  for name in "$dir"/* "$dir"/.[!.]*; do
    if [ ! -e "$name" ]; then continue; fi
    if [ -n "$exclude" ] && [ "$(basename "$name")" = "$exclude" ]; then continue; fi
    count=$((count + 1))
  done
  printf '%s' "$count"
}

count_archives() {
  local dir="$1" f count=0
  if [ ! -d "$dir" ]; then
    printf '0'
    return 0
  fi
  for f in "$dir"/*/*.xcarchive; do
    if [ ! -e "$f" ]; then continue; fi
    count=$((count + 1))
  done
  printf '%s' "$count"
}

target_subtitle() {
  local id="$1" style path
  style="$(target_field "$id" 6)" || return 1
  path="$(target_path "$id")" || return 1
  case "$style" in
    projects)
      printf '%s project folders' "$(count_dir_entries "$path" "ModuleCache.noindex")"
      ;;
    builds)
      printf '%s device builds' "$(count_dir_entries "$path")"
      ;;
    archives)
      printf '%s archives - moves to Trash' "$(count_archives "$path")"
      ;;
    none)
      printf 'removes devices from deleted runtimes'
      ;;
    *)
      printf '%s entries' "$(count_dir_entries "$path")"
      ;;
  esac
}

# --- Alfred JSON ------------------------------------------------------------

JSON_ITEMS=""

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  printf '%s' "$s"
}

json_reset() {
  JSON_ITEMS=""
}

json_add_item() {
  local uid="$1" title="$2" subtitle="$3" arg="$4" valid="${5:-true}" item
  item="$(printf '{"uid":"%s","title":"%s","subtitle":"%s","arg":"%s","valid":%s}' \
    "$(json_escape "$uid")" \
    "$(json_escape "$title")" \
    "$(json_escape "$subtitle")" \
    "$(json_escape "$arg")" \
    "$valid")"
  if [ -z "$JSON_ITEMS" ]; then
    JSON_ITEMS="$item"
  else
    JSON_ITEMS="$JSON_ITEMS,$item"
  fi
}

json_emit() {
  printf '{"items":[%s]}\n' "$JSON_ITEMS"
}

# --- Process state ----------------------------------------------------------

# XCODE_CLEAN_FAKE_XCODE_RUNNING is a test seam: 1 forces "running",
# 0 forces "not running", unset asks the real process table.
xcode_is_running() {
  if [ -n "${XCODE_CLEAN_FAKE_XCODE_RUNNING:-}" ]; then
    [ "$XCODE_CLEAN_FAKE_XCODE_RUNNING" = "1" ]
    return $?
  fi
  pgrep -x Xcode >/dev/null 2>&1
}
