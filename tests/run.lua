-- From the plugin root: nvim --clean -i NONE -l tests/run.lua /path/to/movie.mov
local api = vim.api
vim.opt.runtimepath:prepend(vim.uv.cwd())
vim.cmd.runtime('plugin/video-preview.lua')
assert(vim.fn.has('nvim-0.13') == 1)
local P = require('video-preview.png')

local function u32(n)
  return string.char(0, 0, 0, n)
end
local function chunk(kind, data)
  return u32(#data) .. kind .. data .. 'CRC!'
end
local fake = '\137PNG\r\n\26\n' .. chunk('IHDR', u32(2) .. u32(3) .. '12345')
    .. chunk('IDAT', 'abc\0IEND\0') .. chunk('IEND', '')
local p = P.new(256)
for i = 1, #fake - 1 do assert(not p:take(fake:sub(i, i)) and p:pending()) end
local one = p:take(fake:sub(-1) .. fake)
assert(one.png == fake and one.width == 2 and one.height == 3)
assert(p:pending() and p:take().png == fake and not p:take() and not p:pending())
assert(not pcall(p.take, p, 'notapng!'))
assert(not pcall(P.take, P.new(32), fake))
print('PASS PNG boundaries, split reads, embedded IEND, limits')

local m = require('video-preview')
local controls = require('video-preview.controls')
local levels, base = controls.resolutions(640, 360)
assert(levels[base].width == 640 and #levels == 10)
assert(levels[#levels].width == 7680 and levels[#levels].height == 4320)
local capped = controls.resolutions(640, 360, 1600, 1000)
assert(capped[#capped].width == 1600 and capped[#capped].height == 900)
local portrait, start = controls.resolutions(4320, 7680, 4320, 7680)
assert(start == #portrait and portrait[start].height == 7680)
m.setup({ zoom = { initial = 125, step = 5 }, alpha = 0, width = 7680, height = 4320 })
for _, bad in ipairs({
  { zoom = { min = 0 } }, { zoom = { max = 401 } }, { zoom = { step = 0 } },
  { zoom = { initial = 401 } }, { zoom = { unexpected = true } }, { alpha = -1 },
  { alpha = 101 }, { alpha_step = 0 }, { max_width = 7681 }, { max_height = 4321 },
  { width = 1920, max_width = 1280 },
}) do assert(not pcall(m.setup, bad)) end
m.setup()
print('PASS zoom, alpha, resolution limits and custom levels')
for _, bad in ipairs({
  { volume_min = -1 }, { volume_max = 1001 }, { volume_min = 30, volume_max = 30 },
  { volume_min = 35, volume_max = 25 }, { volume_step = 0 }, { volume_step = 1.5 },
  { volume_min = 10, volume = 9 }, { volume_max = 50, volume = 51 }, { volume = 101 },
}) do assert(not pcall(m.setup, { audio = bad })) end
m.setup({ audio = { volume_max = 55 } })
assert(m._get_config().audio.volume == 55)
m.setup({ audio = { volume_min = 90 } })
assert(m._get_config().audio.volume == 90)
m.setup({ audio = true })
local a = m._get_config().audio
assert(a.volume == 80 and a.volume_min == 0 and a.volume_max == 100 and a.volume_step == 5)
m.setup()
print('PASS audio volume bounds, initial value, step and defaults')
assert(not pcall(m.setup, { fps = 0 }))
assert(not pcall(m.setup, { cell_ratio = -1 }))
assert(vim.fn.exists(':VideoPreview') == 2 and vim.fn.exists(':VideoPreviewStop') == 2)
if not arg[1] then
  print('SKIP playback (pass a local video longer than 7 seconds)')
  return
end

local path = vim.fs.abspath(arg[1])
local notifications = {}
vim.notify = function(msg) notifications[#notifications + 1] = msg end
local function wait_for(check, what)
  assert(vim.wait(5000, function()
    return #notifications > 0 or check()
  end, 5), 'timeout: ' .. what)
  assert(#notifications == 0, table.concat(notifications, '\n'))
end
-- Keep the actual vim.ui.img API and PNG transport. Capture only the terminal writes.
local raw, placements, deletes, packets = {}, 0, 0, 0
local send = api.nvim_ui_send
api.nvim_ui_send = function(data)
  if data:find('a=p', 1, true) then
    placements = placements + 1
  elseif data:find('a=d', 1, true) then
    assert(not data:find('d=A', 1, true))
    deletes = deletes + 1
  elseif data:find('m=', 1, true) then
    if #raw == 0 then assert(data:find('t=d', 1, true)) end
    raw[#raw + 1] = assert(data:match(';([^\027]+)\027'))
    if data:find('m=0', 1, true) then
      local png = vim.base64.decode(table.concat(raw))
      local check = P.new(1024 * 1024)
      local frame = assert(check:take(png))
      assert(frame.png == png and frame.width <= 640 and frame.height <= 360)
      raw, packets = {}, packets + 1
    end
  end
end

local function press(key)
  api.nvim_feedkeys(api.nvim_replace_termcodes(key, true, false, true), 'mx', false)
end

local orig = api.nvim_get_current_buf()
m.setup({ check_terminal = false })
vim.cmd('VideoPreview ' .. vim.fn.fnameescape(path))
wait_for(function() return packets >= 3 end, 'three frames')
local buf = m.status().buf
assert(not vim.bo[buf].swapfile and not vim.bo[buf].undofile)
assert(m.status().path == path)
press('<Space>')
local pos, frames = m.status().position, packets
vim.wait(160)
assert(m.status().paused and m.status().position == pos and packets == frames)
press('l')
wait_for(function() return packets > frames end, 'paused seek')
assert(m.status().paused and math.abs(m.status().position - pos - 5) < 0.001)
frames = packets
press('h')
wait_for(function() return packets > frames end, 'backwards')
assert(math.abs(m.status().position - pos) < 0.001)
local before = placements
vim.cmd('doautocmd VimResized')
wait_for(function() return placements == before + 1 end, 'resize')
press('<Space>')
wait_for(function() return m.status().position > pos end, 'resume')
press('l')
press('r')
wait_for(function() return m.status().position > 0 end, 'restart')
assert(m.status().position < 1 and not m.status().paused)
press('q')
assert(not m.status() and api.nvim_get_current_buf() == orig and not api.nvim_buf_is_valid(buf))
assert(deletes == packets)
print('PASS direct PNG transport, local keys, paused seek, resize, restart, cleanup')

-- Leave before ffprobe returns. Keep the buffer, stop the decoder.
local edit = api.nvim_get_current_win()
local ok, id = m.open(path)
assert(ok and id == api.nvim_get_current_buf() and vim.fn.buflisted(id) == 1)
assert(api.nvim_win_get_config(edit).relative == '')
frames = packets
press('<Esc>')
assert(api.nvim_get_current_win() == edit and m.status(id).hidden)
wait_for(function() return m.status(id).position > 0.15 end, 'hidden video')
assert(not m.status(id).decoding)
vim.cmd('doautocmd VimResized')
vim.cmd('VideoPreviewToggle')
pos = m.status().position
vim.wait(180)
assert(m.status().paused and m.status().position == pos and packets == frames)
vim.cmd('VideoPreviewShow')
wait_for(function() return packets == frames + 1 end, 'restore paused image')
assert(m.status().paused and api.nvim_get_current_buf() == id)
vim.cmd('bn')
wait_for(function() return m.status(id).hidden and deletes == packets end, 'bn')
vim.cmd('vertical sbuffer ' .. id)
wait_for(function() return not m.status().hidden and packets > deletes end, 'sbuffer')
assert(m.status().position == pos)
vim.cmd('tabnew')
wait_for(function() return m.status().hidden and deletes == packets end, 'tabnew')
vim.cmd('VideoPreviewToggle')
wait_for(function() return m.status().position > pos + 0.15 end, 'other tab')
assert(deletes == packets)
vim.cmd('tabprevious')
wait_for(function() return packets == deletes + 1 and not m.status().hidden end, 'tabprevious')
vim.cmd('tabnext')
vim.cmd('VideoPreviewShow')
assert(api.nvim_get_current_buf() == id and not m.status().hidden)
vim.cmd('VideoPreviewHide')
vim.cmd('VideoPreviewStop')
assert(not m.status() and not api.nvim_buf_is_valid(id) and deletes == packets)
vim.cmd('tabonly')
vim.cmd('only')
print('PASS hidden loading, paused frame, split and tab switches, background stop')

assert(m.open(path))
wait_for(function() return m.status().duration ~= nil end, 'ffprobe')
assert(m.status().duration > 7, 'test requires a video longer than 7 seconds')
m.seek(100000)
wait_for(function() return m.status().ended end, 'end of stream')
assert(m.status().paused)
press('<Space>')
assert(m.status().position == 0 and not m.status().paused)
local other = m.status().buf
assert(m.open(path))
assert(api.nvim_buf_is_valid(other) and #m.list() == 2)
vim.cmd('VideoPreviewStop')
assert(m.status(other) and #m.list() == 1)
m.stop_all()
assert(m.status() == nil)
m.setup({ check_terminal = false, ffprobe = false, display = 'split' })
assert(m.open(path))
wait_for(function() return m.status().position > 0 end, 'no ffprobe')
assert(m.status().duration == nil)
vim.cmd.close()
vim.wait(250)
assert(not m.status() and deletes == packets and #notifications == 0)
assert(not m.open(path .. '.no-such-file') and #notifications == 1)
api.nvim_ui_send = send
print('PASS EOF, multiple players, command stop, missing ffprobe, :close, invalid path')
