// Record Player landing page, v3. Plain script, no dependencies.

// The download buttons start on the GitHub releases page (also in the markup), then
// point at the newest release's DMG once GitHub answers. Same as Monocle's site.
const RELEASES_API = 'https://api.github.com/repos/amit-kap/record-player/releases/latest';
const DOWNLOAD_URL = 'https://github.com/amit-kap/record-player/releases/latest';
// A hosted feedback form (Tally, Formspree or a Google Form), opened in a new tab. Empty until the form exists.
const FEEDBACK_URL = 'https://tally.so/r/9NW1VK'; // "Record Player User Feedbacks" on Tally
document.querySelectorAll('[data-download]').forEach((a) => { a.href = DOWNLOAD_URL; });
(async () => {
  try {
    const res = await fetch(RELEASES_API, { headers: { Accept: 'application/vnd.github+json' } });
    if (!res.ok) return;
    const dmg = ((await res.json()).assets || []).find((a) => /\.dmg$/i.test(a.name));
    if (dmg) document.querySelectorAll('[data-download]').forEach((a) => { a.href = dmg.browser_download_url; });
  } catch (_) { /* keep the releases page */ }
})();
document.querySelectorAll('[data-feedback]').forEach((a) => {
  // No dead link while there is no form: hide the footer column and the FAQ's sentence.
  if (!FEEDBACK_URL) { a.closest('.foot-col, [data-feedback-note]').hidden = true; return; }
  a.href = FEEDBACK_URL;
  a.target = '_blank';
  a.rel = 'noopener';
});

const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;

// ---- entrances: reveal once, in reading order ----
(() => {
  const els = [...document.querySelectorAll('[data-reveal]')];
  if (!('IntersectionObserver' in window)) { els.forEach((el) => el.classList.add('is-in')); return; }
  const io = new IntersectionObserver((entries) => {
    entries.forEach((e) => {
      if (!e.isIntersecting) return;
      e.target.classList.add('is-in');
      io.unobserve(e.target);
    });
  }, { rootMargin: '0px 0px -8% 0px', threshold: 0.05 });
  els.forEach((el) => io.observe(el));
})();

// ---- faq: one open at a time, the first open on load ----
(() => {
  const buttons = [...document.querySelectorAll('.qa button')];
  buttons.forEach((btn) => {
    btn.addEventListener('click', () => {
      const open = btn.getAttribute('aria-expanded') === 'true';
      buttons.forEach((b) => b.setAttribute('aria-expanded', 'false'));
      if (!open) btn.setAttribute('aria-expanded', 'true');
    });
  });
})();

// ---- now playing: the song keeps playing while the hero is on screen ----
(() => {
  const card = document.querySelector('.now');
  if (!card || reduceMotion) return;
  const bar = card.querySelector('.now-bar span');
  const elapsed = card.querySelector('.now-time span');
  const length = 4 * 60 + 46;
  let t = 68;
  let timer = null;
  const fmt = (s) => `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
  const tick = () => {
    t = t >= length ? 0 : t + 1;
    elapsed.textContent = fmt(t);
    bar.style.setProperty('--p', (t / length).toFixed(4));
  };
  // Ticks only while the card is visible, so a scrolled-away page does no work.
  new IntersectionObserver(([e]) => {
    if (e.isIntersecting && !timer) timer = setInterval(tick, 1000);
    if (!e.isIntersecting && timer) { clearInterval(timer); timer = null; }
  }).observe(card);
})();

// ---- groove rings: the light on the rings turns slowly, only while its section is on screen ----
(() => {
  if (reduceMotion || !('IntersectionObserver' in window)) return;
  document.querySelectorAll('.rings').forEach((rings) => {
    // The rings are far larger than the window, so watch the section they sit in.
    const section = rings.closest('header, footer');
    new IntersectionObserver(([e]) => rings.classList.toggle('is-turning', e.isIntersecting)).observe(section);
  });
})();

// ---- hero loop: the record spins only while the deck is on screen; with Reduce Motion the still stays ----
(() => {
  const video = document.querySelector('.stage > .spin');
  if (!video || reduceMotion || !('IntersectionObserver' in window)) return;
  video.addEventListener('playing', () => video.classList.add('is-playing'), { once: true });
  let inView = false;
  const sync = () => (inView && !document.hidden ? video.play().catch(() => {}) : video.pause());
  new IntersectionObserver(([e]) => { inView = e.isIntersecting; sync(); }, { threshold: 0.15 }).observe(video);
  // A page opened in the background may refuse to start; try again when it comes to the front.
  document.addEventListener('visibilitychange', sync);
})();
