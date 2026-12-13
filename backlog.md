## Inbox

---

## Open items

### M1 v1
Goal: A user can pick an album from Apple Music, watch it drop onto a 3D turntable, and play it by dragging the tonearm or pressing buttons.

- **T34** `ux` **Build the panel issue designs**

  Build the side-panel designs from Duet ("Music panel" page, frames 2.1–4.6 and 5.7, 2026-12-13): every issue is a column of icon, title and a short fix line with its action as a link inside it; the panel speaks only of music. Album problems drop the list and show the album's cover as the icon. An empty player shows a slashed record, "No record on the platter" and "Pick an album". Version A, the vinyl, is the generic album cover.

  Done when: each of those states shows in the app as drawn in Duet, and the links do what they say.

- **T27** `ux` **Edit the camera views**

  Amit is still adjusting the camera views (top, side, tonearm close-up) with the adjust panel's sliders and Save. The close-up's CPU cost (T18) waits for the final views (Amit, 2026-12-13).

  Done when: Amit has saved the views he wants and they are the app's defaults.

---

## Needs input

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
