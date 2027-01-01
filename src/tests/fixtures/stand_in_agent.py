"""Reports like Claude Code 2.1.353 (recorded 2027-01-01): status first, then the question is
drawn; a digit answers a choice at once. Keys make it go on: `p` starts work, `t` asks for text,
`q` quits. What it was sent is logged to the file named first."""
import os, select, sys, termios, tty

log, name = open(sys.argv[1], "a", buffering=1), sys.argv[2]


def report(state):
    os.write(1, f"\x1b]7501;state={state}:app={name}\x1b\\".encode())


def read(seconds=60):
    return os.read(0, 4096).decode() if select.select([0], [], [], seconds)[0] else ""


saved = termios.tcgetattr(0)
tty.setraw(0)
os.write(1, b"\x1b[?2004h\x1b[2J\x1b[HReady\r\n")
report("idle")
try:
    while True:
        key = read(600)
        if key in ("", "q"):
            break
        if key == "p":  # a prompt: work, then ask permission
            report("working")
            log.write("working\n")
            read(600)  # any key lets it go on to the question
            open("first.txt", "w").write("one\ntwo\n")
            report("blocked:kind=permission:msg=YXBwcm92ZSBCYXNoOiBtYWtlIHRlc3Q=")  # approve Bash: make test
            os.write(1, "\x1b[2J\x1b[HDo you want to proceed?\r\n ❯ 1. Yes\r\n   2. Yes, and always allow make\r\n   3. No\r\n".encode())
        elif key == "t":  # a question without choices
            report("blocked:kind=question:msg=V2hpY2ggcG9ydD8=")  # Which port?
            os.write(1, b"\x1b[2J\x1b[HWhich port?\r\n")
        else:
            log.write(repr(key) + "\n")
            if key == "1":
                open("tracked.txt", "a").write("added by the agent\n")
            report("working")
            report("done")
finally:
    os.write(1, b"\x1b[?2004l")
    termios.tcsetattr(0, termios.TCSANOW, saved)
