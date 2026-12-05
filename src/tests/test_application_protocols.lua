local Assert = require("tests.assert")
local Color = require("kiwi.terminal.color")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")

local function terminal(options)
  local state = State.new(8, 3, options)
  return state, Parser.new(state)
end

local function palette(background, accent)
  return { foreground = Color.pack(220, 220, 220, 255), background = Color.pack(background, background, background, 255),
    palette = accent and { [1] = Color.pack(accent, 0, 0, 255) } or nil }
end

return {
  visibility_queries_and_subscriptions_follow_the_view_without_duplicate_updates = function()
    local state = State.new(10, 4, { visibility_reporting = true })
    local parser = Parser.new(state)
    state:set_view_visibility(false)
    parser:feed("\27[?2033$p\27[?998n\27[?2033h\27[?2033h")
    Assert.equal(table.concat(state:pop_responses()), "\27[?2033;2$y\27[?999;2n\27[?999;2n\27[?999;2n")
    state:set_view_visibility(false)
    state:set_view_visibility(true)
    state:set_view_visibility(true)
    parser:feed("\27[?2033$p\27[?2033l")
    state:set_view_visibility(false)
    Assert.equal(table.concat(state:pop_responses()), "\27[?999;1n\27[?2033;1$y")
    local unsupported = State.new(10, 4)
    Parser.new(unsupported):feed("\27[?2033$p\27[?998n")
    Assert.equal(table.concat(unsupported:pop_responses()), "\27[?2033;0$y")
  end,
  modifier_query_reports_current_encoding_without_changing_it = function()
    local state, parser = terminal()
    for level = 0, 3 do
      parser:feed("\27[>4;" .. level .. "m\27[?4m")
      Assert.equal(table.concat(state:pop_responses()), "\27[>4;" .. level .. "m")
      Assert.equal(state.modes.modify_other_keys, level)
    end
    parser:feed("\27[?m\27[?1m\27[?4;2m\27[?4$m\27[?4:2m")
    Assert.equal(#state:pop_responses(), 0)
    Assert.equal(state.modes.modify_other_keys, 3)
    Assert.equal(state.stats.unknown.csi, 5)
  end,
  unsupported_csi_intermediates_do_not_mutate_display_or_modes = function()
    local Snapshot = require("kiwi.terminal.snapshot")
    local state, parser = terminal()
    parser:feed("\27[31mabc\27[2;2H")
    local before = Snapshot.encode(state)
    parser:feed("\27[0%m\27[2%J\27[8%A\27[20%h\27[1;2%r")
    Assert.equal(Snapshot.encode(state), before)
    Assert.equal(state.stats.unknown.csi, 5)
    Assert.equal(#state:pop_responses(), 0)
  end,
  vim_negative_probes_preserve_attributes_cursor_and_parser_recovery = function()
    local sequence = "\27[31mabc\27Pzz\27\\\27[0%m\27[6nX"
    for split = 0, #sequence do
      local state, parser = terminal()
      parser:feed(sequence:sub(1, split)); parser:feed(sequence:sub(split + 1)); parser:finish()
      Assert.equal(table.concat(state:pop_responses()), "\27[1;4R")
      Assert.equal(state:get(3, 0).glyph, "X")
      Assert.equal(state:get(3, 0).fg, state:get(0, 0).fg)
      Assert.equal(state.stats.unknown.csi, 1)
      Assert.equal(state.stats.unknown.dcs, 1)
      Assert.equal(parser.stats.ignored, 1)
      Assert.equal(parser.stats.errors, 0)
    end
  end,
  version_query_identifies_kiwi_and_rejects_parameters_or_control_injection = function()
    local state, parser = terminal({ terminal_version = "0.1.0-test+12" })
    parser:feed("\27[>q\27[>0q\27[>1q\27[>0;0q\27[>0 q")
    local replies = state:pop_responses()
    Assert.equal(#replies, 2)
    Assert.equal(replies[1], "\27P>|Kiwi(0.1.0-test+12)\27\\")
    Assert.equal(replies[2], replies[1])
    Assert.equal(state.stats.unknown.csi, 3)
    Assert.equal(pcall(terminal, { terminal_version = "bad\27\\" }), false)
    Assert.equal(pcall(terminal, { terminal_version = string.rep("a", 65) }), false)
  end,
  theme_query_reports_the_configured_terminal_background = function()
    for _, item in ipairs({ { 20, 1 }, { 240, 2 } }) do
      local state, parser = terminal({ colors = palette(item[1]) })
      parser:feed("\27[?996n")
      Assert.equal(state:pop_responses()[1], "\27[?997;" .. item[2] .. "n")
      Assert.equal(state.modes.color_scheme_reporting, false)
    end
  end,
  theme_subscription_only_notifies_for_changed_host_palettes = function()
    local state, parser = terminal({ colors = palette(20) })
    parser:feed("\27[?2031h\27[?2031$p")
    Assert.equal(table.concat(state:pop_responses()), "\27[?2031;1$y")
    state:configure_palette(palette(20))
    Assert.equal(#state:pop_responses(), 0)
    state:configure_palette(palette(240))
    Assert.equal(table.concat(state:pop_responses()), "\27[?997;2n")
    state:configure_palette(palette(240, 120))
    Assert.equal(table.concat(state:pop_responses()), "\27[?997;2n")
    parser:feed("\27[?2031l")
    state:configure_palette(palette(20))
    Assert.equal(#state:pop_responses(), 0)
  end,
  application_colour_changes_do_not_create_notification_feedback = function()
    local state, parser = terminal({ colors = palette(20) })
    parser:feed("\27[?2031h\27]11;#ffffff\7\27]4;1;#ff0000\7")
    Assert.equal(#state:pop_responses(), 0)
    parser:feed("\27[?996n")
    Assert.equal(table.concat(state:pop_responses()), "\27[?997;1n")
  end,
  application_modes_support_query_save_restore_and_resets = function()
    for _, reset in ipairs({ "\27c", "\27[!p" }) do
      local state, parser = terminal()
      parser:feed("\27[?7727;2031h\27[?7727;2031s\27[?7727;2031l\27[?7727;2031r")
      Assert.equal(state:input_modes().application_escape, true)
      parser:feed("\27[?7727$p\27[?2031$p")
      Assert.equal(table.concat(state:pop_responses()), "\27[?7727;1$y\27[?2031;1$y")
      parser:feed(reset .. "\27[?7727$p\27[?2031$p")
      Assert.equal(table.concat(state:pop_responses()), "\27[?7727;2$y\27[?2031;2$y")
      Assert.equal(state:input_modes().application_escape, false)
    end
  end,
  malformed_application_requests_remain_observable_and_do_not_change_modes = function()
    local state, parser = terminal()
    parser:feed("\27[?7727#h\27[?2031#h\27[?996;1n\27[?996$n")
    Assert.equal(#state:pop_responses(), 0)
    Assert.equal(state.modes.application_escape, false)
    Assert.equal(state.modes.color_scheme_reporting, false)
    Assert.equal(state.stats.unknown.csi, 4)
  end,
}
