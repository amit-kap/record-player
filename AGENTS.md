# Record Player: rules for agents

Verify: `scripts/test.sh`

Follows `~/Personal/Projects/_process/develop.md`.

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
10. A milestone is done only after it was run and seen to work against its criteria in `prd.md`, and where it says "waits for Amit's check", after Amit checked it.
11. Notary credentials live in the keychain profile `notary`.
12. A behaviour change goes into `prd.md` in the same change. A technical choice goes into `decisions.md` as a new numbered entry. A change of direction is a dated line under `## Decisions` in `concept.md`.

## Verify
1. Build and run in Xcode; check the milestone's criteria in `prd.md`.
2. Unit tests: `scripts/test.sh` (pure logic such as tonearm angle ↔ track and time).
3. Muted headless playback check: `RecordPlayer --playback-check`. It exits non-zero on failure.
4. Playback and 3D are verified by hand against the acceptance criteria in `prd.md`; add an item under V in `backlog.md` for anything not checked with a real pointer.

## Commands
- `scripts/dev-build.sh`: unsigned dev build into `build/dev/RecordPlayer.app`; needs `--test-records` since MusicKit refuses it.
- `scripts/test.sh`: unit tests.
- `scripts/build-model.sh`: rebuilds `Turntable.usdz` from `Models/turntable.py` (Blender).
- `scripts/release.sh`: archives Release, exports with Developer ID, makes the DMG (app plus an Applications link), notarizes, staples and runs the Gatekeeper check. `--no-notarize` stops after the DMG; `--publish` posts it as GitHub release `v<version>`, which the site's download buttons pick up.
- `scripts/render-repo-image.sh`: renders the README header and the GitHub social preview from `docs/repo-image/repo-image.html`.
- `scripts/deploy-site.sh`: deploys `landing/v3` as Cloudflare Workers static assets at record-player.amitkap.com (`wrangler.jsonc`). Needs `npx wrangler login` once.
- Debug flags: `--test-records`, `--record <folder>`, `--musickit-test`, `--pick <title>` (with `--track N`), `--search <term>`, `--panel-window`, `--records`, `--fresh`, `--fps N`, `--key-samples N`, `--no-mirror`, `--still-eq`, `--draw-unseen`, `--empty`, `--hud`, `--no-hud`, `--connection <state>`, `--network good|limited|offline`, `--stall`, `--look`, `--switch-theme <id>`, `--theme <id>`, `--snapshot ... --track N --change lifting|dropping --progress x`.
- Saved camera poses: `defaults read com.amitka.recordplayer.dev`.
