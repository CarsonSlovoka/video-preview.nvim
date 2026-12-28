-- Real FFmpeg and mpv processes, in-memory terminal transport, silent audio output.
local api, uv = vim.api, vim.uv
vim.opt.runtimepath:prepend(uv.cwd())
vim.cmd.runtime('plugin/video-preview.lua')
local m = require('video-preview')
local movie = vim.fs.abspath(assert(arg[1], '請提供有聲影片'))
local song = vim.fs.abspath(assert(arg[2], '請提供純音訊檔'))
local original = api.nvim_get_current_buf()
local errors, children, images, mpvs = {}, {}, {}, 0
local spawn = uv.spawn
uv.spawn = function(exe, opts, done)
  if exe == 'mpv' then
    mpvs = mpvs + 1
    table.insert(opts.args, 1, '--ao=null')
    assert(vim.tbl_contains(opts.args, '--cache-on-disk=no'))
    assert(vim.tbl_contains(opts.args, '--input-ipc-client=fd://3'))
  elseif exe == 'ffmpeg' then
    assert(opts.args[#opts.args] == 'pipe:1')
  end
  local handle, pid
  handle, pid = spawn(exe, opts, function(...)
    children[pid] = nil
    done(...)
  end)
  if handle then children[pid] = exe end
  return handle, pid
end
local function count(exe)
  local n = 0
  for _, name in pairs(children) do if name == exe then n = n + 1 end end
  return n
end
local set, del = vim.ui.img.set, vim.ui.img.del
api.nvim_ui_send = function() end
vim.ui.img.set = function(data, opts)
  local id = set(data, opts)
  images[id] = opts
  return id
end
vim.ui.img.del = function(id)
  images[id] = nil
  return del(id)
end
vim.notify = function(msg) errors[#errors + 1] = msg end
local function wait(test, label)
  local ok = vim.wait(6000, function() return #errors > 0 or test() end, 5)
  assert(ok and #errors == 0, label .. vim.inspect({ errors, m.list(), children, images }))
end
local function clean()
  wait(function() return #m.list() == 0 and not next(children) and not next(images) end, 'cleanup')
end
local function launch(cmd, path)
  vim.cmd(cmd .. ' ' .. vim.fn.fnameescape(path))
  local b = api.nvim_get_current_buf()
  assert(m.status(b) and vim.fn.buflisted(b) == 1 and vim.bo[b].buftype == 'nofile')
  assert(not vim.bo[b].swapfile and not vim.bo[b].undofile and vim.bo[b].bufhidden == 'hide')
  assert(vim.fn.execute('ls'):find('preview://' .. b .. '/', 1, true))
  return b
end
local function go(b) vim.cmd('buffer ' .. b) end
local function playing(b)
  local s = m.status(b)
  return s and not s.paused and s.position > 0.05
end
assert(not pcall(m.setup, { lifecycle = 'typo' }))
assert(not pcall(m.setup, { display = 'unknown' }))
assert(not pcall(m.setup, { background = { audio = 'audio' } }))
m.setup({ check_terminal = false })
local a = launch('VideoPreviewAudio', movie)
wait(function() return playing(a) and next(images) end, 'initial movie')
local b = launch('AudioPreview', song)
wait(function()
  return playing(b) and m.status(a).hidden and not next(images)
      and count('mpv') == 2 and count('ffmpeg') == 0
end, 'video decoder suspended')
local time, sound = m.status(a).position, m.status(b).position
wait(function() return m.status(a).position > time + 0.2 and m.status(b).position > sound + 0.2 end,
  'both background clocks')
vim.cmd('VideoPreviewToggle ' .. b)
assert(m.status(b).paused and not m.status(a).paused)
m.volume(-10, b)
assert(m.status(b).audio.volume == 70 and m.status(a).audio.volume == 80)
go(a)
wait(function() return next(images) and m.status(a).decoding and m.status(a).position >= time end, 'resume')
assert(mpvs == 2 and m.status(b).hidden)
local c = launch('vertical VideoPreviewSilent', movie)
assert(a ~= c and #m.list() == 3)
wait(function() return playing(c) and vim.tbl_count(images) == 2 end, 'parallel splits')
local boxes = vim.tbl_values(images)
assert(boxes[1].col ~= boxes[2].col)
vim.cmd('wincmd w')
vim.wait(100)
assert(not m.status(a).hidden and not m.status(c).hidden)
vim.cmd('vsplit')
wait(function() return #m.status(a).wins == 2 and vim.tbl_count(images) == 3 end, 'duplicate view')
vim.cmd('q')
wait(function() return #m.status(a).wins == 1 and vim.tbl_count(images) == 2 end, 'one view left')
vim.cmd('q')
wait(function() return not m.status(a) and vim.fn.buflisted(a) == 0 and count('mpv') == 1 end, 'last q')
assert(m.status(c) and m.status(b))
vim.cmd('bd ' .. b)
wait(function() return not m.status(b) and count('mpv') == 0 end, 'background bd')
wait(function() return not api.nvim_buf_is_valid(b) end, 'no stale URI after bd')
assert(playing(c))
go(original)
wait(function() return m.status(c).hidden and count('ffmpeg') == 0 end, 'hidden silent movie')
time = m.status(c).position
wait(function() return m.status(c).position > time + 0.2 end, 'monotonic silent time')
m.seek(m.status(c).duration - m.status(c).position - 0.3, c)
wait(function() return m.status(c).ended end, 'background eof')
go(c)
wait(function() return next(images) and m.status(c).ended and not m.status(c).decoding end, 'last frame')
m.stop(c)
clean()
print('PASS multiple players, same path, duplicated splits, last :q, :bd, clocks and EOF')

m.setup({ check_terminal = false, lifecycle = 'buffer' })
local d = launch('horizontal VideoPreviewAudio', movie)
vim.cmd('q') -- Close before ffprobe completes.
wait(function() return playing(d) and m.status(d).hidden and count('ffmpeg') == 0 end, 'persistent q')
assert(vim.fn.buflisted(d) == 1 and api.nvim_buf_is_loaded(d))
vim.cmd('vertical sbuffer ' .. d)
wait(function() return next(images) and m.status(d).decoding end, 'restore after q')
vim.cmd('only')
vim.cmd('tab AudioPreview ' .. vim.fn.fnameescape(song))
local e = api.nvim_get_current_buf()
wait(function() return playing(e) and m.status(d).hidden and count('ffmpeg') == 0 end, 'tab')
vim.cmd('tabclose')
wait(function() return m.status(e).hidden and next(images) end, 'tab close')
vim.cmd('bwipeout ' .. e)
vim.cmd('bd ' .. d)
clean()
print('PASS persistent buffer, :sbuffer, :tab, :tabclose, :bwipeout and :bd')

m.setup({ display = 'float', check_terminal = false, background = { video = 'pause', audio = 'pause' } })
local f = launch('VideoPreviewSilent', movie)
assert(api.nvim_win_get_config(0).relative == 'editor')
wait(function() return playing(f) and next(images) end, 'float')
m.hide(f)
assert(m.status(f).paused and not next(images))
time = m.status(f).position
vim.wait(200)
assert(m.status(f).position == time)
m.show(f)
wait(function() return playing(f) and m.status(f).position > time and next(images) end, 'auto resume')
m.toggle(f)
m.hide(f)
m.show(f)
assert(m.status(f).paused)
vim.cmd('q')
clean()
local g = launch('AudioPreview', song)
wait(function() return playing(g) end, 'audio float')
m.hide(g)
assert(m.status(g).paused)
m.show(g)
wait(function() return playing(g) end, 'audio auto resume')
m.stop(g)
clean()
m.setup({ check_terminal = false, background = { video = 'continue' } })
local h = launch('VideoPreviewSilent', movie)
wait(function() return playing(h) end, 'continue')
m.hide(h)
wait(function() return m.status(h).hidden and m.status(h).decoding and not next(images) end, 'continue hidden')
for _ = 1, 4 do assert(m.open(movie)) end
vim.cmd('VideoPreviewStopAll')
clean()
print('PASS floats, auto pause, manual pause, continue, simultaneous probes and stop all')
