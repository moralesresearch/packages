#!/usr/bin/python3
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2027 Abdon Morales
"""weather-test.py CODE: the weather at an airport, as the panel's clock gets it."""
import ctypes, sys
W, G = ctypes.CDLL('/opt/opensun/lib/libgweather.so'), ctypes.CDLL('/opt/local/lib/libglib-2.0.so')
P = ctypes.c_void_p
for f in (W.weather_location_new, W._weather_info_fill, G.g_main_loop_new):
    f.restype = P
for f in (W.weather_info_get_temp, W.weather_info_get_sky, W.weather_info_get_update):
    f.restype = ctypes.c_char_p


class Prefs(ctypes.Structure):           # WeatherPrefs, with degrees Celsius and metric units
    _fields_ = [(n, t) for n, t in (('type', ctypes.c_int), ('radar', ctypes.c_int), ('url', P), ('temperature', ctypes.c_int),
                                    ('speed', ctypes.c_int), ('pressure', ctypes.c_int), ('distance', ctypes.c_int))]


loop = P(G.g_main_loop_new(None, 0))


@ctypes.CFUNCTYPE(None, P, P)
def done(info, _):
    i = P(info)
    temperature, sky, time = (f(i).decode() for f in (W.weather_info_get_temp, W.weather_info_get_sky, W.weather_info_get_update))
    if W.weather_info_is_valid(i):       # true for any line that names the airport
        good = any(c.isdigit() for c in temperature) and any(c.isdigit() for c in time)
        print('valid' if good else 'unreadable', temperature, sky, time, flush=True)
    else:
        print('nothing; network error:', W.weather_info_network_error(i), flush=True)
    G.g_main_loop_quit(loop)


@ctypes.CFUNCTYPE(ctypes.c_int, P)
def late(_):
    print('no answer', flush=True)
    G.g_main_loop_quit(loop)
    return 0


code = sys.argv[1].encode()
where = P(W.weather_location_new(code, code, None, None, None, None, None))
info = W._weather_info_fill(None, where, ctypes.byref(Prefs(0, 0, None, 3, 2, 3, 2)), done, None)
G.g_timeout_add(60000, late, None)
G.g_main_loop_run(loop)
