-- Run from the extracted plugin root. Optional audio modes play through mpv.
-- nvim --clean -i NONE -l scripts/check-video.lua URL [seek-seconds] [av|audio]
local url, mode = arg[1], arg[3] or 'video'
local target = tonumber(arg[2] or '0')
if not url or not url:lower():match('^%a+://') or not target or target < 0 or target >= math.huge
    or (mode ~= 'video' and mode ~= 'av' and mode ~= 'audio') then
  print('Usage: nvim --clean -i NONE -l scripts/check-video.lua URL [seek-seconds] [av|audio]')
  vim.cmd('cquit 2')
end
vim.opt.runtimepath:prepend(vim.uv.cwd())
vim.api.nvim_ui_send = function() end
local video = require('video-preview')
local problem
vim.notify = function(text) problem = text end
local sound = mode ~= 'video'
video.setup({ check_terminal = false, language = 'zh_TW', audio = { fallback = false, cover = false } })
if sound then print('此模式會播放約 3 秒聲音，建議先調低系統音量') end
local ok, buf = video.open(url, { audio = sound, audio_only = mode == 'audio' })
local last
local function check(position)
  local played = false
  local done = vim.wait(360000, function()
    local state = video.status(buf)
    if problem or not state then return true end
    local src, audio = state.source, state.audio
    local report = ('state=%s selected=%s request_size=%s fallbacks=%d retries=%d'):format(
      src.state or (state.position > position and 'playing' or 'opening'), src.selected or '-',
      src.request_size or '-', src.fallbacks, src.retries)
    if src.protocol then report = report .. ' protocol=' .. src.protocol .. ' live=' .. tostring(state.live) end
    if sound then
      report = report .. (' audio_ready=%s audio_request_size=%s audio_fallbacks=%d'):format(
        tostring(audio.ready), src.audio_request_size or '-', src.audio_fallbacks)
    end
    if report ~= last then
      print(report)
      last = report
    end
    if state.kind == 'loading' then return false end
    if mode == 'av' and state.kind ~= 'video' then
      problem = '找不到影片軌'
      return true
    end
    if sound and audio.error then
      problem = audio.error
      return true
    end
    if sound and state.position > position + 8 and not audio.pts then
      problem = '未收到 mpv 音訊時間戳'
      return true
    end
    played = state.position > position + 0.1 and (not sound
      or (audio.ready and not audio.muted and audio.pts and audio.pts > position + 2.8))
    return played or state.ended
  end, 25)
  local state = video.status(buf)
  if not done or not state or problem or not played then return false end
  if sound then
    print(('PASS  %s  position=%.2fs  mpv_pts=%.2fs'):format(mode, state.position, state.audio.pts))
  else
    print(('PASS  FFmpeg  %.2fs'):format(state.position))
  end
  return true
end
ok = ok and check(0)
if ok and target > 0 then
  local duration = video.status(buf).duration
  if video.status(buf).live then
    print('SKIP  直播不使用跳轉測試')
  elseif duration and target + (sound and 2.8 or 0) >= duration then
    print('SKIP  指定位置的剩餘片長不足')
  else
    ok = video.seek_to(target, buf) and check(target)
  end
end
video.stop_all()
if not ok then
  print('FAIL  ' .. (problem or '未收到預期影音進度或等待逾時'))
  vim.cmd('cquit 1')
end
