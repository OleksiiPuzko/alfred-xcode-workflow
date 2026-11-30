# The Alfred workflow definition.
#
# info.plist is the one artifact in this repo nobody can exercise at
# runtime without installing into Alfred, which this project deliberately
# does not do from an agent (see the controller constraint in the Task 8
# brief). Structural assertions over the *parsed* graph - not substring
# matches over the raw XML - are therefore this file's only safety net
# against a swapped destinationuid, a flipped modifier bit, or a typo'd
# uid: `plutil -lint` only proves the file is well-formed XML, and a
# substring check like `assert_contains "$(cat info.plist)" "--force"`
# would still pass even if that string sat on the wrong connection
# entirely. So past the first few sanity checks, this file converts the
# plist to JSON with `plutil -convert json -o -` (stock macOS, same as
# xcl_filter.sh's use of `python3 -m json.tool` elsewhere in this suite)
# and walks the object/connection graph for real.
_plist_cases() {
  local _json_file _expected

  it "info.plist exists"
  assert_exists "$REPO_ROOT/info.plist"

  it "info.plist is a valid property list"
  assert_ok plutil -lint "$REPO_ROOT/info.plist"

  # Alfred shows this version; it must be the one the release tag names
  # (release.yml checks v<version> against the tag).
  it "the plist version is 0.2.0"
  assert_eq "$(plutil -extract version raw "$REPO_ROOT/info.plist")" "0.2.0"

  it "the xcl keyword is defined"
  assert_contains "$(cat "$REPO_ROOT/info.plist")" "<string>xcl</string>"

  it "the xq keyword is defined"
  assert_contains "$(cat "$REPO_ROOT/info.plist")" "<string>xq</string>"

  it "the script filter lets Alfred do the substring filtering"
  assert_contains "$(cat "$REPO_ROOT/info.plist")" "alfredfiltersresults"

  it "the workflow icon exists"
  assert_exists "$REPO_ROOT/icon.png"

  _json_file="$(mktemp "${TMPDIR:-/tmp}/xcodeclean-plist-json.XXXXXX")"
  plutil -convert json -o - "$REPO_ROOT/info.plist" > "$_json_file"

  it "every connection's destinationuid resolves to an existing object"
  assert_eq "$(python3 - "$_json_file" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
objs = {o["uid"] for o in d["objects"]}
bad = sorted({c["destinationuid"]
              for conns in d["connections"].values()
              for c in conns
              if c["destinationuid"] not in objs})
print(",".join(bad))
PY
)" ""

  it "every connections key is itself an existing object uid"
  assert_eq "$(python3 - "$_json_file" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
objs = {o["uid"] for o in d["objects"]}
bad = sorted(k for k in d["connections"] if k not in objs)
print(",".join(bad))
PY
)" ""

  it "the xq keyword object has exactly two outgoing connections"
  assert_eq "$(python3 - "$_json_file" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
objs = {o["uid"]: o for o in d["objects"]}
xq_uid = next(uid for uid, o in objs.items()
              if o["type"] == "alfred.workflow.input.keyword"
              and o["config"].get("keyword") == "xq")
print(len(d["connections"].get(xq_uid, [])))
PY
)" "2"

  it "the plain-Enter xq connection (modifiers 0) targets the plain quit script"
  assert_eq "$(python3 - "$_json_file" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
objs = {o["uid"]: o for o in d["objects"]}
xq_uid = next(uid for uid, o in objs.items()
              if o["type"] == "alfred.workflow.input.keyword"
              and o["config"].get("keyword") == "xq")
by_modifier = {c["modifiers"]: c for c in d["connections"][xq_uid]}
target = objs[by_modifier[0]["destinationuid"]]
print(target["config"].get("script"))
PY
)" "./scripts/xq.sh"

  it "the option-Enter xq connection (modifiers 524288) targets the forced quit script"
  _expected='./scripts/xq.sh --force'
  assert_eq "$(python3 - "$_json_file" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
objs = {o["uid"]: o for o in d["objects"]}
xq_uid = next(uid for uid, o in objs.items()
              if o["type"] == "alfred.workflow.input.keyword"
              and o["config"].get("keyword") == "xq")
by_modifier = {c["modifiers"]: c for c in d["connections"][xq_uid]}
target = objs[by_modifier[524288]["destinationuid"]]
print(target["config"].get("script"))
PY
)" "$_expected"

  it "the script filter's own script is xcl-filter.sh"
  assert_eq "$(python3 - "$_json_file" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
sf = next(o for o in d["objects"] if o["type"] == "alfred.workflow.input.scriptfilter")
print(sf["config"].get("script"))
PY
)" "./scripts/xcl-filter.sh"

  it "the script filter has exactly one outgoing connection"
  assert_eq "$(python3 - "$_json_file" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
sf_uid = next(o["uid"] for o in d["objects"] if o["type"] == "alfred.workflow.input.scriptfilter")
print(len(d["connections"][sf_uid]))
PY
)" "1"

  it "the script filter's outgoing connection targets the run script with its argument"
  _expected='./scripts/xcl-run.sh "$1"'
  assert_eq "$(python3 - "$_json_file" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
objs = {o["uid"]: o for o in d["objects"]}
sf_uid = next(o["uid"] for o in d["objects"] if o["type"] == "alfred.workflow.input.scriptfilter")
target = objs[d["connections"][sf_uid][0]["destinationuid"]]
print(target["config"].get("script"))
PY
)" "$_expected"

  # scriptargtype decides whether Alfred hands the Run Script object the
  # selected row's `arg` as $1 (0, "with input as argv") or substitutes it
  # into the script text as {query} (1). The script is
  # `./scripts/xcl-run.sh "$1"`, so it must be 0. Get this wrong and
  # xcl-run.sh is invoked with an empty argument: it fails safe, printing
  # `usage:` and exiting 1, but every delete silently stops working and
  # nothing else in this repo would notice. The script filter object's own
  # scriptargtype is a different setting on a different object and is
  # deliberately not pinned here.
  it "the run script takes its argument as argv, not as {query}"
  assert_eq "$(python3 - "$_json_file" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
objs = {o["uid"]: o for o in d["objects"]}
sf_uid = next(o["uid"] for o in d["objects"] if o["type"] == "alfred.workflow.input.scriptfilter")
target = objs[d["connections"][sf_uid][0]["destinationuid"]]
print(target["config"].get("scriptargtype"))
PY
)" "0"

  it "all three terminal paths (run, plain quit, forced quit) reach the notification object"
  assert_eq "$(python3 - "$_json_file" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
objs = {o["uid"]: o for o in d["objects"]}
conns = d["connections"]

def reaches_notification(uid, seen=None):
    if seen is None:
        seen = set()
    if uid in seen:
        return False
    seen.add(uid)
    o = objs.get(uid)
    if o is None:
        return False
    if o["type"] == "alfred.workflow.output.notification":
        return True
    return any(reaches_notification(c["destinationuid"], seen)
               for c in conns.get(uid, []))

sf_uid = next(o["uid"] for o in d["objects"] if o["type"] == "alfred.workflow.input.scriptfilter")
xq_uid = next(uid for uid, o in objs.items()
              if o["type"] == "alfred.workflow.input.keyword"
              and o["config"].get("keyword") == "xq")

run_target = conns[sf_uid][0]["destinationuid"]
by_modifier = {c["modifiers"]: c for c in conns[xq_uid]}
plain_target = by_modifier[0]["destinationuid"]
force_target = by_modifier[524288]["destinationuid"]

print(all(reaches_notification(t) for t in (run_target, plain_target, force_target)))
PY
)" "True"

  it "every ./scripts/... path named in the plist exists and is executable"
  assert_eq "$(python3 - "$_json_file" "$REPO_ROOT" <<'PY'
import json, os, sys
d = json.load(open(sys.argv[1]))
repo_root = sys.argv[2]
bad = []
for o in d["objects"]:
    script = o.get("config", {}).get("script", "")
    if script.startswith("./scripts/"):
        path = script.split()[0]
        full = os.path.join(repo_root, path)
        if not (os.path.isfile(full) and os.access(full, os.X_OK)):
            bad.append(path)
print(",".join(sorted(set(bad))))
PY
)" ""

  rm -f "$_json_file"

  it "make package produces an alfredworkflow bundle"
  ( cd "$REPO_ROOT" && make package >/dev/null 2>&1 )
  assert_exists "$REPO_ROOT/build/Xcode-Cleanup.alfredworkflow"

  it "the bundle contains info.plist at its root"
  assert_contains "$(unzip -Z1 "$REPO_ROOT/build/Xcode-Cleanup.alfredworkflow")" "info.plist"

  it "the bundle contains the scripts"
  assert_contains "$(unzip -Z1 "$REPO_ROOT/build/Xcode-Cleanup.alfredworkflow")" "scripts/xcl-filter.sh"

  it "the bundle excludes the test suite"
  assert_not_contains "$(unzip -Z1 "$REPO_ROOT/build/Xcode-Cleanup.alfredworkflow")" "tests/"
}
_plist_cases
