local Assert = require("tests.assert")
local Clipboard = require("kiwi.input.clipboard")
local Html = require("kiwi.terminal.selection_html")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")

local opening = '<meta charset="utf-8"><pre style="font-family:ui-monospace,Menlo,monospace">'

local function encode(text, trim, columns)
  local state = State.new(columns or 20, 4)
  Parser.new(state):feed(text)
  state:select_all()
  local html = assert(Html.encode(state, state:selection_view(), 1e6, trim))
  Assert.equal(html:sub(1, #opening), opening)
  return html:sub(#opening + 1):match("^(.*)</pre>$"), state
end

return {
  selection_html_keeps_styles_and_leaves_default_colours_out = function()
    Assert.equal(encode("a <b> & \"c\"", true), "a &lt;b&gt; &amp; &quot;c&quot;")
    Assert.equal(encode("\27[1;3;4;9mhi\27[0m x", true),
      '<span style="font-weight:bold;font-style:italic;text-decoration:underline line-through">hi</span> x')
    Assert.equal(encode("\27[38;2;1;2;3;48;2;255;0;16mrgb\27[0m", true), '<span style="color:#010203;background-color:#ff0010">rgb</span>')
    Assert.equal(encode("\27[31mred\27[0m", true), '<span style="color:#bf616a">red</span>')
    Assert.equal(encode("\27[7mswap\27[0m", true), '<span style="color:#20242b;background-color:#d8dee9">swap</span>')
  end,
  selection_html_joins_wrapped_lines_and_trims_like_the_plain_text = function()
    Assert.equal(encode("abcdef日本\r\nnext", true, 6), "abcdef日本\nnext")
    Assert.equal(encode("one   \r\n\r\ntwo\r\n", true), "one\n\ntwo")
    Assert.equal(encode("one   \r\ntwo", false), "one   \ntwo\n\n")
  end,
  selection_html_links_only_web_and_mail_addresses = function()
    Assert.equal(encode("\27]8;;https://example.com/?a=1&b=2\7link\27]8;;\7.", true), '<a href="https://example.com/?a=1&amp;b=2">link</a>.')
    Assert.equal(encode("\27]8;;file:///etc/passwd\7file\27]8;;\7", true), "file")
  end,
  clipboard_adds_html_only_when_asked_and_supported = function()
    local _, state = encode("\27[31mred\27[0m  ", true)
    local plain, html
    local bridge = { clipboard_read = function() end, clipboard_write = function(_, text) plain, html = text, nil; return true end,
      clipboard_write_rich = function(_, text, rich) plain, html = text, rich; return true end }
    local on = true
    local clipboard = Clipboard.new(bridge, { rich = function() return on end, trim = function() return true end })
    Assert.truthy(clipboard:copy(state))
    Assert.equal(plain, "red"); Assert.truthy(html:find("#bf616a", 1, true))
    on = false
    Assert.truthy(clipboard:copy(state)); Assert.equal(html, nil)
    on, bridge.clipboard_write_rich = true, nil
    Assert.truthy(clipboard:copy(state)); Assert.equal(html, nil)
  end,
}
