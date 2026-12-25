"""Adds farms, torches and quick breaks to the training list. The test and validation lists stay as they are."""
import json, random, re
from blocks import INDEX, kind

random.seed(5)
clips = json.load(open("clips.json"))
used = {c["path"] for part in clips.values() for c in part}
held = {c["player"] for name in ("val", "test") for c in clips[name]}
quick = {INDEX[k] for k in ("Plant", "Torch", "Glass", "Leaves")}
pool = []
for r in map(json.loads, open("scan.jsonl")):
    player = re.search(r"-([0-9a-f]{12})-\d{8}-\d{6}\.mp4$", r["path"]).group(1)
    breaks = {k.split(":")[1]: n for k, n in r["totals"].items() if k.startswith("mine_block")}
    if r["path"] in used or player in held or not 5e6 < r["bytes"] < 1.2e8 or sum(breaks.values()) >= 900: continue
    row = {"path": r["path"], "bytes": r["bytes"], "player": player, "first": True}  # prepared before the rest
    pool.append((sum(n for k, n in breaks.items() if kind(k) in quick), sum(n for k, n in breaks.items() if kind(k) == INDEX["Torch"]), sum(breaks.values()), row))
picked = {}
for column, count in ((0, 140), (1, 90), (2, 60)):  # plants and leaves, torches, most breaks of any kind
    for row in sorted(pool, key=lambda p: -p[column])[: count * 2]:
        if row[3]["path"] not in picked and count: picked[row[3]["path"]] = row[3]; count -= 1
clips["train"] += picked.values()
json.dump(clips, open("clips.json", "w"))
print("added", len(picked), "recordings,", round(sum(c["bytes"] for c in picked.values()) / 1e9, 1), "GB;", len(clips["train"]), "in all")
