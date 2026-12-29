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
# The host refuses a client that asks for too many files. pkg keeps what it has.
install() {
    for i in $(seq 90); do
        pkg install "$@" > /tmp/install.log 2>&1 && { echo "installed at try $i"; return 0; }
        grep -Eq 'Too Many Requests|Service Unavailable' /tmp/install.log || { tail -20 /tmp/install.log; return 1; }
        echo "$(date +%T) $(grep -Eo "Too Many Requests|Service Unavailable" /tmp/install.log | head -1) at try $i, files here: $(find /var/pkg/publisher /var/pkg/cache -type f 2>/dev/null | wc -l)"
        sleep 20
    done
    return 1
}
[ -n "$v" ] && for i in $(seq 40); do                         # Pages keeps old answers for ten minutes
    pkg list -aH "$c@$v" && break
    sleep 30; pkg refresh --full opensun-os
done
pkg list -af "$p"
date; install "$p" "$c${v:+@$v}" || die install
date; pkg verify "$p" || die verify
old=$(pkg list -Hv "$c"); echo "installed: $old"
[ -n "$v" ] || { echo "ALL PASSED"; exit 0; }
for i in $(seq 60); do
    pkg refresh opensun-os || die refresh
    pkg list -Hu "$c" >/dev/null 2>&1 && break
    sleep 30
done
date; pkg update "$c" 2>&1 | tail -5; [ "${PIPESTATUS[0]}" = 0 ] || die update
new=$(pkg list -Hv "$c"); echo "updated: $new"
[ "$old" != "$new" ] || die "nothing newer appeared"
echo "ALL PASSED"
