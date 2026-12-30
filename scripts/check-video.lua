-- Run from the extracted plugin root with Neovim 0.13+. No GUI, sound or files.
-- nvim --clean -i NONE -l scripts/check-video.lua 'https://...' [seek-seconds]
local url = arg[1]
local target = tonumber(arg[2] or '0')
if not url or not url:lower():match('^https?://') or not target or target < 0 or target >= math.huge then
  print('Usage: nvim --clean -i NONE -l scripts/check-video.lua URL [seek-seconds]')
  vim.cmd('cquit 2')
end
vim.opt.runtimepath:prepend(vim.uv.cwd())
vim.api.nvim_ui_send = function() end
local video = require('video-preview')
local problem
vim.notify = function(text) problem = text end
video.setup({ check_terminal = false, language = 'zh_TW' })
local ok, buf = video.open(url, { audio = false })
local last
local function check(position)
  local done = vim.wait(360000, function()
    local state = video.status(buf)
    if problem or not state then return true end
    local src = state.source
    local report = ('state=%s selected=%s request_size=%s fallbacks=%d retries=%d'):format(
      src.state or (state.position > position and 'playing' or 'opening'), src.selected or '-', src.request_size or '-',
      src.fallbacks, src.retries)
    if report ~= last then
      print(report)
      last = report
    end
    return state.position > position + 0.1 or state.ended
  end, 25)
  local state = video.status(buf)
  if not done or not state or problem or state.position <= position then return false end
  print(('PASS  FFmpeg  %.2fs'):format(state.position))
  return true
end
ok = ok and check(0)
if ok and target > 0 then
  local duration = video.status(buf).duration
  if duration and target >= duration then
    print('SKIP  指定的跳轉時間超出片長')
  else
    ok = video.seek_to(target, buf) and check(target)
  end
end
video.stop_all()
if not ok then
  print('FAIL  ' .. (problem or '未收到可播放的影格或等待逾時'))
  vim.cmd('cquit 1')
end
