#!/bin/bash
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2027 Abdon Morales
# session-test.sh DESKTOP.xwd DIALOG.xwd: in a desktop session of an ordinary
# user, change the time zone, get the weather, print and shut down. Needs the whole
# desktop installed and lock-test.sh's user joe; says SESSION PASSED at the end.
P=/opt/opensun L=/opt/local here=$(cd "$(dirname "$0")" && pwd) n=0 d=/var/tmp/session
export PATH=/usr/bin:/usr/sbin:/sbin:$P/bin:$L/bin:$L/sbin
bad() { echo "WRONG: $*"; n=$((n + 1)); }
py=$(sed -n '1s/^#!\([^ ]*\).*/\1/p' /usr/bin/pkg)
rm -rf $d; mkdir -p $d/fb; cp "$here/lock-test.py" "$here/weather-test.py" $d/; chmod 755 $d; chmod 644 $d/*.py

# There is no real screen here, so the session never counts as the active one,
# and policy only lets that one do these things.
rule=/etc/polkit-1/rules.d/00-session-test.rules
cat > $rule <<'J'
polkit.addRule(function(action, subject) {
    if (subject.user == "joe" && (action.id.indexOf("org.freedesktop.consolekit.system.") == 0 ||
        action.id == "org.gnome.settingsdaemon.datetimemechanism.settimezone"))
        return polkit.Result.YES;
});
J
chmod 644 $rule

# The bus that runs is still OmniOS's: change to ours, as the next start of the
# system would.
bus=svc:/system/dbus:default
svcadm disable -s svc:/system/polkit; svcadm disable -s $bus; svcadm refresh $bus; svcadm enable -s $bus; svcadm enable -s svc:/system/polkit
for i in $(seq 15); do       # its service counts as online a little too early
    dbus-send --system --print-reply --dest=org.freedesktop.DBus / org.freedesktop.DBus.GetNameOwner string:org.freedesktop.PolicyKit1 >/dev/null 2>&1 && break; sleep 1
done
svcs $bus polkit; svcprop -p start/exec $bus; pgrep -fl dbus-daemon
[ -s /var/lib/dbus/machine-id ] && [ "$(svcs -Ho state $bus polkit | sort -u)" = online ] || { bad "our message bus does not start"; tail -20 "$(svcs -L $bus)"; }

# What ConsoleKit runs to turn the computer off or restart it, which would end
# the test: put notes in their place, or stop here if it works differently now.
scripts=$L/lib/ConsoleKit/scripts
for t in "stop 5" "restart 6"; do
    f=$scripts/ck-system-${t% *}
    if ! grep -q "init ${t#* }" $f; then
        echo "WRONG: $f is missing or works differently"; find $L -name 'ck-system*'; rm -f $rule; exit 1
    fi
    cp -p $f $d/${t% *}.orig; printf '#!/bin/sh\ndate > %s/%s\n' $d ${t% *} > $f
done

zone() { sed -n 's/^TZ=//p' /etc/default/init; }
mode() { ls -lL /etc/default/init | awk '{print $1, $3, $4}'; }
was=$(zone) had=$(mode)
set_zone() {   # as joe
    su joe -c "dbus-send --system --print-reply --dest=org.gnome.SettingsDaemon.DateTimeMechanism / org.gnome.SettingsDaemon.DateTimeMechanism.SetTimezone string:'$1'" 2>&1
}
dir=/usr/share/lib/zoneinfo
set_zone $dir/Europe/Berlin | head -3
[ "$(zone)" = Europe/Berlin ] || { bad "the time zone is still $(zone)"; svcs -xv polkit; tail -5 /var/adm/messages; }
[ "$(mode)" = "$had" ] || bad "/etc/default/init was '$had' and is '$(mode)'"
[ -L /etc/TIMEZONE ] || bad "/etc/TIMEZONE is no longer a link"
[ "$(env -i /usr/bin/date +%Z)" = CET ] || [ "$(env -i /usr/bin/date +%Z)" = CEST ] || bad "date says $(env -i /usr/bin/date)"
# A name that root would read as more than a name.
mkdir -p "$d/x
LD_PRELOAD=" && cp $dir/UTC "$d/x
LD_PRELOAD=/evil"; chmod -R a+rX $d
for z in "$dir/../../../../../var/tmp/session/x
LD_PRELOAD=/evil" $dir/../zoneinfo/UTC $dir/Nowhere $d/stop.orig $dir//Europe/Paris; do
    set_zone "$z" | grep -q Error || bad "the time zone '$z' was taken"
done
[ "$(zone)" = Europe/Berlin ] && ! grep -q evil /etc/default/init || { bad "/etc/default/init:"; cat /etc/default/init; }

Xvfb :99 -ac -screen 0 1024x768x24 -fbdir $d/fb >$d/xvfb.log 2>&1 & x=$!
sleep 4; kill -0 $x || { cat $d/xvfb.log; exit 1; }
cat > $d/session <<S
export PATH=$P/bin:$L/bin:/usr/bin:/usr/sbin DISPLAY=:99 HOME=/var/tmp/joe XDG_DATA_DIRS=$P/share:$L/share NO_AT_BRIDGE=1
eval "\$(dbus-launch --sh-syntax)"
ck() { dbus-send --system --print-reply --dest=org.freedesktop.ConsoleKit /org/freedesktop/ConsoleKit/Manager org.freedesktop.ConsoleKit.Manager.\$1 2>&1 | tail -1; }
gio monitor -n /etc/default/init >$d/monitor 2>&1 & m=\$!       # how the panel's clock hears of a new time zone
echo "session: \$(ck GetCurrentSession)"; echo "power off: \$(ck CanPowerOff)"; echo "restart: \$(ck CanReboot)"
echo "panels: \$(gconftool-2 --get /apps/panel/general/toplevel_id_list)"; echo "theme: \$(gconftool-2 --get /desktop/gnome/interface/gtk_theme)"
$P/lib/voltos-gnome2/gnome2-session >/var/tmp/joe/session.log 2>&1 & s=\$!
gs() { dbus-send --session --print-reply --dest=org.gnome.SessionManager /org/gnome/SessionManager org.gnome.SessionManager.\$1 2>&1 | tail -1; }
sleep 25; echo "menu: \$(gs CanShutdown)"
touch $d/picture-desktop; sleep 3
( gs Shutdown & ) ; sleep 6; touch $d/picture-dialog; sleep 3
$py $d/lock-test.py ''
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do kill -0 \$s 2>/dev/null && [ ! -e $d/stop ] || break; sleep 1; done
grep -iE 'consolekit|logind|stop|critical' /var/tmp/joe/session.log | tail -20
kill \$m \$s \$DBUS_SESSION_BUS_PID 2>/dev/null
S
chmod 777 $d                                   # for the two notes that ask for a picture
( for p in desktop:$1 dialog:$2; do
    while kill -0 $x 2>/dev/null && [ ! -e $d/picture-${p%%:*} ]; do sleep 1; done; cp $d/fb/Xvfb_screen0 "${p#*:}"; done ) &
# The time zone changes while the panel runs; its picture shows the clock.
( sleep 20; set_zone $dir/Asia/Tokyo >/dev/null ) &
su joe -c "TZ=Europe/Berlin DISPLAY=:99 ck-launch-session bash $d/session" 2>&1 | tee $d/log
sleep 3; kill $x
[ "$(zone)" = Asia/Tokyo ] || bad "the time zone did not change during the session: $(zone)"
cat $d/monitor; grep -qE ': (changed|changes done|created|deleted)$' $d/monitor || bad "programs do not hear of a new time zone"
grep -q '^panels: \[..*\]$' $d/log && grep -q '^theme: nimbus$' $d/log || bad "the desktop starts without its panels or its look"
grep -q '^session: *object path "/org/freedesktop/ConsoleKit/Session' $d/log || bad "no session"
grep -q '^power off: *string "yes"' $d/log && grep -q '^restart: *string "yes"' $d/log || bad "ConsoleKit would not turn the computer off or restart it"
grep -q '^menu: *boolean true' $d/log || bad "the menu has no Shut Down"
[ -e $d/stop ] || bad "Shut Down did not turn the computer off"

# The service itself can be down; then there is nothing to compare with.
report=$(curl -sS -m 30 'https://aviationweather.gov/api/data/metar?ids=KAUS&format=raw'); echo "service: $report"
weather=
for i in 1 2 3; do
    case $weather in valid*) ;; *) weather=$(su joe -c "HOME=/var/tmp/joe $py $d/weather-test.py KAUS"); echo "weather: $weather" ;; esac
done
case $report in *KAUS*) case $weather in valid*) ;; *) bad "no weather" ;; esac ;; *) echo "the weather service does not answer, not checked" ;; esac

# Printing: a page through the filters to a printer on the network, which is us.
svcs cups/scheduler; $L/bin/lpstat -r; $L/sbin/lpinfo -m 2>/dev/null | wc -l
$py - $d/printed <<'PY' &
import socket, sys
s = socket.create_server(('127.0.0.1', 9100)); s.settimeout(90)
c, _ = s.accept(); c.settimeout(60)
with open(sys.argv[1], 'wb') as f:
    while data := c.recv(65536):
        f.write(data)
PY
printer=$!; sleep 2
$L/sbin/lpadmin -p test -E -v socket://127.0.0.1:9100 -m drv:///sample.drv/generic.ppd
echo "A page for the test" > $d/page.txt; chmod a+r $d/page.txt; su joe -c "$L/bin/lp -d test $d/page.txt"
wait $printer; ls -l $d/printed; head -c 60 $d/printed | head -2
head -c 2000 $d/printed 2>/dev/null | grep -q '%!PS' || { bad "nothing was printed"; $L/bin/lpstat -t; tail -30 /var/log/cups/error_log; }
$L/sbin/lpadmin -x test
cp -p $d/stop.orig $scripts/ck-system-stop; cp -p $d/restart.orig $scripts/ck-system-restart; rm -f $rule
set_zone $dir/UTC >/dev/null; sed "s|^TZ=.*|TZ=$was|" /etc/default/init > $d/init && cat $d/init > /etc/default/init
[ $n = 0 ] && echo "SESSION PASSED"
