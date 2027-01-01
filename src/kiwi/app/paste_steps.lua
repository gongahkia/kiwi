-- Asks about a paste, and hands out the rest of one that goes one command at a time.
local Protection = require("kiwi.app.paste_protection")

local Steps = {}

local function newest(state) -- the last command that ended
  local regions = state.command_regions.regions
  for index = #regions, 1, -1 do if regions[index].state == "completed" then return regions[index] end end
end

-- What to paste: true for the text as it is, another text, false to paste nothing, or nil when nobody
-- could be asked. The second result holds the commands that follow.
function Steps.confirm(text, configuration, state, pty, window)
  local shell = pty.is_foreground ~= nil and pty:is_foreground()
  local stripped
  if configuration.clipboard_paste_strip_prompts and shell then
    stripped = Protection.without_prompts((text:gsub("\r\n?", "\n")))
    text = stripped or text
  end
  local policy = configuration.clipboard_paste_protection
  if not policy then return stripped or true end
  local bracketed = state.modes.bracketed_paste == true
  local question = Protection.review(text, { bracketed = bracketed, shell = shell, step = shell and state.command_regions.open ~= nil,
    careful = policy == "careful", large = configuration.clipboard_paste_large * 1024 * 1024, suggest = configuration.clipboard_paste_suggest })
  if not question then return stripped or true end
  local index = window.review_paste and window:review_paste(question)
  if index == nil then return nil end
  local choice = question.choices[index]
  if not choice then return false end
  if bracketed and not state.modes.bracketed_paste and choice.text:find("\n", 1, true) then return false end -- it changed while the sheet was up
  if choice.steps then
    local last, first = newest(state), choice.steps[1]:gsub("\t", " ")
    return first, { commands = choice.steps, next = 2, last = last and last.id, bracketed = bracketed }
  end
  return choice.text
end

function Steps.typed(session, bytes) -- Control-C ends it, whatever the shell then reports
  if bytes == "\3" or bytes:find("^\27%[99;5") then session.paste_steps = nil end
end

-- Once the command before has ended and the shell is ready again, put the next one at its prompt.
-- A command that was interrupted ends it.
function Steps.pump(session)
  local steps = session.paste_steps
  local state = require("kiwi.session.terminal").state(session.terminal)
  local open, last = state.command_regions.open, newest(state)
  if not last or last.id == steps.last or not open or open.state ~= "prompt" and not (open.state == "command" and open.prompt_start) then return end -- fish marks the input too
  if steps.bracketed and not state.modes.bracketed_paste or not session.pty:is_foreground() then return end
  steps.last = last.id
  if last.exit_status == 130 then session.paste_steps = nil; return end
  local text = steps.commands[steps.next]:gsub("\t", " ")
  session.pty:enqueue(steps.bracketed and "\27[200~" .. text .. "\27[201~" or text)
  steps.next = steps.next + 1
  if steps.next > #steps.commands then session.paste_steps = nil end
end

return Steps
