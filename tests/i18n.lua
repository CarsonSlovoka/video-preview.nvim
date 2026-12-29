-- nvim --clean -i NONE -l tests/i18n.lua [demo.mov audio-only.mp4]
local api, uv = vim.api, vim.uv
vim.opt.runtimepath:prepend(uv.cwd())
local video = require('video-preview')
local i18n = require('video-preview.i18n')
local en = require('video-preview.locales.en')
local zh = require('video-preview.locales.zh_TW')
local function tokens(text)
  local result = {}
  for token in text:gmatch('%%[+%-]?[%d.]*[sdgf%%]') do result[#result + 1] = token end
  return result
end
for key, text in pairs(en) do
  assert(type(text) == 'string' and text ~= '' and rawget(zh, key) and zh[key] ~= '', key)
  assert(vim.deep_equal(tokens(text), tokens(zh[key])), key)
end
for key in pairs(zh) do assert(en[key], key) end
local original = zh.key_help
zh.key_help = nil
assert(i18n.get('zh_TW').key_help == en.key_help)
zh.key_help = original
assert(video._get_config().language == 'zh_TW')
for _, value in ipairs({ 'zh_TW', 'zh-TW', 'zh_TW.UTF-8', 'zh-Hant', 'zh-Hant-TW', 'zh_HK', 'zh-MO' }) do
  assert(i18n.resolve(value) == 'zh_TW', value)
end
for _, value in ipairs({ 'en', 'en_US.UTF-8', 'en-GB' }) do assert(i18n.resolve(value) == 'en') end
vim.cmd('language messages C')
vim.env.LC_ALL, vim.env.LC_MESSAGES, vim.env.LANG = 'ja_JP.UTF-8', 'zh_TW', 'en'
assert(i18n.resolve('auto') == 'en')
vim.env.LC_ALL = nil
assert(i18n.resolve('auto') == 'zh_TW')
vim.env.LC_MESSAGES, vim.env.LANG = nil, 'C'
assert(i18n.resolve('auto') == 'en')

local function commands() return api.nvim_get_commands({}) end
local help_lang = vim.o.helplang
video.setup({ language = 'en', seek = 7 })
vim.cmd.runtime('plugin/video-preview.lua')
local first = commands()
assert(first.VideoPreview.desc == en.cmd_open)
local function reject(options, needle)
  local before = video._get_config()
  local ok, err = pcall(video.setup, options)
  assert(not ok and err:find(needle, 1, true), tostring(err))
  assert(vim.deep_equal(before, video._get_config()))
  assert(commands().VideoPreview.desc == en.cmd_open)
end
for _, invalid in ipairs({ false, 42, {}, 'unsupported', '' }) do
  reject({ language = invalid }, 'language')
end
reject({ language = 'zh_TW', keymaps = { stop = 'm' } }, '重複')
reject({ language = 'zh_TW', mode = 'fullscreen', fps = 0 }, 'fps')
reject({ language = 'en', zoom = 120 }, 'zoom')
reject({ language = 'en', keymaps = { typo = 'g' } }, 'Unknown')
video.setup({ language = 'en', mode = 'fullscreen' })
assert(video._get_config().fullscreen.initial)
video.setup()
assert(video._get_config().mode == 'normal' and not video._get_config().fullscreen.initial)
local count = 0
for name, cmd in pairs(commands()) do
  if name:match('^VideoPreview') or name == 'AudioPreview' then
    count = count + 1
    assert(cmd.desc and first[name].desc and cmd.desc ~= first[name].desc, name)
    assert(cmd.callback == first[name].callback and cmd.nargs == first[name].nargs)
  end
end
assert(count == 14)
local replacement = function() end
api.nvim_create_user_command('VideoPreviewInfo', replacement, { desc = 'Custom' })
api.nvim_del_user_command('VideoPreviewHide')
video.setup({ language = 'auto' })
assert(commands().VideoPreviewInfo.callback == replacement and not commands().VideoPreviewHide)
assert(commands().VideoPreview.desc == en.cmd_open and vim.o.helplang == help_lang)
assert(vim.deep_equal(vim.fn.getcompletion('VideoPreviewMode c', 'cmdline'), { 'clean' }))

local notices = {}
vim.notify = function(text) notices[#notices + 1] = text end
vim.cmd('VideoPreviewShow 99999')
assert(table.remove(notices):find('No player found for buffer 99999', 1, true))
assert(not video.open('missing-100%-file', { language = 'zh-TW' }))
assert(table.remove(notices):find('找不到可讀取的本機檔案', 1, true))
assert(not video.open('missing-100%-file'))
assert(table.remove(notices):find('Cannot read local file', 1, true))
local parser = require('video-preview.png').new(256)
video.setup()
local ok, err = pcall(parser.take, parser, 'notapng!')
assert(not ok and err:find('Invalid PNG signature', 1, true))
local media = require('video-preview.media')
local stream = { codec_type = 'audio', channels = 2 }
assert(media.describe({ streams = { stream } }, 'en').details == 'Stereo')
assert(media.describe({ streams = { stream } }, 'zh_TW').details == '立體聲')
local audio, reason = require('video-preview.audio').open('', { mpv = '/missing/mpv' }, nil, false, en)
assert(not audio and reason == 'Cannot find /missing/mpv')
print(('PASS %d messages, format tokens, fallback, locales, validation and %d commands'):format(vim.tbl_count(en), count))
if not arg[1] then return end

-- Keep the actual decoder and mpv IPC, but intercept the terminal and speakers.
local spawn = uv.spawn
uv.spawn = function(exe, opts, done)
  if exe == 'mpv' then table.insert(opts.args, 1, '--ao=null') end
  return spawn(exe, opts, done)
end
api.nvim_ui_send = function() end
vim.o.columns, vim.o.lines = 155, 48
local function wait(check)
  assert(vim.wait(5000, function() return #notices > 0 or check() end, 10)
    and #notices == 0, vim.inspect({ notices, video.list() }))
end
local function press(lhs) api.nvim_feedkeys(vim.keycode(lhs), 'mx', false) end
local function lines(buf) return table.concat(api.nvim_buf_get_lines(buf or 0, 0, -1, false), '\n') end
local function has(text) return lines():find(text, 1, true) end
local function overlay()
  for _, win in ipairs(api.nvim_list_wins()) do
    if require('video-preview.screen').is_overlay(win) then return lines(api.nvim_win_get_buf(win)) end
  end
  return ''
end
local movie, song = vim.fs.abspath(arg[1]), vim.fs.abspath(assert(arg[2]))
video.setup({ language = 'en', check_terminal = false, keymaps = { toggle = { 'p', '<F5>' } } })
local accepted, a = video.open(movie, { audio = true })
assert(accepted)
video.setup({ language = 'zh_TW', check_terminal = false })
wait(function() return video.status(a).position > 0 and video.status(a).audio.ready end)
assert(video.status(a).language == 'en' and has('Playing') and has('Shortcuts'))
assert(vim.fn.maparg('p', 'n', false, true).desc == en.key_toggle)
press('p')
assert(has('Paused'))
press('?')
assert(has('p, <F5>') and has('Seek back 5 s') and has('Pan left by 5%'))
assert(has('A/V sync') and has('Raise volume') and has('Increase decoding resolution'))
press('q')
local prompt
vim.ui.input = function(opts, cb)
  prompt = opts.prompt
  cb(nil)
end
press('t')
assert(prompt:find('Seek to', 1, true))
video.viewbox(nil, a)
assert(prompt:find('Viewport', 1, true))
assert(not video.seek_to('invalid', a) and table.remove(notices):find('Enter seconds', 1, true))
press('f')
press('>')
assert(overlay():find('Zoom 110%', 1, true))
press('?')
assert(has('Exit fullscreen'))
press('?')
press('f')
local _, b = video.open(song)
assert(b)
wait(function() return video.status(b).position > 0 end)
assert(has('播放中') and video.status(b).language == 'zh_TW')
press('?')
assert(has('音量') and not has('影音同步') and not has('解析度'))
press('?')
local _, c = video.open(song, { language = 'en' })
assert(c)
wait(function() return video.status(c).position > 0 end)
assert(has('Playing') and has('Seek') and video._get_config().language == 'zh_TW')
press('?')
assert(has('Toggle mute') and not has('A/V sync') and not has('resolution'))
press('?')
video.show(a)
assert(has('Paused') and video.status(a).language == 'en')
video.stop_all()
assert(#video.list() == 0 and #notices == 0)
print('PASS independent player languages, guide sections, aliases, prompts, OSD, fullscreen and audio')
