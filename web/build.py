#!/usr/bin/env python3
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2026 Abdon Morales
"""The package website: plain pages made from an exported repository.

  build.py SITE URL

SITE is the folder static_site.py wrote; the pages go beside its files, so one
address serves both people and `pkg`. URL is where it will be published.
"""
import html, json, os, re, shlex, shutil, sys
from urllib.parse import quote

HERE = os.path.dirname(os.path.abspath(__file__))
PUB = 'opensun-os'
SECTIONS = {'desktop': 'OpenSun desktop', 'pkgsrc': 'Libraries from pkgsrc', 'test': 'Tests'}
e = lambda s: html.escape(str(s), quote=True)


def size(n):
    for unit in ('bytes', 'KB', 'MB', 'GB'):
        if n < 1000 or unit == 'GB':
            return f'{n:.0f} {unit}' if unit == 'bytes' or n >= 100 else f'{n:.1f} {unit}'
        n /= 1000


def action(line):
    """One manifest line -> (type, {attribute: [values]})"""
    kind, *words = shlex.split(line)
    a = {}
    for w in words:
        k, eq, v = w.partition('=')
        a.setdefault(k if eq else 'hash', []).append(v if eq else w)
    return kind, a


def read(site):
    base = json.load(open(site + '/catalog/1/catalog.base.C'))[PUB]
    pkgs = {}
    for name, versions in base.items():
        full = [v['version'] for v in versions]
        full.sort(key=lambda v: ([[int(n) for n in p.split('.')] for p in re.split('[,-]', v.split(':')[0])], v.split(':')[1]))
        p = dict(name=name, versions=[re.sub(',[^-]*', '', v.split(':')[0]) for v in reversed(full)],
                 fmri=f'{name}@{full[-1]}', attrs={}, files=[], links=0, size=0, deps=[], users=[])
        for line in open(f'{site}/manifest/0/{name}@{full[-1]}'):
            if not line.strip():
                continue
            kind, a = action(line)
            if kind == 'set':
                p['attrs'][a['name'][0]] = a['value'][0]
            elif kind == 'file':
                p['files'].append(a['path'][0]); p['size'] += int(a.get('pkg.size', ['0'])[0])
            elif kind in ('link', 'hardlink'):
                p['links'] += 1
            elif kind == 'depend' and a['type'][0] in ('require', 'require-any'):
                p['deps'].append(sorted({re.sub(rf'^(pkg:/+)?({PUB}/)?', '', f).split('@')[0] for f in a['fmri']}))
        p['section'] = name.split('/')[0]
        pkgs[name] = p
    for p in pkgs.values():
        p['deps'] = sorted(d for d in p['deps'] if d != [p['name']])
        for d in p['deps']:
            for n in d:
                if n in pkgs:
                    pkgs[n]['users'].append(p['name'])
    return pkgs


def page(title, root, body, hero=''):
    return open(HERE + '/page.html').read().replace('{{title}}', e(title)).replace('{{root}}', root).replace('{{hero}}', hero).replace('{{body}}', body)


def short(name):
    return name.split('/', 1)[1] if '/' in name else name


def human(p):
    return p['attrs'].get('pkg.human-version') or p['versions'][0]


def link(name, pkgs, root):
    return f'<a href="{root}p/{quote(name)}/">{e(name)}</a>' if name in pkgs else f'{e(name)} <span class="soft">(system)</span>'


def package(p, pkgs):
    a, root = p['attrs'], '../' * (2 + p['name'].count('/'))
    facts = [('Version', e(human(p)) + (f' <span class="soft">(IPS {e(p["versions"][0])})</span>' if human(p) != p['versions'][0] else '')),
             ('Installed size', f"{size(p['size'])}, {len(p['files'])} files"),
             ('License', e(a.get('org.opensun-os.license', 'Not recorded yet')))]
    if a.get('info.upstream-url', '').startswith('https://'):
        facts.append(('Project page', f'<a href="{e(a["info.upstream-url"])}">{e(a["info.upstream-url"][8:].rstrip("/"))}</a>'))
    facts.append(('Built by', e(a.get('org.opensun-os.origin', 'OpenSun OS'))))
    if len(p['versions']) > 1:
        facts.append(('Older versions', ', '.join(map(e, p['versions'][1:]))))
    deps = ''.join('<li>' + ' or '.join(link(n, pkgs, root) for n in d) + '</li>' for d in p['deps'])
    users = ''.join(f'<li>{link(n, pkgs, root)}</li>' for n in sorted(set(p['users'])))
    return page(short(p['name']) + ' - OpenSun OS packages', root, f'''
<p class="crumbs"><a href="{root}">All packages</a> / {e(SECTIONS.get(p['section'], p['section']))}</p>
<h1>{e(short(p['name']))}</h1>
<p class="lead">{e(a.get('pkg.summary', ''))}</p>
<pre class="cmd"><code>pkg install {e(p['name'])}</code><button type="button" data-copy hidden>Copy</button></pre>
<dl>{''.join(f'<div><dt>{k}</dt><dd>{v}</dd></div>' for k, v in facts)}</dl>
<div class="cols">
<section><h2>Needs <span class="count">{len(p['deps'])}</span></h2><ul class="names">{deps or '<li class="soft">Nothing else</li>'}</ul></section>
<section><h2>Needed by <span class="count">{len(set(p['users']))}</span></h2><ul class="names">{users or '<li class="soft">No other package</li>'}</ul></section>
</div>
<details><summary>Files ({len(p['files'])})</summary><pre class="files">{e(chr(10).join('/' + f for f in sorted(p['files'])))}</pre></details>
<p class="soft fine"><a href="{root}manifest/0/{quote(p['fmri'], safe='@').replace('/', '%2F')}">Package manifest</a></p>''')


def index(pkgs, url):
    order = sorted(pkgs.values(), key=lambda p: (p['section'] == 'pkgsrc', short(p['name']).lower()))
    count = {}
    for p in order:
        count[p['section']] = count.get(p['section'], 0) + 1
    chips = '<button type="button" data-section="" aria-pressed="true">All <span>%d</span></button>' % len(order)
    chips += ''.join(f'<button type="button" data-section="{e(s)}" aria-pressed="false">{e(SECTIONS.get(s, s))} <span>{n}</span></button>' for s, n in count.items())
    rows = ''.join(f'''<tr data-section="{e(p['section'])}"><td><a href="p/{quote(p['name'])}/">{e(short(p['name']))}</a><span class="sum">{e(p['attrs'].get('pkg.summary', ''))}</span></td>
<td class="ver">{e(human(p))}</td><td class="num">{size(p['size'])}</td></tr>\n''' for p in order)
    hero = '''<h1>Packages</h1><p>Software for OpenSun OS 2.0, built for illumos on x86_64.</p>
<label class="search"><span class="vh">Search packages</span><input id="q" type="search" placeholder="Search by name or description" autocomplete="off" autofocus></label>'''
    return page('OpenSun OS packages', './', f'''
<p class="warn"><strong>In development.</strong> OpenSun OS 2.0 is not released. These packages are for testing, and can change or vanish.</p>
<div class="chips" role="group" aria-label="Show">{chips}</div>
<table><thead><tr><th>Package</th><th class="ver">Version</th><th class="num">Size</th></tr></thead><tbody id="rows">
{rows}</tbody></table>
<p id="none" class="soft" hidden>No package matches.</p>
<h2 id="use">Use this repository</h2>
<p>On a test machine or virtual machine with OmniOS r151060 or newer, as root:</p>
<pre class="cmd"><code>pkg set-publisher -g {e(url)} {PUB}
pkg install desktop/gcalctool2</code><button type="button" data-copy hidden>Copy</button></pre>
<p class="soft">If it stops with “Too Many Requests” or “Service Unavailable”, wait five minutes and run it again: it goes on where it stopped. The site is on GitHub Pages, which limits how much one computer may ask for at a time.</p>
<p class="soft">Use the search above to find packages: <code>pkg search -r</code> does not work with this repository.</p>''', hero)


def main(site, url):
    pkgs = read(site)
    shutil.copy(HERE + '/emblem.svg', site + '/emblem.svg')
    shutil.copy(HERE + '/site.css', site + '/site.css'); shutil.copy(HERE + '/site.js', site + '/site.js')
    open(site + '/index.html', 'w').write(index(pkgs, url))
    for p in pkgs.values():
        d = f"{site}/p/{p['name']}"
        os.makedirs(d, exist_ok=True)
        open(d + '/index.html', 'w').write(package(p, pkgs))
    print(len(pkgs), 'package pages')


if __name__ == '__main__':
    main(*sys.argv[1:3])
