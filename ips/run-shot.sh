#!/bin/bash
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2026 Abdon Morales
# run-shot.sh OUT.xwd PROGRAM: start an installed program on a virtual screen
P=/opt/opensun L=/opt/local out=$1; shift
export PATH=$P/bin:$L/bin:$L/sbin:/usr/bin:/usr/sbin:/sbin DISPLAY=:97 HOME=/var/tmp/shot XDG_DATA_DIRS=$P/share:$L/share NO_AT_BRIDGE=1
mkdir -p $HOME /var/tmp/fb
# pkgsrc makes these caches in install scripts, which IPS does not have. A
# service has to do it on a real system.
$L/bin/fc-cache -f 2>&1 | tail -2
$L/bin/gdk-pixbuf-query-loaders --update-cache 2>&1 | tail -2
$P/bin/gtk-query-immodules-2.0 --update-cache 2>&1 | tail -2
$L/bin/glib-compile-schemas $L/share/glib-2.0/schemas 2>&1 | tail -2
Xvfb :97 -screen 0 640x480x24 -fbdir /var/tmp/fb >/var/tmp/xvfb.log 2>&1 & x=$!
sleep 4; kill -0 $x || { cat /var/tmp/xvfb.log; ls -ld $L/share/X11/xkb/compiled
    echo 'xkb_keymap { xkb_keycodes { include "evdev+aliases(qwerty)" }; xkb_types { include "complete" }; xkb_compat { include "complete" }; xkb_symbols { include "pc+us+inet(evdev)" }; };' |
        xkbcomp -w 1 "-R$L/share/X11/xkb" - /var/tmp/t.xkm; echo "xkbcomp: $?"; exit 1; }
"$@" >/var/tmp/prog.log 2>&1 & p=$!
sleep 10; kill -0 $p; rc=$?
[ $rc = 0 ] && echo "$1 runs" || echo "$1 exited"; tail -5 /var/tmp/prog.log
cp /var/tmp/fb/Xvfb_screen0 "$out"; kill $p $x 2>/dev/null
exit $rc
