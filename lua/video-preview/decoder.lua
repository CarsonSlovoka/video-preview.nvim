local uv = vim.uv
local PNG = require('video-preview.png')
local M = {}

-- Do not inherit FFmpeg's opt-in report file, even from a debugging shell.
local function environment()
  local env = vim.fn.environ()
  env.FFREPORT = nil
  return env
end

-- Duration is optional. Decoding can start while ffprobe is still running.
function M.probe(path, config, callback)
  if not config.ffprobe or vim.fn.executable(config.ffprobe) ~= 1 then return end
  local ok, job = pcall(vim.system, {
    config.ffprobe, '-v', 'error', '-protocol_whitelist', 'file',
    '-select_streams', 'V:0', '-show_entries', 'stream=duration:format=duration',
    '-of', 'json', path,
  }, {
    env = environment(), clear_env = true, timeout = 5000, stderr = false,
  }, vim.schedule_wrap(function(result)
    if result.code ~= 0 then return end
    local valid, info = pcall(vim.json.decode, result.stdout or '')
    if not valid or type(info) ~= 'table' then return end
    local stream = (info.streams or {})[1] or {}
    local length = tonumber(stream.duration) or tonumber((info.format or {}).duration)
    if length and length > 0 and length < math.huge then callback(length) end
  end))
  if ok then return job end
end

local function args(path, cfg, position, single)
  local scale = ('scale=%d:%d:force_original_aspect_ratio=decrease:flags=bilinear,setsar=1')
      :format(cfg.width, cfg.height)
  local filters = single and scale or ('fps=%d:start_time=0:eof_action=pass,'):format(cfg.fps) .. scale
  local a = {
    '-nostdin', '-hide_banner', '-loglevel', 'error', '-protocol_whitelist', 'file',
    '-threads', '2', '-ss', ('%.6f'):format(position):gsub(',', '.'), '-i', path,
    '-map', '0:V:0', '-an', '-sn', '-dn', '-filter_threads', '1', '-vf', filters,
    '-c:v', 'png', '-threads', '1', '-pix_fmt', 'rgb24', '-compression_level', '2',
  }
  if single then vim.list_extend(a, { '-frames:v', '1' }) end
  return vim.list_extend(a, { '-f', 'image2pipe', 'pipe:1' })
end

local function close(handle)
  if handle and not handle:is_closing() then handle:close() end
end

-- Pace reads rather than queueing an entire movie on the main loop. Libuv
-- backpressure blocks the writer while the next PNG waits for its deadline.
function M.start(path, cfg, position, single, on_frame, on_end, clock)
  local out, err = assert(uv.new_pipe(false)), assert(uv.new_pipe(false))
  local timer = assert(uv.new_timer())
  local parser = PNG.new(4 * cfg.width * cfg.height + 65536)
  local proc, status, eof, stopped
  local errors, count, deadline = '', 0, nil
  local interval = 1e9 / cfg.fps

  local function cancel()
    if stopped then return end
    stopped = true
    close(timer)
    close(out)
    close(err)
    if proc and not status and not proc:is_closing() then
      proc:kill('sigkill')
    end
    -- The exit callback owns the process handle and reaps the child.
  end

  local function finish(reason)
    if stopped then return end
    cancel()
    vim.schedule(function() on_end(reason, count) end)
  end

  local function complete()
    if not status or not eof or not err:is_closing() then return end
    if status ~= 0 then
      finish(errors ~= '' and errors or 'FFmpeg 解碼失敗')
    elseif #parser.bytes > 0 then
      finish('FFmpeg 傳回不完整的 PNG')
    elseif clock and count > 0 then
      -- The last PNG marks the start of the last frame, not its end.
      local t = clock()
      local tail = t and math.min(1 / cfg.fps, position + count / cfg.fps - t) or 0
      timer:start(math.max(0, math.ceil(tail * 1000)), 0, function() finish() end)
    else
      finish()
    end
  end

  local read
  local function consume(data)
    if stopped then return end
    local ok, frame = pcall(parser.take, parser, data)
    if not ok then return finish(frame) end
    if not frame then
      if not data then out:read_start(read) end
      return
    end
    if data then out:read_stop() end
    local stamp = position + count / cfg.fps
    local present
    local function wait(ms)
      timer:start(ms, 0, vim.schedule_wrap(present))
    end
    present = function()
      if stopped then return end
      local drop = false
      if clock then
        local master = clock(stamp)
        if stopped then return end
        if not master then return wait(12) end
        local ahead = stamp - master
        if ahead > 0.002 then return wait(math.min(30, math.ceil(ahead * 1000))) end
        -- A display stall must not make the audio wait for obsolete PNGs.
        drop = count > 0 and ahead < -math.max(0.08, 1 / cfg.fps)
      end
      if not drop then
        local sent, problem = pcall(on_frame, frame, stamp)
        if not sent then return finish(tostring(problem)) end
      end
      count = count + 1
      if not clock then deadline = math.max(deadline + interval, uv.hrtime()) end
      consume()
    end
    local now = uv.hrtime()
    deadline = deadline or now
    wait(clock and 0 or math.max(0, math.ceil((deadline - now) / 1e6)))
  end

  read = function(problem, data)
    if stopped then return end
    if problem then return finish(problem) end
    if data then return consume(data) end
    eof = true
    close(out)
    complete()
  end

  local env = {}
  for k, v in pairs(environment()) do env[#env + 1] = k .. '=' .. v end
  local spawn_error
  proc, spawn_error = uv.spawn(cfg.ffmpeg, {
    args = args(path, cfg, position, single), stdio = { nil, out, err }, env = env,
  }, function(code, signal)
    close(proc)
    status = signal ~= 0 and -signal or code
    if not stopped then complete() end
  end)
  if not proc then
    finish('無法啟動 FFmpeg ' .. tostring(spawn_error))
    return cancel
  end

  err:read_start(function(problem, data)
    if stopped then return end
    if data then
      errors = (errors .. data):sub(-2048)
    else
      if problem then errors = problem end
      close(err)
      complete()
    end
  end)
  out:read_start(read)
  return cancel
end

return M
