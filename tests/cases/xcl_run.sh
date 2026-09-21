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

_xcl_run_cases() {
  local _h _out _quit_dir _quit_stub

  _setup_fixture() {
    local h
    h="$(make_fixture_home)"
    mkdir -p "$h/Library/Developer/Xcode/DerivedData/AppOne-aaa"
    mkdir -p "$h/Library/Developer/Xcode/iOS DeviceSupport/18.0"
    mkdir -p "$h/Library/Caches/org.swift.swiftpm/x"
    mkdir -p "$h/Library/Developer/Xcode/Archives/2026-09-01/App.xcarchive"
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

  it "clean-everything reports how many targets it cleaned"
  assert_contains "$_out" "Cleaned"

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

  _h="$(_setup_fixture)"
  _out="$(_run "$_h" 1 spm-cache)"

  it "cleaning a non-DerivedData target does not quit Xcode"
  assert_missing "$_h/quit.log"

  _h="$(_setup_fixture)"
  _out="$(_run "$_h" 0 archives)"

  it "archives are moved to the Trash, not removed"
  assert_exists "$_h/.Trash/Archives/2026-09-01/App.xcarchive"

  it "the archives folder is gone from its original location"
  assert_missing "$_h/Library/Developer/Xcode/Archives"

  it "the archives summary mentions the Trash"
  assert_contains "$_out" "Trash"

  _h="$(_setup_fixture)"
  it "DRY_RUN deletes nothing"
  DRY_RUN=1 XCODE_CLEAN_HOME="$_h" XCODE_CLEAN_FAKE_XCODE_RUNNING=0 \
    XCODE_CLEAN_QUIT_CMD="$_quit_stub" XCODE_CLEAN_SIMCTL_CMD="true" \
    QUIT_MARKER="$_h/quit.log" \
    bash "$REPO_ROOT/scripts/xcl-run.sh" all >/dev/null
  assert_exists "$_h/Library/Developer/Xcode/DerivedData"

  it "an unknown target id fails loudly"
  assert_fails env XCODE_CLEAN_HOME="$_h" XCODE_CLEAN_FAKE_XCODE_RUNNING=0 \
    bash "$REPO_ROOT/scripts/xcl-run.sh" not-a-target

  it "a missing argument fails loudly"
  assert_fails env XCODE_CLEAN_HOME="$_h" XCODE_CLEAN_FAKE_XCODE_RUNNING=0 \
    bash "$REPO_ROOT/scripts/xcl-run.sh"

  rm -rf "$_quit_dir"

  # _setup_fixture and _run are private to this case file. No other case
  # file defines them, but tests/run.sh sources every case file into one
  # shell, so a bare function definition here would otherwise leak into
  # every case file sourced afterwards (Task 6's finding). Unset them.
  unset -f _setup_fixture _run
}
_xcl_run_cases
