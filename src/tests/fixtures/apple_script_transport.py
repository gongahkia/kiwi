"""AppleScript as people write it, against the real dictionary, Apple events and shells. Kiwi runs inside a small
hidden app made here, and the scripts run in that same app: macOS asks for no permission when an app talks to
itself. So this does not cover the permission that other apps need. Opens no windows."""

from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from kiwi_harness import LUA, Kiwi


def bundle(folder):
    """A hidden app with Kiwi's Info.plist and dictionary, and LuaJIT as its program."""
    app = Path(folder) / "Kiwi.app" / "Contents"
    (app / "Resources").mkdir(parents=True)
    (app / "MacOS").mkdir()
    shutil.copy("packaging/macos/Info.plist", app)
    shutil.copy("packaging/macos/Kiwi.sdef", app / "Resources")
    shutil.copy(shutil.which(LUA), app / "MacOS" / "Kiwi")
    for change in (("-insert", "LSBackgroundOnly", "-bool", "YES"), ("-replace", "CFBundleIdentifier", "-string", "io.github.gongahkia.kiwi.scripttest")):
        subprocess.run(["plutil", *change, app / "Info.plist"], check=True)
    subprocess.run(["codesign", "--force", "--sign", "-", app.parent], check=True, capture_output=True)
    return app.parent


def teller(kiwi, app):
    def tell(lines, whole=False):
        text = lines if whole else 'using terms from application "%s"\ntell current application\n%s\nend tell\nend using terms from' % (app, lines)
        return kiwi.ask("apple", text)
    return tell


def objects(kiwi, tell):
    kiwi("wait", 1, "prompt", "--timeout", 20)
    assert tell("get name") == "Kiwi" and tell("version as text") == Path("VERSION").read_text().strip()
    assert (tell("count windows"), tell("count panes of window 1"), tell("count of every tab of front window")) == ("1", "1", "1")
    assert tell("id of pane 1 of tab 1 of window 1") == "1"
    assert tell('set p to split pane id 1 toward right side in folder "/tmp"\nid of p') == "2"
    kiwi("wait", 2, "prompt", "--timeout", 20)
    assert tell("working folder of pane id 2 is in {\"/tmp\", \"/private/tmp\"}") == "true"
    assert tell("set name of pane id 2 to \"Tests\"\nname of every pane of window 1 contains \"Tests\"") == "true"
    assert tell("id of pane \"tests\"").startswith("error -1728"), "names count capitals, as titles do"
    assert tell("id of pane \"Tests\"") == "2" and tell("id of (first pane whose name is \"tests\")") == "2"
    assert tell("id of last pane of window 1") == "2" and tell("id of pane -2") == "1" and tell("id of middle pane") == "1"
    assert tell("count (panes 1 thru 2)") == "2" and tell("count (every pane whose id > 1 and busy is false)") == "1"
    assert tell("count (every pane whose not (name starts with \"T\"))") == "1"
    assert tell("exists pane id 2") == "true" and tell("exists pane id 99") == "false" and tell("exists window 3") == "false"
    assert tell("tell window 1\nid of current pane of current tab\nend tell") == tell("id of current pane")
    assert tell("name of properties of pane id 2") == "Tests"
    assert tell("class of pane id 2 is pane") == "true"
    assert tell("pane id 99").startswith("error -1728: There is no pane with the number 99")
    assert tell("set id of pane id 1 to 5").startswith("error -10006") and tell("name of setting \"nope\"").startswith("error -1728")
    tell("close pane id 2")
    assert tell("count panes") == "1"
    tell("set t to open tab in window 1")
    assert tell("count tabs of window 1") == "2"
    tell("focus tab 1 of window 1")
    assert tell("id of pane after pane id 1").startswith("error -1728") and tell("exists (first pane whose busy is true)") == "false"
    assert tell("selected of tab 1 of window 1") == "true" and tell("selected of tab 2 of window 1") == "false"


def commands(kiwi, tell):
    assert tell('set r to run command "echo one; echo two; (exit 3)" in pane id 1\n(output of r) & (exit_status of r)') == "one\ntwo3"
    assert tell('tell pane id 1\nset r to run command "pwd"\nend tell\nfinished of r') == "true"
    assert tell("last command of pane id 1") == "pwd" and tell("last exit status of pane id 1") == "0"
    assert tell('run command "echo ready; sleep 20" until "ready" in pane id 1\nbusy of pane id 1') == "true"
    assert tell('run command "echo no" in pane id 1').startswith("error -10000: `echo ready; sleep 20` is running")
    assert tell("wait until command end waiting 0.2 in pane id 1").startswith("error -1712")
    tell('press keys {"ctrl+c"} in pane id 1\nwait until shell prompt in pane id 1')
    assert tell("busy of pane id 1") == "false"
    tell('send text "echo typed" pressing return true in pane id 1\nwait until shown text showing "typed" in pane id 1')
    assert "typed" in tell("screen text of pane id 1")
    tell('run command "seq 1 50" in pane id 1')
    assert tell("get output pane id 1 from line -2") == "49\n50" and tell('get output pane id 1 matching "7|50"') == "7: 7\n17: 17\n27: 27\n37: 37\n47: 47\n50: 50"
    # A question that waits holds up neither the others nor Kiwi.
    assert tell('ignoring application responses\nrun command "sleep 1; echo slow" in pane id 1\nend ignoring\nget name') == "Kiwi"
    deadline = time.monotonic() + 30
    while tell("get output pane id 1") != "slow" or tell("busy of pane id 1") == "true":  # a slow Mac may not have started it yet
        assert time.monotonic() < deadline, "echo slow did not finish"
    assert tell('tell window 1 to add note "from a script é"\nread notes in window 1') == "from a script é"
    tell('notify "Done" with title "Build" for pane id 1')
    assert (kiwi.directory / "notifications").read_text() == "Build: Done\n"
    assert tell('pane_id of item 1 of (search panes "slow")') == "1"
    tell('run action "toggle-pane-zoom" in window 1')
    assert tell('value of setting "font-size"') == "13" and tell('default value of setting "font-size"') == "18"
    tell('set value of setting "font-size" to 15')
    assert "font-size = 15" in (kiwi.directory / "config").read_text() and tell('value of setting "font-size"') == "15"
    assert tell('set value of setting "font-size" to "huge"').startswith("error -")
    assert int(tell("count settings")) > 100
    # Everything else, by the name of the action.
    assert tell('name of item 1 of |settings| of (control "settings-list" with data {query:"cursor-style"})') == "cursor-style"
    assert tell('control "rename" with data {pane_id:pane id 1, |title|:"By control"}\nname of pane id 1') == "By control"
    assert tell('control "teleport"').startswith("error -1700: Kiwi has no action named teleport")
    assert tell('control "list" with data {nothing:1}').startswith("error -1700")


def examples(kiwi, tell, app):
    """The shipped script, with this app in the place of Kiwi."""
    script = Path("examples/automation/run-tests.applescript").read_text()
    script = 'using terms from application "%s"\n%s\nend using terms from' % (app, script.replace('tell application "Kiwi"', "tell current application"))
    for recipe, said, output in (("@echo fine", "Tests: All tests passed.", "fine"), ("@echo broken; exit 1", "Tests failed: ", "broken")):
        (kiwi.directory / "Makefile").write_text("test:\n\t%s\n" % recipe)
        (kiwi.directory / "notifications").unlink(missing_ok=True)
        answer = tell(script, whole=True)
        assert answer.startswith(output), answer
        assert said in (kiwi.directory / "notifications").read_text()
    for command in ("new terminal window", "new terminal tab", "next terminal tab", "close terminal pane", "split terminal right", "split terminal down", "reload Kiwi configuration", "open Kiwi configuration"):
        assert "error -27" not in tell(command), command + " is no longer a word"  # only a real window answers it


def boundaries(app):
    with Kiwi(lua=str(app / "Contents/MacOS/Kiwi")) as kiwi:  # the setting that comes with Kiwi, whatever the socket may do
        tell = teller(kiwi, app)
        kiwi("wait", 1, "prompt", "--timeout", 20)
        assert tell("count panes") == "1" and tell("id of (split pane id 1 toward bottom side)") == "2"
        for line in ('run command "echo no"', 'send text "no"', 'press keys "a"', "screen text of pane id 1", "busy of pane id 1", "get output pane id 1", 'search panes "x"', "read notes",
                     'add note "x"', 'set value of setting "font-size" to 20', 'control "settings-set" with data {|name|:"macos-applescript-access", |value|:"full"}'):
            said = tell(line)
            if line.startswith("add note"):
                assert not said.startswith("error"), said  # the notes are an action of control
            else:
                assert said.startswith("error -10004") and "macos-applescript-access" in said, (line, said)
        assert tell("working folder of properties of pane id 1") != "", "properties leaves out what may not be read"
        # Opened by the user, then off: what waits hears so.
        kiwi("settings-set", "macos-applescript-access", "full")
        assert tell('output of (run command "echo yes" in pane id 1)') == "yes"
        kiwi("settings-set", "macos-applescript", "false")
        assert tell("split pane id 1 toward right side").startswith("error -1708"), "off is off"


with tempfile.TemporaryDirectory(prefix="kiwi-apple-") as folder:
    app = bundle(folder)
    with Kiwi(lua=str(app / "Contents/MacOS/Kiwi"), settings="macos-applescript-access = full\n") as kiwi:
        tell = teller(kiwi, app)
        objects(kiwi, tell)
        commands(kiwi, tell)
        examples(kiwi, tell, app)
    boundaries(app)
print("AppleScript passed: objects, references, tests, commands, waiting, settings, every action by name, and permissions.")
