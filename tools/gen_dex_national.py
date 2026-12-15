#!/usr/bin/env python3
"""Generate watch/Engine/dex_national.h: the national Pokedex for the Apple Watch build.

The firmware keeps dex.h (gen 1, 151 species). The watch app compiles the same
pet.cpp with -DTAMAPOKE_NATIONAL_DEX=1 and gets this table instead: every
species (default form) that has a sprite in PMD SpriteCollab, which is what
https://sprites.pmdcollab.org/ shows.

Sources (downloaded once into tools/national_cache/, gitignored):
  - PokeAPI CSV dump (species, evolutions, stats, types, English names)
  - SpriteCollab tracker.json (which species have a sprite / a shiny sprite)

Rules:
  - Gen 1 keeps its hand-tuned data from dex_data.py (evolution levels, rarity,
    type colour, biome), so the first 151 play exactly like on the board.
    Cross-generation evolutions (Golbat -> Crobat, Pichu -> Pikachu, ...) are
    added from PokeAPI.
  - Evolution level: PokeAPI's minimum level when there is one; otherwise a
    baby evolves at 12, a trade evolution at 40 and anything else (stones,
    friendship, moves, places...) at 30, the same conversion dex_data.py uses
    for gen 1. A step never comes earlier than the one before it.
  - Evolutions that only exist for a regional form (Sirfetch'd, Perrserker...)
    are left out, since the watch only has default forms. Those species hatch
    from eggs on their own instead.
  - Species with no sprite are never hatched or evolved into: a chain that runs
    through one skips it (A -> [B without sprite] -> C becomes A -> C).
  - Rarity of new egg species: legendary/mythical/Ultra Beast/Paradox ->
    legendary; capture rate <= 45 -> rare (the rule that matches gen 1 best);
    the starters stay common, like gen 1's.

  python3 tools/gen_dex_national.py            # downloads the data if needed
  python3 tools/gen_dex_national.py --data DIR # use CSVs + tracker.json in DIR
"""
import csv
import json
import os
import sys
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from dex_data import DEX as GEN1, TYPE_ACCENTS, RARE as GEN1_RARE, LEGENDARY as GEN1_LEG, CLASSIC  # noqa: E402

OUT = os.path.join(HERE, '..', 'watch', 'Engine', 'dex_national.h')
CACHE = os.path.join(HERE, 'national_cache')
POKEAPI = 'https://raw.githubusercontent.com/PokeAPI/pokeapi/master/data/v2/csv'
TRACKER = 'https://raw.githubusercontent.com/PMDCollab/SpriteCollab/master/tracker.json'
CSVS = ['pokemon_species', 'pokemon_evolution', 'pokemon_stats', 'pokemon_types',
        'types', 'pokemon_species_names']

# PokeAPI type identifier -> key of TYPE_ACCENTS (gen 1 names are in Spanish)
TYPE_KEY = {
    'normal': 'normal', 'fire': 'fuego', 'water': 'agua', 'grass': 'planta',
    'electric': 'electrico', 'ice': 'hielo', 'fighting': 'lucha',
    'poison': 'veneno', 'ground': 'tierra', 'psychic': 'psiquico', 'bug': 'bicho',
    'rock': 'roca', 'ghost': 'fantasma', 'dragon': 'dragon',
    'dark': 'siniestro', 'steel': 'acero', 'fairy': 'hada', 'flying': 'volador',
}
EXTRA_ACCENTS = {
    'siniestro': '#5a4a42',
    'acero': '#7a8a98',
    'hada': '#d0679d',
    'volador': '#7480c8',
}
# 0 meadow, 1 beach, 2 forest, 3 volcano, 4 mountain, 5 snow (same as gen_dex.py)
TYPE_BIOME = {
    'agua': 1, 'planta': 2, 'bicho': 2, 'fuego': 3,
    'roca': 4, 'tierra': 4, 'dragon': 1, 'hielo': 5,
    'normal': 0, 'electrico': 0, 'lucha': 0, 'veneno': 0,
    'psiquico': 0, 'fantasma': 0,
    'siniestro': 2, 'acero': 4, 'hada': 0, 'volador': 4,
}
GEN1_BIOME_OVERRIDE = {138: 1, 139: 1, 140: 1, 141: 1}

# starters of every generation (base forms): common eggs, like gen 1's
STARTERS = {1, 4, 7, 152, 155, 158, 252, 255, 258, 387, 390, 393, 495, 498, 501,
            650, 653, 656, 722, 725, 728, 810, 813, 816, 906, 909, 912}
ULTRA_BEASTS = set(range(793, 800)) | set(range(803, 807))
PARADOX = set(range(984, 996)) | set(range(1005, 1011)) | {1020, 1021, 1022, 1023}

BABY_LEVEL, TRADE_LEVEL, OTHER_LEVEL = 12, 40, 30


def fetch(url, dest):
    if os.path.exists(dest):
        return
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    print(f'  downloading {url}')
    req = urllib.request.Request(url, headers={'User-Agent': 'tamapoke-dexgen'})
    data = urllib.request.urlopen(req, timeout=60).read()
    with open(dest, 'wb') as f:
        f.write(data)


def rgb565(hexcol):
    r, g, b = int(hexcol[1:3], 16), int(hexcol[3:5], 16), int(hexcol[5:7], 16)
    return (r >> 3) << 11 | (g >> 2) << 5 | (b >> 3)


def c_string(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'


def load(data):
    rows = {n: list(csv.DictReader(open(os.path.join(data, n + '.csv'), encoding='utf-8')))
            for n in CSVS}
    tracker = json.load(open(os.path.join(data, 'tracker.json'), encoding='utf-8'))
    return rows, tracker


def main():
    args = sys.argv[1:]
    data = args[args.index('--data') + 1] if '--data' in args else CACHE
    if data == CACHE:
        for n in CSVS:
            fetch(f'{POKEAPI}/{n}.csv', os.path.join(CACHE, n + '.csv'))
        fetch(TRACKER, os.path.join(CACHE, 'tracker.json'))
    rows, tracker = load(data)

    species = {int(r['id']): r for r in rows['pokemon_species']}
    count = max(species)
    names = {int(r['pokemon_species_id']): r['name'] for r in rows['pokemon_species_names']
             if r['local_language_id'] == '9'}  # English
    stats = {}
    for r in rows['pokemon_stats']:
        pid = int(r['pokemon_id'])
        if pid in species:
            stats.setdefault(pid, {})[int(r['stat_id'])] = int(r['base_stat'])
    type_id = {int(r['id']): r['identifier'] for r in rows['types']}
    ptype = {int(r['pokemon_id']): type_id[int(r['type_id'])] for r in rows['pokemon_types']
             if r['slot'] == '1' and int(r['pokemon_id']) in species}

    def has_sprite(n):
        e = tracker.get(f'{n:04d}')
        return bool(e and e.get('sprite_complete', 0) > 0)

    def has_shiny(n):
        e = tracker.get(f'{n:04d}', {})
        s = e.get('subgroups', {}).get('0000', {}).get('subgroups', {}).get('0001')
        return bool(s and s.get('sprite_complete', 0) > 0)

    sprited = {n for n in species if has_sprite(n)}

    # ---- evolution edges (default forms only) --------------------------------
    edge_rows = {}
    for r in rows['pokemon_evolution']:
        to = int(r['evolved_species_id'])
        frm = species[to]['evolves_from_species_id']
        if not frm:
            continue
        form = r['required_pokemon_form_id']
        if form and int(form) > 10000:  # needs a regional / alternate form
            continue
        edge_rows.setdefault((int(frm), to), []).append(r)

    gen1 = {num: (slug, disp, typ, evo, lvl) for num, slug, disp, typ, evo, lvl in GEN1}

    def raw_level(frm, to):
        if frm in gen1 and gen1[frm][3] == to and gen1[frm][4]:
            return gen1[frm][4]  # hand-tuned gen 1 level
        rs = edge_rows[(frm, to)]
        lv = [int(r['minimum_level']) for r in rs if r['minimum_level']]
        if lv:
            return min(lv)
        if species[frm]['is_baby'] == '1':
            return BABY_LEVEL
        if any(r['evolution_trigger_id'] == '2' for r in rs):
            return TRADE_LEVEL
        return OTHER_LEVEL

    children = {}
    for (frm, to) in edge_rows:
        children.setdefault(frm, []).append(to)

    def resolved_targets(n, depth=0):
        """Sprited evolutions of n, skipping species without a sprite."""
        out = []
        for c in sorted(children.get(n, [])):
            lvl = raw_level(n, c)
            if c in sprited:
                out.append((c, lvl))
            elif depth < 4:
                out.extend(resolved_targets(c, depth + 1))
        return out

    targets = {n: resolved_targets(n) for n in sprited}
    evolved = {t for ts in targets.values() for t, _ in ts}
    bases = sorted(sprited - evolved)

    # evolution level per species: never earlier than the step before it
    evo_level = {}

    def walk(n, reached):
        ts = targets[n]
        if not ts:
            return
        if n in gen1 and gen1[n][3] and gen1[n][4]:
            lvl = gen1[n][4]  # gen 1 branch point (Eevee 30, Gloom 36...) keeps its level
        else:
            lvl = min(l for _, l in ts)
        if lvl <= reached:
            lvl = reached + 10
        evo_level[n] = min(lvl, 100)
        for t, _ in ts:
            walk(t, evo_level[n])

    for b in bases:
        walk(b, 1)

    # ---- rarity of each egg species ------------------------------------------
    def gen1_rarity(n):
        if n in GEN1_LEG:
            return 'R_LEGENDARIO'
        if n in GEN1_RARE:
            return 'R_RARO'
        return 'R_COMUN'

    gen1_bases = {n for n in range(1, 152)} - {g[3] for g in gen1.values() if g[3]} - {135, 136}

    def line_members(n, depth=0):
        out = [n]
        if depth < 6:
            for t, _ in targets.get(n, []):
                out += line_members(t, depth + 1)
        return out

    def rarity(n):
        if n in evolved:
            return 'R_EVO'
        if n <= 151:
            return gen1_rarity(n)
        # a new baby in front of a gen 1 line inherits that line's rarity
        for m in line_members(n):
            if m in gen1_bases:
                return gen1_rarity(m)
        s = species[n]
        if s['is_legendary'] == '1' or s['is_mythical'] == '1' or n in ULTRA_BEASTS or n in PARADOX:
            return 'R_LEGENDARIO'
        if n in STARTERS:
            return 'R_COMUN'
        return 'R_RARO' if int(s['capture_rate']) <= 45 else 'R_COMUN'

    branches = [(n, t) for n in sorted(sprited) if len(targets[n]) > 1 for t, _ in targets[n]]

    # ---- emit ------------------------------------------------------------------
    out = []
    out.append('#pragma once\n#include <stdint.h>\n\n')
    out.append('// GENERATED by tools/gen_dex_national.py from PokeAPI + PMD SpriteCollab - do not edit.\n')
    out.append('// The Apple Watch build of TamaPoke: every species with a SpriteCollab sprite.\n\n')
    out.append(f'#define DEX_COUNT {count}\n')
    out.append(f'#define DEX_OBTAINABLE {len(sprited)}  // species with a sprite (the Pokedex goal)\n')
    out.append('#define DEX_EEVEE 133\n\n')
    out.append(
        '// rarity: 0 = only by evolution (or no sprite), 1 = common, 2 = rare, 3 = legendary\n'
        'enum : uint8_t { R_EVO = 0, R_COMUN, R_RARO, R_LEGENDARIO };\n\n'
        '// sprite flags\n'
        'enum : uint8_t { DEX_HAS_SPRITE = 1, DEX_HAS_SHINY = 2 };\n\n'
        'struct DexEntry {\n'
        '  const char *name;      // English, UTF-8\n'
        '  uint16_t evolvesTo;    // dex number, 0 = final form (first branch if it branches)\n'
        '  uint8_t evolveLevel;\n'
        '  uint8_t rarity;        // hatches from an egg if > 0\n'
        '  uint16_t accent;       // RGB565 colour of its type, for the UI\n'
        '  uint8_t bHp, bAtk, bDef, bSpe;  // base stats\n'
        '  uint8_t biome;         // 0 meadow 1 beach 2 forest 3 volcano 4 mountain 5 snow\n'
        '  uint8_t gen;           // generation it debuted in\n'
        '  uint8_t sprite;        // DEX_HAS_SPRITE | DEX_HAS_SHINY\n'
        '};\n\n')
    out.append('static const DexEntry DEX_TBL[DEX_COUNT + 1] = {\n')
    out.append('  { "?", 0, 0, 0, 0x2946, 50, 50, 50, 50, 0, 0, 0 },  // 0: unused\n')
    from collections import Counter
    tally = Counter()
    for n in range(1, count + 1):
        s = species[n]
        if n in gen1:
            typ = gen1[n][2]
            biome = GEN1_BIOME_OVERRIDE.get(n, TYPE_BIOME[typ])
        else:
            typ = TYPE_KEY[ptype[n]]
            biome = TYPE_BIOME[typ]
        acc = rgb565(TYPE_ACCENTS.get(typ) or EXTRA_ACCENTS[typ])
        st = stats[n]
        hp, atk, df, spe = (min(255, st[i]) for i in (1, 2, 3, 6))
        if n in sprited:
            ts = targets[n]
            evo = ts[0][0] if ts else 0
            lvl = evo_level.get(n, 0) if ts else 0
            rar = rarity(n)
            flags = 1 | (2 if has_shiny(n) else 0)
        else:
            evo, lvl, rar, flags = 0, 0, 'R_EVO', 0
        tally[rar if flags else 'nosprite'] += 1
        note = '' if flags else ' (no sprite)'
        out.append(f'  {{ {c_string(names[n])}, {evo}, {lvl}, {rar}, 0x{acc:04X}, {hp}, {atk}, {df}, {spe}, '
                   f'{biome}, {s["generation_id"]}, {flags} }},  // {n} {typ}{note}\n')
    out.append('};\n\n')

    out.append('// branching evolutions: the game picks the branch still missing from the Pokedex\n')
    out.append('struct DexBranch { int16_t from, to; };\n')
    out.append('static const DexBranch DEX_BRANCHES[] = {\n')
    for i in range(0, len(branches), 6):
        out.append('  ' + ' '.join(f'{{{a}, {b}}},' for a, b in branches[i:i + 6]) + '\n')
    out.append('};\n')
    out.append(f'#define NUM_DEX_BRANCHES {len(branches)}\n\n')

    out.append('static inline const char *dexName(int16_t dex) {\n'
               '  if (dex < 1 || dex > DEX_COUNT) return DEX_TBL[0].name;\n'
               '  return DEX_TBL[dex].name;\n'
               '}\n\n')
    out.append('// the first egg of a new game: classic starters\n')
    out.append('static const int16_t CLASSIC_DEX[] = { %s };\n' % ', '.join(map(str, CLASSIC)))
    out.append(f'#define NUM_CLASSIC_DEX {len(CLASSIC)}\n')

    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, 'w', encoding='utf-8') as f:
        f.write(''.join(out))
    print(f'{count} species, {len(sprited)} with a sprite, {len(branches)} branch edges')
    print('eggs: %d common, %d rare, %d legendary; %d evolution-only; %d without sprite' % (
        tally['R_COMUN'], tally['R_RARO'], tally['R_LEGENDARIO'], tally['R_EVO'], tally['nosprite']))
    print(f'saved {os.path.normpath(OUT)}')


if __name__ == '__main__':
    main()
