"""Pick recordings by what happens in them. Counters are cumulative, so the first
and last log lines of a recording give its totals without downloading the rest."""
import collections, concurrent.futures as cf, json, random, sys, urllib.request

BASE = "https://openaipublic.blob.core.windows.net/minecraft-rl/"

def part(url, span):
    req = urllib.request.Request(url, headers={"Range": span})
    return urllib.request.urlopen(req, timeout=40).read().decode("utf8", "replace")

def totals(path):
    url = BASE + path.replace(".mp4", ".jsonl")
    try:
        size, log = (int(urllib.request.urlopen(urllib.request.Request(u, method="HEAD"), timeout=20).headers["Content-Length"]) for u in (BASE + path, url))
        first = json.loads(part(url, "bytes=0-65535").split("\n")[0])["stats"]
        # Azure ignores suffix ranges (bytes=-N) and sends the whole file, so spell it out.
        last = json.loads(part(url, f"bytes={max(0, log - 65536)}-{log - 1}").rstrip("\n").split("\n")[-1])
        out = {}
        for key, value in last["stats"].items():
            kind, _, name = key.partition(":")
            if kind.split(".")[-1] in ("mine_block", "use_item", "kill_entity") and value > first.get(key, 0):
                out[kind.split(".")[-1] + ":" + name.split(".")[-1]] = value - first.get(key, 0)
        return {"path": path, "bytes": size, "totals": out}
    except Exception:
        return None

random.seed(7)
paths = []
for name, count in (("idx_6_Jun_29.json", 14000), ("idx_7_Apr_6.json", 5000), ("idx_8_Jun_29.json", 1200), ("idx_9_Jun_29.json", 2500), ("idx_10_Jun_29.json", 2500)):
    rel = json.load(open(name))["relpaths"]
    paths += random.sample(rel, min(count, len(rel)))
with cf.ThreadPoolExecutor(96) as pool, open("scan.jsonl", "w") as out:
    found, blocks = 0, collections.Counter()
    for row in pool.map(totals, paths):
        if row:
            found += 1; print(json.dumps(row), file=out, flush=True)
            for k, v in row["totals"].items(): blocks[k] += v
print(len(paths), "tried,", found, "usable")
for kind in ("mine_block", "use_item"): print(kind, [(k.split(":")[1], v) for k, v in blocks.most_common(400) if k.startswith(kind)][:70])
