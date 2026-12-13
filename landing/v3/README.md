# Record Player landing page (v3)

1. **Purpose:** the download page. Built 2026-12-07 from the Duet frame "Hero B · Chrome and groove" (`Record Player.duet`, page "Landing v3"). v2 stays in `../`, v1 in `../../site/`.
2. **Sections:** hero (pitch, download, the deck with a Now Playing card), features (five cards), FAQ (six questions), footer (closing call to download, columns, legal line).
3. **Stack:** plain HTML, CSS and JS. No build step.
   1. Run: `python3 -m http.server 4323 --directory landing/v3` from the project root, then open http://localhost:4323.
   2. Or start `landing-v3` from `.claude/launch.json`.
4. **Images:** `assets/` holds web-sized WebP and JPEG files made from the Blender renders in `../assets/v3/` (the PNG originals, about 38 MB, stay out of git). The hero loop (`hero-deck.mp4` H.264, `hero-deck.hevc.mp4` HEVC) and its poster `hero-deck.webp` come from 54 frames rendered with contrasty lighting and a full-circle cover label.
5. **Motion:** entrances fade up once, the download button lifts and glows on hover, FAQ answers open with a height and fade, the Now Playing clock runs while it is on screen, and the record spins: a seamless 1.8 s loop (one turn at 33⅓ rpm) that plays only while the deck is on screen and fades in over its own first frame. With Reduce Motion, things only fade and the still stays.
6. **Open items:**
   1. **Download link:** the buttons fetch the newest GitHub release's DMG (`scripts/release.sh --publish`) and fall back to the releases page.
   2. **Feedback link:** a hosted form (Tally, Formspree or a Google Form) that opens in a new tab. It's the Tally form "Record Player User Feedbacks" (https://tally.so/r/9NW1VK), set in `FEEDBACK_URL` in `main.js`. With no URL, the footer's Early access column and the FAQ's "Send feedback" sentence hide.
   3. **View and theme pictures:** rendered from the app with `--snapshot` (Studio lighting; views at 704×448, themes from the side at 704×400), most recently for 1.1 (backlog T44). The hero loop, tonearm, label and low-front pictures were rendered again in Blender from the current model for 1.1 (backlog T45): the loop and low-front with their shots in `Models/render.py`, the tonearm card with `HERO_CAMERA="-0.06,-0.44,0.15/0.03,-0.03,0.025/50/4"` and the label card with `HERO_CAMERA="-0.048,-0.21,0.68/-0.048,-0.005,0.0/78"` (`Models/render_hero.py`, 2000 by 1000, scaled to 1600 by 800).
   4. **Mobile:** a first pass only; the mobile design comes after the desktop is final.
   5. **Album art:** the hero shows Foo Fighters' *Wasting Light* cover. Kept for the public page (Amit, 2026-12-07).
7. **Deploy:** `scripts/deploy-site.sh` uploads this folder to Cloudflare Workers static assets (Worker `record-player`, `wrangler.jsonc` at the project root), served at https://record-player.amitkap.com. `.assetsignore` keeps this README out; `_headers` sets caching.
