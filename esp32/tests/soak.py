#!/usr/bin/env python3
"""Hardening checks on the core's server (the host build, device settings):

  1. 50 cycles of: the DSi sends one Pokemon, the watch takes it and sends it
     back, the DSi puts it in a box. Every save the DSi would write must
     validate, and the state must not grow.
  2. A power cut between prepare and commit, both ways: the card was written
     (the change must end up committed) or it wasn't (dropped). After the
     restart the sessions are gone and the DSi gets 409 SESSION.

  python3 esp32/tests/soak.py
"""
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ESP32 = os.path.dirname(HERE)
sys.path.insert(0, HERE)
from replay import http, apply, first, FX, WT, DT  # noqa: E402

PORT = 8653
HOST = os.path.join(ESP32, 'target', 'release', 'tamapoke-link-host')


def start(data, pack, log):
    p = subprocess.Popen([HOST, 'serve', '--data', data, '--pack', pack, '--port', str(PORT), '--sessions', '2',
                          '--wording', 'device'], stdout=subprocess.DEVNULL, stderr=log)
    for _ in range(100):
        try:
            if http(PORT, 'POST', '/api/ds/hello', token=DT)[0] == 200:
                return p
        except OSError:
            time.sleep(0.05)
    raise SystemExit('the host server did not start')


def ds(route, q='', body=b''):
    st, _, b = http(PORT, 'POST', f'/api/ds/{route}' + (f'?{q}' if q else ''), body, DT)
    return st, b.decode('ascii')


def watch(route, obj):
    st, _, b = http(PORT, 'POST', f'/api/watch/{route}', json.dumps(obj).encode(), WT)
    assert st == 200, (route, st, b)
    return json.loads(b)


def main():
    tmp = tempfile.mkdtemp(prefix='tp-soak-')
    data, pack, py = (os.path.join(tmp, x) for x in ('data', 'pack', 'py'))
    for d in (data, py):
        os.makedirs(d)
    open(os.path.join(data, 'watch-token'), 'w').write(WT)
    open(os.path.join(data, 'ds-token'), 'w').write(DT)
    subprocess.run([sys.executable, os.path.join(HERE, 'make_pack.py'), py, pack], check=True)
    log = open(os.path.join(tmp, 'server.log'), 'w')
    srv = start(data, pack, log)
    save = open(os.path.join(FX, 'test.sav'), 'rb').read()
    try:
        # ---- 1. the cycles
        sizes = []
        for i in range(50):
            st, b = ds('open', 'name=soak.sav', save)
            assert st == 200, b
            sid = first((st, None, b.encode())).split('\t')[1]
            st, b = ds('prepare', f's={sid}&kind=send&where=box:0:0')
            assert st == 200, b
            op, save = apply(save, b.encode())
            assert ds('commit', f's={sid}&op={op}')[0] == 200
            got = watch('sync', {'team': [], 'have': []})['outbox']
            assert len(got) == 1, got
            watch('ack', {'ids': [got[0]['id']], 'team': []})
            watch('deposit', {'id': f'back-{i}', 'slot': 0, 'species': got[0]['species'], 'level': 10 + i % 40,
                              'shiny': False, 'raw': got[0]['raw']})
            st, b = ds('prepare', f's={sid}&kind=deposit&id=back-{i}&box=0')
            assert st == 200, b
            op, save = apply(save, b.encode())
            assert ds('commit', f's={sid}&op={op}')[0] == 200
            sizes.append(os.path.getsize(os.path.join(data, 'state.json')))
        rss = subprocess.run(['ps', '-o', 'rss=', '-p', str(srv.pid)], capture_output=True, text=True).stdout.strip()
        print(f'50 cycles: every save validated; state.json {sizes[0]}..{max(sizes)} bytes '
              f'(last {sizes[-1]}); server memory {int(rss) // 1024} MB')
        st = json.load(open(os.path.join(data, 'state.json')))
        # what remains is bounded as in link/server.py: the log keeps 40 lines, deposited 300 ids
        assert not st['outbox'] and not st['inbox'] and not st['dsPending'] and not st['recalls'], st
        assert len(st['log']) <= 40 and len(st['deposited']) <= 300

        # ---- 2. power cuts
        for written, slot in ((1, 2), (0, 3)):
            st, b = ds('open', 'name=cut.sav', save)
            sid = first((st, None, b.encode())).split('\t')[1]
            st, b = ds('prepare', f's={sid}&kind=send&where=box:0:{slot}')
            assert st == 200, b
            op, new = apply(save, b.encode())
            srv.send_signal(signal.SIGKILL)   # the power goes
            srv.wait()
            srv = start(data, pack, log)
            st, b = ds('commit', f's={sid}&op={op}')
            assert st == 409 and b.startswith('ERR\tSESSION'), (st, b)   # app.c matches the prefix
            outbox_before = len(watch('sync', {'team': [], 'have': []})['outbox'])
            # the DSi reconnects with its journal: the file it has, and whether it wrote it
            card = new if written else save
            st, b = ds('open', f'name=cut.sav&op={op}&written={written}', card)
            assert st == 200, b
            outbox = watch('sync', {'team': [], 'have': []})['outbox']
            if written:
                assert len(outbox) == outbox_before + 1 or outbox_before == len(outbox) and outbox, outbox
                save = new
                for o in outbox:
                    watch('ack', {'ids': [o['id']], 'team': []})
            else:
                assert len(outbox) == outbox_before, outbox
            print(f'power cut, card {"written" if written else "not written"}: 409 SESSION after the restart, '
                  f'then {"committed" if written else "dropped"} ({len(outbox)} in the outbox)')
        print(f'all good. Log in {tmp}/server.log')
    finally:
        srv.terminate()


if __name__ == '__main__':
    main()
