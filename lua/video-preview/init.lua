local i18n = require('video-preview.i18n')
local keymaps = require('video-preview.keymaps')
local decoder = require('video-preview.decoder')
local media = require('video-preview.media')
local Audio = require('video-preview.audio')
local view = require('video-preview.view')
local controls = require('video-preview.controls')
local screen = require('video-preview.screen')
local clock = require('video-preview.player').clock
local source = require('video-preview.source')
local M = {}
local api, uv = vim.api, vim.uv
local players, sequence = {}, 0
local modes = { buffer = true, split = true, vsplit = true, tab = true, float = true }
local refresh, recover, load_network

---@class VideoPreview.OpenOptions
---@field rtsp_transport? 'tcp'|'udp' Override RTSP transport for this player
---@field live? boolean Override HTTP(S) detection. RTSP/RTMP always play live.
---@field speed? number Initial playback rate for this player
---@field language? string
---@field display? 'buffer'|'split'|'vsplit'|'tab'|'float'
---@field mode? 'normal'|'clean'|'fullscreen'
---@field fullscreen? boolean
---@field audio? boolean Override sound for this player
---@field audio_only? boolean Force mpv with no video decoder
---@field source? 'auto'|'site'|'direct' Override URL classification
---@field quality? string 'best', 'worst' or a height cap such as '720p'

---@class VideoPreview.Player
---@field tempo VideoPreview.Tempo Shared media clock for foreground and background
---@field buf integer Owner buffer (also when fullscreen)
---@field cfg table Private configuration snapshot
---@field msg table<string,string>
---@field path string Local path or private original URL
---@field net? VideoPreview.Source Absent for files
---@field kind 'loading'|'video'|'audio'
---@field pos number Seconds, reset on each live join and retained on VOD reconnects
---@field duration? number
---@field serial integer Decoder generation
---@field audio? VideoPreview.Audio
---@field probe? vim.SystemObj Resolver or ffprobe
---@field cover_job? vim.SystemObj
---@field cancel? fun() Current decoder teardown
---@field tick? uv.uv_timer_t
---@field views table<integer,VideoPreview.View> Placements indexed by window ID
---@field paused boolean
---@field ended boolean
---@field hidden boolean
---@field closed? boolean
---@field idle? boolean No foreground decoder
---@field frame? VideoPreview.Frame
---@field art? VideoPreview.Frame
---@field tags table<string,string>
---@field maps table<string,VideoPreview.Action>
---@field full? VideoPreview.Fullscreen
---@field osd? VideoPreview.Overlay
---@field win? integer Most recently active window
---@field float? integer
---@field help? integer
---@field order? integer Last focus sequence number
---@field display string
---@field base_mode 'normal'|'clean'
---@field saved table<integer,table> Window options to restore
---@field creating boolean
---@field hiding? boolean
---@field input? boolean Prompt above a fullscreen frame
---@field uri? string Public buffer name
---@field name string
---@field details? string
---@field width? integer Available terminal columns
---@field height? integer Available terminal rows
---@field art_rows? integer
---@field geometry? table
---@field layout? string Key for cached audio rows
---@field lines? string[]
---@field styles? string[]
---@field footer? string
---@field zoom integer
---@field alpha integer
---@field viewbox {x:number, y:number}
---@field levels {width:integer, height:integer}[]
---@field base_level integer
---@field level integer
---@field sound boolean
---@field override? boolean Explicit audio option
---@field force_audio? boolean
---@field audio_error? string
---@field volume integer
---@field muted boolean
---@field delay integer Audio offset in milliseconds
---@field last? number Timestamp of the last presented frame
---@field anchor_pos? number Background playback origin in seconds
---@field anchor_time? number Background origin in scaled media seconds
---@field resync? number Time of last catch-up in nanoseconds
---@field auto_paused? boolean Resume on next foreground transition

---@param buf integer
---@return VideoPreview.Player?
local function owner(buf)
  return players[buf] or screen.owner(buf)
end

local function check_mode(mode, msg)
  assert(mode == 'normal' or mode == 'clean' or mode == 'fullscreen',
    msg.invalid_mode)
  return mode
end

local function resolve(buf)
  if buf == 0 then buf = api.nvim_get_current_buf() end
  if buf ~= nil then return owner(buf) end
  local here = owner(api.nvim_get_current_buf())
  if here then return here end
  local recent
  for _, s in pairs(players) do
    if not recent or recent.order < s.order then recent = s end
  end
  return recent
end

local function touch(s)
  sequence = sequence + 1
  s.order = sequence
end

---@class VideoPreview.AudioOptions
---@field enabled? boolean
---@field backend? 'mpv'
---@field mpv? string
---@field volume? integer
---@field volume_min? integer
---@field volume_max? integer
---@field volume_step? integer
---@field muted? boolean
---@field delay? integer Milliseconds, positive to delay sound
---@field fallback? boolean
---@field cover? boolean

---@class VideoPreview.NetworkOptions
---@field rtsp_transport? 'tcp'|'udp'
---@field enabled? boolean
---@field timeout? integer Milliseconds
---@field cache? {enabled?:boolean, max_bytes?:integer}
---@field reconnect? {enabled?:boolean, attempts?:integer, delay?:integer}
---@field ytdlp? {enabled?:boolean, executable?:string, timeout?:integer, quality?:string, playlist?:false, thumbnail?:boolean}

---@class VideoPreview.SpeedOptions
---@field min? number Lowest rate, at least 0.1
---@field max? number Highest rate, at most 8
---@field initial? number Rate on open, default 1
---@field step? number Positive increment for a single key press

---@class VideoPreview.Options
---@field speed? VideoPreview.SpeedOptions
---@field language? string
---@field network? VideoPreview.NetworkOptions
---@field audio? boolean|VideoPreview.AudioOptions
---@field default_keymaps? boolean
---@field keymaps? false|table<string,string|string[]|false>
---@field mode? 'normal'|'clean'|'fullscreen'
---@field display? 'buffer'|'split'|'vsplit'|'tab'|'float'
---@field lifecycle? 'window'|'buffer'
---@field background? {video?:string, audio?:string}
---@field fullscreen? {initial?:boolean, show_info?:boolean, background?:string, preserve_zoom?:boolean, hide_cmdline?:boolean, zindex?:integer}
---@field osd? {enabled?:boolean, timeout?:integer, position?:string, fullscreen_only?:boolean}
---@field show_info? boolean
---@field ffmpeg? string
---@field ffprobe? string|false
---@field fps? integer
---@field width? integer
---@field height? integer
---@field max_width? integer
---@field max_height? integer
---@field zoom? {min?:integer, max?:integer, initial?:integer, step?:integer}
---@field viewbox? {x?:number, y?:number, step?:number}
---@field alpha? integer
---@field alpha_step? integer
---@field seek? number
---@field cell_ratio? number
---@field check_terminal? boolean

local defaults = {
  speed = { min = 0.25, max = 4, initial = 1, step = 0.25 },
  language = i18n.default,
  network = source.defaults,
  default_keymaps = true,
  keymaps = {},
  display = 'buffer',
  lifecycle = 'window',
  mode = 'normal',
  show_info = true,
  fullscreen = {
    initial = false,
    show_info = false,
    background = '#000000',
    preserve_zoom = true,
    hide_cmdline = true,
    zindex = 90,
  },
  osd = { enabled = true, timeout = 1500, position = 'top_right', fullscreen_only = true },
  background = { video = 'audio', audio = 'continue' },
  ffmpeg = 'ffmpeg',
  ffprobe = 'ffprobe',
  fps = 15,
  width = 640,
  height = 360,
  max_width = 7680,
  max_height = 4320,
  zoom = { min = 5, max = 400, step = 10, initial = 100 },
  viewbox = { x = 50, y = 50, step = 5 },
  alpha = 100,
  alpha_step = 10,
  seek = 5,
  cell_ratio = 2,
  check_terminal = true,
  audio = {
    enabled = false,
    backend = 'mpv',
    mpv = 'mpv',
    volume = 80,
    volume_min = 0,
    volume_max = 100,
    volume_step = 5,
    muted = false,
    delay = 0,
    fallback = true,
    cover = true,
  },
}
local config = defaults

-- Health checks must see the effective options without resetting setup().
function M._get_config()
  return vim.deepcopy(config)
end

---@param opts? VideoPreview.Options
function M.setup(opts)
  opts = opts or {}
  i18n.check_type(i18n.get(), 'setup()', opts, 'table')
  local language = i18n.resolve(opts.language)
  local msg = i18n.get(language)
  for k in pairs(opts) do
    assert(defaults[k] ~= nil, msg.unknown_option:format(tostring(k)))
  end
  opts = vim.deepcopy(opts)
  if type(opts.audio) == 'boolean' then opts.audio = { enabled = opts.audio } end
  for _, key in ipairs({ 'audio', 'speed', 'zoom', 'fullscreen', 'osd', 'viewbox' }) do
    if opts[key] ~= nil then i18n.check_type(msg, key, opts[key], 'table') end
    for k in pairs(opts[key] or {}) do
      assert(defaults[key][k] ~= nil, msg.unknown_option:format(key .. '.' .. tostring(k)))
    end
  end
  -- Unchanged nested tables are shared by tbl_deep_extend. Normalize only
  -- private copies so even a failed setup cannot change future defaults.
  local cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts)
  source.validate(cfg.network, msg)
  cfg.language = language
  i18n.check_type(msg, 'show_info', cfg.show_info, 'boolean')
  for _, key in ipairs({ 'initial', 'show_info', 'preserve_zoom', 'hide_cmdline' }) do
    i18n.check_type(msg, 'fullscreen.' .. key, cfg.fullscreen[key], 'boolean')
  end
  for _, key in ipairs({ 'enabled', 'fullscreen_only' }) do
    i18n.check_type(msg, 'osd.' .. key, cfg.osd[key], 'boolean')
  end
  local bg = cfg.fullscreen.background
  assert(type(bg) == 'string' and bg:match('^#%x%x%x%x%x%x$'), msg.invalid_bg)
  assert(vim.tbl_contains({ 'top_left', 'top_right', 'bottom_left', 'bottom_right' }, cfg.osd.position),
    msg.invalid_osd)
  if opts.mode == nil then
    cfg.mode = cfg.fullscreen.initial and 'fullscreen' or (cfg.show_info and 'normal' or 'clean')
  end
  check_mode(cfg.mode, msg)
  if cfg.mode ~= 'fullscreen' then cfg.show_info = cfg.mode == 'normal' end
  cfg.fullscreen.initial = cfg.mode == 'fullscreen'
  assert(modes[cfg.display], msg.invalid_display)
  assert(cfg.lifecycle == 'window' or cfg.lifecycle == 'buffer', msg.invalid_lifecycle)
  i18n.check_type(msg, 'background', cfg.background, 'table')
  for k, v in pairs(cfg.background) do
    assert(k == 'audio' or k == 'video', msg.unknown_option:format('background.' .. tostring(k)))
    assert(v == 'pause' or v == 'continue' or (k == 'video' and v == 'audio'), msg.invalid_policy)
  end
  local a = cfg.audio
  assert(a.backend == 'mpv', msg.invalid_backend)
  for _, key in ipairs({ 'enabled', 'muted', 'fallback', 'cover' }) do
    i18n.check_type(msg, 'audio.' .. key, a[key], 'boolean')
  end
  i18n.check_type(msg, 'audio.mpv', a.mpv, 'string')
  assert(type(a.delay) == 'number' and math.abs(a.delay) <= 5000
    and a.delay % 1 == 0, msg.invalid_delay)
  local function check(key, lo, hi, integer, group)
    local x = (group or cfg)[key]
    assert(type(x) == 'number' and x >= lo and x <= hi and (not integer or x % 1 == 0),
      msg.invalid_value:format(key))
  end
  check('zindex', 1, 98, true, cfg.fullscreen)
  check('timeout', 1, 2147483647, true, cfg.osd)
  check('volume_min', 0, 999, true, a)
  check('volume_max', 1, 1000, true, a)
  assert(a.volume_min < a.volume_max, msg.invalid_bounds)
  check('volume_step', 1, 1000, true, a)
  -- A custom range may exclude the default initial volume.
  if not opts.audio or opts.audio.volume == nil then
    a.volume = math.max(a.volume_min, math.min(a.volume_max, a.volume))
  end
  check('volume', a.volume_min, a.volume_max, true, a)
  local speed = cfg.speed
  for _, key in ipairs({ 'min', 'max', 'step', 'initial' }) do
    assert(type(speed[key]) == 'number', msg.speed_bounds)
  end
  assert(speed.min >= 0.1 and speed.min <= 1 and speed.max >= 1 and speed.max <= 8
    and speed.min < speed.max and speed.initial >= speed.min and speed.initial <= speed.max
    and speed.step >= 0.001 and speed.step <= 8, msg.speed_bounds)
  check('fps', 1, 60, true)
  check('max_width', 16, 7680, true)
  check('max_height', 16, 7680, true)
  assert(math.min(cfg.max_width, cfg.max_height) <= 4320, msg.invalid_size)
  check('width', 16, cfg.max_width, true)
  check('height', 16, cfg.max_height, true)
  check('min', 1, 100, true, cfg.zoom)
  check('max', 100, 400, true, cfg.zoom)
  check('initial', cfg.zoom.min, cfg.zoom.max, true, cfg.zoom)
  check('step', 1, 400, true, cfg.zoom)
  for _, key in ipairs({ 'x', 'y', 'step' }) do
    check(key, key == 'step' and 0.01 or 0, 100, false, cfg.viewbox)
    cfg.viewbox[key] = controls.coordinate(cfg.viewbox[key])
  end
  check('alpha', 0, 100, true)
  check('alpha_step', 1, 100, true)
  check('seek', 0.01, 86400)
  check('cell_ratio', 0.25, 8)
  i18n.check_type(msg, 'ffmpeg', cfg.ffmpeg, 'string')
  if cfg.ffprobe ~= false then i18n.check_type(msg, 'ffprobe', cfg.ffprobe, 'string') end
  i18n.check_type(msg, 'check_terminal', cfg.check_terminal, 'boolean')
  keymaps.resolve(cfg) -- Validate atomically before replacing the active configuration.
  config = cfg
  i18n.activate(language)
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
  if s.net then
    if s.audio and s.audio.stalled then s.audio:buffer(true, false) end
    if s.net.state == 'buffering' then s.net.state = nil end
  end
end

-- Invalidate before closing anything. A killed process may have a scheduled
-- failure or metadata reply queued for a player that already changed quality.
local function release(s)
  if s.net then
    s.net.epoch = s.net.epoch + 1
    if s.net.retry then
      s.net.retry:close()
      s.net.retry = nil
    end
  end
  cancel(s)
  if s.audio then
    s.audio:close()
    s.audio = nil
  end
  if s.probe then
    s.probe:close()
    s.probe = nil
  end
  if s.cover_job then
    s.cover_job:close()
    s.cover_job = nil
  end
end

local function close(s, deferred)
  if not s or s.closed then return end
  s.closed, players[s.buf] = true, nil
  release(s)
  if s.tick then s.tick:close() end
  if deferred then
    vim.schedule(function() controls.close_help(s) end)
  else
    controls.close_help(s)
  end
  view.destroy(s, deferred)
end

function M.stop(buf)
  close(resolve(buf), false)
end

function M.stop_all()
  for _, s in ipairs(vim.tbl_values(players)) do close(s, false) end
end

function M.hide(buf)
  local s = resolve(buf)
  if s then
    controls.close_help(s)
    if s.full then M.exit_fullscreen(s.buf) end
    screen.dismiss(s)
    view.hide(s, players)
    refresh()
  end
end

function M.show(buf)
  local s = resolve(buf)
  if not s then return warn(i18n.get().missing_player) end
  view.focus(s)
  refresh()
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

-- With no displayed video, mpv remains the master clock. Silent playback
-- advances from a monotonic anchor, independent of main-loop tick jitter.
local function advance(s)
  if not s.idle or s.paused then return end
  local at
  if s.audio then
    at = s.audio:clock()
  else
    at = s.anchor_pos + (s.tempo:time() - s.anchor_time)
  end
  if not at then return end
  s.pos = math.max(0, at)
  if s.duration and s.pos >= s.duration then
    s.pos, s.paused, s.ended = s.duration, true, true
    if s.audio then s.audio:hold() end
  end
end

local function progress(s)
  local net = s.net
  net.since, net.last = uv.hrtime(), s.pos
  if not net.progress then net.progress = s.pos end
  if s.pos - net.progress >= 3 then net.attempts = 0 end
  net.state = nil
end

---The frame clock waits for mpv when its cache runs dry. Conversely, pause
---mpv if FFmpeg stops feeding frames. Resume from the next decoder callback.
---@param s VideoPreview.Player
local function check_network(s)
  local net = s.net
  if not net or s.kind == 'loading' then return end
  local audio = s.audio
  if s.paused and not s.cancel then
    if net.state then
      net.state = nil
      view.status(s)
    end
    net.since = nil
    return
  end
  if s.kind == 'audio' or s.idle then
    if not audio or (s.pos ~= net.last and not audio.buffering) then progress(s) end
    if audio and audio.ready and not audio.anchor and not s.paused then audio:clock() end
  end
  net.since = net.since or uv.hrtime()
  local ms = (uv.hrtime() - net.since) / 1e6
  -- A legitimate frame interval can be several seconds at low FPS and speed.
  local frame_ms = s.kind == 'video' and 1000 / (s.cfg.fps * s.tempo.rate) or 0
  if ms > s.cfg.network.timeout + frame_ms then
    -- Let mpv classify a failed open, seek or stalled audio request.
    -- A generic page retry here could select the same failed track again.
    if audio and (audio.failing or not audio.loaded or audio.buffering or (audio.target and not audio.ready)) then
      audio:fail(s.msg.mpv_timeout)
    else
      recover(s, s.msg.net_timeout)
    end
  elseif ms > math.max(450, 2 * frame_ms) or (audio and audio.buffering) then
    if s.cancel and audio and audio.running and not audio.buffering then audio:buffer(true, true) end
    if net.state ~= 'buffering' then
      net.state = 'buffering'
      view.status(s)
    end
  end
end

local function track_progress(s)
  -- Coalesce updates if the editor is busy. All UI work runs on the main loop.
  if s.tick then return end
  s.tick = assert(vim.uv.new_timer())
  local queued = false
  s.tick:start(0, 100, function()
    if queued then return end
    queued = true
    vim.schedule(function()
      queued = false
      if s.closed then return end
      check_network(s)
      if s.closed or s.kind == 'loading' then return end
      if s.kind == 'video' then
        if s.idle and not s.paused then advance(s) end
        return
      end
      if not s.audio or s.audio.closed then return end
      local a = s.audio
      if not (s.net and s.net.live) then s.duration = s.duration or a.duration end
      if not s.paused and a.ready then
        -- eof-reached may precede the end of buffered sound. With keep-open,
        -- mpv sets pause only after the output device drains.
        if a.eof and a.device_paused and a.running then
          if s.net and s.net.live then
            if s.net.realtime then return recover(s, s.msg.net_stream) end
            if a.http_error then return a:fail(a.http_error) end
            s.ended, s.paused = true, true
            release(s)
            view.status(s)
            return
          end
          if s.net and s.duration and s.pos + 2 < s.duration then return recover(s, s.msg.net_stream) end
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

local function idle(s)
  s.idle = true
  s.anchor_pos, s.anchor_time = s.pos, s.tempo:time()
  if not s.paused then s.frame = nil end
  track_progress(s)
  advance(s)
end

local function play(s, at, paused, keep_audio, final)
  if s.kind == 'loading' then
    s.pos, s.paused = math.max(0, at), paused
    return
  end
  local live = s.net and s.net.live
  if live then at, final = 0, false end
  if s.net then
    s.net.since, s.net.last, s.net.progress = uv.hrtime(), nil, nil
    -- Network restarts may take seconds. Hold both clocks during the new seek.
    if s.audio and not paused then keep_audio = false end
  end
  if s.kind == 'audio' then return song(s, at, paused) end
  cancel(s)
  local serial = s.serial
  local limit = s.duration and math.max(0, s.duration - 1 / s.cfg.fps) or math.huge
  local target = math.max(0, math.min(at, limit))
  s.paused, s.ended, s.pos = paused, final or false, final and s.duration or target
  s.idle = false
  local clock
  if s.audio then
    if paused then
      s.audio:hold()
    else
      if not keep_audio then s.audio:cue(target, s.delay) end
      clock = function(stamp)
        if s.net and s.audio and s.audio.stalled then s.audio:buffer(true, false) end
        local t = s.audio and s.audio:clock()
        -- Local playback can catch up without interrupting mpv.
        if not live and stamp and t and t - stamp > 1 and t < limit and
            (not s.resync or vim.uv.hrtime() - s.resync > 2e9) then
          s.resync = vim.uv.hrtime()
          play(s, t, false, true)
          return nil
        end
        return t
      end
    end
  end
  if s.hidden and s.cfg.background.video == 'audio' then
    if target ~= s.last then s.frame = nil end
    return idle(s)
  end
  view.status(s)
  local opts = vim.tbl_extend('force', s.cfg, {
    live = live, tempo = s.tempo, crop_zoom = math.max(100, s.zoom), viewbox = s.viewbox, alpha = s.alpha,
  })
  local video = s.path
  if s.net then
    local result = s.net.resolved
    video = assert(result.video)
    if result.catalog and result.catalog.ranges then opts.request_size = video.chunk_size end
  end
  s.cancel = decoder.start(video, opts, target, paused, function(frame, timestamp)
    if s.closed or serial ~= s.serial then return end
    view.show(s, frame)
    s.pos, s.last = final and s.duration or timestamp, timestamp
    if s.net then progress(s) end
    view.status(s)
  end, function(problem, frames)
    if s.closed or serial ~= s.serial then return end
    s.cancel = nil
    if s.net and (problem or frames == 0 or
          (not paused and s.duration and target + frames / s.cfg.fps + 2 < s.duration)) then
      if problem == s.msg.net_tls or problem == s.msg.net_rate_limited then
        return recover(s, problem, false, true)
      end
      if problem == s.msg.net_video_forbidden then
        return recover(s, problem, false, false, frames == 0)
      end
      return recover(s, s.msg.net_stream)
    end
    if live then
      if s.net.realtime then return recover(s, s.msg.net_stream) end
      s.ended, s.paused = true, true
      release(s)
      view.status(s)
      return
    end
    if problem or (frames == 0 and not s.frame) then
      close(s)
      warn(problem or s.msg.no_frames)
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

-- A paused live player owns no active transport or accumulating backlog.
-- Keep the last frame and reopen at the current edge on resume.
---@param s VideoPreview.Player
local function pause_live(s)
  release(s)
  s.paused, s.idle, s.net.state = true, false, nil
  view.status(s)
end

---@param s VideoPreview.Player
---@param refresh_url? boolean Re-extract the original URL on manual restart
local function join_live(s, refresh_url)
  local selected = s.net.resolved
  if refresh_url then selected = nil end
  release(s)
  s.paused, s.auto_paused, s.idle, s.ended = false, false, false, false
  s.layout = nil
  s.pos, s.last, s.kind, s.net.attempts = 0, nil, 'loading', 0
  load_network(s, selected)
end

local function transition(s)
  if s.kind == 'loading' then return end
  local policy = s.cfg.background[s.kind]
  if s.net and s.net.live then
    if s.hidden and policy == 'pause' and not s.paused then
      s.auto_paused = true
      return pause_live(s)
    elseif not s.hidden and (s.auto_paused or (s.idle and not s.paused)) then
      return join_live(s)
    elseif s.paused then
      return
    end
  end
  if s.hidden then
    if policy == 'pause' and not s.paused then
      s.auto_paused, s.paused = true, true
      cancel(s)
      if s.audio then s.audio:hold() end
    elseif policy == 'audio' then
      cancel(s)
      idle(s)
    end
  elseif s.auto_paused then
    s.auto_paused = false
    play(s, s.pos, false)
  elseif s.idle then
    advance(s)
    s.idle = false
    if s.tick and not s.net then
      s.tick:close()
      s.tick = nil
    end
    if not (s.paused and s.frame and (s.last == s.pos or s.ended)) then
      play(s, s.pos, s.paused, true, s.ended)
    end
  end
end

local function audio_error(s, reason)
  if s.closed then return false end
  if s.audio then s.audio:close() end
  s.audio, s.audio_error = nil, reason
  if s.kind == 'audio' or not s.cfg.audio.fallback then
    close(s)
    return warn(reason)
  end
  if s.net and reason ~= s.msg.silent_video then
    vim.notify('video-preview.nvim  ' .. s.msg.net_audio_silent:format(reason), vim.log.levels.WARN)
  end
  if s.net and s.paused and not s.frame and not s.cancel then
    play(s, s.pos, true, false, s.ended)
  elseif s.ended or s.paused then
    view.status(s)
  else
    play(s, s.pos, false)
  end
  return true
end

local function flash(s, msg)
  screen.flash(s, msg, view.layout)
end

local function flash_time(s)
  flash(s, clock(s.pos) .. ' / ' .. clock(s.duration))
end

function M.toggle(buf)
  local s = resolve(buf)
  if not s then return end
  s.auto_paused = false
  if s.net and s.net.live and s.net.resolved then
    if s.paused or s.ended then join_live(s) else pause_live(s) end
    if not s.closed then flash(s, s.paused and s.msg.pause or s.msg.live_edge) end
    return
  end
  advance(s)
  if s.ended then
    play(s, 0, false)
  elseif s.paused then
    play(s, s.pos, false)
  elseif s.kind == 'audio' or s.idle or (s.frame and s.last == s.pos) then
    cancel(s)
    if s.audio then s.audio:hold() end
    s.paused = true
    view.status(s)
  else
    play(s, s.pos, true)
  end
  flash(s, s.paused and s.msg.pause or s.msg.play)
end

function M.seek(delta, buf)
  local s = resolve(buf)
  if not s then return end
  if s.net and s.net.live then return warn(s.msg.live_fixed) end
  advance(s)
  assert(type(delta) == 'number' and math.abs(delta) < math.huge, s.msg.invalid_seconds)
  play(s, s.pos + delta, s.paused)
  flash_time(s)
end

-- A prompt can complete asynchronously, after a buffer switch.
local function prompt(s, opts, accept)
  if s.full then
    s.input = true
    view.layout(s)
  end
  vim.ui.input(opts, function(input)
    if s.input then
      s.input = nil
      view.layout(s)
    end
    if not s.closed and input and vim.trim(input) ~= '' then accept(input, s.buf) end
  end)
  return true
end

---Change the clock and mpv in place, retaining the decoder and network session.
---@param value? number|string Absolute rate, e.g. 1.25 or '1.25x'. Nil prompts.
---@param buf? integer
---@return number|boolean
function M.speed(value, buf)
  local s = resolve(buf)
  if not s then return warn(i18n.get().no_player) end
  if s.net and s.net.live then return warn(s.msg.live_fixed) end
  local cfg = s.cfg.speed
  if value == nil then
    return prompt(s, {
      prompt = s.msg.speed_prompt:format(cfg.min, cfg.max) .. ' ',
      default = ('%g'):format(s.tempo.rate):gsub(',', '.')
    }, M.speed)
  end
  if type(value) == 'string' then
    local raw = vim.trim(value):gsub('[xX]$', ''):gsub('×$', '')
    value = raw:match('^%d*%.?%d+$') and tonumber(raw) or nil
  end
  if type(value) ~= 'number' or not (value >= cfg.min and value <= cfg.max) then
    return warn(s.msg.speed_error:format(cfg.min, cfg.max))
  end
  if value ~= s.tempo.rate then
    s.tempo:set(value)
    if s.audio then s.audio:set('speed', value) end
    view.status(s)
  end
  flash(s, s.msg.speed_value:format(value))
  return value
end

function M.seek_to(value, buf)
  local s = resolve(buf)
  if not s then return warn(i18n.get().no_player) end
  if s.net and s.net.live then return warn(s.msg.live_fixed) end
  if value == nil then
    return prompt(s, { prompt = s.msg.seek_prompt .. ' ' }, M.seek_to)
  end
  local at = controls.parse_time(value)
  if not at then return warn(s.msg.bad_time) end
  if s.duration and at > s.duration then return warn(s.msg.past_end) end
  local final = s.kind == 'video' and at == s.duration
  play(s, at, s.paused or final, false, final)
  flash_time(s)
  return true
end

-- Keep the audio clock running. A hidden audio-only background session
-- decodes the new image on return, even if it was paused on the last frame.
local function refresh_video(s)
  if s.net and s.net.live then
    if not s.paused and not s.idle then join_live(s) end
    return
  end
  s.frame = nil
  if not s.idle then play(s, s.pos, s.paused, true, s.ended) end
end

local function percent(s, current, delta, initial, lo, hi)
  if delta == nil then return initial end
  assert(type(delta) == 'number' and delta % 1 == 0, s.msg.invalid_percent)
  return math.max(lo, math.min(hi, current + delta))
end

-- Replace the position as a unit so fullscreen can save it by reference.
-- One edit of position and zoom needs at most one decoder restart.
local function set_crop(s, zoom, box)
  local old, prev = s.zoom, s.viewbox
  if zoom == old and box.x == prev.x and box.y == prev.y then return end
  s.zoom, s.viewbox = zoom, box
  if s.kind ~= 'video' then return end
  if math.max(zoom, old) > 100 then
    refresh_video(s)
  elseif zoom ~= old then
    view.layout(s)
  end
end

function M.zoom(delta, buf)
  local s = resolve(buf)
  if not s or s.kind ~= 'video' then return end
  local z = s.cfg.zoom
  set_crop(s, percent(s, s.zoom, delta, 100, z.min, z.max), delta == nil and { x = 50, y = 50 } or s.viewbox)
  flash(s, s.msg.zoom:format(s.zoom))
  return s.zoom
end

function M.viewbox(value, buf)
  local s = resolve(buf)
  if not s or s.kind ~= 'video' then return false end
  if value == nil then
    return prompt(s, {
      prompt = s.msg.box_prompt .. ' ',
      default = ('%g %g %d'):format(s.viewbox.x, s.viewbox.y, s.zoom):gsub(',', '.'),
    }, M.viewbox)
  end
  local box, zoom = controls.parse_viewbox(value, s.cfg.zoom)
  if not box then
    return warn(s.msg.bad_box:format(s.cfg.zoom.min, s.cfg.zoom.max))
  end
  set_crop(s, zoom or s.zoom, box)
  flash(s, s.msg.box:format(box.x, box.y, s.zoom))
  return true
end

function M.pan(dx, dy, buf)
  local s = resolve(buf)
  if not s or s.kind ~= 'video' then return false end
  if s.zoom <= 100 then
    flash(s, s.msg.zoom_first)
    return false
  end
  local function move(pos, delta)
    assert(type(delta) == 'number' and math.abs(delta) < math.huge, s.msg.invalid_pan)
    return math.max(0, math.min(100, pos + delta))
  end
  return M.viewbox({ x = move(s.viewbox.x, dx), y = move(s.viewbox.y, dy) }, s.buf)
end

function M.alpha(delta, buf)
  local s = resolve(buf)
  if not s or s.kind ~= 'video' then return end
  local old = s.alpha
  s.alpha = percent(s, old, delta, s.cfg.alpha, 0, 100)
  if old ~= s.alpha then refresh_video(s) end
  flash(s, s.msg.opacity:format(s.alpha))
  return s.alpha
end

function M.quality(delta, buf)
  local s = resolve(buf)
  if not s or s.kind ~= 'video' then return end
  if delta ~= nil then assert(type(delta) == 'number' and delta % 1 == 0, s.msg.invalid_step) end
  local level = delta and math.max(1, math.min(#s.levels, s.level + delta)) or s.base_level
  if s.level ~= level then
    local size = s.levels[level]
    s.level, s.cfg.width, s.cfg.height = level, size.width, size.height
    refresh_video(s)
  end
  flash(s, s.msg.resolution:format(s.cfg.width, s.cfg.height))
  return s.cfg.width, s.cfg.height
end

function M.restart(buf)
  local s = resolve(buf)
  if s then
    s.auto_paused = false
    if s.net and s.net.live then return join_live(s, true) end
    play(s, 0, false)
    flash_time(s)
  end
end

function M.mute(buf)
  local s = resolve(buf)
  if not s or not s.audio then return end
  s.muted = not s.muted
  s.audio:set('mute', s.muted)
  flash(s, s.muted and s.msg.muted or s.msg.volume:format(s.volume))
  view.status(s)
end

function M.volume(delta, buf)
  local s = resolve(buf)
  if not s or not s.audio then return end
  assert(type(delta) == 'number' and delta % 1 == 0, s.msg.invalid_volume)
  local a = s.cfg.audio
  s.volume = math.max(a.volume_min, math.min(a.volume_max, s.volume + delta))
  s.audio:set('volume', s.volume)
  flash(s, (s.muted and s.msg.volume_muted or s.msg.volume):format(s.volume))
  view.status(s)
end

-- Positive values delay the sound. mpv is audio-only, so adjust the seek
-- target and presentation clock together instead of using mpv's video sync.
function M.offset(delta, buf)
  local s = resolve(buf)
  if not s or s.kind ~= 'video' or not s.audio then return end
  if s.net and s.net.live then return warn(s.msg.live_fixed) end
  assert(delta == nil or (type(delta) == 'number' and delta % 1 == 0), s.msg.invalid_ms)
  s.delay = delta and math.max(-5000, math.min(5000, s.delay + delta)) or 0
  if not s.paused then play(s, s.pos, false) else view.status(s) end
  flash(s, s.msg.offset:format(s.delay))
end

local function leave(s)
  s.input = nil
  local zoom, box = screen.leave(s)
  if zoom then set_crop(s, zoom, box) end
end

function M.set_mode(mode, buf)
  local s = resolve(buf)
  check_mode(mode, s and s.msg or i18n.get())
  if not s or s.closed or s.kind == 'audio' or s.force_audio then return false end
  if mode == screen.mode(s) then return true end
  controls.close_help(s)
  screen.dismiss(s)
  if mode == 'fullscreen' then
    -- Keep only one active fullscreen presentation.
    for _, other in pairs(players) do
      if other.full then leave(other) end
    end
    view.focus(s)
    refresh()
    if s.closed or s.hidden then return false end
    screen.enter(s, function(b) controls.bind(s, M, b) end)
    if not s.cfg.fullscreen.preserve_zoom then set_crop(s, 100, { x = 50, y = 50 }) end
  else
    s.base_mode = mode
    if s.full then leave(s) end
  end
  refresh()
  return true
end

function M.enter_fullscreen(buf)
  return M.set_mode('fullscreen', buf)
end

function M.exit_fullscreen(buf)
  local s = resolve(buf)
  if not s or not s.full then return false end
  return M.set_mode(s.base_mode, s.buf)
end

function M.toggle_fullscreen(buf)
  local s = resolve(buf)
  if not s then return false end
  if s.full then return M.exit_fullscreen(s.buf) end
  return M.enter_fullscreen(s.buf)
end

function M.toggle_info(buf)
  local s = resolve(buf)
  if not s or s.kind == 'audio' or s.force_audio then return false end
  if not s.full then return M.set_mode(s.base_mode == 'clean' and 'normal' or 'clean', s.buf) end
  s.full.info = not s.full.info
  screen.dismiss(s)
  view.layout(s)
  return true
end

---@class VideoPreview.SourceStatus
---@field kind 'direct'|'site'|'auto'
---@field live boolean Live edge mode, without a seekable timeline
---@field protocol? string Transport or manifest type
---@field host string
---@field quality string Requested policy
---@field selected? string Actual height when known
---@field choices string[] Known heights in descending order
---@field state? string Transient network state, otherwise nil
---@field retries integer
---@field audio_fallbacks integer Number of alternative audio streams tried
---@field audio_request_size? integer Requested mpv chunk size, if supplied
---@field fallbacks integer Format switches after video HTTP 403
---@field request_size? integer Active FFmpeg HTTP range limit, in bytes

---@class VideoPreview.Status
---@field live boolean Whether the current player follows a live source
---@field speed number Playback multiplier
---@field buf integer
---@field kind 'loading'|'video'|'audio'
---@field path? string Only local files expose a path
---@field source? VideoPreview.SourceStatus
---@field title string
---@field position number
---@field duration? number
---@field paused boolean
---@field ended boolean
---@field audio {enabled:boolean, ready:boolean, muted:boolean, volume:integer, volume_min:integer, volume_max:integer, volume_step:integer, delay:integer, pts?:number, error?:string}
---@field width? integer
---@field height? integer
---@field language string
---@field mode string
---@field fullscreen boolean
---@field show_info boolean
---@field hidden boolean
---@field decoding boolean
---@field wins integer[]
---@field win? integer
---@field display string
---@field lifecycle string
---@field artist? string
---@field album? string
---@field cover boolean
---@field zoom? integer
---@field alpha? integer
---@field viewbox? {x:number, y:number}

---@param buf? integer
---@return VideoPreview.Status?
function M.status(buf)
  local s = resolve(buf)
  if not s then return nil end
  advance(s)
  local wins, cover = {}, false
  for win, v in pairs(s.views) do
    wins[#wins + 1] = win
    if s.kind == 'audio' and v.id then cover = true end
  end
  table.sort(wins)
  local remote
  if s.net then
    local net, result = s.net, s.net.resolved
    local cat = result and result.catalog
    local stream = result and result.video
    remote = {
      kind = net.route == 'site' and 'site' or result and 'direct' or net.route,
      live = net.live,
      protocol = result and result.protocol,
      host = net.label,
      quality = net.quality,
      state = net.state,
      retries = net.attempts,
      fallbacks = net.fallbacks or 0,
      audio_fallbacks = net.audio_fallbacks or 0,
      audio_request_size = s.audio and result and result.audio and result.audio.chunk_size or nil,
      request_size = s.kind == 'video' and cat and cat.ranges and stream and stream.chunk_size or nil,
      selected = s.kind == 'video' and stream and stream.height and stream.height .. 'p' or nil,
      choices = s.kind == 'video' and cat and source.choices(cat) or {},
    }
  end
  return {
    language = s.cfg.language,
    speed = s.tempo.rate,
    live = s.net and s.net.live or false,
    mode = screen.mode(s),
    fullscreen = s.full ~= nil,
    show_info = screen.info(s),
    wins = wins,
    decoding = s.cancel ~= nil,
    display = s.display,
    lifecycle = s.cfg.lifecycle,
    path = not s.net and s.path or nil,
    source = remote,
    position = s.pos,
    duration = s.duration,
    kind = s.kind,
    title = s.tags.title or s.name,
    artist = s.tags.artist,
    album = s.tags.album,
    cover = cover,
    alpha = s.kind == 'video' and s.alpha or nil,
    zoom = s.kind == 'video' and s.zoom or nil,
    viewbox = s.kind == 'video' and vim.deepcopy(s.viewbox) or nil,
    width = s.kind == 'video' and s.cfg.width or nil,
    height = s.kind == 'video' and s.cfg.height or nil,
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
      volume_min = s.cfg.audio.volume_min,
      volume_max = s.cfg.audio.volume_max,
      volume_step = s.cfg.audio.volume_step,
      pts = s.audio and s.audio.pts or nil,
      error = s.audio_error,
    },
  }
end

function M.list()
  local ids, items = vim.tbl_keys(players), {}
  table.sort(ids)
  for _, buf in ipairs(ids) do items[#items + 1] = M.status(buf) end
  return items
end

local function graphics(s)
  if not vim.ui.img or not vim.ui.img.set or not vim.ui.img.del then return false end
  if not s.cfg.check_terminal or type(vim.ui.img._supported) ~= 'function' then return true end
  local ok, supported = pcall(vim.ui.img._supported, { timeout = 450 })
  return ok and supported
end

local function load_cover(s, index)
  local path = s.path
  if s.net then
    local result = s.net.resolved
    path = result.audio
    if s.cfg.network.ytdlp.thumbnail and result.catalog and result.catalog.thumbnail then
      path, index = result.catalog.thumbnail, 0
    end
  end
  if not index or not s.cfg.audio.cover or vim.fn.executable(s.cfg.ffmpeg) ~= 1 then return end
  if not graphics(s) or s.closed then return end
  local epoch = s.net and s.net.epoch
  s.cover_job = media.cover(path, s.cfg, index, function(frame)
    if s.closed or (s.net and epoch ~= s.net.epoch) then return end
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
  if s.net then
    for key, text in pairs(s.tags) do
      if text:find('%a+://') then s.tags[key] = nil end
    end
    s.name = s.tags.title or s.net.label
    s.net.state, s.net.since, s.net.progress = 'buffering', uv.hrtime(), nil
    s.audio_error = nil
    track_progress(s)
  end
  local solo = s.force_audio or (info.audio and not info.video)
  if solo and s.override == false then
    return fail(s.msg.need_audio)
  end
  if solo and info.video and not info.audio then return fail(s.msg.no_track) end
  if not solo then
    if vim.fn.executable(s.cfg.ffmpeg) ~= 1 then return fail(s.msg.missing_exe:format(s.cfg.ffmpeg)) end
    local supported = graphics(s)
    if s.closed then return false end
    if not supported then return fail(s.msg.need_kitty) end
  end
  if solo and (s.full or s.base_mode == 'clean') then
    if s.full then leave(s) end
    s.base_mode = 'normal'
    refresh()
  end
  s.kind = solo and 'audio' or 'video'
  if solo then
    s.duration = info.audio_duration or info.duration
  else
    s.duration = info.video_duration or info.duration
  end
  if solo then s.delay = 0 end
  if s.net and s.net.live then
    s.tempo:set(1)
    s.pos, s.last, s.duration, s.delay, s.ended = 0, nil, nil, 0, false
  end
  if s.hidden and s.cfg.background[s.kind] == 'pause' and not s.paused then
    s.auto_paused, s.paused = true, true
  end
  if s.net and s.net.live and s.paused then
    s.net.state = nil
    view.layout(s)
    view.status(s)
    return true
  end
  view.layout(s)
  if solo or s.sound then
    if not solo and info.video and not info.audio then
      return audio_error(s, s.msg.silent_video)
    end
    local reason
    local epoch = s.net and s.net.epoch
    local path = s.path
    if s.net then path = assert(s.net.resolved.audio) end
    s.cfg.audio.volume, s.cfg.audio.muted = s.volume, s.muted
    s.audio, reason = Audio.open(path, s.cfg.audio, function(message)
      if s.closed or (s.net and epoch ~= s.net.epoch) then return end
      if s.net and (message == s.msg.net_rate_limited or message == s.msg.net_tls) then
        return audio_error(s, message)
      end
      if s.net and (message == s.msg.mpv_unavailable or message == s.msg.mpv_timeout
            or message == s.msg.mpv_exit or message == s.msg.mpv_disconnected
            or message == s.msg.net_audio_forbidden or message == s.msg.mpv_seek) then
        return recover(s, message, true)
      end
      audio_error(s, message)
    end, solo, s.msg, s.net and s.cfg.network, s.tempo, s.net and s.net.live, s.cfg.ffmpeg)
    if not s.audio then return audio_error(s, reason) end
  end
  play(s, s.pos, s.paused, false, s.ended)
  if solo then
    track_progress(s)
    load_cover(s, info.cover)
  end
  return true
end

---Format changes and fresh lookups share a single retry budget. Prefer
---fresh links on mid-stream failure or when no alternate URL remains.
---@param s VideoPreview.Player
---@param reason string Localized message, never raw tool stderr
---@param audio_failure? boolean
---@param permanent? boolean
---@param try_variant? boolean FFmpeg received HTTP 403 before the first frame
recover = function(s, reason, audio_failure, permanent, try_variant)
  if s.closed then return end
  local net, policy = s.net, s.cfg.network.reconnect
  if permanent or not policy.enabled or net.attempts >= policy.attempts then
    if audio_failure then return audio_error(s, reason) end
    close(s)
    return warn(reason)
  end
  local selected
  if audio_failure then
    selected = source.alternative_audio(net.resolved)
    if selected then net.audio_fallbacks = (net.audio_fallbacks or 0) + 1 end
  elseif try_variant then
    selected = source.alternative(net.resolved)
    if selected then net.fallbacks = (net.fallbacks or 0) + 1 end
  end
  release(s)
  net.attempts, net.state = net.attempts + 1, 'reconnecting'
  if s.kind == 'audio' then s.layout = nil end
  s.kind, s.idle = 'loading', false
  local epoch = net.epoch
  net.retry = assert(uv.new_timer())
  net.retry:start(policy.delay, 0, vim.schedule_wrap(function()
    if s.closed or epoch ~= net.epoch then return end
    net.retry:close()
    net.retry = nil
    load_network(s, selected)
  end))
  view.status(s)
end

---@param s VideoPreview.Player
---@param selected? VideoPreview.Resolved Already resolved during a quality switch
load_network = function(s, selected)
  local net = s.net
  net.state = 'resolving'
  view.status(s)
  local function ready(result, problem, permanent)
    if s.closed then return end
    if not result then return recover(s, problem, false, permanent) end
    net.resolved = result
    net.live = result.live == true
    if net.live_override ~= nil then net.live = net.live_override end
    local ok = pcall(begin, s, result.info)
    if not ok then
      close(s)
      warn(s.msg.net_stream)
    end
  end
  if selected then ready(selected) else source.resolve(s, ready) end
end

---Change the downloaded variant independently of the PNG resolution.
---@param value? string Omit for the interactive menu
---@param buf? integer
---@return boolean
function M.source_quality(value, buf)
  local s = resolve(buf)
  local net = s and s.net
  local cat = net and net.resolved and net.resolved.catalog
  if not cat or s.kind ~= 'video' or #source.choices(cat) == 0 then
    return warn((s and s.msg or i18n.get()).net_fixed)
  end
  if value == nil then
    local items = source.choices(cat)
    table.insert(items, 1, 'best')
    items[#items + 1] = 'worst'
    local epoch = net.epoch
    if s.full then
      s.input = true
      view.layout(s)
    end
    vim.ui.select(items, {
      prompt = s.msg.key_source_quality,
      format_item = function(item)
        local variant = source.select(cat, item).video
        local label = item == 'best' and s.msg.net_best or item == 'worst' and s.msg.net_worst or item
        if item:match('p$') and variant.fps then label = label .. ('  %g fps'):format(variant.fps) end
        return (item == net.quality and '* ' or '  ') .. label
      end,
    }, function(item)
      if s.closed then return end
      if s.input then
        s.input = nil
        view.layout(s)
      end
      if item and epoch == net.epoch then M.source_quality(item, s.buf) end
    end)
    return true
  end
  if not source.quality(value) then return warn(s.msg.net_quality) end
  local result = source.select(cat, value)
  net.quality, net.fallbacks, cat.rejected = value, 0, {}
  if result.video ~= net.resolved.video then
    advance(s)
    release(s)
    net.attempts, s.kind, s.idle, s.frame = 0, 'loading', false, nil
    load_network(s, result)
  end
  if not s.closed then flash(s, s.msg.net_selected:format(result.video.height)) end
  return not s.closed
end

-- Batch layout events until Neovim has finished changing windows. WinClosed
-- itself still runs while its window is valid, so check its buffer immediately.
local queued, resizing = false, false
refresh = function()
  -- Kitty placements use screen coordinates. Suppress an image under a
  -- foreground float (for example a buffer picker) until it closes.
  for _, s in pairs(players) do
    if s.full then
      if screen.valid(s) then screen.resize(s) else leave(s) end
    end
  end
  local visible, floats, windows = {}, {}, api.nvim_tabpage_list_wins(0)
  for _, win in ipairs(windows) do
    local cfg = api.nvim_win_get_config(win)
    if cfg.relative ~= '' and not cfg.hide and not screen.is_overlay(win) then
      local info = vim.fn.getwininfo(win)[1]
      floats[#floats + 1] = { win = win, z = cfg.zindex or 50, info = info }
    end
  end
  local function covered(win)
    if #floats == 0 then return false end
    local w, z = vim.fn.getwininfo(win)[1], api.nvim_win_get_config(win).zindex or 0
    for _, f in ipairs(floats) do
      local t = f.info
      if (f.z > z or (f.z == z and f.win > win))
          and w.winrow < t.winrow + t.height and t.winrow < w.winrow + w.height
          and w.wincol < t.wincol + t.width and t.wincol < w.wincol + w.width then
        return true
      end
    end
    return false
  end
  for _, win in ipairs(windows) do
    local buf = api.nvim_win_get_buf(win)
    local s = owner(buf)
    if s and (not s.full or s.full.win == win) and not api.nvim_win_get_config(win).hide then
      visible[s.buf] = visible[s.buf] or {}
      visible[s.buf][win] = covered(win)
    end
  end
  for _, s in ipairs(vim.tbl_values(players)) do
    if not s.creating and not s.closed then
      view.sync(s, visible[s.buf] or {}, transition, resizing)
    end
  end
  resizing = false
end

local function schedule_refresh()
  if queued or not next(players) then return end
  queued = true
  vim.schedule(function()
    queued = false
    if next(players) then refresh() end
  end)
end

local group = api.nvim_create_augroup('VideoPreviewBuffers', { clear = true })
api.nvim_create_autocmd({ 'BufEnter', 'WinEnter', 'BufWinEnter', 'BufWinLeave',
  'WinResized', 'WinScrolled', 'TabEnter', 'TabClosed', 'WinNew', 'VimResized' }, {
  group = group,
  callback = function(e)
    if not next(players) then return end
    if e.event == 'VimResized' then resizing = true end
    if e.event == 'WinNew' then
      -- A split created while clean inherits the stripped window options.
      -- Both halves must be able to return to the parent's original values.
      local s = players[e.buf]
      if s and not s.full and s.base_mode == 'clean' and api.nvim_win_get_config(e.win).relative == '' then
        local parent = vim.fn.win_getid(vim.fn.winnr('#'))
        if s.saved[parent] then s.saved[e.win] = vim.deepcopy(s.saved[parent]) end
      end
    end
    if e.event == 'WinEnter' or e.event == 'BufEnter' then
      local s = resolve(0)
      if s then touch(s) end
    end
    schedule_refresh()
  end,
})
api.nvim_create_autocmd('TabLeave', {
  group = group,
  callback = function()
    for _, s in pairs(players) do
      if s.full then
        s.full.departed = true
        screen.restore_cmdline(s)
      end
    end
  end,
})
api.nvim_create_autocmd('BufWinLeave', {
  group = group,
  callback = function(e)
    local s = players[e.buf]
    if s then screen.restore(s, e.win) end
  end,
})
api.nvim_create_autocmd('WinClosed', {
  group = group,
  callback = function(e)
    local win = tonumber(e.match)
    if not api.nvim_win_is_valid(win) then return end
    for _, session in pairs(players) do session.saved[win] = nil end
    local s = players[api.nvim_win_get_buf(win)]
    if s and not s.hiding and s.cfg.lifecycle == 'window' then
      local last = true
      for _, other in ipairs(vim.fn.win_findbuf(s.buf)) do
        if other ~= win then
          last = false
          break
        end
      end
      if last then close(s, true) end
    end
    schedule_refresh()
  end,
})
api.nvim_create_autocmd({ 'BufUnload', 'BufDelete', 'BufWipeout' }, {
  group = group,
  callback = function(e)
    local s = players[e.buf]
    if s and not s.creating then close(s, true) end
  end,
})
api.nvim_create_autocmd('VimLeavePre', {
  group = group,
  callback = function()
    for _, s in ipairs(vim.tbl_values(players)) do close(s, true) end
  end,
})

---@param path? string Filename or HTTP(S), RTSP or RTMP URL
---@param opts? VideoPreview.OpenOptions
---@return boolean accepted Completion is asynchronous
---@return integer? buf
function M.open(path, opts)
  opts = opts or {}
  i18n.check_type(i18n.get(), 'open()', opts, 'table')
  local cfg = vim.deepcopy(config)
  cfg.language = i18n.resolve(opts.language, cfg.language)
  local msg = i18n.get(cfg.language)
  local rate = opts.speed
  if rate == nil then rate = cfg.speed.initial end
  if type(rate) ~= 'number' or not (rate >= cfg.speed.min and rate <= cfg.speed.max) then
    return warn(msg.speed_error:format(cfg.speed.min, cfg.speed.max))
  end
  local sound = opts.audio
  if sound == nil then sound = cfg.audio.enabled end
  i18n.check_type(msg, 'audio', sound, 'boolean')
  if opts.audio_only ~= nil then i18n.check_type(msg, 'audio_only', opts.audio_only, 'boolean') end
  if vim.fn.has('nvim-0.13') == 0 then return warn(msg.need_nvim) end
  if (opts.audio_only or (sound and not cfg.audio.fallback))
      and vim.fn.executable(cfg.audio.mpv) ~= 1 then
    return warn(msg.missing_exe:format(cfg.audio.mpv))
  end
  if not path or path == '' then
    local here = resolve(0)
    path = here and here.path or api.nvim_buf_get_name(0)
  end
  if path == '' then return warn(msg.need_path) end
  if opts.rtsp_transport ~= nil then
    if opts.rtsp_transport ~= 'tcp' and opts.rtsp_transport ~= 'udp' then
      return warn(msg.invalid_value:format('rtsp_transport'))
    end
    cfg.network.rtsp_transport = opts.rtsp_transport
  end
  local net, problem = source.new(path, opts, cfg.network, msg)
  if problem then return warn(problem) end
  if not net then
    path = vim.fs.abspath(path)
    local stat = vim.uv.fs_stat(path)
    if not stat or stat.type ~= 'file' or vim.fn.filereadable(path) ~= 1 then
      return warn(msg.unreadable:format(path))
    end
  end
  local mode = cfg.mode
  if opts.fullscreen ~= nil then
    i18n.check_type(msg, 'fullscreen', opts.fullscreen, 'boolean')
    if opts.fullscreen then
      mode = 'fullscreen'
    elseif mode == 'fullscreen' then
      mode = cfg.show_info and 'normal' or 'clean'
    end
  end
  if opts.mode ~= nil then mode = check_mode(opts.mode, msg) end
  if opts.audio_only then mode = 'normal' end
  local display = opts.display or cfg.display
  assert(modes[display], msg.invalid_display)
  -- Leaders may have changed since setup(). Check them before creating a buffer.
  local maps = keymaps.resolve(cfg)
  local current = resolve(0)
  if current and current.full then M.exit_fullscreen(current.buf) end
  local buf = api.nvim_create_buf(true, true)
  local levels, base = controls.resolutions(cfg.width, cfg.height, cfg.max_width, cfg.max_height)
  ---@type VideoPreview.Player
  local s = {
    tempo = require('video-preview.tempo').new(rate),
    buf = buf,
    maps = maps,
    display = display,
    views = {},
    creating = true,
    saved = {},
    base_mode = mode == 'fullscreen' and (cfg.show_info and 'normal' or 'clean') or mode,
    path = path,
    net = net,
    name = net and net.label or vim.fs.basename(path):gsub('%c', ' '),
    zoom = cfg.zoom.initial,
    alpha = cfg.alpha,
    levels = levels,
    base_level = base,
    level = base,
    viewbox = { x = cfg.viewbox.x, y = cfg.viewbox.y },
    pos = 0,
    cfg = cfg,
    msg = msg,
    serial = 0,
    kind = 'loading',
    tags = {},
    hidden = false,
    paused = false,
    ended = false,
    sound = sound,
    override = opts.audio,
    force_audio = opts.audio_only,
    muted = cfg.audio.muted,
    volume = cfg.audio.volume,
    delay = cfg.audio.delay,
  }
  players[buf] = s
  touch(s)
  local ok, result = pcall(function()
    controls.bind(s, M)
    view.create(s)
    s.creating = false
    refresh()
    if s.closed then return false end
    if mode == 'fullscreen' then M.enter_fullscreen(buf) end
    if net then
      load_network(s)
      return not s.closed
    end
    s.probe = media.probe(path, s.cfg, function(info)
      if s.closed then return end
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
    return warn(net and msg.net_stream or result)
  end
  return result, result and buf or nil
end

---@param opts? VideoPreview.OpenOptions
---@return boolean accepted
---@return integer? buf
function M.open_under_cursor(opts)
  local url = source.extract(api.nvim_get_current_line(), api.nvim_win_get_cursor(0)[2])
  if not url then return warn(i18n.get().net_cursor) end
  return M.open(url, opts)
end

---@param opts? VideoPreview.OpenOptions
---@return boolean accepted
---@return integer? buf
function M.open_clipboard(opts)
  local ok, text = pcall(vim.fn.getreg, '+')
  local url = ok and source.extract(text)
  if not url then return warn(i18n.get().net_clipboard) end
  return M.open(url, opts)
end

return M
