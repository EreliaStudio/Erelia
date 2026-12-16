"""Bounded ordered TCP delay/jitter proxy for the loopback integration test.

Delay is per direction; TCP ordering is preserved. This models application
transport delay and jitter, not Internet packet loss or congestion control.
"""
import queue
import random
import socket
import socketserver
import threading
import time


class LatencyProxy(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True

    def __init__(self, rtt_ms, jitter_ms, congestion_ms=0):
        self.delay = rtt_ms / 2000
        self.jitter = jitter_ms / 1000
        self.congestion = congestion_ms / 1000
        self.started = time.monotonic()
        self.connection_number = 0
        super().__init__(("127.0.0.1", 0), Relay)

    def start(self):
        threading.Thread(target=self.serve_forever, daemon=True).start()
        return self.server_address[1]


class Relay(socketserver.BaseRequestHandler):
    def handle(self):
        number = self.server.connection_number
        self.server.connection_number += 1
        with socket.create_connection(("127.0.0.1", 8765), timeout=5) as upstream:
            upstream.settimeout(None)
            self.request.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            upstream.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            stop = threading.Event()

            def pump(source, target, seed):
                pending = queue.Queue(maxsize=256)
                rng = random.Random(seed)

                def read():
                    last_due = 0.0
                    try:
                        while not stop.is_set():
                            data = source.recv(8192)
                            if not data:
                                break
                            now = time.monotonic()
                            phase = (now - self.server.started) % 4
                            # Brief periodic stalls with ordered release, modeling a
                            # bounded queueing burst rather than loss/reordering.
                            burst = max(0, self.server.congestion - phase)
                            due = max(last_due, now + burst + max(
                                0, self.server.delay + rng.uniform(-self.server.jitter, self.server.jitter)))
                            last_due = due
                            while not stop.is_set():
                                try:
                                    pending.put((due, data), timeout=0.1)
                                    break
                                except queue.Full:
                                    pass
                    except OSError:
                        pass
                    finally:
                        stop.set()

                threading.Thread(target=read, daemon=True).start()
                try:
                    while not stop.is_set():
                        try:
                            due, data = pending.get(timeout=0.1)
                        except queue.Empty:
                            continue
                        if stop.wait(max(0, due - time.monotonic())):
                            break
                        target.sendall(data)
                except OSError:
                    pass
                finally:
                    stop.set()

            threads = [threading.Thread(target=pump, args=(self.request, upstream, number * 2), daemon=True),
                       threading.Thread(target=pump, args=(upstream, self.request, number * 2 + 1), daemon=True)]
            for thread in threads:
                thread.start()
            stop.wait()
            for sock in (self.request, upstream):
                try:
                    sock.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
            for thread in threads:
                thread.join(timeout=1)
