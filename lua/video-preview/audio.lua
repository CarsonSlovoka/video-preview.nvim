-- mpv owns the audio device and clock. Only newline-delimited JSON travels
-- over the anonymous socket pair. Never create a filesystem IPC endpoint.
local i18n = require('video-preview.i18n')
local uv = vim.uv
local http = require('video-preview.http')

---@class VideoPreview.Audio
---@field tempo VideoPreview.Tempo
---@field pipe uv.uv_pipe_t Anonymous duplex JSON IPC
---@field proc? uv.uv_process_t
---@field timer uv.uv_timer_t Startup, seek or delayed release timer
---@field generation integer Reject replies from an obsolete seek
---@field network? VideoPreview.Network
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
  -- mpv also exits on IPC EOF. Do not leave a child behind on VimLeavePre.
  if self.proc and not self.proc:is_closing() then
    self.proc:kill('sigkill')
  end
end

function Audio:fail(reason)
  if self.closed then return end
  self:close()
  vim.schedule(function() self.failure(reason) end)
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
    if offset == 0 then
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
  local event, id = msg.event, msg.request_id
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
    self.loaded = true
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

---@param path string|VideoPreview.Stream
---@param network? VideoPreview.Network
---@return VideoPreview.Audio? audio
---@return string? error
---@param tempo? VideoPreview.Tempo
function Audio.open(path, cfg, failure, solo, msg, network, tempo)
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
    '--no-config', '--no-load-scripts', '--no-ytdl', '--no-terminal',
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
  if network then
    vim.list_extend(args, http.mpv(path, network))
    path = path.url
  else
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
  local ok, child = pcall(uv.spawn, cfg.mpv, {
    args = args, env = env, stdio = { nil, nil, nil, fds[2] },
  }, function()
    close(self.proc)
    self:fail(msg.mpv_exit)
  end)
  uv.fs_close(fds[2]) -- only the child keeps the other end as fd 3
  if not ok or not child then
    self:close()
    return nil, msg.mpv_start
  end
  self.proc = child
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
