"""Schematic maps of Unova and Johto for the DSi's Pokédex (TamaPoke's own drawing,
not the games' town map): where each place is, roughly as in the game, and how the
places connect. The land is drawn around the places and the roads between them.

  locate('Victory Road: first cave')   # -> ('U', 198, 10)
  render('J')                          # -> the Johto map, DS 15-bit colour, W x H

Positions are in a W x H picture, the size the DSi shows it at.
"""
import math
import struct

W, H = 256, 136
VERSION = 1   # bump when the drawing or the places change (the Mac and the DSi cache the maps)

# name: (x, y, kind)   kind: town, route, cave, spot, water
UNOVA = {
    'Aspertia City': (14, 110, 'town'), 'Route 19': (28, 104, 'route'), 'Floccesy Town': (42, 98, 'town'),
    'Floccesy Ranch': (44, 84, 'spot'), 'Pledge Grove': (30, 80, 'spot'), 'Route 20': (54, 108, 'route'),
    'Virbank City': (68, 118, 'town'), 'Virbank Complex': (56, 126, 'cave'), 'Pokéstar Studios': (80, 110, 'spot'),
    'Castelia City': (112, 118, 'town'), 'Castelia Park': (104, 112, 'spot'), 'Castelia Sewers': (120, 110, 'cave'),
    'Relic Passage': (98, 102, 'cave'), 'Liberty Garden': (112, 132, 'spot'), 'Faraway Island': (150, 132, 'spot'),
    'Route 4': (112, 96, 'route'), 'Desert Resort': (98, 90, 'spot'), 'Relic Castle': (88, 84, 'cave'),
    'Nimbasa City': (112, 76, 'town'), 'Route 5': (98, 76, 'route'), 'Driftveil Drawbridge': (86, 76, 'spot'),
    'Driftveil City': (72, 76, 'town'), 'World Tournament': (70, 90, 'spot'), 'Route 6': (66, 64, 'route'),
    'Chargestone Cave': (54, 54, 'cave'), 'Mistralton City': (42, 44, 'town'), 'Mistralton Cave': (78, 60, 'cave'),
    'Guidance Chamber': (86, 54, 'cave'), 'Clay Tunnel': (78, 44, 'cave'), 'Underground Ruins': (72, 36, 'cave'),
    'Route 7': (48, 32, 'route'), 'Celestial Tower': (36, 24, 'spot'), 'Twist Mountain': (66, 20, 'cave'),
    'Iceberg Chamber': (62, 10, 'cave'), 'Icirrus City': (86, 20, 'town'), 'Dragonspiral Tower': (90, 8, 'spot'),
    'Route 8': (96, 30, 'route'), 'Moor of Icirrus': (108, 36, 'spot'), 'Anville Town': (104, 56, 'town'),
    'Tubeline Bridge': (124, 60, 'spot'), 'Route 9': (136, 44, 'route'), 'Opelucid City': (150, 32, 'town'),
    'Route 10': (166, 18, 'route'), 'Pokémon League': (182, 6, 'town'), 'Victory Road': (198, 10, 'cave'),
    'Route 23': (220, 18, 'route'), 'Rock Peak Chamber': (208, 26, 'cave'), 'Route 22': (232, 30, 'route'),
    'Iron Chamber': (244, 20, 'cave'), 'Giant Chasm': (220, 32, 'cave'), 'Humilau City': (242, 42, 'town'),
    'Route 21': (246, 56, 'water'), 'Seaside Cave': (236, 64, 'cave'), 'Undella Bay': (232, 78, 'water'),
    'Abyssal Ruins': (242, 88, 'water'), 'Route 11': (164, 36, 'route'), 'Village Bridge': (176, 38, 'spot'),
    'Route 12': (188, 40, 'route'), 'Lacunosa Town': (200, 42, 'town'), 'Route 13': (210, 56, 'route'),
    'Undella Town': (216, 70, 'town'), 'Route 14': (198, 70, 'route'), 'Abundant Shrine': (196, 56, 'spot'),
    'Black City': (178, 70, 'town'), 'White Forest': (178, 70, 'town'), 'Route 15': (160, 74, 'route'),
    'Marvelous Bridge': (144, 76, 'spot'), 'Route 16': (128, 76, 'route'), 'Lostlorn Forest': (138, 64, 'spot'),
    'Reversal Mountain': (222, 90, 'cave'), 'Lentimas Town': (222, 106, 'town'), 'Strange House': (234, 100, 'spot'),
    'Skyarrow Bridge': (128, 116, 'spot'), 'Pinwheel Forest': (140, 112, 'spot'), 'Nacrene City': (150, 102, 'town'),
    'Route 3': (162, 98, 'route'), 'Wellspring Cave': (160, 110, 'cave'), 'Striaton City': (174, 92, 'town'),
    'Dreamyard': (170, 82, 'spot'), 'Route 2': (180, 104, 'route'), 'Accumula Town': (186, 114, 'town'),
    'Route 1': (190, 124, 'route'), 'Nuvema Town': (196, 132, 'town'), 'Route 17': (212, 128, 'water'),
    'Route 18': (228, 124, 'route'), 'P2 Laboratory': (240, 116, 'spot'),
    'Nature Preserve': (14, 22, 'spot'), 'Flower Paradise': (14, 132, 'spot'),
}
UNOVA_ROADS = [
    ['Aspertia City', 'Route 19', 'Floccesy Town', 'Route 20', 'Virbank City', 'Virbank Complex'],
    ['Floccesy Town', 'Floccesy Ranch', 'Pledge Grove'], ['Virbank City', 'Pokéstar Studios'],
    ['Castelia City', 'Route 4', 'Nimbasa City'], ['Route 4', 'Desert Resort', 'Relic Castle'],
    ['Castelia City', 'Castelia Park'], ['Castelia City', 'Castelia Sewers'], ['Castelia Park', 'Relic Passage'],
    ['Relic Passage', 'Relic Castle'], ['Relic Passage', 'World Tournament'],
    ['Castelia City', 'Skyarrow Bridge', 'Pinwheel Forest', 'Nacrene City', 'Route 3', 'Striaton City', 'Route 2',
     'Accumula Town', 'Route 1', 'Nuvema Town'], ['Route 3', 'Wellspring Cave'], ['Striaton City', 'Dreamyard'],
    ['Route 18', 'P2 Laboratory'],
    ['Nimbasa City', 'Route 5', 'Driftveil Drawbridge', 'Driftveil City', 'Route 6', 'Chargestone Cave',
     'Mistralton City', 'Route 7', 'Twist Mountain', 'Icirrus City', 'Route 8', 'Moor of Icirrus'],
    ['Route 7', 'Celestial Tower'], ['Twist Mountain', 'Iceberg Chamber'], ['Icirrus City', 'Dragonspiral Tower'],
    ['Route 6', 'Mistralton Cave', 'Guidance Chamber'], ['Driftveil City', 'Clay Tunnel', 'Underground Ruins',
                                                         'Twist Mountain'],
    ['Driftveil City', 'World Tournament'],
    ['Nimbasa City', 'Route 16', 'Marvelous Bridge', 'Route 15', 'Black City', 'Route 14', 'Undella Town'],
    ['Route 16', 'Lostlorn Forest'], ['Nimbasa City', 'Anville Town'],
    ['Nimbasa City', 'Tubeline Bridge', 'Route 9', 'Opelucid City', 'Route 11', 'Village Bridge', 'Route 12',
     'Lacunosa Town', 'Route 13', 'Undella Town'],
    ['Route 14', 'Abundant Shrine'], ['Route 13', 'Giant Chasm'], ['Undella Town', 'Reversal Mountain', 'Lentimas Town',
                                                                   'Strange House'],
    ['Seaside Cave', 'Humilau City', 'Route 22', 'Giant Chasm'], ['Route 22', 'Route 23', 'Victory Road',
                                                                 'Pokémon League'],
    ['Route 23', 'Rock Peak Chamber'], ['Route 22', 'Iron Chamber'], ['Opelucid City', 'Route 10', 'Pokémon League'],
]
UNOVA_SEA = [
    ['Virbank City', 'Castelia City'], ['Castelia City', 'Liberty Garden'], ['Castelia City', 'Faraway Island'],
    ['Route 1', 'Route 17', 'Route 18'], ['Undella Town', 'Undella Bay', 'Abyssal Ruins'],
    ['Undella Bay', 'Seaside Cave', 'Route 21', 'Humilau City'],
]

JOHTO = {
    'New Bark Town': (206, 98, 'town'), 'Route 29': (182, 98, 'route'), 'Cherrygrove City': (158, 100, 'town'),
    'Route 30': (158, 84, 'route'), 'Route 31': (150, 66, 'route'), 'Violet City': (132, 64, 'town'),
    'Sprout Tower': (126, 54, 'spot'), 'Dark Cave': (154, 52, 'cave'), 'Route 32': (134, 82, 'route'),
    'Ruins of Alph': (116, 82, 'spot'), 'Union Cave': (134, 100, 'cave'), 'Route 33': (128, 112, 'route'),
    'Azalea Town': (114, 118, 'town'), 'Slowpoke Well': (118, 128, 'cave'), 'Ilex Forest': (96, 116, 'spot'),
    'Route 34': (96, 100, 'route'), 'Goldenrod City': (96, 84, 'town'), 'Route 35': (96, 70, 'route'),
    'National Park': (102, 58, 'spot'), 'Route 36': (114, 58, 'route'), 'Route 37': (124, 46, 'route'),
    'Ecruteak City': (122, 34, 'town'), 'Burned Tower': (112, 28, 'spot'), 'Bell Tower': (128, 22, 'spot'),
    'Route 38': (104, 34, 'route'), 'Route 39': (84, 40, 'route'), 'Olivine City': (70, 52, 'town'),
    'Route 40': (58, 70, 'water'), 'Route 41': (50, 92, 'water'), 'Whirl Islands': (62, 100, 'cave'),
    'Cianwood City': (28, 92, 'town'), 'Cliff Edge Gate': (22, 80, 'spot'), 'Route 47': (16, 68, 'route'),
    'Cliff Cave': (14, 56, 'cave'), 'Route 48': (24, 46, 'route'), 'Route 42': (146, 34, 'route'),
    'Mt. Mortar': (150, 24, 'cave'), 'Mahogany Town': (170, 34, 'town'), 'Route 43': (170, 20, 'route'),
    'Lake of Rage': (170, 8, 'spot'), 'Route 44': (188, 34, 'route'), 'Ice Path': (202, 32, 'cave'),
    'Blackthorn City': (220, 36, 'town'), "Dragon's Den": (232, 26, 'cave'), 'Route 45': (216, 56, 'route'),
    'Route 46': (198, 76, 'route'), 'Route 27': (226, 98, 'route'), 'Tohjo Falls': (238, 98, 'cave'),
    'Route 26': (244, 80, 'route'), 'Victory Road (Johto)': (244, 58, 'cave'), 'Indigo Plateau': (244, 44, 'town'),
    'Route 28': (236, 22, 'route'), 'Mt. Silver': (226, 10, 'cave'), 'Sinjoh Ruins': (14, 10, 'spot'),
}
JOHTO_ROADS = [
    ['New Bark Town', 'Route 29', 'Cherrygrove City', 'Route 30', 'Route 31', 'Violet City', 'Route 32', 'Union Cave',
     'Route 33', 'Azalea Town', 'Ilex Forest', 'Route 34', 'Goldenrod City', 'Route 35', 'National Park', 'Route 36',
     'Violet City'],
    ['Route 31', 'Dark Cave', 'Route 46'], ['Route 32', 'Ruins of Alph'], ['Violet City', 'Sprout Tower'],
    ['Azalea Town', 'Slowpoke Well'],
    ['Route 36', 'Route 37', 'Ecruteak City', 'Route 38', 'Route 39', 'Olivine City'],
    ['Ecruteak City', 'Burned Tower'], ['Ecruteak City', 'Bell Tower'],
    ['Cianwood City', 'Cliff Edge Gate', 'Route 47', 'Cliff Cave', 'Route 48'],
    ['Ecruteak City', 'Route 42', 'Mahogany Town', 'Route 44', 'Ice Path', 'Blackthorn City', 'Route 45', 'Route 46',
     'Route 29'],
    ['Route 42', 'Mt. Mortar'], ['Mahogany Town', 'Route 43', 'Lake of Rage'], ['Blackthorn City', "Dragon's Den"],
    ['New Bark Town', 'Route 27', 'Tohjo Falls', 'Route 26', 'Victory Road (Johto)', 'Indigo Plateau', 'Route 28',
     'Mt. Silver'],
]
JOHTO_SEA = [['Olivine City', 'Route 40', 'Route 41', 'Cianwood City'], ['Route 41', 'Whirl Islands']]

REGIONS = {'U': (UNOVA, UNOVA_ROADS, UNOVA_SEA), 'J': (JOHTO, JOHTO_ROADS, JOHTO_SEA)}


def locate(place, johto=None):
    """A place's (region, x, y) on the maps, from the docs' way of naming it
    ('Victory Road: first cave', "Juniper's lab, Nuvema Town", 'Mt. Silver 1F'); None if
    it isn't on them (the Warp Ride, the Distortion World...). `johto` prefers that region."""
    best = None
    for region, (places, _, _) in REGIONS.items():
        for name, (x, y, _) in places.items():
            i = place.find(name)
            if i < 0:
                continue
            after = place[i + len(name):i + len(name) + 1]
            before = place[i - 1:i] if i else ''
            if after.isalnum() or before.isalnum():   # Route 4 in "Route 47"
                continue
            score = (len(name), johto is None or (region == 'J') == johto)
            if best is None or score > best[0]:
                best = (score, (region, x, y))
    return best[1] if best else None


# ---- drawing ------------------------------------------------------------------------

def _seg_dist(px, py, ax, ay, bx, by):
    dx, dy = bx - ax, by - ay
    t = ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy or 1)
    t = max(0.0, min(1.0, t))
    return math.hypot(px - ax - t * dx, py - ay - t * dy)


def _mix(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def render(region):
    """The region's map as DS 15-bit colour (little-endian u16s, bit 15 set), W x H."""
    places, roads, sea = REGIONS[region]
    land_segs, road_segs, sea_segs = [], [], []
    for chain in roads:
        for a, b in zip(chain, chain[1:]):
            road_segs.append((places[a][:2], places[b][:2]))
    for chain in sea:
        for a, b in zip(chain, chain[1:]):
            sea_segs.append((places[a][:2], places[b][:2]))
    for (ax, ay), (bx, by) in road_segs:
        land_segs.append((ax, ay, bx, by, 8.5))
    for name, (x, y, kind) in places.items():
        if kind != 'water':
            land_segs.append((x, y, x, y, {'town': 11, 'cave': 10}.get(kind, 9)))

    deep, shallow = (36, 78, 128), (58, 116, 168)
    sand, grass, grass_d, rock = (226, 212, 160), (118, 170, 92), (92, 146, 74), (150, 128, 100)
    path, town, town_e = (232, 220, 178), (250, 248, 240), (70, 66, 60)
    dist = [[min(_seg_dist(x + 0.5, y + 0.5, ax, ay, bx, by) - r for ax, ay, bx, by, r in land_segs)
             for x in range(W)] for y in range(H)]
    # water that the open sea can't reach (inside a loop of roads) is land too
    sea_px = set((x, y) for y in range(H) for x in range(W) if (x in (0, W - 1) or y in (0, H - 1)) and dist[y][x] > 0)
    todo = list(sea_px)
    while todo:
        x, y = todo.pop()
        for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
            if 0 <= nx < W and 0 <= ny < H and (nx, ny) not in sea_px and dist[ny][nx] > 0:
                sea_px.add((nx, ny))
                todo.append((nx, ny))
    for y in range(H):
        for x in range(W):
            if dist[y][x] > 0 and (x, y) not in sea_px:
                dist[y][x] = -12.0
    out = bytearray()
    for y in range(H):
        for x in range(W):
            px, py = x + 0.5, y + 0.5
            d = dist[y][x]
            if d > 0:   # sea: deeper away from the coast, with a light rim at the shore
                c = _mix(shallow, deep, min(1.0, d / 14))
                if d < 1.6:
                    c = _mix(c, (200, 226, 240), 0.55)
                if ((x + 2 * y) % 9 == 0) and d > 4 and (x * 7 + y * 3) % 5 == 0:
                    c = _mix(c, (120, 170, 210), 0.5)   # a few sparkles
                for (ax, ay), (bx, by) in sea_segs:   # sea routes: dotted
                    if _seg_dist(px, py, ax, ay, bx, by) < 0.8 and (x + y) % 4 < 2:
                        c = (214, 232, 246)
            else:
                c = sand if d > -1.6 else _mix(grass, grass_d, min(1.0, -d / 12))
                for name, (cx, cy, kind) in places.items():
                    if kind == 'cave' and math.hypot(px - cx, py - cy) < 5.5:
                        c = _mix(c, rock, 0.8)
                for (ax, ay), (bx, by) in road_segs:
                    if _seg_dist(px, py, ax, ay, bx, by) < 1.1:
                        c = path
            out += struct.pack('<H', 0x8000 | (c[0] >> 3) | (c[1] >> 3) << 5 | (c[2] >> 3) << 10)
    # towns: little white squares with a dark edge
    for name, (cx, cy, kind) in places.items():
        if kind != 'town':
            continue
        for y in range(cy - 3, cy + 4):
            for x in range(cx - 3, cx + 4):
                if 0 <= x < W and 0 <= y < H:
                    edge = abs(x - cx) == 3 or abs(y - cy) == 3
                    c = town_e if edge else town
                    struct.pack_into('<H', out, 2 * (y * W + x),
                                     0x8000 | (c[0] >> 3) | (c[1] >> 3) << 5 | (c[2] >> 3) << 10)
    return bytes(out)
