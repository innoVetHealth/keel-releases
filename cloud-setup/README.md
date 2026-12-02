# Cloud environment setup scripts

This folder holds the setup scripts for the Claude Code cloud environments, so that a fix is a commit here rather than a paste into each environment's settings. `keel.sh` is the script for the "keel" environment.

Each environment's own setup script is a stub that downloads the script from this repo's `main` and runs it. Paste the stub once, under Setup script in the environment's settings:

```bash
#!/bin/bash
set -euo pipefail
curl -fsSL --retry 3 --max-time 60 -o /tmp/cloud-setup.sh \
  https://raw.githubusercontent.com/innoVetHealth/keel-releases/main/cloud-setup/keel.sh
bash /tmp/cloud-setup.sh
```

The stub saves the whole file before running it, so a download cut off partway runs nothing. It runs in the folder that holds the session's repository checkouts, as the script expects.

To change the setup:

1. Edit the script here and push it to `main`.
2. Start a new session. The script runs only when a container is built fresh, and GitHub can take a few minutes to serve the new version.

Rules for the scripts:

- This repo is public, so a script holds no keys, tokens or passwords other than local test defaults. Keys go in the environment's network secrets.
- Whoever can push to `main` here decides what runs as root in every new cloud session. Keep that list short.
- When `keel cloud-setup`'s output changes, paste the new output over the top part of `keel.sh`, above the line `--- Added beyond keel cloud-setup's output ---`, and keep the lines below it.
