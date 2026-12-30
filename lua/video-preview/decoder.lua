local i18n = require('video-preview.i18n')
local uv = vim.uv
local PNG = require('video-preview.png')
local http = require('video-preview.http')
local M = {}

local environment = require('video-preview.media').environment

function M.args(path, cfg, position, single)
  local scale = ('scale=%d:%d:force_original_aspect_ratio=decrease:flags=bilinear,setsar=1')
      :format(cfg.width, cfg.height)
  local filters = {}
  if cfg.live then filters[#filters + 1] = 'setpts=PTS-STARTPTS' end
  if not single then filters[#filters + 1] = ('fps=%d:start_time=0:eof_action=pass'):format(cfg.fps) end
  -- Crop the source first so zoom never allocates an oversized destination.
  local zoom = cfg.crop_zoom or 100
  if zoom > 100 then
    -- Use actual rounded crop dimensions. Integer ratios also work in
    -- locales with decimal commas, and 100% always reaches the far edge.
    local box = cfg.viewbox or { x = 50, y = 50 }
    filters[#filters + 1] = ("crop=w='max(1,round(iw*100/%d))':h='max(1,round(ih*100/%d))'"
          .. ":x=(iw-ow)*%d/10000:y=(ih-oh)*%d/10000:exact=1")
        :format(zoom, zoom, math.floor(box.x * 100 + 0.5), math.floor(box.y * 100 + 0.5))
  end
  filters[#filters + 1] = scale
  local fmt = 'rgb24'
  if (cfg.alpha or 100) < 100 then
    fmt = 'rgba'
    filters[#filters + 1] = ('format=rgba,colorchannelmixer=aa=0.%02d'):format(cfg.alpha)
  end
  local input, url = http.input(path, cfg)
  local a = vim.list_extend({ '-nostdin', '-hide_banner', '-loglevel', 'error' }, input)
  if type(path) == 'table' and cfg.request_size then
    -- Let FFmpeg advance the byte range on each read and seek. A fixed
    -- Range header would keep replaying the same bytes.
    local bytes = tostring(cfg.request_size)
    vim.list_extend(a, { '-request_size', bytes, '-short_seek_size', bytes })
  end
  if not cfg.live and (position > 0 or type(path) == 'string') then
    vim.list_extend(a, { '-ss', (('%.6f'):format(position):gsub(',', '.')) })
  end
  vim.list_extend(a, {
    '-threads', '2', '-i', url,
    '-map', type(path) == 'table' and path.index and ('0:' .. path.index) or '0:V:0',
    '-an', '-sn', '-dn', '-filter_threads', '1', '-vf', table.concat(filters, ','),
    '-c:v', 'png', '-threads', '1', '-pix_fmt', fmt, '-compression_level', '2',
  })
  if single then vim.list_extend(a, { '-frames:v', '1' }) end
  return vim.list_extend(a, { '-f', 'image2pipe', 'pipe:1' })
end

local function close(handle)
  if handle and not handle:is_closing() then handle:close() end
end

-- Pace reads rather than queueing an entire movie on the main loop. Libuv
-- backpressure blocks the writer while the next PNG waits for its deadline.
---@param path string|VideoPreview.Stream
---@param cfg table
---@param position number
---@param single boolean Decode one frame when paused
---@param on_frame fun(frame:VideoPreview.Frame, timestamp:number)
---@param on_end fun(error:string?, frames:integer)
---@param clock? fun(stamp?:number):number? Nil time stalls presentation
---@return fun() cancel
function M.start(path, cfg, position, single, on_frame, on_end, clock)
  local out, err = assert(uv.new_pipe(false)), assert(uv.new_pipe(false))
  local timer = assert(uv.new_timer())
  local msg = i18n.get(cfg.language)
  local parser = PNG.new(math.ceil(4.1 * cfg.width * cfg.height) + 65536, msg)
  local proc, status, eof, stopped
  local errors, count, deadline, network_error = '', 0, nil, nil
  local tempo = cfg.tempo or require('video-preview.tempo').new()
  local interval = 1 / cfg.fps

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
      if type(path) == 'table' then
        finish(network_error or msg.net_stream)
      else
        finish(errors ~= '' and errors or msg.decode_failed)
      end
    elseif parser:pending() then
      finish(msg.incomplete_png)
    elseif clock and count > 0 then
      -- The last PNG marks the start of the last frame, not its end.
      local t = clock()
      local tail = t and math.min(1 / cfg.fps, position + count / cfg.fps - t) or 0
      timer:start(math.max(0, math.ceil(tail * 1000 / tempo.rate)), 0, function() finish() end)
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
      if not clock then
        local left = deadline - tempo:time()
        if left > 0 then return wait(math.min(30, math.ceil(left * 1000 / tempo.rate))) end
      end
      local drop = false
      if clock then
        local master = clock(stamp)
        if stopped then return end
        if not master then return wait(12) end
        local ahead = stamp - master
        if ahead > 0.002 then return wait(math.min(30, math.ceil(ahead * 1000 / tempo.rate))) end
        -- A display stall must not make the audio wait for obsolete PNGs.
        drop = count > 0 and ahead < -math.max(0.08, 1 / cfg.fps)
      end
      if not drop then
        local sent, problem = pcall(on_frame, frame, stamp)
        if not sent then return finish(tostring(problem)) end
      end
      count = count + 1
      if not clock then deadline = math.max(deadline + interval, tempo:time()) end
      consume()
    end
    deadline = deadline or tempo:time()
    wait(0)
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
    args = M.args(path, cfg, position, single), stdio = { nil, out, err }, env = env,
  }, function(code, signal)
    close(proc)
    status = signal ~= 0 and -signal or code
    if not stopped then complete() end
  end)
  if not proc then
    finish(msg.ffmpeg_start:format(tostring(spawn_error)))
    return cancel
  end

  err:read_start(function(problem, data)
    if stopped then return end
    if data then
      local output = errors .. data
      if type(path) == 'table' then
        if output:find('429 Too Many') or output:find('HTTP error 429') or output:find('Server returned 429') then
          network_error = msg.net_rate_limited
        elseif output:find('403 Forbidden') or output:find('HTTP error 403') or output:find('Server returned 403') then
          network_error = msg.net_video_forbidden
        elseif output:lower():find('certificate verification') or output:lower():find('certificate verify') then
          network_error = msg.net_tls
        end
      end
      errors = output:sub(-2048)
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
