-- Popular terminal applications driven through Kiwi's PTY, parser/state and
-- input encoders by src/kiwi/compatibility/interactive.lua.
--
-- Each case does something a person would: open the program, use it, and leave.
-- Every escape sequence Kiwi does not understand is recorded by name. A case
-- fails on any such sequence that popular_known_gaps.lua does not list, so new
-- gaps are visible instead of silently ignored.
return function(context)
  local work, read, write, quote, glfw = context.work, context.read, context.write, context.quote, context.glfw
  local cases = {}

  local function case(name, definition)
    definition.name = name
    cases[#cases + 1] = definition
  end

  local function ctrl(s, letter) s:key(string.byte(letter), glfw.mod_control) end

  local function sh(command)
    local result = os.execute(command)
    return result == 0 or result == true
  end

  local function git_fixture()
    local commands = {
      "rm -rf repo && mkdir repo && cd repo",
      "git init -q -b main",
      "git config user.email kiwi@example.invalid && git config user.name Kiwi",
      "printf 'alpha\\nbeta\\n' > notes.txt && git add notes.txt && git commit -q -m 'KIWI-FIRST commit'",
      "printf 'alpha\\nbeta 界\\ngamma\\n' > notes.txt && git commit -q -am 'KIWI-SECOND commit'",
      "printf 'alpha\\nbeta 界 é\\ngamma\\n' > notes.txt",
    }
    assert(sh("cd " .. quote(work) .. " && " .. table.concat(commands, " && ")), "git fixture was not created")
  end

  case("popular-htop", {
    requires = { "htop" },
    command = { "htop" },
    body = function(s)
      s:wait("htop meters", function() local screen = s:screen(); return screen:find("Load average", 1, true) or screen:find("Tasks:", 1, true) end)
      s:resize(110, 32)
      s:wait("htop redraw after resize", function() return s:screen():find("Load average", 1, true) or s:screen():find("Tasks:", 1, true) end)
      s:text("q"); s:exited()
    end,
  })

  case("popular-btop", {
    requires = { "btop" },
    command = { "btop" },
    body = function(s)
      s:wait("btop boxes", function() return s:screen():lower():find("cpu", 1, true) and s:screen():find("─", 1, true) end)
      s:resize(120, 36)
      s:wait("btop redraw after resize", function() return s.state.columns == 120 and s:screen():lower():find("cpu", 1, true) end)
      s:text("q"); s:exited()
    end,
  })

  case("popular-fzf", {
    requires = { "fzf" },
    command = { "/bin/sh", "-c", "printf 'alpha\\nbeta 界\\ngamma\\n' | fzf > fzf-out.txt" },
    body = function(s)
      s:wait("fzf list", function() return s:screen():find("3/3", 1, true) end)
      s:text("gam")
      s:wait("fzf filtered", function() return s:screen():find("1/3", 1, true) end)
      s:key(glfw.key_enter)
      s:exited()
      assert(read(work .. "/fzf-out.txt") == "gamma\n", "fzf returned " .. tostring(read(work .. "/fzf-out.txt")))
    end,
  })

  case("popular-git", {
    requires = { "git", "less" },
    prepare = git_fixture,
    command = { "bash", "--noprofile", "--norc", "-i" },
    body = function(s)
      s:prompt()
      s:command("cd repo && git -c color.ui=always -c core.pager='less -R' log --graph --decorate --stat")
      s:expect("KIWI-SECOND commit")
      assert(s.state.active_screen == s.state.alternate, "git log did not open its pager")
      s:text("q"); s:prompt()
      local pager = context.has("delta") and "delta --paging=always" or "less -R"
      s:command("git -c color.ui=always -c core.pager=" .. quote(pager) .. " diff")
      s:expect("beta 界 é")
      s:text("q"); s:prompt()
      s:command("exit"); s:exited()
    end,
  })

  case("popular-man", {
    requires = { "man", "less" },
    -- Minimized container images replace man with a stub that prints a notice.
    available = function() return sh("page=$(man -w ls 2>/dev/null) && [ -f \"$page\" ]") end,
    command = { "/bin/sh", "-c", "MANPAGER='less -R' MANWIDTH=80 exec man ls" },
    body = function(s)
      s:wait("man page", function() return s:screen():find("NAME", 1, true) end)
      s:text("/sort"); s:key(glfw.key_enter)
      s:wait("man search", function() return s:screen():lower():find("sort", 1, true) end)
      s:text("q"); s:exited()
    end,
  })

  -- A Neovim configuration in the style of popular distributions, without
  -- network plugins: true colour, undercurl diagnostics, a floating window,
  -- Nerd Font-style statusline glyphs, mouse and cursor-shape changes.
  local nvim_config = [[
vim.opt.termguicolors = true
vim.opt.mouse = "a"
vim.opt.number = true
vim.opt.signcolumn = "yes"
vim.opt.swapfile = false
vim.opt.shada = ""
vim.opt.guicursor = "n-v-c:block,i-ci-ve:ver25,r-cr:hor20"
vim.opt.statusline = "  %f  %m %= ⚡ %l:%c "
vim.diagnostic.config({ virtual_text = true, underline = true, signs = true })
vim.api.nvim_set_hl(0, "DiagnosticUnderlineError", { undercurl = true, sp = "#ff5555" })
vim.api.nvim_set_hl(0, "NormalFloat", { bg = "#282a36", fg = "#f8f8f2" })
vim.api.nvim_create_autocmd("VimEnter", { callback = function()
  local ns = vim.api.nvim_create_namespace("kiwi")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "local value = 1", "return valu" })
  vim.diagnostic.set(ns, 0, { { lnum = 1, col = 7, end_col = 11, severity = vim.diagnostic.severity.ERROR, message = "KIWI-DIAGNOSTIC undefined" } })
  local buffer = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buffer, 0, -1, false, { " KIWI-FLOAT 界 é " })
  vim.api.nvim_open_win(buffer, false, { relative = "editor", row = 3, col = 10, width = 20, height = 1, border = "rounded", style = "minimal" })
end })
]]

  case("popular-nvim-modern", {
    requires = { "nvim" },
    prepare = function() write(work .. "/kiwi-init.lua", nvim_config) end,
    command = { "nvim", "-u", "kiwi-init.lua", "-i", "NONE", "nvim-modern.lua" },
    body = function(s)
      s:wait("floating window and diagnostic", function()
        local screen = s:screen(); return screen:find("KIWI-FLOAT", 1, true) and screen:find("KIWI-DIAGNOSTIC", 1, true)
      end)
      assert(s:screen():find("╭", 1, true), "floating window border missing")
      s:command(":normal! Go-- KIWI-EDIT 界")
      s:command(":wq")
      s:exited()
      local saved = read(work .. "/nvim-modern.lua")
      assert(saved == "local value = 1\nreturn valu\n-- KIWI-EDIT 界\n", "Neovim saved " .. tostring(saved))
    end,
  })

  case("popular-starship", {
    requires = { "starship", "bash" },
    command = { "bash", "--noprofile", "--rcfile", work .. "/starship.bashrc", "-i" },
    prepare = function()
      write(work .. "/starship.toml", 'add_newline = false\n[character]\nsuccess_symbol = "[❯](bold green)"\n')
      write(work .. "/starship.bashrc", 'export STARSHIP_CONFIG="$HOME/starship.toml"\neval "$(starship init bash)"\n')
    end,
    body = function(s)
      s:wait("starship prompt", function() return s:screen():find("❯", 1, true) end)
      s:command("printf 'KIWI-STARSHIP-%s\\n' OK")
      s:expect("KIWI-STARSHIP-OK")
      s:command("exit"); s:exited()
    end,
  })

  case("popular-emacs", {
    requires = { "emacs" },
    -- Make the file the only window: some builds also show *scratch*.
    command = { "emacs", "-nw", "-Q", "--eval", '(progn (find-file "emacs.txt") (delete-other-windows))' },
    body = function(s)
      s:wait("emacs buffer", function() return s:screen():find("emacs.txt", 1, true) and not s:screen():find("*scratch*", 1, true) end)
      s:text("KIWI-EMACS 界 é")
      ctrl(s, "X"); ctrl(s, "S")
      -- Text mode adds the final newline when saving.
      s:wait("emacs saved", function() return read(work .. "/emacs.txt") == "KIWI-EMACS 界 é\n" end)
      ctrl(s, "X"); ctrl(s, "C")
      s:exited()
    end,
  })

  case("popular-helix", {
    requires = { "hx" },
    alternatives = { hx = { "hx", "helix" } },
    command = { "hx", "helix.txt" },
    body = function(s)
      s:wait("helix editor", function() return s:screen():find("NOR", 1, true) end)
      s:text("i"); s:wait("helix insert", function() return s:screen():find("INS", 1, true) end)
      s:text("KIWI-HELIX 界 é")
      s:key(glfw.key_escape)
      s:wait("helix normal", function() return s:screen():find("NOR", 1, true) end)
      s:command(":wq")
      s:exited()
      local saved = read(work .. "/helix.txt")
      assert(saved == "KIWI-HELIX 界 é\n", "Helix saved " .. tostring(saved))
    end,
  })

  case("popular-lazygit", {
    requires = { "lazygit", "git" },
    prepare = git_fixture,
    command = { "/bin/sh", "-c", "cd repo && exec lazygit" },
    body = function(s)
      -- A first run shows a welcome popup over the panels, sometimes after the
      -- panels have drawn. Dismiss it whenever it is on screen.
      local dismissed = false
      s:wait("lazygit panels", function()
        local screen = s:screen()
        if screen:find("Press <enter> to get started", 1, true) then
          if not dismissed then s:key(glfw.key_enter); dismissed = true end
          return false
        end
        dismissed = false
        return screen:find("Files", 1, true) and screen:find("notes.txt", 1, true)
      end)
      s:resize(120, 34)
      s:wait("lazygit redraw after resize", function() return s.state.columns == 120 and s:screen():find("notes.txt", 1, true) end)
      s:text("q"); s:exited()
    end,
  })

  case("popular-yazi", {
    requires = { "yazi" },
    prepare = function()
      os.execute("mkdir -p " .. quote(work .. "/yazi-dir"))
      write(work .. "/yazi-dir/KIWI-YAZI-file.txt", "hello\n")
    end,
    command = { "yazi", "yazi-dir" },
    body = function(s)
      s:wait("yazi listing", function() return s:screen():find("KIWI-YAZI-file.txt", 1, true) end)
      s:text("q"); s:exited()
    end,
  })

  return cases
end
