#!/bin/bash
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2026 Abdon Morales
# Inside the illumos VM: publish the packages SunPort built (in ./builds) to a
# throwaway IPS repository, export it as plain files, then install from those
# files on a system that no longer has the build tools.
#   ips/ci-test.sh PACKAGE    the one that gets a second version
top=$(cd "$(dirname "$0")/.." && pwd)
cd "$top" || exit 1
R=results; W=/var/tmp/ips; mkdir -p $R $W
say() { echo; echo "##### $(date +%T) $*"; }
die() { echo "FAILED: $*"; exit 1; }

say "libraries from pkgsrc"
bash sunport/setup-vm.sh || die setup
export PATH=/opt/local/bin:/opt/local/sbin:/usr/bin:/usr/sbin:/sbin
PY=$(ls /usr/bin/python3.[0-9]* | head -1); builds=builds
extra="modular-xorg-server dejavu-ttf gnome-icon-theme fontconfig"
"$PY" - > $W/names <<'P'
import glob, json
print(*sorted({d['name'] for f in glob.glob('builds/*-*.json') for d in json.load(open(f))['runtime']['pkgsrc']}))
P
pkgin -y install gtar-base $extra $(cat $W/names) > $W/pkgin.log 2>&1 || { tail -20 $W/pkgin.log; die pkgin; }
tail -2 $W/pkgin.log

say publish
"$PY" ips/proto2ips.py --repo $W/repo --work $W/w1 --unreviewed --extra $extra -- $builds > $R/publish.log 2>&1; rc=$?
grep -v "^  pkgsrc/" $R/publish.log; [ $rc = 0 ] || die publish
cp $W/w1/unresolved.txt $R/; mkdir -p $R/manifests; cp $W/w1/manifests/desktop*.res $R/manifests/
pkgrepo verify -s $W/repo --disable dependency ||   # the base system is elsewhere
    die "repository check"

say "second version: the same build with a higher package release"
mkdir -p $W/builds2; cp $builds/$1-*.* $builds/index.json $W/builds2/
"$PY" - $W/builds2 "$1" <<'P' || die bump
import json, sys
f, = [f'{sys.argv[1]}/' + p['info'] for p in json.load(open(sys.argv[1] + '/index.json')) if p['name'] == sys.argv[2]]
d = json.load(open(f)); d['meta']['pkgrel'] = '2'; json.dump(d, open(f, 'w'))
P
cp -r $W/repo $W/repo2
"$PY" ips/proto2ips.py --repo $W/repo2 --work $W/w2 -- $W/builds2 "$1" | head -4

say "what may be published: nothing that waits for review"
"$PY" ips/proto2ips.py --repo $W/pub --work $W/w3 -- $builds | grep -v "^  pkgsrc/" | sed '/^unresolved/,$d'
[ "${PIPESTATUS[0]}" = 0 ] || die "publishable packages"
cp -r $W/pub $W/pub2
"$PY" ips/proto2ips.py --repo $W/pub2 --work $W/w4 -- $W/builds2 "$1" | head -4

say export
rm -rf $W/www; "$PY" ips/static_site.py $W/repo $W/www || die export
pack() { (cd $1 && tar cf - .) | gzip > "$top/$R/$2.tar.gz"; }
for n in '' 2; do "$PY" ips/static_site.py $W/pub$n $W/site$n || die export; done
pack $W/site site1; pack $W/site2 site2      # for GitHub Pages

say "what the repository server in IPS shows"
ls /usr/lib/pkg.depotd && { /usr/lib/pkg.depotd -d $W/repo -p 8001 --readonly >$R/depotd.log 2>&1 & sleep 15
  for p in en/index.shtml en/catalog.shtml versions/0 publisher/0; do curl -s -o "$R/depotd-$(basename $p).txt" -w "$p %{http_code} %{size_download}\n" http://127.0.0.1:8001/$p; done; kill $!; }

say "clean system"
export PATH=/usr/bin:/usr/sbin:/sbin; hash -r
mv /opt/local /opt/local.build || die "clean up"
(cd $W/www && exec "$PY" -m http.server 8000 >"$top/$R/http.log" 2>&1) & sleep 3
pkg set-publisher -O http://127.0.0.1:8000/ opensun-os || die set-publisher
pkg list -af 'pkg://opensun-os/desktop/*'
say install
pkg install -v "desktop/$1" 2>&1 | tail -40; [ "${PIPESTATUS[0]}" = 0 ] || die install
pkg verify -v "desktop/$1" 'pkgsrc/*' | tail -5
pkg contents -H -t depend -o type,fmri "desktop/$1"
cache() {   # wait until the service that rebuilds the icon and schema lists is done
    sleep 5                                  # pkg only asks for the restart
    for i in $(seq 60); do [ "$(svcs -Ho state,nstate desktop-cache | tr -d ' ')" = online- ] && break; sleep 5; done
    svcs desktop-cache; tail -30 "$(svcs -L desktop-cache)"
}
say run
pkg install pkgsrc/modular-xorg-server pkgsrc/dejavu-ttf pkgsrc/gnome-icon-theme 2>&1 | tail -4
cache
bash ips/run-shot.sh $R/installed.xwd gcalctool; ran=$?

say update
"$PY" ips/static_site.py $W/repo2 $W/www2 && rm -rf $W/old && mkdir $W/old && mv $W/www/* $W/old/ && cp -r $W/www2/* $W/www/ || die "second export"
pkg update -nv "desktop/$1" 2>&1 | tail -12
pkg update "desktop/$1" 2>&1 | tail -5; [ "${PIPESTATUS[0]}" = 0 ] || die update
pkg list -v "desktop/$1" | tee /dev/stderr | grep -q -- '-2:' || die "still the old version"

say "the whole desktop"
# OmniOS has its own message bus at the same paths; OpenSun OS will only have ours.
pkg install --reject system/library/dbus 'desktop/*' 'editor/*' 'shell/bash-completion' 2>&1 | grep -v '^Download: *[0-9]' | tail -40; [ "${PIPESTATUS[0]}" = 0 ] && echo "ALL INSTALLED"
pkg list 'desktop/*' | tail -60
cache
echo "libraries that programs do not find:"
find /opt/opensun -type f \( -perm -u+x -o -name '*.so*' \) -print | xargs -P 4 -n 25 bash -c '
    for f; do ldd "$f" 2>/dev/null | awk -v f="$f" "/not found/ {print \"  \" f \": \" \$1}"; done' _ | sort -u | head -60
bash ips/run-shot.sh $R/nautilus.xwd nautilus --no-desktop
say "requests the client made"
sed -E 's/.*"(GET|POST|HEAD) ([^ ]*) .*" ([0-9]+).*/\1 \2 \3/; s#/(file/1)/[0-9a-f]+#/\1/HASH#; s#/manifest/0/.* #/manifest/0/NAME #' $R/http.log | sort | uniq -c | sort -rn | head -20
[ $ran = 0 ] && echo "PROGRAM RUNS"
echo; echo "INSTALL AND UPDATE PASSED"
