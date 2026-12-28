-- nvim --clean -i NONE -l tests/modes.lua demo.mov [audio-only.mp4]
-- Real FFmpeg/mpv and vim.ui.img, with the terminal transport intercepted.
local api, uv = vim.api, vim.uv
vim.opt.runtimepath:prepend(uv.cwd())
vim.cmd.runtime('plugin/video-preview.lua')
local video = require('video-preview')
local screen = require('video-preview.screen')
local PNG = require('video-preview.png')
local ratio
local movie = vim.fs.abspath(assert(arg[1], '請提供有聲影片'))
local original, edit = api.nvim_get_current_buf(), api.nvim_get_current_win()
local images, errors, starts = {}, {}, { ffmpeg = 0, mpv = 0 }
local spawn, set, del = uv.spawn, vim.ui.img.set, vim.ui.img.del
uv.spawn = function(exe, opts, done)
  if starts[exe] then starts[exe] = starts[exe] + 1 end
  if exe == 'mpv' then table.insert(opts.args, 1, '--ao=null') end
  return spawn(exe, opts, done)
end
api.nvim_ui_send = function() end
vim.ui.img.set = function(data, opts)
  if not ratio and type(data) == 'string' then
    local frame = assert(PNG.new(#data):take(data))
    ratio = frame.width / frame.height * video._get_config().cell_ratio
  end
  local id = set(data, opts)
  images[id] = opts
  return id
end
vim.ui.img.del = function(id)
  images[id] = nil
  return del(id)
end
vim.notify = function(message) table.insert(errors, message) end
local function wait(fn)
  assert(vim.wait(6000, function() return #errors > 0 or fn() end, 5) and #errors == 0,
    vim.inspect({ errors, video.list(), images }))
end
local function box()
  assert(vim.tbl_count(images) == 1, vim.inspect(images))
  return vim.tbl_values(images)[1]
end
-- Derive the expected rectangle from the actual decoded aspect ratio.
local function fits(win, top)
  local info = vim.fn.getwininfo(win)[1]
  local cols, rows = info.width - info.textoff, info.height - top
  local w = math.max(1, math.min(cols, math.floor(rows * ratio + 0.5)))
  local h = math.max(1, math.min(rows, math.floor(cols / ratio + 0.5)))
  local rect = box()
  return rect.width == w and rect.height == h
      and rect.row == info.winrow + top + math.floor((rows - h) / 2)
      and rect.col == info.wincol + info.textoff + math.floor((cols - w) / 2)
end
local function key(lhs)
  api.nvim_feedkeys(api.nvim_replace_termcodes(lhs, true, true, true), 'mx', false)
  assert(vim.v.errmsg == '', vim.v.errmsg)
end
local function overlay()
  for _, win in ipairs(api.nvim_list_wins()) do
    if screen.is_overlay(win) then
      local b = api.nvim_win_get_buf(win)
      return api.nvim_buf_get_lines(b, 0, 1, false)[1], win
    end
  end
end
local function mode(name, info)
  local s = video.status(0)
  assert(s.mode == name and s.show_info == info and s.fullscreen == (name == 'fullscreen'))
  assert((api.nvim_get_current_line() ~= '') == info)
  return s
end
local function clean()
  video.stop_all()
  wait(function() return #video.list() == 0 and not next(images) and #api.nvim_list_wins() == 1 end)
  assert(not overlay() and vim.o.cmdheight == 2 and vim.o.laststatus == 3 and vim.o.showtabline == 2)
  assert(vim.wo.number and vim.wo.cursorline and vim.wo.signcolumn == 'yes:2')
end

for _, bad in ipairs({
  { mode = 'typo' }, { show_info = 1 }, { fullscreen = false }, { fullscreen = { initial = 1 } },
  { fullscreen = { background = 'bad' } }, { fullscreen = { zindex = 0 } },
  { fullscreen = { zindex = 99 } }, { fullscreen = { typo = true } },
  { osd = { enabled = 1 } }, { osd = { position = 'somewhere' } }, { osd = { timeout = 0 } },
}) do assert(not pcall(video.setup, bad)) end
vim.o.cmdheight, vim.o.laststatus, vim.o.showtabline = 2, 3, 2
vim.o.number, vim.o.relativenumber, vim.o.cursorline = true, true, true
vim.o.signcolumn, vim.o.colorcolumn = 'yes:2', '80'
video.setup({ check_terminal = false, osd = { timeout = 220 } })
local ok, b = video.open(movie, { audio = true })
assert(ok)
wait(function() return video.status(b).position > 0.1 and next(images) end)
mode('normal', true)
local before = box()
assert(fits(edit, 1))
key('i')
mode('clean', false)
assert(not vim.wo.number and not vim.wo.relativenumber and not vim.wo.cursorline)
assert(vim.wo.colorcolumn == '' and vim.wo.signcolumn == 'no')
assert(fits(edit, 0))
local n, a = starts.ffmpeg, starts.mpv
key('f')
local f = mode('fullscreen', false)
local fw, fb = f.win, api.nvim_get_current_buf()
assert(f.buf == b and fb ~= b and vim.fn.buflisted(fb) == 0 and not vim.bo[fb].swapfile)
assert(#video.list() == 1 and vim.o.cmdheight == 0 and api.nvim_win_get_height(fw) == vim.o.lines)
assert(api.nvim_win_get_width(fw) == vim.o.columns and api.nvim_win_get_config(fw).border == 'none')
assert(box().zindex == 90 and fits(fw, 0))
wait(function() return video.status().position > f.position + 0.1 end)
key('<Space>')
local pos = video.status(b).position
local text, popup = overlay()
assert(text:find('暫停') and box().zindex == -1)
local w, h = box().width, box().height
vim.wait(120)
key('+')
assert(overlay():find('85%%') and video.status().audio.volume == 85)
vim.wait(120)
assert(overlay() and api.nvim_win_is_valid(popup) and box().width == w and box().height == h)
wait(function() return not overlay() end)
assert(box().zindex == 90 and not api.nvim_win_is_valid(popup))
key('i')
mode('fullscreen', true)
key('?')
local help = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), '\n')
assert(help:find('退出全螢幕') and help:find('顯示或隱藏播放資訊'))
wait(function() return not next(images) end)
key('<Esc>')
wait(function() return next(images) end)
mode('fullscreen', true)
key('<Esc>')
mode('clean', false)
assert(not api.nvim_buf_is_valid(fb) and api.nvim_get_current_win() == edit and vim.o.cmdheight == 2)
assert(video.status().paused and video.status().position == pos and starts.ffmpeg == n and starts.mpv == a)
vim.cmd('VideoPreviewMode normal')
mode('normal', true)
assert(vim.wo.number and vim.wo.relativenumber and vim.wo.cursorline and vim.wo.colorcolumn == '80')
assert(vim.deep_equal(before, box()))
print('PASS normal / clean / fullscreen, independent info, OSD renewal, help, uninterrupted playback')

key('i') -- Duplicate an already clean window. Both halves must restore.
vim.cmd.vsplit()
wait(function() return vim.tbl_count(images) == 2 end)
local origin = api.nvim_get_current_win()
mode('clean', false)
for _, win in ipairs(video.status().wins) do assert(not vim.wo[win].number) end
vim.cmd('VideoPreviewFullscreen')
mode('fullscreen', false)
local lines, cols = vim.o.lines, vim.o.columns
vim.o.lines, vim.o.columns = 36, 120
vim.cmd('doautocmd VimResized')
wait(function() return api.nvim_win_get_width(0) == 120 and fits(api.nvim_get_current_win(), 0) end)
assert(api.nvim_win_get_height(0) == 36)
vim.o.lines, vim.o.columns = lines, cols
vim.cmd('doautocmd VimResized')
wait(function() return api.nvim_win_get_width(0) == cols and fits(api.nvim_get_current_win(), 0) end)
key('f')
assert(api.nvim_get_current_win() == origin and vim.tbl_count(images) == 2)
mode('clean', false)
vim.cmd('VideoPreviewInfo')
for _, win in ipairs(video.status().wins) do assert(vim.wo[win].number) end
key('f')
local input = vim.ui.input
vim.ui.input = function(_, reply)
  assert(box().zindex == -1)
  reply('0:02')
end
key('t')
vim.ui.input = input
assert(overlay():find('00:02') and video.status().position == 2)
wait(function() return not video.status().decoding end)
key('J')
assert(overlay():find('解析度'))
wait(function() return not video.status().decoding end)
key('a')
assert(overlay():find('不透明度'))
wait(function() return not video.status().decoding end)
key('<lt>')
assert(overlay():find('縮放'))
key('m')
assert(overlay():find('靜音'))
vim.cmd.close()
wait(function() return video.status().mode == 'normal' and not overlay() end)
assert(vim.o.cmdheight == 2)
key('f')
vim.cmd.tabnew()
wait(function() return video.status(b).hidden and not next(images) end)
assert(vim.o.cmdheight == 2)
vim.cmd.tabclose()
wait(function() return vim.tbl_count(images) == 2 end)
assert(vim.o.cmdheight == 2)
vim.cmd.only()
vim.wait(30)
key('f')
key('<Esc>')
key('<Esc>')
assert(video.status(b).hidden and not next(images))
video.show(b)
mode('normal', true)
key('f')
key('q')
clean()
print('PASS duplicated views, resize, :close, tab change, Esc, hide/show and q')

video.setup({
  display = 'float',
  show_info = false,
  check_terminal = false,
  zoom = { initial = 75 },
  fullscreen = {
    initial = true,
    preserve_zoom = false,
    hide_cmdline = false,
    show_info = true,
    background = '#101820',
    zindex = 88
  },
  osd = { fullscreen_only = false, position = 'bottom_left' }
})
local _, c = video.open(movie)
wait(function() return next(images) end)
assert(mode('fullscreen', true).zoom == 100 and vim.o.cmdheight == 2 and box().zindex == 88)
assert(api.nvim_win_get_height(0) == vim.o.lines - 2)
video.exit_fullscreen(c)
assert(mode('clean', false).zoom == 75)
key('<Space>')
assert(overlay():find('暫停'))
local _, ow = overlay()
local info = vim.fn.getwininfo(api.nvim_get_current_win())[1]
local popup_info = vim.fn.getwininfo(ow)[1]
assert(popup_info.winrow == info.winrow + info.height and popup_info.wincol == info.wincol + 1)
key('i')
mode('normal', true)
assert(not overlay())
video.enter_fullscreen(c)
video.hide(c)
assert(video.status(c).hidden and video.status(c).mode == 'normal')
video.show(c)
mode('normal', true)
clean()
video.setup({ mode = 'fullscreen', check_terminal = false, osd = { enabled = false } })
edit, original = api.nvim_get_current_win(), api.nvim_get_current_buf()
local _, d = video.open(movie, { mode = 'clean', display = 'vsplit' })
wait(function() return next(images) end)
mode('clean', false)
assert(vim.wo[edit].number and api.nvim_win_get_buf(edit) == original)
key('f')
key('<Space>')
assert(not overlay())
vim.cmd('bd ' .. d)
wait(function() return not video.status(d) and vim.o.cmdheight == 2 end)
clean()
local _, e = video.open(movie, { fullscreen = true })
mode('fullscreen', false)
video.stop(e) -- Probe still pending.
clean()
if arg[2] then
  local _, song = video.open(arg[2])
  wait(function() return video.status(song).kind == 'audio' end)
  assert(video.status(song).mode == 'normal' and vim.o.cmdheight == 2)
  assert(not video.enter_fullscreen(song) and not video.toggle_info(song))
  clean()
end
print('PASS setup, per-open mode, floating player, zoom restoration, :bd, early stop and audio fallback')
