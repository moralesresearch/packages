#!/bin/bash
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2027 Abdon Morales
# viewer-test.sh: gives the document viewer's thumbnailer, which opens files
# without asking, good files and files that used to break it: a comic book that
# runs a command (CVE-2017-1000083) and pictures with sizes that overflow
# or that cannot be read (CVE-2019-1010006, CVE-2019-11459). Says VIEWER PASSED at the end.
P=/opt/opensun L=/opt/local n=0
bad() { echo "WRONG: $*"; n=$((n + 1)); }
py=$(sed -n '1s/^#!\([^ ]*\).*/\1/p' /usr/bin/pkg)
d=/var/tmp/viewer; rm -rf $d; mkdir -p $d/bin && cd $d || exit 1
# GNU tar is the one with such options; it is named gtar here.
[ -x /usr/bin/gtar ] || pkg install -q archiver/gnu-tar; ln -s /usr/bin/gtar bin/tar
export PATH=$d/bin:$P/bin:/usr/gnu/bin:$L/bin:/usr/bin:/usr/sbin XDG_DATA_DIRS=$P/share:$L/share:/usr/share
$py - <<'PY'
import io, struct, tarfile, zipfile, zlib
def tiff(name, w, h, data):
    tags = [(256, 4, w), (257, 4, h), (258, 3, 8), (259, 3, 1), (262, 3, 1), (273, 4, 200),
            (277, 3, 1), (278, 4, h), (279, 4, len(data))]
    b = b'II*\0' + struct.pack('<IH', 8, len(tags))
    for tag, kind, value in tags:
        b += struct.pack('<HHII', tag, kind, 1, value)
    open(name, 'wb').write((b + b'\0' * 4).ljust(200, b'\0') + data)
def chunk(kind, data):
    return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
png = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 64, 64, 8, 0, 0, 0, 0)) +
       chunk(b'IDAT', zlib.compress((b'\0' + b'\x80' * 64) * 64)) + chunk(b'IEND', b''))
def tar(name, member, data):
    with tarfile.open(name, 'w') as t:
        i = tarfile.TarInfo(member)
        i.size = len(data)
        t.addfile(i, io.BytesIO(data))
tiff('good.tif', 64, 64, b'\x80' * 4096)
tiff('broken.tif', 64, 64, b'\x80' * 100)
tiff('huge.tif', 32769, 32768, b'\x80' * 4096)
tiff('wide.tif', 0x40000001, 64, b'\x80' * 4096)
tar('plain.cbt', 'a.png', png)
tar('command.cbt', '--checkpoint-action=exec=touch PROOF;.jpg', b'x' * 300000)
with zipfile.ZipFile('good.cbz', 'w') as z:
    z.writestr('a.png', png)
PY
tar -xOf command.cbt '--checkpoint-action=exec=touch PROOF;.jpg' >/dev/null 2>&1
[ -e PROOF ] || bad "this system's tar ($(command -v tar)) does not run such commands, so this shows nothing"
rm -f PROOF

type unzip zipnote || pkg install -q compress/unzip compress/zip; type unzip zipnote || bad "nothing opens comic books here"

open() {        # open FILE: makes FILE.png; a crash is always wrong
    timeout 60 evince-thumbnailer -s 64 "file://$d/$1" "$d/$1.png" > out 2>&1; rc=$?
    echo "== $1: ends with $rc, $([ -s $1.png ] && echo a picture || echo no picture)"; tail -3 out
    case $rc in 12[49]|13[0-9]|14[0-9]) bad "$1 stops the viewer" ;; esac
}
for f in good.tif good.cbz broken.tif huge.tif wide.tif plain.cbt command.cbt; do open $f; done
[ -s good.tif.png ] || bad "no picture of a good file"
[ -s good.cbz.png ] || bad "no picture of a good comic book"
for f in broken.tif huge.tif wide.tif plain.cbt command.cbt; do [ ! -e $f.png ] || bad "$f was opened"; done
[ ! -e PROOF ] || bad "the comic book ran a command"
[ $n = 0 ] && echo "VIEWER PASSED"
