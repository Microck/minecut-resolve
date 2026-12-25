"""Turn recordings into training windows and full test tracks. Runs on the GPU machine.

A window is T frames (twice what the model sees, so training can speed it up) of the square around the crosshair, stored as raw yuv420p
(112 x 112), plus per-frame labels: break, place, and which block."""
import concurrent.futures as cf, json, os, subprocess, sys, urllib.request
from pathlib import Path
import numpy as np
import orjson
from blocks import INDEX, kind, placed

BASE = "https://openaipublic.blob.core.windows.net/minecraft-rl/"
SIZE, T, LAG = 112, 64, 4  # the log runs 4 ticks behind the picture
FRAME = SIZE * SIZE * 3 // 2
OUT = Path("data"); OUT.mkdir(exist_ok=True)

# Broken in one hit, often several a second, with no cracks to give them away.
QUICK = {INDEX[k] for k in ("Plant", "Torch", "Glass", "Leaves")}

def labels(rows):
    """[(frame, action, block)], from step changes in the cumulative counters."""
    events, prev = [], rows[0].get("stats") or {}
    for i, row in enumerate(rows[1:], 1):
        now = row.get("stats") or {}
        for key, value in now.items():
            step = value - prev.get(key, 0)
            if not 0 < step <= 3 or i < 12: continue
            group, _, name = key.partition(":")
            group, name = group.split(".")[-1], name.split(".")[-1]
            if group == "mine_block": events.append((i - LAG, 0, kind(name)))
            elif group == "use_item" and placed(name): events.append((i - LAG, 1, kind(name)))
        prev = now
    return events

def decode(path):
    # 0.533 of the height: what the player aims at, without hotbar or hand.
    crop = ["-c:v", "h264_cuvid", "-crop", "84x84x224x224", "-resize", f"{SIZE}x{SIZE}"]  # done by the GPU's decoder
    slow = f"crop=192:192,scale={SIZE}:{SIZE}:flags=area,format=yuv420p"
    for before, after in ((crop, ["-pix_fmt", "yuv420p"]), ([], ["-vf", slow])):
        run = subprocess.run(["ffmpeg", "-loglevel", "error", "-threads", "1", *before, "-i", path, *after, "-fps_mode", "passthrough", "-f", "rawvideo", "-"], capture_output=True)
        if run.returncode == 0 and len(run.stdout) >= FRAME * 100:
            return np.frombuffer(run.stdout, np.uint8)[: len(run.stdout) // FRAME * FRAME].reshape(-1, FRAME)
    raise RuntimeError(run.stderr.decode()[-200:])

def work(job):
    split, i, clip = job
    done = OUT / f"{split}-{i:05d}.npz"
    if done.exists(): return "kept"
    tmp = f"/tmp/{split}-{i}.mp4"
    try:
        log = urllib.request.urlopen(BASE + clip["path"].replace(".mp4", ".jsonl"), timeout=60).read()
        rows = [orjson.loads(l) for l in log.splitlines() if l.strip()]
        events = labels(rows)
        urllib.request.urlretrieve(BASE + clip["path"], tmp)
        video = decode(tmp)
        n = min(len(video), len(rows))
        if abs(len(video) - len(rows)) > 5: return "length mismatch"
        gui = np.array([bool(r.get("isGuiOpen")) for r in rows[:n]])
        y = np.full((n, 2), -1, np.int8)
        for f, action, block in events:
            if 0 <= f < n: y[f, action] = block
        if split != "train":
            np.savez(done, video=video[:n], y=y, gui=gui)
            return "ok"
        rng = np.random.default_rng(i)
        # Windows around events, spread over blocks so logs and stone do not drown the ores.
        per = {}
        for f, action, block in events: per.setdefault((action, block), []).append(f)
        centers = []
        for key, frames in per.items():
            frames = np.array(frames); take = min(len(frames), 8 if key[0] else 26 if key[1] in QUICK else 12)
            centers += rng.choice(frames, take, replace=False).tolist()
        centers = [centers[k] for k in rng.permutation(len(centers))[:36]]
        busy = np.zeros(n + T, bool)
        for f, *_ in events: busy[max(0, f - 4): f + 6] = True
        starts = [int(np.clip(c - rng.integers(3, T - 3), 0, n - T)) for c in centers]
        quiet = [s for s in rng.integers(0, max(1, n - T), 200) if not busy[s:s + T].any()][:12]
        starts += [int(s) for s in quiet]
        if not starts: return "nothing"
        np.savez(done, video=np.stack([video[s:s + T] for s in starts]), y=np.stack([y[s:s + T] for s in starts]))
        return "ok"
    except Exception as e:
        return f"{type(e).__name__}: {str(e)[:80]}"
    finally:
        if os.path.exists(tmp): os.remove(tmp)

if __name__ == "__main__":
    import collections, time
    clips = json.load(open("clips.json"))
    args = dict(splits="val,train,test", jobs="9999", workers="16")  # e.g. splits=val,train jobs=850
    args.update(a.split("=") for a in sys.argv[1:])
    jobs = [(s, i, c) for s in args["splits"].split(",") for i, c in enumerate(clips[s])]
    jobs.sort(key=lambda j: (("val", "train", "test").index(j[0]), not j[2].get("first"), j[2]["bytes"]))  # short recordings first: more breaks per byte
    jobs = [j for j in jobs[: int(args["jobs"])] if not (OUT / f"{j[0]}-{j[1]:05d}.npz").exists()]
    tally, t0 = collections.Counter(), time.time()
    with cf.ProcessPoolExecutor(int(args["workers"])) as pool:
        for k, r in enumerate(pool.map(work, jobs), 1):
            tally[r] += 1
            if k % 20 == 0: print(k, len(jobs), round(time.time() - t0), "s", dict(tally), flush=True)
    print("DONE", dict(tally), flush=True)
