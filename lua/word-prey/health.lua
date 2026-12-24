-- :checkhealth word-prey
-- 只体检，不改状态：版本、setup、plugin 是否加载、配置合法性、当前局。
local M = {}

local config = require("word-prey.config")

function M.check()
  local health = vim.health
  health.start("word-prey")

  if vim.fn.has("nvim-0.13") == 1 then
    health.ok(("Neovim %s (requires 0.13+)"):format(tostring(vim.version())))
  else
    health.error(("Neovim 0.13+ required, running %s"):format(tostring(vim.version())))
  end

  if config.setup_done then
    health.ok("require('word-prey').setup() has been called")
  else
    health.warn(
      "require('word-prey').setup() not called: highlights and autocmds are applied on the first :Prey, but custom options will not be used"
    )
  end

  if vim.g.loaded_word_prey then
    health.ok("plugin/prey.lua loaded (:Prey and <Plug> available)")
  else
    health.warn("plugin/prey.lua not loaded: check 'runtimepath' and that the plugin is not lazy-loaded until first use")
  end

  local ok, err = config.validate()
  if ok then
    health.ok("config values look valid")
  else
    health.warn("config: " .. tostring(err))
  end

  health.start("runtime")
  local state_ok, state = pcall(require, "word-prey.state")
  if not state_ok then
    health.error("cannot load word-prey.state: " .. tostring(state))
    return
  end
  -- 已结束的局会留一会儿给 :Prey status 看成绩，不算「进行中」。
  local active = {}
  for bufnr, session in pairs(state.sessions) do
    if session.phase ~= "ended" then
      active[#active + 1] = { bufnr = bufnr, session = session }
    end
  end
  if #active == 0 then
    health.info("no runs in progress")
  else
    health.ok(("%d run(s) in progress"):format(#active))
    for _, item in ipairs(active) do
      local session = item.session
      local where = session.target
          and ("%s at line %d col %d"):format(session.target.kind, session.target.row, session.target.dcol)
        or "not placed yet"
      health.info(("buf %d  %s  %s  %d keys"):format(item.bufnr, session.phase, where, session.keys or 0))
    end
  end
end

return M
