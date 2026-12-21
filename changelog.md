# Changelog

## Unreleased
- **T53** `feat` Set up the new Look & Feel panel: Theme is now the place the deck stands in (Black Studio, the dark table of 1.1, by default, and Meadow), Skins are the deck's finishes (Black, which was Studio, Midnight, Arctic White, Walnut) and Camera is Top and Side. Picking a theme crossfades to the new place over 0.9 s while the record plays on, and the theme and the skin are saved. The Tonearm and Close-up views are deleted with their keys, menu items and blur. Keys: ⌘1–⌘2 themes, ⌥⌘1–⌥⌘4 skins, 1–2 camera. Checked with the test songs in the running app, both ways and with quick re-picks: no frame of a fade came late, live memory does not grow and CPU is as before; Amit accepted the panel in the signed app.
- **T58** `ux` Correct the deck to the real one: the deck is rebuilt from photos and the manual, tonearm first; the arm lies in its rest and lifts clear before it swings, the blue lamp goes dark when the platter stops, and the camera cards show the new deck. Amit scored it about 85; checked with the tests, the playback check and a real pointer, with CPU level with the old model.
- **T42** dropped: Amit removed it on 2026-12-20; the lighting cards are deleted in the environments work (T50).
- **T18** dropped: Amit removed it on 2026-12-20; the close-up view's CPU cost was not measured again.
- **T2** dropped: Amit removed it on 2026-12-20 until further notice; playback over an iPhone hotspot stays a known limit in `docs/prd.md`.
- **T30** dropped: Amit dropped it on 2026-12-20; the controls were not checked with VoiceOver.
- **T49** `feat` Move the meadow with a breeze: light air moves the plants all the time, very subtly, and twice in a 24 s loop a gust crosses and dies away naturally, whether or not a record plays. With Reduce Motion the meadow stands still. While its window is in view the app now draws 30 frames a second all the time, about 16% of one core on an M5 Pro; covered, it draws nothing. Approved by Amit. Switching Reduce Motion while the app runs was not tried (T57).
- **T48** `ux` Light the deck with the meadow's sun: in the meadow the deck is lit by the same low dawn sun as the grass, through the same leaves that dapple it, in every theme and view. The deck's shadow on the grass is baked, so the arm's moving shadow shows on the deck only. Approved by Amit.
- **T47** `feat` Bring the First Light meadow into the app: the deck stands in a dawn meadow of grasses, clover, daisies and seed heads, drawn as real 3D in real time from one 18 MB file, with the dawn light baked into the plants' colours. Dew is left out. Checked beside the First Light stills in the Top and Side views and approved by Amit.
- **T50** `ux` Remove Lighting from the panel and menu: the Look & Feel panel shows Theme and Camera only, the View menu has no lightings and ⌥⌘1–⌥⌘4 do nothing. The Evening, Daylight and Spotlight lightings are deleted, so the deck has one light setup; a lighting saved earlier is ignored.
- **T46** `chore` Give the scene a slot for environments: the place the deck stands in (its ground, light and movement) is now one unit the scene talks to, and the dark studio table is the first. The studio looks the same in every view, theme and lighting.
- **T45** `ux` Re-render the website's photos and hero loop: the hero loop and the tonearm, label and low-front photos are rendered again in Blender from the current model, with the new needle and labels, in the same framing and lighting.
- **T44** `ux` Update the website for 1.1: the view and theme pictures are rendered from 1.1, the page names version 1.1 instead of early access, and it mentions the four lightings. Checked locally at desktop size and live after deploying.

## 1.1 (2026-12-13)
- **T43** `chore` Release 1.1 to the website: the version is 1.1, published as GitHub release v1.1, which the site's download buttons fetch, and the site names version 1.1.
- **T41** `ux` Draw lighting cards as designed, solid scrolling side panels: the lighting cards are drawn as in the Duet design, both side panels are 90% opaque, and the Look & Feel cards scroll when the window is short.
- **T40** `ux` Rework themes, lighting and their fade: Arctic White keeps its shape instead of washing out; each lighting moves the lamps and has its own mood (warm studio, amber evening with blue dusk, cool window daylight, hard spotlight); changing theme or lighting is a smooth 0.9 s fade with no jump, flash or snap. Reviewed with Fable; checked in renders of every theme under every lighting and in recorded fades.
- **T39** `ux` Make the deck's printed text readable: every label is real lettering in a bold face and a little larger, the ±8 and ±16 keys are printed dark, and the pitch scale's lines are thicker. Midnight's swirls are softer. Checked from the top in all four themes.
- **T38** `ux` Show the markings on Arctic White: the body's text and markings, such as the pitch scale by the slider, are printed in charcoal on that theme so they can be read.
- **T37** `ux` Give each theme a real surface: Studio is textured powder coat, Midnight glossy lacquer with polishing swirls, Arctic White satin enamel, and Walnut real walnut grain, each at real size instead of a flat colour. Checked in the side, top and tonearm views.

## 1.0 (2026-12-13)
- **T27** `ux` Edit the camera views: Amit's saved tonearm view (from the front left, low, light blur) and close-up blur are now the defaults, and the four camera cards in Look & Feel were rendered again from them and the new needle.
- **T36** `ux` Show the needle touching the record: the cartridge moved back on the headshell so a bright cantilever is seen angling down into the groove. Checked in the tonearm, side and top views. The arm's shadow is left to the lamps, where it is faint on black vinyl.
- **T35** `ux` Fix tonearm camera and needle: the tonearm view holds still over the middle of the grooves with the needle kept in focus, and the cartridge now sits 1.8 mm over the vinyl with a cantilever into the groove, so it no longer looks like it floats. Checked in the tonearm, side and close-up views.
- **T34** `ux` Build the panel issue designs: the Music Library's loading, empty and problem states and the empty player now match the Duet frames 2.1–5.7, with actions as links in the second line and a generic vinyl cover. Each state was captured from the debug build, and the two "pick" links were clicked.
- **T11** `chore` Check network notices on real stall: with the cable out for 2 minutes during a song (2026-12-13), the offline alert came in and Back online followed; the song played on from Apple's buffer, so no mid-song stall showed. A track change offline left the deck stuck, fixed in T32.
- **T8** `chore` Check search speed and failure messages: a search with the cable out failed at once and showed the panel's message, and the results came back on their own after reconnecting (2026-12-13). The no-subscription check is parked as T33.
- **T32** `bug` Stop the deck loading for ever offline: a start made offline is refused at once with the offline alert (12 tries in the cable-out check, none hung), a hanging load gives up after 20 s, and offline the music panel says "No music found" with Check again.
- **T12** `chore` Check deck buttons, tonearm drag and GPU: build 107 in front on a 27-inch display, 2026-12-13. Whole-Mac GPU was 24% with the app closed, 28% with the deck at rest and 48% while playing (top view, 30 fps); the app's CPU was 0% at rest and 11% while playing. The buttons and the drag were checked on 2026-12-08.
- **T31** `bug` Stop the first media key opening Music: at launch the play key went to the Music app; the app now claims the keys once a record is on the platter. Play, next, previous, pause and resume were each checked with real keys.
- **T29** `feat` Snap the tonearm to tracks: a needle dropped within 3 mm of a gap settles into it and plays that track from its start.
- **T28** `bug` Fix media keys and play/pause: the deck follows the media keys, which reach Apple Music's player service rather than the app, and pausing sends the arm home, playing again from the same place.
- **T13** `chore` Check media keys, frame rate and access: the tonearm drag and the smoothness are fine (Amit, 2026-12-13); the media keys failed (T28), snapping to tracks is T29, and VoiceOver is parked as T30.
- **T25** `ux` Design the system notices: every alert is now a glass pill with a tinted icon, a bold title and a plain second line, with Try again, Open Music or Open Settings when a song stops; Amit approved the design in Duet.
- **T20** `ux` Speed up first catalog track start: play and a picked track now load first with the track's dot blinking and the deck still; once ready the platter spins up, the arm lowers and the sound starts as the needle lands.
- **T26** `chore` Add known limits to the PRD: a Known limits section, starting with playback over an iPhone hotspot.
- **T24** `chore` Trim the mirrored copy: the reflection leaves out the 18 parts that sit on the plinth; snapshots of all three views look the same.
- **T19** `bug` Check tonearm drop near record edge: a drop on the 4 mm rim outside the lead-in sent the arm home; it now lands in the lead-in and plays.
- **T9** `chore` Try onboarding push animation: Amit saw the push; the cover lagged and did not fade with the panel, now it moves and fades as one piece (60 fps frames, 2026-12-13).
- **T10** `chore` Check theme fade with Reduce Motion: with Reduce Motion on, Midnight to Arctic White crossfaded in place over about 0.6 s with nothing moving (2026-12-12).
- **T5** `feat` Add lighting presets for Look & Feel: Studio, Evening, Daylight and Spotlight, a choice apart from the theme (⌥⌘1–⌥⌘4), faded like the theme.
- **T6** `feat` Add Arctic White and Walnut themes: both are in the Look & Feel panel and the View menu (⌘3, ⌘4) and refinish the plinth.
- **T3** `ux` Speed up first cover fetch: the label shows the cover already held from the search row at once (0.03 s with every fetch delayed 1.5 s), then fades to 512 px and 2048 px.
- **T4** `ux` Merge sign-in and subscription steps: onboarding is two steps, allow access then an Apple Music account with a subscription.
- **T17** dropped: Amit deleted it on 2026-12-12; the build is public at record-player.amitkap.com instead of sent to one friend.
- **T16** `chore` Check M7 record change and states: Amit checked criteria 12 and 17; M7 passes (2026-12-12).
- **T15** `chore` Check M5 HUD and artwork: Amit checked criteria 10, 20 and 21; M5 passes (2026-12-12).
- **T14** `chore` Check M4 camera views and deck: Amit checked criteria 18 and 19; M4 passes (2026-12-12).
- **T7** `chore` Check Browse screen with real pointer: Amit heard a catalog album play from the Browse screen (2026-12-12).
- **T1** `chore` Set up the project: done before the move to this layout, with native Swift, SwiftUI, MusicKit and RealityKit and `scripts/test.sh` as the check.
