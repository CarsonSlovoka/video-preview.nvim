if vim.g.loaded_video_preview then
  return
end
vim.g.loaded_video_preview = true

vim.api.nvim_create_user_command('VideoPreview', function(args)
  require('video-preview').open(args.fargs[1])
end, { nargs = '?', complete = 'file', desc = '預覽本機影片' })

vim.api.nvim_create_user_command('VideoPreviewStop', function()
  require('video-preview').stop()
end, { desc = '關閉影片預覽' })
