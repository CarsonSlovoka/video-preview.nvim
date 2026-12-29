local i18n = require('video-preview.i18n')
local keymaps = require('video-preview.keymaps')
local decoder = require('video-preview.decoder')
local media = require('video-preview.media')
local Audio = require('video-preview.audio')
local view = require('video-preview.view')
local controls = require('video-preview.controls')
local screen = require('video-preview.screen')
local clock = require('video-preview.player').clock
local M = {}
local api, uv = vim.api, vim.uv
local players, sequence = {}, 0
local modes = { buffer = true, split = true, vsplit = true, tab = true, float = true }
local refresh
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

local defaults = {
  language = i18n.default,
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
  for _, key in ipairs({ 'audio', 'zoom', 'fullscreen', 'osd', 'viewbox' }) do
    if opts[key] ~= nil then i18n.check_type(msg, key, opts[key], 'table') end
    for k in pairs(opts[key] or {}) do
      assert(defaults[key][k] ~= nil, msg.unknown_option:format(key .. '.' .. tostring(k)))
    end
  end
  -- Unchanged nested tables are shared by tbl_deep_extend. Normalize only
  -- private copies so even a failed setup cannot change future defaults.
  local cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts)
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
end

local function close(s, deferred)
  if not s or s.closed then return end
  s.closed, players[s.buf] = true, nil
  cancel(s)
  if s.audio then s.audio:close() end
  if s.probe then s.probe:close() end
  if s.cover_job then s.cover_job:close() end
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
    at = s.anchor_pos + (uv.hrtime() - s.anchor_time) / 1e9
  end
  if not at then return end
  s.pos = math.max(0, at)
  if s.duration and s.pos >= s.duration then
    s.pos, s.paused, s.ended = s.duration, true, true
    if s.audio then s.audio:hold() end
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
      if s.kind == 'video' then
        if s.idle and not s.paused then advance(s) end
        return
      end
      if not s.audio or s.audio.closed then return end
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

local function idle(s)
  s.idle = true
  s.anchor_pos, s.anchor_time = s.pos, uv.hrtime()
  if not s.paused then s.frame = nil end
  track_progress(s)
  advance(s)
end

local function play(s, at, paused, keep_audio, final)
  if s.kind == 'loading' then
    s.pos, s.paused = math.max(0, at), paused
    return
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
  if s.hidden and s.cfg.background.video == 'audio' then
    if target ~= s.last then s.frame = nil end
    return idle(s)
  end
  view.status(s)
  local opts = vim.tbl_extend('force', s.cfg, {
    crop_zoom = math.max(100, s.zoom), viewbox = s.viewbox, alpha = s.alpha,
  })
  s.cancel = decoder.start(s.path, opts, target, paused, function(frame, timestamp)
    if s.closed or serial ~= s.serial then return end
    view.show(s, frame)
    s.pos, s.last = final and s.duration or timestamp, timestamp
    view.status(s)
  end, function(problem, frames)
    if s.closed or serial ~= s.serial then return end
    s.cancel = nil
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

local function transition(s)
  if s.kind == 'loading' then return end
  local policy = s.cfg.background[s.kind]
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
    if s.tick then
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
  if s.ended or s.paused then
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

function M.seek_to(value, buf)
  local s = resolve(buf)
  if not s then return warn(i18n.get().no_player) end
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
  return {
    language = s.cfg.language,
    mode = screen.mode(s),
    fullscreen = s.full ~= nil,
    show_info = screen.info(s),
    wins = wins,
    decoding = s.cancel ~= nil,
    display = s.display,
    lifecycle = s.cfg.lifecycle,
    path = s.path,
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
  if not index or not s.cfg.audio.cover or vim.fn.executable(s.cfg.ffmpeg) ~= 1 then return end
  if not graphics(s) or s.closed then return end
  s.cover_job = media.cover(s.path, s.cfg, index, function(frame)
    if s.closed then return end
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
  if s.hidden and s.cfg.background[s.kind] == 'pause' and not s.paused then
    s.auto_paused, s.paused = true, true
  end
  view.layout(s)
  if solo or s.sound then
    if not solo and info.video and not info.audio then
      return audio_error(s, s.msg.silent_video)
    end
    local reason
    s.audio, reason = Audio.open(s.path, s.cfg.audio, function(message)
      audio_error(s, message)
    end, solo, s.msg)
    if not s.audio then return audio_error(s, reason) end
  end
  play(s, s.pos, s.paused)
  if solo then
    track_progress(s)
    load_cover(s, info.cover)
  end
  return true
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

function M.open(path, opts)
  opts = opts or {}
  i18n.check_type(i18n.get(), 'open()', opts, 'table')
  local cfg = vim.deepcopy(config)
  cfg.language = i18n.resolve(opts.language, cfg.language)
  local msg = i18n.get(cfg.language)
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
  path = vim.fs.abspath(path)
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= 'file' or vim.fn.filereadable(path) ~= 1 then
    return warn(msg.unreadable:format(path))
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
  local s = {
    buf = buf,
    maps = maps,
    display = display,
    views = {},
    creating = true,
    saved = {},
    base_mode = mode == 'fullscreen' and (cfg.show_info and 'normal' or 'clean') or mode,
    path = path,
    name = vim.fs.basename(path):gsub('%c', ' '),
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
    return warn(result)
  end
  return result, result and buf or nil
end

return M
