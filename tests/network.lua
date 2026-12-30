-- Run via python3 tests/network.py at the plugin root.
local api, uv = vim.api, vim.uv
vim.opt.runtimepath:prepend(uv.cwd())
vim.cmd.runtime('plugin/video-preview.lua')
local base = assert(vim.env.VP_TEST_SERVER)
local video = require('video-preview')
local src = require('video-preview.source')
local yt = require('video-preview.ytdlp')
local http = require('video-preview.http')
local msg = require('video-preview.locales.en')
local children, notices, launches = {}, {}, {}
local spawn = uv.spawn
local function has(args, x) assert(vim.tbl_contains(args, x), vim.inspect(args)) end
uv.spawn = function(exe, opts, done)
  local args = opts.args
  if exe == 'mpv' and vim.tbl_contains(args, '--list-options') then
    has(args, '--no-config')
  elseif exe == 'mpv' then
    if args[#args]:find('audio%-ranges') then
      has(args, '--stream-lavf-o=request_size=65536,short_seek_size=65536')
      if vim.env.VP_MPV_CURL == '1' then has(args, '--curl-max-request-size=65536') end
    end
    has(args, '--no-ytdl')
    has(args, '--cache-on-disk=no')
    has(args, '--demuxer-max-bytes=33554432')
    table.insert(args, 1, '--ao=null')
  elseif (exe == 'ffmpeg' or exe == vim.env.VP_RANGE_FFMPEG) and vim.tbl_contains(args, 'protocol=http') then
    has(args, '-h')
  elseif exe == 'ffprobe' or exe == 'ffmpeg' or exe == vim.env.VP_RANGE_FFMPEG then
    assert(vim.tbl_contains(args, 'http,https,tcp,tls')
      or vim.tbl_contains(args, 'http,https,tcp,tls,httpproxy'))
    if exe == 'ffmpeg' then assert(args[#args] == 'pipe:1') end
  end
  launches[exe] = (launches[exe] or 0) + 1
  local proc, pid
  proc, pid = spawn(exe, opts, function(...)
    children[pid] = nil
    done(...)
  end)
  if proc then children[pid] = exe end
  return proc, pid
end
api.nvim_ui_send = function() end
vim.notify = function(m) notices[#notices + 1] = m end
local function wait(fn, label)
  local ok = vim.wait(10000, function() return #notices > 0 or fn(video.status()) end, 10)
  assert(ok and #notices == 0, label .. vim.inspect({ video.list(), notices, children, launches }))
end
local function stop()
  video.stop_all()
  wait(function(s) return not s and not next(children) end, 'cleanup')
end
local opts = {
  language = 'en',
  check_terminal = false,
  audio = true,
  network = { reconnect = { attempts = 1, delay = 50 }, ytdlp = { executable = arg[1] } }
}
video.setup(opts)
for _, bad in ipairs({ { extra = true }, { timeout = -1 }, { cache = { max_bytes = 0 } },
  { ytdlp = { quality = '1080' } }, { ytdlp = { playlist = true } }, { reconnect = { attempts = 12 } } }) do
  assert(not pcall(video.setup, { network = bad }))
end
assert(video._get_config().network.ytdlp.executable == arg[1])
local net = video._get_config().network
assert(net.ytdlp.timeout == 60000 and net.timeout == 15000)
assert(not pcall(video.setup, { network = { ytdlp = { timeout = 99 } } }))
local argv = yt.args(net, base .. '/watch')
has(argv, '--print')
assert(not vim.tbl_contains(argv, '--dump-single-json'))
for _, url in ipairs({ 'https://youtube.com/watch?v=x&list=a', 'https://www.youtube.com/shorts/id',
  'https://youtu.be/id?t=2', 'https://m.youtube.com/watch?v=id' }) do
  assert(src.new(url, {}, net, msg).route == 'site')
end
assert(src.new('https://host.invalid/a.mp4?sig=x%2Fy', {}, net, msg).route == 'direct')
assert(src.new('https://host.invalid/watch', {}, net, msg).route == 'auto')
assert(not http.valid('file:///etc/hosts') and not http.valid('https://user:password@host/'))
assert(not http.valid('https://host/a\r\nx'))
assert(src.extract('中 [a](https://h/a(b)) and http://x', 10) == 'https://h/a(b)')
assert(src.extract('中 https://h/one and https://h/two', 31) == 'https://h/two')
assert(not src.extract('abc http://a', 1))
assert(select(2, yt.parse({ entries = {} }, msg)) == msg.net_playlist)
assert(select(2, yt.parse({ live_status = 'is_upcoming' }, msg)) == msg.net_live)
assert(yt.parse({ is_live = true, url = base .. '/live.m3u8' }, msg).live)
assert(not yt.parse({ live_status = 'was_live', url = base .. '/movie.mp4' }, msg).live)
assert(select(2, yt.parse({ url = 'file:///t' }, msg)) == msg.net_formats)
local cat = assert(yt.parse({
  formats = {
    { height = 360,  url = base .. '/1' }, { height = 720, url = base .. '/2' },
    { height = 1080, url = base .. '/3' }, { height = 2160, has_drm = true, url = base .. '/drm' },
    { height = 1440, protocol = 'http_dash_segments', url = base .. '/fragments' },
  }
}, msg))
assert(yt.select(cat, 'best').video.height == 1080 and yt.select(cat, 'worst').video.height == 360)
assert(yt.select(cat, '900p').video.height == 720 and yt.select(cat, '120p').video.height == 360)
local headers = http.stream('https://a', { Cookie = 'x', Origin = 'bad\nheader', Accept = 'a,b' }).headers
assert(vim.deep_equal(headers, { Accept = 'a,b' }))
video.setup({ network = { enabled = false } })
assert(not video.open(base .. '/movie.mp4') and not next(launches))
video.setup({ network = { ytdlp = { enabled = false } } })
assert(not video.open('https://youtu.be/example') and not next(launches))
notices = {}
video.setup(opts)
print('PASS URL extraction, restricted schemes, metadata filtering and configuration')
vim.cmd('VideoPreviewAudio ' .. base .. '/movie.mp4?token=secret%20test&n=2#frag')
wait(function(s) return s.audio.pts and s.position > 0.35 end, 'direct')
assert(not video.status().path and video.status().source.kind == 'direct')
assert(not vim.inspect(video.list()):find('secret') and not api.nvim_buf_get_name(0):find('secret'))
assert(not launches[arg[1]])
local nff, nmp = launches.ffmpeg, launches.mpv
assert(video.speed(1.5) == 1.5)
wait(function(v) return v.position > 0.8 and v.audio.pts > 0.6 end, 'online rate')
assert(nff == launches.ffmpeg and nmp == launches.mpv)
video.speed(1)
assert(video.seek_to('3.2'))
wait(function(s) return s.position > 3.4 and s.audio.pts > 3 end, 'seek')
video.hide()
wait(function(s) return s.hidden and s.position > 3.8 end, 'background')
video.show()
wait(function(s) return not s.hidden and s.position > 4.2 end, 'restore')
stop()
vim.cmd('VideoPreview ' .. base .. '/audio.mp4')
wait(function(s) return s.kind == 'audio' and s.position > 0.2 end, 'audio')
stop()
print('PASS real HTTP video, mpv clock, seeking, background, redaction and audio-only')
vim.cmd('VideoPreviewSilent ' .. base .. '/once.mp4')
wait(function(s) return s.position > 0.1 and not s.audio.enabled end, 'retry')
assert(video.status().source.retries == 1)
stop()
local url = base .. '/watch'
api.nvim_set_current_line('[Movie](' .. url .. ')')
api.nvim_win_set_cursor(0, { 1, 13 })
assert(video.open_under_cursor({ quality = '200p' }))
wait(function(s) return s.audio.pts and s.position > 0.2 end, 'extract')
local s = video.status()
assert(s.title == 'Loopback demo' and s.source.selected == '180p')
assert(vim.deep_equal(s.source.choices, { '360p', '180p' }))
video.toggle()
video.speed(1.25)
video.volume(-10)
video.mute()
assert(video.seek_to(2))
wait(function(v) return not v.decoding end, 'paused seek')
local menu = vim.ui.select
vim.ui.select = function(items, ui, done)
  assert(vim.deep_equal(items, { 'best', '360p', '180p', 'worst' }))
  assert(ui.format_item('360p'):find('15 fps'))
  done('360p')
end
api.nvim_feedkeys('S', 'mx', false)
vim.ui.select = menu
wait(function(v) return v.source.selected == '360p' and v.audio.ready and not v.decoding end, 'switch')
local changed = video.status()
assert(changed.speed == 1.25 and changed.paused and changed.position == 2 and changed.width == s.width)
assert(changed.audio.volume == 70 and changed.audio.muted)
video.toggle()
wait(function(v) return v.position > 2.2 end, 'resume')
assert(video.source_quality('worst'))
wait(function(v) return v.position > 2.7 and v.audio.pts and v.source.selected == '180p' end, 'switch running')
assert(launches[arg[1]] == 1)
-- Simulate a stalled video socket and a lost decoder. Verify the actual
-- audio clock freezes, then a fresh site resolution recovers the position.
local function decoder()
  for pid, exe in pairs(children) do
    if exe == 'ffmpeg' then return pid end
  end
end
local pid = assert(decoder())
assert(uv.kill(pid, 'sigstop'))
wait(function(v) return v.source.state == 'buffering' end, 'stall')
local frozen = video.status()
vim.wait(350)
assert(video.status().position == frozen.position and video.status().audio.pts == frozen.audio.pts)
assert(uv.kill(pid, 'sigcont'))
wait(function(v) return not v.source.state and v.position > frozen.position end, 'unfreeze')
local pos = video.status().position
assert(uv.kill(assert(decoder()), 'sigkill'))
wait(function(v) return launches[arg[1]] == 2 and v.position > pos + 0.2 and v.audio.pts end, 'recover')
assert(video.status().source.selected == '180p' and video.status().audio.muted)
assert(video.status().speed == 1.25)
print('PASS decoder stall pauses audio, recovery re-resolves while preserving time and quality')
stop()
local read = vim.fn.getreg
vim.fn.getreg = function(reg)
  assert(reg == '+')
  return url
end
local before = launches.ffmpeg
assert(video.open_clipboard({ audio_only = true, source = 'site' }))
vim.fn.getreg = read
wait(function(v) return v.kind == 'audio' and v.position > 0 and v.cover end, 'thumbnail')
assert(launches.ffmpeg == before + 1)
stop()
print('PASS temporary failure, split tracks, headers, thumbnail, cursor, clipboard and source switching')
assert(video.open(base .. '/slow', { source = 'site' }))
stop()
assert(video.open(base .. '/slow.mp4'))
stop()
video.setup({ language = 'en', check_terminal = false, network = { timeout = 250, reconnect = { enabled = false } } })
assert(video.open(base .. '/slow.mp4?token=secret'))
assert(vim.wait(3000, function() return #notices == 1 end))
assert(not video.status() and not notices[1]:find('secret'))
notices = {}
stop()
print('PASS cancellation during extraction and probing, timeout, process cleanup')
video.setup(opts)
assert(video.open(base .. '/long-film', { source = 'site', audio = false, speed = 1.5 }))
wait(function(s) return s.duration == 1592 and s.position > 0.1 end, 'long recording')
assert(video.seek_to('25:30'))
wait(function(s) return s.position > 1530.2 and s.speed == 1.5 end, 'late seek')
stop()
print('PASS 26:32 memory-only VOD at 1.5x and seek to 25:30')
local acat = assert(yt.parse({
  formats = {
    { url = base .. '/good',    language = 'zh', vcodec = 'none', acodec = 'aac' },
    { url = base .. '/foreign', language = 'fr', vcodec = 'none', acodec = 'aac' },
    { url = base .. '/bad',     language = 'zh', vcodec = 'none', acodec = 'opus' },
  }
}, msg))
local newer = assert(yt.alternative_audio(yt.select(acat, '720p')))
assert(newer.audio.url == base .. '/good' and not yt.alternative_audio(newer))
for _, solo in ipairs({ false, true }) do
  for _, name in ipairs({ 'audio-retry', 'combined-audio', 'long-audio' }) do
    local runs = launches[arg[1]]
    assert(video.open(base .. '/' .. name, { source = 'site', audio = true, audio_only = solo, speed = 1.5 }))
    wait(function(v) return v.audio.pts and v.audio.pts > 0.1 and v.position > 0.2 end, name)
    local st = video.status()
    assert(st.kind == (solo and 'audio' or 'video') and st.speed == 1.5)
    assert(st.audio.enabled and not st.audio.error and not vim.inspect(st):find('secret'))
    assert(st.source.fallbacks == 0 and launches[arg[1]] == runs + 1)
    if name == 'long-audio' and st.source.audio_request_size then
      assert(st.source.audio_request_size == 65536 and st.source.audio_fallbacks == 0)
    else
      assert(vim.env.VP_MPV_CURL ~= '1' or name ~= 'long-audio', 'mpv curl range failed')
      assert(st.source.audio_fallbacks == 1)
    end
    local pos = name == 'long-audio' and 1530 or 4
    assert(video.seek_to(pos))
    wait(function(v) return v.position > pos + 0.2 and v.audio.pts and v.audio.pts > pos end, 'audio seek ' .. name)
    print('PASS ' .. st.kind .. ' ' .. name .. ' at ' .. pos .. 's, audio fallbacks ' .. st.source.audio_fallbacks)
    stop()
  end
end
for _, name in ipairs({ 'audio-429', 'audio-blocked' }) do
  local runs = launches[arg[1]]
  assert(video.open(base .. '/' .. name, { source = 'site', audio = true }))
  assert(vim.wait(7000, function() return #notices > 0 end))
  local st = video.status()
  assert(st and st.audio.error and not st.audio.enabled and not notices[1]:find('secret'), vim.inspect(notices))
  assert(st.audio.error:find(name == 'audio-429' and '429' or '403'), st.audio.error)
  assert(launches[arg[1]] == runs + (name == 'audio-429' and 1 or 2))
  notices = {}
  wait(function(v) return v.position > 0.1 end, 'silent fallback')
  stop()
end
print('PASS classified audio HTTP 403/429, redaction and visible silent fallback')
local variants = assert(yt.parse({
  formats = {
    { height = 360,  url = base .. '/low' },
    { height = 720,  url = base .. '/list',  protocol = 'm3u8_native',                           downloader_options = { http_chunk_size = 65536 } },
    { height = 720,  url = base .. '/other' },
    { height = 720,  url = base .. '/top' },
    { height = 720,  url = base .. '/top',   downloader_options = { http_chunk_size = 10485760 } },
    { height = 1080, url = base .. '/higher' },
  }
}, msg))
local pair = yt.select(variants, '720p')
assert(pair.video.chunk_size == 4194304)
pair = assert(yt.alternative(pair))
assert(pair.video.hls and not pair.video.chunk_size)
pair = assert(yt.alternative(pair))
assert(pair.video.url == base .. '/other')
pair = assert(yt.alternative(pair))
assert(pair.video.height == 360 and not yt.alternative(pair))
local function retry_case(name, height)
  local start = launches[arg[1]]
  assert(video.open(base .. '/' .. name, { source = 'site', audio = true, speed = 1.5 }))
  wait(function(v) return v.audio.pts and v.position > 0.25 end, name)
  local st = video.status()
  assert(st.source.selected == height and st.source.quality == '720p' and st.speed == 1.5)
  assert(st.source.fallbacks == 1 and st.source.retries == 1 and launches[arg[1]] == start + 1)
  assert(not vim.inspect(st):find('secret'))
  assert(video.seek_to(4))
  wait(function(v) return v.position > 4.25 and v.audio.pts > 4 end, 'seek after 403')
  assert(video.status().source.fallbacks == 1)
  stop()
end
retry_case('same-height', '360p')
retry_case('lower-height', '180p')
print('PASS video 403 switches format, preserves audio, seek and rate, prefers same height')
local started = launches[arg[1]]
assert(video.open(base .. '/throttled', { source = 'site', audio = false }))
assert(vim.wait(4500, function() return #notices == 1 end))
assert(not video.status() and notices[1]:find('429') and launches[arg[1]] == started + 1, vim.inspect(notices))
notices = {}
stop()
print('PASS HTTP 429 does not rotate formats or retry')
local ff = vim.env.VP_RANGE_FFMPEG or 'ffmpeg'
local probe = vim.system({ ff, '-hide_banner', '-h', 'protocol=http' }):wait()
local capable = ((probe.stdout or '') .. (probe.stderr or '')):find('%s%-request_size%s')
video.setup(vim.tbl_extend('force', opts, { ffmpeg = ff }))
assert(video.open(base .. '/ranges', { source = 'site', audio = false }))
wait(function(v) return v.position > 1.1 end, 'read consecutive ranges')
local state = video.status().source
if capable then
  assert(state.request_size == 65536 and state.fallbacks == 0)
  print('PASS FFmpeg bounded reads across multiple HTTP ranges')
else
  assert(not state.request_size and state.fallbacks == 1)
  print('PASS legacy FFmpeg omits unsupported HTTP options and recovers via alternative')
end
assert(video.seek_to(7))
wait(function(v) return v.position > 7.25 end, 'range seek')
assert(video.status().source.fallbacks == state.fallbacks)
stop()
for _, case in ipairs({ { 'blocked-stream', msg.net_video_forbidden }, { 'slow', msg.net_extract_timeout }, { 'large-metadata', msg.net_size },
  { 'denied',         msg.net_refused } }) do
  video.setup({
    language = 'en',
    check_terminal = false,
    network = {
      reconnect = { enabled = false },
      ytdlp = { executable = arg[1], timeout = case[1] == 'slow' and 250 or 5000 }
    }
  })
  assert(video.open(base .. '/' .. case[1], { source = 'site', audio = false }))
  assert(vim.wait(6500, function() return #notices == 1 end))
  assert(not video.status() and notices[1]:find(case[2], 1, true) and not notices[1]:find('secret'),
    vim.inspect(notices))
  notices = {}
  stop()
end
print('PASS extractor timeout, oversized metadata and redacted 403 diagnostics')
if arg[2] ~= '' then
  opts.network.ytdlp.executable = arg[2]
  video.setup(opts)
  assert(video.open(base .. '/page'))
  wait(function(v) return v and v.audio.pts and v.position > 0.1 end, 'real yt-dlp')
  assert(video.status().source.kind == 'site')
  stop()
  print('PASS installed yt-dlp on loopback HTML5 page')
else
  print('SKIP real yt-dlp (optional)')
end
