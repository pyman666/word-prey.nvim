# word-prey.nvim

[English](README.md) | **简体中文**

一个藏在你自己的文件里的 Vim 光标移动清图竞速游戏。

真实文档里会逐个点亮目标格，把光标精准落上去即可清掉并刷出下一个。把这一局的目标全部清完，
结算总用时——越短越好。你只能用正常的 Vim 操作去追 —— `12j`、`}`、`gg`、`G`、`/`、`f`、`t`、`Ctrl-d` ——
而在别人眼里，你只是在读一个文件。

**Word Prey** —— 文字游戏（word play），而猎物（prey）是一个字。

两个玩它的理由：

- **摸鱼摸得像在干活。** 棋盘就是真文件：不开新 buffer、不弹窗、不改一个字节，
  `:Prey hide` 一按就消失。
- **真的会变快。** 目标只占一格，`w` 只能把你送到附近；钉住它要靠
  `f` `t` `;` `|` `gm` `%` `H` `M` `L`。玩上几个小时，这些键就不用再想了。

## 状态

能玩。按种子生成目标序列、预设菜单、按难度抽目标数、行最右侧常驻进度提示、
屏幕外方向与行距提示、Markdown / conceal 语法标记自动避让、总用时结算、暂停与紧急隐藏均已落地。

## 依赖

- Neovim 0.13+
- 无外部依赖

## 安装

```lua
{
  "pyman666/word-prey.nvim",
  lazy = false,
  config = function()
    require("word-prey").setup({})
  end,
}
```

## 怎么玩

1. 打开任意一个真实文件，`:Prey` 开一局（也可以 `:Prey menu` 先选预设）。右侧倒数 3 秒（`⏳ 3` → `1`，可关），第一个目标一定落在当前可见屏幕内。
2. 屏幕上会以 `Search` 高亮点亮一个字符格，同时该行最右侧常驻显示指示符与当前进度（如 `◉ 12/20`）。
3. 把光标落到目标所在的那一格就算踩中。新目标出现时会先闪烁一下；它生成在上一个目标的 ±25 行内（`spawn_range`），并自动跳过被隐藏或渲染覆盖的语法标记（如 Markdown 的 ` ``` ` 围栏、隐藏链接 URL、表格竖线等）。
4. 目标跳出当前可见屏幕时：当前光标所在行的最右侧会亮起方向、距光标精确行数与进度（如 `▲ 18L · 12/20` / `▼ 18L · 12/20`），直接按 `18k` / `18j` 即可落到目标所在行。
5. 全部清完 → 结算总用时与按键数。`:Prey status` 可查看进度和当前目标行列坐标。

默认一局 20–60 个目标（由文件难度决定），玩完一般几分钟。

## 命令

| 命令 | 说明 |
|---|---|
| `:Prey` | 在当前文件开一局（等于 `:Prey start`） |
| `:Prey start` | 在当前文件开一局 |
| `:Prey menu` | 选 Easy / Normal / Intense，倒数后开始本局 |
| `:Prey stop` | 结束当前 buffer 的局并清掉标记 |
| `:Prey pause` / `:Prey resume` | 暂停 / 继续当前局 |
| `:Prey hide` | 紧急隐藏：停掉所有活动局并清场；已结束的局保留成绩 |
| `:Prey status` | 看当前局的状态 |
| `:Prey scan [code\|en]` | 评估当前文件难度（1–5 星）；`code` 加一星，`en` 减一星 |
| `:Prey difficulty [off\|auto\|code\|en]` | 开局时用哪种星级修正（决定目标数） |
| `:Prey help` | 列出所有子命令 |

## 按键

插件**不内置任何 keymap**，自己绑：

```lua
vim.keymap.set("n", "<leader>gh", "<Plug>(prey-hide)", { remap = true })
```

可用：`<Plug>(prey-start)`、`<Plug>(prey-stop)`、`<Plug>(prey-pause)`、
`<Plug>(prey-resume)`、`<Plug>(prey-hide)`。

## 状态栏

`require("word-prey").statusline()` 返回一段紧凑的 `罗盘 · 已清/总数 · 用时`
（如 `↑7L 12/40 1:23`），没在玩时返回空串。放进你现有的状态栏即可，例如 lualine：

```lua
require("lualine").setup({
  sections = { lualine_z = { require("word-prey").statusline } },
})
```

## 暂停

离开 buffer / 窗口或进入 Insert 模式时会自动暂停，回来后自动恢复；暂停期间不计时。
`:Prey pause` 是手动暂停，切 buffer 不会把它自动恢复。

## 难度

`:Prey scan` 根据文件规模、文本密度、CJK 宽度、标点和长行给出 1–5 星。
`targets = "auto"`（默认）时，星级决定一局的目标数：

| 星级 | 1 | 2 | 3 | 4 | 5 |
|---|---|---|---|---|---|
| 目标数 | 20 | 30 | 40 | 50 | 60 |

`:Prey difficulty code` / `en` 会把评级加减一星；`off` 用原始星级。
想固定目标数就设 `targets = 40` 之类的数字。

## 菜单

`:Prey menu` 打开一个小选择器，选完照常倒数再开始：

| 预设 | 目标数 | 可见性 |
|---|---|---|
| Easy | 20 | always |
| Normal | 40 | always |
| Intense | 60 | near（±80 行） |

预设只影响这一局，不改 `config.options`。裸 `:Prey` 不弹菜单，仍按配置直接开局。

## 目标颜色

高亮默认 link 到配色方案里的语义组，所以开局不会把屏幕变成另一套主题：

| 高亮组 | 默认 link | 行右侧标记 | 含义 |
|---|---|---|---|
| `WordPreyTarget` | `Search` | `◉` | 目标格与行最右侧常驻进度徽章 |
| `WordPreyDone` | `Comment` | – | 已踩过的痕迹 |
| `WordPreyFlash` | `IncSearch` | `⏳` | 倒计时与新目标出现时的闪烁 |
| `WordPreyHint` | `IncSearch` | `▲` / `▼` | 目标在屏幕外时的方向与行距徽章 |

用 `hl = { WordPreyTarget = { fg = "#000000", bg = "#ffaa00" } }` 覆盖任意一组。

## 配置

以下为默认值。

```lua
require("word-prey").setup({
  targets = "auto",         -- "auto"（按星级 20/30/40/50/60）或固定数字
  reward_ratio = 0,         -- 可选：奖励格比例（0 = 关闭）
  bomb_ratio = 0,           -- 可选：炸弹格比例（0 = 关闭）
  reward_ms = 5000,         -- 开启奖励时，踩中扣减多少总用时
  bomb_ms = 10000,          -- 开启炸弹时，踩中增加多少总用时
  visibility = "always",    -- "always" | "near"（光标 ±N 行内才亮） | "pulse"
  visibility_range = 100,   -- near 档的可见范围（行）
  edge_arrows = true,       -- 目标在视口外时显示 ▲/▼ + 距离 + 进度
  pulse_on_ms = 200,        -- pulse 档：亮多久
  pulse_off_ms = 400,       -- pulse 档：灭多久
  spawn_range = 25,         -- 下一个目标生成在上一个的 ±N 行内；0 = 全文件任意位置
  flash_ms = 1200,          -- 新目标出现时闪烁多久（0 = 不闪）
  countdown = 3,            -- 第一局开始前的倒数秒数（0 = 不倒数）
  show_done = true,         -- 踩过的目标留一个暗色痕迹
  max_lines = 20000,        -- 超过这个行数拒绝开局
  max_line_width = 20000,   -- 任意一行超过这个显示列数就拒绝开局
  max_cells = 1000000,      -- 全文件显示格总数超过这个值就拒绝开局
  difficulty = "off",       -- "off" | "auto" | "code" | "en"：星级修正
  hl = {},                  -- 覆盖任意 WordPrey* 高亮组
})
```

## 原理

文档就是地图。坐标是 `{row, dcol}`，其中 `dcol` 是**显示列**而不是字节列 ——
所以一个 CJK 字占 2 格、一个 tab 按 `'tabstop'` / `'vartabstop'` 展开。
所有东西都用 extmark 画：插件从不写入你的 Buffer，也从不移动你的光标。

目标从文档里**按 seed 抽样**：行是懒构建的，只展开抽到的行；同一个 seed 一定得到同一串目标，
方便复现和回放。第一个目标优先落在开局时的视口内。

网格是开局那一刻的快照。如果脚下的文档被改了（`x`、`dd`、`p`、`u`、`:e!`），
这一局会直接停下并告诉你原因 —— 而不是让你去追一个已经不存在的坐标。
改 `'tabstop'`、`'vartabstop'` 或 `'ambiwidth'` 也会停局，因为这些选项会改变显示列映射。

超过 `max_lines` 行、某行宽于 `max_line_width`、或全文件显示格总数超过 `max_cells`
的文件，会在开局前被拒绝。

## 体检

```
:checkhealth word-prey
```

## 许可

MIT
