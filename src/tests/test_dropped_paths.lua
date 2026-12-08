local Assert = require("tests.assert")
local DroppedPaths = require("kiwi.input.dropped_paths")

return {
  dropped_paths_are_escaped_shell_words = function()
    Assert.equal(DroppedPaths.text({ "/Users/me/My File (1).txt" }), "/Users/me/My\\ File\\ \\(1\\).txt ")
    Assert.equal(DroppedPaths.text({ "/tmp/a", "/tmp/it's" }), "/tmp/a /tmp/it\\'s ")
    Assert.equal(DroppedPaths.text({ "/tmp/$HOME;rm*" }), "/tmp/\\$HOME\\;rm\\* ")
    Assert.equal(DroppedPaths.text({ "/tmp/café" }), "/tmp/café ")
  end,

  dropped_paths_skip_control_characters_and_empty_drops = function()
    Assert.equal(DroppedPaths.text({ "/tmp/bad\nname", "/tmp/ok" }), "/tmp/ok ")
    local text, reason = DroppedPaths.text({ "/tmp/bad\27name" })
    Assert.equal(text, nil)
    Assert.equal(reason, "empty")
  end,

  dropped_paths_are_bounded = function()
    local text, reason = DroppedPaths.text({ "/" .. string.rep("a", DroppedPaths.maximum_bytes) })
    Assert.equal(text, nil)
    Assert.equal(reason, "over-limit")
  end,
}
