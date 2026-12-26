// The desktop app for the free edition of Resolve. Same page as the panel; Resolve is
// reached through a menu script (link.js) or, without it, a timeline file.
const { dialog, app } = require('electron');
const { execFile } = require('child_process');
const { promisify } = require('util');
const fs = require('fs');
const { pathToFileURL } = require('url');
const path = require('path');
const host = require('../panel/host.js');
const { Link, cutTimeline, openedFile } = require('./link.js');

let link = null;
let sourceSession = null;
let onTimeline = null; // the clip on the timeline the user last sent
let window = null;

function open(source) {
  if (!fs.existsSync(source.file)) throw new Error('This clip has no video file on this computer. Choose another clip.');
  sourceSession = link?.id;
  return host.open(source);
}

const source = () => (onTimeline ? open(onTimeline) : null);

async function browse() {
  const file = await host.pickVideo();
  if (!file) return null;
  const { stdout } = await promisify(execFile)(host.tools().ffprobe, ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=r_frame_rate,avg_frame_rate,duration:format=duration', '-of', 'json', file]);
  const { streams: [video], format } = JSON.parse(stdout);
  if (!video) throw new Error('This file has no video. Choose another file.');
  // Resolve counts uneven recordings at their base rate.
  const [a, b] = video.r_frame_rate.split('/').map(Number);
  return open(openedFile(file, a / b, Math.round((Number(video.duration || format.duration) * a) / b)));
}

/** The page plays the moment itself: a script cannot move Resolve's playhead for us. */
const seek = () => ({ file: pathToFileURL(host.clip.file).href });

async function build(ranges) {
  if (!host.clip) throw new Error('Choose a clip first.');
  if (!ranges.length) throw new Error('Add at least one block.');
  const name = host.timelineName();
  const timeline = cutTimeline(host.clip, ranges, name);
  // A new menu click can replace the link while the previous clip is being analyzed.
  const added = sourceSession === link.id ? await link.add(timeline) : null;
  if (added) {
    const clips = added.tracks.children.find((t) => t.kind === 'Video').children.filter((c) => c.OTIO_SCHEMA.startsWith('Clip')).length;
    host.log('build', name, `${clips}/${ranges.length} clips`);
    if (clips !== ranges.length) throw new Error(`Resolve added ${clips} of ${ranges.length} clips. Try again.`);
    return { clips, message: 'Timeline created in Resolve.' };
  }
  const choice = await dialog.showSaveDialog(window, { defaultPath: path.join(app.getPath('videos'), `${name}.otio`), filters: [{ name: 'Timeline', extensions: ['otio'] }] });
  if (choice.canceled) return { message: '' };
  fs.writeFileSync(choice.filePath, JSON.stringify(timeline));
  host.log('saved', choice.filePath);
  return { message: 'Timeline saved. In Resolve, choose File > Import > Timeline and open it.' };
}

if (!app.requestSingleInstanceLock()) app.quit();
else {
  app.on('second-instance', () => window?.focus());
  host.start({ source, browse, seek, build }, {
    desktop: true,
    onReady(opened) {
      window = opened;
      window.webContents.once('did-finish-load', () => {
        link = new Link(path.join(host.HOME, 'link'), (clip) => {
          onTimeline = clip;
          host.send('timeline');
          app.focus({ steal: true });
          window.show();
        });
      });
    },
    onQuit: () => link?.close(),
  });
}
