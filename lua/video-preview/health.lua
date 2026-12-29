local i18n = require('video-preview.i18n')
local M = {}
local health = vim.health

local function check_tool(msg, name, exe, key, report, missing)
  local path = exe ~= '' and vim.fn.exepath(exe) or ''
  if path == '' then
    local label = (exe == name or exe == '') and name or msg.health_label:format(name, exe)
    report(missing:format(label), {
      msg.health_path:format(key),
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
    health.warn(msg.health_version:format(name, path), {
      msg.health_permissions:format(key),
    })
    return
  end
  local output = result.stdout or ''
  local version = output:match('^' .. name .. ' version (%S+)')
  if name == 'mpv' then
    version = output:match('^mpv (%S+)')
    local major, minor = (version or ''):match('^v?(%d+)%.(%d+)')
    if not major or (tonumber(major) == 0 and tonumber(minor) < 40) then
      health.warn(msg.health_tool:format(name, version or msg.health_unknown, path), {
        msg.health_mpv_version,
      })
      return
    end
  elseif not version then
    health.warn(msg.health_unrecognized:format(name, path))
    return
  end
  health.ok(msg.health_tool:format(name, version, path))
end

local function check_graphics(cfg, msg)
  local img = vim.ui.img
  if not img or type(img.set) ~= 'function' or type(img.del) ~= 'function' then
    health.error(msg.health_img, {
      msg.health_runtime,
    })
    return
  end
  health.ok('vim.ui.img.set / vim.ui.img.del')
  if not cfg.check_terminal then
    health.info(msg.health_skip)
  elseif #vim.api.nvim_list_uis() == 0 then
    health.info(msg.health_headless)
  elseif type(img._supported) ~= 'function' then
    health.info(msg.health_no_probe)
  else
    local ok, supported = pcall(img._supported, { timeout = 450 })
    if ok and supported then
      health.ok(msg.health_kitty)
    else
      health.warn(msg.health_no_kitty, {
        msg.health_forward,
      })
    end
  end
end

function M.check()
  local msg = i18n.get()
  health.start('video-preview.nvim')
  if vim.fn.has('nvim-0.13') == 0 then
    health.error(msg.need_nvim)
    return
  end
  local v = vim.version()
  health.ok(('Neovim %d.%d.%d'):format(v.major, v.minor, v.patch))
  local cfg = require('video-preview')._get_config()

  health.start(msg.health_video)
  check_tool(msg, 'ffmpeg', cfg.ffmpeg, 'ffmpeg', health.error, msg.health_ffmpeg)
  if cfg.ffprobe == false then
    health.info(msg.health_disabled)
  else
    check_tool(msg, 'ffprobe', cfg.ffprobe, 'ffprobe', health.warn,
      msg.health_ffprobe)
  end
  check_graphics(cfg, msg)

  health.start(msg.health_audio)
  local report = cfg.audio.enabled and not cfg.audio.fallback and health.error or health.warn
  if vim.fn.has('win32') == 1 or type(vim.uv.socketpair) ~= 'function' then
    report(msg.health_socket)
  else
    health.ok('vim.uv.socketpair')
  end
  check_tool(msg, 'mpv', cfg.audio.mpv, 'audio.mpv', report,
    msg.health_mpv)
end

return M
