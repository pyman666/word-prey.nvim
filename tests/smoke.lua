-- 基础测试（headless）：网格 / 生命周期 / 不写文档。
-- 覆盖：
--   1. 显示格网格：ASCII / tab / CJK 的 dcol 与字节列映射
--   2. :Prey start 在真文件上画出一个目标（extmark），且落在非空白格
--   3. 目标静止：timer 不会让它移动
--   4. pause / resume 状态正确
--   5. hide 之后 extmark 清空、文档字节不变
--   6. 已修改 Buffer / 非文件 Buffer 拒绝开局
-- Run: nvim --headless -u NONE -l tests/smoke.lua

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
  ok(
    got == want,
    ("%s (got %s, want %s)"):format(name, vim.inspect(got), vim.inspect(want))
  )
end

local function finalize()
  if #failures == 0 then
    print(("smoke: ALL %d PASSED"):format(passed))
    vim.cmd("qa!")
  else
    print(("smoke: %d passed, %d FAILED:"):format(passed, #failures))
    for _, f in ipairs(failures) do
      print("  - " .. f)
    end
    vim.cmd("cq 1")
  end
end

-- 1) 显示格网格 -------------------------------------------------------------
local grid = require("word-prey.grid")

local cells, width = grid.line_cells("ab\tcd", 4)
eq(width, 6, "ascii + tab: display width is 6")
eq(cells[3].ch, "\t", "tab occupies its own cell")
eq(cells[3].w, 2, "tab expands to 2 cells at tabstop=4")
eq(cells[5].ch, "c", "cell after tab is 'c'")

local cjk, cjk_width = grid.line_cells("中文ab", 8)
eq(cjk_width, 6, "cjk: display width is 6 (2+2+1+1)")
eq(cjk[1].ch, "中", "cjk: first cell holds 中")
ok(cjk[2].cont, "cjk: second cell of a wide char is a placeholder")
eq(cjk[3].ch, "文", "cjk: third cell holds 文")
eq(cjk[5].ch, "a", "cjk: fifth cell holds 'a'")
eq(cjk[5].bcol, 7, "cjk: 'a' starts at byte 7")

-- 2) 真文件上开局 -----------------------------------------------------------
local path = vim.fn.tempname() .. ".md"
local file_lines = {
  "hello world",
  "第二行 中文 abc",
  "\tindented line",
  "",
  "last line here",
}
vim.fn.writefile(file_lines, path)
vim.cmd.edit(vim.fn.fnameescape(path))

local prey = require("word-prey")
local state = require("word-prey.state")
local ns = vim.api.nvim_create_namespace("word-prey-target")

prey.setup({ countdown = 0 })
local bufnr = vim.api.nvim_get_current_buf()
local lines_before = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
local disk_before = vim.fn.readfile(path)

local started, err = prey.start()
ok(started ~= nil, "start() returns a bufnr" .. (err and (" (" .. tostring(err) .. ")") or ""))
eq(started, bufnr, "start() plays the current buffer")

local session = state.get(bufnr)
ok(session ~= nil, "session registered for bufnr")
eq(session and session.phase, "running", "phase is running after start")
ok(session and session.timer ~= nil, "timer created")

local marks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
eq(#marks, 1, "exactly one extmark for the target")

local cell = session and session.grid:cell(session.target.row, session.target.dcol)
ok(cell ~= nil, "session target resolves to a real cell")
ok(cell ~= nil and cell.ch:match("%S") ~= nil, "target sits on a non-blank character")
eq(marks[1] and marks[1][2] + 1, session and session.target.row, "extmark row matches the target")
eq(marks[1] and marks[1][3] + 1, cell and cell.bcol, "extmark col matches the cell's byte column")
eq(marks[1] and marks[1][4] and marks[1][4].end_col, cell and cell.bend,
  "extmark end_col covers the whole character (bytes, not cells)")
local group = marks[1] and marks[1][4] and marks[1][4].hl_group
ok(group == "WordPreyTarget" or group == "WordPreyFlash",
  "the target is drawn with its kind colour (or the spawn flash)")

-- 网格坐标反查
eq(session and session.grid:dcol(session.target.row, cell and cell.bcol), session and session.target.dcol,
  "dcol(byte col) round-trips")

-- 3) 目标静止：等一会儿也不能动 --------------------------------------------
local start_cell = { row = session.target.row, dcol = session.target.dcol }
vim.wait(600)
local still = state.get(bufnr)
ok(still and still.target.row == start_cell.row and still.target.dcol == start_cell.dcol,
  "the target does not move on its own")

-- 4) pause / resume ---------------------------------------------------------
ok(prey.pause(), "pause() returns true while running")
eq(state.get(bufnr).phase, "paused", "phase is paused")
ok(prey.resume(), "resume() returns true while paused")
eq(state.get(bufnr).phase, "running", "phase is running again")

-- 陈旧 timer 回调必须被 token 挡住（bufnr 会被复用）
local stale_ok = pcall(prey._tick, bufnr, "stale-token")
ok(stale_ok, "tick with a stale token is ignored without error")
eq(state.get(bufnr) and state.get(bufnr).phase, "running", "a stale tick does not end the run")

-- 5) hide：清干净，且文档不变 ----------------------------------------------
ok(prey.hide(), "hide() returns true")
eq(#vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {}), 0, "no extmarks left after hide")
ok(state.get(bufnr) == nil, "session removed after hide")
ok(vim.deep_equal(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), lines_before), "buffer lines unchanged")
ok(vim.deep_equal(vim.fn.readfile(path), disk_before), "file on disk unchanged")

-- 再开一局应该能正常开始（hide 之后可重开）
local restarted = prey.start()
ok(restarted ~= nil, "start() works again after hide")
prey.stop()

-- 6) 拒绝场景 ---------------------------------------------------------------
vim.bo[bufnr].modified = true
local b_mod, err_mod = prey.start()
ok(b_mod == nil and err_mod ~= nil, "start() refuses a modified buffer (" .. tostring(err_mod) .. ")")
vim.bo[bufnr].modified = false

local scratch = vim.api.nvim_create_buf(true, true)
local b_scratch, err_scratch = prey.start({ bufnr = scratch })
ok(b_scratch == nil and err_scratch ~= nil, "start() refuses a scratch buffer (" .. tostring(err_scratch) .. ")")

-- 7) 命令 / health ---------------------------------------------------------
vim.cmd("runtime plugin/prey.lua")
eq(vim.fn.exists(":Prey"), 2, ":Prey command is defined")

local health_ok, health_err = pcall(function()
  require("word-prey.health").check()
end)
ok(health_ok, "health.check() does not error" .. (health_ok and "" or (": " .. tostring(health_err))))

-- 8) statusline 组件 --------------------------------------------------------
eq(prey.statusline(), "", "statusline is empty when not playing")

vim.fn.delete(path)
finalize()
