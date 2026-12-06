local Json = require("kiwi.json")
local LayoutStore = require("kiwi.session.layout_store")
local Pty = require("kiwi.process.pty")
local Terminal = require("kiwi.session.terminal")

local Template = {}

function Template.capture(workspace)
  local snapshot, launches, review = workspace:snapshot(), {}, {}
  local function describe(node)
    if node.kind == "split" then
      describe(node.first)
      describe(node.second)
      return
    end
    local session = workspace.panes[node.pane_id].session
    local child = session.pty
    local model = Terminal.state(session.terminal)
    local launch = { id = node.pane_id, command = child.startup_command,
      directory = Pty.local_working_directory(model.shell.current_directory)
        or Pty.process_directory(child.pid) or child.startup_directory }
    launches[#launches + 1] = launch
    review[#review + 1] = "  Pane " .. launch.id .. "\n"
      .. "    Directory  " .. (launch.directory and Json.encode(launch.directory) or "Inherited at launch") .. "\n"
      .. "    Command    " .. (launch.command and Json.encode(launch.command) or "Default shell")
  end
  for index, tab in ipairs(snapshot.tabs) do
    review[#review + 1] = "Tab " .. index
    describe(tab.root)
    review[#review + 1] = ""
  end
  local contents, reason = LayoutStore.encode_template(snapshot, launches)
  if not contents then return nil, reason end
  local home = os.getenv("HOME")
  return {
    contents = contents,
    preview = table.concat(review, "\n"),
    path = home and home:sub(1, 1) == "/" and home .. "/kiwi-workspace.json" or "",
  }
end

return Template
