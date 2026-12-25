"""Score a model on the test recordings: players it never saw, thresholds fixed beforehand.

Usage: python test.py weights.pt threshold...
The panel starts at 0.5, which was chosen on the validation recordings, not on these."""
import glob, json, sys
import numpy as np
import torch
from blocks import KINDS
from model import Spotter
from train import T, dev, match, peaks, track

net = Spotter(T).to(dev)
net.load_state_dict(torch.load(sys.argv[1], map_location=dev)); net = net.float().eval().to(memory_format=torch.channels_last)
clips = json.load(open("clips.json"))["test"]
tracks = []
for f in sorted(glob.glob("data/test-*.npz")):
    z = np.load(f); prob, kind = track(net, z["video"])
    kind[..., KINDS.index("Other")] *= np.exp(-2)  # as in the engine
    tracks.append((clips[int(f[-9:-4])], z["y"], z["gui"], prob, kind))
print(len(tracks), "recordings,", len({c["player"] for c, *_ in tracks}), "players,", round(sum(len(t[1]) for t in tracks) / 1200), "minutes")


def report(limit):
    print("\nTHRESHOLD", limit)
    idle_minutes = idle_false = gui_false = 0
    for a, name in enumerate(("break", "place")):
        n, seen = [], np.zeros((len(KINDS), 3), int)  # logged, found, named right
        for _, y, gui, prob, kind in tracks:
            found, truth = peaks(prob[:, a], limit), np.flatnonzero(y[:, a] >= 0)
            pairs = match(found, truth, 3); good = {i for i, _ in pairs}
            right = [int(kind[found[i], a].argmax() == y[truth[j], a]) for i, j in pairs]
            np.add.at(seen, (y[truth, a], 0), 1)
            for (_, j), ok in zip(pairs, right): seen[y[truth[j], a]] += (0, 1, ok)
            gui_false += sum(bool(gui[x]) for i, x in enumerate(found) if i not in good)
            n.append((len(truth), len(found), len(pairs), sum(right)))
            if a == 0 and not len(truth): idle_minutes += len(y) / 1200; idle_false += len(found)
        n = np.array(n, float)
        def summary(m):
            logged, found, hit, right = m.sum(0); return hit / found, hit / logged, right / hit
        rng = np.random.default_rng(0)
        spread = np.array([summary(n[rng.integers(0, len(n), len(n))]) for _ in range(1000)])
        print(name, "logged %d found %d matched %d" % tuple(n.sum(0)[:3]))
        for label, value, lo, hi in zip(("precision", "recall", "named right"), summary(n), *np.percentile(spread, (2.5, 97.5), 0)): print(f"  {label} {value:.3f} ({lo:.3f} to {hi:.3f})")
        for k, (logged, hit, right) in enumerate(seen):
            if logged: print(f"    {KINDS[k]:18s} logged {logged:5d}  found {hit / logged:.2f}  named right {right / max(1, hit):.2f}")
    print("recordings with no breaks: %.0f minutes, %d false breaks" % (idle_minutes, idle_false), "| false while a menu is open:", gui_false)


for limit in sys.argv[2:]: report(float(limit))
