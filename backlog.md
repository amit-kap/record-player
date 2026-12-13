## Inbox

---

## Open items

### M1 v1
Goal: A user can pick an album from Apple Music, watch it drop onto a 3D turntable, and play it by dragging the tonearm or pressing buttons.

- **T26** `chore` **Add known limits to the PRD**

  A known limit is written down where it shows what v1 ships with on purpose: a "Known limits" section in `docs/prd.md`, starting with playback over an iPhone hotspot (Amit, 2026-12-13).

  Done when: `docs/prd.md` has a Known limits section with the hotspot limit.

- **T25** `ux` **Design the system notices**

  The notices at the top of the deck (hotspot or limited connection, offline, stalled stream, back online) look like a plain system message placed on the window. They need a proper design session with Amit, to fit the app's look (Amit, 2026-12-13).

  Done when: Amit has approved a design for the notices and the app shows them that way.

---

## Needs input

- **T18** `ux` **Check close-up view CPU cost**

  The close-up view costs about 31% CPU while playing in the signed build (top view 19%). It is worth a look against the rule to keep the CPU low (2026-12-08 checks).

  Done when: the close-up view's CPU while playing is measured again and either lowered or accepted by Amit.

  Question: Measuring the close-up view needs the app in front and playing on normal Wi-Fi; on the hotspot playback skips (T2). Will you leave it playing in the close-up view, in front, for two minutes on home Wi-Fi so I can measure, or accept 31%?

  Milestone: M1

- **T20** `ux` **Speed up first catalog track start**

  A catalog track picked from the list took about 4 seconds to start sounding (Paranoid Android, normal Wi-Fi), and no criterion covers it (2026-12-08).

  Done when: a criterion for the start time is written in `docs/prd.md` and a picked track meets it.

  Question: What start time should a picked track meet? I suggest under 2 seconds on normal Wi-Fi. The measuring needs home Wi-Fi, since the hotspot skews it.

  Milestone: M1

- **T13** `chore` **Check media keys, frame rate and access**

  (was V8) Amit likes the camera glide, the following camera and the record change as they are (2026-12-12: "i like the current - dont change"). Left: the media keys; the tonearm drag in the tonearm view and between the panels; 60 fps with the blur on, during a label swap and during a record change; VoiceOver and Reduce Motion; and the lighting in the running app (60 fps with five shadowed lamps, the tonearm blur, the creeping dots).

  Done when: each of these has been run and seen to work, or has a new item for what failed.

  Question: Each check needs your hands: the media keys, VoiceOver, and dragging with a real pointer. Will you run them?

  Milestone: M1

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

- **T21** `chore` **Release from GitHub Actions**

  Build, sign, notarize and publish on a tag push, like Monocle. It is kept local for now (2026-12-07): CI would need an App Store Connect key with the Admin role, since the Developer ID key is cloud-held (decision 46). It is worth it once releases are frequent or ship from another Mac.

  Done when: a tag push builds, signs, notarizes and publishes the DMG.

  Question: This needs an App Store Connect API key with the Admin role, stored as GitHub secrets. Will you create the key, or keep releases local for v1?

  Milestone: M1

- **T22** `feat` **Add crash and error reporting**

  For the friends' build. Amit said "later" on 2026-12-01 (proposed: Sentry free plan; needs his account and DSN).

  Done when: a crash in the friends' build shows up in the reporting service.

  Question: This needs your Sentry account and its DSN (the free plan is enough). Will you create the project and give me the DSN, or leave crash reporting out of v1?

  Milestone: M1

- **T23** `feat` **Add a control to switch decks**

  Left for Later in `docs/prd.md`; model switching waits for Amit's list of models.

  Done when: the user can switch between decks in the running app.

  Question: Which decks should v1 offer? There is one model now; a switch needs at least a second deck model.

  Milestone: M1

---

## Parked

- **T2** `bug` **Fix playback over iPhone hotspot**

  (was P1) Playback pauses and skips over an iPhone hotspot: macOS reports it as "expensive, constrained" and Apple's player service picks the `pach` stream that fails to decode (decisions 53 and 54). It is an edge case, tested last (Amit); making the Music app play is the last resort.

  Done when: an album plays through on an iPhone hotspot with no pause or skip.

  Parked by Amit on 2026-12-13: accepted as a limit until further notice. The cause is Apple's (decision 53); the only fix is playing through the Music app.

---
