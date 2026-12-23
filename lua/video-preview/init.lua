local decoder = require('video-preview.decoder')
local media = require('video-preview.media')
local Audio = require('video-preview.audio')
local view = require('video-preview.view')
local M = {}
local current
local defaults = {
  ffmpeg = 'ffmpeg',
  ffprobe = 'ffprobe',
  fps = 15,
  width = 640,
  height = 360,
  seek = 5,
  cell_ratio = 2,
  check_terminal = true,
  audio = {
    enabled = false,
    backend = 'mpv',
    mpv = 'mpv',
    volume = 80,
    muted = false,
    delay = 0,
    fallback = true,
    cover = true,
  },
}
local config = defaults

function M.setup(opts)
  opts = opts or {}
  for k in pairs(opts) do
    assert(defaults[k] ~= nil, 'video-preview 未知設定 ' .. tostring(k))
  end
  opts = vim.deepcopy(opts)
  if type(opts.audio) == 'boolean' then opts.audio = { enabled = opts.audio } end
  if opts.audio ~= nil then vim.validate('audio', opts.audio, 'table') end
  for k in pairs(opts.audio or {}) do
    assert(defaults.audio[k] ~= nil, 'video-preview 未知音訊設定 ' .. tostring(k))
  end
  local cfg = vim.tbl_deep_extend('force', defaults, opts)
  local a = cfg.audio
  assert(a.backend == 'mpv', '目前只支援 mpv')
  for _, key in ipairs({ 'enabled', 'muted', 'fallback', 'cover' }) do
    vim.validate('audio.' .. key, a[key], 'boolean')
  end
  vim.validate('audio.mpv', a.mpv, 'string')
  assert(type(a.volume) == 'number' and a.volume >= 0 and a.volume <= 100
    and a.volume % 1 == 0, '音量須為 0 至 100 的整數')
  assert(type(a.delay) == 'number' and math.abs(a.delay) <= 5000
    and a.delay % 1 == 0, '偏移須為正負 5000 毫秒內的整數')
  local function check(key, lo, hi, integer)
    local x = cfg[key]
    assert(type(x) == 'number' and x >= lo and x <= hi and (not integer or x % 1 == 0),
      ('video-preview %s 設定值不合法'):format(key))
  end
  check('fps', 1, 60, true)
  check('width', 16, 3840, true)
  check('height', 16, 3840, true)
  check('seek', 0.01, 86400)
  check('cell_ratio', 0.25, 8)
  vim.validate('ffmpeg', cfg.ffmpeg, 'string')
  if cfg.ffprobe ~= false then vim.validate('ffprobe', cfg.ffprobe, 'string') end
  vim.validate('check_terminal', cfg.check_terminal, 'boolean')
  config = cfg
end

local function warn(message)
  vim.notify('video-preview.nvim  ' .. tostring(message), vim.log.levels.ERROR)
  return false
end

local function cancel(s)
  -- Invalidate already scheduled callbacks, including a previous seek's EOF.
  s.serial = s.serial + 1
  if s.cancel then s.cancel() end
  s.cancel = nil
end

local function close(s, deferred)
  if not s or current ~= s then return end
  current = nil
  cancel(s)
  if s.audio then s.audio:close() end
  if s.probe then s.probe:close() end
  if s.cover_job then s.cover_job:close() end
  if s.tick then s.tick:close() end
  view.destroy(s, deferred)
end

function M.stop()
  close(current, false)
end

function M.hide()
  if current then view.leave(current) end
end

function M.show()
  if not current then return warn('目前沒有開啟的預覽') end
  view.focus(current)
  return true
end

-- mpv drives the audio-only timeline, even when the artwork is unavailable.
local function song(s, at, paused)
  s.ended, s.paused = false, paused
  s.pos = math.max(0, at)
  if s.duration and s.pos >= s.duration then
    s.pos, s.ended, s.paused = s.duration, true, true
    s.audio:hold()
  else
    s.audio:cue(s.pos, 0, paused)
  end
  view.status(s)
end

local function track_progress(s)
  -- Coalesce updates if the editor is busy. All UI work runs on the main loop.
  s.tick = assert(vim.uv.new_timer())
  local queued = false
  s.tick:start(0, 100, function()
    if queued then return end
    queued = true
    vim.schedule(function()
      queued = false
      if current ~= s or not s.audio or s.audio.closed then return end
      local a = s.audio
      s.duration = s.duration or a.duration
      if not s.paused and a.ready then
        -- eof-reached may precede the end of buffered sound. With keep-open,
        -- mpv sets pause only after the output device drains.
        if a.eof and a.device_paused and a.running then
          s.pos, s.paused, s.ended = s.duration or a.position or s.pos, true, true
          s.duration = s.duration or (s.pos > 0 and s.pos or nil)
          a:hold()
        elseif a.position then
          s.pos = math.max(0, math.min(a.position, s.duration or math.huge))
        end
      end
      view.status(s)
    end)
  end)
end

local function play(s, at, paused, keep_audio)
  if s.kind == 'loading' then
    s.pos, s.paused = math.max(0, at), paused
    return
  end
  if s.kind == 'audio' then return song(s, at, paused) end
  cancel(s)
  local serial = s.serial
  local limit = s.duration and math.max(0, s.duration - 1 / s.cfg.fps) or math.huge
  local target = math.max(0, math.min(at, limit))
  s.paused, s.ended, s.pos = paused, false, target
  local clock
  if s.audio then
    if paused then
      s.audio:hold()
    else
      if not keep_audio then s.audio:cue(target, s.delay) end
      clock = function(stamp)
        local t = s.audio and s.audio:clock()
        -- After a long UI stall, seek only FFmpeg. Leave mpv playing.
        if stamp and t and t - stamp > 1 and t < limit and
            (not s.resync or vim.uv.hrtime() - s.resync > 2e9) then
          s.resync = vim.uv.hrtime()
          play(s, t, false, true)
          return nil
        end
        return t
      end
    end
  end
  view.status(s)
  s.cancel = decoder.start(s.path, s.cfg, target, paused, function(frame, timestamp)
    if current ~= s or serial ~= s.serial then return end
    view.show(s, frame)
    s.pos, s.last = timestamp, timestamp
    view.status(s)
  end, function(problem, frames)
    if current ~= s or serial ~= s.serial then return end
    s.cancel = nil
    if problem or (frames == 0 and not s.frame) then
      close(s)
      warn(problem or '無法取得影格，請確認檔案含有可解碼的視訊軌')
      return
    end
    if frames == 0 then
      -- Unknown duration or a variable-rate gap at the very end.
      s.pos, s.ended, s.paused = s.last, true, true
    elseif not paused then
      s.pos, s.ended, s.paused = s.duration or s.last, true, true
      s.duration = s.duration or s.last
    end
    if s.ended and s.audio then s.audio:hold() end
    view.status(s)
  end, clock)
end

local function audio_error(s, reason)
  if current ~= s then return false end
  if s.audio then s.audio:close() end
  s.audio, s.audio_error = nil, reason
  if s.kind == 'audio' or not s.cfg.audio.fallback then
    close(s)
    return warn(reason)
  end
  if s.ended or s.paused then
    view.status(s)
  else
    play(s, s.pos, false)
  end
  return true
end

function M.toggle()
  local s = current
  if not s then return end
  if s.ended then
    play(s, 0, false)
  elseif s.paused then
    play(s, s.pos, false)
  elseif s.kind == 'audio' or (s.frame and s.last == s.pos) then
    cancel(s)
    if s.audio then s.audio:hold() end
    s.paused = true
    view.status(s)
  else
    play(s, s.pos, true)
  end
end

function M.seek(delta)
  if not current then return end
  assert(type(delta) == 'number' and math.abs(delta) < math.huge, '請指定秒數')
  play(current, current.pos + delta, current.paused)
end

function M.restart()
  if current then play(current, 0, false) end
end

function M.mute()
  local s = current
  if not s or not s.audio then return end
  s.muted = not s.muted
  s.audio:set('mute', s.muted)
  view.status(s)
end

function M.volume(delta)
  local s = current
  if not s or not s.audio then return end
  assert(type(delta) == 'number' and delta % 1 == 0, '音量增減須為整數')
  s.volume = math.max(0, math.min(100, s.volume + delta))
  s.audio:set('volume', s.volume)
  view.status(s)
end

-- Positive values delay the sound. mpv is audio-only, so adjust the seek
-- target and presentation clock together instead of using mpv's video sync.
function M.offset(delta)
  local s = current
  if not s or s.kind ~= 'video' or not s.audio then return end
  assert(delta == nil or (type(delta) == 'number' and delta % 1 == 0), '請指定整數毫秒')
  s.delay = delta and math.max(-5000, math.min(5000, s.delay + delta)) or 0
  if not s.paused then play(s, s.pos, false) else view.status(s) end
end

function M.status()
  local s = current
  if not s then return nil end
  return {
    path = s.path,
    position = s.pos,
    duration = s.duration,
    kind = s.kind,
    title = s.tags.title or s.name,
    artist = s.tags.artist,
    album = s.tags.album,
    cover = s.kind == 'audio' and s.id ~= nil,
    hidden = s.hidden,
    paused = s.paused,
    ended = s.ended,
    win = s.win,
    buf = s.buf,
    audio = {
      enabled = s.audio ~= nil,
      ready = s.audio ~= nil and s.audio.loaded == true,
      muted = s.muted,
      volume = s.volume,
      delay = s.delay,
      pts = s.audio and s.audio.pts or nil,
      error = s.audio_error,
    },
  }
end

local function graphics(s)
  if not vim.ui.img or not vim.ui.img.set or not vim.ui.img.del then return false end
  if not s.cfg.check_terminal or type(vim.ui.img._supported) ~= 'function' then return true end
  local ok, supported = pcall(vim.ui.img._supported, { timeout = 450 })
  return ok and supported
end

local function load_cover(s, index)
  if not index or not s.cfg.audio.cover or vim.fn.executable(s.cfg.ffmpeg) ~= 1 then return end
  if not graphics(s) or current ~= s then return end
  s.cover_job = media.cover(s.path, s.cfg, index, function(frame)
    if current ~= s then return end
    s.cover_job = nil
    if not frame then return end
    s.art = frame
    view.layout(s)
  end)
end

local function begin(s, info)
  local function fail(message)
    close(s)
    return warn(message)
  end
  info = info or {}
  s.tags, s.details = info.tags or {}, info.details
  local solo = s.force_audio or (info.audio and not info.video)
  if solo and s.override == false then
    return fail('檔案只有音軌，請使用 :AudioPreview 播放')
  end
  if solo and info.video and not info.audio then return fail('檔案沒有音軌') end
  if not solo then
    if vim.fn.executable(s.cfg.ffmpeg) ~= 1 then return fail('找不到 ' .. s.cfg.ffmpeg) end
    local supported = graphics(s)
    if current ~= s then return false end
    if not supported then return fail('影片需要支援 Kitty 圖形協定的終端機') end
  end
  s.kind = solo and 'audio' or 'video'
  if solo then
    s.duration = info.audio_duration or info.duration
  else
    s.duration = info.video_duration or info.duration
  end
  if solo then s.delay = 0 end
  view.layout(s)
  if solo or s.sound then
    if not solo and info.video and not info.audio then
      return audio_error(s, '影片沒有音軌')
    end
    local reason
    s.audio, reason = Audio.open(s.path, s.cfg.audio, function(message)
      audio_error(s, message)
    end, solo)
    if not s.audio then return audio_error(s, reason) end
  end
  play(s, s.pos, s.paused)
  if solo then
    track_progress(s)
    load_cover(s, info.cover)
  end
  return true
end

function M.open(path, opts)
  opts = opts or {}
  local sound = opts.audio
  if sound == nil then sound = config.audio.enabled end
  vim.validate('audio', sound, 'boolean')
  if opts.audio_only ~= nil then vim.validate('audio_only', opts.audio_only, 'boolean') end
  if vim.fn.has('nvim-0.13') == 0 then return warn('需要 Neovim 0.13 以上') end
  if (opts.audio_only or (sound and not config.audio.fallback))
      and vim.fn.executable(config.audio.mpv) ~= 1 then
    return warn('找不到 mpv')
  end
  if not path or path == '' then path = vim.api.nvim_buf_get_name(0) end
  if path == '' then return warn('請指定本機影片路徑') end
  path = vim.fs.abspath(path)
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= 'file' or vim.fn.filereadable(path) ~= 1 then
    return warn('找不到可讀取的本機檔案 ' .. path)
  end
  M.stop()
  local s = {
    path = path,
    name = vim.fs.basename(path):gsub('%c', ' '),
    pos = 0,
    cfg = config,
    serial = 0,
    kind = 'loading',
    tags = {},
    hidden = false,
    paused = false,
    ended = false,
    sound = sound,
    override = opts.audio,
    force_audio = opts.audio_only,
    muted = config.audio.muted,
    volume = config.audio.volume,
    delay = config.audio.delay,
  }
  current = s
  local ok, result = pcall(function()
    view.create(s, {
      ['<Space>'] = { M.toggle, '暫停或繼續播放' },
      h = { function() M.seek(-s.cfg.seek) end, '倒退' },
      l = { function() M.seek(s.cfg.seek) end, '快進' },
      r = { M.restart, '從頭播放' },
      ['<Esc>'] = { M.hide, '隱藏預覽並保留播放狀態' },
      q = { M.stop, '關閉影片預覽' },
      m = { M.mute, '切換靜音' },
      ['+'] = { function() M.volume(5) end, '音量增加 5%' },
      ['-'] = { function() M.volume(-5) end, '音量減少 5%' },
      ['['] = { function() M.offset(-50) end, '聲音提前 50 毫秒' },
      [']'] = { function() M.offset(50) end, '聲音延後 50 毫秒' },
      ['<Bslash>'] = { function() M.offset() end, '重設影音偏移' },
    }, function(deferred) close(s, deferred) end)
    s.probe = media.probe(path, s.cfg, function(info)
      if current ~= s then return end
      s.probe = nil
      local started, reason = pcall(begin, s, info)
      if not started then
        close(s)
        warn(reason)
      end
    end)
    if not s.probe then return begin(s) end
    return true
  end)
  if not ok then
    close(s)
    return warn(result)
  end
  return result
end

return M
