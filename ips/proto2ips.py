#!/usr/bin/env python3
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2026 Abdon Morales
"""Publish built packages to an IPS repository. Runs on illumos.

  proto2ips.py --repo DIR --work DIR [--branch N] BUILDS_DIR NAME...

BUILDS_DIR holds NAME-KEY.tgz (installed tree, rooted at /) and NAME-KEY.json,
as SunPort writes them. Libraries that still come from pkgsrc's binaries in
/opt/local are published too, as pkgsrc/NAME, so that an install is complete.
"""
import argparse, glob, json, os, re, shutil, subprocess, sys

PUB = 'opensun-os'
LOCAL = '/opt/local/'


def run(*cmd, ok=(0,), **kw):
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, errors='replace', **kw)
    if r.returncode not in ok:
        sys.exit(f"{' '.join(cmd)[:300]}\nfailed ({r.returncode}):\n{r.stdout[-3000:]}\n{r.stderr[-3000:]}")
    return r.stdout


def ips_version(v):
    """IPS versions are dotted numbers without leading zeros: 2.32.2nb3 -> 2.32.2.3,
    3.2.6.11.g07808097 -> 3.2.6.11. The original is kept in pkg.human-version."""
    nb = re.search(r'nb(\d+)$', v)
    v = re.sub(r'nb\d+$', '', v)
    v = re.sub(r'\.g[0-9a-f]{7,}$', '', v)       # a git hash says nothing about order
    v = re.sub(r'(?<=\d)([a-z])$', lambda m: '.%d' % (ord(m.group(1)) - 96), v)   # 1.1.1w
    nums = [str(int(n)) for n in re.findall(r'\d+', v)]
    return '.'.join(nums + ([nb.group(1)] if nb else [])) or '0'


def esc(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'


class Package:
    key = None                                     # names the build; None for pkgsrc's

    def __init__(self, name, fmri, tree, work):
        self.name, self.fmri, self.tree = name, fmri, tree
        self.base = os.path.join(work, 'manifests', name.replace('/', '%2F'))

    def manifest(self, attrs):
        lines = [f'set name=pkg.fmri value=pkg://{PUB}/{self.fmri}']
        lines += [f'set name={k} value={esc(str(v))}' for k, v in attrs if v]
        for line in run('pkgsend', 'generate', self.tree).splitlines():
            # /opt, /etc and the like belong to the system: name only our own directories.
            m = re.match(r'dir .*\bpath=(\S+)', line)
            if m and m.group(1) in ('opt', 'etc', 'usr', 'var', 'lib', 'opt/local', 'etc/xdg', 'etc/dbus-1'):
                continue
            line = re.sub(r'\bowner=\S+', 'owner=root', line)
            line = re.sub(r'\bgroup=\S+', 'group=' + ('sys' if m else 'bin'), line)
            if re.search(r'\bpath=(opt/local/)?etc/', line) and line.startswith('file'):
                line += ' preserve=renamenew'     # keep what the administrator changed
            lines.append(line)
        with open(self.base + '.p5m', 'w') as f:
            f.write('\n'.join(lines) + '\n')
        dep = run('pkgdepend', 'generate', '-md', self.tree, self.base + '.p5m', ok=(0, 1))
        with open(self.base + '.dep', 'w') as f:
            f.write(dep)


def pkgsrc_of(path):
    r = subprocess.run(['pkg_info', '-Fe', path], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    return r.stdout.strip() if r.returncode == 0 else None


def elf_needs(tree):
    """Files in /opt/local that the programs and libraries of a tree load."""
    found = set()
    for root, _, files in os.walk(tree):
        for f in files:
            p = os.path.join(root, f)
            if os.path.islink(p) or open(p, 'rb').read(4) != b'\x7fELF':
                continue
            out = subprocess.run(['ldd', p], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True).stdout
            found |= {m for m in re.findall(r'=>\s+(\S+)', out) if m.startswith(LOCAL)}
    return found


def made_by_scripts(full):
    """Settings files and empty folders that a pkgsrc install script creates."""
    out = []
    for kind, path in re.findall(r'^# (FILE|DIR|PERMS): (\S+)', run('pkg_info', '-qi', full, ok=(0, 1)), re.M):
        path = path if path.startswith('/') else LOCAL + path
        if path.startswith(LOCAL) and os.path.lexists(path):
            out.append(path.rstrip('/').lstrip('/'))
    return list(dict.fromkeys(out))


def pkgsrc_closure(start):
    seen, todo = set(), list(start)
    while todo:
        p = todo.pop()
        if p in seen:
            continue
        seen.add(p)
        for pat in run('pkg_info', '-qn', p).split():
            got = subprocess.run(['pkg_info', '-e', pat], stdout=subprocess.PIPE, text=True).stdout.split()
            todo += got
    return seen


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--repo', required=True); ap.add_argument('--work', required=True)
    ap.add_argument('--branch', default='1'); ap.add_argument('--extra', nargs='*', default=[], help='pkgsrc packages to add')
    ap.add_argument('--reviewed', nargs='*', default=[], help='packages a person has looked at')
    ap.add_argument('builds'); ap.add_argument('names', nargs='+')
    a = ap.parse_args()
    shutil.rmtree(a.work, ignore_errors=True)
    os.makedirs(a.work + '/manifests')
    if not os.path.exists(a.repo + '/pkg5.repository'):
        run('pkgrepo', 'create', a.repo)
        run('pkgrepo', '-s', a.repo, 'set', f'publisher/prefix={PUB}')
    release = run('uname', '-r').strip()          # 5.11

    ours, pkgs, need, summary = [], [], set(), []
    for name in a.names:
        hits = [h for h in glob.glob(f'{a.builds}/{name}-*.json') if re.fullmatch(re.escape(name) + r'-[0-9a-f]{16}\.json', os.path.basename(h))]
        if len(hits) != 1:
            sys.exit(f'{name}: expected one build, found {len(hits)}')
        info = json.load(open(hits[0]))
        meta = info.get('meta', {})
        if info.get('review') and name not in a.reviewed:
            sys.exit(f"{name}: needs a person's review first ({info['review']})")
        tree = f'{a.work}/tree/{name}'
        os.makedirs(tree)
        run('gtar', 'xzf', os.path.abspath(hits[0][:-5] + '.tgz'), '-C', tree)
        if not any(files for _, _, files in os.walk(tree)):
            sys.exit(f'{name}: the build installed no files')
        v = ips_version(info['version'])
        fmri = f"desktop/{name}@{v},{release}-{meta.get('pkgrel', a.branch)}"
        p = Package('desktop/' + name, fmri, tree, a.work)
        p.key = os.path.basename(hits[0])[-21:-5]
        p.manifest([('org.opensun-os.build', p.key), ('pkg.summary', meta.get('pkgdesc') or name), ('pkg.human-version', info['version']),
                    ('info.upstream-url', meta.get('url')), ('variant.arch', 'i386'),
                    ('org.opensun-os.license', meta.get('license')), ('org.opensun-os.review', info.get('review'))])
        need |= elf_needs(tree)
        ours.append(p)
    # What a program opens by name (themes, icons, fonts) ldd cannot see; --extra names those.
    conf = 0
    start = {pkgsrc_of(f) for f in need} | {run('pkg_info', '-e', e).strip() for e in a.extra}
    for full in sorted(pkgsrc_closure(start - {None, ''})):
        name, ver = re.match(r'(.+)-(\d[^-]*)$', full).groups()
        tree = f'{a.work}/tree/pkgsrc-{name}'
        os.makedirs(tree)
        files = [f[1:] for f in run('pkg_info', '-qL', full).splitlines() if f.startswith('/') and os.path.lexists(f)]
        extra = [f for f in made_by_scripts(full) if f not in files]
        conf += len(extra); files += extra
        if not files:                              # a meta package
            continue
        with open(a.work + '/list', 'w') as f:
            f.write('\n'.join(files) + '\n')
        run('bash', '-c', f'set -o pipefail; gtar cf - -C / --no-recursion -T {a.work}/list | gtar xf - -C {tree}')
        comment = [l for l in run('pkg_info', '-qc', full).splitlines() if l.strip()]
        lic = re.search(r'^LICENSE=\s*(.*)', run('pkg_info', '-qB', full), re.M)
        p = Package('pkgsrc/' + name, f'pkgsrc/{name}@{ips_version(ver)},{release}-1', tree, a.work)
        p.manifest([('pkg.summary', comment[0] if comment else name), ('pkg.human-version', ver), ('variant.arch', 'i386'),
                    ('org.opensun-os.license', lic and lic.group(1)), ('org.opensun-os.origin', 'pkgsrc.smartos.org trunk')])
        pkgs.append(p)

    every = ours + pkgs
    # Finds the package that holds each library, among ours and the system's own.
    r = subprocess.run(['pkgdepend', 'resolve', '-m'] + [p.base + '.dep' for p in every], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    unresolved = r.stdout.strip()
    with open(a.work + '/unresolved.txt', 'w') as f:
        f.write(unresolved + '\n')
    have = {}
    for f in json.loads(run('pkgrepo', '-s', a.repo, 'list', '-F', 'json') or '[]'):
        have[f"{f['name']}@{f['version'].rsplit(':', 1)[0]}"] = f['pkg.fmri']
    new = 0
    for p in every:
        if p.fmri in have:                         # never two different builds of one version
            old = re.search(r'name=org.opensun-os.build value=(\S+)', run('pkgrepo', '-s', a.repo, 'contents', '-t', 'set', have[p.fmri]))
            if p.key and old and old.group(1) != p.key:
                sys.exit(f'{p.fmri} is published already from another build: raise its pkgrel')
            continue
        new += 1
        res = p.base + '.dep.res'
        if not os.path.exists(res):
            sys.exit(f'{p.name}: dependencies were not resolved\n{unresolved[-4000:]}')
        run('pkgsend', '-s', a.repo, 'publish', '--no-catalog', '-d', p.tree, res)
        summary.append((p.fmri, sum(1 for l in open(res) if l.startswith('depend')),
                        sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(p.tree) for f in fs if not os.path.islink(os.path.join(d, f)))))
    run('pkgrepo', '-s', a.repo, 'refresh')
    print(f'{len(ours)} of ours, {len(pkgs)} from pkgsrc ({conf} settings files and folders made by install scripts); {new} new')
    for s in summary:
        print('  %-60s %3d depends %10d bytes' % s)
    if unresolved:
        print('unresolved (first lines):\n' + '\n'.join(unresolved.splitlines()[:40]))


if __name__ == '__main__':
    main()
