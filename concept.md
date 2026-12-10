---
name: Record Player
version: 0.3
repo: https://github.com/amit-kap/record-player
---

# Record Player

> A desktop music player for a Mac that plays your Apple Music subscription on a real-time 3D record player.

## Vision
The entire app is a top view 3D record player that the user controls: load a new record, play, stop and more.
1. macOS only, for me and a few friends.
2. A record is an album, picked by search.
3. Real-time 3D turntable.
4. Physical controls plus buttons: the tonearm is draggable, with prev, play/pause and next.
5. One resizable window.
6. Switchable themes; dark, like the reference, comes first.

## First version
Goal: A user can pick an album from Apple Music, watch it drop onto a 3D turntable, and play it by dragging the tonearm or pressing buttons.
1. Playback test: a bare window signs in, loads one album, plays, pauses, skips and shows artwork.
2. Turntable scene: plinth, platter, record, label and tonearm in the dark theme, with a spinning platter and a draggable tonearm.
3. Turntable plays music: the scene is wired to the player with tonearm play, stop and seek, buttons, keys and track info.
4. Camera views: switch between camera views, with a deck description ready for more models.
5. HUD and song artwork: a HUD the user shows or hides, and the label shows each song's cover.
6. Record picker: search the Apple Music catalog and load the album you pick.
7. Record change and states: the record change animation, the last record restored on launch, and error states.
8. Friends' build: a signed and notarized DMG with a name and icon that a friend can install.
