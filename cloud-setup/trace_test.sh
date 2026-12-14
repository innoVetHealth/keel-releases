#!/bin/bash
# Tests keel.sh's mission control trace carry section and the hook script it writes, with a fake gh
# and a fake mission-control release on PATH, bare origins and a temp settings file. Everything lives
# under one temp folder: it never touches /root, /etc or /usr/local. Run: bash cloud-setup/trace_test.sh
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fails=0
check() { # check <what it shows> <command...>: runs the command and counts a failure
  if "${@:2}"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

unset CLAUDE_CODE_REMOTE CLAUDE_PROJECT_DIR GH_TOKEN GITHUB_TOKEN
export HOME=$T/home GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export MC_TRACE_ETC=$T/etc MC_TRACE_BIN=$T/bin MC_TRACE_LOG=$T/log/trace.log SETTINGS=$T/settings.json
export FAKE_STATE=$T/state FAKE_RELEASE=$T/release FAKE_TAG=v0.2.0 FAKE_PUBLIC=$T/public-downloads
export MC_TRACE_PUBLIC_GIT=$T/public.git
export PATH=$T/fakes:$PATH
mkdir -p "$HOME" "$FAKE_STATE" "$FAKE_RELEASE" "$FAKE_PUBLIC" "$T/fakes" "$T/checkouts" "$T/origins"
BR=mission-control/traces
HOOK=$MC_TRACE_BIN/mission-control-trace
MC=$MC_TRACE_BIN/mission-control

# --- fakes ---
# add-batch <repo> <name>: commits batches/<name> onto the repo's local mission-control/traces,
# the way mission-control carry writes it (a temp index, commit-tree, update-ref).
cat > "$T/fakes/add-batch" <<'SH'
#!/bin/bash
set -e
r=$1 name=$2 br=refs/heads/mission-control/traces
idx=$(mktemp -u)
tip=$(git -C "$r" rev-parse -q --verify "$br" || true)
if [ -n "$tip" ]; then GIT_INDEX_FILE=$idx git -C "$r" read-tree "$tip"; else GIT_INDEX_FILE=$idx git -C "$r" read-tree --empty; fi
blob=$(echo "{\"batch\":\"$name\"}" | git -C "$r" hash-object -w --stdin)
GIT_INDEX_FILE=$idx git -C "$r" update-index --add --cacheinfo "100644,$blob,batches/$name"
tree=$(GIT_INDEX_FILE=$idx git -C "$r" write-tree)
rm -f "$idx"
commit=$(git -C "$r" commit-tree "$tree" ${tip:+-p "$tip"} -m "batch $name")
git -C "$r" update-ref "$br" "$commit" "$tip"
SH
# gh: logs each call and answers only the REST calls the hook makes (the cloud proxy refuses GraphQL,
# which gh release view and download use): the latest tag, the tag's assets, and an asset's bytes.
cat > "$T/fakes/gh" <<'SH'
#!/bin/bash
echo "gh $*" >> "$FAKE_STATE/gh.calls"
[ -z "${FAKE_GH_FAIL:-}" ] || { echo "gh: could not connect" >&2; exit 1; }
[ "$1" = api ] || exit 1
shift; [ "$1" != -H ] || shift 2
case "$1" in
  repos/innoVetHealth/mission-control/releases/latest) echo "$FAKE_TAG" ;;
  repos/innoVetHealth/mission-control/releases/tags/"$FAKE_TAG") echo "11 mission-control-linux-amd64"; echo "12 SHA256SUMS.txt" ;;
  repos/innoVetHealth/mission-control/releases/assets/11) cat "$FAKE_RELEASE/mission-control-linux-amd64" ;;
  repos/innoVetHealth/mission-control/releases/assets/12) [ -z "${FAKE_NO_SUMS:-}" ] || { echo "gh: HTTP 404" >&2; exit 1; }; cat "$FAKE_RELEASE/SHA256SUMS.txt" ;;
  *) exit 1 ;;
esac
SH
# curl: logs each call and serves only github.com/innoVetHealth/keel-releases/releases/download/<tag>/<file>
# from $FAKE_PUBLIC/<tag>/<file>, failing as curl -f does on a missing file or with FAKE_CURL_FAIL set.
cat > "$T/fakes/curl" <<'SH'
#!/bin/bash
echo "curl $*" >> "$FAKE_STATE/curl.calls"
[ -z "${FAKE_CURL_FAIL:-}" ] || { echo "curl: (6) Could not resolve host" >&2; exit 6; }
out= url=
while [ $# -gt 0 ]; do
  case $1 in -o) out=$2; shift 2 ;; --retry|--retry-max-time|--max-time) shift 2 ;; -*) shift ;; *) url=$1; shift ;; esac
done
pre=https://github.com/innoVetHealth/keel-releases/releases/download/
case $url in "$pre"*) f=$FAKE_PUBLIC/${url#"$pre"} ;; *) exit 22 ;; esac
[ -f "$f" ] || { echo "curl: (22) The requested URL returned error: 404" >&2; exit 22; }
cp "$f" "$out"
SH
# The fake mission-control release binary: version names the tag it was built for; project add
# records the repo; carry writes $FAKE_BATCH to each recorded repo and, with $FAKE_RACE_CLONE set,
# has that other clone push a batch to origin first, so this carry's push is rejected once.
make_release() { # make_release <tag> good|bad [dir], dir defaulting to the gh release's $FAKE_RELEASE
  local FAKE_RELEASE=${3:-$FAKE_RELEASE}
  mkdir -p "$FAKE_RELEASE"
  cat > "$FAKE_RELEASE/mission-control-linux-amd64" <<SH
#!/bin/bash
echo "mission-control \$*" >> "\$FAKE_STATE/mc.calls"
case "\$1" in
  version) echo "mission-control $1 deadbeef" ;;
  project) echo "\$3" >> "\$FAKE_STATE/projects" ;;
  carry)
    while IFS= read -r r; do add-batch "\$r" "\$FAKE_BATCH"; done < "\$FAKE_STATE/projects"
    if [ -n "\${FAKE_RACE_CLONE:-}" ]; then
      git -C "\$FAKE_RACE_CLONE" fetch -q origin mission-control/traces
      git -C "\$FAKE_RACE_CLONE" update-ref refs/heads/mission-control/traces FETCH_HEAD
      add-batch "\$FAKE_RACE_CLONE" race.json
      git -C "\$FAKE_RACE_CLONE" push -q origin mission-control/traces
    fi ;;
esac
SH
  echo "not the windows binary" > "$T/windows.exe"
  ( cd "$FAKE_RELEASE" && sha256sum mission-control-linux-amd64 > SHA256SUMS.txt )
  echo "$(sha256sum < "$T/windows.exe" | cut -d' ' -f1)  mission-control-windows-amd64.exe" >> "$FAKE_RELEASE/SHA256SUMS.txt"
  [ "$2" = good ] || echo "# tampered" >> "$FAKE_RELEASE/mission-control-linux-amd64"
}
chmod +x "$T/fakes"/*

# --- repos: a bare origin per repo and a clone in the checkouts folder ---
make_repo() { # make_repo <owner> <name>
  local o=$T/origins/$1/$2.git
  git init -q --bare "$o"
  git clone -q "$o" "$T/checkouts/$2" 2>/dev/null
  git -C "$T/checkouts/$2" commit -q --allow-empty -m init
  git -C "$T/checkouts/$2" push -q origin HEAD
  # Like a cloud session's shallow single-branch clone: git push updates no origin/mission-control/traces.
  local b; b=$(git -C "$T/checkouts/$2" symbolic-ref --short HEAD)
  git -C "$T/checkouts/$2" config remote.origin.fetch "+refs/heads/$b:refs/remotes/origin/$b"
}
make_repo innoVetHealth keel
make_repo innoVetHealth mission-control
make_repo someone-else surveyor
make_repo innoVetHealth ivss
# keel-releases' public repo, as git ls-remote reads it; publish_public tags it and serves the tag's files.
git init -q --bare "$MC_TRACE_PUBLIC_GIT"
pub=$T/public-work
git clone -q "$MC_TRACE_PUBLIC_GIT" "$pub" 2>/dev/null
git -C "$pub" commit -q --allow-empty -m init
git -C "$pub" push -q origin HEAD
publish_public() { # publish_public <tag> good|bad|none: none tags with no files, as a release not yet uploaded
  [ "$2" = none ] || make_release "${1#mission-control-}" "$2" "$FAKE_PUBLIC/$1"
  git -C "$pub" tag "$1" && git -C "$pub" push -q origin "$1"
}
origin_batches() { # origin_batches <owner/name>: the batch files on origin's mission-control/traces
  git -C "$T/origins/$1.git" ls-tree --name-only "$BR:batches" 2>/dev/null | tr '\n' ' '
}
gh_downloads() { grep -c 'releases/assets/11' "$FAKE_STATE/gh.calls" 2>/dev/null; }

# --- keel.sh's section, run twice ---
section=$T/section.sh
sed -n '/^# --- mission control trace carry ---$/,/^# --- end mission control trace carry ---$/p' "$here/keel.sh" > "$section"
check "keel.sh has the trace carry section between its markers" grep -q 'end mission control trace carry' "$section"
cat > "$SETTINGS" <<'JSON'
{"permissions": {"allow": ["Bash(ls)"]},
 "hooks": {"SessionStart": [{"hooks": [{"type": "command", "command": "keel hook session-start"}]}]}}
JSON
( cd "$T/checkouts" && bash -euo pipefail "$section" && bash -euo pipefail "$section" )
check "the section runs cleanly twice" test $? -eq 0
check "the section writes an executable hook script" test -x "$HOOK"
check "the section records the checkouts folder" test "$(cat "$MC_TRACE_ETC/checkouts")" = "$(cd "$T/checkouts" && pwd -P)"
settings_ok() {
  HOOK=$HOOK python3 - "$SETTINGS" <<'PY'
import json, os, sys
s = json.load(open(sys.argv[1])); hook = os.environ["HOOK"]; bad = []
if s.get("env", {}).get("MISSION_CONTROL_TRACE_CARRY") != "on": bad.append("env")
for event, cmd, timeout in (("SessionStart", "start", 120), ("Stop", "carry", 120), ("SessionEnd", "carry", 60)):
    hs = [h for g in s["hooks"].get(event, []) for h in g["hooks"] if h["command"] == f"{hook} {cmd}"]
    if len(hs) != 1 or hs[0].get("timeout") != timeout or hs[0].get("async"): bad.append(f"{event} {hs}")
if not any(h["command"] == "keel hook session-start" for g in s["hooks"]["SessionStart"] for h in g["hooks"]): bad.append("keel hook lost")
allow = s["permissions"]["allow"]
for r in ("Bash(git push origin mission-control/traces)", "Bash(git push -u origin mission-control/traces)",
          "Bash(ls)"):
    if allow.count(r) != 1: bad.append(r)
if any(r.startswith("Bash(git -C *") for r in allow): bad.append("wildcard git -C rule")
for k in ("allow", "environment"):
    notes = [n for n in s["autoMode"][k] if "mission-control/traces" in n]
    if len(notes) != 1 or s["autoMode"][k][0] != "$defaults": bad.append(f"autoMode {k}")
print("settings problems:", bad) if bad else None
sys.exit(1 if bad else 0)
PY
}
check "settings gain the env switch, three hooks, push rules and note once each after two runs" settings_ok

# --- outside a cloud session the hook does nothing ---
"$HOOK" start </dev/null; s1=$?; "$HOOK" carry </dev/null; s2=$?
check "without CLAUDE_CODE_REMOTE start and carry exit 0" test "$s1$s2" = 00
check "without CLAUDE_CODE_REMOTE gh is never called" test ! -e "$FAKE_STATE/gh.calls"
check "without CLAUDE_CODE_REMOTE nothing is installed" test ! -e "$MC"
export CLAUDE_CODE_REMOTE=true

# --- a failing gh installs nothing and lists nothing ---
make_release v0.2.0 good
out=$(FAKE_GH_FAIL=1 "$HOOK" start </dev/null); s1=$?
check "with a failing gh start exits 0 and prints nothing" test "$s1:$out" = "0:"
check "with a failing gh nothing is installed" test ! -e "$MC"
FAKE_BATCH=x.json "$HOOK" carry </dev/null
check "with a failing gh carry exits 0 and pushes nothing" test "$?:$(origin_batches innoVetHealth/keel)" = "0:"

# --- start checks SHA256SUMS.txt before installing ---
make_release v0.2.0 good
mkdir -p "$T/tmp"; : > "$MC_TRACE_LOG"
FAKE_NO_SUMS=1 TMPDIR=$T/tmp "$HOOK" start </dev/null; s1=$?
check "when an asset download fails start exits 0" test "$s1" = 0
check "when an asset download fails start logs that nothing was installed" grep -q 'not installed' "$MC_TRACE_LOG"
check "when an asset download fails start leaves no temp folder" test -z "$(ls -A "$T/tmp")"
check "when an asset download fails nothing is installed" test ! -e "$MC"
make_release v0.2.0 bad
"$HOOK" start </dev/null
check "start installs nothing when the binary does not match SHA256SUMS.txt" test ! -e "$MC"
make_release v0.2.0 good
: > "$FAKE_STATE/gh.calls"
out=$("$HOOK" start </dev/null)
check "start prints nothing to the session" test -z "$out"
check "start downloads the latest release from innoVetHealth/mission-control" \
  grep -q 'api -H Accept: application/octet-stream repos/innoVetHealth/mission-control/releases/assets/11' "$FAKE_STATE/gh.calls"
check "with no public release on keel-releases start says so and falls back to gh (the v0.1.0 path)" \
  grep -q 'no mission-control-v\* release found on innoVetHealth/keel-releases' "$MC_TRACE_LOG"
check "start installs the binary that matches SHA256SUMS.txt" cmp -s "$MC" "$FAKE_RELEASE/mission-control-linux-amd64"
check "start lists only the innoVetHealth keel and mission-control clones, with --trace --capture" \
  test "$(grep 'project add' "$FAKE_STATE/mc.calls" | sort | tr '\n' '|')" \
  = "mission-control project add $T/checkouts/keel --trace --capture|mission-control project add $T/checkouts/mission-control --trace --capture|"
"$HOOK" start </dev/null
check "start skips the download when the installed version is the latest tag" test "$(gh_downloads)" = 1
FAKE_TAG=v0.3.0 "$HOOK" start </dev/null
check "start downloads again when a newer tag is out" test "$(gh_downloads)" = 2

# --- start installs the newest public keel-releases release, with no gh, and falls back to gh ---
rm -f "$MC"; : > "$FAKE_STATE/gh.calls"; : > "$FAKE_STATE/curl.calls"; : > "$MC_TRACE_LOG"
publish_public mission-control-v0.9.0 good
publish_public mission-control-v0.10.0 good
publish_public mission-control-v99.0.0-rc1 none
publish_public mission-control-latest none
publish_public build-0123456789 none
out=$("$HOOK" start </dev/null); s1=$?
check "a public start exits 0 and prints nothing" test "$s1:$out" = "0:"
check "start installs the newest public mission-control-vX.Y.Z by version order, not v0.9.0 or a malformed tag" \
  cmp -s "$MC" "$FAKE_PUBLIC/mission-control-v0.10.0/mission-control-linux-amd64"
check "start downloads from keel-releases' public release URL" \
  grep -q 'https://github.com/innoVetHealth/keel-releases/releases/download/mission-control-v0.10.0/mission-control-linux-amd64' "$FAKE_STATE/curl.calls"
check "the public path never calls gh" test ! -s "$FAKE_STATE/gh.calls"
check "the public path logs where it installed from" grep -q 'installed mission-control v0.10.0 from innoVetHealth/keel-releases' "$MC_TRACE_LOG"
: > "$FAKE_STATE/curl.calls"
"$HOOK" start </dev/null
check "start skips the public download when v0.10.0 is installed" test ! -s "$FAKE_STATE/curl.calls"
check "the version skip calls no gh either" test ! -s "$FAKE_STATE/gh.calls"
publish_public mission-control-v0.11.0 bad
mkdir -p "$T/tmp-public"; : > "$MC_TRACE_LOG"
TMPDIR=$T/tmp-public "$HOOK" start </dev/null
check "a public binary that does not match SHA256SUMS.txt is not installed" \
  grep -q 'mission-control v0.11.0 from innoVetHealth/keel-releases not installed' "$MC_TRACE_LOG"
check "after a public mismatch start falls back to gh and installs its checked release" \
  cmp -s "$MC" "$FAKE_RELEASE/mission-control-linux-amd64"
check "the public path leaves no temp folder" test -z "$(ls -A "$T/tmp-public")"
publish_public mission-control-v0.12.0 good
rm -f "$MC"
FAKE_CURL_FAIL=1 "$HOOK" start </dev/null
check "when the public download fails start falls back to gh" cmp -s "$MC" "$FAKE_RELEASE/mission-control-linux-amd64"
rm -f "$MC"
MC_TRACE_PUBLIC_GIT=$T/no-such-repo.git "$HOOK" start </dev/null
check "when keel-releases cannot be read start falls back to gh" cmp -s "$MC" "$FAKE_RELEASE/mission-control-linux-amd64"
"$HOOK" start </dev/null
check "with a good public release again start moves to it" \
  cmp -s "$MC" "$FAKE_PUBLIC/mission-control-v0.12.0/mission-control-linux-amd64"
sort -u "$FAKE_STATE/projects" -o "$FAKE_STATE/projects"

# --- start finds the clones from CLAUDE_PROJECT_DIR's parent when no folder was recorded ---
: > "$FAKE_STATE/projects"
MC_TRACE_ETC=$T/etc-empty CLAUDE_PROJECT_DIR=$T/checkouts/keel "$HOOK" start </dev/null
check "start finds the clones beside CLAUDE_PROJECT_DIR" \
  test "$(sort "$FAKE_STATE/projects" | tr '\n' '|')" = "$T/checkouts/keel|$T/checkouts/mission-control|"
sort -u "$FAKE_STATE/projects" -o "$FAKE_STATE/projects"

# --- carry pushes, replays onto a moved origin, and retries a rejected push ---
FAKE_BATCH=a.json "$HOOK" carry </dev/null
check "carry exits 0 after pushing" test $? -eq 0
check "carry pushes keel's batch to origin" test "$(origin_batches innoVetHealth/keel)" = "a.json "
check "carry pushes mission-control's batch to origin" test "$(origin_batches innoVetHealth/mission-control)" = "a.json "
check "carry pushes nothing for the non-innoVetHealth surveyor" test -z "$(origin_batches someone-else/surveyor)"
check "carry pushes nothing for ivss" test -z "$(origin_batches innoVetHealth/ivss)"
check "carry records the pushed tip as origin's, so the next carry pushes nothing" \
  test "$(git -C "$T/checkouts/keel" rev-parse "refs/remotes/origin/$BR")" = "$(git -C "$T/checkouts/keel" rev-parse "refs/heads/$BR")"

other=$T/other-keel
git clone -q "$T/origins/innoVetHealth/keel.git" "$other" 2>/dev/null
git -C "$other" fetch -q origin "$BR" && git -C "$other" update-ref "refs/heads/$BR" FETCH_HEAD
add-batch "$other" b.json && git -C "$other" push -q origin "$BR"
add-batch "$T/checkouts/keel" c.json   # a local batch whose push never happened
FAKE_BATCH=d.json "$HOOK" carry </dev/null
check "carry replays local batches onto origin's tip so origin keeps both" \
  test "$(origin_batches innoVetHealth/keel)" = "a.json b.json c.json d.json "

FAKE_BATCH=e.json FAKE_RACE_CLONE=$other "$HOOK" carry </dev/null
check "carry fetches, replays and pushes again when another clone pushed first" \
  test "$(origin_batches innoVetHealth/keel)" = "a.json b.json c.json d.json e.json race.json "
check "carry's retry leaves mission-control's branch whole" \
  test "$(origin_batches innoVetHealth/mission-control)" = "a.json d.json e.json "
check "the hook logs to MC_TRACE_LOG" grep -q 'pushed' "$MC_TRACE_LOG"

[ "$fails" -eq 0 ] || { echo "trace_test.sh: $fails failed; the hook's log:"; cat "$MC_TRACE_LOG" 2>/dev/null; exit 1; }
echo "trace_test.sh: all passed"
