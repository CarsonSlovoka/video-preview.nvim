-- image2pipe has no packet boundaries. Walk chunk lengths, never search compressed
-- image bytes for the literal string "IEND". Offsets are one-based.
local P = {}
P.__index = P
local signature = '\137PNG\r\n\26\n'

local function u32(s, i)
  local a, b, c, d = s:byte(i, i + 3)
  return ((a * 256 + b) * 256 + c) * 256 + d
end

function P.new(limit)
  return setmetatable({ bytes = '', next_chunk = 9, limit = limit }, P)
end

-- Return at most one frame. A later call without data drains any remaining bytes.
function P:take(data)
  local s = data and (self.bytes .. data) or self.bytes
  self.bytes = s
  if #s < 8 then return end
  assert(s:sub(1, 8) == signature, 'PNG 檔頭錯誤')
  local i = self.next_chunk
  while #s >= i + 7 do
    local size = u32(s, i)
    local kind = s:sub(i + 4, i + 7)
    local last = i + size + 11 -- length, type, payload and CRC
    assert(last <= self.limit, 'PNG 影格超過大小限制')
    if i == 9 then
      assert(kind == 'IHDR' and size == 13, '缺少 PNG IHDR')
    end
    if #s < last then return end
    if kind == 'IEND' then
      assert(size == 0, 'PNG IEND 長度錯誤')
      local w, h = u32(s, 17), u32(s, 21)
      assert(w > 0 and h > 0, 'PNG 尺寸錯誤')
      self.bytes, self.next_chunk = s:sub(last + 1), 9
      return { png = s:sub(1, last), width = w, height = h }
    end
    i = last + 1
    self.next_chunk = i
  end
end

return P
