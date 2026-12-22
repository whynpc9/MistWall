const $ = s => document.querySelector(s);
const say = (en, zh) => chinese ? zh : en;
const calm = matchMedia('(prefers-reduced-motion: reduce)');
const night = matchMedia('(prefers-color-scheme: dark)');
const root = document.documentElement;
const desk = $('#desk'), win = $('#window'), cast = $('#cast');

const displays = [...desk.querySelectorAll('.display')].map(el => {
  const caption = el.querySelector('figcaption');
  const name = Object.assign(document.createElement('span'), { textContent: el.dataset.name });
  const state = Object.assign(document.createElement('span'), { className: 'state' });
  caption.append(name, state);
  const poster = new Image();
  poster.src = el.querySelector('video').poster;
  return { el, state, poster, name: el.dataset.name, screen: el.querySelector('.screen'), video: el.querySelector('video'), covered: false, light: 1 };
});

let paused = calm.matches || !!navigator.connection?.saveData;
let deskVisible = true;
let docked = null;     // the display the window currently fills
let touched = false;   // the visitor has moved the window

function start(video) {
  video.play().catch(error => {
    // Autoplay refused: show the truth and leave the button to start it.
    if (error.name === 'NotAllowedError') { paused = true; render(); }
  });
}

function render() {
  let playing = 0;
  for (const d of displays) {
    const on = !d.covered && !paused;
    playing += on;
    d.el.classList.toggle('off', !on);
    d.state.textContent = on ? say('Playing', '播放中') : say('Paused', '已暂停');
    const run = on && deskVisible;
    if (run && d.video.paused) start(d.video);
    if (!run && !d.video.paused) d.video.pause();
  }
  const count = say(`${playing} of ${displays.length} playing`, `${displays.length} 屏中 ${playing} 屏播放中`);
  if ($('#count').textContent !== count) $('#count').textContent = count;
  $('#all').textContent = paused ? say('Play all', '全部播放') : say('Pause all', '全部暂停');
  win.classList.toggle('on', displays.some(d => d.covered));
}

// The app pauses a display once windows cover 95% of it. Same rule here, on real geometry.
function measure() {
  const w = win.getBoundingClientRect();
  let changed = false;
  for (const d of displays) {
    const s = d.screen.getBoundingClientRect();
    const x = Math.min(w.right, s.right) - Math.max(w.left, s.left);
    const y = Math.min(w.bottom, s.bottom) - Math.max(w.top, s.top);
    const covered = x > 0 && y > 0 && x * y >= .95 * s.width * s.height;
    changed ||= covered !== d.covered;
    d.covered = covered;
  }
  if (changed) render();
}

function place(rect) {
  for (const side of ['left', 'top', 'width', 'height']) win.style[side] = rect ? rect[side] + 'px' : '';
}
function dock(display) {
  docked = display;
  if (display) {
    const o = desk.getBoundingClientRect(), s = display.screen.getBoundingClientRect();
    place({ left: s.left - o.left, top: s.top - o.top, width: s.width, height: s.height });
  } else place(null);
  $('#zoom').ariaLabel = display ? say('Move the window off the display', '把窗口移开') : say('Fill the nearest display', '铺满最近的屏幕');
  const until = performance.now() + 800;
  (function follow() { measure(); if (performance.now() < until) requestAnimationFrame(follow); })();
}

for (const d of displays) {
  d.screen.ariaLabel = say(`Cover ${d.name} with the window`, `用窗口盖住 ${d.name}`);
  d.screen.onclick = () => { touched = true; dock(d); };
}
$('#zoom').onclick = () => { touched = true; dock(docked ? null : displays[2]); };
$('#all').onclick = () => { paused = !paused; render(); };

win.onpointerdown = e => {
  if (e.button || e.target.id === 'zoom') return;
  if (e.pointerType === 'touch' && !e.target.closest('.titlebar')) return; // the body still scrolls the page
  touched = true;
  const o = desk.getBoundingClientRect();
  let w = win.getBoundingClientRect();
  const grabX = (e.clientX - w.left) / w.width, grabY = e.clientY - w.top;
  let moved = false;
  win.setPointerCapture(e.pointerId);
  win.onpointermove = m => {
    if (!moved && Math.hypot(m.clientX - e.clientX, m.clientY - e.clientY) < 4) return;
    if (!moved) {
      // Pull a filled window back to its own size, still under the pointer.
      moved = true; docked = null;
      win.classList.add('drag');
      place(null);
      w = win.getBoundingClientRect();
    }
    const top = desk.getBoundingClientRect().top;
    place({ left: m.clientX - o.left - grabX * w.width, top: m.clientY - top - Math.min(grabY, w.height - 8), width: w.width, height: w.height });
    measure();
  };
  win.onpointerup = win.onpointercancel = () => {
    win.onpointermove = win.onpointerup = win.onpointercancel = null;
    win.classList.remove('drag');
    if (!moved) return;
    const r = win.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2;
    dock(displays.find(d => {
      const s = d.screen.getBoundingClientRect();
      return x > s.left && x < s.right && y > s.top && y < s.bottom;
    }) || null);
  };
};

// Each playing display casts its colours onto the page. Tiny canvas, a few frames a second.
const ctx = cast.getContext('2d');
cast.width = 177; cast.height = 87;
function paint() {
  const c = cast.getBoundingClientRect(), k = cast.width / c.width;
  cast.height = Math.round(c.height * k) || 1;
  for (const d of displays) {
    d.light += ((d.covered || paused ? .25 : 1) - d.light) * (calm.matches ? 1 : .22);
    const s = d.screen.getBoundingClientRect(), pad = s.height * .13;
    const source = d.video.readyState > 1 ? d.video : d.poster;
    if (source === d.poster && !d.poster.complete) continue;
    ctx.globalAlpha = d.light;
    ctx.drawImage(source, (s.left - c.left - pad) * k, (s.top - c.top - pad * .4) * k, (s.width + 2 * pad) * k, (s.height + 2 * pad) * k);
  }
}
setInterval(() => { if (deskVisible && !document.hidden) paint(); }, 120);

new IntersectionObserver(([entry]) => { deskVisible = entry.isIntersecting; render(); }).observe(desk);
addEventListener('resize', () => dock(docked));

// Appearance: follow the system until the visitor picks a side.
let chosen = null, hoursVisible = false;
function appearance() {
  const theme = chosen || (night.matches ? 'dark' : 'light');
  root.dataset.theme = theme;
  for (const b of document.querySelectorAll('[data-set]')) b.ariaPressed = String(b.dataset.set === theme);
  for (const [name, video] of [['light', $('.day')], ['dark', $('.night')]]) {
    if (name === theme && hoursVisible && !paused) video.play().catch(() => {});
    else video.pause();
  }
}
for (const b of document.querySelectorAll('[data-set]')) b.onclick = () => { chosen = b.dataset.set; appearance(); };
night.onchange = appearance;
new IntersectionObserver(([entry]) => { hoursVisible = entry.isIntersecting; appearance(); }).observe($('#hours'));

calm.onchange = () => { if (calm.matches) { paused = true; render(); appearance(); } };
dock(null);
render();
appearance();
// Show the idea once: the window drifts over a display, that display stops, and the window steps back.
function show(display, delay) { setTimeout(() => { if (!touched && !paused) dock(display); }, delay); }
if (!paused) { show(displays[2], 2200); show(null, 6600); }
