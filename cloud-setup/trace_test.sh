#!/bin/bash
# Tests keel.sh's mission control trace carry section and the hook script it writes, with a fake curl,
# gh and mission-control release on PATH, a local stand-in for this repo's tags, bare origins and a temp settings file. Everything lives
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
export FAKE_STATE=$T/state FAKE_PUBLIC=$T/public-downloads
export MC_TRACE_PUBLIC_GIT=$T/public.git
export PATH=$T/fakes:$PATH
mkdir -p "$HOME" "$FAKE_STATE" "$FAKE_PUBLIC" "$T/fakes" "$T/checkouts" "$T/origins"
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
# gh: logs each call and fails; the hook must never call it.
cat > "$T/fakes/gh" <<'SH'
#!/bin/bash
echo "gh $*" >> "$FAKE_STATE/gh.calls"
exit 1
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
make_release() { # make_release <tag> good|bad <dir>: writes the release's binary and SHA256SUMS.txt in dir
  local FAKE_RELEASE=$3
  mkdir -p "$FAKE_RELEASE"
  cat > "$FAKE_RELEASE/mission-control-linux-amd64" <<SH
#!/bin/bash
echo "mission-control \$*" >> "\$FAKE_STATE/mc.calls"
case "\$1" in
  version) echo "mission-control $1 deadbeef" ;;
  project) echo "\$3" >> "\$FAKE_STATE/projects" ;;
  carry)
    [ -z "\${FAKE_CARRY_FAIL:-}" ] || exit 1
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

# --- with no public release start installs nothing and lists nothing ---
out=$("$HOOK" start </dev/null); s1=$?
check "with no public release start exits 0 and prints nothing" test "$s1:$out" = "0:"
check "with no public release start logs that none was found" \
  grep -q 'no mission-control release found on innoVetHealth/keel-releases' "$MC_TRACE_LOG"
check "with no public release nothing is installed" test ! -e "$MC"
FAKE_BATCH=x.json "$HOOK" carry </dev/null
check "with no binary carry exits 0 and pushes nothing" test "$?:$(origin_batches innoVetHealth/keel)" = "0:"

# --- start checks SHA256SUMS.txt before installing ---
publish_public mission-control-v0.1.9 good
publish_public mission-control-v0.1.10 good
publish_public mission-control-v99.0.0-rc1 none
publish_public mission-control-latest none
publish_public build-0123456789 none
mkdir -p "$T/tmp"; : > "$MC_TRACE_LOG"
FAKE_CURL_FAIL=1 TMPDIR=$T/tmp "$HOOK" start </dev/null; s1=$?
check "when a download fails start exits 0" test "$s1" = 0
check "when a download fails start logs that nothing was installed" grep -q 'v0.1.10 from innoVetHealth/keel-releases not installed' "$MC_TRACE_LOG"
check "when a download fails start leaves no temp folder" test -z "$(ls -A "$T/tmp")"
check "when a download fails nothing is installed" test ! -e "$MC"
MC_TRACE_PUBLIC_GIT=$T/no-such-repo.git "$HOOK" start </dev/null
check "when keel-releases cannot be read nothing is installed" test ! -e "$MC"

# --- start installs the newest public release, with no gh and never through releases/latest ---
: > "$FAKE_STATE/curl.calls"
out=$("$HOOK" start </dev/null); s1=$?
check "start exits 0 and prints nothing to the session" test "$s1:$out" = "0:"
check "start installs the newest mission-control-vX.Y.Z by version order, not v0.1.9 or a malformed tag" \
  cmp -s "$MC" "$FAKE_PUBLIC/mission-control-v0.1.10/mission-control-linux-amd64"
check "start downloads from keel-releases' release URL for that tag" \
  grep -q 'https://github.com/innoVetHealth/keel-releases/releases/download/mission-control-v0.1.10/mission-control-linux-amd64' "$FAKE_STATE/curl.calls"
check "start lists only the innoVetHealth keel and mission-control clones, with --trace --capture" \
  test "$(grep 'project add' "$FAKE_STATE/mc.calls" | sort | tr '\n' '|')" \
  = "mission-control project add $T/checkouts/keel --trace --capture|mission-control project add $T/checkouts/mission-control --trace --capture|"
: > "$FAKE_STATE/curl.calls"
"$HOOK" start </dev/null
check "start skips the download when v0.1.10 is installed" test ! -s "$FAKE_STATE/curl.calls"
publish_public mission-control-v0.1.11 bad
"$HOOK" start </dev/null
check "a newer binary that does not match SHA256SUMS.txt is not installed and the installed one stays" \
  cmp -s "$MC" "$FAKE_PUBLIC/mission-control-v0.1.10/mission-control-linux-amd64"
publish_public mission-control-v0.2.0 good
"$HOOK" start </dev/null
check "start downloads again when a newer good tag is out" \
  cmp -s "$MC" "$FAKE_PUBLIC/mission-control-v0.2.0/mission-control-linux-amd64"
# --- per-merge mission-control-main-<N>-<sha> releases win over v0.0 to v0.2, by N as a number; a later v* wins over them ---
publish_public mission-control-main-9-0123456789 good
publish_public mission-control-main-10-abcdef0123 good
publish_public mission-control-main-11-deadbeef0x none
publish_public mission-control-main-12 none
publish_public mission-control-main-99-a none
publish_public build-9999999999 none
"$HOOK" start </dev/null
check "start installs the per-merge release with the largest N (10 sorts above 9), not v0.2.0, a malformed main tag or one with a hex part under 7" \
  cmp -s "$MC" "$FAKE_PUBLIC/mission-control-main-10-abcdef0123/mission-control-linux-amd64"
: > "$FAKE_STATE/curl.calls"
"$HOOK" start </dev/null
check "start skips the download when main-10-abcdef0123 is installed" test ! -s "$FAKE_STATE/curl.calls"
publish_public mission-control-main-13-1111111111 bad
"$HOOK" start </dev/null
check "a newer per-merge binary that does not match SHA256SUMS.txt is not installed and main-10 stays" \
  cmp -s "$MC" "$FAKE_PUBLIC/mission-control-main-10-abcdef0123/mission-control-linux-amd64"
publish_public mission-control-v0.2.1 good
"$HOOK" start </dev/null
check "a v0.2.x release does not replace the newest per-merge release" \
  cmp -s "$MC" "$FAKE_PUBLIC/mission-control-main-10-abcdef0123/mission-control-linux-amd64"
publish_public mission-control-v0.3.0 good
"$HOOK" start </dev/null
check "v0.3.0 replaces the newest per-merge release" \
  cmp -s "$MC" "$FAKE_PUBLIC/mission-control-v0.3.0/mission-control-linux-amd64"
publish_public mission-control-v0.10.0 good
"$HOOK" start </dev/null
check "v0.10.0 replaces v0.3.0" \
  cmp -s "$MC" "$FAKE_PUBLIC/mission-control-v0.10.0/mission-control-linux-amd64"
check "the hook never calls gh" test ! -e "$FAKE_STATE/gh.calls"
check "no download names releases/latest, which is keel's build" \
  sh -c '! grep -q "releases/latest" "$1"' _ "$FAKE_STATE/curl.calls"
check "keel.sh's hook names no releases/latest and no gh" \
  sh -c '! sed -n "/^cat > .*mission-control-trace.*TRACE/,/^TRACE\$/p" "$1" | grep -qE "releases/latest|(^|[^a-z])gh "' _ "$here/keel.sh"
sort -u "$FAKE_STATE/projects" -o "$FAKE_STATE/projects"

# --- start finds the clones from CLAUDE_PROJECT_DIR's parent when no folder was recorded ---
: > "$FAKE_STATE/projects"
MC_TRACE_ETC=$T/etc-empty CLAUDE_PROJECT_DIR=$T/checkouts/keel "$HOOK" start </dev/null
check "start finds the clones beside CLAUDE_PROJECT_DIR" \
  test "$(sort "$FAKE_STATE/projects" | tr '\n' '|')" = "$T/checkouts/keel|$T/checkouts/mission-control|"
sort -u "$FAKE_STATE/projects" -o "$FAKE_STATE/projects"

# --- carry pushes, replays onto a moved origin, and retries a rejected push ---
out=$(FAKE_BATCH=a.json "$HOOK" carry </dev/null); s1=$?
check "carry exits 0 and prints nothing after pushing" test "$s1:$out" = "0:"
check "carry gives mission-control its own database, which no other command opens by default" \
  grep -qx "mission-control carry --db $HOME/.local/share/mission-control/mission-control-carry-hook.db" "$FAKE_STATE/mc.calls"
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
# --- a failed carry tells the user, and still pushes what is there ---
add-batch "$T/checkouts/keel" f.json
out=$(FAKE_CARRY_FAIL=1 "$HOOK" carry </dev/null); s1=$?
check "when mission-control carry fails the hook exits 0 and prints one systemMessage as JSON" \
  python3 -c 'import json,sys; m=json.loads(sys.argv[2]); sys.exit(not (sys.argv[1]=="0" and list(m)==["systemMessage"] and "Trace saving failed" in m["systemMessage"]))' "$s1" "$out"
check "when mission-control carry fails the log says so" grep -q 'mission-control carry exited 1' "$MC_TRACE_LOG"
check "when mission-control carry fails the hook still pushes local batches" \
  test "$(origin_batches innoVetHealth/keel)" = "a.json b.json c.json d.json e.json f.json race.json "
out=$(MC_TRACE_LOG=$T/log FAKE_BATCH=g.json "$HOOK" carry </dev/null 2>/dev/null); s1=$?
check "with a log it cannot write carry exits 0 and prints nothing" test "$s1:$out" = "0:"
check "the hook logs to MC_TRACE_LOG" grep -q 'pushed' "$MC_TRACE_LOG"

[ "$fails" -eq 0 ] || { echo "trace_test.sh: $fails failed; the hook's log:"; cat "$MC_TRACE_LOG" 2>/dev/null; exit 1; }
echo "trace_test.sh: all passed"
