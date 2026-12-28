-- Usage: nvim --clean -i NONE -l tests/music.lua cover.m4a audio-only.mp4 [more covered files...]
local api, uv = vim.api, vim.uv
vim.opt.runtimepath:prepend(uv.cwd())
vim.cmd.runtime('plugin/video-preview.lua')
local m = require('video-preview')
local media = require('video-preview.media')
local PNG = require('video-preview.png')
local tagged = vim.fs.abspath(assert(arg[1], '需要有封面的音訊檔'))
local plain = vim.fs.abspath(assert(arg[2], '需要沒有封面的純音訊檔'))
local files = { tagged }
for i = 3, #arg do files[#files + 1] = vim.fs.abspath(arg[i]) end

local children, errors, images, deletions, transfers = {}, {}, 0, 0, {}
local spawn, send, supported = uv.spawn, api.nvim_ui_send, vim.ui.img._supported
local notify = vim.notify
local covers, players, current_audio = 0, 0, nil
local Audio = require('video-preview.audio')
local original_message = Audio.message
Audio.message = function(self, msg, t)
  current_audio = self
  return original_message(self, msg, t)
end
vim.notify = function(message) errors[#errors + 1] = message end
uv.spawn = function(exe, opts, exit)
  if exe == 'mpv' then
    players = players + 1
    assert(vim.tbl_contains(opts.args, '--input-ipc-client=fd://3'))
    table.insert(opts.args, 1, '--ao=null')
  elseif exe == 'ffmpeg' then
    assert(vim.tbl_contains(opts.args, '-frames:v') and opts.args[#opts.args] == 'pipe:1')
    covers = covers + 1
  end
  local proc, pid
  proc, pid = spawn(exe, opts, function(...)
    children[pid] = nil
    exit(...)
  end)
  if proc then children[pid] = exe end
  return proc, pid
end
api.nvim_ui_send = function(data)
  if data:find('a=d', 1, true) then
    assert(not data:find('d=A', 1, true))
    deletions = deletions + 1
  elseif data:find('m=', 1, true) then
    if #transfers == 0 then assert(data:find('t=d', 1, true)) end
    transfers[#transfers + 1] = assert(data:match(';([^\027]+)\027'))
    if data:find('m=0', 1, true) then
      local bytes = vim.base64.decode(table.concat(transfers))
      local cover = assert(PNG.new(2 * 1024 * 1024):take(bytes))
      assert(cover.png == bytes and cover.width <= 512 and cover.height <= 512)
      images, transfers = images + 1, {}
    end
  end
end

local function wait(fn, label)
  local ok = vim.wait(6000, function() return #errors > 0 or fn(m.status()) end, 5)
  assert(ok and #errors == 0, label .. ' ' .. vim.inspect(m.status()) .. vim.inspect(errors))
end
local function press(key)
  api.nvim_feedkeys(api.nvim_replace_termcodes(key, true, false, true), 'mx', false)
end
local function text()
  return table.concat(api.nvim_buf_get_lines(m.status().buf, 0, -1, false), '\n')
end
local function active(s)
  return s and s.kind == 'audio' and s.audio.ready and s.position > 0 and not s.paused
end
local function finish()
  m.stop()
  wait(function() return not next(children) end, 'child cleanup')
  assert(not m.status() and images == deletions)
end
local function cmd(name, file)
  vim.cmd(name .. ' ' .. vim.fn.fnameescape(file))
end
local mixed = media.describe({
  streams = {
    { index = 0, codec_type = 'audio' },
    { index = 1, codec_type = 'video', disposition = { attached_pic = 1 } },
    { index = 2, codec_type = 'video' },
  }
})
assert(mixed.video and mixed.audio and mixed.cover == 1)
assert(media.tags({ TITLE = '  歌名\n測試  ' }).title == '歌名 測試')
m.setup({ check_terminal = false })
cmd('VideoPreview', tagged)
wait(function(s) return active(s) and s.cover end, 'cover playback')
local s = m.status()
assert(s.duration > 7 and images == 1 and covers == 1 and players == 1)
assert(not vim.bo[s.buf].swapfile and not vim.bo[s.buf].undofile)
assert(text():find(s.title, 1, true) and text():find('%%'))
if s.artist then assert(text():find(s.artist, 1, true)) end
if s.album then assert(text():find(s.album, 1, true)) end
press('<Space>')
local pos = m.status().position
vim.wait(250)
assert(m.status().paused and pos == m.status().position and text():find('已暫停'))
press('l')
assert(m.status().paused and math.abs(m.status().position - pos - 5) < 0.001)
assert(text():find('━', 1, true))
press('h')
assert(math.abs(m.status().position - pos) < 0.001)
press('m')
assert(m.status().audio.muted and text():find('靜音'))
press('m')
press('+')
assert(m.status().audio.volume == 85)
press('-')
assert(m.status().audio.volume == 80)
press('[')
press(']')
press('<Bslash>')
assert(m.status().audio.delay == 0 and m.status().paused)
press('<Space>')
wait(function(x) return active(x) and x.position > pos + 0.15 end, 'resume')
press('l')
wait(function(x) return x.audio.pts and x.audio.pts >= 5 end, 'actual mpv seek')
press('r')
wait(function(x) return active(x) and x.position < 2 end, 'replay')
vim.cmd('doautocmd VimResized')
assert(covers == 1 and images == 1 and players == 1)
m.seek(s.duration - m.status().position - 0.95)
local st = uv.hrtime()
wait(function(x) return x.ended end, 'natural EOF')
assert((uv.hrtime() - st) > 700000000, 'buffered audio cut short')
assert(m.status().paused and text():find('100%%'))
press('<Space>')
wait(active, 'play after EOF')
press('q')
finish()
print('PASS one in-memory cover, metadata, bar, all keys, natural EOF and cleanup')

cmd('AudioPreview', tagged)
wait(function(x) return active(x) and x.cover end, 'cover before hiding')
local before, jobs, art, sent = m.status(), players, covers, images
vim.cmd('bn')
wait(function(x) return x.hidden end, 'hidden music')
assert(m.status().hidden and not m.status().cover and images == deletions)
wait(function(x) return active(x) and x.position > before.position + 0.2 end, 'hidden song')
vim.cmd('doautocmd VimResized')
assert(images == sent and api.nvim_get_current_buf() ~= before.buf)
vim.cmd('VideoPreviewShow')
assert(m.status().cover and images == sent + 1 and covers == art and players == jobs)
assert(api.nvim_get_current_win() == before.win and text():find(before.title, 1, true))
press('<Esc>')
vim.cmd('VideoPreviewStop')
finish()
print('PASS hidden music, restore artwork without decoding again, hidden stop')

for i = 2, #files do
  cmd('AudioPreview', files[i])
  wait(function(x) return active(x) and x.cover end, 'additional format')
  finish()
end
local n = covers
vim.ui.img._supported = function() return false end
m.setup()
cmd('VideoPreviewAudio', plain)
wait(active, 'audio only without graphics')
assert(not m.status().cover and text():find(' / ', 1, true))
finish()
m.setup({ display = 'split' })
cmd('VideoPreview', tagged)
wait(active, 'cover without graphics')
assert(not m.status().cover)
vim.cmd.close()
finish()
vim.ui.img._supported = supported
m.setup({ check_terminal = false, audio = { cover = false } })
assert(m.open(tagged))
wait(active, 'cover disabled')
assert(not m.status().cover and n == covers)
finish()
m.setup({
  ffprobe = false,
  ffmpeg = 'missing-ffmpeg',
  audio = { volume_min = 10, volume_max = 55, volume_step = 3 }
})
cmd('AudioPreview', plain)
wait(function(x) return active(x) and x.duration end, 'mpv only')
local a = m.status().audio
assert(a.volume == 55 and a.volume_min == 10 and a.volume_max == 55 and a.volume_step == 3)
m.setup() -- The existing player must keep its own options.
press('?')
local guide = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), '\n')
assert(guide:find('增加 3 個百分點（最高 55%）', 1, true))
assert(guide:find('減少 3 個百分點（最低 10%）', 1, true))
press('?')
press('-')
assert(m.status().audio.volume == 52)
m.volume(2)
assert(m.status().audio.volume == 54)
press('+')
assert(m.status().audio.volume == 55)
finish()
print('PASS plain audio, no graphical terminal, disabled artwork and mpv alone')

m.setup({ check_terminal = false })
local count = players
cmd('VideoPreviewSilent', tagged)
assert(vim.wait(3000, function() return not m.status() end))
assert(players == count and #errors == 1)
errors = {}
for _ = 1, 6 do
  assert(m.open(tagged))
  m.stop()
end
assert(m.open(plain))
wait(active, 'reopen')
current_audio.proc:kill('sigkill')
assert(vim.wait(3000, function() return not m.status() end))
assert(#errors == 1)
errors = {}
finish()
print('PASS silent guard, cancelled probes, player crash and process cleanup')
uv.spawn, api.nvim_ui_send, vim.ui.img._supported = spawn, send, supported
Audio.message, vim.notify = original_message, notify
