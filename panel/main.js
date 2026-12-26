// Electron main process of the Resolve Workflow Integration: talks to Resolve and
// runs the engine. The page itself is sandboxed and only sees preload.js.
const { app, BrowserWindow, dialog, ipcMain } = require('electron');
const { spawn } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { safeRange } = require('./cut.js');
// Copied from the user's own Resolve by the installer; not ours to redistribute.
const WorkflowIntegration = require('./WorkflowIntegration.node');

const PLUGIN_ID = 'dev.micr.minecut';
const HOME = process.env.MINECUT_HOME || path.join(os.homedir(), '.minecut');
const LOG = path.join(HOME, 'work', 'panel.log');

let window = null;
let job = null;
let current = null; // what the panel is working on: media item, timeline, placement

function log(...parts) {
  fs.mkdirSync(path.dirname(LOG), { recursive: true });
  fs.appendFileSync(LOG, `${new Date().toISOString()} ${parts.join(' ')}\n`);
}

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
  return { name: path.basename(file), fps, start: current.start, end: current.end };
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
  const choice = await dialog.showOpenDialog(window, {
    properties: ['openFile'],
    filters: [{ name: 'Video', extensions: ['mp4', 'mov', 'mkv', 'm4v', 'avi', 'webm'] }],
  });
  if (choice.canceled) return null;
  const { pool } = await getProject();
  const [item] = list(await pool.ImportMedia([choice.filePaths[0]]));
  if (!item) throw new Error('Resolve cannot read this file. Convert it to MP4 and try again.');
  return describe(item, {});
}

function analyze() {
  if (!current) throw new Error('Choose a clip first.');
  if (job) throw new Error('Already analyzing. Wait for it to finish, or click Cancel.');
  const tools = JSON.parse(fs.readFileSync(path.join(HOME, 'tools.json'), 'utf8'));
  const engine = path.join(HOME, 'engine', process.platform === 'win32' ? 'minecut.exe' : 'minecut');
  const args = [
    'analyze', current.file,
    '--work', path.join(HOME, 'work', 'panel'),
    '--ffmpeg', tools.ffmpeg,
    '--ffprobe', tools.ffprobe,
    '--start', String(current.start),
    '--end', String(current.end),
    '--fps', String(current.fps),
  ];
  log('analyze', JSON.stringify(args));
  return new Promise((done, fail) => {
    const child = spawn(engine, args);
    job = child;
    let buffer = '';
    let errors = '';
    let answer = null;
    child.stderr.on('data', (chunk) => { errors = (errors + chunk).slice(-4000); });
    child.stdout.on('data', (chunk) => {
      buffer += chunk;
      const lines = buffer.split('\n');
      buffer = lines.pop();
      for (const line of lines) {
        let message;
        try { message = JSON.parse(line); } catch { continue; }
        if (message.type === 'progress') window?.webContents.send('minecut:progress', message);
        else answer = message;
      }
    });
    child.on('error', (error) => { job = null; log('spawn', error.message); fail(new Error('minecut is not fully installed. Run the minecut installer again.')); });
    child.on('close', (code) => {
      job = null;
      if (child.killed) return done(null);
      if (answer?.type === 'result') return done(JSON.parse(fs.readFileSync(answer.path, 'utf8')));
      log('engine exit', code, errors);
      fail(new Error(answer?.message || `Analysis stopped. Try again, or check ${LOG}.`));
    });
  });
}

function cancel() {
  job?.kill();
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
  const now = new Date();
  const stamp = [now.getHours(), now.getMinutes(), now.getSeconds()].map((n) => String(n).padStart(2, '0')).join('');
  const name = `minecut - ${stamp}`;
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
  log('build', name, `${placed.length}/${clips.length} clips`, wrong.length ? `misplaced ${wrong.join(', ')}` : 'all in place');
  if (placed.length !== clips.length) throw new Error(`Resolve added ${placed.length} of ${clips.length} clips. Try again.`);
  await manager.SaveProject();
  return { name, clips: placed.length, misplaced: wrong.length };
}

for (const [name, run] of Object.entries({ source, browse, analyze, cancel, seek, build })) {
  ipcMain.handle(`minecut:${name}`, async (_event, ...args) => {
    try {
      return { ok: true, value: await run(...args) };
    } catch (error) {
      log(name, error.stack || error);
      return { ok: false, message: error.message };
    }
  });
}

app.whenReady().then(() => {
  window = new BrowserWindow({
    width: 440,
    height: 860,
    minWidth: 380,
    minHeight: 560,
    useContentSize: true,
    title: 'minecut',
    backgroundColor: '#212329',
    webPreferences: { preload: path.join(__dirname, 'preload.js') },
  });
  window.setMenuBarVisibility?.(false);
  window.on('closed', () => { window = null; cancel(); app.quit(); });
  window.loadFile('index.html');
});
app.on('window-all-closed', () => app.quit());
app.on('will-quit', () => { cancel(); WorkflowIntegration.CleanUp(); });
