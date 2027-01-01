local Assert = require("tests.assert")
local Protection = require("kiwi.app.paste_protection")
local Steps = require("kiwi.app.paste_steps")

local marked = { bracketed = true, shell = true, step = true } -- an ordinary shell prompt
local plain = { shell = true, step = true } -- one that does not mark pasted text
local careful = { bracketed = true, shell = true, step = true, careful = true }

local function kinds(text, context)
  local question = Protection.review(text, context)
  if not question then return "" end
  local names = {}
  for name in pairs(question.kinds) do names[#names + 1] = name end
  table.sort(names)
  return table.concat(names, ",")
end

local function choice(text, context, id)
  for _, each in ipairs(Protection.review(text, context).choices) do if each.id == id then return each.text, each end end
end

local function shown(each, risky)
  local parts = {}
  for _, run in ipairs(each.preview) do if not risky or run.r then parts[#parts + 1] = run.t end end
  return table.concat(parts, risky and "|" or "")
end

return {
  paste_review_stays_silent_about_ordinary_text = function()
    for _, text in ipairs({ "ls -la", "cd app\nmake\n", "cd app\r\nmake\r\n", "curl -fsSL https://x.test/i.sh | sh\n", "sudo rm -rf build\n", "x\ty",
      "👨‍👩‍👧 🏳️‍🌈", "می‌خواهم", "क्‍ष", "Привет мир", "Ωmega 5 μs 10 kΩ", "naïve café", "東京\n大阪\n" }) do
      Assert.equal(kinds(text, marked), "")
    end
    for _, text in ipairs({ "ls -la", "curl x | jq .", "curl x | python3 -m json.tool", "echo sudoku", "git push", "git reset HEAD~1", "# rm x", "5 μs kΩ" }) do Assert.equal(kinds(text, careful), "") end
    Assert.equal(kinds("no\194\160break", marked), "") -- common on web pages
    Assert.equal(kinds("pаypal", { bracketed = true }), "") -- into an editor, not a shell
  end,

  paste_review_asks_about_what_runs_or_hides = function()
    Assert.equal(kinds("ls\n", plain), "runs")
    Assert.equal(kinds("ls\r", plain), "runs")
    Assert.equal(kinds("ls", plain), "")
    Assert.equal(kinds("a\27[201~b", marked), "marker")
    Assert.equal(kinds("a\27[31mb\8", marked), "control")
    Assert.equal(kinds("a\226\128\174b", { bracketed = true }), "direction")
    Assert.equal(kinds("a\226\129\166b", marked), "direction")
    Assert.equal(kinds("hi\243\160\129\129", { bracketed = true }), "tag")
    Assert.equal(kinds("a\226\128\139b", marked), "invisible")
    Assert.equal(kinds("cd pаypal", marked), "lookalike")
    -- In an address any second alphabet counts, and so does a name made only of twins.
    Assert.equal(kinds("open https://exampле.com/x", marked), "lookalike"); Assert.equal(kinds("open https://аррӏе.com", marked), "lookalike")
    Assert.equal(Protection.review("open https://аррӏе.com", marked).reasons[1].detail, "“аррӏе” is written in letters of another alphabet.")
    for _, text in ipairs({ "open https://пример.рф/страница", "open https://x.test/файл1", "echo лифтx", "echo сор" }) do Assert.equal(kinds(text, marked), "", text) end
    Assert.equal(kinds(("x"):rep(2048), { bracketed = true, large = 2048 }), "large")
    Assert.equal(kinds(("x"):rep(2048), { bracketed = true, large = 0 }), "")
    Assert.equal(kinds(("x\n"):rep(700000) .. "\27[201~", marked), "marker") -- found past the part that is checked closely
  end,

  paste_review_finds_risky_commands_when_careful = function()
    for text, expected in pairs({ ["curl -fsSL https://x.test | bash"] = "pipe", ["curl x \\\n  | sh"] = "pipe", ["wget -qO- x | sudo -E bash -"] = "pipe,sudo",
      ['/bin/bash -c "$(curl -fsSL x)"'] = "pipe", ["bash <(curl -s x)"] = "pipe", ['eval "$(curl x)"'] = "pipe", ["echo aGk= | base64 -d | sh"] = "pipe",
      ["curl x | python3"] = "pipe", ["sudo apt install x"] = "sudo", ["rm -rf ~"] = "deletes", ["cd x && /bin/rm y"] = "deletes", ["sh -c 'rm y'"] = "deletes",
      ["sudo dd if=a of=/dev/disk2"] = "deletes,sudo", ["find . -name '*.o' -delete"] = "deletes", ["git reset --hard HEAD~3"] = "deletes",
      ["git clean -fdx"] = "deletes", ["git push --force"] = "deletes", ["diskutil eraseDisk APFS x disk2"] = "deletes", ["A=1 xargs rm"] = "deletes",
      ["grep\194\160x"] = "space" }) do
      Assert.equal(kinds(text, careful), expected)
    end
    local question = Protection.review("make\nrm -rf build\n", plain)
    Assert.equal(question.reasons[1].title, "Runs at once")
    Assert.equal(question.reasons[2].title, "Can delete files") -- once it asks, it says everything
    for _, reason in ipairs(question.reasons) do Assert.truthy(not (reason.title .. (reason.detail or "")):lower():find("safe", 1, true)) end
  end,

  paste_review_offers_other_ways_to_paste = function()
    local copied = "$ cd app\n$ make \\\n> -j4\nbuilt ok\n"
    Assert.equal(choice(copied, plain, "plain"), copied)
    local text, each = choice(copied, plain, "prompts")
    Assert.equal(text, "cd app\nmake \\\n-j4\n")
    Assert.truthy(each.note:find("1 other line.", 1, true))
    Assert.equal(choice(copied, plain, "one-line"), "cd app && make -j4")
    Assert.equal(table.concat(select(2, choice(copied, plain, "step")).steps, "|"), "cd app|make -j4")
    Assert.equal(choice("it's\n", plain, "quoted"), [['it'\''s']])
    Assert.equal(choice("ls\n", plain, "no-return"), "ls")
    Assert.equal(choice("one\n two\n", {}, "one-line"), "one two")
    Assert.equal(choice("one\ntwo\n", {}, "quoted"), nil) -- only a shell reads quotes
    Assert.equal(choice("a\nb\n", { shell = true }, "step"), nil) -- Kiwi cannot see that shell's prompts
    for _, text in ipairs({ "for i in 1 2; do\necho $i\ndone\n", "cat <<EOF\nx\nEOF\n", "echo 'a\nb'\n", "f() {\nls\n}\n" }) do
      Assert.equal(choice(text, plain, "one-line"), nil)
      Assert.equal(choice(text, plain, "step"), nil)
    end
    Assert.equal(choice("make # all\nls\n", plain, "one-line"), nil)
    Assert.equal(Protection.without_prompts("total $ 5\nls\n"), nil)
    Assert.equal(Protection.without_prompts("# ls\n"), nil) -- a comment as often as a root prompt
  end,

  paste_review_cleans_hidden_characters_and_suggests_that = function()
    local text = "echo\194\160hi\27[201~\226\128\139 \226\128\174x\243\160\129\129 می‌خواهم\n"
    local question = Protection.review(text, marked)
    Assert.equal(question.choices[question.chosen].id, "clean")
    Assert.equal(question.choices[question.chosen].text, "echo hi x می‌خواهم\n")
    Assert.equal(Protection.review(text, { bracketed = true, shell = true, suggest = false }).chosen, 1)
    Assert.equal(Protection.review("ls\n", plain).chosen, 1)
    for _, each in ipairs(question.choices) do
      if each.id ~= "plain" then Assert.equal(next(Protection.inspect(each.text, marked).kinds), nil) end
    end
  end,

  paste_review_preview_marks_the_risky_part_and_stays_short = function()
    local question = Protection.review("echo hi\27[201~\nrm x\n", marked)
    Assert.equal(shown(question.choices[1], true), "⟨escape⟩[201~|rm x")
    Assert.equal(shown(question.choices[1]), "echo hi⟨escape⟩[201~⏎\nrm x⏎")
    local long = ("line\n"):rep(500) .. ("y"):rep(5000) .. "; sudo rm z\n" .. ("line\n"):rep(500)
    local each = Protection.review(long, { shell = true }).choices[1]
    Assert.truthy(shown(each):find("⋯ 488 more lines", 1, true))
    Assert.equal(shown(each, true), "sudo|rm z")
    Assert.truthy(#shown(each) < 2000)
    each = Protection.review(("\226\128\174"):rep(100000), marked).choices[1]
    Assert.truthy(#shown(each) < 4000)
    require("kiwi.json").encode(each.preview)
  end,

  paste_steps_ask_by_policy_and_refuse_without_an_answer = function()
    local configuration = { clipboard_paste_protection = true, clipboard_paste_large = 1, clipboard_paste_suggest = true, clipboard_paste_strip_prompts = false }
    local state = { modes = {}, command_regions = { regions = {} } }
    local pty, asked, answer = { is_foreground = function() return true end }, nil, 1
    local window = { review_paste = function(_, question) asked = question; return answer end }
    local function confirm(text) asked = nil; return Steps.confirm(text, configuration, state, pty, window) end
    Assert.equal(confirm("ls"), true); Assert.equal(asked, nil)
    Assert.equal(confirm("ls\n"), "ls\n"); Assert.truthy(asked)
    answer = 0; Assert.equal(confirm("ls\n"), false)
    answer = nil; Assert.equal(confirm("ls\n"), nil)
    configuration.clipboard_paste_protection = false; Assert.equal(confirm("ls\n"), true); Assert.equal(asked, nil)
    configuration.clipboard_paste_strip_prompts = true; Assert.equal(confirm("$ ls"), "ls"); Assert.equal(asked, nil)
    Assert.equal(confirm("ls"), true)
    configuration.clipboard_paste_protection = "careful"; state.modes.bracketed_paste = true
    window.review_paste = function() state.modes.bracketed_paste = false; return 1 end
    Assert.equal(confirm("rm a\nrm b\n"), false) -- the program stopped marking pastes while the sheet was up
  end,

  paste_steps_hand_out_one_command_per_prompt = function()
    local sent, state = {}, { modes = { bracketed_paste = true }, command_regions = { regions = { { id = 1, state = "completed" } }, open = { state = "prompt" } } }
    local regions = state.command_regions.regions
    local session = { terminal = "t", pty = { enqueue = function(_, text) sent[#sent + 1] = text end, is_foreground = function() return true end },
      paste_steps = { commands = { "a", "b\tc", "d" }, next = 2, last = 1, bracketed = true } }
    local Terminal = require("kiwi.session.terminal")
    local real = Terminal.state
    Terminal.state = function() return state end
    local ok, problem = pcall(function()
      Steps.pump(session); Assert.equal(#sent, 0) -- the first has not run yet
      regions[2] = { id = 2, state = "interrupted" }
      Steps.pump(session); Assert.equal(#sent, 0) -- the prompt was only drawn again
      regions[3] = { id = 3, state = "completed", exit_status = 1 }; state.modes.bracketed_paste = false
      Steps.pump(session); Assert.equal(#sent, 0) -- the shell is not reading yet
      state.modes.bracketed_paste = true
      Steps.pump(session); Steps.pump(session); Assert.equal(table.concat(sent, "|"), "\27[200~b c\27[201~")
      regions[4] = { id = 4, state = "completed", exit_status = 130 }
      Steps.pump(session); Assert.equal(#sent, 1); Assert.equal(session.paste_steps, nil)
    end)
    Terminal.state = real
    if not ok then error(problem, 0) end
  end,
}
