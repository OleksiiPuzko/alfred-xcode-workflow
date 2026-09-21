# Performing the deletes.
#
# Wrapped in a `local`-scoped function per this project's established
# case-file shape (see xq.sh/xcl_filter.sh): tests/run.sh sources every case
# file into one shell, so a `( ... )` subshell would fork and lose
# _pass/_fail's mutation of TESTS_PASSED/TESTS_FAILED, and a bare top-level
# function definition would leak into every case file sourced afterwards.
#
# The quit stub does more than record that it was called: it records
# whether the DerivedData directory still exists at the moment it runs.
# Quit-before-clean ordering means it must still be there when the stub
# fires; if xcl-run.sh ever deleted first and quit second, the stub would
# observe the directory already gone. A log that only said "quit was
# called" could not tell the two orderings apart - this can.
#
# XCODE_CLEAN_SIMCTL_AVAILABLE is pinned to 1 in the shared `_run` helper so
# whether the simulator-unavailable target participates in `all` does not
# vary with whether the machine running the suite happens to have `xcrun`
# on PATH. XCODE_CLEAN_SIMCTL_CMD is always stubbed too, so pinning it
# "available" never risks a real `simctl` call.

_xcl_run_cases() {
  local _h _out _rc _quit_dir _quit_stub _elsewhere

  _setup_fixture() {
    local h
    h="$(make_fixture_home)"
    mkdir -p "$h/Library/Developer/Xcode/DerivedData/AppOne-aaa"
    mkdir -p "$h/Library/Developer/Xcode/iOS DeviceSupport/18.0"
    mkdir -p "$h/Library/Caches/org.swift.swiftpm/x"
    mkdir -p "$h/Library/Developer/Xcode/Archives/2026-09-01/App.xcarchive"
    # Never touched by any target: simulator-caches deletes its sibling
    # CoreSimulator/Caches, and this directory is one careless `mkdir -p`
    # away from being swept up alongside it. Pinned here so a regression
    # there is caught rather than merely trusted.
    mkdir -p "$h/Library/Developer/CoreSimulator/Devices"
    printf '%s' "$h"
  }

  _quit_dir="$(mktemp -d "${TMPDIR:-/tmp}/xcodeclean-stub.XXXXXX")"
  _quit_stub="$_quit_dir/quit.sh"
  cat > "$_quit_stub" <<'STUB'
#!/bin/bash
if [ -d "$ORDER_CHECK_DIR" ]; then
  printf 'quit-called-before-delete\n' >> "$QUIT_MARKER"
else
  printf 'quit-called-after-delete\n' >> "$QUIT_MARKER"
fi
printf 'Quit Xcode\n'
STUB
  chmod +x "$_quit_stub"

  _run() {
    local home="$1" running="$2" target="$3"
    XCODE_CLEAN_HOME="$home" \
    XCODE_CLEAN_FAKE_XCODE_RUNNING="$running" \
    XCODE_CLEAN_QUIT_CMD="$_quit_stub" \
    XCODE_CLEAN_SIMCTL_CMD="true" \
    XCODE_CLEAN_SIMCTL_AVAILABLE=1 \
    QUIT_MARKER="$home/quit.log" \
    ORDER_CHECK_DIR="$home/Library/Developer/Xcode/DerivedData" \
    bash "$REPO_ROOT/scripts/xcl-run.sh" "$target"
  }

  _h="$(_setup_fixture)"
  _out="$(_run "$_h" 0 all)"

  it "clean-everything removes DerivedData"
  assert_missing "$_h/Library/Developer/Xcode/DerivedData"

  it "clean-everything removes DeviceSupport"
  assert_missing "$_h/Library/Developer/Xcode/iOS DeviceSupport"

  it "clean-everything removes the SPM cache"
  assert_missing "$_h/Library/Caches/org.swift.swiftpm"

  it "clean-everything spares Archives"
  assert_exists "$_h/Library/Developer/Xcode/Archives"

  it "clean-everything never touches CoreSimulator/Devices"
  assert_exists "$_h/Library/Developer/CoreSimulator/Devices"

  it "clean-everything reports how many targets it cleaned"
  assert_contains "$_out" "Cleaned"

  it "clean-everything's stdout is exactly one summary line"
  assert_eq "$(printf '%s\n' "$_out" | wc -l | tr -d ' ')" "1"

  it "clean-everything does not quit Xcode when Xcode is not running"
  assert_missing "$_h/quit.log"

  _h="$(_setup_fixture)"
  _out="$(_run "$_h" 1 all)"

  it "clean-everything quits Xcode first when Xcode is running"
  assert_exists "$_h/quit.log"

  it "clean-everything still removes DerivedData after quitting"
  assert_missing "$_h/Library/Developer/Xcode/DerivedData"

  it "the clean-everything quit call is recorded as happening before the delete"
  assert_contains "$(cat "$_h/quit.log")" "quit-called-before-delete"

  it "the clean-everything quit call is never recorded as happening after the delete"
  assert_not_contains "$(cat "$_h/quit.log")" "quit-called-after-delete"

  it "the summary says Xcode was quit"
  assert_contains "$_out" "(Xcode quit)"

  _h="$(_setup_fixture)"
  _out="$(_run "$_h" 1 derived-data)"

  it "a single DerivedData clean quits Xcode first"
  assert_exists "$_h/quit.log"

  it "a single DerivedData clean's quit call is recorded as happening before the delete"
  assert_contains "$(cat "$_h/quit.log")" "quit-called-before-delete"

  it "a single DerivedData clean removes only that target"
  assert_exists "$_h/Library/Caches/org.swift.swiftpm"

  it "the DerivedData target is gone"
  assert_missing "$_h/Library/Developer/Xcode/DerivedData"

  it "the single-target summary says Xcode was quit"
  assert_contains "$_out" "(Xcode quit)"

  _h="$(_setup_fixture)"
  _out="$(_run "$_h" 1 spm-cache)"

  it "cleaning a non-DerivedData target does not quit Xcode"
  assert_missing "$_h/quit.log"

  it "cleaning a non-DerivedData target does not claim Xcode was quit"
  assert_not_contains "$_out" "(Xcode quit)"

  _h="$(_setup_fixture)"
  _out="$(_run "$_h" 0 archives)"

  it "archives are moved to the Trash, not removed"
  assert_exists "$_h/.Trash/Archives/2026-09-01/App.xcarchive"

  it "the archives folder is gone from its original location"
  assert_missing "$_h/Library/Developer/Xcode/Archives"

  it "the archives summary mentions the Trash"
  assert_contains "$_out" "Trash"

  # A target whose path resolves outside home (e.g. a DerivedData symlinked
  # onto another volume, a common real-world Xcode setup) is refused by
  # validate_target_path. Under `set -e`, an unguarded `clean_one` call
  # would kill the whole `all` run at the first such target and leave every
  # later target untouched, with no summary line at all. derived-data sorts
  # first in the target table, so this reproduces the worst case.
  _h="$(_setup_fixture)"
  _elsewhere="$(mktemp -d "${TMPDIR:-/tmp}/xcodeclean-elsewhere.XXXXXX")"
  rm -rf "$_h/Library/Developer/Xcode/DerivedData"
  ln -s "$_elsewhere" "$_h/Library/Developer/Xcode/DerivedData"
  _out="$(_run "$_h" 0 all)"
  _rc=$?

  it "a target outside home does not abort cleaning the rest of the targets"
  assert_missing "$_h/Library/Caches/org.swift.swiftpm"

  it "a target outside home is reported as a failure in the summary"
  assert_contains "$_out" "failed"

  it "a run with a failed target exits non-zero"
  assert_eq "$_rc" "1"

  rm -rf "$_elsewhere"

  # The single-target path had the identical defect: a bare `clean_one`
  # call under `set -e` would abort with no summary line and no exit code
  # that meant anything when the one target it was asked to clean resolved
  # outside home. Same symlink fixture, invoked as a single target instead
  # of `all` this time - this is the more commonly used path (picking
  # DerivedData off the list is the single most likely `xcl` action).
  _h="$(_setup_fixture)"
  _elsewhere="$(mktemp -d "${TMPDIR:-/tmp}/xcodeclean-elsewhere.XXXXXX")"
  rm -rf "$_h/Library/Developer/Xcode/DerivedData"
  ln -s "$_elsewhere" "$_h/Library/Developer/Xcode/DerivedData"
  _out="$(_run "$_h" 0 derived-data)"
  _rc=$?

  it "a single failing target's stdout is exactly one line"
  assert_eq "$(printf '%s\n' "$_out" | wc -l | tr -d ' ')" "1"

  it "a single failing target's summary mentions the failure"
  assert_contains "$_out" "Failed to clean"

  it "a single failing target exits non-zero"
  assert_eq "$_rc" "1"

  rm -rf "$_elsewhere"

  _h="$(_setup_fixture)"
  it "DRY_RUN deletes nothing"
  _out="$(DRY_RUN=1 XCODE_CLEAN_HOME="$_h" XCODE_CLEAN_FAKE_XCODE_RUNNING=0 \
    XCODE_CLEAN_QUIT_CMD="$_quit_stub" \
    XCODE_CLEAN_SIMCTL_CMD="touch $_h/simctl.ran" \
    XCODE_CLEAN_SIMCTL_AVAILABLE=1 \
    QUIT_MARKER="$_h/quit.log" \
    bash "$REPO_ROOT/scripts/xcl-run.sh" all)"
  assert_exists "$_h/Library/Developer/Xcode/DerivedData"

  it "DRY_RUN does not run the simctl command either"
  assert_missing "$_h/simctl.ran"

  it "DRY_RUN's summary says so instead of claiming work was done"
  assert_contains "$_out" "DRY_RUN:"

  # DRY_RUN must never touch the real Xcode process, even when Xcode is
  # running. XCODE_CLEAN_QUIT_CMD is still stubbed here (never the real
  # scripts/xq.sh) so this is safe to run on a machine with Xcode open -
  # if the DRY_RUN guard in quit_xcode_if_needed were ever removed, this
  # would invoke the stub and quit.log would appear.
  _h="$(_setup_fixture)"
  it "DRY_RUN does not quit Xcode even when Xcode is running"
  DRY_RUN=1 XCODE_CLEAN_HOME="$_h" XCODE_CLEAN_FAKE_XCODE_RUNNING=1 \
    XCODE_CLEAN_QUIT_CMD="$_quit_stub" XCODE_CLEAN_SIMCTL_CMD="true" \
    XCODE_CLEAN_SIMCTL_AVAILABLE=0 \
    QUIT_MARKER="$_h/quit.log" \
    ORDER_CHECK_DIR="$_h/Library/Developer/Xcode/DerivedData" \
    bash "$REPO_ROOT/scripts/xcl-run.sh" all >/dev/null
  assert_missing "$_h/quit.log"

  it "an unknown target id fails loudly"
  assert_fails env XCODE_CLEAN_HOME="$_h" XCODE_CLEAN_FAKE_XCODE_RUNNING=0 \
    XCODE_CLEAN_SIMCTL_AVAILABLE=0 \
    bash "$REPO_ROOT/scripts/xcl-run.sh" not-a-target

  it "a missing argument fails loudly"
  assert_fails env XCODE_CLEAN_HOME="$_h" XCODE_CLEAN_FAKE_XCODE_RUNNING=0 \
    XCODE_CLEAN_SIMCTL_AVAILABLE=0 \
    bash "$REPO_ROOT/scripts/xcl-run.sh"

  rm -rf "$_quit_dir"

  # _setup_fixture and _run are private to this case file. No other case
  # file defines them, but tests/run.sh sources every case file into one
  # shell, so a bare function definition here would otherwise leak into
  # every case file sourced afterwards (Task 6's finding). Unset them.
  unset -f _setup_fixture _run
}
_xcl_run_cases
