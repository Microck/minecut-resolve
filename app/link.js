// The free edition of Resolve has no panels, but it can run a small script from its
// menu (minecut.lua). The script and this app pass timelines to each other as
// OpenTimelineIO files in one folder:
//   timeline-<id>.otio   script: the timeline that was open when it was chosen
//   open-<id>            app: listening, keep waiting for cuts (deleted when done)
//   cut-<id>-<n>.otio    app: the n-th new timeline to add
//   done-<id>-<n>.otio   script: that timeline as Resolve made it
// <id> is the time in seconds. A script can read no files, only see that they exist.
const fs = require('fs');
const path = require('path');
const { fileURLToPath } = require('url');
const { safeRange } = require('../panel/cut.js');

/** How long the script waits for the app to answer. Must match minecut.lua. */
const PATIENCE = 120;

const time = (value, rate) => ({ OTIO_SCHEMA: 'RationalTime.1', rate, value });
const mediaOf = (clip) => clip.media_reference || clip.media_references?.[clip.active_media_reference_key];

/** The recording on a timeline Resolve exported: the longest clip on its first video track. */
function readTimeline(text) {
  const timeline = JSON.parse(text);
  const clips = (track) => track.children.filter((c) => c.OTIO_SCHEMA.startsWith('Clip') && c.source_range && mediaOf(c)?.target_url);
  const track = timeline.tracks.children.find((t) => t.kind === 'Video' && clips(t).length);
  if (!track) return null;
  const seconds = (clip) => clip.source_range.duration.value / clip.source_range.duration.rate;
  const clip = clips(track).reduce((best, c) => (seconds(c) > seconds(best) ? c : best));
  const media = mediaOf(clip);
  const whole = media.available_range;
  const fps = whole.duration.rate;
  // Clips with a recorded timecode start counting there, not at zero.
  const first = whole.start_time.value;
  const start = Math.round((clip.source_range.start_time.value / clip.source_range.start_time.rate) * fps) - first;
  return {
    file: media.target_url.startsWith('file:') ? fileURLToPath(media.target_url) : media.target_url,
    fps, start, end: start + Math.round(seconds(clip) * fps), first, media, rate: timeline.global_start_time.rate,
  };
}

/** A timeline with one short clip, picture and sound, for each range. */
function cutTimeline(source, ranges, name) {
  const { fps } = source;
  const track = (kind) => ({
    OTIO_SCHEMA: 'Track.1', name: `${kind} 1`, kind, metadata: {}, source_range: null, effects: [], markers: [], enabled: true,
    children: ranges.map((range, i) => {
      const [start, end] = safeRange(range.start, range.end, fps);
      return {
        OTIO_SCHEMA: 'Clip.2', name: path.basename(source.file), enabled: true, effects: [], markers: [],
        metadata: { Resolve_OTIO: { 'Link Group ID': i + 1 } }, // keeps picture and sound together
        source_range: { OTIO_SCHEMA: 'TimeRange.1', start_time: time(source.first + start, fps), duration: time(end - start, fps) },
        media_references: { DEFAULT_MEDIA: source.media }, active_media_reference_key: 'DEFAULT_MEDIA',
      };
    }),
  });
  return {
    OTIO_SCHEMA: 'Timeline.1', name, metadata: {}, global_start_time: time(Math.round(source.rate) * 3600, source.rate),
    tracks: { OTIO_SCHEMA: 'Stack.1', name: '', metadata: {}, source_range: null, effects: [], markers: [], enabled: true, children: [track('Video'), track('Audio')] },
  };
}

/** Media details for a video the user opened from a file instead of a timeline. */
function openedFile(file, fps, frames) {
  const media = {
    OTIO_SCHEMA: 'ExternalReference.1', name: path.basename(file), metadata: {}, available_image_bounds: null, target_url: file,
    available_range: { OTIO_SCHEMA: 'TimeRange.1', start_time: time(0, fps), duration: time(frames, fps) },
  };
  return { file, fps, start: 0, end: frames, first: 0, media, rate: fps };
}

class Link {
  /** `onTimeline` is called each time the user runs the script in Resolve. */
  constructor(folder, onTimeline) {
    this.folder = folder;
    this.onTimeline = onTimeline;
    this.id = null;
    this.cuts = 0;
    fs.mkdirSync(folder, { recursive: true });
    this.timer = setInterval(() => this.look(), 400);
    this.look();
  }

  at(name) { return path.join(this.folder, name); }

  look() {
    const ids = fs.readdirSync(this.folder).map((name) => Number(/^timeline-(\d+)\.otio$/.exec(name)?.[1])).filter(Boolean);
    const id = Math.max(0, ...ids);
    if (id <= (this.id || 0) || Date.now() / 1000 - id > PATIENCE) return;
    let source;
    try {
      source = readTimeline(fs.readFileSync(this.at(`timeline-${id}.otio`), 'utf8'));
    } catch (error) {
      if (error instanceof SyntaxError) return; // Resolve is still writing it
      throw error;
    }
    this.id = id;
    this.cuts = 0;
    this.clean(`open-${id}`); // an earlier run of the script stops when its file goes
    fs.writeFileSync(this.at(`open-${id}`), '');
    this.onTimeline(source);
  }

  /** Has the script add this timeline. Returns it as Resolve made it, or null if nobody answers. */
  async add(timeline) {
    if (!this.id) return null;
    const id = this.id;
    const cut = `${id}-${++this.cuts}.otio`;
    // Renamed into place, so the script never sees half a file.
    fs.writeFileSync(this.at('writing'), JSON.stringify(timeline));
    fs.renameSync(this.at('writing'), this.at(`cut-${cut}`));
    for (let tries = 0; tries < 60; tries++) {
      await new Promise((done) => setTimeout(done, 250));
      if (this.id !== id) return null;
      try {
        return JSON.parse(fs.readFileSync(this.at(`done-${cut}`), 'utf8'));
      } catch { /* not there yet, or half written */ }
    }
    this.close();
    return null;
  }

  clean(keep) {
    for (const name of fs.readdirSync(this.folder)) if (name !== keep) fs.rmSync(this.at(name));
  }

  /** The script is gone or the app quits: forget this run. */
  close() {
    this.id = null;
    this.clean();
  }
}

module.exports = { Link, readTimeline, cutTimeline, openedFile, PATIENCE };
