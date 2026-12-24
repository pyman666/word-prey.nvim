-- 健壮性测试（headless）：health、seed、文档变更、倒计时、pulse、
-- 空地图、<Plug> 失败提示、高亮重载、status 文案、宽字符坐标。
-- Run: nvim --headless -u NONE -l tests/robustness.lua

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
    print(("robustness: ALL %d PASSED"):format(passed))
    vim.cmd("qa!")
  else
    print(("robustness: %d passed, %d FAILED:"):format(passed, #failures))
    for _, f in ipairs(failures) do
      print("  - " .. f)
    end
    vim.cmd("cq 1")
  end
end

local grid = require("word-prey.grid")
local state = require("word-prey.state")
local health = require("word-prey.health")
local prey = require("word-prey")

local NS_TARGET = vim.api.nvim_create_namespace("word-prey-target")

local paths = {}
local function open(path)
  vim.cmd("edit! " .. vim.fn.fnameescape(path))
  return vim.api.nvim_get_current_buf()
end

local function new_file(lines)
  local path = vim.fn.tempname() .. ".md"
  vim.fn.writefile(lines, path)
  paths[#paths + 1] = path
  return open(path), path
end

local function target_marks(buf)
  return vim.api.nvim_buf_get_extmarks(buf, NS_TARGET, 0, -1, {})
end

local BODY = {
  "the quick brown fox jumps over the lazy dog",
  "pack my box with five dozen liquor jugs",
  "how vexingly quick daft zebras jump",
  "sphinx of black quartz judge my vow",
  "the five boxing wizards jump quickly",
}

-- 1) grid:dcol 二分：宽字符内部退回首格，越界返回 nil ----------------------
local cjk = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(cjk, 0, -1, false, {
  "中文测试文字在这里继续写",
  "另一行文字内容也不一样呢",
  "第三行同样有很多汉字啊",
  "第四行 中文 abc 混排",
  "第五行也是汉字与英文 mixed",
})
local gc = grid.new(cjk, { tabstop = 8 })
eq(gc:dcol(1, 1), 1, "dcol: first byte of a wide char -> its first cell")
eq(gc:dcol(1, 2), 1, "dcol: inside a wide char -> its first cell")
eq(gc:dcol(1, 999), nil, "dcol: past the end of the line -> nil")
eq(gc:dcol(4, 1), 1, "dcol: byte 1 -> cell 1")
eq(gc:dcol(4, 8), 5, "dcol: byte 8 (after 4 CJK cells) -> cell 5")

-- 2) health：倒计时阶段也不能崩（目标已经抽好，只是还没点亮） ---------------
local function capture_health()
  local real = vim.health
  local out = {}
  vim.health = {
    start = function(s) out[#out + 1] = "start:" .. tostring(s) end,
    ok = function(m) out[#out + 1] = "ok:" .. tostring(m) end,
    warn = function(m) out[#out + 1] = "warn:" .. tostring(m) end,
    error = function(m) out[#out + 1] = "error:" .. tostring(m) end,
    info = function(m) out[#out + 1] = "info:" .. tostring(m) end,
  }
  local okc, err = pcall(health.check)
  vim.health = real
  return okc, err, table.concat(out, "\n")
end

local buf = new_file(BODY)
prey.setup({ countdown = 1 })
local b = prey.start({ seed = "a1b2c3d4" })
local okc, err, text = capture_health()
ok(okc, "health.check() survives the countdown phase (" .. tostring(err) .. ")")
ok(text:find("countdown", 1, true) ~= nil and text:find(" at line ", 1, true) ~= nil,
  "health reports the pending target during countdown")
prey.stop({ bufnr = b })

-- 3) 倒计时结束后进入 running -----------------------------------------------
b = new_file(BODY)
prey.setup({ countdown = 1 })
b = prey.start({ seed = "countdown" })
eq(state.get(b).phase, "countdown", "countdown=1 starts in the countdown phase")
vim.wait(1100)
prey._tick(b, state.get(b).token)
eq(state.get(b) and state.get(b).phase, "running", "the countdown hands over to a running run")
prey.stop({ bufnr = b })

-- 4) seed：数字必须保留，且同 seed 同目标序列 ------------------------------
prey.setup({ countdown = 0, targets = 10 })
b = prey.start({ seed = 1234 })
eq(state.get(b).seed, "1234", "numeric seed is kept as a string")
local seq = vim.inspect(state.get(b).targets)
prey.stop({ bufnr = b })
b = prey.start({ seed = 1234 })
eq(vim.inspect(state.get(b).targets), seq, "numeric seed reproduces the same target sequence")
prey.stop({ bufnr = b })

-- 5) 无 seed：同一毫秒内连开两局也不能拿到同一个 seed --------------------
b = prey.start()
local seed1 = state.get(b).seed
prey.stop({ bufnr = b })
b = prey.start()
local seed2 = state.get(b).seed
ok(seed1 ~= seed2, "two unseeded runs get different seeds")
prey.stop({ bufnr = b })

-- 6) 文档被改：TextChanged 直接停局，不留脱节的高亮 ----------------------
prey.setup({ countdown = 0 })
b = prey.start({ seed = "deadbeef" })
local s = state.get(b)
local target_row = s.target.row
vim.api.nvim_buf_set_lines(b, target_row - 1, target_row, false, { "" })
vim.api.nvim_exec_autocmds("TextChanged", { buffer = b })
eq(state.get(b), nil, "TextChanged stops the run (grid would be stale)")
eq(#target_marks(b), 0, "stopping clears the target extmark")

-- 7) tick 容错：缓存行比 buffer 长时不能每帧抛错 --------------------------
b = new_file(BODY)
prey.setup({ countdown = 0 })
b = prey.start({ seed = "feedface" })
s = state.get(b)
local stale_row = s.target.row
vim.api.nvim_buf_set_lines(b, stale_row - 1, stale_row, false, { "" })
-- 故意不触发 TextChanged：模拟任何漏网路径
local ok_tick, tick_err = pcall(prey._tick, b, s.token)
ok(ok_tick, "tick never leaks an error to the event loop (" .. tostring(tick_err) .. ")")
eq(state.get(b), nil, "tick stops the run instead of erroring every 200ms")

-- 7b) 改动文档后，即使 TextChanged 没触发，光标也不能在旧坐标上判命中 ------
b = new_file(BODY)
prey.setup({ countdown = 0 })
b = prey.start({ seed = "0ddba110" })
s = state.get(b)
local stale_cell = s.grid:cell(s.target.row, s.target.dcol)
vim.api.nvim_buf_set_lines(b, s.target.row - 1, s.target.row, false, { "" })
vim.api.nvim_win_set_cursor(0, { 1, 0 })
prey._check(b)
eq(state.get(b), nil, "_check stops on a changed document (no TextChanged needed)")
ok(stale_cell ~= nil, "the stale coordinate was captured before the edit")

-- 8) pulse：真的会灭 ------------------------------------------------------
b = new_file(BODY)
prey.setup({
  countdown = 0,
  visibility = "pulse",
  pulse_on_ms = 100,
  pulse_off_ms = 100,
})
b = prey.start({ seed = "0123abcd" })
s = state.get(b)
local seen_on, seen_off = false, false
for _ = 1, 25 do
  prey._tick(b, s.token)
  if #target_marks(b) > 0 then
    seen_on = true
  else
    seen_off = true
  end
  vim.wait(30)
end
ok(seen_on and seen_off, "visibility = pulse turns the target off and on")
prey.stop({ bufnr = b })

-- 8b) 新目标先闪一下，闪烁结束后落回目标本身的颜色 --------------------------
b = new_file(BODY)
prey.setup({ countdown = 0, flash_ms = 5000, reward_ratio = 0, bomb_ratio = 0 })
b = prey.start({ seed = "flash" })
s = state.get(b)
local NS_MARK = vim.api.nvim_create_namespace("word-prey-mark")
ok((s.flash_until or 0) > vim.uv.now(), "a fresh target starts inside its flash window")
eq(#vim.api.nvim_buf_get_extmarks(b, NS_MARK, 0, -1, {}), 1, "the flash marker is drawn")
s.flash_until = 0
prey._tick(b, s.token)
local settled_mark = vim.api.nvim_buf_get_extmarks(b, NS_MARK, 0, -1, { details = true })
eq(#settled_mark, 1, "a goal target keeps its persistent right-edge progress marker after the flash")
ok(settled_mark[1][4].virt_text[1][1]:find("◉", 1, true) ~= nil, "the persistent marker shows ◉ and progress")
local flash_mark = vim.api.nvim_buf_get_extmarks(b, NS_TARGET, 0, -1, { details = true })[1]
eq(flash_mark and flash_mark[4].hl_group, "WordPreyTarget", "the target falls back to its kind colour")
prey.stop({ bufnr = b })

-- 8c) 奖励/炸弹常驻行尾标记（只靠前景色看不出来） ----------------------------
b = new_file(BODY)
prey.setup({ countdown = 0, targets = 3, reward_ratio = 1, bomb_ratio = 0, flash_ms = 0 })
b = prey.start({ seed = "reward-mark" })
s = state.get(b)
local first = s.targets[1]
local first_cell = s.grid:cell(first.row, first.dcol)
vim.api.nvim_win_set_cursor(0, { first.row, first_cell.bcol - 1 })
prey._check(b)
s = state.get(b)
eq(s and s.target.kind, "reward", "the second target is a reward")
prey._tick(b, s.token)
local reward_mark = vim.api.nvim_buf_get_extmarks(b, NS_MARK, 0, -1, { details = true })[1]
ok(reward_mark and reward_mark[4].virt_text[1][1]:find("✦", 1, true) ~= nil,
  "a reward target keeps a ✦ marker")
prey.stop({ bufnr = b })

-- 9) 空白文档：没有可踩的格，开局被拒，且不留 session --------------------
b = new_file({ "   ", "\t" })
prey.setup({ countdown = 0 })
local blank_res, blank_err = prey.start({ seed = "blank" })
ok(blank_res == nil and blank_err and blank_err:find("no targetable", 1, true) ~= nil,
  "start() refuses a document without targetable cells")
eq(state.get(b), nil, "no session is left after an empty-map refusal")

-- 10) start_or_notify：<Plug> 不能静默失败 -------------------------------
b = new_file(BODY)
prey.setup({ countdown = 0 })
vim.api.nvim_buf_set_lines(b, 0, 0, false, { "changed" })
local notified
local real_notify = vim.notify
vim.notify = function(m)
  notified = m
end
local nb, nerr = prey.start_or_notify()
vim.notify = real_notify
eq(nb, nil, "start_or_notify returns nil on a modified buffer")
ok(nerr and nerr:find("modified", 1, true) ~= nil, "start_or_notify returns the reason")
ok(notified and notified:find("modified", 1, true) ~= nil, "start_or_notify notifies the reason")

-- 11) status 文案：不能把 row:dcol 写成时钟 -------------------------------
b = new_file(BODY)
prey.setup({ countdown = 0 })
b = prey.start({ seed = "5tatus00" })
local msg
vim.notify = function(m)
  msg = m
end
prey.status({ bufnr = b })
vim.notify = real_notify
ok(msg and msg:find("line %d+ col %d+") ~= nil, "status prints line/col, not row:dcol (" .. tostring(msg) .. ")")
prey.stop({ bufnr = b })

-- 12) 高亮：之后 setup({ hl = ... }) 要生效，setup({}) 要能回到 link ------
prey.setup({ hl = { WordPreyTarget = { fg = "#ff0000" } } })
local hl = vim.api.nvim_get_hl(0, { name = "WordPreyTarget" })
eq(hl.fg, 0xff0000, "setup({hl=...}) applies after the plugin already ran")
prey.setup({})
hl = vim.api.nvim_get_hl(0, { name = "WordPreyTarget" })
ok(hl.fg == nil, "setup({}) drops the custom colour")
eq(hl.link, "Search", "setup({}) restores the semantic link")

-- 13) :colorscheme 会清空所有高亮组，ColorScheme autocmd 要重新定义 ------
vim.cmd("highlight clear")
ok(vim.api.nvim_get_hl(0, { name = "WordPreyTarget" }).link == nil, "highlight clear really drops the group")
vim.api.nvim_exec_autocmds("ColorScheme", {})
eq(vim.api.nvim_get_hl(0, { name = "WordPreyTarget" }).link, "Search",
  "ColorScheme autocmd restores WordPrey* highlights")
eq(vim.api.nvim_get_hl(0, { name = "WordPreyReward" }).link, "DiagnosticOk",
  "reward targets link to DiagnosticOk")
eq(vim.api.nvim_get_hl(0, { name = "WordPreyBomb" }).link, "DiagnosticError",
  "bomb targets link to DiagnosticError")

-- 14) Markdown 围栏与隐藏语法不会被抽成目标 ----------------------------------
local md_buf = new_file({
  "```lua",
  "local visible_code = 42",
  "```",
  "[visible](https://example.com/hidden)",
})
vim.bo[md_buf].filetype = "markdown"
prey.setup({ countdown = 0, targets = 30, reward_ratio = 0, bomb_ratio = 0 })
b = prey.start({ seed = "md-conceal" })
s = state.get(b)
ok(s ~= nil and #s.targets > 0, "markdown file yields visible targets")
local hit_fence_or_url = false
for _, t in ipairs(s.targets) do
  local cell = s.grid:cell(t.row, t.dcol)
  if t.row == 1 or t.row == 3 then
    hit_fence_or_url = true
  elseif t.row == 4 and cell.bcol > #"[visible]" then
    hit_fence_or_url = true
  elseif t.row == 4 and (cell.ch == "[" or cell.ch == "]") then
    hit_fence_or_url = true
  end
end
ok(not hit_fence_or_url, "markdown fences and hidden link URLs are never sampled")
prey.stop({ bufnr = b })

for _, p in ipairs(paths) do
  vim.fn.delete(p)
end
finalize()
