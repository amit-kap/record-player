# Record Player: changelog
Finished work, newest first. Agents add to it and search it; they never read it whole. New lines go under **Unreleased**, one line each.

## Unreleased
- **P2** `bug` Handle Wasting Light tracks without catalog match: closed, no longer applies. It came from playing library albums, and the app is catalog only since 2026-11-30 (hard rule 1); the catalog *Wasting Light* has 11 tracks that all play (tracks 1, 9 and 10 checked 2026-12-08).
- **Menu bar** `ux` File > Search Apple Music (⌘F), a Controls menu (play, next, previous), View with the panels, camera views and themes, and Help with the website and feedback links; no New Window or tabs, and Escape leaves the search field. DECISIONS 73
- **App name in two words** `ux` The menu bar and the About box say "Record Player" instead of "RecordPlayer". DECISIONS 72

## 0.3.0 (2026-12-08)
- **B1** `feat` Show version and build in the app: the About box shows "Version 0.2 (build N)", N being the commit count on `main` stamped into Info.plist at build time by Xcode and `scripts/dev-build.sh`. DECISIONS 71
- **V3** `chore` Check signed build CPU during playback: the notarized 0.2.0 build holds 19% CPU playing Apple Music in the top view with the window in front (20 s with `top`; debug build 25%), 31% in the close-up view.
- **Landing page llms.txt** `chore` record-player.amitkap.com/llms.txt describes Record Player for agents. (`landing/v3/llms.txt`)
- **Landing page robots.txt and sitemap** `chore` record-player.amitkap.com serves its own `robots.txt` (with the sitemap) and a `sitemap.xml`. (`landing/v3/`)
- **Landing page analytics** `chore` The landing page counts visits and clicks with Umami (shared site ID with amitkap.com, limited to record-player.amitkap.com), with `rp-download-nav|hero|bottom|footer` and `rp-feedback` click events.
- **README and repo image** `chore` The README matches the 0.2 early-access state (catalog only, download and site links, release and site scripts), with a repo image after landing v3's hero (the deck rendered on a transparent background, `HERO_TRANSPARENT=1` in `Models/render_hero.py`); `scripts/render-repo-image.sh` renders it and the 1280×640 GitHub social preview.
- **Site deploy and GitHub releases** `chore` The landing page is live at record-player.amitkap.com (Cloudflare Workers static assets, `scripts/deploy-site.sh`); `scripts/release.sh --publish` posts the notarized DMG as a GitHub release, and the download buttons fetch the newest one. v0.2.0 published. DECISIONS 70
- **Launch loader and deck reveal** `ux` A cold launch shows a thin progress bar with a running percentage (scene build steps, then the dressed record) where the deck will be; at 100% the deck fades up as its camera glides in, instead of popping on screen. Reduce Motion crossfades. DECISIONS 69
- **Connect flow: panel always open, cover pushes in** `ux` While Apple Music is not connected the playback panel always opens with the steps; after access is allowed the last record and its cover load while the ticks show, so the controls push in whole; if the cover takes more than 2 s they come anyway and the cover fades in when it lands.
- **Look & Feel panel motion and icon** `ux` The left panel slides in and out as one clipped piece like the playback panel (shared `hudPanelShape()`, non-lazy card grid), and its button is `slider.vertical.3` instead of the palette.
- **Look & Feel panel** `feat` A full-height left panel (L or the palette button) with theme cards (Studio, Midnight; ⌘1–⌘2) and camera view cards (1–4, with the new Close-up view), a 0.6 s theme fade and a saved choice; the views strip and V are removed. #10 · DECISIONS 65–68
- **Network and stream notices** `feat` One live toast at the top of the deck shows a refused play, offline, a stalled stream, a hotspot or limited connection, or "Back online", driven by `NetworkStatus` and `StreamStall`, with debug flags `--network good|limited|offline` and `--stall`. #9 · DECISIONS 63–64
- **Search states animation and softer list rows** `ux` Rows share one soft `HUDListRow` style, and the loading note and the no-results mark (`HUDNoteLoader`, `HUDSearchMark`) animate. #8 · DECISIONS 60–61
- **Music Library and Player screen polish** `ux` The panel button is a music note, the cover slides in with the panel, "Artist · Genre · Year" sits under the title, the screens slide as one row, and the 33⅓ RPM label is gone. #8 · DECISIONS 58–59
- **Browse and Player screens** `feat` The record picker is replaced by an Apple Music catalog-only Browse screen (search plus Recents) and a Player screen, in `HUDSearchPanel.swift` and `HUDDetailPanel.swift`. #8 · DECISIONS 49–52
- **Hotspot pause record** `chore` Documents why Apple Music playback pauses on an iPhone hotspot (HE-AAC `pach` stream, 708 decode errors) and that it plays cleanly on home Wi-Fi. 57f8c5e · DECISIONS 53–54

## 0.2.0 (build 2) (2026-11-30)
- **Apple Music onboarding** `feat` New users get numbered steps 1–3 in the playback panel (`AppleMusicConnection`, `ConnectionPanel`) with App menu → Disconnect Apple Music…, and the last record is restored only once connected; tested on Amit's Mac for access allowed, denied and changed in System Settings. #7 · DECISIONS 55–57
- **v2 launch page** `chore` Adds the launch page for the friends' build. 18e7b06
- **Landing page rename** `chore` Renames the landing page to Record Player and adds its icon. b8550c8
- **Version bump** `chore` Bumps the app to 0.2.0 (build 2). 6d976b2

## 2026-11-29
- **Friends' build name and minimum macOS** `chore` Records the name Record Player and macOS 15 as the minimum. #6 · DECISIONS 48
- **Friends' build** `feat` Release builds use the hardened runtime, and `scripts/release.sh` archives, exports with Developer ID, makes the DMG, notarizes, staples and runs the Gatekeeper check (Apple accepted `RecordPlayer-0.1.0.dmg`, about 5 minutes). #5 · DECISIONS 45–47
- **MediaKeys capture warning** `bug` Fixes a capture warning in `MediaKeys.swift`. #5
- **Record picker (M6)** `feat` Load record opens a picker of library albums and playlists with covers, searches library and Apple Music, and loads a picked record's tracks onto the platter via `RecordSource`. #4 · DECISIONS 36, 40
- **Library albums stream through Apple Music** `bug` Library albums play as their Apple Music catalog albums from the chosen song, which avoids the redownload refusal (error 3048) that blocked purchased albums such as *Wasting Light*. #4 · DECISIONS 36–37
- **Needle waits for the sound** `bug` The needle holds its place until the music sounds, and after 30 seconds of silence the deck stops and says so, instead of looping at the first groove. #4 · DECISIONS 38
- **Playback refusal toast** `feat` When Apple Music refuses to play, the arm goes home, the deck stops and a toast over the deck says why, with Try again (`docs/m6-toast.png`). #4 · DECISIONS 39, 41
- **Playing track row indicator** `ux` The playing row shows a blinking dot while the sound loads, then three moving bars that stand still with Reduce Motion. #4 · DECISIONS 44
- **Views strip hidden by default** `ux` The views strip starts hidden and V shows it. #4 · DECISIONS 42
- **Frame rate pacing** `chore` The deck draws 30 fps while the record only spins and 60 fps while something moves fast, cutting playing CPU from 37% to 25%. #4 · DECISIONS 43
- **Label shows the whole cover** `ux` The whole cover fits inside the circle with a blurred darker copy at the edge, on matte paper at brightness 0.65 so covers keep true colours. #3 · DECISIONS 33
- **Still HUD animations** `chore` The waveform symbol effect and the progress line's sweep no longer redraw the glass panel every frame, cutting playing CPU from 44, 42, 31% to 30, 21, 21%. #3 · DECISIONS 34
- **Apple Music playback (M1)** `feat` `AppleMusicPlayback.swift` plays Apple Music albums on the deck through `ApplicationMusicPlayer`, loads up to 100 library albums at launch and restores the last record without a change animation. #2 · DECISIONS 30–32
- **Apple Music test window** `chore` A debug-only window (Window → Apple Music Test, ⇧⌘M, or `--musickit-test`) checks access, subscription and library albums. #2 · DECISIONS 32
- **Apple TV plan and developer setup record** `chore` Records the Apple TV plan and the finished developer setup (team 4QUY29X9NB, App ID `com.amitka.recordplayer`). 9798a1e

## 2026-11-28
- **App icon** `feat` Uses the Gloss design as the app icon (the "D Gloss" icon). 2682ac4
- **Icon directions** `chore` Adds four app icon directions as SVGs. d8a9350

## 2026-11-26
- **Paced drawing** `bug` Replaces `RealityView` with `RealityRenderer` in a self-paced Metal view (`DeckRenderView`), and joins static model meshes (216 down to 42), so the app no longer runs hot: 0% at rest and about 27% playing. 927e249 · DECISIONS 27–28
- **Blur shader fixed** `bug` The tonearm view's blur works again, since the old shader no longer compiled on macOS 27. 927e249
- **Saved camera poses applied at launch** `bug` Poses saved from the adjust panel now apply at launch instead of arriving before the scene was built. 927e249
- **Landing page for the coming-soon state** `chore` Reworks the landing page for the coming-soon state. 1250945

## 2026-11-25
- **Landing page dust, sample and larger deck** `feat` Adds lamp-light dust, a sample to play and a larger deck on wide screens. 2bed43e
- **Landing page stone table** `ux` Puts the landing page on a stone table with a spinning label. b6becaa
- **Turntable landing page** `feat` Adds the Turntable landing page. b40f866

## 2026-11-16
- **Record change (M7)** `feat` A record can change while the app runs (arm home, platter brakes, old record lifts and fades, new one drops on with its cover; 1.8 s in the check), with an empty platter, a restored last record and three stand-in test records, via `RecordChange` and `load(_:)`. #1 · DECISIONS 24–26

## 2026-11-15
- **Studio lighting and reflections** `ux` The deck is lit like a studio product shot with an HDR studio (`studio.hdr`, Poly Haven CC0), one warm key lamp as five spots, a rim lamp, a grooved anisotropic vinyl, a dark polished metal table and plain lit paper for the label. #1 · DECISIONS 15–20
- **Strobe dots, second pass** `ux` The dots are always sharp, each row drawn where the 100 Hz lamp flash catches it, so at 33⅓ rpm the 180-dot row stands still and the others creep. #1 · DECISIONS 18
- **HUD redesign** `ux` The bottom bar is replaced by a full-height glass panel on the right (cover, title, artist, album, progress line, transport, clickable track list, footer) plus a bottom views strip of real renders, with H and V toggling each (`docs/m5-hud.png`). #1 · DECISIONS 21–22
- **Song artwork on the label (M5)** `feat` Every track carries its album and cover (`Artwork`), and the label shows the current song's cover with a 0.3 s crossfade (0.32 to 0.38 s over 13 runs, limit 1 s), with the next and previous covers built ahead. #1 · DECISIONS 12–13
- **HUD (M5)** `feat` One floating panel with cover, title, artist and album, elapsed and length, transport and a Top / Side / Tonearm switch, shown or hidden with H or its button, remembered, with the deck zooming out to make room. #1 · DECISIONS 14
- **Label glow fix** `bug` The glow is now an unlit copy of the label over the lit one, so covers keep true colours instead of washing out. #1 · DECISIONS 17
- **Playback (M3)** `feat` A player interface (`RecordPlayback`) with a local-file player behind it, tonearm play, stop and seek, the arm following the music, start/stop, previous and next, space, arrows and media keys, and the arm returning to rest at the end (`docs/m3-playing.png`). #1 · DECISIONS 1–3
- **Camera views (M4)** `feat` Three camera views (top, side, tonearm) with a 0.9-second glide and keys 1, 2 and 3, plus the tonearm view's depth-of-field blur (`DepthOfField.swift`) and the camera adjust panel on key A. #1 · DECISIONS 5–9
- **Model-ready deck (M4)** `chore` Everything specific to the deck is one value, `TurntableSpec`, so a new deck is a model script, a `.usdz` and one spec. #1 · DECISIONS 8
- **Feet and key lamp** `ux` Four large round feet under the plinth corners and one key lamp from the front left with shadows (`docs/m4-top.png`). #1 · DECISIONS 10–11
- **Blur shader built once** `bug` The depth-of-field blur no longer rebuilds its shader every frame, which stalled the app. #1

## 2026-11-12
- **Untrack Python bytecode** `chore` Ignores `__pycache__` and stops tracking Python bytecode. 5f88721
- **Turntable scene (M2)** `feat` A scene with a Blender-scripted model (`Models/turntable.py`, `scripts/build-model.sh`, `Turntable.usdz`) after the Audio-Technica AT-LP140XP, with no branding. 3dac6d3

## 2026-11-11
- **Initial commit** `chore` Adds the concept and the visual reference. 9840194
