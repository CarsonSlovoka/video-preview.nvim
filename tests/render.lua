-- nvim --clean -i NONE -l tests/render.lua [8k]
-- Real FFmpeg, no terminal graphics or media files required.
vim.opt.runtimepath:prepend(vim.uv.cwd())
local decoder = require('video-preview.decoder')
local PNG = require('video-preview.png')

local function render(w, h, zoom, alpha)
  local cfg = { width = w, height = h, crop_zoom = zoom, alpha = alpha, fps = 15 }
  local args = decoder.args('unused', cfg, 0, true)
  local cmd = {
    'ffmpeg', '-nostdin', '-v', 'error', '-f', 'lavfi', '-i',
    'color=black:size=640x360:rate=15:duration=0.2,drawbox=x=240:y=135:w=160:h=90:color=red:t=fill',
  }
  -- Substitute a test source and keep the actual filter and encoder options.
  local start = vim.fn.index(args, '-map') + 1
  assert(start > 0)
  vim.list_extend(cmd, args, start)
  local result = vim.system(cmd, { text = false }):wait(30000)
  assert(result.code == 0, result.stderr)
  local p, frame = PNG.new(math.ceil(4.1 * w * h) + 65536)
  for i = 1, #result.stdout, 4093 do
    frame = p:take(result.stdout:sub(i, i + 4092))
  end
  assert(frame and frame.width == w and frame.height == h and not p:pending())
  assert(frame.png == result.stdout and frame.png:byte(26) == (alpha == 100 and 2 or 6))
  -- Sample a pixel outside the center box at 100% and inside it at 400%.
  local raw = vim.system({
    'ffmpeg', '-v', 'error', '-i', 'pipe:0', '-vf', 'format=rgba,crop=1:1:50:50',
    '-pix_fmt', 'rgba', '-frames:v', '1', '-threads', '1', '-f', 'rawvideo', 'pipe:1',
  }, { stdin = frame.png, text = false }):wait(30000)
  assert(raw.code == 0 and #raw.stdout == 4, raw.stderr)
  local red, _, _, opacity = raw.stdout:byte(1, 4)
  assert(math.abs(opacity - 255 * alpha / 100) <= 1)
  if zoom == 400 then assert(red > 220) else assert(red < 10) end
end
render(640, 360, 100, 100)
render(640, 360, 400, 50)
render(640, 360, 100, 0)
if arg[1] == '8k' then render(7680, 4320, 400, 80) end
print('PASS FFmpeg center crop, alpha and PNG dimensions')

-- Red and green encode original pixel coordinates. A 400% crop takes a
-- 64x64 square with 192 pixels of travel on either axis.
for _, xy in ipairs({ { 0, 0 }, { 100, 0 }, { 0, 100 }, { 100, 100 }, { 12.5, 68.75 }, { 50, 50 } }) do
  local box = { x = xy[1], y = xy[2] }
  local args = decoder.args('unused', { width = 64, height = 64, crop_zoom = 400, viewbox = box }, 0, true)
  local cmd = { 'ffmpeg', '-nostdin', '-v', 'error', '-f', 'lavfi', '-i',
    'nullsrc=s=256x256:r=1,format=gbrp,geq=r=X:g=Y:b=0' }
  vim.list_extend(cmd, args, vim.fn.index(args, '-map') + 1)
  local png = vim.system(cmd):wait(5000)
  assert(png.code == 0, png.stderr)
  local raw = vim.system({ 'ffmpeg', '-v', 'error', '-i', 'pipe:0', '-pix_fmt', 'rgb24',
    '-threads', '1', '-f', 'rawvideo', 'pipe:1' }, { stdin = png.stdout }):wait(5000)
  assert(raw.code == 0 and #raw.stdout == 64 * 64 * 3, raw.stderr)
  local x, y = box.x * 192 / 100, box.y * 192 / 100
  assert(raw.stdout:byte(1) == x and raw.stdout:byte(2) == y, vim.inspect(box))
  assert(raw.stdout:byte(-3) == x + 63 and raw.stdout:byte(-2) == y + 63, vim.inspect(box))
end
print('PASS FFmpeg viewbox pixels at four corners, fractional offsets and center')
