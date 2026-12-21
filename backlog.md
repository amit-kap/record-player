## Inbox

- **T47** `feat` **Drag the pitch fader on the deck**

  Amit: "i want the fader to move interactive - user can drag it up down". The cap follows the pointer along its track and stays where it is left. It needs the deck model of T46, where the cap is its own part.

  Done when: dragging the cap with a real pointer moves it up and down within the track, and the rest of the deck still answers to clicks and camera drags as before.

---

## Open items

- **T46** `ux` **Match the deck model to the real deck**

  Rebuild the model against `ref/AT-LP140XP`, tonearm first, so it reads as the real deck from every view. The model keeps no branding, its part names and its heights.

  Done when: Amit approves side-by-side stills for every reference, and `scripts/test.sh` passes.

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
