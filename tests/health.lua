-- Run from the plugin root: nvim --clean -i NONE -l tests/health.lua
vim.opt.runtimepath:prepend(vim.uv.cwd())
local api = vim.api
local video = require('video-preview')
local img = vim.ui.img
local probe_count, mpv_version = 0, '0.40.0'
local paths = { ffmpeg = '/custom path/ffmpeg', ffprobe = '/custom path/ffprobe', mpv = '/custom path/mpv' }
local executable = vim.fn.executable
vim.fn.executable = function(name)
  if vim.tbl_contains(paths, name) then return 1 end
  return executable(name)
end
local exepath = vim.fn.exepath
vim.fn.exepath = function(exe)
  if vim.tbl_contains(paths, exe) then return exe end
  return exepath(exe)
end
local system = vim.system
vim.system = function(cmd, opts, ...)
  if cmd[1] == 'yt-dlp' or cmd[1] == 'node' then
    return {
      wait = function()
        return {
          code = 0,
          stdout = cmd[1] == 'node' and 'v24.0.0' or '2026.01.01',
          stderr = 'Optional libraries: yt_dlp_ejs-0.9.0'
        }
      end
    }
  end
  if not vim.tbl_contains(paths, cmd[1]) then return system(cmd, opts, ...) end
  assert(opts.clear_env and opts.env.FFREPORT == nil)
  local name = vim.fs.basename(cmd[1])
  if cmd[#cmd] == '-protocols' or cmd[#cmd] == '-demuxers' then
    local out = cmd[#cmd] == '-protocols' and 'Input: http https tls rtmp tcp'
        or ' D hls Apple HLS\n D rtsp RTSP input\n D dash Dynamic Adaptive Streaming over HTTP'
    return { wait = function() return { code = 0, stdout = out } end }
  end
  local audio = name == 'mpv'
  assert(cmd[#cmd] == (audio and '--version' or '-version'))
  local line = audio and 'mpv ' .. mpv_version or name .. ' version 7.1'
  return {
    wait = function(_, timeout)
      assert(timeout and timeout > 0)
      return { code = 0, stdout = line .. '\n' }
    end
  }
end

local function check()
  vim.cmd('checkhealth video-preview')
  local buf = api.nvim_get_current_buf()
  assert(vim.wait(5000, function() return vim.bo[buf].filetype == 'checkhealth' end))
  local text = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
  assert(text:find('video-preview.nvim', 1, true) and not text:find('Failed to run'), text)
  vim.cmd('bwipeout!')
  return function(s, expected)
    assert((text:find(s, 1, true) ~= nil) == (expected ~= false), s .. '\n' .. text)
  end
end

video.setup({ ffmpeg = paths.ffmpeg, ffprobe = paths.ffprobe, audio = { mpv = paths.mpv } })
local has = check()
has('ffmpeg 7.1（' .. paths.ffmpeg .. '）')
has('ffprobe 7.1')
for _, exe in ipairs({ paths.ffmpeg, paths.ffprobe }) do
  for _, format in ipairs({ 'HLS', 'DASH', 'RTSP', 'RTMP' }) do
    has(exe .. ' (' .. format .. ')')
  end
end
has('mpv 0.40.0')
has('yt-dlp 2026.01.01')
has('Node.js v24.0.0')
has('yt-dlp-ejs 0.9.0')
has('目前沒有連接 UI')
local uis = api.nvim_list_uis
api.nvim_list_uis = function() return { { stdout_tty = true } } end
img._supported = function(opts)
  probe_count = probe_count + 1
  assert(opts.timeout == 450)
  return true
end
mpv_version = '0.39.0'
has = check()
has('終端機支援 Kitty')
has('mpv 0.40 以上')
assert(probe_count == 1)
video.setup({ ffmpeg = '', ffprobe = false, check_terminal = false, audio = { mpv = '/missing/mpv' } })
has = check()
has('找不到 ffmpeg')
has('ffprobe = false')
has('找不到 ffprobe', false)
has('check_terminal = false')
has('找不到 mpv')
has(':VideoPreviewSilent')
assert(probe_count == 1)
video.setup({ ffmpeg = paths.ffmpeg, ffprobe = '/missing/ffprobe', audio = { mpv = paths.mpv } })
img._supported = function() error('probe failed') end
has = check()
has('找不到 ffprobe')
has('未能確認 Kitty')
img.set = nil
has = check()
has('缺少 vim.ui.img.set')
video.setup({
  ffmpeg = paths.ffmpeg,
  ffprobe = false,
  audio = { enabled = true, fallback = false, mpv = '/missing/mpv' }
})
has = check()
has('ERROR 找不到 mpv')
api.nvim_list_uis = uis
video.setup({
  language = 'en',
  ffmpeg = paths.ffmpeg,
  ffprobe = false,
  audio = { enabled = true, fallback = false, mpv = '/missing/mpv' }
})
has = check()
has('Video and media information')
has('ffmpeg 7.1 (' .. paths.ffmpeg .. ')')
has('Missing vim.ui.img.set')
has('ERROR Cannot find mpv')
has('找不到', false)
has('Audio')
assert(#video.list() == 0)
print('PASS :checkhealth video-preview, custom paths, missing tools, mpv versions and terminal probes')
