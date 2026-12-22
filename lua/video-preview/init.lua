local decoder = require('video-preview.decoder')
local view = require('video-preview.view')
local M = {}
local current
local defaults = {
  ffmpeg = 'ffmpeg',
  ffprobe = 'ffprobe',
  fps = 15,
  width = 640,
  height = 360,
  seek = 5,
  cell_ratio = 2,
  check_terminal = true,
}
local config = defaults

function M.setup(opts)
  opts = opts or {}
  for k in pairs(opts) do
    assert(defaults[k] ~= nil, 'video-preview 未知設定 ' .. tostring(k))
  end
  local cfg = vim.tbl_extend('force', defaults, opts)
  local function check(key, lo, hi, integer)
    local x = cfg[key]
    assert(type(x) == 'number' and x >= lo and x <= hi and (not integer or x % 1 == 0),
      ('video-preview %s 設定值不合法'):format(key))
  end
  check('fps', 1, 60, true)
  check('width', 16, 3840, true)
  check('height', 16, 3840, true)
  check('seek', 0.01, 86400)
  check('cell_ratio', 0.25, 8)
  vim.validate('ffmpeg', cfg.ffmpeg, 'string')
  if cfg.ffprobe ~= false then vim.validate('ffprobe', cfg.ffprobe, 'string') end
  vim.validate('check_terminal', cfg.check_terminal, 'boolean')
  config = cfg
end

local function warn(message)
  vim.notify('video-preview.nvim  ' .. tostring(message), vim.log.levels.ERROR)
  return false
end

local function cancel(s)
  -- Invalidate already scheduled callbacks, including a previous seek's EOF.
  s.serial = s.serial + 1
  if s.cancel then s.cancel() end
  s.cancel = nil
end

local function close(s, deferred)
  if not s or current ~= s then return end
  current = nil
  cancel(s)
  if s.probe then s.probe:close() end
  view.destroy(s, deferred)
end

function M.stop()
  close(current, false)
end

local function play(s, at, paused)
  cancel(s)
  local serial = s.serial
  local limit = s.duration and math.max(0, s.duration - 1 / s.cfg.fps) or math.huge
  local target = math.max(0, math.min(at, limit))
  s.paused, s.ended, s.pos = paused, false, target
  view.status(s)
  s.cancel = decoder.start(s.path, s.cfg, target, paused, function(frame, timestamp)
    if current ~= s or serial ~= s.serial then return end
    view.show(s, frame)
    s.pos, s.last = timestamp, timestamp
    view.status(s)
  end, function(problem, frames)
    if current ~= s or serial ~= s.serial then return end
    s.cancel = nil
    if problem or (frames == 0 and not s.id) then
      close(s)
      warn(problem or '無法取得影格，請確認檔案含有可解碼的視訊軌')
      return
    end
    if frames == 0 then
      -- Unknown duration or a variable-rate gap at the very end.
      s.pos, s.ended, s.paused = s.last, true, true
    elseif not paused then
      s.pos, s.ended, s.paused = s.duration or s.last, true, true
      s.duration = s.duration or s.last
    end
    view.status(s)
  end)
end

function M.toggle()
  local s = current
  if not s then return end
  if s.ended then
    play(s, 0, false)
  elseif s.paused then
    play(s, s.pos, false)
  elseif s.id and s.last == s.pos then
    cancel(s)
    s.paused = true
    view.status(s)
  else
    play(s, s.pos, true)
  end
end

function M.seek(delta)
  if not current then return end
  assert(type(delta) == 'number' and math.abs(delta) < math.huge, '請指定秒數')
  play(current, current.pos + delta, current.paused)
end

function M.restart()
  if current then play(current, 0, false) end
end

function M.status()
  local s = current
  if not s then return nil end
  return {
    path = s.path,
    position = s.pos,
    duration = s.duration,
    paused = s.paused,
    ended = s.ended,
    win = s.win,
    buf = s.buf,
  }
end

function M.open(path)
  if vim.fn.has('nvim-0.13') == 0 or not vim.ui.img or not vim.ui.img.set or not vim.ui.img.del then
    return warn('需要 Neovim 0.13 以上及 vim.ui.img')
  end
  if vim.fn.executable(config.ffmpeg) ~= 1 then return warn('找不到 ' .. config.ffmpeg) end
  if not path or path == '' then path = vim.api.nvim_buf_get_name(0) end
  if path == '' then return warn('請指定本機影片路徑') end
  path = vim.fs.abspath(path)
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= 'file' or vim.fn.filereadable(path) ~= 1 then
    return warn('找不到可讀取的本機檔案 ' .. path)
  end
  -- _supported is optional and experimental. Never fall back to a file viewer.
  if config.check_terminal and type(vim.ui.img._supported) == 'function' then
    local ok, supported = pcall(vim.ui.img._supported, { timeout = 450 })
    if not ok or not supported then
      return warn('未偵測到 Kitty 圖形協定，請使用支援此協定的終端機')
    end
  end
  M.stop()
  local s = {
    path = path,
    name = vim.fs.basename(path):gsub('%c', ' '),
    pos = 0,
    cfg = config,
    serial = 0,
  }
  current = s
  local ok, problem = pcall(function()
    view.create(s, {
      ['<Space>'] = { M.toggle, '暫停或繼續播放' },
      h = { function() M.seek(-s.cfg.seek) end, '倒退' },
      l = { function() M.seek(s.cfg.seek) end, '快進' },
      r = { M.restart, '從頭播放' },
      q = { M.stop, '關閉影片預覽' },
    }, function(deferred) close(s, deferred) end)
    s.probe = decoder.probe(path, s.cfg, function(duration)
      if current == s then
        s.duration = duration
        view.status(s)
      end
    end)
    play(s, 0, false)
  end)
  if not ok then
    close(s)
    return warn(problem)
  end
  return true
end

return M
