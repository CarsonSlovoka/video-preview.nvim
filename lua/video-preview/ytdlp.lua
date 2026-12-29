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

---@param opts VideoPreview.Network
---@param url string
---@return string[]
function M.args(opts, url)
  return {
    opts.ytdlp.executable, '--ignore-config', '--no-plugin-dirs', '--no-cache-dir',
    '--no-cookies', '--no-cookies-from-browser', '--no-remote-components',
    '--no-js-runtimes', '--js-runtimes', 'node',
    '--no-playlist', '--flat-playlist', '--playlist-items', '1',
    '--simulate', '--skip-download', '--dump-single-json', '--no-progress',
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
  local ok
  ok, job = pcall(vim.system, M.args(network, url), {
    timeout = network.timeout,
    env = env,
    clear_env = true,
    stderr = false,
    stdout = function(err, data)
      if err then failed = true end
      if not data or failed then return end
      bytes = bytes + #data
      if bytes > 16 * 1024 * 1024 then
        failed = true
        if job then job:close() end
        return
      end
      parts[#parts + 1] = data
    end,
  }, vim.schedule_wrap(function(result)
    if failed or result.code ~= 0 then
      return done(nil, result.code == 124 and msg.net_timeout or msg.net_resolve)
    end
    local valid, cat, reason = pcall(function()
      return M.parse(vim.json.decode(table.concat(parts), { luanil = { object = true, array = true } }), msg)
    end)
    parts = {}
    if not valid then return done(nil, msg.net_resolve) end
    done(cat, reason)
  end))
  if ok then return job end
  done(nil, msg.net_resolve)
end

return M
