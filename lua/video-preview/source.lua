local http = require('video-preview.http')
local media = require('video-preview.media')
local ytdlp = require('video-preview.ytdlp')
local manifest = require('video-preview.manifest')
local M = {}

---@class VideoPreview.Network
---@field rtsp_transport 'tcp'|'udp'
---@field enabled boolean
---@field timeout integer Milliseconds per operation
---@field cache {enabled:boolean, max_bytes:integer} Forward packet buffer in mpv
---@field reconnect {enabled:boolean, attempts:integer, delay:integer}
---@field ytdlp {enabled:boolean, executable:string, timeout:integer, quality:string, playlist:false, thumbnail:boolean}

---@class VideoPreview.Source
---@field url string Private original URL, used again on expiry
---@field route 'auto'|'direct'|'site'
---@field realtime? 'rtsp'|'rtmp'
---@field live boolean Current playback uses the live edge
---@field live_override? boolean Explicit live or VOD selection for this URL
---@field quality string
---@field label string Host only, safe for the buffer name
---@field resolved? VideoPreview.Resolved
---@field audio_fallbacks? integer Audio format changes since open
---@field fallbacks? integer Alternative formats tried since open or manual selection
---@field attempts integer Consecutive retries, reset after sustained progress
---@field last? number Last observed playback position
---@field since? number Monotonic time of last delivered frame or audio update
---@field progress? number Playback position at the beginning of this attempt
---@field retry? uv.uv_timer_t
---@field state? 'resolving'|'reconnecting'|'buffering'
---@field epoch integer Invalidate callbacks when the source is replaced

---@type VideoPreview.Network
M.defaults = {
  enabled = true,
  timeout = 15000,
  rtsp_transport = 'tcp',
  cache = { enabled = true, max_bytes = 33554432 },
  reconnect = { enabled = true, attempts = 3, delay = 1000 },
  ytdlp = { enabled = true, executable = 'yt-dlp', timeout = 60000, quality = '720p', playlist = false, thumbnail = true },
}

function M.quality(value)
  return value == 'best' or value == 'worst' or (type(value) == 'string'
    and value:match('^[1-9]%d*p$') ~= nil and #value <= 6 and tonumber(value:sub(1, -2)) <= 65536)
end

function M.validate(opts, msg)
  local function visit(obj, schema, path)
    for key, value in pairs(obj) do
      local expected = schema[key]
      local name = path .. '.' .. tostring(key)
      assert(expected ~= nil, msg.unknown_option:format(name))
      assert(type(value) == type(expected), msg.invalid_value:format(name))
      if type(expected) == 'table' then visit(value, expected, name) end
    end
  end
  assert(type(opts) == 'table', msg.invalid_value:format('network'))
  visit(opts, M.defaults, 'network')
  local function range(key, n, lo, hi)
    assert(n % 1 == 0 and n >= lo and n <= hi, msg.invalid_value:format('network.' .. key))
  end
  assert(opts.rtsp_transport == 'tcp' or opts.rtsp_transport == 'udp',
    msg.invalid_value:format('network.rtsp_transport'))
  range('ytdlp.timeout', opts.ytdlp.timeout, 100, 600000)
  range('timeout', opts.timeout, 100, 600000)
  range('reconnect.attempts', opts.reconnect.attempts, 0, 10)
  range('reconnect.delay', opts.reconnect.delay, 0, 60000)
  range('cache.max_bytes', opts.cache.max_bytes, 1, 2147483647)
  assert(M.quality(opts.ytdlp.quality), msg.net_quality)
  assert(not opts.ytdlp.playlist, msg.net_playlist)
  assert(opts.ytdlp.executable:match('%S') and not opts.ytdlp.executable:find('%c'),
    msg.invalid_value:format('network.ytdlp.executable'))
end

local extensions = {}
for ext in ('mp4 m4v mov mkv webm avi mpg mpeg ts m2ts flv 3gp ogv wmv m3u8 mpd '
  .. 'm4a m4b mp3 aac opus ogg oga flac wav aiff wma weba'):gmatch('%S+') do
  extensions[ext] = true
end

---@param path string
---@param opts VideoPreview.OpenOptions
---@param network VideoPreview.Network
---@param msg table<string,string>
---@return VideoPreview.Source? source Nil for local paths
---@return string? problem
function M.new(path, opts, network, msg)
  if opts.live ~= nil and type(opts.live) ~= 'boolean' then return nil, msg.invalid_value:format('live') end
  local quality = opts.quality or network.ytdlp.quality
  if opts.quality ~= nil and not M.quality(opts.quality) then return nil, msg.net_quality end
  local route = opts.source == nil and 'auto' or opts.source
  if route ~= 'auto' and route ~= 'direct' and route ~= 'site' then return nil, msg.net_route end
  if not path:match('^[%a][%w+.-]*://') and route == 'auto' and not opts.live then return end
  if not http.valid(path, true) then return nil, msg.net_url end
  if not network.enabled then return nil, msg.net_disabled end
  local url = path:gsub('^%a+', string.lower)
  local host = url:match('^%a+://([^/?#]+)'):lower()
  local realtime = url:match('^(rtsp)://') or url:match('^(rtmp)://')
  if realtime then
    if route == 'site' then return nil, msg.net_route end
    if opts.live == false then return nil, msg.invalid_value:format('live') end
    route = 'direct'
  end
  if #host > 255 then return nil, msg.net_url end
  if route == 'auto' then
    local ext = url:match('^[^?#]+'):lower():match('%.(%w+)$')
    local domain = '.' .. host:gsub(':%d+$', '')
    if domain:match('%.youtube%.com$') or domain:match('%.youtu%.be$')
        or domain:match('%.youtube%-nocookie%.com$') then
      route = 'site'
    elseif extensions[ext] then
      route = 'direct'
    end
  end
  if route == 'site' and (not network.ytdlp.enabled or vim.fn.executable(network.ytdlp.executable) ~= 1) then
    return nil, msg.net_missing
  end
  return {
    url = url,
    label = host,
    route = route,
    quality = quality,
    attempts = 0,
    epoch = 0,
    realtime = realtime,
    live_override = opts.live,
    live = opts.live == true or realtime ~= nil
  }
end

---Match byte columns like nvim_win_get_cursor. Strip unbalanced markup.
---@param line string
---@param column? integer Zero based. Omit to take the first URL.
---@return string?
function M.extract(line, column)
  local start = 1
  while true do
    local a, b = line:find("[%a]+://[^%s<>\"'\096]+", start)
    if not a then return end
    local url = line:sub(a, b):gsub('[,.;!]+$', '')
    for _, pair in ipairs({ '()', '[]', '{}' }) do
      local left, right = pair:sub(1, 1), pair:sub(2)
      local _, opens = url:gsub('%' .. left, '')
      local _, closes = url:gsub('%' .. right, '')
      while closes > opens and url:sub(-1) == right do
        url, closes = url:sub(1, -2), closes - 1
      end
    end
    if (not column or (column >= a - 1 and column < a - 1 + #url)) and http.valid(url, true) then
      return url
    end
    start = b + 1
  end
end

-- Ask the actual executable once. Vendor builds may backport HTTP options.
local range_support = {}

---@param s VideoPreview.Player
---@param cat VideoPreview.Catalog
---@param ready fun()
local function check_ranges(s, cat, ready)
  local exe, epoch = s.cfg.ffmpeg, s.net.epoch
  if s.force_audio or not vim.iter(cat.videos):any(function(v) return v.chunk_size ~= nil end) then
    return ready()
  end
  if range_support[exe] ~= nil then
    cat.ranges = range_support[exe]
    return ready()
  end
  local ok, job = pcall(vim.system, { exe, '-hide_banner', '-h', 'protocol=http' }, {
    env = media.environment(), clear_env = true, timeout = 3000,
  }, vim.schedule_wrap(function(r)
    if s.closed or s.net.epoch ~= epoch then return end
    s.probe = nil
    if r.code == 0 then
      local help = (r.stdout or '') .. (r.stderr or '')
      cat.ranges = help:find('%s%-request_size%s') ~= nil and help:find('%s%-short_seek_size%s') ~= nil
      range_support[exe] = cat.ranges
    end
    ready()
  end))
  if ok then s.probe = job else ready() end
end

local curl_support = {}

---Check only when a possible mpv input has a chunk hint. The curl backend
---is optional, even between builds of the same mpv version.
---@param s VideoPreview.Player
---@param cat VideoPreview.Catalog
---@param ready fun()
local function check_audio_ranges(s, cat, ready)
  local exe, epoch = s.cfg.audio.mpv, s.net.epoch
  if not (s.force_audio or s.sound or #cat.variants == 0) then return ready() end
  local streams = {}
  for _, list in ipairs({ cat.sounds, cat.videos }) do
    for _, stream in ipairs(list) do
      if stream.chunk_size and (list == cat.sounds or stream.combined) then
        streams[#streams + 1] = stream
      end
    end
  end
  if #streams == 0 then return ready() end
  local function apply()
    for _, stream in ipairs(streams) do stream.curl_ranges = curl_support[exe] end
    ready()
  end
  if curl_support[exe] ~= nil then return apply() end
  local ok, job = pcall(vim.system, { exe, '--no-config', '--no-load-scripts', '--list-options' }, {
    env = media.environment(), clear_env = true, timeout = 3000,
  }, vim.schedule_wrap(function(r)
    if s.closed or s.net.epoch ~= epoch then return end
    s.probe = nil
    if r.code == 0 then
      curl_support[exe] = (r.stdout or ''):find('%-%-curl%-max%-request%-size%s') ~= nil
    end
    apply()
  end))
  if ok then s.probe = job else ready() end
end

---The player owns at most one active metadata job. All completions run
---on the main loop, including failure to spawn a tool.
---@param s VideoPreview.Player
---@param done fun(result?: VideoPreview.Resolved, problem?: string, permanent?: boolean)
function M.resolve(s, done)
  local net, cfg, msg = s.net, s.cfg, s.msg
  local epoch = net.epoch
  local function active() return not s.closed and net.epoch == epoch end
  local function site()
    if not active() then return end
    s.probe = ytdlp.resolve(net.url, cfg.network, msg, function(cat, error)
      if not active() then return end
      s.probe = nil
      if not cat then
        return done(nil, error, error == msg.net_playlist or error == msg.net_live
          or error == msg.net_formats or error == msg.net_missing or error == msg.net_size
          or error == msg.net_auth or error == msg.net_tls or error == msg.net_rate_limited)
      end
      net.route = 'site'
      if cat.dash and #cat.variants == 0 and not (s.force_audio and cat.sound) then
        if not cfg.ffprobe then return done(nil, msg.net_dash_probe, true) end
        s.probe = media.probe(cat.dash, cfg, function(info)
          if not active() then return end
          s.probe = nil
          if not info or info.protocol ~= 'dash' then return done(nil, msg.net_dash_probe) end
          done(manifest.resolve(cat.dash, info, net.quality, cat))
        end)
        if not s.probe then return done(nil, msg.net_dash_probe, true) end
        return
      end
      local result = ytdlp.select(cat, net.quality)
      if cat.uncertain and #cat.variants == 1 and not cat.sound then
        s.probe = media.probe(result.video, cfg, function(info)
          if not active() then return end
          s.probe = nil
          if info then
            info.tags = vim.tbl_extend('keep', cat.tags, info.tags)
            result.info = info
          end
          done(result)
        end)
        if s.probe then return end
      end
      check_ranges(s, cat, function()
        check_audio_ranges(s, cat, function() done(result) end)
      end)
    end)
  end
  if net.route == 'site' then return site() end
  local stream = http.direct(net.url)
  local function direct(info)
    done(manifest.resolve(stream, info or {}, net.quality))
  end
  local probe = cfg.ffprobe and vim.fn.executable(cfg.ffprobe) == 1
  local extractor = cfg.network.ytdlp
  if not probe then
    if net.route == 'auto' and extractor.enabled and vim.fn.executable(extractor.executable) == 1 then
      return site()
    end
    return direct()
  end
  s.probe = media.probe(stream, cfg, function(info)
    if not active() then return end
    s.probe = nil
    if info and (info.video or info.audio) then return direct(info) end
    if net.route == 'auto' and extractor.enabled then return site() end
    done(nil, msg.net_probe)
  end)
  if not s.probe then done(nil, msg.net_probe) end
end

function M.choices(cat)
  local values = {}
  for i = #cat.variants, 1, -1 do
    local height = cat.variants[i].height
    if height then values[#values + 1] = height .. 'p' end
  end
  return values
end

M.select = ytdlp.select
M.alternative = ytdlp.alternative
M.alternative_audio = ytdlp.alternative_audio
return M
