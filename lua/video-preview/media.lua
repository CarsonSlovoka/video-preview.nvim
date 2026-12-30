-- Only request the metadata needed by the player. Never ask for packet data,
-- attachment payloads, or arbitrary (potentially very large) tags.
local i18n = require('video-preview.i18n')
local PNG = require('video-preview.png')
local http = require('video-preview.http')
local M = {}

---@class VideoPreview.ManifestTrack
---@field index integer Video stream index for FFmpeg -map
---@field height integer Source video height

---@class VideoPreview.MediaInfo
---@field protocol? 'hls'|'dash'
---@field tracks? VideoPreview.ManifestTrack[] One entry per usable manifest video stream
---@field video? boolean
---@field audio? boolean
---@field duration? number Seconds
---@field audio_duration? number
---@field video_duration? number
---@field tags? table<string,string>
---@field details? string
---@field cover? integer Embedded image stream index


function M.environment()
  local env = vim.fn.environ()
  env.FFREPORT = nil
  return env
end

function M.tags(raw)
  local tags = {}
  for key, value in pairs(raw or {}) do
    if type(value) == 'string' then
      local clean = vim.trim(value:gsub('%c', ' '):gsub(' +', ' '))
      if clean ~= '' then tags[key:lower()] = vim.fn.strcharpart(clean, 0, 512) end
    end
  end
  return tags
end

local function duration(value)
  local n = tonumber(value)
  if n and n > 0 and n < math.huge then return n end
end

---@return VideoPreview.MediaInfo
function M.describe(info, language)
  local msg = i18n.get(language)
  local format = info.format or {}
  local media = { tags = M.tags(format.tags), duration = duration(format.duration) }
  if format.format_name == 'hls' or format.format_name == 'dash' then
    media.protocol, media.tracks = format.format_name, {}
  end
  for _, stream in ipairs(info.streams or {}) do
    local flags = stream.disposition or {}
    if stream.codec_type == 'audio' and not media.audio then
      media.audio = true
      media.audio_duration = duration(stream.duration)
      local details = {}
      if stream.codec_name then details[#details + 1] = stream.codec_name:upper() end
      local rate = tonumber(stream.sample_rate)
      if rate then details[#details + 1] = ('%g kHz'):format(rate / 1000) end
      if stream.channels == 1 then
        details[#details + 1] = msg.mono
      elseif stream.channels == 2 then
        details[#details + 1] = msg.stereo
      elseif stream.channels then
        details[#details + 1] = msg.channels:format(stream.channels)
      end
      media.details = table.concat(details, '  ·  ')
      media.tags = vim.tbl_extend('keep', media.tags, M.tags(stream.tags))
    elseif stream.codec_type == 'video' then
      if flags.attached_pic == 1 then
        local comment = M.tags(stream.tags).comment or ''
        if not media.cover or comment:lower():find('front', 1, true) then
          media.cover = stream.index
        end
      elseif flags.timed_thumbnails ~= 1 then
        if not media.video then media.video_duration = duration(stream.duration) end
        media.video = true
        if media.tracks and type(stream.height) == 'number' and stream.height > 0
            and type(stream.index) == 'number' and stream.index >= 0 then
          table.insert(media.tracks, { index = stream.index, height = stream.height })
        end
      end
    end
  end
  return media
end

local function run(cmd, timeout, callback)
  local ok, job = pcall(vim.system, cmd, {
    env = M.environment(), clear_env = true, timeout = timeout, stderr = false, text = false,
  }, vim.schedule_wrap(function(result)
    callback(result.code == 0 and result.stdout or nil)
  end))
  if ok then return job end
end

function M.probe(path, cfg, callback)
  if not cfg.ffprobe or vim.fn.executable(cfg.ffprobe) ~= 1 then return end
  local input, url = http.input(path, cfg)
  local cmd = vim.list_extend({ cfg.ffprobe, '-v', 'error' }, input)
  vim.list_extend(cmd, { '-show_entries',
    'stream=index,codec_type,codec_name,sample_rate,channels,duration,height:stream_disposition=attached_pic,timed_thumbnails'
    .. ':stream_tags=title,artist,album,comment:format=format_name,duration:format_tags=title,artist,album',
    '-of', 'json', url,
  })
  return run(cmd, type(path) == 'table' and cfg.network.timeout or 5000, function(bytes)
    local ok, info = pcall(vim.json.decode, bytes or '')
    if ok and type(info) == 'table' then callback(M.describe(info, cfg.language)) else callback(nil) end
  end)
end

-- An attached picture is a single stream, independent of the playback cursor.
-- Decode it once and reuse its placement even after seeks or a replay.
function M.cover(path, cfg, index, callback)
  local input, url = http.input(path, cfg)
  local cmd = vim.list_extend({ cfg.ffmpeg, '-nostdin', '-v', 'error' }, input)
  vim.list_extend(cmd, {
    '-threads', '1', '-i', url, '-map', '0:' .. index, '-an', '-sn', '-dn',
    '-frames:v', '1', '-filter_threads', '1', '-vf',
    'scale=512:512:force_original_aspect_ratio=decrease,setsar=1',
    '-pix_fmt', 'rgb24', '-c:v', 'png', '-threads', '1', '-f', 'image2pipe', 'pipe:1',
  })
  return run(cmd, type(path) == 'table' and cfg.network.timeout or 5000, function(bytes)
    local parser = PNG.new(2 * 1024 * 1024, i18n.get(cfg.language))
    local ok, frame = pcall(parser.take, parser, bytes)
    callback(ok and frame or nil)
  end)
end

return M
