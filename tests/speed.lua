-- nvim --clean -i NONE -l tests/speed.lua demo.mov audio-only.mp4
local uv, api = vim.uv, vim.api
vim.opt.runtimepath:prepend(uv.cwd())
vim.cmd.runtime('plugin/video-preview.lua')
local v = require('video-preview')
local Audio = require('video-preview.audio')
local av, song = assert(arg[1]), assert(arg[2])
local spawn, message = uv.spawn, Audio.message
local mpv, ffmpeg, errors = 0, 0, {}
local current, reply
uv.spawn = function(exe, opt, cb)
  if exe == 'mpv' then
    mpv = mpv + 1
    table.insert(opt.args, 1, '--ao=null')
  elseif exe == 'ffmpeg' then
    ffmpeg = ffmpeg + 1
  end
  return spawn(exe, opt, cb)
end
Audio.message = function(self, msg, time)
  current = self
  if msg.request_id == 900000 then reply = msg.data end
  return message(self, msg, time)
end
api.nvim_ui_send = function() end
vim.notify = function(text) table.insert(errors, text) end
local function wait(fn)
  assert(vim.wait(6000, function() return #errors > 0 or fn(v.status()) end, 5)
    and #errors == 0, vim.inspect({ v.status(), errors }))
end
local function mpv_rate(rate)
  reply = nil
  current:send({ 'get_property', 'speed' }, 900000)
  wait(function() return reply ~= nil end)
  assert(math.abs(reply - rate) < 0.001, vim.inspect(reply))
end
local function key(lhs)
  api.nvim_feedkeys(vim.keycode(lhs), 'mx', false)
  assert(vim.v.errmsg == '', vim.v.errmsg)
end
local function measure(rate, buf)
  local function pos() return v.status(buf).position end
  vim.wait(200)
  local a, t = pos(), uv.hrtime()
  vim.wait(700)
  local observed = (pos() - a) * 1e9 / (uv.hrtime() - t)
  assert(math.abs(rate - observed) < 0.32, ('expected %g got %g'):format(rate, observed))
end

for _, opts in ipairs({ { min = 0 }, { max = 12 }, { initial = 0 }, { step = -1 }, { min = 2 } }) do
  assert(not pcall(v.setup, { speed = opts }))
end
v.setup({ check_terminal = false, width = 240, height = 136, speed = { initial = 1.5, step = 0.1 } })
assert(not v.open(av, { speed = 99 }))
assert(#errors == 1)
errors = {}
assert(v.open(av, { audio = true, speed = 1.25 }))
wait(function(s) return s and s.position > 0.2 and s.audio.pts end)
mpv_rate(1.25)
vim.cmd('VideoPreviewSpeed 2')
mpv_rate(2)
measure(2)
assert(math.abs(v.status().position - v.status().audio.pts) < 0.35)
key('<BS>')
mpv_rate(1)
key('2.')
assert(math.abs(v.status().speed - 1.2) < 0.001)
key(',')
mpv_rate(1.1)
local input = vim.ui.input
vim.ui.input = function(_, cb) cb('0.5x') end
key('s')
vim.ui.input = input
mpv_rate(0.5)
measure(0.5)
assert(mpv == 1 and ffmpeg == 1, 'rate change respawned a child')
v.toggle()
local pos = v.status().position
assert(v.speed(1.37) == 1.37)
mpv_rate(1.37)
assert(v.status().paused and v.status().position == pos)
assert(not v.speed('invalid') and v.status().speed == 1.37)
assert(#errors == 1)
errors = {}
assert(v.seek_to(1.5))
v.toggle()
wait(function(s) return s.position > 1.9 end)
mpv_rate(1.37)
v.stop_all()
print('PASS live mpv speed, sync, keys, command, prompt, pause, seek, no process restart')
local ok, b = v.open(av, { audio = false })
assert(ok)
wait(function(s) return s.position > 0.1 end)
measure(1.5)
v.speed(0.5)
measure(0.5)
v.hide()
v.speed(2, b)
measure(2, b)
assert(v.open(song, { audio_only = true, speed = 0.75 }))
wait(function(s) return s.position > 0.1 end)
mpv_rate(0.75)
v.speed(1.75)
mpv_rate(1.75)
measure(1.75)
assert(v.status(b).speed == 2)
v.stop_all()
print('PASS silent frame timing, hidden playback, audio-only and independent rates')
