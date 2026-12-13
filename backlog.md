## Inbox

---

## Open items

### M1 v1
Goal: A user can pick an album from Apple Music, watch it drop onto a 3D turntable, and play it by dragging the tonearm or pressing buttons.

- **T28** `bug` **Fix media keys and play/pause**

  Amit tried the media keys on 2026-12-13: "very buggy". Next worked, previous didn't, and sometimes the Music app reacted instead. The keys reach MusicKit's own player service, never the app, so the music changed behind the deck. Amit also wants a stop from the space bar to send the arm home rather than leave it on the record.

  Done when: the media keys play, pause, skip and go back with the deck following, the Music app never reacts, and play/pause sends the arm home and plays again from the same place.

- **T29** `feat` **Snap the tonearm to tracks**

  The tonearm drag works (Amit, 2026-12-13). He'd like a dropped needle to snap to the nearest track start.

  Done when: a needle dropped near a track's gap lands at that track's start, and Amit likes the feel.

- **T27** `ux` **Edit the camera views**

  Amit is still adjusting the camera views (top, side, tonearm close-up) with the adjust panel's sliders and Save. The close-up's CPU cost (T18) waits for the final views (Amit, 2026-12-13).

  Done when: Amit has saved the views he wants and they are the app's defaults.

---

## Needs input

- **T12** `chore` **Check deck buttons, tonearm drag and GPU**

  (was V7) Check the GPU load. One at-rest reading of about 27% CPU could not be repeated in a 40-second soak or 15 other launches. On 2026-12-08 with a real pointer on the signed build, the start/stop button started and stopped the deck, and dragging the tonearm in the top view moved it with the pointer and sought on drop.

  Done when: the GPU load has been checked at rest and while playing and the result is written down.

  Question: Will you leave the app in front and the Mac idle for two minutes, once at rest and once playing on home Wi-Fi, so I can measure the GPU?

  Milestone: M1

- **T11** `chore` **Check network notices on real stall**

  (was V6) Check the network notices on a real stall mid-song (how MusicKit reports it), with the cable pulled or Wi-Fi turned off live, and the motion between notices.

  Done when: a real stall mid-song has been run and the notices and their motion have been seen.

  Question: Will you play a song on home Wi-Fi, turn Wi-Fi off for about 20 seconds, then on, and watch the notices?

  Milestone: M1

- **T8** `chore` **Check search speed and failure messages**

  (was V2) Check the offline and no-subscription messages on a real failure. Search speed passed on 2026-12-08: "OK Computer" listed catalog results within 1.5 seconds of Return (limit 2 seconds).

  Done when: the offline and no-subscription messages have each been seen on a real failure.

  Question: Both need a real failure: a search with Wi-Fi off, and one signed in without a subscription. Will you run them when you're on home Wi-Fi?

  Milestone: M1

---

## Parked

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
