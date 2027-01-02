#!/bin/bash
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2027 Abdon Morales
# lock-test.sh OUT.xwd: as an ordinary user, lock the screen and open it again.
# Needs the whole desktop installed; says LOCK SCREEN PASSED at the end.
P=/opt/opensun L=/opt/local out=$1 here=$(cd "$(dirname "$0")" && pwd) n=0
export PATH=/usr/bin:/usr/sbin:/sbin:$P/bin:$L/bin:$L/sbin
say() { echo "$*"; }
bad() { echo "WRONG: $*"; n=$((n + 1)); }
py=$(sed -n '1s/^#!\([^ ]*\).*/\1/p' /usr/bin/pkg)
useradd -m -d /var/tmp/joe joe && useradd ann || exit 1
for u in joe ann; do
    awk -F: -v OFS=: -v u=$u -v h="$(openssl passwd -6 secret1)" '$1 == u {$2 = h} 1' /etc/shadow > /tmp/shadow && cat /tmp/shadow > /etc/shadow
done; rm -f /tmp/shadow

printf 'auth.notice\t/var/tmp/auth.log\n' >> /etc/syslog.conf; touch /var/tmp/auth.log
[ ! -f /etc/rsyslog.conf ] || printf 'auth.notice\t/var/tmp/auth.log\n' >> /etc/rsyslog.conf
svcs -H -o state,fmri 'svc:/system/system-log:*'      # one of the two is on
svcadm restart $(svcs -H -o state,fmri 'svc:/system/system-log:*' | awk '$1 == "online" {print $2}'); sleep 5
refused() { grep -c 'lock screen stays closed' /var/tmp/auth.log; }

check=$P/lib/gnome-screensaver/check-password
as_joe() { su joe -c "printf '%s' '$1' | $check gnome-screensaver $2"; echo $?; }
ls -l $check
[ "$(as_joe secret1 joe)" = 0 ] || bad "the right password is refused"
[ "$(as_joe wrong joe)" = 1 ] || bad "a wrong password"
[ "$(as_joe '' joe)" = 1 ] || bad "an empty password"
[ "$(as_joe secret1 ann)" = 2 ] || bad "somebody else's password"
[ "$(as_joe secret1 root)" = 2 ] || bad "root's password"
# Stopping the helper must not skip the wait after a wrong password.
su joe -c "printf wrong | $check gnome-screensaver joe & sleep 0.5; pkill -9 -x check-password"
pgrep -x check-password >/dev/null || bad "its caller can stop the helper"
sleep 3

mkdir -p /var/tmp/lock && cp "$here/lock-test.py" /var/tmp/lock/ && chmod 755 /var/tmp/lock && chmod 644 /var/tmp/lock/*
mkdir -p /var/tmp/lockfb
Xvfb :98 -ac -screen 0 640x480x24 -fbdir /var/tmp/lockfb >/var/tmp/xvfb98.log 2>&1 & x=$!
sleep 4; kill -0 $x || { cat /var/tmp/xvfb98.log; exit 1; }
before=$(refused); [ $before -ge 3 ] || bad "wrong passwords are not logged"
cat > /var/tmp/lock/session <<S
export PATH=$P/bin:$L/bin:/usr/bin:/usr/sbin DISPLAY=:98 HOME=/var/tmp/joe XDG_DATA_DIRS=$P/share:$L/share NO_AT_BRIDGE=1 LD_LIBRARY_PATH=
unset LD_LIBRARY_PATH
eval "\$(dbus-launch --sh-syntax)"
state() {
    local q; q=\$(gnome-screensaver-command --query 2>&1)
    case \$q in *'is inactive'*) echo open ;; *'is active'*) echo locked ;; *) echo "unknown: \$q" ;; esac
}
gconftool-2 --type bool --set /apps/gnome-screensaver/lock_enabled true
gnome-screensaver --no-daemon >/var/tmp/joe/saver.log 2>&1 & s=\$!
sleep 6; echo "start: \$(state)"
gnome-screensaver-command --lock; sleep 8; echo "after locking: \$(state)"
$py /var/tmp/lock/lock-test.py wrong; sleep 8; echo "after a wrong password: \$(state)"
touch /var/tmp/joe/picture; sleep 3
$py /var/tmp/lock/lock-test.py secret1; sleep 8; echo "after the right password: \$(state)"
tail -5 /var/tmp/joe/saver.log
kill \$s \$DBUS_SESSION_BUS_PID
S
( while kill -0 $x 2>/dev/null && [ ! -e /var/tmp/joe/picture ]; do sleep 1; done; cp /var/tmp/lockfb/Xvfb_screen0 "$out" ) &
su joe -c "bash /var/tmp/lock/session" 2>&1 | tee /var/tmp/lock.log
kill $x
for l in 'start: open' 'after locking: locked' 'after a wrong password: locked' 'after the right password: open'; do
    grep -qx "$l" /var/tmp/lock.log || bad "not seen: $l"
done
tail -5 /var/tmp/auth.log
[ $(refused) -gt $before ] || bad "the wrong password never arrived"
[ $n = 0 ] && echo "LOCK SCREEN PASSED"
