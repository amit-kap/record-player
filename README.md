# Record Player

A macOS music player for Apple Music. The whole app is a real-time 3D turntable: load a record, press play, drag the tonearm.

It needs macOS 15 or later and an Apple Music subscription. The stack is native Swift and SwiftUI with MusicKit and RealityKit.

## Run

1. **Dev build:** `scripts/dev-build.sh` makes an unsigned build in `build/dev/RecordPlayer.app`. It needs `--test-records`, since MusicKit refuses the unsigned build.
2. **Xcode:** open `RecordPlayer.xcodeproj`, then build and run.
3. **Tests:** `scripts/test.sh`.

## Release

`scripts/release.sh` archives Release, exports with Developer ID, makes the DMG, notarizes, staples and runs the Gatekeeper check. `--no-notarize` stops after the DMG.

## More

1. What it does: `prd.md`.
2. What is left: `backlog.md`.
3. Rules for agents and the debug flags: `AGENTS.md`.
