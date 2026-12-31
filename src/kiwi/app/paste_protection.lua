-- The question asked before a paste that could run commands by itself.
local Protection = {}

local preview_lines, preview_bytes = 5, 80

local function shorten(line)
  line = line:gsub("%c", "·")
  if #line <= preview_bytes then return line end
  local last = preview_bytes
  while last > 0 and line:byte(last + 1) >= 0x80 and line:byte(last + 1) < 0xc0 do last = last - 1 end -- keep characters whole
  return line:sub(1, last) .. "…"
end

function Protection.question(text, risk)
  text = text:gsub("\r\n?", "\n")
  local lines, count = {}, 0
  for line in (text:sub(-1) == "\n" and text or text .. "\n"):gmatch("([^\n]*)\n") do
    count = count + 1
    if count <= preview_lines then lines[count] = shorten(line) end
  end
  if count > preview_lines then lines[#lines + 1] = "…" end
  local reason = risk == "marker" and "The text contains a hidden sequence that ends a paste early, so what follows it could run as commands."
    or "The program does not mark pasted text, so each line could run as soon as it is pasted."
  return string.format("Paste %d %s into the terminal?", count, count == 1 and "line" or "lines"),
    reason .. "\n\n" .. table.concat(lines, "\n")
end

return Protection
