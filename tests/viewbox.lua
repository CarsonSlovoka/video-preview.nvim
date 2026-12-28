-- nvim --clean -i NONE -l tests/viewbox.lua demo.mov
local api, uv = vim.api, vim.uv
vim.opt.runtimepath:prepend(uv.cwd())
vim.cmd.runtime('plugin/video-preview.lua')
local video = require('video-preview')
local movie = vim.fs.abspath(assert(arg[1], '請提供有聲影片'))
local count, audio, errors, frames = 0, 0, {}, 0
local spawn, set = uv.spawn, vim.ui.img.set
uv.spawn = function(exe, opts, done)
  if exe == 'ffmpeg' then count = count + 1 end
  if exe == 'mpv' then
    audio = audio + 1
    table.insert(opts.args, 1, '--ao=null')
  end
  return spawn(exe, opts, done)
end
api.nvim_ui_send = function() end
vim.ui.img.set = function(data, opts)
  if type(data) == 'string' then frames = frames + 1 end
  return set(data, opts)
end
vim.notify = function(msg) errors[#errors + 1] = msg end
local function wait(check)
  assert(vim.wait(6000, function() return #errors > 0 or check() end, 5) and #errors == 0,
    vim.inspect({ video.list(), errors }))
end
local function key(lhs)
  api.nvim_feedkeys(vim.keycode(lhs), 'mx', false)
  assert(vim.v.errmsg == '', vim.v.errmsg)
end
local function expect(x, y, zoom, buf)
  local s = video.status(buf)
  assert(s.zoom == zoom and s.viewbox.x == x and s.viewbox.y == y, vim.inspect(s))
  return s
end
local function settled()
  wait(function() return not video.status().decoding end)
end

for _, bad in ipairs({ false, { x = -1 }, { y = 101 }, { step = 0 }, { step = 101 }, { width = 3 } }) do
  assert(not pcall(video.setup, { viewbox = bad }))
end
video.setup({ check_terminal = false })
local ok, a = video.open(movie, { audio = true })
assert(ok)
wait(function() return frames > 1 and video.status().position > 0.1 end)
local n = count
key('<Right>')
expect(50, 50, 100)
assert(count == n)
vim.cmd('VideoPreviewViewBox 100 0 400')
assert(count == n + 1)
expect(100, 0, 400)
wait(function() return video.status().position > 0.6 end)
assert(audio == 1 and api.nvim_get_current_line():find('XY 100,0'))
key('<Space>')
local pos = video.status().position
n = count
key('<Right>')
key('<Up>')
assert(count == n)
key('3<Left>')
key('10<Down>')
settled()
assert(count == n + 2)
local s = expect(85, 50, 400)
assert(s.paused and s.position == pos)
s.viewbox.x = 1
expect(85, 50, 400)
key('<Home>')
settled()
expect(50, 50, 400)
key('i')
key('f')
local reply
vim.ui.input = function(opts, cb)
  assert(opts.default == '50 50 400')
  reply = cb
end
vim.cmd('VideoPreviewViewBox')
reply(nil)
expect(50, 50, 400)
vim.cmd('VideoPreviewViewBox')
reply('10.25 5 200')
settled()
key('<Esc>')
assert(expect(10.25, 5, 200).mode == 'clean')
n = count
for _, bad in ipairs({ '10', '10 20 extra', '0 0 1', '0 0 401', '0 0 100.1', '-5 0', '5 200', '5 5 100 1' }) do
  assert(not video.viewbox(bad) and #errors == 1)
  errors = {}
end
assert(count == n)
expect(10.25, 5, 200)
video.hide(a)
assert(video.pan(20, -10, a))
assert(count == n and expect(30.25, 0, 200, a).hidden)
video.show(a)
settled()
assert(count == n + 1 and expect(30.25, 0, 200).position == pos)
key('=')
settled()
expect(50, 50, 100)
assert(audio == 1)
print('PASS viewbox input, counts, edges, pause, continued audio, hide/show, fullscreen and reset')

video.setup({
  check_terminal = false,
  zoom = { initial = 250 },
  viewbox = { x = 10, y = 90, step = 2.5 },
  fullscreen = { preserve_zoom = false }
})
local _, b = video.open(movie)
wait(function() return video.status(b).position > 0 end)
key('<Space>')
expect(10, 90, 250)
key('<Up>')
settled()
expect(10, 87.5, 250)
key('f')
settled()
expect(50, 50, 100)
assert(video.viewbox({ x = 75, y = 25, zoom = 250 }))
settled()
key('f')
settled()
expect(10, 87.5, 250, b)
expect(50, 50, 100, a)
assert(video.seek_to(video.status(b).duration, b))
settled()
vim.cmd('VideoPreviewViewBox 0 100')
settled()
assert(expect(0, 100, 250).ended and video.status().paused)
video.stop_all()
assert(#errors == 0 and #video.list() == 0)
print('PASS per-player settings, independent fullscreen crop with equal zoom, EOF and cleanup')
