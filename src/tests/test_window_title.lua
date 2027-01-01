local Assert = require("tests.assert")
local WindowTitle = require("kiwi.app.window_title")
return {
  macos_untitled_windows_show_the_working_directory = function()
    Assert.equal(WindowTitle.fallback("/Users/kiwi", "/Users/kiwi"), "~")
    Assert.equal(WindowTitle.fallback("/Users/kiwi/project", "/Users/kiwi/"), "~/project")
    Assert.equal(WindowTitle.fallback("/Users/kiwiana", "/Users/kiwi"), "/Users/kiwiana")
    Assert.equal(WindowTitle.fallback("/tmp", nil), "/tmp")
  end,
  macos_untitled_windows_without_a_directory_show_the_application = function()
    Assert.equal(WindowTitle.fallback(nil, "/Users/kiwi"), "Kiwi")
    Assert.equal(WindowTitle.fallback("relative", "/Users/kiwi"), "Kiwi")
    Assert.equal(WindowTitle.fallback("/bad\npath", "/Users/kiwi"), "Kiwi")
  end,
  titles_show_the_last_parts_of_a_long_path = function()
    local function shown(path) return WindowTitle.shown(path, "/Users/kiwi") end
    Assert.equal(shown("/Users/kiwi"), "~"); Assert.equal(shown("/"), "/"); Assert.equal(shown("/tmp"), "/tmp")
    Assert.equal(shown("/Users/kiwi/a/b"), "~/a/b"); Assert.equal(shown("/Users/kiwi/a/b/c"), "…/a/b/c")
    Assert.equal(shown("/Users/kiwi/w/x/a/b/c"), "…/a/b/c"); Assert.equal(shown("/usr/local/lib"), "/usr/local/lib")
    Assert.equal(shown("/usr/local/lib/lua"), "…/local/lib/lua"); Assert.equal(shown(nil), "Kiwi")
    Assert.equal(table.concat({ WindowTitle.split("🔒 …/a/b/c", "/Users/kiwi/w/a/b/c", "/Users/kiwi") }, "|"), "🔒 |~/w/a/b/c")
  end,
  a_running_command_titles_the_window_on_one_line = function()
    Assert.equal(WindowTitle.command("make test"), "make test")
    Assert.equal(WindowTitle.command("  for f in *; do\n echo $f\ndone"), "for f in *; do")
    Assert.equal(WindowTitle.command("a\tb "), "a b"); Assert.equal(WindowTitle.command(" \n"), nil); Assert.equal(WindowTitle.command(false), nil)
    Assert.equal(WindowTitle.command(("é"):rep(150)), ("é"):rep(99) .. "…")
  end,
  only_titles_that_end_in_the_folder_are_shortened_in_tabs = function()
    local function split(title) return table.concat({ WindowTitle.split(title, "/Users/kiwi/a/app", "/Users/kiwi") }, "|") end
    Assert.equal(split("~/a/app"), "|~/a/app")
    Assert.equal(split("[panes] ~/a/app"), "[panes] |~/a/app")
    Assert.equal(split("vim notes.txt"), "")
    Assert.equal(split("~/b/app"), "")
    Assert.equal(select("#", WindowTitle.split("Kiwi", nil, "/Users/kiwi")), 1)
  end,
  tabs_show_folder_names_and_tell_same_names_apart = function()
    local names = require("kiwi.platform.window").tab_names
    Assert.equal(names({ "~/a/app", "~/b/docs", "~", "/" }), "app\ndocs\n~\n/")
    Assert.equal(names({ "~/a/app", "~/b/app", "~/c/docs", "~/b/app" }), "a/app\nb/app\ndocs\nb/app")
    Assert.equal(names({ "/x/a/app", "/y/a/app", "~/app" }), "x/a/app\ny/a/app\n~/app")
    Assert.equal(names({ "/app", "~/app" }), "app\n~/app")
  end,
}
