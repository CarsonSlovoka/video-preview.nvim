if vim.g.loaded_video_preview then return end
vim.g.loaded_video_preview = true

local function command(name, audio, desc)
  vim.api.nvim_create_user_command(name, function(args)
    require('video-preview').open(args.fargs[1], { audio = audio })
  end, { nargs = '?', complete = 'file', desc = desc })
end

command('VideoPreview', nil, '依設定預覽本機影片')
command('VideoPreviewAudio', true, '使用 mpv 播放聲音並預覽影片')
command('VideoPreviewSilent', false, '只預覽影像，不啟動 mpv')

vim.api.nvim_create_user_command('AudioPreview', function(args)
  require('video-preview').open(args.fargs[1], { audio_only = true })
end, { nargs = '?', complete = 'file', desc = '播放音訊檔或只聽影片音軌' })

vim.api.nvim_create_user_command('VideoPreviewStop', function()
  require('video-preview').stop()
end, { desc = '關閉影片預覽' })
