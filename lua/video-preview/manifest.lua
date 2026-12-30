-- Bridge ffprobe's HLS/DASH stream indexes to the same height selector used
-- by website formats. The demuxer resolves playlist entries and media URLs.
local yt = require('video-preview.ytdlp')
local M = {}

---@param input VideoPreview.Stream
---@param info VideoPreview.MediaInfo
---@param quality string
---@param site? VideoPreview.Catalog Metadata for a manifest obtained via yt-dlp
---@return VideoPreview.Resolved
function M.resolve(input, info, quality, site)
  if input.realtime then
    return { video = input, audio = input, info = info, protocol = input.realtime, live = true }
  end
  if site then
    info.tags = vim.tbl_extend('keep', site.tags, info.tags or {})
    info.duration = info.duration or site.duration
  end
  local protocol = info.protocol or (input.hls and 'hls') or ((site or input.dash) and 'dash') or 'http'
  if protocol == 'hls' then input.hls = true end
  if protocol == 'dash' then input.dash = true end
  -- A missing probe is not evidence of live playback. Keep VOD controls
  -- available unless a tool identified a live source or the user opted in.
  local live = (site and site.live == true) or (info.protocol ~= nil and not info.duration)
  local result = { video = input, audio = input, info = info, live = live, protocol = protocol }
  if not info.tracks or #info.tracks == 0 then return result end
  local choices, heights = {}, {}
  for _, track in ipairs(info.tracks) do
    local stream = vim.tbl_extend('force', input, track)
    if not heights[stream.height] then
      heights[stream.height] = true
      choices[#choices + 1] = stream
    end
  end
  table.sort(choices, function(a, b) return a.height < b.height end)
  ---@type VideoPreview.Catalog
  local cat = {
    variants = choices,
    videos = choices,
    sounds = {},
    rejected = {},
    audio_rejected = {},
    sound = info.audio and input or nil,
    tags = info.tags,
    duration = info.duration,
    live = live,
    protocol = protocol,
    manifest_info = info,
    thumbnail = site and site.thumbnail,
  }
  return yt.select(cat, quality)
end

return M
