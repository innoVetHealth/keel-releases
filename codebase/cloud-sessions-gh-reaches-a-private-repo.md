---
kind: codebase
summary: 'Cloud sessions: gh reaches a private repo only once attached, and gh release download fails (proxy refuses GraphQL); use gh api REST for release assets'
paths:
    - cloud-setup/keel.sh
created: "2026-12-14"
commit: 47bb1766c1a36882176ea5a4f9d0829db3fb914a
branch: claude/cloud-trace-carry
session: b2811baa-5aa2-51ab-b76b-17ce583b38e7
mission: 261dc55bd43677d567cc3ee8becb58c4
---
Probed 2026-12-14. Before add_repo, gh api repos/innoVetHealth/mission-control/... answered 403 'GitHub access to this repository is not enabled for this session'. gh release download answered 403 'GitHub GraphQL is not available from Claude Code sessions'. gh api repos/<o>/<r>/releases/latest, releases/tags/<tag> for asset ids, and releases/assets/<id> with -H 'Accept: application/octet-stream' worked and the binary matched SHA256SUMS.txt.
