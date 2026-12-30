-- mpv owns the audio device and clock. Only newline-delimited JSON travels
-- over the anonymous socket pair. Never create a filesystem IPC endpoint.
local i18n = require('video-preview.i18n')
local uv = vim.uv
local http = require('video-preview.http')

---@class VideoPreview.Audio
---@field tempo VideoPreview.Tempo
---@field pipe uv.uv_pipe_t Anonymous duplex JSON IPC
---@field log? uv.uv_pipe_t mpv warnings, never forwarded or written to disk
---@field http_error? string Classified error only
---@field failing? boolean A terminal event is waiting for the warning pipe
---@field proc? uv.uv_process_t
---@field feeder? uv.uv_process_t RTMP audio decoder writing PCM to mpv stdin
---@field timer uv.uv_timer_t Startup, seek or delayed release timer
---@field generation integer Reject replies from an obsolete seek
---@field network? VideoPreview.Network
---@field live? boolean No seeking, even during resync
---@field live_origin? number First audio timestamp for streams with wall-clock PTS
---@field buffering? boolean mpv is waiting for network input
---@field stalled? boolean Paused by video backpressure
---@field ready? boolean
---@field anchor? number Monotonic time at clock release
---@field sample? number Time of last audio-pts sample
---@field pts? number Media timestamp in seconds
---@field target? number Requested video time
---@field closed? boolean
---@field msg table<string,string>
---@field failure fun(reason:string)
---@field pending string Incomplete IPC response
---@field solo? boolean Audio-only UI owns playback
---@field checked? boolean Output device query was sent
---@field loaded? boolean Output device was confirmed
---@field started? boolean Initial network positioning is complete
---@field ack? boolean Seek acknowledged, waiting for playback-restart
---@field stay_paused? boolean
---@field running? boolean Unpause acknowledged
---@field delay? number Offset in seconds
---@field frozen? number Monotonic time at start of buffering
---@field position? number mpv time-pos for the audio-only UI
---@field duration? number
---@field eof? boolean
---@field device_paused? boolean
local Audio = {}
Audio.__index = Audio

local function close(h)
  if h and not h:is_closing() then h:close() end
end

function Audio:close()
  if self.closed then return end
  self.closed = true
  close(self.timer)
  close(self.pipe)
  close(self.log)
  if self.feeder and not self.feeder:is_closing() then self.feeder:kill('sigkill') end
  -- mpv also exits on IPC EOF. Do not leave a child behind on VimLeavePre.
  if self.proc and not self.proc:is_closing() then
    self.proc:kill('sigkill')
  end
end

function Audio:fail(reason)
  if self.closed or self.failing then return end
  self.failing = true
  local function finish()
    if self.closed then return end
    self:close()
    vim.schedule(function() self.failure(self.http_error or reason) end)
  end
  -- IPC shutdown can arrive before the final line on stdout.
  if self.log and not self.http_error then
    vim.schedule(function() if not self.closed then vim.defer_fn(finish, 35) end end)
  else
    finish()
  end
end

---mpv reports libavformat and curl HTTP failures at warning level. Inspect
---only a bounded suffix across reads. Never copy a URL into a notification.
---@param self VideoPreview.Audio
local function listen(self)
  local tail = ''
  self.log:read_start(function(_, bytes)
    if self.closed then return end
    if not bytes then
      close(self.log)
      return
    end
    local text = (tail .. bytes):lower()
    tail = text:sub(-96)
    if text:find('http error 429') or text:find('429 too many requests') then
      self.http_error = self.msg.net_rate_limited
    elseif text:find('certificate verify failed') or text:find('certificate verification failed')
        or text:find('ssl certificate problem') then
      self.http_error = self.msg.net_tls
    elseif not self.http_error and (text:find('http error 403') or text:find('403 forbidden')) then
      self.http_error = self.msg.net_audio_forbidden
    end
  end)
end

function Audio:send(cmd, id)
  if self.closed then return end
  local line = vim.json.encode({ command = cmd, request_id = id or 0 }) .. '\n'
  local ok, result = pcall(self.pipe.write, self.pipe, line, function(err)
    if err then self:fail(self.msg.mpv_interrupted) end
  end)
  if not ok or not result then self:fail(self.msg.mpv_send) end
end

function Audio:set(key, value)
  self:send({ 'set_property', key, value })
end

function Audio:timeout()
  if self.closed then return end
  self.timer:start(self.network and self.network.timeout or 5000, 0, function() self:fail(self.msg.mpv_timeout) end)
end

-- Invalidate seek replies and samples still in flight on pause or rapid seeks.
function Audio:hold()
  self.stalled, self.frozen = false, nil
  self.generation = self.generation + 1
  self.target, self.ack, self.ready, self.running = nil, false, false, false
  self.anchor, self.sample, self.pts = nil, nil, nil
  if self.closed then return end
  if self.loaded then self.timer:stop() end
  self:set('pause', true)
end

function Audio:locate()
  if not self.loaded or not self.target or self.closed then return end
  self:timeout()
  local offset = math.max(0, self.target - self.delay)
  -- A fresh stream is already at zero. Some HTTP endpoints reject even a zero seek.
  if self.network and not self.started then
    self.started = true
    if self.live or offset == 0 then
      self.timer:stop()
      self.ready = true
      if self.solo and not self.stay_paused then self:clock() end
      return
    end
  end
  self:send({ 'seek', offset, 'absolute+exact' }, self.generation * 2)
end

function Audio:cue(pos, delay_ms, paused)
  self:hold()
  self.target, self.delay = pos, delay_ms / 1000
  self.stay_paused, self.position, self.eof = paused, nil, false
  self:locate()
end

---Freeze interpolation for both mpv cache starvation and video stalls.
---Only the latter is a user pause from the perspective of mpv.
---@param video boolean
---@param waiting boolean
function Audio:buffer(video, waiting)
  local key = video and 'stalled' or 'buffering'
  if self.closed or not self.network or self[key] == waiting then return end
  self[key] = waiting
  if video and self.running then self:set('pause', waiting) end
  if self.stalled or self.buffering then
    self.frozen = self.frozen or self.tempo:time()
  elseif self.frozen then
    local gap = self.tempo:time() - self.frozen
    if self.anchor then self.anchor = self.anchor + gap end
    if self.sample then self.sample = self.sample + gap end
    self.frozen = nil
  end
end

-- In the foreground the first PNG releases the clock. In the background the
-- timer does so after the mpv seek. A positive delay may require silence
-- at the start of the clip rather than a negative seek.
function Audio:clock()
  if self.closed or not self.ready or self.frozen then return nil end
  local t = self.tempo:time()
  if not self.anchor then
    self.anchor = t
    local wait = math.max(0, self.delay - self.target)
    local generation = self.generation
    local function resume()
      if self.closed or generation ~= self.generation then return end
      local left = wait - ((self.frozen or self.tempo:time()) - self.anchor)
      if left > 0 or self.frozen then
        -- Check again after rate changes, without changing the seek target.
        local ms = self.frozen and 30 or math.min(30, math.ceil(left * 1000 / self.tempo.rate))
        self.timer:start(ms, 0, resume)
        return
      end
      self:send({ 'set_property', 'pause', false }, generation * 2 + 1)
    end
    resume()
  end
  if self.sample then return self.pts + self.delay + (t - self.sample) end
  return self.target + (t - self.anchor)
end

function Audio:message(msg, received)
  if self.failing then return end
  local event, id = msg.event, msg.request_id
  if self.live and event == 'property-change' and type(msg.data) == 'number'
      and (msg.name == 'audio-pts' or msg.name == 'time-pos') then
    self.live_origin = self.live_origin or msg.data
    msg.data = math.max(0, msg.data - self.live_origin)
  end
  if event == 'end-file' or event == 'shutdown' then
    return self:fail(self.msg.mpv_unavailable)
  elseif event == 'playback-restart' then
    if not self.checked then
      self.checked = true
      self:send({ 'get_property', 'current-ao' }, 1)
    elseif self.ack and self.target then
      self.ready, self.ack = true, false
      self.timer:stop()
      -- Audio-only playback does not have a video frame to release the clock.
      if self.solo and not self.stay_paused then self:clock() end
    end
  elseif event == 'property-change' and msg.name == 'paused-for-cache' then
    self:buffer(false, msg.data == true)
  elseif event == 'property-change' and msg.name == 'duration' then
    if type(msg.data) == 'number' and msg.data > 0 then self.duration = msg.data end
  elseif event == 'property-change' and msg.name == 'time-pos' then
    if self.ready and type(msg.data) == 'number' then self.position = msg.data end
  elseif event == 'property-change' and msg.name == 'eof-reached' then
    self.eof = msg.data == true
  elseif event == 'property-change' and msg.name == 'pause' then
    self.device_paused = msg.data == true
  elseif event == 'property-change' and msg.name == 'audio-pts' then
    -- Between audio updates, interpolate with monotonic time. Keep advancing
    -- from the last sample if the audio track ends before the video.
    if self.running and not self.frozen and type(msg.data) == 'number' then
      self.pts, self.sample = msg.data, received
    end
  elseif id == 1 then
    if msg.error ~= 'success' or type(msg.data) ~= 'string' or msg.data == '' then
      return self:fail(self.msg.mpv_output)
    end
    self.timer:stop()
    self.loaded, self.http_error = true, nil
    self:send({ 'observe_property', 1, 'audio-pts' })
    if self.network then self:send({ 'observe_property', 6, 'paused-for-cache' }) end
    if self.solo then
      self:send({ 'observe_property', 2, 'time-pos' })
      self:send({ 'observe_property', 3, 'duration' })
      self:send({ 'observe_property', 4, 'eof-reached' })
      self:send({ 'observe_property', 5, 'pause' })
    end
    self:locate()
  elseif id == self.generation * 2 and self.target then
    if msg.error ~= 'success' then return self:fail(self.msg.mpv_seek) end
    self.ack = true
  elseif id == self.generation * 2 + 1 and self.target then
    if msg.error ~= 'success' then return self:fail(self.msg.mpv_resume) end
    self.running = true
    if self.stalled then self:set('pause', true) end
  elseif id == 0 and msg.error ~= 'success' then
    self:fail(self.msg.mpv_command)
  end
end

function Audio:read(data)
  self.pending = self.pending .. data
  while not self.closed do
    local i = self.pending:find('\n', 1, true)
    if not i then
      if #self.pending > 1024 * 1024 then self:fail(self.msg.mpv_limit) end
      break
    end
    local line = self.pending:sub(1, i - 1)
    self.pending = self.pending:sub(i + 1)
    local ok, msg = pcall(vim.json.decode, line)
    if not ok or type(msg) ~= 'table' then return self:fail(self.msg.mpv_reply) end
    self:message(msg, self.tempo:time())
  end
end

-- mpv can issue an initial refresh seek when selecting an RTMP audio
-- track, even for live-only servers. A nonseekable PCM input avoids this.
-- The two children share an anonymous socket. Lua never queues audio bytes.
---@param self VideoPreview.Audio
---@param stream VideoPreview.Stream
---@param exe string
---@param env string[]
---@return integer? fd Owned by the caller until mpv has inherited it
local function feed_rtmp(self, stream, exe, env)
  local args = { '-nostdin', '-hide_banner', '-v', 'error' }
  local options, url = http.input(stream, { network = self.network })
  vim.list_extend(args, options)
  vim.list_extend(args, { '-i', url, '-map', '0:a:0', '-vn', '-sn', '-dn',
    '-ar', '48000', '-ac', '2', '-c:a', 'pcm_s16le', '-flush_packets', '1', '-f', 's16le', 'pipe:1' })
  local sockets = uv.socketpair()
  if not sockets then return end
  local ok, child = pcall(uv.spawn, exe, {
    args = args, env = env, stdio = { nil, sockets[2], nil },
  }, function()
    close(self.feeder)
    -- RTMP can end cleanly on disconnect. With --keep-open, mpv can
    -- stay alive at EOF, so treat this like a decoder failure.
    if not self.closed then self:fail(self.msg.mpv_unavailable) end
  end)
  uv.fs_close(sockets[2])
  if not ok or not child then
    uv.fs_close(sockets[1])
    return
  end
  self.feeder = child
  return sockets[1]
end

---@param path string|VideoPreview.Stream
---@param cfg table Resolved audio settings for this player
---@param failure fun(reason:string)
---@param solo boolean
---@param msg? table<string,string>
---@param network? VideoPreview.Network
---@param tempo? VideoPreview.Tempo
---@param live? boolean
---@param ffmpeg? string Decoder for non-seekable RTMP audio
---@return VideoPreview.Audio? audio
---@return string? error
function Audio.open(path, cfg, failure, solo, msg, network, tempo, live, ffmpeg)
  tempo = tempo or require('video-preview.tempo').new()
  msg = msg or i18n.get()
  if vim.fn.executable(cfg.mpv) ~= 1 then return nil, msg.missing_exe:format(cfg.mpv) end
  if not uv.socketpair or vim.fn.has('win32') == 1 then
    return nil, msg.mpv_socket
  end
  local env = {}
  for k, v in pairs(vim.fn.environ()) do
    if k ~= 'FFREPORT' then env[#env + 1] = k .. '=' .. v end
  end
  local args = {
    '--no-config', '--no-load-scripts', '--no-ytdl',
    '--no-autoload-files', '--no-embeddedfonts', '--no-save-watch-history',
    '--no-video', '--audio-display=no', '--audio-file-auto=no',
    '--no-sub', '--sub-auto=no', '--no-osc', '--osd-level=0',
    '--cache-on-disk=no', '--resume-playback=no',
    '--save-position-on-quit=no', '--keep-open=yes', '--pause=yes',
    -- mpv requires volume-max >= 100. The player also enforces smaller caps.
    '--volume-max=' .. math.max(100, cfg.volume_max),
    '--volume=' .. cfg.volume, '--mute=' .. (cfg.muted and 'yes' or 'no'),
    '--audio-pitch-correction=yes', '--speed=' .. (('%.8g'):format(tempo.rate):gsub(',', '.')),
    '--input-ipc-client=fd://3',
  }
  local rtmp = live and network and path.realtime == 'rtmp' and path
  if rtmp then
    if not ffmpeg or vim.fn.executable(ffmpeg) ~= 1 then
      return nil, msg.missing_exe:format(ffmpeg or 'ffmpeg')
    end
    vim.list_extend(args, { '--no-terminal', '--no-input-terminal', '--cache=no',
      '--demuxer=rawaudio', '--demuxer-rawaudio-channels=stereo', '--demuxer-rawaudio-rate=48000',
      '--demuxer-rawaudio-format=s16le' })
    path = '-'
  elseif network then
    vim.list_extend(args, { '--no-input-terminal', '--no-msg-color', '--msg-level=all=warn' })
    if live then
      vim.list_extend(args, { '--rebase-start-time=yes', '--cache-secs=4' })
    end
    vim.list_extend(args, http.mpv(path, network))
    path = path.url
  else
    args[#args + 1] = '--no-terminal'
    args[#args + 1] = '--cache=no'
  end
  vim.list_extend(args, { '--', path })
  local fds = uv.socketpair(nil, nil, { nonblock = true }, {})
  if not fds then return nil, msg.mpv_pipe_create end
  local self = setmetatable({
    timer = uv.new_timer(),
    pipe = uv.new_pipe(false),
    generation = 0,
    pending = '',
    live = live,
    tempo = tempo,
    network = network,
    failure = failure,
    solo = solo,
    msg = msg,
  }, Audio)
  if not self.pipe or not self.timer or not self.pipe:open(fds[1]) then
    uv.fs_close(fds[1])
    uv.fs_close(fds[2])
    self:close()
    return nil, msg.mpv_pipe_open
  end
  local stdin
  if rtmp then
    stdin = feed_rtmp(self, rtmp, ffmpeg, env)
    if not stdin then
      uv.fs_close(fds[2])
      self:close()
      return nil, msg.mpv_unavailable
    end
  elseif network then
    self.log = uv.new_pipe(false)
    if not self.log then
      uv.fs_close(fds[2])
      self:close()
      return nil, msg.mpv_pipe_create
    end
  end
  local ok, child = pcall(uv.spawn, cfg.mpv, {
    args = args, env = env, stdio = { stdin, self.log, nil, fds[2] },
  }, function()
    close(self.proc)
    self:fail(msg.mpv_exit)
  end)
  if stdin then uv.fs_close(stdin) end
  uv.fs_close(fds[2]) -- only the child keeps the other end as fd 3
  if not ok or not child then
    self:close()
    return nil, msg.mpv_start
  end
  self.proc = child
  if self.log then listen(self) end
  self:timeout()
  local reading = self.pipe:read_start(function(err, data)
    if self.closed then return end
    if err or not data then return self:fail(msg.mpv_disconnected) end
    self:read(data)
  end)
  if not reading then
    self:close()
    return nil, msg.mpv_read
  end
  return self
end

return Audio
