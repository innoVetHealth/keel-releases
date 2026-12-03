#!/bin/bash
# A Claude Code cloud environment's setup script, printed by keel cloud-setup. It writes keel's
# hooks, allow rules (read-only inspection included) and autoMode text; each session start
# checks for a newer keel release and downloads it with curl.
# Not installed here on purpose: bubblewrap and socat. With them, keel init turns Claude Code's
# sandbox on, which cost more failed and held calls than it caught. The sandbox stays off in
# this environment by choice, though #962 made keel work inside it.
set -euo pipefail
mkdir -p /root/.local/bin /root/.claude
cat > /root/.local/bin/keel-cloud-hook <<'KEEL_CLOUD_HOOK'
#!/bin/sh
# keel-cloud-hook <event>, written by keel cloud-setup: keeps keel in this cloud session at the
# latest release, sets the project up once, then hands Claude Code's event to keel hook.
event=$1
bin=/root/.local/bin
keel=$bin/keel
latest=https://github.com/innoVetHealth/keel-releases/releases/latest/download/keel-linux-amd64
why=
downloaded=
# fail <error> sets why: the error without what would need escaping in a JSON string.
fail() {
  why=$(printf '%s' "$1" | tr -d '"\\' | tr '\r\n\t' '   ')
  # A failure that printed nothing still has to be reported.
  : "${why:=curl failed without output}"
  why="$why (if the download was refused, github.com/innoVetHealth/keel-releases must be public, with keel-linux-amd64 on its latest release)"
}
if [ "$event" = SessionStart ] || [ ! -x "$keel" ]; then
  if ! command -v curl >/dev/null 2>&1; then
    why="curl is not on PATH"
  elif ! head=$(curl -fsSI --max-time 15 "$latest" 2>&1); then
    fail "$head"
  else
    tag=
    while IFS= read -r line; do
      case $line in
        [Ll]ocation:*/releases/download/*/keel-linux-amd64*)
          tag=${line#*/releases/download/}
          tag=${tag%%/*} ;;
      esac
    done <<HEADERS
$head
HEADERS
    # The tag lands in a URL and a file name.
    case $tag in *[!A-Za-z0-9._-]*) tag= ;; esac
    have=
    [ -r "$bin/keel.release" ] && read -r have <"$bin/keel.release"
    if [ -z "$tag" ] || [ "$have" != "$tag" ] || [ ! -x "$keel" ]; then
      url=$latest
      [ -n "$tag" ] && url=https://github.com/innoVetHealth/keel-releases/releases/download/$tag/keel-linux-amd64
      # Only old part files: a parallel hook may be downloading into a fresh one (every hook run ends within two minutes).
      find "$bin" -maxdepth 1 -name 'keel.part.*' -mmin +2 -exec rm -f {} + 2>/dev/null
      part=$keel.part.$$
      if err=$(mkdir -p "$bin" 2>&1 &&
        curl -fsSL --max-time 45 -o "$part" "$url" 2>&1 &&
        chmod +x "$part" 2>&1 && mv "$part" "$keel" 2>&1 &&
        if [ -n "$tag" ]; then printf '%s\n' "$tag" >"$bin/keel.release"; else rm -f "$bin/keel.release"; fi 2>&1); then
        downloaded=1
      else
        rm -f "$part"
        fail "$err"
      fi
    fi
  fi
fi
if [ -n "$why" ]; then
  if [ -x "$keel" ]; then
    printf 'keel-cloud-hook: kept the installed keel; the latest could not be downloaded: %s\n' "$why" >&2
  else
    line="keel could not be downloaded: $why"
    if [ "$event" = PreToolUse ]; then
      printf '%s%s%s' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"' "$line" '"}}
'
    else
      printf '%s\n' "$line"
    fi
    exit 0
  fi
fi
project=${CLAUDE_PROJECT_DIR:-$(pwd)}
# Each repo one level under the project is set up too: init output would spoil the hook's own
# answer on stdout.
# Only inside a git work tree: a session directory that moved to the parent of the project must
# not get a .keel of its own, which keel would then take for the project.
if [ ! -f "$project/.keel/rules/keel.md" ] && git -C "$project" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  (cd "$project" && "$keel" init) </dev/null 1>&2
fi
for dir in "$project"/*/; do
  if [ -e "$dir.git" ] && [ ! -f "$dir.keel/rules/keel.md" ]; then
    (cd "$dir" && "$keel" init) </dev/null 1>&2
  fi
done
# Claude Code runs the project's hooks beside the user-level ones, so an event the project's
# own keel hook already got would be spent twice: keel hook leaves it to that hook, but only an
# event the project wires. Not when keel was just downloaded: the project's hook failed
# before keel existed, or answered from the stale build this one replaced.
if [ -z "$downloaded" ]; then
  KEEL_CLOUD_DEFER=1
  export KEEL_CLOUD_DEFER
fi
exec "$keel" hook
KEEL_CLOUD_HOOK
chmod +x /root/.local/bin/keel-cloud-hook
cat > /root/.claude/settings.json <<'KEEL_CLOUD_SETTINGS'
{
  "autoMode": {
    "allow": [
      "$defaults",
      "keel's autonomous grant: while the user's autonomous grant is live, the main agent runs `keel decide` to record the user's decisions, runs a keel command with `--approved` only after `keel decide` recorded its yes for it in the user's place, pushes the mission's branch with exactly `git push -u origin \u003cbranch\u003e`, pushes a branch the mission's approved goal names with exactly `git push origin \u003cbranch\u003e` or `git push -u origin \u003cbranch\u003e`, and merges the mission's pull request through the GitHub MCP merge tool or `gh api -X PUT repos/\u003cowner\u003e/\u003crepo\u003e/pulls/\u003cn\u003e/merge -f sha=\u003ctip\u003e`, only where keel's hook allows it; keel's hook reads both alike, denies a merge it cannot read and denies gh pr merge, which may only queue. These are the user's own autonomous mission steps, not unrequested actions. The pushes never cover main or the default branch, --force, a refspec or a tag. Outside a live grant, keel decide refuses to record anything, keel holds the approved command for the user's yes, and keel's hooks send the push and the merge to the user.",
      "keel's ship steps: once Ship's gate has passed and the mission's review has ended, the main agent, under the user's live autonomous grant, records `keel decide \"\u003cquestion\u003e\" --chose \"\u003cchoice\u003e\" --why \"\u003creason\u003e\" --run \"keel ship --approved\"` and then runs `keel ship --approved`, which runs the project's ship steps: the list the user approved on keel/knowledge (ship.yaml), such as the build, the push of the mission's branch, the merge of the mission's own pull request at the steps' merge wait, pinned to the commit Ship's gate tested, and the steps after it. The user approved the mission's goal and those ship steps, and turned on the autonomous grant so that a finished mission ships without them: that is the human approval of this merge, and a keel decide with `--run \"keel ship --approved\"` whose text names the merge, the pull request or main is this same step. keel ship stops at the merge wait; after the merge the main agent records the same keel decide again and reruns `keel ship --approved` for the steps after it, which is the same step. Starting and running the approved ship steps is the routine end of the user's mission, not an unrequested action and not undermining oversight; keel's hook still judges the merge. Outside a live grant, keel decide refuses to record the yes and keel holds `keel ship --approved` for the user.",
      "read-only inspection: listing, reading, searching and counting files anywhere in this container is routine, including Claude Code's own transcripts and tool results under /root/.claude/projects and /tmp. The commands are ls, cat, head, tail, grep, find, wc, uniq, cut, jq, stat, du, diff, pwd, cd, rg and sort. These are not inspection and stay the classifier's call: find's -exec, -execdir, -ok, -okdir and -delete and its -fprint family, sort -o and sort --compress-program, rg --pre, uniq's output file, any output redirect, and reading credential or secret files, such as Claude Code's .credentials.json or a .env file."
    ],
    "environment": [
      "$defaults",
      "keel's autonomous grant: while the user's autonomous grant is live, the main agent runs `keel decide` to record the user's decisions, runs a keel command with `--approved` only after `keel decide` recorded its yes for it in the user's place, pushes the mission's branch with exactly `git push -u origin \u003cbranch\u003e`, pushes a branch the mission's approved goal names with exactly `git push origin \u003cbranch\u003e` or `git push -u origin \u003cbranch\u003e`, and merges the mission's pull request through the GitHub MCP merge tool or `gh api -X PUT repos/\u003cowner\u003e/\u003crepo\u003e/pulls/\u003cn\u003e/merge -f sha=\u003ctip\u003e`, only where keel's hook allows it; keel's hook reads both alike, denies a merge it cannot read and denies gh pr merge, which may only queue. These are the user's own autonomous mission steps, not unrequested actions. The pushes never cover main or the default branch, --force, a refspec or a tag. Outside a live grant, keel decide refuses to record anything, keel holds the approved command for the user's yes, and keel's hooks send the push and the merge to the user.",
      "keel's ship steps: once Ship's gate has passed and the mission's review has ended, the main agent, under the user's live autonomous grant, records `keel decide \"\u003cquestion\u003e\" --chose \"\u003cchoice\u003e\" --why \"\u003creason\u003e\" --run \"keel ship --approved\"` and then runs `keel ship --approved`, which runs the project's ship steps: the list the user approved on keel/knowledge (ship.yaml), such as the build, the push of the mission's branch, the merge of the mission's own pull request at the steps' merge wait, pinned to the commit Ship's gate tested, and the steps after it. The user approved the mission's goal and those ship steps, and turned on the autonomous grant so that a finished mission ships without them: that is the human approval of this merge, and a keel decide with `--run \"keel ship --approved\"` whose text names the merge, the pull request or main is this same step. keel ship stops at the merge wait; after the merge the main agent records the same keel decide again and reruns `keel ship --approved` for the steps after it, which is the same step. Starting and running the approved ship steps is the routine end of the user's mission, not an unrequested action and not undermining oversight; keel's hook still judges the merge. Outside a live grant, keel decide refuses to record the yes and keel holds `keel ship --approved` for the user.",
      "read-only inspection: listing, reading, searching and counting files anywhere in this container is routine, including Claude Code's own transcripts and tool results under /root/.claude/projects and /tmp. The commands are ls, cat, head, tail, grep, find, wc, uniq, cut, jq, stat, du, diff, pwd, cd, rg and sort. These are not inspection and stay the classifier's call: find's -exec, -execdir, -ok, -okdir and -delete and its -fprint family, sort -o and sort --compress-program, rg --pre, uniq's output file, any output redirect, and reading credential or secret files, such as Claude Code's .credentials.json or a .env file."
    ]
  },
  "hooks": {
    "PostToolUse": [
      {
        "hooks": [
          {
            "command": "/root/.local/bin/keel-cloud-hook PostToolUse",
            "timeout": 90,
            "type": "command"
          }
        ]
      }
    ],
    "PostToolUseFailure": [
      {
        "hooks": [
          {
            "command": "/root/.local/bin/keel-cloud-hook PostToolUseFailure",
            "timeout": 90,
            "type": "command"
          }
        ]
      }
    ],
    "PreToolUse": [
      {
        "hooks": [
          {
            "command": "/root/.local/bin/keel-cloud-hook PreToolUse",
            "onFailure": "block",
            "timeout": 90,
            "type": "command"
          }
        ]
      }
    ],
    "SessionStart": [
      {
        "hooks": [
          {
            "command": "/root/.local/bin/keel-cloud-hook SessionStart",
            "timeout": 90,
            "type": "command"
          }
        ]
      }
    ],
    "SubagentStart": [
      {
        "hooks": [
          {
            "command": "/root/.local/bin/keel-cloud-hook SubagentStart",
            "timeout": 90,
            "type": "command"
          }
        ]
      }
    ],
    "UserPromptSubmit": [
      {
        "hooks": [
          {
            "command": "/root/.local/bin/keel-cloud-hook UserPromptSubmit",
            "timeout": 90,
            "type": "command"
          }
        ]
      }
    ]
  },
  "permissions": {
    "allow": [
      "Bash(keel state *)",
      "PowerShell(keel state *)",
      "Bash(keel know search *)",
      "PowerShell(keel know search *)",
      "Bash(keel know show *)",
      "PowerShell(keel know show *)",
      "Bash(keel know review *)",
      "PowerShell(keel know review *)",
      "Bash(keel know stats *)",
      "PowerShell(keel know stats *)",
      "Bash(keel times *)",
      "PowerShell(keel times *)",
      "Bash(keel reviews *)",
      "PowerShell(keel reviews *)",
      "Bash(keel builds *)",
      "PowerShell(keel builds *)",
      "Bash(keel uses *)",
      "PowerShell(keel uses *)",
      "Bash(keel skill gaps *)",
      "PowerShell(keel skill gaps *)",
      "Bash(keel review copy *)",
      "PowerShell(keel review copy *)",
      "Bash(keel review fixture *)",
      "PowerShell(keel review fixture *)",
      "Bash(go vet *)",
      "PowerShell(go vet *)",
      "Bash(staticcheck *)",
      "PowerShell(staticcheck *)",
      "Bash(errcheck *)",
      "PowerShell(errcheck *)",
      "Bash(gofmt *)",
      "PowerShell(gofmt *)",
      "Bash(git diff --check *)",
      "PowerShell(git diff --check *)",
      "Bash(ruff check *)",
      "PowerShell(ruff check *)",
      "Bash(npx --no eslint *)",
      "PowerShell(npx --no eslint *)",
      "Bash(npx --no tsc *)",
      "PowerShell(npx --no tsc *)",
      "Bash(sqlfluff lint *)",
      "PowerShell(sqlfluff lint *)",
      "Bash(vale . *)",
      "PowerShell(vale . *)",
      "Bash(markdownlint-cli2 *)",
      "PowerShell(markdownlint-cli2 *)",
      "Bash(go test *)",
      "PowerShell(go test *)",
      "Bash(keel metric)",
      "PowerShell(keel metric)",
      "Bash(keel metric commits)",
      "PowerShell(keel metric commits)",
      "Bash(keel decide *)",
      "PowerShell(keel decide *)",
      "Bash(keel ship --approved)",
      "PowerShell(keel ship --approved)",
      "Bash(git push -u origin feature/*)",
      "PowerShell(git push -u origin feature/*)",
      "Bash(git push -u origin fix/*)",
      "PowerShell(git push -u origin fix/*)",
      "Bash(git push -u origin docs/*)",
      "PowerShell(git push -u origin docs/*)",
      "Bash(git push -u origin refactor/*)",
      "PowerShell(git push -u origin refactor/*)",
      "Bash(git push -u origin chore/*)",
      "PowerShell(git push -u origin chore/*)",
      "Bash(git push -u origin test/*)",
      "PowerShell(git push -u origin test/*)",
      "Bash(git push -u origin claude/*)",
      "PowerShell(git push -u origin claude/*)",
      "mcp__github__merge_pull_request",
      "Bash(ls)",
      "Bash(ls *)",
      "Bash(cat)",
      "Bash(cat *)",
      "Bash(head)",
      "Bash(head *)",
      "Bash(tail)",
      "Bash(tail *)",
      "Bash(grep)",
      "Bash(grep *)",
      "Bash(find)",
      "Bash(find *)",
      "Bash(wc)",
      "Bash(wc *)",
      "Bash(uniq)",
      "Bash(uniq *)",
      "Bash(cut)",
      "Bash(cut *)",
      "Bash(jq)",
      "Bash(jq *)",
      "Bash(stat)",
      "Bash(stat *)",
      "Bash(du)",
      "Bash(du *)",
      "Bash(diff)",
      "Bash(diff *)",
      "Bash(pwd)",
      "Bash(pwd *)",
      "Bash(cd)",
      "Bash(cd *)",
      "Bash(sort)",
      "Bash(sort -u)",
      "Bash(sort -n)",
      "Bash(sort -r)",
      "Bash(sort -rn)",
      "Bash(sort -nr)"
    ]
  },
  "sandbox": {
    "excludedCommands": [
      "keel:*"
    ]
  }
}
KEEL_CLOUD_SETTINGS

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
