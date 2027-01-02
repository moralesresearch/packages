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
# The change to pkg that lets it get everything from there in one go.
here=$(dirname "$0")/pkg; py=$(sed -n '1s/^#!\([^ ]*\).*/\1/p' /usr/bin/pkg)
lib=$("$py" -c 'import pkg; print(pkg.__path__[0])') || die "pkg's modules not found"
awk '/^diff /{on = / a\/src\/modules\//} on' "$here/pace-downloads.patch" > /tmp/pace.patch
(cd "$lib" && gpatch -p3 < /tmp/pace.patch) || die patch
"$py" "$here/test_pace.py" || die test_pace.py
[ -n "$v" ] && for i in $(seq 40); do                         # Pages keeps old answers for ten minutes
    pkg list -aH "$c@$v" && break
    sleep 30; pkg refresh --full opensun-os
done
pkg list -af "$p"
date; pkg install "$p" "$c${v:+@$v}" || die install
date; pkg verify "$p" || die verify
old=$(pkg list -Hv "$c"); echo "installed: $old"
[ -n "$v" ] || { echo "ALL PASSED"; exit 0; }
for i in $(seq 60); do
    pkg refresh opensun-os || die refresh
    pkg list -Hu "$c" >/dev/null 2>&1 && break
    sleep 30
done
date; pkg update "$c" || die update
new=$(pkg list -Hv "$c"); echo "updated: $new"
[ "$old" != "$new" ] || die "nothing newer appeared"
echo "ALL PASSED"
