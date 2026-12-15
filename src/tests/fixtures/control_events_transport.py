"""Exercise waiting event reads, subscriptions and the API description over the
real control socket and CLI, on Linux and macOS, without opening a window."""

import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
import uuid


LUA = os.environ.get("LUAJIT", "luajit")
NAME = "events-" + uuid.uuid4().hex[:16]
SERVER = """
local ffi = require('ffi')
ffi.cdef[[int usleep(unsigned int);]]
local Socket = require('kiwi.platform.control_socket')
local Control = require('kiwi.app.workspace_control')
local server = assert(Socket.listen(os.getenv('KIWI_TEST_CONTROL')))
local control = Control.new({ controllers = {}, controller = function() end }, server)
local glib
if ffi.os == 'Linux' then
  -- The Linux listener uses GLib sources; iterate the default context like the app's loop does.
  ffi.cdef[[int g_main_context_iteration(void *context, int may_block);]]
  glib = ffi.load('libglib-2.0.so.0')
end
local directory = os.getenv('KIWI_TEST_DIR')
local function take(name)
  local path = directory .. '/' .. name
  local file = io.open(path)
  if file then file:close(); os.remove(path); return true end
end
io.stdout:write('ready\\n'); io.stdout:flush()
while true do
  if glib then while glib.g_main_context_iteration(nil, 0) ~= 0 do end end
  control:drain()
  if take('focus') then control:publish_window('window-focused', 1) end
  if take('blur') then control:publish_window('window-blurred', 1) end
  if take('quit') then break end
  control:flush()
  ffi.C.usleep(2000)
end
assert(control.waiting == 0, 'waiting clients leaked: ' .. control.waiting)
server:close()
"""


def ctl(*args, check=True, timeout=10):
    completed = subprocess.run([LUA, "src/kiwi/app/main.lua", "ctl", NAME, *args], capture_output=True,
                               text=True, timeout=timeout)
    if check and completed.returncode != 0:
        raise AssertionError(f"ctl {' '.join(args)} failed: {completed.stderr.strip()}")
    return completed


def background(*args):
    return subprocess.Popen([LUA, "src/kiwi/app/main.lua", "ctl", NAME, *args], stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True)


def touch(directory, name):
    (directory / name).write_text("")


def exercise(directory):
    described = json.loads(ctl("api", "list").stdout)
    assert described["version"] == 1
    assert "events" in [action["name"] for action in described["actions"]]
    assert "window-focused" in [event["name"] for event in described["events"]]
    schema = json.loads(ctl("api", "describe", "events").stdout)
    assert schema["params"]["properties"]["wait"]["maximum"] == 60
    rejected = ctl("api", "call", "list", '{"colour":"red"}', check=False)
    assert rejected.returncode == 2 and "unknown field for list: colour" in rejected.stderr, rejected.stderr

    # A waiting read answers as soon as a matching event arrives.
    cursor = json.loads(ctl("events").stdout)["cursor"]
    began = time.monotonic()
    waiting = background("events", str(cursor), "--wait", "20", "--kind", "window-focused")
    time.sleep(0.5)
    touch(directory, "blur")
    time.sleep(0.3)
    assert waiting.poll() is None, "a non-matching event answered the read"
    touch(directory, "focus")
    stdout, stderr = waiting.communicate(timeout=10)
    elapsed = time.monotonic() - began
    assert waiting.returncode == 0, stderr
    batch = json.loads(stdout)
    assert [event["kind"] for event in batch["events"]] == ["window-focused"], batch
    assert elapsed < 5, elapsed

    # With nothing to report it answers with an empty batch at its deadline.
    cursor = batch["cursor"]
    began = time.monotonic()
    expired = json.loads(ctl("events", str(cursor), "--wait", "1").stdout)
    elapsed = time.monotonic() - began
    assert expired["events"] == [] and expired["cursor"] == cursor, expired
    assert 0.9 <= elapsed < 4, elapsed

    # A subscription prints one JSON line per event and stops after --count.
    subscribed = background("subscribe", "--kind", "window-blurred", "--count", "2")
    time.sleep(0.5)
    touch(directory, "blur")
    time.sleep(0.3)
    touch(directory, "focus")
    time.sleep(0.3)
    touch(directory, "blur")
    stdout, stderr = subscribed.communicate(timeout=10)
    assert subscribed.returncode == 0, stderr
    lines = [json.loads(line) for line in stdout.splitlines()]
    assert [event["kind"] for event in lines] == ["window-blurred", "window-blurred"], lines
    assert lines[0]["sequence"] < lines[1]["sequence"]

    # Waiting clients are capped; one that disconnects frees its place.
    cursor = json.loads(ctl("events").stdout)["cursor"]
    parked = [background("events", str(cursor), "--wait", "30") for _ in range(8)]
    time.sleep(1)
    refused = ctl("events", str(cursor), "--wait", "5", check=False)
    assert refused.returncode == 2 and "too many clients are waiting" in refused.stderr, refused.stderr
    parked[0].kill()
    parked[0].wait()
    touch(directory, "focus")
    for process in parked[1:]:
        stdout, stderr = process.communicate(timeout=10)
        assert process.returncode == 0, stderr
        assert json.loads(stdout)["events"][0]["kind"] == "window-focused"
    # Plain requests still work while clients wait.
    assert json.loads(ctl("list").stdout) == {"windows": []}


with tempfile.TemporaryDirectory(prefix="kiwi-control-events-") as name:
    directory = Path(name)
    runtime = directory / "runtime"
    runtime.mkdir(mode=0o700)
    os.environ.setdefault("XDG_RUNTIME_DIR", str(runtime))
    if os.uname().sysname == "Linux":
        os.environ["XDG_RUNTIME_DIR"] = str(runtime)
    env = dict(os.environ, KIWI_TEST_CONTROL=NAME, KIWI_TEST_DIR=str(directory))
    with subprocess.Popen([LUA, "-e", SERVER], env=env, stdout=subprocess.PIPE, text=True) as child:
        try:
            assert child.stdout.readline().strip() == "ready"
            exercise(directory)
            touch(directory, "quit")
            # The closing server must not have leaked a waiting client.
            assert child.wait(timeout=60) == 0
        finally:
            if child.poll() is None:
                child.terminate()
                child.wait(timeout=5)
print("Control events passed: API description, schema rejection, waiting reads, deadline expiry, "
      "subscriptions, the waiting-client cap and plain requests during waits.")
