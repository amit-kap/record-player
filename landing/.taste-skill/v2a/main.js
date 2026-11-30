// Record Player landing page. Plain script, no dependencies.

// The one place to change the download link (the markup carries the same placeholder).
const DOWNLOAD_URL = 'RecordPlayer-0.1.0.dmg';
document.querySelectorAll('[data-download]').forEach((a) => { a.href = DOWNLOAD_URL; });

const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches;

// ---- entrances: reveal once, in reading order ----
(() => {
  const els = [...document.querySelectorAll('[data-reveal], [data-reveal-record]')];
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

// ---- the hero record: 33 1/3 rpm = 1.8 s per turn; ease in over 1 s, ease out over 1 s ----
(() => {
  const label = document.getElementById('label');
  const button = document.getElementById('play');
  if (!label || !button) return;
  const use = button.querySelector('use');
  const audio = new Audio('assets/sample.mp3');
  audio.loop = true;
  audio.preload = 'none';

  const FULL = 360 / 1.8;   // degrees per second
  const RAMP = 1;           // seconds to reach or leave full speed
  let angle = 0, speed = 0, target = 0, last = 0, raf = 0;

  function frame(t) {
    const dt = Math.min(0.05, (t - last) / 1000);
    last = t;
    const step = (FULL / RAMP) * dt;
    if (speed < target) speed = Math.min(target, speed + step);
    else if (speed > target) speed = Math.max(0, speed - step);
    angle = (angle + speed * dt) % 360;
    label.style.transform = 'rotate(' + angle.toFixed(2) + 'deg)';
    if (speed === 0 && target === 0) { raf = 0; return; }
    raf = requestAnimationFrame(frame);
  }
  function run() {
    if (raf) return;
    last = performance.now();
    raf = requestAnimationFrame(frame);
  }

  let fade = 0;
  function fadeOut() {
    clearInterval(fade);
    fade = setInterval(() => {
      audio.volume = Math.max(0, audio.volume - 0.1);
      if (audio.volume <= 0) { clearInterval(fade); audio.pause(); audio.volume = 1; }
    }, 100);
  }

  function setState(on) {
    button.setAttribute('aria-pressed', String(on));
    button.setAttribute('aria-label', on ? 'Stop the sample' : 'Play the sample');
    use.setAttribute('href', on ? '#i-pause' : '#i-play');
  }

  let playing = false;
  button.addEventListener('click', () => {
    playing = !playing;
    setState(playing);
    if (playing) {
      clearInterval(fade);
      audio.volume = 1;
      audio.play().catch(() => { playing = false; target = 0; setState(false); });
      target = reduced ? 0 : FULL;
    } else {
      target = 0;
      fadeOut();
    }
    run();
  });
})();

// ---- showcase tabs: Library / Search ----
(() => {
  const tabs = [...document.querySelectorAll('.tab')];
  tabs.forEach((tab) => {
    tab.addEventListener('click', () => select(tab));
    tab.addEventListener('keydown', (e) => {
      if (e.key !== 'ArrowRight' && e.key !== 'ArrowLeft') return;
      const next = tabs[(tabs.indexOf(tab) + (e.key === 'ArrowRight' ? 1 : tabs.length - 1)) % tabs.length];
      select(next); next.focus();
    });
  });
  function select(active) {
    tabs.forEach((t) => {
      const on = t === active;
      t.setAttribute('aria-selected', String(on));
      t.tabIndex = on ? 0 : -1;
      document.getElementById(t.getAttribute('aria-controls')).hidden = !on;
    });
  }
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
