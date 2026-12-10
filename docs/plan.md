# record-player: build plan

## Approach
- **Stack:** native Swift and SwiftUI, built with Xcode 26.6 (installed). Target: macOS 15 or later.
- **Playback:** Apple's MusicKit for Swift. `ApplicationMusicPlayer` plays the queue; `MusicAuthorization` handles access.
- **Picker data:** `MusicLibraryRequest` for library albums and playlists; `MusicCatalogSearchRequest` for catalog search.
- **3D:** RealityKit draws the scene (`RealityRenderer`) into a Metal view the app paces itself (`DeckRenderView`): 60 frames a second while something moves, none at rest or while the window is covered. `RealityView` was dropped on 2026-11-26: it redraws at the display's full rate and cannot be slowed or paused.
- **Turntable model:** a real 3D model scripted in Blender (`Models/turntable.py`, rebuilt with `scripts/build-model.sh`) and loaded as `Turntable.usdz`. Reference: Audio-Technica AT-LP140XP, no branding. The record is still built in code, because its label and grooves change at runtime.
- **Label artwork:** the album or playlist artwork, loaded as a texture on the label disc.
- **App state:** one observable player model owns the queue, the playback state and the tonearm position. The 3D scene and the buttons both read from it and write to it.
- **Themes:** materials, lighting and colours come from one theme value, so later themes are data, not new code.
- **Stored data:** only the last loaded record. No accounts and no server.
- **Tests:** unit tests for the pure logic (tonearm angle ↔ track and time). Playback and 3D are verified by hand against the acceptance criteria in `prd.md`.

## Risks
1. **Apple Music playback on macOS may not work reliably through MusicKit.** Earliest test: M1, a bare app that signs in and plays one full album. Fallback routes, in order: control the Music app through AppleScript; MusicKit JS in a web view.
2. **Library artwork may not load as a texture** (library items can return non-web artwork URLs). Earliest test: M1, load one library album's artwork into an image. Fallback: look up the matching catalog item's artwork.
3. **Dragging the tonearm may feel wrong in RealityKit on macOS.** Earliest test: M2, a draggable arm that rotates on its pivot with limits. Fallback: SceneKit.
4. **A code-built model may look too plain next to the reference.** Earliest test: M2, Amit reviews a screenshot against `ref/record-player-ref.jpg`. Fallback: Amit models the tonearm, or a sourced model.
5. **The notarized build may not play music on a friend's Mac.** Earliest test: M8 starts with one build sent to one friend before any polish.

## Milestones
1. **Playback test (2 days).** Bare window: sign in, load one album, play, pause, skip, show artwork.
   Verified by: criteria 1 and 2; risks 1 and 2 answered. **Needs the Apple Developer membership.** **Done 2026-11-29.**
2. **Turntable scene (4 days).** Plinth, platter, record, label and tonearm in the dark theme; platter spins; tonearm drags. No music yet.
   Verified by: criteria 13 and 14; Amit approves the look against the reference.
3. **Turntable plays music (4 days).** Scene wired to the player: tonearm play, stop and seek, progress tracking, spin-up, buttons, keys, track info.
   Verified by: criteria 6 to 11.
4. **Camera views and a model-ready deck (4 days).** Three views (top, 45-degree side, tonearm close-up) with a smooth switch; tonearm and buttons work in every view; everything specific to the deck moves into one description.
   Verified by: criteria 18 and 19. **Waits for Amit's check.**
5. **HUD and song artwork (3 days).** A HUD the user shows or hides, with the current song and playback controls; the label shows each song's album cover.
   Verified by: criteria 10, 20 and 21. **Waits for Amit's check.**
6. **Record picker (4 days).** Library shelf and catalog search for albums and playlists; picking one loads it.
   - Added 2026-11-29: library tracks play as their Apple Music catalog versions where one exists. Purchased library albums (seen with Foo Fighters, *Wasting Light*) otherwise go through the store's redownload path, which refuses this app's player with "Your computer is not authorised" (error 3048), even with the Mac authorised in Music.
   - Added 2026-11-29: when Apple Music refuses to play, the deck stops and says why. Today it keeps spinning at 0:00 and retries in silence. This pulls the playback part of criterion 17 forward from M7.
   Verified by: criteria 3, 4, 5 and 16; *Wasting Light* plays from the library. **Done 2026-11-29.**
7. **Record change and states (3 days).** Record change animation, last record restored on launch, error states.
   Verified by: criteria 12 and 17. **Waits for Amit's check.**
8. **Friends' build (3 days).** Signing, notarization, a DMG, app name and icon, one friend install, fixes.
   Verified by: criterion 15, and a friend plays an album.

Total: 27 working days. Milestones 4 and 5 were added on 2026-11-13, when Amit made views, the HUD and song artwork mandatory for the first version.

## Delivery
- **Setup:** Amit enrolls in the Apple Developer Program ($99/year), then enables the MusicKit service for the app's bundle ID. I walk through this at the start of M1.
- **Access:** each user needs their own Apple Music subscription and allows access on first run.
- **Deployment:** a Developer ID signed and notarized DMG, sent to friends directly. No App Store.
- **Running costs:** the $99/year membership. No server.
- **Repo:** https://github.com/amit-kap/record-player

## Status
Version 0.3.0 (the build is the commit count on `main`). Current milestone: M8, friends' build (started 2026-11-29).

1. Done: M1 (2026-11-29) and M6 (checked and committed by Amit, 2026-11-29).
2. Waits for Amit's check: M4, M5 and M7 (M7 was built without the picker).
3. M3 was tried by Amit and adjusted: stop returns the arm home.
4. M8: the notarized DMG script works. It waits for a friend to send the first build to.

Decisions: `decisions.md`. Finished work: `changelog.md`. Open work outside milestones: `backlog.md`.

## Review
(Filled when the last milestone is done.)
