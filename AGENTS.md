# Record Player

The develop process is in `../AGENTS.md`. Read it first.

Verify: `scripts/test.sh`

## Rules
1. Apple Music catalog only. My library and playlists are not offered anywhere (Amit, 2026-11-30).
2. The minimum is macOS 15 (Amit, 2026-11-29). The stack is native Swift and SwiftUI with MusicKit and RealityKit.
3. "all this app is about delight - all is smooth and animated." (Amit, 2026-12-01.) With Reduce Motion, screens crossfade and the playing bars stand still.
4. Keep "the look and feel at the most higest qulisy level" (Amit, 2026-11-26), and keep the CPU low ("the CPU is killing us", Amit, 2026-11-29).
5. Drawing is paced by the app (`DeckRenderView`): none while the window is covered, none at rest in a place that stands still, 30 fps while the record only spins or the place moves, 60 fps while something moves fast. The meadow always moves, so in view it draws 30 fps also with nothing playing (Amit approved it on 2026-12-16). Do not go back to `RealityView`.
6. No animation may run for a whole song and redraw the glass panel at the display's rate.
7. Everything specific to a deck lives in `TurntableSpec`; no other code names the AT-LP140XP. The model carries no branding.
8. No Mac-only code goes into the shared core (player interface, deck description, scene), so a later Apple TV port stays cheap.
9. Queue Apple Music albums as albums, starting at the chosen song (`docs/decisions.md`, 36 and 37).
10. Notary credentials live in the keychain profile `notary`.
11. Playback and 3D are verified by hand against the acceptance criteria in `docs/prd.md`, with a real pointer.
12. The unit tests cover pure logic such as tonearm angle and track and time. The muted headless playback check, `RecordPlayer --playback-check`, exits non-zero on failure.
13. A behaviour change goes into `docs/prd.md` in the same change. A technical choice goes into `docs/decisions.md` as a new numbered entry.
