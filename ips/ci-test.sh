#!/bin/bash
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2026 Abdon Morales
# Inside the illumos VM: publish the packages SunPort built (in ./builds) to a
# throwaway IPS repository, export it as plain files, then install from those
# files on a system that no longer has the build tools.
#   ips/ci-test.sh PACKAGE PROGRAM    the one to install and start on its own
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

# A package that only shows that updates work: check_version REPO VERSION
check_version() {
    rm -rf $W/check; mkdir -p $W/check/opt/opensun/share; echo "$2" > $W/check/opt/opensun/share/repository-check
    pkgsend -s $1 publish -d $W/check <<P || die "test package"
set name=pkg.fmri value=pkg://opensun-os/test/repository-check@$2
set name=pkg.summary value="Shows that updates from this repository work"
set name=variant.arch value=i386
set name=org.opensun-os.license value=CDDL-1.0
file opt/opensun/share/repository-check path=opt/opensun/share/repository-check owner=root group=bin mode=0444
P
}
serve() { (cd $1 && exec "$PY" -m http.server $2 >"$top/$R/http-$2.log" 2>&1) & server=$!; sleep 3; }
n=$(cat run-number)

say "what may be published: nothing that waits for review"
# Starting from nothing by mistake would give clients old package numbers again.
if [ ! -e first-deployment ]; then           # add to what the site has now
    from=https://moralesresearch.github.io/packages/ server=
    if [ -e published/site2.tar.gz ]; then
        mkdir $W/now && gtar xzf published/site2.tar.gz -C $W/now || die "unpacking the published packages"
        serve $W/now 8001; from=http://127.0.0.1:8001/
    fi
    echo "published packages from $from"
    pkgrepo create $W/pub && pkgrepo -s $W/pub set publisher/prefix=opensun-os || die pub
    # GitHub Pages stops a client for five minutes after about 3000 files.
    for i in $(seq 40); do
        pkgrecv -s $from -d $W/pub -c $W/recv-cache -m latest '*' > $W/recv.log 2>&1 && break
        tail -3 $W/recv.log; [ $i = 40 ] || [ "$server" ] && die "getting the published packages"
        sleep 310
    done
    [ "$server" ] && kill $server; rm -rf $W/now $W/recv-cache published; pkgrepo -s $W/pub info
fi
"$PY" ips/proto2ips.py --repo $W/pub --work $W/w1 -- $builds > $R/publish.log 2>&1; rc=$?
grep -v "^  pkgsrc/" $R/publish.log; [ $rc = 0 ] || die "publishable packages"
check_version $W/pub $n.1
"$PY" ips/static_site.py $W/pub $W/site || die export

say "second version, on top of the first as a client of the site sees it"
serve $W/site 8001
pkgrepo create $W/pub2 && pkgrepo -s $W/pub2 set publisher/prefix=opensun-os || die pub2
pkgrecv -s http://127.0.0.1:8001/ -d $W/pub2 -m latest '*' > $W/recv2.log 2>&1 || { tail -20 $W/recv2.log; die "copying the site"; }
kill $server; pkgrepo -s $W/pub2 info
names() { pkgrepo -s $1 list -H | awk '{print $2}' | sort -u; }
[ -n "$(names $W/pub)" ] && [ "$(names $W/pub)" = "$(names $W/pub2)" ] || die "the copy is not complete"
check_version $W/pub2 $n.2
"$PY" ips/static_site.py $W/pub2 $W/site2 || die export
mb=$(du -sm $W/site2 | cut -f1); echo "$mb MB"; [ $mb -lt 850 ] || die "too large for GitHub Pages, which takes 1 GB"

say "the whole desktop, for this test only"
cp -r $W/pub2 $W/repo
"$PY" ips/proto2ips.py --repo $W/repo --work $W/w2 --unreviewed --extra $extra -- $builds > $R/publish-all.log 2>&1; rc=$?
grep -v "^  pkgsrc/" $R/publish-all.log; [ $rc = 0 ] || die publish
"$PY" ips/static_site.py $W/repo $W/www || die export
for r in pub2 repo; do pkgrepo verify -s $W/$r --disable dependency > $W/verify-$r.log 2>&1 & v="$v $!"; done   # the base system is elsewhere
for p in $v; do wait $p || { tail -20 $W/verify-*.log; die "repository check"; }; done

say export
pack() { (cd $1 && tar cf - .) | gzip > "$top/$R/$2.tar.gz"; }
pack $W/site site1 & p1=$!; pack $W/site2 site2 & p2=$!; wait $p1 && wait $p2 || die pack      # for GitHub Pages

say "what the repository server in IPS shows"
ls /usr/lib/pkg.depotd && { /usr/lib/pkg.depotd -d $W/repo -p 8001 --readonly >$R/depotd.log 2>&1 & sleep 15
  for p in en/index.shtml en/catalog.shtml versions/0 publisher/0; do curl -s -o "$R/depotd-$(basename $p).txt" -w "$p %{http_code} %{size_download}\n" http://127.0.0.1:8001/$p; done; kill $!; } 2>/dev/null

say "clean system"
export PATH=/usr/bin:/usr/sbin:/sbin; hash -r
mv /opt/local /opt/local.build || die "clean up"
mkdir $W/srv && mv $W/site/* $W/srv/ && serve $W/srv 8000 || die serve
pkg set-publisher -O http://127.0.0.1:8000/ opensun-os || die set-publisher
pkg list -af 'pkg://opensun-os/desktop/*'
say install
pkg install -v "desktop/$1" test/repository-check 2>&1 | tail -40; [ "${PIPESTATUS[0]}" = 0 ] || die install
pkg verify -v "desktop/$1" 'pkgsrc/*' > $W/v.log 2>&1; rc=$?; tail -5 $W/v.log; [ $rc = 0 ] || die "installed files"
echo "everything on the site fits together:"   # a plan only
pkg install -n 'desktop/*' 'editor/*' shell/bash-completion 'pkgsrc/*' > $W/plan.log 2>&1; rc=$?
grep -i 'packages to' $W/plan.log; [ $rc = 0 ] || { tail -40 $W/plan.log; die "installing everything"; }
pkg contents -H -t depend -o type,fmri "desktop/$1"
cache() {   # wait until the service that rebuilds the icon and schema lists is done
    sleep 5                                  # pkg only asks for the restart
    for i in $(seq 60); do [ "$(svcs -Ho state,nstate desktop-cache | tr -d ' ')" = online- ] && break; sleep 5; done
    svcs desktop-cache; tail -30 "$(svcs -L desktop-cache)"
}

say update
swap() { rm -rf $W/srv/* && mv $1/* $W/srv/ || die "changing the site"; }
swap $W/site2
pkg update -v test/repository-check 2>&1 | tail -12; [ "${PIPESTATUS[0]}" = 0 ] || die update
[ "$(cat /opt/opensun/share/repository-check)" = $n.2 ] || die "still the old version"
echo; echo "INSTALL AND UPDATE PASSED"

say run
swap $W/www
pkg install pkgsrc/modular-xorg-server pkgsrc/dejavu-ttf pkgsrc/gnome-icon-theme 2>&1 | tail -4; [ "${PIPESTATUS[0]}" = 0 ] || die "installing the X server"
cache
bash ips/run-shot.sh $R/installed.xwd "$2" && echo "PROGRAM RUNS"

say "the whole desktop"
# OmniOS has its own message bus at the same paths; OpenSun OS will only have ours.
# hal needs OmniOS's, and entire ties the system to one release of all of them.
pkg install --reject system/library/dbus --reject service/hal --reject entire 'desktop/*' 'editor/*' 'shell/bash-completion' 2>&1 | grep -v '^Download: *[0-9]' | tail -40; all=${PIPESTATUS[0]}
pkg list 'desktop/*' | tail -70
cache
echo "libraries that programs do not find:"
find /opt/opensun -type f \( -perm -u+x -o -name '*.so*' \) -print | xargs -P 4 -n 25 bash -c '
    for f; do ldd "$f" 2>/dev/null | awk -v f="$f" "/not found/ {print \"  \" f \": \" \$1}"; done' _ | sort -u | head -60
bash ips/run-shot.sh $R/nautilus.xwd nautilus --no-desktop && [ $all = 0 ] && echo "WHOLE DESKTOP PASSED"
say "the login screen's folder for users"
# Root makes and gives away folders in here: its own account may not write to it.
$PY - <<'PY'
import os, pwd
u = pwd.getpwnam("lightdm")
if os.fork() == 0:
    os.setgroups([]); os.setgid(u.pw_gid); os.setuid(u.pw_uid)
    os.stat("/var/lib/lightdm-data/.")
    try:
        os.mkdir("/var/lib/lightdm-data/test")
    except PermissionError:
        os._exit(0)
    os._exit(1)
if os.wait()[1] == 0:
    print("LOGIN FOLDER PASSED")
PY
say "the document viewer"
bash ips/viewer-test.sh
say "the lock screen"
bash ips/lock-test.sh $R/locked.xwd
say "Shut Down, the time zone and the weather"
bash ips/session-test.sh $R/session.xwd $R/shutdown.xwd
say "requests the client made"
sed -E 's/.*"(GET|POST|HEAD) ([^ ]*) .*" ([0-9]+).*/\1 \2 \3/; s#/(file/1)/[0-9a-f]+#/\1/HASH#; s#/manifest/0/.* #/manifest/0/NAME #' $R/http-8000.log | sort | uniq -c | sort -rn | head -20
echo DONE
