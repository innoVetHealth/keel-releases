# Cloud environment setup scripts

This folder holds the setup scripts for the Claude Code cloud environments, so that a fix is a commit here rather than a paste into each environment's settings. `keel.sh` holds the "keel" environment's extras: what that environment needs beyond `keel cloud-setup`'s output, such as postgres, pwsh, the lint tools and surveyor's analyzers.

The environment's own setup script is a stub. It downloads the latest keel release, runs that release's `keel cloud-setup` output, so keel's hooks, allow rules and autoMode text always match the release, and then downloads `keel.sh` from this repo's `main` and runs it. Paste the stub once, under Setup script in the environment's settings:

```bash
#!/bin/bash
# keel.sh <commit>
# Runs the latest keel release's own `keel cloud-setup` output, then this repo's keel.sh extras.
# The sandbox stays off by choice: the apt-get lines installing bubblewrap and socat are dropped,
# and keel init leaves the sandbox off without them.
set -euo pipefail
t=$(mktemp -d)
curl -fsSL --retry 3 --max-time 120 -o "$t/keel" \
  https://github.com/innoVetHealth/keel-releases/releases/latest/download/keel-linux-amd64
chmod +x "$t/keel"
"$t/keel" cloud-setup | sed '/apt-get/d' > "$t/keel-setup.sh"
bash "$t/keel-setup.sh"
curl -fsSL --retry 3 --max-time 60 -o "$t/keel.sh" \
  https://raw.githubusercontent.com/innoVetHealth/keel-releases/main/cloud-setup/keel.sh
bash "$t/keel.sh"
rm -rf "$t"
```

The stub saves each file before running it, so a download cut off partway runs nothing. It runs in the folder that holds the session's repository checkouts, as the scripts expect. It can't hold `keel cloud-setup`'s output itself: an environment's setup script is capped at 100 lines of 200 characters, and that output is longer.

To change the extras:

1. Edit `keel.sh` here and push it to `main`.
2. Change the version line in the environment's stub (`# keel.sh <commit>`) to the new commit, in the environment's settings under Setup script. The cloud keeps spare containers already built from the stub, and a new session can claim one of those. Each spare ran the script as it was when the spare was built, so a change here reaches new sessions only after the stub's stored text changes.
3. Start a new session. GitHub can take a few minutes to serve the new version.

A new keel release needs no change here: the stub runs its `keel cloud-setup` at each container build. To make sessions pick up a release sooner than spare containers allow, change the stub's stored text, as in step 2.

Rules for the scripts:

- This repo is public, so a script holds no keys, tokens or passwords other than local test defaults. Keys go in the environment's network secrets.
- Whoever can push to `main` here decides what runs as root in every new cloud session. Keep that list short.
- `keel.sh` holds only what `keel cloud-setup` doesn't write. It edits `/root/.claude/settings.json`, which the stub's `keel cloud-setup` step writes first.

## Trace carry

`keel.sh` also sets up the carry of session traces to mission-control. It traces the `innoVetHealth` clones of keel, mission-control and surveyor, and no others; a clone whose origin is another owner is skipped.

- **Where it lands:** each traced repo's origin branch `mission-control/traces`, as `batches/*.json`. Until mission-control's masked-text release is tagged, batches hold metadata only, not text.
- **The binary:** a `SessionStart` hook installs mission-control, checked against `SHA256SUMS.txt`. It first takes the newest public `mission-control-vX.Y.Z` release on this repo, which mission-control's release job publishes and never marks latest, so keel's build stays the stub's `releases/latest`. It finds the tag with `git ls-remote` and downloads with `curl` from github.com, with no GitHub credentials. When that finds no release or a download or the check fails, it falls back to the latest release of the private innoVetHealth/mission-control with the session's own `gh`. The hook does it at session start rather than `keel.sh` at container build, so an installed binary moves to a new release without a stub change.
- **The on-switch:** `MISSION_CONTROL_TRACE_CARRY=on`, which `keel.sh` writes into `settings.json`'s `env`, where hooks inherit it. `mission-control carry` writes nothing without it and `CLAUDE_CODE_REMOTE=true`, so the carry is off without that `env` entry. To turn it off for good, delete the entry (or the section) from `keel.sh` and do step 2; deleting it from a running container's `settings.json` lasts only for that container. The hook script itself checks only `CLAUDE_CODE_REMOTE=true`.
- **When it runs:** `carry` runs at each `Stop` and at `SessionEnd`, and pushes a branch only when it differs from origin's copy. `Stop` is the reliable point, since a container can be reclaimed without `SessionEnd`. A rejected push is fetched, replayed and retried once.
- **Push permission:** `keel.sh` adds allow rules for pushing `mission-control/traces` and no other branch.

To turn it on, merge a change to `keel.sh` and do step 2 above. No environment variable or secret needs setting. The hook's log is `/root/.cache/mission-control-trace.log`; the hook always exits 0. Test a change with `bash cloud-setup/trace_test.sh`: it prints ok or FAIL per check and touches nothing outside a temp folder.

Known limits:

- Until a `mission-control-v*` release is published here (v0.2.0 is the first), the binary installs only in sessions with mission-control attached, because `gh` reaches the private repo only then. Elsewhere the carry is off, and the log says so.
- A public release whose download or check fails sends the hook to the `gh` fallback, which may install an older release where mission-control is attached, or none elsewhere; the next session start tries again.
- mission-control traces a session only when its working directory is a listed clone (it matches the transcript's cwd exactly). A session started above the clones runs the hook, but its traces are not carried.
- The `gh` fallback downloads with `gh api` (REST): the cloud proxy refuses GraphQL, which `gh release download` uses. The public path uses no API at all: the proxy refuses unauthenticated `api.github.com`.
- A `Stop` carry has 120 seconds in all, for the lock wait, `mission-control carry` and every traced repo's fetch and push; on a slow proxy it can be cut short, and its commits go with the next carry (which may first wait for, or skip past, a lock the cut-short run's `mission-control carry` still holds).
- At `SessionEnd` the session's git proxy may already be gone (seen in a `claude -p` run), so that run's fetch and push can fail; the commits wait for the next session's carry in the same container, or are lost with it.
