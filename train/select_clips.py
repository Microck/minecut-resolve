"""Split recordings by player and choose which to use. Writes clips.json.

Rare blocks decide the training picks; the test picks are random recordings from
players the model never sees, so the test keeps the natural mix of mining,
building, fighting and walking around."""
import collections, json, random, re
from blocks import KINDS, kind, placed

random.seed(11)
rows = [json.loads(l) for l in open("scan.jsonl")]
for r in rows:
    r["player"] = re.search(r"-([0-9a-f]{12})-\d{8}-\d{6}\.mp4$", r["path"]).group(1)
    r["breaks"], r["places"] = collections.Counter(), collections.Counter()
    for key, n in r["totals"].items():
        group, name = key.split(":")
        if group == "mine_block": r["breaks"][kind(name)] += n
        if group == "use_item" and placed(name): r["places"][kind(name)] += n
# Some logs start empty and then jump to the player's lifetime totals. Nobody breaks
# more than about 600 blocks in five minutes, so larger totals mean such a log.
rows = [r for r in rows if sum(r["breaks"].values()) < 600 and sum(r["places"].values()) < 900]
players = collections.Counter(r["player"] for r in rows)
print(len(players), "players; largest", players.most_common(4))
# The biggest ids may be shared by several people, so they only go into training.
small = [p for p, n in players.items() if n < 0.05 * len(rows)]
random.shuffle(small)
test_players, held = set(), 0
for p in small:
    if held > 0.12 * len(rows): break
    test_players.add(p); held += players[p]
test = [r for r in rows if r["player"] in test_players and 5e6 < r["bytes"] < 2e8]
random.shuffle(test)
# Also hold out recordings rich in ores, so every ore has enough test examples.
rich = sorted(test[140:], key=lambda r: -sum(min(r["breaks"][k], 6) for k in range(1, 8)))[:60]
val, test = test[:20], test[20:140] + rich

need = {k: 2500 for k in range(len(KINDS))}
have = collections.Counter()
pool = [r for r in rows if r["player"] not in test_players and 5e6 < r["bytes"] < 1.7e8]
random.shuffle(pool)
train = []
for want in sorted(need, key=lambda k: sum(min(r["breaks"][k], 25) for r in pool)):
    for r in sorted(pool, key=lambda r: -min(r["breaks"][want], 25)):
        if have[want] >= need[want] or r["breaks"][want] < 2 or len(train) >= 1150: break
        if r.get("used"): continue
        r["used"] = True; train.append(r)
        for k, n in r["breaks"].items(): have[k] += min(n, 25)
extra = [r for r in pool if not r.get("used")][:250]  # ordinary play: fights, walking, menus
builds = sorted((r for r in pool[250:] if not r.get("used")), key=lambda r: -min(sum(r["places"].values()), 150))[:150]
train += extra + builds
random.shuffle(train)
out = {name: [{"path": r["path"], "bytes": r["bytes"], "player": r["player"]} for r in part] for name, part in (("train", train), ("val", val), ("test", test))}
json.dump(out, open("clips.json", "w"))
for name, part in (("train", train), ("val", val), ("test", test)):
    c = sum((r["breaks"] for r in part), collections.Counter()); p = sum(sum(r["places"].values()) for r in part)
    print(name, len(part), "clips", round(sum(r["bytes"] for r in part) / 1e9), "GB", sum(c.values()), "breaks", p, "places", len({r["player"] for r in part}), "players")
    print("  ", {KINDS[k]: n for k, n in c.most_common()})
