#!/bin/bash
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2026 Abdon Morales
# Inside the illumos VM: build a few packages with SunPort, publish them to
# an IPS repository, export it as plain files, then install from those files
# on a system that no longer has the build tools.
#   ips/ci-test.sh PACKAGE...
top=$(cd "$(dirname "$0")/.." && pwd)
cd "$top" || exit 1
R=results; W=/var/tmp/ips; mkdir -p $R $W
say() { echo; echo "##### $(date +%T) $*"; }
die() { echo "FAILED: $*"; exit 1; }

say build
(cd sunport && SUNPORT_CACHE=1 SUNPORT_RECIPES=../voltos/packages SUNPORT_OURS=../recipes bash run-ci.sh "$@" > "$top/$R/sunport.log" 2>&1)
sed -n '/^order:/,/^| Package/p' $R/sunport.log
export PATH=/opt/local/bin:/opt/local/sbin:/usr/bin:/usr/sbin:/sbin
pkgin -y install modular-xorg-server dejavu-ttf gnome-icon-theme fontconfig >/dev/null 2>&1

say publish
PY=$(ls /usr/bin/python3.[0-9]* | head -1); echo "$PY"
extra="modular-xorg-server dejavu-ttf gnome-icon-theme fontconfig"
builds=sunport/cache
"$PY" ips/proto2ips.py --repo $W/repo --work $W/w1 --extra $extra -- $builds "$@" || die publish
cp $W/w1/unresolved.txt $R/; mkdir -p $R/manifests; cp $W/w1/manifests/desktop*.res $R/manifests/
pkgrepo verify -s $W/repo --disable dependency ||   # the base system is elsewhere
    die "repository check"

say "second version: the same build with a higher package release"
mkdir -p $W/builds2; cp $builds/*.tgz $builds/*.json $W/builds2/
"$PY" - $W/builds2 "$1" <<'P' || die bump
import glob, json, sys
f, = glob.glob(f'{sys.argv[1]}/{sys.argv[2]}-' + '?' * 16 + '.json')
d = json.load(open(f)); d.setdefault('meta', {})['pkgrel'] = '2'; json.dump(d, open(f, 'w'))
P
cp -r $W/repo $W/repo2
"$PY" ips/proto2ips.py --repo $W/repo2 --work $W/w2 --extra $extra -- $W/builds2 "$1" | head -4

say export
rm -rf $W/www; "$PY" ips/static_site.py $W/repo $W/www || die export
pack() { (cd $1 && tar cf - .) | gzip > "$top/$R/$2.tar.gz"; }
pack $W/www site1

say "what the repository server in IPS shows"
ls /usr/lib/pkg.depotd && { /usr/lib/pkg.depotd -d $W/repo -p 8001 --readonly >$R/depotd.log 2>&1 & sleep 15
  for p in en/index.shtml en/catalog.shtml versions/0 publisher/0; do curl -s -o "$R/depotd-$(basename $p).txt" -w "$p %{http_code} %{size_download}\n" http://127.0.0.1:8001/$p; done; kill $!; }

say "clean system"
export PATH=/usr/bin:/usr/sbin:/sbin; hash -r
mv /opt/local /opt/local.build && mv /opt/opensun /opt/opensun.build || die "clean up"
(cd $W/www && exec "$PY" -m http.server 8000 >"$top/$R/http.log" 2>&1) & sleep 3
pkg set-publisher -O http://127.0.0.1:8000/ opensun-os || die set-publisher
pkg list -af 'pkg://opensun-os/desktop/*'
say install
pkg install -v "desktop/$1" 2>&1 | tail -40; [ "${PIPESTATUS[0]}" = 0 ] || die install
pkg verify -v "desktop/$1" 'pkgsrc/*' | tail -5
pkg contents -H -t depend -o type,fmri "desktop/$1"
say run
pkg install pkgsrc/modular-xorg-server pkgsrc/dejavu-ttf pkgsrc/gnome-icon-theme 2>&1 | tail -4
bash ips/run-shot.sh $R/installed.xwd gcalctool; ran=$?

say update
"$PY" ips/static_site.py $W/repo2 $W/www2 && rm -rf $W/old && mkdir $W/old && mv $W/www/* $W/old/ && cp -r $W/www2/* $W/www/ || die "second export"
pkg update -nv "desktop/$1" 2>&1 | tail -12
pkg update "desktop/$1" 2>&1 | tail -5; [ "${PIPESTATUS[0]}" = 0 ] || die update
pkg list -v "desktop/$1" | tee /dev/stderr | grep -q -- '-2:' || die "still the old version"

say "requests the client made"
sed -E 's/.*"(GET|POST|HEAD) ([^ ]*) .*" ([0-9]+).*/\1 \2 \3/; s#/(file/1)/[0-9a-f]+#/\1/HASH#; s#/manifest/0/.* #/manifest/0/NAME #' $R/http.log | sort | uniq -c | sort -rn | head -20
pack $W/www site2
[ $ran = 0 ] && echo "PROGRAM RUNS"
echo; echo "INSTALL AND UPDATE PASSED"
