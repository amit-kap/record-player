## Inbox

- **T47** `feat` **Change the speed with the pitch fader**

  Amit: "i want the fader to move interactive - user can drag it up down". Dragging the cap changes the speed of the record and the music together by up to 8% either way, as on the real deck, and the cap clicks into the centre, which is normal speed. First test that MusicKit's `playbackRate` really changes Apple Music catalog songs on the Mac, and whether the pitch follows; if the speed does not change, ask Amit before building.

  Done when: with a real pointer, dragging the cap along its track makes the playing song and the platter faster or slower, the centre brings back normal speed, the time shown and the arm stay in step with the song, and the rest of the deck still answers to clicks and camera drags as before.

---

## Open items

---

## Needs input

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
