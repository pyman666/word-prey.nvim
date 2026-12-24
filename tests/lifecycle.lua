-- 生命周期与选项测试（headless）：后台 buffer 暂停/恢复、statusline 窗口上下文、ended 局保留、
-- hide 全清、长行拒绝、vartabstop、显示选项变更、配置校验、组合字符。
-- Run: nvim --headless -u NONE -l tests/lifecycle.lua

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
    print(("lifecycle: ALL %d PASSED"):format(passed))
    vim.cmd("qa!")
  else
    print(("lifecycle: %d passed, %d FAILED:"):format(passed, #failures))
    for _, f in ipairs(failures) do
      print("  - " .. f)
    end
    vim.cmd("cq 1")
  end
end

local grid = require("word-prey.grid")
local prey = require("word-prey")
local state = require("word-prey.state")
local NS_TARGET = vim.api.nvim_create_namespace("word-prey-target")

local paths = {}
local function write_file(lines, name)
  local p = vim.fn.tempname() .. "-" .. name .. ".md"
  vim.fn.writefile(lines, p)
  paths[#paths + 1] = p
  return p
end
local function open(path)
  vim.cmd("edit! " .. vim.fn.fnameescape(path))
  return vim.api.nvim_get_current_buf()
end
local function target_marks(buf)
  return vim.api.nvim_buf_get_extmarks(buf, NS_TARGET, 0, -1, {})
end
local function stop_all()
  for bufnr in pairs(state.sessions) do
    prey.stop({ bufnr = bufnr })
  end
end
local function cleanup()
  stop_all()
  vim.g.statusline_winid = nil
  vim.cmd("silent! only")
  prey.setup({})
end

local body = {}
for i = 1, 20 do
  body[i] = ("line %d has some words here"):format(i)
end
local path_a = write_file(body, "a")
local path_b = write_file(body, "b")

-- 1) vartabstop：tab 按增量累加的停靠列展开 ---------------------------------
local cells, width = grid.line_cells("\t\t", 8, "4,8")
eq(width, 12, "vartabstop: two tabs at 4,8 span 12 columns")
eq(cells[1].w, 4, "vartabstop: first tab is 4 columns")
eq(cells[5].w, 8, "vartabstop: second tab is 8 columns")
eq(cells[5].ch, "\t", "vartabstop: second tab starts at column 5")
local cells2, width2 = grid.line_cells("abcd\t", 8, "4,8")
eq(width2, 12, "vartabstop: tab after 4 columns jumps to 12")
eq(cells2[5].w, 8, "vartabstop: tab width after 4 columns is 8")

-- 2) 组合字符：bend 包含组合字节，ch 仍是基字符 ----------------------------
local comb = vim.fn.nr2char(0x301)
local cc, cw = grid.line_cells("e" .. comb .. "x", 8)
eq(cw, 2, "combining: display width is 2")
eq(cc[1].bcol, 1, "combining: base char starts at byte 1")
eq(cc[1].bend, 3, "combining: bend covers the combining bytes")
eq(#cc[1].ch, 1, "combining: ch stays the base character")
eq(cc[2].bcol, 4, "combining: next char starts after the combining bytes")
local wc, ww = grid.line_cells("中" .. comb .. "x", 8)
eq(ww, 3, "combining after a wide char: display width is 3")
eq(wc[1].bend, 5, "combining after a wide char extends the base cell, not its cont cell")
eq(wc[3].bcol, 6, "combining after a wide char: next char starts after its bytes")

-- 3) 超长单行拒绝开局 -------------------------------------------------------
prey.setup({ max_line_width = 100 })
local long_buf = open(write_file({ string.rep("a", 200) }, "long"))
local long_ok, long_err = prey.start({ seed = "long" })
ok(long_ok == nil, "start() refuses a line wider than max_line_width")
ok(long_err and long_err:find("too wide", 1, true) ~= nil, "long line error mentions 'too wide'")
eq(state.get(long_buf), nil, "no session is left after a long-line refusal")
local tab_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(tab_buf, 0, -1, false, { "\t\t\t" })
local tab_grid, tab_err = grid.new(tab_buf, { tabstop = 8, max_line_width = 10 })
ok(tab_grid == nil and tab_err and tab_err:find("too wide", 1, true) ~= nil,
  "tabs that expand past max_line_width are refused too")
vim.api.nvim_buf_delete(tab_buf, { force = true })

-- 4) 配置类型错误在 start 前被拦住 -----------------------------------------
prey.setup({ targets = "many" })
local cfg_ok, cfg_err = prey.start({ seed = "cfg" })
ok(cfg_ok == nil, "start() refuses a bad targets value")
ok(cfg_err and cfg_err:find("targets", 1, true) ~= nil, "config error names targets")
prey.setup({})

-- 5) 后台 buffer：切走自动暂停，切回自动恢复，暂停期间不计时 ----------------
prey.setup({ countdown = 0, visibility = "always" })
local buf_a = open(path_a)
ok(prey.start({ seed = "bg" }) == buf_a, "background test starts on A")
local s = state.get(buf_a)
local target_before = { row = s.target.row, dcol = s.target.dcol }
open(path_b)
vim.wait(300, function()
  local cur = state.get(buf_a)
  return cur ~= nil and cur.phase == "paused"
end, 20)
local paused = state.get(buf_a)
eq(paused and paused.phase, "paused", "leaving the buffer auto-pauses the run")
local elapsed_paused = paused.elapsed_ms
-- 把 B 的光标放到 A 目标同一行：后台局不能因此判命中
local target_paused = { row = paused.target.row, dcol = paused.target.dcol }
vim.api.nvim_win_set_cursor(0, { target_paused.row, 0 })
vim.wait(300)
local still = state.get(buf_a)
eq(still and still.phase, "paused", "background run stays paused")
eq(still and still.index, 1, "another buffer's cursor cannot clear a background target")
eq(still and still.elapsed_ms, elapsed_paused, "a paused run does not accumulate time")
ok(target_before.row ~= nil, "initial target position was captured")
vim.api.nvim_set_current_buf(buf_a)
vim.wait(300, function()
  local cur = state.get(buf_a)
  return cur ~= nil and cur.phase == "running"
end, 20)
local resumed = state.get(buf_a)
eq(resumed and resumed.phase, "running", "returning to the buffer auto-resumes")
ok(resumed and resumed.resumed_at ~= nil, "the clock restarts after a resume")
prey.stop({ bufnr = buf_a })

-- 6) 手动 pause 不会被切 buffer 自动恢复 -----------------------------------
prey.setup({ countdown = 0 })
local buf_m = open(path_a)
prey.start({ seed = "manual-pause" })
ok(prey.pause(), "manual pause works")
open(path_b)
vim.api.nvim_set_current_buf(buf_m)
vim.wait(200)
eq(state.get(buf_m) and state.get(buf_m).phase, "paused", "manual pause survives focus changes")
ok(prey.resume(), "manual resume works")
prey.stop({ bufnr = buf_m })

-- 7) statusline 用 statusline_winid 的窗口/光标 ----------------------------
prey.setup({ countdown = 0, visibility = "always" })
local buf_s = open(path_a)
prey.start({ seed = "statusline" })
local win_a = vim.api.nvim_get_current_win()
vim.cmd("vsplit " .. vim.fn.fnameescape(path_b))
local win_b = vim.api.nvim_get_current_win()
local ss = state.get(buf_s)
-- A 已被 BufLeave 暂停；为了只测 statusline，手动回到 running
ss.phase = "running"
local cell = ss.grid:cell(ss.target.row, ss.target.dcol)
vim.api.nvim_win_set_cursor(win_a, { ss.target.row, cell.bcol - 1 })
vim.g.statusline_winid = win_a
local sl_a = prey.statusline()
ok(sl_a:find("◎", 1, true) ~= nil, "statusline uses the drawn window's cursor (same cell -> ◎)")
vim.api.nvim_win_set_cursor(win_b, { 1, 0 })
local sl_b = prey.statusline()
ok(sl_b:find("◎", 1, true) ~= nil, "other window's cursor does not leak into statusline")
vim.g.statusline_winid = nil
prey.stop({ bufnr = buf_s })
vim.cmd("silent! only")

-- 8) ended 局在文档变化后仍保留成绩 ---------------------------------------
prey.setup({ countdown = 0 })
local buf_e = open(path_a)
prey.start({ seed = "ended" })
local se = state.get(buf_e)
for i = 1, #se.targets do
  local t = se.targets[i]
  local cell = se.grid:cell(t.row, t.dcol)
  vim.api.nvim_win_set_cursor(0, { t.row, cell.bcol - 1 })
  prey._check(buf_e)
end
eq(state.get(buf_e) and state.get(buf_e).phase, "ended", "clearing every target ends the run")
local echoed = {}
local real_echo = vim.api.nvim_echo
vim.api.nvim_echo = function(chunks, history, opts)
  for _, c in ipairs(chunks) do
    echoed[#echoed + 1] = c[1]
  end
  return real_echo(chunks, history, opts)
end
vim.api.nvim_buf_set_lines(buf_e, 0, 1, false, { "changed after the run" })
vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf_e })
vim.api.nvim_exec_autocmds("BufReadPost", { buffer = buf_e })
vim.api.nvim_echo = real_echo
ok(state.get(buf_e) ~= nil, "editing after an ended run keeps the session")
eq(state.get(buf_e) and state.get(buf_e).phase, "ended", "ended session stays ended")
ok(not table.concat(echoed, "\n"):find("document changed", 1, true), "ended run does not print a false change warning")
eq(#target_marks(buf_e), 0, "ended run has no marks left")
prey.stop({ bufnr = buf_e })

-- 9) hide 无 bufnr 时清掉所有活动局 ---------------------------------------
prey.setup({ countdown = 0 })
local buf_h1 = open(path_a)
prey.start({ seed = "hide-a" })
local buf_h2 = open(path_b)
prey.start({ seed = "hide-b" })
ok(state.get(buf_h1) ~= nil and state.get(buf_h2) ~= nil, "two runs are active")
prey.hide()
eq(state.get(buf_h1), nil, "hide() clears run A")
eq(state.get(buf_h2), nil, "hide() clears run B")
eq(#target_marks(buf_h1), 0, "hide() leaves no marks in A")
eq(#target_marks(buf_h2), 0, "hide() leaves no marks in B")

-- 10) 显示宽度选项变化会停局 ----------------------------------------------
prey.setup({ countdown = 0 })
local buf_o = open(path_a)
prey.start({ seed = "optset" })
vim.cmd("setlocal tabstop=4")
eq(state.get(buf_o), nil, "changing 'tabstop' stops the run")
buf_o = open(path_a)
prey.start({ seed = "optset2" })
vim.o.ambiwidth = "double"
eq(state.get(buf_o), nil, "changing 'ambiwidth' stops the run")
vim.o.ambiwidth = "single"

-- 11) start({bufnr}) 不在当前 buffer：自动暂停，且不记当前 buffer 的按键 ---
prey.setup({ countdown = 0 })
local buf_f = open(path_a)
prey.start({ seed = "focus-a" })
local buf_g = open(path_b)
prey.stop({ bufnr = buf_f })
ok(prey.start({ bufnr = buf_f, seed = "focus-b" }) ~= nil, "start({bufnr}) on a hidden buffer works")
local sf = state.get(buf_f)
eq(sf and sf.phase, "paused", "a run started on a hidden buffer is auto-paused")
local keys_before = sf.keys
vim.api.nvim_feedkeys("zz", "x", false)
vim.wait(50)
eq(state.get(buf_f) and state.get(buf_f).keys, keys_before, "keys in the current buffer are not counted for a background run")
vim.api.nvim_set_current_buf(buf_f)
vim.wait(200, function()
  local cur = state.get(buf_f)
  return cur ~= nil and cur.phase == "running"
end, 20)
eq(state.get(buf_f) and state.get(buf_f).phase, "running", "focusing the hidden buffer resumes it")
prey.stop({ bufnr = buf_f })

-- 12) vartabstop 在真实 buffer 上开局 --------------------------------------
prey.setup({ countdown = 0 })
local buf_v = open(write_file({ "\tab" }, "vts"))
vim.bo[buf_v].tabstop = 8
vim.bo[buf_v].vartabstop = "4,8"
ok(prey.start({ seed = "vts" }) ~= nil, "start() accepts a vartabstop buffer")
eq(state.get(buf_v).grid:row(1).width, 6, "vartabstop tab + 'ab' spans 6 columns")
prey.stop({ bufnr = buf_v })
vim.bo[buf_v].vartabstop = ""

cleanup()
for _, p in ipairs(paths) do
  vim.fn.delete(p)
end
finalize()
