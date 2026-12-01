# Gym Checklist — Current State

History lives in `git log` and Linear (team GYM). This file holds only the current state and the next step (≤ 40 lines).

## Current state (2026-12-01)

- **MVP 1.0 released to `main`** (tag [`mvp-1.0`](https://github.com/akrasnoslov-dev/Gym_checklist/releases/tag/mvp-1.0), accepted 2026-11-23, GYM-46/50/51).
- **Active stage: Design System 2.0** (Linear project, GYM-52…59), on stacked PRs into `dev`:
  - GYM-52 #47 — `design/tokens.json` as source of truth, `verify_design_tokens.ps1` in Linux checks, AccentColor.
  - GYM-57 #49 — Palette 2.0 (approved by the user, GYM-53).
  - GYM-56 #50 — shared `GymStateMessage`, token-only Today.
  - GYM-55 #51 — token-only Settings/Auth/Exercises, logo on sign-in.
  - GYM-54 #52 — token-only Program, one status vocabulary.
  - GYM-58 — this docs update.
- After the stack every screen file is free of raw style literals; CI keeps it that way.
- Deferred (each needs an explicit user decision): Apple Developer Program, TestFlight/App Store, paid signing, Blaze billing, `functions:deleteAccount` deployment, live Sign in with Apple.

## Gate

Green required CI on the exact PR head SHA + the relevant checklist. No gate-recording docs commits. See `CHATGPT_PROJECT_SOURCE.md`.

## Next step

1. Merge the Design System 2.0 stack into `dev` in order (#47 → #49 → #50 → #51 → #52 → GYM-58) as each gets green CI.
2. iPhone check №7 (GYM-59): one combined IPA after the stack is merged.

`dev -> main` only with explicit user approval.
