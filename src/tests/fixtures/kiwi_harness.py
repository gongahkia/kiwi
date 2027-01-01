"""A Kiwi without windows for tests: headless_kiwi.lua with real shells and the real socket, driven by `kiwi ctl`."""

import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
import uuid

LUA = os.environ.get("LUAJIT", "luajit")
MAIN = [LUA, "src/kiwi/app/main.lua"]
ZSHRC = r"""
PS1='%% '; unsetopt PROMPT_SP
precmd() { local code=$?; [[ -n $ran ]] && printf '\e]133;D;%s\a' $code; ran=; printf '\e]7;file://%s\a\e]133;A\a' "${PWD// /%20}" }
preexec() { ran=1; local text=${1//\%/%25}; text=${text//;/%3B}; text=${text//$'\n'/%0A}; printf '\e]133;C;cmdline_url=%s\a' "${text// /%20}" }
PS1=$'%% %{\e]133;B\a%}'
"""


class Kiwi:
    def __init__(self, access="full", lua=LUA, settings=""):
        self.access, self.lua, self.settings = access, lua, settings

    def __enter__(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="kiwi-api-")
        self.directory = Path(os.path.realpath(self.temporary.name))
        self.name = "api-" + uuid.uuid4().hex[:16]
        (self.directory / ".zshrc").write_text(ZSHRC)
        (self.directory / "config").write_text("notes-folder = %s\n# mine\nfont-size = 13\n%s" % (self.directory, self.settings))
        self.child = subprocess.Popen([self.lua, "src/tests/fixtures/headless_kiwi.lua"], stdout=subprocess.PIPE, text=True,
                                      env=dict(os.environ, KIWI_TEST_DIR=str(self.directory), KIWI_TEST_CONTROL=self.name, KIWI_TEST_ACCESS=self.access))
        assert self.child.stdout.readline().strip() == "ready"
        return self

    def __exit__(self, kind, *_):
        try:
            (self.directory / "quit").write_text("")
            code = self.child.wait(timeout=20)
            assert kind or code == 0, code
        finally:
            if self.child.poll() is None:
                self.child.terminate()
                self.child.wait(timeout=5)
            self.temporary.cleanup()

    def raw(self, *arguments, **options):
        return subprocess.run([*MAIN, "ctl", self.name, *map(str, arguments)], capture_output=True, text=True, timeout=30, **options)

    def __call__(self, *arguments, **options):
        done = self.raw(*arguments, **options)
        assert done.returncode == 0, (arguments, done.stderr)
        return json.loads(done.stdout)

    def fails(self, code, *arguments):
        done = self.raw(*arguments)
        assert done.returncode == (1 if code == "timeout" else 2) and f"[{code}]" in done.stderr, (arguments, done.returncode, done.stdout, done.stderr)
        return done.stderr

    def ask(self, name, request):
        """Hand the harness a request in a file, and read its answer."""
        (self.directory / (name + "-request.part")).write_text(request)
        (self.directory / (name + "-request.part")).rename(self.directory / (name + "-request"))
        answer = self.directory / (name + "-answer")
        for _ in range(1000):
            if answer.exists():
                text = answer.read_text()
                answer.unlink()
                return text.rstrip("\n")
            time.sleep(0.01)
        raise AssertionError("no answer about the " + name)

    def menu(self, request="describe"):
        return self.ask("menu", request).split("\n")

    def access_for_tests(self, access):
        """What the socket may do from now on, where a real Kiwi fixes it at its start."""
        self.ask("access", access)

    def cursor(self):
        return self("events")["cursor"]

    def event(self, kind, after):
        batch = self("events", after, "--wait", 10, "--kind", kind)
        assert batch["events"], "no " + kind
        return batch["events"][0]

    def run(self, pane, command):
        cursor = self.cursor()
        self("send-text", pane, "--no-paste", command + "\r")
        return self("wait", pane, "command", "--after", cursor, "--timeout", 20)
