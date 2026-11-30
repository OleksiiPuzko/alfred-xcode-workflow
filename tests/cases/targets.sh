# Target table and path resolution.

_fixture="$(make_fixture_home)"

# Each case file's body runs inside a function, with XCODE_CLEAN_HOME
# `local` to that function, rather than a `( ... )` subshell or a bare
# top-level `export`.
#
# A subshell forks a new process: `_pass`/`_fail` (from tests/run.sh)
# mutate TESTS_PASSED/TESTS_FAILED in the runner's process, so mutations
# made inside a subshell are lost when it exits, silently letting
# failures inside it vanish from the final tally and exit code.
#
# A bare top-level `export XCODE_CLEAN_HOME=...` avoids that, but leaks:
# tests/run.sh sources every case file into the same shell, so the value
# would persist into every case file sourced afterwards for the rest of
# the run - an unenforced "every file resets it" convention, not a
# guarantee.
#
# A function call does neither: it does not fork, so counter mutations
# are visible to the caller; and `local XCODE_CLEAN_HOME` is visible to
# every function it calls (including this file sourcing common.sh, via
# bash's dynamic scoping) but is gone the moment the function returns,
# so later case files never see it. This is the standard shape for every
# test case file in this project.
_targets_cases() {
  local XCODE_CLEAN_HOME="$_fixture"
  . "$REPO_ROOT/scripts/lib/common.sh"

  it "target_ids lists seventeen targets"
  assert_eq "$(target_ids | wc -l | tr -d ' ')" "17"

  it "xcodebuildmcp is included in clean-everything"
  assert_eq "$(target_field xcodebuildmcp 4)" "yes"

  it "the rows that clean part of a target stay out of clean-everything"
  assert_eq "$(target_field dd-orphans 4)$(target_field dd-caches 4)$(target_field devicesupport-old 4)" "nonono"

  it "derived-data is the first target"
  assert_eq "$(target_ids | head -1)" "derived-data"

  it "target_field reads the label"
  assert_eq "$(target_field derived-data 2)" "DerivedData"

  it "target_field reads the method"
  assert_eq "$(target_field archives 5)" "trash"

  it "archives is excluded from clean-everything"
  assert_eq "$(target_field archives 4)" "no"

  it "derived-data is included in clean-everything"
  assert_eq "$(target_field derived-data 4)" "yes"

  it "target_field rejects an unknown id"
  assert_fails target_field nonsense 2

  it "target_path builds an absolute path under the fixture home"
  assert_eq "$(target_path derived-data)" "$XCODE_CLEAN_HOME/Library/Developer/Xcode/DerivedData"

  it "spm-home-cache is scoped to the cache subfolder, not all of .swiftpm"
  assert_eq "$(target_path spm-home-cache)" "$XCODE_CLEAN_HOME/.swiftpm/cache"

  it "target_path is empty for the simctl target"
  assert_eq "$(target_path simulator-unavailable)" ""

  it "target_exists finds the seeded DerivedData"
  assert_ok target_exists derived-data

  it "target_exists rejects an absent target"
  assert_fails target_exists cocoapods

  it "CoreSimulator Devices is never a target"
  assert_not_contains "$(target_table)" "CoreSimulator/Devices"

  it "resolve_path resolves a symlinked directory to its real location"
  _real="$_fixture/realdir"
  mkdir -p "$_real"
  ln -s "$_real" "$_fixture/linkdir"
  assert_eq "$(resolve_path "$_fixture/linkdir")" "$(cd "$_real" && pwd -P)"

  it "resolve_path returns an absolute path for a plain file"
  : > "$_fixture/plain.txt"
  assert_eq "$(resolve_path "$_fixture/plain.txt")" "$(cd "$_fixture" && pwd -P)/plain.txt"

  it "target_exists reports simulator-unavailable present when the seam forces it"
  XCODE_CLEAN_SIMCTL_AVAILABLE=1 assert_ok target_exists simulator-unavailable

  it "target_exists reports simulator-unavailable absent when the seam forces it"
  XCODE_CLEAN_SIMCTL_AVAILABLE=0 assert_fails target_exists simulator-unavailable

  # On a stock Mac ~/.swiftpm/cache is SwiftPM's own link to
  # ~/Library/Caches/org.swift.swiftpm: the same folder as spm-cache, not a
  # second target, and not a relocation to refuse.
  it "spm-home-cache linked to the SwiftPM cache is not a target"
  mkdir -p "$XCODE_CLEAN_HOME/Library/Caches/org.swift.swiftpm" "$XCODE_CLEAN_HOME/.swiftpm"
  ln -s "$XCODE_CLEAN_HOME/Library/Caches/org.swift.swiftpm" "$XCODE_CLEAN_HOME/.swiftpm/cache"
  assert_fails target_exists spm-home-cache

  it "a real .swiftpm/cache is still a target"
  rm "$XCODE_CLEAN_HOME/.swiftpm/cache"
  mkdir -p "$XCODE_CLEAN_HOME/.swiftpm/cache"
  assert_ok target_exists spm-home-cache

  it "a target linked somewhere that is not a target still counts as present"
  rm -rf "$XCODE_CLEAN_HOME/.swiftpm/cache"
  mkdir -p "$XCODE_CLEAN_HOME/elsewhere"
  ln -s "$XCODE_CLEAN_HOME/elsewhere" "$XCODE_CLEAN_HOME/.swiftpm/cache"
  assert_ok target_exists spm-home-cache
  rm "$XCODE_CLEAN_HOME/.swiftpm/cache"
}
_targets_cases

# XCODE_CLEAN_HOME left `local`-unset (not merely empty) in this function's
# scope, so common.sh's own `: "${XCODE_CLEAN_HOME:=$HOME}"` default applies
# exactly as it would for a real, unconfigured invocation.
_targets_default_home_case() {
  local XCODE_CLEAN_HOME
  . "$REPO_ROOT/scripts/lib/common.sh"

  it "XCODE_CLEAN_HOME defaults to \$HOME when unset"
  assert_eq "$XCODE_CLEAN_HOME" "$HOME"
}
_targets_default_home_case
