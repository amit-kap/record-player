# Record Player: backlog
What is left to do. The format and the rules are in `~/Personal/Projects/_process/develop.md`.

ID key: P = Playback and network, O = Onboarding, L = Look & Feel, V = Checks not yet done, B = Build info.

## Inbox

## Open items
- [ ] **B1** `feat` Show version and build in the app
  Show "RecordPlayer 0.2 (build N)" in the About box. N is `git rev-list --count main`, computed at build time and never stored: replace the hand-set `CURRENT_PROJECT_VERSION = 2` with a build step, and set `MARKETING_VERSION` to `0.2.0` (`_process/develop.md`, Version).
### P: Playback and network
- [ ] **P1** `bug` Fix playback over iPhone hotspot
  Playback pauses and skips over an iPhone hotspot: macOS reports it as "expensive, constrained" and Apple's player service picks the `pach` stream that fails to decode (decisions 53–54). It is an edge case, tested last (Amit); still open is whether the iPhone's own Data Mode is the cause, and making the Music app play is the last resort.
- [ ] **P2** `bug` Handle Wasting Light tracks without catalog match
  Two *Wasting Light* tracks have no catalog match and may still be refused when played.
- [ ] **P3** `ux` Speed up first cover fetch
  The first cover of a newly picked record is fetched over the network and may take longer than the 1-second limit (criterion 21) on a slow connection.

### O: Onboarding
- [ ] **O1** `feat` Distinguish signed out from no subscription
  Tell "not signed in" from "no subscription" (marked ASSUMPTION in the code). It needs a second macOS user with no Apple ID and an Apple ID without a subscription; if they can't be told apart, steps 2 and 3 merge.

### L: Look & Feel
- [ ] **L1** `feat` Add lighting presets for Look & Feel
  Lighting presets (Look & Feel step 2).
- [ ] **L2** `feat` Arctic White and Walnut themes
  Arctic White and Walnut themes (Look & Feel step 3).

### V: Checks not yet done
- [ ] **V1** `chore` Check Browse screen with real pointer
  Check the Browse screen with a real pointer (the slide and picking), and have Amit hear a catalog album play.
- [ ] **V2** `chore` Check search speed and failure messages
  Check search speed against the 2-second limit (criterion 4; it felt well under), and the offline and no-subscription messages on a real failure.
- [ ] **V3** `chore` Check signed build CPU during playback
  Check the signed build's CPU while Apple Music plays (the label and CPU pass measured the debug build).
- [ ] **V4** `chore` Try onboarding push animation
  Try the onboarding push animation after the last step ticks.
- [ ] **V5** `chore` Check Look & Feel panel interactions
  Check the Look & Feel panel with a real pointer and keys, how the 0.6 s theme fade looks in motion, and Reduce Motion.
- [ ] **V6** `chore` Check network notices on real stall
  Check network notices on a real stall mid-song (how MusicKit reports it), with the cable pulled or Wi‑Fi turned off live, and the motion between notices.
- [ ] **V7** `chore` Check deck buttons, tonearm drag and GPU
  Check pressing the deck's buttons and dragging the tonearm with a real pointer through the paced view, and the GPU load. One at-rest reading of about 27% CPU could not be repeated in a 40-second soak or 15 other launches.
- [ ] **V8** `chore` Check media keys and camera views
  Listed as not checked before Amit's M1 hands-on check (which covered play from the tonearm and start button, pause, next, previous, a dragged seek, a record change and the cover on the label): the media keys; the tonearm drag in the side and tonearm views and between the panels; how the camera glide and following camera feel in motion; 60 fps with the blur on, during a label swap, and during a record change; the record change motion and the fading record's shadow; VoiceOver and Reduce Motion; the lighting in the running app (60 fps with five shadowed lamps, the tonearm blur, the creeping dots in motion).

## In progress

## Needs input

## Parked
- **Release from GitHub Actions**, like Monocle (tag push → build, sign, notarize, publish). Kept local for now (2026-12-07): CI would need an App Store Connect key with the Admin role, since the Developer ID key is cloud-held (decision 46). Worth it once releases are frequent or ship from another Mac.
- **Crash and error reporting** for the friends' build: Amit said "later" on 2026-12-01 (proposed: Sentry free plan; needs his account and DSN).
- **A control to switch decks**: left for Later in `prd.md`; model switching waits for Amit's list of models.
- **Trim the mirrored copy** to the plinth and feet: it still holds the whole deck, which costs little with 42 meshes, and trimming would break reflections at low camera angles.

## Milestones
Details, criteria and the earlier milestones (M1, M2, M3, M6) are in `plan.md` and `prd.md`.

- **M4** Camera views and a model-ready deck: built, waits for Amit's check.
- **M5** HUD and song artwork: built, waits for Amit's check.
- **M7** Record change and states: built, waits for Amit's check.
- **M8** Friends' build: the notarized DMG script works; waits for a friend to send the first build to.
