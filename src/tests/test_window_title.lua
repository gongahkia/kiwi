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
