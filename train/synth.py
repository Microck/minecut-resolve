"""Rendered mining scenes with current Minecraft textures.

The training recordings are from 1.16. Version 1.17 redrew every ore and added
deepslate and copper, so their names cannot be learned from recordings alone. This
draws small random caves, cracks the block under the crosshair and removes it.
Only the block's name is taught from these windows; when a break happens is taught by
real play. Textures come from the player's own copy of the game (tex.zip), and are
used for training only, never shipped."""
import io, zipfile
import numpy as np
import torch
from PIL import Image
from blocks import INDEX, KINDS

G, T, SIZE = 12, 32, 112
STONES = ["stone", "deepslate", "tuff", "granite", "diorite", "andesite", "cobblestone", "cobbled_deepslate", "calcite", "smooth_basalt", "blackstone", "basalt_side", "end_stone", "sandstone"]
WOODS = ["oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "mangrove", "cherry"]
COLOURS = ["white", "orange", "light_blue", "yellow", "lime", "pink", "gray", "cyan", "purple", "blue", "brown", "green", "red", "black"]

def catalogue():
    """(kind, side texture, top texture, host rock or None)"""
    rows = [("Stone", s, "deepslate_top" if s == "deepslate" else s, None) for s in STONES]
    for ore in ("coal", "iron", "gold", "diamond", "redstone", "lapis", "emerald", "copper"):
        for t, host in ((f"{ore}_ore", "stone"), (f"deepslate_{ore}_ore", "deepslate")):
            rows.append((f"{ore.capitalize()} ore", t, t, host))
    rows += [("Gold ore", "nether_gold_ore", "nether_gold_ore", "netherrack"), ("Quartz ore", "nether_quartz_ore", "nether_quartz_ore", "netherrack"), ("Ancient debris", "ancient_debris_side", "ancient_debris_top", "netherrack")]
    rows += [("Dirt", "dirt", "dirt", None), ("Dirt", "grass_block_side", "grass_block_top", None), ("Dirt", "coarse_dirt", "coarse_dirt", None), ("Dirt", "rooted_dirt", "rooted_dirt", None), ("Dirt", "soul_sand", "soul_sand", None), ("Dirt", "podzol_side", "podzol_top", None), ("Dirt", "mud", "mud", None)]
    rows += [(k, t, t, None) for k, t in (("Sand", "sand"), ("Sand", "red_sand"), ("Gravel", "gravel"), ("Clay", "clay"), ("Netherrack", "netherrack"), ("Netherrack", "crimson_nylium_side"), ("Obsidian", "obsidian"), ("Obsidian", "crying_obsidian"), ("Ice", "ice"), ("Ice", "packed_ice"), ("Ice", "snow"),
        ("Bricks", "bricks"), ("Bricks", "stone_bricks"), ("Bricks", "deepslate_bricks"), ("Bricks", "deepslate_tiles"), ("Bricks", "nether_bricks"), ("Bricks", "polished_andesite"), ("Bricks", "quartz_block_side"), ("Glass", "glass"),
        ("Other", "amethyst_block"), ("Other", "moss_block"), ("Other", "dripstone_block"), ("Other", "glowstone"), ("Other", "sculk"), ("Other", "raw_iron_block"), ("Other", "sponge"), ("Other", "iron_block"), ("Other", "gold_block"), ("Other", "diamond_block"))]
    for w in WOODS: rows += [("Log", f"{w}_log", f"{w}_log_top", None), ("Planks", f"{w}_planks", f"{w}_planks", None), ("Leaves", f"{w}_leaves", f"{w}_leaves", None)]
    rows += [("Wool or concrete", f"{c}_{m}", f"{c}_{m}", None) for c in COLOURS for m in ("wool", "concrete")]
    return rows

class Scenes:
    def __init__(self, path="tex.zip", dev="cuda", seed=0):
        z = zipfile.ZipFile(path); self.rows = catalogue(); self.dev = dev; self.rng = np.random.default_rng(seed)
        def load(name):
            im = np.asarray(Image.open(io.BytesIO(z.read(name + ".png"))).convert("RGBA"), np.float32)[:16, :16] / 255
            if name.endswith("leaves") or name == "grass_block_top":
                if np.ptp(im[..., :3], -1).max() < .05: im = im * np.array([.45, .75, .3, 1], np.float32)
            return im[..., :3] * im[..., 3:]
        self.tex = torch.tensor(np.stack([load(n) for _, s, t, _ in self.rows for n in (s, t)]), device=dev)
        # The part of each ore that is not rock: many packs and shaders make it glow.
        glow = [np.abs(load(s) - load(h)).max(-1) > .09 if h else np.zeros((16, 16), bool) for _, s, _, h in self.rows]
        self.glow = torch.tensor(np.stack(glow), device=dev)
        self.crack = torch.tensor(np.stack([np.asarray(Image.open(io.BytesIO(z.read(f"destroy_stage_{i}.png"))).convert("RGBA"), np.float32)[..., 3] / 255 * .45 for i in range(10)]), device=dev)
        self.by_name = {r[1]: i + 1 for i, r in enumerate(self.rows)}
        kinds = [r[0] for r in self.rows]; ore = np.array([k.endswith(" ore") or k == "Ancient debris" for k in kinds])
        # Two thirds ores; every kind equally likely within each part.
        p = np.array([1 / kinds.count(k) for k in kinds]); self.p = np.where(ore, .66 * p / p[ore].sum(), .34 * p / p[~ore].sum())

    def scene(self):
        """World (0 is air), target cell, camera, aim, kind."""
        r = self.rng
        while True:
            t = r.choice(len(self.rows), p=self.p); kind, side, _, host = self.rows[t]
            base = self.by_name[host] if host else t + 1 if r.random() < .5 else self.by_name[r.choice(["stone", "deepslate", "dirt", "netherrack", "tuff"])]
            w = np.full((G, G, G), base, np.int64)
            for _ in range(r.integers(0, 7)):  # pockets of other rock and ore
                c = r.integers(0, G, 3); s = r.integers(1, 4, 3); other = r.integers(len(self.rows)) + 1 if r.random() < .3 else self.by_name[r.choice(STONES[:6] + ["gravel", "dirt"])]
                w[tuple(slice(a, a + b) for a, b in zip(c, s))] = other
            at = r.integers(4, 8, 3); cell = at.copy()
            for _ in range(r.integers(2, 26)):  # dig
                w[cell[0], cell[1], cell[2]] = 0; w[cell[0], max(cell[1] - 1, 0), cell[2]] = 0
                step = np.zeros(3, int); step[r.choice(3, p=[.42, .16, .42])] = r.choice((-1, 1)); cell = np.clip(cell + step, 1, G - 2)
            w[at[0], at[1], at[2]] = 0
            eye = at + r.uniform(.3, .7, 3); yaw, pitch = r.uniform(0, 2 * np.pi), np.clip(r.normal(-.25, .5), -1.45, 1.3)
            aim = np.array([np.cos(yaw) * np.cos(pitch), np.sin(pitch), np.sin(yaw) * np.cos(pitch)])
            for d in np.arange(.2, 4.6, .03):
                c = np.floor(eye + aim * d).astype(int)
                if (c < 0).any() or (c >= G).any(): break
                if w[tuple(c)]:
                    if d < .75: break
                    w[tuple(c)] = t + 1
                    near = c + np.stack(np.meshgrid(*[[-1, 0, 1]] * 3), -1).reshape(-1, 3)
                    for q in near[(near >= 0).all(1) & (near < G).all(1)]:
                        if w[tuple(q)] and r.random() < .3: w[tuple(q)] = t + 1
                    return w, c, eye, (yaw, pitch), INDEX[kind]

    def batch(self, n):
        """n windows as (n * T, 3, 112, 112) in 0..1, the break frame and the kind of each. Build the worlds on any thread."""
        r = self.rng; parts = [self.scene() for _ in range(n)]
        return [np.stack([p[i] for p in parts]) for i in range(5)] + [r.integers(4, T - 4, n), r.integers(2, 24, n), r.random((n, 16))]

    @torch.no_grad()
    def draw(self, parts):
        dev = self.dev; w, target, eye, look, kind, when, dig, u = (torch.as_tensor(p, device=dev) for p in parts)
        eye, look, u = eye.float(), look.float(), u.float(); n = len(w)
        time = torch.arange(T, device=dev).float()[None].expand(n, T)
        after = (time - when[:, None]).clamp(min=0) / 20
        # The hand never holds quite still, and moves on after the break.
        yaw = look[:, :1] + .012 * torch.sin(time * (.1 + u[:, :1] * .5)) + after ** 2 * (u[:, 1:2] - .5) * 4
        pitch = look[:, 1:] + .010 * torch.cos(time * (.1 + u[:, 2:3] * .4)) + after ** 2 * (u[:, 3:4] - .5) * 2
        f = torch.stack([yaw.cos() * pitch.cos(), pitch.sin(), yaw.sin() * pitch.cos()], -1)
        right = torch.stack([-yaw.sin(), torch.zeros_like(yaw), yaw.cos()], -1); up = torch.linalg.cross(right, f)
        half = .533 * torch.tan(torch.deg2rad(62 + u[:, 4] * 35) / 2)
        g = ((torch.arange(SIZE, device=dev) + .5) / SIZE * 2 - 1)
        d = f[:, :, None, None] + half.view(n, 1, 1, 1, 1) * (g.view(1, 1, 1, SIZE, 1) * right[:, :, None, None] - g.view(1, 1, SIZE, 1, 1) * up[:, :, None, None])
        d = torch.where(d.abs() < 1e-5, 1e-5, d); o = eye.view(n, 1, 1, 1, 3).expand_as(d)
        shape = d.shape[:-1]; o, d = o.reshape(-1, 3), d.reshape(-1, 3)
        gone = (time >= when[:, None]).view(n, T, 1, 1).expand(shape).reshape(-1); b = torch.arange(n, device=dev).view(n, 1, 1, 1).expand(shape).reshape(-1)
        goal = target[b]; world = w.view(-1); own = torch.arange(len(d), device=dev)
        hit = torch.zeros(len(d), dtype=torch.long, device=dev); dist = torch.zeros(len(d), device=dev); axis = torch.zeros_like(hit); there = torch.zeros_like(goal)
        at, inv = o.floor(), 1 / d.abs(); cell, step = at.long(), d.sign().long(); side = torch.where(d > 0, at + 1 - o, o - at) * inv
        for _ in range(20):  # walk each ray from cell to cell, dropping it once it lands
            reach, a = side.min(-1); move = torch.nn.functional.one_hot(a, 3)
            cell = cell + move * step; side = side + move * inv; inside = ((cell >= 0) & (cell < G)).all(-1); c = cell.clamp(0, G - 1)
            block = world[((b[own] * G + c[:, 0]) * G + c[:, 1]) * G + c[:, 2]]
            open_ = (block == 0) | (gone[own] & (cell == goal[own]).all(-1)); land = inside & ~open_
            i = own[land]; hit[i], dist[i], axis[i], there[i] = block[land], reach[land], a[land], cell[land]
            on = inside & open_; own, cell, step, side, inv = own[on], cell[on], step[on], side[on], inv[on]
            if not len(own): break
        mine = ((hit > 0) & (there == goal).all(-1)).view(shape)
        o, d, hit, dist, axis = o.view(*shape, 3), d.view(*shape, 3), hit.view(shape), dist.view(shape), axis.view(shape)
        p = (o + d * dist[..., None]) % 1
        flat = axis == 1
        s = torch.where(axis == 0, p[..., 2], p[..., 0]); v = torch.where(flat, p[..., 2], 1 - p[..., 1])
        i, j = (v * 16).long().clamp(0, 15), (s * 16).long().clamp(0, 15)
        rgb = self.tex[((hit - 1).clamp(min=0) * 2 + flat), i, j]
        stage = ((time - (when - dig)[:, None]) / dig[:, None] * 10).clamp(-1, 9).floor().long()
        shine = self.glow[(hit - 1).clamp(min=0), i, j] & (hit > 0) & (u[:, 10] < .5).view(n, 1, 1, 1)
        bright = rgb * (1.1 + 1.2 * u[:, 11]).view(n, 1, 1, 1, 1)
        dark = self.crack[stage.clamp(min=0).view(n, T, 1, 1).expand_as(hit), i, j] * (mine & (stage.view(n, T, 1, 1) >= 0))
        edge = mine & (torch.minimum(torch.minimum(s, 1 - s), torch.minimum(v, 1 - v)) < .012)
        rgb = rgb * (1 - dark[..., None]) * torch.where(edge, .5, 1.)[..., None]
        shade = torch.tensor([.62, 1., .8], device=dev)[axis] * torch.where(flat & (d[..., 1] > 0), .55, 1.)
        warm = torch.stack([torch.ones(n, device=dev), 1 - u[:, 5] * .3, 1 - u[:, 5] * .65], -1).view(n, 1, 1, 1, 3)
        light = (.35 + .75 * u[:, 6]).view(n, 1, 1, 1) * torch.exp(-dist * (u[:, 7] * .35).view(n, 1, 1, 1))
        sky = torch.where((u[:, 8] < .3).view(n, 1, 1, 1, 1), torch.tensor([.5, .7, 1.], device=dev), torch.zeros(3, device=dev))
        rgb = torch.where((hit > 0)[..., None], rgb * (shade * light)[..., None] * warm, sky)
        rgb = torch.where(shine[..., None], bright * (1 - dark[..., None]), rgb).clamp(max=1.3)
        # Bits of the block fly off after it breaks.
        r = self.rng; mid = SIZE // 2; m = 14
        ids = w[torch.arange(n, device=dev), target[:, 0], target[:, 1], target[:, 2]] - 1
        spots = torch.as_tensor(r.integers(0, 16, (2, n, m)), device=dev)
        colours = self.tex[ids[:, None] * 2, spots[0], spots[1]] * (light[:, 0, mid, mid].view(n, 1, 1) * warm.view(n, 1, 3)).clamp(min=.1)
        pos, vel, size = (torch.as_tensor(v, device=dev).float() for v in (r.normal(mid, 13, (n, m, 2)), r.normal(0, 1.6, (n, m, 2)), r.integers(2, 5, (n, m))))
        age = time - when[:, None]; line = torch.arange(SIZE, device=dev).float()
        for q in range(m):
            top = pos[:, q, 0, None] + vel[:, q, 0, None] * age + .16 * age ** 2; left = pos[:, q, 1, None] + vel[:, q, 1, None] * age
            tall, wide = ((line >= v[..., None]) & (line < v[..., None] + size[:, q, None, None]) for v in (top, left))
            on = tall[..., None] & wide[:, :, None] & ((age >= 0) & (age < 3 + q % 6))[..., None, None]
            rgb = torch.where(on[..., None], colours[:, q].view(n, 1, 1, 1, 3), rgb)
        cross = (u[:, 9] < .85).view(n, 1, 1, 1, 1)
        for part in ((slice(mid - 2, mid + 2), slice(mid, mid + 1)), (slice(mid, mid + 1), slice(mid - 2, mid + 2))):
            now = rgb[:, :, part[0], part[1]]; rgb[:, :, part[0], part[1]] = torch.where(cross, .35 * now + .65 * (1 - now), now)
        return rgb.flatten(0, 1).permute(0, 3, 1, 2), when, kind

if __name__ == "__main__":  # a sheet to look at: python synth.py out.png
    import sys, time
    s = Scenes(dev="cuda" if torch.cuda.is_available() else "cpu"); t = time.time(); parts = s.batch(24); t1 = time.time(); x, when, kind = s.draw(parts)
    print("worlds", round(t1 - t, 2), "s, draw", round(time.time() - t1, 2), "s", [KINDS[k] for k in kind.tolist()])
    x = x.view(24, T, 3, SIZE, SIZE); rows = [torch.cat([x[k, max(0, min(T - 1, int(when[k]) + d))] for d in (-6, -1, 1)], 2) for k in range(24)]
    sheet = torch.cat([torch.cat(rows[i:i + 4], 2) for i in range(0, 24, 4)], 1)
    Image.fromarray((sheet.clamp(0, 1).permute(1, 2, 0).cpu().numpy() * 255).astype("uint8")).save(sys.argv[1])
