# Record Player

![Record Player: drop the needle on Apple Music](repo-image/repo-image.png)

A macOS music player for Apple Music. The whole app is a real-time 3D turntable: pick an album, drop the needle, drag the tonearm.

**Early access, version 0.3.** [Download](https://github.com/amit-kap/record-player/releases/latest) · [Site](https://record-player.amitkap.com)

Needs macOS 15 or later and an Apple Music subscription. Free; notarized by Apple.

## What it does

1. **Any album in the Apple Music catalog.** Search, pick one, and it drops onto the platter with its cover printed on the label. Your library and playlists are not offered.
2. **A real turntable.** Drag the tonearm onto a groove to play that song, lift it to stop. Start/stop, previous and next sit on the plinth; space, the arrow keys and the media keys work too.
3. **Two views.** Top and side (1–2).
4. **Look & Feel.** Four themes, the places the deck stands in: Studio, Meadow, Shallow Creek and Lava Veins (⌘1–⌘4). Four skins: Black, Midnight, Arctic White and Walnut (⌥⌘1–⌥⌘4).
5. **Quiet when it rests.** The deck draws 0 fps at rest (30 in the places outdoors, where the grass, the water or the lava always moves), 30 while it spins and 60 while something moves.

## Run

1. **Xcode:** open `RecordPlayer.xcodeproj`, then build and run.
2. **Dev build:** `scripts/dev-build.sh` makes an unsigned build in `build/dev/RecordPlayer.app`. Run it with `--test-records`, since MusicKit refuses the unsigned build.
3. **Tests:** `scripts/test.sh`.

The stack is native Swift and SwiftUI with MusicKit and RealityKit. The deck is a Blender model built from `Models/turntable.py` (`scripts/build-model.sh`).

## Release

1. **App:** `scripts/release.sh` archives Release, exports with Developer ID, makes the DMG, notarizes, staples and runs the Gatekeeper check. `--no-notarize` stops after the DMG; `--publish` posts it as GitHub release `v<version>`, which the site's download buttons pick up.
2. **Site:** `landing/v3` is the download page. `scripts/deploy-site.sh` deploys it to record-player.amitkap.com (Cloudflare Workers).
3. **Repo image:** `scripts/render-repo-image.sh` renders `docs/repo-image/repo-image.html` into the README header and `social-preview.jpg`, which goes in GitHub → Settings → Social preview.

## More

1. What it does, in full: `prd.md`.
2. Milestones and status: `plan.md`.
3. What is left: `backlog.md`.
4. Finished work: `changelog.md`. Technical choices: `decisions.md`.
5. Rules for agents and the debug flags: `AGENTS.md`.
