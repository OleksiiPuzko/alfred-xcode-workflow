# Counting and JSON assembly.

_fixture="$(make_fixture_home)"

_render_cases() {
  local XCODE_CLEAN_HOME="$_fixture"
  local _dd _arch
  . "$REPO_ROOT/scripts/lib/common.sh"

  _dd="$(target_path derived-data)"

  it "count_dir_entries returns 0 for an absent directory"
  assert_eq "$(count_dir_entries "$_fixture/nope")" "0"

  it "count_dir_entries counts plain entries"
  mkdir -p "$_dd/AppOne-aaa" "$_dd/AppTwo-bbb" "$_dd/ModuleCache.noindex"
  assert_eq "$(count_dir_entries "$_dd")" "3"

  it "count_dir_entries counts dotfiles too"
  : > "$_dd/.hidden"
  assert_eq "$(count_dir_entries "$_dd")" "4"

  it "count_dir_entries honours the exclusion"
  assert_eq "$(count_dir_entries "$_dd" "ModuleCache.noindex")" "3"

  it "count_archives counts xcarchive bundles one level down"
  _arch="$(target_path archives)"
  mkdir -p "$_arch/2026-09-01/App.xcarchive" "$_arch/2026-09-02/App.xcarchive"
  assert_eq "$(count_archives "$_arch")" "2"

  it "count_archives returns 0 when there are none"
  assert_eq "$(count_archives "$_fixture/nope")" "0"

  it "count_dir_entries skips .DS_Store"
  : > "$_dd/.DS_Store"
  assert_eq "$(count_dir_entries "$_dd")" "4"

  it "derived-data subtitle counts only folders with info.plist"
  : > "$_dd/AppOne-aaa/info.plist"
  : > "$_dd/AppTwo-bbb/info.plist"
  mkdir -p "$_dd/CompilationCache.noindex" "$_dd/Stub-ccc"
  assert_eq "$(target_subtitle derived-data)" "2 project folders"

  it "a single device build is not reported as \"1 device builds\""
  mkdir -p "$(target_path ios-devicesupport)/18.0"
  assert_eq "$(target_subtitle ios-devicesupport)" "1 device build"

  it "devicesupport subtitle pluralises once there is more than one"
  mkdir -p "$(target_path ios-devicesupport)/18.1"
  assert_eq "$(target_subtitle ios-devicesupport)" "2 device builds"

  it "a single entry is not reported as \"1 entries\""
  mkdir -p "$(target_path spm-cache)/one"
  assert_eq "$(target_subtitle spm-cache)" "1 entry"

  it "entries pluralise once there is more than one"
  mkdir -p "$(target_path spm-cache)/two"
  assert_eq "$(target_subtitle spm-cache)" "2 entries"

  it "an empty target reads as \"0 entries\", not \"0 entry\""
  assert_eq "$(target_subtitle cocoapods)" "0 entries"

  it "archives subtitle warns about the Trash"
  assert_contains "$(target_subtitle archives)" "moves to Trash"

  it "archives subtitle includes the count"
  assert_contains "$(target_subtitle archives)" "2 archives"

  # These two rewrite the fixture's DerivedData and Archives trees, so they
  # come after every assertion above that counts them.
  it "a single project folder is not reported as \"1 project folders\""
  rm -rf "$_dd"
  mkdir -p "$_dd/OnlyOne-aaa"
  : > "$_dd/OnlyOne-aaa/info.plist"
  assert_eq "$(target_subtitle derived-data)" "1 project folder"

  it "a single archive is not reported as \"1 archives\""
  rm -rf "$_arch"
  mkdir -p "$_arch/2026-09-01/App.xcarchive"
  assert_eq "$(target_subtitle archives)" "1 archive - moves to Trash"

  it "the simctl target gets a static subtitle, no process spawn"
  assert_eq "$(target_subtitle simulator-unavailable)" "removes devices from deleted runtimes"

  it "json_escape escapes double quotes"
  assert_eq "$(json_escape 'say "hi"')" 'say \"hi\"'

  it "json_escape escapes backslashes"
  assert_eq "$(json_escape 'a\b')" 'a\\b'

  it "json_emit produces parseable JSON"
  json_reset
  json_add_item "derived-data" "DerivedData" "3 project folders" "derived-data"
  json_add_item "archives" "Archives" "2 archives" "archives"
  printf '%s' "$(json_emit)" > "$_fixture/out.json"
  assert_ok python3 -m json.tool "$_fixture/out.json"

  it "json_emit includes both items"
  assert_contains "$(cat "$_fixture/out.json")" '"uid":"archives"'

  it "json_reset clears previous items"
  json_reset
  json_add_item "only" "Only" "sub" "only"
  assert_not_contains "$(json_emit)" "archives"

  it "an invalid item is marked not valid"
  json_reset
  json_add_item "err" "Something broke" "detail" "" "false"
  assert_contains "$(json_emit)" '"valid":false'
}
_render_cases
