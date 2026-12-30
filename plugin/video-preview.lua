if vim.g.loaded_video_preview then return end
vim.g.loaded_video_preview = true

local i18n = require('video-preview.i18n')
local commands = {}

local function define(name, callback, opts)
  local key = opts.desc
  commands[name] = { callback = callback, opts = opts, key = key }
  opts.desc = i18n.get()[key]
  vim.api.nvim_create_user_command(name, callback, opts)
end

-- Keep commands lazy. Never recreate a command removed or replaced by the user.
i18n.on_change = function(msg)
  local existing = vim.api.nvim_get_commands({})
  for name, cmd in pairs(commands) do
    if existing[name] and existing[name].callback == cmd.callback then
      cmd.opts.desc = msg[cmd.key]
      vim.api.nvim_create_user_command(name, cmd.callback, cmd.opts)
    end
  end
end

-- complete=file expands % and # before our callback, corrupting signed URLs.
-- Complete only local arguments and leave URL bytes (including escapes) alone.
local function files(prefix)
  if prefix:match('^%a[%w+.-]*://') then return {} end
  return vim.tbl_map(vim.fn.fnameescape, vim.fn.getcompletion(prefix:gsub('\\ ', ' '), 'file'))
end

local function argument(path)
  if not path or path:match('^%a[%w+.-]*://') then return path end
  if path == '%' or path == '#' then return vim.fn.expand(path) end
  return (path:gsub('^%$([%w_]+)', function(name) return vim.env[name] end)
    :gsub('\\(.)', '%1'))
end

local function command(name, audio, solo, desc, live)
  define(name, function(args)
    local mods = args.smods
    local display
    if mods.tab >= 0 then
      display = 'tab'
    elseif mods.vertical then
      display = 'vsplit'
    elseif mods.horizontal or mods.split ~= '' then
      display = 'split'
    end
    require('video-preview').open(argument(args.fargs[1]), {
      audio = audio, audio_only = solo, display = display, live = live,
    })
  end, { nargs = live and 1 or '?', complete = files, desc = desc })
end

command('VideoPreview', nil, false, 'cmd_open')
command('VideoPreviewAudio', true, false, 'cmd_audio')
command('VideoPreviewSilent', false, false, 'cmd_silent')
command('AudioPreview', true, true, 'cmd_solo')
command('VideoPreviewLive', true, false, 'cmd_live', true)

local function complete(prefix)
  local matches = {}
  for _, s in ipairs(require('video-preview').list()) do
    local id = tostring(s.buf)
    if vim.startswith(id, prefix) then matches[#matches + 1] = id end
  end
  return matches
end

local function control(name, action, desc)
  define('VideoPreview' .. name, function(args)
    local video = require('video-preview')
    local buf = tonumber(args.args)
    if args.args ~= '' and (not buf or not video.status(buf)) then
      vim.notify(i18n.get().missing_id:format(args.args), vim.log.levels.WARN)
      return
    end
    video[action](buf)
  end, { desc = desc, nargs = '?', complete = complete })
end

control('Hide', 'hide', 'cmd_hide')
control('Show', 'show', 'cmd_show')
control('Toggle', 'toggle', 'key_toggle')
control('Stop', 'stop', 'cmd_stop')
define('VideoPreviewStopAll', function()
  require('video-preview').stop_all()
end, { desc = 'cmd_all' })

define('VideoPreviewSpeed', function(args)
  require('video-preview').speed(args.args ~= '' and args.args or nil)
end, { nargs = '?', desc = 'key_speed' })

define('VideoPreviewSeek', function(args)
  require('video-preview').seek_to(args.args ~= '' and args.args or nil)
end, { nargs = '?', desc = 'cmd_seek' })

define('VideoPreviewViewBox', function(args)
  require('video-preview').viewbox(args.args ~= '' and args.args or nil)
end, { nargs = '*', desc = 'cmd_viewbox' })

-- Set only the local value for this buffer in this window, not the default
-- inherited by other buffers opened in the same editing window.
vim.api.nvim_create_autocmd({ 'FileType', 'BufWinEnter', 'WinEnter' }, {
  group = vim.api.nvim_create_augroup('VideoPreviewOptions', { clear = true }),
  callback = function()
    if vim.bo.filetype == 'videopreview' then vim.wo[0][0].signcolumn = 'no' end
  end,
})

control('Fullscreen', 'toggle_fullscreen', 'cmd_fullscreen')
control('Info', 'toggle_info', 'key_toggle_info')
define('VideoPreviewMode', function(args)
  require('video-preview').set_mode(args.args)
end, {
  nargs = 1,
  desc = 'cmd_mode',
  complete = function(prefix)
    return vim.tbl_filter(function(name) return vim.startswith(name, prefix) end,
      { 'normal', 'clean', 'fullscreen' })
  end,
})
