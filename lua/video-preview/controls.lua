-- Keep the help and buffer-local mappings in the same order and definition.
local keymaps = require('video-preview.keymaps')
local api = vim.api
local M = {}
local screen = require('video-preview.screen')

local function decimal(text)
  if not (text:match('^%d+$') or text:match('^%d+%.%d+$')) then return end
  return tonumber(text)
end

function M.parse_time(value)
  if type(value) == 'number' then
    if value >= 0 and value < math.huge then return value end
    return
  end
  if type(value) ~= 'string' then return end
  local parts = vim.split(vim.trim(value), ':', { plain = true })
  local n = #parts
  if n > 3 then return end
  local sec = decimal(parts[n])
  if not sec or sec == math.huge or (n > 1 and sec >= 60) then return end
  local total = 0
  for i = 1, n - 1 do
    if not parts[i]:match('^%d+$') then return end
    local part = tonumber(parts[i])
    if i > 1 and part >= 60 then return end
    total = total * 60 + part
  end
  total = total * 60 + sec
  if total < math.huge then return total end
end

-- Coordinates are percentages of the available travel, rounded to 0.01%.
function M.coordinate(n)
  if type(n) == 'number' and n >= 0 and n <= 100 then return math.floor(n * 100 + 0.5) / 100 end
end

function M.parse_viewbox(value, limits)
  if type(value) == 'string' then
    local parts = vim.split(vim.trim(value), '%s+')
    if #parts ~= 2 and #parts ~= 3 then return end
    for i, part in ipairs(parts) do
      parts[i] = decimal(part)
      if not parts[i] then return end
    end
    value = { x = parts[1], y = parts[2], zoom = parts[3] }
  end
  if type(value) ~= 'table' then return end
  local x, y, z = M.coordinate(value.x), M.coordinate(value.y), value.zoom
  if not x or not y then return end
  if z ~= nil and (type(z) ~= 'number' or z % 1 ~= 0 or z < limits.min or z > limits.max) then return end
  return { x = x, y = y }, z
end

-- Scale from the original bounds, never from a previously rounded size.
function M.resolutions(width, height, max_width, max_height)
  local levels, base = {}, nil
  local lo = 16 / math.min(width, height)
  local hi = math.min((max_width or 7680) / width, (max_height or 4320) / height)
  -- Alternate powers of two with their 1.5x steps. Include a custom cap
  -- even when it falls between two standard levels.
  local scales, factor = {}, 0.5
  while factor < hi do
    scales[#scales + 1] = factor
    if 1.5 * factor < hi then scales[#scales + 1] = 1.5 * factor end
    factor = factor * 2
  end
  scales[#scales + 1] = hi
  for _, scale in ipairs(scales) do
    scale = math.max(lo, math.min(scale, hi))
    local w, h = math.floor(width * scale + 0.5), math.floor(height * scale + 0.5)
    local last = levels[#levels]
    if not last or last.width ~= w or last.height ~= h then
      levels[#levels + 1] = { width = w, height = h }
    end
    if w == width and h == height then base = #levels end
  end
  return levels, base
end

function M.close_help(s)
  local win = s.help
  s.help = nil
  if win and api.nvim_win_is_valid(win) then pcall(api.nvim_win_close, win, true) end
end

local dismiss_actions = { 'help', 'escape', 'stop' }

local function help(s, actions)
  if s.help and api.nvim_win_is_valid(s.help) then return M.close_help(s) end
  screen.dismiss(s)
  local lines, longest = {}, 0
  local close_keys, scroll = {}, 'j/k 捲動  '
  for _, name in ipairs(dismiss_actions) do
    local action = s.maps[name]
    if action then
      close_keys[#close_keys + 1] = action.keys[1].label
      for _, key in ipairs(action.keys) do
        if key.code == 'j' or key.code == 'k' then scroll = '' end
      end
    end
  end
  local footer = ' ' .. scroll .. table.concat(close_keys, ' / ') .. ' 關閉 '
  local section
  for _, action in ipairs(actions) do
    local key, desc, kind = action[1], action[2], action[3]
    if not kind or (kind == '影片' and s.kind == 'video')
        or (kind == '音量' and s.audio) or (kind == '影音同步' and s.audio and s.kind == 'video') then
      local group = kind or '播放'
      if section ~= group then
        section = group
        lines[#lines + 1] = '  ' .. group
      end
      local pad = (' '):rep(math.max(1, 8 - vim.fn.strdisplaywidth(key)))
      local line = '    ' .. key .. pad .. desc
      lines[#lines + 1] = line
      longest = math.max(longest, vim.fn.strdisplaywidth(line))
    end
  end
  local width = math.max(1, math.min(math.max(52, longest, vim.fn.strdisplaywidth(footer)), vim.o.columns - 4))
  local height = math.max(1, math.min(#lines, vim.o.lines - vim.o.cmdheight - 4))
  local b = api.nvim_create_buf(false, true)
  local bo = vim.bo[b]
  bo.bufhidden, bo.swapfile, bo.undofile, bo.undolevels = 'wipe', false, false, -1
  api.nvim_buf_set_lines(b, 0, -1, false, lines)
  bo.modifiable = false
  local win = api.nvim_open_win(b, true, {
    relative = 'editor',
    style = 'minimal',
    border = 'rounded',
    zindex = 100,
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - vim.o.cmdheight - height - 2) / 2)),
    col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
    title = ' 快捷鍵 ',
    title_pos = 'center',
    footer = footer,
    footer_pos = 'center',
  })
  s.help = win
  vim.wo[win][0].signcolumn = 'no'
  vim.wo[win][0].scrolloff = 0
  vim.wo[win][0].wrap = true
  local function dismiss()
    if s.help == win then M.close_help(s) end
  end
  for _, name in ipairs(dismiss_actions) do
    keymaps.bind(s.maps, b, name, dismiss, '關閉快捷鍵說明')
  end
  api.nvim_create_autocmd('WinLeave', { buffer = b, once = true, callback = vim.schedule_wrap(dismiss) })
end

function M.bind(s, video, target)
  local b = s.buf
  local actions = {}
  local function add(name, desc, fn, kind)
    local action = s.maps[name]
    if not action then return end
    actions[#actions + 1] = { action.label, desc, kind }
    keymaps.bind(s.maps, target or b, name, fn, desc)
  end
  add('help', '顯示快捷鍵', function() help(s, actions) end)
  add('toggle', '暫停或繼續播放', function() video.toggle(b) end)
  add('seek_backward', ('倒退 %g 秒'):format(s.cfg.seek), function() video.seek(-s.cfg.seek, b) end)
  add('seek_forward', ('快進 %g 秒'):format(s.cfg.seek), function() video.seek(s.cfg.seek, b) end)
  add('seek_to', '跳到指定時間（秒、分:秒、時:分:秒）', function() video.seek_to(nil, b) end)
  add('restart', '從頭播放', function() video.restart(b) end)
  add('escape', target and '退出全螢幕' or '隱藏播放器', function()
    if s.full then video.exit_fullscreen(b) else video.hide(b) end
  end)
  add('stop', '停止並關閉播放器', function() video.stop(b) end)
  local step, alpha = s.cfg.zoom.step, s.cfg.alpha_step
  add('fullscreen', '進入或退出全螢幕', function() video.toggle_fullscreen(b) end, '影片')
  add('toggle_info', '顯示或隱藏播放資訊', function() video.toggle_info(b) end, '影片')
  add('zoom_out', ('縮小畫面 %d 個百分點'):format(step), function() video.zoom(-step, b) end, '影片')
  add('zoom_in', ('放大畫面 %d 個百分點'):format(step), function() video.zoom(step, b) end, '影片')
  add('zoom_reset', '還原為 100% 並置中', function() video.zoom(nil, b) end, '影片')
  local function direction(name, label, dx, dy)
    add(name, ('放大後向%s移動可視區 %g%%'):format(label, s.cfg.viewbox.step), function()
      local distance = s.cfg.viewbox.step * vim.v.count1
      video.pan(dx * distance, dy * distance, b)
    end, '影片')
  end
  direction('pan_left', '左', -1, 0)
  direction('pan_right', '右', 1, 0)
  direction('pan_up', '上', 0, -1)
  direction('pan_down', '下', 0, 1)
  add('pan_reset', '可視區置中，保留縮放', function() video.viewbox({ x = 50, y = 50 }, b) end, '影片')
  add('quality_down', '降低解碼解析度', function() video.quality(-1, b) end, '影片')
  add('quality_up', '提高解碼解析度', function() video.quality(1, b) end, '影片')
  add('quality_reset', '還原初始解析度', function() video.quality(nil, b) end, '影片')
  add('alpha_down', ('降低不透明度 %d 個百分點'):format(alpha), function() video.alpha(-alpha, b) end, '影片')
  add('alpha_up', ('提高不透明度 %d 個百分點'):format(alpha), function() video.alpha(alpha, b) end, '影片')
  add('alpha_reset', '還原初始不透明度', function() video.alpha(nil, b) end, '影片')
  add('mute', '切換靜音', function() video.mute(b) end, '音量')
  local a = s.cfg.audio
  add('volume_up', ('音量增加 %d 個百分點（最高 %d%%）'):format(a.volume_step, a.volume_max),
    function() video.volume(a.volume_step, b) end, '音量')
  add('volume_down', ('音量減少 %d 個百分點（最低 %d%%）'):format(a.volume_step, a.volume_min),
    function() video.volume(-a.volume_step, b) end, '音量')
  add('offset_backward', '聲音提前 50 毫秒', function() video.offset(-50, b) end, '影音同步')
  add('offset_forward', '聲音延後 50 毫秒', function() video.offset(50, b) end, '影音同步')
  add('offset_reset', '重設影音偏移', function() video.offset(nil, b) end, '影音同步')
end

return M
