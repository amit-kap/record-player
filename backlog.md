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

- **T62** `ux` **Centre the player in view 2**

  Amit, 2026-12-22: "view 2 should be moved a bit so the player is centered in frame". In a 1920×1080 frame the player sits 28 px too low and 21 px too far left. The Side camera slides, with the same angle and zoom: `offset` in `TurntableSpec` goes from [0, -0.045, 0] to about [-0.005, -0.054, 0.012]. It changes every theme.

  Done when: in view 2 the space left and right of the player is equal, and so is the space above and below it, no theme shows its edge in a window up to 21:9, and the view's picture in the Look & Feel panel matches.

---

## Open items

### M9 3D environments
Goal: a user can put the deck in one of four places (Studio, Meadow, Shallow Creek, Lava Veins), each with its own light, at low CPU.

- **T52** `feat` **Add the Shallow Creek theme**

  Amit's list for the Look & Feel panel, 2026-12-21: "shallow creak". The deck stands in a shallow creek. The look is agreed with him from pictures before anything is built; it takes the place of the liquid chrome drafts. The pictures were closed by Amit on 2026-12-22 with round 6 (`docs/renders/shallow-creek/06-creek-shallow-side.jpg` and `-top.jpg`): the deck dry on a pale granite slab that slopes into shallow green water. What is left is building it in the app.

  Done when: Amit has accepted the place's stills and it is a theme in the panel like the meadow.

- **T54** `feat` **Add the Lava Veins theme**

  Amit's list for the Look & Feel panel, 2026-12-21: "lava veins". The look is agreed with him from pictures before anything is built.

  Done when: Amit has accepted the place's stills and it is a theme in the panel like the meadow.

---

## Needs input

- **T51** `chore` **Measure the meadow on an older Mac**

  The meadow was measured only on an M5 Pro. It is measured on the slowest Mac the app supports, and gets a lighter version if it needs one.

  Done when: the meadow holds 30 frames a second on that Mac, or the app switches to the lighter version there by itself.

  Question: no older Mac is within my reach, so the meadow is still measured only on the M5 Pro. Which Mac should it be measured on? The release also runs on Intel, so the slowest supported Mac is an Intel one on macOS 15. Branch `item/T51` (pushed, on top of T47 to T49) adds one command, `RecordPlayer --measure`, that prints the milliseconds a frame in every view and says whether the Mac holds 30 frames a second. On the M5 Pro the meadow takes 3.0 to 4.6 ms a frame at 1920×1080 and 8.2 to 25.1 ms at 5120×2880, about the same as the studio table (2.6 to 3.6 and 9.7 to 22.5), so a frame has room to spare here. No lighter meadow is built; whether one is needed waits for that Mac's numbers.

  Milestone: M9

---

## Parked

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
