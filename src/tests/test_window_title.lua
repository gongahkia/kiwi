local Assert = require("tests.assert")
local WindowTitle = require("kiwi.app.window_title")
return {
  macos_untitled_windows_show_the_working_directory = function()
    Assert.equal(WindowTitle.fallback("OSX", "/Users/kiwi", "/Users/kiwi"), "~")
    Assert.equal(WindowTitle.fallback("OSX", "/Users/kiwi/project", "/Users/kiwi/"), "~/project")
    Assert.equal(WindowTitle.fallback("OSX", "/Users/kiwiana", "/Users/kiwi"), "/Users/kiwiana")
    Assert.equal(WindowTitle.fallback("OSX", "/tmp", nil), "/tmp")
  end,
  macos_untitled_windows_without_a_directory_show_the_application = function()
    Assert.equal(WindowTitle.fallback("OSX", nil, "/Users/kiwi"), "Kiwi")
    Assert.equal(WindowTitle.fallback("OSX", "relative", "/Users/kiwi"), "Kiwi")
    Assert.equal(WindowTitle.fallback("OSX", "/bad\npath", "/Users/kiwi"), "Kiwi")
  end,
  other_platforms_keep_their_existing_title = function()
    Assert.equal(WindowTitle.fallback("Linux", "/home/kiwi", "/home/kiwi"), "Kiwi M2 terminal")
  end,
}
