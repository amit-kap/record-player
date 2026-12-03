---
name: record-player
status: develop
kind: product
phase: build
version: 0.2.0 (build 2)
open: 14
track: personal
platform: macOS
interest:
next: "M8: send the friends' build to the first friend; Amit: check M4, M5 and M7 (backlog V1–V8)"
repo: https://github.com/amit-kap/record-player
updated: 2026-12-03
---

# record-player

> a desktop music player connected to your apple music sub.

## About
a desktop music player connected to your apple music sub. The entire app is a top view 3d record player that user can control it load a new record, play, stop and other stuff

## Vision
AMIT SAYS (answers on 2026-11-11):
- macOS only, for me and a few friends.
- A record is an album or a playlist, picked from my library or by search.
- Real-time 3D turntable, built in code.
- Physical controls plus buttons: the tonearm is draggable, with prev, play/pause and next.
- One resizable window.
- Switchable themes; dark, like the reference, comes first.

## Decisions
- 2026-11-11: Amit asked for a build plan directly, so the idea starts at develop with no research. Budget: 20 working days (the 4-week default; Amit has not stated one).
- 2026-11-11: Stack is native Swift with MusicKit. Amit will get an Apple Developer membership.
- 2026-11-11: Amit had no preference on vinyl touches. First version includes tonearm progress, spin-up and the record change animation; sounds and scrubbing are Later.
- 2026-11-12: AMIT SAYS: "must have controls" and "i want to mimic a real record player". Controls are physical buttons on the plinth, not flat on-screen buttons. Real-turntable details (strobe dots, status light) are in.
- 2026-11-12: AMIT SAYS: "i expictly asked for 3d model". The code-built primitives are replaced by a real 3D model scripted in Blender, after his reference: https://www.audio-technica.com/en-us/turntables/best-for/dj/at-lp140xp. No branding on the model.
- 2026-11-12: Model reworked against all images in ref/AT-LP140XP: controls moved in from the edges, pitch slider, tonearm and round strobe dots matched to the reference. Drift: none
- 2026-11-12: Amit approved the M2 look after a tighter zoom and a lower key light. M3 started before M1: Amit supplied three royalty-free MP3s as a local test record, so the turntable plays music without the Apple Developer membership. Apple Music plugs in behind the same player interface in M1.
- 2026-11-12: AMIT SAYS: "why on stop the tonearm dont return to home?" The start/stop button now returns the arm home; space and the media key pause in place.
- 2026-11-13: AMIT SAYS (FYI): the user can switch between 3 to 4 camera views (top, side 45 degrees, tonearm close-up); switch between 3 to 4 record player models (Amit provides the list); toggle a HUD with the playing music and playback controls; and the label shows each song's album cover. Added to `prd.md`. Rough extra work: views 3 days, HUD 2 days, song artwork 1 day, each extra model 3 to 4 days (ASSUMPTION, from the time the first model took). That is over the 20-day budget; milestones are not re-planned until Amit decides.
- 2026-11-13: AMIT SAYS: "i'll provide the models list later - for now carry on with this single one but prepare the code for this feature - all other request are mandatory for R1". Views, the HUD and song artwork join the first version; model switching moves to Later with the code prepared for it. Budget grows from 20 to 27 working days. The tonearm will be draggable in every view. Drift: the app is no longer top-view only.
- 2026-11-13: AMIT SAYS: the side view is `ref/AT-LP140XP/side-view.png`; the third view is a close-up on the tonearm tip that keeps it centre frame while playing, with a depth-of-field blur if possible. Both done; the blur needs macOS 26.
- 2026-11-13: AMIT SAYS: view 3 still needs adjusting; add the base stands from `side-view.png`; the lighting "feels unclear - i would like to see a more primary prominant source that affects the scence". Added a camera adjust panel (key A) so Amit sets the views himself, larger feet, and one key lamp from the front left with shadows.
- 2026-11-15: Amit approved the key-lamp lighting ("Yes, keep it").
- 2026-11-16: AMIT SAYS: "Record change only". M7 is built before the picker: the record change, the empty platter and restoring the last record, with a short list of test records as the stand-in. M6 and M1 wait for the Apple Developer membership.
- 2026-11-26: AMIT SAYS: the app ran at over 50% CPU and the laptop got too hot to hold; and "it is imperative for me to keep the look and feel at the most higest qulisy level". RealityKit stays; the app now paces its own drawing (60 frames a second while something moves, none at rest or covered) and the model's static parts are joined. No engine switch. Details in plan.md. Drift: none
- 2026-11-29: AMIT SAYS: "i see here to versions for this product - the desktop version and a later apple tv app to purchase from the app store - i think the the visual look on a large TV (connected to apple tv) is a real catch here for possible users". The desktop first version stays as planned, personal, with the same 27-day budget. A paid Apple TV app on the App Store is added as a later version. When the desktop version ships, it gets its own research round (R3–R8) as a commercial idea. Until then, no Mac-only code goes into the shared core (player interface, deck description, scene), so the port stays cheap. Open questions for that round: remote-only control (no tonearm drag), frame rate of the full lighting at 4K on Apple TV, and whether people pay for it. Drift: the product now has a planned second, commercial version on Apple TV.
- 2026-11-29: Amit ordered the Apple Developer Program (US$ 99, Apple's order acknowledgement email). Apple says it is processed within 2 business days. M1 and M6 start once it is active.
- 2026-11-29: The membership is active: individual, team ID 4QUY29X9NB, renews 2027-11-30. The team is set in the Xcode project.
- 2026-11-29: AMIT SAYS: "Name is Record Player, macOS 15 is fine". The friends' build is "Record Player", D Gloss icon, macOS 15 or later. Drift: none

/
- 2026-12-01: AMIT SAYS: "later" to crash and error reporting for the friends' build (proposed: Sentry free plan; needs his account and DSN). Live network and streaming notices built on branch `network-feedback`. Drift: none
- 2026-12-03: Moved to the Projects develop flow: product, build phase (M8 current). The long Status in `plan.md` was split into `decisions.md` (68 dated decisions), `changelog.md` (finished work) and `backlog.md` (14 open items, mostly checks); `plan.md` keeps a short Status. Added `AGENTS.md` and `CLAUDE.md`.
