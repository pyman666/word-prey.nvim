local M = {}

local conceal = require("word-prey.conceal")
local config = require("word-prey.config")
local difficulty = require("word-prey.difficulty")
local grid = require("word-prey.grid")
local hint = require("word-prey.hint")
local motion = require("word-prey.motion")
local radar = require("word-prey.radar")
local rng = require("word-prey.rng")
local scan = require("word-prey.scan")
local state = require("word-prey.state")
local targets = require("word-prey.targets")

local NS_TARGET = vim.api.nvim_create_namespace("word-prey-target")
local NS_DONE = vim.api.nvim_create_namespace("word-prey-done")
local NS_MARK = vim.api.nvim_create_namespace("word-prey-mark")

-- 三类目标用不同的语义色区分用途；done 只留一个暗色痕迹。
-- 全部 link 到语义组，保证远看就是正常语法高亮（摸鱼原则）。
local HL_LINKS = {
  WordPreyTarget = "Search",
  WordPreyReward = "DiagnosticOk",
  WordPreyBomb = "DiagnosticError",
  WordPreyDone = "Comment",
  WordPreyFlash = "IncSearch",
  WordPreyHint = "IncSearch",
}

local KIND_HL = {
  goal = "WordPreyTarget",
  reward = "WordPreyReward",
  bomb = "WordPreyBomb",
}

-- vim.on_key 跑在 fast context，不能调 API：当前 buffer 由 autocmd 缓存在这里
local active_buf = nil

local advance, begin_run, end_run

local function echo(msg, history)
  vim.api.nvim_echo({ { msg } }, history or false, {})
end

local function hash(str)
  return tonumber(vim.fn.sha256(str):sub(1, 8), 16) or 1
end

---毫秒 -> `12.3s` / `1:23`，负值按 0 显示（奖励把总用时扣成负数时）。
local function fmt_ms(ms)
  ms = math.max(0, math.floor(ms or 0))
  if ms >= 60000 then
    return ("%d:%02d"):format(math.floor(ms / 60000), math.floor(ms % 60000 / 1000))
  end
  return ("%.1fs"):format(ms / 1000)
end

-- 网格是开局快照。任何改动（x / dd / p / u / :e!，甚至别的插件改 buffer）都会
-- 让快照和 buffer 脱节，所以每条路径上都要能发现它。changedtick 比 TextChanged
-- 更可靠：autocmd 在某些上下文（headless、textlock）里不触发，tick 一定会变。
local function doc_changed(session)
  return vim.api.nvim_buf_is_valid(session.bufnr)
    and vim.api.nvim_buf_get_changedtick(session.bufnr) ~= session.changedtick
end

local function stop_on_change(session, loud)
  -- ended 局只是留着给 :Prey status 看成绩；再改文档不该把它删掉，也不该报警。
  if session.phase == "ended" then
    return false
  end
  M.stop({ bufnr = session.bufnr })
  if loud then
    echo("word-prey: document changed — run stopped (word-prey never touches your text)", true)
  end
  return true
end

-- 高亮：没调用 setup() 直接 :Prey 也要有色，所以 start() 里也会调。
-- 必须可重复执行：:colorscheme 会清空所有组（ColorScheme autocmd 里重新定义），
-- 而且之后再 setup({ hl = ... }) 必须能覆盖 —— 所以用户显式指定的组不带 default。
local function ensure_highlights()
  for name, link in pairs(HL_LINKS) do
    local user = config.options.hl[name]
    if type(user) ~= "table" then
      user = nil
    end
    local spec = user or { link = link }
    -- 不带 default：用户可能之前配过 hl，之后 setup({}) 必须能回到语义 link。
    -- （default 在组已被清空但仍存在时会跳过，留下一个无色组。）
    -- 坏值回退到语义 link，避免 setup 抛出 E5113；
    -- 非 table 的值仍会被 config.validate() 拦住。
    if not pcall(vim.api.nvim_set_hl, 0, name, spec) then
      pcall(vim.api.nvim_set_hl, 0, name, { link = link })
    end
  end
end

-- ---------------------------------------------------------------- 绘制

local function clear_target(session)
  if session.id then
    pcall(vim.api.nvim_buf_del_extmark, session.bufnr, NS_TARGET, session.id)
    session.id = nil
  end
end

local function clear_done(session)
  if vim.api.nvim_buf_is_valid(session.bufnr) then
    pcall(vim.api.nvim_buf_clear_namespace, session.bufnr, NS_DONE, 0, -1)
  end
end

---当前目标所在行最右侧的常驻指示（图标 + 进度）。
local function clear_mark(session)
  if session.mark_id then
    pcall(vim.api.nvim_buf_del_extmark, session.bufnr, NS_MARK, session.mark_id)
    session.mark_id = nil
  end
end

---目标在视口外时，在光标行最右侧给方向 + 距离 + 进度。
local function sync_hint(session, win, hl_group)
  if (session.o or config.options).edge_arrows then
    hint.update(session, win, hl_group)
  else
    hint.clear(session)
  end
end

---倒计时阶段在光标所在行最右侧显示 `⏳ 3/2/1`，提供即时可见反馈。
local function paint_countdown(session)
  if not vim.api.nvim_buf_is_valid(session.bufnr) then
    return
  end
  local win = motion.window_for(session.bufnr)
  local row = 1
  if win and vim.api.nvim_win_is_valid(win) then
    row = vim.api.nvim_win_get_cursor(win)[1]
    local top = vim.fn.line("w0", win)
    local bottom = vim.fn.line("w$", win)
    if bottom - top >= 2 then
      row = math.max(top + 1, math.min(bottom - 1, row))
    end
  end
  local total = vim.api.nvim_buf_line_count(session.bufnr)
  row = math.max(1, math.min(total, row))
  local text = (" ⏳ %d "):format(session.countdown_left or 0)
  local lw = session.grid and session.grid:width(row) or 0
  session.mark_id = hint.set_right_mark(session.bufnr, NS_MARK, session.mark_id, win, row, text, "WordPreyFlash", 210, lw)
end

---画当前目标。三种可见性都是难度旋钮：
---  always 常亮；near 超出 ±N 行熄灯；pulse 亮 pulse_on_ms / 灭 pulse_off_ms。
--- 任何一条「不该看见」的路径都必须 clear_target，否则会留一个旧高亮。
local function paint(session)
  local o = session.o or config.options
  local target = session.target
  local win = motion.window_for(session.bufnr)
  if not target then
    clear_target(session)
    clear_mark(session)
    sync_hint(session, win)
    return
  end
  local cur_row = (win and vim.api.nvim_win_is_valid(win)) and vim.api.nvim_win_get_cursor(win)[1] or nil
  if o.visibility == "near" and cur_row and math.abs(cur_row - target.row) > o.visibility_range then
    clear_target(session)
    clear_mark(session)
    sync_hint(session, win)
    return
  end
  if o.visibility == "pulse" then
    local period = (o.pulse_on_ms or 200) + (o.pulse_off_ms or 400)
    if period > 0 and (vim.uv.now() % period) >= (o.pulse_on_ms or 200) then
      clear_target(session)
      clear_mark(session)
      sync_hint(session, win)
      return
    end
  end
  local cell = session.grid:cell(target.row, target.dcol)
  if not cell or cell.ch == "" then
    clear_target(session)
    clear_mark(session)
    sync_hint(session, win)
    return
  end
  -- 刚出现的目标先闪一下，让眼睛能抓到它，然后再落回目标本身的颜色。
  local now = vim.uv.now()
  local flashing = (session.flash_until or 0) > now
  local hl = KIND_HL[target.kind] or "WordPreyTarget"
  if flashing and math.floor(now / 150) % 2 == 0 then
    hl = "WordPreyFlash"
  end
  session.id = vim.api.nvim_buf_set_extmark(session.bufnr, NS_TARGET, target.row - 1, cell.bcol - 1, {
    id = session.id,
    -- bend 是含组合字符的结束字节列（1 起），作为 0 起 exclusive end_col 正好
    end_col = cell.bend,
    hl_group = hl,
    priority = 200,
  })
  -- 若目标在当前可见屏幕外，不在屏幕外那行画 ◉，改为由 sync_hint 在当前光标行最右侧显示 ▲/▼ 距离 + 进度；
  -- 若目标在当前屏幕内，则在目标行最右侧常驻显示 ` ◉ i/N `（水平滚出窗口时标 ← / →）。
  local in_view = true
  if win and vim.api.nvim_win_is_valid(win) then
    local top = vim.fn.line("w0", win)
    local bottom = vim.fn.line("w$", win)
    in_view = (target.row >= top and target.row <= bottom)
  end
  if not in_view then
    clear_mark(session)
    sync_hint(session, win, flashing and hl or "WordPreyHint")
    return
  end

  local icon = "◉"
  if target.kind == "reward" then
    icon = "✦"
  elseif target.kind == "bomb" then
    icon = "✖"
  end
  local progress = ("%d/%d"):format(session.index or 1, session.total_targets or 0)
  local marker = (" %s %s "):format(icon, progress)
  if win and vim.api.nvim_win_is_valid(win) and not vim.wo[win].wrap then
    local info = vim.fn.getwininfo(win)[1]
    local text_width = info and ((info.width or 0) - (info.textoff or 0)) or 0
    local ok, view = pcall(vim.api.nvim_win_call, win, vim.fn.winsaveview)
    local leftcol = (ok and type(view) == "table" and view.leftcol) or 0
    if text_width > 4 then
      if target.dcol > leftcol + text_width then
        marker = (" %s → %s "):format(icon, progress)
      elseif target.dcol <= leftcol then
        marker = (" ← %s %s "):format(icon, progress)
      end
    end
  end
  local lw = session.grid:width(target.row)
  session.mark_id = hint.set_right_mark(
    session.bufnr,
    NS_MARK,
    session.mark_id,
    win,
    target.row,
    marker,
    hl,
    210,
    lw,
    target.dcol
  )
  hint.clear(session)
end

---踩过的目标留一个暗色痕迹，看得出自己清到了哪。
local function mark_done(session, target)
  if not (session.o or config.options).show_done then
    return
  end
  local cell = session.grid:cell(target.row, target.dcol)
  if not cell or cell.ch == "" then
    return
  end
  pcall(vim.api.nvim_buf_set_extmark, session.bufnr, NS_DONE, target.row - 1, cell.bcol - 1, {
    end_col = cell.bend,
    hl_group = "WordPreyDone",
    priority = 100,
  })
end

-- ---------------------------------------------------------------- 计时

local function stop_timer(session)
  if not session.timer then
    return
  end
  session.timer:stop()
  if not session.timer:is_closing() then
    session.timer:close()
  end
  session.timer = nil
end

---静态目标不需要每帧移动，timer 只负责状态栏计时、脉冲重绘和文档守卫。
local function start_timer(session)
  session.timer = vim.uv.new_timer()
  session.timer:start(0, 200, vim.schedule_wrap(function()
    -- 带 token：bufnr 会被复用，陈旧回调不能只靠 bufnr 判断
    M._tick(session.bufnr, session.token)
  end))
end

---累计用时（不含奖励/炸弹修正）。暂停期间不累计。
local function raw_ms(session, now)
  local total = session.elapsed_ms or 0
  if session.phase == "running" and session.resumed_at then
    total = total + (now - session.resumed_at)
  end
  return total
end

---计入奖励与炸弹后的净用时：这就是最终成绩。
local function net_ms(session, now)
  return math.max(0, raw_ms(session, now) + (session.penalty_ms or 0) - (session.bonus_ms or 0))
end

-- ---------------------------------------------------------------- 局

function begin_run(session)
  session.phase = "running"
  session.resumed_at = vim.uv.now()
  session.phase_started = session.resumed_at
  session.flash_until = session.resumed_at + ((session.o or config.options).flash_ms or 0)
  paint(session)
  echo(("word-prey: target 1/%d"):format(session.total_targets), false)
end

function advance(session)
  session.index = session.index + 1
  session.target = session.targets[session.index]
  if not session.target then
    end_run(session, "cleared")
    return
  end
  session.flash_until = vim.uv.now() + ((session.o or config.options).flash_ms or 0)
  paint(session)
end

function end_run(session, why)
  local total = net_ms(session, vim.uv.now())
  session.phase = "ended"
  session.total_ms = total
  session.cleared = session.index - 1
  session.resumed_at = nil
  stop_timer(session)
  clear_target(session)
  clear_mark(session)
  hint.clear(session)
  local o = session.o or config.options
  local msg = ("word-prey: %s · %d/%d targets · %s · %d keys"):format(
    why == "cleared" and "cleared" or tostring(why),
    session.cleared,
    session.total_targets,
    fmt_ms(total),
    session.keys
  )
  if (o.reward_ratio or 0) > 0 or (o.bomb_ratio or 0) > 0 then
    msg = msg .. (" · %d rewards · %d bombs"):format(session.reward_hits, session.bomb_hits)
  end
  echo(msg, true)
  -- 留一条很小的成绩记录给 :Prey status，但把重的东西放掉：
  -- grid 是整篇文档的一份快照（nvim_buf_get_lines），留着就等于
  -- 每玩过一个文件都常驻一份全文副本。
  session.grid = nil
  session.targets = nil
  session.target = nil
end

-- ---------------------------------------------------------------- 每帧

local function tick(bufnr, token)
  local session = state.get(bufnr)
  if not session or session.token ~= token then
    return
  end
  local now = vim.uv.now()

  if session.phase == "countdown" then
    if now - session.phase_started < 1000 then
      return
    end
    session.phase_started = now
    session.countdown_left = session.countdown_left - 1
    if session.countdown_left > 0 then
      paint_countdown(session)
      echo(("word-prey: %d"):format(session.countdown_left), false)
    else
      begin_run(session)
    end
    return
  end

  if session.phase ~= "running" then
    return
  end
  if not vim.api.nvim_buf_is_valid(bufnr) then
    M.stop({ bufnr = bufnr })
    return
  end
  if doc_changed(session) then
    stop_on_change(session, true)
    return
  end

  -- 只在该 buffer 当前窗口里跑。切走 buffer / 窗口时靠 autocmd 暂停，这里再兜一层：
  -- 错过事件（插件切 buffer 等）时也不会把别的 buffer 当成游戏现场。
  local win = motion.window_for(bufnr)
  if not win or vim.api.nvim_get_current_win() ~= win then
    M.pause({ bufnr = bufnr, auto = true })
    return
  end

  -- 目标静止，但 near / pulse 档依赖光标与时间，所以仍然要重绘。
  paint(session)

  -- 状态栏每秒刷一次就够了，别每个 tick 都重绘
  local sec = math.floor(net_ms(session, now) / 1000)
  if sec ~= session._last_sec then
    session._last_sec = sec
    vim.cmd("redrawstatus")
  end
end

---timer 入口：包一层 pcall。
---文档在 tick 之间被改短时，缓存的字节列会越界，而 timer 回调里抛错会每帧刷一条、
---游戏却继续跑。这里统一收口成「停掉这一局 + 一条消息」。
function M._tick(bufnr, token)
  local ok, err = pcall(tick, bufnr, token)
  if ok then
    return
  end
  local session = state.get(bufnr)
  if session and session.token == token then
    M.stop({ bufnr = bufnr })
    vim.notify("word-prey: stopped (internal error: " .. tostring(err) .. ")", vim.log.levels.ERROR)
  end
end

---光标移动 = 玩家落点。踩中当前目标就清掉它，换下一个。
function M._check(bufnr)
  local session = state.get(bufnr)
  if not session then
    return
  end
  -- 防止浮窗关闭（如 :Prey menu 的选择器）漏发焦点事件导致一直卡在 auto_paused
  if session.phase == "paused" and session.auto_paused and vim.api.nvim_get_current_buf() == bufnr then
    local mode = vim.api.nvim_get_mode().mode
    if mode:sub(1, 1) ~= "i" then
      M.resume({ bufnr = bufnr, auto = true })
    end
  end
  if session.phase ~= "running" then
    return
  end
  -- 改过文档就绝不能判命中：快照里的坐标可能已经指向空处。
  if doc_changed(session) then
    stop_on_change(session, true)
    return
  end
  local cursor = motion.cursor_cell(session.grid, vim.api.nvim_get_current_win())
  local target = session.target
  -- 光标落到空行时 cursor 为 nil，仍必须重绘（更新光标行上的屏幕外方向提示与 near 可见性）
  if not cursor or not target or cursor.row ~= target.row or cursor.dcol ~= target.dcol then
    paint(session)
    return
  end
  local o = session.o or config.options
  local kind = target.kind
  local cleared = session.index
  mark_done(session, target)
  session.hits = session.hits + 1
  local suffix = ("%d/%d"):format(cleared, session.total_targets)
  if kind == "reward" then
    session.reward_hits = session.reward_hits + 1
    session.bonus_ms = session.bonus_ms + (o.reward_ms or 0)
    echo(("word-prey: reward −%s · %s"):format(fmt_ms(o.reward_ms), suffix), false)
  elseif kind == "bomb" then
    session.bomb_hits = session.bomb_hits + 1
    session.penalty_ms = session.penalty_ms + (o.bomb_ms or 0)
    echo(("word-prey: bomb +%s · %s"):format(fmt_ms(o.bomb_ms), suffix), false)
  end
  advance(session)
end

-- ---------------------------------------------------------------- autocmd

local function ensure_autocmds()
  if M._group then
    return
  end
  M._group = vim.api.nvim_create_augroup("word-prey", { clear = true })
  vim.api.nvim_create_autocmd("InsertEnter", {
    group = M._group,
    callback = function(args)
      M.pause({ bufnr = args.buf, auto = true })
    end,
    desc = "word-prey: pause while typing",
  })
  vim.api.nvim_create_autocmd("InsertLeave", {
    group = M._group,
    callback = function(args)
      M.resume({ bufnr = args.buf, auto = true })
    end,
    desc = "word-prey: resume after leaving insert mode",
  })
  -- 离开 buffer / 窗口就暂停：后台不计时，也不会拿别的窗口的光标判命中。
  vim.api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, {
    group = M._group,
    callback = function(args)
      M.pause({ bufnr = args.buf, auto = true })
    end,
    desc = "word-prey: pause when the buffer or window loses focus",
  })
  vim.api.nvim_create_autocmd("BufWritePre", {
    group = M._group,
    callback = function(args)
      local session = state.get(args.buf)
      if session and session.phase ~= "ended" then
        M.hide({ bufnr = args.buf })
      end
    end,
    desc = "word-prey: clear marks before writing",
  })
  -- :colorscheme 会清掉所有高亮组；重定义一次，别让目标变无色块。
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = M._group,
    callback = function()
      ensure_highlights()
    end,
    desc = "word-prey: re-apply highlights after a colorscheme change",
  })
  -- 文档在脚下被改了（x / dd / p / u / :e!）：网格是开局时的快照，已经和 buffer 脱节。
  -- 与其算偏移，不如直接停 —— 和 BufWritePre 的理由一样，绝不碰你的文本。
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP", "BufReadPost" }, {
    group = M._group,
    callback = function(args)
      local session = state.get(args.buf)
      if not session then
        return
      end
      stop_on_change(session, true)
    end,
    desc = "word-prey: stop when the document changes under the grid",
  })
  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = M._group,
    callback = function(args)
      M.stop({ bufnr = args.buf })
    end,
    desc = "word-prey: cleanup on buffer removal",
  })
  vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "BufWinEnter" }, {
    group = M._group,
    callback = function(args)
      active_buf = vim.api.nvim_get_current_buf()
      M.resume({ bufnr = args.buf, auto = true })
    end,
    desc = "word-prey: remember current buffer for key counting and resume",
  })
  -- 网格按 'tabstop' / 'vartabstop' / 'ambiwidth' 展开；这些选项一变，
  -- 缓存的显示列就和屏幕脱节了。直接停局，比继续追一个错位坐标安全。
  vim.api.nvim_create_autocmd("OptionSet", {
    group = M._group,
    pattern = { "tabstop", "vartabstop", "ambiwidth" },
    callback = function(args)
      -- OptionSet 的 args.buf 在 `:set` 下常常是 0，不能只按它找 session。
      -- 直接比对每个活动局的网格快照和 buffer 当前选项：只停真正被改动的局。
      local any = false
      for bufnr, session in pairs(state.sessions) do
        if session.phase ~= "ended" and session.grid then
          local changed
          if args.match == "ambiwidth" then
            changed = vim.o.ambiwidth ~= session.grid.ambiwidth
          elseif args.match == "tabstop" then
            changed = vim.bo[bufnr].tabstop ~= session.grid.tabstop
          elseif args.match == "vartabstop" then
            changed = (vim.bo[bufnr].vartabstop or "") ~= (session.grid.vartabstop or "")
          end
          if changed then
            M.stop({ bufnr = bufnr })
            any = true
          end
        end
      end
      if any then
        echo(("word-prey: '%s' changed — run stopped"):format(tostring(args.match)), true)
      end
    end,
    desc = "word-prey: stop when display width options change",
  })
  -- 命中判定只注册一次：每次 start 都注册的话，同一 buffer 连开两局就会叠出
  -- 两个回调，一次移动判两次命中。全局监听 + 里面查 session 是幂等的。
  vim.api.nvim_create_autocmd("CursorMoved", {
    group = M._group,
    callback = function(args)
      M._check(args.buf)
    end,
    desc = "word-prey: hit test on cursor move",
  })
  vim.api.nvim_create_autocmd("WinScrolled", {
    group = M._group,
    callback = function()
      local buf = vim.api.nvim_get_current_buf()
      local session = state.get(buf)
      if not session then
        return
      end
      if session.phase == "running" then
        paint(session)
      elseif session.phase == "countdown" then
        paint_countdown(session)
      end
    end,
    desc = "word-prey: keep right-edge indicator pinned on scroll or resize",
  })
  -- setup 可能发生在任何 BufEnter 之后（比如 lazy 的 config 在首个 buffer 之后跑），
  -- 所以这里必须补一次，否则 active_buf 会一直是 nil、按键永远不计数。
  active_buf = vim.api.nvim_get_current_buf()
end

-- 按键计数：口径是 keystroke（`12j` 算 3 键），所以必须数真实按键。
local function ensure_key_counter()
  if M._on_key then
    return
  end
  M._on_key = true
  vim.on_key(function(key)
    local session = active_buf and state.get(active_buf)
    if not session or session.phase ~= "running" then
      return
    end
    if key == "\27" then
      return
    end
    session.keys = session.keys + 1
  end, vim.api.nvim_create_namespace("word-prey-keys"))
end

-- ---------------------------------------------------------------- 生命周期

function M.setup(opts)
  if opts ~= nil and type(opts) ~= "table" then
    error("word-prey: setup() expects a table", 2)
  end
  -- 支持 :Lazy reload word-prey.nvim 热重载：先停掉旧模块实例残留的 timer 与 extmark
  if type(_G._word_prey_teardown) == "function" then
    pcall(_G._word_prey_teardown)
  end
  _G._word_prey_teardown = function()
    M.hide()
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_valid(buf) then
        pcall(vim.api.nvim_buf_clear_namespace, buf, NS_TARGET, 0, -1)
        pcall(vim.api.nvim_buf_clear_namespace, buf, NS_MARK, 0, -1)
        pcall(vim.api.nvim_buf_clear_namespace, buf, NS_DONE, 0, -1)
        hint.clear_buf(buf)
      end
    end
  end
  -- setup() 允许先存下不合法的配置（由 start() 前的 config.validate() 拦截并返回原因）；
  -- 这里只保证应用高亮不会因为坏值抛错。
  config.setup(opts)
  ensure_highlights()
  ensure_autocmds()
  ensure_key_counter()
  return M
end

---开一局：在当前文件里清掉 N 个目标，计总用时。
---@param opts? { bufnr?: integer, seed?: integer|string, preset?: table }
function M.start(opts)
  opts = opts or {}
  -- preset 只覆盖这一局的参数（:Prey menu 用），不写回持久配置。
  local o = vim.tbl_extend("force", config.options, opts.preset or {})
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  if type(bufnr) ~= "number" or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil, "invalid buffer"
  end
  if not vim.api.nvim_buf_is_loaded(bufnr) then
    return nil, "buffer is not loaded"
  end

  local cfg_ok, cfg_err = config.validate()
  if not cfg_ok then
    return nil, "invalid config: " .. tostring(cfg_err)
  end

  local existing = state.get(bufnr)
  if existing and existing.phase ~= "ended" then
    return nil, "already running (use :Prey status)"
  end
  if vim.bo[bufnr].buftype ~= "" then
    return nil, "this buffer is not a file (open a real file first)"
  end
  if vim.bo[bufnr].modified then
    return nil, "buffer is modified (save or undo first: word-prey never touches the document)"
  end
  local total = vim.api.nvim_buf_line_count(bufnr)
  if total > o.max_lines then
    return nil, ("file too large: %d lines (limit %d)"):format(total, o.max_lines)
  end

  local hl_ok, hl_err = pcall(ensure_highlights)
  if not hl_ok then
    return nil, "invalid config: " .. tostring(hl_err)
  end
  ensure_autocmds()
  ensure_key_counter()
  -- active_buf 是「按键记到哪个局」，必须是当前 buffer；start({bufnr=other})
  -- 不应该让当前 buffer 的按键记到后台局。
  active_buf = vim.api.nvim_get_current_buf()

  local start_win = motion.window_for(bufnr)
  local g, grid_err = grid.new(bufnr, {
    tabstop = vim.bo[bufnr].tabstop,
    vartabstop = vim.bo[bufnr].vartabstop,
    max_line_width = o.max_line_width,
    max_cells = o.max_cells,
  })
  if not g then
    return nil, grid_err
  end
  g._allow = conceal.build_filter(bufnr, g.lines, start_win)

  -- 目标数：显式数字直接用；"auto" 用 scan 星级（difficulty 档位可加减一星）。
  local count
  local stars = nil
  if type(o.targets) == "number" then
    count = o.targets
  else
    local rated = scan.rate(g.lines, {
      tabstop = g.tabstop,
      vartabstop = g.vartabstop,
      profile = (o.difficulty == "code" or o.difficulty == "en") and o.difficulty or nil,
    })
    stars = rated.stars
    count = difficulty.for_stars(stars).targets
  end

  -- 无 seed：hrtime + 自增序号。用 os.time() 的话，同一秒连开两局序列逐格相同。
  -- 有 seed：数字也要保留（tostring），否则 start({ seed = 1234 }) 会被静默丢掉，
  -- 破坏「同 seed 同序列」的约定。
  M._seq = (M._seq or 0) + 1
  local seq = M._seq
  local seed = opts.seed
  if seed == nil then
    seed = vim.fn.sha256(
      ("%s:%s:%d"):format(vim.api.nvim_buf_get_name(bufnr), tostring(vim.uv.hrtime()), seq)
    )
  elseif type(seed) ~= "string" then
    seed = tostring(seed)
  end

  -- 第一个目标优先落在当前视口内（内缩 1 行避开 pane 顶/底边框浮窗）。
  local first_rows
  if start_win then
    local top = vim.fn.line("w0", start_win)
    local bottom = vim.fn.line("w$", start_win)
    if bottom - top >= 2 then
      first_rows = { lo = top + 1, hi = bottom - 1 }
    else
      first_rows = { lo = top, hi = bottom }
    end
  end

  local list, target_err = targets.build(g, rng.new(hash(seed .. ":targets")), {
    count = count,
    reward_ratio = o.reward_ratio,
    bomb_ratio = o.bomb_ratio,
    spawn_range = o.spawn_range,
    first_rows = first_rows,
  })
  if #list == 0 then
    return nil, target_err or "no targets"
  end
  if existing and existing.phase == "ended" then
    clear_done(existing)
  end
  pcall(vim.api.nvim_buf_clear_namespace, bufnr, NS_TARGET, 0, -1)
  pcall(vim.api.nvim_buf_clear_namespace, bufnr, NS_MARK, 0, -1)
  hint.clear_buf(bufnr)

  local session = state.set(bufnr, {
    bufnr = bufnr,
    grid = g,
    seed = seed,
    -- bufnr 会被复用：timer 回调靠 token 认自己是不是当前这局。
    -- 用 hrtime + 序号，别只靠 uv.now()（毫秒，同一毫秒内重开就撞了）。
    token = ("%s:%d:%s"):format(tostring(vim.uv.hrtime()), seq, seed:sub(1, 8)),
    phase = "running",
    phase_started = vim.uv.now(),
    countdown_left = o.countdown,
    targets = list,
    total_targets = #list,
    index = 1,
    target = list[1],
    stars = stars,
    hits = 0,
    reward_hits = 0,
    bomb_hits = 0,
    bonus_ms = 0,
    penalty_ms = 0,
    elapsed_ms = 0,
    resumed_at = nil,
    keys = 0,
    id = nil,
    _last_sec = -1,
    changedtick = vim.api.nvim_buf_get_changedtick(bufnr),
    o = o,
  })

  if o.countdown > 0 then
    session.phase = "countdown"
    paint_countdown(session)
    echo(("word-prey: %d"):format(o.countdown), false)
  else
    begin_run(session)
  end

  if session.phase ~= "ended" then
    start_timer(session)
    -- start({bufnr=other}) 时游戏先暂停，等这个 buffer 被聚焦再继续。
    local win = motion.window_for(bufnr)
    if not win or vim.api.nvim_get_current_win() ~= win then
      M.pause({ bufnr = bufnr, auto = true })
    end
  end
  return bufnr
end

---开一局，失败就 notify。
---`<Plug>(prey-start)` 和 `:Prey` 都走这个入口：否则在 modified buffer 上
---按 <Plug> 会「什么都没发生」，用户不知道是被拒了。
---@param opts? { bufnr?: integer, seed?: integer|string }
---@return integer|nil bufnr, string|nil 原因
function M.start_or_notify(opts)
  local bufnr, err = M.start(opts)
  if not bufnr and err then
    vim.notify("word-prey: " .. err, vim.log.levels.WARN)
  end
  return bufnr, err
end

---打开预设菜单，选择后开始一局。裸 :Prey 不走这里，保持一键开局。
---@param opts? { bufnr?: integer, seed?: integer|string }
function M.menu(opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local presets = require("word-prey.menu")
  vim.ui.select(presets.presets, {
    prompt = "word-prey: choose a run",
    format_item = presets.describe,
  }, function(choice)
    if not choice then
      return
    end
    M.start_or_notify({ bufnr = bufnr, seed = opts.seed, preset = choice })
  end)
end

---停止并清掉所有痕迹（extmark），文档一个字节都不变
---@param opts? { bufnr?: integer }
function M.stop(opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local session = state.remove(bufnr)
  if not session then
    return false
  end
  stop_timer(session)
  clear_target(session)
  clear_mark(session)
  clear_done(session)
  hint.clear(session)
  return true
end

---紧急隐藏：清掉所有活动局（ended 局只留成绩，不删）。
---给了 bufnr 就只清那个 buffer。
---@param opts? { bufnr?: integer }
function M.hide(opts)
  opts = opts or {}
  if opts.bufnr then
    return M.stop(opts)
  end
  local any = false
  for bufnr, session in pairs(state.sessions) do
    if session.phase ~= "ended" then
      M.stop({ bufnr = bufnr })
      any = true
    end
  end
  return any
end

---暂停不计时：把已经走过的用时结掉，恢复时重新开始计。
---`auto = true` 是失焦/进入 Insert 时的自动暂停，只有这种暂停会被自动恢复；
---用户显式 `:Prey pause` 不会被切 buffer 顺手恢复。
---@param opts? { bufnr?: integer, auto?: boolean }
function M.pause(opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local session = state.get(bufnr)
  if not session or session.phase == "ended" then
    return false
  end
  if session.phase == "paused" then
    if not opts.auto then
      session.auto_paused = false
    end
    return false
  end
  if session.phase == "running" and session.resumed_at then
    session.elapsed_ms = (session.elapsed_ms or 0) + (vim.uv.now() - session.resumed_at)
    session.resumed_at = nil
  end
  session.prev_phase = session.phase
  session.phase = "paused"
  session.paused_at = vim.uv.now()
  session.auto_paused = opts.auto == true
  stop_timer(session)
  return true
end

---@param opts? { bufnr?: integer, auto?: boolean }
function M.resume(opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local session = state.get(bufnr)
  if not session or session.phase ~= "paused" then
    return false
  end
  if opts.auto and not session.auto_paused then
    return false
  end
  local now = vim.uv.now()
  local delta = now - (session.paused_at or now)
  session.phase = session.prev_phase or "running"
  session.prev_phase = nil
  session.paused_at = nil
  session.auto_paused = nil
  if session.phase == "countdown" then
    session.phase_started = (session.phase_started or 0) + delta
  else
    session.resumed_at = now
  end
  start_timer(session)
  return true
end

---@param opts? { bufnr?: integer }
function M.status(opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local session = state.get(bufnr)
  if not session then
    vim.notify("word-prey: not running — bare :Prey starts a run", vim.log.levels.INFO)
    return nil
  end
  if session.phase == "ended" then
    vim.notify(
      ("word-prey: last run · cleared %d/%d · %s · %d keys"):format(
        session.cleared or 0,
        session.total_targets or 0,
        fmt_ms(session.total_ms),
        session.keys or 0
      ),
      vim.log.levels.INFO
    )
    return session
  end
  -- 位置写成 line/col：写成 13:4 会被读成「13 分 4 秒」。
  local where = session.target
      and ("%s at line %d col %d"):format(session.target.kind, session.target.row, session.target.dcol)
    or "not placed yet"
  vim.notify(
    ("word-prey: %s · %d/%d cleared · %s · %s · %d keys"):format(
      session.phase,
      session.index - 1,
      session.total_targets,
      where,
      fmt_ms(net_ms(session, vim.uv.now())),
      session.keys
    ),
    vim.log.levels.INFO
  )
  return session
end

---设置难度档位。只影响下一局的星级修正（进而影响目标数），不会改正在进行的局。
---@param mode string "off"|"auto"|"code"|"en"
---@return boolean
function M.difficulty(mode)
  if not ({ off = true, auto = true, code = true, en = true })[mode] then
    vim.notify("word-prey: difficulty must be off, auto, code or en", vim.log.levels.WARN)
    return false
  end
  config.options.difficulty = mode
  echo("word-prey: difficulty = " .. mode, true)
  return true
end

---评估当前 buffer 的难度（1..5 星）。只读，不开局。
---@param opts? { bufnr?: integer, profile?: "code"|"en" }
---@return wp.Scan
function M.scan(opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local result = require("word-prey.scan").rate(lines, {
    tabstop = vim.bo[bufnr].tabstop,
    vartabstop = vim.bo[bufnr].vartabstop,
    profile = opts.profile,
  })
  echo(
    ("word-prey: %d★ · %d lines · density %.2f · CJK %.2f · punct %.2f · long %.2f"):format(
      result.stars,
      result.lines,
      result.density,
      result.cjk,
      result.punct,
      result.longline
    ),
    true
  )
  return result
end

---statusline 组件：没在玩时返回空串，不占地方。
---statusline 会为多个窗口求值，必须用 statusline_winid 取「正在画的那个窗口」；
---用 current buffer/窗口会在 split 里拿错光标。
function M.statusline()
  local win = vim.g.statusline_winid
  if type(win) == "string" then
    win = tonumber(win)
  end
  if type(win) ~= "number" or win == 0 or not vim.api.nvim_win_is_valid(win) then
    win = vim.api.nvim_get_current_win()
  end
  local bufnr = vim.api.nvim_win_get_buf(win)
  local session = state.get(bufnr)
  if not session then
    return ""
  end
  if session.phase == "countdown" then
    return ("⏳%d"):format(session.countdown_left)
  end
  if session.phase == "paused" then
    return "‖"
  end
  if session.phase == "ended" then
    return ""
  end
  local compass = radar.compass(motion.cursor_cell(session.grid, win), session.target)
  return ("%s %d/%d %s"):format(
    compass,
    session.index - 1,
    session.total_targets,
    fmt_ms(net_ms(session, vim.uv.now()))
  )
end

return M
