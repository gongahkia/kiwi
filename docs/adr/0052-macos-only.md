# ADR 0052: macOS only for now

Status: accepted, 2026-12-30.

## Decision

Kiwi supports macOS only. The Linux code, checks, packaging and documents are
removed rather than kept unmaintained. Windows stays unsupported, as before.

## Why

Development happens on a Mac, where a change can be run and looked at. The
Linux hosts needed a second machine, or CI without a display, to see the same
change, and each interface feature had to be built and checked once per host.

## Consequences

- Removed: the GTK4 host and its OpenGL presenter, the AT-SPI accessibility
  provider, Wayland and X11 surfaces, PRIMARY selection (including the
  `primary-selection` setting and its two actions), the Linux control socket,
  the Nix and Linux packaging, and Linux CI.
- A configuration file that still sets `primary-selection`, or binds
  `copy-primary` or `paste-primary`, is rejected as unknown.
- The last commit with the Linux code, its documents and its raw measurements
  is `e8597116`. Anything here can be recovered from git.
- Dated records in `docs/evidence` and older ADRs still mention Linux. They
  describe what was true when they were written. Some name files that now
  exist only at that commit.
- Linux ADRs 0025, 0041, 0043, 0046 and 0048 to 0051 are deleted. Their
  numbers are not reused.
- Kiwi still connects to Linux machines over SSH, and terminal behaviour that
  Linux programs rely on stays in scope.
- Supporting Linux again would be a new decision, starting from that commit.
