# Decisions

What the agent decided for the user on this mission, in autonomous mode, recorded with keel decide.

## Compact before building?

- **Chose:** keep going
- **Why:** context is well within limits and the design is fresh; compacting costs a round trip
- **When:** 2026-12-14T13:53:40Z, session b2811baa-5aa2-51ab-b76b-17ce583b38e7

## Brief a haiku builder for shell syntax lint?

- **Chose:** no; keel done passed it on the built files
- **Why:** bash -n passes on both files, so a builder has nothing to change
- **When:** 2026-12-14T14:02:18Z, session b2811baa-5aa2-51ab-b76b-17ce583b38e7

## Fix round 3's minor finding that mission-control carry inherits the lock fd?

- **Chose:** leave it unfixed, documented as part of the Stop-timeout known limit
- **Why:** third round of shrinking minor findings on the same lock; the rules say stop patching when fixes keep making findings; it self-heals at the next carry and loses no commits
- **When:** 2026-12-14T14:21:20Z, session b2811baa-5aa2-51ab-b76b-17ce583b38e7
