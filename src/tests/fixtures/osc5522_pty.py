"""Send clipboard OSC requests through the production terminal's raw PTY."""
import base64
import json
import os
from pathlib import Path
import re
import selectors
import sys
import time
import tty

directory = Path(sys.argv[1])
tty.setraw(sys.stdin.fileno())
request_path = directory / "request.json"
response_path = directory / "response.json"
selector = selectors.DefaultSelector()
selector.register(sys.stdin, selectors.EVENT_READ)
(directory / "ready").touch()
# X11 sends standalone Control_L and Shift_L key events with all-keys reporting.
paste_modifiers = re.compile(rb"(?:\x1b\[(?:65505|65507);[1-8]:[13]u)*")


def read_block(deadline):
    if not selector.select(max(0, deadline - time.monotonic())):
        raise RuntimeError("Kiwi PTY input timed out")
    block = os.read(sys.stdin.fileno(), 65536)
    if not block:
        raise RuntimeError("PTY closed before the expected response")
    return block


def report(value):
    staging = response_path.with_suffix(".tmp")
    staging.write_text(json.dumps(value))
    staging.replace(response_path)


while True:
    if not request_path.exists():
        time.sleep(0.01)
        continue
    request = json.loads(request_path.read_text())
    request_path.unlink()
    if request.get("quit"):
        break
    deadline = time.monotonic() + 6
    if "packet" in request:
        sys.stdout.buffer.write(base64.b64decode(request["packet"]))
        sys.stdout.buffer.flush()
    if "key_paste" in request:
        expected = base64.b64decode(request["key_paste"])
        received = bytearray()
        while len(received) < len(expected):
            received.extend(read_block(deadline))
        assert received == expected, "ordinary paste sent unexpected PTY bytes"
        report({"paste": "success"})
        continue
    pending, replies = bytearray(), []
    while True:
        pending.extend(read_block(deadline))
        end = b"\x1b\\"
        while end in pending:
            frame, _, remaining = pending.partition(end)
            pending = remaining
            match = re.search(rb"\x1b\]5522;([^\x1b]*)$", frame)
            if request.get("paste_event") and (not match or not paste_modifiers.fullmatch(frame[:match.start()])):
                report({"error": "unexpected PTY input before the paste event"})
                sys.exit(1)
            if not match:
                continue
            header, _, payload = match[1].partition(b";")
            fields = dict(pair.split("=", 1) for pair in header.decode("ascii").split(":"))
            replies.append([fields, payload.decode("ascii")])
        if replies and replies[-1][0]["status"] in request["final"]:
            if request.get("paste_event") and not paste_modifiers.fullmatch(pending):
                report({"error": "unexpected PTY input after the paste event"})
                sys.exit(1)
            report(replies)
            break
