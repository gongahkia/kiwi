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
}
