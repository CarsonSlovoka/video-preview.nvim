-- Run through python3 tests/live.py. FFmpeg and mpv perform real network reads.
local api, uv = vim.api, vim.uv
vim.opt.runtimepath:prepend(uv.cwd())
vim.cmd.runtime('plugin/video-preview.lua')
local base = assert(vim.env.VP_LIVE_SERVER)
local v = require('video-preview')
local notices, children, spawn, args_seen = {}, {}, uv.spawn, {}
local msg = require('video-preview.locales.en')
vim.notify = function(text) notices[#notices + 1] = text end
api.nvim_ui_send = function() end
uv.spawn = function(exe, opts, cb)
  if exe == 'mpv' and not vim.tbl_contains(opts.args, '--list-options') then
    table.insert(opts.args, 1, '--ao=null')
    assert(vim.tbl_contains(opts.args, '--cache-on-disk=no'))
  end
  args_seen[exe] = opts.args
  local proc, pid
  proc, pid = spawn(exe, opts, function(...)
    children[pid] = nil
    cb(...)
  end)
  if proc then children[pid] = exe end
  return proc, pid
end
local function wait(label, fn)
  local ok = vim.wait(16000, function()
    return #notices > 0 or fn(v.status())
  end, 15)
  assert(ok and #notices == 0, label .. vim.inspect({ notices, v.list(), children }))
end
local function stop()
  v.stop_all()
  wait('cleanup', function(st) return not st and not next(children) end)
end
local function playing(st)
  return st.position > 0.25 and st.audio.pts and st.audio.pts > 0.1
end
local opts = {
  language = 'en',
  audio = { enabled = true, fallback = false },
  check_terminal = false,
  width = 160,
  height = 90,
  fps = 10,
  network = { reconnect = { delay = 75, attempts = 2 }, ytdlp = { executable = arg[1] } }
}
v.setup(opts)
for _, site in ipairs({ '/static.m3u8', '/vod.mpd', '/dash-page' }) do
  assert(v.open(base .. site, { source = site == '/dash-page' and 'site' or 'auto' }))
  wait(site, playing)
  local st = v.status()
  assert(not st.live and st.duration and st.duration >= 11, vim.inspect(st))
  assert(st.source.protocol == (site == '/static.m3u8' and 'hls' or 'dash'))
  assert(st.source.kind == (site == '/dash-page' and 'site' or 'direct'))
  assert(v.speed(1.5) == 1.5 and v.seek_to(6))
  wait('VOD seek', function(a) return a.position > 6.2 and a.audio.pts and a.audio.pts > 6 end)
  print('PASS VOD playback, 1.5x and seek ' .. site)
  stop()
end
vim.cmd('VideoPreviewAudio ' .. base .. '/master.m3u8?token=secret')
wait('live start', playing)
local st = v.status()
assert(st.live and st.source.live and st.source.protocol == 'hls' and not st.duration)
assert(st.source.selected == '180p' and vim.deep_equal(st.source.choices, { '180p', '90p' }))
assert(not vim.inspect(st):find('secret') and not api.nvim_buf_get_name(0):find('secret'))
assert(vim.tbl_contains(args_seen.ffmpeg, '0:2') and not vim.tbl_contains(args_seen.ffmpeg, '-ss'))
assert(not v.seek_to(5) and not v.seek(-1) and not v.speed(2) and not v.offset(50))
assert(#notices == 4 and notices[1]:find(msg.live_fixed, 1, true))
notices = {}
api.nvim_feedkeys('?', 'mx', false)
local help = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), '\n')
assert(help:find(msg.live_edge, 1, true) and not help:find(msg.key_seek_to, 1, true))
api.nvim_feedkeys('?', 'mx', false)
wait('manifest refresh', function(a) return playing(a) and a.position > 4 and a.audio.pts > 3.5 end)
v.toggle()
local pos = v.status().position
wait('paused transport', function(a) return a.paused and not next(children) end)
assert(v.status().position == pos and not v.status().decoding)
assert(v.source_quality('90p'))
assert(v.status().paused and not v.status().decoding)
v.toggle()
wait('resume', playing)
assert(v.status().source.selected == '90p' and vim.tbl_contains(args_seen.ffmpeg, '0:0'))
v.hide()
wait('live background', function(a) return a.hidden and not a.decoding and a.audio.pts and a.audio.pts > 0.6 end)
v.show()
wait('return live', playing)
v.volume(-10)
v.mute()
v.zoom(25)
wait('recrop', playing)
assert(v.status().audio.muted and v.status().audio.volume == 70)
v.restart()
wait('rejoin', playing)
assert(v.status().source.selected == '90p' and v.status().live)
for pid, exe in pairs(children) do if exe == 'ffmpeg' then assert(uv.kill(pid, 'sigkill')) end end
wait('reconnect', function(a) return a.source.retries == 1 and playing(a) and a.decoding end)
assert(not vim.tbl_contains(args_seen.ffmpeg, '-ss'))
stop()
print('PASS rolling HLS, quality, pause, resume, background, zoom, live restart and reconnect')
for _, mode in ipairs({ 'VideoPreviewAudio', 'AudioPreview', 'VideoPreviewSilent' }) do
  print('checking', mode)
  vim.cmd(mode .. ' ' .. base .. '/live-page')
  wait(mode, function(a) return a.position > 0.3 and (mode == 'VideoPreviewSilent' or playing(a)) end)
  local a = v.status()
  assert(a.live and a.source.kind == 'site' and not a.duration and a.speed == 1)
  assert(a.kind == (mode == 'AudioPreview' and 'audio' or 'video'))
  assert(a.audio.enabled == (mode ~= 'VideoPreviewSilent'))
  v.toggle()
  wait('site pause', function(b) return b.paused and not next(children) end)
  v.toggle()
  wait('site rejoin', function(b) return b.position > 0.2 end)
  stop()
end
print('PASS yt-dlp live metadata, audio, video and silent modes')
vim.cmd('VideoPreviewLive ' .. base .. '/rolling90.m3u8')
wait('explicit live', playing)
assert(v.status().live)
stop()
assert(v.open(base .. '/upcoming', { source = 'site' }))
assert(vim.wait(4000, function() return #notices > 0 end))
assert(not v.status() and notices[1]:find(msg.net_live, 1, true))
notices = {}
stop()
print('PASS forced live and upcoming broadcast error')

vim.cmd('VideoPreviewAudio ' .. base .. '/dynamic.mpd')
wait('dynamic DASH', function(a) return playing(a) and a.position > 3 and a.audio.pts > 2.5 end)
assert(v.status().live and v.status().source.protocol == 'dash' and not v.status().duration)
stop()
print('PASS dynamic DASH video and audio')
