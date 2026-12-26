// Shared by the Resolve panel (main.js) and the desktop app (../app/main.js): the
// window, the engine and the calls from the page. The page itself is sandboxed and
// only sees preload.js.
const { app, BrowserWindow, dialog, ipcMain } = require('electron');
const { spawn } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const HOME = process.env.MINECUT_HOME || path.join(os.homedir(), '.minecut');
const LOG = path.join(HOME, 'work', 'panel.log');

let window = null;
let job = null;
let clip = null; // the part of a video being worked on: { file, fps, start, end } in frames

function log(...parts) {
  fs.mkdirSync(path.dirname(LOG), { recursive: true });
  fs.appendFileSync(LOG, `${new Date().toISOString()} ${parts.join(' ')}\n`);
}

const send = (channel, data) => window?.webContents.send(`minecut:${channel}`, data);

/** Work on this clip from now on. Returns what the page shows about it. */
function open(next) {
  clip = next;
  return { name: path.basename(clip.file), fps: clip.fps, start: clip.start, end: clip.end };
}

/** Asks for a video file. Null when the user closes the dialog. */
async function pickVideo() {
  const choice = await dialog.showOpenDialog(window, {
    properties: ['openFile'],
    filters: [{ name: 'Video', extensions: ['mp4', 'mov', 'mkv', 'm4v', 'avi', 'webm'] }],
  });
  return choice.canceled ? null : choice.filePaths[0];
}

const tools = () => JSON.parse(fs.readFileSync(path.join(HOME, 'tools.json'), 'utf8'));

function analyze() {
  if (!clip) throw new Error('Choose a clip first.');
  if (job) throw new Error('Already analyzing. Wait for it to finish, or click Cancel.');
  const { ffmpeg, ffprobe } = tools();
  const engine = path.join(HOME, 'engine', process.platform === 'win32' ? 'minecut.exe' : 'minecut');
  const args = [
    'analyze', clip.file,
    '--work', path.join(HOME, 'work', 'panel'),
    '--ffmpeg', ffmpeg,
    '--ffprobe', ffprobe,
    '--start', String(clip.start),
    '--end', String(clip.end),
    '--fps', String(clip.fps),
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
        if (message.type === 'progress') send('progress', message);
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

function timelineName() {
  const now = new Date();
  return `minecut - ${[now.getHours(), now.getMinutes(), now.getSeconds()].map((n) => String(n).padStart(2, '0')).join('')}`;
}

/** Opens the window. `calls` are the host's own: source, browse, seek and build. */
function start(calls, { desktop = false, onReady, onQuit }) {
  for (const [name, run] of Object.entries({ ...calls, analyze, cancel })) {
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
      webPreferences: { preload: path.join(__dirname, 'preload.js'), additionalArguments: desktop ? ['--minecut-desktop'] : [] },
    });
    window.setMenuBarVisibility?.(false);
    window.on('closed', () => { window = null; cancel(); app.quit(); });
    window.loadFile(path.join(__dirname, 'index.html'), { query: { icons: require('url').pathToFileURL(path.join(HOME, 'icons')).href } });
    onReady?.(window);
  });
  app.on('window-all-closed', () => app.quit());
  app.on('will-quit', () => { cancel(); onQuit(); });
}

module.exports = { HOME, log, send, open, pickVideo, tools, timelineName, start, get clip() { return clip; } };
