-- The selection as HTML, for pasting with colours and styles into documents and mail.
-- Default colours are left out, so text stays readable on the page it lands on.
local SelectionHtml = {}

local bit = require("bit")
local Color = require("kiwi.terminal.color")
local Selection = require("kiwi.input.selection")
local flags = require("kiwi.terminal.attributes").flags

local entities = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }
local function escape(text) return (text:gsub('[&<>"]', entities)) end

local function hex(value)
  local color = Color.unpack(value)
  return ("#%02x%02x%02x"):format(color.red, color.green, color.blue)
end

local function style(cell)
  local rules = {}
  local function has(flag) return bit.band(cell.flags, flag) ~= 0 end
  -- Inverse text has already swapped its colours, so a default can sit in either place.
  local inverse = has(flags.inverse)
  if cell.fg_slot ~= 0 or inverse then rules[#rules + 1] = "color:" .. hex(cell.fg) end
  if cell.bg_slot ~= 0 or inverse then rules[#rules + 1] = "background-color:" .. hex(cell.bg) end
  if has(flags.bold) then rules[#rules + 1] = "font-weight:bold" end
  if has(flags.italic) then rules[#rules + 1] = "font-style:italic" end
  if has(flags.faint) then rules[#rules + 1] = "opacity:0.6" end
  local underline, strike = has(flags.underline), has(flags.strike)
  if underline or strike then
    rules[#rules + 1] = "text-decoration:" .. (underline and strike and "underline line-through" or underline and "underline" or "line-through")
  end
  return table.concat(rules, ";")
end

local function blank(cell)
  return not cell or cell.glyph == " " and not cell.continuation
end

function SelectionHtml.encode(state, view, maximum_bytes, trim)
  if not view.active or not view.visible or view.empty then return nil, "no-selection" end
  local document, output, bytes = state:document(view.scope), {}, 0
  local cache, open_style, open_link = {}, "", nil
  local pending = 0 -- line breaks held back, so trailing blank lines can be dropped
  local function append(value)
    bytes = bytes + #value
    output[#output + 1] = value
  end
  local function switch(next_style, next_link)
    if next_style == open_style and next_link == open_link then return end
    if open_style ~= "" then append("</span>") end
    if next_link ~= open_link then
      if open_link then append("</a>") end
      if next_link then append('<a href="' .. escape(next_link) .. '">') end
    end
    if next_style ~= "" then append('<span style="' .. next_style .. '">') end
    open_style, open_link = next_style, next_link
  end
  append('<meta charset="utf-8"><pre style="font-family:ui-monospace,Menlo,monospace">')
  for index = view.start.row_index, view.finish.row_index do
    local row = document:row(index).row
    local start, finish = Selection.row_span(view, row, index, state.columns)
    if trim and not row.wrapped then
      while finish > start and blank(row.cells[finish - 1]) do finish = finish - 1 end
    end
    if finish > start and pending > 0 then
      switch("", nil)
      append(("\n"):rep(pending))
      pending = 0
    end
    for column = start, finish - 1 do
      local cell = row.cells[column]
      if cell and not cell.continuation then
        -- Cells that share a style share these six values.
        local key = cell.fg .. "," .. cell.bg .. "," .. cell.flags .. "," .. tostring(cell.fg_slot) .. "," .. tostring(cell.bg_slot)
        local rules = cache[key]
        if not rules then
          rules = style(cell)
          cache[key] = rules
        end
        local link = cell.hyperlink_id and state.hyperlinks[cell.hyperlink_id]
        link = link and link.uri
        if link and not link:match("^https?://") and not link:match("^mailto:") then link = nil end
        switch(rules, link)
        append(entities[cell.glyph] or #cell.glyph > 1 and escape(cell.glyph) or cell.glyph)
        if bytes > maximum_bytes then return nil, "over-limit" end
      end
    end
    if index < view.finish.row_index and (view.mode == "block" or not row.wrapped) then pending = pending + 1 end
  end
  switch("", nil)
  if not trim and pending > 0 then append(("\n"):rep(pending)) end
  append("</pre>")
  return table.concat(output)
end

return SelectionHtml
