// Run with: node --test tests/
const test = require('node:test');
const assert = require('node:assert');
const { planCut, safeRange } = require('../panel/cut.js');

const options = { fps: 60, start: 100, end: 1000, unit: 'frames', before: 10, after: 20, dedupe: true, every: 1 };
const at = (frame) => ({ frame });
const events = (cut) => cut.ranges.map((r) => r.event);

test('fast mining keeps every clip that fits after the last one', () => {
  // 200 overlaps 220, and 220 overlaps 240, but 200 and 240 fit side by side.
  const cut = planCut([at(200), at(220), at(240), at(300)], options);
  assert.deepStrictEqual(events(cut), [200, 240, 300]);
  assert.strictEqual(cut.overlaps, 1);
});

test('ranges stay inside the part of the clip used on the timeline', () => {
  const cut = planCut([at(105), at(990)], options);
  assert.deepStrictEqual(cut.ranges.map((r) => [r.start, r.end]), [[100, 125], [980, 1000]]);
});

test('seconds and frames give the same cut', () => {
  const seconds = planCut([at(300)], { ...options, unit: 'seconds', before: 0.5, after: 1 });
  assert.deepStrictEqual(seconds, planCut([at(300)], { ...options, before: 30, after: 60 }));
});

test('edges move outward off frames Resolve places one early', () => {
  assert.deepStrictEqual(safeRange(509, 530, 30), [508, 530]);
  assert.deepStrictEqual(safeRange(246, 490, 30), [244, 491]);
});

test('the installers fetch every texture the icons use', () => {
  const read = (name) => require('node:fs').readFileSync(`${__dirname}/../panel/${name}`, 'utf8');
  const icons = read('icons.js');
  const used = icons.slice(icons.indexOf('const ICONS'), icons.indexOf('const TINT')).match(/'[a-z_]+'/g).map((s) => s.slice(1, -1));
  assert.deepStrictEqual(read('icons.txt').trim().split('\n'), [...new Set(used)].sort());
});
