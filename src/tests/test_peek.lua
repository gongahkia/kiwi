local Assert = require("tests.assert")
local Foreground = require("kiwi.process.foreground")
local Json = require("kiwi.json")
local Peek = require("kiwi.app.peek")
local Terminal = require("kiwi.session.terminal")

local super = 8
local function under(line, word, here) return Peek.find(line, assert(line:find(word, 1, true)), here ~= false) end
local function names(found)
  local out = {}
  for _, place in ipairs(found and found.paths or {}) do out[#out + 1] = place.path .. (place.line and ":" .. place.line or "") end
  return table.concat(out, " ")
end
local function name_of(w) for _, place in ipairs(w.shown and w.shown.paths or {}) do if not place.path:find("%s") then return place.path, place.line end end end
local function osc(text) return "\27]" .. text .. "\27\\" end

-- One pane of 40 by 6 cells of 10 by 20 points, with a pretend window.
local function world(output, remote)
  local w = { now = 10, log = {}, ready = true, remote = remote or false }
  local terminal = Terminal.new({ columns = 40, rows = 6 })
  local window = { peek_show = function(_, json, x, y, width, height, stays) w.shown = Json.decode(json); w.at = { x, y, width, height, stays }; w.log[#w.log + 1] = "show" end,
    peek_hide = function() w.shown = nil; w.log[#w.log + 1] = "hide" end, peek_ready = function() return w.ready end, peek_visible = function() return w.shown ~= nil end }
  w.session = { terminal = terminal, pty = { fd = 1, bytes_read = 0 } }
  w.state = Terminal.state(terminal)
  w.peek = Peek.new(window, function() return w.remote end)
  function w.write(text) terminal:write(text); w.session.pty.bytes_read = w.session.pty.bytes_read + #text; w.peek:watch({ { session = w.session } }, w.now) end
  function w.move(column, row, modifiers, extra)
    local event = { kind = "motion", x = column * 10 + 5, y = row * 20 + 5, modifiers = modifiers or super }
    for name, value in pairs(extra or {}) do event[name] = value end
    w.peek:pointer(event, w.session, { x = 6, y = 8 }, { content_scale = 1, cell_width = 10, cell_height = 20 }, w.now, super)
  end
  function w.rest(seconds) w.now = w.now + (seconds or 0.3); w.peek:step(w.now) end
  if output then w.write(output) end
  return w
end

return {
  peek_reads_colors_and_leaves_issue_numbers = function()
    local line = "a { color: #fff; border: rgba(255, 0, 0, 0.5) } #1E90FF80"
    Assert.equal(under(line, "#fff").color.hex, "#FFFFFF")
    local red = under(line, "255").color
    Assert.equal(red.hex, "#FF000080"); Assert.equal(red.rgb, "rgb(255 0 0 / 50%)"); Assert.equal(red.hsl, "hsl(0 100% 50% / 50%)")
    Assert.equal(under(line, "#1E").color.b, 255)
    Assert.equal(under("x hsl(210deg 50% 40%)", "210").color.hex, "#336699")
    Assert.equal(Peek.color("see #123 and #12345", 6), nil); Assert.equal(Peek.color("see #123 and #12345", 15), nil)
    Assert.equal(Peek.color("color: #123", 9).hex, "#112233")
    Assert.equal(Peek.color("page.html#add", 11), nil); Assert.equal(Peek.color("rgb(1, 2)", 3), nil); Assert.equal(Peek.color("f(1,2,3)", 3), nil)
  end,

  peek_finds_the_path_under_the_pointer = function()
    local line = "src/app.lua:42:7: error, see docs/a.md and lib/src/app.lua"
    Assert.truthy((" " .. names(under(line, "app.lua:42")) .. " "):find(" src/app.lua:42 ", 1, true))
    Assert.truthy((" " .. names(under(line, "42")) .. " "):find(" src/app.lua:42 ", 1, true))
    Assert.truthy((" " .. names(under(line, "docs")) .. " "):find(" docs/a.md ", 1, true))
    Assert.truthy((" " .. names(under(line, "lib")) .. " "):find(" lib/src/app.lua ", 1, true))
    Assert.truthy(names(under("Makefile  README.md  src/", "Makefile")):find("Makefile$"))
    Assert.truthy(names(under("run*  link@", "run")):find(" run%* run$"))
    Assert.truthy(names(under("+++ b/src/x.lua", "src")):find("src/x.lua", 1, true))
    local spaced, first, last = Peek.find("My File.txt x", 2, true) -- the whole line may be one name, but only the word is held
    Assert.equal(spaced.paths[1].path, "My File.txt x"); Assert.equal(first, 1); Assert.equal(last, 2)
    Assert.equal(Peek.find("   ", 2, true), nil)
  end,

  peek_finds_hashes_and_ignores_links_to_the_network = function()
    Assert.equal(under("d1d26d20 Merge the quick terminal", "26d").hash, "d1d26d20")
    Assert.equal(under("open https://example.com/src/a.lua now", "src"), nil)
    Assert.equal(names(under("file:///tmp/a%20b.txt#L12", "tmp")), "/tmp/a b.txt:12")
    Assert.equal(under("file://server/tmp/a", "tmp"), nil)
    Assert.equal(under("src/app.lua d1d26d20", "src", false), nil) -- on another machine
    Assert.equal(under("#ff0000", "ff", false).color.r, 255)
  end,

  peek_shows_after_a_rest_and_goes_when_the_pointer_leaves = function()
    local w = world("see src/a.lua now")
    w.move(5, 0, 0); w.rest(); Assert.equal(w.shown, nil) -- without Command
    w.move(5, 0); w.rest(0.1); Assert.equal(w.shown, nil)
    w.rest(0.2)
    Assert.equal((name_of(w)), "src/a.lua")
    Assert.equal(table.concat({ w.at[1], w.at[2], w.at[3], w.at[4] }, " "), "46 8 90 20")
    w.move(12, 0); Assert.truthy(w.shown, "moving along the item keeps it")
    w.move(14, 0); Assert.equal(w.shown, nil)
    w.move(5, 0); w.rest(); Assert.truthy(w.shown)
    w.move(5, 0, super, { kind = "wheel" }); Assert.equal(w.shown, nil)
    w.ready = false; w.move(5, 0); w.rest(); Assert.equal(w.shown, nil) -- Command-C, or another window on top
    w.ready = true; w.peek:cancel(); w.move(5, 0, super, { still = true }); w.rest(0.3); Assert.equal(w.shown, nil)
    w.rest(0.2); Assert.truthy(w.shown)
    w.write("\27[?1000h"); w.move(6, 0); Assert.equal(w.shown, nil) -- the program owns the mouse
  end,

  peek_goes_when_its_text_changes = function()
    local w = world("src/a.lua\r\nx")
    w.move(2, 0); w.rest(); Assert.truthy(w.shown)
    w.write("y"); w.rest(); Assert.truthy(w.shown, "output elsewhere leaves it")
    w.write("\27[Hother"); w.rest(); Assert.equal(w.shown, nil)
  end,

  peek_joins_wrapped_rows_and_wide_text = function()
    local w = world(("漢"):rep(3) .. " src/" .. ("long"):rep(9) .. "/a.lua:3")
    w.move(2, 1); w.rest()
    Assert.equal((name_of(w)), "src/" .. ("long"):rep(9) .. "/a.lua"); Assert.equal(select(2, name_of(w)), 3) -- after the whole line, which may be one name
    Assert.equal(w.at[1], 6)
    w.move(8, 0); Assert.truthy(w.shown, "the same item on the row above")
    w.move(3, 0); Assert.equal(w.shown, nil)
  end,

  peek_never_takes_a_remote_path_for_a_local_one = function()
    local w = world("src/a.lua #ff0000", true)
    w.move(2, 0); w.rest(); Assert.equal(w.shown, nil)
    w.move(12, 0); w.rest(); Assert.truthy(w.shown.color)
    w.remote = false -- ssh ended; its text belongs to no command
    w.move(2, 0); w.rest(); Assert.equal(w.shown, nil)
    local other = world(osc("7;file://server/work") .. "src/a.lua")
    other.move(2, 0); other.rest(); Assert.equal(other.shown, nil)
    local mine = world(osc("7;file:///work") .. "src/a.lua")
    mine.move(2, 0); mine.rest(); Assert.equal(mine.shown.base, "/work")
  end,

  peek_remembers_which_commands_ran_elsewhere = function()
    local w = world(osc("7;file:///work") .. osc("133;A") .. osc("133;B") .. "prod" .. osc("133;C") .. "\r\n") -- an alias for ssh
    w.remote = true; w.now = w.now + 1
    w.write("src/a.lua\r\n")
    w.remote = false; w.now = w.now + 1
    w.write(osc("133;D;0") .. osc("133;A") .. osc("133;B") .. "ls" .. osc("133;C") .. "\r\nsrc/b.lua")
    w.move(2, 1); w.rest(); Assert.equal(w.shown, nil)
    w.move(2, 3); w.rest(); Assert.equal((name_of(w)), "src/b.lua")
    for line, wanted in pairs({ ["ssh host ls"] = true, ["cd x && ssh host"] = true, ["$ sudo docker ps"] = true, ["A=1 screen -r"] = true,
      ["git log screen"] = false, ["grep sshd x"] = false, ["/usr/bin/ssh h"] = true, ["for h in a; do ssh $h; done"] = true }) do
      Assert.equal(Foreground.command_is_remote(line), wanted)
    end
  end,

  peek_leaves_hyperlinks_alone = function()
    local w = world(osc("8;;https://example.com") .. "src/a.lua" .. osc("8;;") .. " file:///tmp/x.txt")
    w.move(2, 0); w.rest(); Assert.equal(w.shown, nil)
    w.move(12, 0); w.rest(); Assert.equal((name_of(w)), "/tmp/x.txt")
  end,

  peek_shows_a_view_row_with_space = function()
    local w = world()
    local data = { item = "a.lua", file = "src/a.lua", line = 4 }
    local view = { index = 2, offset = 0, view_model = { info = { directory = "/work" }, rows = { {}, { text = "M a.lua" } }, data = function(_, index) return index == 2 and data or nil end } }
    local font = { content_scale = 1, cell_width = 10, cell_height = 20 }
    w.peek:row(view, { x = 0, y = 0 }, font)
    Assert.equal(w.shown.paths[1].line, 4); Assert.equal(w.shown.base, "/work"); Assert.equal(w.at[1], 20); Assert.equal(w.at[2], 60); Assert.equal(w.at[5], true)
    w.peek:row(view, { x = 0, y = 0 }, font); Assert.equal(w.shown, nil)
    Assert.equal(require("kiwi.config").parse("", "test").peek, true); Assert.equal(require("kiwi.config").parse("peek = false", "test").peek, false)
  end,
}
