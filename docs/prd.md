# record-player: product brief

## User and problem
AMIT SAYS: a desktop music player connected to your Apple Music sub. The entire app is a top-view 3D record player the user controls: load a new record, play, stop and more.

Users: Amit and a few friends, each on their own Mac with their own Apple Music subscription.

## First-version outcome
A Mac app where you pick an album or playlist from Apple Music, it drops onto a 3D turntable, and you play it by dragging the tonearm or pressing buttons.

## Main flow
1. Open the app. On first run, allow access to Apple Music.
2. See the turntable from above, with an empty platter.
3. Open the record picker: your library shelf, or search the Apple Music catalog.
4. Pick an album or playlist. The record drops onto the platter with its artwork on the label.
5. Drag the tonearm onto the record, or press play. The platter spins up and music starts.
6. The tonearm moves inward as the record plays. Drag it to another track band to jump there.
7. Use prev, play/pause and next, or lift the tonearm to stop.
8. Pick another record. The old one lifts off and the new one drops on.

## Included
- macOS only, native Swift, one resizable window that also goes full screen.
- Apple Music sign-in and playback of full tracks.
- A record is an album or a playlist.
- Record picker: library albums and playlists, plus catalog search.
- Real-time 3D turntable that mimics a real record player: plinth, platter with strobe dots, record, label, tonearm, buttons, status light.
- Camera views (added 2026-11-13): the user switches between good-looking angles: top, and side at 45 degrees. The close-ups on the tonearm and the label were removed 2026-12-21 (Amit).
- One turntable model, with the code prepared for more (2026-11-13): everything specific to a deck sits in one description, so a new model is a model file plus data.
- HUD (added 2026-11-13): an overlay the user can show or hide, with the music that is playing and playback controls.
- Artwork on the record label. It changes with each song to that song's album cover (added 2026-11-13).
- Tonearm: drag to play, drag to seek between tracks, lift to stop. It tracks playback progress.
- Buttons: start/stop, previous and next, as physical buttons on the plinth like a real record player. Keyboard: space, left and right arrows, and the Mac media keys.
- Track title, album, artist and elapsed time.
- Platter spin-up and slow-down on play and stop.
- Record change animation.
- Dark theme, like the reference image.
- A signed and notarized build friends can open.
- Look & Feel (set up anew 2026-12-21; first added 2026-12-12): the Look & Feel panel (L) has three card sections, Theme, Skins and Camera, each card with a picture, its name, a tick and its key. The panel is 90% opaque, as is the playback panel, and its cards scroll under its header when the window is too short. **Themes** are the places the deck stands in (see The place): Studio, chosen on a fresh start, Meadow, and since 2026-12-23 Shallow Creek and Lava Veins. Picking one moves the deck there: the new place is made ready while the deck carries on in the old one, then one crossfades into the other over 0.9 s, the record still turning (the same with Reduce Motion, since nothing in the picture moves). A pick made meanwhile waits its turn. **Skins** are the deck's finishes: Black, chosen on a fresh start (called Studio up to 1.1: textured powder-coat plinth, which reads as charcoal in the Studio theme and as black in the Meadow), Midnight (glossy black lacquer plinth, polished flat, with faint swirls), Arctic White (satin white enamel plinth, its printed text and markings in charcoal so they read on white) and Walnut (oiled walnut plinth with real grain); each body carries its surface at real size, so it reads as a material, not a colour fill. Any skin goes with any theme. Picking one fades the finishes over 0.9 s: a new surface fades in over the old one, and a pick made during a fade waits for it to finish (which then hurries) instead of cutting it. Arctic White is shot a little darker, so the white holds its shape instead of clipping. **Camera** is Top, chosen on a fresh start, and Side, which has the deck in the middle of the picture (Amit, 2026-12-22: "view 2 should be moved a bit so the player is centered in frame"). The theme, the skin and the camera view are saved, as is the last album (Amit, 2026-12-23: "it should remember the last setup nad the last album"). With nothing saved the app always opens in Studio, Black and Top (Amit, 2026-12-23: "the studio black top are the default ALWAYS"), in a 16:9 window of 1360 × 765 points (Amit, 2026-12-23: "make the default aspect 16:9"); after that macOS brings back the size the window was left at. There is one light setup per place, and the user does not pick a lighting (Amit, 2026-12-16: "just keep a single light setup for each theme"). Acceptance: the panel shows Theme, Skins and Camera and the View menu the same three; pick each in the panel or the menu and the deck changes without a jump, also while a record plays; quit and open again, and the theme, the skin, the camera view and the last album are as they were; with nothing saved, the app opens in Studio with the Black skin in the Top view.
- The place (added 2026-12-16; a choice since 2026-12-21): **Studio** (set up anew 2026-12-21, from a picture Amit found the most appealing; before that the dark polished table of 1.1) is a matte dark sweep that fades to black behind the deck, under one large soft light from the back left. The deck stands in its own soft shadow, its front stays readable, nothing mirrors it, and the brightest things in the picture are its own metal, dots and lamp. The backdrop fills a window of any shape. Nothing in it moves, so a resting deck draws nothing. In **Meadow** the deck stands in First Light, a meadow at dawn: real 3D fescue, white clover, daisies and grasses in seed on damp earth, lit by a low sun from the left, with the deck's shadow lying on the grass. The deck is lit by that same sun in every skin: warm light from the left broken into soft patches by leaves out of frame, long shadows from the arm and the platter, and cool sky filling the shade. The meadow fills the frame in every camera view at any window shape up to 21:9. Wind moves it (added 2026-12-16): light air never stops, so every grass, flower and clover sways a little all the time, very subtly, and twice in a 24 s loop a gust crosses the meadow from the left, the first stronger than the second. A gust pushes each plant over as it arrives and shakes it; then the plant comes back as the wind dies away, with a slight wobble of its own, into the light air. No plant comes to a stop and no two come back alike (Amit, 2026-12-16: "the grass should contantly move slightly very subtle movemnt - every so and so a wind gust arrives - now when the wind gust is over the grass returns still with an ease so it looks mechanic"). It moves whether or not a record plays (Amit, 2026-12-15: "it should move always regardeless if the player in playing or not"). With Reduce Motion the meadow stands still. Because the meadow always moves, in it the app draws 30 frames a second whenever its window is in view, also while nothing plays; while the window is covered it draws nothing. In **Shallow Creek** (added 2026-12-23) the deck stands dry on a slab of pale granite that slopes gently into a shallow creek, in low warm sun that falls in patches through a tree out of frame. A tuft of grass grows in a crack behind the deck, and nothing loose lies on the stone (three fallen leaves were removed: "its looks so 3D", Amit, 2026-12-23). The water lies along the bottom of the Top view and in the lower left of the Side view. It runs slowly all the time: clear, amber over the shallows and dark green where it is deeper, with the sun's light gathered in moving lines on its bed, the sky mirrored between dark branches and drawn out along the current, and a dark wet rim where it laps the stone; no round ripples and no foam. The soft shade of the leaves sways on the stone, the water and the deck together. In **Lava Veins** (added 2026-12-23) the deck stands at dusk on dark, cracked basalt, taken from the picture Amit chose. Lava runs in two cracks, the main one down the left and a thin one across the top right; it never rings the deck and stays 5 cm away from it, and the rock in front is cold. It is a thick liquid that drifts down its crack all the time ("we need to see the lava flowing in the viens", Amit, 2026-12-22), quicker where the crack is narrow, with plates of dark crust drifting on it, split by bright seams that open and close, and its glow rises and sinks on the banks and on the deck's left side. Both places fill the frame in both camera views at any window shape up to 21:9; in a very tall window Lava Veins fades to black at the top and bottom. Both move, rest and stand still as the meadow does.
- Menu bar (added 2026-12-08): File > Search Apple Music (⌘F) opens the panel on the search with its field focused, and Escape leaves the field; Controls holds Play/Pause (space), Next (→) and Previous (←); View holds Show/Hide Playback (H), Show/Hide Look & Feel (L), the camera views (1–2), the themes (⌘1–⌘4) and the skins (⌥⌘1–⌥⌘4); Help links to the website and the feedback form. One window: no New Window or tabs, and closing it quits.
- The About box shows the version and build, for example "Version 0.2 (build 67)" (added 2026-12-08). The build is the commit count on `main` at build time.

## Excluded
- Windows, browser and iOS versions.
- Mini player and menu bar item.
- Songs and radio stations as records.
- Editing playlists or the library.
- Mac App Store release.

## Known limits
What v1 ships with on purpose. A limit with a fix in mind also has a parked item in the backlog.
- **Playback over an iPhone hotspot:** songs may pause or skip. macOS reports a hotspot as a limited connection, and Apple's player then picks a stream it fails to decode (decision 53); MusicKit offers no way to pick another. The app shows a notice that songs may pause or skip there. The only fix known is playing through the Music app; no item is kept for it (accepted by Amit on 2026-12-13, removed from the backlog on 2026-12-20 until further notice).
- **The moving places on older Macs:** Meadow, Shallow Creek and Lava Veins always move, and were measured only on an M5 Pro, where they hold 30 frames a second at under 20% of one core with a record playing and the playback panel hidden. On an older Mac, most of all an Intel one, they may move less smoothly or use more of the processor. Studio, which the app opens in, stands still and draws nothing at rest. The app does not switch to a lighter version by itself; the measuring is parked as T51 (accepted by Amit on 2026-12-23).

## Later
- Switching between 3 to 4 turntable models. Amit provides the list later.
- More themes (warm hi-fi, light minimal) with a theme switch. Done: see Look & Feel below.
- Needle-drop and crackle sounds.
- Dragging the record to scrub.
- A more detailed turntable model.
- Apple TV app, paid on the App Store (added 2026-11-29). Researched as a commercial idea after the desktop version ships.

## Acceptance criteria
1. **Sign-in:** on first run the app asks for Apple Music access; after allowing it, the picker shows library content. While Apple Music is not connected, the playback panel always opens with two steps, even if it was hidden: allow access, then sign in with an Apple Music subscription. Not signed in and signed in without a subscription are one step, because macOS does not tell them apart; it asks for an Apple Music account with an active subscription and moves on by itself once there is one (merged 2026-12-12). After the last step, the controls push in with the last record and its cover already in place (added 2026-12-06).
2. **Playback:** a full track from an Apple Music subscription plays to the end, not a 30-second preview.
3. **Library:** the picker lists library albums and playlists with artwork.
4. **Search:** typing a query returns catalog albums and playlists within 2 seconds on a normal connection.
5. **Load:** picking a record puts it on the platter with its artwork on the label.
6. **Tonearm play:** dropping the tonearm on the record starts playback; lifting it off stops playback. A drop on the bare rim outside the first groove slides into the first groove and plays (added 2026-12-13).
7. **Tonearm seek:** dropping the tonearm on track band N starts track N. A drop within 3 mm of a gap settles into it and plays that track from its start (added 2026-12-13).
8. **Progress:** the tonearm position matches the elapsed share of the record to within one track band.
9. **Buttons and keys:** prev, play/pause and next work from the buttons, the keyboard and the media keys. The deck follows the media keys and Control Center, and the Music app never answers them while a record is on the platter. Pausing lifts the needle and sends the arm home; playing again swings it back to where it stopped (Amit, 2026-12-13). At home the arm lies in its rest: it rises clear before it swings out and settles only once it is back over the rest, so no part passes through another (2026-12-21). The blue lamp by the platter is lit only while the platter turns.
10. **Track info:** title, album, artist and elapsed time update within 1 second of a track change.
11. **Spin:** the platter spins only while music plays, and eases in and out.
12. **Record change:** loading a new record animates the old one off and the new one on, and stops the old audio.
13. **Window:** the turntable stays fully visible and centred at any window size down to 800 × 500.
14. **Frame rate:** the scene holds 60 fps on Amit's Mac while playing.
15. **Friends' build:** the app opens on another Mac with no Gatekeeper warning.
16. **Empty states:** an empty platter invites picking a record; an empty library points to search; a search with no results says so. With nothing on the platter the player shows a slashed record, "No record on the platter" and a "Pick an album" link, with no controls or tracks; a record without a cover shows a generic vinyl cover (Amit, 2026-12-13).
17. **Error states:** no account or subscription, access denied and offline each show one plain message and a way to retry. The top alert speaks of the connection; the music panel speaks only of music, so offline it says "No music found" with Check again (Amit, 2026-12-13). Every panel issue, empty state and load is one column: an icon, a short title, and one line on how to fix it whose action is a link inside it ("Try again in a moment."). An album that can't be opened replaces the list and shows its cover in place of the icon, with "Pick another album" to go back. The designs are frames 2.1–5.7 on the Music panel page of the Record Player Duet file. A start made offline fails at once, and a load that hangs gives up after 20 seconds; the deck never loads for ever.
18. **Views:** the user switches between the camera views (top, 45-degree side); the change is smooth and playback carries on. Every view holds still. The needle is seen touching the record: the cartridge hangs about 1 mm over the vinyl, and a thin bright cantilever, seen in front of the cartridge, runs down into the groove. Shadows come only from the lamps; on the black, glossy vinyl the arm's shadow is faint, as on a real deck.
19. **Model-ready:** the deck's layout, controls, part names and camera views come from one description; no other code names the AT-LP140XP.
20. **HUD:** one action shows or hides the HUD; it shows the current song and its play/pause, previous and next controls work. Both side panels close with the same X in their top right corner, in every screen of theirs; the round buttons that open them keep an icon each, sliders for Look & Feel and a note for Playback (Amit, 2026-12-23).
21. **Song artwork:** when a new song starts, the label shows that song's album cover within 1 second, also on a slow connection: a newly picked record's cover shows first from the picture already loaded (the search row's) or a small fetch of about 512 px, started the moment it is picked, and the sharp one fades in after.
22. **Launch reveal (added 2026-12-06):** while the deck is being built, a thin progress bar with a percentage shows where the deck will be (after a 0.25 s wait, so a quick launch never flashes it). The deck appears only once its record and label are ready (or after 1.5 s), fading up while the camera glides in; it never pops in. With Reduce Motion it only crossfades. Nothing animates once it is shown.
23. **Start order (added 2026-12-13):** pressing play or picking a track first gets the sound ready while that track's dot blinks in the list and nothing on the deck moves (a playing record goes quiet and its needle lifts in place). Once the sound is ready, the platter spins up and the arm swings over and lowers, the sound starts as the needle lands, and the dot turns into the playing bars. No time is set for the loading: it takes as long as Apple Music takes (Amit). Dropping the arm by hand still plays from where it lands.
24. **Alerts (added 2026-12-13, Amit approved the design):** every alert is a small glass pill at the top of the window, over the deck: a tinted icon, a bold title saying what happened and a second line saying what it means or what to do. Amber means it may get worse (hotspot, waiting for Apple Music), red means something stopped (no internet, a song that couldn't play), green means it's fixed (internet back). Connection alerts carry only a close button and go away with their cause; a stopped song carries its fix: Try again, Open Music (no subscription) or Open Settings (no access). The system's own words show on hover. The wording is the Notices page in the Record Player Duet file.
25. **Meadow (added 2026-12-16):** in the Top and Side views the app's meadow matches the First Light stills (`docs/renders/grass-morning`) in layout, colour and light, and no view shows the meadow's edge in a window up to 21:9.
26. **Deck in the meadow (added 2026-12-16):** in both views and all four skins the deck reads as lit by the meadow's sun: its shadows fall the way the grass's do, and no skin clips to white.
27. **Wind (added 2026-12-16):** the meadow never stands still: it sways very subtly all the time and a gust crosses it twice every 24 s; after a gust the plants come back naturally, not with an ease to a stop; the loop has no visible seam; with Reduce Motion the meadow never moves; and with the window covered the app draws nothing.
28. **Shallow Creek (added 2026-12-23):** in the Top and Side views the app's creek has the layout of the stills Amit closed (`docs/renders/shallow-creek/06-creek-shallow-*.jpg`) and the colour and light of the picture he chose (`docs/renders/shallow-creek/refs/gemini-6-granite-CHOSEN.webp`): the deck stands dry, with water at the bottom of both views, and no view shows the place's edge in a window up to 21:9.
29. **Lava Veins (added 2026-12-23):** in the Side view the app's ground matches the picture Amit chose (`Models/places/lava_ground.jpg`) in rock, cracks and lava, the Top view shows the same place from above, and no view shows the place's edge in a window up to 21:9.
30. **Deck and movement in both (added 2026-12-23):** in both views and all four skins the deck reads as lit by the place, and no skin clips to white; the water and the lava never stop and show no jump or seam; with Reduce Motion nothing in them moves; and with the window covered the app draws nothing.

## Budget and success test
Budget: 27 working days. The default was 4 weeks; on 2026-11-13 Amit made camera views, the HUD and song artwork mandatory for the first version, which adds 7 days.

Success test: after two weeks of use, Amit still opens record-player instead of the Music app to play an album, and at least one friend has installed it.

## Open
None. Decided 2026-11-29: the app is named "Record Player" with the D Gloss icon (chosen 2026-11-28), and the minimum is macOS 15.
