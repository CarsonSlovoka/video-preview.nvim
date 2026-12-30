-- Only this module translates a resolved network input into tool arguments.
-- Local filenames remain strings. A remote URL must never take the file path.
local M = {}
-- An HTTPS tunnel through a configured HTTP proxy uses FFmpeg's internal
-- httpproxy protocol. A manifest or extractor cannot opt into RTSP/RTMP.
local function allowed_protocols(scheme, network)
  if scheme == 'rtsp' then
    return network.rtsp_transport == 'udp' and 'rtsp,tcp,rtp,udp' or 'rtsp,tcp'
  end
  if scheme == 'rtmp' then return 'rtmp,tcp' end
  local proxy = vim.env.http_proxy or vim.env.https_proxy or vim.env.HTTP_PROXY or vim.env.HTTPS_PROXY
  return proxy and proxy ~= '' and 'http,https,tcp,tls,httpproxy' or 'http,https,tcp,tls'
end

---@class VideoPreview.Stream
---@field realtime? 'rtsp'|'rtmp' Only for direct inputs
---@field url string Original or signed URL, private to one player
---@field headers table<string,string> Filtered request headers
---@field index? integer Absolute ffprobe video stream index in a multi-variant manifest
---@field height? integer
---@field fps? number
---@field chunk_size? integer Bounded HTTP read size suggested by the extractor
---@field language? string Language tag reported by yt-dlp
---@field codec? string Audio codec, for selecting a different encoding
---@field curl_ranges? boolean mpv supports its own curl range option
---@field dash? boolean MPEG-DASH manifest
---@field hls? boolean Native HLS playlist, not a byte-addressable media file
---@field combined? boolean True if this variant may also contain audio

---Only direct user inputs may request a camera or relay stream.
---@param value any
---@param direct? boolean
---@return boolean
function M.valid(value, direct)
  if type(value) ~= 'string' or #value > 32768 or value:find('[%c%s\\]') then return false end
  local scheme, host = value:lower():match('^(%a+)://([^/?#]+)')
  if not host or host:find('@', 1, true) or host:sub(1, 1) == ':' then return false end
  return scheme == 'http' or scheme == 'https' or
      (direct == true and (scheme == 'rtsp' or scheme == 'rtmp'))
end

---@param url string Validated, lowercase protocol
---@return VideoPreview.Stream
function M.direct(url)
  if M.valid(url) then return M.stream(url) end
  assert(M.valid(url, true))
  return { url = url, headers = {}, realtime = url:match('^(%a+):') }
end

local allowed = {
  ['user-agent'] = 'User-Agent',
  referer = 'Referer',
  origin = 'Origin',
  accept = 'Accept',
  ['accept-language'] = 'Accept-Language',
}

---@param url string
---@param ... table<string,string>? More specific headers take precedence
---@return VideoPreview.Stream
function M.stream(url, ...)
  assert(M.valid(url))
  local headers = {}
  for i = 1, select('#', ...) do
    local values = select(i, ...)
    if type(values) == 'table' then
      for name, value in pairs(values) do
        local key = type(name) == 'string' and allowed[name:lower()]
        if key and type(value) == 'string' and #value <= 4096 and not value:find('%c') then
          headers[key] = value
        end
      end
    end
  end
  local path = url:match('^[^?#]+'):lower()
  return { url = url, headers = headers, dash = path:match('%.mpd$') ~= nil, hls = path:match('%.m3u8$') ~= nil }
end

---@param input string|VideoPreview.Stream
---@param cfg table
---@return string[] options
---@return string path
function M.input(input, cfg)
  if type(input) == 'string' then return { '-protocol_whitelist', 'file' }, input end
  assert(M.valid(input.url, input.realtime ~= nil))
  local args = { '-protocol_whitelist', allowed_protocols(input.realtime, cfg.network) }
  local timeout = tostring(cfg.network.timeout * 1000)
  if input.realtime == 'rtsp' then
    vim.list_extend(args, { '-rtsp_transport', cfg.network.rtsp_transport, '-timeout', timeout })
  else
    -- RTMP's -timeout flag would put FFmpeg into listen mode.
    vim.list_extend(args, { '-rw_timeout', timeout })
  end
  if input.realtime then
    if input.realtime == 'rtmp' then vim.list_extend(args, { '-rtmp_live', 'live' }) end
    vim.list_extend(args, { '-analyzeduration', '1000000', '-probesize', '1048576' })
    return args, input.url
  end
  if input.url:lower():match('^https:') then
    vim.list_extend(args, { '-tls_verify', '1' })
    local ca = vim.env.SSL_CERT_FILE
    if ca and ca ~= '' then vim.list_extend(args, { '-ca_file', ca }) end
  end
  local headers = {}
  for key, value in pairs(input.headers) do
    headers[#headers + 1] = key .. ': ' .. value .. '\r\n'
  end
  if #headers > 0 then vim.list_extend(args, { '-headers', table.concat(headers) }) end
  return args, input.url
end

---@param stream VideoPreview.Stream
---@param network VideoPreview.Network
---@return string[]
function M.mpv(stream, network)
  assert(M.valid(stream.url, stream.realtime ~= nil))
  local protocols = allowed_protocols(stream.realtime, network)
  local args = {
    (stream.hls or stream.dash or stream.realtime == 'rtsp') and '--access-references=yes'
    or '--access-references=no',
    '--demuxer=lavf', '--tls-verify=yes',
    '--demuxer-lavf-o=protocol_whitelist=%' .. #protocols .. '%' .. protocols,
    '--network-timeout=' .. (('%.3f'):format(network.timeout / 1000):gsub(',', '.')),
    '--cache=' .. (network.cache.enabled and 'yes' or 'no'),
    '--demuxer-max-bytes=' .. network.cache.max_bytes, '--demuxer-max-back-bytes=0',
    '--cache-pause=yes',
  }
  if stream.realtime then
    if stream.realtime == 'rtsp' then
      args[#args + 1] = '--rtsp-transport=' .. network.rtsp_transport
      args[#args + 1] = '--demuxer-lavf-format=rtsp'
    end
    return vim.list_extend(args, { '--demuxer-lavf-analyzeduration=1', '--demuxer-lavf-probesize=1048576' })
  end
  if stream.hls or stream.dash then
    args[#args + 1] = '--demuxer-lavf-format=' .. (stream.hls and 'hls' or 'dash')
  end
  if stream.chunk_size then
    -- mpv can link a different libavformat from the ffmpeg executable.
    -- Pass stream options, not demuxer options. Older libraries ignore
    -- unknown dictionary keys. The optional curl CLI switch needs a probe.
    local size = tostring(stream.chunk_size)
    args[#args + 1] = '--stream-lavf-o=request_size=' .. size .. ',short_seek_size=' .. size
    if stream.curl_ranges then args[#args + 1] = '--curl-max-request-size=' .. size end
  end
  local ca = vim.env.SSL_CERT_FILE
  if ca and ca ~= '' then args[#args + 1] = '--tls-ca-file=' .. ca end
  for key, value in pairs(stream.headers) do
    -- -append accepts one string, even if it contains commas.
    args[#args + 1] = '--http-header-fields-append=' .. key .. ': ' .. value
  end
  return args
end

return M
