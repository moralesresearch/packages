#!/usr/bin/env python3
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2026 Abdon Morales
"""Publish built packages to an IPS repository. Runs on illumos.

  proto2ips.py --repo DIR --work DIR BUILDS_DIR [NAME...]

BUILDS_DIR is what SunPort hands over: index.json, NAME-KEY.tgz (the installed
files, rooted at /) and NAME-KEY.json. Libraries that still come from pkgsrc's binaries in
/opt/local are published too, as pkgsrc/NAME, so that an install is complete.
"""
import argparse, hashlib, json, os, re, shutil, subprocess, sys
from urllib.parse import unquote
from concurrent.futures import ThreadPoolExecutor

PUB = 'opensun-os'
LOCAL = '/opt/local/'
REPACK = '2'                                       # raise it to publish pkgsrc's packages again, changed by this program
# What a library's users don't need: manuals, files for compiling and linking, Python's own tests, rare
# terminals. Two thirds of all files, and each file is a request to the server when a package is installed.
UNUSED = re.compile(r'''.*\.a$ | (?!.*(licen|copying|copyright|authors|notice|pyconfig\.h$|perlgpl|perlartistic|perldiag))(
    (share/)?(info|doc|gtk-doc)/ | share/(gir-1\.0|vala|aclocal|cmake[^/]*)/ | include/ | (lib|share)/(pkgconfig|cmake)/ |
    lib/python[\d.]+/(.*/)?(tests?|idle_test|idlelib|turtledemo)/ | bin/idle | .*\.opt-[12]\.pyc$ | lib/perl5/.*\.pod$ |
    share/(lib/)?terminfo/.*/(?!(xterm|vt[1-5]|linux|screen|tmux|rxvt|ansi|dumb|sun|gnome|vte|konsole|putty|alacritty|kitty|foot|st-|nsterm|
        dtterm|cygwin|iterm|eterm|cons25)[^/]*$)) | (share/|lib/perl5/)?man/(?!.*(perlgpl|perlartistic|copyright|licen[cs]e))''', re.X | re.I)
HERE = os.path.dirname(os.path.abspath(__file__))
SYSTEM_DIRS = {'opt', 'etc', 'usr', 'var', 'lib', 'opt/local'}   # and all that the base system has, see main()
CACHE = 'desktop/desktop-cache'                    # our service that rebuilds icon, font and schema lists
CACHED = re.compile(r'opt/(opensun|local)/(share/(glib-2\.0/schemas|mime/packages|applications|icons|fonts|gconf/schemas|gnome-panel2|voltos-gnome2)|lib/(gio/modules|gdk-pixbuf-2\.0|gtk-2\.0))/')

# Wait for a person's review whatever SunPort says: they run as root or act for it.
REVIEW = {'dbus-daemon': 'setuid helper', 'polkit': 'setuid helpers', 'cups-pk-helper': 'changes printers as root'}


def run(*cmd, ok=(0,), **kw):
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, errors='replace', **kw)
    if r.returncode not in ok:
        sys.exit(f"{' '.join(cmd)[:300]}\nfailed ({r.returncode}):\n{r.stdout[-3000:]}\n{r.stderr[-3000:]}")
    return r.stdout


def ips_version(v):
    """IPS versions are dotted numbers without leading zeros: 3.2.6.11.g07808097 -> 3.2.6.11. The original is kept in pkg.human-version."""
    v = re.sub(r'\.g[0-9a-f]{7,}$', '', v)       # a git hash says nothing about order
    if re.search(r'(?i)\d[._~-]?((alpha|beta|rc|pre|dev)[._-]?|[ab](?=\d))\d*(\.\d+)*$', v):
        sys.exit(f'{v}: a test version would count as newer than the final one')
    v = re.sub(r'(?<=\d)([a-z])$', lambda m: '.%d' % (ord(m.group(1)) - 96), v)   # 1.1.1w
    nums = [str(int(n)) for n in re.findall(r'\d+', v)]
    return '.'.join(nums) or '0'


def esc(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'


def stem(name):
    """Our package names, by section."""
    return {'pico': 'editor/', 'bash-completion': 'shell/'}.get(name, 'desktop/') + name


def published(repo):
    """The newest version of each package in the repository: {name: (order, version, release, build)}"""
    have = {}
    for d, _, files in os.walk(f'{repo}/publisher/{PUB}/pkg'):
        for f in files:
            name, (version, _, release) = unquote(os.path.basename(d)), unquote(f).split(':')[0].partition('-')
            order = [int(n) for n in re.findall(r'\d+', version.split(',')[0])], [int(n) for n in re.findall(r'\d+', release)], unquote(f)
            if name not in have or order > have[name][0]:
                key = re.search(r'name=org.opensun-os.build value="?([0-9a-f]+)', open(os.path.join(d, f)).read())
                have[name] = order, version, release, key and key.group(1)
    return have


class Package:
    new, may_setuid = True, False

    def __init__(self, name, version, release, key, tree, work, needs, attrs):
        """KEY names the build: another build of the same version gets a higher release."""
        self.name, self.version, self.release, self.tree, self.needs, self.attrs = name, version, str(release), tree, needs, attrs
        self.base = os.path.join(work, 'manifests', name.replace('/', '%2F'))
        self.ours = not name.startswith('pkgsrc/')
        acts = f"{HERE}/actions/{name.split('/')[-1]}.p5m"
        self.acts = acts if self.ours and os.path.exists(acts) else None
        self.key = hashlib.sha256((('1' if self.ours else REPACK) + key + (open(acts).read() if self.acts else '')).encode()).hexdigest()[:16]
        self.attrs.append(('org.opensun-os.build', self.key))

    def number(self, have):
        """Choose the release, and write it to the manifests."""
        before = f'{self.name}@{self.version}-{self.release}', self.attrs[-1][1]
        order, version, release, key = have.get(self.name, (None, None, None, None))
        if version == self.version and (release == self.release or release.startswith(self.release + '.')):
            if key == self.key:
                self.new = False
                self.release = release
            else:
                self.release += '.%d' % (int(release[len(self.release) + 1:] or 0) + 1)
        elif order and order[:2] > tuple([int(n) for n in re.findall(r'\d+', v)] for v in (self.version.split(',')[0], self.release)):
            print(f'{self.name}: {self.version}-{self.release} is older than the published {version}-{release}, which stays')
            self.new, self.version, self.release = False, version, release
        self.fmri = f'{self.name}@{self.version}-{self.release}'
        for end in ('.p5m', '.dep'):
            s = open(self.base + end).read()
            with open(self.base + end, 'w') as f:
                f.write(s.replace(f'pkg://{PUB}/{before[0]}', f'pkg://{PUB}/{self.fmri}', 1).replace(before[1], self.key))

    def manifest(self):
        extra, change = self.extra_actions()
        seen = set()
        lines = [f'set name=pkg.fmri value=pkg://{PUB}/{self.name}@{self.version}-{self.release}']
        # Releases of pkg write other letters in different ways into the catalog, and
        # then refuse each other's as damaged.
        for k, v in self.attrs:
            if v and not str(v).isascii():
                sys.exit(f'{self.name}: {k} is not plain ASCII: {v}')
        lines += [f'set name={k} value={esc(str(v))}' for k, v in self.attrs if v]
        for line in run('pkgsend', 'generate', self.tree).splitlines():
            # /opt, /etc and the like belong to the system: name only our own directories.
            m = re.match(r'dir .*\bpath=(\S+)', line)
            if m and m.group(1) in SYSTEM_DIRS:
                continue
            line = re.sub(r'\bowner=\S+', 'owner=root', line)
            line = re.sub(r'\bgroup=\S+', 'group=' + ('sys' if m else 'bin'), line)
            if re.search(r'\bpath=(opt/local/)?etc/', line) and line.startswith('file'):
                line += ' preserve=renamenew'     # keep what the administrator changed
            if re.search(r'\bpath=lib/svc/manifest/', line):
                line += ' restart_fmri=svc:/system/manifest-import:default'   # registers the service
            path = re.search(r'\bpath=(\S+)', line).group(1)
            seen.add(path)
            if line.startswith('file') and CACHED.match(path):
                line += ' restart_fmri=svc:/application/opensun/desktop-cache:default'
                self.needs.append(CACHE)
            if m and path in extra:
                continue                           # ours below says who owns it
            for k, v in change.get(path, {}).items():
                k = {'to': 'path'}.get(k, k)       # to= installs it under another name
                line = re.sub(rf'\b{k}=\S+', f'{k}={v}', line)
            mode = re.search(r'\bmode=(\d+)', line)
            if line.startswith('file') and mode and int(mode.group(1), 8) & 0o6000:
                if self.ours and not self.may_setuid:
                    sys.exit(f'{path} in {self.name} runs with extra rights: it needs a review')
                if not self.ours:                  # nobody has looked at pkgsrc's: take the right away
                    line = line.replace(mode.group(0), 'mode=0%03o' % (int(mode.group(1), 8) & 0o777))
                    print(f'{self.name}: {path} is no longer setuid or setgid')
            lines.append(line)
        missing = set(change) - seen
        if missing:
            sys.exit(f"{self.name}: ips/actions names files that are not there: {' '.join(sorted(missing))}")
        lines += extra.values()
        with open(self.base + '.p5m', 'w') as f:
            f.write('\n'.join(lines) + '\n')
        dep = run('pkgdepend', 'generate', '-md', self.tree, self.base + '.p5m', ok=(0, 1))
        with open(self.base + '.dep', 'w') as f:
            f.write(dep)

    def extra_actions(self):
        """Users, folders and file modes a build cannot carry, from ips/actions/NAME.p5m."""
        extra, change = {}, {}
        for line in open(self.acts) if self.acts else ():
            line = line.strip()
            if not line or line[0] == '#':
                continue
            path = re.search(r'\bpath=(\S+)', line)
            if line.startswith('set-attributes '):
                change[path.group(1)] = dict(w.split('=', 1) for w in line.split()[1:] if not w.startswith('path='))
            else:
                extra[path.group(1) if path else line] = line
        return extra, change

    def add_needs(self, known):
        """pkgdepend sees libraries and scripts. Add what is only named in the recipe."""
        res = self.base + '.dep.res'
        have = set(re.findall(r'^depend .*?fmri=(?:pkg:/+)?(?:%s/)?([^@\s]+)' % PUB, open(res).read(), re.M))
        with open(res, 'a') as f:
            for n in sorted(set(self.needs) - have - {self.name}):
                if n not in known:
                    sys.exit(f'{self.name} needs {n}, which is not in the repository')
                f.write(f'depend fmri=pkg:/{n}@{known[n]} type=require\n')


def same_folders(every):
    """pkg refuses two packages that disagree about a folder: use the stricter mode."""
    rule, modes = re.compile(r'^dir .*?mode=(\d+).*?path=(\S+)', re.M), {}
    for p in every:
        for mode, path in rule.findall(open(p.base + '.p5m').read()):
            modes.setdefault(path, set()).add(mode)
    differ = {k: min(v) for k, v in modes.items() if len(v) > 1}
    if differ:
        print('folders with more than one mode:', differ)
    for p in every if differ else ():
        got = sorted(f'{path} {differ[path]}' for _, path in rule.findall(open(p.base + '.p5m').read()) if path in differ)
        if got:                                    # part of what this build is
            p.key = hashlib.sha256(' '.join([p.key] + got).encode()).hexdigest()[:16]
        for end in ('.p5m', '.dep'):
            lines = open(p.base + end).read().splitlines(1)
            with open(p.base + end, 'w') as f:
                for line in lines:
                    m = re.search(r'\bpath=(\S+)', line) if line.startswith('dir ') else None
                    f.write(re.sub(r'\bmode=\d+', 'mode=' + differ[m.group(1)], line) if m and m.group(1) in differ else line)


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
    """Every pkgsrc package needed, with the ones each needs itself."""
    needs, todo = {}, list(start)
    while todo:
        p = todo.pop()
        if p in needs:
            continue
        needs[p] = [g for pat in run('pkg_info', '-qn', p).split() for g in installed(pat)]
        todo += needs[p]
    return needs


def installed(pattern):
    return subprocess.run(['pkg_info', '-e', pattern], stdout=subprocess.PIPE, text=True).stdout.split()


def base_name(full):
    return re.match(r'(.+)-(\d[^-]*)$', full).groups()


def choose(a):
    """The builds to publish, in build order, as (name, information, files)."""
    index = json.load(open(a.builds + '/index.json'))
    todo, out, held = a.names or [p['name'] for p in index], [], {}
    for p in index:
        info = json.load(open(f"{a.builds}/{p['info']}"))
        info['review'] = info.get('review') or REVIEW.get(p['name'])
        waits = [d for d in info['runtime']['ours'] if d in held]
        if info.get('review') and not a.unreviewed and p['name'] not in a.reviewed:
            held[p['name']] = info['review']
        elif waits:
            held[p['name']] = 'needs ' + ' '.join(waits)
        elif p['name'] in todo:
            out.append((p, info))
    for n, why in held.items():
        print(f'held back for review: {n} ({why})')
    missing = set(todo) - {p['name'] for p in index}
    if missing or not out:
        sys.exit(f"not in the builds: {' '.join(missing) or 'anything to publish'}")
    return out, held


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--repo', required=True); ap.add_argument('--work', required=True)
    ap.add_argument('--extra', nargs='*', default=[], help='pkgsrc packages to add')
    ap.add_argument('--reviewed', nargs='*', default=[], help='packages a person has looked at')
    ap.add_argument('--unreviewed', action='store_true', help='for tests: publish packages that wait for review too')
    ap.add_argument('builds'); ap.add_argument('names', nargs='*', help='default: all in index.json')
    a = ap.parse_args()
    shutil.rmtree(a.work, ignore_errors=True)
    os.makedirs(a.work + '/manifests')
    if not os.path.exists(a.repo + '/pkg5.repository'):
        run('pkgrepo', 'create', a.repo)
        run('pkgrepo', '-s', a.repo, 'set', f'publisher/prefix={PUB}')
    release = run('uname', '-r').strip()          # 5.11

    ours, pkgs, start, drift = [], [], set(), []
    builds, held = choose(a)
    have = published(a.repo)
    for n in held:
        if stem(n) in have:                        # published before it needed a review
            run('pkgrepo', '-s', a.repo, 'remove', stem(n))
            del have[stem(n)]
    for p, info in builds:
        name, meta = p['name'], info['meta']
        tree = f'{a.work}/tree/{name}'
        os.makedirs(tree)
        run('gtar', 'xzf', os.path.abspath(f"{a.builds}/{p['files']}"), '-C', tree)
        if not any(files for _, _, files in os.walk(tree)):
            sys.exit(f'{name}: the build installed no files')
        lic = meta.get('license')
        needs = [stem(d) for d in info['runtime']['ours']]
        for d in info['runtime']['pkgsrc']:
            got = installed(d['name'])
            if not got:
                sys.exit(f"{name} needs {d['name']} from pkgsrc, which is not installed here")
            start |= set(got)
            needs += ['pkgsrc/' + base_name(g)[0] for g in got]
            if got and base_name(got[0])[1] != d['version']:
                drift.append(f"{d['name']} {d['version']} -> {base_name(got[0])[1]}")
        start |= {pkgsrc_of(f) for f in elf_needs(tree)}
        q = Package(stem(name), f"{ips_version(info['version'])},{release}", meta['pkgrel'], p['key'], tree, a.work, needs, [
            ('pkg.summary', meta.get('pkgdesc') or name), ('pkg.human-version', info['version']),
            ('info.upstream-url', meta.get('url')), ('variant.arch', 'i386'),
            ('org.opensun-os.license', ' '.join(lic) if isinstance(lic, list) else lic), ('org.opensun-os.review', info.get('review'))])
        q.may_setuid = info.get('review')          # a person has looked, or this is a test
        ours.append(q)
    if drift:
        print('pkgsrc has changed since the build:', ', '.join(sorted(set(drift))))
    start |= {i for e in a.extra for i in installed(e)}
    conf, needs = 0, pkgsrc_closure(start - {None, ''})
    for full in sorted(needs):
        name, ver = base_name(full)
        tree = f'{a.work}/tree/pkgsrc-{name}'
        os.makedirs(tree)
        files = [f[1:] for f in run('pkg_info', '-qL', full).splitlines() if f.startswith('/') and os.path.lexists(f)]
        files = [f for f in files if not UNUSED.match(f[len(LOCAL) - 1:] if f.startswith(LOCAL[1:]) else f)]
        extra = [f for f in made_by_scripts(full) if f not in files and not UNUSED.match(f[len(LOCAL) - 1:])]
        conf += len(extra); files += extra
        if files:                                  # none in a meta package
            with open(a.work + '/list', 'w') as f:
                f.write('\n'.join(files) + '\n')
            run('bash', '-c', f'set -o pipefail; gtar cf - -C / --no-recursion -T {a.work}/list | gtar xf - -C {tree}')
        comment = [l for l in run('pkg_info', '-qc', full).splitlines() if l.strip()]
        about = run('pkg_info', '-qB', full)
        lic = re.search(r'^LICENSE=[ \t]*(.*)', about, re.M)
        ver, _, nb = ver.partition('nb')           # pkgsrc's own release number
        pkgs.append(Package('pkgsrc/' + name, f'{ips_version(ver)},{release}', nb or 0, about, tree, a.work, ['pkgsrc/' + base_name(n)[0] for n in needs[full]], [
            ('pkg.summary', (comment[0] if comment else name).encode('ascii', 'replace').decode()), ('pkg.human-version', ver + (nb and 'nb' + nb)), ('variant.arch', 'i386'),
            ('org.opensun-os.license', lic and lic.group(1)), ('org.opensun-os.origin', 'pkgsrc.smartos.org trunk')]))

    SYSTEM_DIRS.update(run('pkg', 'contents', '-H', '-t', 'dir', '-o', 'path').split())
    tree = f'{a.work}/tree/desktop-cache'
    shutil.copytree(HERE + '/desktop-cache', tree)
    key = ''.join(open(os.path.join(d, f)).read() for d, _, fs in sorted(os.walk(tree)) for f in sorted(fs))
    cache = Package(CACHE, f'1.0,{release}', 1, key, tree, a.work, [], [
        ('pkg.summary', 'Keeps icon, font, file type and settings lists up to date'), ('variant.arch', 'i386'), ('org.opensun-os.license', 'CDDL-1.0')])
    ours.append(cache)
    every = ours + pkgs
    with ThreadPoolExecutor(os.cpu_count()) as ex:
        list(ex.map(Package.manifest, every))
    same_folders(every)
    for p in every:
        p.number(have)
    owner, clash = {}, []
    for p in every:
        for path in re.findall(r'^(?:file|link|hardlink) .*?\bpath=(\S+)', open(p.base + '.p5m').read(), re.M):
            if owner.setdefault(path, p.name) != p.name:
                clash.append(f'{path}: {owner[path]} and {p.name}')
    if clash:
        print(f'{len(clash)} files are in two packages:\n  ' + '\n  '.join(clash[:30]))
    # Finds the package that holds each library, among ours and the system's own.
    r = subprocess.run(['pkgdepend', 'resolve', '-m'] + [p.base + '.dep' for p in every], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    unresolved = r.stdout.strip()
    with open(a.work + '/unresolved.txt', 'w') as f:
        f.write(unresolved + '\n')
    known, new, summary = {n: v[1].split(',')[0] + (v[2] and '-' + v[2]) for n, v in have.items()}, 0, []
    known.update({p.name: p.fmri.split('@')[1].replace(f',{release}', '') for p in every})
    for p in every:
        if not p.new:
            continue
        new += 1
        res = p.base + '.dep.res'
        if not os.path.exists(res):
            sys.exit(f'{p.name}: dependencies were not resolved\n{unresolved[-4000:]}')
        p.add_needs(known)
        run('pkgsend', '-s', a.repo, 'publish', '--no-catalog', '-d', p.tree, res)
        summary.append((p.fmri, sum(1 for l in open(res) if l.startswith('depend')),
                        sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(p.tree) for f in fs if not os.path.islink(os.path.join(d, f)))))
    run('pkgrepo', '-s', a.repo, 'refresh')
    print(f'{len(ours)} of ours, {len(pkgs)} from pkgsrc ({conf} settings files and folders made by install scripts); {new} new')
    for s in summary:
        print('  %-60s %3d depends %10d bytes' % s)
    if unresolved:
        print('unresolved (first lines):\n' + '\n'.join(unresolved.splitlines()[:60]))


if __name__ == '__main__':
    main()
