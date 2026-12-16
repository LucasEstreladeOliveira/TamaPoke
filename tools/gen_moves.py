#!/usr/bin/env python3
"""Moves for the watch app's wild battles: every species' damaging level-up
moves (from the newest main-series game that has its learnset), each move's
English name, type, power and whether it's special, and every species' types.

Data: PokeAPI's CSV tables (https://github.com/PokeAPI/pokeapi, data/v2/csv).

    python3 tools/gen_moves.py <folder for the downloaded CSVs>

writes watch/Resources/Moves/moves.json:
    {"types": ["Normal", ...],
     "moves": [[name, type, power, special], ...],
     "species": {"25": {"t": [type, ...], "l": [[level, move], ...]}, ...}}
(types and moves by index; level 1 also stands for moves learned on evolving).
"""
import csv
import json
import os
import sys
import urllib.request

BASE = "https://raw.githubusercontent.com/PokeAPI/pokeapi/master/data/v2/csv/"
TABLES = ["pokemon_moves", "moves", "move_names", "types", "pokemon_types"]
# newest first; side games (Let's Go, BDSP, Legends) and DLC-only groups left out
VERSION_GROUPS = [25, 20, 18, 17, 16, 15, 14, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1]
MAX_DEX = 1025
ENGLISH = "9"
# moves that make the user faint or only work in odd ways: not for a friendly spar
SKIP = {"self-destruct", "explosion", "misty-explosion", "final-gambit", "memento",
        "dream-eater", "belch", "last-resort", "synchronoise", "steel-roller", "burn-up",
        "focus-punch", "sky-drop", "natural-gift", "spit-up", "fling"}


def table(folder, name):
    path = os.path.join(folder, name + ".csv")
    if not os.path.exists(path):
        print("downloading", name)
        urllib.request.urlretrieve(BASE + name + ".csv", path)
    with open(path, newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def main():
    folder = sys.argv[1] if len(sys.argv) > 1 else "build/pokeapi"
    os.makedirs(folder, exist_ok=True)
    t = {n: table(folder, n) for n in TABLES}

    type_names = {r["id"]: r["identifier"].capitalize() for r in t["types"] if int(r["id"]) <= 18}
    order = ["Normal", "Fire", "Water", "Electric", "Grass", "Ice", "Fighting", "Poison", "Ground",
             "Flying", "Psychic", "Bug", "Rock", "Ghost", "Dragon", "Dark", "Steel", "Fairy"]
    type_index = {tid: order.index(n) for tid, n in type_names.items()}

    names = {r["move_id"]: r["name"] for r in t["move_names"] if r["local_language_id"] == ENGLISH}
    damaging = {}
    for r in t["moves"]:
        if not r["power"] or r["damage_class_id"] not in ("2", "3") or r["type_id"] not in type_index:
            continue
        if r["identifier"] in SKIP or int(r["id"]) >= 10000:
            continue
        damaging[r["id"]] = (names.get(r["id"], r["identifier"].replace("-", " ").title()),
                             type_index[r["type_id"]], int(r["power"]), 1 if r["damage_class_id"] == "3" else 0)

    # level-up learnsets: species -> version group -> [(level, move)]
    learn = {}
    for r in t["pokemon_moves"]:
        if r["pokemon_move_method_id"] != "1":
            continue
        dex = int(r["pokemon_id"])
        if dex > MAX_DEX or r["move_id"] not in damaging:
            continue
        learn.setdefault(dex, {}).setdefault(int(r["version_group_id"]), set()).add((max(1, int(r["level"])), r["move_id"]))

    types = {}
    for r in t["pokemon_types"]:
        dex = int(r["pokemon_id"])
        if dex <= MAX_DEX and r["type_id"] in type_index:
            types.setdefault(dex, []).append((int(r["slot"]), type_index[r["type_id"]]))

    used = {}
    moves = []

    def index(mid):
        if mid not in used:
            used[mid] = len(moves)
            moves.append(list(damaging[mid]))
        return used[mid]

    species = {}
    for dex in range(1, MAX_DEX + 1):
        entry = {"t": [ti for _, ti in sorted(types.get(dex, []))]}
        groups = learn.get(dex, {})
        vg = next((g for g in VERSION_GROUPS if g in groups), None)
        if vg is not None:
            # a move learned at several levels counts at the first
            first = {}
            for lvl, mid in groups[vg]:
                first[mid] = min(lvl, first.get(mid, 999))
            entry["l"] = sorted([[lvl, index(mid)] for mid, lvl in first.items()])
        species[str(dex)] = entry

    out = os.path.join(os.path.dirname(__file__), "..", "watch", "Resources", "Moves", "moves.json")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w", encoding="utf-8") as f:
        json.dump({"types": order, "moves": moves, "species": species}, f, ensure_ascii=False, separators=(",", ":"))
    with_moves = sum(1 for s in species.values() if s.get("l"))
    print(f"{len(moves)} moves, {with_moves}/{MAX_DEX} species with damaging level-up moves -> {os.path.normpath(out)}"
          f" ({os.path.getsize(out) // 1024} KB)")


if __name__ == "__main__":
    main()
