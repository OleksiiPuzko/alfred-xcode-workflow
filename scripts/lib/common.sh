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
