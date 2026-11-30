// Record Player landing page. Plain script, no dependencies.

// The one place to change the download link (the markup carries the same placeholder).
const DOWNLOAD_URL = 'RecordPlayer-0.1.0.dmg';
document.querySelectorAll('[data-download]').forEach((a) => { a.href = DOWNLOAD_URL; });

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
  }, { rootMargin: '0px 0px -10% 0px', threshold: 0.05 });
  els.forEach((el) => io.observe(el));
})();

// ---- faq cards: one open at a time, first open on load ----
(() => {
  const buttons = [...document.querySelectorAll('.card-btn')];
  buttons.forEach((btn) => {
    btn.addEventListener('click', () => {
      const open = btn.getAttribute('aria-expanded') === 'true';
      buttons.forEach((b) => {
        b.setAttribute('aria-expanded', 'false');
        document.getElementById(b.getAttribute('aria-controls')).hidden = true;
      });
      if (!open) {
        btn.setAttribute('aria-expanded', 'true');
        document.getElementById(btn.getAttribute('aria-controls')).hidden = false;
      }
    });
  });
})();
