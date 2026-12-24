-- 难度档位测试（headless）：星级 -> 目标数、auto / 固定目标数、:Prey difficulty。
-- Run: nvim --headless -u NONE -l tests/difficulty.lua

local repo_root = vim.fn.getcwd()
vim.opt.rtp:prepend(repo_root)
vim.cmd.runtime("plugin/prey.lua")

local failures = {}
local passed = 0
local function ok(cond, name)
  if cond then
    passed = passed + 1
    print("[PASS] " .. name)
  else
    table.insert(failures, name)
    print("[FAIL] " .. name)
  end
end
local function eq(got, want, name)
  ok(got == want, ("%s (got %s, want %s)"):format(name, vim.inspect(got), vim.inspect(want)))
end
local function finalize()
  if #failures == 0 then
    print(("difficulty: ALL %d PASSED"):format(passed))
    vim.cmd("qa!")
  else
    print(("difficulty: %d passed, %d FAILED:"):format(passed, #failures))
    for _, f in ipairs(failures) do
      print("  - " .. f)
    end
    vim.cmd("cq 1")
  end
end

local difficulty = require("word-prey.difficulty")
local config = require("word-prey.config")
local scan = require("word-prey.scan")
local prey = require("word-prey")
local state = require("word-prey.state")

-- 1) 星级 -> 目标数
for stars = 1, 5 do
  local p = difficulty.for_stars(stars)
  eq(p.stars, stars, "for_stars(" .. stars .. ").stars")
  ok(type(p.targets) == "number" and p.targets > 0, "preset " .. stars .. " has a target count")
end
eq(difficulty.for_stars(0).stars, 1, "stars below 1 clamp to 1")
eq(difficulty.for_stars(9).stars, 5, "stars above 5 clamp to 5")
ok(difficulty.for_stars(1).targets < difficulty.for_stars(5).targets, "higher difficulty means more targets")

-- 2) targets = "auto"：目标数跟随 scan 星级
local path = vim.fn.tempname() .. "-difficulty.md"
local lines = {}
for i = 1, 40 do
  lines[i] = ("line %d has some words and a bit of punctuation, here"):format(i)
end
vim.fn.writefile(lines, path)
vim.cmd("edit! " .. vim.fn.fnameescape(path))
local buf = vim.api.nvim_get_current_buf()

prey.setup({ countdown = 0, targets = "auto", difficulty = "off" })
prey.start({ seed = "auto" })
local s_auto = state.get(buf)
local rated = scan.rate(vim.api.nvim_buf_get_lines(buf, 0, -1, false), {
  tabstop = vim.bo[buf].tabstop,
  vartabstop = vim.bo[buf].vartabstop,
})
eq(s_auto and s_auto.stars, rated.stars, "auto difficulty records the scan stars")
eq(s_auto and s_auto.total_targets, difficulty.for_stars(rated.stars).targets,
  "auto difficulty maps stars to the target count")
prey.stop({ bufnr = buf })

-- 3) targets = 固定数字
prey.setup({ countdown = 0, targets = 7 })
prey.start({ seed = "fixed" })
eq(state.get(buf) and state.get(buf).total_targets, 7, "a numeric targets value is used as-is")
prey.stop({ bufnr = buf })

-- 4) difficulty = code / en 会修正星级
prey.setup({ countdown = 0, targets = "auto", difficulty = "code" })
prey.start({ seed = "code" })
local s_code = state.get(buf)
local code_rated = scan.rate(vim.api.nvim_buf_get_lines(buf, 0, -1, false), {
  tabstop = vim.bo[buf].tabstop,
  vartabstop = vim.bo[buf].vartabstop,
  profile = "code",
})
eq(s_code and s_code.stars, code_rated.stars, "difficulty=code uses the code profile rating")
prey.stop({ bufnr = buf })

-- 5) :Prey difficulty 切换配置
vim.cmd("Prey difficulty en")
eq(config.options.difficulty, "en", ":Prey difficulty en")
vim.cmd("Prey difficulty off")
eq(config.options.difficulty, "off", ":Prey difficulty off")
local notices = {}
local real_notify = vim.notify
vim.notify = function(msg)
  notices[#notices + 1] = tostring(msg)
end
eq(prey.difficulty("nope"), false, "invalid difficulty is refused")
ok(#notices == 1 and notices[1]:find("difficulty", 1, true) ~= nil, "invalid difficulty is reported")
vim.notify = real_notify

prey.setup({})
vim.fn.delete(path)
finalize()
