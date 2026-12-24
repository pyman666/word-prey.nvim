-- 视口边缘箭头测试（headless）。
-- Run: nvim --headless -u NONE -l tests/hint.lua

local repo_root = vim.fn.getcwd()
vim.opt.rtp:prepend(repo_root)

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
    print(("hint: ALL %d PASSED"):format(passed))
    vim.cmd("qa!")
  else
    print(("hint: %d passed, %d FAILED:"):format(passed, #failures))
    for _, f in ipairs(failures) do
      print("  - " .. f)
    end
    vim.cmd("cq 1")
  end
end

local prey = require("word-prey")
local state = require("word-prey.state")
local hint = require("word-prey.hint")
local NS = vim.api.nvim_create_namespace("word-prey-hint")

local path = vim.fn.tempname() .. "-hint.md"
local lines = {}
for i = 1, 100 do
  lines[i] = ("line %d has some words here"):format(i)
end
vim.fn.writefile(lines, path)
vim.cmd("edit! " .. vim.fn.fnameescape(path))
local buf = vim.api.nvim_get_current_buf()
local win = vim.api.nvim_get_current_win()

prey.setup({ countdown = 0, visibility = "always" })
prey.start({ seed = "hint" })
local session = state.get(buf)

local function marks()
  return vim.api.nvim_buf_get_extmarks(buf, NS, 0, -1, { details = true })
end

-- 猎物在下方：在光标行（避让首末行）画向下箭头与进度
vim.api.nvim_win_set_cursor(win, { 3, 0 })
vim.wait(20)
local bottom = vim.fn.line("w$", win)
session.target = { row = bottom + 10, dcol = 1 }
hint.update(session, win)
local m = marks()
eq(#m, 1, "offscreen target below draws one hint")
eq(m[1] and m[1][2] + 1, 3, "bottom hint sits on the cursor row")
ok(m[1] and m[1][4].virt_text and m[1][4].virt_text[1][1]:find("▼", 1, true) ~= nil, "bottom hint uses ▼")

-- 猎物在上方：在光标行画向上箭头与进度
vim.api.nvim_win_set_cursor(win, { 100, 0 })
vim.api.nvim_win_set_cursor(win, { 95, 0 })
vim.wait(20)
local top = vim.fn.line("w0", win)
session.target = { row = math.max(1, top - 5), dcol = 1 }
hint.update(session, win)
m = marks()
eq(#m, 1, "offscreen target above draws one hint")
eq(m[1] and m[1][2] + 1, 95, "top hint sits on the cursor row")
ok(m[1] and m[1][4].virt_text[1][1]:find("▲", 1, true) ~= nil, "top hint uses ▲")

-- 猎物回到视口内：箭头消失
vim.api.nvim_win_set_cursor(win, { 1, 0 })
vim.wait(20)
session.target = { row = 5, dcol = 1 }
hint.update(session, win)
eq(#marks(), 0, "visible target clears the hint")

-- 配置关闭后，tick/paint 不再画箭头
prey.stop({ bufnr = buf })
prey.setup({
  countdown = 0,



  visibility = "always",
  edge_arrows = false,
})
prey.start({ seed = "hint-off" })
local s = state.get(buf)
s.target = { row = 100, dcol = 1 }
vim.api.nvim_win_set_cursor(win, { 1, 0 })
prey._tick(buf, s.token)
eq(#marks(), 0, "edge_arrows = false draws no hint")
prey.stop({ bufnr = buf })

-- 高亮组存在
local hl = vim.api.nvim_get_hl(0, { name = "WordPreyHint" })
eq(hl.link, "IncSearch", "WordPreyHint links to IncSearch")

vim.fn.delete(path)
prey.setup({})
finalize()
