#!/usr/bin/env python3
"""Asks a running Helium (or any Chromium) through its DevTools port.

For the checks on the headset: it runs there, next to the browser, and
talks to 127.0.0.1 only. Start the browser with --remote-debugging-port=PORT.
Python's standard library only.

  cdp.py PORT version                 browser and protocol version
  cdp.py PORT gpu                     SystemInfo.getInfo: GPU, features, decoders
  cdp.py PORT open URL                opens a tab, prints its target id
  cdp.py PORT close TARGET            closes a tab
  cdp.py PORT tabs                    the open tabs
  cdp.py PORT eval TARGET JS          evaluates JS in the tab (promises awaited)
  cdp.py PORT media TARGET SECONDS [JS]

A call waits up to CDP_TIMEOUT seconds for its answer (default 60).
      listens to the Media domain of the tab for SECONDS, after running JS
      (for example one that starts a video), and prints every player's
      properties (kVideoDecoderName, kIsPlatformVideoDecoder ...), events
      and errors as JSON
"""
import base64
import json
import os
import socket
import struct
import sys
import time
import urllib.request


class WS:
    """Enough of RFC 6455 for DevTools on loopback (from frame/steam-shortcut.py)."""

    def __init__(self, url):
        host_port, path = url[len("ws://"):].split("/", 1)
        host, port = host_port.split(":")
        self.s = socket.create_connection((host, int(port)), timeout=float(os.environ.get("CDP_TIMEOUT", 60)))
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall((f"GET /{path} HTTP/1.1\r\nHost: {host_port}\r\nUpgrade: websocket\r\n"
                        f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\n"
                        "Sec-WebSocket-Version: 13\r\n\r\n").encode())
        buf = b""
        while b"\r\n\r\n" not in buf:
            chunk = self.s.recv(4096)
            if not chunk:
                raise EOFError("connection closed during the websocket handshake")
            buf += chunk
        if b" 101 " not in buf.split(b"\r\n", 1)[0]:
            sys.exit("websocket handshake failed: " + buf.split(b"\r\n", 1)[0].decode())
        self.rest = buf.split(b"\r\n\r\n", 1)[1]
        self.next_id = 0

    def _read(self, n):
        while len(self.rest) < n:
            chunk = self.s.recv(1 << 20)
            if not chunk:
                raise EOFError
            self.rest += chunk
        out, self.rest = self.rest[:n], self.rest[n:]
        return out

    def send(self, text):
        data = text.encode()
        mask = os.urandom(4)
        n = len(data)
        head = bytes([0x81]) + (bytes([0x80 | n]) if n < 126 else
                                bytes([0x80 | 126]) + struct.pack(">H", n) if n < 65536 else
                                bytes([0x80 | 127]) + struct.pack(">Q", n))
        self.s.sendall(head + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(data)))

    def recv(self):
        msg = b""
        while True:
            b0, b1 = self._read(2)
            n = b1 & 0x7f
            if n == 126:
                n = struct.unpack(">H", self._read(2))[0]
            elif n == 127:
                n = struct.unpack(">Q", self._read(8))[0]
            msg += self._read(n)
            if b0 & 0x80:
                return json.loads(msg.decode())

    def call(self, method, params=None, events=None):
        self.next_id += 1
        my_id = self.next_id
        self.send(json.dumps({"id": my_id, "method": method, "params": params or {}}))
        while True:
            reply = self.recv()
            if reply.get("id") == my_id:
                if "error" in reply:
                    sys.exit(f"{method}: {reply['error']}")
                return reply.get("result", {})
            if events is not None and "method" in reply:
                events.append(reply)


def http(port, path, method="GET"):
    request = urllib.request.Request(f"http://127.0.0.1:{port}{path}", method=method)
    return json.load(urllib.request.urlopen(request, timeout=30))


def browser(port):
    return WS(http(port, "/json/version")["webSocketDebuggerUrl"])


def page(port, target):
    return WS(f"ws://127.0.0.1:{port}/devtools/page/{target}")


def evaluate(ws, js, events=None):
    result = ws.call("Runtime.evaluate", {"expression": js, "awaitPromise": True, "userGesture": True,
                                          "returnByValue": True}, events)
    if "exceptionDetails" in result:
        sys.exit("JS error: " + json.dumps(result["exceptionDetails"])[:800])
    return result.get("result", {}).get("value")


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    port, command, args = sys.argv[1], sys.argv[2], sys.argv[3:]
    if command == "version":
        print(json.dumps(http(port, "/json/version"), indent=1))
    elif command == "gpu":
        print(json.dumps(browser(port).call("SystemInfo.getInfo"), indent=1))
    elif command == "open":
        print(browser(port).call("Target.createTarget", {"url": args[0]})["targetId"])
    elif command == "close":
        browser(port).call("Target.closeTarget", {"targetId": args[0]})
    elif command == "tabs":
        for t in http(port, "/json/list"):
            if t["type"] == "page":
                print(t["id"], t["url"])
    elif command == "eval":
        print(json.dumps(evaluate(page(port, args[0]), args[1]), indent=1))
    elif command == "media":
        ws = page(port, args[0])
        seconds = float(args[1])
        events = []
        ws.call("Media.enable", events=events)
        if len(args) > 2:
            evaluate(ws, args[2], events)
        ws.s.settimeout(0.5)
        end = time.time() + seconds
        while time.time() < end:
            try:
                events.append(ws.recv())
            except (socket.timeout, TimeoutError):
                pass
        players = {}
        for e in events:
            p = e.get("params", {})
            pid = p.get("playerId")
            if pid is None:
                continue
            player = players.setdefault(pid, {"properties": {}, "events": [], "errors": [], "messages": []})
            if e["method"] == "Media.playerPropertiesChanged":
                for prop in p["properties"]:
                    player["properties"][prop["name"]] = prop["value"]
            elif e["method"] == "Media.playerEventsAdded":
                player["events"] += [ev.get("value") for ev in p["events"]]
            elif e["method"] == "Media.playerErrorsRaised":
                player["errors"] += p["errors"]
            elif e["method"] == "Media.playerMessagesLogged":
                player["messages"] += [m.get("message") for m in p["messages"]]
        print(json.dumps(players, indent=1))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
