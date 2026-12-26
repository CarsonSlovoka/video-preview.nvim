local M = {}
local health = vim.health

local function check_tool(name, exe, key, report, impact)
  local path = exe ~= '' and vim.fn.exepath(exe) or ''
  if path == '' then
    local label = (exe == name or exe == '') and name or ('%s（%s）'):format(name, exe)
    report('找不到 ' .. label .. impact, {
      ('請檢查 PATH，或在 setup() 的 %s 指定執行檔完整路徑'):format(key),
    })
    return
  end

  local cmd = name == 'mpv' and { path, '--no-config', '--version' } or { path, '-version' }
  local ok, result = pcall(function()
    return vim.system(cmd, {
      env = require('video-preview.media').environment(), clear_env = true, text = true,
    }):wait(1500)
  end)
  if not ok or result.code ~= 0 then
    health.warn(('%s 版本查詢失敗（%s）'):format(name, path), {
      ('請確認 %s 的路徑與執行權限'):format(key),
    })
    return
  end
  local output = result.stdout or ''
  local version = output:match('^' .. name .. ' version (%S+)')
  if name == 'mpv' then
    version = output:match('^mpv (%S+)')
    local major, minor = (version or ''):match('^v?(%d+)%.(%d+)')
    if not major or (tonumber(major) == 0 and tonumber(minor) < 40) then
      health.warn(('mpv %s（%s）'):format(version or '版本不明', path), {
        '播放音訊請使用 mpv 0.40 以上',
      })
      return
    end
  elseif not version then
    health.warn(('無法辨識 %s 版本，請確認 %s 指向正確的執行檔'):format(name, path))
    return
  end
  health.ok(('%s %s（%s）'):format(name, version, path))
end

local function check_graphics(cfg)
  local img = vim.ui.img
  if not img or type(img.set) ~= 'function' or type(img.del) ~= 'function' then
    health.error('缺少 vim.ui.img.set 或 vim.ui.img.del，無法顯示影片和封面', {
      '請確認 Neovim 與 runtime 版本一致。純音訊可使用 :AudioPreview',
    })
    return
  end
  health.ok('vim.ui.img.set / vim.ui.img.del')
  if not cfg.check_terminal then
    health.info('check_terminal = false，已略過 Kitty 圖形協定探測')
  elseif #vim.api.nvim_list_uis() == 0 then
    health.info('目前沒有連接 UI，請在終端機執行 :checkhealth video-preview 以檢查圖形支援')
  elseif type(img._supported) ~= 'function' then
    health.info('vim.ui.img 未提供 _supported，無法自動確認 Kitty 圖形協定')
  else
    local ok, supported = pcall(img._supported, { timeout = 450 })
    if ok and supported then
      health.ok('終端機支援 Kitty 圖形協定')
    else
      health.warn('未能確認 Kitty 圖形協定，影片和封面可能無法顯示', {
        '請直接在 Ghostty 或 kitty 測試，使用 tmux 或 SSH 時請檢查圖形轉送',
      })
    end
  end
end

function M.check()
  health.start('video-preview.nvim')
  if vim.fn.has('nvim-0.13') == 0 then
    health.error('需要 Neovim 0.13 以上')
    return
  end
  local v = vim.version()
  health.ok(('Neovim %d.%d.%d'):format(v.major, v.minor, v.patch))
  local cfg = require('video-preview')._get_config()

  health.start('影片與媒體資訊')
  check_tool('ffmpeg', cfg.ffmpeg, 'ffmpeg', health.error, '，無法解碼影片或轉換封面')
  if cfg.ffprobe == false then
    health.info('ffprobe = false，已停用媒體辨識。純音訊請用 :AudioPreview')
  else
    check_tool('ffprobe', cfg.ffprobe, 'ffprobe', health.warn,
      '，無法自動辨識純音訊、讀取標籤或定位封面')
  end
  check_graphics(cfg)

  health.start('音訊')
  local report = cfg.audio.enabled and not cfg.audio.fallback and health.error or health.warn
  if vim.fn.has('win32') == 1 or type(vim.uv.socketpair) ~= 'function' then
    report('mpv 通訊需要 Unix 系統及 vim.uv.socketpair，仍可使用 :VideoPreviewSilent')
  else
    health.ok('vim.uv.socketpair')
  end
  check_tool('mpv', cfg.audio.mpv, 'audio.mpv', report,
    '，無法播放聲音，仍可使用 :VideoPreviewSilent')
end

return M
