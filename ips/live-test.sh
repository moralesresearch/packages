#!/bin/bash
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2026 Abdon Morales
# Install a package from the published site on a fresh illumos system, then
# wait for a newer version to appear and update to it.
#   ips/live-test.sh URL PACKAGE
url=$1 p=$2
die() { echo "FAILED: $*"; exit 1; }
for f in versions/0/ publisher/0/ catalog/1/catalog.attrs; do curl -sI "$url$f" | grep -iE '^(HTTP|content-type|cache-control|content-encoding|age)' | tr -d '\r' | paste -s -d' ' -; done
pkg set-publisher -g "$url" opensun-os || die set-publisher
pkg list -af "$p"
date; pkg install "$p" 2>&1 | tail -6; [ "${PIPESTATUS[0]}" = 0 ] || die install
date; pkg verify "$p" || die verify
old=$(pkg list -Hv "$p"); echo "installed: $old"
for i in $(seq 60); do
    pkg refresh opensun-os || die refresh
    pkg list -Hu "$p" >/dev/null 2>&1 && break
    sleep 30
done
date; pkg update "$p" 2>&1 | tail -5; [ "${PIPESTATUS[0]}" = 0 ] || die update
new=$(pkg list -Hv "$p"); echo "updated: $new"
[ "$old" != "$new" ] || die "nothing newer appeared"
echo "ALL PASSED"
