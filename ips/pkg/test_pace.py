#!/usr/bin/python3
# SPDX-License-Identifier: CDDL-1.0
# Copyright 2027 Abdon Morales
"""Checks pace-downloads.patch: downloads with pkg's own transport engine from
a local server that refuses clients the way GitHub Pages does."""

import builtins
import collections
import http.server
import os
import tempfile
import threading
import time
from unittest import mock

try:                                    # where OmniOS keeps the modules pkg needs
    import pkg.site_paths
    pkg.site_paths.init()
except ImportError:
    pass
import pkg.client.api_errors as api_errors
import pkg.client.transport.engine as engine
import pkg.client.transport.exception as tx
import pkg.client.transport.repo as repo
from pkg.client import global_settings as gs

WAIT = 2
builtins._ = str                        # the client sets up translations itself


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, limit=10**9, flaky=(), broken=(), denied=()):
        super().__init__(("127.0.0.1", 0), Handler)
        self.limit, self.flaky, self.broken, self.denied = limit, set(flaky), broken, denied
        self.times, self.refused, self.closed_until = [], collections.Counter(), 0
        self.lock = threading.Lock()
        # Another way to write 127.0.0.1, which itself is never slowed down.
        self.url = "http://127.1:%d/" % self.server_port
        threading.Thread(target=self.serve_forever, daemon=True).start()

    def answer(self, name):
        with self.lock:
            now = time.monotonic()
            self.times.append(now)
            if now >= self.closed_until and len([t for t in self.times if t > now - 1]) > self.limit:
                self.closed_until = now + WAIT - 0.5
            code = 200
            if now < self.closed_until:
                code = 429
            elif name in self.denied:
                code = 401
            elif name in self.broken or name in self.flaky:
                self.flaky.discard(name)
                code = 503
            if code != 200:
                self.refused[code] += 1
            return code


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        name = self.path[1:]
        code = self.server.answer(name)
        body = ("file " + name if code == 200 else "refused").encode()
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Retry-After", "0")
        if code == 401:
            self.send_header("X-IPkg-Error", "MNT")
        self.end_headers()
        self.wfile.write(body)

    def handle(self):
        try:
            super().handle()
        except ConnectionResetError:    # the client stopped
            pass

    def log_message(self, *args):
        pass


def new_engine(rate):
    gs.PKG_CLIENT_MAX_REQUEST_RATE = rate
    gs.pkg_client_too_many_wait, gs.pkg_client_unavailable_wait = WAIT, 0.1
    xport = mock.MagicMock()
    xport.stats.__getitem__.return_value.consecutive_errors = 0
    return engine.CurlTransportEngine(xport)


def versions(server):
    """Ask for versions/0, the first request of every command."""
    uri = mock.Mock(uri=server.url, proxy=None, runtime_proxy=None, ssl_cert=None, ssl_key=None, system=False)
    uri.key = lambda: (server.url, None)
    return repo.HTTPRepo(mock.MagicMock(), uri, new_engine(0)).get_versions().read()


def fetch(server, n, rate, cancel_after=None):
    """Download n files at once; returns the seconds it took."""
    e = new_engine(rate)
    start = time.monotonic()
    track = mock.Mock(spec=["check_cancelation"])
    track.check_cancelation = lambda: bool(cancel_after and time.monotonic() - start > cancel_after)
    with tempfile.TemporaryDirectory() as d:
        for i in range(n):
            e.add_url(server.url + str(i), filepath=os.path.join(d, str(i)), repourl=server.url,
                      progclass=repo.ProgressCallback, progtrack=track)
        cpu = time.process_time()
        while e.pending:
            e.run()
        fetch.cpu = time.process_time() - cpu
        failed, done = e.check_status(good_reqs=True)
        assert not failed, failed
        assert len(done) == n, len(done)
        for i in range(n):
            assert open(os.path.join(d, str(i))).read() == "file %d" % i
    return time.monotonic() - start


def raises(what, call, *args, **kw):
    start = time.monotonic()
    try:
        call(*args, **kw)
    except what as e:
        return e, time.monotonic() - start
    raise AssertionError("no " + what.__name__)


s = Server(); took = fetch(s, 200, 40)
assert 4.5 < took < 7, took
gaps = max(len([1 for u in s.times if t <= u < t + 1]) for t in s.times)
assert gaps <= 55, gaps
print("40 a second: 200 files in %.1f s, at most %d in any second, %.2f s of processor time" % (took, gaps, fetch.cpu))

s = Server(); took = fetch(s, 2000, 0)
print("no limit: 2000 files in %.1f s" % took)
assert took < 15, took

s = Server(limit=300); took = fetch(s, 900, 0)
assert s.refused[429], "never refused"
print("refused with 429 %d times, still got all 900 files in %.1f s" % (s.refused[429], took))

s = Server(flaky=map(str, range(0, 200, 20))); took = fetch(s, 200, 0)
assert s.refused[503] == 10, s.refused
print("10 requests refused with 503 once: got all files in %.1f s" % took)

s = Server(broken=["7"]); e, took = raises(tx.TransportProtoError, fetch, s, 20, 0)
assert e.code == 503 and s.refused[503] == 1 + gs.pkg_client_unavailable_retries, (e, s.refused)
print("a file that is always refused is an error after %d tries" % s.refused[503])

s = Server(); s.closed_until = time.monotonic() + 60
e, took = raises(api_errors.CanceledException, fetch, s, 5, 0, cancel_after=0.7)
assert took < 1.6, took
print("canceled during the wait after %.1f s" % took)

s = Server(); s.closed_until = time.monotonic() + 1
assert versions(s) == b"file versions/0/" and s.refused[429] == 1, s.refused
print("a command's first request is refused: waits and goes on")
s = Server(denied=["versions/0/"]); e, took = raises(tx.TransportProtoError, versions, s)
assert e.code == 401 and "maintenance" in e.details, (e, e.details)
print("the reason a server gives for 401 still gets through")

s = Server(broken=["3"]); s.url = s.url.replace("127.1", "127.0.0.1")
e, took = raises(tx.TransportProtoError, fetch, s, 5, 1)
assert s.refused[503] == 1 and took < 1, (s.refused, took)
print("the local system is not slowed down, and its refusal is an error at once")
print("PACE PASSED")
