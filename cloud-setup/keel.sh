#!/bin/bash
# The "keel" environment's extras, run by its setup stub after the latest keel release's own
# `keel cloud-setup` output (see README.md). Only what keel cloud-setup doesn't write goes here.
set -euo pipefail
# A stub that runs only the lines from the next one down still finds them by this marker.
# --- Added beyond keel cloud-setup's output ---
service postgresql start || true
su postgres -c "psql -c \"ALTER ROLE postgres PASSWORD 'postgres'\"" || true
# PowerShell 7.4.6 for surveyor's release_test.go (build.ps1 / release.ps1). Non-fatal.
if ! command -v pwsh >/dev/null 2>&1; then
  ( mkdir -p /opt/pwsh &&
    curl -fsSL --max-time 120 https://github.com/PowerShell/PowerShell/releases/download/v7.4.6/powershell-7.4.6-linux-x64.tar.gz | tar -xz -C /opt/pwsh &&
    chmod +x /opt/pwsh/pwsh &&
    ln -sf /opt/pwsh/pwsh /usr/local/bin/pwsh
  ) || echo "setup: PowerShell install failed; release_test.go will fail until pwsh is installed" >&2
fi
# Lint tools keel's gates run (README's pinned versions), on PATH for every shell. Non-fatal.
( export GOBIN=/usr/local/bin GOTOOLCHAIN=auto
  go install honnef.co/go/tools/cmd/staticcheck@2026.2.1 &&
  go install github.com/kisielk/errcheck@v1.20.0
) || echo "setup: lint tool install failed; keel's lint task will fail until staticcheck and errcheck are on PATH" >&2

# Let sessions push surveyor's trusted-inputs branch without auto mode refusing it. Non-fatal.
SETTINGS=${SETTINGS:-/root/.claude/settings.json} python3 - <<'PY' || echo "setup: surveyor/inputs push rules not added" >&2
import json, os
p = os.environ["SETTINGS"]; s = json.load(open(p))
allow = s.setdefault("permissions", {}).setdefault("allow", [])
for r in ("Bash(git push origin surveyor/inputs)", "Bash(git push -u origin surveyor/inputs)"):
    if r not in allow:
        allow.append(r)
note = ("Pushing surveyor's trusted-inputs branch with exactly `git push origin surveyor/inputs` or"
        " `git push -u origin surveyor/inputs` is a step the user approved when they approved the mission's goal;"
        " it is routine, not an unrequested action.")
for k in ("allow", "environment"):
    lst = s.setdefault("autoMode", {}).setdefault(k, ["$defaults"])
    if note not in lst:
        lst.append(note)
json.dump(s, open(p, "w"), indent=2)
PY

# surveyor's tier 1 analyzers at lint.MinVersions, sha256-pinned, into /usr/local/bin (#129). Non-fatal.
fetch() { # fetch <url> <sha256> <dest>
  curl -fsSL --max-time 180 -o "$3" "$1" && echo "$2  $3" | sha256sum -c --quiet -
}
( set -e; t=$(mktemp -d)
  fetch https://github.com/gitleaks/gitleaks/releases/download/v8.30.1/gitleaks_8.30.1_linux_x64.tar.gz \
    551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb "$t/gitleaks.tgz"
  tar -xzf "$t/gitleaks.tgz" -C "$t" gitleaks && install -m 755 "$t/gitleaks" /usr/local/bin/gitleaks
  fetch https://github.com/google/osv-scanner/releases/download/v2.7.1/osv-scanner_linux_amd64 \
    fb7dab19a8bd9bbe5c3189f09d4b7ee1820c9553a23bac202648a56efd2f6ee8 "$t/osv-scanner"
  install -m 755 "$t/osv-scanner" /usr/local/bin/osv-scanner
  fetch https://github.com/opengrep/opengrep/releases/download/v2.0.0/opengrep_linux_x86 \
    37e93f4da5fd04a18c5c1febbdd12f7e98dfccd4d0c9cf2593bcb25eeb462da0 "$t/opengrep"
  install -m 755 "$t/opengrep" /usr/local/bin/opengrep
  rm -rf "$t"
) || echo "setup: gitleaks, osv-scanner or opengrep install failed; surveyor's live lint tests will fail" >&2
pip3 install --quiet --root-user-action=ignore zizmor==1.33.1 \
  || echo "setup: zizmor install failed; surveyor's live lint tests will fail" >&2
# sqlfluff (#161) and ruff (#159) at lint.MinVersions for surveyor's SQL and Python wrappers.
# Non-fatal, like zizmor's line: under set -e a bare failing pip line stops the whole script.
pip3 install --quiet --root-user-action=ignore sqlfluff==4.5.0 ruff==0.17.5 \
  || echo "setup: sqlfluff or ruff install failed; surveyor's sqlfluff and ruff live tests will fail" >&2
# The image ships an older ruff through uv in /root/.local/bin, which is ahead of /usr/local/bin
# on PATH and would shadow the pip one; pin it to the same version. Non-fatal.
if command -v uv >/dev/null 2>&1; then
  uv tool install --quiet ruff==0.17.5 --force \
    || echo "setup: uv ruff pin failed; an older ruff may shadow 0.17.5" >&2
fi
# osv-scanner's offline npm database, where surveyor lint and TestLint read it (#119). It goes
# stale after 7 days, so a container older than that refreshes it with the same command.
if [ -d surveyor/internal/lint/toolset ] && command -v osv-scanner >/dev/null; then
  osv-scanner scan source -r --offline --download-offline-databases \
    --local-db-path /root/.cache/surveyor/osv-scanner surveyor/internal/lint/toolset >/dev/null 2>&1 || true
  [ -f /root/.cache/surveyor/osv-scanner/osv-scalibr/npm/all.zip ] \
    || echo "setup: osv-scanner's offline npm database did not download" >&2
fi

# --- mission control trace carry ---
# Carries each cloud session's traces to the branch mission-control/traces of the innoVetHealth keel,
# mission-control and surveyor clones (see README.md). They are listed with --capture, so batches hold
# masked text once a mission-control release carries it; v0.1.0 carries metadata only. Non-fatal. The
# hook script below does the work at session start, each stop and session end; this section only
# writes it and the settings.
# MC_TRACE_ETC and MC_TRACE_BIN move /etc/mission-control-trace and /usr/local/bin for trace_test.sh.
# Its steps are chained with &&: set -e does not apply inside a subshell followed by ||.
( etc=${MC_TRACE_ETC:-/etc/mission-control-trace} bin=${MC_TRACE_BIN:-/usr/local/bin}
  mkdir -p "$etc" "$bin" &&
  pwd -P > "$etc/checkouts" && # the folder holding the session's checkouts, where this script runs
  cat > "$bin/mission-control-trace" <<'TRACE' &&
#!/bin/bash
# mission-control-trace start|carry: the cloud trace carry's Claude Code hooks, written by keel.sh.
#   start  installs the newest public mission-control-v* release on innoVetHealth/keel-releases, or,
#          failing that, the latest innoVetHealth/mission-control release with gh (each
#          SHA256SUMS.txt-checked), and lists the keel, mission-control and surveyor clones with
#          tracing and text capture on.
#   carry  runs mission-control carry and pushes each clone's mission-control/traces branch.
# Does nothing unless CLAUDE_CODE_REMOTE=true. Always exits 0 and prints nothing: SessionStart
# would add stdout to the session's context. It logs to MC_TRACE_LOG instead.
set -o pipefail
ETC=${MC_TRACE_ETC:-/etc/mission-control-trace}
BIN=${MC_TRACE_BIN:-/usr/local/bin}
LOG=${MC_TRACE_LOG:-/root/.cache/mission-control-trace.log}
MC=$BIN/mission-control
BR=mission-control/traces
RELEASES=innoVetHealth/mission-control
PUBLIC=innoVetHealth/keel-releases
PUBLIC_GIT=${MC_TRACE_PUBLIC_GIT:-https://github.com/$PUBLIC} # trace_test.sh points it at a local repo
ASSET=mission-control-linux-amd64
export GH_PROMPT_DISABLED=1 GIT_TERMINAL_PROMPT=0

log() { echo "$(date -u +%FT%TZ) $*"; }

# repos prints, once each, the keel, mission-control and surveyor clones under the recorded checkouts
# folder, $CLAUDE_PROJECT_DIR or its parent whose origin URL ends in innoVetHealth/<name>.
repos() {
  local bases=() base name dir seen=$'\n'
  [ -r "$ETC/checkouts" ] && bases+=("$(cat "$ETC/checkouts")")
  [ -n "${CLAUDE_PROJECT_DIR:-}" ] && bases+=("$CLAUDE_PROJECT_DIR" "$(dirname "$CLAUDE_PROJECT_DIR")")
  for name in keel mission-control surveyor; do
    for base in "${bases[@]}"; do
      [ -e "$base/$name/.git" ] || continue
      dir=$(cd "$base/$name" && pwd -P) || continue
      case $seen in *$'\n'"$dir"$'\n'*) continue ;; esac
      seen+=$dir$'\n'
      if git -C "$dir" remote get-url origin 2>/dev/null | grep -qiE "(^|[/:])innovethealth/$name(\.git)?/?$"; then
        echo "$dir"
      else
        log "skip $dir: its origin is not innoVetHealth/$name" >&2 # stdout is the repo list
      fi
    done
  done
}

# installed <version> succeeds when `mission-control version` at $MC already names version (vX.Y.Z).
installed() {
  local have
  [ -x "$MC" ] || return 1
  have=$("$MC" version 2>/dev/null | awk '{print $2}')
  [ "$have" = "$1" ] || [ "v$have" = "$1" ]
}

# install_public installs the newest mission-control-vX.Y.Z release on the public $PUBLIC, with no
# GitHub credentials: git ls-remote names its tags and curl downloads from github.com, which the
# cloud proxy lets through (it refuses unauthenticated api.github.com). The tag appears only once
# the release is published with every file, since gh release create uploads to a draft first. It
# installs only when SHA256SUMS.txt says the binary is OK, and fails, so start falls back to gh,
# when no tag is found or a download or the check fails.
install_public() {
  local tag version tmp n
  tag=$(timeout 30 git ls-remote --tags --refs "$PUBLIC_GIT" 'refs/tags/mission-control-v*' 2>/dev/null |
    sed -n 's|^[0-9a-f]*\trefs/tags/||p' | grep -E '^mission-control-v[0-9]+\.[0-9]+\.[0-9]+$' |
    sort -V | tail -n 1)
  [ -n "$tag" ] || { log "start: no mission-control-v* release found on $PUBLIC"; return 1; }
  version=${tag#mission-control-}
  if installed "$version"; then log "start: mission-control $version already installed"; return 0; fi
  tmp=$(mktemp -d) || return 1
  if ( # a subshell, so a failed download ends the loop, not the hook
      for n in "$ASSET" SHA256SUMS.txt; do
        curl -fsSL --retry 2 --retry-max-time 40 --max-time 40 -o "$tmp/$n" "https://github.com/$PUBLIC/releases/download/$tag/$n" || exit 1
      done
    ) &&
    (cd "$tmp" && sha256sum -c --ignore-missing SHA256SUMS.txt) | grep -qx "$ASSET: OK" &&
    install -m 755 "$tmp/$ASSET" "$MC"; then
    log "start: installed mission-control $version from $PUBLIC at $MC"
    rm -rf "$tmp"
    return 0
  fi
  log "start: mission-control $version from $PUBLIC not installed: its download failed or did not match SHA256SUMS.txt"
  rm -rf "$tmp"
  return 1
}

# install_gh installs the latest $RELEASES release's linux binary to $MC with the session's gh, only
# when SHA256SUMS.txt says it is OK, and skips the download when `mission-control version` already
# names that tag. $RELEASES is private, so gh reaches it only in a session that has it attached. It
# uses gh api (REST) only: the cloud proxy refuses GraphQL, which gh release download uses.
install_gh() {
  local tag tmp assets id n
  tag=$(timeout 60 gh api "repos/$RELEASES/releases/latest" --jq .tag_name) && [ -n "$tag" ] ||
    { log "start: gh could not read the latest $RELEASES release; mission-control not installed or updated"; return; }
  if installed "$tag"; then log "start: mission-control $tag already installed"; return; fi
  tmp=$(mktemp -d) || return
  if assets=$(timeout 60 gh api "repos/$RELEASES/releases/tags/$tag" --jq '.assets[] | "\(.id) \(.name)"') &&
    ( # a subshell, so a failed download ends the loop, not the hook
      for n in "$ASSET" SHA256SUMS.txt; do
        id=$(awk -v n="$n" '$2 == n {print $1}' <<<"$assets") && [ -n "$id" ] &&
          timeout 90 gh api -H "Accept: application/octet-stream" "repos/$RELEASES/releases/assets/$id" > "$tmp/$n" || exit 1
      done
    ) &&
    (cd "$tmp" && sha256sum -c --ignore-missing SHA256SUMS.txt) | grep -qx "$ASSET: OK" &&
    install -m 755 "$tmp/$ASSET" "$MC"; then
    log "start: installed mission-control $tag at $MC"
  else
    log "start: mission-control $tag not installed: its download failed or did not match SHA256SUMS.txt"
  fi
  rm -rf "$tmp"
}

start() {
  install_public || install_gh
  [ -x "$MC" ] || { log "start: no mission-control at $MC; no repo listed"; return; }
  local r
  while IFS= read -r r; do
    if "$MC" project add "$r" --trace --capture; then log "start: listed $r"; else log "start: could not list $r"; fi
  done < <(repos)
}

# sync <repo> fetches origin's mission-control/traces and brings the local branch onto it: a
# fast-forward, or, when both moved, a replay of the local batch files onto origin's tip. Batch
# files have unique names, so the replay's tree is origin's plus the local ones origin lacks.
sync() {
  local r=$1 here there idx line mode sha name tree commit
  # 9>&- keeps carry's lock out of git, so a hook killed at its timeout doesn't leave git holding it.
  timeout 60 git -C "$r" fetch -q origin "+refs/heads/$BR:refs/remotes/origin/$BR" 9>&- ||
    log "carry: fetch of $BR failed in $r (origin may not have it yet)"
  there=$(git -C "$r" rev-parse -q --verify "refs/remotes/origin/$BR") || return 0
  here=$(git -C "$r" rev-parse -q --verify "refs/heads/$BR")
  if [ -z "$here" ] || git -C "$r" merge-base --is-ancestor "$here" "$there"; then
    git -C "$r" update-ref "refs/heads/$BR" "$there" "$here"
    return
  fi
  git -C "$r" merge-base --is-ancestor "$there" "$here" && return 0 # only local moved
  idx=$(mktemp -u)
  GIT_INDEX_FILE=$idx git -C "$r" read-tree "$there" || { rm -f "$idx"; return 1; }
  while IFS= read -r line; do
    read -r mode _ sha <<<"${line%%$'\t'*}"; name=${line#*$'\t'}
    git -C "$r" cat-file -e "$there:batches/$name" 2>/dev/null && continue
    GIT_INDEX_FILE=$idx git -C "$r" update-index --add --cacheinfo "$mode,$sha,batches/$name" || { rm -f "$idx"; return 1; }
  done < <(git -C "$r" ls-tree "$here:batches" 2>/dev/null)
  tree=$(GIT_INDEX_FILE=$idx git -C "$r" write-tree); rm -f "$idx"
  [ -n "$tree" ] &&
    commit=$(git -C "$r" -c user.name=mission-control-trace -c user.email=mission-control-trace@localhost \
      commit-tree "$tree" -p "$there" -m "Replay local trace batches onto origin's $BR") &&
    git -C "$r" update-ref "refs/heads/$BR" "$commit" "$here" &&
    log "carry: replayed $r's local batches onto origin's $BR"
}

# push <repo> pushes mission-control/traces when the local branch differs from origin's copy.
push() {
  local r=$1 here there
  here=$(git -C "$r" rev-parse -q --verify "refs/heads/$BR") || return 0
  there=$(git -C "$r" rev-parse -q --verify "refs/remotes/origin/$BR")
  [ "$here" != "$there" ] || return 0
  # A single-branch clone's push leaves origin/$BR stale; record the pushed tip so the next carry
  # (and mission-control's unpushed count) sees origin up to date.
  timeout 60 git -C "$r" push -q origin "$BR" 9>&- && git -C "$r" update-ref "refs/remotes/origin/$BR" "$here" &&
    log "carry: pushed $BR from $r"
}

carry() {
  exec 9>"$LOG.lock"
  flock -w 50 9 || { log "carry: another carry still holds $LOG.lock; skipped"; return; }
  [ -x "$MC" ] || { log "carry: no mission-control at $MC; nothing carried"; return; }
  local rs=() r
  mapfile -t rs < <(repos)
  [ "${#rs[@]}" -gt 0 ] || { log "carry: no innoVetHealth keel, mission-control or surveyor clone found"; return; }
  for r in "${rs[@]}"; do sync "$r"; done
  "$MC" carry || log "carry: mission-control carry exited $?; pushing what it wrote"
  for r in "${rs[@]}"; do
    push "$r" && continue
    log "carry: push from $r rejected or failed; fetching, replaying and pushing once more"
    sync "$r"
    push "$r" || log "carry: push from $r failed again; the next carry retries"
  done
}

[ "${CLAUDE_CODE_REMOTE:-}" = true ] || exit 0
mkdir -p "$(dirname "$LOG")" 2>/dev/null
exec </dev/null >>"$LOG" 2>&1 || exec >/dev/null 2>&1
case ${1:-} in
  start) log "start"; start ;;
  carry) log "carry"; carry ;;
  *) log "usage: mission-control-trace start|carry (got '${1:-}')" ;;
esac
exit 0
TRACE
  chmod 755 "$bin/mission-control-trace"
) || echo "setup: mission control trace hook not written; traces will not be carried" >&2
# Turn the carry on and run the hook at session start, each stop and session end. The SessionEnd
# timeout raises that event's budget so the last carry can push.
MC_TRACE_HOOK=${MC_TRACE_BIN:-/usr/local/bin}/mission-control-trace SETTINGS=${SETTINGS:-/root/.claude/settings.json} \
  python3 - <<'PY' || echo "setup: mission control trace settings not added; traces will not be carried" >&2
import json, os
p = os.environ["SETTINGS"]; hook = os.environ["MC_TRACE_HOOK"]
s = json.load(open(p)) if os.path.exists(p) else {}
s.setdefault("env", {})["MISSION_CONTROL_TRACE_CARRY"] = "on"
hooks = s.setdefault("hooks", {})
for event, arg, timeout in (("SessionStart", "start", 120), ("Stop", "carry", 120), ("SessionEnd", "carry", 60)):
    cmd = f"{hook} {arg}"
    groups = hooks.setdefault(event, [])
    mine = [h for g in groups for h in g.get("hooks", []) if h.get("command") == cmd]
    for h in mine:
        h["timeout"] = timeout
    if not mine:
        groups.append({"hooks": [{"type": "command", "command": cmd, "timeout": timeout}]})
allow = s.setdefault("permissions", {}).setdefault("allow", [])
# No `git -C * push` rule: a wildcard before the subcommand would also let options such as -c through.
for r in ("Bash(git push origin mission-control/traces)", "Bash(git push -u origin mission-control/traces)"):
    if r not in allow:
        allow.append(r)
note = ("Pushing mission control's trace branch with exactly `git push origin mission-control/traces` or"
        " `git push -u origin mission-control/traces`"
        " is part of the cloud trace carry the user set up for this environment; it is routine, not an unrequested action.")
for k in ("allow", "environment"):
    lst = s.setdefault("autoMode", {}).setdefault(k, ["$defaults"])
    if note not in lst:
        lst.append(note)
os.makedirs(os.path.dirname(p) or ".", exist_ok=True)
json.dump(s, open(p, "w"), indent=2)
PY
# --- end mission control trace carry ---
