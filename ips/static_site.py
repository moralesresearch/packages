#!/usr/bin/env python3
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2026 Abdon Morales
"""Turn an IPS repository into plain files that any web server can serve.

  static_site.py REPO OUT

`pkg` only sends GET requests to install and update, so a repository needs no
pkg.depotd if each address it asks for exists as a file:

  versions/0/                 the operations offered (no search, no publishing)
  publisher/0/, publisher/1/  who publishes here
  catalog/1/NAME              the list of packages
  manifest/0/NAME@VERSION     what one package installs
  file/1/HASH                 one compressed file

Addresses ending in / are written as index.html. `pkg search -r` needs a
server; the website has its own search instead.
"""
import json, os, shutil, sys
from urllib.parse import unquote


def link(src, dst):
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    try:
        os.link(src, dst)
    except OSError:
        shutil.copyfile(src, dst)


def text(path, s):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        f.write(s)


def export(repo, out):
    pubs = sorted(os.listdir(repo + '/publisher'))
    if len(pubs) != 1:
        sys.exit(f'expected one publisher, found {pubs}')
    pub, top = pubs[0], f'{repo}/publisher/{pubs[0]}'
    # Only publisher/0 is offered, so clients do not add the publisher's name to addresses.
    text(out + '/versions/0/index.html', 'pkg-server opensun-os-static\nversions 0\ncatalog 1\nmanifest 0\nfile 0 1\npublisher 0\nstatus 0\n')
    p5i = json.dumps({'packages': [], 'version': 1, 'publishers': [
        {'alias': None, 'name': pub, 'packages': [], 'repositories': []}]}, indent=2) + '\n'
    text(out + '/publisher/0/index.html', p5i)
    shutil.copytree(top + '/catalog', out + '/catalog/1', dirs_exist_ok=True)
    n = size = big = 0
    for d, _, files in os.walk(top + '/file'):
        for f in files:
            p = os.path.join(d, f)
            s = os.path.getsize(p)
            n, size, big = n + 1, size + s, max(big, s)
            link(p, f'{out}/file/1/{f}')
    m = 0
    for d, _, files in os.walk(top + '/pkg'):
        for f in files:
            # Pages decodes %2F to /, so nested names become nested folders.
            stem = unquote(os.path.basename(d))
            link(os.path.join(d, f), f'{out}/manifest/0/{stem}@{unquote(f)}')
            m += 1
    attrs = json.load(open(top + '/catalog/catalog.attrs'))
    text(out + '/status/0/index.html', json.dumps({'repository': {'publishers': {pub: {
        'last-catalog-update': attrs['last-modified'], 'package-count': attrs['package-count'], 'status': 'online'}},
        'requests': {}, 'version': 4}}, indent=2) + '\n')
    text(out + '/.nojekyll', '')
    print(f'{m} manifests, {n} files, {size / 1e6:.1f} MB, largest {big / 1e6:.1f} MB')


if __name__ == '__main__':
    export(*sys.argv[1:3])
