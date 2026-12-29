-- Resolve metadata only. Never give the original page to either media player.
local http = require('video-preview.http')
local media = require('video-preview.media')
local M = {}

---@class VideoPreview.Catalog
---@field variants VideoPreview.Stream[] One preferred stream per height, low to high
---@field sound? VideoPreview.Stream Preferred audio-only stream
---@field fallback? VideoPreview.Stream Combined variant for audio fallback
---@field thumbnail? VideoPreview.Stream
---@field tags table<string,string>
---@field duration? number
---@field uncertain? boolean The extractor could not identify individual tracks

---@class VideoPreview.Resolved
---@field video? VideoPreview.Stream
---@field audio? VideoPreview.Stream
---@field catalog? VideoPreview.Catalog
---@field info VideoPreview.MediaInfo

local function number(v)
  if type(v) == 'number' and v > 0 and v < math.huge then return v end
end

local function playable(f)
  if not http.valid(f.url) or f.has_drm == true or f.vcodec == 'images' then return false end
  -- Fragment templates need a downloader or a separate manifest, not a GET
  -- of the base URL. Native HLS formats already point at variant playlists.
  local proto = f.protocol
  return not proto or proto == 'http' or proto == 'https'
      or proto == 'm3u8' or proto == 'm3u8_native'
end

---yt-dlp orders formats from least to most preferred. Keep only the last
---usable variant for each height and discard descriptions, fragments etc.
---@param data table
---@param msg table<string,string>
---@return VideoPreview.Catalog? catalog
---@return string? error
function M.parse(data, msg)
  if type(data) ~= 'table' then return nil, msg.net_resolve end
  if data.entries or (data._type and data._type ~= 'video') then return nil, msg.net_playlist end
  if data.is_live == true or data.live_status == 'is_live' or data.live_status == 'is_upcoming' then
    return nil, msg.net_live
  end
  if data.has_drm == true then return nil, msg.net_formats end
  local cat = {
    variants = {},
    duration = number(data.duration),
    tags = media.tags({ title = data.title, artist = data.artist or data.uploader, album = data.album }),
  }
  if http.valid(data.thumbnail) then cat.thumbnail = http.stream(data.thumbnail, data.http_headers) end
  local by_height = {}
  local formats = type(data.formats) == 'table' and #data.formats > 0 and data.formats or { data }
  for _, f in ipairs(formats) do
    if type(f) == 'table' and playable(f) then
      local stream = http.stream(f.url, data.http_headers, f.http_headers)
      if f.vcodec == 'none' then
        if f.acodec ~= 'none' then cat.sound = stream end
      else
        local height = number(f.height)
        if height and height <= 65536 and height % 1 == 0 then stream.height = height end
        stream.fps = number(f.fps)
        stream.combined = f.acodec ~= 'none'
        if stream.combined then cat.fallback = stream end
        by_height[stream.height or 0] = stream
        if not f.vcodec and not stream.height then cat.uncertain = true end
      end
    end
  end
  for _, h in ipairs(vim.tbl_keys(by_height)) do
    if h ~= 0 or vim.tbl_count(by_height) == 1 then
      table.insert(cat.variants, by_height[h])
    end
  end
  table.sort(cat.variants, function(a, b) return a.height < b.height end)
  if #cat.variants == 0 and not cat.sound then return nil, msg.net_formats end
  return cat
end

---@param cat VideoPreview.Catalog
---@param quality string
---@return VideoPreview.Resolved
function M.select(cat, quality)
  local choices = cat.variants
  local chosen = choices[1]
  local cap = quality == 'best' and math.huge or tonumber(quality:match('^(%d+)p$')) or 0
  for _, stream in ipairs(choices) do
    if (stream.height or 0) <= cap then chosen = stream end
  end
  local audio = cat.sound or (chosen and chosen.combined and chosen) or cat.fallback
  return {
    catalog = cat,
    video = chosen,
    audio = audio,
    info = { tags = cat.tags, duration = cat.duration, video = chosen ~= nil, audio = audio ~= nil },
  }
end

-- Do the projection inside yt-dlp. A long recording can include tens of
-- thousands of fragments, repeated for every rendition, plus storyboards.
-- The two templates form one JSON object, including for single-URL sources.
local fields = 'url,protocol,http_headers,vcodec,acodec,height,fps,has_drm'
local projection = '{"item":%(.{_type,title,artist,uploader,album,duration,thumbnail,is_live,live_status,'
    .. fields .. '})j,"formats":%(formats.:.{' .. fields .. '}|[])j}'

---@param opts VideoPreview.Network
---@param url string
---@return string[]
function M.args(opts, url)
  return {
    opts.ytdlp.executable, '--ignore-config', '--no-plugin-dirs', '--no-cache-dir',
    '--no-cookies', '--no-cookies-from-browser', '--no-remote-components',
    '--no-js-runtimes', '--js-runtimes', 'node',
    '--no-playlist', '--flat-playlist', '--playlist-items', '1',
    '--simulate', '--skip-download', '--print', projection, '--no-progress',
    '--retries', '0', '--extractor-retries', '0',
    '--socket-timeout', tostring(math.ceil(opts.timeout / 1000)), '--', url,
  }
end

---@param url string
---@param network VideoPreview.Network
---@param msg table<string,string>
---@param done fun(catalog?: VideoPreview.Catalog, problem?: string)
---@return vim.SystemObj?
function M.resolve(url, network, msg, done)
  if not network.ytdlp.enabled or vim.fn.executable(network.ytdlp.executable) ~= 1 then
    done(nil, msg.net_missing)
    return
  end
  local env = media.environment()
  env.PYTHONDONTWRITEBYTECODE, env.NODE_DISABLE_COMPILE_CACHE = '1', '1'
  env.NODE_COMPILE_CACHE, env.DENO_DIR = nil, nil
  local parts, bytes, failed, job = {}, 0, false, nil
  local diagnostic = ''
  local ok
  local command = M.args(network, url)
  -- Respect an explicit system trust bundle without disabling TLS checks.
  if env.SSL_CERT_FILE and env.SSL_CERT_FILE ~= '' then
    table.insert(command, 2, 'no-certifi')
    table.insert(command, 2, '--compat-options')
  end
  ok, job = pcall(vim.system, command, {
    timeout = network.ytdlp.timeout,
    env = env,
    clear_env = true,
    -- Classify common failures in RAM. stderr can contain signed addresses.
    stderr = function(_, data)
      if data then diagnostic = (diagnostic .. data):sub(-4096) end
    end,
    stdout = function(err, data)
      if err then failed = true end
      if not data or failed then return end
      bytes = bytes + #data
      if bytes > 16 * 1024 * 1024 then
        failed = msg.net_size
        if job then job:close() end
        return
      end
      parts[#parts + 1] = data
    end,
  }, vim.schedule_wrap(function(result)
    if failed == msg.net_size then return done(nil, failed) end
    if failed or result.code ~= 0 or bytes == 0 then
      local err = diagnostic:lower()
      if result.code == 124 or err:find('timed out') then return done(nil, msg.net_extract_timeout) end
      if err:find('certificate verify failed') then return done(nil, msg.net_tls) end
      if err:find('sign in') or err:find('login required') or err:find('private video') then
        return done(nil, msg.net_auth)
      end
      if err:find('http error 403') or err:find('http error 429') then return done(nil, msg.net_refused) end
      return done(nil, msg.net_resolve)
    end
    local valid, cat, reason = pcall(function()
      local output = vim.json.decode(table.concat(parts), { luanil = { object = true, array = true } })
      local item = output.item
      item.formats = output.formats
      return M.parse(item, msg)
    end)
    parts = {}
    if not valid then return done(nil, msg.net_resolve) end
    done(cat, reason)
  end))
  if ok then return job end
  done(nil, msg.net_resolve)
end

return M
