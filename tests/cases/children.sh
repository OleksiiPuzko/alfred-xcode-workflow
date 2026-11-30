# Selecting and deleting some children of a target: DerivedData orphans,
# the shared compilation caches, old DeviceSupport builds, and the
# safe_rm_child gate every one of them goes through.

_children_cases() {
  local XCODE_CLEAN_HOME _h _dd _ds _p _out
  _h="$(make_fixture_home)"
  XCODE_CLEAN_HOME="$_h"
  . "$REPO_ROOT/scripts/lib/common.sh"

  _dd="$(target_path derived-data)"
  _ds="$(target_path ios-devicesupport)"

  # Writes an info.plist the way Xcode does, naming workspace $2.
  _plist() {
    mkdir -p "$1"
    cat > "$1/info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>LastAccessedDate</key>
	<date>2026-11-26T08:24:37Z</date>
	<key>WorkspacePath</key>
	<string>$2</string>
</dict>
</plist>
PLIST
  }

  mkdir -p "$_h/My Repo/A.xcworkspace"
  _plist "$_dd/Live-aaa" "$_h/My Repo/A.xcworkspace"
  _plist "$_dd/Gone-bbb" "$_h/Deleted Clone/A.xcworkspace"
  mkdir -p "$_dd/Stub-cccccccccccccccccccccccccccc/Logs" "$_dd/Fresh-dddddddddddddddddddddddddddd/Logs" "$_dd/Unreadable-fff"
  : > "$_dd/Unreadable-fff/info.plist"
  touch -t 202601010000 "$_dd/Stub-cccccccccccccccccccccccccccc"
  mkdir -p "$_dd/CompilationCache.noindex" "$_dd/ModuleCache.noindex" \
           "$_dd/SymbolCache.noindex" "$_dd/SDKExplicitPrecompiledModules"
  touch -t 202601010000 "$_dd/SymbolCache.noindex" "$_dd/SDKExplicitPrecompiledModules"

  _names() { sed 's#.*/##' | sort | tr '\n' '|'; }

  it "orphans: the gone project and the old stub"
  assert_eq "$(dd_orphans "$_dd" | _names)" "Gone-bbb|Stub-cccccccccccccccccccccccccccc|"

  it "a live project with a spaced path is kept"
  assert_not_contains "$(dd_orphans "$_dd")" "Live-aaa"

  it "a fresh plist-less folder is kept"
  assert_not_contains "$(dd_orphans "$_dd")" "Fresh-dddddddddddddddddddddddddddd"

  it "a plist without a readable WorkspacePath is kept"
  assert_not_contains "$(dd_orphans "$_dd")" "Unreadable-fff"

  it "shared caches are never orphans"
  assert_not_contains "$(dd_orphans "$_dd")" "noindex"

  it "SDKExplicitPrecompiledModules is never an orphan"
  assert_not_contains "$(dd_orphans "$_dd")" "SDKExplicitPrecompiledModules"

  it "dd_workspace_path reads the workspace"
  assert_eq "$(dd_workspace_path "$_dd/Live-aaa/info.plist")" "$_h/My Repo/A.xcworkspace"

  it "dd_workspace_path decodes XML entities"
  _plist "$_h/ent" "/x/R&amp;D &lt;1&gt;/A.xcworkspace"
  assert_eq "$(dd_workspace_path "$_h/ent/info.plist")" "/x/R&D <1>/A.xcworkspace"

  it "dd_workspace_path is empty without the key"
  assert_eq "$(dd_workspace_path "$_dd/Unreadable-fff/info.plist")" ""

  it "orphans of an absent DerivedData is empty"
  assert_eq "$(dd_orphans "$_h/nope")" ""

  # Final review I1: a workspace that cannot be checked is not gone.
  _p="$_h/dd2"
  _plist "$_p/OnDrive-aaa" "/Volumes/NoSuchDrive-xcodeclean/App/A.xcworkspace"
  mkdir -p "$_h/locked/inner"
  _plist "$_p/Locked-aaa" "$_h/locked/inner/A.xcworkspace"
  chmod 000 "$_h/locked"

  it "a project on an unmounted volume is kept"
  assert_not_contains "$(dd_orphans "$_p")" "OnDrive-aaa"

  it "a project under a folder that cannot be read is kept"
  assert_not_contains "$(dd_orphans "$_p")" "Locked-aaa"
  chmod 755 "$_h/locked"

  # Final review M2: only Xcode's own <name>-<28 letters> folders can be
  # plist-less leftovers; anything else may be a cache a newer Xcode shares.
  mkdir -p "$_p/SomeNewSharedCache"
  touch -t 202601010000 "$_p/SomeNewSharedCache"

  it "an old plist-less folder without Xcode's hash suffix is kept"
  assert_not_contains "$(dd_orphans "$_p")" "SomeNewSharedCache"

  # Final review I2: a newline or tab in a name must not split one path
  # into two, one of which can be a live project.
  mkdir -p "$_p/Live-bbb"
  _plist "$_p/Live-bbb"$'\n'"x" "$_h/Gone Again/A.xcworkspace"

  it "a folder with a newline in its name is never selected"
  assert_eq "$(dd_orphans "$_p" | grep -c 'Live-bbb')" "0"

  it "safe_rm_child refuses a child with a newline in its name"
  assert_fails safe_rm_child "$_dd" "$_dd/Live-aaa"$'\n'"x"

  it "safe_rm_child refuses a child with a tab in its name"
  mkdir -p "$_dd/Tab"$'\t'"bed"
  assert_fails safe_rm_child "$_dd" "$_dd/Tab"$'\t'"bed"
  assert_exists "$_dd/Tab"$'\t'"bed"

  it "old DeviceSupport never selects a name with a newline"
  mkdir -p "$_h/ds3/iPad8,1 27.0 (1)"$'\n'"x" "$_h/ds3/iPad8,1 27.2 (2)"
  assert_eq "$(devicesupport_old "$_h/ds3")" ""

  # A real DerivedData held 3951 folders, and the first dd_orphans took
  # 40 s over it: membership was a glob match against the whole age list,
  # once per folder. The script filter renders on every keystroke.
  it "dd_orphans over 3000 folders finishes in under 3 seconds"
  mkdir -p "$_h/big/DerivedData"
  (cd "$_h/big/DerivedData" && mkdir Stub-{0..2999}-aaaaaaaaaaaaaaaaaaaaaaaaaaaa && touch -t 202601010000 Stub-*)
  SECONDS=0
  _out="$(dd_orphans "$_h/big/DerivedData" | wc -l | tr -d ' ')"
  assert_eq "$_out:$((SECONDS < 3))" "3000:1"

  it "shared caches: the two compilation caches"
  assert_eq "$(dd_shared_caches "$_dd" | _names)" "CompilationCache.noindex|ModuleCache.noindex|"

  mkdir -p "$_ds/iPhone17,1 27.0 (24A437)" "$_ds/iPhone17,1 27.0.1 (24A446)" \
           "$_ds/iPhone17,1 27.2.1 (24B156)" "$_ds/iPhone17,1 27.2 (24B119)" \
           "$_ds/iPhone16,2 26.5 (23F77)" "$_ds/18.0 (22A3354)" "$_ds/18.1 (22B83)"
  : > "$_ds/.DS_Store"

  it "old device builds: all but the newest per device"
  assert_eq "$(devicesupport_old "$_ds" | _names)" \
    "18.0 (22A3354)|iPhone17,1 27.0 (24A437)|iPhone17,1 27.0.1 (24A446)|iPhone17,1 27.2 (24B119)|"

  it "the only build of a device is kept"
  assert_not_contains "$(devicesupport_old "$_ds")" "iPhone16,2"

  it "legacy builds group together and keep the newest"
  assert_not_contains "$(devicesupport_old "$_ds")" "18.1 (22B83)"

  it "27.10 is newer than 27.9"
  mkdir -p "$_h/ds2/iPad8,1 27.9 (1)" "$_h/ds2/iPad8,1 27.10 (2)"
  assert_eq "$(devicesupport_old "$_h/ds2" | _names)" "iPad8,1 27.9 (1)|"

  it "safe_rm_child deletes a direct child"
  assert_ok safe_rm_child "$_dd" "$_dd/Gone-bbb"
  assert_missing "$_dd/Gone-bbb"

  it "safe_rm_child refuses a grandchild"
  assert_fails safe_rm_child "$_dd" "$_dd/Stub-cccccccccccccccccccccccccccc/Logs"
  assert_exists "$_dd/Stub-cccccccccccccccccccccccccccc/Logs"

  it "safe_rm_child refuses a root that is not a target"
  mkdir -p "$_h/Library/Other/x"
  assert_fails safe_rm_child "$_h/Library/Other" "$_h/Library/Other/x"
  assert_exists "$_h/Library/Other/x"

  it "safe_rm_child refuses .. as a child"
  assert_fails safe_rm_child "$_dd" "$_dd/.."
  assert_exists "$_dd"

  it "safe_rm_child refuses the root itself"
  assert_fails safe_rm_child "$_dd" "$_dd/"
  assert_exists "$_dd"

  it "a symlinked child is refused, its siblings are deleted"
  mkdir -p "$_h/keepme"
  ln -s "$_h/keepme" "$_dd/Link-eee"
  _out=0
  for _p in "$_dd/Link-eee" "$_dd/Stub-cccccccccccccccccccccccccccc"; do
    safe_rm_child "$_dd" "$_p" 2>/dev/null || _out=$((_out + 1))
  done
  assert_eq "$_out" "1"
  assert_exists "$_h/keepme"
  assert_missing "$_dd/Stub-cccccccccccccccccccccccccccc"

  it "safe_rm_child refuses a symlinked root"
  mkdir -p "$_h/realds/old"
  rm -rf "$_ds"
  ln -s "$_h/realds" "$_ds"
  assert_fails safe_rm_child "$_ds" "$_ds/old"
  assert_exists "$_h/realds/old"

  it "safe_rm_child under DRY_RUN keeps the child"
  _out="$(DRY_RUN=1 safe_rm_child "$_dd" "$_dd/Fresh-dddddddddddddddddddddddddddd" 2>&1)"
  assert_exists "$_dd/Fresh-dddddddddddddddddddddddddddd"
  assert_contains "$_out" "DRY_RUN: rm -rf $_dd/Fresh-dddddddddddddddddddddddddddd"

  unset -f _plist _names
}
_children_cases
