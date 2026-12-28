if vim.g.loaded_video_preview then return end
vim.g.loaded_video_preview = true

local function command(name, audio, solo, desc)
  vim.api.nvim_create_user_command(name, function(args)
    local mods = args.smods
    local display
    if mods.tab >= 0 then
      display = 'tab'
    elseif mods.vertical then
      display = 'vsplit'
    elseif mods.horizontal or mods.split ~= '' then
      display = 'split'
    end
    require('video-preview').open(args.fargs[1], {
      audio = audio, audio_only = solo, display = display,
    })
  end, { nargs = '?', complete = 'file', desc = desc })
end

command('VideoPreview', nil, false, '依設定預覽本機影音')
command('VideoPreviewAudio', true, false, '使用 mpv 播放聲音並預覽影片')
command('VideoPreviewSilent', false, false, '只預覽影像，不啟動 mpv')
command('AudioPreview', true, true, '播放音訊檔或只聽影片音軌')

local function complete(prefix)
  local matches = {}
  for _, s in ipairs(require('video-preview').list()) do
    local id = tostring(s.buf)
    if vim.startswith(id, prefix) then matches[#matches + 1] = id end
  end
  return matches
end

local function control(name, action, desc)
  vim.api.nvim_create_user_command('VideoPreview' .. name, function(args)
    local video = require('video-preview')
    local buf = tonumber(args.args)
    if args.args ~= '' and (not buf or not video.status(buf)) then
      vim.notify('找不到指定的播放器 ' .. args.args, vim.log.levels.WARN)
      return
    end
    video[action](buf)
  end, { desc = desc, nargs = '?', complete = complete })
end

control('Hide', 'hide', '隱藏播放器並保留播放狀態')
control('Show', 'show', '回到播放器')
control('Toggle', 'toggle', '暫停或繼續播放')
control('Stop', 'stop', '關閉指定播放器')
vim.api.nvim_create_user_command('VideoPreviewStopAll', function()
  require('video-preview').stop_all()
end, { desc = '停止全部播放器' })

vim.api.nvim_create_user_command('VideoPreviewSeek', function(args)
  require('video-preview').seek_to(args.args ~= '' and args.args or nil)
end, { nargs = '?', desc = '跳到指定時間，接受秒數、分:秒或時:分:秒' })

vim.api.nvim_create_user_command('VideoPreviewViewBox', function(args)
  require('video-preview').viewbox(args.args ~= '' and args.args or nil)
end, { nargs = '*', desc = '指定影片可視區 X Y [縮放百分比]' })

-- Set only the local value for this buffer in this window, not the default
-- inherited by other buffers opened in the same editing window.
vim.api.nvim_create_autocmd({ 'FileType', 'BufWinEnter', 'WinEnter' }, {
  group = vim.api.nvim_create_augroup('VideoPreviewOptions', { clear = true }),
  callback = function()
    if vim.bo.filetype == 'videopreview' then vim.wo[0][0].signcolumn = 'no' end
  end,
})

control('Fullscreen', 'toggle_fullscreen', '切換全螢幕')
control('Info', 'toggle_info', '顯示或隱藏播放資訊')
vim.api.nvim_create_user_command('VideoPreviewMode', function(args)
  require('video-preview').set_mode(args.args)
end, {
  nargs = 1,
  desc = '切換影片顯示模式',
  complete = function(prefix)
    return vim.tbl_filter(function(name) return vim.startswith(name, prefix) end,
      { 'normal', 'clean', 'fullscreen' })
  end,
})
