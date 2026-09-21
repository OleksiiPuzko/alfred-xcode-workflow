# The destructive chokepoint. These are the tests that matter.

_fixture="$(make_fixture_home)"

# DRY_RUN=1 safe_rm "$path" is a command-prefix assignment on a shell
# function, not an external command: bash's default mode restores DRY_RUN
# afterwards, but that is not guaranteed under every shell mode. These
# helpers give the assertions below a deterministic, local-scoped DRY_RUN
# instead of relying on prefix-assignment semantics.
_dry_run_safe_rm() { local DRY_RUN=1; safe_rm "$1"; }
_dry_run_trash_path() { local DRY_RUN=1; trash_path "$1"; }

_safe_rm_cases() {
  local XCODE_CLEAN_HOME="$_fixture"
  . "$REPO_ROOT/scripts/lib/common.sh"

  _dd="$(target_path derived-data)"
  _arch="$(target_path archives)"

  it "safe_rm refuses an empty path"
  assert_fails safe_rm ""

  it "safe_rm refuses the filesystem root"
  assert_fails safe_rm "/"

  it "safe_rm refuses the home directory itself"
  assert_fails safe_rm "$XCODE_CLEAN_HOME"

  it "safe_rm refuses ~/Library"
  mkdir -p "$XCODE_CLEAN_HOME/Library"
  assert_fails safe_rm "$XCODE_CLEAN_HOME/Library"

  it "safe_rm refuses ~/Library/Developer"
  mkdir -p "$XCODE_CLEAN_HOME/Library/Developer"
  assert_fails safe_rm "$XCODE_CLEAN_HOME/Library/Developer"

  it "safe_rm refuses a path inside home that is not a known target"
  mkdir -p "$XCODE_CLEAN_HOME/Documents/important"
  assert_fails safe_rm "$XCODE_CLEAN_HOME/Documents/important"

  it "the refused path still exists"
  assert_exists "$XCODE_CLEAN_HOME/Documents/important"

  it "safe_rm refuses a path outside home"
  _outside="$(mktemp -d "${TMPDIR:-/tmp}/xcodeclean-outside.XXXXXX")"
  assert_fails safe_rm "$_outside"

  it "safe_rm refuses a known target that is a symlink pointing outside home"
  mkdir -p "$XCODE_CLEAN_HOME/Library/Caches"
  ln -s "$_outside" "$XCODE_CLEAN_HOME/Library/Caches/CocoaPods"
  assert_fails safe_rm "$XCODE_CLEAN_HOME/Library/Caches/CocoaPods"

  it "the symlink target outside home survives"
  assert_exists "$_outside"

  # The in-home mirror of the case above, and the one the containment guard
  # cannot catch: `~/Library/Developer/Xcode/DerivedData -> ~/Dev/DerivedData`
  # resolves *inside* home, so validate_target_path accepts it - and `rm -rf`
  # on the unresolved path then removed the link and nothing else. The
  # relocated tree survived, invisible, while the caller said "Cleaned
  # DerivedData".
  it "safe_rm refuses a known target that is a symlink pointing inside home"
  mkdir -p "$XCODE_CLEAN_HOME/Dev/DerivedData/BigProject-abc"
  rm -rf "$_dd"
  ln -s "$XCODE_CLEAN_HOME/Dev/DerivedData" "$_dd"
  assert_fails safe_rm "$_dd"

  it "the tree the in-home symlink points at survives"
  assert_exists "$XCODE_CLEAN_HOME/Dev/DerivedData/BigProject-abc"

  it "the in-home relocation symlink itself survives"
  assert_exists "$_dd"

  it "the refusal names the link"
  _symlink_err="$(safe_rm "$_dd" 2>&1 1>/dev/null)"
  assert_contains "$_symlink_err" "$_dd"

  it "the refusal names the resolved target too"
  assert_contains "$_symlink_err" "/Dev/DerivedData"

  # A dangling symlink is `! -e`, so the old code fell through the `[ -e ]`
  # early return and reported success without touching anything.
  it "safe_rm refuses a dangling symlink at a known target path"
  rm -f "$_dd"
  ln -s "$XCODE_CLEAN_HOME/never-existed" "$_dd"
  assert_fails safe_rm "$_dd"

  it "trash_path refuses a symlinked target too"
  rm -rf "$_arch"
  mkdir -p "$XCODE_CLEAN_HOME/Dev/Archives/2026-01-01/App.xcarchive"
  ln -s "$XCODE_CLEAN_HOME/Dev/Archives" "$_arch"
  assert_fails trash_path "$_arch"

  it "the archives the symlink pointed at are still there"
  assert_exists "$XCODE_CLEAN_HOME/Dev/Archives/2026-01-01/App.xcarchive"

  rm -f "$_dd" "$_arch"

  it "safe_rm succeeds on an absent path"
  assert_ok safe_rm "$XCODE_CLEAN_HOME/Library/Caches/org.swift.swiftpm"

  it "DRY_RUN leaves a real target in place"
  mkdir -p "$_dd/SomeProject-abc123"
  _dry_run_safe_rm "$_dd"
  assert_exists "$_dd"

  it "safe_rm deletes a real target"
  safe_rm "$_dd"
  assert_missing "$_dd"

  it "trash_path moves a target into ~/.Trash"
  mkdir -p "$_arch"
  : > "$_arch/marker"
  trash_path "$_arch"
  assert_exists "$XCODE_CLEAN_HOME/.Trash/Archives/marker"

  it "trashing leaves nothing behind at the original path"
  assert_missing "$_arch"

  it "a second trash of the same name does not clobber the first"
  mkdir -p "$_arch"
  : > "$_arch/second"
  trash_path "$_arch"
  assert_exists "$XCODE_CLEAN_HOME/.Trash/Archives/marker"

  it "the second trashed copy lands under a suffixed name"
  assert_eq "$(ls -1 "$XCODE_CLEAN_HOME/.Trash" | wc -l | tr -d ' ')" "2"

  it "DRY_RUN does not trash"
  mkdir -p "$_arch"
  _dry_run_trash_path "$_arch"
  assert_exists "$_arch"

  it "trash_path refuses a non-target path"
  mkdir -p "$XCODE_CLEAN_HOME/Documents/keepme"
  assert_fails trash_path "$XCODE_CLEAN_HOME/Documents/keepme"

  rm -rf "$_outside"
}
_safe_rm_cases

# --- Review fix: DRY_RUN notices must land on stderr, not stdout -----------
#
# stdout is a typed channel elsewhere in the workflow (Alfred JSON from
# xcl-filter.sh, a one-line summary from xcl-run.sh); a free-text DRY_RUN
# notice on stdout would corrupt whatever a caller is parsing there.
_dry_run_channel_case() {
  local XCODE_CLEAN_HOME="$_fixture" _dd_ch _arch_ch _stdout_only _stderr_only

  . "$REPO_ROOT/scripts/lib/common.sh"

  _dd_ch="$(target_path derived-data)"
  mkdir -p "$_dd_ch/ChannelProbe-xyz"

  it "DRY_RUN safe_rm writes nothing to stdout"
  _stdout_only="$(_dry_run_safe_rm "$_dd_ch" 2>/dev/null)"
  assert_eq "$_stdout_only" ""

  it "DRY_RUN safe_rm's notice is still visible on stderr"
  _stderr_only="$(_dry_run_safe_rm "$_dd_ch" 2>&1 1>/dev/null)"
  assert_contains "$_stderr_only" "DRY_RUN"

  _arch_ch="$(target_path archives)"
  mkdir -p "$_arch_ch"

  it "DRY_RUN trash_path writes nothing to stdout"
  _stdout_only="$(_dry_run_trash_path "$_arch_ch" 2>/dev/null)"
  assert_eq "$_stdout_only" ""

  it "DRY_RUN trash_path's notice is still visible on stderr"
  _stderr_only="$(_dry_run_trash_path "$_arch_ch" 2>&1 1>/dev/null)"
  assert_contains "$_stderr_only" "DRY_RUN"
}
_dry_run_channel_case

# --- Review fix: validate_target_path must fail closed when resolve_path
# cannot resolve a directory ------------------------------------------------
#
# resolve_path returns "" when it cannot `cd` into a directory (e.g.
# XCODE_CLEAN_HOME loses its execute bit). Left unguarded, an empty
# home_resolved turns the containment pattern "$home_resolved/*" into the
# degenerate glob "/*", which matches almost any absolute path, and the
# allowlist's "$home_resolved/$rel" candidates degrade to root-anchored
# paths like "/Library/Developer/Xcode/Archives".
#
# Reproducing the real trigger (chmod off the execute bit) is unsafe to rely
# on here - it is a no-op when the test runs as root, and mutates a fixture
# directory's permissions mid-suite. Instead resolve_path is stubbed to
# fail exactly the way it does in that scenario - returning "" only for
# XCODE_CLEAN_HOME - while every other path still resolves for real. A
# canary target's relpath is deliberately set to the fixture's own absolute
# path with its leading slash stripped, so that once home_resolved
# degenerates to "", the allowlist's "$home_resolved/$rel" reconstruction
# collapses back to the canary's real absolute path - reproducing the
# fail-open chain end to end without ever touching a path outside the
# fixture (never a real /Library).
_stub_resolve_path_home_unresolvable() {
  eval "$(declare -f resolve_path | sed '1s/.*/_real_resolve_path ()/')"
  resolve_path() {
    if [ "$1" = "$XCODE_CLEAN_HOME" ]; then
      printf ''
    else
      _real_resolve_path "$1"
    fi
  }
}

_restore_resolve_path() {
  eval "$(declare -f _real_resolve_path | sed '1s/.*/resolve_path ()/')"
  unset -f _real_resolve_path
}

_stub_target_table_with_canary() {
  eval "$(declare -f target_table | sed '1s/.*/_real_target_table ()/')"
  target_table() {
    printf 'canary|Canary|%s|yes|rm|entries|X\n' "${_fixture#/}/canary"
  }
}

_restore_target_table_from_canary() {
  eval "$(declare -f _real_target_table | sed '1s/.*/target_table ()/')"
  unset -f _real_target_table
}

_fail_open_case() {
  local XCODE_CLEAN_HOME="$_fixture"
  . "$REPO_ROOT/scripts/lib/common.sh"

  mkdir -p "$_fixture/canary"
  _stub_target_table_with_canary
  _stub_resolve_path_home_unresolvable

  it "safe_rm refuses a legitimate-looking target when XCODE_CLEAN_HOME cannot be resolved"
  safe_rm "$_fixture/canary"
  assert_exists "$_fixture/canary"

  _restore_resolve_path
  _restore_target_table_from_canary
  rm -rf "$_fixture/canary"
}
_fail_open_case

# --- Review finding 2: independently isolate the protected-directory guard
# and the literal-root guard -------------------------------------------------
#
# Under the real target table, "safe_rm refuses ~/Library" and "safe_rm
# refuses ~/Library/Developer" (in _safe_rm_cases above) pass even with the
# protected-directory block deleted: neither path is any row's relpath, so
# the allowlist's final fallthrough refuses them anyway. To isolate the
# protected-directory guard itself, target_table is stubbed so its only two
# rows ARE "Library" and "Library/Developer" - if the guard is gone, the
# allowlist would then authorize them, and these assertions would flip to
# failure.
_stub_target_table_with_protected_dirs() {
  eval "$(declare -f target_table | sed '1s/.*/_real_target_table ()/')"
  target_table() {
    printf 'stub-lib|Library|Library|yes|rm|entries|X\n'
    printf 'stub-libdev|Library Developer|Library/Developer|yes|rm|entries|X\n'
  }
}

_restore_target_table_from_protected_dirs() {
  eval "$(declare -f _real_target_table | sed '1s/.*/target_table ()/')"
  unset -f _real_target_table
}

_protected_dir_isolation_case() {
  local XCODE_CLEAN_HOME="$_fixture"
  . "$REPO_ROOT/scripts/lib/common.sh"

  mkdir -p "$XCODE_CLEAN_HOME/Library/Developer"
  _stub_target_table_with_protected_dirs

  it "validate_target_path refuses ~/Library even when the allowlist alone would authorize it"
  assert_fails validate_target_path "$XCODE_CLEAN_HOME/Library"

  it "validate_target_path refuses ~/Library/Developer even when the allowlist alone would authorize it"
  assert_fails validate_target_path "$XCODE_CLEAN_HOME/Library/Developer"

  _restore_target_table_from_protected_dirs
}
_protected_dir_isolation_case

# validate_target_path (not safe_rm) is used deliberately here: this
# assertion exists to probe a "/"-as-input edge case, and even with full
# confidence the guard holds, there is no reason to route that probe through
# the function that would actually call `rm -rf` if it didn't.
#
# NOTE: verified empirically (see fix report) that this does NOT isolate the
# literal "/" check the way the stubbed-table cases above isolate the
# protected-directory block. With XCODE_CLEAN_HOME=/, the containment
# guard's pattern "$home_resolved/*" becomes "//*", which "/" itself (one
# character) can never match - so the containment guard alone already
# refuses "/" here, with or without the literal check. This is kept as a
# real edge-case regression test (home set to the filesystem root), not as
# proof the literal-root guard is load-bearing in isolation.
_root_home_case() {
  local XCODE_CLEAN_HOME="/"
  . "$REPO_ROOT/scripts/lib/common.sh"

  it "validate_target_path refuses / when XCODE_CLEAN_HOME is itself /"
  assert_fails validate_target_path "/"
}
_root_home_case

# --- Review finding 4: the allowlist loop's read variables must not leak
# into the caller ------------------------------------------------------------
#
# `while IFS='|' read -r _id _label rel _in_all _method _count _emoji` inside
# validate_target_path assigns six names beyond the ones `local` declared.
# Undeclared assignments inside a bash function are just global assignments,
# so after any safe_rm/trash_path call those six would hold the fields of
# whichever table row last ran through the loop - visible to, and easily
# confused with, a caller's own same-named variables (Tasks 4-7 iterate
# target_table with these exact names).
_no_leak_case() {
  local XCODE_CLEAN_HOME="$_fixture"
  . "$REPO_ROOT/scripts/lib/common.sh"

  mkdir -p "$XCODE_CLEAN_HOME/Library/Developer/Xcode/DerivedData"

  it "safe_rm does not leak the allowlist loop's read variables to the caller"
  safe_rm "$XCODE_CLEAN_HOME/Library/Developer/Xcode/DerivedData"
  assert_eq "${_id:-}${_label:-}${_in_all:-}${_method:-}${_count:-}${_emoji:-}" ""
}
_no_leak_case
