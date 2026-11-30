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
  local _h _out _rc _quit_dir _quit_stub _refusing_stub _elsewhere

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
printf 'args:%s\n' "$*" >> "$QUIT_MARKER"
printf 'Quit Xcode\n'
STUB
  chmod +x "$_quit_stub"

  # Stands in for xq.sh --graceful-only when Xcode refuses to go away: a
  # modal "save the changes?" sheet, or a denied Automation prompt.
  _refusing_stub="$_quit_dir/quit-refuses.sh"
  cat > "$_refusing_stub" <<'STUB'
#!/bin/bash
printf 'quit-refused\n' >> "$QUIT_MARKER"
printf "Xcode wouldn't quit\n"
exit 1
STUB
  chmod +x "$_refusing_stub"

  _run_with_quit() {
    local stub="$1" home="$2" running="$3" target="$4"
    XCODE_CLEAN_HOME="$home" \
    XCODE_CLEAN_FAKE_XCODE_RUNNING="$running" \
    XCODE_CLEAN_QUIT_CMD="$stub" \
    XCODE_CLEAN_SIMCTL_CMD="true" \
    XCODE_CLEAN_SIMCTL_AVAILABLE=1 \
    QUIT_MARKER="$home/quit.log" \
    ORDER_CHECK_DIR="$home/Library/Developer/Xcode/DerivedData" \
    bash "$REPO_ROOT/scripts/xcl-run.sh" "$target"
  }

  _run() {
    _run_with_quit "$_quit_stub" "$@"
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

  it "the quit is asked for politely, with no escalation ladder"
  assert_contains "$(cat "$_h/quit.log")" "args:--graceful-only"

  # --- Xcode refuses to quit -------------------------------------------
  #
  # The primary happy path of this workflow is a first-run user typing
  # `xcl`, seeing "Quit Xcode & clean everything" and pressing Enter. If
  # Xcode is sitting on a modal "Do you want to save the changes?" sheet -
  # which the AppleScript quit itself raises - or the Automation prompt was
  # denied, the only correct outcome is to clean nothing: unsaved source is
  # the one non-regenerable thing this tool can destroy, and DerivedData
  # will still be there next time.
  _h="$(_setup_fixture)"
  _rc=0
  _out="$(_run_with_quit "$_refusing_stub" "$_h" 1 all)" || _rc=$?

  it "a refused quit cleans nothing at all in clean-everything"
  assert_exists "$_h/Library/Developer/Xcode/DerivedData/AppOne-aaa"

  it "a refused quit leaves the other clean-everything targets alone too"
  assert_exists "$_h/Library/Caches/org.swift.swiftpm/x"

  it "a refused quit reports the refusal on stdout"
  assert_contains "$_out" "Xcode wouldn't quit"

  it "a refused quit says nothing was cleaned"
  assert_contains "$_out" "nothing cleaned"

  it "a refused quit's stdout is still exactly one line"
  assert_eq "$(printf '%s\n' "$_out" | wc -l | tr -d ' ')" "1"

  it "a refused quit exits non-zero"
  assert_eq "$_rc" "1"

  it "a refused quit never claims Xcode was quit"
  assert_not_contains "$_out" "(Xcode quit)"

  _h="$(_setup_fixture)"
  _rc=0
  _out="$(_run_with_quit "$_refusing_stub" "$_h" 1 derived-data)" || _rc=$?

  it "a refused quit cleans nothing on the single-target DerivedData path"
  assert_exists "$_h/Library/Developer/Xcode/DerivedData/AppOne-aaa"

  it "a refused quit on the single-target path reports the refusal"
  assert_contains "$_out" "Xcode wouldn't quit"

  it "a refused quit on the single-target path exits non-zero"
  assert_eq "$_rc" "1"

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

  # The in-home mirror of the two cases above. `DerivedData ->
  # ~/Dev/DerivedData` is just as common a relocation as one onto another
  # volume, and it is the dangerous one: the resolved target IS inside home,
  # so the containment guard accepts it, and the `rm -rf` that followed used
  # the unresolved path - deleting only the symlink. The relocated tree
  # survived, invisible and never reclaimed, the relocation the user built
  # was destroyed, and the summary said "Cleaned DerivedData".
  _h="$(_setup_fixture)"
  mkdir -p "$_h/Dev/DerivedData/BigProject-abc"
  rm -rf "$_h/Library/Developer/Xcode/DerivedData"
  ln -s "$_h/Dev/DerivedData" "$_h/Library/Developer/Xcode/DerivedData"
  _rc=0
  _out="$(_run "$_h" 0 derived-data)" || _rc=$?

  it "a DerivedData relocated inside home is not silently emptied"
  assert_exists "$_h/Dev/DerivedData/BigProject-abc"

  it "the relocation symlink itself survives"
  assert_exists "$_h/Library/Developer/Xcode/DerivedData"

  it "a relocated DerivedData is reported as a failure, not as cleaned"
  assert_contains "$_out" "Failed to clean"

  it "a relocated DerivedData never reports success"
  assert_not_contains "$_out" "Cleaned DerivedData"

  it "a relocated DerivedData exits non-zero"
  assert_eq "$_rc" "1"

  # Same link, swept up by "Clean everything" rather than picked directly.
  _h="$(_setup_fixture)"
  mkdir -p "$_h/Dev/DerivedData/BigProject-abc"
  rm -rf "$_h/Library/Developer/Xcode/DerivedData"
  ln -s "$_h/Dev/DerivedData" "$_h/Library/Developer/Xcode/DerivedData"
  _rc=0
  _out="$(_run "$_h" 0 all)" || _rc=$?

  it "clean-everything does not empty a DerivedData relocated inside home"
  assert_exists "$_h/Dev/DerivedData/BigProject-abc"

  it "clean-everything reports the relocated target as failed"
  assert_contains "$_out" "failed"

  it "clean-everything still cleans the other targets"
  assert_missing "$_h/Library/Caches/org.swift.swiftpm"

  it "clean-everything with a relocated target exits non-zero"
  assert_eq "$_rc" "1"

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

  _selective_fixture() {
    local h dd
    h="$(_setup_fixture)"
    dd="$h/Library/Developer/Xcode/DerivedData"
    mkdir -p "$h/Repo/A.xcworkspace" "$dd/Live-aaa" "$dd/Gone-bbb"
    printf '<key>WorkspacePath</key>\n<string>%s</string>\n' "$h/Repo/A.xcworkspace" > "$dd/Live-aaa/info.plist"
    printf '<key>WorkspacePath</key>\n<string>%s</string>\n' "$h/Gone/A.xcworkspace" > "$dd/Gone-bbb/info.plist"
    mkdir -p "$dd/CompilationCache.noindex" "$dd/ModuleCache.noindex"
    mkdir -p "$h/Library/Developer/Xcode/iOS DeviceSupport/iPhone17,1 27.0 (24A437)" \
             "$h/Library/Developer/Xcode/iOS DeviceSupport/iPhone17,1 27.2.1 (24B156)"
    printf '%s' "$h"
  }

  it "dd-orphans deletes the gone project"
  _h="$(_selective_fixture)"
  _out="$(_run "$_h" 0 dd-orphans)"
  assert_missing "$_h/Library/Developer/Xcode/DerivedData/Gone-bbb"

  it "dd-orphans keeps the live project"
  assert_exists "$_h/Library/Developer/Xcode/DerivedData/Live-aaa"

  it "dd-orphans keeps the shared caches"
  assert_exists "$_h/Library/Developer/Xcode/DerivedData/CompilationCache.noindex"

  it "dd-orphans reports what it cleaned"
  assert_eq "$_out" "Cleaned DerivedData orphans"

  it "dd-orphans never asks Xcode to quit"
  assert_missing "$_h/quit.log"

  it "dd-caches with Xcode running quits it before deleting"
  _h="$(_selective_fixture)"
  _run "$_h" 1 dd-caches >/dev/null
  assert_contains "$(cat "$_h/quit.log" 2>/dev/null)" "quit-called-before-delete"

  it "dd-caches deletes both caches and keeps the projects"
  assert_missing "$_h/Library/Developer/Xcode/DerivedData/CompilationCache.noindex"
  assert_missing "$_h/Library/Developer/Xcode/DerivedData/ModuleCache.noindex"
  assert_exists "$_h/Library/Developer/Xcode/DerivedData/Live-aaa"

  it "dd-caches cleans nothing when Xcode won't quit"
  _h="$(_selective_fixture)"
  _out="$(_run_with_quit "$_refusing_stub" "$_h" 1 dd-caches)"
  _rc=$?
  assert_eq "$_rc" "1"
  assert_eq "$_out" "Xcode wouldn't quit - nothing cleaned"
  assert_exists "$_h/Library/Developer/Xcode/DerivedData/CompilationCache.noindex"

  it "devicesupport-old keeps the newest build"
  _h="$(_selective_fixture)"
  _run "$_h" 0 devicesupport-old >/dev/null
  assert_missing "$_h/Library/Developer/Xcode/iOS DeviceSupport/iPhone17,1 27.0 (24A437)"
  assert_exists "$_h/Library/Developer/Xcode/iOS DeviceSupport/iPhone17,1 27.2.1 (24B156)"

  it "a refused child fails the row but its siblings still go"
  _h="$(_selective_fixture)"
  mkdir -p "$_h/keepme"
  printf '<key>WorkspacePath</key>\n<string>%s</string>\n' "$_h/Gone/A.xcworkspace" > "$_h/keepme/info.plist"
  ln -s "$_h/keepme" "$_h/Library/Developer/Xcode/DerivedData/Link-eee"
  _out="$(_run "$_h" 0 dd-orphans 2>/dev/null)"
  _rc=$?
  assert_eq "$_rc" "1"
  assert_eq "$_out" "Failed to clean DerivedData orphans"
  assert_missing "$_h/Library/Developer/Xcode/DerivedData/Gone-bbb"
  assert_exists "$_h/keepme"

  it "DRY_RUN deletes nothing for any selective row"
  _h="$(_selective_fixture)"
  DRY_RUN=1 _run "$_h" 1 dd-orphans >/dev/null 2>&1
  DRY_RUN=1 _run "$_h" 1 dd-caches >/dev/null 2>&1
  DRY_RUN=1 _run "$_h" 1 devicesupport-old >/dev/null 2>&1
  assert_exists "$_h/Library/Developer/Xcode/DerivedData/Gone-bbb"
  assert_exists "$_h/Library/Developer/Xcode/DerivedData/CompilationCache.noindex"
  assert_exists "$_h/Library/Developer/Xcode/iOS DeviceSupport/iPhone17,1 27.0 (24A437)"
  assert_missing "$_h/quit.log"

  it "clean everything does not fail on SwiftPM's own .swiftpm/cache link"
  _h="$(_setup_fixture)"
  mkdir -p "$_h/.swiftpm"
  ln -s "$_h/Library/Caches/org.swift.swiftpm" "$_h/.swiftpm/cache"
  _out="$(DRY_RUN=1 _run "$_h" 0 all 2>/dev/null)"
  _rc=$?
  assert_eq "$_rc" "0"

  it "and its summary reports no failure"
  assert_not_contains "$_out" "failed"

  rm -rf "$_quit_dir"

  # _setup_fixture and _run are private to this case file. No other case
  # file defines them, but tests/run.sh sources every case file into one
  # shell, so a bare function definition here would otherwise leak into
  # every case file sourced afterwards (Task 6's finding). Unset them.
  unset -f _setup_fixture _selective_fixture _run _run_with_quit
}
_xcl_run_cases
