"""Drive the whole control API and the examples over the real socket and command line, with real shells and
no window."""

import json
import os
import re
from pathlib import Path
import subprocess
import time

from kiwi_harness import MAIN, Kiwi


def settings(kiwi):
    config = kiwi.directory / "config"
    size = kiwi("settings-get", "font-size")
    assert size["value"] == "13" and size["line"] == "13" and size["applies"] == "now", size
    assert len(kiwi("settings-list")["settings"]) > 150
    assert sorted(item["name"] for item in kiwi("settings-list", "--changed")["settings"]) == ["font-size", "notes-folder"]
    cursor = kiwi.cursor()
    assert kiwi("settings-set", "theme", "nord")["applied"] is True and kiwi("themes")["current"] == "nord"
    assert kiwi("settings-set", "theme", "nord")["applied"] is True, "nothing to do is done"
    assert [item["name"] for item in kiwi("settings-list", "--query", "cursor-style", "--brief")["settings"]] == ["cursor-style", "cursor-style-blink"]
    assert "theme" in kiwi.event("settings-changed", cursor)["names"]
    assert kiwi("themes")["current"] == "nord" and "# mine\n" in config.read_text()
    kiwi("settings-set", "keybind", "ctrl+shift+f9 = new-tab", "--add")
    kiwi("settings-set", "keybind", "ctrl+shift+f8 = new-tab", "--add")
    time.sleep(0.2)
    assert len(kiwi("settings-get", "keybind")["lines"]) == 2
    kiwi("settings-reset", "keybind")
    before = config.read_text()
    assert "cursor-style" in kiwi.fails("invalid-request", "settings-set", "cursor-style", "zigzag")
    kiwi.fails("not-found", "settings-set", "no-such-setting", "1")
    kiwi.fails("invalid-request", "settings-set", "font-size", "13\nscript = /tmp/x")
    assert config.read_text() == before
    # A mistake made in an editor: the old settings stay and the line is named.
    cursor = kiwi.cursor()
    config.write_text(before + "font-size = huge\n")
    kiwi("reload")
    assert "line %d" % (before.count("\n") + 1) in kiwi.event("settings-rejected", cursor)["message"]
    assert kiwi("themes")["current"] == "nord"
    config.write_text(before)


def commands(kiwi, pane):
    assert kiwi("wait", pane, "prompt", "--timeout", 20) == {"pane_id": pane}
    assert kiwi.run(pane, "echo one")["exit_status"] == 0
    assert kiwi("command-output", pane)["output"].strip() == "one"
    assert kiwi.run(pane, "(exit 3)")["exit_status"] == 3
    listed = kiwi("commands", pane)["commands"]
    assert [item["state"] for item in listed[:2]] == ["failed", "succeeded"], listed
    assert listed[1]["command"] == "echo one" and listed[1]["cwd"] == str(kiwi.directory)
    kiwi.run(pane, "seq 1 9")
    cursor = kiwi.cursor()
    assert kiwi("fold", pane, "--folded")["folded"] is True
    assert kiwi.event("folds-changed", cursor)["pane_id"] == pane
    assert kiwi("fold", pane)["folded"] is False
    kiwi.run(pane, "date +%N")
    kiwi.run(pane, "echo marker-$((40+2))")
    found = kiwi("search", "marker-42")["panes"]
    assert found[0]["pane_id"] == pane and "marker-42" in found[0]["matches"][0]["text"], found
    time.sleep(1.2)
    kiwi.run(pane, "printf '\\033[2J\\033[H'")
    past = kiwi("rewind", pane, "--ago", 0.9)
    assert "marker-42" in past["text"] and "marker-42" not in kiwi.raw("get-text", pane).stdout, past
    history = kiwi("command-history", "--query", "ECHO")
    assert {"echo one"} <= {item["command"] for item in history["commands"]}, history
    assert any(row["name"] == "seq" for row in kiwi("command-stats", "--by", "program")["rows"])
    waiting = subprocess.Popen([*MAIN, "ctl", kiwi.name, "wait", str(pane), "text", "--text", "later-7"], stdout=subprocess.PIPE, text=True)
    time.sleep(0.4)
    kiwi("send-text", pane, "--no-paste", "sleep 0.3; echo later-$((3+4))\r")
    assert json.loads(waiting.communicate(timeout=10)[0])["line"].strip() == "later-7"
    kiwi.fails("timeout", "wait", pane, "text", "--text", "never", "--timeout", 0.3)
    kiwi.fails("not-found", "wait", 999, "prompt")
    kiwi.fails("invalid-request", "wait", pane, "text")
    compared = kiwi("compare-texts", "-", "a\nc\n", input="a\nb\n")
    assert compared["added"] == 1 and compared["lines"] == ["  a", "- b", "+ c"], compared


def running(kiwi, pane):
    """run-command, send-keys and reading output in parts, which agents and scripts use most."""
    done = kiwi("run-command", pane, "echo a; echo b; (exit 5)")
    assert (done["finished"], done["exit_status"], done["output"], done["lines"]) == (True, 5, "a\nb\n", 2) and "truncated" not in done, done
    assert kiwi("run-command", pane, "print -r -- 'two\nlines'")["output"] == "two\nlines\n"
    assert kiwi("run-command", pane, "true\n")["output"] == ""
    long = kiwi("run-command", pane, "seq 1 3000", "--maximum", 1000)
    assert long["truncated"] is True and long["lines"] == 3000 and len(long["output"]) <= 1000 and long["output"].startswith("1\n2\n") and long["output"].endswith("\n3000\n"), long
    command = long["command"]
    part = kiwi("command-output", pane, "--command", command, "--first-line", -2)
    assert part["output"] == "2999\n3000\n" and part["lines"] == 3000, part
    assert kiwi("command-output", pane, "--command", command, "--query", "299")["matches"] == 13
    # Past what the history keeps the answer says so instead of failing.
    assert kiwi("run-command", pane, "seq 1 100", "--maximum", 200)["truncated"] is True
    # Not finished in time, still running, a second command, then stopped with a key.
    slow = kiwi("run-command", pane, "echo soon; sleep 30", "--timeout", 0.5)
    assert slow["finished"] is False and slow["output"].strip() == "soon" and "exit_status" not in slow, slow
    assert "sleep 30" in kiwi.fails("busy", "run-command", pane, "echo no")
    assert "sleep 30` is still running" in kiwi.fails("timeout", "wait", pane, "command", "--after", slow["cursor"], "--timeout", 0.2)
    kiwi("send-keys", pane, "ctrl+c")
    assert kiwi("wait", pane, "command", "--after", slow["cursor"], "--timeout", 10)["exit_status"] == 130
    # until looks at what this command prints, not at what was on the screen before.
    ready = kiwi("run-command", pane, "sleep 0.3; echo 'it is ready'; sleep 30", "--until", "is ready")
    assert ready["finished"] is False and ready["line"] == "it is ready", ready
    kiwi("send-keys", pane, "ctrl+c")
    kiwi("wait", pane, "prompt", "--timeout", 10)
    # Words left at the prompt are not run together with the command.
    kiwi("send-text", pane, "echo unfinished")
    kiwi("wait", pane, "text", "--text", "echo unfinished")
    assert "typed at this prompt already" in kiwi.fails("refused", "run-command", pane, "echo no")
    assert "may lack its Return" in kiwi.fails("timeout", "wait", pane, "command", "--timeout", 0.2)
    cursor = kiwi.cursor()
    kiwi("send-keys", pane, "enter")
    kiwi("wait", pane, "command", "--after", cursor, "--timeout", 10)
    assert kiwi("command-output", pane)["output"] == "unfinished\n"
    cursor = kiwi.cursor()
    kiwi("send-text", pane, "echo entered", "--enter")
    assert kiwi("wait", pane, "command", "--after", cursor, "--timeout", 10)["exit_status"] == 0
    assert "closing quote" in kiwi("run-command", pane, "echo 'open", "--timeout", 0.5)["note"]
    kiwi("send-keys", pane, "ctrl+c")
    kiwi.fails("invalid-request", "send-keys", pane, "hyper+x")
    kiwi.fails("not-found", "run-command", 999, "x")
    # A new pane's shell may still be starting.
    beside = kiwi("split", pane, "right")["pane_id"]
    assert kiwi("run-command", beside, "echo hi")["output"] == "hi\n"
    kiwi("close", beside)


def welcome(kiwi, pane):
    """What `kiwi ctl` says to somebody who does not know it yet."""
    def run(*words):
        return subprocess.run([*MAIN, "ctl", *words], capture_output=True, text=True, timeout=20)
    first = run()
    assert first.returncode == 0 and re.search(rf"^  {kiwi.name} +1 window, 1 pane$", first.stdout, re.M) and "run-command 1" in first.stdout, first
    tree = run(kiwi.name)
    assert tree.returncode == 0 and tree.stdout.startswith("Window 1\n  Tab 1 (shown)\n   * pane 1 "), tree
    lost = run("nobody-here", "list")
    assert lost.returncode == 2 and "no Kiwi is listening as nobody-here; these are: " in lost.stderr and kiwi.name in lost.stderr, lost
    assert "did you mean run-command?" in run(kiwi.name, "run-comand", "1", "x").stderr
    assert "see kiwi ctl help" in run(kiwi.name, "zzz").stderr


def surfaces(kiwi, pane):
    cursor = kiwi.cursor()
    assert kiwi("show", "notch", "--shown")["shown"] is True and kiwi("notch")["shown"] is True
    changed = kiwi.event("surface-changed", cursor)
    assert changed["name"] == "notch" and changed["shown"] is True
    for name in ("menu-bar", "quick-terminal", "overview", "inbox", "notes"):
        assert kiwi("show", name)["shown"] is True and kiwi("show", name, "--no-shown")["shown"] is False, name
    assert kiwi("show", "settings")["shown"] is True
    kiwi("notes-add", 1, "buy kiwis", "--scope", "shared")
    assert "buy kiwis" in kiwi("notes-read", 1, "--scope", "shared")["text"]
    kiwi("notify", pane, "hello there")
    assert (kiwi.directory / "notifications").read_text() == "Kiwi: hello there\n"
    # A program asks, and the answer reaches it.
    kiwi("send-text", pane, "--no-paste", "sh -c 'printf \"\\033]7501;state=blocked:kind=question:app=robot:message=V2hpY2g=\\033\\\\\"; read a; echo got-$a'\r")
    for _ in range(50):
        needs = kiwi("inbox")["needs"]
        if needs and needs[0].get("token"):
            break
        time.sleep(0.1)
    assert needs[0]["pane_id"] == pane and needs[0].get("token"), needs
    kiwi.fails("refused", "answer", 4242, "x")
    assert kiwi("menu-bar")["icon"] == "waiting"
    kiwi("answer", needs[0]["token"], "blue")
    kiwi("wait", pane, "text", "--text", "got-blue", "--timeout", 10)
    kiwi("send-text", pane, "--no-paste", "printf '\\033]7501;clear\\033\\\\'\r")
    assert kiwi("widgets", pane)["widgets"] == []


def panes(kiwi, pane):
    cursor = kiwi.cursor()
    pinned = kiwi("pin", pane, "--command", "echo pinned", "--every", 5)["pane_id"]
    assert kiwi("pins")["pins"] == [{"pane_id": pinned, "command": "echo pinned", "cwd": str(kiwi.directory), "every": 5, "paused": False}], kiwi("pins")
    kiwi.fails("invalid-request", "pin", pane)
    kiwi("pin-control", pinned, "pause")
    kiwi("zoom-pane", pane)
    assert kiwi.event("pane-zoomed", cursor)["zoomed"] is True
    kiwi("rename", pane, "mine")
    assert kiwi.event("pane-renamed", cursor)["pane_id"] == pane
    kiwi("close", pinned)
    kiwi("run-action", 1, "scroll-to-top")
    kiwi("run-action", 1, "scroll-to-bottom")
    kiwi.fails("refused", "run-action", 1, "quit-application")
    kiwi.fails("not-found", "run-action", 1, "fly")
    assert kiwi("projects") == {"projects": []}
    kiwi.fails("not-found", "open-project", 1, "/no/such/folder")
    kiwi.fails("unknown-action", "api", "call", "teleport")
    big = "x" * 20000
    assert kiwi("compare-texts", big, big)["added"] == 0  # larger than the old 4 KiB request


def examples(kiwi, pane):
    environment = dict(os.environ, KIWI=" ".join(MAIN))
    ran = subprocess.run(["examples/automation/run-and-read.sh", kiwi.name, str(pane), "echo from-example; (exit 4)"], capture_output=True, text=True, env=environment, timeout=30)
    assert ran.returncode == 4 and ran.stdout.strip() == "from-example", ran
    # A project with a server, its tests and a flaky test.
    project = kiwi.directory / "web project"
    project.mkdir()
    (project / "Makefile").write_text("serve:\n\t@echo starting; sleep 0.3; echo listening on http://x; sleep 30\ntest:\n\t@echo all good\nflaky:\n\t@echo x >> runs; test $$(wc -l < runs) -lt 3 || { echo 'lost the race'; exit 1; }\n")
    laid = subprocess.run(["examples/automation/work-layout.sh", kiwi.name, "1", str(project), "make serve", "http://", "make test"], capture_output=True, text=True, env=environment, timeout=60)
    assert laid.returncode == 0, laid
    own = json.loads(laid.stdout)["pane_id"]
    kiwi("wait", own, "prompt", "--timeout", 20)
    tab = next(tab for tab in kiwi("list")["windows"][0]["tabs"] if any(item["id"] == own for item in tab["panes"]))
    titles = {item.get("title"): item["id"] for item in tab["panes"]}
    assert len(tab["panes"]) == 3 and {"Server", "Tests"} <= set(titles) and all(Path(item["cwd"]).resolve() == project.resolve() for item in tab["panes"]), tab
    assert kiwi("commands", titles["Server"])["commands"][-1]["state"] == "running"
    kiwi("wait", titles["Tests"], "text", "--text", "all good")
    (kiwi.directory / "notifications").unlink(missing_ok=True)
    again = kiwi.raw("lua", "examples/automation/until-it-fails.lua", str(own), "make flaky")
    assert again.returncode == 0, again
    assert "make flaky failed on run 3 with exit 2:\nlost the race" in kiwi("notes-read", 1)["text"], kiwi("notes-read", 1)
    assert "Failed on run 3: make flaky" in (kiwi.directory / "notifications").read_text()
    (project / "runs").unlink()
    assert kiwi.raw("lua", "examples/automation/until-it-fails.lua", str(own), "make flaky", "2").stdout == "It passed 2 times.\n"
    for item in tab["panes"][1:]:  # the stand-in window keeps the last one
        kiwi("close", item["id"])
    kiwi("focus", pane)
    (kiwi.directory / "notifications").unlink(missing_ok=True)
    watching = subprocess.Popen([*MAIN, "ctl", kiwi.name, "lua", "examples/automation/tell-me-when-it-fails.lua", "1"])
    time.sleep(0.5)
    kiwi.run(pane, "echo fine")
    kiwi.run(pane, "echo broken; (exit 7)")
    assert watching.wait(timeout=10) == 0
    assert (kiwi.directory / "notifications").read_text() == "Exit 7: broken\n"
    # Lua hooks: load, use, replace without registering twice, and survive a mistake.
    script = kiwi.directory / "hooks.lua"
    (kiwi.directory / "Makefile").write_text("test:\n\t@echo tests-ran\n")
    script.write_text(Path("examples/automation/test-beside.lua").read_text())
    cursor = kiwi.cursor()
    kiwi("settings-set", "script", script)
    kiwi.event("script-loaded", cursor)
    listed = [item for item in kiwi("actions")["actions"] if item["name"].startswith("lua:")]
    assert listed == [{"name": "lua:test-beside", "permission": "input", "title": "Run Tests Beside", "description": "Open a pane here and run make test."}], listed
    cursor = kiwi.cursor()
    kiwi("run-action", 1, "lua:test-beside")
    beside = kiwi.event("pane-opened", cursor)["pane_id"]
    kiwi("wait", beside, "text", "--text", "tests-ran", "--timeout", 20)
    assert next(item["title"] for item in kiwi("list")["windows"][0]["tabs"][0]["panes"] if item["id"] == beside) == "Tests"
    script.write_text(Path("examples/automation/production-warning.lua").read_text())
    for _ in range(2):
        cursor = kiwi.cursor()
        kiwi("reload")
        time.sleep(0.2)
    assert not [item for item in kiwi("actions")["actions"] if item["name"].startswith("lua:")]
    script.write_text("local a = 1\nkiwi.nothing()\n")
    cursor = kiwi.cursor()
    kiwi("reload")
    assert "line 2" in kiwi.event("script-rejected", cursor)["message"]
    (kiwi.directory / "prod-eu").mkdir()
    kiwi("focus", pane)
    cursor = kiwi.cursor()
    assert kiwi("list")["windows"], "the shells outlive every reload"


def menus(kiwi, pane):
    """The script's menus, as AppKit holds them."""
    before = kiwi.menu()
    script = kiwi.directory / "menus.lua"

    def load(text, kind="script-loaded"):
        cursor = kiwi.cursor()
        script.write_text(text)
        kiwi("settings-set", "script", script)
        kiwi("reload")
        return kiwi.event(kind, cursor)

    load(Path("examples/automation/work-menu.lua").read_text())
    assert [line.strip() for line in kiwi.menu()[kiwi.menu().index("Work") + 1:]][:5] == ["Test [$@y]", "Build", "What Changed", "-", "Focus Time"], kiwi.menu()
    (kiwi.directory / "Makefile").write_text("test:\n\t@echo from-the-menu\n")
    kiwi("focus", pane)
    kiwi.menu("choose Test")
    kiwi("wait", pane, "text", "--text", "from-the-menu")
    kiwi.menu("choose Focus Time")
    time.sleep(0.3)
    assert any("Focus Time" in line and line != "  Focus Time" for line in kiwi.menu()), kiwi.menu()

    load('''local on = false
      local function show()
        kiwi.menu("Deploy", {
          { title = "Staging", key = "cmd+shift+f12", run = function(at) kiwi.rename({ pane_id = at.pane_id, title = "deployed" }) end },
          { title = "Dry run", checked = on, run = function() on = not on; show() end },
          "separator",
          { title = "More", items = { { title = "Never", enabled = false, action = "new-tab" }, { title = "Fails", run = function() error("oh no") end } } },
        })
      end
      kiwi.menu("File", { { title = "Another Tab", key = "cmd+shift+y", action = "new-tab" } })
      show()''')
    shown = kiwi.menu()
    wanted = ["Kiwi", "  Own Kiwi", "File", "  Own File", "  -", "  Another Tab [$@y]", "Deploy", "  Staging", "  Dry run", "  -", "  More", "    Never (off)", "    Fails", "Window", "  Own Window"]
    assert [line.replace(" (off)", "") if "Own" in line else line for line in shown] == wanted, shown
    cursor = kiwi.cursor()
    kiwi.menu("choose Staging")
    assert kiwi.event("pane-renamed", cursor)
    kiwi.menu("choose Dry run")
    time.sleep(0.1)
    assert "  ✓Dry run" in kiwi.menu()
    assert kiwi.menu("choose Never") == ["none"]
    for _ in range(5):
        kiwi.menu("choose Fails")
        time.sleep(0.05)
    assert "    Fails (off)" in kiwi.menu(), "an item that always fails is turned off"
    # A mistake keeps the old menus; a script without menus takes them away.
    assert "needs one of run, action or items" in load('kiwi.menu("Broken", { { title = "x" } })', "script-rejected")["message"]
    assert "Deploy" in kiwi.menu()
    load("kiwi.log('no menus')")
    assert kiwi.menu() == before, kiwi.menu()


def read_only():
    with Kiwi("read-only") as kiwi:
        pane = kiwi("list")["windows"][0]["tabs"][0]["panes"][0]["id"]
        kiwi("wait", pane, "prompt", "--timeout", 20)
        kiwi("settings-list")
        before = (kiwi.directory / "config").read_text()
        for arguments in (("send-text", pane, "x"), ("settings-set", "font-size", "20"), ("settings-reset", "font-size"), ("close", pane), ("answer", 1, "y"),
                          ("run-action", 1, "scroll-to-top"), ("notes-add", 1, "x"), ("pin", pane, "--command", "id"), ("new-tab", 1), ("reload",)):
            assert "permission" in kiwi.fails("denied", *arguments), arguments
        assert (kiwi.directory / "config").read_text() == before
    with Kiwi("state,settings,control") as kiwi:
        pane = kiwi("list")["windows"][0]["tabs"][0]["panes"][0]["id"]
        kiwi("settings-set", "font-size", "14")
        kiwi.fails("denied", "settings-set", "script", "/tmp/x.lua")  # a script can type
        kiwi.fails("denied", "run-action", 1, "paste")
        kiwi.fails("denied", "get-text", pane)


def mcp(kiwi, pane):
    messages = [
        {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "t", "version": "1"}}},
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        {"jsonrpc": "2.0", "id": "two", "method": "tools/list"},
        {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "list", "arguments": {}}},
        {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "send_text", "arguments": {"pane_id": pane, "text": "x"}}},
        {"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "focus", "arguments": {}}},
        {"jsonrpc": "2.0", "id": 6, "method": "nope"},
        {"jsonrpc": "2.0", "id": 7, "method": "ping"},
    ]
    done = kiwi.raw("mcp", "--read-only", input="\n".join(map(json.dumps, messages)) + "\nnot json\n")
    assert done.returncode == 0, done.stderr
    replies = [json.loads(line) for line in done.stdout.splitlines()]
    assert [reply["id"] for reply in replies] == [1, "two", 3, 4, 5, 6, 7, None]
    assert replies[0]["result"]["protocolVersion"] == "2025-06-18"
    tools = {tool["name"]: tool for tool in replies[1]["result"]["tools"]}
    assert "list" in tools and "send_text" not in tools and all(tool["inputSchema"]["type"] == "object" and isinstance(tool["inputSchema"]["properties"], dict) for tool in tools.values())
    assert json.loads(replies[2]["result"]["content"][0]["text"])["windows"] and not replies[2]["result"]["isError"]
    assert replies[3]["result"]["isError"] and json.loads(replies[3]["result"]["content"][0]["text"])["code"] == "denied"
    assert replies[4]["result"]["isError"] and replies[5]["error"]["code"] == -32601 and replies[6]["result"] == {} and replies[7]["error"]["code"] == -32700


with Kiwi() as kiwi:
    pane = kiwi("list")["windows"][0]["tabs"][0]["panes"][0]["id"]
    settings(kiwi)
    commands(kiwi, pane)
    welcome(kiwi, pane)
    running(kiwi, pane)
    surfaces(kiwi, pane)
    panes(kiwi, pane)
    mcp(kiwi, pane)
    examples(kiwi, pane)
    menus(kiwi, pane)
read_only()
print("Control API passed: settings, themes, commands, waits, folds, search, rewind, history, surfaces, inbox and answers, notes, pins, "
      "actions, Lua hooks and their reload, MCP, permissions and the examples, over the real socket with real shells.")
