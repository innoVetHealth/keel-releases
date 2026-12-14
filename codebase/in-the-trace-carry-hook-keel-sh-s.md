---
kind: codebase
summary: 'In the trace carry hook (keel.sh''s mission-control-trace), stdout is data or the session''s context: log to stderr inside functions whose stdout is captured'
paths:
    - cloud-setup/keel.sh
    - cloud-setup/trace_test.sh
when:
    - application
created: "2026-12-14"
commit: ff4b6bdd22e2a2330bdae52dad64120ae3ea7b38
branch: claude/cloud-trace-carry
session: b2811baa-5aa2-51ab-b76b-17ce583b38e7
mission: 261dc55bd43677d567cc3ee8becb58c4
---
The hook script keel.sh writes runs as a SessionStart hook, whose stdout Claude Code adds to the session's context, so the script sends all output to MC_TRACE_LOG. Inside it, repos() prints the repo list on stdout for callers to read, so its log lines go to stderr (>&2), which also lands in the log. A log line on stdout there became a bogus repo path; trace_test.sh's 'lists only' check catches it. cloud-setup/trace_test.sh runs the section between its markers in isolation with MC_TRACE_ETC/MC_TRACE_BIN/MC_TRACE_LOG/SETTINGS moved to a temp folder; keel done --mutated does not accept a .sh test file, so record mutants in the handback.
