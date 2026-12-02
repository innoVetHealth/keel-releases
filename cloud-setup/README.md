# Cloud environment setup scripts

This folder holds the setup scripts for the Claude Code cloud environments, so that a fix is a commit here rather than a paste into each environment's settings. `keel.sh` is the script for the "keel" environment.

Each environment's own setup script is a stub that downloads the script from this repo's `main` and runs it. Paste the stub once, under Setup script in the environment's settings:

```bash
#!/bin/bash
# keel.sh 05a2ab1
set -euo pipefail
curl -fsSL --retry 3 --max-time 60 -o /tmp/cloud-setup.sh \
  https://raw.githubusercontent.com/innoVetHealth/keel-releases/main/cloud-setup/keel.sh
bash /tmp/cloud-setup.sh
```

The stub saves the whole file before running it, so a download cut off partway runs nothing. It runs in the folder that holds the session's repository checkouts, as the script expects.

To change the setup:

1. Edit the script here and push it to `main`.
2. Change the version line in the environment's stub (`# keel.sh <commit>`) to the new commit, in the environment's settings under Setup script. The cloud keeps spare containers already built from the stub, and a new session can claim one of those. Each spare ran the script as it was when the spare was built, so a change here reaches new sessions only after the stub's stored text changes.
3. Start a new session. GitHub can take a few minutes to serve the new version.

Rules for the scripts:

- This repo is public, so a script holds no keys, tokens or passwords other than local test defaults. Keys go in the environment's network secrets.
- Whoever can push to `main` here decides what runs as root in every new cloud session. Keep that list short.
- When `keel cloud-setup`'s output changes, paste the new output over the top part of `keel.sh`, above the line `--- Added beyond keel cloud-setup's output ---`, and keep the lines below it.
