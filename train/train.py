"""Train the detector. Usage: python train.py steps=12000 out=run1 [init=run0/last.pt]"""
import glob, json, math, os, sys, time
from pathlib import Path
import numpy as np
import torch
from torch.nn import functional as F
from blocks import KINDS
from model import Spotter

args = dict(steps="12000", batch="24", lr="1e-3", out="run1", init="", clips="99999", tint="0.16", synth="0")
args.update(a.split("=", 1) for a in sys.argv[1:] if "=" in a)
SIZE, T, STORED, FRAME = 112, 32, 64, 112 * 112 * 3 // 2
out = Path(args["out"]); out.mkdir(exist_ok=True)
dev = "cuda"
torch.backends.cudnn.benchmark = True


def pack():
    """One flat file of windows, so batches are plain memory-mapped reads."""
    files = sorted(glob.glob("data/train-*.npz"))[: int(args["clips"])]
    done = json.loads(Path("pack.json").read_text()) if Path("pack.json").exists() else []
    ys = [np.load("pack-y.npy")] if done else []
    with open("pack.bin", "ab") as f:
        for name in files:
            if name in done: continue
            try: z = np.load(name); v, y = z["video"], z["y"]
            except Exception: continue  # still being written
            v.tofile(f); ys.append(y); done.append(name); os.remove(name) if args.get("keep") == "0" else None
    y = np.concatenate(ys); np.save("pack-y.npy", y); Path("pack.json").write_text(json.dumps(done))
    return np.memmap("pack.bin", np.uint8, "r").reshape(-1, STORED, FRAME), y


def pace(video, y, rng):
    """T frames of a stored window, often sped up: fast mining and harvesting are rare in
    the recordings, and there breaks follow each other several times a second."""
    speed = rng.choice((1.0, 1.5, 2.0), p=(0.5, 0.25, 0.25)); start = rng.integers(0, STORED - int((T - 1) * speed))
    out = np.full((T, 2), -1, np.int8)
    for f, a in zip(*np.nonzero(y >= 0)):
        k = round((f - start) / speed)
        if 0 <= k < T: out[k, a] = y[f, a]
    return video[(start + np.arange(T) * speed).round().astype(int)], out


def rgb(yuv):
    """(N, FRAME) uint8 yuv420p, limited range, to (N, 3, 112, 112) in 0..1."""
    yuv = yuv.float()
    y = yuv[:, : SIZE * SIZE].view(-1, 1, SIZE, SIZE)
    uv = yuv[:, SIZE * SIZE :].view(-1, 2, SIZE // 2, SIZE // 2)
    uv = F.interpolate(uv, scale_factor=2, mode="bilinear", align_corners=False) - 128
    y = (y - 16) * 1.164
    u, v = uv[:, :1], uv[:, 1:]
    return (torch.cat([y + 1.596 * v, y - 0.392 * u - 0.813 * v, y + 2.017 * u], 1) / 255).clamp(0, 1)


def augment(x, b):
    """Same change for all frames of a window: other players' brightness, shaders, zoom and video quality."""
    def r(lo, hi, *shape): return torch.empty(b, *(shape or (1,)), device=dev).uniform_(lo, hi)
    def each(v): return v.repeat_interleave(T, 0)
    scale, flip = r(0.72, 1.15), (torch.rand(b, 1, device=dev) < 0.5).float() * 2 - 1
    theta = torch.zeros(b, 2, 3, device=dev)
    theta[:, 0, 0:1], theta[:, 1, 1:2] = scale * flip * r(0.94, 1.06), scale
    theta[:, 0, 2:], theta[:, 1, 2:] = r(-0.05, 0.05), r(-0.05, 0.05)
    x = F.grid_sample(x, F.affine_grid(each(theta), x.shape, align_corners=False), padding_mode="reflection", align_corners=False)
    x = x.clamp(1e-4, 1) ** each(torch.exp(r(-0.75, 0.55)).view(b, 1, 1, 1))
    # Shaders and torchlight tint everything. Blocks must be told apart relative to
    # what is around them, so tint hard: up to `tint` in log scale per channel.
    t = float(args["tint"])
    x = x * each((torch.exp(r(-0.35, 0.35)) * torch.exp(r(-t, t, 3))).view(b, 3, 1, 1))
    haze = (torch.rand(b, 1, device=dev) < 0.35) * r(0, 0.35)
    x = x + (each(r(0, 0.8, 3).view(b, 3, 1, 1)) - x) * each(haze.view(b, 1, 1, 1))
    grey = x.mean(1, keepdim=True)
    x = grey + (x - grey) * each(r(0.6, 1.5).view(b, 1, 1, 1))
    low = torch.rand(b, device=dev)
    x = x.view(b, T, 3, SIZE, SIZE)
    for size, lo, hi in ((56, 0.0, 0.15), (80, 0.15, 0.4)):
        pick = (low >= lo) & (low < hi)
        if pick.any():
            part = x[pick].flatten(0, 1)
            x[pick] = F.interpolate(F.interpolate(part, size=(size, size), mode="area"), size=(SIZE, SIZE), mode="bilinear", align_corners=False).view(-1, T, 3, SIZE, SIZE).to(x.dtype)
    # Motion blur, as in shader packs and 60 fps recordings that blend frames.
    for i in torch.nonzero(torch.rand(b, device=dev) < 0.2).flatten().tolist():
        x[i] = 0.6 * x[i] + 0.4 * torch.cat([x[i][:1], x[i][:-1]])
    x = x + torch.randn_like(x) * r(0, 0.03).view(b, 1, 1, 1, 1)
    # Other frame rates resampled to 20 fps repeat or skip a frame now and then.
    for i in torch.nonzero(torch.rand(b, device=dev) < 0.3).flatten().tolist():
        idx = torch.arange(T, device=dev); hit = torch.rand(T, device=dev) < 0.12
        idx = torch.where(hit, (idx - 1).clamp(min=0), idx); x[i] = x[i][idx]
    return x.flatten(0, 1).clamp(0, 1)


def widen(weights):
    """Weights trained before copper and ancient debris were added get two untrained names."""
    for key in ("kind.weight", "kind.bias"):
        v = weights[key]; old = v.view(2, -1, *v.shape[1:]).float()
        if old.shape[1] < len(KINDS):
            low = old.mean(1, keepdim=True).expand(-1, len(KINDS) - old.shape[1], *old.shape[2:])
            weights[key] = torch.cat([old, low], 1).flatten(0, 1)
    return weights


def heat(y):
    """1 on the event frame, falling off beside it."""
    hit = (y >= 0).float()
    side = F.pad(hit[:, :-1], (0, 0, 1, 0)) + F.pad(hit[:, 1:], (0, 0, 0, 1))
    return torch.maximum(hit, side.clamp(max=1) * 0.6)


def loss_fn(action, kind, y, weight):
    t = heat(y); p = action.float().sigmoid().clamp(1e-5, 1 - 1e-5); pos = y >= 0
    focal = torch.where(pos, -((1 - p) ** 2) * p.log(), -((1 - t) ** 4) * p ** 2 * (1 - p).log())
    n = pos.sum().clamp(min=1)
    name = F.cross_entropy(kind.float()[pos], y[pos].long(), weight=weight, label_smoothing=0.05) if pos.any() else 0
    return focal.sum() / n, name


def peaks(p, floor, near=2):
    keep = p >= floor
    for d in range(1, near + 1):
        keep[d:] &= p[d:] > p[:-d]
        keep[:-d] &= p[:-d] >= p[d:]
    return np.flatnonzero(keep)


@torch.inference_mode()
def track(net, video):
    """Scores for a whole recording: windows overlap by half, the middle of each is used."""
    n = len(video); prob = np.zeros((n, 2), np.float32); kinds = np.zeros((n, 2, len(KINDS)), np.float32)
    starts = list(range(-T // 4, n, T // 2))
    for i in range(0, len(starts), 32):
        part = starts[i : i + 32]
        idx = np.clip(np.array(part)[:, None] + np.arange(T), 0, n - 1)
        x = rgb(torch.from_numpy(video[idx.ravel()]).to(dev, non_blocking=True))
        with torch.autocast(dev, torch.float16): a, k = net(x)
        a, k = a.float().sigmoid().cpu().numpy(), k.float().softmax(-1).cpu().numpy()
        for j, s in enumerate(part):
            m = np.arange(T // 4, T - T // 4); at = s + m; ok = (at >= 0) & (at < n)
            prob[at[ok]], kinds[at[ok]] = a[j, m[ok]], k[j, m[ok]]
    return prob, kinds


def match(found, truth, near):
    """One-to-one, closest first."""
    pairs = sorted((abs(f - t), i, j) for i, f in enumerate(found) for j, t in enumerate(truth) if abs(f - t) <= near)
    a, b, out = set(), set(), []
    for d, i, j in pairs:
        if i not in a and j not in b: a.add(i); b.add(j); out.append((i, j))
    return out


def evaluate(net, split="val", near=3):
    net.eval(); res = {}
    tracks = []
    for f in sorted(glob.glob(f"data/{split}-*.npz")):
        z = np.load(f); tracks.append((*track(net, z["video"]), z["y"]))
    for a, name in enumerate(("break", "place")):
        best = (0,)
        for thr in (.2, .3, .4, .5, .6, .7):
            tp = fp = fn = right = 0; off = []
            for prob, kinds, y in tracks:
                found, truth = peaks(prob[:, a], thr), np.flatnonzero(y[:, a] >= 0); m = match(found, truth, near)
                tp += len(m); fp += len(found) - len(m); fn += len(truth) - len(m)
                right += sum(kinds[found[i], a].argmax() == y[truth[j], a] for i, j in m); off += [found[i] - truth[j] for i, j in m]
            f1 = 2 * tp / max(1, 2 * tp + fp + fn)
            if f1 > best[0]: best = (f1, thr, tp / max(1, tp + fp), tp / max(1, tp + fn), right / max(1, tp), float(np.mean(off or [0])))
        res[name] = dict(zip(("f1", "threshold", "precision", "recall", "named_right", "offset"), (round(float(v), 3) for v in best)))
    net.train(); return res


if __name__ == "__main__":
    video, y = pack()
    count = np.bincount(y[y >= 0], minlength=len(KINDS)); print(len(y), "windows", dict(zip(KINDS, count.tolist())), flush=True)
    weight = torch.tensor((count.max() / np.maximum(count, 20)) ** 0.4, dtype=torch.float32, device=dev); weight[torch.tensor(count == 0, device=dev)] = 1; weight /= weight.mean()
    net = Spotter(T, pretrained=not args["init"]).to(dev)
    if args["init"]: net.load_state_dict(widen(torch.load(args["init"], map_location=dev)))
    net = net.to(memory_format=torch.channels_last)
    ema = {k: v.detach().clone() for k, v in net.state_dict().items()}
    steps, batch, lr = int(args["steps"]), int(args["batch"]), float(args["lr"])
    opt = torch.optim.AdamW(net.parameters(), lr, weight_decay=0.03); scaler = torch.amp.GradScaler()
    sched = torch.optim.lr_scheduler.LambdaLR(opt, lambda s: min(1, (s + 1) / 500) * (0.02 + 0.98 * 0.5 * (1 + math.cos(math.pi * s / steps))))
    # Draw windows with rare blocks more often.
    rare = np.array([max([(count.max() / max(count[k], 50)) ** 0.35 for k in w[w >= 0]], default=1.2) for w in y]); rare *= 1 + 0.12 * np.minimum((y >= 0).sum((1, 2)), 10); rare /= rare.sum()  # and busy ones
    rng = np.random.default_rng(0)
    import concurrent.futures as cf
    def load():
        i = np.sort(rng.choice(len(y), batch, p=rare)); v, t = zip(*(pace(video[k], y[k], rng) for k in i)); return torch.from_numpy(np.stack(v)).pin_memory(), torch.from_numpy(np.stack(t)).pin_memory()
    pool = cf.ThreadPoolExecutor(1); queue = [pool.submit(load) for _ in range(6)]
    extra = int(args["synth"])  # rendered windows per batch
    if extra:
        from synth import Scenes
        scenes = Scenes(dev=dev); artist = cf.ThreadPoolExecutor(1); worlds = [artist.submit(scenes.batch, extra) for _ in range(6)]
    t0, run = time.time(), [0, 0]
    for step in range(1, steps + 1):
        v, t = queue.pop(0).result(); queue.append(pool.submit(load))
        v, t = v.to(dev, non_blocking=True), t.to(dev, non_blocking=True)
        with torch.no_grad(): x = augment(rgb(v.flatten(0, 1)), batch).contiguous(memory_format=torch.channels_last)
        if extra:
            drawn, when, kind = scenes.draw(worlds.pop(0).result()); worlds.append(artist.submit(scenes.batch, extra))
            with torch.no_grad(): x = torch.cat([x, augment(drawn, extra)]).contiguous(memory_format=torch.channels_last)
        with torch.autocast(dev, torch.float16): a, k = net(x)
        l1, l2 = loss_fn(a[:batch], k[:batch], t, weight)
        if extra: l2 = l2 + F.cross_entropy(k[batch:, :, 0].float()[torch.arange(extra, device=dev), when], kind, label_smoothing=0.05)
        opt.zero_grad(set_to_none=True); scaler.scale(l1 + 0.5 * l2).backward()
        scaler.unscale_(opt); torch.nn.utils.clip_grad_norm_(net.parameters(), 5.0); scaler.step(opt); scaler.update(); sched.step()
        with torch.no_grad():
            d = min(0.999, step / (step + 50))
            for key, value in net.state_dict().items():
                if value.dtype.is_floating_point: ema[key].lerp_(value, 1 - d)
                else: ema[key].copy_(value)
        run[0] += l1.item(); run[1] += float(l2.detach())
        if step % 200 == 0: print(step, "loss", round(run[0] / 200, 3), "name", round(run[1] / 200, 3), round(time.time() - t0), "s", flush=True); run = [0, 0]
        if step % 2000 == 0 or step == steps:
            live = {k: v.clone() for k, v in net.state_dict().items()}; net.load_state_dict(ema)
            torch.save({k: v.half() if v.dtype.is_floating_point else v for k, v in net.state_dict().items()}, out / "last.pt")
            print("VAL", step, json.dumps(evaluate(net)), flush=True); net.load_state_dict(live)
