"""link/server.py on a test data folder, with a fixed clock, date, UUIDs and
random seed, so its answers can be compared with the Rust core's byte for byte.

  python3 esp32/tests/py_server.py PORT DATA_DIR SEED TIME YYYY-MM-DD
"""
import datetime
import json
import os
import random
import sys
import time
import types
import uuid
from http.server import ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
port, data, seed, now, date = int(sys.argv[1]), sys.argv[2], int(sys.argv[3]), float(sys.argv[4]), sys.argv[5]
os.environ['TAMAPOKE_LINK_DATA'] = data
sys.path.insert(0, os.path.join(REPO, 'link'))
sys.path.insert(0, HERE)
import server  # noqa: E402
import fixtures  # noqa: E402

server.find_save = lambda: None            # never a real card or ROM
server.find_rom = lambda save_path=None: None
time.time = lambda: now
_n = [0]


def _uuid4():
    _n[0] += 1
    return uuid.UUID(int=(_n[0] << 96) | _n[0])


uuid.uuid4 = _uuid4
random.seed(seed)
y, m, d = map(int, date.split('-'))


class _Date(datetime.date):
    @classmethod
    def today(cls):
        return datetime.date(y, m, d)


server.datetime = types.SimpleNamespace(date=_Date)
server.DS_MAX_SESSIONS = 2                 # as on the device
dex = json.load(open(os.path.join(HERE, 'fixtures', 'dex.json'), encoding='utf-8'))
dex['byk'] = {x['k']: x for x in dex['mons']}
server.dex_data = lambda: dex
portraits, sprites = fixtures.art()
server.ds_portrait = lambda n, shiny: portraits.get(f'{n:04d}{"s" if shiny else ""}', b'')
server.ds_sprite = lambda n, shiny: sprites.get(f'{n:04d}{"s" if shiny else ""}', b'')
srv = ThreadingHTTPServer(('127.0.0.1', port), server.Handler)
print('ready', flush=True)
srv.serve_forever()
