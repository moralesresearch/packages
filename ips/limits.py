#!/usr/bin/env python3
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2026 Abdon Morales
"""How many small files does the site's host give one client before it says no?

  limits.py URL     asks for the files of our largest packages, as pkg does
"""
import json, re, sys, threading, time, urllib.parse, http.client

url = urllib.parse.urlsplit(sys.argv[1])


def get(conn, path):
    conn.request('GET', url.path + path, headers={'User-Agent': 'opensun-limits'})
    r = conn.getresponse()
    body = r.read()
    return r, body


def one(path):
    return get(http.client.HTTPSConnection(url.netloc, timeout=30), path)


def hashes(n):
    base = json.loads(one('catalog/1/catalog.base.C')[1])['opensun-os']
    out = []
    for name in ('pkgsrc/python314', 'pkgsrc/perl', 'pkgsrc/ncurses', 'pkgsrc/libxcb', 'pkgsrc/gnutls', 'desktop/gtk2', 'pkgsrc/openssl'):
        m = one('manifest/0/' + name + '@' + urllib.parse.quote(base[name][-1]['version'], safe=''))[1].decode()
        out += re.findall(r'^file (\S+)', m, re.M)
    return list(dict.fromkeys(out))[:n]


def burst(todo, threads, rate=None):
    """Ask for files until one is refused; rate is the most requests a second."""
    start, lock, done, hiccups, bad = time.time(), threading.Lock(), [0], [0], []

    def work():
        conn = http.client.HTTPSConnection(url.netloc, timeout=30)
        while not bad:
            with lock:
                if not todo:
                    return
                h, n = todo.pop(), done[0]
                done[0] += 1
            if rate:
                time.sleep(max(0, start + n / rate - time.time()))
            try:
                r, _ = get(conn, 'file/1/' + h)
            except (OSError, http.client.HTTPException) as e:
                print('  ', type(e).__name__, e)
                conn = http.client.HTTPSConnection(url.netloc, timeout=30)
                continue
            if r.status >= 500:                    # a hiccup, not a refusal
                hiccups[0] += 1
                with lock:
                    todo.append(h)
            elif r.status != 200:
                bad.append((r.status, dict(r.getheaders())))
    ts = [threading.Thread(target=work) for _ in range(threads)]
    [t.start() for t in ts]; [t.join() for t in ts]
    s = time.time() - start
    print(f'{threads} connections, {rate or "no"} limit a second: {done[0]} requests in {s:.0f} s ({done[0] / s:.0f}/s), {hiccups[0]} server errors,', 'then ' + str(bad[0][0]) if bad else 'all fine')
    if bad:
        print('  ', {k: v for k, v in bad[0][1].items() if re.search('retry|limit|server|via|served|date', k, re.I)})
        while one('file/1/' + probe)[0].status != 200:
            time.sleep(10)
        print(f'   works again after {time.time() - start - s:.0f} s')


files = hashes(14000)
probe = files.pop()
print(len(files), 'files')
burst(files, 20)
burst(files, 20)
burst(files, 8, 40)
