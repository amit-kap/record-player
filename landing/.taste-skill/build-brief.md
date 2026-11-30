# Build brief: Record Player landing page v2

Supervisor's decisions. Build exactly this. Direction sheet: `.taste-skill/direction.json` (reprint: `node /Users/amitka/Personal/SharedContext/Skills/taste-skill/scripts/draw.mjs --show`, run from `landing/`).

## Idea
On this page, **the 12-inch record on the deck** becomes **the one motif**: a circle. It appears once huge in the hero (the real record, spinning), then as the round mask for screenshots, the round play control, the list bullet, and one full-width band where the circle is cut by the page edge.

Live thing: in the hero, the visitor presses the round play control on the record. The label spins up at 33⅓ rpm (1.8 s per turn, ease in over ~1 s), the sample `assets/sample.mp3` plays, and pressing again eases it to a stop. Without script, the record is a still image and nothing breaks.

## Facts (do not add any others)
- Name: Record Player. Mac app. Version 0.1.0, DMG 7.9 MB, free.
- macOS 15 or later. Intel and Apple silicon.
- Needs an Apple Music subscription. Plays full tracks, not 30-second previews.
- Notarized by Apple, opens without a Gatekeeper warning.
- Records are albums or playlists, from your library or Apple Music search.
- Tonearm: drag it onto the record to play, drag it to another track band to skip there, lift it to stop. It moves inward as the record plays.
- Physical buttons on the deck: start/stop, previous, next. Keyboard: space, arrows, Mac media keys.
- The label shows each song's album cover, changing with the song.
- Three camera views: top, side at 45°, tonearm close-up. Keys 1, 2, 3.
- Record change: the old record lifts off, the new one drops on.
- HUD: a panel with the song, controls and view switch, shown or hidden.
- No testimonials, no numbers, no logos, no user counts.

## Copy (approved by Amit; keep the hero words exactly)
- h1: **Play Apple Music on a record player.**
- Sub: A Mac app with a 3D turntable: pick an album, drop the needle, and it plays.
- Button: **Download for Mac** → `href="RecordPlayer-0.1.0.dmg"` (placeholder; DMG gets hosted later). Keep the href in ONE constant in the script and in the markup (one place to change: a `DOWNLOAD_URL` const that sets every `[data-download]` href).
- Under button: Version 0.1.0 · 7.9 MB · macOS 15+ · Free
- Nav: wordmark "Record Player" left, links: How it plays, Questions; one action: Download.

Sections (headings are yours to write, two to four words, sentence case; body copy short and plain, from the facts only):
1. **showcase** — Any album or playlist. Claim: pick from your library or search Apple Music. Proof: `m6-picker-library.jpg` (portrait) and `m6-picker-search.jpg`. Blueprint: "Square plate, spare text" — left half: the picker screenshot shown whole (it is UI, never cropped to a circle), square corners, on a flat field with a large flat disc (the motif) behind it. Right half: tabs "Library" / "Search" switch the screenshot (the live tab in full ink, the other in --muted, not faded). Title, 34ch description, two action cells: Download (ink) and "See how it plays" (tone-off).
2. **features** — "Specimens on colour tiles": the deck's details, each a crop of a real render on a flat tile. Tiles: Tonearm (`m4-tonearm.jpg`, double-width tile), Label (`m5-label-top.jpg`), Side view (`m4-side.jpg`), Record change (`m7-change-drop-top.jpg`), HUD (`m5-hud.jpg`), Empty platter (`m7-empty-top.jpg`) — each with name + one fact under the tile. Crop each image to centre on its subject with object-fit/object-position. Tiles use flat fields, not white.
3. **how-it-works** — "One card, four fields", retold as the record's journey across four butted full-height fields, each holding the same circle at the same position, further along each time: 1) empty platter `m7-empty-top.jpg` "First, the platter is empty." 2) drop `m7-change-drop-top.jpg` "Then a record drops on." 3) playing `m3-playing.jpg` "Drop the needle and it plays." 4) cover on label `m5-label-top.jpg` "Each song's cover turns on the label." Each image is masked to a circle (`clip-path: circle()`) centred on the platter. Section heading top-left in the first field only. id="how".
4. **faq** — "Tabbed index cards", 5 cards, first open: Subscription (needs Apple Music), Full tracks (not previews), Your Mac (macOS 15+, Intel and Apple silicon), Opening it (notarized, no warning; drag to Applications), Price (free). Real `<button aria-expanded>` cards. id="questions".
5. **cta** — "The object returns": `deck.webp` (deck from above, transparent) at ~130% of cols 1–8, cropped by the section's left and bottom edges; the circle is that record. Right cols: closing line, one sentence, "Version 0.1.0 · 7.9 MB", Download button.
6. **footer** — The mark built large: the record drawn as inline SVG from flat circles (disc, label, spindle) cropped by the band, plus wordmark. Links: Download, How it plays, Questions. Copyright line "© 2026 Amit Kaplinsky". Nothing else.

## Hero (redraw of the dealt folder-stack hero, because it conflicts with the direction's circle motif)
Dark flat ground. Left: h1 at 6–8vw (Libre Franklin 700, sentence case, two lines max at every width), sub 32–48px below, button, meta line. Right: the record enters from the right edge, about 120vh across, cropped by the viewport. Build it from the real render: `assets/deck.webp` cropped so its platter/record fills the right side, with `assets/label.png` laid exactly over the label to spin (see v1 `site/index.html` lines ~100–230 for how v1 aligns the spinning label over the deck render; reuse that technique and measurements). The round play control (circle, 64px, bone fill, graphite play glyph from lucide `play`/`pause` SVG paths) sits on the record near the label. On a phone: text first, record below, cropped right, 55svh.

## Palette (colours from the subject: graphite deck, bone label; dealt proportions kept)
```css
--bg: #0e0e0d; --surface: #191918; --field-2: #24241f; --ink: #ecebe7; --muted: #a8a7a0;
--accent: #ecebe7; --accent-ink: #0e0e0d;
--field-bone: #ecebe7; --field-bone-ink: #1a1a17;
```
The bone field is used for exactly two places: the features tiles alternate graphite/bone, and the faq cards alternate surface/field-2/bone. How-it-works fields step through --bg, --surface, --field-2, #303029.

## Type
Libre Franklin 700 (display, tracking -0.035em, leading 0.92) + Source Serif 4 400/600 (text, leading 1.55). The five steps from the sheet plus the hero size. Body 17px+, full ink.

## Rules
- Spacing multiples of 4px only. One button shape: fully round (pill) — matches the circle motif. One radius for everything else: 0.
- House rules of taste-skill (no eyebrows, monospace, thin rules, gradients, shadows at rest, glass, emoji, index numbers, tiny caps). The scrim under text on a photo is the only gradient allowed.
- Icons: real lucide SVG paths only (play, pause, download, arrow-down), inline. No text glyphs as icons.
- `<title>Record Player — Apple Music on a record player for Mac</title>`, meta description, `og:image` = `assets/og.jpg` (make it: 1200×630 crop of `m3-playing.jpg` via `sips`), favicon `assets/icon.svg`.
- Responsive to 360px. `prefers-reduced-motion`: no spin travel, no entrance travel.
- Motion (step 9): signature = "index with preview" on the features names list is optional; required: entrances per section part (heading, text, picture staggered 60–90ms, rise 16–32px, IntersectionObserver, content visible without JS), hover/press/focus on all controls, the spinning label, a slow scale on the cta deck.
- Plain HTML/CSS/JS: `landing/index.html`, `landing/styles.css`, `landing/main.js`. No build step, no frameworks, no analytics.
- Write only inside `landing/`.
