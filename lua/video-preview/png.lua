-- Parse PNG chunk boundaries across arbitrarily fragmented image2pipe reads.
-- Keep the original buffers and concatenate once per frame, even for 8K.
local i18n = require('video-preview.i18n')
---@class VideoPreview.Frame
---@field png string Binary PNG with no Base64 prefix
---@field width integer
---@field height integer

---@class VideoPreview.PNGParser
---@field parts string[] Input fragments of the current PNG
---@field size integer Total bytes accumulated
---@field limit integer Maximum encoded frame size
---@field rest? string Bytes belonging to a subsequent frame
---@field skip integer Payload and CRC bytes still needed
---@field header string Incomplete signature or chunk header
local P = {}
P.__index = P
local signature = '\137PNG\r\n\26\n'

local function u32(s, i)
  local a, b, c, d = s:byte(i, i + 3)
  return ((a * 256 + b) * 256 + c) * 256 + d
end

function P.new(limit, msg)
  return setmetatable({ parts = {}, size = 0, header = '', skip = 0, limit = limit, msg = msg or i18n.get() }, P)
end

function P:pending()
  return self.size > 0 or self.rest ~= nil
end

-- Return at most one frame. A later call without data drains any remaining bytes.
---@param data? string
---@return VideoPreview.Frame?
function P:take(data)
  if self.rest then
    data, self.rest = data and (self.rest .. data) or self.rest, nil
  end
  if not data or #data == 0 then return end
  local i = 1
  while i <= #data do
    if self.skip > 0 then
      -- Skip the payload and its CRC, including any embedded "IEND" text.
      local n = math.min(self.skip, #data - i + 1)
      i, self.skip = i + n, self.skip - n
      if self.ending and self.skip == 0 then
        self.parts[#self.parts + 1] = data:sub(1, i - 1)
        local png = table.concat(self.parts)
        local w, h = u32(png, 17), u32(png, 21)
        assert(w > 0 and h > 0, self.msg.png_size)
        self.parts, self.size, self.ending = {}, 0, nil
        if i <= #data then self.rest = data:sub(i) end
        return { png = png, width = w, height = h }
      end
    else
      -- Only the 8-byte signature and chunk headers need to be contiguous.
      local n = math.min(8 - #self.header, #data - i + 1)
      self.header = self.header .. data:sub(i, i + n - 1)
      i = i + n
      if #self.header == 8 then
        local offset = self.size + i - 1
        if offset == 8 then
          assert(self.header == signature, self.msg.png_signature)
        else
          local length, kind = u32(self.header, 1), self.header:sub(5)
          self.skip = length + 4
          assert(offset + self.skip <= self.limit, self.msg.png_limit)
          if offset == 16 then assert(kind == 'IHDR' and length == 13, self.msg.png_ihdr) end
          if kind == 'IEND' then
            assert(length == 0, self.msg.png_iend)
            self.ending = true
          end
        end
        self.header = ''
      end
    end
  end
  self.parts[#self.parts + 1] = data
  self.size = self.size + #data
end

return P
