## Inbox

- **T42** `ux` **Make the Spotlight card a spot from above**

  On the drawn Spotlight lighting card the pool of light sits right behind the ball, so it reads as a ring around it rather than one hard spot shining down from above (Amit, 2026-12-13).

  Done when: the Spotlight card reads at a glance as a single spot from above: a bright pool on the ground with the ball lit from the top and a crisp shadow under it.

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

- **T47** `feat` **Bring the First Light meadow into the app**

  The meadow of `docs/renders/grass-morning` (First Light) as a 3D environment: its grasses, clover, daisies and seed heads as real 3D, with the dawn light baked into their colours. It starts from the debug grass test on branch `item/T47`.

  Done when: the app's Top and Side views stand beside the First Light stills and Amit accepts them.

  Question: the meadow is in the app on branch `item/T47` (pushed), drawn in real time from one 18 MB file. Do you accept the app's Top and Side views beside the First Light stills? The sheet is `docs/renders/meadow-app/02-meadow-vs-stills.jpg` in the `meadow` worktree; the grass is within 3 of 255 of the still's brightness in the Side view. Two things differ on purpose: dew is left out, since its sparkle depends on the eye, and the deck's own light is T48.

  Answer: approved by Amit on 2026-12-16 after running the build: "ok - so this env is approved".

- **T48** `ux` **Light the deck with the meadow's sun**

  In the meadow the deck is lit by the same low dawn sun as the grass, in every theme, and throws its shadow on the grass.

  Done when: in all four views the deck reads as lit by the meadow's sun, and Amit accepts it.

  Question: the deck is lit by the meadow's sun on branch `item/T48` (pushed; it sits on top of T47's work): warm light from the left through the same alder leaves that dapple the grass, long shadows from the arm, cool sky in the shade. Do you accept it in all four views and themes? The sheets are `docs/renders/meadow-app/03-deck-lit-vs-stills.jpg` and `04-themes-all-views.jpg` in the `meadow` worktree. One limit: the deck's shadow on the grass is baked, so the arm's moving shadow shows on the deck only.

  Answer: approved by Amit on 2026-12-16 after running the build: "ok - so this env is approved".

- **T49** `feat` **Move the meadow with a breeze**

  Light air moves the grasses, flowers and clover all the time, very subtly, and twice in a 24 s loop a gust crosses, whether or not a record plays (Amit, 2026-12-15: "it should move always"; 2026-12-16: "the grass should contantly move slightly very subtle movemnt - every so and so a wind gust arrives"). After a gust the plants come back naturally, not with an ease to a stop (Amit, 2026-12-16: "it looks mechanic"). With Reduce Motion the meadow stands still.

  Done when: the loop runs with no visible seam, the meadow never comes to a stop, it stands still with Reduce Motion, and Amit accepts the movement.

  Question: reworked on your word, on branch `item/T49` (pushed; it sits on top of T47 and T48, so it lands when they do). The meadow now sways all the time, about 1 mm at the top of a blade, and after a gust each plant comes back as the wind dies away, with a slight wobble of its own, so none stops and no two come back alike. Is the movement right now? Run `open build/opt/RecordPlayer.app` in the `meadow` worktree. Checked: pictures 24 s apart are the same, the picture changes in every tenth of a second of the loop, and the still tool's Reduce Motion flag holds it still. The cost is yours to accept: the meadow never rests, so with its window in view and nothing playing the app draws 30 frames a second all the time, about 16% of one core on the M5 Pro, where the first version was at 0% between gusts. Covered, it still draws nothing. Rule 5 in `AGENTS.md` says the app draws nothing at rest, so it needs your new wording. Turning Reduce Motion on or off while the app runs was not tried.

  Answer: approved by Amit on 2026-12-16 after running the build: "ok - so this env is approved".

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

---

## Parked

- **T33** `chore` **Check the no-subscription message**

  Split from T8: the no-subscription alert on a real account without Apple Music. Its wording and button were checked forced on screen (T25).

  Done when: signed in without a subscription, the alert shows and Open Music opens Music.

  Parked by Claude on 2026-12-13 with Amit's go-ahead ("do what it takes"): it needs an Apple ID without a subscription.

- **T30** `chore` **Check controls with VoiceOver**

  Split from T13: VoiceOver reads out each control.

  Done when: with VoiceOver on, every control is read out and works.

  Parked by Amit on 2026-12-13: "VoiceOver - park this for now".

- **T23** `feat` **Add a control to switch decks**

  Left for Later in `docs/prd.md`; model switching waits for Amit's list of models.

  Done when: the user can switch between decks in the running app.

  Parked by Amit on 2026-12-13: until he has the list of deck models.

- **T22** `feat` **Add crash and error reporting**

  For the friends' build. Amit said "later" on 2026-12-01 (proposed: Sentry free plan; needs his account and DSN).

  Done when: a crash in the friends' build shows up in the reporting service.

  Parked by Amit on 2026-12-13: left out of v1.

- **T21** `chore` **Release from GitHub Actions**

  Build, sign, notarize and publish on a tag push, like Monocle. It is kept local for now (2026-12-07): CI would need an App Store Connect key with the Admin role, since the Developer ID key is cloud-held (decision 46). It is worth it once releases are frequent or ship from another Mac.

  Done when: a tag push builds, signs, notarizes and publishes the DMG.

  Parked by Amit on 2026-12-13: releases stay local for v1 (`scripts/release.sh`).

- **T18** `ux` **Check close-up view CPU cost**

  The close-up view costs about 31% CPU while playing in the signed build (top view 19%). It is worth a look against the rule to keep the CPU low (2026-12-08 checks).

  Done when: the close-up view's CPU while playing is measured again and either lowered or accepted by Amit.

  Parked by Amit on 2026-12-13: until he has finished editing the camera views (T27); then the final close-up is measured.

- **T2** `bug` **Fix playback over iPhone hotspot**

  (was P1) Playback pauses and skips over an iPhone hotspot: macOS reports it as "expensive, constrained" and Apple's player service picks the `pach` stream that fails to decode (decisions 53 and 54). It is an edge case, tested last (Amit); making the Music app play is the last resort.

  Done when: an album plays through on an iPhone hotspot with no pause or skip.

  Parked by Amit on 2026-12-13: accepted as a limit until further notice. The cause is Apple's (decision 53); the only fix is playing through the Music app.

---
