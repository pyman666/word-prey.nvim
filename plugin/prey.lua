if vim.g.loaded_word_prey then
  return
end
vim.g.loaded_word_prey = true

local SUBCOMMANDS = { "start", "menu", "stop", "pause", "resume", "hide", "status", "scan", "difficulty", "help" }

vim.api.nvim_create_user_command("Prey", function(opts)
  local prey = require("word-prey")
  -- 裸 :Prey 直接开局：这是最自然的入口，不该让人先猜子命令
  local sub, arg = opts.args:match("^(%S+)%s*(.*)$")
  sub = sub or "start"
  if arg == "" then
    arg = nil
  end

  if sub == "start" then
    prey.start_or_notify()
  elseif sub == "menu" then
    prey.menu()
  elseif sub == "stop" then
    prey.stop()
  elseif sub == "pause" then
    prey.pause()
  elseif sub == "resume" then
    prey.resume()
  elseif sub == "hide" then
    prey.hide()
  elseif sub == "status" then
    prey.status()
  elseif sub == "scan" then
    prey.scan({ profile = arg })
  elseif sub == "difficulty" then
    prey.difficulty(arg or "off")
  elseif sub == "help" then
    vim.notify(
      "word-prey: :Prey [start|menu|stop|pause|resume|hide|status|scan|difficulty]  (bare :Prey starts a run)",
      vim.log.levels.INFO
    )
  else
    vim.notify(
      ("word-prey: unknown subcommand '%s' (try help)"):format(sub),
      vim.log.levels.WARN
    )
  end
end, {
  nargs = "*",
  desc = "word-prey: start (default) / menu / stop / pause / resume / hide / status / scan",
  complete = function(arglead, cmdline)
    local words = vim.split(cmdline, "%s+", { trimempty = true })
    if words[2] == "scan" then
      local out = {}
      for _, name in ipairs({ "code", "en" }) do
        if name:sub(1, #arglead) == arglead then
          out[#out + 1] = name
        end
      end
      return out
    end
    if words[2] == "difficulty" then
      local out = {}
      for _, name in ipairs({ "off", "auto", "code", "en" }) do
        if name:sub(1, #arglead) == arglead then
          out[#out + 1] = name
        end
      end
      return out
    end
    local out = {}
    for _, name in ipairs(SUBCOMMANDS) do
      if name:sub(1, #arglead) == arglead then
        out[#out + 1] = name
      end
    end
    return out
  end,
})

-- <Plug> 映射：插件不内置任何 keymap，用户自己绑。
-- 例：vim.keymap.set("n", "<leader>gh", "<Plug>(prey-hide)", { remap = true })
vim.api.nvim_set_keymap(
  "n",
  "<Plug>(prey-start)",
  "<Cmd>lua require('word-prey').start_or_notify()<CR>",
  { silent = true, desc = "word-prey: start a run" }
)
vim.api.nvim_set_keymap(
  "n",
  "<Plug>(prey-stop)",
  "<Cmd>lua require('word-prey').stop()<CR>",
  { silent = true, desc = "word-prey: stop" }
)
vim.api.nvim_set_keymap(
  "n",
  "<Plug>(prey-pause)",
  "<Cmd>lua require('word-prey').pause()<CR>",
  { silent = true, desc = "word-prey: pause" }
)
vim.api.nvim_set_keymap(
  "n",
  "<Plug>(prey-resume)",
  "<Cmd>lua require('word-prey').resume()<CR>",
  { silent = true, desc = "word-prey: resume" }
)
vim.api.nvim_set_keymap(
  "n",
  "<Plug>(prey-hide)",
  "<Cmd>lua require('word-prey').hide()<CR>",
  { silent = true, desc = "word-prey: hide instantly" }
)
