-- Usage: nvim --clean -i NONE -l tests/controls.lua demo.mov audio-only.mp4
local api, uv = vim.api, vim.uv
vim.opt.runtimepath:prepend(uv.cwd())
vim.cmd.runtime('plugin/video-preview.lua')
local m = require('video-preview')
local controls = require('video-preview.controls')
local movie = vim.fs.abspath(assert(arg[1], '請提供有聲影片'))
local song = vim.fs.abspath(assert(arg[2], '請提供純音訊檔'))
local parse = controls.parse_time
assert(parse(' 90 ') == 90 and parse('0:01:30.5') == 90.5)
assert(parse('75:12') == 4512 and parse('2:05.25') == 125.25)
assert(parse('1:02:03') == 3723 and parse(3.5) == 3.5)
for _, bad in ipairs({ '-1', '', '1:', ':60', '01:60', '1:60:00', '1::0', '1:2.3:4', '2e3', 'abc', math.huge }) do
  assert(parse(bad) == nil)
end

local spawn, set, del = uv.spawn, vim.ui.img.set, vim.ui.img.del
local decoders, mpvs, active, errors, images = 0, 0, {}, {}, {}
local last, box
local PNG = require('video-preview.png')
uv.spawn = function(exe, opts, finish)
  if exe == 'mpv' then
    mpvs = mpvs + 1
    table.insert(opts.args, 1, '--ao=null')
  elseif exe == 'ffmpeg' then
    decoders = decoders + 1
    assert(opts.args[#opts.args] == 'pipe:1')
  end
  local job, pid
  job, pid = spawn(exe, opts, function(...)
    active[pid] = nil
    finish(...)
  end)
  if job then active[pid] = exe end
  return job, pid
end
api.nvim_ui_send = function() end
vim.ui.img.set = function(data, opts)
  if type(data) == 'string' then last = assert(PNG.new(16 * 1024 * 1024):take(data)) end
  local id = set(data, opts)
  images[id], box = true, opts
  return id
end
vim.ui.img.del = function(id)
  images[id] = nil
  return del(id)
end
vim.notify = function(msg) errors[#errors + 1] = msg end
local function wait(fn, label)
  local ok = vim.wait(6000, function() return #errors > 0 or fn() end, 5)
  assert(ok and #errors == 0, label .. vim.inspect({ errors, m.list(), active }))
end
local function key(k)
  api.nvim_feedkeys(api.nvim_replace_termcodes(k, true, true, true), 'mx', false)
end
local function help(close)
  local parent = api.nvim_get_current_buf()
  key('?')
  local b = api.nvim_get_current_buf()
  assert(parent ~= b and vim.fn.buflisted(b) == 0 and not vim.bo[b].swapfile)
  local lines = table.concat(api.nvim_buf_get_lines(b, 0, -1, false), '\n')
  assert(lines:find('跳到指定時間') and lines:find('顯示快捷鍵'))
  vim.wait(30)
  key(close)
  assert(not api.nvim_buf_is_valid(b) and api.nvim_get_current_buf() == parent)
  return lines
end
local function jump(value)
  local called
  vim.ui.input = function(_, callback)
    called = true
    callback(value)
  end
  key('t')
  assert(called)
end
local original = api.nvim_get_current_buf()
vim.o.signcolumn = 'yes:2'
m.setup({ check_terminal = false, seek = 3 })
local ok, a = m.open(movie, { audio = true })
assert(ok and vim.wo.signcolumn == 'no')
wait(function() return last and m.status(a).position > 0.1 end, 'movie')
assert(last.width == 640 and last.height == 360)
local guide = help('?')
assert(guide:find('倒退 3 秒') and guide:find('提高解碼解析度') and guide:find('聲音提前'))
wait(function() return next(images) end, 'after help')
vim.cmd('vsplit')
assert(vim.wo.signcolumn == 'no')
vim.cmd('buffer ' .. original)
assert(vim.wo.signcolumn == 'yes:2')
vim.cmd('close')
assert(vim.wo.signcolumn == 'no')
vim.wait(100)
key('<Space>')
local pos = m.status(a).position
local n, full = decoders, box
key('<lt>')
assert(m.status(a).zoom == 90 and box.width < full.width and box.height < full.height)
key('>')
assert(m.status(a).zoom == 100 and box.width == full.width)
key('<lt>')
key('=')
assert(m.status(a).zoom == 100 and decoders == n)
assert(m.zoom(-200, a) == 5 and box.width >= 1 and box.height >= 1)
assert(m.zoom(500, a) == 400)
wait(function() return not m.status(a).decoding end, 'center crop')
assert(box.width == full.width and box.height == full.height and box.col == full.col and box.row == full.row)
assert(m.status(a).paused and m.status(a).position == pos)
key('=')
wait(function() return not m.status(a).decoding end, 'full frame')
key('a')
wait(function() return not m.status(a).decoding end, 'alpha channel')
assert(m.status(a).alpha == 90 and last.png:byte(26) == 6 and m.status(a).position == pos)
key('A')
assert(m.status(a).alpha == 100)
assert(m.alpha(-200, a) == 0)
key('0')
wait(function() return not m.status(a).decoding end, 'alpha reset')
assert(m.status(a).alpha == 100 and last.png:byte(26) == 2 and mpvs == 1)
jump('00:00:03.5')
wait(function() return not m.status(a).decoding end, 'paused seek')
assert(m.status(a).paused and m.status(a).position == 3.5)
jump(nil)
jump('  ')
jump('1:60')
jump('999999')
assert(#errors == 2 and m.status(a).position == 3.5)
errors = {}
key('J')
wait(function() return last.width == 480 end, 'downsample')
assert(last.height == 270 and m.status(a).paused and m.status(a).position == 3.5)
key('K')
key('K')
wait(function() return last.width == 960 end, 'upsample')
assert(last.height == 540 and m.status(a).position == 3.5)
key('R')
wait(function() return last.width == 640 end, 'restore resolution')
vim.cmd('VideoPreviewSeek 0:01.25')
assert(m.status(a).position == 1.25 and m.status(a).paused)
key('<Space>')
wait(function() return m.status(a).audio.pts and m.status(a).position > 1.5 end, 'playing')
pos = m.status(a).audio.pts
key('J')
wait(function() return last.width == 480 and m.status(a).audio.pts and m.status(a).audio.pts > pos + 0.15 end,
  'same audio session')
assert(mpvs == 1 and not m.status(a).paused)
print('PASS signcolumn, video help, direct timestamp, input validation, real PNG dimensions and continuous audio')

local reply
vim.ui.input = function(_, cb) reply = cb end
key('t')
local _, b = m.open(movie, { audio = false })
wait(function() return m.status(b).position > 0.1 end, 'second player')
reply('5')
assert(m.status(a).position >= 5 and m.status(b).position < 5)
assert(m.status(b).width == 640 and m.status(a).width == 480)
guide = help('q')
assert(not guide:find('聲音提前') and not guide:find('切換靜音') and guide:find('放大畫面'))
key('t')
m.stop(b)
reply('2')
assert(not m.status(b) and m.status(a).position >= 5)
m.stop_all()
local _, c = m.open(song, { audio_only = true, display = 'float' })
wait(function() return m.status(c).position > 0 end, 'music')
assert(vim.wo.signcolumn == 'no')
guide = help('<Esc>')
assert(not guide:find('解碼解析度') and guide:find('切換靜音'))
key('<Space>')
jump('2.25')
assert(m.status(c).paused and m.status(c).position == 2.25)
key('K')
assert(not m.status(c).width and m.status(c).alpha == nil and m.alpha(-10, c) == nil)
key('?')
m.stop(c)
wait(function() return not next(active) and not next(images) and #api.nvim_list_wins() == 1 end, 'cleanup')
assert(vim.wo.signcolumn == 'yes:2')
print('PASS delayed input, buffer isolation, audio help, floating player and cleanup')
