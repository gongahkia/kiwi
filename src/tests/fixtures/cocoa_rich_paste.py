#!/usr/bin/env python3
"""Controlled PTY client for Kiwi's AppKit rich clipboard workflow."""

import base64
import os
from pathlib import Path
import select
import sys
import termios
import time
import tty

PREFIX = b"\x1b]5522;"
END = b"\x1b\\"
FORMATS = {
    b"text/plain": "Kiwi 日".encode(),
    b"text/html": b"<strong>Kiwi</strong>",
    b"image/png": base64.b64decode(
        b"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAF"
        b"gAI/ScLttAAAAABJRU5ErkJggg=="
    ),
}


def frame(fields, data=b""):
    return PREFIX + fields + (b";" + base64.b64encode(data) if data else b"") + END


def packet_stream():
    pending = b""
    while True:
        deadline = time.monotonic() + 12
        while True:
            start = pending.find(PREFIX)
            end = pending.find(END, start + len(PREFIX)) if start >= 0 else -1
            if end >= 0:
                body = pending[start + len(PREFIX):end]
                pending = pending[end + len(END):]
                fields, _, data = body.partition(b";")
                yield dict(field.split(b"=", 1) for field in fields.split(b":")), base64.b64decode(data)
                break
            remaining = deadline - time.monotonic()
            if remaining <= 0 or not select.select([0], [], [], remaining)[0]:
                raise AssertionError("timed out waiting for an OSC 5522 frame")
            chunk = os.read(0, 4096)
            assert chunk, "PTY closed before OSC 5522 reply"
            pending += chunk
            assert len(pending) <= 32768


def exercise(work):
    packets = packet_stream()
    write = frame(b"type=write:id=fixture")
    for mime, data in FORMATS.items():
        write += frame(b"type=wdata:mime=" + base64.b64encode(mime), data)
    os.write(1, write + frame(b"type=wdata"))
    assert next(packets)[0] == {b"type": b"write", b"status": b"DONE", b"id": b"fixture"}

    types = b" ".join(FORMATS)
    os.write(1, frame(b"type=read:id=denied", types))
    assert next(packets)[0][b"status"] == b"EPERM"

    os.write(1, b"\x1b[?5522h")
    # The driver waits for this marker before sending a single user paste.
    (work / "rich-ready").write_text("ready")
    offered, _ = next(packets)
    assert offered[b"status"] == b"OK"
    token = offered[b"pw"]
    assert len(base64.b64decode(token)) == 48
    event_data, offered_formats = next(packets)
    assert event_data[b"status"] == b"DATA" and base64.b64decode(event_data[b"mime"]) == b"."
    assert all(name in offered_formats.split() for name in FORMATS)
    assert next(packets)[0][b"status"] == b"DONE"

    credential = b":pw=" + token + b":name=" + base64.b64encode(b"Kiwi test gesture")
    os.write(1, frame(b"type=read:id=one-use" + credential, types))
    assert next(packets)[0][b"status"] == b"OK"
    received = {}
    while True:
        reply, data = next(packets)
        if reply[b"status"] == b"DONE":
            break
        assert reply[b"id"] == b"one-use" and reply[b"status"] == b"DATA"
        mime = base64.b64decode(reply[b"mime"])
        received[mime] = received.get(mime, b"") + data
    assert received == FORMATS
    os.write(1, frame(b"type=read:id=reuse" + credential, types))
    assert next(packets)[0][b"status"] == b"EPERM"
    (work / "rich-result").write_text("passed")


mode = termios.tcgetattr(0)
try:
    tty.setraw(0)
    exercise(Path(sys.argv[1]))
finally:
    os.write(1, b"\x1b[?5522l")
    termios.tcsetattr(0, termios.TCSANOW, mode)
