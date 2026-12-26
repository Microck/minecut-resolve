// The panel inside Resolve Studio (a Workflow Integration). The free edition has no
// panels; it gets the same page from ../app/main.js.
const fs = require('fs');
const { safeRange } = require('./cut.js');
const host = require('./host.js');
// Copied from the user's own Resolve by the installer; not ours to redistribute.
const WorkflowIntegration = require('./WorkflowIntegration.node');

const PLUGIN_ID = 'dev.micr.minecut';

let current = null; // where the clip came from: media item, timeline, placement

// Initialize and GetResolve, not their newer Promise twins, which Resolve 20.0 lacks.
let resolve = null;
async function getProject() {
  if (!resolve) {
    if (!WorkflowIntegration.Initialize(PLUGIN_ID)) throw new Error('Could not connect to Resolve. Close this panel and open it again.');
    resolve = WorkflowIntegration.GetResolve();
  }
  const manager = await resolve.GetProjectManager();
  const project = await manager.GetCurrentProject();
  if (!project) throw new Error('Open a project in Resolve first.');
  return { resolve, manager, project, pool: await project.GetMediaPool() };
}

const list = (value) => (Array.isArray(value) ? value : value && typeof value === 'object' ? Object.values(value) : []);

async function describe(item, extra) {
  const file = await item.GetClipProperty('File Path');
  if (!file || !fs.existsSync(file)) throw new Error('This clip has no video file on this computer. Choose another clip.');
  const fps = Number(await item.GetClipProperty('FPS'));
  const total = Number(await item.GetClipProperty('Frames'));
  current = { item, file, fps, start: 0, end: total, ...extra };
  return host.open(current);
}

// The clip under the playhead, else the first clip on the timeline, else the clip
// selected in the Media Pool. No setup needed for the usual cases.
async function source() {
  const { project, pool } = await getProject();
  const timeline = await project.GetCurrentTimeline();
  if (timeline) {
    const items = list(await timeline.GetItemListInTrack('video', 1));
    const clip = (await timeline.GetCurrentVideoItem()) || items[0];
    const media = clip && (await clip.GetMediaPoolItem());
    if (media) {
      const start = Number(await clip.GetSourceStartFrame());
      return describe(media, {
        timeline,
        start,
        // Source frames, not timeline frames: the two differ when frame rates do.
        end: Number(await clip.GetSourceEndFrame()), // already exclusive on Resolve 21
        at: Number(await clip.GetStart()),
      });
    }
  }
  const [picked] = list(await pool.GetSelectedClips());
  if (picked) return describe(picked, {});
  return null;
}

async function browse() {
  const file = await host.pickVideo();
  if (!file) return null;
  const { pool } = await getProject();
  const [item] = list(await pool.ImportMedia([file]));
  if (!item) throw new Error('Resolve cannot read this file. Convert it to MP4 and try again.');
  return describe(item, {});
}

// Move Resolve's playhead to a break, while the source timeline is the open one.
async function seek(frame) {
  if (!current?.timeline) return false;
  const { project } = await getProject();
  const open = await project.GetCurrentTimeline();
  if (!open || (await open.GetUniqueId()) !== (await current.timeline.GetUniqueId())) return false;
  const rate = Number(await open.GetSetting('timelineFrameRate'));
  const at = current.at + Math.round(((frame - current.start) / current.fps) * rate);
  const base = Math.round(rate);
  const two = (n) => String(n).padStart(2, '0');
  const seconds = Math.floor(at / base);
  return open.SetCurrentTimecode(`${two(Math.floor(seconds / 3600))}:${two(Math.floor(seconds / 60) % 60)}:${two(seconds % 60)}:${two(at % base)}`);
}

async function build(ranges) {
  if (!current) throw new Error('Choose a clip first.');
  if (!ranges.length) throw new Error('Add at least one block.');
  const { manager, project, pool } = await getProject();
  const name = host.timelineName();
  // CreateTimelineFromClips keeps only the first range when all share one media item.
  const timeline = await pool.CreateEmptyTimeline(name);
  if (!timeline) throw new Error('Resolve did not create the timeline. Try again.');
  await project.SetCurrentTimeline(timeline);
  const clips = ranges.map((range) => {
    const [startFrame, endFrame] = safeRange(range.start, range.end, current.fps);
    return { mediaPoolItem: current.item, startFrame, endFrame };
  });
  await pool.AppendToTimeline(clips);
  const placed = list(await timeline.GetItemListInTrack('video', 1));
  const wrong = [];
  for (const [i, item] of placed.entries()) {
    const start = Number(await item.GetSourceStartFrame());
    if (start !== clips[i]?.startFrame) wrong.push(`${i}: ${start} instead of ${clips[i]?.startFrame}`);
  }
  host.log('build', name, `${placed.length}/${clips.length} clips`, wrong.length ? `misplaced ${wrong.join(', ')}` : 'all in place');
  if (placed.length !== clips.length) throw new Error(`Resolve added ${placed.length} of ${clips.length} clips. Try again.`);
  await manager.SaveProject();
  return { name, clips: placed.length, misplaced: wrong.length };
}

host.start({ source, browse, seek, build }, { onQuit: () => WorkflowIntegration.CleanUp() });
