-- One monotonic media clock per player. Timestamp differences are in
-- media seconds, even when the rate changed between the two samples.
---@class VideoPreview.Tempo
---@field rate number Media seconds per real second
---@field origin number Wall time of the most recent speed change
---@field elapsed number Accumulated media seconds at origin
local Tempo = {}
Tempo.__index = Tempo

local function now()
  return vim.uv.hrtime() / 1e9
end

---@param rate? number
---@return VideoPreview.Tempo
function Tempo.new(rate)
  return setmetatable({ rate = rate or 1, origin = now(), elapsed = 0 }, Tempo)
end

---@return number
function Tempo:time()
  return self.elapsed + (now() - self.origin) * self.rate
end

---@param rate number
function Tempo:set(rate)
  local t = now()
  self.elapsed = self.elapsed + (t - self.origin) * self.rate
  self.origin, self.rate = t, rate
end

return Tempo
