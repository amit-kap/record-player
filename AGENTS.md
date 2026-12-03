# Record Player: rules for agents

Verify: `scripts/test.sh`
This project follows the Projects develop flow (`~/Personal/Projects/_process/develop.md`) as a product in the build phase, version 0.2.0 (build 2).

## Start of every session
1. Read this file, the header of `concept.md`, and the milestones and status in `plan.md`.
2. Read the Inbox in `backlog.md`.
3. Never read `changelog.md` or `decisions.md` whole. Search them for the ID or number you need.

## End of every session
1. Update the `concept.md` header: `next`, `open`, `version`, `updated`.
2. Tick a milestone in `plan.md` only after it was run and seen to work against its criteria in `prd.md`, and where the plan says "Waits for Amit's check", after Amit checked it.
3. A behaviour change goes into `prd.md` in the same PR.
4. A technical choice goes into `decisions.md` as a new numbered entry; finished work goes into `changelog.md` as one line under **Unreleased**. Neither goes back into the Status of `plan.md`.
5. A change of direction is a dated line in the `## Decisions` of `concept.md`.
6. A new finding is one line in the `backlog.md` Inbox, not work to do now.

## Hard rules
1. Apple Music catalog only. My library and playlists are not offered anywhere (Amit, 2026-11-30).
2. The minimum is macOS 15 (Amit, 2026-11-29). The stack is native Swift and SwiftUI with MusicKit and RealityKit.
3. "all this app is about delight - all is smooth and animated." (Amit, 2026-12-01.) With Reduce Motion, screens crossfade and the playing bars stand still.
4. Keep "the look and feel at the most higest qulisy level" (Amit, 2026-11-26), and keep the CPU low ("the CPU is killing us", Amit, 2026-11-29).
5. Drawing is paced by the app (`DeckRenderView`): none at rest or while the window is covered, 30 fps while the record only spins, 60 fps while something moves fast. Do not go back to `RealityView`.
6. No animation may run for a whole song and redraw the glass panel at the display's rate.
7. Everything specific to a deck lives in `TurntableSpec`; no other code names the AT-LP140XP. The model carries no branding.
8. No Mac-only code goes into the shared core (player interface, deck description, scene), so a later Apple TV port stays cheap.
9. Queue Apple Music albums as albums, starting at the chosen song (decisions 36–37).
10. Merges into `main` are squash merges.
11. Notary credentials live in the keychain profile `notary`.

## Verify
1. Build and run in Xcode; check the milestone's criteria in `prd.md`.
2. Unit tests: `scripts/test.sh` (pure logic such as tonearm angle ↔ track and time).
3. Muted headless playback check: `RecordPlayer --playback-check`. It exits non-zero on failure.
4. Playback and 3D are verified by hand against the acceptance criteria in `prd.md`; say in the PR what was not checked with a real pointer.

## Commands
- `scripts/dev-build.sh`: unsigned dev build into `build/dev/RecordPlayer.app`; needs `--test-records` since MusicKit refuses it.
- `scripts/test.sh`: unit tests.
- `scripts/build-model.sh`: rebuilds `Turntable.usdz` from `Models/turntable.py` (Blender).
- `scripts/release.sh`: archives Release, exports with Developer ID, makes the DMG (app plus an Applications link), notarizes, staples and runs the Gatekeeper check. `--no-notarize` stops after the DMG.
- Debug flags: `--test-records`, `--record <folder>`, `--musickit-test`, `--pick <title>` (with `--track N`), `--search <term>`, `--panel-window`, `--records`, `--fresh`, `--fps N`, `--key-samples N`, `--no-mirror`, `--still-eq`, `--draw-unseen`, `--empty`, `--hud`, `--no-hud`, `--connection <state>`, `--network good|limited|offline`, `--stall`, `--look`, `--switch-theme <id>`, `--theme <id>`, `--snapshot ... --track N --change lifting|dropping --progress x`.
- Saved camera poses: `defaults read com.amitka.recordplayer.dev`.
