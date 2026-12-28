-- nvim --clean -i NONE -l tests/keymaps.lua demo.mov audio-only.mp4
local api, uv = vim.api, vim.uv
vim.opt.runtimepath:prepend(uv.cwd())
vim.cmd.runtime('plugin/video-preview.lua')
local video = require('video-preview')
local keymaps = require('video-preview.keymaps')
vim.g.mapleader, vim.g.maplocalleader = ' ', ','
local defaults = keymaps.resolve(video._get_config())
assert(vim.tbl_count(defaults) == 30)
assert(defaults.toggle.keys[1].lhs == '<Space>' and not defaults.toggle.keys[1].nowait)
assert(defaults.mute.keys[1].nowait and defaults.pan_right.keys[1].lhs == '<Right>')
video.setup({ keymaps = { toggle = 'p' } })
local old = video._get_config()
for _, bad in ipairs({
  { default_keymaps = 1 }, { keymaps = true }, { keymaps = 'p' },
  { keymaps = { typo = 'x' } }, { keymaps = { toggle = true } },
  { keymaps = { toggle = '' } }, { keymaps = { toggle = {} } },
  { keymaps = { toggle = { 1 } } }, { keymaps = { toggle = { 'p', false } } },
  { keymaps = { toggle = { [2] = 'x' } } }, { keymaps = { toggle = { x = 'p' } } },
  { keymaps = { toggle = 'x\ny' } }, { keymaps = { toggle = ('a'):rep(51) } },
  { keymaps = { toggle = { 'p', 'p' } } }, { keymaps = { mute = ' ' } },
  { keymaps = { mute = '<leader>' } }, { keymaps = { mute = '<C-[>' } },
  { keymaps = { mute = '\\' } }, { keymaps = { stop = '<S-a>' } },
  { keymaps = { toggle = '<leader>p', help = '<Space>p' } },
  { keymaps = { toggle = '<localleader>p', help = ',p' } },
  { keymaps = { toggle = '<C-i>', help = '<Tab>' } },
}) do
  assert(not pcall(video.setup, bad), vim.inspect(bad))
  assert(vim.deep_equal(video._get_config(), old))
end
local ok, err = pcall(video.setup, { keymaps = { toggle = 'm' } })
assert(not ok and err:find('toggle') and err:find('mute'))
video.setup({ keymaps = { toggle = 'm', mute = '<Space>' } })
assert(keymaps.resolve(video._get_config()).toggle.label == 'm')
video.setup({ default_keymaps = false, keymaps = { toggle = 'm' } })
assert(vim.tbl_count(keymaps.resolve(video._get_config())) == 1)
video.setup({ keymaps = false })
assert(not next(keymaps.resolve(video._get_config())))
video.setup()
assert(vim.deep_equal(defaults, keymaps.resolve(video._get_config())))
print('PASS defaults, swaps, named conflicts, aliases, invalid settings, atomic setup and reset')
if not arg[1] then return end

local movie, song = vim.fs.abspath(arg[1]), vim.fs.abspath(assert(arg[2]))
local errors, spawn = {}, uv.spawn
api.nvim_ui_send = function() end
uv.spawn = function(exe, opts, done)
  if exe == 'mpv' then table.insert(opts.args, 1, '--ao=null') end
  return spawn(exe, opts, done)
end
vim.notify = function(msg) errors[#errors + 1] = msg end
vim.o.columns, vim.o.lines = 145, 45
local function wait(fn)
  assert(vim.wait(5000, function() return #errors > 0 or fn() end, 10)
    and #errors == 0, vim.inspect({ errors, video.list() }))
end
local function press(lhs)
  api.nvim_feedkeys(vim.keycode(lhs), 'mx', false)
  assert(vim.v.errmsg == '', vim.v.errmsg)
end
local function hasmap(lhs)
  return vim.fn.maparg(lhs, 'n', false, true).buffer == 1
end
local function lines()
  return table.concat(api.nvim_buf_get_lines(0, 0, -1, false), '\n')
end
local function footer()
  local chunks = api.nvim_win_get_config(0).footer or {}
  local labels = {}
  for _, chunk in ipairs(chunks) do labels[#labels + 1] = chunk[1] end
  return table.concat(labels)
end
local function open(path, opts)
  local accepted, b = video.open(path, opts)
  assert(accepted)
  wait(function() return video.status(b).position > 0 end)
  return b
end
local editor = api.nvim_get_current_buf()
local config = {
  check_terminal = false,
  display = 'float',
  keymaps = {
    toggle = { 'p', '<F5>' },
    stop = { 'Q', '<C-q>' },
    escape = 'x',
    help = { 'H', '<F1>' },
    fullscreen = '<F11>',
    toggle_info = 'I',
    seek_to = 'T',
    mute = '<leader>m',
    restart = '<localleader>r',
    alpha_down = false,
    seek_backward = '<Left>',
    seek_forward = '<Right>',
    pan_left = 'h',
    pan_down = 'j',
    pan_up = 'k',
    pan_right = 'l',
  },
}
video.setup(config)
config.keymaps.toggle[1] = 'X'
local a = open(movie, { audio = true })
assert(not hasmap('<Space>') and not hasmap('m') and not hasmap('a') and not hasmap('?'))
assert(hasmap('p') and hasmap('<F5>') and hasmap('K') and hasmap(',r'))
assert(footer():find('p 暫停/繼續') and footer():find('H 快捷鍵') and footer():find('Q 關閉'))
assert(lines():find('H 快捷鍵'))
press('p')
assert(video.status().paused)
press('<Space>m')
assert(video.status().audio.muted and video.status().paused)
press('H')
assert(lines():find('p、<F5>', 1, true) and lines():find('H、<F1>', 1, true))
assert(not lines():find('降低不透明度') and lines():find('降低解碼解析度'))
assert(footer():find('H / x / Q', 1, true))
press('Q')
assert(video.status().buf == a and api.nvim_get_current_buf() == a)
press('>')
press('3l')
assert(video.status().viewbox.x == 65)
press('I')
assert(video.status().mode == 'clean' and footer() == '')
-- Future players use the new setup and leader. This one retains its snapshot.
video.setup({ check_terminal = false, keymaps = false })
vim.g.mapleader = ';'
press('<F11>')
assert(video.status().fullscreen and hasmap('<Space>m') and not hasmap(';m') and not hasmap('f'))
press('<Space>m')
assert(not video.status().audio.muted)
press('<F1>')
assert(lines():find('退出全螢幕') and not hasmap('q'))
press('x')
assert(video.status().fullscreen)
press('x')
assert(video.status().mode == 'clean')
press('<F5>')
assert(not video.status().paused)
press('Q')
assert(not video.status(a) and api.nvim_get_current_buf() == editor)
print('PASS aliases, partial overrides, help, footer, counts, modes and per-player isolation')

local b = open(movie, { display = 'float' })
assert(#api.nvim_buf_get_keymap(b, 'n') == 0 and footer() == '' and not lines():find('快捷鍵'))
vim.cmd('VideoPreviewToggle')
assert(video.status(b).paused)
video.enter_fullscreen(b)
assert(#api.nvim_buf_get_keymap(0, 'n') == 0)
video.exit_fullscreen(b)
video.stop(b)
video.setup({
  check_terminal = false,
  default_keymaps = false,
  keymaps = {
    help = 'H', toggle = 'p', stop = 'Q', seek_to = 'T',
  }
})
local c = open(song, { audio_only = true })
assert(#api.nvim_buf_get_keymap(c, 'n') == 4 and not hasmap('<Esc>'))
assert(lines():find('T 跳轉  ·  H 快捷鍵', 1, true))
press('p')
assert(video.status().paused)
press('H')
assert(not lines():find('切換靜音') and not lines():find('提高解碼解析度'))
assert(not hasmap('<Esc>') and not hasmap('?') and not hasmap('q'))
press('H')
press('Q')
assert(not video.status(c))
video.setup({ check_terminal = false, keymaps = { help = false, seek_to = false } })
local d = open(song, { audio_only = true, display = 'float' })
assert(not lines():find('快捷鍵') and not lines():find('跳轉'))
assert(not footer():find('快捷鍵') and not footer():find('跳轉'))
assert(not hasmap('?') and not hasmap('t') and hasmap('<Space>'))
video.stop(d)
assert(#errors == 0 and api.nvim_get_current_buf() == editor and not hasmap('p'))
print('PASS disabled mappings, command control, whitelist and audio hints')
