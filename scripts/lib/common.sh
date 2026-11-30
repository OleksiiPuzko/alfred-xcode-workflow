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

# bash 5.2 makes "&" in a ${var//pat/rep} replacement mean "the match", which
# would leave "&amp;" undecoded in a DerivedData WorkspacePath - and a live
# project with "&" in its path would read as gone. /bin/bash 3.2 has no such
# option; this matters only when a newer bash runs these scripts.
shopt -u patsub_replacement 2>/dev/null || true

# id|label|relpath|in_all|method|count_style|emoji
#
# relpath "-" means the target has no single filesystem path: simctl, or a
# `children` row, which deletes the children target_children selects inside
# other targets (DerivedData, DeviceSupport) and keeps the rest. Those rows
# are subsets of rows already in `all`, so they stay out of it.
# Archives is the one target that is not regenerable - it holds the dSYMs for
# shipped builds - so it is out of `all` and goes to the Trash.
target_table() {
  cat <<'TARGET_TABLE'
derived-data|DerivedData|Library/Developer/Xcode/DerivedData|yes|rm|projects|📦
dd-orphans|DerivedData orphans|-|no|children|folders|🧟
dd-caches|Compilation caches|-|no|children|folders|🗜
previews|Previews cache|Library/Developer/Xcode/UserData/Previews|yes|rm|entries|🖼
xcode-caches|Xcode app caches|Library/Caches/com.apple.dt.Xcode|yes|rm|entries|🧰
ios-devicesupport|iOS DeviceSupport|Library/Developer/Xcode/iOS DeviceSupport|yes|rm|builds|📱
watchos-devicesupport|watchOS DeviceSupport|Library/Developer/Xcode/watchOS DeviceSupport|yes|rm|builds|⌚
tvos-devicesupport|tvOS DeviceSupport|Library/Developer/Xcode/tvOS DeviceSupport|yes|rm|builds|📺
devicesupport-old|Old DeviceSupport builds|-|no|children|old-builds|📱
spm-cache|SPM cache|Library/Caches/org.swift.swiftpm|yes|rm|entries|📚
spm-home-cache|SPM local cache|.swiftpm/cache|yes|rm|entries|📚
cocoapods|CocoaPods cache|Library/Caches/CocoaPods|yes|rm|entries|🍫
carthage|Carthage cache|Library/Caches/org.carthage.CarthageKit|yes|rm|entries|🚋
simulator-caches|Simulator caches|Library/Developer/CoreSimulator/Caches|yes|rm|entries|🎛
simulator-unavailable|Unavailable simulators|-|yes|simctl|none|🗑
xcodebuildmcp|XcodeBuildMCP|Library/Developer/XcodeBuildMCP|yes|rm|entries|🤖
archives|Archives|Library/Developer/Xcode/Archives|no|trash|archives|🗄
TARGET_TABLE
}

# --- Table lookups ----------------------------------------------------------
#
# The script filter calls target_field 40-50 times to render one list, and
# every call used to fork: a command substitution for target_table, `cat` for
# its heredoc, another subshell for the row lookup, and a pipe into `cut`.
# That measured ~28ms a call - pure fork/exec, no work done.
#
# _TARGET_TABLE is a snapshot taken once, at source time rather than on first
# use, because every caller reaches target_field through a command
# substitution: a cache populated lazily would be populated inside that
# subshell and thrown away with it, so the parent would never hold a warm
# copy. Taken here, every subshell inherits it. The lookups below then split
# it with parameter expansion and fork nothing at all.
#
# validate_target_path deliberately keeps reading target_table directly. It is
# the one destructive gate, it runs once per delete rather than once per row,
# and a snapshot is exactly the wrong thing for the function that decides
# whether `rm -rf` may proceed.
_TARGET_TABLE="$(target_table)"

# Walks _TARGET_TABLE line by line. bash 3.2 has no mapfile, and `read` would
# need a heredoc (a temp file) or a pipe (a fork), so this slices the string.
target_ids() {
  local rest="$_TARGET_TABLE" line
  while [ -n "$rest" ]; do
    line="${rest%%$'\n'*}"
    if [ "$rest" = "$line" ]; then rest=""; else rest="${rest#*$'\n'}"; fi
    printf '%s\n' "${line%%|*}"
  done
}

# Finds the row for $1 and prints its $2'th |-separated field. Row lookup and
# field splitting are done in the same function on purpose: routing through a
# separate target_row (as this used to) costs a command substitution, which
# is the fork this is here to avoid.
target_field() {
  local want="$1" n="$2" rest="$_TARGET_TABLE" line i
  while [ -n "$rest" ]; do
    line="${rest%%$'\n'*}"
    if [ "$rest" = "$line" ]; then rest=""; else rest="${rest#*$'\n'}"; fi
    if [ "${line%%|*}" = "$want" ]; then
      i=1
      while [ "$i" -lt "$n" ]; do
        line="${line#*|}"
        i=$((i + 1))
      done
      printf '%s\n' "${line%%|*}"
      return 0
    fi
  done
  printf 'unknown target: %s\n' "$want" >&2
  return 1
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
  if [ "$(target_field "$id" 5)" = "children" ]; then
    [ -n "$(target_children "$id")" ]
    return $?
  fi
  path="$(target_path "$id")" || return 1
  [ -n "$path" ] && [ -d "$path" ] || return 1
  # A link onto another target is that target seen twice, not a second
  # one: on a stock Mac ~/.swiftpm/cache is SwiftPM's own link to
  # ~/Library/Caches/org.swift.swiftpm. Reporting it present made "Clean
  # everything" refuse it (refuse_symlink) and end "1 failed" on every
  # machine. Any other link is still a target, and still refused.
  if [ -L "$path" ] && target_is_alias_of_other "$id"; then
    return 1
  fi
  return 0
}

# True when target $1's path resolves to the path of another table target.
# Only reached for a symlinked target, so the resolve forks are rare.
target_is_alias_of_other() {
  local self="$1" resolved other rel
  resolved="$(resolve_path "$(target_path "$self")")"
  for other in $(target_ids); do
    if [ "$other" = "$self" ]; then continue; fi
    rel="$(target_field "$other" 3)"
    if [ "$rel" = "-" ]; then continue; fi
    if [ "$(resolve_path "$XCODE_CLEAN_HOME/$rel")" = "$resolved" ]; then
      return 0
    fi
  done
  return 1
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
  # NOTE: "approved" here means "nothing to refuse", not "safe to delete".
  # A path that does not exist cannot be validated against the allowlist, and
  # returning 1 would make every absent target a reported failure. Both
  # callers (safe_rm, trash_path) re-check `-e` immediately afterwards and do
  # nothing when it is false, so this cannot authorize a delete. Any third
  # caller must do the same: this function alone does not decide that an
  # arbitrary non-existent path is a legitimate target.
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

# Refuses a target that is itself a symlink, whatever it points at.
#
# validate_target_path resolves symlinks before deciding, so a DerivedData
# relocated *inside* the home directory (`~/Library/.../DerivedData ->
# ~/Dev/DerivedData`, a common Xcode setup) passes containment. But the
# delete that follows uses the unresolved path, so `rm -rf` removes only the
# link: the relocated tree survives untouched and invisible, Xcode recreates
# a real directory at the standard path, and the caller reports "Cleaned
# DerivedData" having reclaimed nothing and destroyed the relocation the user
# deliberately set up.
#
# Refusing is also what the out-of-home case already does, so the two
# directions now behave alike, and it covers a dangling symlink - which `-e`
# calls absent, so the caller would report it cleaned without touching it.
refuse_symlink() {
  local path="$1"
  if [ -L "$path" ]; then
    printf 'refusing to delete a symlink: %s -> %s\n' "$path" "$(resolve_path "$path")" >&2
    return 1
  fi
  return 0
}

safe_rm() {
  local path="${1:-}"
  validate_target_path "$path" || return 1
  refuse_symlink "$path" || return 1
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
  # Same reasoning as safe_rm: `mv` on a symlink moves the link, leaving the
  # archives themselves where they are while the summary says they went to
  # the Trash.
  refuse_symlink "$path" || return 1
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
    # "${name##*/}", not "$(basename "$name")": basename forks once per
    # directory entry, so the cost scaled with the number of project folders.
    # On a real 65-project DerivedData that one substitution was ~970ms of a
    # ~1.8s script filter.
    if [ -n "$exclude" ] && [ "${name##*/}" = "$exclude" ]; then continue; fi
    # Finder drops a .DS_Store into any folder it has shown; it is not a
    # device build or a cache entry, and counting it made "4 device builds"
    # read "5".
    if [ "${name##*/}" = ".DS_Store" ]; then continue; fi
    count=$((count + 1))
  done
  printf '%s' "$count"
}

# DerivedData project folders: the direct children that carry the
# info.plist Xcode writes for a workspace. Skips the shared caches
# (*.noindex, SDKExplicitPrecompiledModules) and the plist-less leftovers,
# which are the orphans row's to report.
count_projects() {
  local dir="$1" name count=0
  if [ ! -d "$dir" ]; then
    printf '0'
    return 0
  fi
  for name in "$dir"/*; do
    if [ -f "$name/info.plist" ]; then count=$((count + 1)); fi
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

# "1 entry", not "1 entries". A count of one is common enough on the first
# row a user reads (one DerivedData project, one device build) that getting
# it wrong is visible immediately.
plural() {
  local n="$1" singular="$2" plural="$3"
  if [ "$n" = "1" ]; then
    printf '%s %s' "$n" "$singular"
  else
    printf '%s %s' "$n" "$plural"
  fi
}

target_subtitle() {
  local id="$1" style path
  style="$(target_field "$id" 6)" || return 1
  path="$(target_path "$id")" || return 1
  case "$style" in
    projects)
      plural "$(count_projects "$path")" "project folder" "project folders"
      ;;
    builds)
      plural "$(count_dir_entries "$path")" "device build" "device builds"
      ;;
    archives)
      # " - " rather than the spec's "·", and no "⚠︎": see the note on the
      # archives row in xcl-filter.sh.
      plural "$(count_archives "$path")" "archive" "archives"
      printf ' - moves to Trash'
      ;;
    none)
      printf 'removes devices from deleted runtimes'
      ;;
    folders)
      plural "$(count_children "$id")" "folder" "folders"
      ;;
    old-builds)
      plural "$(count_children "$id")" "old build" "old builds"
      ;;
    *)
      plural "$(count_dir_entries "$path")" "entry" "entries"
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

# Prints "<root><TAB><child>" for every child a `children` row deletes.
target_children() {
  local id="$1" root ds
  case "$id" in
    dd-orphans)
      root="$(target_path derived-data)"
      _prefix_root "$root" "$(dd_orphans "$root")"
      ;;
    dd-caches)
      root="$(target_path derived-data)"
      _prefix_root "$root" "$(dd_shared_caches "$root")"
      ;;
    devicesupport-old)
      for ds in ios-devicesupport watchos-devicesupport tvos-devicesupport; do
        root="$(target_path "$ds")"
        _prefix_root "$root" "$(devicesupport_old "$root")"
      done
      ;;
    *)
      printf 'not a children target: %s\n' "$id" >&2
      return 1
      ;;
  esac
}

# Prints "$1<TAB><line>" for each non-empty line of $2.
_prefix_root() {
  local root="$1" child
  while IFS= read -r child; do
    if [ -n "$child" ]; then printf '%s\t%s\n' "$root" "$child"; fi
  done <<EOF
$2
EOF
}

count_children() {
  local n=0 line
  while IFS= read -r line; do
    if [ -n "$line" ]; then n=$((n + 1)); fi
  done <<EOF
$(target_children "$1")
EOF
  printf '%s' "$n"
}

# Selectors and the gate for rows that clean some children of a target.
# shellcheck source=scripts/lib/children.sh
. "${BASH_SOURCE[0]%/*}/children.sh"
