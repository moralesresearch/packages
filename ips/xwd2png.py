#!/usr/bin/env python3
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2026 Abdon Morales
"""xwd2png.py IN OUT: a 32-bit Xvfb framebuffer file as PNG."""
import struct, sys, zlib
b = open(sys.argv[1], 'rb').read()
h = struct.unpack('>25I', b[:100])
w, ht, order, bpl, ncol = h[4], h[5], h[7], h[12], h[19]
off, rows = h[0] + ncol * 12, bytearray()
for y in range(ht):
    r = b[off + y * bpl: off + y * bpl + w * 4]
    i = (2, 1, 0) if order == 0 else (1, 2, 3)
    px = bytearray(w * 3)
    for k in range(3):
        px[k::3] = r[i[k]::4]
    rows += b'\0' + px
c = lambda t, d: struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
open(sys.argv[2], 'wb').write(b'\x89PNG\r\n\x1a\n' + c(b'IHDR', struct.pack('>IIBBBBB', w, ht, 8, 2, 0, 0, 0)) + c(b'IDAT', zlib.compress(bytes(rows))) + c(b'IEND', b''))
