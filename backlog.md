## Inbox

- **T55** `ux` **Match the website to the new panel**

  The website names the four lightings, the four camera views and Studio as a theme. It says "four lightings to set the mood" and "four lightings with smooth changes between them" (`landing/v3/index.html`, the Look section and the third answer). The app on the `environments` line has one light setup since T50, and the new Look & Feel panel (T53) has themes, skins and two views, so the text is wrong once that line ships.

  Done when: the website names the themes, skins and views the app has, and Amit has agreed the new wording.

- **T56** `chore` **Speed up blurred views at 5K**

  Noticed while measuring for T51: at 5120×2880 on the M5 Pro the Tonearm and Close-up views take 21 to 25 ms a frame, in the meadow and on the studio table of 1.1 alike, so they reach 40 to 46 frames a second where the app asks for 60 while something moves fast. The Top and Side views take 8 to 10 ms. The blur is the cost.

  Done when: Tonearm and Close-up hold 60 frames a second at 5120×2880 on the M5 Pro, measured with `RecordPlayer --measure --size 5120x2880`.

- **T57** `chore` **Check Reduce Motion switched while running**

  Noticed while landing T49: the meadow stands still when the app starts with Reduce Motion on (checked with the still tool's flag), but switching Reduce Motion in System Settings while the app runs was not tried.

  Done when: with the app open in the meadow, turning Reduce Motion on makes the plants stand still and turning it off starts them again.

- **T59** `feat` **Change the speed with the pitch fader**

  Amit: "i want the fader to move interactive - user can drag it up down". Dragging the cap changes the speed of the record and the music together by up to 8% either way, as on the real deck, and the cap clicks into the centre, which is normal speed. First test that MusicKit's `playbackRate` really changes Apple Music catalog songs on the Mac, and whether the pitch follows; if the speed does not change, ask Amit before building.

  Done when: with a real pointer, dragging the cap along its track makes the playing song and the platter faster or slower, the centre brings back normal speed, the time shown and the arm stay in step with the song, and the rest of the deck still answers to clicks and camera drags as before.

---

## Open items

- **T63** `ux` **Start both side panels level**

  The Look & Feel panel starts 20 pt lower than the Playback panel, to clear the window buttons at the top left, so the two panels do not read as a pair.

  Done when: both panels start at the same height, the window buttons stay clear and clickable, and Amit has agreed a picture of it.

- **T64** `ux` **Give the panels one header style**

  There are three kinds of header: Look & Feel has a small centred label, Now Playing has a centred status with a back button, and Music Library has a status on the left above a large title.

  Done when: the three screens share one header layout that Amit has picked from a picture.

- **T65** `ux` **Make the hide buttons read as hide**

  The button that hides a panel is a sliders icon on Look & Feel and a music note on Playback. Neither looks like it hides the panel. Amit, 2026-12-23: the icons that open the panels stay the same; the icon that closes them is an X, the same in both.

  Done when: Look & Feel and every screen of Playback, the sign-in steps too, close with the same X, the open buttons keep their icons, and L and H still work.

- **T66** `ux` **Show the real deck on skin cards**

  The Skins cards show a generic record on a coloured background, while the Theme and Camera cards show the real deck. Black and Midnight are hard to tell apart.

  Done when: each Skins card shows the real deck in that skin, Black and Midnight can be told apart at card size, and Amit has agreed the pictures.

- **T67** `ux` **Make room in Look & Feel**

  At the default window of 1360 × 765 points the Look & Feel cards only just fit without scrolling, so one more row of themes or skins pushes Camera out of view.

  Done when: with one more row of cards added as a test, Theme, Skins and Camera can all be reached at 1360 × 765 without scrolling, in a layout Amit has agreed.

- **T68** `ux` **Keep side panels usable when resized**

  Amit: "side panel must have a scroll if a user drags the app window or give the app window min width height". The code asks for a least window of 1100 × 720 points, while `docs/prd.md` says 800 × 500. The Look & Feel cards, the album list and the track list scroll; the sign-in steps and the player's cover and controls do not.

  Done when: with a real pointer, the window dragged to its smallest size cuts nothing off in either panel, in every screen of Playback, each part is in view or can be scrolled to, and `docs/prd.md` states the real least size.

- **T69** `ux` **Use one motion in both panels**

  Amit: "Animation must be consistent in both of them - in the Music panel make sure ALL transition works the same", a push right or left, from onboarding to everyday use. Today the sign-in steps push in 0.45 s, Music Library and Now Playing slide in 0.35 s, and the panels open and close in 0.3 s on another curve. Going back to the sign-in steps pushes the same way as going forward.

  Done when: both panels open and close with the same mirrored motion; every change of screen in Playback, from the sign-in steps to Music Library to Now Playing, is the same push with one speed and curve, forward one way and back the other; and with Reduce Motion they crossfade.

---

## Needs input

---

## Parked

- **T51** `chore` **Measure the moving places on an older Mac**

  Meadow, Shallow Creek and Lava Veins were measured only on an M5 Pro. They are measured on the slowest Mac the app supports, and get a lighter version if they need one.

  Done when: the three places hold 30 frames a second on that Mac, or the app switches to the lighter version there by itself.

  Branch `item/T51` (pushed, on top of T47 to T49) adds `RecordPlayer --measure`, which prints the milliseconds a frame in every view and says whether the Mac holds 30 frames a second. It knows only the meadow and the studio table so far. On the M5 Pro the meadow takes 3.0 to 4.6 ms a frame at 1920×1080 and 8.2 to 25.1 ms at 5120×2880. The slowest supported Mac is an Intel one on macOS 15.

  Parked by Amit on 2026-12-23: accepted as a limit until further notice.

- **T33** `chore` **Check the no-subscription message**

  Split from T8: the no-subscription alert on a real account without Apple Music. Its wording and button were checked forced on screen (T25).

  Done when: signed in without a subscription, the alert shows and Open Music opens Music.

  Parked by Claude on 2026-12-13 with Amit's go-ahead ("do what it takes"): it needs an Apple ID without a subscription.

- **T22** `feat` **Add crash and error reporting**

  For the friends' build. Amit said "later" on 2026-12-01 (proposed: Sentry free plan; needs his account and DSN).

  Done when: a crash in the friends' build shows up in the reporting service.

  Parked by Amit on 2026-12-13: left out of v1.

- **T21** `chore` **Release from GitHub Actions**

  Build, sign, notarize and publish on a tag push, like Monocle. It is kept local for now (2026-12-07): CI would need an App Store Connect key with the Admin role, since the Developer ID key is cloud-held (decision 46). It is worth it once releases are frequent or ship from another Mac.

  Done when: a tag push builds, signs, notarizes and publishes the DMG.

  Parked by Amit on 2026-12-13: releases stay local for v1 (`scripts/release.sh`).

### M10 Deck models
Goal: a user can switch between deck models in the running app.

- **T23** `feat` **Add a control to switch decks**

  Left for Later in `docs/prd.md`; model switching waits for Amit's list of models.

  Done when: the user can switch between decks in the running app.

  Parked by Amit on 2026-12-13: until he has the list of deck models.

---
