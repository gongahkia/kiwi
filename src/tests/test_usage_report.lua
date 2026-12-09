local Assert = require("tests.assert")
local Report = require("kiwi.diagnostics.usage_report")
local Terminal = require("kiwi.session.terminal")

local function temporary_path()
  local path = os.tmpname()
  os.remove(path)
  return path .. "-diagnostics/report.json"
end

local function cleanup(path)
  os.remove(path)
  os.remove(path:match("^(.+)/[^/]+$"))
end

return {
  usage_report_names_sequences_without_contents = function()
    Assert.equal(Report.sequence_name("csi", { private = "?", parameters = { 5522 }, intermediates = "", final = "h" }), "CSI ?5522h")
    Assert.equal(Report.sequence_name("csi", { private = "", parameters = { 0 }, intermediates = "%", final = "m" }), "CSI 0%m")
    Assert.equal(Report.sequence_name("csi", { private = "", parameters = { 1, 2, 3, 4, 5, 6 }, intermediates = "", final = "x" }), "CSI 1;2;3;4;…x")
    Assert.equal(Report.sequence_name("osc", { command = 72 }), "OSC 72")
    -- Free text never becomes part of a name.
    Assert.equal(Report.sequence_name("osc", { command = "secret words" }), "OSC ?")
    Assert.equal(Report.sequence_name("dcs", "unsupported"), "DCS unsupported")
    Assert.equal(Report.sequence_name("dcs", "my password"), "DCS")
  end,

  usage_report_hides_the_home_folder_and_traceback_in_crashes = function()
    local summary = Report.crash_summary("/Users/friend/kiwi/src/a.lua:9: boom\nstack traceback:\n\tlocal x", "/Users/friend")
    Assert.equal(summary, "~/kiwi/src/a.lua:9: boom")
  end,

  terminal_counts_unknown_sequences_only_when_the_report_is_enabled = function()
    local path = temporary_path()
    local ok, failure = pcall(function()
      Report.reset()
      local terminal = Terminal.new({ columns = 20, rows = 4 })
      terminal:write("\27[?5522h")
      Assert.equal(Report.finish({ path = path, version = "test" }), false)
      Assert.equal(io.open(path, "rb"), nil, "a disabled report writes nothing")

      Report.enable()
      terminal:write("\27[?5522h\27[?5522hplain text\27]72;t=a;text/uri-list\27\\")
      Report.record_crash("boom", "/nowhere")
      Assert.truthy(Report.finish({ path = path, version = "test", platform = "Test x64" }))
      Report.reset()
      Report.enable()
      terminal:write("\27[?5522h")
      Assert.truthy(Report.finish({ path = path, version = "test", platform = "Test x64" }))

      local stored = Report.load(path)
      Assert.equal(stored.sessions, 2)
      Assert.equal(stored.unknown_sequences["CSI ?5522h"], 3)
      Assert.equal(stored.unknown_sequences["OSC 72"], 1)
      Assert.equal(#stored.crashes, 1)
      Assert.equal(stored.crashes[1].error, "boom")
      local text = Report.format(stored, path)
      Assert.truthy(text:find("CSI ?5522h", 1, true))
      Assert.truthy(not text:find("plain text", 1, true) and not text:find("uri-list", 1, true))
    end)
    Report.reset()
    cleanup(path)
    if not ok then error(failure, 0) end
  end,

  usage_report_explains_how_to_opt_in_when_empty = function()
    local text = Report.format(Report.load("/nonexistent/kiwi/diagnostics.json"), "/nonexistent/kiwi/diagnostics.json")
    Assert.truthy(text:find("diagnostics-report = true", 1, true))
    Assert.truthy(text:find("KIWI_DIAGNOSTICS=1", 1, true))
  end,
}
