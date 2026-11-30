#!/bin/bash
# Selecting and deleting *some* children of a target - sourced by common.sh.
#
# The rows that use these keep the live part of a target and clean the dead
# part: DerivedData folders whose project is gone, the shared compilation
# caches, DeviceSupport builds a newer one replaced. Selectors only print
# paths; every delete goes through safe_rm_child.
#
# Like common.sh this file is SOURCED: no `set`, failures `return 1`.

# --- DerivedData ------------------------------------------------------------

# Prints the WorkspacePath an Xcode DerivedData info.plist names, with the
# XML entities decoded, or nothing when the key is not there (or the plist
# is not the XML Xcode writes). Bash string matching, no PlistBuddy: the
# script filter calls this.
dd_workspace_path() {
  local plist="$1" c
  [ -f "$plist" ] || return 0
  c="$(<"$plist")"
  case "$c" in
    *"<key>WorkspacePath</key>"*) ;;
    *) return 0 ;;
  esac
  c="${c#*<key>WorkspacePath</key>}"
  case "$c" in
    *"<string>"*"</string>"*) ;;
    *) return 0 ;;
  esac
  c="${c#*<string>}"
  c="${c%%</string>*}"
  c="${c//&lt;/<}"
  c="${c//&gt;/>}"
  c="${c//&quot;/\"}"
  c="${c//&apos;/\'}"
  c="${c//&amp;/&}"
  printf '%s' "$c"
}

# The children of DerivedData that are shared by every project, not one
# project's folder. Never orphans; dd-caches owns the two that grow.
_dd_is_shared() {
  case "$1" in
    *.noindex|SDKExplicitPrecompiledModules) return 0 ;;
  esac
  return 1
}

# Prints, one per line, the DerivedData folders nothing uses any more:
#   - a folder whose info.plist names a workspace that no longer exists;
#   - a folder with no info.plist at all, older than one day (a build that
#     just started may not have written its plist yet).
# A plist that names nothing readable is kept: not knowing is not "gone".
dd_orphans() {
  local root="$1" name ws
  [ -d "$root" ] || return 0
  # Projects: the few folders with a plist, read in bash.
  for name in "$root"/*; do
    if _unsafe_name "$name"; then continue; fi
    if _dd_is_shared "${name##*/}"; then continue; fi
    [ -f "$name/info.plist" ] || continue
    ws="$(dd_workspace_path "$name/info.plist")"
    if [ -n "$ws" ] && _path_is_gone "$ws"; then
      printf '%s\n' "$name"
    fi
  done
  # Leftovers: one find gives the age of every folder (a stat per folder
  # would fork thousands of times); each old one without a plist is out.
  # Walked line by line - matching every folder against the whole list
  # was quadratic and took 40 s over a real 3951-folder DerivedData.
  # Names with a newline or tab are left out of find's output: one such
  # name would read back as two paths, and one of them can be a live
  # project.
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    if _dd_is_shared "${name##*/}"; then continue; fi
    # Only Xcode's own "<Name>-<28 letters>" folders: anything else without
    # a plist may be a cache a newer Xcode shares between projects.
    if ! _dd_is_xcode_named "${name##*/}"; then continue; fi
    if [ ! -e "$name/info.plist" ]; then printf '%s\n' "$name"; fi
  done <<EOF
$(find "$root" -mindepth 1 -maxdepth 1 -type d -mtime +0 ! -name "*"$'\n'"*" ! -name "*"$'\t'"*" 2>/dev/null)
EOF
}

# Xcode names a project's folder "<Name>-<28 lowercase letters>".
_dd_is_xcode_named() {
  [[ "$1" =~ -[a-z]{28}$ ]]
}

# A name that would not survive the line-and-tab protocol between the
# selectors and the deleter.
_unsafe_name() {
  case "$1" in
    *$'\n'*|*$'\t'*) return 0 ;;
  esac
  return 1
}

# True only when $1 is known to be missing: its deepest existing ancestor
# can be listed and is not the root of a volume that may be unplugged.
# A workspace on an unmounted drive, or under a folder this process may not
# read (macOS privacy: Documents, Desktop), is "unknown", and unknown is
# kept - its project may well be alive.
_path_is_gone() {
  local p="$1"
  [ -e "$p" ] && return 1
  p="${p%/*}"
  while [ -n "$p" ] && [ ! -e "$p" ]; do
    p="${p%/*}"
  done
  case "$p" in
    ""|/|/Volumes) return 1 ;;
  esac
  [ -x "$p" ] || return 1
  ls "$p" >/dev/null 2>&1
}

# Prints the shared caches that only grow and Xcode never trims.
dd_shared_caches() {
  local root="$1" base
  for base in CompilationCache.noindex ModuleCache.noindex; do
    if [ -d "$root/$base" ]; then printf '%s\n' "$root/$base"; fi
  done
}

# --- DeviceSupport ----------------------------------------------------------

# "iPhone17,1 27.2.1 (24B156)" -> device "iPhone17,1"; the older layout
# "18.0 (22A3354)" has no device and groups as "".
_ds_device() {
  local first="${1%% *}"
  if [ "$first" != "$1" ]; then
    case "$first" in
      *,*) printf '%s' "$first"; return 0 ;;
    esac
  fi
  printf ''
}

# A sortable key for the first token that starts with a digit:
# "27.2.1" -> "00027.00002.00001.00000". Empty when there is no version.
_ds_key() {
  local tok ver="" a b c d
  for tok in $1; do
    case "$tok" in
      [0-9]*) ver="$tok"; break ;;
    esac
  done
  [ -n "$ver" ] || return 0
  IFS=. read -r a b c d _ <<EOF
$ver
EOF
  a="${a//[!0-9]/}"; b="${b//[!0-9]/}"; c="${c//[!0-9]/}"; d="${d//[!0-9]/}"
  printf '%05d.%05d.%05d.%05d' "$((10#${a:-0}))" "$((10#${b:-0}))" "$((10#${c:-0}))" "$((10#${d:-0}))"
}

# Prints every build in a DeviceSupport folder except the newest of each
# device. A build without a version is kept. Ties break on the name, so
# exactly one build per device survives.
devicesupport_old() {
  local root="$1" name base dev key lines="" odev okey oname newer
  [ -d "$root" ] || return 0
  for name in "$root"/*; do
    [ -d "$name" ] || continue
    if _unsafe_name "$name"; then continue; fi
    base="${name##*/}"
    key="$(_ds_key "$base")"
    [ -n "$key" ] || continue
    # "d:" keeps the legacy device "" a real field: tab is IFS whitespace,
    # so `read` would swallow an empty leading field.
    dev="d:$(_ds_device "$base")"
    lines="$lines$dev"$'\t'"$key"$'\t'"$base"$'\n'
  done
  while IFS=$'\t' read -r dev key base; do
    [ -n "$key" ] || continue
    newer=0
    while IFS=$'\t' read -r odev okey oname; do
      [ "$odev" = "$dev" ] || continue
      if [[ "$okey" > "$key" ]] || { [ "$okey" = "$key" ] && [[ "$oname" > "$base" ]]; }; then
        newer=1
        break
      fi
    done <<EOF
$lines
EOF
    if [ "$newer" -eq 1 ]; then printf '%s\n' "$root/$base"; fi
  done <<EOF
$lines
EOF
}

# --- The gate ---------------------------------------------------------------

# Deletes $2, which must be a direct child of $1, and $1 must be a known
# target (validate_target_path) that is not itself a symlink. A symlinked
# child is refused: deleting it would remove only the link and report the
# space reclaimed.
safe_rm_child() {
  local root="${1:-}" child="${2:-}" base
  root="${root%/}"
  validate_target_path "$root" || return 1
  refuse_symlink "$root" || return 1
  if [ ! -d "$root" ]; then
    printf 'refusing to delete inside a missing target: %s\n' "$root" >&2
    return 1
  fi
  if _unsafe_name "$child"; then
    printf 'refusing to delete a path with a newline or tab in it\n' >&2
    return 1
  fi
  base="${child##*/}"
  if [ -z "$base" ] || [ "$base" = "." ] || [ "$base" = ".." ] ||
     [ "${child%/*}" != "$root" ]; then
    printf 'refusing to delete a path that is not a direct child of %s: %s\n' "$root" "$child" >&2
    return 1
  fi
  refuse_symlink "$child" || return 1
  [ -e "$child" ] || return 0
  if [ "$DRY_RUN" = "1" ]; then
    printf 'DRY_RUN: rm -rf %s\n' "$child" >&2
    return 0
  fi
  rm -rf "$child"
}
