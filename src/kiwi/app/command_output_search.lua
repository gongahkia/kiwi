local Search = {}

function Search.collect(lines, query)
  local rows, ends, starts = {}, {}, {}
  if query == "" then return { rows = rows, ends = ends, starts = starts } end
  query = query:lower()
  for row, text in ipairs(lines) do
    local lower = text:lower()
    local first = #starts + 1
    local start, finish = lower:find(query, 1, true)
    while start do
      starts[#starts + 1] = start
      start, finish = lower:find(query, finish + 1, true)
    end
    if #starts >= first then
      rows[#rows + 1] = row
      ends[#ends + 1] = #starts
    end
  end
  return { rows = rows, ends = ends, starts = starts }
end

function Search.row_for_match(ends, match)
  local first, last = 1, #ends
  while first < last do
    local middle = math.floor((first + last) / 2)
    if ends[middle] < match then first = middle + 1 else last = middle end
  end
  return first
end

return Search
