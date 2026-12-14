---
kind: codebase
summary: A settings.json env value reaches SessionStart, Stop and SessionEnd hooks; at SessionEnd of a claude -p run the session's git proxy is already gone
paths:
    - cloud-setup/keel.sh
created: "2026-12-14"
commit: 47bb1766c1a36882176ea5a4f9d0829db3fb914a
branch: claude/cloud-trace-carry
session: b2811baa-5aa2-51ab-b76b-17ce583b38e7
mission: 261dc55bd43677d567cc3ee8becb58c4
---
Probed 2026-12-14 with claude -p --settings on Claude Code 2.1.346: all three hooks saw MISSION_CONTROL_TRACE_CARRY=on and CLAUDE_CODE_REMOTE=true. Docs: hooks 'inherit the parent environment'; settings env sets variables 'for every session and its subprocesses'. In the same runs the SessionEnd hook's git fetch failed with 'Failed to connect to 127.0.0.1 port ...', so Stop is the reliable point to push.
