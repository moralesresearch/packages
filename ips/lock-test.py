#!/usr/bin/python3
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2027 Abdon Morales
"""lock-test.py PASSWORD: types PASSWORD and Return on the X screen in DISPLAY,
as a keyboard would (XTEST)."""
import ctypes, sys, time
X, T = ctypes.CDLL('/opt/local/lib/libX11.so'), ctypes.CDLL('/opt/local/lib/libXtst.so')
X.XOpenDisplay.restype = ctypes.c_void_p
X.XStringToKeysym.restype = ctypes.c_ulong
d = ctypes.c_void_p(X.XOpenDisplay(None))
for c in ['Shift_L', *sys.argv[1], 'Return']:        # the first key only wakes the screen
    k = X.XKeysymToKeycode(d, ctypes.c_ulong(X.XStringToKeysym(c.encode())))
    for down in (1, 0):
        T.XTestFakeKeyEvent(d, k, down, ctypes.c_ulong(0)); X.XFlush(d); time.sleep(0.05)
    if c == 'Shift_L': time.sleep(4)
