local Assert = require("tests.assert")
local Clipboard = require("kiwi.platform.cocoa_clipboard")

return {
  cocoa_clipboard_maps_standard_formats_and_utf8_aliases = function()
    Assert.equal(Clipboard.type_for_mime("text/plain"), "public.utf8-plain-text")
    Assert.equal(Clipboard.type_for_mime("text/plain;charset=utf-8"), "public.utf8-plain-text")
    Assert.equal(Clipboard.mime_for_type("public.html"), "text/html")
    Assert.equal(Clipboard.mime_for_type("public.png"), "image/png")
    Assert.equal(Clipboard.type_for_mime("IMAGE/JPEG"), "public.jpeg")
    Assert.equal(Clipboard.mime_for_type("public.file-url"), nil)
  end,

  cocoa_clipboard_preserves_custom_format_identity_and_rejects_invalid_types = function()
    local mime = "application/x.kiwi+Fixture"
    local type_name = assert(Clipboard.type_for_mime(mime))
    Assert.equal(Clipboard.mime_for_type(type_name), mime)
    Assert.equal(Clipboard.type_for_mime("text/no space"), nil)
    Assert.equal(Clipboard.mime_for_type("io.github.gongahkia.kiwi.mime.00"), nil)
    Assert.equal(Clipboard.mime_for_type("io.github.gongahkia.kiwi.mime.123"), nil)
    Assert.equal(Clipboard.mime_for_type("io.github.gongahkia.kiwi.mime.zz"), nil)
  end,
}
