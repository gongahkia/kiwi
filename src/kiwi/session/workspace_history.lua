local Utf8 = require("kiwi.terminal.utf8")

local History = { maximum_bytes = 128 * 1024, pane_bytes = 16 * 1024, maximum_rows = 500, maximum_blocks = 8 }

local function plain(text)
  return (text:gsub("[^%C\n]", " "))
end

local function capture_scrollback(state, budget)
  local document = state:document("primary")
  local parts, first, bytes = {}, document:count(), 0
  for index = first, math.max(1, first - History.maximum_rows + 1), -1 do
    local row = document:row(index).row
    local text = state:range_text({ scope = "primary", start = { row_index = index, column = 0 },
      finish = { row_index = index, column = state.columns } }, budget - bytes)
    if not text then break end
    if #parts > 0 or text ~= "" then
      local part = plain(text) .. (row.wrapped and "" or "\n")
      if #part + bytes > budget then break end
      parts[#parts + 1], bytes = part, bytes + #part
    end
  end
  for index = 1, math.floor(#parts / 2) do
    local other = #parts + 1 - index
    parts[index], parts[other] = parts[other], parts[index]
  end
  return #parts > 0 and table.concat(parts) or nil, bytes
end

function History.capture(state, policy, available)
  local budget = math.min(available, History.pane_bytes)
  if budget < 128 then return nil, 0 end
  local entry, used = {}, 0
  if policy.restore_scrollback then
    entry.scrollback, used = capture_scrollback(state, policy.restore_command_blocks and math.floor(budget / 2) or budget)
  end
  if policy.restore_command_blocks then
    local blocks = state:command_blocks(true)
    local commands = {}
    for _, row in ipairs(blocks and blocks.rows or {}) do
      local output, _, info = state:command_output(math.min(8192, budget - used), blocks.region_ids[row], true, true)
      if output then
        local label = plain(info.label)
        local bytes = #label + #output + 32
        if used + bytes <= budget then
          commands[#commands + 1] = { label = label, output = plain(output), exit_status = info.exit_status }
          used = used + bytes
          if #commands == History.maximum_blocks then break end
        end
      end
    end
    if #commands > 0 then entry.commands = commands end
  end
  return used > 0 and entry or nil, used
end

function History.restore(state, entry, policy)
  if not entry then return end
  if policy.restore_command_blocks then state.restored_commands = entry.commands end
  local text = entry.scrollback
  if not policy.restore_scrollback or not text or state.scrollback.limit == 0 then return end
  local scratch = require("kiwi.terminal.state").new(state.columns, 1, {
    colors = state.colors, scrollback_limit = math.min(History.maximum_rows, state.scrollback.limit),
    ambiguous_width = state.width_policy.ambiguous_width, private_use_width = state.width_policy.private_use_width,
  })
  local function newline()
    scratch:carriage_return()
    scratch:line_feed()
  end
  local decoder = Utf8.Decoder.new(function(codepoint, glyph)
    if codepoint == 10 then newline()
    elseif codepoint >= 32 and (codepoint < 127 or codepoint > 159) then scratch:write_codepoint(glyph, codepoint) end
  end)
  for index = 1, #text do decoder:feed_byte(text:byte(index)) end
  decoder:finish()
  if text:sub(-1) ~= "\n" then newline() end
  for index = 1, scratch.scrollback:size() do
    local row = scratch.scrollback:get(index)
    row.line_id = state:allocate_line_id()
    state.scrollback:push(row)
  end
  scratch:release_history()
end

return History
