-- :Prey menu 预设测试（headless）。
-- Run: nvim --headless -u NONE -l tests/menu.lua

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
    print(("menu: ALL %d PASSED"):format(passed))
    vim.cmd("qa!")
  else
    print(("menu: %d passed, %d FAILED:"):format(passed, #failures))
    for _, f in ipairs(failures) do
      print("  - " .. f)
    end
    vim.cmd("cq 1")
  end
end

local menu = require("word-prey.menu")
local config = require("word-prey.config")
local prey = require("word-prey")
local state = require("word-prey.state")

-- 1) 预设
eq(#menu.presets, 3, "three presets")
eq(menu.presets[1].targets, 20, "Easy targets")
eq(menu.presets[2].targets, 40, "Normal targets")
eq(menu.presets[3].targets, 60, "Intense targets")
ok(menu.describe(menu.presets[2]):find("40 targets", 1, true) ~= nil, "describe includes the target count")

local path = vim.fn.tempname() .. "-menu.md"
local lines = {}
for i = 1, 80 do
  lines[i] = ("line %d has some words and punctuation, here"):format(i)
end
vim.fn.writefile(lines, path)
vim.cmd("edit! " .. vim.fn.fnameescape(path))
local buf = vim.api.nvim_get_current_buf()

prey.setup({ countdown = 0 })

-- 2) menu 选 Normal：只影响本局，不写回 config
local real_select = vim.ui.select
local calls = 0
vim.ui.select = function(items, opts, cb)
  calls = calls + 1
  ok(type(items) == "table" and #items == 3, "select receives three presets")
  ok(type(opts.format_item) == "function", "select has a formatter")
  cb(items[2])
end
prey.menu()
vim.ui.select = real_select
eq(calls, 1, "menu opens the selector once")
local s = state.get(buf)
eq(s and s.total_targets, 40, "Normal preset sets 40 targets")
eq(s and s.o.reward_ratio, 0, "preset reward ratio applies to this run")
eq(s and s.o.bomb_ratio, 0, "preset bomb ratio applies to this run")
eq(config.options.targets, "auto", "preset does not change persistent targets")
prey.stop({ bufnr = buf })

-- 3) 取消不启动
calls = 0
vim.ui.select = function(_, _, cb)
  calls = calls + 1
  cb(nil)
end
prey.menu()
vim.ui.select = real_select
eq(calls, 1, "cancelled menu still opened once")
eq(state.get(buf), nil, "cancelled menu starts nothing")

-- 4) :Prey menu 走同一入口
calls = 0
vim.ui.select = function(items, _, cb)
  calls = calls + 1
  cb(items[3])
end
vim.cmd("Prey menu")
vim.ui.select = real_select
eq(calls, 1, ":Prey menu opens the selector")
eq(state.get(buf) and state.get(buf).total_targets, 60, ":Prey menu starts the selected preset")
eq(state.get(buf) and state.get(buf).o.visibility, "near", "Intense preset applies visibility")
prey.stop({ bufnr = buf })

-- 5) 裸 :Prey 不弹菜单
calls = 0
vim.ui.select = function(_, _, cb)
  calls = calls + 1
  cb(nil)
end
vim.cmd("Prey")
vim.ui.select = real_select
eq(calls, 0, "bare :Prey does not open the menu")
ok(state.get(buf) ~= nil, "bare :Prey still starts a run")
prey.stop({ bufnr = buf })

prey.setup({})
vim.fn.delete(path)
finalize()
