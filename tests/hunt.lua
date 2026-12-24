-- 赛制测试（headless）：目标序列 / 命中推进 / 奖励与炸弹 / 跑完整局结算。
-- Run: nvim --headless -u NONE -l tests/hunt.lua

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
    print(("hunt: ALL %d PASSED"):format(passed))
    vim.cmd("qa!")
  else
    print(("hunt: %d passed, %d FAILED:"):format(passed, #failures))
    for _, f in ipairs(failures) do
      print("  - " .. f)
    end
    vim.cmd("cq 1")
  end
end

local grid = require("word-prey.grid")
local targets = require("word-prey.targets")
local rng = require("word-prey.rng")
local radar = require("word-prey.radar")
local prey = require("word-prey")
local state = require("word-prey.state")
local config = require("word-prey.config")

local NS_TARGET = vim.api.nvim_create_namespace("word-prey-target")

-- 1) 目标序列 ---------------------------------------------------------------
local scratch = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(scratch, 0, -1, false, {
  "alpha beta gamma delta",
  "epsilon zeta eta",
  "",
  "theta iota kappa lambda mu",
  "nu xi omicron",
})
local g = grid.new(scratch, { tabstop = 8 })

local opts = { count = 6, reward_ratio = 0, bomb_ratio = 0 }
local t1 = targets.build(g, rng.new(1234), opts)
local t2 = targets.build(g, rng.new(1234), opts)
eq(#t1, 6, "targets.build returns the requested count")
eq(vim.inspect(t1), vim.inspect(t2), "same seed -> identical target sequence")
eq(t1[1].kind, "goal", "the first target is always a goal")

local unique, targetable = {}, true
for _, t in ipairs(t1) do
  unique[t.row .. ":" .. t.dcol] = true
  if not g:targetable(t.row, t.dcol) then
    targetable = false
  end
end
ok(targetable, "every target sits on a real non-blank character")
eq(vim.tbl_count(unique), #t1, "targets never repeat a cell")

-- 开局第一个目标限定在视口内
local t3 = targets.build(g, rng.new(77), { count = 3, first_rows = { lo = 4, hi = 5 } })
ok(t3[1].row >= 4 and t3[1].row <= 5, "first_rows keeps the opening target on screen")

-- spawn_range：后续目标都落在上一个的 ±N 行内
local t5 = targets.build(g, rng.new(55), { count = 5, spawn_range = 1 })
local near = true
for i = 2, #t5 do
  if math.abs(t5[i].row - t5[i - 1].row) > 1 then
    near = false
  end
end
ok(near, "spawn_range keeps each target within N lines of the previous one")

-- 类型比例：除第一个之外全部是奖励
local t4 = targets.build(g, rng.new(99), { count = 12, reward_ratio = 1, bomb_ratio = 0 })
local rewards = 0
for i = 2, #t4 do
  if t4[i].kind == "reward" then
    rewards = rewards + 1
  end
end
eq(rewards, #t4 - 1, "reward_ratio = 1 makes every target after the first a reward")

-- 短局纯随机可能一个特殊目标都没有：每局至少各保证一个
local t6 = targets.build(g, rng.new(321), { count = 5, reward_ratio = 0.15, bomb_ratio = 0.15 })
local has_reward, has_bomb = false, false
for i = 2, #t6 do
  if t6[i].kind == "reward" then
    has_reward = true
  elseif t6[i].kind == "bomb" then
    has_bomb = true
  end
end
ok(has_reward and has_bomb, "a run always contains at least one reward and one bomb")

local t7 = targets.build(g, rng.new(321), { count = 5, reward_ratio = 0, bomb_ratio = 0 })
local special = 0
for _, t in ipairs(t7) do
  if t.kind ~= "goal" then
    special = special + 1
  end
end
eq(special, 0, "ratios of 0 leave every target a plain goal")

-- 小文档：目标数不能超过可踩格数
local tiny = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(tiny, 0, -1, false, { "ab" })
local gt = grid.new(tiny, { tabstop = 8 })
local tt = targets.build(gt, rng.new(1), { count = 10 })
eq(#tt, 2, "a tiny document yields only as many targets as it has cells")

local empty = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(empty, 0, -1, false, { "   ", "\t" })
local ge = grid.new(empty, { tabstop = 8 })
local te, te_err = targets.build(ge, rng.new(1), { count = 5 })
eq(#te, 0, "a blank document yields no targets")
ok(te_err ~= nil and te_err:find("no targetable", 1, true) ~= nil, "an empty map reports a reason")

-- 2) 罗盘 -------------------------------------------------------------------
eq(radar.compass({ row = 10, dcol = 5 }, { row = 3, dcol = 9 }), "↑7L →", "compass: up and right")
eq(radar.compass({ row = 10, dcol = 5 }, { row = 12, dcol = 5 }), "↓2L", "compass: down only")
eq(radar.compass({ row = 10, dcol = 5 }, { row = 10, dcol = 5 }), "◎", "compass: same cell")

-- 3) 集成：开局 + 逐个清掉 ---------------------------------------------------
local path = vim.fn.tempname() .. ".md"
vim.fn.writefile({
  "the quick brown fox",
  "jumps over the lazy dog",
  "pack my box with five dozen jugs",
  "the five boxing wizards jump quickly",
  "sphinx of black quartz judge my vow",
}, path)
vim.cmd.edit(vim.fn.fnameescape(path))

prey.setup({ countdown = 0, targets = 5, reward_ratio = 0, bomb_ratio = 0 })
local bufnr = prey.start({ seed = "cafebabe" })
ok(bufnr ~= nil, "start() returns a bufnr")
local s = state.get(bufnr)
eq(s and s.phase, "running", "countdown=0 -> the run starts immediately")
eq(s and s.total_targets, 5, "the run has the configured number of targets")

local win = vim.api.nvim_get_current_win()
ok(
  s.target.row >= vim.fn.line("w0", win) and s.target.row <= vim.fn.line("w$", win),
  "the opening target is inside the visible window"
)
eq(#vim.api.nvim_buf_get_extmarks(bufnr, NS_TARGET, 0, -1, {}), 1, "exactly one target extmark at the start")
-- 新目标先闪一下；闪烁结束后落回目标本身的颜色
s.flash_until = 0
prey._tick(bufnr, s.token)
local start_mark = vim.api.nvim_buf_get_extmarks(bufnr, NS_TARGET, 0, -1, { details = true })[1]
eq(start_mark[4].hl_group, "WordPreyTarget", "a goal target settles on WordPreyTarget")

-- 命中判定是全局注册一次的（里面查 session），不是每个 buffer 各注册一个
eq(#vim.api.nvim_get_autocmds({ group = "word-prey", event = "CursorMoved" }), 1,
  "exactly one CursorMoved callback is registered")

-- 按键计数：口径是 keystroke（zz 算 2 键）
local keys_before = state.get(bufnr).keys
vim.api.nvim_feedkeys("zz", "x", false)
vim.wait(50)
eq(state.get(bufnr).keys - keys_before, 2, "on_key counts keystrokes")

-- 光标落在别处：不该清掉目标
local other_row = s.target.row == 1 and 2 or 1
vim.api.nvim_win_set_cursor(0, { other_row, 0 })
prey._check(bufnr)
eq(state.get(bufnr).index, 1, "checking away from the target keeps it")
eq(#vim.api.nvim_buf_get_extmarks(bufnr, NS_TARGET, 0, -1, {}), 1, "the target is still drawn")

-- 逐个清掉。headless 下 nvim_win_set_cursor 不会触发 CursorMoved（没有 UI 光标），
-- 所以这里直接调 autocmd 的处理函数；autocmd 本身在上面已断言注册过。
for i = 1, #s.targets do
  local t = s.targets[i]
  local cell = s.grid:cell(t.row, t.dcol)
  vim.api.nvim_win_set_cursor(0, { t.row, cell.bcol - 1 })
  prey._check(bufnr)
end
local after = state.get(bufnr)
eq(after and after.phase, "ended", "clearing every target ends the run")
eq(after and after.cleared, 5, "all five targets are recorded as cleared")
ok(after and after.grid == nil and after.targets == nil, "ending a run frees the document snapshot")
ok(after and type(after.total_ms) == "number" and after.total_ms >= 0, "the ended run keeps its total time")
eq(#vim.api.nvim_buf_get_extmarks(bufnr, NS_TARGET, 0, -1, {}), 0, "no target mark is left after the run")

-- 重开一局（上一局是 ended 状态）不能让 CursorMoved 回调叠加
local again = prey.start({ seed = "cafebabe" })
eq(again, bufnr, "start() can restart an ended run in the same buffer")
eq(#vim.api.nvim_get_autocmds({ group = "word-prey", event = "CursorMoved" }), 1,
  "restarting does not duplicate the CursorMoved callback")
prey.stop()

-- 4) 奖励与炸弹 -------------------------------------------------------------
prey.setup({ countdown = 0, targets = 8, reward_ratio = 0.5, bomb_ratio = 0.5 })
prey.start({ seed = "bombs" })
local s2 = state.get(bufnr)
local rewards_n, bombs_n = 0, 0
for i = 1, #s2.targets do
  local t = s2.targets[i]
  if t.kind == "reward" then
    rewards_n = rewards_n + 1
  elseif t.kind == "bomb" then
    bombs_n = bombs_n + 1
  end
  local cell = s2.grid:cell(t.row, t.dcol)
  vim.api.nvim_win_set_cursor(0, { t.row, cell.bcol - 1 })
  prey._check(bufnr)
end
local s3 = state.get(bufnr)
eq(s3 and s3.phase, "ended", "a mixed run ends after the last target")
eq(s3 and s3.bonus_ms, rewards_n * config.options.reward_ms, "rewards subtract time")
eq(s3 and s3.penalty_ms, bombs_n * config.options.bomb_ms, "bombs add time")
eq(s3 and s3.reward_hits, rewards_n, "reward hits are counted")
eq(s3 and s3.bomb_hits, bombs_n, "bomb hits are counted")
ok(rewards_n + bombs_n > 0, "the mixed run actually contained special targets")
prey.stop()

vim.fn.delete(path)
finalize()
