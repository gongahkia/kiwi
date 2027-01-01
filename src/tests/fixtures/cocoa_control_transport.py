"""Exercise the real macOS socket and CLI without initializing GLFW."""

import json
import os
from pathlib import Path
import socket
import subprocess
import time
import uuid


LUA = os.environ.get("LUAJIT", "luajit")
NAME = "test-" + uuid.uuid4().hex[:20]
PATH = Path(f"/tmp/kiwi-control-{os.geteuid()}/{NAME}.sock")
SERVER = """
local ffi = require('ffi')
ffi.cdef[[int usleep(unsigned int);]]
local Socket = require('kiwi.platform.control_socket')
local server = assert(Socket.listen(os.getenv('KIWI_TEST_CONTROL')))
assert(Socket.listen(os.getenv('KIWI_TEST_CONTROL')) == nil)
local done = false
local function handle(request)
  if request == 'quit' then done = true; return 'bye' end
  if request == 'large' then return ('x'):rep(Socket.maximum_reply) end
  if request == ('p'):rep(Socket.maximum_request) then return 'limit' end
  assert(request == '{"action":"list","version":1}', 'unexpected packet or rejected request dispatched')
  return '{"result":{"windows":[]},"version":1}'
end
while not done do
  server:drain(handle)
  ffi.C.usleep(1000)
end
server:close()
"""


def connect():
    stream = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    stream.settimeout(4)
    stream.connect(str(PATH))
    return stream


def request(*chunks):
    with connect() as stream:
        for chunk in chunks:
            stream.sendall(chunk)
        stream.shutdown(socket.SHUT_WR)
        with stream.makefile("rb") as reply:
            return reply.read()


def start():
    return subprocess.Popen([LUA, "-e", SERVER], env=dict(os.environ, KIWI_TEST_CONTROL=NAME))


def wait_for_reply(process):
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline and process.poll() is None:
        try:
            return request(b"p" * 65536)
        except (ConnectionRefusedError, FileNotFoundError):
            time.sleep(0.01)
    raise AssertionError("the control server did not start")


def killed():
    with start() as first:
        assert wait_for_reply(first) == b"limit"
        first.kill()
    assert PATH.is_socket(), "a killed server should leave its socket behind"


def exercise(process):
    deadline = time.monotonic() + 5
    while not PATH.exists() and process.poll() is None and time.monotonic() < deadline:
        time.sleep(0.01)
    assert PATH.is_socket() and process.poll() is None
    assert PATH.parent.stat().st_mode & 0o777 == 0o700
    with connect() as stalled:
        stalled.sendall(b"never complete")
        result = subprocess.run([LUA, "src/kiwi/app/main.lua", "ctl", NAME, "list"],
                                check=True, capture_output=True, timeout=5)
        assert json.loads(result.stdout) == {"windows": []}
        assert request(b"p" * 30000, b"p" * 35536) == b"limit"
        assert request(b"p" * 65537) == b""
        assert stalled.recv(1) == b""
    assert request(b"large") == b"x" * (192 * 1024)
    assert request(b"quit") == b"bye"
    assert process.wait(timeout=5) == 0 and not PATH.exists()


killed()
with start() as child:
    try:
        assert wait_for_reply(child) == b"limit", "a name left by a killed server should work again"
        exercise(child)
    finally:
        if child.poll() is None:
            child.terminate()
            child.wait(timeout=5)
        PATH.unlink(missing_ok=True)
print("Cocoa control passed: real CLI, framing, size limits, connection expiry, duplicate name, a name left by a killed server, and socket cleanup.")
