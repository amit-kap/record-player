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

- **T82** `ux` **Match the deck's lines and text**

  Amit, 2026-12-26: "pay attention to all graphics lines and text on the player". Nearly all print on the model is set in Arial by guess. Match the typeface and weight, and the size, spacing, line thickness and grey of every label, scale and line to the photos: START/STOP, the power knob, the speed legend, QUARTZ, REVERSE, the pitch scale, ±8, ±16 and ±24%, the counterweight scale, the anti-skate dial and the height ring with its "ADJUST (mm)". Add the missing up and down symbols beside the lift lever. No logos or model name, and the previous and next icons stay.

  Done when: a sheet with a close-up of every label (photo, model before, model now) is approved by Amit, and the small print is sharp in the app in every skin, also on a screen with one pixel to a point.

- **T83** `ux` **Refine the headshell and cartridge**

  The largest gap to the photos after T58. The finger lift is a short hook where the real one is long and thin with a squared tip, the blue stylus holder is solid where the real one is see-through, the wires and pins are too simple, the stem side is too dark, and the collar's knurl is too bright and coarse.

  Done when: a sheet from above and from the angle (photo, model before, model now) is approved by Amit.

- **T84** `ux` **Refine the tonearm base**

  The lift lever matches the top photo only and lies flat where the angled photo shows it standing up, the counterweight is 2 to 3 mm short from above, and the sparkle in the paint around the base is too faint.

  Done when: a sheet from above and from the angle (photo, model before, model now) is approved by Amit.

- **T85** `ux` **Refine the deck's controls**

  The Quartz button has lost its dark ring and nearly disappears, the sheen on the start/stop button is too strong, and the fader slot and the range keys need crisper edges.

  Done when: a sheet of the controls (photo, model before, model now) is approved by Amit.

- **T86** `ux` **Refine the platter and body**

  The strobe dots are grey where the real ones are bright metal, the slipmat has no fabric texture, and the body's edges lack the thin bright line of the photos.

  Done when: a sheet of the platter and the body (photo, model before, model now) is approved by Amit.

- **T87** `chore` **Check the refined deck in the app**

  After T82 to T86: the model exported to `RecordPlayer/Resources/Turntable.usdz` is checked in all four places and every skin, since each part and material the app draws on its own costs CPU.

  Done when: Amit has approved the deck in the app in every place and skin, the arm moves through a whole record change without touching anything, and the CPU while playing is no higher than with the build before, both measured in turn.

---

## Open items

- **T81** `feat` **Build the new website**

  Amit, 2026-12-24: the drawing "Base · Natural edges" (`Record Player.duet`, page "Landing v4") is the base, moving hero included. Build it in `landing/v4` with three scroll animations: the camera rises from the hero to the tonearm section, the arm plays, and the last record turns. It describes 1.2, so the live site stays on `landing/v3` until 1.2 is released.

  Done when: the page matches the drawing at 1440 and 390 px and holds at the widths between and beyond, by mouse, touch and keyboard, in Chrome and Safari; the three animations run without a jump; with Reduce Motion the page stands still as drawn; and Amit has approved it.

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
