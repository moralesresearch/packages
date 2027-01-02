#!/bin/bash
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2027 Abdon Morales
# session-test.sh DESKTOP.xwd DIALOG.xwd: in a desktop session of an ordinary
# user, change the time zone, get the weather and shut down. Needs the whole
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
    if (subject.user == "joe" && (action.id.indexOf("org.freedesktop.consolekit.system.stop") == 0 ||
        action.id == "org.gnome.settingsdaemon.datetimemechanism.settimezone"))
        return polkit.Result.YES;
});
J
chmod 644 $rule; sleep 3
# What ConsoleKit runs to turn the computer off, which would end the test.
stop=$L/lib/ConsoleKit/scripts/ck-system-stop
[ -f $stop ] || { bad "$stop is missing"; find $L -name 'ck-system*'; }
grep -q 'init 5' $stop || bad "ConsoleKit turns the computer off in another way now"
cp -p $stop $d/stop.orig; printf '#!/bin/sh\ndate > %s/off\n' $d > $stop

zone() { sed -n 's/^TZ=//p' /etc/default/init; }
mode() { ls -lL /etc/default/init | awk '{print $1, $3, $4}'; }
was=$(zone) had=$(mode)
set_zone() {   # as joe
    su joe -c "dbus-send --system --print-reply --dest=org.gnome.SettingsDaemon.DateTimeMechanism / org.gnome.SettingsDaemon.DateTimeMechanism.SetTimezone string:'$1'" 2>&1
}
dir=/usr/share/lib/zoneinfo
set_zone $dir/Europe/Berlin | head -3
[ "$(zone)" = Europe/Berlin ] || bad "the time zone is still $(zone)"
[ "$(mode)" = "$had" ] || bad "/etc/default/init was '$had' and is '$(mode)'"
[ -L /etc/TIMEZONE ] || bad "/etc/TIMEZONE is no longer a link"
[ "$(env -i /usr/bin/date +%Z)" = CET ] || [ "$(env -i /usr/bin/date +%Z)" = CEST ] || bad "date says $(env -i /usr/bin/date)"
# A name that root would read as more than a name.
mkdir -p "$d/x
LD_PRELOAD=" && cp $dir/UTC "$d/x
LD_PRELOAD=/evil"; chmod -R a+rX $d
for z in "$dir/../../../../../var/tmp/session/x
LD_PRELOAD=/evil" $dir/../zoneinfo/UTC $dir/Nowhere $d/stop.orig; do
    set_zone "$z" | grep -q Error || bad "the time zone '$z' was taken"
done
[ "$(zone)" = Europe/Berlin ] && ! grep -q evil /etc/default/init || { bad "/etc/default/init:"; cat /etc/default/init; }

Xvfb :99 -ac -screen 0 1024x768x24 -fbdir $d/fb >$d/xvfb.log 2>&1 & x=$!
sleep 4; kill -0 $x || { cat $d/xvfb.log; exit 1; }
cat > $d/session <<S
export PATH=$P/bin:$L/bin:/usr/bin:/usr/sbin DISPLAY=:99 HOME=/var/tmp/joe XDG_DATA_DIRS=$P/share:$L/share NO_AT_BRIDGE=1
eval "\$(dbus-launch --sh-syntax)"
ck() { dbus-send --system --print-reply --dest=org.freedesktop.ConsoleKit /org/freedesktop/ConsoleKit/Manager org.freedesktop.ConsoleKit.Manager.\$1 2>&1 | tail -1; }
echo "session: \$(ck GetCurrentSession)"; echo "power off: \$(ck CanPowerOff)"; echo "restart: \$(ck CanReboot)"
gnome-session >/var/tmp/joe/session.log 2>&1 & s=\$!
gs() { dbus-send --session --print-reply --dest=org.gnome.SessionManager /org/gnome/SessionManager org.gnome.SessionManager.\$1 2>&1 | tail -1; }
sleep 25; echo "menu: \$(gs CanShutdown)"
touch $d/picture-desktop; sleep 3
( gs Shutdown & ) ; sleep 6; touch $d/picture-dialog; sleep 3
$py $d/lock-test.py ''
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do kill -0 \$s 2>/dev/null && [ ! -e $d/off ] || break; sleep 1; done
grep -iE 'consolekit|logind|stop|critical' /var/tmp/joe/session.log | tail -20
kill \$s \$DBUS_SESSION_BUS_PID 2>/dev/null
S
chmod 777 $d                                   # for the two notes that ask for a picture
( for p in desktop:$1 dialog:$2; do
    while kill -0 $x 2>/dev/null && [ ! -e $d/picture-${p%%:*} ]; do sleep 1; done; cp $d/fb/Xvfb_screen0 "${p#*:}"; done ) &
# The time zone changes while the panel runs; its picture shows the clock.
( sleep 20; set_zone $dir/Asia/Tokyo >/dev/null ) &
su joe -c "TZ=Europe/Berlin DISPLAY=:99 ck-launch-session bash $d/session" 2>&1 | tee $d/log
sleep 3; kill $x
grep -q '^session: *object path "/org/freedesktop/ConsoleKit/Session' $d/log || bad "no session"
grep -q '^power off: *string "yes"' $d/log && grep -q '^restart: *string "yes"' $d/log || bad "ConsoleKit would not turn the computer off or restart it"
grep -q '^menu: *boolean true' $d/log || bad "the menu has no Shut Down"
[ -e $d/off ] || bad "Shut Down did not turn the computer off"

# The service itself can be down; then there is nothing to compare with.
report=$(curl -sS -m 30 'https://aviationweather.gov/api/data/metar?ids=KAUS&format=raw'); echo "service: $report"
weather=$(su joe -c "$py $d/weather-test.py KAUS"); echo "weather: $weather"
case $report in *KAUS*) case $weather in valid*) ;; *) bad "no weather" ;; esac ;; *) echo "the weather service does not answer, not checked" ;; esac

cp -p $d/stop.orig $stop; rm -f $rule
set_zone $dir/UTC >/dev/null; sed "s|^TZ=.*|TZ=$was|" /etc/default/init > $d/init && cat $d/init > /etc/default/init
[ $n = 0 ] && echo "SESSION PASSED"
