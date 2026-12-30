-- Only this module translates a resolved network input into tool arguments.
-- Local filenames remain strings. A remote URL must never take the file path.
local M = {}
-- An HTTPS tunnel through a configured HTTP proxy uses FFmpeg's internal
-- httpproxy protocol. The public input and extractor URLs remain HTTP(S) only.
local function allowed_protocols()
  local proxy = vim.env.http_proxy or vim.env.https_proxy or vim.env.HTTP_PROXY or vim.env.HTTPS_PROXY
  return proxy and proxy ~= '' and 'http,https,tcp,tls,httpproxy' or 'http,https,tcp,tls'
end

---@class VideoPreview.Stream
---@field url string Original or signed URL, private to one player
---@field headers table<string,string> Filtered request headers
---@field height? integer
---@field fps? number
---@field chunk_size? integer Bounded HTTP read size suggested by the extractor
---@field language? string Language tag reported by yt-dlp
---@field codec? string Audio codec, for selecting a different encoding
---@field curl_ranges? boolean mpv supports its own curl range option
---@field hls? boolean Native HLS playlist, not a byte-addressable media file
---@field combined? boolean True if this variant may also contain audio

---@param value any
---@return boolean
function M.valid(value)
  if type(value) ~= 'string' or #value > 32768 or value:find('[%c%s\\]') then return false end
  local host = value:lower():match('^https?://([^/?#]+)')
  return host ~= nil and not host:find('@', 1, true) and host:match('^[^:]+') ~= nil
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
  return { url = url, headers = headers }
end

---@param input string|VideoPreview.Stream
---@param cfg table
---@return string[] options
---@return string path
function M.input(input, cfg)
  if type(input) == 'string' then return { '-protocol_whitelist', 'file' }, input end
  assert(M.valid(input.url))
  local args = { '-protocol_whitelist', allowed_protocols(), '-rw_timeout', tostring(cfg.network.timeout * 1000) }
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
  assert(M.valid(stream.url))
  local protocols = allowed_protocols()
  local args = {
    '--access-references=no', '--demuxer=lavf', '--tls-verify=yes',
    '--demuxer-lavf-o=protocol_whitelist=%' .. #protocols .. '%' .. protocols,
    '--network-timeout=' .. (('%.3f'):format(network.timeout / 1000):gsub(',', '.')),
    '--cache=' .. (network.cache.enabled and 'yes' or 'no'),
    '--demuxer-max-bytes=' .. network.cache.max_bytes, '--demuxer-max-back-bytes=0',
    '--cache-pause=yes',
  }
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
