"""Send the control socket and the MCP server what they should not get: broken, huge, slow and abandoned requests,
many clients at once and every permission one at a time. Kiwi must answer or drop each one, run none that was not
allowed, and go on working for the others."""

import json
import os
import random
import signal
import socket
import subprocess
import threading
import time

from kiwi_harness import MAIN, Kiwi

LIMIT = 64 * 1024


def connect(kiwi):
    client = socket.socket(socket.AF_UNIX)
    client.settimeout(10)
    client.connect(f"/tmp/kiwi-control-{os.geteuid()}/{kiwi.name}.sock")
    return client


def exchange(kiwi, data, end=True):
    """The reply, or None when Kiwi dropped the client."""
    with connect(kiwi) as client:
        try:
            client.sendall(data)
            if end:
                client.shutdown(socket.SHUT_WR)
            reply = b""
            while piece := client.recv(65536):
                reply += piece
        except (BrokenPipeError, ConnectionResetError):
            return None
        return json.loads(reply) if reply else None


def ask(kiwi, action, **fields):
    return exchange(kiwi, json.dumps({"version": 1, "action": action, **fields}).encode())


def malformed(kiwi):
    for data in (b"{", b"null", b"[]", b"7", b'"x"', b"{}", b"\xff\xfe\x00", b"[" * 60000, b'{"version":1,"action":"list"} trailing', b'{"version":1,"version":1}',
                 b'{"version":1,"action":null}', b'{"version":1,"action":["list"]}', b'{"version":1e999,"action":"list"}', b'{"version":1,"action":"list","window_id":"1"}',
                 b'{"version":1,"action":"list","window_id":1.5}', b'{"version":1,"action":"get-text","pane_id":-1}', b'{"version":1,"action":"events","after":-1}',
                 b'{"version":1,"action":"run-command","pane_id":1,"command":"a\\u0000b"}', b'{"version":1,"action":"send-keys","pane_id":1,"keys":{"a":1}}',
                 b'{"version":1,"action":"send-keys","pane_id":1,"keys":[[]]}', b'{"version":1,"action":"wait","pane_id":1,"for":"prompt","timeout":1e9}'):
        reply = exchange(kiwi, data)
        assert reply and "error" in reply and reply["code"] in ("invalid-request", "unknown-action", "unsupported-version"), (data[:60], reply)
    assert exchange(kiwi, b"") is None
    source = json.dumps({"version": 1, "action": "wait", "pane_id": 1, "for": "text", "text": "zzz", "timeout": 0}).encode()
    chance = random.Random(7)
    for _ in range(300):
        data = bytearray(source)
        for _ in range(chance.randint(1, 6)):
            data[chance.randrange(len(data))] = chance.randrange(256)
        reply = exchange(kiwi, bytes(data))
        assert reply and ("error" in reply or "result" in reply), data


def huge_and_slow(kiwi):
    text = json.dumps({"version": 1, "action": "compare-texts", "old": "", "new": ""}).encode()
    full = text + b" " * (LIMIT - len(text))
    assert "result" in exchange(kiwi, full), "a request of exactly the limit"
    assert exchange(kiwi, full + b" ") is None, "one byte more is dropped"
    assert exchange(kiwi, b"x" * 4_000_000) is None
    started = time.monotonic()
    assert exchange(kiwi, b'{"version":1,', end=False) is None, "a client that never ends its request"
    assert 2 < time.monotonic() - started < 6
    with connect(kiwi) as client:  # one byte at a time does not buy more time
        try:
            for _ in range(60):
                client.send(b" ")
                time.sleep(0.1)
            raise AssertionError("a dripping client was kept")
        except (BrokenPipeError, ConnectionResetError):
            pass
    # Replies that nobody reads.
    readers = []
    for _ in range(10):
        client = connect(kiwi)
        client.sendall(b'{"version":1,"action":"settings-list"}')
        client.shutdown(socket.SHUT_WR)
        readers.append(client)
    assert "result" in ask(kiwi, "list")
    for client in readers:
        client.close()


def crowd(kiwi):
    """More clients than Kiwi serves at once all get an answer, and it stays quick."""
    failures, slowest = [], [0.0]

    def one(number):
        for _ in range(5):
            started = time.monotonic()
            try:
                reply = ask(kiwi, "compare-texts", old=str(number), new="x")
                if "result" not in reply:
                    failures.append(reply)
            except (OSError, TypeError) as error:
                failures.append(repr(error))
            slowest[0] = max(slowest[0], time.monotonic() - started)

    threads = [threading.Thread(target=one, args=(number,)) for number in range(60)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    assert not failures, (len(failures), failures[:3])
    return slowest[0]


def abandoned(kiwi, pane):
    request = json.dumps({"version": 1, "action": "wait", "pane_id": pane, "for": "text", "text": "never", "timeout": 50}).encode()

    def park():
        client = connect(kiwi)
        client.sendall(request)
        client.shutdown(socket.SHUT_WR)
        return client

    waiting = [park() for _ in range(8)]
    time.sleep(0.3)
    late = {"for": "text", "text": "never", "timeout": 0.2}
    assert ask(kiwi, "wait", pane_id=pane, **late)["code"] == "busy"
    assert "result" in ask(kiwi, "list"), "others are served meanwhile"
    for client in waiting:
        client.close()
    time.sleep(0.3)
    assert ask(kiwi, "wait", pane_id=pane, **late)["code"] == "timeout", "clients that left free their places"
    for _ in range(40):  # gone before the answer
        client = connect(kiwi)
        client.sendall(b'{"version":1,"action":"settings-list"}')
        client.close()
    assert "result" in ask(kiwi, "list")
    # Killed while it waits, as an agent's server may be.
    child = subprocess.Popen([*MAIN, "ctl", kiwi.name, "run-command", str(pane), "sleep 30"], stdout=subprocess.DEVNULL)
    time.sleep(0.6)
    child.send_signal(signal.SIGKILL)
    child.wait()
    assert ask(kiwi, "run-command", pane_id=pane, command="echo no")["code"] == "busy", "the command itself goes on"
    assert "result" in ask(kiwi, "send-keys", pane_id=pane, keys=["ctrl+c"])


def permissions():
    """Each permission alone allows its own actions and no other."""
    with Kiwi() as kiwi:
        actions = kiwi("api", "list")["actions"]
        pane = kiwi("list")["windows"][0]["tabs"][0]["panes"][0]["id"]
        kiwi("wait", pane, "prompt", "--timeout", 20)
        described = {action["name"]: kiwi("api", "describe", action["name"])["params"] for action in actions}
        before = (kiwi.directory / "config").read_text()
        for granted in ("state", "content", "control", "input", "settings"):
            kiwi.access_for_tests(granted)
            for action in actions:
                fields = {}
                for name in described[action["name"]]["required"]:
                    spec = described[action["name"]]["properties"][name]
                    fields[name] = spec["enum"][0] if "enum" in spec else 4242 if spec["type"] == "integer" else ["enter"] if spec["type"] == "array" else "/no/such" if spec.get("pattern") == "^/" else "no-such"
                if action["name"] in ("new-window", "undo-close", "reload", "close-window"):
                    fields["window_id" if action["name"] in ("undo-close", "close-window") else "nothing"] = 4242  # valid only for those, so nothing opens
                reply = ask(kiwi, action["name"], **fields)
                allowed = action["permission"] == granted and action["name"] not in ("run-command", "browser-run", "browser-screenshot")  # these always need a second one
                assert (reply.get("code") != "denied") == allowed or "nothing" in fields, (granted, action, reply)
        # Values that need more than their action does.
        kiwi.access_for_tests("settings")
        for name in ("script", "import", "profile"):
            assert ask(kiwi, "settings-set", name=name, value="/x")["code"] == "denied" and ask(kiwi, "settings-reset", name=name)["code"] == "denied", name
        kiwi.access_for_tests("input")
        assert ask(kiwi, "run-command", pane_id=pane, command="echo no")["code"] == "denied", "it would show what it printed"
        kiwi.access_for_tests("control")
        for name in ("paste", "lua:anything"):
            assert ask(kiwi, "run-action", window_id=1, name=name)["code"] == "denied", name
        kiwi.access_for_tests("full")
        assert (kiwi.directory / "config").read_text() == before
        text = ask(kiwi, "get-text", pane_id=pane)["result"]["text"]
        assert "no-such" not in text and "echo no" not in text, text


def mcp(kiwi):
    def serve(*options):
        return subprocess.Popen([*MAIN, "ctl", kiwi.name, "mcp", *options], stdin=subprocess.PIPE, stdout=subprocess.PIPE)

    def line(**message):
        return json.dumps({"jsonrpc": "2.0", **message}).encode() + b"\n"

    server = serve()
    server.stdin.write(b"\n\n{\n" + b"x" * 5_000_000 + b"\n" + line(id=1, method="ping"))
    server.stdin.flush()
    replies = [json.loads(server.stdout.readline()) for _ in range(3)]
    assert [reply.get("error", {}).get("code") for reply in replies] == [-32700, -32600, None] and replies[2]["id"] == 1, replies
    message = line(id=2, method="tools/call", params={"name": "list"})
    for byte in message:  # in the smallest pieces
        server.stdin.write(bytes([byte]))
        server.stdin.flush()
    assert json.loads(json.loads(server.stdout.readline())["result"]["content"][0]["text"])["windows"]
    server.stdin.write(line(id=3, method="ping")[:-1])  # no line end before the input ends
    assert json.loads(server.communicate(timeout=10)[0])["id"] == 3 and server.returncode == 0
    # Several servers at once, one of which stops reading.
    servers = [serve("--read-only") for _ in range(6)]
    for index, server in enumerate(servers):
        server.stdin.write(line(id=index, method="tools/list") * 3)
        server.stdin.flush()
    for index, server in enumerate(servers[1:], 1):
        for _ in range(3):
            assert json.loads(server.stdout.readline())["id"] == index
        server.stdin.close()
        assert server.wait(timeout=10) == 0
        server.stdout.close()
    servers[0].stdout.close()
    servers[0].stdin.close()
    servers[0].wait(timeout=10)
    # No Kiwi of that name: every call says so, and the server lives on for when there is one.
    lost = subprocess.run([*MAIN, "ctl", "nobody-" + kiwi.name[-8:], "mcp"], input=line(id=1, method="tools/call", params={"name": "list"}) + line(id=2, method="ping"), capture_output=True, timeout=10)
    replies = [json.loads(reply) for reply in lost.stdout.splitlines()]
    assert replies[0]["result"]["isError"] and replies[1]["id"] == 2, replies


with Kiwi() as kiwi:
    pane = kiwi("list")["windows"][0]["tabs"][0]["panes"][0]["id"]
    kiwi("wait", pane, "prompt", "--timeout", 20)
    malformed(kiwi)
    huge_and_slow(kiwi)
    slowest = crowd(kiwi)
    abandoned(kiwi, pane)
    mcp(kiwi)
    kiwi("wait", pane, "prompt", "--timeout", 20)
    assert kiwi("run-command", pane, "echo still here")["output"] == "still here\n"
permissions()
print(f"Control abuse passed: malformed, huge, slow and abandoned requests, 60 clients at once (slowest answer {slowest * 1000:.0f} ms), "
      "each permission alone, and the MCP server with broken, endless and split input.")
