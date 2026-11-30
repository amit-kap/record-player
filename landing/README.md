# Record Player landing page (v2)

1. **Purpose:** launch page for the friends' build. Built 2026-11-30; v1 (coming soon) stays in `../site/`.
   1. **First screen:** the pitch, the download, what you need (Apple Music subscription, macOS 15+, Apple ID) and one image of the full app.
   2. **Below:** six questions, then the footer.
2. **Stack:** plain HTML, CSS and JS (`index.html`, `styles.css`, `main.js`). No build step.
   1. Run: `python3 -m http.server 4322 --directory landing` from the project root, then open http://localhost:4322.
   2. Or start `landing-v2` from `.claude/launch.json`.
3. **Signups:** none. A launch page has no waitlist.
4. **Open items:**
   1. **The app image is a stand-in.** `assets/app.webp` is the M5 window playing a test record. Replace it with a fresh screenshot of the app playing an Apple Music album, with the panel open (Cmd-Shift-4, Space, click the window). Keep the file name, or update `width`/`height` on the `<img>`.
   2. **The DMG isn't hosted.** The button points to `RecordPlayer-0.1.0.dmg`, next to the page. Change `DOWNLOAD_URL` in `main.js`.
   3. **Deploying** isn't set up. The page is local only.
5. **Checks:** taste-skill's inspector passes everything except "at least four pictures". Amit asked for exactly one image, so that rule is overridden on purpose.
6. **Unused files:** the earlier long version is kept in `.taste-skill/v2a/`. `assets/` still holds its images; only `app.webp`, `icon.svg` and `og.jpg` are used.
