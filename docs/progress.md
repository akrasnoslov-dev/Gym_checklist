# Gym Checklist — Current State

History lives in `git log` and Linear (team GYM). This file holds only the current state and the next step (≤ 40 lines).

## Current state (2026-12-01)

- **MVP 1.0 released to `main`** (tag [`mvp-1.0`](https://github.com/akrasnoslov-dev/Gym_checklist/releases/tag/mvp-1.0), accepted 2026-11-23, GYM-46/50/51).
- **Design System 2.0 merged into `dev`** (GYM-52…59, iPhone check №7 passed): `design/tokens.json` is the source of truth, Palette 2.0, every screen token-only, CI ratchet in `verify_design_tokens.ps1`.
- **Version 1.1 (build 2) on `dev`**: Design System 2.0 + GYM-60 Repeat series (delete / apply plan / move this and later workouts; history is never rewritten). Needs the `seriesId` Firestore rule deployed (`firestore-rules-drift.yml`, deploy=true, user approval).
- Deferred (each needs an explicit user decision): Apple Developer Program, TestFlight/App Store, paid signing, Blaze billing, `functions:deleteAccount` deployment, live Sign in with Apple.

## Gate

Green required CI on the exact PR head SHA + the relevant checklist. No gate-recording docs commits. See `CHATGPT_PROJECT_SOURCE.md`.

## Next step

1. Deploy Firestore rules with `seriesId` from `dev`, then install the 1.1 IPA.
2. iPhone check of Repeat series (GYM-60): repeat a workout, then delete / apply plan / move from a later copy.

`dev -> main` only with explicit user approval.
