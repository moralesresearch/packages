#!/bin/bash
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2026 Abdon Morales
# Install PACKAGE from the published site on a fresh illumos system, then wait
# for a newer version of CHECK to appear and update to it.
#   ips/live-test.sh URL PACKAGE CHECK [VERSION]     without VERSION: only install
url=$1 p=$2 c=$3 v=$4
die() { echo "FAILED: $*"; exit 1; }
for f in versions/0/ publisher/0/ catalog/1/catalog.attrs; do curl -sI "$url$f" | grep -iE '^(HTTP|content-type|cache-control|content-encoding|age)' | tr -d '\r' | paste -s -d' ' -; done
pkg set-publisher -g "$url" opensun-os || die set-publisher
# The host refuses a client for five minutes after about 3000 files at full
# speed. pkg keeps what it has, so asking again goes on from there.
again() {
    for i in $(seq 60); do
        "$@" > /tmp/pkg.log 2>&1 && { echo "$2: done at try $i"; return 0; }
        grep -Eq 'Too Many Requests|Service Unavailable|Bad Gateway|Gateway Time|Internal Server Error|timed out|Timeout' /tmp/pkg.log || { tail -20 /tmp/pkg.log; return 1; }
        echo "$(date +%T) $2, try $i: $(grep -m1 -Eo 'reason: .*|.*[Tt]ime.?out.*' /tmp/pkg.log)"
        sleep 30
    done
    return 1
}
[ -n "$v" ] && for i in $(seq 40); do                         # Pages keeps old answers for ten minutes
    pkg list -aH "$c@$v" && break
    sleep 30; again pkg refresh --full opensun-os
done
pkg list -af "$p"
date; again pkg install "$p" "$c${v:+@$v}" || die install
date; pkg verify "$p" || die verify
old=$(pkg list -Hv "$c"); echo "installed: $old"
[ -n "$v" ] || { echo "ALL PASSED"; exit 0; }
for i in $(seq 60); do
    again pkg refresh opensun-os || die refresh
    pkg list -Hu "$c" >/dev/null 2>&1 && break
    sleep 30
done
date; again pkg update "$c" || die update
new=$(pkg list -Hv "$c"); echo "updated: $new"
[ "$old" != "$new" ] || die "nothing newer appeared"
echo "ALL PASSED"
