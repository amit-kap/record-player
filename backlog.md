## Inbox

- **T55** `ux` **Remove lightings from the website's text**

  The website says "four lightings to set the mood" and "four lightings with smooth changes between them" (`landing/v3/index.html`, the Look section and the third answer). The app on the `environments` line has one light setup since T50, so the text is wrong once that line ships.

  Done when: the website no longer mentions lightings, and Amit has agreed the new wording.

- **T56** `chore` **Speed up blurred views at 5K**

  Noticed while measuring for T51: at 5120×2880 on the M5 Pro the Tonearm and Close-up views take 21 to 25 ms a frame, in the meadow and on the studio table of 1.1 alike, so they reach 40 to 46 frames a second where the app asks for 60 while something moves fast. The Top and Side views take 8 to 10 ms. The blur is the cost.

  Done when: Tonearm and Close-up hold 60 frames a second at 5120×2880 on the M5 Pro, measured with `RecordPlayer --measure --size 5120x2880`.

- **T57** `chore` **Check Reduce Motion switched while running**

  Noticed while landing T49: the meadow stands still when the app starts with Reduce Motion on (checked with the still tool's flag), but switching Reduce Motion in System Settings while the app runs was not tried.

  Done when: with the app open in the meadow, turning Reduce Motion on makes the plants stand still and turning it off starts them again.

---

## Open items

### M9 3D environments
Goal: a user can put the deck in one of two or three real 3D places, each with its own light and movement, at low CPU.

- **T52** `feat` **Add a second 3D place**

  A second real place beside the meadow, picked by the rules the set tests gave us. Amit agrees the place from references before anything is built.

  Done when: Amit has accepted the place's stills and it runs in the app like the meadow.

- **T53** `feat` **Choose the environment in the panel**

  With more than one place, the Look & Feel panel gets a way to pick one. The design is shown to Amit first.

  Done when: picking a place in the panel moves the deck there without a jump, and the choice is saved.

- **T54** `feat` **Add a third 3D place**

  If Amit wants one, agreed from references like the second.

  Done when: Amit has accepted its stills and it runs in the app like the meadow.

---

## Needs input

- **T51** `chore` **Measure the meadow on an older Mac**

  The meadow was measured only on an M5 Pro. It is measured on the slowest Mac the app supports, and gets a lighter version if it needs one.

  Done when: the meadow holds 30 frames a second on that Mac, or the app switches to the lighter version there by itself.

  Question: no older Mac is within my reach, so the meadow is still measured only on the M5 Pro. Which Mac should it be measured on? The release also runs on Intel, so the slowest supported Mac is an Intel one on macOS 15. Branch `item/T51` (pushed, on top of T47 to T49) adds one command, `RecordPlayer --measure`, that prints the milliseconds a frame in every view and says whether the Mac holds 30 frames a second. On the M5 Pro the meadow takes 3.0 to 4.6 ms a frame at 1920×1080 and 8.2 to 25.1 ms at 5120×2880, about the same as the studio table (2.6 to 3.6 and 9.7 to 22.5), so a frame has room to spare here. No lighter meadow is built; whether one is needed waits for that Mac's numbers.

  Milestone: M9

- **T58** `ux` **Correct the deck to the real one**

  Beside photos of the real deck (`ref/AT-LP140XP`), the model is wrong in shape: the tonearm's place, gimbal, rest and cue lever, the platter's edge, the target light, the headshell and cartridge, and a list of smaller parts and prints (Amit, 2026-12-16: "Fix everything"). The model keeps no branding, the two speed keys stay previous and next, and there is no dust cover.

  Done when: Amit has accepted pictures of the corrected model beside the photos, and the app shows it with the arm still landing on the record's grooves.

  Question: the corrected deck is built and waits on branch `item/T58` (pushed, on top of T47 to T49). Do you accept it? Eleven pictures of it beside the photos and in the app are in `docs/renders/model-fix`. The app builds, the 58 tests pass, and in snapshots the arm parks on its rest and the needle sits in the grooves; `--playback-check` gave no answer in the unsigned build and was stopped after 90 seconds. Still simpler than the real one: the headshell and cartridge (no thick chamfered body, no wires), the finger lift (straight, not a curved horn), the arm rest's clip, and the feet (the real ones have a narrow neck). Left as they are on purpose: the themes' surfaces, so Studio keeps its pebbled powder coat where the real deck is smooth satin, and the camera cards.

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
