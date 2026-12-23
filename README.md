# Record Player

> A desktop music player for a Mac that plays your Apple Music subscription on a real-time 3D record player.

![Record Player: drop the needle on Apple Music](docs/repo-image/repo-image.png)

The full old README, with what the app does, is in `docs/guide.md`.

## Run

1. Open `RecordPlayer.xcodeproj` in Xcode, then build and run.
2. `scripts/dev-build.sh` makes an unsigned dev build in `build/dev/RecordPlayer.app`. Run it with `--test-records`, since MusicKit refuses the unsigned build.
3. `scripts/test.sh` runs the unit tests.
4. `scripts/build-model.sh` rebuilds `Turntable.usdz` from `Models/turntable.py` (Blender). When the deck's outline or feet change, `scripts/build-studio.sh` bakes its shadow on the studio's floor again. `scripts/build-meadow.sh`, `scripts/build-creek.sh` and `scripts/build-lava.sh` rebuild the other places from `Models` (Blender; the last two also need a Python with numpy, scipy and Pillow).
5. Debug flags: `--test-records`, `--record <folder>`, `--musickit-test`, `--pick <title>` (with `--track N`), `--search <term>`, `--panel-window`, `--records`, `--fresh`, `--fps N`, `--still-eq`, `--draw-unseen`, `--empty`, `--hud`, `--no-hud`, `--connection <state>`, `--network good|limited|offline`, `--stall`, `--look`, `--place <name>`, `--switch-place <name>`, `--switch-skin <id>`, `--skin <id>`, `--snapshot ... --track N --change lifting|dropping --progress x`, `--snapshot ... --sequence N --glide top|side` (writes N pictures, 30 to a second; the camera sets off halfway).
6. Saved camera poses: `defaults read com.amitka.recordplayer.dev`.

## Install

Download the latest notarized build from https://github.com/amit-kap/record-player/releases/latest. It needs macOS 15 or later and an Apple Music subscription.

## Deploy

1. `scripts/release.sh` archives Release, exports with Developer ID, makes the DMG, notarizes, staples and runs the Gatekeeper check. `--no-notarize` stops after the DMG. `--publish` posts it as GitHub release `v<version>`.
2. `scripts/deploy-site.sh` deploys `landing/v3` to record-player.amitkap.com (Cloudflare Workers). It needs `npx wrangler login` once.
3. `scripts/render-repo-image.sh` renders the README header and the GitHub social preview from `docs/repo-image/repo-image.html`.
