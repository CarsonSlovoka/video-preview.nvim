-- Real mpv IPC and decoding with null audio output, no speaker required.
-- Run from the project root, passing a video with audio and a silent video.
local api, uv = vim.api, vim.uv
vim.opt.runtimepath:prepend(uv.cwd())
vim.cmd.runtime('plugin/video-preview.lua')
local av = vim.fs.abspath(assert(arg[1], '請提供含有音軌的影片'))
local silent = vim.fs.abspath(assert(arg[2], '請提供沒有音軌的影片'))
assert(vim.fn.executable('mpv') == 1 and vim.fn.executable('ffmpeg') == 1)
local video = require('video-preview')
local Audio = require('video-preview.audio')
local errors, children, count, frames = {}, {}, 0, 0
local audio, response
local spawn, send, message = uv.spawn, api.nvim_ui_send, Audio.message
local broken_output = false

-- Restrict test-only audio output flags to this child. Keep the real Unix FD,
-- JSON commands, seek replies, audio-pts, timers and FFmpeg pipe unchanged.
uv.spawn = function(exe, opts, on_exit)
  if exe == 'mpv' then
    count = count + 1
    assert(type(opts.stdio[4]) == 'number')
    assert(vim.tbl_contains(opts.args, '--input-ipc-client=fd://3'))
    assert(vim.tbl_contains(opts.args, '--cache-on-disk=no'))
    table.insert(opts.args, 1, broken_output and '--ao=invalid-test-driver' or '--ao=null')
  end
  local proc, pid
  proc, pid = spawn(exe, opts, function(...)
    children[pid] = nil
    on_exit(...)
  end)
  if proc then children[pid] = exe end
  return proc, pid
end
Audio.message = function(self, msg, t)
  audio = self
  if msg.request_id == 1000000 then response = msg end
  return message(self, msg, t)
end
api.nvim_ui_send = function(data)
  if data:find('a=p', 1, true) then frames = frames + 1 end
end
vim.notify = function(msg) errors[#errors + 1] = msg end

local function wait(check, label)
  local ok = vim.wait(7000, function() return #errors > 0 or check() end, 5)
  assert(ok and #errors == 0, label .. ' ' .. vim.inspect(video.status()) .. vim.inspect(errors))
end
local function get(key)
  response = nil
  audio:send({ 'get_property', key }, 1000000)
  wait(function() return response ~= nil end, key)
  assert(response.error == 'success', vim.inspect(response))
  return response.data
end
local function key(k)
  api.nvim_feedkeys(api.nvim_replace_termcodes(k, true, false, true), 'mx', false)
end
local function open(cmd, path)
  vim.cmd(cmd .. ' ' .. vim.fn.fnameescape(path))
end
local function rolling()
  wait(function()
    local s = video.status()
    return s and s.audio.pts and s.position > 0 and not s.paused
  end, 'playing audio')
end
local function clean()
  wait(function() return not next(children) end, 'child cleanup')
  assert(not video.status())
end
local function fallback()
  wait(function()
    local s = video.status()
    return s and s.audio.error and not s.audio.enabled and s.position > 0
  end, 'silent fallback')
  video.stop()
  clean()
end

assert(not pcall(video.setup, { audio = { volume = 101 } }))
assert(not pcall(video.setup, { audio = { delay = -5001 } }))
assert(not pcall(video.setup, { audio = { typo = true } }))
video.setup({ check_terminal = false })
open('VideoPreview', av)
wait(function() return frames > 0 end, 'default silent')
assert(count == 0 and not video.status().audio.enabled)
video.stop()
clean()
open('VideoPreviewAudio', av)
rolling()
assert(count == 1 and get('current-ao') == 'null')
local before, sent = video.status(), frames
vim.cmd('bn')
wait(function() return video.status().hidden end, 'bn')
assert(video.status().hidden and not get('pause'))
wait(function()
  local s = video.status()
  return s.position > before.position + 0.25 and s.audio.pts and s.audio.pts > before.audio.pts
end, 'background video and audio clocks')
assert(frames == sent)
vim.cmd('VideoPreviewShow')
wait(function() return frames > sent end, 'restore video')
assert(count == 1 and api.nvim_get_current_win() == before.win)
print('PASS background video with uninterrupted mpv and no hidden frame transfers')
assert(get('volume') == 80 and get('mute') == false)
key('m')
assert(get('mute') == true)
key('m')
assert(get('mute') == false)
key('+')
assert(get('volume') == 85)
key('-')
assert(get('volume') == 80)
video.volume(500)
assert(get('volume') == 100)
video.volume(-500)
assert(get('volume') == 0)
video.volume(80)
key('<Space>')
assert(get('pause') == true)
local at = video.status().position
local n = frames
key('l')
wait(function() return frames > n end, 'paused forward')
assert(math.abs(video.status().position - at - 5) < 0.001)
n = frames
key('h')
wait(function() return frames > n end, 'paused backward')
assert(math.abs(video.status().position - at) < 0.001)
assert(get('pause') == true)
key('[')
assert(video.status().audio.delay == -50)
key(']')
key(']')
assert(video.status().audio.delay == 50)
key('<Bslash>')
assert(video.status().audio.delay == 0)
key('<Space>')
rolling()
assert(not get('pause'))
key('l')
rolling()
assert(get('time-pos') > 5)
key('r')
rolling()
assert(get('time-pos') < 2)
print('PASS playback and audio keys and actual mpv pause, volume, mute and position')

-- Test the sign of each adjustment against the mpv clock, including the
-- initial silence needed when a positive offset exceeds the starting time.
video.offset(500)
key('r')
wait(function() return video.status().position >= 0.13 end, 'initial silence')
assert(get('pause'))
rolling()
wait(function() return video.status().position > 0.85 end, 'delayed audio')
local function check_sync(seconds)
  local v = video.status().position
  local a = get('audio-pts')
  assert(math.abs(v - a - seconds) < 0.20, ('video=%f audio=%f delay=%f'):format(v, a, seconds))
end
check_sync(0.5)
video.offset(-1000)
rolling()
check_sync(-0.5)
key('<Bslash>')
rolling()
check_sync(0)
for _ = 1, 4 do
  key('l')
  key('h')
  key('r')
end
rolling()
assert(count == 1)
assert(video.status().duration > 7, '請使用長度超過 7 秒的影片')
video.seek(100000)
wait(function() return video.status().ended end, 'end of stream')
assert(get('pause'))
key('<Space>')
rolling()
key('q')
clean()
print('PASS signed offsets, repeated seeks, EOF, replay, process cleanup')

video.setup({
  check_terminal = false,
  audio = {
    enabled = true, volume = 35, muted = true, volume_min = 30, volume_max = 145, volume_step = 7,
  }
})
open('VideoPreviewSilent', av)
wait(function() return video.status().position > 0 end, 'forced silent')
assert(count == 1)
video.stop()
clean()
open('VideoPreview', av)
rolling()
assert(get('volume') == 35 and get('mute'))
key('+')
assert(get('volume') == 42)
key('-')
key('-')
assert(get('volume') == 30 and get('mute'))
video.volume(111)
assert(get('volume') == 141)
key('+')
assert(get('volume') == 145 and video.status().audio.volume == 145)
video.volume(-999)
assert(get('volume') == 30)
print('PASS custom steps, lower bound, amplification above 130 and mute preservation')
audio.proc:kill('sigkill')
fallback()
open('VideoPreview', silent)
fallback()
broken_output = true
open('VideoPreview', av)
fallback()
broken_output = false
video.setup({ check_terminal = false, audio = { mpv = 'missing-mpv-for-test' } })
assert(video.open(av, { audio = true }))
fallback()
video.setup({ check_terminal = false, audio = { mpv = 'missing-mpv-for-test', fallback = false } })
assert(not video.open(av, { audio = true }))
assert(#errors == 1 and not video.status())
errors = {}
video.setup({ check_terminal = false, audio = true, display = 'split' })
assert(video.open(av))
video.stop()
clean()
assert(video.open(av))
rolling()
vim.cmd.close()
clean()
print('PASS explicit modes, no audio, bad device, missing or terminated mpv, strict mode and :close')
uv.spawn, api.nvim_ui_send, Audio.message = spawn, send, message
