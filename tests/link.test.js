// Run with: node --test tests/*.test.js
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { Link, readTimeline, cutTimeline, openedFile, PATIENCE } = require('../app/link.js');

// Exported by Resolve 21: one clip, trimmed to frames 300-3000 of a 60 fps video.
const exported = fs.readFileSync(path.join(__dirname, 'exported-by-resolve.otio'), 'utf8');
const until = async (check) => { for (let i = 0; i < 60 && !check(); i++) await new Promise((r) => setTimeout(r, 50)); assert.ok(check()); };
const videoClips = (timeline) => timeline.tracks.children[0].children.map((c) => [c.source_range.start_time.value, c.source_range.duration.value]);

test('reads the clip and its trim from a timeline', () => {
  const { file, fps, start, end } = readTimeline(exported);
  assert.deepStrictEqual({ file, fps, start, end }, { file: '/videos/mining session.mp4', fps: 60, start: 300, end: 3000 });
});

test('a cut read back has the same frames, also when the video has its own timecode', () => {
  const timecode = JSON.parse(exported);
  for (const track of timecode.tracks.children) for (const clip of track.children) {
    const media = clip.media_reference || clip.media_references[clip.active_media_reference_key];
    media.available_range.start_time.value += 216000;
    clip.source_range.start_time.value += 216000;
  }
  for (const [text, first] of [[exported, 0], [JSON.stringify(timecode), 216000]]) {
    const source = readTimeline(text);
    assert.deepStrictEqual([source.start, source.end], [300, 3000]);
    assert.deepStrictEqual(videoClips(cutTimeline(source, [{ start: 405, end: 447 }, { start: 531, end: 573 }], 'x')), [[first + 405, 42], [first + 531, 42]]);
  }
});

test('an opened file makes a timeline too', () => {
  assert.deepStrictEqual(videoClips(cutTimeline(openedFile('/a.mp4', 30, 900), [{ start: 30, end: 60 }], 'x')), [[30, 30]]);
});

test('passes timelines both ways and ends the old run when the script starts again', async () => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'minecut-link-'));
  const at = (name) => path.join(folder, name);
  const seen = [];
  const now = Math.floor(Date.now() / 1000);
  fs.writeFileSync(at(`timeline-${now - PATIENCE - 60}.otio`), exported); // too old: its script gave up
  const link = new Link(folder, (source) => seen.push(source.start));
  try {
    assert.deepStrictEqual(seen, []);
    fs.writeFileSync(at(`timeline-${now - 1}.otio`), exported.slice(0, 500)); // half written
    await new Promise((r) => setTimeout(r, 600));
    assert.deepStrictEqual(seen, []);
    fs.writeFileSync(at(`timeline-${now - 1}.otio`), exported);
    await until(() => seen.length === 1);
    assert.ok(fs.existsSync(at(`open-${now - 1}`)));

    const adding = link.add({ hello: 1 });
    await until(() => fs.existsSync(at(`cut-${now - 1}-1.otio`)));
    fs.writeFileSync(at(`done-${now - 1}-1.otio`), '{"made":1}');
    assert.deepStrictEqual(await adding, { made: 1 });

    fs.writeFileSync(at(`timeline-${now}.otio`), exported);
    await until(() => seen.length === 2);
    assert.deepStrictEqual(fs.readdirSync(folder), [`open-${now}`]);
  } finally {
    clearInterval(link.timer);
    fs.rmSync(folder, { recursive: true });
  }
});

test('a late reply cannot close the next timeline link', async () => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'minecut-switch-'));
  const now = Math.floor(Date.now() / 1000);
  const send = (id) => fs.writeFileSync(path.join(folder, `timeline-${id}.otio`), exported);
  send(now - 1);
  const link = new Link(folder, () => {});
  try {
    const pending = link.add({ name: 'first' });
    send(now);
    link.look();
    assert.equal(await pending, null);
    assert.deepEqual(fs.readdirSync(folder), [`open-${now}`]);
  } finally {
    clearInterval(link.timer);
    fs.rmSync(folder, { recursive: true });
  }
});
