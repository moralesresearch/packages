#!/bin/bash
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2026 Abdon Morales
# Starts the built Firefox on a virtual screen, as an ordinary user: a page that
# uses JavaScript, WebAssembly, a worker, a canvas, sound and storage, then one
# from the web, with TLS. Runs on illumos, with Firefox unpacked in /opt/opensun.
# Last, whether it heeds opensun-branding's settings that turn telemetry off.
# start.sh OUT XWD2PNG.PY VOLTOS; leaves with 1 when something fails.
O=$1 PNG=$2 VOLTOS=$3 P=/opt/opensun V=$(mktemp -d /var/tmp/firefox.XXXXXX) bad=0
WEB=https://moralesresearch.github.io/packages/
ok() { echo "firefox: ok: $*"; }
no() { echo "firefox: NOT OK: $*"; bad=1; }
mkdir -p "$O" $V/fb $V/eva; chmod 755 $V
pkgin -y install modular-xorg-server modular-xorg-xvfb xdotool dejavu-ttf fontconfig dbus mozilla-rootcerts > "$O/pkgin.log" 2>&1 || tail "$O/pkgin.log"
getent passwd eva >/dev/null || useradd -d $V/eva -s /bin/bash eva; mkdir $V/eva/one $V/eva/two; chown -R eva $V/eva; chmod 1777 $V/fb
coreadm -g $V/fb/core.%f.%p -e global -d process
as_eva() { su eva -c "export PATH=$P/bin:/opt/local/bin:/usr/bin DISPLAY=:7 HOME=$V/eva; cd; $1"; }
missing=$(ldd $P/lib/firefox/*.so $P/lib/firefox/firefox 2>&1 | grep 'not found'); [ -z "$missing" ] && ok "every library is there" || no "$missing"
as_eva "firefox --version" && ok "it says its version" || no "version"
Xvfb :7 -screen 0 1280x900x24 -fbdir $V/fb > "$O/xvfb.log" 2>&1 & X=$!
sleep 4; export DISPLAY=:7

cat > $V/page.html <<'H'
<!doctype html><meta charset=utf-8><title>waiting</title><h1>OpenSun OS</h1><canvas id=c width=300 height=80></canvas><p id=p>no script</p><script>
let r = [];
const wasm = new Uint8Array([0,97,115,109,1,0,0,0,1,7,1,96,2,127,127,1,127,3,2,1,0,7,7,1,3,97,100,100,0,0,10,9,1,7,0,32,0,32,1,106,11]);
(async () => {
  let n = 0; for (let i = 0; i < 2e8; i++) n = (n + i) | 0; r.push('loop ' + n);
  r.push('wasm ' + (await WebAssembly.instantiate(wasm)).instance.exports.add(40, 2));
  let g = c.getContext('2d'); g.fillStyle = 'purple'; g.fillRect(0, 0, 300, 80); r.push('canvas ' + g.getImageData(1, 1, 1, 1).data);
  let w = new Worker(URL.createObjectURL(new Blob(['postMessage("worker ok")']))); r.push(await new Promise(f => w.onmessage = e => f(e.data)));
  let a = new AudioContext(); r.push('audio ' + a.state); let o = new OfflineAudioContext(1, 100, 44100); r.push('offline audio ' + (await o.startRendering()).length);
  await new Promise((f, no) => { let q = indexedDB.open('x'); q.onsuccess = f; q.onerror = () => no(q.error) }); r.push('storage');
  let x = await fetch('/tell?' + encodeURIComponent(r.join('; '))); p.textContent = r.join('; ');
})().catch(e => fetch('/tell?' + encodeURIComponent('ERROR ' + e + ' after ' + r.join('; '))));
</script>
H
(cd $V && exec python3.13 -m http.server 8077 --bind 127.0.0.1) > "$O/server.log" 2>&1 & S=$!
title() { for w in $(xdotool search --onlyvisible --class firefox 2>/dev/null); do xdotool getwindowname $w; done; }
quit() {  # NAME
    pgrep -u eva -x 'firefox(-bin)?' >/dev/null || { no "$1: it was not running"; return; }
    pkill -TERM -u eva -x 'firefox(-bin)?'; for i in {1..30}; do pgrep -u eva -x 'firefox(-bin)?' >/dev/null || break; sleep 1; done
    pgrep -u eva -x 'firefox(-bin)?' >/dev/null && { no "$1: it does not stop"; pkill -KILL -u eva -x 'firefox(-bin)?'; } || ok "$1: it stops"; }

as_eva "firefox --no-remote --profile $V/eva/one http://127.0.0.1:8077/page.html" > "$O/one.log" 2>&1 &
for i in {1..60}; do grep -q 'GET /tell' "$O/server.log" && break; sleep 2; done; sleep 5
python3.13 "$PNG" $V/fb/Xvfb_screen0 "$O/page.png"
t=$(grep -o 'GET /tell[^ ]*' "$O/server.log" | head -1)
case $t in *loop%20-645128448%3B*wasm%2042*canvas%20128%2C0%2C128%2C255*worker%20ok*audio%20100*storage*) ok "the test page" ;; *) no "the test page: $t" ;; esac
quit "the test page"

as_eva "firefox --no-remote --profile $V/eva/two $WEB" > "$O/two.log" 2>&1 &
for i in {1..60}; do title | grep -q OpenSun && break; sleep 2; done; sleep 5
python3.13 "$PNG" $V/fb/Xvfb_screen0 "$O/web.png"
if title | grep OpenSun; then ok "a page from the web"
elif /usr/bin/curl -fsS -m 60 -o /dev/null $WEB; then title; no "a page from the web"
else echo "firefox: not checked: $WEB cannot be reached at all"; fi
quit "a page from the web"

install -d /etc/firefox/policies; cp "$VOLTOS/packages/opensun-branding/firefox-policies.json" /etc/firefox/policies/policies.json; chmod 644 /etc/firefox/policies/policies.json
cp "$VOLTOS/tools/check-firefox-policy.py" $V/policy.py; chmod 644 $V/policy.py
as_eva "python3.13 $V/policy.py" > "$O/policy.log" 2>&1 && ok "telemetry is off" || { tail -25 "$O/policy.log"; no "telemetry settings"; }

for c in $V/fb/core.*; do [ -f "$c" ] || continue; no "it crashed: $c"; pstack "$c" | cut -c1-200 | head -30; done
kill $S $X; exit $bad
