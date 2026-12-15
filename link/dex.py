"""The Pokédex for Pokémon Boundless Black 2: every entry, where to find it and how
it evolves, from the hack's official documentation (by its creator):

  https://magickappy.github.io/boundless-black-2/docs/

The docs are one page: wild areas (by story phase, method and season), special
encounters (legendaries, shinies, gifts), the Warp Ride, and a Pokédex with each
entry's types, stats, abilities and evolutions. This reads that page once, keeps
what the DSi app shows as JSON next to the rest of the link's data, and reads it
again at most once a week (so a new version of the hack is picked up). Nothing
from it is stored in this repository.

  data = dex.load(cache_dir)     # {'mons': [...], 'byk': {...}, 'edges': [...], 'where': {...}}
  dex.family(data, '447-0')      # the evolution links around Riolu
"""
import html
import json
import os
import re
import time
import urllib.request

DOCS = 'https://magickappy.github.io/boundless-black-2/docs/'
VERSION = 1
REFRESH = 7 * 24 * 3600
PHASES = {'pre': 'Story', 'post': 'Post-game', 'johto': 'Johto'}
SEASONS = ['Spring', 'Summer', 'Autumn', 'Winter']


def _text(s):
    """Markup -> plain text on one line."""
    return re.sub(r'\s+', ' ', html.unescape(re.sub(r'<[^>]+>', ' ', s))).strip()


def _section(page, sid, next_ids):
    start = page.index(f'id="{sid}"')
    ends = [page.find(f'id="{n}"', start + 1) for n in next_ids]
    ends = [e for e in ends if e > 0]
    return page[start:min(ends) if ends else len(page)]


def parse(page):
    """The docs page -> the Pokédex the link serves."""
    k0 = page.index('<script type="application/json" id="dexdata">')
    k0 = page.index('>', k0) + 1
    D = json.loads(page[k0:page.index('</script>', k0)])
    abilities = D.get('abilities') or {}

    def ability(a):
        return (abilities.get(str(a)) or [''])[0]

    mons = []
    for m in D['mons']:
        mons.append({'k': m['k'], 'n': m['n'], 'd': m['d'], 't': m['t'], 's': m['s'],
                     'a': [ability(a) for a in m.get('a') or [] if a], 'h': ability(m['h']) if m.get('h') else ''})
    byname = {}
    for m in mons:
        byname.setdefault(m['n'].lower(), m['k'])

    # the docs draw each entry with one icon, so an icon names an entry exactly
    dex_table = page[page.index('id="dexq"'):k0]
    icon = {img: k for k, img in re.findall(r'<tr data-k="([^"]+)"[^>]*>.*?<img[^>]+src="(img/[0-9a-f]+\.png)"', dex_table)}

    def which(name, img=None):
        if img and img in icon:
            return icon[img]
        n = re.sub(r'^Shiny ', '', name).strip()
        for s in SEASONS:   # "Summer Deerling" -> Deerling
            n = re.sub(rf'^{s} ', '', n)
        return byname.get(n.lower())

    where = {}

    def add(k, row):
        if k:
            where.setdefault(k, []).append(row)

    # wild areas: place, phase, method, then odds and levels per Pokémon
    wild = _section(page, 'wild', ['trainers'])
    for phase, place, head, body in re.findall(
            r'<section class="route" data-phase="([^"]*)"><header><h2>(.*?)</h2>(.*?)</header>(.*?)</section>', wild, re.S):
        place = _text(place)
        for method, items in re.findall(r'<div class="method[^"]*"><h3>(.*?)</h3>(.*?)</div>', body, re.S):
            method = _text(method)
            for attrs, odds, img, name, lv in re.findall(
                    r'<li([^>]*)><span class="odds">(.*?)</span><span class="icon">(?:<img[^>]+src="([^"]+)"[^>]*>)?</span>'
                    r'<span class="name">(.*?)</span><span class="lv">(.*?)</span></li>', items, re.S):
                seasons = re.search(r'data-seasons="([^"]*)"', attrs)
                season = ', '.join(SEASONS[int(x)] for x in re.findall(r'\d', seasons.group(1))
                                   if int(x) < 4) if seasons else ''
                detail = ' '.join(x for x in (method, _text(odds)) if x) + f', {_text(lv)}' + (f', {season}' if season else '')
                add(which(_text(name), img), {'place': place, 'detail': detail, 'phase': PHASES.get(phase, ''),
                                              'kind': 'wild'})

    # legendaries and secrets: one Pokémon, one place, sometimes a condition
    for sid, nexts in (('legendaries', ['warp-ride', 'secrets', 'dex']), ('secrets', ['dex'])):
        sec = _section(page, sid, nexts)
        for art in re.findall(r'<article class="secret[^"]*">(.*?)</article>', sec, re.S):
            h2 = re.search(r'<h2>(.*?)</h2>', art, re.S)
            if not h2:
                continue
            img = re.search(r'class="licon"><img[^>]+src="([^"]+)"', art)
            name = _text(re.sub(r'<span class="llv">.*?</span>', '', h2.group(1)))
            lv = re.search(r'<span class="llv">(.*?)</span>', art, re.S)
            needs = re.search(r'<p class="lneeds">(.*?)</p>', art, re.S)
            facts = dict((_text(a), _text(b)) for a, b in re.findall(r'<dt>(.*?)</dt><dd>(.*?)</dd>', art, re.S))
            bits = [('Shiny' if name.startswith('Shiny ') else ''), _text(lv.group(1)) if lv else '',
                    f'needs {_text(needs.group(1))}' if needs else '']
            add(which(name, img.group(1) if img else None),
                {'place': facts.get('Where', ''), 'detail': ', '.join(b for b in bits if b),
                 'note': facts.get('Trigger', ''), 'kind': 'special'})

    # the Warp Ride's wormholes
    warp = _section(page, 'warp-ride', ['secrets', 'dex'])
    for grade in re.findall(r'<section class="keyitems wrgrade">(.*?)</section>', warp, re.S):
        title = _text((re.search(r'<h2>(.*?)</h2>', grade, re.S) or [None, ''])[1])
        sub = _text((re.search(r'<p>(.*?)</p>', grade, re.S) or [None, ''])[1])
        for img, name in re.findall(r'<li><span class="icon"><img[^>]+src="([^"]+)"[^>]*></span><span>(.*?)</span></li>',
                                    grade, re.S):
            add(which(_text(name), img), {'place': f'Warp Ride, {title.lower()}', 'detail': sub, 'kind': 'warp'})

    return {'version': VERSION, 'source': DOCS, 'types': D['types'], 'mons': mons,
            'edges': D.get('edges') or [], 'where': where}


def _fetch():
    req = urllib.request.Request(DOCS, headers={'User-Agent': 'TamaPoke-Link'})
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read().decode('utf-8', 'replace')


def load(cache_dir, refresh=False):
    """The Pokédex: from the cache, read from the docs again when it's a week old (or
    missing). None if it has never been read and the docs can't be reached."""
    path = os.path.join(cache_dir, 'dex.json')
    data = None
    if os.path.exists(path):
        with open(path, encoding='utf-8') as f:
            data = json.load(f)
        if data.get('version') != VERSION:
            data = None
    if data is None or refresh or time.time() - data.get('fetched', 0) > REFRESH:
        try:
            fresh = parse(_fetch())
            fresh['fetched'] = time.time()
            os.makedirs(cache_dir, exist_ok=True)
            tmp = path + '.tmp'
            with open(tmp, 'w', encoding='utf-8') as f:
                json.dump(fresh, f, ensure_ascii=False)
            os.replace(tmp, path)
            data = fresh
        except (OSError, ValueError) as e:
            if data is None:
                raise OSError(f'could not read the Boundless Black 2 docs: {e}')
            data['fetched'] = time.time() - REFRESH + 3600   # try again in an hour
    data['byk'] = {m['k']: m for m in data['mons']}
    return data


def family(data, k):
    """The evolution links that join k to its relatives (Megas included), in the docs' order."""
    seen, todo = {k}, [k]
    while todo:
        x = todo.pop()
        for a, b, _ in data['edges']:
            for p, q in ((a, b), (b, a)):
                if p == x and q not in seen:
                    seen.add(q)
                    todo.append(q)
    return [e for e in data['edges'] if e[0] in seen or e[1] in seen]
