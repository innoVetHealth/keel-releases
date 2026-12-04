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
