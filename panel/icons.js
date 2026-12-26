// Inventory-style pictures of each block, drawn from the game's own textures.
// The textures belong to Mojang, so they are not in this repository: the installer
// downloads them from Mojang into ~/.minecut/icons. List new ones in icons.txt too.
const GRASS = '#7cbd4a';
const LEAF = '#5fa532';

// name: [top, left, right] for a block, or one texture for a flat item.
const ICONS = {
  'Coal ore': ['coal_ore'], 'Iron ore': ['iron_ore'], 'Gold ore': ['gold_ore'], 'Diamond ore': ['diamond_ore'],
  'Redstone ore': ['redstone_ore'], 'Lapis ore': ['lapis_ore'], 'Emerald ore': ['emerald_ore'], 'Quartz ore': ['nether_quartz_ore'],
  'Copper ore': ['copper_ore'], 'Ancient debris': ['ancient_debris_top', 'ancient_debris_side', 'ancient_debris_side'],
  Stone: ['stone'], Dirt: ['dirt'], Sand: ['sand'], Gravel: ['gravel'], Clay: ['clay'], Netherrack: ['netherrack'], Obsidian: ['obsidian'], Ice: ['ice'],
  Log: ['oak_log_top', 'oak_log', 'oak_log'], Planks: ['oak_planks'], Leaves: ['oak_leaves'], Bricks: ['bricks'], Glass: ['glass'],
  'Wool or concrete': ['white_wool'], Furniture: ['crafting_table_top', 'crafting_table_front', 'crafting_table_side'],
  Plant: 'short_grass', Torch: 'torch',
};
const TINT = { short_grass: GRASS, oak_leaves: LEAF }; // grey in the files, coloured by the game

const iconFolder = new URLSearchParams(location.search).get("icons");
const textures = new Map();
function texture(name) {
  if (!textures.has(name)) {
    textures.set(name, new Promise((done, fail) => {
      const img = new Image();
      img.onload = () => done(img);
      img.onerror = () => fail(new Error(`icons/${name}.png is missing. Run the minecut installer again.`));
      img.src = `${iconFolder}/${name}.png`;
    }));
  }
  return textures.get(name);
}

// One 16 x 16 picture, tinted and darkened like the side of a block it is on.
function face(img, name, shade) {
  const c = new OffscreenCanvas(16, 16);
  const g = c.getContext('2d');
  g.drawImage(img, 0, 0, 16, 16, 0, 0, 16, 16); // animated textures are strips: first frame only
  g.globalCompositeOperation = 'multiply';
  if (TINT[name]) { g.fillStyle = TINT[name]; g.fillRect(0, 0, 16, 16); }
  g.fillStyle = `rgb(${shade * 255} ${shade * 255} ${shade * 255})`;
  g.fillRect(0, 0, 16, 16);
  g.globalCompositeOperation = 'destination-in'; // multiply also fills the see-through parts
  g.drawImage(img, 0, 0, 16, 16, 0, 0, 16, 16);
  return c;
}

/** Draws the block into a square canvas. Unknown blocks ("Other") get a question mark. */
async function drawIcon(canvas, name) {
  const size = 128;
  canvas.width = size;
  canvas.height = size;
  const g = canvas.getContext('2d');
  g.imageSmoothingEnabled = false;
  const icon = ICONS[name];
  if (!icon) {
    g.fillStyle = '#a3a7b1';
    g.font = '104px "Jersey 15"';
    g.textAlign = 'center';
    g.textBaseline = 'middle';
    g.fillText('?', size / 2, size / 2);
    return;
  }
  if (typeof icon === 'string') {
    g.drawImage(face(await texture(icon), icon, 1), 8, 8, size - 16, size - 16);
    return;
  }
  const names = [icon[0], icon[1] || icon[0], icon[2] || icon[0]];
  const images = await Promise.all(names.map(texture));
  // The game's own inventory angle: half as tall as wide on top, sides straight down.
  const w = 56 / 16;
  const h = 28 / 16;
  const tall = 62 / 16;
  const views = [[w, h, -w, h, 64, 5, 1], [w, h, 0, tall, 8, 33, 0.8], [w, -h, 0, tall, 64, 61, 0.6]];
  views.forEach(([a, b, c, d, x, y, shade], i) => {
    g.setTransform(a, b, c, d, x, y);
    g.drawImage(face(images[i], names[i], shade), 0, 0);
  });
}

window.drawIcon = drawIcon;
