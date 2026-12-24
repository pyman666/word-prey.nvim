# word-prey.nvim

**English** | [简体中文](README.zh-CN.md)

A clear-the-map Vim motion race that hides inside your own files.

Cells light up one at a time in your real buffer: land the cursor on each target to clear it and
spawn the next. Clear every target in the run and you are scored on total time — shorter wins.
You play with nothing but your normal Vim motions — `12j`, `}`, `gg`, `G`, `/`, `f`, `t`, `Ctrl-d` —
and from a distance it looks like you are reading a file.

**Word Prey** — because it is word play, and because the prey is a word.

Two reasons to play:

- **Slack off convincingly.** The board is a real file. No new buffer, no popup,
  not a single byte changed — `:Prey hide` and it is gone.
- **Get faster.** A target is one cell, so `w` only gets you close. Pinning it
  down takes `f` `t` `;` `|` `gm` `%` `H` `M` `L`. Play for a few hours and
  those stop being keys you have to think about.

## Status

Playable. Seeded target sequences, preset menu, star-driven target counts, persistent right-edge
progress indicator, off-screen direction hints, conceal/Markdown-aware sampling, total-time scoring,
pause and emergency hide all work.

## Requirements

- Neovim 0.13+
- No external dependencies

## Install

```lua
{
  "pyman666/word-prey.nvim",
  lazy = false,
  config = function()
    require("word-prey").setup({})
  end,
}
```

## How to play

1. Open any real file and run `:Prey` (or `:Prey menu` to pick a preset first). A 3-second
   countdown (`⏳ 3` → `1`) appears on the right edge; the first target always spawns inside the
   visible window.
2. A cell lights up in `Search` highlight, and the right edge of its line shows a persistent
   indicator with your progress (`◉ 12/20`).
3. Land the cursor on that exact cell to clear it. A new target flashes briefly when it spawns;
   it spawns within ±25 lines of the previous one (`spawn_range`), and skips concealed or
   rendered syntax markers (such as Markdown code fences ` ``` `, hidden link URLs, and table pipes).
4. When the target jumps outside the current viewport, the right edge of your cursor line shows
   direction, exact line distance from your cursor, and progress (`▲ 18L · 12/20` or
   `▼ 18L · 12/20`), so `18k` / `18j` takes you straight to its line.
5. Clear them all and the run ends with your total time and keystroke count.
   `:Prey status` shows progress and the current target's coordinates.

A run is 20–60 targets by default (from the file's rating), so a full run takes a few minutes.

## Commands

| Command | Description |
|---|---|
| `:Prey` | Start a run on the current file (shorthand for `:Prey start`) |
| `:Prey start` | Start a run on the current file |
| `:Prey menu` | Pick Easy / Normal / Intense for this run, then count down and play |
| `:Prey stop` | Stop the current buffer's run and clear its marks |
| `:Prey pause` / `:Prey resume` | Pause / resume the current run |
| `:Prey hide` | Emergency hide: stop every active run and clear its marks; ended runs keep their score |
| `:Prey status` | Show what is running |
| `:Prey scan [code\|en]` | Rate the current file's difficulty (1–5 stars); `code` adds a star, `en` subtracts one |
| `:Prey difficulty [off\|auto\|code\|en]` | Choose the star profile used at start (decides the target count) |
| `:Prey help` | List the subcommands |

## Mappings

No keymap is set by the plugin. Bind what you like:

```lua
vim.keymap.set("n", "<leader>gh", "<Plug>(prey-hide)", { remap = true })
```

Available: `<Plug>(prey-start)`, `<Plug>(prey-stop)`, `<Plug>(prey-pause)`,
`<Plug>(prey-resume)`, `<Plug>(prey-hide)`.

## Statusline

`require("word-prey").statusline()` returns a compact `compass · cleared/total · time` string
(`↑7L 12/40 1:23`), or `""` when nothing is running. Put it in whatever statusline you
use, for example with lualine:

```lua
require("lualine").setup({
  sections = { lualine_z = { require("word-prey").statusline } },
})
```

## Pausing

The run pauses automatically when the buffer or window loses focus and while you are
in Insert mode; it resumes when you come back, and paused time is not counted.
`:Prey pause` is a manual pause and is not resumed by switching buffers.

## Difficulty

`:Prey scan` rates the current file from 1 to 5 stars using its size, text density,
CJK width, punctuation and long lines. With `targets = "auto"` (the default) the rating decides
how many targets a run has:

| Stars | 1 | 2 | 3 | 4 | 5 |
|---|---|---|---|---|---|
| Targets | 20 | 30 | 40 | 50 | 60 |

`:Prey difficulty code` / `en` biases the rating by one star; `off` uses the raw rating.
Set `targets = 40` (or any number) to fix the count.

When the target is outside the viewport, `edge_arrows` draws `▲ 12L` / `▼ 5L` at the top
or bottom edge; set `edge_arrows = false` to turn it off.

## Menu

`:Prey menu` opens a small picker and starts the chosen preset after the usual countdown:

| Preset | Targets | Visibility |
|---|---|---|
| Easy | 20 | always |
| Normal | 40 | always |
| Intense | 60 | near (±80 lines) |

Presets only affect that run; `config.options` is not changed. Bare `:Prey` skips the menu and
keeps starting with the configured defaults.

## Target colours

Highlights link to your colorscheme's semantic groups by default, so a run does not turn the
screen into a different theme:

| Group | Default link | Line marker | Meaning |
|---|---|---|---|
| `WordPreyTarget` | `Search` | `◉` | target cell and persistent right-edge badge |
| `WordPreyDone` | `Comment` | – | cleared cells |
| `WordPreyFlash` | `IncSearch` | `⏳` | countdown and new-target blink |
| `WordPreyHint` | `IncSearch` | `▲` / `▼` | off-screen direction & distance badge |

Override any of them with `hl = { WordPreyTarget = { fg = "#000000", bg = "#ffaa00" } }`.

## Options

Defaults shown.

```lua
require("word-prey").setup({
  targets = "auto",         -- "auto" (20/30/40/50/60 by stars) or a fixed number
  reward_ratio = 0,         -- optional share of time-bonus targets (0 = disabled)
  bomb_ratio = 0,           -- optional share of time-penalty targets (0 = disabled)
  reward_ms = 5000,         -- time subtracted per reward when reward_ratio > 0
  bomb_ms = 10000,          -- time added per bomb when bomb_ratio > 0
  visibility = "always",    -- "always" | "near" (±N lines) | "pulse"
  visibility_range = 100,   -- lines, for "near"
  edge_arrows = true,       -- show ▲/▼ + distance + progress when the target is off-screen
  pulse_on_ms = 200,        -- "pulse": how long the target stays lit
  pulse_off_ms = 400,       -- "pulse": how long it goes dark
  spawn_range = 25,         -- each target spawns within ±N lines of the previous one; 0 = anywhere
  flash_ms = 1200,          -- how long a new target blinks (0 = no blink)
  countdown = 3,            -- seconds before the first run (0 = skip)
  show_done = true,         -- leave a dim mark on cleared cells
  max_lines = 20000,        -- refuse to start above this many lines
  max_line_width = 20000,   -- refuse to start if any line is wider than this (display columns)
  max_cells = 1000000,      -- refuse to start above this many display cells in the whole file
  difficulty = "off",       -- "off" | "auto" | "code" | "en": star profile
  hl = {},                  -- override any WordPrey* highlight group
})
```

## How it works

The document is the map. Coordinates are `{row, dcol}` where `dcol` is a
**display** column, not a byte column, so a CJK character occupies two cells and
a tab follows `'tabstop'` / `'vartabstop'`. Everything is drawn with extmarks:
the plugin never writes to your buffer and never moves your cursor.

Targets are **sampled from the document by seed**: rows are built lazily, only for the rows that
get sampled, and the same seed always yields the same sequence, which makes runs reproducible.
The opening target prefers the visible window.

The grid is a snapshot taken when a run starts. If the document changes
underneath it (`x`, `dd`, `p`, `u`, `:e!`), the run stops and tells you why —
rather than hunting a coordinate that no longer exists. Changing `'tabstop'`,
`'vartabstop'` or `'ambiwidth'` also stops the run, because those options change
the display-column mapping.

Files over `max_lines`, lines wider than `max_line_width`, or a document whose display
cells exceed `max_cells` are refused before a run starts.

## Health

```
:checkhealth word-prey
```

## License

MIT
