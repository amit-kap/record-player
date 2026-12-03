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
   Verified by: criteria 1 and 2; risks 1 and 2 answered. **Needs the Apple Developer membership.**
2. **Turntable scene (4 days).** Plinth, platter, record, label and tonearm in the dark theme; platter spins; tonearm drags. No music yet.
   Verified by: criteria 13 and 14; Amit approves the look against the reference.
3. **Turntable plays music (4 days).** Scene wired to the player: tonearm play, stop and seek, progress tracking, spin-up, buttons, keys, track info.
   Verified by: criteria 6 to 11.
4. **Camera views and a model-ready deck (4 days).** Three views (top, 45-degree side, tonearm close-up) with a smooth switch; tonearm and buttons work in every view; everything specific to the deck moves into one description.
   Verified by: criteria 18 and 19.
5. **HUD and song artwork (3 days).** A HUD the user shows or hides, with the current song and playback controls; the label shows each song's album cover.
   Verified by: criteria 10, 20 and 21.
6. **Record picker (4 days).** Library shelf and catalog search for albums and playlists; picking one loads it.
   - Added 2026-11-29: library tracks play as their Apple Music catalog versions where one exists. Purchased library albums (seen with Foo Fighters, *Wasting Light*) otherwise go through the store's redownload path, which refuses this app's player with "Your computer is not authorised" (error 3048), even with the Mac authorised in Music.
   - Added 2026-11-29: when Apple Music refuses to play, the deck stops and says why. Today it keeps spinning at 0:00 and retries in silence. This pulls the playback part of criterion 17 forward from M7.
   Verified by: criteria 3, 4, 5 and 16; *Wasting Light* plays from the library.
7. **Record change and states (3 days).** Record change animation, last record restored on launch, error states.
   Verified by: criteria 12 and 17.
8. **Friends' build (3 days).** Signing, notarization, a DMG, app name and icon, one friend install, fixes.
   Verified by: criterion 15, and a friend plays an album.

Total: 27 working days. Milestones 4 and 5 were added on 2026-11-13, when Amit made views, the HUD and song artwork mandatory for the first version.

## Delivery
- **Setup:** Amit enrolls in the Apple Developer Program ($99/year), then enables the MusicKit service for the app's bundle ID. I walk through this at the start of M1.
- **Access:** each user needs their own Apple Music subscription and allows access on first run.
- **Deployment:** a Developer ID signed and notarized DMG, sent to friends directly. No App Store.
- **Running costs:** the $99/year membership. No server.
- **Repo:** local git on `main`. A GitHub repo is created when Amit asks; its link goes in `repo:` in `concept.md`.

## Status
Current milestone: M8, friends' build (started 2026-11-29, branch `m8-friends-build`). M6 is checked and committed by Amit (2026-11-29). M7 was built without the picker and also waits for his check, as do M5 and M4. M1 is done (2026-11-29): Apple Music plays on the deck. M3 was tried by Amit and adjusted (stop returns the arm home).

Panel: Browse and Player screens (2026-11-30; branch `search-panel`; not committed).
- Names (Amit, 2026-11-30): **Browse screen** (the panel's first), **Recents**, **Player screen** (with ‹ back), **Views strip**, **Apple Music catalog**, **My library**.
- Apple Music catalog only (Amit, 2026-11-30). My library and playlists are not offered anywhere.
- Browse screen: search field ("Search Apple Music"), then **Recents**: the albums recently played on Apple Music (`MusicRecentlyPlayedContainerRequest`, albums only, 10 a page, 3 pages). The app keeps no recents of its own (Amit, 2026-11-30: Apple Music's list already includes what the app plays). Typing shows Apple Music catalog albums.
- Picking an album slides to the Player screen; ‹ slides back. Any album arriving on the platter brings the Player screen. No eject button. At launch only a catalog album is put back.
- Views strip: hidden at every launch; V shows it.
- Player screen pass (2026-12-01; branch `music-selection`; Amit's comments): the panel button is a music note; the cover starts on any size already loaded (the search row's), so it slides in with the panel; no corner marks on the cover; "Artist · Genre · Year" under the title; the progress line and times show only once a record's first track has started, then stay. The 33⅓ RPM label is gone (it only named the platter's fixed spin). The Browse screen's title is **Music Library**; while albums load, a rounded square shows a music note gliding through it left to right, on a loop (`HUDNoteLoader`), centred under the search field. The two screens sit side by side and slide as one row, so the Player screen pushes Music Library out to the left (it used to slide in over it); the hidden screen is disabled; with Reduce Motion they crossfade. List rows on both screens share one style (`HUDListRow`): 12 pt inside, a soft rounded highlight (radius 12 for albums, 10 for tracks) that fades in on hover and stays on the selected track; the scroll views are widened 8 pt so the corners are not clipped. Track rows are 32 pt tall. No search results: centred like the loader, the same square with Apple's `music.note.slash`, whose slash lifts off and draws back in on a loop through the symbol's own magic replace from `music.note` (Amit chose it over a hand-drawn line). Loader and no-match are one view (`HUDSearchMark`): when a search ends empty, the gliding note eases to the middle, the square rises as the words fade in under it, then the slash draws. Amit, 2026-12-01: "all this app is about delight - all is smooth and animated.", then "No albums match “…”" and "Try another spelling or fewer words."
- Code: `Turntable/HUDSearchPanel.swift` (Browse screen; replaces `RecordPicker.swift`), `HUDDetailPanel.swift` (the two screens and the Player screen), `RecordSource.browse()`.
- Earlier passes the same day (superseded): a library list, an Albums | Playlists selector, library-only search.
- Sound: a catalog album plays (`--pick Thriller` reached 0:17 with no decode errors). Library albums played through a matching catalog album failed in Apple's player service with "Cannot Decode" (AVFoundation -11821, `bada`), on `main` too, while the Music app played them; that path is no longer used.
- Design: Paper, Turntable file, page "Panel — Search records" (screens 1 and 2 only).
- Not checked: the slide and picking with a real pointer; sound heard by Amit.
- Pauses in playback (2026-11-30; research with Fable as advisor):
  - Played over an iPhone hotspot (AMIT SAYS), macOS reports the network as "expensive, constrained". Apple's player service then picks the low-bitrate HE-AAC stream (`pach`) and fails to decode the start of each song: 708 "Cannot Decode" (-11821, `bada`) errors over 43 songs. Each one is a pause or a skip.
  - On normal Wi-Fi it picks the 256 kbps AAC stream (`paac`): Thriller and Bossanova played with 0 errors. The AirPods are not the cause.
  - The Music app played fine on the same hotspot at the same time (AMIT SAYS). ASSUMPTION: it streams over HLS, and MusicKit's player logs `HLSContentPolicy: Forbidden`, so only MusicKit gets the stream that fails.
  - No public report of this exact error, and MusicKit has no setting to choose the stream. Related: [797217](https://developer.apple.com/forums/thread/797217), [788057](https://developer.apple.com/forums/thread/788057), [688217](https://developer.apple.com/forums/thread/688217).
  - Hotspot test (16:17): the Mac's Low Data Mode was off for the hotspot, and macOS still reported it as constrained. Bossanova did not play at all: all 19 tries failed to decode.
  - Home Wi-Fi check passed (16:23): Amit heard Bossanova play through a full song into the next with no pauses. The logs show the 256 kbps stream (`paac`), 0 decode errors and 0 failed songs.
  - The iPhone hotspot is an edge case, tested last, once everything else is done (Amit). Open then: whether the iPhone's own Data Mode is the cause. Making the Music app play is the last resort (Amit).

Onboarding (2026-11-30; branch `onboarding`; not committed). Covers PRD criteria 1 and 17 for a new user:
- Design: Paper, Turntable file, page "Onboarding — Apple Music". Amit's calls: the macOS prompt for permission; everything else in the right-hand playback panel; numbered steps 1–3 with one button that does the next step; the controls push the steps out once connected; no artwork or footer in the steps; copy kept as "Connect Apple Music" with step 1 "Allow access to Apple Music".
- Built: `AppleMusicConnection` (state, live account updates, recheck when the app comes to the front), `ConnectionPanel`, the push in `ContentView`, and App menu → Disconnect Apple Music… (opens Privacy → Media & Apple Music). The last record is restored only once connected. Debug: `--connection <state>` shows one state.
- Tested on Amit's Mac (2026-11-30, debug probe in the Apple Music Test window):
  - Before access is allowed the account can't be read at all, so step 1 always comes first.
  - Allow and Don't Allow take effect at once; after Don't Allow only System Settings brings it back.
  - A running app never sees a change made in System Settings; macOS offers Quit & Reopen. Checked end to end: access off → Open Settings → on → reopen lands on the controls with the last record.
- Not tested: telling "not signed in" from "no subscription" (marked ASSUMPTION in the code). Needs a second macOS user with no Apple ID, and an Apple ID without a subscription. If they can't be told apart, steps 2 and 3 merge.
- Not tried by hand: the push animation after the last step ticks.

M8 (2026-11-29; friends' build; not committed):
- Done: Release builds use the hardened runtime (needed for notarization); SwiftUI previews off in Release.
- Done: `scripts/release.sh` archives Release, exports it with Developer ID, makes a DMG (app plus an Applications link), signs it, notarizes it, staples it and runs the Gatekeeper check. `--no-notarize` stops after the signed DMG.
- Checked: the Release build with the hardened runtime launches and restores a library record with its cover, so MusicKit still works.
- Fixed: a capture warning in `MediaKeys.swift`.
- Done (Amit's yes, 2026-11-29): the first export created the Developer ID Application certificate through Xcode's cloud signing. Its key stays with Apple, so the keychain shows no Developer ID identity and the DMG itself is not signed; notarizing and stapling an unsigned DMG is allowed, and the app inside is Developer ID signed with the hardened runtime.
- Checked: `scripts/release.sh --no-notarize` makes `build/release/RecordPlayer-0.1.0.dmg` (7.9 MB).
- Done (2026-11-29): Amit saved notary credentials as the keychain profile `notary` (one profile serves every app on team 4QUY29X9NB built on this Mac; Monocle notarizes in GitHub Actions with its own secrets).
- Checked: `scripts/release.sh` made `build/release/RecordPlayer-0.1.0.dmg`; Apple accepted it (submission e2036f0b), the ticket is stapled, and Gatekeeper accepts the app inside as "Notarized Developer ID". Notarizing took about 5 minutes.
- Waiting for Amit: a friend to send the first build to. Name and minimum macOS decided (Record Player, macOS 15).

M6 (2026-11-29; record picker; a Sonnet agent wrote the picker view, the supervising session wrote the rest and reviewed it; not committed):
- Done: Load record opens the picker (`Turntable/RecordPicker.swift`). An empty search shows the library's albums and playlists with covers. Typing shows library matches at once, then Apple Music albums and playlists after a 300 ms pause. Picking one loads its tracks and puts it on the platter.
- States: loading, an empty library ("Search Apple Music to find a record"), no results, and any failure with Try again.
- Records come from `RecordSource` (`Playback/RecordSource.swift`): Apple Music, or the test records in debug. Tracks load only when a record is picked, so the library opens fast (40 albums, 21 playlists). Playlist songs carry their own album covers for the label.
- The last record is found again by id at launch, library or catalog. A first launch starts empty, with Load record lit.
- Library albums stream through the subscription (Amit, 2026-11-29: "only use the streaming"). Picking one finds its Apple Music album (by its catalog id, else by artist and title when that edition is not sold here) and plays that album from the chosen song (`Queue(album:startingAt:)`). The record keeps the library's track list, less songs the Apple Music album lacks: *Wasting Light (Deluxe Version)* shows 12 of 14. An album not on Apple Music says so when picked.
- When Apple Music refuses to play, the arm goes home, the deck stops and the panel says why, with Try again. Offline and no-subscription have their own messages. Access denied shows in the picker.
- Found: catalog requests failed all morning with "developer token invalid" (401), then worked from about 14:45. The App ID's MusicKit service was new that day; it seems to need time to take effect.
- Found on Amit's first try (2026-11-29): no purchased album played. Causes, in order:
  - MusicKit refused a queue with a named start item ("Prepare queue failed with unexpected start item"); queues now start at the chosen song.
  - The Mac's purchase authorisation had lapsed ("Your computer is not authorised", error 3048). Amit re-authorised it in Music; the refusal message now suggests this.
  - A stream takes seconds to start. Meanwhile the needle was sent to the first groove, which lifted it and restarted the song in a loop. The needle now holds its place until the music sounds, and after 30 seconds of silence the deck stops and says so.
  - Some Apple Music songs queued one by one fail while their album queued as an album plays (*Bossanova*); albums are queued as albums.
- Research (a Fable agent, 2026-11-29): no documented MusicKit limit on purchases on macOS; Longplay for Mac plays DRM-free files with its own player and MusicKit for Apple Music. Sandboxing made no difference here.
- Alerts (Amit, 2026-11-29): a refusal shows as a toast at the top of the window, over the deck, with Try again and a close button, not inside the playback panel. Screenshot: `docs/m6-toast.png`.
- The views strip is hidden by default (Amit, 2026-11-29). V shows it; the choice is still saved.
- Playing track row: a small blinking dot while the sound loads (about 3 to 4 seconds from Apple Music), then three moving bars while it plays. The bars stand still with Reduce Motion.
- CPU (Amit: "the CPU is killing us"): drawing the 3D deck is almost all of it (RealityKit about 55%, Metal and memory about 20%, SwiftUI 7%); the bars cost nothing. Measured while playing: 37% at 60 fps, 33 to 36% with fewer shadow lamps or no mirror, 24 to 25% at 30 fps.
- Frame rate (Amit approved): 30 fps while the record only spins, 60 fps while something moves fast (arm dragged, camera gliding, record changing, a button pressed). Playing now measures 25% (was 37%).
- Debug flags: `--pick <title>` (with `--track N`) loads and plays a library record; `--search <term>` starts the picker with a query; `--panel-window` shows a copy of the playback panel in its own window for screenshots; `--records` opens the panel on the Browse screen; `--fresh` clears every saved setting, as on a first launch; `--fps N`, `--key-samples N`, `--no-mirror` and `--still-eq` were used to measure CPU.
- Screenshots: `docs/m6-picker-library.png`, `docs/m6-picker-search.png`, `docs/m6-picker-no-results.png`, `docs/m6-wasting-light.png`.
- Checked: 46 unit tests pass; the playback check passes with 5 new refusal checks; in the signed app, the library, a search, no results, a restored record, and *Wasting Light* playing (0:15 in, no error).
- Not checked: clicks in the popover with a real pointer, search speed against the 2-second limit (it felt well under), offline and no-subscription messages on a real failure, and the two *Wasting Light* tracks with no catalog match (they may still be refused).

Look & Feel panel, step 1 (2026-12-02, on branch `network-feedback` beside its unrelated changes; design in Duet, `Record Player.duet`, screen "Look & Feel · Themes"; not committed):
- Done: a full-height panel on the left (L or the palette button), one panel at a time with the playback panel. Cards for the theme (⌘1–⌘2) and the camera view (1–4), each with a picture, its name, a tick and its key. The deck makes room at the left as it does at the right. It starts hidden at every launch.
- The views strip and V are gone; the views live only in the panel (Amit).
- Themes: Studio (the deck as modelled) and Midnight (glossy black plinth). A theme can refinish parts of the model by name (`TurntableTheme.parts`). Picking one fades finishes, lamps and studio strength over 0.6 s; the studio image, record and strobe dots stay as built. The choice is saved.
- New camera view: Close-up, the label from the front with the grooves out of focus.
- Pictures: `theme-<id>.png` (drawn in the app icon's style, from `design/assets/theme-icons/`) and `view-closeUp.png` (a snapshot).
- Debug flags: `--look`, `--switch-theme <id>`, and `--theme <id>` for snapshots.
- Checked: the dev build and the Xcode Debug build; snapshots of both themes and the Close-up; the running app with the panel, a saved Midnight, and a switch to Studio.
- Not checked: clicks and keys with a real pointer, how the 0.6 s fade looks in motion, Reduce Motion.
- Next: lighting presets (step 2), then Arctic White and Walnut (step 3).

Network feedback (2026-12-01, branch `network-feedback`; Amit: on a hotspot "the streaming is not at its best", and asked about no network on Wi‑Fi or cable; built by a Sonnet agent, reviewed and checked by the supervising session; not committed):
- Done: one live notice at the top of the deck, by priority: a refused play, then offline, a stalled stream, a hotspot or limited connection, and "Back online" for 2.5 s after being offline.
- `NetworkStatus` (one shared watcher) reads offline, limited (expensive or constrained, which is how macOS reports an iPhone hotspot) or good. Apple Music's account is read again when the Mac comes back online.
- `StreamStall` (TurntableCore) calls a stream stalled when the playback time moves under 0.5 s in 2 s. It never counts another app taking the audio.
- One toast view animates between notices (symbol replace, text crossfade). Each notice can be dismissed until its cause changes.
- Debug flags: `--network good|limited|offline`, `--stall`.
- Checked: 53 unit tests pass (7 new); the Xcode Debug build; live on Amit's hotspot the hotspot notice shows; forced offline and stalled notices render.
- Not checked: a real stall mid-song (how MusicKit reports it), pulling the cable or turning Wi‑Fi off live, the motion between notices.

M1 (2026-11-29, branch `m1-apple-music-playback`; done):
- Signing switched to the team (`Apple Development`, Debug and Release). The development certificate was created through Xcode's automatic signing, with Amit's yes. The Xcode build signs and runs.
- Added the Apple Music usage text, and a debug-only test window (`Playback/MusicKitTest.swift`): Window → Apple Music Test (⇧⌘M) or `--musickit-test`.
- Checked: access allowed, subscription can play the catalog, 40 library albums listed.
- Amit's hands-on check passed (Red Hot Chili Peppers, Greatest Hits, a library album): play, pause, next and previous work.
- Risk 1 answered: MusicKit plays full tracks on macOS. A jump to 314 s of a 329 s track played to its end and the next track started 15 s later.
- Risk 2 answered: a library album's artwork URL uses the `musicKit` scheme, and `URLSession` loads it as a 1200×1200 image. No catalog fallback needed.
- Done: `Playback/AppleMusicPlayback.swift` plays Apple Music albums on the deck through `ApplicationMusicPlayer`. At launch it asks for access, loads up to 100 library albums with their tracks (39 of Amit's 40 have playable tracks), and puts the last record back with no change animation (`TurntableModel.place`). Load record lists them, scrolling, sorted by title. Tracks with no known length are left out.
- Debug builds play the test MP3s instead with `--test-records` (or `--record <folder>`); the unsigned `dev-build.sh` app needs this, since MusicKit refuses it.
- Checked: 46 unit tests pass; the signed build launches with a library album on the platter.
- Amit's hands-on check passed on the deck (2026-11-29): play from the tonearm and the start button, pause, next and previous, a dragged seek, a record change and the cover on the label. M1 is done.

Developer setup (2026-11-29; done, M1 and M6 are unblocked):
- Apple Developer Program active: individual, team ID 4QUY29X9NB, renews 2027-11-30.
- App ID `com.amitka.recordplayer` registered by Amit in the developer portal, with the MusicKit app service on.
- Team set in the Xcode project (`DEVELOPMENT_TEAM`, Debug and Release). Signing is still ad hoc (`CODE_SIGN_IDENTITY = "-"`); M1 switches it to the team.
- Amit's Apple Account added in Xcode → Settings → Accounts.
- `sudo xcodebuild -runFirstLaunch` run by Amit: "Install Succeeded".
- Checked 2026-11-29: the Xcode project build signs with the team and runs.

Label and CPU, second pass (2026-11-29; Amit: the cover was washed out and cut to the circle, and CPU was still about 50% while playing):
- Label: the whole cover now fits inside the circle, its corners on the rim, with a blurred darker copy filling the edge. Before, the circle was cut from the cover's centre, so corner text was lost.
- Label: matte paper (no specular) at brightness 0.65 instead of 0.85. The key lamp's hotspot sits on the label, so covers rendered about 3.5 times too bright and whites clipped. Checked against a test cover's pixel values in the top view; the side and tonearm views look right too.
- CPU: two HUD animations ran for the whole song and redrew the glass panel at the display's rate: the waveform's symbol effect and the progress line's one-second sweep. Both are still now. Measured on the debug build, playing, 20 s each, three runs: old 44, 42, 31%; new 30, 21, 21%.
- Measured, not changed: 30 fps while the record only spins saves about 5 more points; Amit chose to keep 60 fps (2026-11-29). Shadows (5 key lamps) and 4x antialiasing cost under 4 points each.
- Checked: the playback check passes, label swaps included; the signed build shows a library cover whole on the label. Not checked: CPU in the signed build while Apple Music plays.

Heat and CPU (2026-11-26; Amit: the laptop got too hot to hold at over 50% CPU; not committed):
- Cause: `RealityView` redrew 120 times a second for as long as the app was open, playing or not, and with the window covered.
- Done: the paced renderer above. Measured with `top` on the debug build: at rest 0% (was about 50%); playing about 27% (was 50 to 70%); playing with the window covered about 1%.
- Done: `Models/turntable.py` joins parts that never move apart and share a material before export, 216 meshes down to 42. `Plinth`, the feet, `StrobeLamp`, `StrobeDots` and the moving groups keep their names. Renders match the old model.
- Found: the old blur shader no longer compiled on macOS 27, so the tonearm view had been showing no blur. The new pass brings it back.
- Found: camera poses saved from the adjust panel were not applied at launch (they arrived before the scene was built). They are now.
- `--draw-unseen` (debug) keeps drawing behind other windows, for checks from the command line.
- Checked: 46 unit tests pass; side and top views match the old renderer in screen captures; the tonearm view shows the blur; CPU in each state.
- Not checked: pressing the deck's buttons and dragging the tonearm with a real pointer through the new view, GPU load, and the Xcode project build. One at-rest reading of about 27% CPU could not be repeated in a 40-second soak or 15 other launches.
- Not done: the mirrored copy still holds the whole deck. With 42 meshes it costs little, and trimming it to the plinth and feet would break reflections at low camera angles.

M7 so far (2026-11-16; Amit chose "record change only", no picker yet; built by a Sonnet agent, reviewed and re-run by the supervising session; not committed):
- Done: a record can change while the app runs. The arm goes home and the platter brakes, the old record lifts off and fades, the new one drops on with its cover on the label, and the old sound stops. A full change took 1.8 seconds in the check.
- Done: an empty platter. The panel says "No record on the platter", the transport is off, and Load record is the one lit action.
- Done: the last record loaded by hand is restored on launch, with no animation. A first launch loads the first test record.
- Load record opens a short list of three stand-in records cut from the test MP3s ("Test record", "Side B", "Single"), with Remove record. It stands in for the Apple Music picker (M6).
- The player interface gained `load(_:)`, and `Record` an id, so Apple Music fits later. The change's timing is pure logic in TurntableCore (`RecordChange`).
- Debug flags: `--empty`, `--records`, and `--snapshot ... --change lifting|dropping --progress x`.
- Renders: `docs/m7-change-lift-*.png`, `docs/m7-change-drop-*.png`, `docs/m7-empty-*.png`, `docs/m7-hud-empty.png`, `docs/m7-hud-load.png`.
- Checked: 46 unit tests pass; the playback check passes with 16 new record-change checks; stills of the lift, the drop and the empty platter.
- Not checked: how the motion feels in the running app, 60 fps during a change, clicks on the list with a real pointer, the fading record's shadow, the Xcode project build.
- Not done: error states (criterion 17). They need Apple Music.
- Release builds have no player yet, so they would start with an empty platter.

Lighting rework (2026-11-15, after Amit's review; Sonnet agents did the research and the textures, the supervising session did the scene; not committed):
- The deck is lit like a studio product shot: an HDR studio of soft panels drawn in code (a softbox behind, a warm strip on the key side, a cool strip behind), one warm key lamp for the shadows, and a cool rim lamp from behind. All of it is data in `TurntableTheme`.
- Soft shadow edges: RealityKit has no area lights before macOS 27, so the key is five spots spread over the lamp's face.
- The streak on the record is real now: the vinyl is a grooved (anisotropic) material, so the lamps and panels make the streak and it moves with the camera. The painted streak overlay is gone.
- The label is plain lit paper: the unlit glow copy is gone, so it takes light and shadow like the rest. The test covers are one flat colour; their old gradient looked like a shadow turning with the record.
- A soft dark patch on the floor under the deck, and 4x antialiasing.
- Strobe dots, second pass (Amit: the smear looked like "nothing or a stripe"): the dots are always sharp dots. Each row is drawn where the lamp's last flash caught it, so at 33⅓ rpm the 180-dot row stands still and the other three creep; the lamp flashes 100 times a second (50 Hz mains). The smear band and the lamp-only dots are gone.
- The table, third pass (Amit: "lose this walnut texture, use a metallic reflective surface"): dark polished metal. It mirrors the deck: RealityKit cannot reflect objects, so an upside-down copy of the deck's body stands under a partly see-through table. The copy does not move; only the plinth's sides and feet show in it. The table mirrors a dimmer studio of its own, so the reflection reads. The walnut textures and the dark patch under the deck are removed.
- Reflections (Amit: "a more interesting reflection map"): the studio is a photographed 360° image, Poly Haven "Studio Small 08", CC0, in `RecordPlayer/Resources/studio.hdr`. Its white room is darkened in code so only its lamps are mirrored, and it is turned and tipped so they stand where the record and the table show them. The studio drawn in code is removed. RealityKit ignored a rotation of the light itself here, so the image is turned instead.
- HUD redesign (Amit: the bar looked like "just placed something on screen"; a Sonnet agent built it, the supervising session reviewed it and made the track rows clickable):
  - Right (Amit, second pass: playback apart from views, panel top-right at full height, deck pushed left): a full-height glass panel with the cover, title, artist, album, a progress line, transport, the track list (a click plays that track) and a footer (tracks, length, 33⅓ RPM).
  - Bottom: the three views as a strip of thumbnails over the deck's space, real renders in `RecordPlayer/Resources/view-*.png`. Re-render them when the look of the deck changes.
  - The deck is framed left of the panel (`CameraFraming.leavingRoom(left:right:)`). The window's minimum is 1100 × 720. H hides both.
  - Third pass (Amit): the panel and the strip toggle apart. H shows or hides the playback panel, V the views strip; each has its own hide button and its own button to bring it back, and each choice is saved.
  - "Load record" in the panel is a placeholder: it only says that picking arrives with Apple Music (M6).
  - Screenshot: `docs/m5-hud.png`. `docs/m5-hud-min.png` and `docs/m5-hud-hidden.png` show the earlier layout.
  - Not checked: clicks and the tonearm drag between the panels with a real pointer, clicking a track row, the slide animation.
- Renders: `docs/m5-lighting-top.png`, `docs/m5-lighting-side.png`, `docs/m5-lighting-tonearm.png`.
- Checked: 40 unit tests pass; the playback check passes; renders of all three views.
- Not checked: the running app (60 fps with five shadowed lamps, the look with the tonearm blur on, the creeping dots in motion) and the Xcode project build.

M5 so far (built by Sonnet and Opus agents, each task reviewed and re-run by the supervising session; not committed):
- Done: every track carries its album and its cover (`Artwork`: an id and an image that loads when asked, so Apple Music covers fit later). The model gives the current song's cover.
- Test record: the three MP3s have no album tag and no embedded cover, so each gets a generated cover in its own colour with the title on it.
- Done: the label shows the current song's cover, cropped to the disc, with a 0.3-second crossfade. Covers for the current, next and previous tracks are built ahead of time. Renders: `docs/m5-label-top.png`, `docs/m5-label-side.png`, `docs/m5-label-tonearm.png`.
- Label glow: the old glow added a flat grey that washed covers out. It is now an unlit copy of the label over the lit one, so colours stay true. The placeholder label is slightly darker than before.
- Done: the HUD, one floating panel at the bottom: cover, title, artist and album, elapsed and length, previous, play/pause, next, and a Top / Side / Tonearm switch. It replaces the old track line. Screenshots: `docs/m5-hud.png`, `docs/m5-hud-800x500.png`, `docs/m5-hud-hidden.png`.
- Show and hide: key H, the panel's chevron, or a small round button in the bottom-right corner while hidden (it fades when the pointer rests). The choice is remembered.
- While the HUD shows, the deck zooms out a little and moves up, so the panel never covers the plinth, even at 800 × 500. The deck and the panel move together in 0.3 seconds.
- Debug flags: `--hud` and `--no-hud` for one launch; `--snapshot` takes `--track N`.
- Checked: 39 unit tests pass; the playback check passes and now exits non-zero on failure. Label swap after a track change: 0.32 to 0.38 seconds over 13 runs (limit 1 second). A cover never seen before: 0.43 to 0.74 seconds.
- Checked: HUD at 1280 × 800 and 800 × 500, shown and hidden; show/hide and a view change measured from screen recordings.
- Sent back during review: two test covers had the same colour; the first cover of a record was too close to the 1-second limit; the panel was not animating and the debug flags overwrote the saved choice.
- Not checked: clicking the HUD buttons and dragging the tonearm with a real pointer while the HUD shows; the corner button's fade; VoiceOver and Reduce Motion; 60 fps during a label swap; the Xcode project build.
- Open risk for M1: an Apple Music cover comes over the network. The next track's cover is fetched ahead, but the first cover of a newly picked record may take longer than 1 second on a slow connection.

M4 so far:
- Done: three camera views with a 0.9-second glide between them; keys 1, 2 and 3 switch. Renders: `docs/m4-side.png`, `docs/m4-tonearm.png`.
- Side view matches `ref/AT-LP140XP/side-view.png`: 45 degrees up, 25 degrees to the right (Amit's reference, 2026-11-13).
- Tonearm view is a close-up after `ref/AT-LP140XP/tonearm.png` that rides with the headshell, so the needle stays centre frame while it plays. It has a depth-of-field blur: the headshell is sharp, the label and the near edge are soft.
- The blur is the app's own pass over RealityKit's picture (`DepthOfField.swift`). RealityKit does not hand out depth, so the scene's shapes are drawn once more as distances and the blur reads those. It works on macOS 15. It is not in the command-line renders, only in the running app.
- Done: the tonearm and buttons are read through whichever camera is showing, so they work in every view.
- Done: everything specific to the deck (model file, layout, button positions, part names, heights, camera views) is one value, `TurntableSpec`. To add a deck: script it in `Models/`, export a `.usdz`, add one spec to `TurntableSpec.all`.
- Camera adjust panel: press A for sliders on the view being shown (side, height, roll, zoom, shift, blur). Save keeps the pose on this Mac; Reset returns to the deck's own. Saved poses are read back with `defaults read com.amitka.recordplayer.dev`. Screenshot: `docs/m4-adjust-panel.png`.
- Feet: four large round feet under the plinth corners, as in the reference, and the floor sits under them. The model already had small feet, hidden because the floor cut through the plinth.
- Lighting: one key lamp, a spot from the front left that throws the shadows and lights a pool on the floor, with a weak overhead fill and a dimmer room reflection. The streak on the record lies along the line to the lamp. Render: `docs/m4-top.png`.
- Fixed: the blur was rebuilding its shader every frame, which stalled the app; it is now built once.
- Checked: 34 unit tests pass, including camera math against the old top-down maths; renders of all three views; a live view change in the running app; the muted playback check still passes.
- Not checked: dragging the tonearm with a real pointer in the side and tonearm views, how the glide and the following camera feel in motion, and 60 fps with the blur on.
- Not done: a visible control to switch views (it comes with the HUD in M5) and a control to switch decks (Later).

M3 so far:
- Done: a player interface (`RecordPlayback`) with a local-file player behind it; tonearm play, stop and seek; the arm follows the music inward; start/stop, previous and next; space, arrows and media keys; one line of track info under the deck; the arm returns to rest when the record ends. Screenshot: `docs/m3-playing.png`.
- Test record: debug builds bundle the three MP3s in `ref/royality-free-music/` (`scripts/dev-build.sh`). They are not in the Xcode build or the friends' build.
- The start/stop button lifts the needle and sends the arm home (Amit's call, 2026-11-12). Space and the media play/pause key pause in place and resume. With the arm at rest, both play from the first groove.
- The needle plays from exactly where it lands, so dropping it mid-band starts mid-track.
- The strobe dots were first frozen all round at 33⅓ rpm; replaced on 2026-11-15 (see the lighting rework). The platter speed itself is the real 33.3 rpm (measured in the running app).
- Previous restarts the track after 3 seconds, otherwise goes to the one before.
- Checked: 26 unit tests pass (`scripts/test.sh`); a muted headless run (`RecordPlayer --playback-check`) covers play, next, previous, stop/start, tonearm seek and the end of the record; the arm stays within 0.001 of the music's position.
- Not checked: how it sounds, dragging with a real pointer, the media keys, and 60 fps while playing. Amit runs `scripts/dev-build.sh`, then opens `build/dev/RecordPlayer.app`.
- Not checked: the Xcode project build (`sudo xcodebuild -runFirstLaunch` is still needed).
- Left for M1: an Apple Music player behind the same interface. Left for M5: artwork on the label.

## Review
(Filled when the last milestone is done.)
