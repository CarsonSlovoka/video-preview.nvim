-- Run through python3 tests/relay.py with MediaMTX on PATH.
local uv, api = vim.uv, vim.api
vim.opt.runtimepath:prepend(uv.cwd())
vim.cmd.runtime('plugin/video-preview.lua')
local v = require('video-preview')
local src = require('video-preview.source')
local yt = require('video-preview.ytdlp')
local msg = require('video-preview.locales.en')
local errors, spawn, children = {}, uv.spawn, {}
api.nvim_ui_send = function() end
vim.notify = function(text) errors[#errors + 1] = text end
uv.spawn = function(exe, opts, callback)
  assert(exe ~= 'yt-dlp')
  if exe == 'mpv' then
    table.insert(opts.args, 1, '--ao=null')
    assert(vim.tbl_contains(opts.args, '--cache-on-disk=no'))
  else
    assert(not vim.tbl_contains(opts.args, '-ss'))
    if vim.tbl_contains(opts.args, arg[2]) then
      assert(vim.tbl_contains(opts.args, '-rtmp_live'))
      assert(vim.tbl_contains(opts.args, 'rtmp,tcp'))
      assert(not vim.tbl_contains(opts.args, '-timeout'))
    end
  end
  local proc, pid
  proc, pid = spawn(exe, opts, function(...)
    children[pid] = nil
    callback(...)
  end)
  if proc then
    children[pid] = vim.tbl_contains(opts.args, '0:a:0') and 'feeder' or exe
  end
  return proc, pid
end
local function wait(label, fn)
  local ok = vim.wait(17000, function() return #errors > 0 or fn(v.status()) end, 10)
  assert(ok and #errors == 0, label .. vim.inspect({ v.list(), children, errors }))
end
local function playing(st)
  return st.kind == 'video' and st.decoding and st.position > 0.3
      and st.audio.pts and st.audio.pts > 0.15
end
local function stop()
  v.stop_all()
  wait('stop', function(st) return not st and not next(children) end)
end
v.setup({
  language = 'en',
  check_terminal = false,
  audio = { enabled = true, fallback = false },
  network = { reconnect = { attempts = 2, delay = 150 }, ytdlp = { enabled = false } }
})
assert(not pcall(v.setup, { network = { rtsp_transport = 'http' } }))
assert(not src.new('rtsp://user:pass@localhost/cam', {}, src.defaults, msg))
assert(not src.new('rtmp://localhost/app/key', { source = 'site' }, src.defaults, msg))
assert(not src.new(arg[1], { live = false }, src.defaults, msg))
assert(not yt.parse({ url = arg[1] }, msg))
for _, case in ipairs({ { arg[1], 'rtsp', 'tcp' }, { arg[2], 'rtmp' }, { arg[1], 'rtsp', 'udp' } }) do
  local url, proto, transport = unpack(case)
  assert(src.extract('[cam](' .. url .. ')') == url)
  assert(v.open(url, { rtsp_transport = transport }))
  wait(proto, playing)
  local st = v.status()
  assert(not st.path and st.live and not st.duration and st.source.kind == 'direct')
  assert(st.source.protocol == proto and not vim.inspect(st):find('live/test'))
  if transport ~= 'udp' then
    local target = proto == 'rtmp' and 'feeder' or 'ffmpeg'
    assert(vim.tbl_contains(children, target))
    for pid, exe in pairs(children) do
      if exe == target then
        assert(uv.kill(pid, 'sigkill'))
        break
      end
    end
    wait('recover ' .. proto, function(a) return a.source.retries == 1 and playing(a) end)
  end
  stop()
  print('PASS ' .. proto .. ' ' .. (transport or 'tcp') .. ' video and audio')
end
vim.cmd('AudioPreview ' .. arg[1])
wait('RTSP audio', function(a) return a.kind == 'audio' and a.position > 0.2 and a.audio.pts end)
stop()
vim.cmd('AudioPreview ' .. arg[2])
wait('RTMP audio', function(a) return a.kind == 'audio' and a.position > 0.3 and a.audio.pts end)
v.toggle()
wait('paused RTMP audio', function(a) return a.paused and not next(children) end)
v.toggle()
wait('resume RTMP audio', function(a) return a.position > 0.25 and a.audio.pts end)
stop()
vim.cmd('VideoPreviewSilent ' .. arg[2])
wait('RTMP video', function(a) return a.position > 0.2 and not a.audio.enabled end)
stop()
print('PASS audio-only RTSP and RTMP, pause/rejoin, video-only RTMP, cleanup')
