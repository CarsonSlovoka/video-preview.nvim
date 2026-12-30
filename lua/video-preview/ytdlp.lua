-- Resolve metadata only. Never give the original page to either media player.
local http = require('video-preview.http')
local media = require('video-preview.media')
local M = {}

---@class VideoPreview.Catalog
---@field live? boolean
---@field protocol? 'hls'|'dash'|'http'
---@field dash? VideoPreview.Stream MPD advertised by a segmented representation
---@field manifest_info? VideoPreview.MediaInfo Metadata for a probed master playlist
---@field variants VideoPreview.Stream[] One preferred stream per height, low to high
---@field videos VideoPreview.Stream[] All supported video formats in extractor order
---@field rejected table<string,boolean> Private URLs rejected in this catalog
---@field ranges? boolean Configured FFmpeg can limit HTTP request size
---@field sounds VideoPreview.Stream[] Audio-only formats in extractor order
---@field audio_rejected table<string,boolean> Failed audio URLs, per catalog
---@field sound? VideoPreview.Stream Preferred audio-only stream
---@field replacement? VideoPreview.Stream Working audio candidate across video changes
---@field fallback? VideoPreview.Stream Combined variant for audio fallback
---@field thumbnail? VideoPreview.Stream
---@field tags table<string,string>
---@field duration? number
---@field uncertain? boolean The extractor could not identify individual tracks

---@class VideoPreview.Resolved
---@field live? boolean
---@field protocol? 'hls'|'dash'|'http'|'rtsp'|'rtmp'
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
---usable variant for each menu entry, but retain alternatives for HTTP 403.
---@param data table
---@param msg table<string,string>
---@return VideoPreview.Catalog? catalog
---@return string? error
function M.parse(data, msg)
  if type(data) ~= 'table' then return nil, msg.net_resolve end
  if data.entries or (data._type and data._type ~= 'video') then return nil, msg.net_playlist end
  if data.live_status == 'is_upcoming' then return nil, msg.net_live end
  local live = data.is_live == true or data.live_status == 'is_live'
  if data.has_drm == true then return nil, msg.net_formats end
  local cat = {
    variants = {},
    videos = {},
    rejected = {},
    sounds = {},
    audio_rejected = {},
    live = live,
    duration = not live and number(data.duration) or nil,
    tags = media.tags({ title = data.title, artist = data.artist or data.uploader, album = data.album }),
  }
  if http.valid(data.thumbnail) then cat.thumbnail = http.stream(data.thumbnail, data.http_headers) end
  local by_height = {}
  local formats = type(data.formats) == 'table' and #data.formats > 0 and data.formats or { data }
  for _, f in ipairs(formats) do
    if type(f) == 'table' and f.protocol == 'http_dash_segments'
        and f.has_drm ~= true and f.vcodec ~= 'images' and http.valid(f.manifest_url) then
      -- The base URL may be a single fragment. Only the manifest is playable.
      cat.dash = http.stream(f.manifest_url, data.http_headers, f.http_headers)
    elseif type(f) == 'table' and playable(f) then
      local stream = http.stream(f.url, data.http_headers, f.http_headers)
      stream.hls = stream.hls or f.protocol == 'm3u8' or f.protocol == 'm3u8_native'
      local options = f.downloader_options or data.downloader_options
      local size = type(options) == 'table' and number(options.http_chunk_size)
      if not stream.hls and size and size >= 65536 and size % 1 == 0 then
        stream.chunk_size = math.min(size, 4 * 1024 * 1024)
      end
      stream.language = type(f.language) == 'string' and f.language or nil
      stream.codec = type(f.acodec) == 'string' and f.acodec or nil
      if f.vcodec == 'none' then
        if f.acodec ~= 'none' then
          table.insert(cat.sounds, stream)
          cat.sound = stream
        end
      else
        local height = number(f.height)
        if height and height <= 65536 and height % 1 == 0 then stream.height = height end
        stream.fps = number(f.fps)
        table.insert(cat.videos, stream)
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
  if #cat.variants == 0 and not cat.sound and not cat.dash then return nil, msg.net_formats end
  return cat
end

---@param cat VideoPreview.Catalog
---@param chosen? VideoPreview.Stream
---@return VideoPreview.Resolved
local function pair(cat, chosen)
  local audio = cat.replacement or cat.sound or (chosen and chosen.combined and chosen) or cat.fallback
  return {
    catalog = cat,
    video = chosen,
    audio = audio,
    live = cat.live,
    protocol = cat.protocol or ((chosen or audio) and (chosen or audio).hls and 'hls' or 'http'),
    info = cat.manifest_info or { tags = cat.tags, duration = cat.duration, video = chosen ~= nil, audio = audio ~= nil },
  }
end

---Keep the video selection. Prefer an independent track in the same
---language, then a combined stream. Never retry a failed URL in this catalog.
---@param result VideoPreview.Resolved
---@return VideoPreview.Resolved?
function M.alternative_audio(result)
  local cat, current = result.catalog, result.audio
  if not cat or not current then return end
  cat.audio_rejected[current.url] = true
  local language = (cat.sound or current).language
  local best, score
  local function usable(stream)
    return not cat.audio_rejected[stream.url] and not cat.rejected[stream.url]
        and not (language and stream.language and stream.language ~= language)
  end
  local function consider(stream)
    if not usable(stream) then return end
    local rank = (stream.language == language and 4 or 0)
        + (stream.hls ~= current.hls and 2 or 0) + (stream.codec ~= current.codec and 1 or 0)
    if not score or rank > score then best, score = stream, rank end
  end
  for i = #cat.sounds, 1, -1 do consider(cat.sounds[i]) end
  if not best then
    -- Prefer the smallest combined stream with a known audio codec.
    for _, stream in ipairs(cat.videos) do
      if stream.combined and stream.codec and usable(stream)
          and (not best or (stream.height or math.huge) < (best.height or math.huge)) then
        best = stream
      end
    end
  end
  if not best then return end
  cat.replacement = best
  return vim.tbl_extend('force', result, { audio = best })
end

---Try a distinct URL without another page lookup. Prefer the same height,
---then descending heights. At equal height try a different transport first.
---Do not hand a known rejected combined stream back to mpv as audio.
---@param result VideoPreview.Resolved
---@return VideoPreview.Resolved?
function M.alternative(result)
  local cat, current = result.catalog, result.video
  if not cat or not current then return end
  cat.rejected[current.url] = true
  local best, score
  for i = #cat.videos, 1, -1 do
    local stream = cat.videos[i]
    local h = stream.height or 0
    if h <= (current.height or 0) and (h > 0 or not current.height)
        and not cat.rejected[stream.url] then
      local rank = h * 2 + (stream.hls ~= current.hls and 1 or 0)
      if not score or rank > score then best, score = stream, rank end
    end
  end
  if not best then return end
  local next_pair = pair(cat, best)
  if next_pair.audio and (cat.rejected[next_pair.audio.url] or cat.audio_rejected[next_pair.audio.url]) then
    next_pair.audio = nil
    for i = #cat.videos, 1, -1 do
      local stream = cat.videos[i]
      if stream.combined and not cat.rejected[stream.url] and not cat.audio_rejected[stream.url] then
        next_pair.audio = stream
        break
      end
    end
    next_pair.info.audio = next_pair.audio ~= nil
  end
  return next_pair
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
  return pair(cat, chosen)
end

-- Do the projection inside yt-dlp. A long recording can include tens of
-- thousands of fragments, repeated for every rendition, plus storyboards.
-- The two templates form one JSON object, including for single-URL sources.
local fields = 'url,manifest_url,protocol,http_headers,vcodec,acodec,language,height,fps,has_drm,downloader_options'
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
      if err:find('will begin in') or err:find('scheduled for') or err:find('premieres in') then
        return done(nil, msg.net_live)
      end
      if err:find('certificate verify failed') then return done(nil, msg.net_tls) end
      if err:find('sign in') or err:find('login required') or err:find('private video') then
        return done(nil, msg.net_auth)
      end
      if err:find('http error 429') then return done(nil, msg.net_rate_limited) end
      if err:find('http error 403') then return done(nil, msg.net_refused) end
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
