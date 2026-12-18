"""Build a test pack from the fixtures with tools/esp32_pack.py, the way the
real one is built: link/server.py's functions, a made-up dex and art.

  python3 esp32/tests/make_pack.py PY_DATA_DIR PACK_DIR
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
os.environ['TAMAPOKE_LINK_DATA'] = sys.argv[1]
sys.path.insert(0, os.path.join(REPO, 'tools'))
sys.path.insert(0, HERE)
import esp32_pack  # noqa: E402
import fixtures  # noqa: E402

s = esp32_pack.server()
FX = os.path.join(HERE, 'fixtures')
d = json.load(open(os.path.join(FX, 'dex.json'), encoding='utf-8'))
d['byk'] = {m['k']: m for m in d['mons']}
s.dex_data = lambda: d
portraits, sprites = fixtures.art()
portraits = {k: v for k, v in portraits.items()}
romdata = json.load(open(os.path.join(FX, 'romdata-test.json'), encoding='utf-8'))
esp32_pack.build(sys.argv[2], romdata, portraits, sprites, log=lambda *_: None)
