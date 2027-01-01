LUAJIT ?= luajit

export LUA_PATH := src/?.lua;src/?/init.lua;;
export KIWI_ROOT := $(CURDIR)

.PHONY: bootstrap native terminfo release release-check compatibility daily-driver-compatibility doctor run demo kiwi-ssh text-demo text-corpus-demo text-lab text-lab-demo slug-feasibility timestamp-probe gpu-timing-smoke kitty-graphics-smoke kitty-animation-smoke kitty-framebuffer-smoke truecolour-framebuffer-smoke workspace-smoke key-sequence-smoke same-process-window-smoke new-window-smoke session-move-smoke layout-restore-smoke cocoa-menu-smoke cocoa-toolbar-smoke cocoa-cwd-smoke cocoa-palette-smoke cocoa-automation-smoke budget-smoke pacing pacing-compare pacing-budget power-smoke device-soak device-soak-native device-loss-sim replay vttest conformance-evidence accessibility-smoke voiceover-validation cocoa-smoke test test-fuzz fuzz test-unicode generate-unicode test-pty smoke bench bench-burst bench-text bench-longrun bench-longrun-budget bench-write profile-text bench-compare check clean

bootstrap:
	./script/bootstrap

native: bootstrap
	./script/build-native

terminfo: bootstrap
	./script/build-terminfo

release: native terminfo
	./script/release-build

release-check: native terminfo
	./script/release-check

compatibility:
	$(LUAJIT) src/kiwi/terminal/compatibility.lua

daily-driver-compatibility:
	./script/daily-driver-compatibility $(COMPAT_ARGS)

doctor:
	@$(LUAJIT) src/kiwi/doctor.lua $(ARGS)

run: native terminfo
	$(LUAJIT) src/kiwi/app/main.lua $(ARGS)

.PHONY: table command-tools-smoke bench-command-tools
table:
	@$(LUAJIT) src/kiwi/app/main.lua --table

command-tools-smoke: native terminfo
	KIWI_COMMAND_TOOLS_SMOKE=1 KIWI_LIFECYCLE_REPORT=1 KIWI_MAX_SECONDS=10 $(LUAJIT) src/kiwi/app/main.lua --no-extensions -- /bin/sleep 20

.PHONY: desktop-workflow-smoke
desktop-workflow-smoke: native terminfo
	LUAJIT="$(LUAJIT)" ./script/desktop-workflow-smoke --report .build/desktop-workflow/report.json

.PHONY: window-lifetime-probe
window-lifetime-probe: native
	for mode in $(or $(strip $(PROBE_MODES)),window gpu gpu-drained tab tab-drained tab+input tab+accessibility tab+menu tab+timing tab+render tab+resize tab+split tab+all); do $(LUAJIT) src/kiwi/window_lifetime_probe.lua $$mode $(or $(PROBE_ITERATIONS),200) || exit 1; done

.PHONY: frame-probe
frame-probe: native terminfo
	for mode in $(or $(strip $(PROBE_MODES)),present pass write texture rect text); do $(LUAJIT) src/kiwi/frame_probe.lua $$mode $(or $(PROBE_FRAMES),3000) || exit 1; done

.PHONY: daily-use-soak
daily-use-soak: native terminfo
	LUAJIT="$(LUAJIT)" ./script/daily-use-soak --minutes "$(or $(SOAK_MINUTES),30)" $(if $(SOAK_STEPS),--steps "$(SOAK_STEPS)") --report .build/daily-soak/report.json

.PHONY: feature-soak
feature-soak: native terminfo
	LUAJIT="$(LUAJIT)" ./script/daily-use-soak --features --minutes "$(or $(SOAK_MINUTES),20)" $(if $(FEATURES),--only "$(FEATURES)") --report .build/feature-soak/report.json

.PHONY: cocoa-command-tools-e2e
cocoa-command-tools-e2e: native terminfo
	LUAJIT="$(LUAJIT)" ./script/desktop-workflow-smoke --native-tools-only --report .build/cocoa-command-tools-e2e/report.json

.PHONY: menu-bar-check projects-check agents-check notes-check browser-check window-merge-check
window-merge-check: native terminfo
	LUAJIT="$(LUAJIT)" KIWI_DESKTOP_SCREENSHOTS="$(or $(KIWI_DESKTOP_SCREENSHOTS),.build/window-merge/screenshots)" ./script/desktop-workflow-smoke --merge-only --report .build/window-merge/report.json

notes-check: native terminfo
	LUAJIT="$(LUAJIT)" KIWI_DESKTOP_SCREENSHOTS="$(or $(KIWI_DESKTOP_SCREENSHOTS),.build/notes/screenshots)" ./script/desktop-workflow-smoke --notes-only --report .build/notes/report.json

browser-check: native terminfo
	LUAJIT="$(LUAJIT)" KIWI_DESKTOP_SCREENSHOTS="$(or $(KIWI_DESKTOP_SCREENSHOTS),.build/browser-live/screenshots)" ./script/desktop-workflow-smoke --browser-only --report .build/browser-live/report.json

agents-check: native terminfo
	LUAJIT="$(LUAJIT)" KIWI_DESKTOP_SCREENSHOTS="$(or $(KIWI_DESKTOP_SCREENSHOTS),.build/agents/screenshots)" ./script/desktop-workflow-smoke --agents-only --report .build/agents/report.json

menu-bar-check: native terminfo
	LUAJIT="$(LUAJIT)" KIWI_DESKTOP_SCREENSHOTS="$(or $(KIWI_DESKTOP_SCREENSHOTS),.build/menu-bar/screenshots)" ./script/desktop-workflow-smoke --menu-bar-only --report .build/menu-bar/report.json

projects-check: native terminfo
	LUAJIT="$(LUAJIT)" KIWI_DESKTOP_SCREENSHOTS="$(or $(KIWI_DESKTOP_SCREENSHOTS),.build/projects/screenshots)" ./script/desktop-workflow-smoke --projects-only --report .build/projects/report.json

FEATURE_CHECKS := watch-check paste-check ambient-check mascot-check palette-check shaders-check settings-check scripting-check mistake-check
.PHONY: feature-checks unseen-checks $(FEATURE_CHECKS)
$(FEATURE_CHECKS): %-check: native terminfo
	LUAJIT="$(LUAJIT)" ./script/feature-checks $*

feature-checks: native terminfo
	LUAJIT="$(LUAJIT)" ./script/feature-checks

unseen-checks: native terminfo
	KIWI_UNSEEN=1 LUAJIT="$(LUAJIT)" ./script/feature-checks

.PHONY: cocoa-parity-e2e cocoa-workspace-e2e cocoa-input-e2e cocoa-graphics-e2e
cocoa-parity-e2e: native terminfo
	LUAJIT="$(LUAJIT)" ./script/desktop-workflow-smoke --native-parity-only --report .build/cocoa-parity-e2e/report.json

cocoa-workspace-e2e: native terminfo
	LUAJIT="$(LUAJIT)" ./script/desktop-workflow-smoke --native-workspace-only --report .build/cocoa-workspace-e2e/report.json

cocoa-input-e2e: native terminfo
	LUAJIT="$(LUAJIT)" ./script/desktop-workflow-smoke --native-input-only --report .build/cocoa-input-e2e/report.json

.PHONY: quick-terminal-check
quick-terminal-check: native terminfo
	LUAJIT="$(LUAJIT)" ./script/quick-terminal-check --report .build/quick-terminal/report.json

cocoa-graphics-e2e: native terminfo
	LUAJIT="$(LUAJIT)" ./script/cocoa-graphics-e2e

bench-command-tools: native
	@$(LUAJIT) src/kiwi/bench/command_tools.lua

demo: native
	KIWI_DEMO=1 $(LUAJIT) src/kiwi/app/main.lua

kiwi-ssh: terminfo
	./script/kiwi-ssh $(SSH_ARGS)

text-demo: native terminfo
	KIWI_MAX_FRAMES=$${KIWI_MAX_FRAMES:-240} $(LUAJIT) src/kiwi/app/main.lua -- ./script/text-demo-child

text-corpus-demo: native terminfo
	KIWI_MAX_FRAMES=$${KIWI_MAX_FRAMES:-240} $(LUAJIT) src/kiwi/app/main.lua --no-extensions -- $(LUAJIT) src/kiwi/bench/text_corpus_child.lua

timestamp-probe: native terminfo
	KIWI_TIMESTAMP_PROBE=1 KIWI_MAX_FRAMES=1 $(LUAJIT) src/kiwi/app/main.lua --no-extensions -- /bin/true

gpu-timing-smoke: native terminfo
	KIWI_GPU_TIMESTAMPS=1 KIWI_GPU_TIMESTAMPS_REPORT=1 KIWI_MAX_FRAMES=10 $(LUAJIT) src/kiwi/app/main.lua -- /usr/bin/yes

kitty-graphics-smoke: native terminfo
	./script/kitty-graphics-smoke

kitty-animation-smoke: native terminfo
	KIWI_GPU_TIMESTAMPS=1 KIWI_GPU_TIMESTAMPS_REPORT=1 KIWI_MAX_FRAMES=$${KIWI_MAX_FRAMES:-120} $(LUAJIT) src/kiwi/app/main.lua --no-extensions -- ./script/kitty-animation-demo-child

kitty-framebuffer-smoke: native terminfo
	./script/kitty-framebuffer-smoke png
	./script/kitty-framebuffer-smoke gif
	./script/kitty-framebuffer-smoke apng

truecolour-framebuffer-smoke: native terminfo
	./script/truecolour-framebuffer-smoke

workspace-smoke: native terminfo
	KIWI_MAX_FRAMES=$${KIWI_MAX_FRAMES:-12} $(LUAJIT) src/kiwi/app/main.lua --no-extensions --workspace-smoke -- /usr/bin/yes

.PHONY: interaction-smoke
interaction-smoke: native terminfo
	@./script/interaction-smoke

key-sequence-smoke: native terminfo
	KIWI_LAYOUT_PERSISTENCE=0 KIWI_LAYOUT_RESTORE=0 KIWI_MAX_FRAMES=$${KIWI_MAX_FRAMES:-2} KIWI_MAX_SECONDS=$${KIWI_MAX_SECONDS:-3} $(LUAJIT) src/kiwi/app/main.lua --no-extensions --config src/tests/fixtures/key-sequence.conf --key-sequence-smoke -- /usr/bin/yes

same-process-window-smoke: native terminfo
	KIWI_MAX_FRAMES=$${KIWI_MAX_FRAMES:-2} $(LUAJIT) src/kiwi/app/main.lua --no-extensions --multi-window-smoke -- /usr/bin/yes

new-window-smoke:
	./script/new-window-smoke

session-move-smoke:
	./script/session-move-smoke

layout-restore-smoke:
	./script/layout-restore-smoke

cocoa-menu-smoke:
	./script/cocoa-menu-smoke

cocoa-toolbar-smoke:
	./script/cocoa-toolbar-smoke

cocoa-cwd-smoke:
	./script/cocoa-cwd-smoke

cocoa-palette-smoke:
	./script/cocoa-palette-smoke

cocoa-automation-smoke:
	./script/cocoa-automation-smoke

budget-smoke: native terminfo
	KIWI_PASS_BUDGETS=1 KIWI_PASS_BUDGETS_REPORT=1 KIWI_RENDER_EXTENSIONS=tests.fixture_budget_extension KIWI_MAX_FRAMES=10 $(LUAJIT) src/kiwi/app/main.lua -- /usr/bin/yes

pacing: native terminfo
	mkdir -p bench/results
	KIWI_LAYOUT_PERSISTENCE=0 KIWI_LAYOUT_RESTORE=0 KIWI_PACING_REPORT=1 KIWI_PACING_SAMPLES=$${KIWI_PACING_SAMPLES:-240} KIWI_PACING_WARMUP_FRAMES=$${KIWI_PACING_WARMUP_FRAMES:-30} KIWI_MAX_FRAMES=$${KIWI_MAX_FRAMES:-150} $(LUAJIT) src/kiwi/app/main.lua -- ./script/pacing-child

.PHONY: bench-interactive
bench-interactive: native terminfo
	LUAJIT="$(LUAJIT)" ./script/bench-interactive --report bench/results/interactive.json $(ARGS)

.PHONY: test-interactive-bench
test-interactive-bench:
	./script/test-interactive-bench

.PHONY: test-debug
test-debug: native terminfo
	LUAJIT="$(LUAJIT)" ./script/debug output plain

.PHONY: test-interactive-trial
test-interactive-trial: native
	LUAJIT="$(LUAJIT)" ./script/test-interactive-trial

.PHONY: test-cocoa-accessibility test-cocoa-pasteboard test-cocoa-control test-cocoa-pane-gesture
test-cocoa-pasteboard:
	./script/test-cocoa-pasteboard

test-cocoa-control: native
	LUAJIT="$(LUAJIT)" python3 src/tests/fixtures/cocoa_control_transport.py

.PHONY: test-control-events
test-control-events: native
	LUAJIT="$(LUAJIT)" python3 src/tests/fixtures/control_events_transport.py

.PHONY: test-control-api
# Every control action, MCP, permissions, Lua hooks, AppleScript and examples/automation, with real shells and no window.
test-control-api: native terminfo
	LUAJIT="$(LUAJIT)" python3 src/tests/fixtures/control_api_transport.py
	LUAJIT="$(LUAJIT)" python3 src/tests/fixtures/control_abuse_transport.py
	LUAJIT="$(LUAJIT)" python3 src/tests/fixtures/apple_script_transport.py

test-cocoa-pane-gesture:
	@mkdir -p .build
	$(CC) -std=c17 -Wall -Wextra -Werror -Inative src/tests/fixtures/cocoa_pane_gesture_test.c -o .build/test-cocoa-pane-gesture
	.build/test-cocoa-pane-gesture

test-cocoa-accessibility:
	./script/test-cocoa-accessibility

.PHONY: cocoa-accessibility-smoke
cocoa-accessibility-smoke: native terminfo
	./script/cocoa-accessibility-smoke --report bench/results/cocoa-accessibility.json

.PHONY: test-interactive-budget
test-interactive-budget:
	./script/test-interactive-budget

pacing-compare:
	@test -n "$(BASELINE)" && test -n "$(CANDIDATE)" || { echo "BASELINE and CANDIDATE pacing reports are required." >&2; exit 2; }
	./script/compare-pacing "$(BASELINE)" "$(CANDIDATE)"

pacing-budget:
	@test -n "$(BASELINE)" && test -n "$(CANDIDATE)" || { echo "BASELINE and CANDIDATE pacing reports are required." >&2; exit 2; }
	./script/check-pacing-budget "$(BASELINE)" "$(CANDIDATE)"

power-smoke: native terminfo
	mkdir -p bench/results
	KIWI_POWER_REPORT=1 KIWI_POWER_SYNTHETIC_INPUT=1 KIWI_DEVICE_SOAK_SECONDS=$${KIWI_DEVICE_SOAK_SECONDS:-6} KIWI_EXTENSION_MAX_ANIMATION_HZ=10 KIWI_RENDER_EXTENSIONS=tests.fixture_power_extension $(LUAJIT) src/kiwi/app/main.lua -- ./script/power-child

device-soak:
	$(LUAJIT) src/kiwi/bench/device_soak.lua

device-soak-native: native terminfo
	KIWI_DEVICE_SOAK_SECONDS=$${KIWI_DEVICE_SOAK_SECONDS:-10} KIWI_RENDER_EXTENSIONS=tests.fixture_soak_extension $(LUAJIT) src/kiwi/app/main.lua -- /usr/bin/yes

device-loss-sim: native terminfo
	KIWI_SIMULATE_DEVICE_LOSS_FRAME=$${KIWI_SIMULATE_DEVICE_LOSS_FRAME:-5} KIWI_MAX_FRAMES=$${KIWI_MAX_FRAMES:-12} $(LUAJIT) src/kiwi/app/main.lua -- /usr/bin/yes

replay:
	$(LUAJIT) src/kiwi/replay.lua $(REPLAY_ARGS) $(REPLAY)

vttest: native terminfo
	@command -v vttest >/dev/null || { echo "vttest is not installed; install it, then run make vttest in an interactive graphical session." >&2; exit 2; }
	$(LUAJIT) src/kiwi/app/main.lua -- vttest

conformance-evidence: native terminfo
	./script/conformance-evidence

accessibility-smoke: native
	./script/accessibility-smoke

voiceover-validation: native
	./script/voiceover-validation

cocoa-smoke: native terminfo
	./script/cocoa-smoke

test: native
	$(LUAJIT) src/kiwi/test.lua
	TZ=UTC $(LUAJIT) src/kiwi/test.lua tests.test_settings # no city, as on GitHub

.PHONY: test-core

test-core:
	$(LUAJIT) src/kiwi/test.lua --core
	LUAJIT="$(LUAJIT)" ./script/test-cli

.PHONY: test-palette
test-palette: native
	$(LUAJIT) src/kiwi/test_palette.lua

.PHONY: test-panels
test-panels: native # draws every panel without a window into .build/panels, and checks names and keyboard access
	@mkdir -p .build/panels
	$(LUAJIT) src/kiwi/test_panels.lua .build/panels

.PHONY: test-compiled-code
test-compiled-code:
	$(LUAJIT) src/kiwi/test_compiled_code.lua

.PHONY: test-browser
test-browser: native
	LUAJIT="$(LUAJIT)" ./script/test-browser

.PHONY: test-text-tools
test-text-tools: native
	LUAJIT="$(LUAJIT)" ./script/test-text-tools

.PHONY: test-agent-changes
test-agent-changes: native
	LUAJIT="$(LUAJIT)" ./script/test-agent-changes

test-fuzz:
	$(LUAJIT) src/kiwi/test_fuzz.lua

fuzz:
	KIWI_FUZZ_CASES=4096 KIWI_FUZZ_MAX_BYTES=1024 $(LUAJIT) src/kiwi/test_fuzz.lua

test-unicode:
	$(LUAJIT) src/kiwi/test_unicode.lua

generate-unicode:
	./script/generate-unicode

test-pty: native terminfo
	$(LUAJIT) src/kiwi/test_pty.lua

.PHONY: test-applications
test-applications: native terminfo
	./script/test-applications

.PHONY: test-popular-applications
# Popular TUIs (htop, btop, fzf, git, man, modern Neovim, starship, emacs,
# Helix, lazygit, yazi). Missing programs are skipped and reported, unless
# KIWI_POPULAR_REQUIRE=1. Unknown escape sequences fail unless explained in
# src/kiwi/compatibility/popular_known_gaps.lua.
test-popular-applications: native terminfo
	KIWI_INTERACTIVE_APPS=$(or $(KIWI_INTERACTIVE_APPS),popular) KIWI_INTERACTIVE_ARTIFACTS=$(CURDIR)/.build/popular-application-evidence ./script/test-applications

.PHONY: readme-install-test
# Follows README.md's install recipe on a disposable machine (KIWI_FRESH_INSTALL=1).
readme-install-test:
	./script/readme-install-test

.PHONY: test-ssh-applications
test-ssh-applications: native terminfo
	./script/test-ssh-applications

smoke: native
	./script/smoke

.PHONY: underline-framebuffer-smoke
underline-framebuffer-smoke: native terminfo
	./script/underline-framebuffer-smoke

bench:
	mkdir -p bench/results
	$(LUAJIT) src/kiwi/bench/main.lua

bench-burst: native
	mkdir -p bench/results
	$(LUAJIT) src/kiwi/bench/burst.lua

.PHONY: bench-rewind
bench-rewind: native
	$(LUAJIT) src/kiwi/bench/rewind.lua

.PHONY: test-burst-bench
test-burst-bench: native
	LUAJIT="$(LUAJIT)" ./script/test-burst-bench

bench-text: native
	mkdir -p bench/results
	$(LUAJIT) src/kiwi/bench/text.lua

text-corpus-review:
	mkdir -p bench/results
	$(LUAJIT) src/kiwi/bench/text_corpus.lua

text-lab:
	mkdir -p bench/results
	KIWI_TEXT_LAB_BACKENDS="$${BACKENDS:-atlas}" $(LUAJIT) src/kiwi/bench/text_lab.lua

text-lab-demo: native terminfo
	KIWI_TEXT_LAB=1 KIWI_TEXT_LAB_BACKEND="$${BACKEND:-atlas}" KIWI_MAX_FRAMES=$${KIWI_MAX_FRAMES:-240} $(LUAJIT) src/kiwi/app/main.lua --no-extensions -- $(LUAJIT) src/kiwi/bench/text_corpus_child.lua

slug-feasibility:
	./script/slug-feasibility-probe

bench-write: native
	mkdir -p bench/results
	$(LUAJIT) src/kiwi/bench/write.lua

bench-text-stress: native
	mkdir -p bench/results
	$(LUAJIT) src/kiwi/bench/text_stress.lua

.PHONY: bench-configuration-reload test-process-metrics
bench-configuration-reload: native
	mkdir -p bench/results
	$(LUAJIT) src/kiwi/bench/configuration_reload.lua

test-process-metrics:
	./script/test-process-metrics

bench-longrun:
	mkdir -p bench/results
	$(LUAJIT) src/kiwi/bench/longrun.lua

bench-longrun-budget:
	./script/check-longrun-budget "$(BASELINE)" "$(CANDIDATE)"

profile-text:
	mkdir -p bench/profiles
	./script/profile-text

bench-compare:
	./script/compare-bench "$(BASELINE)" "$(CANDIDATE)"

.PHONY: test-pty-watch test-file-watch test-tree-watch pty-wake-smoke
test-pty-watch:
	./script/test-pty-watch

.PHONY: test-child-watch
test-child-watch:
	./script/test-child-watch

test-file-watch:
	./script/test-file-watch

test-tree-watch:
	./script/test-tree-watch

.PHONY: configuration-reload-smoke
configuration-reload-smoke: native terminfo
	./script/configuration-reload-smoke

pty-wake-smoke: native
	LUAJIT="$(LUAJIT)" ./script/pty-wake-smoke

.PHONY: idle-wake-smoke
idle-wake-smoke: native terminfo
	LUAJIT="$(LUAJIT)" ./script/idle-wake-smoke

check: test test-compiled-code test-palette test-panels test-agent-changes test-text-tools test-browser test-fuzz test-pty test-pty-watch test-child-watch test-file-watch test-tree-watch test-process-metrics test-interactive-bench test-debug test-interactive-trial test-interactive-budget test-burst-bench test-cocoa-accessibility test-cocoa-pasteboard test-cocoa-control test-control-events test-control-api test-cocoa-pane-gesture test-regex-oracle test-shaders terminfo
	LUAJIT="$(LUAJIT)" ./script/test-cli
	./script/check

clean:
	./script/clean

.PHONY: test-shaders
test-shaders: native # draws on the GPU, without a window
	$(LUAJIT) src/kiwi/test_shaders.lua

.PHONY: appearance-smoke
appearance-smoke: native
	$(LUAJIT) src/kiwi/appearance_smoke.lua

.PHONY: scroll-framebuffer-smoke
scroll-framebuffer-smoke: native
	$(LUAJIT) src/kiwi/scroll_framebuffer_smoke.lua

.PHONY: selection-smoke
selection-smoke: native
	$(LUAJIT) src/kiwi/selection_smoke.lua

.PHONY: hints-framebuffer-smoke
hints-framebuffer-smoke: native
	$(LUAJIT) src/kiwi/hints_framebuffer_smoke.lua

.PHONY: color-glyph-smoke
color-glyph-smoke: native
	$(LUAJIT) src/kiwi/color_glyph_smoke.lua

.PHONY: hints-smoke
hints-smoke: native terminfo
	./script/hints-smoke

.PHONY: vi-smoke
vi-smoke: native terminfo
	./script/vi-smoke

NAVIGATION_HISTORY ?= 10000
.PHONY: bench-navigation
bench-navigation: native
	$(LUAJIT) src/kiwi/bench/navigation.lua $(NAVIGATION_HISTORY)

HINT_HISTORY ?= 10000
.PHONY: bench-hints
bench-hints: native
	$(LUAJIT) src/kiwi/bench/hints.lua $(HINT_HISTORY)

.PHONY: shader-smoke
shader-smoke: native
	$(LUAJIT) src/kiwi/appearance_smoke.lua --opaque-only

.PHONY: test-regex-oracle
test-regex-oracle:
	@./script/test-regex-oracle

.PHONY: search-smoke
search-smoke: native terminfo
	./script/search-smoke

.PHONY: bench-search
bench-search: native
	@$(LUAJIT) src/kiwi/bench/search.lua $(SEARCH_HISTORY)
