const $ = (id) => document.getElementById(id);
const { planCut } = window.cutRules;

const settings = { mode: 'break', unit: 'seconds', before: 0.2, after: 0.5, dedupe: true, every: 1, sensitivity: 20, ...load() };
let clip = null; // { name, fps, start, end } from Resolve
let found = null; // engine result
let busy = false;
let timelinePending = false;
let made = false;
const off = new Set(); // stacks switched off
const single = new Map(); // frame -> in or out, when it differs from its stack

function load() {
  try { return JSON.parse(localStorage.getItem('minecut')) || {}; } catch { return {}; }
}
const save = () => localStorage.setItem('minecut', JSON.stringify(settings));

const NO_CLIP = window.minecut.desktop
  ? 'In Resolve, choose Workspace > Scripts > minecut. Or open a file.'
  : 'No clip found. Select a clip in Resolve or open a file.';

const plural = (n, one, many = `${one}s`) => (n === 1 ? one : many);
const clock = (frames) => {
  const s = Math.floor(frames / clip.fps);
  const mm = Math.floor(s / 60) % 60;
  const ss = String(s % 60).padStart(2, '0');
  return s >= 3600 ? `${Math.floor(s / 3600)}:${String(mm).padStart(2, '0')}:${ss}` : `${mm}:${ss}`;
};
const status = (text = '') => { $('status').textContent = text; };

async function ask(name, ...args) {
  const answer = await window.minecut[name](...args);
  if (!answer.ok) throw new Error(answer.message);
  return answer.value;
}

// The slider runs from 0 (only the surest) to 45 (every candidate, score 0.25).
const visible = (e) => e.score >= (70 - settings.sensitivity) / 100 && (settings.mode === 'both' || e.action === settings.mode);
const included = (e) => single.get(e.frame) ?? !off.has(e.stack);

const isOre = (e) => e.name.endsWith(' ore') || e.name === 'Ancient debris';

function plan() {
  const events = found.events.filter((e) => visible(e) && included(e));
  return planCut(events, { ...settings, fps: clip.fps, start: found.start, end: found.end });
}

function stacks() {
  const groups = new Map();
  for (const e of found.events.filter(visible)) {
    if (!groups.has(e.stack)) groups.set(e.stack, []);
    groups.get(e.stack).push(e);
  }
  return [...groups].sort((a, b) => b[1].length - a[1].length);
}

function button(className, pressed, label, onClick) {
  const el = document.createElement('button');
  el.className = className;
  el.setAttribute('aria-pressed', pressed);
  el.setAttribute('aria-label', label);
  el.addEventListener('click', onClick);
  return el;
}
function image(src) {
  const img = new Image();
  img.src = src;
  img.alt = '';
  return img;
}

function drawStacks() {
  const focused = document.activeElement?.dataset?.stack;
  $('stacks').replaceChildren(...stacks().map(([id, events]) => {
    const inside = events.filter(included).length;
    const el = button('stack', inside > 0, `${events[0].name}, ${events[0].action === 'break' ? 'broken' : 'placed'}, ${inside} of ${events.length} added`, () => {
      inside > 0 ? off.add(id) : off.delete(id);
      for (const e of found.events) if (e.stack === id) single.delete(e.frame);
      draw();
    });
    el.dataset.stack = id;
    const best = events.reduce((a, b) => (b.score > a.score ? b : a));
    const count = document.createElement('b');
    count.textContent = inside && inside < events.length ? `${inside}/${events.length}` : events.length;
    const name = document.createElement('span');
    name.textContent = best.name;
    const icon = document.createElement('canvas');
    drawIcon(icon, best.name).catch((error) => status(error.message));
    el.append(icon, count, name);
    return el;
  }));
  if (focused) $('stacks').querySelector(`[data-stack="${focused}"]`)?.focus();
}

function drawFilm() {
  // Tiles are reused so toggling one does not reload every picture.
  const tiles = new Map([...$('film').children].map((el) => [Number(el.dataset.frame), el]));
  const shown = found.events.filter(visible);
  $('film').replaceChildren(...shown.map((e) => {
    let el = tiles.get(e.frame);
    if (!el) {
      el = button('shot', true, '', () => {
        single.set(e.frame, !included(e));
        show(e);
        draw();
        el.focus({ preventScroll: true });
      });
      el.dataset.frame = e.frame;
      const time = document.createElement('span');
      time.textContent = clock(e.frame - found.start);
      el.append(image(e.image), time);
    }
    el.setAttribute('aria-pressed', included(e));
    const what = e.action === 'break' ? 'break' : 'placement';
    const time = clock(e.frame - found.start);
    el.setAttribute('aria-label', `${e.name}, ${what} at ${time}`);
    return el;
  }));
  $('moments-title').textContent = { break: 'Breaks', place: 'Placements', both: 'Breaks and placements' }[settings.mode];
  $('moments').hidden = !shown.length;
  $('sensitivity-count').textContent = `${shown.length} found`;
}

// Resolve's playhead goes to the moment. The desktop app cannot move it, so it gets the
// video file back and plays the moment here, from Before to After.
let stopAt = 0;
async function show(e) {
  const moment = await ask('seek', e.frame).catch(() => null);
  if (!moment?.file) return;
  const player = $('player');
  const [range] = planCut([e], { ...settings, every: 1, fps: clip.fps, start: found.start, end: found.end }).ranges;
  if (player.getAttribute('src') !== moment.file) player.src = moment.file;
  player.hidden = false;
  stopAt = range.end / clip.fps;
  player.currentTime = range.start / clip.fps;
  player.play().catch(() => {}); // a newer click interrupts it, or the error event tells
}
$('player').addEventListener('timeupdate', () => { if ($('player').currentTime >= stopAt) $('player').pause(); });
$('player').addEventListener('error', () => {
  $('player').hidden = true;
  status('This video cannot be played here. Use the pictures instead.');
});

function drawWave(ranges) {
  const canvas = $('wave');
  const scale = devicePixelRatio || 1;
  const { clientWidth: w, clientHeight: h } = canvas;
  canvas.width = w * scale;
  canvas.height = h * scale;
  const g = canvas.getContext('2d');
  g.scale(scale, scale);
  const x = (frame) => 4 + ((frame - found.start) / (found.end - found.start)) * (w - 8);
  g.fillStyle = 'rgba(244,181,68,.22)';
  for (const r of ranges) g.fillRect(x(r.start), 2, Math.max(1, x(r.end) - x(r.start)), h - 4);
  g.fillStyle = '#4b505c';
  const span = found.wave_end - found.wave_start;
  for (let px = 4; px < w - 4; px += 4) {
    const at = (v) => ((found.start + ((v - 4) / (w - 8)) * (found.end - found.start) - found.wave_start) / span) * found.wave.length;
    const part = found.wave.slice(Math.floor(at(px)), Math.max(Math.floor(at(px)) + 1, Math.floor(at(px + 4))));
    const height = Math.max(2, Math.round((Math.max(0, ...part) * (h - 22)) / 4) * 4);
    g.fillRect(px, h - 4 - height, 3, height);
  }
  for (const e of found.events.filter(visible)) {
    g.fillStyle = included(e) ? '#f4b544' : '#5a5f6b';
    g.fillRect(Math.round(x(e.frame)) - 2, 5, 5, 5);
  }
}

function draw() {
  for (const el of document.querySelectorAll('[data-mode]')) el.setAttribute('aria-pressed', el.dataset.mode === settings.mode);
  $('clip-name').textContent = clip ? clip.name : NO_CLIP;
  for (const key of ['before', 'after', 'every']) if (document.activeElement !== $(key)) $(key).value = settings[key];
  for (const el of document.querySelectorAll('[data-unit-name]')) el.textContent = settings.unit === 'seconds' ? 's' : 'fr';
  $('unit').textContent = settings.unit === 'seconds' ? 'Seconds' : 'Frames';
  $('unit').setAttribute('aria-label', settings.unit === 'seconds' ? 'Use frames' : 'Use seconds');
  $('dedupe').checked = settings.dedupe;
  $('sensitivity').value = settings.sensitivity;
  for (const id of ['use-timeline', 'browse']) $(id).disabled = busy;

  const ready = Boolean(found) && !busy;
  $('recording').hidden = $('presets').hidden = $('stats').hidden = $('create').hidden = !ready;
  $('progress').hidden = !busy;
  $('analyze').disabled = !clip && !busy;
  $('analyze').textContent = busy ? 'Cancel' : found ? 'Analyze again' : 'Analyze';
  $('analyze').classList.toggle('first', !found && !busy);
  if (!ready) {
    $('stacks').replaceChildren();
    $('film').replaceChildren();
    $('moments').hidden = true;
    $('blocks-note').textContent = busy ? '' : 'Analyze a clip to find blocks.';
    return;
  }

  drawStacks();
  drawFilm();
  const any = found.events.some(visible);
  $('ores').hidden = !found.events.some((e) => visible(e) && isOre(e));
  $('blocks-note').textContent = any ? '' : settings.mode === 'both' ? 'No blocks found. Raise sensitivity.' : 'No blocks found. Raise sensitivity or choose Both.';
  const cut = plan();
  drawWave(cut.ranges);
  $('clips').textContent = cut.ranges.length;
  $('clips-word').textContent = plural(cut.ranges.length, 'clip');
  $('length').textContent = clock(cut.frames);
  $('overlaps').textContent = cut.overlaps;
  $('overlaps-word').textContent = plural(cut.overlaps, 'overlap');
  $('create').disabled = !cut.ranges.length;
  $('create').textContent = made ? 'Create new timeline' : 'Create timeline';
}

async function choose(how) {
  try {
    const next = await ask(how);
    if (!next && how === 'browse') return; // dialog closed
    clip = next;
    found = null;
    made = false;
    $('player').hidden = true;
    $('player').removeAttribute('src');
    status();
  } catch (error) {
    status(error.message);
  }
  draw();
}

async function analyze() {
  if (busy) return ask('cancel');
  const previous = found;
  busy = true;
  progress({ stage: 'Starting analysis', fraction: 0 });
  draw();
  try {
    const result = await ask('analyze');
    if (result) {
      found = result;
      made = false;
      off.clear();
      single.clear();
    } else {
      found = previous;
    }
    status();
  } catch (error) {
    found = previous;
    status(error.message);
  }
  busy = false;
  if (timelinePending) {
    timelinePending = false;
    return choose('source');
  }
  draw();
}

function progress({ stage, fraction }) {
  const percent = Math.round(fraction * 100);
  $('progress').firstElementChild.style.clipPath = `inset(0 ${100 - percent}% 0 0)`;
  $('progress').setAttribute('aria-valuenow', percent);
  if (busy) status(`${stage}, ${percent}%`);
}

async function create() {
  $('create').disabled = true;
  status('Creating timeline…');
  try {
    const result = await ask('build', plan().ranges);
    made = Boolean(result.clips);
    status(result.message ?? `Timeline created: ${result.name}`);
  } catch (error) {
    status(error.message);
  }
  draw();
}

function set(change) {
  Object.assign(settings, change);
  save();
  draw();
}

for (const el of document.querySelectorAll('[data-mode]')) el.addEventListener('click', () => set({ mode: el.dataset.mode }));
$('use-timeline').addEventListener('click', () => choose('source'));
$('browse').addEventListener('click', () => choose('browse'));
$('analyze').addEventListener('click', analyze);
$('create').addEventListener('click', create);
$('ores').addEventListener('click', () => {
  off.clear();
  single.clear();
  for (const e of found.events) if (!isOre(e)) off.add(e.stack);
  draw();
});
$('all').addEventListener('click', () => { off.clear(); single.clear(); draw(); });
$('none').addEventListener('click', () => { for (const e of found.events) off.add(e.stack); single.clear(); draw(); });
$('dedupe').addEventListener('change', (e) => set({ dedupe: e.target.checked }));
$('sensitivity').addEventListener('input', (e) => set({ sensitivity: Number(e.target.value) }));
for (const key of ['before', 'after', 'every']) {
  $(key).addEventListener('change', (e) => {
    const value = parseFloat(e.target.value.replace(',', '.'));
    e.target.blur();
    if (!(value >= 0)) return draw();
    set({ [key]: key === 'every' ? Math.max(1, Math.round(value)) : settings.unit === 'frames' ? Math.round(value) : Math.round(value * 100) / 100 });
  });
  $(key).addEventListener('focus', (e) => e.target.select());
}
$('unit').addEventListener('click', () => {
  const fps = clip?.fps || 60;
  const seconds = settings.unit === 'frames';
  const convert = (v) => (seconds ? Math.round((v / fps) * 100) / 100 : Math.round(v * fps));
  set({ unit: seconds ? 'seconds' : 'frames', before: convert(settings.before), after: convert(settings.after) });
});
addEventListener('resize', () => found && !busy && drawWave(plan().ranges));
window.minecut.onProgress(progress);
window.minecut.onTimeline(() => {
  if (busy) timelinePending = true;
  else choose('source');
});
draw();
choose('source');
